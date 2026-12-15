//
//  NumberFieldTypingTests.swift
//  MangoAccountingTests
//
//  Typing key by key into `SwissNumberField`, hosted in an offscreen window:
//  key-down events go to the window, as typing does. A field bound through a
//  format passed every key to its value, so "1.500", refused as ambiguous,
//  left the 1.5 read from "1.5" on the way, and the form saved it. The field
//  keeps the text, gives the value back what it was before the typing when
//  the text is refused, and reports the refusal, so the form does not save.
//  The payment term in the invoice form and in Settings is such a field too
//  (`PaymentTermField`): bound through a format, "3O" stored 3 days.
//

import AppKit
import CoreData
import SwiftUI
import Testing
@testable import MangoAccounting

@MainActor
private final class NumberModel: ObservableObject {
    @Published var amount: Double?
    @Published var quantity: Double
    @Published var unitPrice: Double
    @Published var amountRefusal: NumberFieldRefusal?
    @Published var quantityRefusal: NumberFieldRefusal?
    @Published var unitPriceRefusal: NumberFieldRefusal?

    init(amount: Double?, quantity: Double = 1, unitPrice: Double = 100) {
        self.amount = amount
        self.quantity = quantity
        self.unitPrice = unitPrice
    }
}

private struct NumberForm: View {
    @ObservedObject var model: NumberModel

    var body: some View {
        Form {
            SwissNumberField("Amount", value: $model.amount, format: .swissAmount(exactFractionDigits: 2),
                             prompt: Text("Amount"), refusal: $model.amountRefusal)
            NumberFieldMessage(refusal: model.amountRefusal)
            SwissNumberField("Quantity", value: $model.quantity, format: .swissNumber(fractionDigits: 0...3),
                             prompt: Text("Quantity"), refusal: $model.quantityRefusal)
            // As the invoice form's line shows it.
            SwissNumberField("Unit price", value: $model.unitPrice, format: .swissAmount(fractionDigits: 2...4),
                             prompt: Text("Unit price"), refusal: $model.unitPriceRefusal)
        }
        .formStyle(.grouped)
    }
}

@MainActor
private final class DaysModel: ObservableObject {
    @Published var days: Int
    @Published var refusal: NumberFieldRefusal?

    init(days: Int) { self.days = days }
}

private struct DaysForm: View {
    @ObservedObject var model: DaysModel

    var body: some View {
        Form {
            PaymentTermField(days: $model.days, refusal: $model.refusal)
        }
        .formStyle(.grouped)
    }
}

private final class TypingWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// A view in an offscreen key window, typed into with key events.
@MainActor
private final class TypingHost {
    let window: TypingWindow
    let hosting: NSView

