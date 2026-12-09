//
//  StoredYearSafetyTests.swift
//  MangoAccountingTests
//
//  Stored values that this version cannot read are kept, not lost: the
//  balance-sheet figures and the closed years are read year by year, an
//  unreadable year is written back byte for byte, and the report shows it as
//  unreadable instead of as zero. Category lists and the invoice being
//  written are copied aside before anything can write over them.
//

import Foundation
import Testing
@testable import MangoAccounting

/// A defaults domain of its own, removed when the owner goes away.
private final class IsolatedDefaults {
    let suiteName = "MangoStoredYearSafety.\(UUID().uuidString)"
    let defaults: UserDefaults

    init() { defaults = UserDefaults(suiteName: suiteName)! }

    deinit { defaults.removePersistentDomain(forName: suiteName) }
}

@Suite("Stored JSON objects: members sliced and joined unchanged")
struct JSONObjectSlicesTests {

    @Test("members keep their bytes, including brackets and quotes inside strings")
    func members() throws {
        let data = Data(#" { "2025" : {"a":[1,{"b":"}]\"x"}]} , "2026":true,"k\"ey":-1.5e3 } "#.utf8)
        let members = try #require(JSONObjectSlices.members(of: data))
        #expect(members.map(\.key) == ["2025", "2026", "k\"ey"])
        #expect(members.map { String(decoding: $0.value, as: UTF8.self) } == [#"{"a":[1,{"b":"}]\"x"}]}"#, "true", "-1.5e3"])
    }

    @Test("anything but one well-formed object is refused")
    func refusesDamage() {
        for text in ["", "[]", "{", #"{"a":1"#, #"{"a":1}x"#, #"{"a":[1}"#, #"{"a" 1}"#, #"{a:1}"#, #"{"a":}"#] {
            #expect(JSONObjectSlices.members(of: Data(text.utf8)) == nil, "\(text)")
        }
        #expect(JSONObjectSlices.members(of: Data("{}".utf8))?.isEmpty == true)
    }

    @Test("joining sorts the keys and inserts each value unchanged")
    func object() throws {
        let joined = try #require(JSONObjectSlices.object(["2026": Data("{ \"x\" : 1 }".utf8), "2025": Data("[]".utf8)]))
        #expect(String(decoding: joined, as: UTF8.self) == #"{"2025":[],"2026":{ "x" : 1 }}"#)
    }
}

@Suite("Balance-sheet store: each year read on its own")
struct BalanceSheetStoreSafetyTests {

    /// 2024 in a shape this version cannot read: a figure stored as text.
    private static let damagedYear = #"{"liquidAssets":"zwölftausend","lines":{"liquidAssets":[{"name":"UBS","amount":12000}]}}"#
    private static let stored = #"{"2023":{"liquidAssets":800},"2024":\#(damagedYear),"2025":{"liabilities":2000,"liquidAssets":12345.67}}"#

    private func seeded() -> IsolatedBalanceStore {
        let balance = IsolatedBalanceStore()
        balance.defaults.set(Data(Self.stored.utf8), forKey: BalanceSheetStore.storageKey)
        return balance
    }

    private func storedText(_ balance: IsolatedBalanceStore) -> String {
        String(decoding: balance.defaults.data(forKey: BalanceSheetStore.storageKey) ?? Data(), as: UTF8.self)
    }

    @Test("a damaged year next to good ones: the good ones read, the damaged one reads as unreadable, not empty")
    func load() {
        let balance = seeded()
        #expect(balance.store.inputs(for: 2023)?.liquidAssets == 800)
        #expect(balance.store.inputs(for: 2025)?.liquidAssets == 12_345.67)
        #expect(balance.store.inputs(for: 2024) == nil)
        #expect(balance.store.isUnreadable(2024))
        #expect(!balance.store.isUnreadable(2023) && !balance.store.isUnreadable(2025) && !balance.store.isUnreadable(2026))
        #expect(balance.store.storedYears() == [2023, 2024, 2025])
        #expect(storedText(balance) == Self.stored, "reading never writes")
    }

