//
//  NumberFieldEditingTests.swift
//  MangoAccountingTests
//
//  Pasting into a `SwissNumberField`, the app's number field: the whole
//  text inserted at once through the field editor of a field hosted in an
//  offscreen window, then editing ended as `PendingEdits.endEditing` ends
//  it. Typing key by key is in NumberFieldTypingTests. Text that the rule
//  refuses never reaches the value, also when the field is bound to an
//  optional value (kilometres, an amount not typed yet): the field keeps
//  the text and says why, and the value stays what it was. Bound through a
//  format instead, SwiftUI set such a field to nil and emptied it, and the
//  form then saved no distance.
//

import AppKit
import SwiftUI
import Testing
@testable import MangoAccounting

@MainActor
private final class FieldValue<Value>: ObservableObject {
    @Published var value: Value
    @Published var refusal: NumberFieldRefusal?
    init(_ value: Value) { self.value = value }
}

private struct OptionalNumberField: View {
    @ObservedObject var model: FieldValue<Double?>
    let format: SwissNumberFormatStyle

    var body: some View {
        SwissNumberField("Number", value: $model.value, format: format, refusal: $model.refusal)
            .frame(width: 200)
            .padding(20)
    }
}

private struct NumberField: View {
    @ObservedObject var model: FieldValue<Double>
    let format: SwissNumberFormatStyle

    var body: some View {
        SwissNumberField("Number", value: $model.value, format: format, refusal: $model.refusal)
            .frame(width: 200)
            .padding(20)
    }
}

private final class OffscreenKeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@Suite("Pasting into a number field", .serialized)
@MainActor
struct NumberFieldEditingTests {

