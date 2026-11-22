// VoucherNumbering.swift
//
// Voucher (Beleg) numbers: every booking gets a number that is sequential
// within its fiscal year, shown as "2026-007". Intended to support the voucher
// principle (Belegprinzip, Art. 957a OR): each entry can be traced to its
// voucher and back.

import CoreData
import Foundation

enum VoucherNumbering {

    /// Gives `item` the next free number of its fiscal year if it has none yet,
    /// or if its date moved it into another fiscal year. Called by `AuditTrail`
    /// when a context is about to save; views never set numbers themselves.
    static func assign(to item: TransactionItem, in context: NSManagedObjectContext) {
        guard let date = item.date else { return }
        let year = FiscalCalendar.year(of: date)
        if item.voucherNumber > 0, Int(item.voucherYear) == year { return }

        let next = highestNumber(inYear: year, in: context, excluding: item) + 1
        item.voucherYear = Int16(clamping: year)
        item.voucherNumber = Int32(clamping: next)
    }

    /// The highest number in use in `year`: the larger of what the store holds
    /// and what unsaved objects in the context hold.
    ///
    /// The store part reads committed values only, so a row moved to another
    /// year but not yet saved still counts for its old year. That can leave a
    /// gap, but never hands out a number twice.
    static func highestNumber(
        inYear year: Int,
        in context: NSManagedObjectContext,
        excluding excluded: TransactionItem? = nil
    ) -> Int {
        let request = NSFetchRequest<NSDictionary>(entityName: "TransactionItem")
        request.resultType = .dictionaryResultType
        request.includesPendingChanges = false
        request.propertiesToFetch = ["voucherNumber"]
        request.predicate = NSPredicate(format: "voucherYear == %d", year)
        request.sortDescriptors = [NSSortDescriptor(key: "voucherNumber", ascending: false)]
        request.fetchLimit = 1

        var highest = 0
        if let row = (try? context.fetch(request))?.first,
           let stored = row["voucherNumber"] as? NSNumber {
            highest = stored.intValue
        }

        for object in context.insertedObjects.union(context.updatedObjects) {
            guard let item = object as? TransactionItem, item !== excluded, !item.isDeleted,
                  Int(item.voucherYear) == year
            else { continue }
            highest = max(highest, Int(item.voucherNumber))
        }
        return highest
    }

    /// Numbers every transaction that has none, per fiscal year in date order
    /// (ties broken by id), continuing after the highest number already used.
    ///
    /// Run once per launch; costs one count query when there is nothing to do.
    /// Works in batches and turns finished objects back into faults, because
    /// each row carries its receipt inline and loading a whole ledger of scans
    /// at once could exhaust memory. Per-entry change-log events are
    /// suppressed; one "migration" event records the count.
    ///
    /// - Returns: How many transactions were numbered.
    @discardableResult
    static func backfill(in context: NSManagedObjectContext, batchSize: Int = 50) throws -> Int {
        var assigned = 0
        var years: [Int: Int] = [:]
        var thrown: Error?

        context.performAndWait {
            do {
                let unnumbered = NSPredicate(format: "(voucherNumber == 0 OR voucherNumber == nil) AND date != nil")
                let countRequest = NSFetchRequest<NSFetchRequestResult>(entityName: "TransactionItem")
                countRequest.predicate = unnumbered
                guard try context.count(for: countRequest) > 0 else { return }

                // Read only id, date and object id — not the receipts.
                let objectID = NSExpressionDescription()
                objectID.name = "objectID"
                objectID.expression = NSExpression.expressionForEvaluatedObject()
                objectID.expressionResultType = .objectIDAttributeType

                let request = NSFetchRequest<NSDictionary>(entityName: "TransactionItem")
                request.resultType = .dictionaryResultType
                request.includesPendingChanges = false
                request.predicate = unnumbered
                request.propertiesToFetch = [objectID, "date", "id"]

                struct Row {
                    let objectID: NSManagedObjectID
                    let date: Date
                    let key: String
                }
                let rows: [Row] = try context.fetch(request).compactMap { row in
                    guard let id = row["objectID"] as? NSManagedObjectID,
                          let date = row["date"] as? Date else { return nil }
                    let key = (row["id"] as? UUID)?.uuidString ?? id.uriRepresentation().absoluteString
                    return Row(objectID: id, date: date, key: key)
                }
                .sorted { ($0.date, $0.key) < ($1.date, $1.key) }

                let wasSuspended = AuditTrail.isSuspended
                AuditTrail.isSuspended = true
                defer { AuditTrail.isSuspended = wasSuspended }

                var nextByYear: [Int: Int] = [:]
                var start = 0
                while start < rows.count {
                    let batch = rows[start..<min(start + max(1, batchSize), rows.count)]
                    start += batch.count

                    var touched: [NSManagedObject] = []
                    for row in batch {
                        guard let item = try? context.existingObject(with: row.objectID) as? TransactionItem,
                              item.voucherNumber == 0
                        else { continue }
                        let year = FiscalCalendar.year(of: row.date)
                        let next = (nextByYear[year] ?? highestNumber(inYear: year, in: context)) + 1
                        nextByYear[year] = next
                        item.voucherYear = Int16(clamping: year)
                        item.voucherNumber = Int32(clamping: next)
                        touched.append(item)
                        years[year, default: 0] += 1
                        assigned += 1
                    }
                    if context.hasChanges { try context.save() }
                    for object in touched { context.refresh(object, mergeChanges: false) }
                }
            } catch {
                thrown = error
            }
        }
        if let thrown { throw thrown }

        if assigned > 0 {
            let perYear = Dictionary(uniqueKeysWithValues: years.map { (String($0.key), $0.value) })
            AuditTrail.record(
                action: .migration, entityKind: .app,
                summary: "Belegnummern für \(assigned) bestehende Einträge vergeben",
                details: AuditTrail.json(["voucherNumbersAssigned": assigned, "perYear": perYear]),
                in: context
            )
        }
        return assigned
    }
}

extension TransactionItem {

    /// "2026-007"; nil until a number has been assigned.
    var voucherLabel: String? {
        VoucherNumbering.label(year: Int(voucherYear), number: Int(voucherNumber))
    }
}

extension VoucherNumbering {

    /// "2026-007" (at least three digits); nil for an unassigned number.
    static func label(year: Int, number: Int) -> String? {
        guard number > 0, year > 0 else { return nil }
        let digits = String(number)
        let padded = String(repeating: "0", count: max(0, 3 - digits.count)) + digits
        return "\(year)-\(padded)"
    }
}
