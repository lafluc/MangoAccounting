// DesignSystem.swift
//
// Small shared views, so screens built in parallel look and behave alike:
// amounts, status badges, help popovers, inline validation messages, label/value
// rows, titled cards and a structured address editor.

import SwiftUI

// MARK: - Locale of dates and numbers

/// Dates and numbers that the system formats (date pickers, number fields)
/// follow the app's language, not the language of macOS.
///
/// Why a modifier and not one locale for the whole window: the window's locale
/// also selects the language of every localized string, and Oberfränkisch
/// ("frk") has no formatting data of its own. So only the control that formats
/// gets the Swiss locale (`SwissFormat.uiLocale`: de_CH for de and frk, en_CH
/// for en) and Swiss time. Put it on a control whose label is shown by a
/// surrounding `LabeledContent`; a label inside the control would be looked up
/// in the Swiss locale as well, which is German for frk.
private struct SwissDateFormatting: ViewModifier {
    @AppStorage(AppLanguage.storageKey) private var language = "en"

    func body(content: Content) -> some View {
        content
            .environment(\.locale, SwissFormat.uiLocale(for: language))
            .environment(\.timeZone, FiscalCalendar.timeZone)
    }
}

extension View {
    /// Shows a date picker in Swiss date format and Swiss time.
    func swissDateFormatting() -> some View {
        modifier(SwissDateFormatting())
    }
}

/// The format of a number field in the app's Swiss locale.
///
/// A format style that is not given a locale uses the system's, so a Mac set to
/// German (Germany) would show "9.550,50" in a field next to "9’550.50"
/// elsewhere. The system's Swiss locale groups with the typewriter apostrophe
/// ('), while every displayed amount (`SwissFormat`) uses the typographic one
/// (’). This style shows the typographic one in fields too.
///
/// Typed text is read by `SwissNumberParser`, the rule of every number field,
/// not by the system's parser: that one reads "12,50" as 1250 and "1,5" as 1.
/// The app's number fields are `SwissNumberField`s, which show their value in
/// this format and keep refused text. A `TextField` bound through this format
/// would pass each key to its value on newer versions of macOS, so text the
/// rule refuses leaves the value read from a part of it ("1.5" of "1.500").
struct SwissNumberFormatStyle: ParseableFormatStyle {
    var base: FloatingPointFormatStyle<Double>
    /// The most decimals the field shows; more are refused when typed.
    var maxFractionDigits: Int?
    /// The field holds an amount of money (`SwissNumberParser.parse`).
    var isAmount = false

    func format(_ value: Double) -> String {
        base.format(value).replacingOccurrences(of: "'", with: SwissFormat.groupingSeparator)
    }

    var parseStrategy: Strategy { Strategy(maxFractionDigits: maxFractionDigits, isAmount: isAmount) }

    struct Strategy: ParseStrategy {
        var maxFractionDigits: Int?
        var isAmount = false

        func parse(_ value: String) throws -> Double {
            try SwissNumberParser.parse(value, maxFractionDigits: maxFractionDigits, isAmount: isAmount)
        }
    }
}

extension FormatStyle where Self == SwissNumberFormatStyle {
    /// A number with the given number of decimals at most and at least `fractionDigits.lowerBound`.
    static func swissNumber(
        fractionDigits: ClosedRange<Int> = 0...6,
        language: String = AppLanguage.current
    ) -> SwissNumberFormatStyle {
        SwissNumberFormatStyle(
            base: .number
                .precision(.fractionLength(fractionDigits))
                .locale(SwissFormat.uiLocale(for: language)),
            maxFractionDigits: fractionDigits.upperBound
        )
    }

    /// A number with exactly `fractionDigits` decimals.
    static func swissNumber(
        exactFractionDigits fractionDigits: Int,
        language: String = AppLanguage.current
    ) -> SwissNumberFormatStyle {
        swissNumber(fractionDigits: fractionDigits...fractionDigits, language: language)
    }

    /// An amount of money with the given decimals: as `swissNumber`, and
    /// "1.500" is refused as ambiguous whatever decimals the field takes.
    static func swissAmount(
        fractionDigits: ClosedRange<Int>,
        language: String = AppLanguage.current
    ) -> SwissNumberFormatStyle {
        var style = swissNumber(fractionDigits: fractionDigits, language: language)
        style.isAmount = true
        return style
    }

    /// An amount of money with exactly `fractionDigits` decimals.
    static func swissAmount(
        exactFractionDigits fractionDigits: Int,
        language: String = AppLanguage.current
    ) -> SwissNumberFormatStyle {
        swissAmount(fractionDigits: fractionDigits...fractionDigits, language: language)
    }
}

/// The format of a number field whose value may be missing: an amount not
/// typed yet, kilometres, an exchange rate.
///
/// SwiftUI sets a `Double?` bound through a format of `Double` to nil
/// whenever the format refuses the typed text, which empties the field: a
/// distance typed as "120 km" would be saved as no distance. This style's
/// input is the optional itself, so the field behaves like one bound to a
/// `Double`: text the rule refuses leaves the last valid value, which the
/// field shows again. Only an empty field means no value.
struct SwissOptionalNumberFormatStyle: ParseableFormatStyle {
    var number: SwissNumberFormatStyle

