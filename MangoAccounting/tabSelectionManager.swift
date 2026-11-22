// TabSelectionManager.swift

import SwiftUI

/// A request from a menu command to the view that owns the action.
///
/// The menu switches to the owning tab and sets `pendingCommand`; that tab's
/// view performs the action and sets `pendingCommand` back to nil.
///
/// Contract for the owning view: handle the command both when it is sent while
/// the view is on screen *and* when the view appears with it already pending —
/// a tab view built after `send(_:)` (for example on its first visit) never
/// sees the change. `onPendingCommand(_:in:perform:)` does both; a view that
/// handles it by hand calls `consume(_:)` in `onAppear` and in `onChange`.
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

    /// Clears `command` if it is the pending one and returns whether it was:
    /// the caller then performs it. A command is consumed at most once.
    @discardableResult
    func consume(_ command: PendingCommand) -> Bool {
        guard pendingCommand == command else { return false }
        pendingCommand = nil
        return true
    }
}

extension View {
    /// Performs `action` once for each time `command` is sent: when it is sent
    /// while this view is on screen, and when the view appears with it already
    /// pending (a view built after the command was sent).
    func onPendingCommand(
        _ command: PendingCommand,
        in manager: TabSelectionManager,
        perform action: @escaping () -> Void
    ) -> some View {
        modifier(PendingCommandModifier(command: command, manager: manager, action: action))
    }
}

private struct PendingCommandModifier: ViewModifier {
    let command: PendingCommand
    @ObservedObject var manager: TabSelectionManager
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear(perform: handle)
            .onChange(of: manager.pendingCommand) { _, _ in handle() }
    }

    private func handle() {
        if manager.consume(command) { action() }
    }
}
