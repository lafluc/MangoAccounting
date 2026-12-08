//
//  DashboardPanelTests.swift
//  MangoAccountingTests
//
//  Which Dashboard panels are shown: the stored hidden set, the rows the
//  visible panels form, and the warning row of the revenue-threshold safety net.
//

import Foundation
import Testing
@testable import MangoAccounting

@Suite("Dashboard panel visibility")
struct DashboardPanelVisibilityTests {

    private func isolatedDefaults() -> UserDefaults {
        let name = "MangoDashboardPanelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test("the panels have the stable IDs, one per panel, in two groups")
    func panelsAndIDs() {
        #expect(DashboardPanel.allCases.map(\.id) == [
            "totalIncome", "totalExpense", "result", "openInvoices", "revenueThresholds",
            "resultTrend", "monthlyChart", "expenseCategories", "recentTransactions",
        ])
        #expect(Set(DashboardPanel.allCases.map(\.accessibilityIdentifier)).count == DashboardPanel.allCases.count)
        #expect(DashboardPanel.totalIncome.accessibilityIdentifier == "dashboard.panel.totalIncome")
        #expect(DashboardPanel.panels(in: .summaryCards) == [.totalIncome, .totalExpense, .result])
        #expect(DashboardPanel.panels(in: .panels).count == 6)
    }

    @Test("by default every panel is visible and nothing is stored")
    func defaults() {
        let visibility = DashboardPanelVisibility()
        #expect(visibility.visiblePanels == DashboardPanel.allCases)
        #expect(visibility.isEverythingVisible)
        #expect(!visibility.isEverythingHidden)
        #expect(visibility.storedValue == "")
        #expect(DashboardPanelVisibility(storedValue: "") == visibility)
        #expect(DashboardPanelVisibility.load(from: isolatedDefaults()) == visibility)
    }

    @Test("toggling hides a panel and shows it again, and only that panel")
    func toggling() {
        var visibility = DashboardPanelVisibility()
        visibility.toggle(.resultTrend)
        #expect(!visibility.isVisible(.resultTrend))
        #expect(visibility.visiblePanels.count == DashboardPanel.allCases.count - 1)
        #expect(!visibility.visiblePanels.contains(.resultTrend))
        visibility.setVisible(false, .resultTrend)
        #expect(visibility.hidden == [.resultTrend])
        visibility.toggle(.resultTrend)
        #expect(visibility.isVisible(.resultTrend))
        #expect(visibility.isEverythingVisible)
    }

    @Test("the hidden set survives a round trip through UserDefaults")
    func persistence() {
        let defaults = isolatedDefaults()
        var visibility = DashboardPanelVisibility()
        visibility.setVisible(false, .result)
        visibility.setVisible(false, .openInvoices)
        visibility.save(to: defaults)
        #expect(defaults.string(forKey: DashboardPanelVisibility.storageKey) == "result,openInvoices")
        #expect(DashboardPanelVisibility.load(from: defaults) == visibility)
        // The same set always gives the same string, whatever the order of hiding.
        var other = DashboardPanelVisibility()
        other.setVisible(false, .openInvoices)
        other.setVisible(false, .result)
        #expect(other.storedValue == visibility.storedValue)
    }

    @Test("an ID this version does not know is ignored, a panel added later is visible")
    func unknownIDs() {
        let visibility = DashboardPanelVisibility(storedValue: "somethingNew, resultTrend,,  ,monthlyChart")
        #expect(visibility.hidden == [.resultTrend, .monthlyChart])
        #expect(visibility.storedValue == "resultTrend,monthlyChart")
        #expect(DashboardPanelVisibility(storedValue: "somethingNew").isEverythingVisible)
    }

    @Test("Show All makes every panel visible again")
    func showAll() {
        var visibility = DashboardPanelVisibility(storedValue: "totalIncome,resultTrend,recentTransactions")
        visibility.showAll()
        #expect(visibility.isEverythingVisible)
        #expect(visibility.storedValue == "")
    }

    @Test("with every panel hidden nothing is visible")
    func allHidden() {
        let all = DashboardPanel.allCases.map(\.rawValue).joined(separator: ",")
        let visibility = DashboardPanelVisibility(storedValue: all)
        #expect(visibility.isEverythingHidden)
        #expect(visibility.visiblePanels.isEmpty)
        #expect(DashboardLayout.rows(for: visibility).isEmpty)
        var almost = visibility
        almost.setVisible(true, .recentTransactions)
        #expect(!almost.isEverythingHidden)
    }
}

@Suite("Dashboard layout")
struct DashboardLayoutTests {

    private func rows(hiding hidden: [DashboardPanel]) -> [[DashboardPanel]] {
        var visibility = DashboardPanelVisibility()
        for panel in hidden { visibility.setVisible(false, panel) }
        return DashboardLayout.rows(for: visibility)
    }

