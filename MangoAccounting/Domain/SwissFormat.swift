// SwissFormat.swift
//
// One place that turns amounts, dates and rates into text, in Swiss
// conventions: "CHF 1’234.50", "22.11.2026", "8.1 %".
//
// Built by hand rather than with a locale-driven formatter so the output does
// not change with the machine's settings or ICU version (the system's de_CH
// grouping character has itself changed between releases) and so the in-app
// language "frk", which no locale knows, formats like de_CH.

import Foundation

enum SwissFormat {

    /// Thousands separator for amounts shown to people ("1’234.50").
    static let groupingSeparator = "\u{2019}"
    /// Typographic minus for negative amounts ("−1’234.50").
    static let minusSign = "\u{2212}"

    // MARK: - Money

    /// "CHF 1’234.50", or "1’234.50" without the code. Negative: "CHF −1’234.50".
    static func chf(_ amount: Double, withCode: Bool = true) -> String {
        money(amount, currency: "CHF", withCode: withCode)
    }

    /// Like `chf` for any ISO currency code ("EUR 1’234.50").
    static func money(_ amount: Double, currency: String = "CHF", withCode: Bool = true) -> String {
        let number = grouped(amount, separator: groupingSeparator, minus: minusSign)
        return withCode ? "\(currency) \(number)" : number
    }

    /// "1’234.50" — an amount without a currency code.
    static func amount(_ amount: Double) -> String {
        grouped(amount, separator: groupingSeparator, minus: minusSign)
    }

    /// "1 234.50" — the QR-bill payment part prints amounts with a space as
    /// thousands separator (SIX Implementation Guidelines, section 3.5.3).
    static func slipAmount(_ amount: Double) -> String {
        grouped(amount, separator: " ", minus: "-")
    }

    /// "1234.50" / "-1234.50" — no grouping, ASCII minus, for CSV files and
    /// other machine-read text.
    static func plain(_ amount: Double) -> String {
        grouped(amount, separator: "", minus: "-")
    }

    /// Rounds to rappen (half away from zero) and groups the integer digits.
    private static func grouped(_ amount: Double, separator: String, minus: String) -> String {
        let rounded = Money.roundToCents(amount)
        let digits = String(format: "%.2f", abs(rounded))
        let parts = digits.split(separator: ".", maxSplits: 1).map(String.init)
        let integer = parts.first ?? "0"
        let fraction = parts.count > 1 ? parts[1] : "00"

        var groups: [String] = []
        var remainder = Substring(integer)
        while remainder.count > 3 {
            groups.insert(String(remainder.suffix(3)), at: 0)
            remainder = remainder.dropLast(3)
        }
        groups.insert(String(remainder), at: 0)

        let sign = rounded < 0 ? minus : ""
        return sign + groups.joined(separator: separator) + "." + fraction
    }

    // MARK: - Other numbers

    /// "8.1 %", "40 %", "0.9 %" — at most two decimals, trailing zeros dropped.
    static func percent(_ value: Double) -> String {
        "\(decimal(value, maxFractionDigits: 2)) %"
    }

    /// "1’234" — a whole number such as a count, grouped like amounts. Text
    /// that interpolates an `Int` directly formats it with the window locale,
    /// which has no number format for Oberfränkisch ("frk"); counts that can
    /// exceed 999 go through this instead.
    static func count(_ value: Int) -> String {
        decimal(Double(value), maxFractionDigits: 0)
    }

    /// A plain number with grouping and at most `maxFractionDigits` decimals
    /// (trailing zeros dropped): "1’234.5" kilometres, "2" hours.
    static func decimal(_ value: Double, maxFractionDigits: Int = 2) -> String {
        guard value.isFinite else { return "0" }
        let digits = max(0, min(6, maxFractionDigits))
        var text = String(format: "%.\(digits)f", abs(value))
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        let parts = text.split(separator: ".", maxSplits: 1).map(String.init)
        var groups: [String] = []
        var remainder = Substring(parts.first ?? "0")
        while remainder.count > 3 {
            groups.insert(String(remainder.suffix(3)), at: 0)
            remainder = remainder.dropLast(3)
        }
        groups.insert(String(remainder), at: 0)
        let integer = groups.joined(separator: groupingSeparator)
        let isZero = text.allSatisfy { $0 == "0" || $0 == "." }
        let sign = value < 0 && !isZero ? minusSign : ""
        return sign + integer + (parts.count > 1 ? "." + parts[1] : "")
    }

    // MARK: - Dates

    private static func makeFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = FiscalCalendar.calendar
        formatter.timeZone = FiscalCalendar.timeZone
        formatter.dateFormat = format
        return formatter
    }

    private static let dateFormatter = makeFormatter("dd.MM.yyyy")
    private static let dateTimeFormatter = makeFormatter("dd.MM.yyyy HH:mm")

    /// "22.11.2026", read in Swiss time whatever the machine's time zone.
    static func date(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }

    /// "22.11.2026 13:05", Swiss time.
    static func dateTime(_ date: Date) -> String {
        dateTimeFormatter.string(from: date)
    }

    // MARK: - Locale for the UI

    /// A locale Foundation can resolve for formatting in the UI: de_CH for "de"
    /// and "frk" (which no locale knows), en_CH for "en", xx_CH for fr/it.
    static func uiLocale(for language: String) -> Locale {
        switch language {
        case "de", "frk": return Locale(identifier: "de_CH")
        case "en": return Locale(identifier: "en_CH")
        case "fr": return Locale(identifier: "fr_CH")
        case "it": return Locale(identifier: "it_CH")
        default: return Locale(identifier: language)
        }
    }

    /// `uiLocale(for:)` of the language chosen in Settings.
    static var uiLocale: Locale {
        uiLocale(for: AppLanguage.current)
    }
}