    @Test("editing other years, saving and reading again keeps the damaged year byte for byte")
    func survivesEditsOfOtherYears() throws {
        let balance = seeded()
        var inputs = try #require(balance.store.inputs(for: 2025))
        inputs.setLines([BalanceSheetLine(name: "Kasse", amount: 50)], for: .payables)
        #expect(balance.store.set(inputs, for: 2025))
        #expect(balance.store.set(BalanceSheetInputs(liquidAssets: 1), for: 2026))
        #expect(balance.store.set(nil, for: 2023))

        let written = storedText(balance)
        #expect(written.contains(#""2024":\#(Self.damagedYear)"#))
        let reread = BalanceSheetStore(defaults: balance.defaults)
        #expect(reread.contents().unreadable == ["2024": Data(Self.damagedYear.utf8)])
        #expect(reread.inputs(for: 2025)?.figure(.payables).lines.map(\.name) == ["Kasse"])
        #expect(reread.inputs(for: 2026)?.liquidAssets == 1)
        #expect(reread.inputs(for: 2023) == nil && !reread.isUnreadable(2023))

        // A second round trip leaves the bytes exactly as they are.
        #expect(reread.set(reread.inputs(for: 2026), for: 2026))
        #expect(storedText(balance) == written)
    }

    @Test("the damaged year itself cannot be written, cleared or replaced")
    func damagedYearIsReadOnly() {
        let balance = seeded()
        #expect(!balance.store.set(BalanceSheetInputs(liquidAssets: 5), for: 2024))
        #expect(!balance.store.set(nil, for: 2024))
        #expect(storedText(balance) == Self.stored)
    }

    @Test("a snapshot reads as the store did when it was taken, and never writes")
    func snapshot() {
        let balance = seeded()
        let snapshot = balance.store.snapshot()
        #expect(snapshot.contents() == balance.store.contents())
        #expect(snapshot.inputs(for: 2025)?.liquidAssets == 12_345.67 && snapshot.isUnreadable(2024))

        // A later change is not in it.
        #expect(balance.store.set(BalanceSheetInputs(liquidAssets: 1), for: 2026))
        #expect(balance.store.inputs(for: 2026)?.liquidAssets == 1)
        #expect(snapshot.inputs(for: 2026) == nil)

        // It refuses every write, which the store itself would make.
        let written = storedText(balance)
        #expect(!snapshot.set(BalanceSheetInputs(liquidAssets: 2), for: 2027))
        #expect(snapshot.startOver(2024) == nil)
        #expect(!snapshot.putBack(2030, raw: Data(Self.damagedYear.utf8)))
        #expect(storedText(balance) == written)
        #expect(balance.defaults.data(forKey: BalanceSheetStore.keptUnreadableKey) == nil)
    }

    @Test("a stored value that is not a JSON object: every year is unreadable and nothing is written")
    func damagedValue() {
        let balance = IsolatedBalanceStore()
        let garbage = Data(#"{"2025":{"liquidAssets":1}"#.utf8)
        balance.defaults.set(garbage, forKey: BalanceSheetStore.storageKey)
        #expect(balance.store.isUnreadable(2025) && balance.store.isUnreadable(1999))
        #expect(balance.store.all().isEmpty)
        #expect(!balance.store.set(BalanceSheetInputs(liquidAssets: 2), for: 2026))
        #expect(balance.defaults.data(forKey: BalanceSheetStore.storageKey) == garbage)
    }

    @Test("readable years are written exactly as before: sorted keys, figures as numbers")
    func unchangedFormat() throws {
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(liquidAssets: 12_605, liabilities: 25_000), for: 2025)
        balance.store.set(BalanceSheetInputs(liquidAssets: 800), for: 2024)
        #expect(storedText(balance) == #"{"2024":{"liquidAssets":800},"2025":{"liabilities":25000,"liquidAssets":12605}}"#)
    }

    @Test("31 December reads as unreadable when the figures standing for it cannot be read")
    func december31Unreadable() {
        let balance = seeded()
        #expect(balance.store.isDecember31Unreadable(of: 2024))
        // 2023 has its own year-end figures; 2025 is readable.
        #expect(!balance.store.isDecember31Unreadable(of: 2023))
        #expect(!balance.store.isDecember31Unreadable(of: 2025))
        // 2022 has none, so 2023's opening values would stand for it: readable.
        #expect(!balance.store.isDecember31Unreadable(of: 2022))
    }

    @Test("a year after an unreadable one does not start from its own opening values")
    func openingValuesAfterUnreadableYear() {
        let balance = seeded()
        #expect(!balance.store.usesOpeningValues(for: 2025), "2024 may hold year-end figures")
        #expect(!balance.store.usesOpeningStock(for: 2025), "2024 may hold a stock")
        #expect(balance.store.usesOpeningValues(for: 2023))
    }

