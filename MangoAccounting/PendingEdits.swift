// PendingEdits.swift

import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Ends the editing of the text field being typed in before a confirm action
/// reads the form.
///
/// On some versions of macOS a `TextField(value:format:)` passes typed text to
/// its binding only on Return, Tab or when it loses the focus (newer ones pass
/// it while typing), and a click on a toolbar or bar button does not always
/// take the focus. Without this, an amount changed and then saved with a click
/// could be saved with its old value. Use `commit(then:)` for every action
/// that reads typed numbers, not only for the ones that save.
enum PendingEdits {

    /// Ends editing in the key window, then runs `action` on the next turn of
    /// the main run loop, once the committed value has reached its binding.
    @MainActor
    static func commit(then action: @escaping @MainActor () -> Void) {
        // A second click before the first one's action ran is the same click.
        guard !isCommitting else { return }
        isCommitting = true
        endEditing()
        DispatchQueue.main.async {
            isCommitting = false
            action()
        }
    }

    @MainActor private static var isCommitting = false

    /// Ends editing in the key window: the field editor resigns, and the field
    /// commits what was typed or, for text its format refuses, shows its last
    /// valid value again (a number field bound to an optional value does so
    /// through `SwissOptionalNumberFormatStyle`).
    @MainActor
    static func endEditing() {
        #if os(macOS)
        guard let window = NSApp.keyWindow else { return }
        if !window.makeFirstResponder(nil) {
            // A field that refuses to resign keeps its text; end it anyway.
            window.endEditing(for: nil)
        }
        #endif
    }
}
