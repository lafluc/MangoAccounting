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

    /// The highest number used in `year`: the largest of what the store holds,
    /// what unsaved objects in the context hold, and what the change log
    /// recorded for transactions of that year.
    ///
    /// The change log makes numbers final: the number of a deleted entry, or
    /// of an entry moved to another year, is never handed out again, so a
    /// receipt marked with it cannot end up pointing at a different booking.
    /// The gap is explained by the logged deletion or change.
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
        highest = max(highest, highestLoggedNumber(inYear: year, in: context))

        for object in context.insertedObjects.union(context.updatedObjects) {
            guard let item = object as? TransactionItem, item !== excluded, !item.isDeleted,
                  Int(item.voucherYear) == year
            else { continue }
            highest = max(highest, Int(item.voucherNumber))
        }
        return highest
    }

    /// The highest voucher number of `year` that any change-log event for a
    /// transaction refers to (create, change or delete); 0 if none.
    static func highestLoggedNumber(inYear year: Int, in context: NSManagedObjectContext) -> Int {
        guard context.persistentStoreCoordinator?.managedObjectModel.entitiesByName["AuditEvent"] != nil
        else { return 0 }
        let prefix = "\(year)-"
        let request = NSFetchRequest<NSDictionary>(entityName: "AuditEvent")
        request.resultType = .dictionaryResultType
        request.includesPendingChanges = false
        request.returnsDistinctResults = true
        request.propertiesToFetch = ["reference"]
        request.predicate = NSPredicate(
            format: "entityKind == %@ AND reference BEGINSWITH %@", AuditEntityKind.transaction.rawValue, prefix
        )
        let rows = (try? context.fetch(request)) ?? []
        return rows.reduce(0) { highest, row in
            guard let reference = row["reference"] as? String,
                  let number = Int(reference.dropFirst(prefix.count))
            else { return highest }
            return max(highest, number)
        }
    }

    /// Numbers every transaction that has none, per fiscal year in date order
    /// (ties broken by id), continuing after the highest number already used.
    ///
    /// Run once per launch; costs one count query when there is nothing to do.
    /// On a SQLite store each row is numbered by a batch update in the store,
    /// so no row is loaded: a row carries its receipt inline, and loading a
    /// ledger of scans on the first launch after an update read gigabytes
    /// before the window appeared. The numbered rows that `context` and
    /// `observers` hold are then refreshed with their numbers; the others
    /// are read with them when first fetched. Other store types (tests) load
    /// the rows in batches of `batchSize`. Per-entry change-log events are
    /// suppressed; one "migration" event records the count.
    ///
    /// - Returns: How many transactions were numbered.
    @discardableResult
    static func backfill(
        in context: NSManagedObjectContext,
        batchSize: Int = 50,
        mergingInto observers: [NSManagedObjectContext] = []
    ) throws -> Int {
        var assigned = 0
        var years: [Int: Int] = [:]
        var updatedInStore: [NSManagedObjectID] = []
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

                let rows: [BackfillRow] = try context.fetch(request).compactMap { row in
                    guard let id = row["objectID"] as? NSManagedObjectID,
                          let date = row["date"] as? Date else { return nil }
                    let key = (row["id"] as? UUID)?.uuidString ?? id.uriRepresentation().absoluteString
                    return BackfillRow(objectID: id, date: date, key: key)
                }
                .sorted { ($0.date, $0.key) < ($1.date, $1.key) }

                let wasSuspended = AuditTrail.isSuspended
                AuditTrail.isSuspended = true
                defer { AuditTrail.isSuspended = wasSuspended }

                let stores = context.persistentStoreCoordinator?.persistentStores ?? []
                if !stores.isEmpty, stores.allSatisfy({ $0.type == NSSQLiteStoreType }) {
                    let result = try numberInStore(rows, in: context)
                    years = result.perYear
                    updatedInStore = result.updated
                } else {
                    years = try numberObjects(rows, in: context, batchSize: batchSize)
                }
                assigned = years.values.reduce(0, +)
            } catch {
                thrown = error
            }
        }
        if let thrown { throw thrown }

        for target in [context] + observers.filter({ $0 !== context }) where !updatedInStore.isEmpty {
            let held = heldObjectIDs(updatedInStore, in: target)
            guard !held.isEmpty else { continue }
            NSManagedObjectContext.mergeChanges(fromRemoteContextSave: [NSUpdatedObjectsKey: held], into: [target])
        }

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

    /// The ids among `ids` whose objects `context` holds: the only rows the
    /// backfill merges into it. A merge of every numbered id read each row,
    /// receipt included, and on the first launch after an update raised the
    /// memory by gigabytes for a large ledger. A row that a context does not
    /// hold is read from the store, with its number, when it is first fetched.
    static func heldObjectIDs(_ ids: [NSManagedObjectID], in context: NSManagedObjectContext) -> [NSManagedObjectID] {
        var held: [NSManagedObjectID] = []
        context.performAndWait {
            held = ids.filter { context.registeredObject(for: $0) != nil }
        }
        return held
    }

    private struct BackfillRow {
        let objectID: NSManagedObjectID
        let date: Date
        let key: String
    }

    /// Numbers `rows` with one batch update each, in the store, without
    /// loading them. A row numbered in the meantime is skipped. Returns the
    /// count per year and the ids of the updated rows. Call on the context's
    /// queue.
    private static func numberInStore(
        _ rows: [BackfillRow], in context: NSManagedObjectContext
    ) throws -> (perYear: [Int: Int], updated: [NSManagedObjectID]) {
        var perYear: [Int: Int] = [:]
        var updated: [NSManagedObjectID] = []
        var nextByYear: [Int: Int] = [:]
        for row in rows {
            let year = FiscalCalendar.year(of: row.date)
            let next = (nextByYear[year] ?? highestNumber(inYear: year, in: context)) + 1

            let request = NSBatchUpdateRequest(entityName: "TransactionItem")
            request.predicate = NSPredicate(
                format: "SELF == %@ AND (voucherNumber == 0 OR voucherNumber == nil)", row.objectID
            )
            request.propertiesToUpdate = [
                "voucherYear": NSNumber(value: Int16(clamping: year)),
                "voucherNumber": NSNumber(value: Int32(clamping: next)),
            ]
            request.resultType = .updatedObjectIDsResultType
            let result = try context.execute(request) as? NSBatchUpdateResult
            guard let ids = result?.result as? [NSManagedObjectID], !ids.isEmpty else { continue }

            nextByYear[year] = next
            updated.append(contentsOf: ids)
            perYear[year, default: 0] += 1
        }
        return (perYear, updated)
    }

    /// Numbers `rows` by loading them in batches of `batchSize`, for stores
    /// that cannot run batch updates. Returns the count per year. Call on the
    /// context's queue.
    private static func numberObjects(
        _ rows: [BackfillRow], in context: NSManagedObjectContext, batchSize: Int
    ) throws -> [Int: Int] {
        var perYear: [Int: Int] = [:]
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
                perYear[year, default: 0] += 1
            }
            if context.hasChanges { try context.save() }
            for object in touched { context.refresh(object, mergeChanges: false) }
        }
        return perYear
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