    func format(_ value: Double?) -> String {
        value.map(number.format) ?? ""
    }

    var parseStrategy: Strategy { Strategy(number: number.parseStrategy) }

    struct Strategy: ParseStrategy {
        var number: SwissNumberFormatStyle.Strategy

        func parse(_ value: String) throws -> Double? {
            do {
                return try number.parse(value)
            } catch SwissNumberParser.Failure.empty {
                return nil
            }
        }
    }
}

extension FormatStyle where Self == SwissOptionalNumberFormatStyle {
    /// An optional number; see `swissNumber(fractionDigits:language:)`.
    static func swissOptionalNumber(
        fractionDigits: ClosedRange<Int> = 0...6,
        language: String = AppLanguage.current
    ) -> SwissOptionalNumberFormatStyle {
        SwissOptionalNumberFormatStyle(number: .swissNumber(fractionDigits: fractionDigits, language: language))
    }

    /// An optional amount of money; see `swissAmount(fractionDigits:language:)`.
    static func swissOptionalAmount(
        fractionDigits: ClosedRange<Int>,
        language: String = AppLanguage.current
    ) -> SwissOptionalNumberFormatStyle {
        SwissOptionalNumberFormatStyle(number: .swissAmount(fractionDigits: fractionDigits, language: language))
    }

    /// An optional amount of money with exactly `fractionDigits` decimals.
    static func swissOptionalAmount(
        exactFractionDigits fractionDigits: Int,
        language: String = AppLanguage.current
    ) -> SwissOptionalNumberFormatStyle {
        swissOptionalAmount(fractionDigits: fractionDigits...fractionDigits, language: language)
    }
}

/// A whole number in a field (days), shown without grouping and read by the
/// same rule as every other number field, without decimals.
struct SwissIntegerFormatStyle: ParseableFormatStyle {
    var locale: Locale

    func format(_ value: Int) -> String {
        value.formatted(.number.grouping(.never).locale(locale))
    }

    var parseStrategy: Strategy { Strategy() }

    struct Strategy: ParseStrategy {
        func parse(_ value: String) throws -> Int {
            let number = try SwissNumberParser.parse(value, maxFractionDigits: 0)
            guard let whole = Int(exactly: number) else { throw SwissNumberParser.Failure.invalid }
            return whole
        }
    }
}

extension FormatStyle where Self == SwissIntegerFormatStyle {
    /// A whole number in the app's Swiss locale.
    static func swissInteger(language: String = AppLanguage.current) -> SwissIntegerFormatStyle {
        SwissIntegerFormatStyle(locale: SwissFormat.uiLocale(for: language))
    }
}

// MARK: - Amounts

/// An amount in Swiss format ("CHF 1’234.50") with tabular digits, for
/// right-aligned amount columns.
struct AmountText: View {
    enum Style {
        /// Primary text colour.
        case plain
        /// Negative amounts in the negative colour.
        case signed
        /// Always the positive colour (money in).
        case income
        /// Always the negative colour (money out).
        case expense
        /// Secondary text colour.
        case secondary
    }

    let amount: Double
    var currency: String = "CHF"
    var style: Style = .plain
    var showsCurrency: Bool = true

    init(_ amount: Double, currency: String = "CHF", style: Style = .plain, showsCurrency: Bool = true) {
        self.amount = amount
        self.currency = currency
        self.style = style
        self.showsCurrency = showsCurrency
    }

    var body: some View {
        Text(verbatim: SwissFormat.money(amount, currency: currency, withCode: showsCurrency))
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .lineLimit(1)
            .foregroundStyle(color)
    }

    private var color: Color {
        switch style {
        case .plain: return AppTheme.textPrimary
        case .signed: return amount < 0 ? AppTheme.negative : AppTheme.textPrimary
        case .income: return AppTheme.positive
        case .expense: return AppTheme.negative
        case .secondary: return AppTheme.textSecondary
        }
    }
}

// MARK: - Status

/// A small capsule with a tinted background: "Paid", "Overdue", "Closed".
struct StatusBadge: View {
    enum Tone {
        case neutral, positive, warning, negative, info

        var color: Color {
            switch self {
            case .neutral: return AppTheme.textSecondary
            case .positive: return AppTheme.positive
            case .warning: return .orange
            case .negative: return AppTheme.negative
            case .info: return .blue
            }
        }
    }

    private let label: Text
    let tone: Tone
    var systemImage: String?

    init(_ text: LocalizedStringKey, tone: Tone = .neutral, systemImage: String? = nil) {
        self.label = Text(text)
        self.tone = tone
        self.systemImage = systemImage
    }

    init(text: LocalizedStringKey, tone: Tone = .neutral, systemImage: String? = nil) {
        self.init(text, tone: tone, systemImage: systemImage)
    }

