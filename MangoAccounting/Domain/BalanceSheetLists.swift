// BalanceSheetLists.swift
//
// The year-end lists behind five balance-sheet figures: bank and cash,
// receivables the archive does not show, the stock of goods and materials,
// unpaid supplier invoices, and loans and other debts. One more list, of the
// same shape, holds the goods taken from the business for private use during
// the year.
//
// With simplified bookkeeping, ESTV form 15b ("Rechtsgrundlagen", Ziffer 1)
// asks for complete lists at the end of each fiscal year: stock and business
// equipment, outstanding customer receivables, other assets (bank, post and
// so on) and all debts. The asset register lists the equipment and the
// archive the invoices written in the app; these lists are intended to hold
// the rest. A figure is the sum of its lines. A figure typed in as one total
// before the lists existed keeps counting, shown as one line that is not
// itemised, until the user itemises it. A total of zero said that there were
// none, so it reads as an empty list.

import SwiftUI

/// What a line of the receivables list stands for. The kind decides the
/// line's place on the balance sheet and whether its change counts as revenue.
enum ReceivableKind: String, Codable, CaseIterable, Identifiable {
    /// Kundenguthaben: a customer owes the business for an invoice that was
    /// not written in the app.
    case customer
    /// Angefangene Arbeiten: work done for a customer that is not invoiced yet.
    case workInProgress
    /// Übrige Forderungen: a deposit, a prepayment, a refund due or a loan
    /// the business granted. Not revenue.
    case other

    var id: String { rawValue }

    /// The balance-sheet position the line belongs to, as the app shows it.
    var label: LocalizedStringKey {
        switch self {
        case .customer: return "Customer receivables"
        case .workInProgress: return "Work in progress"
        case .other: return "Other receivables"
        }
    }

    /// The same position in German, as the printed report, the export and the
    /// change log show it.
    var germanLabel: String {
        switch self {
        case .customer: return "Kundenguthaben"
        case .workInProgress: return "Angefangene Arbeiten"
        case .other: return "Übrige Forderungen"
        }
    }

    /// Whether the line belongs to the revenue as ESTV Form 15a defines it
    /// (Ziffer 1 c and d: customer receivables and work in progress at the end
    /// of the year, less those at its start).
    var countsAsRevenue: Bool { self != .other }
}

/// What a line of the unpaid supplier invoices stands for. ESTV Form 15a
/// counts the debts for goods and materials (Warenschulden) in the cost of
/// goods, at the end of the year (Ziffer 2 c) and, deducted, at its start
/// (Ziffer 2 d); the other unpaid bills are not told apart.
enum PayableKind: String, CaseIterable, Identifiable {
    /// Warenschulden: goods or materials received and not yet paid.
    case goodsAndMaterials
    /// Every other unpaid bill: services, rent, equipment. Stored as no kind.
    case other

    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .goodsAndMaterials: return "Goods and materials"
        case .other: return "Other invoices"
        }
    }

    /// As the printed report, the export and the change log show it.
    var germanLabel: String {
        switch self {
        case .goodsAndMaterials: return "Warenschulden"
        case .other: return "Übrige"
        }
    }
}

/// One line of a year-end list.
struct BalanceSheetLine: Codable, Hashable, Identifiable {
    var id: UUID
    /// The bank or postal account, the cash box, the debtor, creditor or
    /// lender, or the goods.
    var name: String
    /// An optional detail: account number, invoice number, due date, interest.
    var note: String
    /// CHF on the list's date, rounded to the rappen; negative for an
    /// overdrawn account.
    var amount: Double
    /// Set on lines of the receivables list only.
    var kind: ReceivableKind?
    /// `.goodsAndMaterials` on a line of the unpaid supplier invoices that is
    /// owed for goods or materials; nil on every other line. Stored under the
    /// same key as a receivable's kind.
    var payableKind: PayableKind?
    /// Set on a customer receivable or work in progress for a supply that is
    /// not VAT turnover, as the income of the categories marked "Not VAT
    /// turnover" (`CategoryMark.notVATTurnover`): the VAT turnover leaves its
    /// change out (`ThresholdRevenue`). Stored under a key of its own, and
    /// only when set, so a line without it stores what it stored before.
    var isNotVATTurnover: Bool

