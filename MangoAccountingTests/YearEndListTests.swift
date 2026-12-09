//
//  YearEndListTests.swift
//  MangoAccountingTests
//
//  The year-end lists behind the balance-sheet figures (bank and cash,
//  receivables not invoiced in the app, unpaid supplier invoices, loans):
//  how they are stored next to the totals written before they existed, how
//  the sheet's draft turns typed text into lines, how the annual report ties
//  each list to its balance-sheet line, and that the dashboard and the report
//  compute the same threshold revenue.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

// MARK: - Storage

@Suite("Year-end lists: storage")
struct YearEndListStorageTests {

    @Test("a total written before the lists existed reads as not itemised and is written back unchanged")
    func legacyTotals() throws {
        let legacy = Data(#"{"2025":{"liquidAssets":12605,"otherReceivables":250}}"#.utf8)
        let stored = try #require(BalanceSheetStore.decode(legacy)["2025"])
        #expect(stored.figure(.liquidAssets) == .notItemised(12_605))
        #expect(stored.figure(.otherReceivables) == .notItemised(250))
        #expect(stored.figure(.payables) == .notEntered)
        #expect(stored.lines.isEmpty)
        let written = try #require(BalanceSheetStore.encode(["2025": stored]))
        #expect(String(data: written, encoding: .utf8) == #"{"2025":{"liquidAssets":12605,"otherReceivables":250}}"#)
    }

    @Test("a total of zero written before the lists existed reads as an empty list and is written back unchanged")
    func legacyZero() throws {
        let legacy = Data(#"{"2025":{"openingPayables":0,"payables":0}}"#.utf8)
        let stored = try #require(BalanceSheetStore.decode(legacy)["2025"])
        #expect(stored.figure(.payables) == .itemised([]))
        #expect(stored.figure(.payables, opening: true) == .itemised([]))
        #expect(stored.payables == 0)
        #expect(stored.lines.isEmpty)
        let written = try #require(BalanceSheetStore.encode(["2025": stored]))
        #expect(String(data: written, encoding: .utf8) == #"{"2025":{"openingPayables":0,"payables":0}}"#)
        #expect(YearEndLists(inputs: stored).notItemised.isEmpty)
    }

    @Test("lines set the figure to their sum, rounded to the rappen and tidied")
    func linesSetTheTotal() {
        var inputs = BalanceSheetInputs(liquidAssets: 999)
        inputs.setLines([
            BalanceSheetLine(name: "  UBS ", note: " CH93 ", amount: 1_000.004, kind: .workInProgress),
            BalanceSheetLine(name: "Kasse", amount: 20.506),
        ], for: .liquidAssets)
        #expect(inputs.liquidAssets == 1_020.51)
        let lines = inputs.figure(.liquidAssets).lines
        #expect(lines.map(\.name) == ["UBS", "Kasse"])
        #expect(lines.map(\.note) == ["CH93", ""])
        #expect(lines.map(\.amount) == [1_000, 20.51])
        #expect(lines.map(\.kind) == [nil, nil], "only receivables have a kind")

        inputs.setLines([BalanceSheetLine(name: "Kunde", amount: 10)], for: .otherReceivables)
        #expect(inputs.figure(.otherReceivables).lines.first?.kind == .customer, "a receivable without a kind is a customer's")
    }

    @Test("an older build reads the totals; a total that disagrees with its lines is corrected on reading")
    func totalsFollowTheLines() throws {
        var inputs = BalanceSheetInputs()
        inputs.setLines([BalanceSheetLine(name: "Bankkredit", amount: 8_000)], for: .liabilities, opening: true)
        let written = try #require(BalanceSheetStore.encode(["2026": inputs]))
        let object = try #require(JSONSerialization.jsonObject(with: written) as? [String: [String: Any]])
        #expect(object["2026"]?["openingLiabilities"] as? Double == 8_000, "the total is stored for readers without lists")

        let edited = Data(#"{"2026":{"payables":999,"lines":{"payables":[{"name":"Swisscom","amount":150}],"unknown":[]}}}"#.utf8)
        let read = try #require(BalanceSheetStore.decode(edited)["2026"])
        #expect(read.payables == 150)
        #expect(read.figure(.payables).lines.map(\.name) == ["Swisscom"])
        #expect(Set(read.lines.keys) == ["payables"], "a list of an unknown figure is dropped")
    }

    @Test("a line of a kind this version does not know counts as a customer receivable")
    func unknownKind() throws {
        let data = Data(#"{"2026":{"lines":{"otherReceivables":[{"name":"X","amount":10,"kind":"future"}]}}}"#.utf8)
        let read = try #require(BalanceSheetStore.decode(data)["2026"])
        #expect(read.figure(.otherReceivables).lines.first?.kind == .customer)
        #expect(read.receivables() == ReceivableTotals(customer: 10))
    }

    @Test("an empty list is an entry (there are none), unlike a figure not entered")
    func emptyListIsAnEntry() {
        var inputs = BalanceSheetInputs()
        inputs.setLines([], for: .payables)
        #expect(inputs.figure(.payables) == .itemised([]))
        #expect(inputs.figure(.payables).total == 0)
        #expect(!inputs.isEmpty)
        #expect(inputs.hasClosingValues)
        inputs.clearFigure(.payables)
        #expect(inputs.figure(.payables) == .notEntered)
        #expect(inputs.isEmpty)
    }

    @Test("the receivables list splits by kind; a total that is not itemised counts as customer receivables")
    func receivableKinds() {
        #expect(ReceivableTotals(.notItemised(250)) == ReceivableTotals(customer: 250))
        #expect(ReceivableTotals(.notEntered) == ReceivableTotals())
        let totals = ReceivableTotals(.itemised([
            BalanceSheetLine(name: "A", amount: 100, kind: .customer),
            BalanceSheetLine(name: "B", amount: 40, kind: .workInProgress),
            BalanceSheetLine(name: "C", amount: 3_000, kind: .other),
            BalanceSheetLine(name: "D", amount: 1, kind: nil),
        ]))
        #expect(totals == ReceivableTotals(customer: 101, workInProgress: 40, other: 3_000))
        #expect(totals.revenueRelevant == 141)
        #expect(BalanceSheetFigure.notItemised(250).receivables(of: .workInProgress) == .itemised([]))
    }

    @Test("31 December of a year is its own year-end figures, or else the next year's opening values")
    func figuresOnDecember31() {
        let balance = IsolatedBalanceStore()
        var next = BalanceSheetInputs()
        next.setLines([BalanceSheetLine(name: "Kunde", amount: 700)], for: .otherReceivables, opening: true)
        balance.store.set(next, for: 2026)
        let fromOpening = balance.store.figuresOnDecember31(of: 2025)
        #expect(fromOpening.opening)
        #expect(fromOpening.inputs.receivables(opening: true).customer == 700)

        balance.store.set(BalanceSheetInputs(liquidAssets: 10), for: 2025)
        let own = balance.store.figuresOnDecember31(of: 2025)
        #expect(!own.opening)
        #expect(own.inputs.liquidAssets == 10)
    }

    @Test("a list that cannot be read makes its year unreadable, and the year's JSON is kept as stored")
    func unreadableList() throws {
        let year = #"{"liquidAssets":500,"payables":150,"lines":{"liquidAssets":[{"name":"UBS","amount":"500"}],"payables":[{"name":"Swisscom","amount":150}]}}"#
        let stored = Data(#"{"2026":\#(year)}"#.utf8)
        #expect(BalanceSheetStore.decode(stored)["2026"] == nil)
        let contents = BalanceSheetStore.contents(of: stored)
        #expect(contents.unreadable["2026"] == Data(year.utf8))
        #expect(BalanceSheetStore.encode(contents) == stored)
    }

    @Test("figures stored by 1.2 and by an earlier 2.0 build survive itemising a list, and the reports stay the same")
    func upgradeKeepsStoredFigures() throws {
        let scenario = TwoYearScenario()
        // 2024 and 2025 as 1.2 wrote them (two figures), 2026 as an earlier
        // 2.0 build did (more figures and the switch, no lists).
        let stored = #"{"2024":{"liquidAssets":800},"2025":{"liabilities":25000,"liquidAssets":12605},"#
            + #""2026":{"liabilities":20000,"liquidAssets":42225,"otherReceivables":0,"payables":150,"#
            + #""treatDifferenceAsPrivate":true}}"#
        scenario.balance.defaults.set(Data(stored.utf8), forKey: BalanceSheetStore.storageKey)
        let before = [2025, 2026].map { scenario.report($0) }

        let editor = ReportBalanceEditor(year: 2026, store: scenario.store, isLocked: false)
        #expect(editor.figure(.liquidAssets) == .notItemised(42_225))
        #expect(editor.figure(.otherReceivables) == .itemised([]))
        #expect(editor.setLines([
            BalanceSheetLine(name: "UBS Geschäftskonto", amount: 40_000),
            BalanceSheetLine(name: "Kasse", amount: 2_225),
        ], for: .liquidAssets) == .saved)

        let after = [2025, 2026].map { scenario.report($0) }
        for (old, new) in zip(before, after) {
            #expect(old.balance == new.balance)
            #expect(old.openingBalance == new.openingBalance)
            #expect(old.current == new.current)
            #expect(old.equity == new.equity)
            #expect(old.revenue == new.revenue)
        }
        #expect(after[1].yearEndLists.liquidAssets.lines.map(\.name) == ["UBS Geschäftskonto", "Kasse"])

        // Every stored value is still there, unchanged; 2026 has its lists in addition.
        let original = try #require(JSONSerialization.jsonObject(with: Data(stored.utf8)) as? [String: [String: Any]])
        let data = try #require(scenario.balance.defaults.data(forKey: BalanceSheetStore.storageKey))
        let written = try #require(JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
        #expect(Set(written.keys) == ["2024", "2025", "2026"])
        for year in ["2024", "2025"] {
            #expect(NSDictionary(dictionary: written[year] ?? [:]) == NSDictionary(dictionary: original[year] ?? [:]), "\(year)")
        }
        var year2026 = try #require(written["2026"])
        #expect(year2026.removeValue(forKey: "lines") != nil)
        #expect(NSDictionary(dictionary: year2026) == NSDictionary(dictionary: original["2026"] ?? [:]))
    }
}

// MARK: - Draft

@Suite("Year-end lists: the editing sheet's draft")
struct BalanceListDraftTests {

    @Test("a figure not entered starts with one blank line; saving it says there are none")
    func notEntered() throws {
        let draft = BalanceListDraft(list: .payables, figure: .notEntered)
        #expect(draft.lines.count == 1)
        #expect(draft.isEmpty)
        #expect(draft.isValid)
        #expect(try #require(draft.savedLines).isEmpty)
    }

    @Test("a total that is not itemised starts as a line still to be named, with its amount")
    func notItemised() throws {
        var draft = BalanceListDraft(list: .liquidAssets, figure: .notItemised(12_605))
        #expect(draft.notItemisedTotal == 12_605)
        #expect(draft.lines.first?.problems == [.nameMissing])
        #expect(draft.savedLines == nil)
        #expect(draft.total == 12_605)

        draft.lines[0].name = "UBS Geschäftskonto"
        let saved = try #require(draft.savedLines)
        #expect(saved.map(\.amount) == [12_605])
        #expect(saved.map(\.name) == ["UBS Geschäftskonto"])
    }

    @Test("stored lines come back unchanged, with their ids")
    func roundTrip() {
        let lines = [
            BalanceSheetLine(name: "Hotel Alpenblick", note: "Rechnung 2026-03", amount: 1_234.5, kind: .customer),
            BalanceSheetLine(name: "Mietkaution", amount: -0.05, kind: .other),
        ]
        let draft = BalanceListDraft(list: .otherReceivables, figure: .itemised(lines))
        #expect(draft.savedLines == lines)
    }

    @Test("amounts show in the Swiss number format of the app's other number fields and read back unchanged")
    func swissNumberFormat() {
        let amounts = [1_234_567.8, -0.05]
        let draft = BalanceListDraft(list: .liquidAssets, figure: .itemised(amounts.map {
            BalanceSheetLine(name: "Konto", amount: $0)
        }))
        #expect(draft.lines.map(\.amountText) == amounts.map { $0.formatted(.swissNumber(exactFractionDigits: 2)) })
        #expect(draft.lines.map(\.amountText) == ["1\u{2019}234\u{2019}567.80", "-0.05"])
        #expect(draft.lines.map(\.reading) == amounts.map { .amount($0) })
        #expect(BalanceListDraft(list: .payables, figure: .notItemised(12_605)).lines.map(\.amountText) == ["12\u{2019}605.00"])

        // Whatever the app's language, the text a field shows reads back as
        // the same amount.
        for language in ["en", "de", "frk"] {
            for amount in [0, 0.05, 999.99, 1_000, 12_500.5, -350, 1_234_567.89] {
                let text = amount.formatted(.swissNumber(exactFractionDigits: 2, language: language))
                #expect(ReportAmountParser.read(text) == .amount(amount), "\(language): \(text)")
            }
        }
    }

    @Test("each line says what keeps it from being saved")
    func problems() {
        var draft = BalanceListDraft(list: .payables, figure: .notEntered)
        draft.lines[0].name = "Swisscom"
        #expect(draft.lines[0].problems == [.amountMissing])
        draft.lines[0].amountText = "12a"
        #expect(draft.lines[0].problems == [.amountInvalid])
        draft.lines[0].amountText = "1.250"
        #expect(draft.lines[0].problems == [.amountAmbiguous])
        draft.lines[0].amountText = "1’250.40"
        #expect(draft.lines[0].problems.isEmpty)
        draft.lines[0].name = " "
        draft.lines[0].note = "only a note"
        #expect(draft.lines[0].problems == [.nameMissing])
        #expect(!draft.isValid)
    }

    @Test("blank lines are left out, a new line takes the kind before it, and kinds stay on receivables")
    func linesAndKinds() throws {
        var draft = BalanceListDraft(list: .otherReceivables, figure: .notEntered)
        draft.lines[0] = BalanceListDraft.Line(name: "Website Bäckerei", amountText: "800", kind: .workInProgress)
        draft.addLine()
        #expect(draft.lines[1].kind == .workInProgress)
        draft.addLine()
        draft.lines[2].name = "Kaution"
        draft.lines[2].amountText = "3000"
        draft.lines[2].kind = .other
        let saved = try #require(draft.savedLines)
        #expect(saved.map(\.kind) == [.workInProgress, .other])
        #expect(draft.total == 3_800)

        draft.removeLine(draft.lines[0].id)
        #expect(draft.lines.count == 2)

        var payables = BalanceListDraft(list: .payables, figure: .notEntered)
        payables.lines[0] = BalanceListDraft.Line(name: "Druckerei", amountText: "250", kind: .other)
        #expect(try #require(payables.savedLines).map(\.kind) == [nil])
    }

    @Test("a line moves one place up or down, not past either end; the saved order is the printed order")
    func moveLines() {
        var draft = BalanceListDraft(list: .liquidAssets, figure: .itemised([
            BalanceSheetLine(name: "UBS", amount: 1), BalanceSheetLine(name: "PostFinance", amount: 2),
            BalanceSheetLine(name: "Kasse", amount: 3),
        ]))
        draft.moveLine(draft.lines[2].id, by: -1)
        #expect(draft.lines.map(\.name) == ["UBS", "Kasse", "PostFinance"])
        draft.moveLine(draft.lines[0].id, by: -1)
        draft.moveLine(draft.lines[2].id, by: 1)
        #expect(draft.lines.map(\.name) == ["UBS", "Kasse", "PostFinance"])
        draft.moveLine(draft.lines[0].id, by: 1)
        #expect(draft.savedLines?.map(\.name) == ["Kasse", "UBS", "PostFinance"])
    }
}

// MARK: - Annual report

extension TwoYearScenario {

    /// The scenario's figures entered as lists with the same sums.
    func itemiseFigures() {
        func line(_ name: String, _ amount: Double, _ kind: ReceivableKind? = nil) -> BalanceSheetLine {
            BalanceSheetLine(name: name, amount: amount, kind: kind)
        }
        updateInputs(of: 2025) {
            $0.setLines([line("UBS Geschäftskonto", 12_000), line("PostFinance", 500), line("Kasse", 105)], for: .liquidAssets)
            $0.setLines([line("Hotel Alpenblick", 250, .customer)], for: .otherReceivables)
            $0.setLines([line("Swisscom", 150), line("Druckerei", 250)], for: .payables)
            $0.setLines([line("Bankkredit", 20_000), line("Darlehen Eltern", 5_000)], for: .liabilities)
            $0.setLines([line("UBS Geschäftskonto", 10_000)], for: .liquidAssets, opening: true)
            $0.setLines([], for: .otherReceivables, opening: true)
            $0.setLines([], for: .payables, opening: true)
            $0.setLines([line("Darlehen Eltern", 5_000)], for: .liabilities, opening: true)
        }
        updateInputs(of: 2026) {
            $0.setLines([line("UBS Geschäftskonto", 42_225)], for: .liquidAssets)
            $0.setLines([], for: .otherReceivables)
            $0.setLines([line("Swisscom", 150)], for: .payables)
            $0.setLines([line("Bankkredit", 20_000)], for: .liabilities)
        }
    }

    /// Itemised, and in 2026 work not invoiced yet (800) and a rent deposit
    /// (3'000) paid from the bank without a booking.
    static func withWorkAndDeposit() -> TwoYearScenario {
        let scenario = TwoYearScenario()
        scenario.itemiseFigures()
        scenario.updateInputs(of: 2026) {
            $0.setLines([BalanceSheetLine(name: "UBS Geschäftskonto", amount: 39_225)], for: .liquidAssets)
            $0.setLines([
                BalanceSheetLine(name: "Website Bäckerei", amount: 800, kind: .workInProgress),
                BalanceSheetLine(name: "Mietkaution Atelier", amount: 3_000, kind: .other),
            ], for: .otherReceivables)
        }
        return scenario
    }
}

@Suite("Year-end lists in the annual report")
struct YearEndListReportTests {

    @Test("every list adds up to its balance-sheet line, and the balance sheet balances", arguments: [2025, 2026])
    func listsTieToTheBalanceSheet(year: Int) {
        let scenario = TwoYearScenario()
        scenario.itemiseFigures()
        let report = scenario.report(year)
        let lists = report.yearEndLists
        let balance = report.balance

        #expect(lists.liquidAssets.total == balance.liquidAssets)
        #expect(lists.payables.total == balance.payables)
        #expect(lists.liabilities.total == balance.liabilities)
        #expect(lists.workInProgress.total == balance.workInProgress)
        #expect(lists.otherReceivables.total == balance.otherReceivables)
        #expect(report.receivables.total == balance.receivables)
        #expect(Money.sumOfRounded([balance.liquidAssets ?? 0, balance.receivables, balance.workInProgress,
                                    balance.otherReceivables, balance.fixedAssets]) == balance.totalAssets)
        #expect(Money.sumOfRounded([balance.payables ?? 0, balance.liabilities ?? 0, balance.equity])
                == balance.totalLiabilitiesAndEquity)
        #expect(balance.totalAssets == balance.totalLiabilitiesAndEquity)
        #expect(report.equity.unexplainedDifference == 0)
        #expect(lists.notItemised.isEmpty)
        #expect(!report.checks.contains { $0.id == "figuresNotItemised" })
    }

    @Test("a total without a list gives the same report as the same figure itemised", arguments: [2025, 2026])
    func legacyTotalsGiveTheSameReport(year: Int) {
        let legacy = TwoYearScenario().report(year)
        let scenario = TwoYearScenario()
        scenario.itemiseFigures()
        let itemised = scenario.report(year)

        // One total does not say which part of the supplier invoices is for
        // goods and materials; everything else is the same.
        #expect(legacy.balance.ignoringGoodsDebts == itemised.balance.ignoringGoodsDebts)
        #expect(legacy.openingBalance.ignoringGoodsDebts == itemised.openingBalance.ignoringGoodsDebts)
        #expect(legacy.balance.goodsDebts == nil && itemised.balance.goodsDebts == 0)
        #expect(legacy.current == itemised.current)
        #expect(legacy.previous == itemised.previous)
        #expect(legacy.revenueLines == itemised.revenueLines)
        #expect(legacy.expenseLines == itemised.expenseLines)
        #expect(legacy.equity == itemised.equity)
        #expect(legacy.revenue == itemised.revenue)
        #expect(legacy.previousRevenue == itemised.previousRevenue)
        #expect(legacy.receivables.total == itemised.receivables.total)
        #expect(legacy.receivables.invoices == itemised.receivables.invoices)
    }

    @Test("a total without a list is flagged until itemised: a warning in an open year, a note in a closed one")
    func notItemisedCheck() throws {
        let scenario = TwoYearScenario()
        let open = scenario.report(2025)
        #expect(open.yearEndLists.notItemised == [.liquidAssets, .otherReceivables, .payables, .liabilities])
        let check = try #require(open.checks.first { $0.id == "figuresNotItemised" })
        #expect(check.kind == .figuresNotItemised(4))
        #expect(check.severity == .warning)
        #expect(check.action == .enterBalanceSheet)

        let closed = scenario.report(2025, closedOn: ReportTestSupport.day(2026, 3, 1))
        #expect(closed.checks.first { $0.id == "figuresNotItemised" }?.severity == .info)
    }

    @Test("work in progress counts as revenue on its own line; a deposit is on the balance sheet only")
    func workInProgressAndOtherReceivables() throws {
        let plain = TwoYearScenario().report(2026)
        let report = TwoYearScenario.withWorkAndDeposit().report(2026)

        #expect(report.balance.workInProgress == 800)
        #expect(report.balance.otherReceivables == 3_000)
        #expect(report.balance.receivables == 5_000, "trade receivables are the open invoice only")
        #expect(report.current.workInProgressChange == 800)
        #expect(report.current.receivablesChange == plain.current.receivablesChange)
        #expect(report.current.result == Money.roundToCents(plain.current.result + 800))
        let line = try #require(report.revenueLines.first { $0.kind == .workInProgressChange })
        #expect(line.amount == 800)
        #expect(line.germanLabel == "Bestandesänderung angefangene Arbeiten")
        #expect(report.equity.unexplainedDifference == 0, "the deposit moved money from the bank, not the result")
        // Form 15a: payments 45'000 + (5'000 + 800) at the end − 3'250 at the start.
        #expect(report.revenue == 47_550)
        #expect(report.yearEndLists.workInProgress.lines.map(\.name) == ["Website Bäckerei"])
        #expect(report.yearEndLists.otherReceivables.lines.map(\.name) == ["Mietkaution Atelier"])
        #expect(report.receivables.customerReceivables == .itemised([]))
    }

    @Test("the next year's comparison column ends where this year's report does")
    func nextYearStartsWhereThisEnds() {
        let scenario = TwoYearScenario.withWorkAndDeposit()
        scenario.updateInputs(of: 2027) {
            $0.setLines([BalanceSheetLine(name: "UBS Geschäftskonto", amount: 39_225)], for: .liquidAssets)
        }
        let report2026 = scenario.report(2026)
        let builder = AnnualReportBuilder(
            year: 2027, bookings: scenario.bookings, assets: scenario.assets, invoices: scenario.invoices,
            balanceStore: scenario.store, identity: scenario.identity, generatedAt: TwoYearScenario.generatedAt
        )
        let report2027 = builder.build()
        #expect(report2027.openingBalance == report2026.balance)
        #expect(report2027.previous == report2026.current)
        #expect(report2027.previousRevenue == report2026.revenue)
        #expect(report2027.current.workInProgressChange == -800)
    }
}

