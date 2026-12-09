// TransactionYears.swift

import CoreData
import os

/// Which fiscal years the ledger actually spans.
enum TransactionYears {

    private static let logger = Logger(subsystem: "MangoAccounting", category: "TransactionYears")

    /// Every year from the earliest transaction to the latest, inclusive.
    ///
    /// One aggregate fetch for the two bounding dates rather than loading rows:
    /// `billImage` is binary data stored inline in each row, so fetching objects
    /// would pull every receipt scan into memory to read a date.
    static func spanned(in context: NSManagedObjectContext) -> [Int] {
        let request = NSFetchRequest<NSDictionary>(entityName: "TransactionItem")
        request.resultType = .dictionaryResultType
        request.predicate = NSPredicate(format: "date != nil")

        let earliest = NSExpressionDescription()
        earliest.name = "earliest"
        earliest.expression = NSExpression(
            forFunction: "min:", arguments: [NSExpression(forKeyPath: "date")]
        )
        earliest.expressionResultType = .dateAttributeType

        let latest = NSExpressionDescription()
        latest.name = "latest"
        latest.expression = NSExpression(
            forFunction: "max:", arguments: [NSExpression(forKeyPath: "date")]
        )
        latest.expressionResultType = .dateAttributeType

        request.propertiesToFetch = [earliest, latest]

        let rows: [NSDictionary]
        do {
            rows = try context.fetch(request)
        } catch {
            // Logged rather than reported as an empty ledger without a trace.
            logger.error("Reading the ledger's year span failed: \(error.localizedDescription)")
            return []
        }

        guard let row = rows.first,
              let first = row["earliest"] as? Date,
              let last = row["latest"] as? Date
        else { return [] }

        let firstYear = FiscalCalendar.year(of: first)
        let lastYear = FiscalCalendar.year(of: last)
        guard firstYear <= lastYear else { return [] }
        return Array(firstYear...lastYear)
    }

    /// Every year from the earliest to the latest of `years`, newest first, so
    /// that a year in between without any entry can still be chosen.
    static func newestFirst(spanning years: Set<Int>) -> [Int] {
        guard let first = years.min(), let last = years.max() else { return [] }
        return Array((first...last).reversed())
    }

    /// The distinct category names used by entries of `year`, one aggregate fetch
    /// (no receipt blobs).
    static func categories(inYear year: Int, in context: NSManagedObjectContext) -> [String] {
        let bounds = FiscalCalendar.yearBounds(year)
        let request = NSFetchRequest<NSDictionary>(entityName: "TransactionItem")
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = ["category"]
        request.returnsDistinctResults = true
        request.predicate = NSPredicate(
            format: "category != nil AND date >= %@ AND date < %@", bounds.start as NSDate, bounds.end as NSDate)
        do {
            return try context.fetch(request).compactMap { $0["category"] as? String }
        } catch {
            logger.error("Reading the year's categories failed: \(error.localizedDescription)")
            return []
        }
    }
}
