//
//  MangoAccounting.swift
//  MangoAccounting
//
//  Created by Luc Lafrenaye on 14.08.2025.
//

import SwiftUI

@main
struct MangoAccountingApp: App {
    @StateObject private var persistenceController = PersistenceController.shared
    // Owned here rather than by the window's content so the menu commands and
    // the Settings window reach the same tab selection, and so rebuilding the
    // content (a language change) keeps the selected tab.
    @StateObject private var tabManager = TabSelectionManager()

    init() {
        AppAppearance.migrateLegacyDefault()
    }

    /// The app's one window, with the recovery screen or the tabs.
    @ViewBuilder private var mainContent: some View {
        // If the store could not be opened, show a recovery screen rather
        // than launching into an app whose data is missing.
        if persistenceController.loadFailure == nil {
            MainView()
                .environment(\.managedObjectContext, persistenceController.container.viewContext)
                .environmentObject(tabManager)
                .frame(minWidth: AppWindow.minimumSize.width, minHeight: AppWindow.minimumSize.height)
        } else {
            StoreRecoveryView(controller: persistenceController)
        }
    }

    var body: some Scene {
        #if os(macOS)
        // A single-window scene with an id: it is listed in the Window menu, and
        // the File commands can bring it back with openWindow after Cmd-W. (A
        // WindowGroup without "New Window" would leave no way back but the Dock,
        // and a second window would mirror the first one's tab selection.)
        Window("MangoAccounting", id: AppWindow.mainID) {
            mainContent
        }
        .defaultSize(width: AppWindow.defaultSize.width, height: AppWindow.defaultSize.height)
        .commands {
            AppCommands(tabManager: tabManager, isEnabled: persistenceController.loadFailure == nil)
        }
        #else
        WindowGroup {
            mainContent
        }
        .defaultSize(width: AppWindow.defaultSize.width, height: AppWindow.defaultSize.height)
        .commands {
            AppCommands(tabManager: tabManager, isEnabled: persistenceController.loadFailure == nil)
        }
        #endif

        #if os(macOS)
        // Cmd-, opens the same screen as the Settings tab.
        Settings {
            if persistenceController.loadFailure == nil {
                NavigationStack { SettingsView(handlesMenuCommands: false) }
                    .appEnvironment()
                    .environment(\.managedObjectContext, persistenceController.container.viewContext)
                    .environmentObject(tabManager)
                    .frame(minWidth: 560, idealWidth: 640, minHeight: 520, idealHeight: 720)
            }
        }
        #endif
    }
}

/// Window sizes, in points.
enum AppWindow {
    static let mainID = "main"
    /// Below this the seven-tab bar and the two-column screens no longer fit.
    static let minimumSize = CGSize(width: 900, height: 600)
    static let defaultSize = CGSize(width: 1200, height: 800)
}

/// File menu: the commands that create things or export, in place of "New Window".
struct AppCommands: Commands {
    let tabManager: TabSelectionManager
    let isEnabled: Bool
    // Observed so the menu follows the in-app language, not only the system's.
    @AppStorage(AppLanguage.storageKey) private var language = "en"
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(title("New Transaction")) { send(.newTransaction) }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(!isEnabled)
            Button(title("New Asset")) { send(.newAsset) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!isEnabled)
            Button(title("New Invoice")) { send(.newInvoice) }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(!isEnabled)
            Divider()
            Button(title("Export All Data…")) { send(.exportAllData) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(!isEnabled)
        }
    }

    /// Brings the main window back if it was closed (the command then runs
    /// when its content appears), then hands the command to its tab.
    private func send(_ command: PendingCommand) {
        #if os(macOS)
        openWindow(id: AppWindow.mainID)
        #endif
        tabManager.send(command)
    }

    private func title(_ key: String) -> String {
        AppLanguage.localized(key, language: language)
    }
}
