// BalanceSheetInputs.swift
//
// The balance-sheet figures the ledger cannot derive, entered per fiscal year.

import Foundation

/// Year-end figures typed in by the user, in CHF. Nil means "not entered",
/// which is different from zero: the report flags a missing figure instead of
/// printing CHF 0.
struct BalanceSheetInputs: Codable, Hashable {
    /// Flüssige Mittel (bank and cash) on 31 December.
    var liquidAssets: Double?
    /// Darlehen und übrige Verbindlichkeiten (loans and other debts) on 31
    /// December. Before 2.0 this was the only liabilities figure.
    var liabilities: Double?
    /// Kreditoren: unpaid supplier invoices on 31 December.
    var payables: Double?
    /// Receivables that were not invoiced through the app, on 31 December.
    var otherReceivables: Double?

    // Opening values, used only when the previous year has no 31 December
    // figures of its own (typically the first year kept in the app); see
    // `BalanceSheetStore.usesOpeningValues(for:)`.
    var openingLiquidAssets: Double?
    var openingLiabilities: Double?
    var openingPayables: Double?
    var openingOtherReceivables: Double?

    /// Show an unexplained equity difference as a private withdrawal or
    /// contribution ("Saldo, rechnerisch ermittelt") so the statements tie.
    var treatDifferenceAsPrivate: Bool

    /// The year-end lists behind the figures, keyed like the figures
    /// ("liquidAssets", "openingPayables", …; see `BalanceSheetList`). A
    /// figure with lines equals their sum; a figure without lines is a total
    /// typed in before the lists existed. Change lines with
    /// `setLines(_:for:opening:)`, which keeps the total equal to their sum.
    var lines: [String: [BalanceSheetLine]]

    init(
        liquidAssets: Double? = nil,
        liabilities: Double? = nil,
        payables: Double? = nil,
        otherReceivables: Double? = nil,
        openingLiquidAssets: Double? = nil,
        openingLiabilities: Double? = nil,
        openingPayables: Double? = nil,
        openingOtherReceivables: Double? = nil,
        treatDifferenceAsPrivate: Bool = false,
        lines: [String: [BalanceSheetLine]] = [:]
    ) {
        self.liquidAssets = liquidAssets
        self.liabilities = liabilities
        self.payables = payables
        self.otherReceivables = otherReceivables
        self.openingLiquidAssets = openingLiquidAssets
        self.openingLiabilities = openingLiabilities
        self.openingPayables = openingPayables
        self.openingOtherReceivables = openingOtherReceivables
        self.treatDifferenceAsPrivate = treatDifferenceAsPrivate
        self.lines = [:]
        for list in BalanceSheetList.allCases {
            for opening in [false, true] {
                if let listLines = lines[list.key(opening: opening)] {
                    setLines(listLines, for: list, opening: opening)
                }
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case liquidAssets, liabilities, payables, otherReceivables
        case openingLiquidAssets, openingLiabilities, openingPayables, openingOtherReceivables
        case treatDifferenceAsPrivate
        case lines
    }

    /// Reads the two-field shape written before 2.0 as well: every key is
    /// optional.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        liquidAssets = try container.decodeIfPresent(Double.self, forKey: .liquidAssets)
        liabilities = try container.decodeIfPresent(Double.self, forKey: .liabilities)
        payables = try container.decodeIfPresent(Double.self, forKey: .payables)
        otherReceivables = try container.decodeIfPresent(Double.self, forKey: .otherReceivables)
        openingLiquidAssets = try container.decodeIfPresent(Double.self, forKey: .openingLiquidAssets)
        openingLiabilities = try container.decodeIfPresent(Double.self, forKey: .openingLiabilities)
        openingPayables = try container.decodeIfPresent(Double.self, forKey: .openingPayables)
        openingOtherReceivables = try container.decodeIfPresent(Double.self, forKey: .openingOtherReceivables)
        treatDifferenceAsPrivate = try container.decodeIfPresent(Bool.self, forKey: .treatDifferenceAsPrivate) ?? false
        // Lists of an unknown figure are dropped; each known list sets its
        // figure, so the totals always equal the sums of the lines. A list
        // that cannot be read is dropped on its own: its figure keeps the
        // stored total (shown as not itemised), and the other lists stay.
        let storedLines = (try? container.decodeIfPresent([String: StoredList].self, forKey: .lines)) ?? [:]
        lines = [:]
        for list in BalanceSheetList.allCases {
            for opening in [false, true] {
                if let listLines = storedLines[list.key(opening: opening)]?.lines {
                    setLines(listLines, for: list, opening: opening)
                }
            }
        }
    }

    /// One stored list; nil lines when it cannot be read.
    private struct StoredList: Decodable {
        let lines: [BalanceSheetLine]?

        init(from decoder: Decoder) throws {
            lines = try? [BalanceSheetLine](from: decoder)
        }
    }

    /// Nil values are left out, so a 2.0 entry with only the original two
    /// figures has exactly the shape an older build wrote and reads. An older
    /// build ignores the lines and reads the totals, which equal their sums.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(liquidAssets, forKey: .liquidAssets)
        try container.encodeIfPresent(liabilities, forKey: .liabilities)
        try container.encodeIfPresent(payables, forKey: .payables)
        try container.encodeIfPresent(otherReceivables, forKey: .otherReceivables)
        try container.encodeIfPresent(openingLiquidAssets, forKey: .openingLiquidAssets)
        try container.encodeIfPresent(openingLiabilities, forKey: .openingLiabilities)
        try container.encodeIfPresent(openingPayables, forKey: .openingPayables)
        try container.encodeIfPresent(openingOtherReceivables, forKey: .openingOtherReceivables)
        if treatDifferenceAsPrivate {
            try container.encode(true, forKey: .treatDifferenceAsPrivate)
        }
        if !lines.isEmpty {
            try container.encode(lines, forKey: .lines)
        }
    }

