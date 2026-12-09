//
//  AuditTrailTests.swift
//  MangoAccountingTests
//
//  The change log written in the save hook, voucher numbering and the
//  fiscal-year lock, against an in-memory SQLite store.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

/// A fresh in-memory SQLite store on the app's model with the change log
/// installed. SQLite rather than the in-memory store type, because voucher
/// numbering uses a dictionary fetch like the app's real store.
@MainActor
func makeAuditedContainer() throws -> NSPersistentContainer {
    let model = PersistenceController.shared.container.managedObjectModel
    let container = NSPersistentContainer(name: "MangoAccounting", managedObjectModel: model)
    let description = NSPersistentStoreDescription(url: URL(fileURLWithPath: "/dev/null"))
    description.type = NSSQLiteStoreType
    container.persistentStoreDescriptions = [description]
    var loadError: Error?
    container.loadPersistentStores { _, error in loadError = error }
    if let loadError { throw loadError }
    AuditTrail.install(on: container.viewContext)
    return container
}

private func zurichDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = 10
    return FiscalCalendar.calendar.date(from: components)!
}

@discardableResult
private func insertTransaction(
    _ details: String, amount: Double = 88, date: Date, in context: NSManagedObjectContext
) -> TransactionItem {
    let item = NSEntityDescription.insertNewObject(forEntityName: "TransactionItem", into: context) as! TransactionItem
    item.id = UUID()
    item.details = details
    item.amount = amount
    item.originalAmount = amount
    item.currencyCode = "CHF"
    item.kind = .expense
    item.category = "Office"
    item.date = date
    return item
}

private func events(_ context: NSManagedObjectContext) -> [AuditEvent] {
    AuditTrail.allEvents(in: context)
}

private func detailsObject(_ event: AuditEvent?) -> [String: Any] {
    guard let text = event?.details, let data = text.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return [:] }
    return object
}

@Suite("Change log", .serialized)
@MainActor
struct AuditTrailTests {

    @Test("a new entry is stamped, numbered and logged in the same save")
    func create() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let item = insertTransaction("Train ticket", date: zurichDate(2026, 3, 1), in: context)
        try context.save()

        #expect(item.createdAt != nil)
        #expect(item.modifiedAt != nil)
        #expect(item.voucherYear == 2026)
        #expect(item.voucherNumber == 1)
        #expect(item.voucherLabel == "2026-001")