    /// For user data or values that are not catalog keys.
    init(verbatim text: String, tone: Tone = .neutral, systemImage: String? = nil) {
        self.label = Text(verbatim: text)
        self.tone = tone
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).imageScale(.small)
            }
            label
        }
        .font(.caption.weight(.semibold))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .foregroundStyle(tone.color)
        .background(tone.color.opacity(0.14), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Help and validation

/// An ⓘ button that explains something in a popover.
struct InfoHint: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey

    @State private var isPresented = false

    init(title: LocalizedStringKey, message: LocalizedStringKey) {
        self.title = title
        self.message = message
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "info.circle")
                .foregroundStyle(AppTheme.textSecondary)
        }
        .buttonStyle(.borderless)
        .help(title)
        .accessibilityLabel(Text(title))
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                Text(message)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(width: 320, alignment: .leading)
        }
    }
}

/// An inline message under a field: why something is invalid, a warning, or a
/// hint. Shown in addition to disabling the action it blocks.
struct FieldMessage: View {
    enum Kind {
        case error, warning, info

        var color: Color {
            switch self {
            case .error: return AppTheme.negative
            case .warning: return .orange
            case .info: return AppTheme.textSecondary
            }
        }

        var symbolName: String {
            switch self {
            case .error: return "exclamationmark.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .info: return "info.circle"
            }
        }
    }

    private let text: Text
    let kind: Kind

    init(_ text: LocalizedStringKey, kind: Kind = .error) {
        self.text = Text(text)
        self.kind = kind
    }

    init(text: LocalizedStringKey, kind: Kind = .error) {
        self.init(text, kind: kind)
    }

    init(verbatim text: String, kind: Kind = .error) {
        self.text = Text(verbatim: text)
        self.kind = kind
    }

    /// For composed text, e.g. a localised prefix plus field names.
    init(_ text: Text, kind: Kind = .error) {
        self.text = text
        self.kind = kind
    }

    var body: some View {
        Label {
            text.fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: kind.symbolName)
        }
        .font(.caption)
        .foregroundStyle(kind.color)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Layout

/// A label on the leading side and its value on the trailing side.
struct KeyValueRow<Value: View>: View {
    private let label: Text
    private let value: Value

    init(_ label: LocalizedStringKey, @ViewBuilder value: () -> Value) {
        self.label = Text(label)
        self.value = value()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            label.foregroundStyle(AppTheme.textSecondary)
            Spacer(minLength: 8)
            value.multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

extension KeyValueRow where Value == Text {
    /// The value is shown verbatim (it is data, not a catalog key).
    init(_ label: LocalizedStringKey, value: String) {
        self.init(label) { Text(verbatim: value) }
    }

    init(label: LocalizedStringKey, value: String) {
        self.init(label, value: value)
    }
}

/// A titled group on a card background, matching `CardView`.
struct SectionCard<Content: View>: View {
    private let title: LocalizedStringKey?
    private let systemImage: String?
    private let content: Content

    init(_ title: LocalizedStringKey? = nil, systemImage: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                if let systemImage {
                    Label(title, systemImage: systemImage).font(.headline)
                } else {
                    Text(title).font(.headline)
                }
            }
            content
        }
        .padding(AppTheme.generalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            AppTheme.cardBackground,
            in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
                .strokeBorder(AppTheme.separator.opacity(0.6), lineWidth: 0.5)
        )
        .shadow(color: AppTheme.shadow.color, radius: AppTheme.shadow.radius,
                x: AppTheme.shadow.x, y: AppTheme.shadow.y)
    }
}

// MARK: - Address entry

/// Rows for a structured address (one field per row, for a grouped `Form`),
/// optionally followed by what a QR-bill still needs.
struct SwissAddressFields: View {
    @Binding var address: SwissAddress
    var includesName = true
    var includesCountry = true
    var showsQRValidation = false

    var body: some View {
        Group {
            if includesName {
                TextField(SwissAddress.Field.name.label, text: $address.name)
            }
            TextField(SwissAddress.Field.street.label, text: $address.street)
            TextField(SwissAddress.Field.buildingNumber.label, text: $address.buildingNumber)
            TextField(SwissAddress.Field.postalCode.label, text: $address.postalCode)
            TextField(SwissAddress.Field.town.label, text: $address.town)
            if includesCountry {
                TextField(SwissAddress.Field.countryCode.label, text: $address.countryCode)
                    .help(Text("Two-letter country code, e.g. CH or LI"))
            }
            if showsQRValidation, let message = qrMessage {
                FieldMessage(message, kind: .error)
            }
        }
        .autocorrectionDisabled()
    }

    /// "Missing for the QR-bill: Postal Code, Town" — or nil when complete.
    private var qrMessage: Text? {
        let missing = address.missingFieldsForQR.filter { includesName || $0 != .name }
        let tooLong = address.fieldsTooLongForQR
        if !missing.isEmpty {
            return Text("Missing for the QR-bill:") + Text(verbatim: " ") + list(missing)
        }
        if !tooLong.isEmpty {
            return Text("Too long for the QR-bill:") + Text(verbatim: " ") + list(tooLong)
        }
        return nil
    }

    private func list(_ fields: [SwissAddress.Field]) -> Text {
        fields.enumerated().reduce(Text(verbatim: "")) { text, element in
            text + Text(verbatim: element.offset == 0 ? "" : ", ") + Text(element.element.label)
        }
    }
}
