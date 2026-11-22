// ContentView.swift

import SwiftUI

struct ContentView: View {

    @EnvironmentObject private var tabManager: TabSelectionManager
    // Observed on the view (see MainView) so a new order from the tab-order
    // editor applies at once; it used to be read once when the view appeared.
    @AppStorage("tabOrder") private var tabOrderData: Data = Data()

    private var tabOrder: [TabItem] { TabItem.decodeOrder(from: tabOrderData) }

    var body: some View {
        Group {
            #if os(macOS)
            // Custom layout for macOS to control tab resizing
            VStack(spacing: 0) {
                CustomTabBar(selectedTab: $tabManager.selectedTab, tabs: tabOrder)
                Divider()

                // Only the selected tab is built. SwiftUI offers no way to keep
                // the other tabs alive without their toolbar items piling up in
                // the window toolbar (tried: a ZStack of all tabs, a TabView,
                // retained hosting controllers), so a tab starts afresh when
                // revisited; what must survive, such as the invoice draft, is
                // persisted by the screen that owns it.
                tabManager.selectedTab.view
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