    @Test("the editor refuses every change to an unreadable year and logs nothing")
    func editorRefuses() {
        let balance = seeded()
        var logged: [ReportBalanceChange] = []
        let editor = ReportBalanceEditor(year: 2024, store: balance.store, isLocked: false) { logged.append($0) }
        #expect(editor.isUnreadable)
        for list in BalanceSheetList.allCases {
            #expect(editor.setLines([BalanceSheetLine(name: "X", amount: 1)], for: list) == .refused)
            #expect(editor.clearFigure(list) == .refused)
        }
        #expect(editor.setTreatsDifferenceAsPrivate(true) == .refused)
        #expect(logged.isEmpty)
        #expect(storedText(balance) == Self.stored)

        let neighbour = ReportBalanceEditor(year: 2025, store: balance.store, isLocked: false) { logged.append($0) }
        #expect(neighbour.setLines([BalanceSheetLine(name: "UBS", amount: 3)], for: .liquidAssets) == .saved)
        #expect(logged.count == 1)
        #expect(storedText(balance).contains(Self.damagedYear))
    }
}

@Suite("Annual report: unreadable year-end figures")
@MainActor
struct UnreadableYearReportTests {

    private func pdfRows(_ report: AnnualReport) -> [[String]] {
        ReportBlockBuilder(report: report, includesJournal: false).build().blocks.compactMap { block -> [String]? in
            if case .row(let row, _) = block.content { return row.cells.map(\.text) }
            return nil
        }
    }

    private func pdfParagraphs(_ report: AnnualReport) -> [String] {
        ReportBlockBuilder(report: report, includesJournal: false).build().blocks.compactMap { block -> String? in
            if case .paragraph(let paragraph) = block.content { return paragraph.text }
            return nil
        }
    }

    /// The two-year scenario with 2026 stored in a shape this version cannot read.
    private func scenarioWithUnreadable2026() throws -> TwoYearScenario {
        try Self.scenario(storing: #"{"liquidAssets":[42225]}"#, as: "2026")
    }

    /// The two-year scenario with `year` stored as `json`.
    static func scenario(storing json: String, as year: String,
                         change: (TwoYearScenario) -> Void = { _ in }) throws -> TwoYearScenario {
        let scenario = TwoYearScenario()
        change(scenario)
        let defaults = scenario.balance.defaults
        let stored = try #require(defaults.data(forKey: BalanceSheetStore.storageKey))
        var members = Dictionary(uniqueKeysWithValues: try #require(JSONObjectSlices.members(of: stored)).map { ($0.key, $0.value) })
        members[year] = Data(json.utf8)
        let joined: Data = try #require(JSONObjectSlices.object(members))
        defaults.set(joined, forKey: BalanceSheetStore.storageKey)
        return scenario
    }

    @Test("the dashboard marks the revenue of the years next to an unreadable year end as incomplete")
    func dashboardRevenueIncomplete() throws {
        let scenario = try Self.scenario(storing: #"{"liquidAssets":"zwölftausend"}"#, as: "2025")
        let figures = ReceivableFigures(
            documents: scenario.invoices, year: 2026, balanceStore: scenario.store, now: TwoYearScenario.generatedAt
        )
        // 2024 has no figures, so 2025's unreadable opening values stand for its end.
        #expect(figures.unreadableYearEnds == [2024, 2025])
        let standings = ThresholdYearStanding.make(
            years: [2026, 2025], transactions: [], receivablesAtYearEnd: figures.atYearEnd,
            unreadableYearEnds: figures.unreadableYearEnds
        )
        #expect(standings.map(\.isIncomplete) == [true, true])

        let readable = TwoYearScenario()
        let readableFigures = ReceivableFigures(
            documents: readable.invoices, year: 2026, balanceStore: readable.store, now: TwoYearScenario.generatedAt
        )
        #expect(readableFigures.unreadableYearEnds.isEmpty)
        #expect(ThresholdYearStanding.make(
            years: [2026, 2025], transactions: [], receivablesAtYearEnd: readableFigures.atYearEnd,
            unreadableYearEnds: readableFigures.unreadableYearEnds
        ).allSatisfy { !$0.isIncomplete })
    }

    @Test("an unreadable opening balance: no private balancing, no difference, the equity on 1 January unreadable")
    func unreadableOpeningEquity() throws {
        // 2026 asks for the difference to be shown as private; 2025 cannot be read.
        let scenario = try Self.scenario(storing: #"{"liquidAssets":"zwölftausend"}"#, as: "2025") {
            $0.updateInputs(of: 2026) { $0.treatDifferenceAsPrivate = true }
        }
        let report = scenario.report(2026)
        #expect(report.openingBalance.isUnreadable && !report.balance.isUnreadable)
        #expect(report.equity.privateBalancingBlocker == .balanceUnreadable)
        #expect(!report.equity.isDifferenceTreatedAsPrivate)
        #expect(report.equity.isUnknown && !report.equity.isReconciled)
        let balancing = (report.privateStatement.withdrawals + report.privateStatement.contributions).filter {
            if case .balancingDifference = $0.source { return true } else { return false }
        }
        #expect(balancing.isEmpty)
        #expect(!report.checks.contains { ["equityReconciled", "equityDifference", "equityDifferenceShownAsPrivate"].contains($0.id) })

        let rows = pdfRows(report)
        #expect(rows.first { $0.first == "Eigenkapital per 01.01.2026" }?.last == "nicht lesbar")
        #expect(rows.first { $0.first == "Eigenkapital per 31.12.2026 (rechnerisch)" }?.last == "nicht lesbar")
        #expect(rows.first { $0.first == "Eigenkapital per 31.12.2026 gemäss Bilanz" }?.last
                == SwissFormat.amount(report.balance.equity))
        #expect(!rows.contains { $0.first == "Differenz" })
        #expect(!rows.contains { $0.contains { $0.contains("Saldo, rechnerisch ermittelt") } })
        #expect(pdfParagraphs(report).contains { $0.hasPrefix("Der Eigenkapitalnachweis ist nicht möglich: Die Bilanzwerte 2025") })
    }

