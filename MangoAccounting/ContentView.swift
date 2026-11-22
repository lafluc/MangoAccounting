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
    /// The selected tab, plus every visited tab in `TabItem.keepsStateWhenInactive`
    /// kept alive but invisible, inert and hidden from VoiceOver, so its year,
    /// filters and uncommitted input survive a visit to another tab.
    ///
    /// Not every tab can be kept alive yet: a hidden screen's `.toolbar` and
    /// `.searchable` items would pile up in the window toolbar. A screen is
    /// added to `keepsStateWhenInactive` once its toolbar content is wrapped in
    /// `if isActiveTab` (the `\.isActiveTab` environment value set here).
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
        .onAppear { visited.insert(tabManager.selectedTab) }
        .onChange(of: tabManager.selectedTab) { _, tab in
            visited.insert(tab)
            // A kept-alive screen does not set the window title again when it
            // comes back to the front, so set it here.
            if tab.keepsStateWhenInactive { WindowTitle.set(AppLanguage.localized(tab.rawValue)) }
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
    /// Tabs that stay built after the user leaves them. Only screens that add
    /// nothing to the window toolbar while hidden belong here (see
    /// `ContentView.tabStack`).
    var keepsStateWhenInactive: Bool {
        switch self {
        case .dashboard, .annualReport: return true
        default: return false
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