        let logged = events(context)
        #expect(logged.count == 1)
        let event = try #require(logged.first)
        #expect(event.auditAction == .create)
        #expect(event.auditEntityKind == .transaction)
        #expect(event.entityID == item.id?.uuidString)
        #expect(event.reference == "2026-001")
        #expect(event.summary == "Train ticket · CHF 88.00 · 01.03.2026")
        let snapshot = detailsObject(event)["snapshot"] as? [String: Any]
        #expect(snapshot?["details"] as? String == "Train ticket")
        #expect(snapshot?["billImage"] == nil, "receipt bytes never go into the details")
    }

    @Test("entries saved together are numbered in date order, per fiscal year")
    func numbering() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        insertTransaction("first", date: zurichDate(2026, 3, 1), in: context)
        try context.save()

        let late = insertTransaction("late", date: zurichDate(2026, 12, 31), in: context)
        let early = insertTransaction("early", date: zurichDate(2026, 1, 5), in: context)
        let lastYear = insertTransaction("last year", date: zurichDate(2025, 7, 1), in: context)
        try context.save()

        #expect(early.voucherLabel == "2026-002")
        #expect(late.voucherLabel == "2026-003")
        #expect(lastYear.voucherLabel == "2025-001")
    }

    @Test("a real change is logged with old and new values; an unchanged save is not")
    func update() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let item = insertTransaction("Train ticket", amount: 88, date: zurichDate(2026, 3, 1), in: context)
        try context.save()
        let created = try #require(item.modifiedAt)

        item.amount = 90
        item.counterparty = "SBB"
        try context.save()

        let update = try #require(events(context).first)
        #expect(update.auditAction == .update)
        #expect(update.reference == "2026-001")
        let changes = detailsObject(update)["changes"] as? [String: [String: Any]]
        #expect((changes?["amount"]?["old"] as? NSNumber)?.doubleValue == 88)
        #expect((changes?["amount"]?["new"] as? NSNumber)?.doubleValue == 90)
        #expect(changes?["counterparty"]?["old"] is NSNull)
        #expect(changes?["counterparty"]?["new"] as? String == "SBB")
        #expect(changes?["modifiedAt"] == nil)
        #expect((item.modifiedAt ?? .distantPast) >= created)

        // Writing the same values again is not a change.
        item.amount = 90
        item.counterparty = "SBB"
        try context.save()
        #expect(events(context).count == 2)
    }

    @Test("moving an entry into another fiscal year gives it a number there")
    func yearChangeRenumbers() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        insertTransaction("old", date: zurichDate(2025, 5, 1), in: context)
        let item = insertTransaction("moved", date: zurichDate(2026, 3, 1), in: context)
        try context.save()
        #expect(item.voucherLabel == "2026-001")

        item.date = zurichDate(2025, 12, 31)
        try context.save()
        #expect(item.voucherLabel == "2025-002")

        let changes = detailsObject(events(context).first)["changes"] as? [String: [String: Any]]
        #expect(changes?["voucherNumber"]?["old"] as? String == "2026-001")
        #expect(changes?["voucherNumber"]?["new"] as? String == "2025-002")
        #expect(changes?["date"] != nil)
    }

    @Test("a replaced or removed receipt is kept in the log")
    func receiptChanges() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let first = Data("first receipt".utf8)
        let second = Data("second receipt".utf8)
        let item = insertTransaction("Lunch", date: zurichDate(2026, 3, 1), in: context)
        item.billImage = first
        item.billType = "pdf"
        item.billFilename = "a.pdf"
        try context.save()

        item.billImage = second
        item.billFilename = "b.pdf"
        try context.save()

        let replaced = try #require(events(context).first)
        #expect(replaced.attachmentData == first)
        #expect(replaced.attachmentFilename == "a.pdf")
        let receipt = detailsObject(replaced)["receipt"] as? [String: Any]
        #expect(receipt?["change"] as? String == "replaced")
        #expect(receipt?["previousFilename"] as? String == "a.pdf")
        #expect(receipt?["newFilename"] as? String == "b.pdf")
        let changes = detailsObject(replaced)["changes"] as? [String: Any]
        #expect(changes?["billImage"] == nil)

        item.billImage = nil
        item.billType = nil
        item.billFilename = nil
        try context.save()
        let removed = try #require(events(context).first)
        #expect(removed.attachmentData == second)
        #expect(removed.attachmentFilename == "b.pdf")
        #expect((detailsObject(removed)["receipt"] as? [String: Any])?["change"] as? String == "removed")
    }

    @Test("a deleted entry is kept as a snapshot with its receipt")
    func delete() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let receipt = Data("scan".utf8)
        let item = insertTransaction("Printer paper", amount: 12.5, date: zurichDate(2026, 4, 2), in: context)
        item.billImage = receipt
        item.billType = "image"
        try context.save()
        let entityID = try #require(item.id?.uuidString)

        context.delete(item)
        try context.save()

        let deletion = try #require(events(context).first)
        #expect(deletion.auditAction == .delete)
        #expect(deletion.entityID == entityID)
        #expect(deletion.reference == "2026-001")
        #expect(deletion.summary == "Printer paper · CHF 12.50 · 02.04.2026")
        #expect(deletion.attachmentData == receipt)
        #expect(deletion.attachmentFilename == "receipt.jpg")
        let snapshot = detailsObject(deletion)["snapshot"] as? [String: Any]
        #expect(snapshot?["details"] as? String == "Printer paper")
        #expect((snapshot?["amount"] as? NSNumber)?.doubleValue == 12.5)
        #expect((snapshot?["voucherNumber"] as? NSNumber)?.intValue == 1)
        #expect(snapshot?["billImage"] == nil)

        let history = AuditTrail.events(for: entityID, in: context)
        #expect(history.map(\.action) == ["delete", "create"])
    }

    @Test("assets are logged on create, change and delete")
    func assets() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let asset = NSEntityDescription.insertNewObject(forEntityName: "AssetItem", into: context) as! AssetItem
        asset.id = UUID()
        asset.name = "RED Komodo"
        asset.purchasePrice = 9_500
        asset.purchaseDate = zurichDate(2026, 6, 4)
        try context.save()
        #expect(asset.createdAt != nil)

        asset.disposalDate = zurichDate(2027, 1, 10)
        asset.disposalKind = AssetDisposalKind.sale.rawValue
        try context.save()
        context.delete(asset)
        try context.save()

        let logged = events(context)
        #expect(logged.map(\.action) == ["delete", "update", "create"])
        #expect(logged.allSatisfy { $0.auditEntityKind == .asset })
        let changes = detailsObject(logged[1])["changes"] as? [String: Any]
        #expect(Set(changes.map { Array($0.keys) } ?? []) == ["disposalDate", "disposalKind"])
    }

    @Test("while suspended nothing is stamped, numbered or logged")
    func suspended() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        AuditTrail.isSuspended = true
        defer { AuditTrail.isSuspended = false }
        let item = insertTransaction("quiet", date: zurichDate(2026, 1, 1), in: context)
        try context.save()
        #expect(item.voucherNumber == 0)
        #expect(item.createdAt == nil)
        #expect(events(context).isEmpty)
    }

    @Test("a change in a closed fiscal year is flagged")
    func closedYearFlag() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let original = AuditTrail.isYearClosed
        AuditTrail.isYearClosed = { $0 == 2024 }
        defer { AuditTrail.isYearClosed = original }

        insertTransaction("late entry", date: zurichDate(2024, 11, 3), in: context)
        insertTransaction("current", date: zurichDate(2026, 1, 3), in: context)
        try context.save()

        let flagged = events(context).filter { (detailsObject($0)["closedYear"] as? NSNumber)?.intValue == 2024 }
        #expect(flagged.count == 1)
        #expect(flagged.first?.summary?.hasPrefix("late entry") == true)
    }

    @Test("events from outside Core Data are recorded and saved")
    func record() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let event = AuditTrail.record(
            action: .archiveDocument, entityKind: .invoice, entityID: "invoice:RE-1",
            reference: "RE-1", summary: "RE-1 · Acme AG", details: AuditTrail.json(["a": 1]), in: context
        )
        #expect(event != nil)
        #expect(!context.hasChanges, "the event is saved right away")
        #expect(AuditTrail.events(for: "invoice:RE-1", in: context).count == 1)
        #expect(AuditAction.archiveDocument.labelKey == "Saved to archive")
        #expect(AuditAction("somethingNew").labelKey == "somethingNew")
    }
}

