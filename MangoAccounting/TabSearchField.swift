// TabSearchField.swift

import SwiftUI
#if os(macOS)
import AppKit
#endif

extension Notification.Name {
    /// Asks the search field of the visible tab to take the keyboard focus (Cmd-F).
    static let focusTabSearchField = Notification.Name("MangoAccounting.focusTabSearchField")
}

/// A search field that lives in the screen's own content instead of the window
/// toolbar.
///
/// Why not `.searchable`: a tab that is kept alive behind the visible one would
/// keep adding its search field to the window toolbar, and `.searchable` cannot
/// be switched off without rebuilding the screen (which loses its scroll
/// position). A field in the content cannot pile up, and a hidden tab's field is
/// hidden and disabled with the rest of that tab.
struct TabSearchField: View {
    @Binding var text: String
    /// The placeholder. Its key is looked up in the app language (a resource,
    /// not a plain string, so the string catalog still finds the key in the source).
    let prompt: LocalizedStringResource

    var body: some View {
        #if os(macOS)
        NativeSearchField(text: $text, prompt: AppLanguage.localized(prompt.key))
            .frame(height: 22)
            // Cmd-F is the standard Find shortcut. The button is disabled with
            // the rest of a hidden tab, so only the visible tab reacts.
            .background {
                Button("Find") {
                    NotificationCenter.default.post(name: .focusTabSearchField, object: nil)
                }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
            }
        #else
        TextField(String(localized: prompt), text: $text)
            .textFieldStyle(.roundedBorder)
        #endif
    }
}

#if os(macOS)
private struct NativeSearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        // Report every keystroke, and the clear button, to the action.
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed(_:))
        field.setAccessibilityIdentifier("tabSearchField")
        context.coordinator.observeFocusRequests(of: field)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
        if field.placeholderString != prompt { field.placeholderString = prompt }
    }

    final class Coordinator: NSObject {
        var text: Binding<String>
        private var observer: NSObjectProtocol?

        init(text: Binding<String>) { self.text = text }

        @objc func changed(_ sender: NSSearchField) {
            if text.wrappedValue != sender.stringValue { text.wrappedValue = sender.stringValue }
        }

        func observeFocusRequests(of field: NSSearchField) {
            observer = NotificationCenter.default.addObserver(
                forName: .focusTabSearchField, object: nil, queue: .main
            ) { [weak field] _ in
                // A hidden tab's field is not in a window's key view loop; only
                // the visible, enabled one accepts the focus.
                guard let field, field.window != nil, field.isEnabled,
                      field.isHiddenOrHasHiddenAncestor == false else { return }
                field.window?.makeFirstResponder(field)
            }
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
    }
}
#endif
