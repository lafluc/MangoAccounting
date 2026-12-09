// DashboardPanelViews.swift
//
// The views around the Dashboard's show/hide switches: the list of switches
// (one view, used by the Customize popover and by Settings), the Customize
// button, the note shown when every panel is hidden, the warning row of the
// threshold safety net, and the context menu of a panel. They all read and
// write the one stored value of `DashboardPanelVisibility`.

import SwiftUI

// MARK: - The list of switches

/// One switch per Dashboard panel, grouped as summary cards and panels, and a
/// Show All button. It reads and writes the stored hidden set itself, so the
/// Dashboard updates at once wherever the list is shown.
///
/// It gives rows without a container: put it in a `Form` section or in a
/// stack.
struct DashboardPanelToggles: View {
    @AppStorage private var storedValue: String

    /// `defaults` is the app's own except in tests and snapshots.
    init(defaults: UserDefaults = .standard) {
        _storedValue = AppStorage(wrappedValue: "", DashboardPanelVisibility.storageKey, store: defaults)
    }

    /// Width of the icon column in points, enough for the widest panel symbol.
    static let iconColumnWidth: CGFloat = 28

    private var visibility: DashboardPanelVisibility { DashboardPanelVisibility(storedValue: storedValue) }

    private func isOn(_ panel: DashboardPanel) -> Binding<Bool> {
        Binding(
            get: { visibility.isVisible(panel) },
            set: { shown in
                var updated = visibility
                updated.setVisible(shown, panel)
                storedValue = updated.storedValue
            }
        )
    }

    var body: some View {
        ForEach(DashboardPanel.Group.allCases) { group in
            Text(group.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(DashboardPanel.panels(in: group)) { panel in
                HStack(spacing: 8) {
                    // A fixed icon column keeps the names aligned. It must be at
                    // least as wide as the widest symbol, or that symbol pushes
                    // its name to the right.
                    // The icon and the visible name only repeat what the
                    // switch says, so VoiceOver reads one element per row: the
                    // switch, named after the panel.
                    Image(systemName: panel.systemImage)
                        .frame(width: Self.iconColumnWidth, alignment: .center)
                        .accessibilityHidden(true)
                    Text(panel.title)
                        .accessibilityHidden(true)
                    Spacer(minLength: 8)
                    Toggle(isOn: isOn(panel)) { Text(panel.title) }
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .help(Text("Show or hide this panel on the Dashboard"))
                        .accessibilityIdentifier("dashboard.toggle.\(panel.rawValue)")
                }
            }
        }
        Button("Show All") { storedValue = "" }
            .disabled(visibility.isEverythingVisible)
            .help(Text("Show every Dashboard panel"))
            .accessibilityIdentifier("dashboard.showAll")
    }
}

/// The Dashboard section of Settings.
struct DashboardSettingsSection: View {
    var defaults: UserDefaults = .standard

    var body: some View {
        Section {
            DashboardPanelToggles(defaults: defaults)
        } header: {
            Text("Dashboard")
        } footer: {
            Text("Choose which panels the Dashboard shows. The Customize button on the Dashboard changes the same setting.")
        }
    }
}

// MARK: - Customize button

/// The content of the Customize popover.
struct DashboardCustomizeList: View {
    var defaults: UserDefaults = .standard

    /// Wide enough for the longest panel name in German and Oberfränkisch
    /// ("Einnahmen und Ausgaben nach Monat") next to the icon and the switch.
    static let width: CGFloat = 420

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Customize Dashboard").font(.headline)
                .accessibilityAddTraits(.isHeader)
            DashboardPanelToggles(defaults: defaults)
        }
        .padding(16)
        .frame(width: Self.width)
    }
}

/// The toolbar button that opens the Customize popover.
struct DashboardCustomizeButton: View {
    var defaults: UserDefaults = .standard
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Label("Customize Dashboard", systemImage: "slider.horizontal.3")
        }
        .help(Text("Choose which panels the Dashboard shows"))
        .accessibilityIdentifier("dashboard.customize")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            DashboardCustomizeList(defaults: defaults)
        }
    }
}

// MARK: - Panel menu, empty state, safety net

extension View {
    /// The context menu every Dashboard panel has.
    func dashboardPanelMenu(hide: @escaping () -> Void) -> some View {
        contextMenu {
            Button(action: hide) { Label("Hide Panel", systemImage: "eye.slash") }
        }
    }
}

/// Shown instead of the panels when every panel is hidden.
struct DashboardAllHiddenNote: View {
    let showAll: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            EmptyNote("All Dashboard panels are hidden.", systemImage: "eye.slash", minHeight: 40)
            Button("Show All Panels", action: showAll)
                .buttonStyle(.bordered)
                .help(Text("Show every Dashboard panel"))
                .accessibilityIdentifier("dashboard.showAllPanels")
        }
        .frame(maxWidth: .infinity, minHeight: 280)
        .accessibilityIdentifier("dashboard.allHidden")
    }
}

/// One slim row that says which revenue threshold is reached, and for which
/// year, while the Revenue thresholds panel is hidden.
struct ThresholdSafetyNetRow: View {
    let warnings: [ThresholdSafetyNet.Warning]
    let showPanel: () -> Void

    private var message: Text {
        let reached = warnings.enumerated().reduce(Text(verbatim: "")) { text, element in
            let years = element.element.years.map(FiscalCalendar.yearText).joined(separator: ", ")
            return text
                + Text(verbatim: element.offset == 0 ? " " : "; ")
                + Text(element.element.threshold.label)
                + Text(verbatim: " (\(years))")
        }
        return Text("Revenue threshold reached:") + reached
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            message
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Show Panel", action: showPanel)
                .controlSize(.small)
                .help(Text("Show the Revenue thresholds panel"))
                .accessibilityIdentifier("dashboard.showThresholdsPanel")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.4), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboard.thresholdWarning")
    }
}
