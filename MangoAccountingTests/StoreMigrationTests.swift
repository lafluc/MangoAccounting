//
//  StoreMigrationTests.swift
//  MangoAccountingTests
//
//  Proves that a database written by a shipped build opens in this build with
//  every row intact. This is the one guarantee that matters most on update: users
//  replace the .app in place and keep their existing store.
//
//  The shipped models are built here explicitly, attribute by attribute, rather
//  than derived from the current model — a derived "old" model changes along
//  with the current one and so cannot detect a schema change. The entity version
//  hashes below were read from each release's compiled model
//  (MangoAccounting.momd/VersionInfo.plist); a test checks the code-built models
//  against them, so these really are the schemas users have on disk.
//
//  The first 2.0 model (WS0) was never released, but 2.0 development builds
//  wrote stores with it; it is rebuilt here the same way, so that a later
//  in-place model change is tested against it too.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

/// The data models as they shipped, rebuilt in code.
enum ShippedModels {

    /// Entity version hashes (base64) from the shipped bundles.
    static let october2025TransactionHash = "6TLaI5lVyy9qj2TB6jaOKupiGPiMtsmBliIwPMkOcaY="
    static let v12TransactionHash = "mpe1rnV07K2/0zTVxty3wHXhQLqjBGNO96uafcGY2EY="
    static let v12AssetHash = "WlKuGbg3ytZW34gCyrussRaA1uVmSOjNQV8dZzHQgiY="
    static let ws0TransactionHash = "BlhG64cvFRMteG66TVDEDEa/TNdBddrD2ReCtCqFwQA="
    static let ws0AssetHash = "OrxAFrmDvBz+mjK/4onUWz2O56WK7TR6Lmep5qwax84="
    static let ws0AuditEventHash = "Zihr125ceHiCXhFKLMqIoasSXRtEi1y1+umZ3dO5AlM="

