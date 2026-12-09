//
//  DashboardPanelSnapshots.swift
//  MangoAccountingTests
//
//  The screens of the Dashboard's show/hide switches, for ScreenSnapshotTests:
//  the Dashboard with panels hidden, with all hidden, the list of switches (the
//  popover itself may not render offscreen, so its content is rendered), the
//  Settings section, and the safety-net row.
//

import SwiftUI
@testable import MangoAccounting

@MainActor
enum DashboardPanelSnapshots {

    /// Defaults of their own that hold `hidden`, never the app's.
    private static func defaults(hidden: [DashboardPanel]) -> UserDefaults {
        let name = "MangoDashboardPanelSnapshots"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        var visibility = DashboardPanelVisibility()
        for panel in hidden { visibility.setVisible(false, panel) }
        visibility.save(to: defaults)
        return defaults
    }

    private static func dashboard(hidden: [DashboardPanel]) -> AnyView {
        let balanceDefaults = UserDefaults(suiteName: "MangoDashboardSnapshots")!
        balanceDefaults.removePersistentDomain(forName: "MangoDashboardSnapshots")
        return AnyView(NavigationStack {
            DashboardView(
                store: ArchiveSnapshotSupport.store, balanceStore: BalanceSheetStore(defaults: balanceDefaults),
                panelDefaults: defaults(hidden: hidden)
            )
        })
    }

    private static let someHidden: [DashboardPanel] = [.totalExpense, .result, .openInvoices, .monthlyChart]

    static let screens: [ScreenSnapshotTests.Screen] = [
        // One summary card alone in its row; the thresholds and the expense
        // categories each alone in a row whose partner is hidden.
        .init(name: "dashboard-panels-hidden", size: CGSize(width: 1280, height: 1100)) { _ in
            dashboard(hidden: someHidden)
        },
        .init(name: "dashboard-panels-all-hidden", size: CGSize(width: 1280, height: 600)) { _ in
            dashboard(hidden: DashboardPanel.allCases)
        },
        .init(name: "dashboard-customize-list", size: CGSize(width: DashboardCustomizeList.width, height: 520)) { _ in
            AnyView(DashboardCustomizeList(defaults: defaults(hidden: someHidden)))
        },
        .init(name: "settings-dashboard-section", size: CGSize(width: 680, height: 640)) { _ in
            AnyView(Form { DashboardSettingsSection(defaults: defaults(hidden: someHidden)) }.formStyle(.grouped))
        },
        .init(name: "dashboard-safety-net-row", size: CGSize(width: 1000, height: 120)) { _ in
            let year = FiscalCalendar.year(of: .now)
            return AnyView(VStack {
                ThresholdSafetyNetRow(
                    warnings: ThresholdSafetyNet.warnings(for: [
                        ThresholdYearStanding(year: year, revenue: 120_000),
                        ThresholdYearStanding(year: year - 1, revenue: 530_000),
                    ]),
                    showPanel: {}
                )
                .padding(24)
                Spacer()
            })
        },
    ]
}
