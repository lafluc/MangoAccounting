// SwissNumberField.swift
//
// A number field that keeps the text as typed and reads it with
// `SwissNumberParser` after every key, so the form can tell a number it took
// from text it refused.

import SwiftUI

/// Text that a number field refused, and whether the field shows why.
struct NumberFieldRefusal: Hashable {
    let failure: SwissNumberParser.Failure
    /// The field holds an amount of money.
    let isAmount: Bool
    /// The reason shows once the typing ends: on Return, or when the field
    /// loses the focus.
    var isShown = false
    /// The field takes whole numbers only, such as a payment term in days.
    var isWholeNumber = false
    /// The field takes three or more decimals (an invoice's unit price). An
    /// amount such as "2.375" is still refused there as ambiguous, so the
    /// reason says how to write a price with three decimals.
    var takesThreeDecimals = false

    /// Why the text was refused, for the line under the field.
    var message: LocalizedStringKey {
        // An example with decimals or thousands would not fit a whole number.
        if isWholeNumber { return "Enter a whole number, for example 30." }
        switch failure {
        case .empty, .invalid:
            return isAmount ? "Enter an amount, for example 12’500.00." : "Enter a number, for example 1’250 or 12.5."
        case .tooManyDecimals:
            return "Too many decimals for this field."
        case .ambiguous:
            if isAmount, takesThreeDecimals {
                return "Thousands or decimals? Write 12’500, or 2.3750 for a price with three decimals."
            }
            return isAmount ? "Thousands or decimals? Write 12’500 or 12.50." : "Thousands or decimals? Write 1’500 or 1.5."
        }
    }
}

/// The reason under a number field, once the field shows it.
struct NumberFieldMessage: View {
    let refusal: NumberFieldRefusal?

    var body: some View {
        if let refusal, refusal.isShown {
            FieldMessage(refusal.message)
        }
    }
}

/// A number field bound to a value, read by `SwissNumberParser`.
///
/// A field bound through a format (`TextField(value:format:)`) passes every
/// key to its value on newer versions of macOS: "1.500", refused as
/// ambiguous, left the 1.5 read from "1.5" on the way, and a form saved it.
/// This field keeps the text and reads all of it after every key:
/// - Text it takes sets the value.
/// - Text it refuses sets `refusal` and gives the value back the number it
///   had before the typing, so no part of refused text is kept. A form
///   disables its confirm action while a field it shows has a refusal, and
///   shows the reason under the field (`NumberFieldMessage`).
/// - When the typing ends, text it takes is shown in the field's format.
/// - The text the field shows for its value is taken as that value, without
///   reading it again: "2.375", a unit price's own text, would be refused as
///   ambiguous. So is the text it showed for its value before the typing,
///   typed again key by key.
/// - A value set from outside the field replaces the text.
///
/// An empty field means no value when the binding is optional, and is refused
/// otherwise.
struct SwissNumberField: View {
    private let title: LocalizedStringKey
    private let prompt: Text?
    private let style: SwissNumberFormatStyle
    private let allowsEmpty: Bool
    @Binding private var value: Double?
    @Binding private var refusal: NumberFieldRefusal?

    @State private var text: String
    /// The value before the typing: refused text gives it back.
    @State private var committed: Double?
    /// The value this field last gave its binding, or followed from it.
    @State private var known: Double?
    @FocusState private var isFocused: Bool

    /// A field whose value may be missing: an empty field is no value.
    init(_ title: LocalizedStringKey, value: Binding<Double?>, format: SwissNumberFormatStyle,
         prompt: Text? = nil, refusal: Binding<NumberFieldRefusal?>) {
        self.title = title
        self.prompt = prompt
        self.style = format
        self.allowsEmpty = true
        _value = value
        _refusal = refusal
        _text = State(initialValue: value.wrappedValue.map(format.format) ?? "")
        _committed = State(initialValue: value.wrappedValue)
        _known = State(initialValue: value.wrappedValue)
    }

    /// A field that always holds a number: an empty field is refused.
    init(_ title: LocalizedStringKey, value: Binding<Double>, format: SwissNumberFormatStyle,
         prompt: Text? = nil, refusal: Binding<NumberFieldRefusal?>) {
        self.title = title
        self.prompt = prompt
        self.style = format
        self.allowsEmpty = false
        _value = Binding(
            get: { value.wrappedValue },
            set: { number in if let number { value.wrappedValue = number } }
        )
        _refusal = refusal
        _text = State(initialValue: format.format(value.wrappedValue))
        _committed = State(initialValue: value.wrappedValue)
        _known = State(initialValue: value.wrappedValue)
    }