    init(_ view: some View, size: CGSize, titled: Bool = false) {
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.frame = CGRect(origin: .zero, size: size)
        if titled { hosting.sceneBridgingOptions = [.toolbars, .title] }
        window = TypingWindow(
            contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
            styleMask: titled ? [.titled] : [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        self.hosting = hosting
    }

    func settle(_ milliseconds: Int = 60) async throws {
        try await Task.sleep(for: .milliseconds(milliseconds))
        hosting.layoutSubtreeIfNeeded()
    }

    /// The editable text fields, in the order of the view hierarchy.
    func fields() -> [NSTextField] {
        func fields(in view: NSView) -> [NSTextField] {
            ((view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? []) + view.subviews.flatMap(fields(in:))
        }
        return fields(in: hosting)
    }

    func field(placeholder: String) -> NSTextField? {
        fields().first { $0.placeholderString == placeholder }
    }

    /// Presses ⌘↩, as the keyboard does; returns whether a control took it.
    func commandReturn() -> Bool {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36
        ) else { return false }
        return window.performKeyEquivalent(with: event)
    }

    /// Waits until `condition` holds, for at most `seconds`: in the full
    /// suite, other suites hold the main actor for seconds at a time.
    func wait(seconds: Double = 30, until condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !condition(), Date() < end {
            try await settle(50)
        }
    }

    /// The text being edited in `field`, read from its field editor.
    func editedText(_ field: NSTextField) -> String? {
        (field.currentEditor() as? NSTextView)?.string
    }

    /// Focuses `field` and selects its text, so typing replaces it.
    func select(_ field: NSTextField) async throws {
        window.makeKey()
        for _ in 0..<10 where field.currentEditor() == nil {
            _ = window.makeFirstResponder(field)
            try await settle()
        }
        let editor = try #require(field.currentEditor() as? NSTextView, "the field takes the focus")
        editor.selectAll(nil)
    }

    /// Sends the key-down and key-up events of one character: "\r" is
    /// Return, "\u{7F}" Delete (backspace).
    func press(_ character: Character) async throws {
        let text = String(character)
        let keyCode: UInt16 = switch character {
        case "\r": 36
        case "\u{7F}": 51
        default: 0
        }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try #require(NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: character.isUppercase ? [.shift] : [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: text, charactersIgnoringModifiers: text.lowercased(), isARepeat: false, keyCode: keyCode
            ))
            window.sendEvent(event)
        }
        try await settle()
    }

    /// Types `text` key by key over the field's text; `afterEachKey` runs
    /// once the key has been taken.
    func type(_ text: String, into field: NSTextField, afterEachKey: () -> Void = {}) async throws {
        try await select(field)
        for character in text {
            try await press(character)
            afterEachKey()
        }
    }

    /// What `PendingEdits.endEditing` does to the key window.
    func endEditing() async throws {
        if !window.makeFirstResponder(nil) { window.endEditing(for: nil) }
        try await settle(150)
    }

    /// Clicks the middle of `view` with mouse events sent to the window.
    func click(_ view: NSView) async throws {
        let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0
            ))
            window.sendEvent(event)
        }
        try await settle(300)
    }

    func close() {
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        window.orderOut(nil)
    }
}

// Nested in the suite that pastes the whole text at once, so the two never
// run at the same time: that one turns the main run loop while it waits,
// which ran these tests' steps in between its own.
extension NumberFieldEditingTests {

    @Suite("Typing into a number field key by key", .serialized)
    @MainActor
    struct KeyByKey {

        private func host(_ model: NumberModel) async throws -> TypingHost {
            let host = TypingHost(NumberForm(model: model), size: CGSize(width: 420, height: 300))
            try await host.settle(300)
            return host
        }

        @Test("'1.500' in an amount: the 1.5 read on the way is given back, and Return shows why")
        func ambiguousAmount() async throws {
            let model = NumberModel(amount: 80)
            let host = try await host(model)
            defer { host.close() }
            let field = try #require(host.field(placeholder: "Amount"))

            var values: [Double?] = []
            try await host.type("1.500", into: field) { values.append(model.amount) }
            #expect(values == [1, 1, 1.5, 1.5, 80])
            #expect(model.amountRefusal == NumberFieldRefusal(failure: .ambiguous, isAmount: true))
            #expect(host.editedText(field) == "1.500")

            try await host.press("\r")
            #expect(model.amountRefusal?.isShown == true)
            #expect(model.amount == 80)

            // Correcting the text: "1.50" is taken.
            try await host.select(field)
            try await host.press("\u{7F}")
            try await host.type("1.50", into: field)
            #expect(model.amount == 1.5)
            #expect(model.amountRefusal == nil)
        }

        @Test("text refused from the first key leaves the amount, and the refusal shows when the typing ends")
        func refusedFromTheFirstKey() async throws {
            let model = NumberModel(amount: 80)
            let host = try await host(model)
            defer { host.close() }
            let field = try #require(host.field(placeholder: "Amount"))

            var values: [Double?] = []
            try await host.type("CHF 12.50", into: field) { values.append(model.amount) }
            #expect(values.allSatisfy { $0 == 80 }, "\(values)")
            #expect(model.amountRefusal == NumberFieldRefusal(failure: .invalid, isAmount: true))
            try await host.endEditing()
            #expect(model.amountRefusal?.isShown == true)
            #expect(model.amount == 80)
            #expect(field.stringValue == "CHF 12.50")
        }

        @Test("a number taken shows in the field's format when the typing ends; an empty amount is none")
        func taken() async throws {
            let model = NumberModel(amount: 80)
            let host = try await host(model)
            defer { host.close() }
            let field = try #require(host.field(placeholder: "Amount"))

            try await host.type("1250", into: field)
            #expect(model.amount == 1_250)
            try await host.endEditing()
            #expect(field.stringValue == "1\u{2019}250.00")
            #expect(model.amount == 1_250)
            #expect(model.amountRefusal == nil)

            try await host.select(field)
            try await host.press("\u{7F}")
            #expect(model.amount == nil)
            #expect(model.amountRefusal == nil)
        }

