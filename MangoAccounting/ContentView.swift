// ContentView.swift

import SwiftUI

struct ContentView: View {

    @EnvironmentObject private var tabManager: TabSelectionManager
    // Observed on the view (see MainView) so a new order from the tab-order
    // editor applies at once; it used to be read once when the view appeared.
    @AppStorage("tabOrder") private var tabOrderData: Data = Data()

    /// Tabs opened so far that keep their state while another tab is shown.
    @State private var visited: Set<TabItem> = []

    private var tabOrder: [TabItem] { TabItem.decodeOrder(from: tabOrderData) }

    #if os(macOS)
    /// The selected tab, plus every tab visited so far kept alive but invisible,
    /// inert and hidden from VoiceOver, so its year, filters, selection, scroll
    /// position and uncommitted input survive a visit to another tab.
    ///
    /// A hidden tab must contribute nothing to the window: its toolbar items are
    /// wrapped in `if isActiveTab` (the `\.isActiveTab` environment value set
    /// here), its search field sits in its own content, its keyboard shortcuts
    /// are disabled with the rest of the tab, and its background work waits
    /// until the tab is shown again.
    private var tabStack: some View {
        ZStack {
            ForEach(TabItem.allCases) { tab in
                let isActive = tab == tabManager.selectedTab
                if isActive || (tab.keepsStateWhenInactive && visited.contains(tab)) {
                    tab.view
                        .environment(\.isActiveTab, isActive)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .opacity(isActive ? 1 : 0)
                        .allowsHitTesting(isActive)
                        .disabled(!isActive)
                        .accessibilityHidden(!isActive)
                        .zIndex(isActive ? 1 : 0)
                }
            }
        }
        .onAppear {
            visited.insert(tabManager.selectedTab)
            WindowTitle.set(AppLanguage.localized(tabManager.selectedTab.windowTitleKey))
        }
        .onChange(of: tabManager.selectedTab) { _, tab in
            visited.insert(tab)
            // A kept-alive screen does not set the window title again when it
            // comes back to the front, so set it here.
            WindowTitle.set(AppLanguage.localized(tab.windowTitleKey))
        }
    }
    #endif

    var body: some View {
        Group {
            #if os(macOS)
            // Custom layout for macOS to control tab resizing
            VStack(spacing: 0) {
                CustomTabBar(selectedTab: $tabManager.selectedTab, tabs: tabOrder)
                Divider()

                tabStack
            }
            #else
            // Standard TabView for iOS native look and feel
            TabView(selection: $tabManager.selectedTab) {
                ForEach(tabOrder) { item in
                    item.view
                        .tabItem { Label(LocalizedStringKey(item.rawValue), systemImage: item.systemImage) }
                        .tag(item)
                }
            }
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.background)
    }
}

// MARK: - Active tab

private struct IsActiveTabKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False for a tab that is kept alive behind the selected one. Screens wrap
    /// their toolbar and search field in `if isActiveTab` so a hidden screen
    /// adds nothing to the window toolbar.
    var isActiveTab: Bool {
        get { self[IsActiveTabKey.self] }
        set { self[IsActiveTabKey.self] = newValue }
    }
}

extension TabItem {
    /// Every tab stays built after the user leaves it (see `ContentView.tabStack`).
    var keepsStateWhenInactive: Bool { true }

    /// The catalog key of the window title while this tab is shown: the title
    /// the tab's own screen sets.
    var windowTitleKey: String {
        switch self {
        case .assets: return "Business Assets"
        case .saved: return "Saved Files"
        default: return rawValue
        }
    }
}

#if os(macOS)
enum WindowTitle {
    /// Sets the title of the key window after SwiftUI's own update has run.
    static func set(_ title: String) {
        DispatchQueue.main.async {
            (NSApp.keyWindow ?? NSApp.mainWindow)?.title = title
        }
    }
}
#endif
