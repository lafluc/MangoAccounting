//
//  FollowingYearTests.swift
//  MangoAccountingTests
//
//  31 December of a year is where the following year starts: its year-end
//  figures and its open invoices are the following year's opening figures.
//  A closed year is therefore also changed by its previous year's year-end,
//  and the checks treat it so: the archive's closed-year warnings and the
//  year-end editor. The probes repeat what the review found with 2025 open
//  and 2026 closed.
//

import Foundation
import Testing
@testable import MangoAccounting

@Suite("The following year starts from the year-end")
struct FollowingYearTests {

    private let day = ReportTestSupport.day
    private let now = ReportTestSupport.day(2026, 12, 8)
    private let only2026Closed: (Int) -> Bool = { $0 == 2026 }

    @Test("an archive change at 31 December 2025 also changes closed 2026")
    func receivableYears() throws {
        let scenario = TwoYearScenario()
        // RE-2025-1: issued 10.11.2025, paid 15.01.2026, so open on 31.12.2025.
        let invoice = try #require(scenario.invoices.first { $0.number == "RE-2025-1" })
        #expect(SavedDocument.receivableYearsChanged(from: invoice, to: nil, now: now) == [2025, 2026])
        #expect(ReceivableImpact.closedYearsChanged(from: invoice, to: nil, isClosed: only2026Closed, now: now) == [2026])
        let paidInDecember = invoice.afterPayment(on: day(2025, 12, 20), amount: 3_000)
        #expect(ReceivableImpact.closedYearsChanged(
            from: invoice, to: paidInDecember, isClosed: only2026Closed, now: now
        ) == [2026])

        // The probe: deleting the invoice changes the revenue of closed 2026.
        let before = scenario.report(2026).revenue
        scenario.invoices.removeAll { $0.number == "RE-2025-1" }
        #expect(scenario.report(2026).revenue != before)
    }

    @Test("a year that has not started is not named")
    func noFutureYear() {
        let invoice = ReportTestSupport.invoice("RE-2026-9", total: 500, issued: day(2026, 3, 1))
        let paid = invoice.afterPayment(on: day(2026, 4, 1), amount: 500)
        #expect(SavedDocument.receivableYearsChanged(from: invoice, to: paid, now: now) == [2026])
    }

    // MARK: The year-end editor

    @Test("the figures on 31 December 2025 are locked while 2026 is closed; the rest of 2025 is not")
    func editorLock() {
        let scenario = TwoYearScenario()
        let closedResult = scenario.report(2026).current.result
        let editor = ReportBalanceEditor(year: 2025, store: scenario.store, isLocked: false, isFollowingYearClosed: true)

        // The probe: payables of 2'400 on 31.12.2025 changed the result of closed 2026.
        let payables = [BalanceSheetLine(name: "Druckerei", amount: 2_400)]
        #expect(editor.lock(for: .payables) == .lockedByFollowingYear)
        #expect(editor.setLines(payables, for: .payables) == .lockedByFollowingYear)
        #expect(editor.clearFigure(.liquidAssets) == .lockedByFollowingYear)
        #expect(scenario.report(2026).current.result == closedResult)

        // 2025's own opening values, its goods taken privately and its equity switch stay editable.
        #expect(editor.lock(for: .liquidAssets, opening: true) == nil)
        #expect(editor.setLines([BalanceSheetLine(name: "UBS", amount: 10_000)], for: .liquidAssets, opening: true) == .saved)
        #expect(editor.setLines([BalanceSheetLine(name: "Rahmen", amount: 150)], for: .ownGoodsUse) == .saved)
        #expect(editor.setTreatsDifferenceAsPrivate(true) == .saved)
        #expect(scenario.report(2026).current.result == closedResult)

        // With 2026 open the same change goes through, and 2026 follows it.
        let open = ReportBalanceEditor(year: 2025, store: scenario.store, isLocked: false)
        #expect(open.setLines(payables, for: .payables) == .saved)
        #expect(scenario.report(2026).current.result != closedResult)
    }

    @Test("a first figure on 31 December 2025 cannot switch closed 2026 away from its own opening values")
    func openingValuesSwitch() {
        let scenario = TwoYearScenario()
        scenario.store.set(BalanceSheetInputs(openingLiquidAssets: 10_000, openingLiabilities: 5_000), for: 2025)
        scenario.updateInputs(of: 2026) { inputs in
            inputs.openingLiquidAssets = 12_605
            inputs.openingLiabilities = 25_000
            inputs.openingPayables = 400
            inputs.openingOtherReceivables = 250
        }
        #expect(scenario.store.usesOpeningValues(for: 2026))
        let closedResult = scenario.report(2026).current.result

        let editor = ReportBalanceEditor(year: 2025, store: scenario.store, isLocked: false, isFollowingYearClosed: true)
        #expect(editor.setLines([BalanceSheetLine(name: "UBS", amount: 12_605)], for: .liquidAssets) == .lockedByFollowingYear)
        #expect(scenario.store.usesOpeningValues(for: 2026))
        #expect(scenario.report(2026).current.result == closedResult)
    }

    @Test("a closed year itself stays refused, as before")
    func closedYear() {
        let scenario = TwoYearScenario()
        let editor = ReportBalanceEditor(year: 2025, store: scenario.store, isLocked: true, isFollowingYearClosed: true)
        #expect(editor.lock(for: .payables) == .refused)
        #expect(editor.setLines([], for: .payables, opening: true) == .refused)
    }
}