    init(id: UUID = UUID(), name: String, note: String = "", amount: Double, kind: ReceivableKind? = nil,
         payableKind: PayableKind? = nil, isNotVATTurnover: Bool = false) {
        self.id = id
        self.name = name
        self.note = note
        self.amount = amount
        self.kind = kind
        self.payableKind = payableKind
        self.isNotVATTurnover = isNotVATTurnover
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, note, amount, kind, notVATTurnover
    }

    /// Missing keys read as defaults and a kind this version does not know
    /// reads as none, so a line never makes the year's figures unreadable.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        amount = try container.decodeIfPresent(Double.self, forKey: .amount) ?? 0
        let kindText = try container.decodeIfPresent(String.self, forKey: .kind)
        kind = kindText.flatMap(ReceivableKind.init(rawValue:))
        payableKind = kindText == PayableKind.goodsAndMaterials.rawValue ? .goodsAndMaterials : nil
        isNotVATTurnover = (try? container.decodeIfPresent(Bool.self, forKey: .notVATTurnover)) == true
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        if !note.isEmpty { try container.encode(note, forKey: .note) }
        try container.encode(amount, forKey: .amount)
        let goods = payableKind == .goodsAndMaterials ? PayableKind.goodsAndMaterials.rawValue : nil
        try container.encodeIfPresent(kind?.rawValue ?? goods, forKey: .kind)
        if isNotVATTurnover { try container.encode(true, forKey: .notVATTurnover) }
    }
}

/// The lists of a fiscal year: the five year-end lists in balance-sheet
/// order, then the goods taken for private use during the year.
enum BalanceSheetList: String, CaseIterable, Identifiable {
    case liquidAssets, otherReceivables
    /// Waren- und Materialvorräte: merchandise, raw materials and finished or
    /// unfinished products on hand (the stock items of Art. 960c Abs. 2 OR).
    case stock
    case payables, liabilities
    /// Naturalbezüge aus dem eigenen Geschäft: goods of the business taken
    /// for private use during the year (ESTV Form 15a, Ziffer 1 b). Not a
    /// balance-sheet figure: it counts as revenue and as a private withdrawal.
    case ownGoodsUse

    var id: String { rawValue }

    /// The lists behind balance-sheet figures, in balance-sheet order.
    static let yearEndLists: [BalanceSheetList] = allCases.filter(\.isYearEndList)

    /// Whether the list stands for a date (31 December, or 1 January as an
    /// opening list) rather than for the whole year.
    var isYearEndList: Bool { self != .ownGoodsUse }

    /// The figures the list has: on 31 December and on 1 January (`true`)
    /// for a year-end list; one for the year for the own-goods list.
    var openings: [Bool] { isYearEndList ? [false, true] : [false] }

    /// The figure's key in `BalanceSheetInputs` and in the change log:
    /// "liquidAssets" on 31 December, "openingLiquidAssets" on 1 January.
    /// The own-goods list has one key, "ownGoodsUse".
    func key(opening: Bool) -> String {
        guard opening, isYearEndList else { return rawValue }
        return "opening" + rawValue.prefix(1).uppercased() + rawValue.dropFirst()
    }