        @Test("a value set from outside replaces refused text")
        func valueFromOutside() async throws {
            let model = NumberModel(amount: 80)
            let host = try await host(model)
            defer { host.close() }
            let field = try #require(host.field(placeholder: "Amount"))

            try await host.type("abc", into: field)
            #expect(model.amountRefusal?.failure == .invalid)
            try await host.endEditing()
            model.amount = 12
            try await host.settle(150)
            #expect(field.stringValue == "12.00")
            #expect(model.amountRefusal == nil)
            #expect(model.amount == 12)
        }

        @Test("a unit price typed with four decimals shows three and stays taken; typed with three, it is refused")
        func unitPriceWithThreeDecimals() async throws {
            let model = NumberModel(amount: nil, unitPrice: 100)
            let host = try await host(model)
            defer { host.close() }
            let field = try #require(host.field(placeholder: "Unit price"))

            // "2.375" may mean 2'375: refused, and the price stays 100.
            try await host.type("2.375", into: field)
            #expect(model.unitPrice == 100)
            #expect(model.unitPriceRefusal?.failure == .ambiguous)
            #expect(model.unitPriceRefusal?.takesThreeDecimals == true)

            // "2.3750" is 2.375, shown as "2.375" once the typing ends. The
            // field refused that text before, as typed, so the price could
            // never reach an invoice.
            try await host.type("2.3750", into: field)
            #expect(model.unitPrice == 2.375)
            #expect(model.unitPriceRefusal == nil)
            try await host.press("\r")
            #expect(field.stringValue == "2.375")
            #expect(model.unitPrice == 2.375)
            #expect(model.unitPriceRefusal == nil)
            try await host.press("\r")
            #expect(model.unitPriceRefusal == nil, "a second Return finds nothing to show")
            try await host.endEditing()
            #expect(model.unitPriceRefusal == nil)
            #expect(model.unitPrice == 2.375)
        }

        @Test("a stored unit price with three decimals stays taken when its text is typed again key by key")
        func unitPriceTypedAgain() async throws {
            let model = NumberModel(amount: nil, unitPrice: 2.375)
            let host = try await host(model)
            defer { host.close() }
            let field = try #require(host.field(placeholder: "Unit price"))

            // The last key of "2.375" met the 2.37 read on the way: the field
            // refused the text it shows for 2.375 as ambiguous, gave the value
            // back, and Return showed why.
            var values: [Double] = []
            try await host.type("2.375", into: field) { values.append(model.unitPrice) }
            #expect(values == [2, 2, 2.3, 2.37, 2.375])
            #expect(model.unitPriceRefusal == nil)
            try await host.press("\r")
            #expect(model.unitPriceRefusal == nil)
            #expect(model.unitPrice == 2.375)
            #expect(field.stringValue == "2.375")

            // The last digit deleted and typed again.
            try await host.select(field)
            let editor = try #require(field.currentEditor() as? NSTextView)
            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
            try await host.press("\u{7F}")
            #expect(model.unitPrice == 2.37)
            try await host.press("5")
            #expect(model.unitPrice == 2.375)
            #expect(model.unitPriceRefusal == nil)
            try await host.press("\r")
            #expect(model.unitPriceRefusal == nil)
            try await host.endEditing()
            #expect(model.unitPriceRefusal == nil)
            #expect(model.unitPrice == 2.375)

            // Over a price taken since, "2.375" is refused again: the value
            // before this typing is 4.
            try await host.type("4", into: field)
            try await host.press("\r")
            try await host.type("2.375", into: field)
            #expect(model.unitPrice == 4)
            #expect(model.unitPriceRefusal?.failure == .ambiguous)
        }

