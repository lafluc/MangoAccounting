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
    /// Waren- und Materialvorräte: the stock of goods and materials on 31
    /// December.
    var stock: Double?

    // Opening values, used only when the previous year has no 31 December
    // figures of its own (typically the first year kept in the app); see
    // `BalanceSheetStore.usesOpeningValues(for:)`.
    var openingLiquidAssets: Double?
    var openingLiabilities: Double?
    var openingPayables: Double?
    var openingOtherReceivables: Double?
    var openingStock: Double?

    /// Naturalbezüge aus dem eigenen Geschäft: goods of the business taken
    /// for private use during the year. A figure for the whole year, not for
    /// a date.
    var ownGoodsUse: Double?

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
        stock: Double? = nil,
        openingLiquidAssets: Double? = nil,
        openingLiabilities: Double? = nil,
        openingPayables: Double? = nil,
        openingOtherReceivables: Double? = nil,
        openingStock: Double? = nil,
        ownGoodsUse: Double? = nil,
        treatDifferenceAsPrivate: Bool = false,
        lines: [String: [BalanceSheetLine]] = [:]
    ) {
        self.liquidAssets = liquidAssets
        self.liabilities = liabilities
        self.payables = payables
        self.otherReceivables = otherReceivables
        self.stock = stock
        self.openingLiquidAssets = openingLiquidAssets
        self.openingLiabilities = openingLiabilities
        self.openingPayables = openingPayables
        self.openingOtherReceivables = openingOtherReceivables
        self.openingStock = openingStock
        self.ownGoodsUse = ownGoodsUse
        self.treatDifferenceAsPrivate = treatDifferenceAsPrivate
        self.lines = [:]
        for list in BalanceSheetList.allCases {
            for opening in list.openings {
                if let listLines = lines[list.key(opening: opening)] {
                    setLines(listLines, for: list, opening: opening)
                }
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case liquidAssets, liabilities, payables, otherReceivables, stock
        case openingLiquidAssets, openingLiabilities, openingPayables, openingOtherReceivables, openingStock
        case ownGoodsUse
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
        stock = try container.decodeIfPresent(Double.self, forKey: .stock)
        openingLiquidAssets = try container.decodeIfPresent(Double.self, forKey: .openingLiquidAssets)
        openingLiabilities = try container.decodeIfPresent(Double.self, forKey: .openingLiabilities)
        openingPayables = try container.decodeIfPresent(Double.self, forKey: .openingPayables)
        openingOtherReceivables = try container.decodeIfPresent(Double.self, forKey: .openingOtherReceivables)
        openingStock = try container.decodeIfPresent(Double.self, forKey: .openingStock)
        ownGoodsUse = try container.decodeIfPresent(Double.self, forKey: .ownGoodsUse)
        treatDifferenceAsPrivate = try container.decodeIfPresent(Bool.self, forKey: .treatDifferenceAsPrivate) ?? false
        // Lists of an unknown figure are dropped; each known list sets its
        // figure, so the totals always equal the sums of the lines. A known
        // list that cannot be read makes the whole entry unreadable: the
        // store then keeps the year's JSON as it is, where dropping the list
        // would lose its lines on the next save.
        let storedLines = try container.decodeIfPresent([String: StoredList].self, forKey: .lines) ?? [:]
        lines = [:]
        for list in BalanceSheetList.allCases {
            for opening in list.openings {
                guard let stored = storedLines[list.key(opening: opening)] else { continue }
                guard let listLines = stored.lines else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .lines, in: container,
                        debugDescription: "The list \(list.key(opening: opening)) cannot be read."
                    )
                }
                setLines(listLines, for: list, opening: opening)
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
        try container.encodeIfPresent(stock, forKey: .stock)
        try container.encodeIfPresent(openingLiquidAssets, forKey: .openingLiquidAssets)
        try container.encodeIfPresent(openingLiabilities, forKey: .openingLiabilities)
        try container.encodeIfPresent(openingPayables, forKey: .openingPayables)
        try container.encodeIfPresent(openingOtherReceivables, forKey: .openingOtherReceivables)
        try container.encodeIfPresent(openingStock, forKey: .openingStock)
        try container.encodeIfPresent(ownGoodsUse, forKey: .ownGoodsUse)
        if treatDifferenceAsPrivate {
            try container.encode(true, forKey: .treatDifferenceAsPrivate)
        }
        if !lines.isEmpty {
            try container.encode(lines, forKey: .lines)
        }
    }

    /// True when nothing was entered.
    var isEmpty: Bool {
        [liquidAssets, liabilities, payables, otherReceivables, stock,
         openingLiquidAssets, openingLiabilities, openingPayables, openingOtherReceivables, openingStock,
         ownGoodsUse]
            .allSatisfy { $0 == nil } && !treatDifferenceAsPrivate
    }

    /// Whether any closing (31 December) figure was entered. The goods taken
    /// for private use are a figure of the year, not of 31 December.
    var hasClosingValues: Bool {
        [liquidAssets, liabilities, payables, otherReceivables, stock].contains { $0 != nil }
    }
}

/// Balance-sheet inputs per fiscal year, stored in UserDefaults under
/// "balanceSheetInputs" as JSON `{ "2025": { … }, … }` — the format used since
/// the balance sheet was introduced.
///
/// Each year is decoded on its own. A year whose JSON cannot be decoded (a
/// damaged entry, or a shape this version does not know) is kept byte for
/// byte and written back unchanged on every save; it reads as unreadable,
/// not as empty, and cannot be changed. When the stored value is not a JSON
/// object at all, every year reads as unreadable and nothing is written, so
/// the stored bytes stay as they are. Reading never writes.
struct BalanceSheetStore {

    static let storageKey = "balanceSheetInputs"

    /// Where `startOver(_:)` keeps the stored JSON of years this version
    /// could not read, unchanged: `{ "2024": … }`, with a later copy of the
    /// same year under "2024-2". Export All Data writes it out
    /// (`DataExport.keptUnreadableValues`).
    static let keptUnreadableKey = "balanceSheetInputs-unreadable"

    var defaults: UserDefaults = .standard

    /// The contents as `snapshot()` read them; nil for a store that reads
    /// `defaults` on every call.
    private var readOnce: Contents?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// What the stored JSON holds, year by year.
    struct Contents: Equatable {
        /// The years that could be read, keyed like the JSON ("2025").
        var years: [String: BalanceSheetInputs] = [:]
        /// The stored JSON of each year that could not be read.
        var unreadable: [String: Data] = [:]
        /// The stored value is not a JSON object: no year can be read or written.
        var isDamaged = false
    }

    func contents() -> Contents {
        readOnce ?? Self.contents(of: defaults.data(forKey: Self.storageKey) ?? Data())
    }

    /// The store as it stands now, decoded once, for many reads in a row:
    /// every read of the store decodes the stored JSON again, and building
    /// one annual report reads it many times. For reading only: it does not
    /// see later changes, and it refuses to write.
    func snapshot() -> BalanceSheetStore {
        var copy = self
        copy.readOnce = contents()
        return copy
    }

    /// Every stored year that could be read.
    func all() -> [String: BalanceSheetInputs] {
        contents().years
    }

    /// Every year with stored figures, whether they can be read or not.
    func storedYears() -> [Int] {
        let stored = contents()
        return Set(stored.years.keys).union(stored.unreadable.keys).compactMap { Int($0) }.sorted()
    }

    /// Whether the year's stored figures cannot be read. They are then
    /// unknown, not missing, and the year cannot be changed.
    func isUnreadable(_ year: Int) -> Bool {
        let stored = contents()
        return stored.isDamaged || stored.unreadable[FiscalCalendar.yearText(year)] != nil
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
    /// holding only the switch or only opening values does not count. A
    /// previous year that cannot be read may have such figures, so the year
    /// does not start from opening values then.
    func usesOpeningValues(for year: Int) -> Bool {
        !hasClosingValues(for: year - 1) && !isUnreadable(year - 1)
    }

    /// Whether `year` takes its stock of goods and materials on 1 January
    /// from its own opening value: with the other opening values
    /// (`usesOpeningValues(for:)`), and also when the previous year has
    /// year-end figures but no stock entered, as for a business that starts
    /// keeping its stock in the app after a year that may already be filed.
    /// Not when the previous year cannot be read.
    func usesOpeningStock(for year: Int) -> Bool {
        if usesOpeningValues(for: year) { return true }
        guard !isUnreadable(year - 1) else { return false }
        return inputs(for: year - 1)?.figure(.stock).isEntered != true
    }

    /// Stores the year's inputs; nil or empty inputs remove the year. The
    /// other years are written back as they were read, an unreadable one byte
    /// for byte. Refused (false) for a year that cannot be read, when the
    /// stored value is damaged, and by a `snapshot()`.
    @discardableResult
    func set(_ inputs: BalanceSheetInputs?, for year: Int) -> Bool {
        guard readOnce == nil else { return false }
        var stored = contents()
        let key = FiscalCalendar.yearText(year)
        guard !stored.isDamaged, stored.unreadable[key] == nil else { return false }
        if let inputs, !inputs.isEmpty {
            stored.years[key] = inputs
        } else {
            stored.years.removeValue(forKey: key)
        }
        guard let data = Self.encode(stored) else { return false }
        defaults.set(data, forKey: Self.storageKey)
        return true
    }

    /// Starts a year whose stored figures cannot be read over without
    /// figures: its stored JSON moves, unchanged, to the copies kept under
    /// `keptUnreadableKey`, and the year then reads as empty. Returns the
    /// moved JSON; nil, with nothing changed, when the year can be read, when
    /// the stored value is damaged as a whole, when the kept copies cannot
    /// be read (they are never written over), and for a `snapshot()`.
    @discardableResult
    func startOver(_ year: Int) -> Data? {
        guard readOnce == nil else { return nil }
        var stored = contents()
        let key = FiscalCalendar.yearText(year)
        guard !stored.isDamaged, let raw = stored.unreadable[key] else { return nil }
        var kept: [String: Data] = [:]
        if let existing = defaults.data(forKey: Self.keptUnreadableKey), !existing.isEmpty {
            guard let members = JSONObjectSlices.members(of: existing) else { return nil }
            kept = Dictionary(members.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        }
        var name = key
        var copy = 2
        while kept[name] != nil {
            name = "\(key)-\(copy)"
            copy += 1
        }
        kept[name] = raw
        stored.unreadable.removeValue(forKey: key)
        guard let keptData = JSONObjectSlices.object(kept), let data = Self.encode(stored) else { return nil }
        defaults.set(keptData, forKey: Self.keptUnreadableKey)
        defaults.set(data, forKey: Self.storageKey)
        return raw
    }

    /// Takes back `startOver(_:)` of `year`, whose stored JSON was `raw`: the
    /// JSON returns as the year's stored figures, and its latest kept copy
    /// goes. Refused (false) once the year has figures again, and by a
    /// `snapshot()`.
    @discardableResult
    func putBack(_ year: Int, raw: Data) -> Bool {
        guard readOnce == nil else { return false }
        var stored = contents()
        let key = FiscalCalendar.yearText(year)
        guard !stored.isDamaged, stored.years[key] == nil, stored.unreadable[key] == nil else { return false }
        stored.unreadable[key] = raw
        guard let data = Self.encode(stored) else { return false }
        if let existing = defaults.data(forKey: Self.keptUnreadableKey),
           let members = JSONObjectSlices.members(of: existing) {
            var kept = Dictionary(members.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
            let copyNumber = { (name: String) in name == key ? 1 : Int(name.dropFirst(key.count + 1)) ?? 0 }
            let copies = kept.filter { name, value in
                value == raw && (name == key || name.hasPrefix(key + "-"))
            }
            if let latest = copies.keys.max(by: { copyNumber($0) < copyNumber($1) }) {
                kept.removeValue(forKey: latest)
                if kept.isEmpty {
                    defaults.removeObject(forKey: Self.keptUnreadableKey)
                } else if let keptData = JSONObjectSlices.object(kept) {
                    defaults.set(keptData, forKey: Self.keptUnreadableKey)
                }
            }
        }
        defaults.set(data, forKey: Self.storageKey)
        return true
    }

    /// The stored JSON, each year decoded on its own.
    static func contents(of data: Data) -> Contents {
        guard !data.isEmpty else { return Contents() }
        guard let members = JSONObjectSlices.members(of: data) else { return Contents(isDamaged: true) }
        var contents = Contents()
        for (key, value) in members {
            if let inputs = try? JSONDecoder().decode(BalanceSheetInputs.self, from: value) {
                contents.years[key] = inputs
            } else {
                contents.unreadable[key] = value
            }
        }
        return contents
    }

    /// The years that can be read; see `contents(of:)` for the others.
    static func decode(_ data: Data) -> [String: BalanceSheetInputs] {
        contents(of: data).years
    }

    static func encode(_ inputs: [String: BalanceSheetInputs]) -> Data? {
        encode(Contents(years: inputs))
    }

    /// Readable years encoded with sorted keys, as before 2.0, and each
    /// unreadable year's stored JSON unchanged; nil for damaged contents.
    static func encode(_ contents: Contents) -> Data? {
        guard !contents.isDamaged else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var members = contents.unreadable
        for (key, inputs) in contents.years {
            guard let data = try? encoder.encode(inputs) else { return nil }
            members[key] = data
        }
        return JSONObjectSlices.object(members)
    }
}