// MARK: - Threshold revenue

@Suite("Threshold revenue: one computation for the dashboard and the annual report")
@MainActor
struct ThresholdRevenueSharedTests {

    /// The scenario's bookings as stored entries, as the dashboard reads them.
    private func storedBookings(_ scenario: TwoYearScenario, in context: NSManagedObjectContext) -> [TransactionItem] {
        scenario.bookings.map { booking in
            let item = TransactionItem(context: context)
            item.id = UUID()
            item.kind = booking.kind
            item.amount = booking.amount
            item.date = booking.date
            item.category = booking.category
            return item
        }
    }

    private func expectSameRevenue(_ scenario: TwoYearScenario, sourceLocation: SourceLocation = #_sourceLocation) {
        let context = PersistenceController(inMemory: true).container.viewContext
        let transactions = storedBookings(scenario, in: context)
        let report = AnnualReportBuilder(
            year: 2026, transactions: transactions, assets: [], invoices: scenario.invoices,
            balanceStore: scenario.store, identity: scenario.identity, generatedAt: TwoYearScenario.generatedAt
        ).build()
        let figures = ReceivableFigures(
            documents: scenario.invoices, year: 2026, balanceStore: scenario.store, now: TwoYearScenario.generatedAt
        )
        let standings = ThresholdYearStanding.make(
            years: [2026, 2025], transactions: transactions, receivablesAtYearEnd: figures.atYearEnd
        )
        #expect(standings.first { $0.year == 2026 }?.revenue == report.revenue, sourceLocation: sourceLocation)
        #expect(standings.first { $0.year == 2025 }?.revenue == report.previousRevenue, sourceLocation: sourceLocation)
    }