        @Test("a field that always holds a number refuses an empty text; a quantity reads '1.500' as 1.5")
        func quantity() async throws {
            let model = NumberModel(amount: nil, quantity: 1)
            let host = try await host(model)
            defer { host.close() }
            let field = try #require(host.field(placeholder: "Quantity"))

            try await host.type("1.500", into: field)
            #expect(model.quantity == 1.5)
            #expect(model.quantityRefusal == nil)
            try await host.press("\r")

            try await host.select(field)
            try await host.press("\u{7F}")
            #expect(model.quantityRefusal == NumberFieldRefusal(failure: .empty, isAmount: false))
            #expect(model.quantity == 1.5)
            #expect(model.quantityRefusal?.message == "Enter a number, for example 1’250 or 12.5.")
        }

        @Test("the reasons: an amount and another number in their own words")
        func messages() {
            func message(_ failure: SwissNumberParser.Failure, isAmount: Bool) -> LocalizedStringKey {
                NumberFieldRefusal(failure: failure, isAmount: isAmount).message
            }
            #expect(message(.invalid, isAmount: true) == "Enter an amount, for example 12’500.00.")
            #expect(message(.empty, isAmount: true) == "Enter an amount, for example 12’500.00.")
            #expect(message(.ambiguous, isAmount: true) == "Thousands or decimals? Write 12’500 or 12.50.")
            #expect(message(.ambiguous, isAmount: false) == "Thousands or decimals? Write 1’500 or 1.5.")
            #expect(message(.tooManyDecimals, isAmount: false) == "Too many decimals for this field.")
            // A field that takes three or more decimals says how to write a price with three.
            #expect(NumberFieldRefusal(failure: .ambiguous, isAmount: true, takesThreeDecimals: true).message
                    == "Thousands or decimals? Write 12’500, or 2.3750 for a price with three decimals.")
            // A whole number: one reason, whatever the failure.
            for failure in [SwissNumberParser.Failure.empty, .invalid, .tooManyDecimals, .ambiguous] {
                #expect(NumberFieldRefusal(failure: failure, isAmount: false, isWholeNumber: true).message
                        == "Enter a whole number, for example 30.")
            }
        }

        @Test("the transaction editor does not save a refused amount; it saves the amount typed after it")
        func transactionEditor() async throws {
            let fixture = SnapshotFixture(language: "en")
            fixture.activateLanguage()
            defer { fixture.finish() }
            let fuel = try #require(fixture.transactions["Fuel"])
            let stored = fuel.amount
            // In a titled window the toolbar, with Cancel and Update, is the window's.
            let host = TypingHost(fixture.environment(NavigationStack { AddTransactionView(transactionToEdit: fuel) }),
                                  size: CGSize(width: 620, height: 1_100), titled: true)
            defer { host.close() }
            try await host.settle(400)
            let field = try #require(host.field(placeholder: "Amount"))
            let update = try #require(host.window.toolbar?.items.last?.view, "the Update button")

            // Before, the field left 1.5 and Update saved it.
            try await host.type("1.500", into: field)
            try await host.press("\r")
            try await host.click(update)
            #expect(field.stringValue == "1.500")
            #expect(fuel.amount == stored)
            #expect(!fixture.context.hasChanges)

            // The same click saves an amount that the field takes.
            try await host.type("96.50", into: field)
            try await host.click(update)
            #expect(fuel.amount == 96.5)
            #expect(fuel.originalAmount == 96.5)
        }

        @Test("the payment term takes whole days: refused text leaves the days as they were and asks for a whole number")
        func paymentTerm() async throws {
            let model = DaysModel(days: 30)
            let host = TypingHost(DaysForm(model: model), size: CGSize(width: 420, height: 160))
            defer { host.close() }
            try await host.settle(300)
            let field = try #require(host.fields().first)

            // Bound through a format, "3O" stored 3 days, "1.5" 1 day and "45x" 45 days.
            for text in ["3O", "1.5", "45x", "1.500"] {
                try await host.type(text, into: field)
                try await host.press("\r")
                #expect(model.days == 30, "\(text)")
                #expect(field.stringValue == text)
                #expect(model.refusal?.isShown == true, "\(text)")
                #expect(model.refusal?.message == "Enter a whole number, for example 30.", "\(text)")
            }

            try await host.type("45", into: field)
            #expect(model.days == 45)
            #expect(model.refusal == nil)
            // Beyond the range, as the stepper keeps it.
            try await host.type("400", into: field)
            try await host.press("\r")
            #expect(model.days == 365)
            #expect(field.stringValue == "365")
        }

        @Test("Settings keeps the payment term it had before refused text")
        func paymentTermInSettings() async throws {
            let suite = "MangoPaymentTerm-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(45, forKey: "paymentTermDays")
            let host = TypingHost(Form { InvoiceSettingsSection() }.formStyle(.grouped).defaultAppStorage(defaults),
                                  size: CGSize(width: 620, height: 360))
            defer { host.close() }
            try await host.settle(300)
            let field = try #require(host.fields().first { $0.stringValue == "45" })

            // Bound through the system's number format, "3O" stored 3 days.
            try await host.type("3O", into: field)
            try await host.press("\r")
            #expect(defaults.integer(forKey: "paymentTermDays") == 45)
            #expect(field.stringValue == "3O")

            try await host.type("60", into: field)
            try await host.press("\r")
            #expect(defaults.integer(forKey: "paymentTermDays") == 60)
        }

        @Test("the invoice form makes no PDF while the payment term holds refused text")
        func paymentTermInInvoiceForm() async throws {
            let fixture = SnapshotFixture(language: "en")
            fixture.activateLanguage()
            defer { fixture.finish() }
            var invoice = InvoiceSnapshots.vatInvoice()
            invoice.paymentTermDays = 45
            invoice.updateDueDate()
            let document = SavedDocument(
                number: invoice.number, fileName: DocumentStore.invoiceFileName(for: invoice.number),
                date: invoice.invoiceDate, type: .invoice, clientName: invoice.client.name
            )
            // An archived invoice opened for editing: the form saves nothing on
            // its own. In a titled window the PDF preview opens as a sheet.
            let host = TypingHost(fixture.environment(NavigationStack {
                InvoiceGeneratorView(editingDocument: document, initialDraft: invoice)
            }), size: CGSize(width: 1_000, height: 1_600), titled: true)
            defer { host.close() }
            try await host.settle(800)
            let field = try #require(host.fields().first { $0.stringValue == "45" }, "the payment term field")

            // Bound through a format, "3O" stored 3 days, and ⌘↩ made the PDF.
            try await host.type("3O", into: field)
            try await host.press("\r")
            #expect(!host.commandReturn(), "Generate & Preview PDF is disabled")
            try await host.settle(500)
            #expect(host.window.attachedSheet == nil)
            #expect(field.stringValue == "3O")

            // Corrected, the same keys make the PDF and show its preview.
            try await host.type("60", into: field)
            try await host.press("\r")
            #expect(host.commandReturn())
            try await host.wait { host.window.attachedSheet != nil }
            #expect(host.window.attachedSheet != nil, "the preview of the PDF")
        }

        @Test("the invoice form makes a PDF from a stored unit price with three decimals, as shown and typed again",
              arguments: [false, true])
        func unitPriceInInvoiceForm(typedAgain: Bool) async throws {
            let fixture = SnapshotFixture(language: "de")
            fixture.activateLanguage()
            defer { fixture.finish() }
            // A draft restored, an invoice duplicated or opened again: the
            // line's price of 2.375 shows as "2.375". The field refused that
            // text, nothing said why, and Generate & Preview PDF stayed off.
            var invoice = InvoiceSnapshots.vatInvoice()
            invoice.lineItems[1].unitPrice = 2.375
            let document = SavedDocument(
                number: invoice.number, fileName: DocumentStore.invoiceFileName(for: invoice.number),
                date: invoice.invoiceDate, type: .invoice, clientName: invoice.client.name
            )
            let host = TypingHost(fixture.environment(NavigationStack {
                InvoiceGeneratorView(editingDocument: document, initialDraft: invoice)
            }), size: CGSize(width: 1_000, height: 1_600), titled: true)
            defer { host.close() }
            try await host.settle(800)
            let field = try #require(host.fields().first { $0.stringValue == "2.375" }, "the unit price field")
            if typedAgain {
                // Typed again key by key, the field refused that text too, and
                // Return showed why under it.
                try await host.type("2.375", into: field)
                try await host.press("\r")
            }

            #expect(host.commandReturn(), "Generate & Preview PDF is enabled")
            try await host.wait { host.window.attachedSheet != nil }
            #expect(host.window.attachedSheet != nil, "the preview of the PDF")
        }
    }
}