    var body: some View {
        TextField(title, text: $text, prompt: prompt)
            .focused($isFocused)
            .onChange(of: text) { take(text) }
            .onSubmit(endTyping)
            .onChange(of: isFocused) { if !isFocused { endTyping() } }
            .onChange(of: value) { follow(value) }
            .onAppear {
                // A field shown again starts from its value, without the
                // refusal of the text it had before.
                follow(value)
                take(text)
            }
    }

    private func parse(_ text: String) throws -> Double {
        try SwissNumberParser.parse(text, maxFractionDigits: style.maxFractionDigits, isAmount: style.isAmount)
    }

    /// Two numbers the field shows alike are the same number to it.
    private func showsAlike(_ number: Double?, _ other: Double?) -> Bool {
        number.map(style.format) == other.map(style.format)
    }

    private func take(_ text: String) {
        // The text that the field shows for its value is not read again: an
        // amount with three decimals, such as a unit price of 2.375, shows as
        // "2.375", which the rule refuses as ambiguous when it is typed.
        if let value, text == style.format(value) {
            refusal = nil
            return
        }
        // Nor is the text of the value before the typing, typed again: key by
        // key, the last key of "2.375" over 2.375 meets the 2.37 read on the
        // way, so the text is compared with that value as well. Typed or
        // pasted text over another value still meets the rule.
        if let committed, text == style.format(committed) {
            refusal = nil
            if value != committed { write(committed) }
            return
        }
        do {
            let number = try parse(text)
            refusal = nil
            if !showsAlike(number, value) { write(number) }
        } catch SwissNumberParser.Failure.empty where allowsEmpty {
            refusal = nil
            if value != nil { write(nil) }
        } catch {
            let failure = error as? SwissNumberParser.Failure ?? .invalid
            refusal = NumberFieldRefusal(failure: failure, isAmount: style.isAmount, isShown: refusal?.isShown ?? false,
                                         isWholeNumber: style.maxFractionDigits == 0,
                                         takesThreeDecimals: style.isAmount && (style.maxFractionDigits ?? 0) >= 3)
            if value != committed { write(committed) }
        }
    }

    private func write(_ number: Double?) {
        known = number
        value = number
    }

    /// Follows a value set from outside the field: the field shows it, and
    /// the text it had is gone.
    private func follow(_ newValue: Double?) {
        guard newValue != known else { return }
        known = newValue
        committed = newValue
        if let number = try? parse(text), showsAlike(number, newValue) { return }
        if newValue == nil, allowsEmpty, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        text = newValue.map(style.format) ?? ""
        refusal = nil
    }

    private func endTyping() {
        if refusal != nil {
            refusal?.isShown = true
            return
        }
        committed = value
        let shown = value.map(style.format) ?? ""
        if text != shown { text = shown }
    }
}

// MARK: - Payment term

/// The payment term in days, as the invoice form and Settings show it: a
/// number field, "days", and a stepper.
///
/// The field is a `SwissNumberField` that takes whole numbers: text it
/// refuses ("3O", "1.5", "45x") leaves the days as they were before the
/// typing and sets `refusal`. A number outside
/// `SettingsValidation.paymentTermRange` is brought into it, as the stepper
/// keeps it.
struct PaymentTermField: View {
    @Binding var days: Int
    @Binding var refusal: NumberFieldRefusal?

    var body: some View {
        HStack(spacing: 6) {
            SwissNumberField("Payment term", value: wholeDays, format: .swissNumber(exactFractionDigits: 0),
                             refusal: $refusal)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 56)
            Text("days").foregroundStyle(.secondary)
            Stepper("Payment term", value: $days, in: SettingsValidation.paymentTermRange)
                .labelsHidden()
        }
    }

    /// The days as the field's number, which has no decimals.
    private var wholeDays: Binding<Double> {
        Binding(
            get: { Double(days) },
            set: { number in
                let range = SettingsValidation.paymentTermRange
                days = Int(min(max(number, Double(range.lowerBound)), Double(range.upperBound)))
            }
        )
    }
}