@Suite("Voucher numbering", .serialized)
@MainActor
struct VoucherNumberingTests {

    @Test("labels are year and a number of at least three digits")
    func labels() {
        #expect(VoucherNumbering.label(year: 2026, number: 7) == "2026-007")
        #expect(VoucherNumbering.label(year: 2026, number: 42) == "2026-042")
        #expect(VoucherNumbering.label(year: 2026, number: 1234) == "2026-1234")
        #expect(VoucherNumbering.label(year: 2026, number: 0) == nil)
        #expect(VoucherNumbering.label(year: 0, number: 3) == nil)
    }

    @Test("unsaved entries count when choosing the next number")
    func pendingObjectsCount() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        AuditTrail.uninstall(from: context)

        let first = insertTransaction("a", date: zurichDate(2026, 1, 1), in: context)
        VoucherNumbering.assign(to: first, in: context)
        let second = insertTransaction("b", date: zurichDate(2026, 1, 2), in: context)
        VoucherNumbering.assign(to: second, in: context)
        #expect(first.voucherNumber == 1)
        #expect(second.voucherNumber == 2)

        // An entry that already has a number in its year keeps it.
        VoucherNumbering.assign(to: first, in: context)
        #expect(first.voucherNumber == 1)
    }

    @Test("the backfill numbers what has no number, after the numbers in use")
    func backfill() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        AuditTrail.uninstall(from: context)

        // Rows as an earlier version left them: no numbers.
        let march = insertTransaction("march", date: zurichDate(2025, 3, 1), in: context)
        let january = insertTransaction("january", date: zurichDate(2025, 1, 1), in: context)
        let next = insertTransaction("next year", date: zurichDate(2026, 2, 1), in: context)
        // One row already numbered 2025-005.
        let numbered = insertTransaction("numbered", date: zurichDate(2025, 6, 1), in: context)
        numbered.voucherYear = 2025
        numbered.voucherNumber = 5
        try context.save()

        let assigned = try VoucherNumbering.backfill(in: context, batchSize: 1)
        #expect(assigned == 3)
        #expect(january.voucherLabel == "2025-006")
        #expect(march.voucherLabel == "2025-007")
        #expect(next.voucherLabel == "2026-001")
        #expect(numbered.voucherLabel == "2025-005")

        let logged = events(context)
        #expect(logged.count == 1)
        #expect(logged.first?.auditAction == .migration)
        #expect((detailsObject(logged.first)["voucherNumbersAssigned"] as? NSNumber)?.intValue == 3)

        #expect(try VoucherNumbering.backfill(in: context) == 0)
    }
}

@Suite("Fiscal-year lock", .serialized)
@MainActor
struct FiscalYearLockTests {