    /// Where the list's total is stored.
    func totalKeyPath(opening: Bool) -> WritableKeyPath<BalanceSheetInputs, Double?> {
        switch (self, opening) {
        case (.liquidAssets, false): return \.liquidAssets
        case (.liquidAssets, true): return \.openingLiquidAssets
        case (.otherReceivables, false): return \.otherReceivables
        case (.otherReceivables, true): return \.openingOtherReceivables
        case (.stock, false): return \.stock
        case (.stock, true): return \.openingStock
        case (.payables, false): return \.payables
        case (.payables, true): return \.openingPayables
        case (.liabilities, false): return \.liabilities
        case (.liabilities, true): return \.openingLiabilities
        case (.ownGoodsUse, _): return \.ownGoodsUse
        }
    }

    /// Whether each line says what kind of receivable it is.
    var hasKinds: Bool { self == .otherReceivables }

    /// Whether each line says whether it is owed for goods and materials.
    var hasPayableKinds: Bool { self == .payables }

    /// German name of the list, for exports.
    var germanTitle: String {
        switch self {
        case .liquidAssets: return "Flüssige Mittel"
        case .otherReceivables: return "Forderungen ohne Rechnung aus der App und angefangene Arbeiten"
        case .stock: return "Waren- und Materialvorräte"
        case .payables: return "Verbindlichkeiten aus Lieferungen und Leistungen"
        case .liabilities: return "Darlehen und übrige Verbindlichkeiten"
        case .ownGoodsUse: return "Naturalbezüge aus dem eigenen Geschäft"
        }
    }

    /// `line` as the list stores it: texts trimmed, the amount rounded to the
    /// rappen, a kind on receivables only (customer when none is given), on
    /// unpaid supplier invoices only the mark for goods and materials, and
    /// the mark "Not VAT turnover" only on a receivable that counts as
    /// revenue (a customer receivable or work in progress).
    func normalised(_ line: BalanceSheetLine) -> BalanceSheetLine {
        var line = line
        line.name = line.name.trimmingCharacters(in: .whitespacesAndNewlines)
        line.note = line.note.trimmingCharacters(in: .whitespacesAndNewlines)
        line.amount = Money.roundToCents(line.amount)
        line.kind = hasKinds ? (line.kind ?? .customer) : nil
        line.payableKind = hasPayableKinds && line.payableKind == .goodsAndMaterials ? .goodsAndMaterials : nil
        line.isNotVATTurnover = line.isNotVATTurnover && line.kind?.countsAsRevenue == true
        return line
    }
}

/// A balance-sheet figure as entered for one date.
enum BalanceSheetFigure: Hashable {
    case notEntered
    /// One total other than zero, typed in before the figure had a list.
    case notItemised(Double)
    /// The figure's lines; no lines means there are none (CHF 0).
    case itemised([BalanceSheetLine])

    /// The figure; nil while it is not entered.
    var total: Double? {
        switch self {
        case .notEntered: return nil
        case .notItemised(let total): return total
        case .itemised(let lines): return Money.sumOfRounded(lines.map(\.amount))
        }
    }

    /// The lines; none unless the figure is itemised.
    var lines: [BalanceSheetLine] {
        if case .itemised(let lines) = self { return lines }
        return []
    }

    var isEntered: Bool { self != .notEntered }

    var isNotItemised: Bool {
        if case .notItemised = self { return true }
        return false
    }

    /// The part of a payables figure owed for goods and materials
    /// (Warenschulden); nil while the figure is not entered or is one total
    /// without lines, which does not say.
    var goodsDebts: Double? {
        guard case .itemised(let lines) = self else { return nil }
        return Money.sumOfRounded(lines.filter { $0.payableKind == .goodsAndMaterials }.map(\.amount))
    }

    /// The part of a receivables figure that is of `kind`. A total that is
    /// not itemised counts as customer receivables: before the lists
    /// existed, the help text described the figure as money customers owed
    /// for invoices not written in the app.
    func receivables(of kind: ReceivableKind) -> BalanceSheetFigure {
        switch self {
        case .notEntered: return .notEntered
        case .notItemised(let total): return kind == .customer ? .notItemised(total) : .itemised([])
        case .itemised(let lines): return .itemised(lines.filter { ($0.kind ?? .customer) == kind })
        }
    }
}