    private static func attribute(
        _ name: String, _ type: NSAttributeType, optional: Bool, default value: Any? = nil
    ) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = type
        attribute.isOptional = optional
        attribute.defaultValue = value
        return attribute
    }

    /// TransactionItem in the October 2025 build: no currency fields yet.
    private static func october2025TransactionAttributes() -> [NSAttributeDescription] {
        [
            attribute("amount", .doubleAttributeType, optional: false, default: 0.0),
            attribute("billFilename", .stringAttributeType, optional: true),
            attribute("billImage", .binaryDataAttributeType, optional: true),
            attribute("billType", .stringAttributeType, optional: true),
            attribute("carKilometers", .doubleAttributeType, optional: true, default: 0.0),
            attribute("category", .stringAttributeType, optional: true),
            attribute("date", .dateAttributeType, optional: false),
            attribute("details", .stringAttributeType, optional: false),
            attribute("id", .UUIDAttributeType, optional: false),
            attribute("tripDetails", .stringAttributeType, optional: true),
            attribute("type", .stringAttributeType, optional: false),
        ]
    }

    private static func entity(_ name: String, _ attributes: [NSAttributeDescription]) -> NSEntityDescription {
        let entity = NSEntityDescription()
        entity.name = name
        // A plain class, so these models never compete with the app's model
        // for the TransactionItem/AssetItem subclasses. The class name is not
        // part of the version hash.
        entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
        entity.properties = attributes
        return entity
    }

    /// The model of the October 2025 build (TransactionItem only).
    static func october2025() -> NSManagedObjectModel {
        let model = NSManagedObjectModel()
        model.entities = [entity("TransactionItem", october2025TransactionAttributes())]
        return model
    }

    /// TransactionItem in version 1.2: the currency fields added.
    private static func v12TransactionAttributes() -> [NSAttributeDescription] {
        october2025TransactionAttributes() + [
            attribute("currencyCode", .stringAttributeType, optional: true),
            attribute("originalAmount", .doubleAttributeType, optional: true, default: 0.0),
        ]
    }

    /// AssetItem in version 1.2.
    private static func v12AssetAttributes() -> [NSAttributeDescription] {
        [
            attribute("currencyCode", .stringAttributeType, optional: true),
            attribute("depreciationRate", .doubleAttributeType, optional: true, default: 0.0),
            attribute("id", .UUIDAttributeType, optional: true),
            attribute("isLinear", .booleanAttributeType, optional: true),
            attribute("name", .stringAttributeType, optional: true),
            attribute("originalPrice", .doubleAttributeType, optional: true, default: 0.0),
            attribute("purchaseDate", .dateAttributeType, optional: true),
            attribute("purchasePrice", .doubleAttributeType, optional: true, default: 0.0),
        ]
    }

    /// The model of version 1.2 (build 3): currency fields and AssetItem.
    static func v12() -> NSManagedObjectModel {
        let model = NSManagedObjectModel()
        model.entities = [entity("AssetItem", v12AssetAttributes()), entity("TransactionItem", v12TransactionAttributes())]
        return model
    }

    /// The first 2.0 model (WS0): voucher numbers, counterparty and the
    /// change-log dates on transactions, class, disposal, rule and the flat
    /// private share on assets, and the change log itself; before the
    /// "Price includes VAT" flag.
    static func ws0() -> NSManagedObjectModel {
        let transaction = entity("TransactionItem", v12TransactionAttributes() + [
            attribute("counterparty", .stringAttributeType, optional: true),
            attribute("createdAt", .dateAttributeType, optional: true),
            attribute("linkedInvoiceNumber", .stringAttributeType, optional: true),
            attribute("modifiedAt", .dateAttributeType, optional: true),
            attribute("voucherNumber", .integer32AttributeType, optional: false, default: 0),
            attribute("voucherYear", .integer16AttributeType, optional: false, default: 0),
        ])
        let asset = entity("AssetItem", v12AssetAttributes() + [
            attribute("assetClass", .stringAttributeType, optional: true),
            attribute("createdAt", .dateAttributeType, optional: true),
            attribute("disposalDate", .dateAttributeType, optional: true),
            attribute("disposalKind", .stringAttributeType, optional: true),
            attribute("disposalProceeds", .doubleAttributeType, optional: false, default: 0.0),
            attribute("firstYearRule", .stringAttributeType, optional: true),
            attribute("notes", .stringAttributeType, optional: true),
            attribute("privateUseFlatRate", .booleanAttributeType, optional: false, default: false),
        ])
        let attachment = attribute("attachmentData", .binaryDataAttributeType, optional: true)
        attachment.allowsExternalBinaryDataStorage = true
        let audit = entity("AuditEvent", [
            attribute("action", .stringAttributeType, optional: true),
            attachment,
            attribute("attachmentFilename", .stringAttributeType, optional: true),
            attribute("details", .stringAttributeType, optional: true),
            attribute("entityID", .stringAttributeType, optional: true),
            attribute("entityKind", .stringAttributeType, optional: true),
            attribute("id", .UUIDAttributeType, optional: true),
            attribute("reference", .stringAttributeType, optional: true),
            attribute("summary", .stringAttributeType, optional: true),
            attribute("timestamp", .dateAttributeType, optional: true),
        ])
        let model = NSManagedObjectModel()
        model.entities = [asset, audit, transaction]
        return model
    }
}

/// A SQLite store on disk with `model`, migrating automatically like the app.
func openStore(at url: URL, model: NSManagedObjectModel) throws -> NSPersistentContainer {
    let container = NSPersistentContainer(name: "MangoAccounting", managedObjectModel: model)
    let description = NSPersistentStoreDescription(url: url)
    description.type = NSSQLiteStoreType
    description.shouldMigrateStoreAutomatically = true
    description.shouldInferMappingModelAutomatically = true
    container.persistentStoreDescriptions = [description]

    var loadError: Error?
    container.loadPersistentStores { _, error in loadError = error }
    if let loadError { throw loadError }
    return container
}

/// Closes a store cleanly so the write-ahead log is checkpointed.
func closeStore(_ container: NSPersistentContainer) throws {
    for store in container.persistentStoreCoordinator.persistentStores {
        try container.persistentStoreCoordinator.remove(store)
    }
}

@Suite("Store migration from the shipped models", .serialized)
@MainActor
struct StoreMigrationTests {