    @Test("with everything visible the rows are the Dashboard's usual ones")
    func everything() {
        #expect(rows(hiding: []) == [
            [.totalIncome, .totalExpense, .result],
            [.openInvoices, .revenueThresholds],
            [.resultTrend],
            [.monthlyChart, .expenseCategories],
            [.recentTransactions],
        ])
    }

    @Test("the summary cards that remain share their row; a hidden partner leaves the other alone in its row")
    func reflow() {
        let hidden: [DashboardPanel] = [.totalExpense, .result, .openInvoices, .monthlyChart]
        #expect(rows(hiding: hidden) == [
            [.totalIncome], [.revenueThresholds], [.resultTrend], [.expenseCategories], [.recentTransactions],
        ])
    }

    @Test("a row without any visible panel is dropped, so no gap is left")
    func noEmptyRows() {
        let result = rows(hiding: [.totalIncome, .totalExpense, .result, .openInvoices, .revenueThresholds])
        #expect(result == [[.resultTrend], [.monthlyChart, .expenseCategories], [.recentTransactions]])
        #expect(!result.contains { $0.isEmpty })
    }

    @Test("every visible panel is in exactly one row")
    func complete() {
        let hidden: [DashboardPanel] = [.result, .resultTrend]
        let flat = rows(hiding: hidden).flatMap { $0 }
        #expect(Set(flat).count == flat.count)
        #expect(Set(flat) == Set(DashboardPanel.allCases).subtracting(hidden))
    }
}

@Suite("Threshold safety net")
struct ThresholdSafetyNetTests {

    private let year = 2026

    private func standings(_ current: Double, previous: Double = 0) -> [ThresholdYearStanding] {
        [ThresholdYearStanding(year: year, revenue: current), ThresholdYearStanding(year: year - 1, revenue: previous)]
    }

    private var hiddenPanel: DashboardPanelVisibility {
        var visibility = DashboardPanelVisibility()
        visibility.setVisible(false, .revenueThresholds)
        return visibility
    }

    @Test("a threshold that is only approached gives no warning")
    func approaching() {
        #expect(ThresholdSafetyNet.warnings(for: standings(99_999.99, previous: 99_999.99), visibility: hiddenPanel).isEmpty)
        // Just under CHF 500'000: only the CHF 100'000 thresholds are reached.
        let warnings = ThresholdSafetyNet.warnings(for: standings(1, previous: 499_999.99), visibility: hiddenPanel)
        #expect(warnings.map(\.threshold) == [.vatLiability, .commercialRegister])
        #expect(ThresholdSafetyNet.warnings(for: standings(0), visibility: hiddenPanel).isEmpty)
    }

    @Test("reaching CHF 100'000 warns about the VAT registration and the commercial register")
    func reachedExactly() {
        let warnings = ThresholdSafetyNet.warnings(for: standings(100_000), visibility: hiddenPanel)
        #expect(warnings.map(\.threshold) == [.vatLiability, .commercialRegister])
        #expect(warnings.allSatisfy { $0.years == [year] })
    }

    @Test("CHF 500'000 adds full bookkeeping, and each threshold names the years that reach it")
    func exceeded() {
        let warnings = ThresholdSafetyNet.warnings(for: standings(120_000, previous: 600_000), visibility: hiddenPanel)
        #expect(warnings.map(\.threshold) == [.vatLiability, .commercialRegister, .fullBookkeeping])
        #expect(warnings[0].years == [year - 1, year])
        #expect(warnings[2].years == [year - 1])
    }

    @Test("a year the panel does not display is not looked at: only the given standings count")
    func onlyDisplayedYears() {
        let warnings = ThresholdSafetyNet.warnings(
            for: [ThresholdYearStanding(year: year, revenue: 10)], visibility: hiddenPanel
        )
        #expect(warnings.isEmpty)
    }

    @Test("there is no warning while the panel is visible")
    func panelVisible() {
        let standings = standings(700_000)
        #expect(ThresholdSafetyNet.warnings(for: standings, visibility: DashboardPanelVisibility()).isEmpty)
        #expect(!ThresholdSafetyNet.warnings(for: standings, visibility: hiddenPanel).isEmpty)
    }

    @Test("the warning agrees with the panel's own reached years, through the same rounding")
    func sameAsPanel() {
        let standings = standings(99_999.996, previous: 100_000)
        for threshold in RevenueThreshold.allCases {
            let panelYears = standings.filter { threshold.isReached(by: $0.revenue) }.map(\.year).sorted()
            #expect(ThresholdSafetyNet.reachedYears(of: threshold, in: standings) == panelYears)
        }
        // 99'999.996 rounds to CHF 100'000.00 and counts as reached, as in the panel.
        #expect(ThresholdSafetyNet.warnings(for: standings, visibility: hiddenPanel).first?.years == [year - 1, year])
    }
}
