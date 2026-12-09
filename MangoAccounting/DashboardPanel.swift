// DashboardPanel.swift
//
// Which panels the Dashboard shows. Every panel has a stable string ID; the
// panels the user hides are stored as one comma-separated string under one
// UserDefaults key, like the tab order, and not in the ledger. Storing the
// hidden set (not the shown set) means a panel added in a later version is
// shown by default, and an ID this version does not know is ignored.
//
// Pure logic, so it is tested without a view.

import Foundation
import SwiftUI

/// One block of the Dashboard that can be shown or hidden on its own. The
/// timeframe chips are not a panel.
enum DashboardPanel: String, CaseIterable, Identifiable, Hashable {
    // The raw values are the stored IDs: never rename one.
    case totalIncome
    case totalExpense
    case result
    case openInvoices
    case revenueThresholds
    case resultTrend
    case monthlyChart
    case expenseCategories
    case recentTransactions

    var id: String { rawValue }

    enum Group: CaseIterable, Identifiable {
        case summaryCards
        case panels

        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .summaryCards: return "Summary cards"
            case .panels: return "Panels"
            }
        }
    }

    var group: Group {
        switch self {
        case .totalIncome, .totalExpense, .result: return .summaryCards
        default: return .panels
        }
    }

    /// The name shown in the lists of panels; the same words as the panel's
    /// own heading.
    var title: LocalizedStringKey {
        switch self {
        case .totalIncome: return "Total income"
        case .totalExpense: return "Total expenses"
        case .result: return "Result before depreciation"
        case .openInvoices: return "Open invoices"
        case .revenueThresholds: return "Revenue thresholds"
        case .resultTrend: return "Result trend"
        case .monthlyChart: return "Income and expenses by month"
        case .expenseCategories: return "Expenses by category"
        case .recentTransactions: return "Recent transactions"
        }
    }

    var systemImage: String {
        switch self {
        case .totalIncome: return "arrow.down.circle"
        case .totalExpense: return "arrow.up.circle"
        case .result: return "plusminus.circle"
        case .openInvoices: return "tray.full"
        case .revenueThresholds: return "gauge.with.dots.needle.33percent"
        case .resultTrend: return "chart.line.uptrend.xyaxis"
        case .monthlyChart: return "chart.bar"
        case .expenseCategories: return "chart.pie"
        case .recentTransactions: return "list.bullet"
        }
    }

    var accessibilityIdentifier: String { "dashboard.panel.\(rawValue)" }

    static func panels(in group: Group) -> [DashboardPanel] {
        allCases.filter { $0.group == group }
    }
}

/// The set of hidden panels and how it is stored.
struct DashboardPanelVisibility: Equatable {
    /// The UserDefaults / @AppStorage key of `storedValue`.
    static let storageKey = "dashboardHiddenPanels"

    private(set) var hidden: Set<DashboardPanel> = []

    init() {}

    /// Reads a stored value: IDs separated by commas. Anything that is not
    /// the ID of a panel of this version is ignored.
    init(storedValue: String) {
        hidden = Set(
            storedValue.split(separator: ",")
                .compactMap { DashboardPanel(rawValue: $0.trimmingCharacters(in: .whitespaces)) }
        )
    }

    /// The hidden IDs in the order of `DashboardPanel.allCases`, so the same
    /// set always gives the same string.
    var storedValue: String {
        DashboardPanel.allCases.filter(hidden.contains).map(\.rawValue).joined(separator: ",")
    }

    func isVisible(_ panel: DashboardPanel) -> Bool { !hidden.contains(panel) }

    var visiblePanels: [DashboardPanel] { DashboardPanel.allCases.filter(isVisible) }

    var isEverythingVisible: Bool { hidden.isEmpty }

    var isEverythingHidden: Bool { hidden.count == DashboardPanel.allCases.count }

    mutating func setVisible(_ visible: Bool, _ panel: DashboardPanel) {
        if visible { hidden.remove(panel) } else { hidden.insert(panel) }
    }

    mutating func toggle(_ panel: DashboardPanel) {
        setVisible(!isVisible(panel), panel)
    }

    mutating func showAll() { hidden = [] }

    // MARK: Storage

    static func load(from defaults: UserDefaults = .standard) -> DashboardPanelVisibility {
        DashboardPanelVisibility(storedValue: defaults.string(forKey: storageKey) ?? "")
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(storedValue, forKey: Self.storageKey)
    }
}

/// How the visible panels are arranged: a list of rows, each with one to
/// three panels that share the row's width equally.
enum DashboardLayout {

    /// The rows the Dashboard is built from, top to bottom. A row keeps the
    /// panels of its slot that are visible and disappears when none is, so a
    /// hidden panel leaves no gap: a panel whose partner is hidden is alone
    /// in its row and takes the whole width.
    static let slots: [[DashboardPanel]] = [
        [.totalIncome, .totalExpense, .result],
        [.openInvoices, .revenueThresholds],
        [.resultTrend],
        [.monthlyChart, .expenseCategories],
        [.recentTransactions],
    ]

    static func rows(for visibility: DashboardPanelVisibility) -> [[DashboardPanel]] {
        slots.map { $0.filter(visibility.isVisible) }.filter { !$0.isEmpty }
    }
}

/// The warning row shown at the top of the Dashboard when the Revenue
/// thresholds panel is hidden but a threshold is reached.
enum ThresholdSafetyNet {

    struct Warning: Equatable, Identifiable {
        var threshold: RevenueThreshold
        /// The years, oldest first, in which the revenue reaches the threshold.
        var years: [Int]
        var id: String { threshold.id }
    }

    /// The fiscal years among `standings` whose revenue reaches `threshold`,
    /// none when the threshold does not apply to the business
    /// (`RevenueThreshold.applicable`). The Revenue thresholds panel marks a
    /// threshold with exactly these years, so the panel and the warning
    /// cannot disagree.
    static func reachedYears(
        of threshold: RevenueThreshold, in standings: [ThresholdYearStanding], isVATRegistered: Bool = false
    ) -> [Int] {
        guard RevenueThreshold.applicable(isVATRegistered: isVATRegistered).contains(threshold) else { return [] }
        return standings.filter { $0.isReached(threshold) }.map(\.year).sorted()
    }

    /// The thresholds reached in a year that the panel would display, lowest
    /// first. A threshold that is only approached gives no warning.
    static func warnings(for standings: [ThresholdYearStanding], isVATRegistered: Bool = false) -> [Warning] {
        RevenueThreshold.allCases.compactMap { threshold in
            let years = reachedYears(of: threshold, in: standings, isVATRegistered: isVATRegistered)
            return years.isEmpty ? nil : Warning(threshold: threshold, years: years)
        }
    }

    /// The warnings to show: none while the panel itself is visible.
    static func warnings(
        for standings: [ThresholdYearStanding], visibility: DashboardPanelVisibility, isVATRegistered: Bool = false
    ) -> [Warning] {
        visibility.isVisible(.revenueThresholds) ? [] : warnings(for: standings, isVATRegistered: isVATRegistered)
    }
}