    @Test("a receivables total entered before the lists counts on the dashboard as in the report")
    func legacyTotalCountsOnBoth() {
        let scenario = TwoYearScenario()
        // 2025: 32'000 received + 3'000 open invoice + 250 receivables entered by hand.
        #expect(scenario.report(2026).previousRevenue == 35_250)
        expectSameRevenue(scenario)
    }

    @Test("work in progress counts on both, other receivables on neither")
    func kindsCountTheSameOnBoth() {
        let scenario = TwoYearScenario()
        scenario.itemiseFigures()
        scenario.updateInputs(of: 2026) {
            $0.setLines([
                BalanceSheetLine(name: "Website Bäckerei", amount: 800, kind: .workInProgress),
                BalanceSheetLine(name: "Mietkaution", amount: 3_000, kind: .other),
                BalanceSheetLine(name: "Kunde ohne App-Rechnung", amount: 120, kind: .customer),
            ], for: .otherReceivables)
        }
        #expect(scenario.report(2026).revenue == Money.roundToCents(46_750 + 800 + 120))
        expectSameRevenue(scenario)
    }

    @Test("a year without year-end figures ends on the next year's opening values, on both")
    func openingValuesStandForTheYearEnd() {
        let balance = IsolatedBalanceStore()
        var next = BalanceSheetInputs()
        next.setLines([BalanceSheetLine(name: "Kunde", amount: 700, kind: .customer)], for: .otherReceivables, opening: true)
        balance.store.set(next, for: 2026)
        let invoice = ReportTestSupport.invoice("RE-1", total: 1_000, issued: ReportTestSupport.day(2025, 12, 1))

        let atEnd2025 = ThresholdRevenue.receivablesAtEnd(of: 2025, documents: [invoice], balanceStore: balance.store)
        #expect(atEnd2025 == 1_700)
        let revenue2026 = ThresholdRevenue.revenue(
            of: 2026, incomeBookings: 2_000, documents: [invoice], balanceStore: balance.store
        )
        // 2'000 received + 1'000 still open at the end − 1'700 at the start.
        #expect(revenue2026 == 1_300)
        let figures = ReceivableFigures(documents: [invoice], year: 2026, balanceStore: balance.store)
        #expect(figures.atYearEnd[2025] == atEnd2025)
    }
}

