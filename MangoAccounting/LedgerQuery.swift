// LedgerQuery.swift
//
// What the transactions list shows: which entries match the filters and the
// search text, the totals of the visible rows, and the retention date a delete
// has to respect. Pure logic, so it is tested without a view.

import CoreData
import Foundation
import SwiftUI

/// Which kinds of entry the list shows.
enum LedgerKindFilter: String, CaseIterable, Identifiable {
    case all
    case income
    case expense
    case privateWithdrawal
    case privateContribution

    var id: String { rawValue }

    var kind: TransactionKind? {
        switch self {
        case .all: return nil
        case .income: return .income
        case .expense: return .expense
        case .privateWithdrawal: return .privateWithdrawal
        case .privateContribution: return .privateContribution
        }
    }

    var label: LocalizedStringKey {
        kind?.label ?? "All Types"
    }
}

enum LedgerSortOption: String, CaseIterable, Identifiable {
    case dateDescending = "Newest First"
    case dateAscending = "Oldest First"
    case amountDescending = "Amount (High-Low)"
    case amountAscending = "Amount (Low-High)"

    var id: String { rawValue }

    /// Ties are broken by date and voucher number, so rows with the same amount
    /// or date keep a stable order instead of reshuffling on every refresh.
    var sortDescriptors: [NSSortDescriptor] {
        let date = { (ascending: Bool) in NSSortDescriptor(keyPath: \TransactionItem.date, ascending: ascending) }
        let voucher = { (ascending: Bool) in NSSortDescriptor(keyPath: \TransactionItem.voucherNumber, ascending: ascending) }
        switch self {
        case .dateDescending: return [date(false), voucher(false)]
        case .dateAscending: return [date(true), voucher(true)]
        case .amountDescending:
            return [NSSortDescriptor(keyPath: \TransactionItem.amount, ascending: false), date(false), voucher(false)]
        case .amountAscending:
            return [NSSortDescriptor(keyPath: \TransactionItem.amount, ascending: true), date(false), voucher(false)]
        }
    }
}

enum LedgerQuery {

    /// The fetch predicate for one fiscal year (Zurich calendar), an optional
    /// kind and an optional category. A nil `year` covers every year, which is
    /// what a search needs: a voucher number or a date typed in is not limited to
    /// the year on screen.
    static func predicate(year: Int?, kind: LedgerKindFilter, category: String?) -> NSPredicate {
        var parts: [NSPredicate] = []
        if let year {
            let bounds = FiscalCalendar.yearBounds(year)
            parts.append(NSPredicate(format: "date >= %@ AND date < %@", bounds.start as NSDate, bounds.end as NSDate))
        }
        if let rawKind = kind.kind?.rawValue {
            parts.append(NSPredicate(format: "type == %@", rawKind))
        }
        if let category {
            parts.append(NSPredicate(format: "category == %@", category))
        }
        return NSCompoundPredicate(andPredicateWithSubpredicates: parts)
    }

    /// Every attribute of a transaction except the receipt itself
    /// (`billImage`, binary data stored in the row). The list fetches only
    /// these, so a search across every year does not read every receipt from
    /// disk; a row's receipt is read only when something asks for it, such as
    /// the paperclip of a row on screen or the detail view.
    static let listedProperties = [
        "amount", "billFilename", "billType", "carKilometers", "category", "counterparty",
        "createdAt", "currencyCode", "date", "details", "id", "linkedInvoiceNumber",
        "modifiedAt", "originalAmount", "tripDetails", "type", "voucherNumber", "voucherYear",
    ]

    /// The list's fetch: the entries `predicate(year:kind:category:)` selects,
    /// in `sort` order, without their receipt data (see `listedProperties`).
    static func fetchRequest(
        year: Int?, kind: LedgerKindFilter, category: String?, sort: LedgerSortOption
    ) -> NSFetchRequest<TransactionItem> {
        let request = NSFetchRequest<TransactionItem>(entityName: "TransactionItem")
        request.predicate = predicate(year: year, kind: kind, category: category)
        request.sortDescriptors = sort.sortDescriptors
        request.propertiesToFetch = listedProperties
        return request
    }

    /// The entries that carry a receipt, as object IDs only. SQLite tests
    /// `billImage IS NOT NULL` itself and returns the row ids, so no receipt
    /// is read. Rows written by 1.x carry no `billType`, so the receipt data
    /// itself is the one signal that covers every row.
    static func receiptIDsRequest() -> NSFetchRequest<NSManagedObjectID> {
        let request = NSFetchRequest<NSManagedObjectID>(entityName: "TransactionItem")
        request.resultType = .managedObjectIDResultType
        request.predicate = NSPredicate(format: "billImage != nil")
        return request
    }

    /// The IDs of every entry with a receipt (see `receiptIDsRequest`). Empty
    /// when the fetch fails: the rows then show no paperclip rather than
    /// reading every receipt to draw one.
    static func idsWithReceipt(in context: NSManagedObjectContext) -> Set<NSManagedObjectID> {
        do {
            return Set(try context.fetch(receiptIDsRequest()))
        } catch {
            return []
        }
    }

    /// Every entry of every year, oldest first, without receipt data: what
    /// the Dashboard and the Annual Report read their figures from. The figures
    /// never use the receipt itself; a row's receipt is read only when
    /// something asks for it.
    static func everyEntryRequest() -> NSFetchRequest<TransactionItem> {
        fetchRequest(year: nil, kind: .all, category: nil, sort: .dateAscending)
    }

