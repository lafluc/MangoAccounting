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