    /// True when nothing was entered.
    var isEmpty: Bool {
        [liquidAssets, liabilities, payables, otherReceivables,
         openingLiquidAssets, openingLiabilities, openingPayables, openingOtherReceivables]
            .allSatisfy { $0 == nil } && !treatDifferenceAsPrivate
    }

    /// Whether any closing (31 December) figure was entered.
    var hasClosingValues: Bool {
        [liquidAssets, liabilities, payables, otherReceivables].contains { $0 != nil }
    }
}

/// Balance-sheet inputs per fiscal year, stored in UserDefaults under
/// "balanceSheetInputs" as JSON `{ "2025": { … }, … }` — the format used since
/// the balance sheet was introduced.
struct BalanceSheetStore {

    static let storageKey = "balanceSheetInputs"

    var defaults: UserDefaults = .standard

    /// Every stored year. An unreadable value reads as empty.
    func all() -> [String: BalanceSheetInputs] {
        Self.decode(defaults.data(forKey: Self.storageKey) ?? Data())
    }

    func inputs(for year: Int) -> BalanceSheetInputs? {
        all()[FiscalCalendar.yearText(year)]
    }

    /// Whether the year has anything entered at all, including only opening
    /// values or only the "treat difference as private" switch. Not the test
    /// for opening values: see `usesOpeningValues(for:)`.
    func hasInputs(for year: Int) -> Bool {
        guard let inputs = inputs(for: year) else { return false }
        return !inputs.isEmpty
    }

    /// Whether the year has at least one 31 December figure entered.
    func hasClosingValues(for year: Int) -> Bool {
        inputs(for: year)?.hasClosingValues == true
    }

    /// Whether `year` starts from its own opening values: only when the
    /// previous year has no 31 December figure to carry over. A previous year
    /// holding only the switch or only opening values does not count.
    func usesOpeningValues(for year: Int) -> Bool {
        !hasClosingValues(for: year - 1)
    }

    /// Stores the year's inputs; nil or empty inputs remove the year.
    func set(_ inputs: BalanceSheetInputs?, for year: Int) {
        var stored = all()
        let key = FiscalCalendar.yearText(year)
        if let inputs, !inputs.isEmpty {
            stored[key] = inputs
        } else {
            stored.removeValue(forKey: key)
        }
        if let data = Self.encode(stored) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    static func decode(_ data: Data) -> [String: BalanceSheetInputs] {
        guard !data.isEmpty else { return [:] }
        return (try? JSONDecoder().decode([String: BalanceSheetInputs].self, from: data)) ?? [:]
    }

    static func encode(_ inputs: [String: BalanceSheetInputs]) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(inputs)
    }
}