    @Test("closing and reopening are stored and logged")
    func closeAndReopen() throws {
        let suiteName = "MangoFiscalYearLockTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let lock = FiscalYearLock(defaults: defaults)
        #expect(!lock.isClosed(2025))

        let closedOn = Date(timeIntervalSince1970: 1_780_000_000)
        lock.close(2025, context: context, now: closedOn)
        #expect(lock.isClosed(2025))
        #expect(lock.closedDate(2025) == closedOn)
        #expect(lock.closedYears == [2025])
        #expect(lock.isClosed(date: zurichDate(2025, 12, 31)))

        // Another instance reads the same years.
        #expect(FiscalYearLock(defaults: defaults).isClosed(2025))

        lock.reopen(2025, context: context)
        #expect(!lock.isClosed(2025))
        #expect(!FiscalYearLock(defaults: defaults).isClosed(2025))

        let logged = AuditTrail.events(for: "2025", in: context)
        #expect(logged.map(\.action) == ["reopenYear", "closeYear"])
        #expect(detailsObject(logged.first)["closedAt"] as? String == AuditTrail.timestampText(closedOn))
    }
}

@Suite("Change-log safeguards", .serialized)
@MainActor
struct AuditTrailSafeguardTests {

    @Test("the number of a deleted newest entry is not handed out again")
    func deletedNumbersStayUsed() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        insertTransaction("first", date: zurichDate(2026, 1, 5), in: context)
        let newest = insertTransaction("newest", date: zurichDate(2026, 2, 5), in: context)
        try context.save()
        #expect(newest.voucherLabel == "2026-002")

