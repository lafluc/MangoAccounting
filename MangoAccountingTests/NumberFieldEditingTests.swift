//
//  NumberFieldEditingTests.swift
//  MangoAccountingTests
//
//  The number formats in a SwiftUI TextField bound through them, hosted in
//  an offscreen window, the whole text inserted at once through its field
//  editor, then editing ended as `PendingEdits.endEditing` ends it. The
//  app's fields are `SwissNumberField`s, typed key by key in
//  NumberFieldTypingTests. Text that the rule refuses
//  must leave the field at its last valid value, shown again, also when the
//  field is bound to an optional value (kilometres, an amount not typed yet):
//  bound through a format of `Double`, SwiftUI set such a field to nil and
//  emptied it, and the form then saved no distance.
//

import AppKit
import SwiftUI
import Testing
@testable import MangoAccounting

@MainActor
private final class FieldValue<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}

private struct OptionalNumberField: View {
    @ObservedObject var model: FieldValue<Double?>
    let format: SwissOptionalNumberFormatStyle

    var body: some View {
        TextField("Number", value: $model.value, format: format)
            .frame(width: 200)
            .padding(20)
    }
}

private struct NumberField: View {
    @ObservedObject var model: FieldValue<Double>
    let format: SwissNumberFormatStyle

    var body: some View {
        TextField("Number", value: $model.value, format: format)
            .frame(width: 200)
            .padding(20)
    }
}

private final class OffscreenKeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@Suite("Typing into a number field", .serialized)
@MainActor
struct NumberFieldEditingTests {

    /// Types `text` over the field's content and ends editing; returns what
    /// the field shows afterwards.
    private func type(_ text: String, into view: some View) throws -> String {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = CGRect(x: 0, y: 0, width: 300, height: 100)
        let window = OffscreenKeyWindow(
            contentRect: CGRect(x: -20_000, y: -20_000, width: 300, height: 100),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        settle(hosting, turns: 4)

        let field = try #require(editableField(in: hosting))
        _ = window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        settle(hosting, turns: 2)
        // What `PendingEdits.endEditing` does to the key window.
        if !window.makeFirstResponder(nil) { window.endEditing(for: nil) }
        settle(hosting, turns: 3)
        return field.stringValue
    }

    private func settle(_ view: NSView, turns: Int) {
        for _ in 0..<turns {
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            view.layoutSubtreeIfNeeded()
        }
    }

    private func editableField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap(editableField(in:)).first
    }

    private func typeOptional(_ text: String, startingAt start: Double?, format: SwissOptionalNumberFormatStyle)
        throws -> (value: Double?, shown: String) {
        let model = FieldValue<Double?>(start)
        let shown = try type(text, into: OptionalNumberField(model: model, format: format))
        return (model.value, shown)
    }

    private func typePlain(_ text: String, startingAt start: Double, format: SwissNumberFormatStyle)
        throws -> (value: Double, shown: String) {
        let model = FieldValue<Double>(start)
        let shown = try type(text, into: NumberField(model: model, format: format))
        return (model.value, shown)
    }

    @Test("an optional amount keeps its last value when the text is refused, and shows it again",
          arguments: ["en", "de", "frk"])
    func optionalAmountRefused(language: String) throws {
        let amount = SwissOptionalNumberFormatStyle.swissOptionalAmount(exactFractionDigits: 2, language: language)
        // Before, each of these emptied the field and left no amount.
        for text in ["1.500", "12,500", "CHF 12", "12.345", "1.2.3"] {
            let typed = try typeOptional(text, startingAt: 100, format: amount)
            #expect(typed.value == 100, "\(language): \(text)")
            #expect(typed.shown == "100.00", "\(language): \(text)")
        }
    }

    @Test("an optional amount takes a valid number, and an empty field means no amount",
          arguments: ["en", "de", "frk"])
    func optionalAmountAccepted(language: String) throws {
        let amount = SwissOptionalNumberFormatStyle.swissOptionalAmount(exactFractionDigits: 2, language: language)
        let grouped = try typeOptional("1250.50", startingAt: 100, format: amount)
        #expect(grouped.value == 1_250.5)
        #expect(grouped.shown == "1\u{2019}250.50")
        let comma = try typeOptional("12,50", startingAt: 100, format: amount)
        #expect(comma.value == 12.5)
        #expect(comma.shown == "12.50")
        let cleared = try typeOptional("", startingAt: 100, format: amount)
        #expect(cleared.value == nil)
        #expect(cleared.shown == "")
        // A new amount that is refused stays missing; the form then asks for it.
        let refused = try typeOptional("abc", startingAt: nil, format: amount)
        #expect(refused.value == nil)
        #expect(refused.shown == "")
    }

    @Test("the kilometres keep their last value when the text is refused", arguments: ["en", "de", "frk"])
    func kilometres(language: String) throws {
        let kilometres = SwissOptionalNumberFormatStyle.swissOptionalNumber(fractionDigits: 0...1, language: language)
        // Before, each of these emptied the field, and the trip was saved with 0 km.
        for text in ["12.25", "120 km", "1.500"] {
            let typed = try typeOptional(text, startingAt: 120, format: kilometres)
            #expect(typed.value == 120, "\(language): \(text)")
            #expect(typed.shown == "120", "\(language): \(text)")
        }
        let grouped = try typeOptional("1'500", startingAt: 120, format: kilometres)
        #expect(grouped.value == 1_500)
        #expect(grouped.shown == "1\u{2019}500")
        let decimal = try typeOptional("85,5", startingAt: 120, format: kilometres)
        #expect(decimal.value == 85.5)
        #expect(decimal.shown == "85.5")
    }

    @Test("a unit price is an amount: \"1.500\" is refused there too, \"1.1250\" is read", arguments: ["en", "de", "frk"])
    func unitPrice(language: String) throws {
        let unitPrice = SwissNumberFormatStyle.swissAmount(fractionDigits: 2...4, language: language)
        let ambiguous = try typePlain("1.500", startingAt: 100, format: unitPrice)
        #expect(ambiguous.value == 100)
        #expect(ambiguous.shown == "100.00")
        let fourDecimals = try typePlain("1.1250", startingAt: 100, format: unitPrice)
        #expect(fourDecimals.value == 1.125)
        #expect(fourDecimals.shown == "1.125")
        let belowOne = try typePlain("0.125", startingAt: 100, format: unitPrice)
        #expect(belowOne.value == 0.125)
    }

    @Test("a quantity reads one mark before three digits as the decimal mark")
    func quantity() throws {
        let quantity = SwissNumberFormatStyle.swissNumber(fractionDigits: 0...3, language: "de")
        let typed = try typePlain("1.500", startingAt: 1, format: quantity)
        #expect(typed.value == 1.5)
        #expect(typed.shown == "1.5")
    }
}
