//
//  StoreSafetyTests.swift
//  MangoAccountingTests
//
//  The two ways the database is set aside: the recovery screen's "back up and
//  start fresh", which must take the change log's external attachments along,
//  and the copy made before a schema migration, the only way back once a store
//  has been migrated in place.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

@Suite("Store backups", .serialized)
@MainActor
struct StoreSafetyTests {

    private var currentModel: NSManagedObjectModel {
        PersistenceController.shared.container.managedObjectModel
    }

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoStoreSafety-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    @Test("moving the store aside takes its external attachments along")
    func moveAsideKeepsAttachments() throws {
        try withDirectory { directory in
            let url = directory.appendingPathComponent("MangoAccounting.sqlite")
            let receipt = Data(repeating: 7, count: 500_000)
            let writer = try openStore(at: url, model: currentModel)
            let event = NSEntityDescription.insertNewObject(forEntityName: "AuditEvent", into: writer.viewContext) as! AuditEvent
            event.id = UUID()
            event.summary = "deleted receipt"
            event.attachmentData = receipt
            try writer.viewContext.save()
            try closeStore(writer)
            #expect(exists(directory.appendingPathComponent(".MangoAccounting_SUPPORT")),
                    "an attachment this large is stored beside the database")

            let backup = try PersistenceController.moveStoreAside(at: url)
            let backupStem = backup.deletingPathExtension().lastPathComponent
            #expect(backupStem.hasPrefix("MangoAccounting-backup-"))
            #expect(!exists(url))
            #expect(!exists(directory.appendingPathComponent(".MangoAccounting_SUPPORT")),
                    "a fresh store must not inherit the old attachments")
            #expect(exists(directory.appendingPathComponent(".\(backupStem)_SUPPORT")))

            let reopened = try openStore(at: backup, model: currentModel)
            defer { try? closeStore(reopened) }
            let events = try reopened.viewContext.fetch(NSFetchRequest<AuditEvent>(entityName: "AuditEvent"))
            #expect(events.count == 1)
            #expect(events.first?.attachmentData == receipt)
        }
    }

    @Test("a store about to be migrated is copied first, as it was, with its external data")
    func copiesBeforeMigration() throws {
        try withDirectory { directory in
            let url = directory.appendingPathComponent("MangoAccounting.sqlite")
            let old = try openStore(at: url, model: ShippedModels.v12())
            let item = NSEntityDescription.insertNewObject(forEntityName: "TransactionItem", into: old.viewContext)
            item.setValue(UUID(), forKey: "id")
            item.setValue("Train ticket", forKey: "details")
            item.setValue(88.0, forKey: "amount")
            item.setValue("Expense", forKey: "type")
            item.setValue(FiscalCalendar.yearBounds(2025).start, forKey: "date")
            try old.viewContext.save()
            try closeStore(old)
            // Stands in for external binary data, which the 1.2 model never wrote.
            let blobs = directory.appendingPathComponent(".MangoAccounting_SUPPORT/_EXTERNAL_DATA")
            try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
            try Data("blob".utf8).write(to: blobs.appendingPathComponent("A1"))

            let copy = try #require(try PersistenceController.copyStoreBeforeMigrationIfNeeded(at: url, model: currentModel))
            let copyStem = copy.deletingPathExtension().lastPathComponent
            #expect(copyStem.hasPrefix("MangoAccounting-before-upgrade-"))
            #expect(exists(url), "the store itself stays where it is")
            #expect(try Data(contentsOf: directory.appendingPathComponent(".\(copyStem)_SUPPORT/_EXTERNAL_DATA/A1"))
                    == Data("blob".utf8))

            // The copy is still on the old model, untouched by any migration.
            let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(
                ofType: NSSQLiteStoreType, at: copy, options: nil
            )
            #expect(ShippedModels.v12().isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata))
            let reopened = try openStore(at: copy, model: ShippedModels.v12())
            let rows = try reopened.viewContext.fetch(NSFetchRequest<NSManagedObject>(entityName: "TransactionItem"))
            #expect(rows.map { $0.value(forKey: "details") as? String } == ["Train ticket"])
            try closeStore(reopened)

            // Once migrated, there is nothing left to copy.
            let migrated = try openStore(at: url, model: currentModel)
            try closeStore(migrated)
            #expect(try PersistenceController.copyStoreBeforeMigrationIfNeeded(at: url, model: currentModel) == nil)
        }
    }

    @Test("no copy for a store that does not exist or lives in memory")
    func noCopyWithoutStore() throws {
        try withDirectory { (directory: URL) throws in
            let missing = directory.appendingPathComponent("MangoAccounting.sqlite")
            #expect(try PersistenceController.copyStoreBeforeMigrationIfNeeded(at: missing, model: currentModel) == nil)
            #expect(try PersistenceController.copyStoreBeforeMigrationIfNeeded(
                at: URL(fileURLWithPath: "/dev/null"), model: currentModel
            ) == nil)
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        }
    }
}