        context.delete(newest)
        try context.save()
        let next = insertTransaction("next", date: zurichDate(2026, 3, 5), in: context)
        try context.save()
        #expect(next.voucherLabel == "2026-003", "2026-002 stays with the deleted entry")
        #expect(VoucherNumbering.highestLoggedNumber(inYear: 2026, in: context) == 3)
        #expect(VoucherNumbering.highestLoggedNumber(inYear: 2025, in: context) == 0)
    }

    @Test("moving an entry to another year does not free its old number")
    func movedNumbersStayUsed() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let moved = insertTransaction("moved", date: zurichDate(2026, 1, 5), in: context)
        try context.save()
        moved.date = zurichDate(2025, 12, 31)
        try context.save()
        #expect(moved.voucherLabel == "2025-001")

        let next = insertTransaction("next", date: zurichDate(2026, 2, 1), in: context)
        try context.save()
        #expect(next.voucherLabel == "2026-002")
    }

    @Test("the backfill numbers rows in the store without loading them and updates the view context")
    func backfillLoadsNoRows() throws {
        let container = try makeAuditedContainer()
        let viewContext = container.viewContext
        AuditTrail.uninstall(from: viewContext)

        // Rows as an earlier version left them: no numbers, a receipt each.
        let shown = insertTransaction("shown", date: zurichDate(2025, 3, 1), in: viewContext)
        shown.billImage = Data(repeating: 1, count: 20_000)
        let other = insertTransaction("other", date: zurichDate(2025, 1, 1), in: viewContext)
        other.billImage = Data(repeating: 2, count: 20_000)
        try viewContext.save()

        let background = container.newBackgroundContext()
        var backgroundSaves = 0
        let token = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextDidSave, object: background, queue: nil
        ) { _ in backgroundSaves += 1 }
        defer { NotificationCenter.default.removeObserver(token) }

        let assigned = try VoucherNumbering.backfill(in: background, mergingInto: [viewContext])
        #expect(assigned == 2)
        #expect(backgroundSaves == 0, "numbered in the store, not by loading and saving each row")
        var registeredRows = -1
        background.performAndWait {
            registeredRows = background.registeredObjects.filter { $0 is TransactionItem }.count
        }
        #expect(registeredRows == 0, "no row, and so no receipt, was read into memory")
        #expect(other.voucherLabel == "2025-001")
        #expect(shown.voucherLabel == "2025-002", "the view context sees the numbers without a refetch")
        #expect(events(viewContext).map(\.action) == ["migration"])
    }

    @Test("the backfill merges only the rows a context holds; the others are read with their numbers")
    func backfillMergesOnlyHeldRows() throws {
        let container = try makeAuditedContainer()
        let viewContext = container.viewContext
        AuditTrail.uninstall(from: viewContext)

        // Rows as an earlier version left them, written by another context.
        let writer = container.newBackgroundContext()
        writer.performAndWait {
            for day in 1...6 {
                let item = insertTransaction("row \(day)", date: zurichDate(2025, 1, day), in: writer)
                item.billImage = Data(repeating: UInt8(day), count: 20_000)
            }
            try? writer.save()
        }
        // The view context shows one of them.
        let request = TransactionItem.fetchRequest()
        request.predicate = NSPredicate(format: "details == %@", "row 3")
        let shown = try #require(try viewContext.fetch(request).first)
        #expect(shown.voucherLabel == nil)

        // Only the row it shows is merged into it: merging the others read
        // every one of them, receipt included.
        var allIDs: [NSManagedObjectID] = []
        writer.performAndWait {
            allIDs = ((try? writer.fetch(TransactionItem.fetchRequest())) ?? []).map(\.objectID)
        }
        #expect(allIDs.count == 6)
        #expect(VoucherNumbering.heldObjectIDs(allIDs, in: viewContext) == [shown.objectID])
        #expect(VoucherNumbering.heldObjectIDs(allIDs, in: container.newBackgroundContext()).isEmpty)

        let assigned = try VoucherNumbering.backfill(in: container.newBackgroundContext(), mergingInto: [viewContext])
        #expect(assigned == 6)
        #expect(shown.voucherLabel == "2025-003", "the row the view context holds shows its number")
        #expect(viewContext.registeredObjects.filter { $0 is TransactionItem }.count == 1)

        // A row fetched afterwards is read with its number.
        let all = try viewContext.fetch(TransactionItem.fetchRequest())
            .sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        #expect(all.map(\.voucherLabel) == (1...6).map { "2025-00\($0)" })
    }

    @Test("bookings saved through another context are reported; a child context and recorded events are not")
    func otherContextsAreReported() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        var reports: [String] = []
        let originalHandler = AuditTrail.unloggedSaveHandler
        AuditTrail.unloggedSaveHandler = { reports.append($0) }
        defer { AuditTrail.unloggedSaveHandler = originalHandler }

        // A child of the view context reaches the store through it, and is logged there.
        let child = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        child.parent = context
        insertTransaction("via child", date: zurichDate(2026, 1, 1), in: child)
        try child.save()
        try context.save()
        #expect(events(context).map(\.action) == ["create"])

        AuditTrail.record(action: .exportData, entityKind: .app, summary: "export", in: context)
        #expect(reports.isEmpty)

        // A sibling context writing straight to the store bypasses the log.
        let background = container.newBackgroundContext()
        background.performAndWait {
            insertTransaction("bypass", date: zurichDate(2026, 1, 2), in: background)
            try? background.save()
        }
        #expect(reports.count == 1)
    }

    @Test("recording an event does not commit edits pending in the context")
    func recordLeavesPendingEditsAlone() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let unfinished = insertTransaction("half-finished", date: zurichDate(2026, 5, 1), in: context)
        let event = AuditTrail.record(
            action: .invoicePaid, entityKind: .invoice, entityID: "invoice:RE-1", reference: "RE-1",
            summary: "RE-1", in: context
        )
        #expect(event?.reference == "RE-1")
        #expect(context.hasChanges, "the unfinished entry is still unsaved")
        #expect(unfinished.voucherNumber == 0)

        var storedTransactions = -1
        let reader = container.newBackgroundContext()
        reader.performAndWait {
            storedTransactions = (try? reader.count(for: NSFetchRequest<NSFetchRequestResult>(entityName: "TransactionItem"))) ?? -1
        }
        #expect(storedTransactions == 0)
        #expect(AuditTrail.events(for: "invoice:RE-1", in: context).count == 1)
        context.rollback()
    }

    @Test("a new asset keeps the first-year rule that was set when it was recorded")
    func assetKeepsItsRule() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        let originalRule = AuditTrail.newAssetRule
        defer { AuditTrail.newAssetRule = originalRule }

        AuditTrail.newAssetRule = { .proRataMonths }
        let asset = NSEntityDescription.insertNewObject(forEntityName: "AssetItem", into: context) as! AssetItem
        asset.id = UUID()
        asset.name = "Camera"
        asset.purchasePrice = 10_000
        asset.depreciationRate = 40
        asset.purchaseDate = zurichDate(2024, 7, 1)
        try context.save()
        #expect(asset.firstYearRule == "proRataMonths")
        // July to December: 10'000 × 40 % × 6/12.
        #expect(asset.depreciation(forYear: 2024) == 2_000)

        // The setting changes later; the asset's figures do not.
        AuditTrail.newAssetRule = { .fullYear }
        asset.name = "Camera body"
        try context.save()
        #expect(asset.depreciationRule == .proRataMonths)
        #expect(asset.depreciation(forYear: 2024) == 2_000)

        let created = try #require(events(context).last)
        let snapshot = detailsObject(created)["snapshot"] as? [String: Any]
        #expect(snapshot?["firstYearRule"] as? String == "proRataMonths", "the rule is part of the log")
    }
}
