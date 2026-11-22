// ArchiveQuery.swift
//
// Filtering, searching and sorting of the archive list, as a plain value so the
// rules can be unit-tested without a view or a store.

import Foundation

enum ArchiveKindFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case invoices = "Invoices"
    case reports = "Reports"

    var id: Self { self }
}

/// Payment status filter. "Open" means unpaid and not cancelled, so it
/// includes the overdue invoices; "Overdue" is the subset past its due date.
/// Reports have no payment status and are left out by every filter except "All".
enum ArchiveStatusFilter: String, CaseIterable, Identifiable {
    case all = "All Statuses"
    case open = "Open"
    case overdue = "Overdue"
    case paid = "Paid"
    case cancelled = "Cancelled"
    case unknown = "Status unknown"

    var id: Self { self }

    func matches(_ status: SavedDocument.PaymentStatus) -> Bool {
        switch (self, status) {
        case (.all, _): return true
        case (.open, .open), (.open, .overdue): return true
        case (.overdue, .overdue): return true
        case (.paid, .paid): return true
        case (.cancelled, .cancelled): return true
        case (.unknown, .unknown): return true
        default: return false
        }
    }
}

enum ArchiveSort: String, CaseIterable, Identifiable {
    case newest = "Newest First"
    case oldest = "Oldest First"
    case amount = "Amount, High to Low"
    case number = "Number"

    var id: Self { self }
}

struct ArchiveQuery: Equatable {
    var text = ""
    var kind: ArchiveKindFilter = .all
    var status: ArchiveStatusFilter = .all
    var sort: ArchiveSort = .newest

    /// True when something narrows the list, so an empty result can say so.
    var isFiltering: Bool {
        !text.trimmingCharacters(in: .whitespaces).isEmpty || kind != .all || status != .all
    }

    func apply(to documents: [SavedDocument], now: Date = .now) -> [SavedDocument] {
        documents
            .filter { document in
                switch kind {
                case .all: break
                case .invoices: guard document.type == .invoice else { return false }
                case .reports: guard document.type == .report else { return false }
                }
                if status != .all, document.type != .invoice { return false }
                return status.matches(document.paymentStatus(asOf: now)) && Self.matches(document, text: text)
            }
            .sorted(by: sort.areInIncreasingOrder)
    }

    /// Matches the number, the client, the file name and the amount. The amount
    /// is matched as printed ("1’234.50") and as typed without grouping
    /// ("1234.5" or "1234,50").
    static func matches(_ document: SavedDocument, text: String) -> Bool {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        var fields = [document.number, document.fileName, document.clientName ?? ""]
        if let total = document.total {
            fields += [SwissFormat.amount(total), SwissFormat.plain(total)]
        }
        if fields.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }

        let typedAmount = query
            .replacingOccurrences(of: SwissFormat.groupingSeparator, with: "")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard let total = document.total, !typedAmount.isEmpty else { return false }
        return SwissFormat.plain(total).contains(typedAmount)
    }
}

extension ArchiveSort {
    /// Ties fall back to the number, so the order is stable between reloads.
    fileprivate func areInIncreasingOrder(_ a: SavedDocument, _ b: SavedDocument) -> Bool {
        let dateA = a.invoiceDate ?? a.date, dateB = b.invoiceDate ?? b.date
        let byNumber = a.number.localizedStandardCompare(b.number)
        switch self {
        case .newest:
            return dateA != dateB ? dateA > dateB : byNumber == .orderedAscending
        case .oldest:
            return dateA != dateB ? dateA < dateB : byNumber == .orderedAscending
        case .amount:
            let totalA = a.total ?? -.infinity, totalB = b.total ?? -.infinity
            return totalA != totalB ? totalA > totalB : byNumber == .orderedAscending
        case .number:
            return byNumber == .orderedAscending
        }
    }
}