    /// Pastes `text` over the field's content and ends editing; returns
    /// what the field shows afterwards.
    private func paste(_ text: String, into view: some View) throws -> String {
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

    /// What the field holds after a paste: the value, the text shown once
    /// editing ended, and the refusal.
    private struct Pasted<Value> {
        let value: Value
        let shown: String
        let refusal: NumberFieldRefusal?
    }

    private func pasteOptional(_ text: String, startingAt start: Double?, format: SwissNumberFormatStyle)
        throws -> Pasted<Double?> {
        let model = FieldValue<Double?>(start)
        let shown = try paste(text, into: OptionalNumberField(model: model, format: format))
        return Pasted(value: model.value, shown: shown, refusal: model.refusal)
    }

    private func pastePlain(_ text: String, startingAt start: Double, format: SwissNumberFormatStyle)
        throws -> Pasted<Double> {
        let model = FieldValue<Double>(start)
        let shown = try paste(text, into: NumberField(model: model, format: format))
        return Pasted(value: model.value, shown: shown, refusal: model.refusal)
    }

    @Test("an optional amount keeps its value when the text is refused; the field keeps the text and says why",
          arguments: ["en", "de", "frk"])
    func optionalAmountRefused(language: String) throws {
        let amount = SwissNumberFormatStyle.swissAmount(exactFractionDigits: 2, language: language)
        let refused: [(String, SwissNumberParser.Failure)] = [
            ("1.500", .ambiguous), ("12,500", .ambiguous), ("CHF 12", .invalid), ("12.345", .ambiguous), ("1.2.3", .invalid),
        ]
        // Bound through a format, each of these emptied the field and left no amount.
        for (text, failure) in refused {
            let pasted = try pasteOptional(text, startingAt: 100, format: amount)
            #expect(pasted.value == 100, "\(language): \(text)")
            #expect(pasted.shown == text, "\(language): \(text)")
            #expect(pasted.refusal == NumberFieldRefusal(failure: failure, isAmount: true, isShown: true), "\(language): \(text)")
        }
    }

    @Test("an optional amount takes a valid number, and an empty field means no amount",
          arguments: ["en", "de", "frk"])
    func optionalAmountAccepted(language: String) throws {
        let amount = SwissNumberFormatStyle.swissAmount(exactFractionDigits: 2, language: language)
        let grouped = try pasteOptional("1250.50", startingAt: 100, format: amount)
        #expect(grouped.value == 1_250.5)
        #expect(grouped.shown == "1\u{2019}250.50")
        #expect(grouped.refusal == nil)
        let comma = try pasteOptional("12,50", startingAt: 100, format: amount)
        #expect(comma.value == 12.5)
        #expect(comma.shown == "12.50")
        let cleared = try pasteOptional("", startingAt: 100, format: amount)
        #expect(cleared.value == nil)
        #expect(cleared.shown == "")
        #expect(cleared.refusal == nil)
        // A new amount that is refused stays missing; the form then asks for it.
        let refused = try pasteOptional("abc", startingAt: nil, format: amount)
        #expect(refused.value == nil)
        #expect(refused.shown == "abc")
        #expect(refused.refusal?.failure == .invalid)
    }

    @Test("the kilometres keep their value when the text is refused", arguments: ["en", "de", "frk"])
    func kilometres(language: String) throws {
        let kilometres = SwissNumberFormatStyle.swissNumber(fractionDigits: 0...1, language: language)
        // Bound through a format, each of these emptied the field, and the trip was saved with 0 km.
        let refused: [(String, SwissNumberParser.Failure)] = [("12.25", .tooManyDecimals), ("120 km", .invalid), ("1.500", .ambiguous)]
        for (text, failure) in refused {
            let pasted = try pasteOptional(text, startingAt: 120, format: kilometres)
            #expect(pasted.value == 120, "\(language): \(text)")
            #expect(pasted.shown == text, "\(language): \(text)")
            #expect(pasted.refusal?.failure == failure, "\(language): \(text)")
        }
        let grouped = try pasteOptional("1'500", startingAt: 120, format: kilometres)
        #expect(grouped.value == 1_500)
        #expect(grouped.shown == "1\u{2019}500")
        let decimal = try pasteOptional("85,5", startingAt: 120, format: kilometres)
        #expect(decimal.value == 85.5)
        #expect(decimal.shown == "85.5")
    }

    @Test("a unit price is an amount: \"1.500\" is refused there too, \"1.1250\" is read", arguments: ["en", "de", "frk"])
    func unitPrice(language: String) throws {
        let unitPrice = SwissNumberFormatStyle.swissAmount(fractionDigits: 2...4, language: language)
        let ambiguous = try pastePlain("1.500", startingAt: 100, format: unitPrice)
        #expect(ambiguous.value == 100)
        #expect(ambiguous.shown == "1.500")
        #expect(ambiguous.refusal?.failure == .ambiguous)
        let fourDecimals = try pastePlain("1.1250", startingAt: 100, format: unitPrice)
        #expect(fourDecimals.value == 1.125)
        #expect(fourDecimals.shown == "1.125")
        // The field shows 1.125 as "1.125", its own text, which it takes:
        // read again, the text was refused, and the form made no PDF.
        #expect(fourDecimals.refusal == nil)
        let belowOne = try pastePlain("0.125", startingAt: 100, format: unitPrice)
        #expect(belowOne.value == 0.125)
        // Typed over another value, "2.375" is still ambiguous.
        let typed = try pastePlain("2.375", startingAt: 100, format: unitPrice)
        #expect(typed.value == 100)
        #expect(typed.refusal?.failure == .ambiguous)
    }

    /// Every style of the app's number fields, as their screens give it.
    private static func fieldStyles(language: String) -> [(field: String, style: SwissNumberFormatStyle)] {
        [
            ("amount, kilometre rate", .swissAmount(exactFractionDigits: 2, language: language)),
            ("purchase price, disposal proceeds, amount payable", .swissAmount(fractionDigits: 0...2, language: language)),
            ("unit price", .swissAmount(fractionDigits: 2...4, language: language)),
            ("quantity, yearly rate", .swissNumber(fractionDigits: 0...3, language: language)),
            ("exchange rate", .swissNumber(fractionDigits: 0...6, language: language)),
            ("kilometres", .swissNumber(fractionDigits: 0...1, language: language)),
            ("payment term", .swissNumber(exactFractionDigits: 0, language: language)),
        ]
    }

    /// Shows `view` without typing into it; returns what the field shows.
    private func show(_ view: some View) throws -> String {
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
        return try #require(editableField(in: hosting)).stringValue
    }

    @Test("every field takes the text it shows for its value, also with three decimals", arguments: ["en", "de", "frk"])
    func ownText(language: String) throws {
        // A unit price of 2.375 shows as "2.375", which the rule refuses
        // when it is typed: the field refused its own text, and a draft or
        // a duplicated invoice with such a price could never make a PDF.
        for stored in [2.375, 12.125, -2.375] {
            for (field, style) in Self.fieldStyles(language: language) {
                let model = FieldValue<Double>(stored)
                let shown = try show(NumberField(model: model, format: style))
                #expect(shown == style.format(stored), "\(language), \(field): \(stored)")
                #expect(model.refusal == nil, "\(language), \(field): \(stored) shown as \(shown)")
                #expect(model.value == stored, "\(language), \(field): \(stored)")
            }
        }
    }

    @Test("a quantity reads one mark before three digits as the decimal mark")
    func quantity() throws {
        let quantity = SwissNumberFormatStyle.swissNumber(fractionDigits: 0...3, language: "de")
        let pasted = try pastePlain("1.500", startingAt: 1, format: quantity)
        #expect(pasted.value == 1.5)
        #expect(pasted.shown == "1.5")
        #expect(pasted.refusal == nil)
    }
}
