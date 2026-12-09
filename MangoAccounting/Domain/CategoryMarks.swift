// CategoryMarks.swift
//
// Marks the user sets on categories in Manage Categories: an expense
// category for goods and materials (ESTV Form 15a, Ziffer 2 b), and an
// income category whose income is no VAT turnover (MWSTG Art. 21 Abs. 2 and
// Art. 18 Abs. 2). A category is a name, so the marks are names too, stored
// under a key of their own: the category lists keep their format.

import SwiftUI

/// What a category can be marked as. Each mark belongs to one kind of entry.
enum CategoryMark: String, CaseIterable, Identifiable, Codable {
    /// An expense category for goods and materials that the business sells
    /// or uses in its products. Its payments are Form 15a, Ziffer 2 b.
    case goodsAndMaterials
    /// An income category whose income does not count towards the VAT
    /// threshold: supplies exempt under Art. 21 Abs. 2 MWSTG, and money that
    /// is no consideration under Art. 18 Abs. 2 MWSTG.
    case notVATTurnover

    var id: String { rawValue }

    /// The kind of entry whose categories take this mark.
    var kind: TransactionKind {
        switch self {
        case .goodsAndMaterials: return .expense
        case .notVATTurnover: return .income
        }
    }

    /// The mark a category of `kind` can take; nil for the private kinds.
    static func available(for kind: TransactionKind) -> CategoryMark? {
        allCases.first { $0.kind == kind }
    }

    var label: LocalizedStringKey {
        switch self {
        case .goodsAndMaterials: return "Goods and materials"
        case .notVATTurnover: return "Not VAT turnover"
        }
    }

    /// What the mark does, for the control that sets it.
    var help: LocalizedStringKey {
        switch self {
        case .goodsAndMaterials:
            return "Goods and materials: payments in this category buy goods or materials that the business sells or uses in its products. The annual report adds them up for Form 15a, item 2 b, and works out the cost of goods and the gross profit."
        case .notVATTurnover:
            return "Not VAT turnover: income in this category does not count towards the VAT threshold, such as supplies exempt under Art. 21 Abs. 2 MWSTG (medical treatment, teaching, renting property) or money that is not payment for a supply under Art. 18 Abs. 2 MWSTG (subsidies, donations). It still counts for the commercial register and full bookkeeping. An invoice that is open at the end of a year is left out as well once its payment is booked in this category and linked to the invoice in Record Payment; until then it counts. A line of “Receivables not invoiced in the app” is left out only if the line itself is marked “Not VAT turnover”. Services to foreign clients and exports count towards the VAT threshold; do not mark their categories."
        }
    }

    /// German wording for the change log and the export.
    var germanLabel: String {
        switch self {
        case .goodsAndMaterials: return "Waren und Material (Formular 15a, Ziffer 2 b)"
        case .notVATTurnover: return "Kein MWST-Umsatz (Art. 18 Abs. 2 und Art. 21 Abs. 2 MWSTG)"
        }
    }

    /// The mark's short German name, for the annual report ("Waren und
    /// Material"); the German of `label`.
    var germanName: String {
        switch self {
        case .goodsAndMaterials: return "Waren und Material"
        case .notVATTurnover: return "Kein MWST-Umsatz"
        }
    }
}

/// The marked categories, as names per mark.
///
/// Stored as JSON under `storageKey`: `{"goodsAndMaterials":["Materialaufwand"]}`.
/// Marks this version does not know (written by a later one) are kept as
/// read and written back unchanged.
///
/// Every name is stored, looked up and removed trimmed (`key`), the way the
/// report and the thresholds group bookings. Version 1.2 saved category
/// names as typed, so a list can hold "Material " while its bookings are
/// grouped as "Material"; both sides then meet on "Material".
struct CategoryMarks: Hashable {
    static let storageKey = "category_marks"

    /// Category names by the mark's raw value, each trimmed (`key`).
    private var names: [String: Set<String>] = [:]

    init() {}

    /// The marks in `data`; nil when `data` cannot be read.
    init?(data: Data) {
        guard let decoded = try? JSONDecoder().decode([String: [String]].self, from: data) else { return nil }
        names = decoded.mapValues { Set($0.map(Self.key).filter { !$0.isEmpty }) }
    }

    /// `name` as the marks store and compare it: trimmed, as
    /// `ReportTransaction` and `ThresholdRevenue.incomeByCategory` trim a
    /// booking's category. Spaces inside the name are kept, as they are there.
    static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// JSON with sorted keys and names, so the same marks always store the
    /// same bytes.
    var encoded: Data {
        let sorted = names.filter { !$0.value.isEmpty }.mapValues { $0.sorted() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(sorted)) ?? Data("{}".utf8)
    }

    var isEmpty: Bool { names.values.allSatisfy(\.isEmpty) }

    /// The categories that carry `mark`.
    func categories(_ mark: CategoryMark) -> Set<String> {
        names[mark.rawValue] ?? []
    }

    /// Whether the category `name` carries `mark`. Both a listed name and a
    /// booking's category are compared trimmed (`key`).
    func contains(_ mark: CategoryMark, _ name: String) -> Bool {
        categories(mark).contains(Self.key(name))
    }

    /// The mark of the category `name` of `kind`, if it has one.
    func mark(of name: String, kind: TransactionKind) -> CategoryMark? {
        CategoryMark.available(for: kind).flatMap { contains($0, name) ? $0 : nil }
    }

    /// Sets or clears `mark` on the category `name`, stored trimmed (`key`).
    mutating func set(_ mark: CategoryMark, _ name: String, _ isOn: Bool) {
        let name = Self.key(name)
        if isOn {
            guard !name.isEmpty else { return }
            names[mark.rawValue, default: []].insert(name)
        } else {
            names[mark.rawValue]?.remove(name)
            if names[mark.rawValue]?.isEmpty == true { names[mark.rawValue] = nil }
        }
    }

    // MARK: - Stored marks

    /// The stored marks. Stored marks that cannot be read read as none; they
    /// are first copied, once and unchanged, to "<key>-unreadable", where the
    /// data export finds them, since the next change writes over the key.
    static func load(from defaults: UserDefaults) -> CategoryMarks {
        guard let data = defaults.data(forKey: storageKey) else { return CategoryMarks() }
        if let marks = CategoryMarks(data: data) { return marks }
        if defaults.object(forKey: storageKey + "-unreadable") == nil {
            defaults.set(data, forKey: storageKey + "-unreadable")
        }
        return CategoryMarks()
    }

    /// Stores the marks; an empty set of marks removes the key, so books
    /// without marks store exactly what they stored before marks existed.
    func save(to defaults: UserDefaults) {
        if isEmpty {
            defaults.removeObject(forKey: Self.storageKey)
        } else {
            defaults.set(encoded, forKey: Self.storageKey)
        }
    }
}