    @Test("an unreadable closing balance: the equity is unreadable in the overview, the balance sheet and the proof")
    func unreadableClosingEquity() throws {
        let report = try scenarioWithUnreadable2026().report(2026)
        #expect(report.equity.privateBalancingBlocker == .balanceUnreadable)
        #expect(report.equity.closingIsUnreadable && !report.equity.openingIsUnreadable)
        let rows = pdfRows(report)
        #expect(rows.first { $0.first == "Eigenkapital per 31.12.2026" }?.last == "nicht lesbar", "the overview")
        #expect(rows.first { $0.first == "Eigenkapital" }?[1] == "nicht lesbar", "the balance sheet")
        #expect(rows.first { $0.first == "Eigenkapital per 31.12.2026 gemäss Bilanz" }?.last == "nicht lesbar")
        // The opening equity is known, and so is what the year explains.
        #expect(rows.first { $0.first == "Eigenkapital per 01.01.2026" }?.last
                == SwissFormat.amount(report.equity.openingEquity))
        #expect(rows.first { $0.first == "Eigenkapital per 31.12.2026 (rechnerisch)" }?.last
                == SwissFormat.amount(report.equity.closingCalculated))
        #expect(!rows.contains { $0.first == "Differenz" })
        #expect(!report.checks.contains { ["equityReconciled", "equityDifference"].contains($0.id) })
    }

    @Test("the balance sheet shows the year as unreadable, an error says why, and no figure counts as not entered")
    func closingYearUnreadable() throws {
        let scenario = try scenarioWithUnreadable2026()
        let report = scenario.report(2026)
        #expect(report.balance.isUnreadable)
        #expect(!report.openingBalance.isUnreadable)
        #expect(report.yearEndLists.isUnreadable)
        let check = try #require(report.checks.first { $0.id == "balanceFiguresUnreadable" })
        #expect(check.kind == .balanceFiguresUnreadable(years: [2026]))
        #expect(check.severity == .error)
        #expect(!report.checks.contains { ["liquidAssetsMissing", "debtsNotEntered"].contains($0.id) })

        // The changes against 31 December are left out, not computed against 0.
        #expect(report.current.receivablesChange == 0)
        #expect(report.current.payablesChange == 0)

        let rows = pdfRows(report)
        let liquid = try #require(rows.first { $0.first == "Flüssige Mittel" && $0.count > 1 })
        #expect(liquid[1] == "nicht lesbar")
        let fixed = try #require(rows.first { $0.first == "Anlagen gemäss Anlageverzeichnis" })
        #expect(fixed[1] != "nicht lesbar", "the asset register is still known")
        #expect(pdfParagraphs(report).contains(ReportBlockBuilder.unreadableNote))
    }

    @Test("the next year's opening column is unreadable too, and its report names the year")
    func openingYearUnreadable() throws {
        let scenario = try scenarioWithUnreadable2026()
        let report = scenario.report(2027)
        #expect(report.openingBalance.isUnreadable)
        #expect(report.checks.first { $0.id == "balanceFiguresUnreadable" }?.kind == .balanceFiguresUnreadable(years: [2026]))
        #expect(pdfParagraphs(report).contains { $0.hasPrefix("Die Bilanzwerte 2026 sind nicht lesbar") })
    }

    @Test("a readable scenario has no unreadable marks")
    func readableScenario() {
        let report = TwoYearScenario().report(2026)
        #expect(!report.balance.isUnreadable && !report.openingBalance.isUnreadable && !report.yearEndLists.isUnreadable)
        #expect(!report.checks.contains { $0.id == "balanceFiguresUnreadable" })
    }
}

