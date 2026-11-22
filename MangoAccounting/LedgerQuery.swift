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
    /// kind and an optional category.
    static func predicate(year: Int, kind: LedgerKindFilter, category: String?) -> NSPredicate {
        let bounds = FiscalCalendar.yearBounds(year)
        var parts = [NSPredicate(format: "date >= %@ AND date < %@", bounds.start as NSDate, bounds.end as NSDate)]
        if let rawKind = kind.kind?.rawValue {
            parts.append(NSPredicate(format: "type == %@", rawKind))
        }
        if let category {
            parts.append(NSPredicate(format: "category == %@", category))
        }
        return NSCompoundPredicate(andPredicateWithSubpredicates: parts)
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
    /// spaces are ignored; every word must match one of: description, category,
    /// counterparty, voucher number, amount (CHF or original, "88" and "88.00"
    /// alike) or date (as "01.03.2026").
    static func matches(_ item: TransactionItem, search: String) -> Bool {
        let words = search
            .replacingOccurrences(of: ",", with: ".")
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !words.isEmpty else { return true }
        let haystack = searchableTexts(of: item)
        return words.allSatisfy { word in
            haystack.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    static func searchableTexts(of item: TransactionItem) -> [String] {
        var texts: [String] = []
        texts.append(item.details ?? "")
        texts.append(item.category ?? "")
        texts.append(CategoryDisplay.uiName(item.category))
        texts.append(item.counterparty ?? "")
        texts.append(item.voucherLabel ?? "")
        texts.append(item.kind.map { $0.germanLabel } ?? "")
        for value in [item.amount, item.originalAmount] where value != 0 {
            texts.append(SwissFormat.plain(value))
            texts.append(SwissFormat.amount(value))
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

    /// The confirmation for deleting `items`.
    static func confirmation(for items: [TransactionItem], lock: FiscalYearLock = .shared,
                             onConfirm: @escaping () -> Void) -> AlertRequest {
        let dates = items.compactMap(\.date)
        let closed = ClosedYearGuard.closedYears(touchedBy: dates, lock: lock)

        var message = items.count == 1
            ? Text("Delete this entry?")
            : Text("Delete these \(items.count) entries?")
        if let until = retainUntil(items) {
            message = message + Text(verbatim: " ")
                + Text("Records must be kept until \(SwissFormat.date(until)) (Art. 958f OR). Delete only entries recorded in error. The deletion is logged and the receipt is kept in the change log.")
        }
        if !closed.isEmpty {
            let years = closed.map(FiscalCalendar.yearText).joined(separator: ", ")
            message = message + Text(verbatim: " ")
                + Text("The fiscal year \(years) is closed.")
        }
        return .confirm(title: "Delete Entry?", message: message, label: "Delete", action: onConfirm)
    }
}