    /// Category names to offer in the filter: the ones the user manages plus any
    /// a transaction in the shown year still carries, so a category that was
    /// deleted or renamed elsewhere stays reachable.
    static func filterCategories(managed: [String], used: [String]) -> [String] {
        let all = Set(managed + used).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return all.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    // MARK: - Search

    /// Whether `item` matches the search text. Case, accents and surrounding
    /// spaces are ignored; every word must match one of: description, category
    /// (stored, and as shown in `language`), counterparty, voucher number,
    /// amount (CHF or original, "88" and "88.00" alike) or date (as
    /// "01.03.2026").
    static func matches(_ item: TransactionItem, search: String, language: String = AppLanguage.current) -> Bool {
        matches(item, words: searchWords(search), language: language)
    }

    /// The entries of `items` that match `search`, in their order. The words
    /// and the in-app language are read once for all entries: the language
    /// is a defaults read, which per entry made each keystroke of a search
    /// over every fiscal year take seconds in a large ledger.
    static func filter<Items: Sequence>(
        _ items: Items, search: String, language: String = AppLanguage.current
    ) -> [TransactionItem] where Items.Element == TransactionItem {
        let words = searchWords(search)
        guard !words.isEmpty else { return Array(items) }
        return items.filter { matches($0, words: words, language: language) }
    }

    private static func matches(_ item: TransactionItem, words: [String], language: String) -> Bool {
        guard !words.isEmpty else { return true }
        let haystack = searchableTexts(of: item, language: language)
        return words.allSatisfy { word in
            haystack.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    /// The words of a search text. Words that look like numbers are normalised
    /// to how amounts are matched: a decimal comma becomes a point and thousands
    /// apostrophes (typed as ' or ’) are dropped, so "1'234,50" finds 1234.50.
    /// Other words are left alone, so "Muster, Hans" keeps its comma.
    static func searchWords(_ search: String) -> [String] {
        search.split(whereSeparator: \.isWhitespace).map { word in
            let text = String(word)
            let isNumeric = text.allSatisfy { "0123456789.,'’".contains($0) }
            guard isNumeric else { return text }
            return text.replacingOccurrences(of: "'", with: "")
                .replacingOccurrences(of: "’", with: "")
                .replacingOccurrences(of: ",", with: ".")
        }
    }

    static func searchableTexts(of item: TransactionItem, language: String = AppLanguage.current) -> [String] {
        var texts: [String] = []
        texts.append(item.details ?? "")
        texts.append(item.category ?? "")
        texts.append(CategoryDisplay.uiName(item.category, language: language))
        texts.append(item.counterparty ?? "")
        texts.append(item.voucherLabel ?? "")
        texts.append(item.kind.map { $0.germanLabel } ?? "")
        for value in [item.amount, item.originalAmount] where value != 0 {
            texts.append(SwissFormat.plain(value))
        }
        if let code = item.currencyCode { texts.append(code) }
        if let date = item.date { texts.append(SwissFormat.date(date)) }
        return texts
    }
}

/// Sums of the rows currently shown.
struct LedgerTotals: Equatable {
    var income = 0.0
    var expenses = 0.0
    var privateWithdrawals = 0.0
    var privateContributions = 0.0
    var count = 0

    /// Income minus expenses: the profit of the shown rows. Private bookings are
    /// not part of it.
    var balance: Double { Money.roundToCents(income - expenses) }

    var hasPrivate: Bool { privateWithdrawals != 0 || privateContributions != 0 }

    /// Each column is summed from the rounded row amounts, so the totals add up
    /// to what the rows display.
    init(_ items: [TransactionItem]) {
        func sum(_ kind: TransactionKind) -> Double {
            Money.sumOfRounded(items.filter { $0.kind == kind }.map(\.amount))
        }
        income = sum(.income)
        expenses = sum(.expense)
        privateWithdrawals = sum(.privateWithdrawal)
        privateContributions = sum(.privateContribution)
        count = items.count
    }
}

/// What deleting entries has to tell the user.
enum LedgerDeletion {

    /// The latest date any of `items` must be kept until (Art. 958f OR: ten
    /// years from the end of the entry's fiscal year).
    static func retainUntil(_ items: [TransactionItem]) -> Date? {
        items.compactMap(\.date).map(Retention.retainUntil(date:)).max()
    }

    enum RetentionState: Equatable {
        /// The obligation still applies until this date.
        case until(Date)
        /// The retention period ended on this date.
        case ended(Date)
    }

    /// Whether the retention duty for `items` is still running at `now`.
    static func retention(of items: [TransactionItem], now: Date = .now) -> RetentionState? {
        guard let until = retainUntil(items) else { return nil }
        return until < now ? .ended(until) : .until(until)
    }

    /// The confirmation for deleting `items`.
    static func confirmation(for items: [TransactionItem], lock: FiscalYearLock = .shared,
                             onConfirm: @escaping () -> Void) -> AlertRequest {
        let dates = items.compactMap(\.date)
        let closed = ClosedYearGuard.closedYears(touchedBy: dates, lock: lock)

        var message = items.count == 1
            ? Text("Delete this transaction?")
            : Text("Delete these \(SwissFormat.count(items.count)) transactions?")
        switch retention(of: items) {
        case .until(let date):
            message = message + Text(verbatim: " ")
                + Text("Records must be kept until \(SwissFormat.date(date)) (Art. 958f OR). Delete only transactions recorded in error. The deletion is logged and the receipt is kept in the change log.")
        case .ended(let date):
            message = message + Text(verbatim: " ")
                + Text("The 10-year retention period for these records ended on \(SwissFormat.date(date)). The deletion is logged and the receipt is kept in the change log.")
        case nil:
            break
        }
        if !closed.isEmpty {
            let years = closed.map(FiscalCalendar.yearText).joined(separator: ", ")
            message = message + Text(verbatim: " ")
                + Text("The fiscal year \(years) is closed.")
        }
        return .confirm(title: "Delete Transaction?", message: message, label: "Delete", action: onConfirm)
    }
}