@Suite("Closed fiscal years: each entry read on its own")
struct FiscalYearLockSafetyTests {

    private static let stored = #"{"2023":"2024-03-01T09:30:00Z","2024":{"when":"März"},"2025":"2026-02-01T08:00:00.250Z"}"#

    private func seeded() -> IsolatedDefaults {
        let isolated = IsolatedDefaults()
        isolated.defaults.set(Data(Self.stored.utf8), forKey: FiscalYearLock.storageKey)
        return isolated
    }

    private func storedText(_ isolated: IsolatedDefaults) -> String {
        String(decoding: isolated.defaults.data(forKey: FiscalYearLock.storageKey) ?? Data(), as: UTF8.self)
    }

    @Test("an unreadable entry does not open the other years; its year counts as closed without a date")
    func load() {
        let isolated = seeded()
        let lock = FiscalYearLock(defaults: isolated.defaults)
        #expect(lock.closedYears == [2023, 2024, 2025])
        #expect(lock.isClosed(2024) && lock.closedDate(2024) == nil)
        #expect(lock.closedDate(2023) == ISO8601DateFormatter().date(from: "2024-03-01T09:30:00Z"))
        #expect(lock.closedDate(2025) != nil, "fractional seconds are read too")
        #expect(lock.unreadableYears == [2024])
        #expect(storedText(isolated) == Self.stored, "reading never writes")
    }

    @Test("closing another year writes the unreadable entry back unchanged")
    func closeKeepsUnreadable() {
        let isolated = seeded()
        let lock = FiscalYearLock(defaults: isolated.defaults)
        lock.close(2026, context: nil, now: ISO8601DateFormatter().date(from: "2027-01-10T10:00:00Z")!)
        let written = storedText(isolated)
        #expect(written.contains(#""2024":{"when":"März"}"#))
        #expect(written.contains(#""2026":"2027-01-10T10:00:00Z""#))
        let reread = FiscalYearLock(defaults: isolated.defaults)
        #expect(reread.closedYears == [2023, 2024, 2025, 2026])
        #expect(reread.unreadableYears == [2024])
    }

    @Test("an unreadable year can be reopened, which removes only its entry")
    func reopenUnreadable() {
        let isolated = seeded()
        let lock = FiscalYearLock(defaults: isolated.defaults)
        lock.reopen(2024, context: nil)
        #expect(!lock.isClosed(2024))
        let reread = FiscalYearLock(defaults: isolated.defaults)
        #expect(reread.closedYears == [2023, 2025])
        #expect(reread.unreadableYears.isEmpty)
    }

    @Test("a stored value that is not a JSON object is kept aside before the first write")
    func damagedValue() {
        let isolated = IsolatedDefaults()
        let garbage = Data("2025 closed".utf8)
        isolated.defaults.set(garbage, forKey: FiscalYearLock.storageKey)
        let lock = FiscalYearLock(defaults: isolated.defaults)
        #expect(lock.closedYears.isEmpty)
        #expect(isolated.defaults.data(forKey: FiscalYearLock.storageKey) == garbage, "reading never writes")
        lock.close(2025, context: nil)
        #expect(isolated.defaults.data(forKey: FiscalYearLock.damagedValueKey) == garbage)
        #expect(FiscalYearLock(defaults: isolated.defaults).closedYears == [2025])
    }