/// The other direction: a closed year without year-end figures of its own
/// ends on the following year's opening values, and its revenue counts the
/// receivables among them.
@Suite("A closed year ends on the following year's opening receivables")
struct PreviousYearTests {

    private let day = ReportTestSupport.day
    private let customer = [BalanceSheetLine(name: "Kunde AG", amount: 3_000, kind: .customer)]

    private func income(_ date: Date, _ amount: Double) -> ReportTransaction {
        ReportTransaction(
            id: UUID().uuidString, date: date, voucherNumber: 1, kind: .income,
            category: "Dienstleistungsertrag", text: "Projekt", counterparty: "", amount: amount,
            currencyCode: "CHF", originalAmount: nil, kilometres: 0, tripDetails: "", hasReceipt: true
        )
    }

    /// 2025 without year-end figures; 2026 starts from its own opening values.
    private func scenario() -> IsolatedBalanceStore {
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(openingLiquidAssets: 5_000, openingLiabilities: 1_000), for: 2026)
        return balance
    }

    private func revenue2025(_ balance: IsolatedBalanceStore) -> Double {
        let bookings = [income(day(2025, 3, 1), 10_000), income(day(2026, 3, 1), 4_000)]
        return AnnualReportBuilder(
            year: 2025, bookings: bookings, assets: [], invoices: [], balanceStore: balance.store,
            identity: ReportIdentity(ownerName: "Test"), isClosed: true
        ).build().revenue
    }

    @Test("the receivables on 1 January 2026 are locked while 2025 is closed; the other figures of 2026 are not")
    func lock() {
        let balance = scenario()
        #expect(balance.store.usesOpeningValues(for: 2026))
        #expect(revenue2025(balance) == 10_000)
        let editor = ReportBalanceEditor(year: 2026, store: balance.store, isLocked: false, isPreviousYearClosed: true)

        // Without the lock, CHF 3'000 of opening customer receivables raised closed 2025's revenue to 13'000.
        #expect(editor.lock(for: .otherReceivables, opening: true) == .lockedByPreviousYear)
        #expect(editor.setLines(customer, for: .otherReceivables, opening: true) == .lockedByPreviousYear)
        #expect(editor.clearFigure(.otherReceivables, opening: true) == .lockedByPreviousYear)
        #expect(revenue2025(balance) == 10_000)

        // No other opening value, and no figure of 2026 itself, enters a figure of 2025.
        #expect(editor.lock(for: .liquidAssets, opening: true) == nil)
        #expect(editor.setLines([BalanceSheetLine(name: "UBS", amount: 6_000)], for: .liquidAssets, opening: true) == .saved)
        #expect(editor.setLines([BalanceSheetLine(name: "Bank", amount: 2_000)], for: .liabilities, opening: true) == .saved)
        #expect(editor.setLines(customer, for: .otherReceivables) == .saved)
        #expect(editor.setLines([BalanceSheetLine(name: "Rahmen", amount: 150)], for: .ownGoodsUse) == .saved)
        #expect(balance.store.usesOpeningValues(for: 2026))
        #expect(revenue2025(balance) == 10_000)

        // With 2025 open the same change goes through, and 2025's revenue follows it.
        let open = ReportBalanceEditor(year: 2026, store: balance.store, isLocked: false)
        #expect(open.setLines(customer, for: .otherReceivables, opening: true) == .saved)
        #expect(revenue2025(balance) == 13_000)
    }

    @Test("no lock when the closed year has year-end figures of its own")
    func ownFigures() {
        let scenario = TwoYearScenario()
        #expect(!scenario.store.usesOpeningValues(for: 2026))
        let editor = ReportBalanceEditor(year: 2026, store: scenario.store, isLocked: false, isPreviousYearClosed: true)
        #expect(editor.lock(for: .otherReceivables, opening: true) == nil)
        let closedRevenue = scenario.report(2025).revenue
        #expect(editor.setLines(customer, for: .otherReceivables, opening: true) == .saved)
        #expect(scenario.report(2025).revenue == closedRevenue)
    }

    @Test("an unreadable year waits for a closed year that its figures stand for")
    func startOverGate() {
        let balance = IsolatedBalanceStore()
        balance.defaults.set(
            Data(#"{"2026":{"openingOtherReceivables":"dreitausend"}}"#.utf8), forKey: BalanceSheetStore.storageKey
        )
        let store = balance.store
        #expect(store.isUnreadable(2026) && store.usesOpeningValues(for: 2026))
        #expect(store.yearsBlockingStartOver(of: 2026, isClosed: { _ in false }).isEmpty)
        // Closed 2025 ends on 2026's opening values, closed 2027 starts from its year-end figures.
        #expect(store.yearsBlockingStartOver(of: 2026, isClosed: { $0 == 2025 }) == [2025])
        #expect(store.yearsBlockingStartOver(of: 2026, isClosed: { $0 == 2027 }) == [2027])
        #expect(store.yearsBlockingStartOver(of: 2026, isClosed: { $0 != 2024 }) == [2025, 2026, 2027])
        #expect(store.yearsBlockingStartOver(of: 2026, isClosed: { $0 == 2024 }).isEmpty)

        // The editor of 2026 names the year to reopen, and the report offers no start-over.
        let editor = ReportBalanceEditor(year: 2026, store: store, isLocked: false, isPreviousYearClosed: true)
        #expect(editor.yearsBlockingStartOver == [2025])
        var builder = AnnualReportBuilder(
            year: 2026, bookings: [], assets: [], invoices: [], balanceStore: store,
            identity: ReportIdentity(ownerName: "Test"), isClosed: false
        )
        builder.closedYears = [2025]
        #expect(builder.build().checks.first { $0.id == "balanceFiguresUnreadable" }?.action == nil)
        builder.closedYears = []
        #expect(builder.build().checks.first { $0.id == "balanceFiguresUnreadable" }?.action == .startOver(years: [2026]))

        // Once 2025 has year-end figures of its own, 2026's opening values stand for nothing in it.
        var withFigures = store.contents()
        withFigures.years["2025"] = BalanceSheetInputs(liquidAssets: 800)
        balance.defaults.set(BalanceSheetStore.encode(withFigures), forKey: BalanceSheetStore.storageKey)
        #expect(!store.usesOpeningValues(for: 2026))
        #expect(store.yearsBlockingStartOver(of: 2026, isClosed: { $0 == 2025 }).isEmpty)
    }
}
