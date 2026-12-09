// CategorySheetKeyTests.swift

import AppKit
import CoreData
import SwiftUI
import Testing
@testable import MangoAccounting

/// Sends real key events to the Manage Categories sheet, hosted in a window that
/// is placed far off screen (the events go to that window only).
@Suite("Manage Categories keys")
@MainActor
struct CategorySheetKeyTests {

    private static let persistence = PersistenceController(inMemory: true)
    private var persistence: PersistenceController { Self.persistence }

    private final class Box { var shown = true }

    private struct Host: View {
        let box: Box
        let manager: CategoryManager
        let context: NSManagedObjectContext
        @State private var shown = true
        var body: some View {
            Color.clear
                .sheet(isPresented: Binding(get: { shown }, set: { shown = $0; box.shown = $0 })) {
                    CategoryManagementSheet(categoryManager: manager)
                        .environment(\.managedObjectContext, context)
                }
        }
    }

    private func key(_ code: UInt16, _ characters: String, in window: NSWindow) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        )
    }

    private func settle() {
        for _ in 0..<8 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    /// Opens the sheet, sends the key to it and reports whether the sheet closed.
    private func sheetCloses(after keyCode: UInt16, _ characters: String) throws -> Bool {
        let suite = "CategorySheetKeyTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let box = Box()
        let hosting = NSHostingView(rootView: Host(box: box, manager: CategoryManager(defaults: defaults), context: persistence.container.viewContext))
        let size = CGSize(width: 600, height: 700)
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        settle()

        let sheet = try #require(window.attachedSheet, "the sheet did not open")
        sheet.makeKeyAndOrderFront(nil)
        settle()
        let event = try #require(key(keyCode, characters, in: sheet))
        sheet.sendEvent(event)
        settle()
        return !box.shown
    }

    @Test("Escape closes the sheet")
    func escapeCloses() throws {
        #expect(try sheetCloses(after: 53, "\u{1b}"))
    }

    @Test("Return still closes the sheet through Done")
    func returnCloses() throws {
        #expect(try sheetCloses(after: 36, "\r"))
    }
}