/// The receivables list split by kind of line, in CHF.
struct ReceivableTotals: Hashable {
    var customer: Double = 0
    var workInProgress: Double = 0
    var other: Double = 0
    /// The part of `revenueRelevant` on lines marked "Not VAT turnover".
    var notVATTurnover: Double = 0

    init(customer: Double = 0, workInProgress: Double = 0, other: Double = 0, notVATTurnover: Double = 0) {
        self.customer = customer
        self.workInProgress = workInProgress
        self.other = other
        self.notVATTurnover = notVATTurnover
    }

    init(_ figure: BalanceSheetFigure) {
        customer = figure.receivables(of: .customer).total ?? 0
        workInProgress = figure.receivables(of: .workInProgress).total ?? 0
        other = figure.receivables(of: .other).total ?? 0
        notVATTurnover = Money.sumOfRounded(figure.lines
            .filter { $0.isNotVATTurnover && ($0.kind ?? .customer).countsAsRevenue }
            .map(\.amount))
    }

    /// Customer receivables plus work in progress (ESTV Form 15a, Ziffer 1 c
    /// and d).
    var revenueRelevant: Double { Money.sumOfRounded([customer, workInProgress]) }
}

extension BalanceSheetInputs {

    /// The figure of `list` on 31 December, or on 1 January with `opening`.
    /// A total of zero typed in before the lists existed said that there were
    /// none, as an empty list does, so it reads as one.
    func figure(_ list: BalanceSheetList, opening: Bool = false) -> BalanceSheetFigure {
        if let lines = lines[list.key(opening: opening)] { return .itemised(lines) }
        guard let total = self[keyPath: list.totalKeyPath(opening: opening)] else { return .notEntered }
        return Money.roundToCents(total) == 0 ? .itemised([]) : .notItemised(total)
    }

    /// Replaces the lines of `list`. The stored total becomes their sum, so a
    /// reader that knows only the totals (an older build, the balance-sheet
    /// CSV) gets the same figure. No lines records that there are none.
    mutating func setLines(_ newLines: [BalanceSheetLine], for list: BalanceSheetList, opening: Bool = false) {
        let normalised = newLines.map(list.normalised)
        lines[list.key(opening: opening)] = normalised
        self[keyPath: list.totalKeyPath(opening: opening)] = Money.sumOfRounded(normalised.map(\.amount))
    }

    /// Takes the figure of `list` back to "not entered".
    mutating func clearFigure(_ list: BalanceSheetList, opening: Bool = false) {
        lines[list.key(opening: opening)] = nil
        self[keyPath: list.totalKeyPath(opening: opening)] = nil
    }

    /// The receivables list on 31 December (or 1 January), split by kind.
    func receivables(opening: Bool = false) -> ReceivableTotals {
        ReceivableTotals(figure(.otherReceivables, opening: opening))
    }
}

extension BalanceSheetStore {

    /// The figures that stand for 31 December of `year`, and whether they are
    /// opening values: the year's own year-end figures or, when it has none,
    /// the following year's opening values for 1 January — the figures the
    /// following year's report starts from (`usesOpeningValues(for:)`).
    func figuresOnDecember31(of year: Int) -> (inputs: BalanceSheetInputs, opening: Bool) {
        if usesOpeningValues(for: year + 1) {
            return (inputs(for: year + 1) ?? BalanceSheetInputs(), true)
        }
        return (inputs(for: year) ?? BalanceSheetInputs(), false)
    }

    /// Whether the figures that stand for 31 December of `year` cannot be
    /// read: the year's own, or the following year's when its opening values
    /// would stand in (`figuresOnDecember31(of:)` then reads as empty).
    func isDecember31Unreadable(of year: Int) -> Bool {
        isUnreadable(year) || (usesOpeningValues(for: year + 1) && isUnreadable(year + 1))
    }
}
