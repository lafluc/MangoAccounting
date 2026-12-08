// TransactionForm.swift

import CoreData
import Foundation

/// Everything the transaction editor lets the user change, as plain values.
///
/// Keeping the form's state in one struct (rather than a dozen `@State`
/// properties) lets the rules live here — validation, the CHF amount, what is
/// written to the stored entry — where unit tests can reach them without a view.
struct TransactionFormValues {

    /// Tag of the currency picker's "Other…" entry. Never a value of `currency`:
    /// choosing it opens a code entry instead.
    static let otherCurrencyTag = "OTHER"

    var kind: TransactionKind = .expense
    var details = ""
    var counterparty = ""
    var date = Date()
    var category = ""
    var currency = "CHF"
    /// Amount in `currency`; nil while the field is empty.
    var amount: Double?
    /// CHF per one unit of `currency`; ignored for CHF. Nil while not entered:
    /// there is no sensible default, and 1.0 used to book a foreign amount as if
    /// it were francs.
    var rate: Double?
    var kilometres: Double?
    var tripDetails = ""
    /// Number of the archived invoice this entry settles, if any. Such an entry
    /// is vouched for by the invoice, so it needs no receipt of its own.
    var linkedInvoiceNumber: String?

    var receiptData: Data?
    var receiptType: String?
    var receiptFilename: String?
    /// Counts replacements and removals of the receipt, so "has the receipt
    /// changed" is answered without comparing megabytes of bytes.
    var receiptRevision = 0

    init() {}

    /// The form for editing `item` (all values as stored).
    init(editing item: TransactionItem) {
        kind = item.kind ?? .expense
        details = item.details ?? ""
        counterparty = item.counterparty ?? ""
        date = item.date ?? .now
        category = item.category ?? ""
        currency = item.currencyCode ?? "CHF"

        if currency == "CHF" {
            amount = item.amount
        } else if item.originalAmount > 0 {
            amount = item.originalAmount
            rate = item.amount / item.originalAmount
        } else {
            // A foreign-currency row without its original: show the CHF figure,
            // which a rate of 1 reproduces.
            amount = item.amount
            rate = 1
        }
        if item.carKilometers > 0 { kilometres = item.carKilometers }
        tripDetails = item.tripDetails ?? ""
        linkedInvoiceNumber = item.linkedInvoiceNumber
        receiptData = item.billImage
        receiptType = item.billType
        receiptFilename = item.billFilename
    }

    /// A new entry prefilled from `source`: classification, counterparty and
    /// currency (with its rate) carry over; the date is today, and the amount and
    /// receipt are left for the user to supply.
    init(duplicating source: TransactionItem) {
        kind = source.kind ?? .expense
        details = source.details ?? ""
        counterparty = source.counterparty ?? ""
        category = source.category ?? ""
        currency = source.currencyCode ?? "CHF"
        if currency != "CHF", source.originalAmount > 0 {
            rate = source.amount / source.originalAmount
        }
    }

    // MARK: - Derived values

    /// What the entry is worth in CHF, rounded to whole rappen — the figure the
    /// reports sum and the list displays. Nil while there is no amount.
    var chfAmount: Double? {
        guard let amount else { return nil }
        if currency == "CHF" { return Money.roundToCents(amount) }
        guard let rate else { return nil }
        return Money.roundToCents(amount * rate)
    }

    /// Car costs are the only entries that carry kilometres and a trip log.
    var isCarExpense: Bool {
        kind == .expense && category == CategoryDisplay.carExpensesKey
    }

    /// A receipt is expected for income and expenses; private bookings are
    /// internal vouchers.
    var expectsReceipt: Bool { kind.isOperating && !hasInvoiceVoucher }

    /// Whether an archived invoice stands in for the receipt.
    var hasInvoiceVoucher: Bool {
        !(linkedInvoiceNumber ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    }

    var hasReceipt: Bool { receiptData != nil }

    /// Flat-rate amount for the kilometres entered; nil without any.
    func kilometreAmount(ratePerKilometre: Double) -> Double? {
        guard let kilometres, kilometres > 0 else { return nil }
        return Money.roundToCents(kilometres * ratePerKilometre)
    }

    // MARK: - Validation

    enum Problem: Hashable {
        case descriptionMissing
        case amountMissing
        case amountNotPositive
        case rateMissing
        case rateNotPositive
        case kilometresNegative
        case categoryMissing
    }

    /// Why the entry cannot be saved yet, in the order the fields appear.
    var problems: [Problem] {
        var result: [Problem] = []
        if details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.append(.descriptionMissing)
        }
        if let amount {
            // Zero and negative amounts used to be accepted. A refund is a
            // separate income entry, not a negative expense.
            if !(amount > 0) { result.append(.amountNotPositive) }
        } else {
            result.append(.amountMissing)
        }
        if currency != "CHF" {
            if let rate {
                if !(rate > 0) { result.append(.rateNotPositive) }
            } else {
                result.append(.rateMissing)
            }
        }
        if isCarExpense, let kilometres, kilometres < 0 { result.append(.kilometresNegative) }
        if kind.usesCategory, category.trimmingCharacters(in: .whitespaces).isEmpty {
            result.append(.categoryMissing)
        }
        return result
    }