    /// The report of `year` as the Annual Report tab builds it from `lock`.
    private func report(_ year: Int, lock: FiscalYearLock) -> AnnualReport {
        let scenario = TwoYearScenario()
        return AnnualReportBuilder(
            year: year, bookings: scenario.bookings, assets: scenario.assets, invoices: scenario.invoices,
            balanceStore: scenario.store, identity: scenario.identity,
            closedOn: lock.closedDate(year), isClosed: lock.isClosed(year),
            closedYearsUnreadable: lock.isStoredValueDamaged, generatedAt: TwoYearScenario.generatedAt
        ).build()
    }

    @Test("a year whose entry cannot be read is closed in the report too, without a date")
    func reportOfUnreadableEntry() {
        let isolated = seeded()
        let lock = FiscalYearLock(defaults: isolated.defaults)
        let closed = report(2024, lock: lock)
        #expect(closed.isClosed && closed.closedOn == nil)
        #expect(closed.checks.contains { $0.kind == .yearClosed(nil) && $0.severity == .ok })
        #expect(!closed.checks.contains { ["yearOpen", "yearInProgress", "closedYearsUnreadable"].contains($0.id) })

        let open = report(2026, lock: lock)
        #expect(!open.isClosed && open.closedOn == nil)
        let dated = report(2025, lock: lock)
        #expect(dated.isClosed && dated.closedOn == lock.closedDate(2025))
        #expect(dated.checks.contains { $0.kind == .yearClosed(lock.closedDate(2025)) })
        withExtendedLifetime(isolated) {}
    }

    @Test("a stored value that is not a JSON object: every year reads as open, and the report says why")
    func damagedValueInReport() {
        let isolated = IsolatedDefaults()
        isolated.defaults.set(Data("2025 closed".utf8), forKey: FiscalYearLock.storageKey)
        let lock = FiscalYearLock(defaults: isolated.defaults)
        #expect(lock.isStoredValueDamaged)
        let damaged = report(2025, lock: lock)
        #expect(!damaged.isClosed)
        #expect(damaged.checks.contains { $0.kind == .closedYearsUnreadable && $0.severity == .warning })

        lock.close(2025, context: nil)
        #expect(!lock.isStoredValueDamaged, "the first write starts a new list")
        #expect(!report(2025, lock: lock).checks.contains { $0.id == "closedYearsUnreadable" })
    }

    @Test("the export lists an unreadable closed year with an unreadable date")
    func export() {
        let csv = String(decoding: DataExport.closedYearsCSV([:], unreadable: [2024]), as: UTF8.self)
        #expect(csv.contains("2024;nicht lesbar"))
    }
}

@Suite("Category lists and the invoice being written: unreadable values are kept aside")
struct UnreadableListsAndDraftTests {

    @Test("an unreadable category list is copied aside before the reserved category is saved over it")
    func categories() {
        let isolated = IsolatedDefaults()
        let damaged = Data(#"{"names":["Miete"]}"#.utf8)
        isolated.defaults.set(damaged, forKey: CategoryManager.expenseStorageKey)
        let manager = CategoryManager(defaults: isolated.defaults)
        #expect(manager.expenseCategories == [CategoryDisplay.carExpensesKey])
        #expect(isolated.defaults.data(forKey: CategoryManager.expenseStorageKey + "-unreadable") == damaged)

        // A later start does not replace the copy with the list written since.
        _ = CategoryManager(defaults: isolated.defaults)
        #expect(isolated.defaults.data(forKey: CategoryManager.expenseStorageKey + "-unreadable") == damaged)
        #expect(isolated.defaults.object(forKey: CategoryManager.incomeStorageKey + "-unreadable") == nil)
    }

    @Test("an unreadable invoice draft is copied aside once before the composer can write over it")
    func invoiceDraft() {
        let isolated = IsolatedDefaults()
        let damaged = Data(#"{"number":42}"#.utf8)
        isolated.defaults.set(damaged, forKey: InvoiceFormAutosave.storageKey)
        #expect(InvoiceFormAutosave.load(from: isolated.defaults) == nil)
        #expect(isolated.defaults.data(forKey: InvoiceFormAutosave.unreadableKey) == damaged)
        isolated.defaults.set(Data("{}".utf8), forKey: InvoiceFormAutosave.storageKey)
        #expect(InvoiceFormAutosave.load(from: isolated.defaults) == nil)
        #expect(isolated.defaults.data(forKey: InvoiceFormAutosave.unreadableKey) == damaged)
    }
}
