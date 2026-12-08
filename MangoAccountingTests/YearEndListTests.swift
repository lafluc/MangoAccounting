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

    @Test("a list that cannot be read keeps its stored total, and the other lists stay")
    func unreadableList() throws {
        let stored = Data(#"{"2026":{"liquidAssets":500,"payables":150,"lines":{"liquidAssets":[{"name":"UBS","amount":"500"}],"payables":[{"name":"Swisscom","amount":150}]}}}"#.utf8)
        let read = try #require(BalanceSheetStore.decode(stored)["2026"])
        #expect(read.figure(.liquidAssets) == .notItemised(500))
        #expect(read.figure(.payables).lines.map(\.name) == ["Swisscom"])
        #expect(read.payables == 150)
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