    var canSave: Bool { problems.isEmpty }

    /// `raw` as an upper-case three-letter currency code, or nil if it cannot be
    /// one.
    static func normalizedCurrencyCode(_ raw: String) -> String? {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count == 3, code.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        return code
    }

    // MARK: - Currency

    /// Switches to `code`. A rate belongs to one currency, so changing the code
    /// clears it and the user has to enter the new one. Choosing the same code
    /// again keeps what was entered.
    mutating func setCurrency(_ code: String) {
        guard code != currency else { return }
        currency = code
        rate = nil
    }

    /// The codes the currency picker offers: the ones used before that are valid
    /// codes (junk saved by older builds is dropped), without duplicates, plus
    /// the one selected now.
    static func currencyOptions(used: [String], selected: String) -> [String] {
        var result: [String] = []
        for raw in used + [selected] {
            let code = raw == selected ? raw : normalizedCurrencyCode(raw)
            if let code, !result.contains(code) { result.append(code) }
        }
        return result
    }

    // MARK: - Changes

    /// Whether anything differs from `initial`, the values the form opened with.
    func hasChanges(comparedTo initial: TransactionFormValues) -> Bool {
        kind != initial.kind
            || details != initial.details
            || counterparty != initial.counterparty
            || date != initial.date
            || category != initial.category
            || currency != initial.currency
            || amount != initial.amount
            || rate != initial.rate
            || kilometres != initial.kilometres
            || tripDetails != initial.tripDetails
            || linkedInvoiceNumber != initial.linkedInvoiceNumber
            || receiptRevision != initial.receiptRevision
    }

    /// Whether amount, currency and rate are exactly as `initial` had them. An
    /// untouched edit then keeps the stored CHF figure instead of one recomputed
    /// from a rate that the form only displays to six decimals.
    func moneyIsUnchanged(from initial: TransactionFormValues) -> Bool {
        currency == initial.currency && amount == initial.amount && rate == initial.rate
    }

    /// The category after the user switches to `newKind`: kept if the new kind
    /// offers it, cleared otherwise (and always for kinds without categories).
    static func category(_ category: String, afterSwitchingTo newKind: TransactionKind,
                         offered: [String]) -> String {
        guard newKind.usesCategory else { return "" }
        return offered.contains(category) ? category : ""
    }

    // MARK: - Writing

    /// Stores the values on `item`. Voucher number and timestamps are left to
    /// `AuditTrail`, which assigns them when the context saves.
    ///
    /// - Parameter keepStoredAmount: leave `amount` (CHF) as stored, for an edit
    ///   whose money fields were not touched.
    func apply(to item: TransactionItem, keepStoredAmount: Bool = false) {
        item.kind = kind
        item.details = details.trimmingCharacters(in: .whitespacesAndNewlines)
        item.counterparty = Self.nonEmpty(counterparty)
        item.date = date
        item.category = kind.usesCategory ? category : nil

        item.currencyCode = currency
        if let amount {
            item.originalAmount = Money.roundToCents(amount)
            if !keepStoredAmount, let chf = chfAmount { item.amount = chf }
        }

        item.billImage = receiptData
        item.billType = receiptType
        item.billFilename = receiptFilename

        item.carKilometers = isCarExpense ? (kilometres ?? 0) : 0
        item.tripDetails = isCarExpense ? Self.nonEmpty(tripDetails) : nil
    }

    private static func nonEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Which closed fiscal years a save or delete would touch.
enum ClosedYearGuard {

    /// The closed years among the years of `dates`, ascending. A move from one
    /// year to another touches both, so callers pass the old and the new date.
    static func closedYears(touchedBy dates: [Date], lock: FiscalYearLock) -> [Int] {
        Set(dates.map { FiscalCalendar.year(of: $0) })
            .filter { lock.isClosed($0) }
            .sorted()
    }
}