// MARK: - Export

@Suite("Year-end lists in the export")
struct YearEndListExportTests {

    @Test("one row per line, a total without a list as one marked row, nothing for an empty list")
    func rows() {
        var inputs = BalanceSheetInputs(liquidAssets: 12_605)
        inputs.setLines([
            BalanceSheetLine(name: "Hotel Alpenblick", note: "Rechnung; 2026-03", amount: 1_200, kind: .customer),
        ], for: .otherReceivables)
        inputs.setLines([], for: .payables)
        inputs.setLines([BalanceSheetLine(name: "Darlehen Eltern", amount: 5_000)], for: .liabilities, opening: true)

        let rows = DataExport.balanceSheetListsRows(["2026": inputs])
        #expect(rows == [
            ["2026", "31.12.2026", "Flüssige Mittel", "", "(nicht aufgeschlüsselt)", "", "12605.00"],
            ["2026", "31.12.2026", BalanceSheetList.otherReceivables.germanTitle, "Kundenguthaben", "Hotel Alpenblick",
             "Rechnung; 2026-03", "1200.00"],
            ["2026", "01.01.2026", "Darlehen und übrige Verbindlichkeiten", "", "Darlehen Eltern", "", "5000.00"],
        ])
        let figures = String(data: DataExport.balanceSheetCSV(["2026": inputs]), encoding: .utf8) ?? ""
        #expect(figures.contains("Unbezahlte Lieferantenrechnungen CHF;Forderungen ohne Rechnung aus der App CHF;"),
                "the receivables column is the whole list")
        let csv = String(data: DataExport.balanceSheetListsCSV(["2026": inputs]), encoding: .utf8) ?? ""
        #expect(csv.contains(#""Rechnung; 2026-03""#), "a field with the separator is quoted")
        #expect(rows.allSatisfy { $0.count == DataExport.balanceSheetListsHeader.count })
    }

    @MainActor
    @Test("the full export holds the lists, and its README says balance-sheet edits are logged")
    func fullExport() throws {
        let name = "export-lists-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var inputs = BalanceSheetInputs()
        inputs.setLines([BalanceSheetLine(name: "UBS", amount: 100), BalanceSheetLine(name: "Kasse", amount: 5)],
                        for: .liquidAssets)
        BalanceSheetStore(defaults: defaults).set(inputs, for: 2026)

        let sink = DataExportTests.MemorySink()
        let context = PersistenceController(inMemory: true).container.viewContext
        let summary = try DataExport.export(
            context: context, archiveDirectory: nil, defaults: defaults, now: ReportTestSupport.day(2026, 12, 8),
            appVersion: "2.0", sink: sink
        )
        #expect(summary.balanceSheetLineCount == 2)
        let lists = try #require(sink.text(DataExport.balanceSheetListsFile))
        #expect(lists.contains("UBS") && lists.contains("Kasse"))
        let readme = try #require(sink.text(DataExport.readmeFile))
        #expect(readme.contains("balance-sheet-lists.csv"))
        #expect(readme.contains(#"Änderungen ab Version 2.0 stehen im Änderungsprotokoll ("Bilanzwerte <Jahr>", "Naturalbezüge <Jahr>")."#))
        #expect(!readme.contains("not in the change log"))
    }
}

private extension BalanceSheet {
    /// The sheet without the goods debts, which a figure typed in as one
    /// total cannot give.
    var ignoringGoodsDebts: BalanceSheet {
        var sheet = self
        sheet.goodsDebts = nil
        return sheet
    }
}