    /// The model this build loads. Reused rather than loaded a second time,
    /// which would make Core Data warn on every insert.
    private var currentModel: NSManagedObjectModel {
        PersistenceController.shared.container.managedObjectModel
    }

    private func withTemporaryStoreURL(_ body: (URL) throws -> Void) throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoMigration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory.appendingPathComponent("MangoAccounting.sqlite"))
    }

    private let rows: [(details: String, amount: Double, type: String, year: Int, km: Double, trip: String?)] = [
        ("Coffee with client", 42.50, "Expense", 2024, 0, nil),
        ("Project A milestone", 4_800.00, "Income", 2024, 0, nil),
        ("Train ticket", 88.00, "Expense", 2025, 240, "Zürich – Bern, client visit"),
    ]

    private func insertTransactions(into context: NSManagedObjectContext, withCurrency: Bool) {
        for row in rows {
            let item = NSEntityDescription.insertNewObject(forEntityName: "TransactionItem", into: context)
            item.setValue(UUID(), forKey: "id")
            item.setValue(row.details, forKey: "details")
            item.setValue(row.amount, forKey: "amount")
            item.setValue(row.type, forKey: "type")
            item.setValue("Car Expenses", forKey: "category")
            item.setValue(row.km, forKey: "carKilometers")
            item.setValue(row.trip, forKey: "tripDetails")
            item.setValue(Data([0x25, 0x50, 0x44, 0x46]), forKey: "billImage")
            item.setValue("pdf", forKey: "billType")
            item.setValue("\(row.details).pdf", forKey: "billFilename")
            item.setValue(FiscalCalendar.yearBounds(row.year).start.addingTimeInterval(86_400 * 40), forKey: "date")
            if withCurrency {
                item.setValue("EUR", forKey: "currencyCode")
                item.setValue(row.amount * 1.1, forKey: "originalAmount")
            }
        }
    }

    /// Reads the migrated transactions back and checks every shipped field
    /// plus the defaults of the fields added since.
    private func verifyTransactions(in context: NSManagedObjectContext, withCurrency: Bool) throws {
        let migrated = try context.fetch(NSFetchRequest<TransactionItem>(entityName: "TransactionItem"))
        #expect(migrated.count == rows.count, "no transaction may be lost on update")

        let byDetails = Dictionary(uniqueKeysWithValues: migrated.map { ($0.details ?? "", $0) })
        for row in rows {
            let item = try #require(byDetails[row.details], "\(row.details) went missing")
            #expect(item.amount == row.amount)
            #expect(item.type == row.type)
            #expect(item.kind?.rawValue == row.type)
            #expect(item.category == "Car Expenses")
            #expect(item.carKilometers == row.km)
            #expect(item.tripDetails == row.trip)
            #expect(item.billImage == Data([0x25, 0x50, 0x44, 0x46]))
            #expect(item.billFilename == "\(row.details).pdf")
            let date = try #require(item.date)
            #expect(FiscalCalendar.year(of: date) == row.year, "the fiscal year must not shift")
            if withCurrency {
                #expect(item.currencyCode == "EUR")
                #expect(abs(item.originalAmount - row.amount * 1.1) < 0.000_001)
            } else {
                #expect(item.currencyCode == nil)
                #expect(item.originalAmount == 0)
            }

            // Added in 2.0: present, at their defaults.
            #expect(item.voucherNumber == 0)
            #expect(item.voucherYear == 0)
            #expect(item.counterparty == nil)
            #expect(item.createdAt == nil)
            #expect(item.modifiedAt == nil)
            #expect(item.linkedInvoiceNumber == nil)
        }
    }

    @Test("the code-built shipped models have exactly the shipped schemas")
    func shippedModelsMatchTheReleases() {
        let october = ShippedModels.october2025().entitiesByName
        #expect(october.keys.sorted() == ["TransactionItem"])
        #expect(october["TransactionItem"]?.versionHash.base64EncodedString()
                == ShippedModels.october2025TransactionHash)

        let v12 = ShippedModels.v12().entitiesByName
        #expect(v12.keys.sorted() == ["AssetItem", "TransactionItem"])
        #expect(v12["TransactionItem"]?.versionHash.base64EncodedString() == ShippedModels.v12TransactionHash)
        #expect(v12["AssetItem"]?.versionHash.base64EncodedString() == ShippedModels.v12AssetHash)

        let ws0 = ShippedModels.ws0().entitiesByName
        #expect(ws0.keys.sorted() == ["AssetItem", "AuditEvent", "TransactionItem"])
        #expect(ws0["TransactionItem"]?.versionHash.base64EncodedString() == ShippedModels.ws0TransactionHash)
        #expect(ws0["AssetItem"]?.versionHash.base64EncodedString() == ShippedModels.ws0AssetHash)
        #expect(ws0["AuditEvent"]?.versionHash.base64EncodedString() == ShippedModels.ws0AuditEventHash)
    }

    @Test("the current model changes the shipped entities, so migration really runs")
    func currentModelDiffersFromShipped() {
        let current = currentModel.entitiesByName
        #expect(current["TransactionItem"]?.versionHash.base64EncodedString() != ShippedModels.v12TransactionHash)
        #expect(current["AssetItem"]?.versionHash.base64EncodedString() != ShippedModels.v12AssetHash)
        #expect(current["AuditEvent"] != nil)
        // The VAT flag changed AssetItem in place after WS0.
        #expect(current["AssetItem"]?.versionHash.base64EncodedString() != ShippedModels.ws0AssetHash)
    }

    @Test("a store written by the October 2025 build opens here with every row intact")
    func migratesFromOctober2025() throws {
        try withTemporaryStoreURL { url in
            let old = try openStore(at: url, model: ShippedModels.october2025())
            insertTransactions(into: old.viewContext, withCurrency: false)
            try old.viewContext.save()
            try closeStore(old)

            let current = try openStore(at: url, model: currentModel)
            defer { try? closeStore(current) }
            let context = current.viewContext
            try verifyTransactions(in: context, withCurrency: false)

            // Entities added since then are present, empty and usable.
            #expect(try context.count(for: NSFetchRequest<NSManagedObject>(entityName: "AssetItem")) == 0)
            #expect(try context.count(for: NSFetchRequest<NSManagedObject>(entityName: "AuditEvent")) == 0)
            let asset = NSEntityDescription.insertNewObject(forEntityName: "AssetItem", into: context)
            asset.setValue(UUID(), forKey: "id")
            asset.setValue("RED Komodo", forKey: "name")
            asset.setValue(10_000.0, forKey: "purchasePrice")
            asset.setValue(FiscalCalendar.yearBounds(2025).start, forKey: "purchaseDate")
            try context.save()
            #expect(try context.count(for: NSFetchRequest<NSManagedObject>(entityName: "AssetItem")) == 1)
        }
    }

    @Test("the ledger finds the rows of a 1.2 store that have a receipt without reading any receipt")
    func receiptIDsInV12Store() throws {
        try withTemporaryStoreURL { url in
            let old = try openStore(at: url, model: ShippedModels.v12())
            // 1.x wrote no billType: a receipt is only its image data.
            let receipts: [(details: String, image: Data?)] = [
                ("With receipt", Data([0xFF, 0xD8, 0xFF])),
                ("Without receipt", nil),
                ("Second receipt", Data([0x25, 0x50, 0x44, 0x46])),
            ]
            for row in receipts {
                let item = NSEntityDescription.insertNewObject(forEntityName: "TransactionItem", into: old.viewContext)
                item.setValue(UUID(), forKey: "id")
                item.setValue(row.details, forKey: "details")
                item.setValue(10.0, forKey: "amount")
                item.setValue("Expense", forKey: "type")
                item.setValue(FiscalCalendar.yearBounds(2025).start, forKey: "date")
                item.setValue(row.image, forKey: "billImage")
            }
            try old.viewContext.save()
            try closeStore(old)

            let current = try openStore(at: url, model: currentModel)
            defer { try? closeStore(current) }
            let context = current.viewContext
            let ids = LedgerQuery.idsWithReceipt(in: context)

            let listed = try context.fetch(LedgerQuery.fetchRequest(
                year: 2025, kind: .all, category: nil, sort: .dateAscending))
            #expect(listed.count == 3)
            #expect(Set(listed.filter { ids.contains($0.objectID) }.compactMap(\.details))
                    == ["With receipt", "Second receipt"])
            // The same rows as what the entry itself reports.
            let fromEntries = Set(listed.filter(\.hasReceipt).map(\.objectID))
            #expect(fromEntries == ids)
        }
    }

    @Test("a store written by version 1.2 opens here with every row intact")
    func migratesFromV12() throws {
        try withTemporaryStoreURL { url in
            let old = try openStore(at: url, model: ShippedModels.v12())
            let oldContext = old.viewContext
            insertTransactions(into: oldContext, withCurrency: true)
            let asset = NSEntityDescription.insertNewObject(forEntityName: "AssetItem", into: oldContext)
            let assetID = UUID()
            asset.setValue(assetID, forKey: "id")
            asset.setValue("MacBook Pro", forKey: "name")
            asset.setValue(3_200.0, forKey: "purchasePrice")
            asset.setValue(2_900.0, forKey: "originalPrice")
            asset.setValue("EUR", forKey: "currencyCode")
            asset.setValue(20.0, forKey: "depreciationRate")
            asset.setValue(true, forKey: "isLinear")
            asset.setValue(FiscalCalendar.yearBounds(2024).start, forKey: "purchaseDate")
            try oldContext.save()
            try closeStore(old)

            let current = try openStore(at: url, model: currentModel)
            defer { try? closeStore(current) }
            let context = current.viewContext
            try verifyTransactions(in: context, withCurrency: true)

            let assets = try context.fetch(NSFetchRequest<AssetItem>(entityName: "AssetItem"))
            let migrated = try #require(assets.first)
            #expect(assets.count == 1)
            #expect(migrated.id == assetID)
            #expect(migrated.name == "MacBook Pro")
            #expect(migrated.purchasePrice == 3_200)
            #expect(migrated.originalPrice == 2_900)
            #expect(migrated.currencyCode == "EUR")
            #expect(migrated.depreciationRate == 20)
            #expect(migrated.isLinear)
            #expect(migrated.purchaseDate == FiscalCalendar.yearBounds(2024).start)

            // Added in 2.0, at their defaults; the class is inferred from the rate.
            #expect(migrated.assetClass == nil)
            #expect(migrated.effectiveClass == .it, "20 % linear is half of the 40 % IT rate")
            #expect(migrated.disposalDate == nil)
            #expect(migrated.disposalKind == nil)
            #expect(migrated.disposalProceeds == 0)
            #expect(migrated.privateUseFlatRate == false)
            #expect(migrated.purchasePriceIncludesVAT == false)
            #expect(migrated.notes == nil)
            #expect(migrated.createdAt == nil)

            // Depreciation reads the migrated row exactly as before.
            #expect(migrated.bookValue(atEndOfYear: 2024, rule: .fullYear) == 2_560)
        }
    }

    @Test("a store written with the first 2.0 model opens here with every row intact and the VAT flag off")
    func migratesFromWS0() throws {
        try withTemporaryStoreURL { url in
            let old = try openStore(at: url, model: ShippedModels.ws0())
            let oldContext = old.viewContext
            insertTransactions(into: oldContext, withCurrency: true)
            let van = NSEntityDescription.insertNewObject(forEntityName: "AssetItem", into: oldContext)
            let vanID = UUID()
            let bought = FiscalCalendar.yearBounds(2025).start.addingTimeInterval(86_400 * 20)
            van.setValue(vanID, forKey: "id")
            van.setValue("VW Caddy", forKey: "name")
            van.setValue(34_592.0, forKey: "purchasePrice")
            van.setValue(34_592.0, forKey: "originalPrice")
            van.setValue("CHF", forKey: "currencyCode")
            van.setValue(40.0, forKey: "depreciationRate")
            van.setValue(false, forKey: "isLinear")
            van.setValue(bought, forKey: "purchaseDate")
            van.setValue(AssetClass.vehicle.rawValue, forKey: "assetClass")
            van.setValue(FirstYearDepreciationRule.fullYear.rawValue, forKey: "firstYearRule")
            van.setValue(true, forKey: "privateUseFlatRate")
            van.setValue("Lieferwagen", forKey: "notes")
            let event = NSEntityDescription.insertNewObject(forEntityName: "AuditEvent", into: oldContext)
            event.setValue(UUID(), forKey: "id")
            event.setValue("create", forKey: "action")
            event.setValue("asset", forKey: "entityKind")
            event.setValue(vanID.uuidString, forKey: "entityID")
            event.setValue("VW Caddy", forKey: "summary")
            event.setValue(bought, forKey: "timestamp")
            try oldContext.save()
            try closeStore(old)

            let current = try openStore(at: url, model: currentModel)
            defer { try? closeStore(current) }
            let context = current.viewContext
            try verifyTransactions(in: context, withCurrency: true)
            #expect(try context.count(for: NSFetchRequest<NSManagedObject>(entityName: "AuditEvent")) == 1)

            let assets = try context.fetch(NSFetchRequest<AssetItem>(entityName: "AssetItem"))
            let migrated = try #require(assets.first)
            #expect(assets.count == 1)
            #expect(migrated.id == vanID)
            #expect(migrated.purchasePrice == 34_592)
            #expect(migrated.effectiveClass == .vehicle)
            #expect(migrated.privateUseFlatRate)
            #expect(migrated.notes == "Lieferwagen")
            // Added after WS0, at its default: the stored price is the base of
            // the private share, as before the flag existed.
            #expect(migrated.purchasePriceIncludesVAT == false)
            // 34 592 × 0.9 % × 12 months of 2025 = 3 735.936.
            #expect(migrated.vehiclePrivateShare(forYear: 2025) == 3_735.94)
        }
    }

    @Test("after the update, existing entries get voucher numbers per year in date order")
    func backfillAfterMigration() throws {
        try withTemporaryStoreURL { url in
            let old = try openStore(at: url, model: ShippedModels.v12())
            insertTransactions(into: old.viewContext, withCurrency: true)
            try old.viewContext.save()
            try closeStore(old)

            let current = try openStore(at: url, model: currentModel)
            defer { try? closeStore(current) }
            let context = current.viewContext

            let assigned = try VoucherNumbering.backfill(in: context, batchSize: 2)
            #expect(assigned == rows.count)

            let items = try context.fetch(NSFetchRequest<TransactionItem>(entityName: "TransactionItem"))
            let labels = Dictionary(uniqueKeysWithValues: items.map { ($0.details ?? "", $0.voucherLabel) })
            // The two 2024 rows share a date; their order is fixed by id, so only
            // the set of numbers is predictable.
            #expect(Set([labels["Coffee with client"], labels["Project A milestone"]]) == ["2024-001", "2024-002"])
            #expect(labels["Train ticket"] == "2025-001")

            // One change-log entry for the whole run, none per row.
            let events = AuditTrail.allEvents(in: context)
            #expect(events.count == 1)
            #expect(events.first?.auditAction == .migration)

            // Idempotent: a second launch finds nothing to do.
            #expect(try VoucherNumbering.backfill(in: context) == 0)
            #expect(AuditTrail.allEvents(in: context).count == 1)
        }
    }

    @Test("the recovery path is not reachable for a store that only needs migration")
    func migrationDoesNotTriggerRecovery() throws {
        // The old code treated any NSCocoaErrorDomain error as grounds to delete
        // the store. A routine model addition must not look like a failure at all.
        for model in [ShippedModels.october2025(), ShippedModels.v12(), ShippedModels.ws0()] {
            try withTemporaryStoreURL { url in
                let old = try openStore(at: url, model: model)
                try closeStore(old)

                // Opening with the current model must simply succeed.
                let reopened = try openStore(at: url, model: currentModel)
                #expect(reopened.persistentStoreCoordinator.persistentStores.count == 1)
                #expect(FileManager.default.fileExists(atPath: url.path))
                try closeStore(reopened)
            }
        }
    }
}
