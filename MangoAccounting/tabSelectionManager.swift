// TabSelectionManager.swift

import SwiftUI

/// A request from a menu command to the view that owns the action.
///
/// The menu switches to the owning tab and sets `pendingCommand`; that tab's
/// view performs the action and sets `pendingCommand` back to nil.
enum PendingCommand: String, Equatable, CaseIterable {
    case newTransaction
    case newAsset
    case newInvoice
    case exportAllData

    /// The tab whose view performs the command.
    var targetTab: TabItem {
        switch self {
        case .newTransaction: return .transactions
        case .newAsset: return .assets
        case .newInvoice: return .newInvoice
        case .exportAllData: return .settings
        }
    }
}

/// An observable object to manage the active tab selection across the app.
class TabSelectionManager: ObservableObject {
    // The default tab can be any valid TabItem.
    @Published var selectedTab: TabItem = .dashboard

    /// A command waiting for its tab's view to perform it.
    @Published var pendingCommand: PendingCommand?

    /// Switches to the command's tab, then posts the command.
    func send(_ command: PendingCommand) {
        selectedTab = command.targetTab
        pendingCommand = command
    }
}
