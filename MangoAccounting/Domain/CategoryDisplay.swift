// CategoryDisplay.swift
//
// How a stored category name is shown.
//
// Category names are user data and are displayed verbatim — never as
// localisation keys, which would let a name such as "Save" or "**x**" be
// translated or rendered as Markdown. The one exception is the reserved key
// "Car Expenses": the app seeds it, the Fahrtenbuch is keyed on it, and it is
// displayed through the catalog key "Car expenses" (see `displayKey`).

import SwiftUI

enum CategoryDisplay {

    /// Reserved category the Fahrtenbuch (logbook) is keyed on. Equal to
    /// `ReportGenerator.carExpensesCategory`.
    static let carExpensesKey = "Car Expenses"

    /// Catalog key of the reserved category's display name. It differs from the
    /// stored name only in case: the English names of the other Swiss standard
    /// categories are in sentence case ("Rent and premises"), and the stored
    /// name must stay "Car Expenses" because users' data holds it.
    static let carExpensesDisplayKey = "Car expenses"

    /// The catalog key under which `raw` is displayed (display mapping only;
    /// the stored name is never changed).
    static func displayKey(_ raw: String) -> String {
        raw == carExpensesKey ? carExpensesDisplayKey : raw
    }

    /// Category names that are catalog keys rather than user text.
    static let reservedKeys: Set<String> = [carExpensesKey]

    /// Catalog key shown for an entry without a category.
    static let uncategorizedKey = "Uncategorized"

    /// Catalog keys of the income statement's lines for the entries without
    /// a category. Their German is the PDF's wording (`germanName`), so the
    /// app and the PDF name the line alike.
    static let uncategorizedIncomeLineKey: LocalizedStringKey = "Miscellaneous income"
    static let uncategorizedExpenseLineKey: LocalizedStringKey = "Miscellaneous expenses"
    /// The same keys as plain strings, for the reserved names.
    static let uncategorizedLineKeys = ["Miscellaneous income", "Miscellaneous expenses"]

    /// Catalog keys of the same lines when a category of the user has their
    /// name (`collidesWithUncategorizedLine`): "(no category)" tells them apart.
    static let qualifiedUncategorizedIncomeLineKey: LocalizedStringKey = "Miscellaneous income (no category)"
    static let qualifiedUncategorizedExpenseLineKey: LocalizedStringKey = "Miscellaneous expenses (no category)"

    /// What the German annual report adds to the line of the entries without
    /// a category when a category of the user has its name.
    static let germanNoCategorySuffix = " (ohne Kategorie)"

    /// Whether a category `name` of `kind` reads like the line of the entries
    /// without a category: in the German annual report ("Sonstige
    /// Ausgaben") or in the app in any of its languages ("Miscellaneous
    /// expenses"), ignoring case and accents. New categories cannot take
    /// these names (`CategoryRules.reservedNames`), but version 1.2 reserved
    /// none, so its books can hold one.
    static func collidesWithUncategorizedLine(_ name: String, kind: TransactionKind) -> Bool {
        let lineKey: String
        switch kind {
        case .income: lineKey = uncategorizedLineKeys[0]
        case .expense: lineKey = uncategorizedLineKeys[1]
        case .privateWithdrawal, .privateContribution: return false
        }
        func folded(_ text: String) -> String {
            text.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        let target = folded(name)
        guard !target.isEmpty else { return false }
        let labels = [germanName(nil, kind: kind)]
            + ["en", "de", "frk"].map { AppLanguage.localized(lineKey, language: $0) }
        return labels.contains { folded($0) == target }
    }

    static func isReserved(_ raw: String) -> Bool {
        reservedKeys.contains(raw)
    }

    /// The category as a SwiftUI text: localised for the reserved key and for a
    /// missing category, verbatim otherwise.
    static func text(_ raw: String?) -> Text {
        let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty { return Text(LocalizedStringKey(uncategorizedKey)) }
        if isReserved(name) { return Text(LocalizedStringKey(displayKey(name))) }
        return Text(verbatim: name)
    }

    /// The category as a plain string in the in-app language — for chart
    /// legends, exports and anything else that cannot take a `Text`.
    static func uiName(_ raw: String?, language: String = AppLanguage.current) -> String {
        let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty { return AppLanguage.localized(uncategorizedKey, language: language) }
        if isReserved(name) { return AppLanguage.localized(displayKey(name), language: language) }
        return name
    }

    /// The category as it appears in the German annual report and journal.
    ///
    /// - Parameter kind: decides the wording for an entry without a category.
    static func germanName(_ raw: String?, kind: TransactionKind? = nil) -> String {
        let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name == carExpensesKey { return "Fahrzeugaufwand" }
        guard name.isEmpty else { return name }
        switch kind {
        case .income: return "Sonstige Einnahmen"
        case .expense, .none: return "Sonstige Ausgaben"
        case .privateWithdrawal, .privateContribution: return kind?.germanLabel ?? ""
        }
    }
}

/// Swiss standard categories for a new ledger, oriented on the KMU-Kontenrahmen
/// (Swiss SME chart of accounts) classes 3 (Ertrag) and 4–6 (Aufwand).
enum SwissCategoryPresets {

    struct Preset: Hashable {
        let german: String
        let english: String
    }

    static let income: [Preset] = [
        Preset(german: "Dienstleistungsertrag", english: "Service revenue"),
        Preset(german: "Warenverkauf", english: "Sales of goods"),
        Preset(german: "Übriger Ertrag", english: "Other income"),
    ]

    /// "Car Expenses" is the reserved key in both languages; it is displayed
    /// through `CategoryDisplay`.
    static let expense: [Preset] = [
        Preset(german: "Materialaufwand", english: "Materials and goods"),
        Preset(german: "Fremdleistungen", english: "Subcontractors"),
        Preset(german: "Raumaufwand (Miete)", english: "Rent and premises"),
        Preset(german: "Unterhalt und Reparaturen", english: "Maintenance and repairs"),
        Preset(german: CategoryDisplay.carExpensesKey, english: CategoryDisplay.carExpensesKey),
        Preset(german: "Versicherungen und Gebühren", english: "Insurance and fees"),
        Preset(german: "Energie", english: "Energy"),
        Preset(german: "Verwaltung und Informatik", english: "Administration and IT"),
        Preset(german: "Telefon und Internet", english: "Phone and internet"),
        Preset(german: "Werbung", english: "Advertising"),
        Preset(german: "Reisen und Spesen", english: "Travel and expenses"),
        Preset(german: "Weiterbildung", english: "Training"),
        Preset(german: "AHV/IV/EO-Beiträge (eigene)", english: "Own AHV/IV/EO contributions"),
        Preset(german: "Bankspesen und Zinsen", english: "Bank charges and interest"),
        Preset(german: "Übriger Betriebsaufwand", english: "Other operating expenses"),
    ]

    /// Category names in the language a new user works in: German for "de" and
    /// "frk", English otherwise.
    static func presets(for language: String) -> (income: [String], expense: [String]) {
        let german = language == "de" || language == "frk"
        func names(_ list: [Preset]) -> [String] { list.map { german ? $0.german : $0.english } }
        return (names(income), names(expense))
    }
}
