// TitleSuggestionStore.swift

import CoreData
import Foundation
import os

/// A transaction title that has been used before, with how often and how recently.
struct TitleSuggestion: Identifiable, Hashable {
    let title: String
    let useCount: Int
    let lastUsed: Date?
    /// The title exactly as stored, when it differs from `title` (surrounding
    /// spaces from old builds); the lookup of the entry behind a chip needs it.
    var lookupTitle: String?

    var id: String { title }
}

/// Supplies previously-used transaction titles for autocomplete.
enum TitleSuggestionStore {

    private static let logger = Logger(subsystem: "MangoAccounting", category: "TitleSuggestions")

    /// How many chips to offer at once. More than this and the row stops being
    /// scannable at a glance.
    static let maximumSuggestions = 8

    /// Loads every distinct title with a use count and a last-used date.
    ///
    /// Uses an aggregate dictionary fetch rather than loading `TransactionItem`
    /// objects, because `billImage` is binary data stored inline in the row — no
    /// external-storage flag on the attribute — so fetching whole objects would
    /// pull every receipt scan into memory just to read a description.
    static func loadAll(in context: NSManagedObjectContext) -> [TitleSuggestion] {
        let request = NSFetchRequest<NSDictionary>(entityName: "TransactionItem")
        request.resultType = .dictionaryResultType
        request.propertiesToGroupBy = ["details"]
        request.predicate = NSPredicate(format: "details != nil AND details != %@", "")

        let useCount = NSExpressionDescription()
        useCount.name = "useCount"
        useCount.expression = NSExpression(
            forFunction: "count:", arguments: [NSExpression(forKeyPath: "details")]
        )
        useCount.expressionResultType = .integer64AttributeType

        let lastUsed = NSExpressionDescription()
        lastUsed.name = "lastUsed"
        lastUsed.expression = NSExpression(
            forFunction: "max:", arguments: [NSExpression(forKeyPath: "date")]
        )
        lastUsed.expressionResultType = .dateAttributeType

        request.propertiesToFetch = ["details", useCount, lastUsed]

        let rows: [NSDictionary]
        do {
            rows = try context.fetch(request)
        } catch {
            // Suggestions are a convenience: the form still works without them.
            // The failure is logged rather than shown as "no previous titles".
            logger.error("Loading title suggestions failed: \(error.localizedDescription)")
            return []
        }

        return merged(rows.compactMap { row in
            guard let title = row["details"] as? String,
                  !title.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return TitleSuggestion(
                title: title,
                useCount: (row["useCount"] as? Int) ?? 1,
                lastUsed: row["lastUsed"] as? Date
            )
        })
    }

    /// Titles that differ only in case, accents or surrounding spaces are one
    /// title: counts add up, the latest date wins, and the spelling shown is the
    /// one used most recently.
    static func merged(_ suggestions: [TitleSuggestion]) -> [TitleSuggestion] {
        var groups: [String: [TitleSuggestion]] = [:]
        for suggestion in suggestions {
            groups[normalizedKey(suggestion.title), default: []].append(suggestion)
        }
        return groups.values.map { group in
            let newest = group.max { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) } ?? group[0]
            let shown = newest.title.trimmingCharacters(in: .whitespaces)
            return TitleSuggestion(
                title: shown,
                useCount: group.reduce(0) { $0 + $1.useCount },
                lastUsed: group.compactMap(\.lastUsed).max(),
                lookupTitle: newest.title == shown ? nil : newest.title
            )
        }
    }

    private static func normalizedKey(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespaces)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Orders suggestions for what has been typed so far.
    ///
    /// Titles starting with the typed text come first, then the most-used, then
    /// the most-recent. A title identical to what is typed stays in the list:
    /// someone who types a whole title still wants its category and currency
    /// filled in by tapping it.
    static func rank(
        _ suggestions: [TitleSuggestion],
        matching query: String,
        limit: Int = maximumSuggestions
    ) -> [TitleSuggestion] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

        let candidates = trimmed.isEmpty
            ? suggestions
            : suggestions.filter { $0.title.range(of: trimmed, options: options) != nil }

        return Array(
            candidates
                .sorted { first, second in
                    let firstIsPrefix = hasPrefix(first.title, trimmed, options)
                    let secondIsPrefix = hasPrefix(second.title, trimmed, options)
                    if firstIsPrefix != secondIsPrefix { return firstIsPrefix }

                    if first.useCount != second.useCount { return first.useCount > second.useCount }

                    let firstDate = first.lastUsed ?? .distantPast
                    let secondDate = second.lastUsed ?? .distantPast
                    if firstDate != secondDate { return firstDate > secondDate }

                    return first.title.localizedCaseInsensitiveCompare(second.title) == .orderedAscending
                }
                .prefix(limit)
        )
    }

    private static func hasPrefix(
        _ title: String, _ query: String, _ options: String.CompareOptions
    ) -> Bool {
        guard !query.isEmpty else { return false }
        return title.range(of: query, options: options.union(.anchored)) != nil
    }

    /// The most recent transaction with this exact title, used to prefill the rest
    /// of the form. Fetches one row, so the receipt blob cost is bounded.
    static func mostRecentTransaction(
        withTitle title: String, in context: NSManagedObjectContext
    ) -> TransactionItem? {
        let request: NSFetchRequest<TransactionItem> = TransactionItem.fetchRequest()
        request.predicate = NSPredicate(format: "details == %@", title)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \TransactionItem.date, ascending: false)]
        request.fetchLimit = 1
        return (try? context.fetch(request))?.first
    }
}
