//
//  Persistence.swift
//  MangoAccounting
//
//  Created by Luc Lafrenaye on 14.08.2025.
//

import CoreData
import Foundation

/// Why the persistent store could not be opened on this launch.
///
/// The app surfaces this instead of crashing, so a bad launch never costs the
/// user their ledger. Recovery is always explicit — see
/// `PersistenceController.backUpAndStartFresh()`.
enum StoreLoadFailure: Equatable {
    /// The store on disk does not match the current data model and lightweight
    /// migration could not bridge the gap.
    case incompatibleWithModel(message: String)

    /// The store could not be read for a reason unrelated to the model — a full
    /// disk, missing permissions, a locked or in-use file. Very often transient,
    /// so the store must be left exactly where it is.
    case unreadable(message: String)

    var message: String {
        switch self {
        case .incompatibleWithModel(let message), .unreadable(let message):
            return message
        }
    }

    /// Whether starting over with a fresh store is a sensible offer. Only true
    /// for a genuine model mismatch; a transient read failure should be retried,
    /// never "fixed" by setting the user's data aside.
    var allowsStartingFresh: Bool {
        if case .incompatibleWithModel = self { return true }
        return false
    }
}

final class PersistenceController: ObservableObject {

    static let shared = PersistenceController()

    /// In-memory controller for SwiftUI previews, seeded with sample rows.
    static var preview: PersistenceController = {
        let result = PersistenceController(inMemory: true)
        let viewContext = result.container.viewContext
        for i in 0..<8 {
            let newItem = TransactionItem(context: viewContext)
            newItem.id = UUID()
            newItem.date = Calendar.current.date(byAdding: .day, value: -i, to: Date())
            newItem.details = i % 2 == 0 ? "Income Example \(i)" : "Expense Example \(i)"
            newItem.amount = i % 2 == 0 ? Double.random(in: 500...2000) : Double.random(in: 50...300)
            newItem.type = i % 2 == 0 ? "Income" : "Expense"
            newItem.category = i % 2 == 0 ? "Project A" : "Office Supplies"
            newItem.currencyCode = "CHF"
            newItem.originalAmount = newItem.amount
        }
        do {
            try viewContext.save()
        } catch {
            let nsError = error as NSError
            print("Unresolved error during preview setup: \(nsError), \(nsError.userInfo)")
        }
        return result
    }()

    let container: NSPersistentCloudKitContainer

    /// Non-nil when the store could not be opened. The UI presents a recovery
    /// screen instead of the app while this is set.
    @Published private(set) var loadFailure: StoreLoadFailure?

    /// Path of the store that was moved aside by `backUpAndStartFresh()`, so the
    /// recovery screen can show the user where their old data went.
    @Published private(set) var lastBackupURL: URL?

    /// Copy of the store taken on this launch before Core Data migrated it to
    /// this build's model (see `copyStoreBeforeMigrationIfNeeded`); nil when
    /// no migration was needed.
    @Published private(set) var preUpgradeCopyURL: URL?

    private static let modelName = "MangoAccounting"

    /// Previews and snapshot tests use a store in memory, which must not take
    /// over the shared archive's change-log hook.
    private let isInMemory: Bool

    /// Core Data error codes that mean "this store's schema does not match this
    /// model". These are the only failures where recreating the store is a
    /// coherent recovery.
    ///
    /// Deliberately excluded: `NSPersistentStoreIncompatibleSchemaError` (134020),
    /// which despite its name also covers database-level problems such as missing
    /// permissions; `NSMigrationCancelledError`, which this app never triggers;
    /// and the source/destination store errors, which can be caused by disk
    /// trouble rather than the model.
    private static let modelMismatchCodes: Set<Int> = [
        NSPersistentStoreIncompatibleVersionHashError,
        NSMigrationError,
        NSMigrationMissingSourceModelError,
        NSMigrationMissingMappingModelError,
        NSEntityMigrationPolicyError,
        NSInferredMappingModelError,
    ]

    /// The data model, loaded once per process and shared by every controller.
    ///
    /// Each container loading its own copy left two models claiming the
    /// TransactionItem/AssetItem classes as soon as a second controller
    /// existed (a preview or test store beside the real one): `+entity` then
    /// failed and every `@FetchRequest` built from it threw "A fetch request
    /// must have an entity".
    private static let sharedModel: NSManagedObjectModel? = {
        let bundle = Bundle(for: PersistenceController.self)
        guard let url = bundle.url(forResource: modelName, withExtension: "momd") else { return nil }
        return NSManagedObjectModel(contentsOf: url)
    }()

    init(inMemory: Bool = false) {
        let container: NSPersistentCloudKitContainer
        if let model = Self.sharedModel {
            container = NSPersistentCloudKitContainer(name: Self.modelName, managedObjectModel: model)
        } else {
            container = NSPersistentCloudKitContainer(name: Self.modelName)
        }

        if let description = container.persistentStoreDescriptions.first {
            if inMemory {
                description.url = URL(fileURLWithPath: "/dev/null")
            }
            #if DEBUG
            // UI tests run against a disposable store so they are reproducible and
            // never touch the user's real database.
            if !inMemory, UITestSupport.isActive {
                UITestSupport.resetSupportingState()
                description.url = UITestSupport.makeCleanStoreURL()
            }
            #endif
            // Lightweight migration: adding entities or optional attributes is
            // inferred automatically, which is how every model change so far has
            // reached existing users.
            description.setOption(true as NSNumber, forKey: NSMigratePersistentStoresAutomaticallyOption)
            description.setOption(true as NSNumber, forKey: NSInferMappingModelAutomaticallyOption)
        }

        container.viewContext.automaticallyMergesChangesFromParent = true
        container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy

        self.container = container
        self.isInMemory = inMemory
        self.loadFailure = loadStores()
        if loadFailure == nil {
            storeDidLoad()
        }

        #if DEBUG
        // Seeded after the change log is installed, so the seed rows get
        // voucher numbers and timestamps exactly like rows a user enters.
        if !inMemory, UITestSupport.isActive, loadFailure == nil {
            UITestSupport.seed(into: container.viewContext)
        }
        #endif
    }

    // MARK: - After loading

    /// Work that needs an open store. None of it may stop the app from
    /// opening: a failure here is logged and the user's data stays as it was.
    private func storeDidLoad() {
        let viewContext = container.viewContext

        // Every later save of the view context is stamped, numbered and logged.
        AuditTrail.install(on: viewContext)

        // Entries recorded before 2.0 have no voucher number yet. A separate
        // context keeps the batch work off the objects the UI will show; the
        // numbers are merged into the view context afterwards.
        do {
            try VoucherNumbering.backfill(in: container.newBackgroundContext(), mergingInto: [viewContext])
        } catch {
            NSLog("Voucher numbers could not be assigned: %@", error.localizedDescription)
        }

        // The archive is a single shared folder; only the real store logs it.
        if !isInMemory {
            DocumentStore.shared.auditHandler = AuditTrail.documentAuditHandler(context: viewContext)
            DocumentStore.shared.loggedChecksum = AuditTrail.loggedChecksumLookup(
                coordinator: container.persistentStoreCoordinator
            )
            // Before anything can delete or renumber an invoice archived by an
            // earlier version, its number is written to the issued-number
            // registry, so it is never offered again.
            DocumentStore.shared.seedIssuedNumberRegistry()
            DocumentStore.shared.backfillMissingInvoiceMetadata()
        }
    }

    // MARK: - Loading

    /// Attaches the store, first copying it aside when this build is about to
    /// migrate it. Migration rewrites the store in place, and version 1.x opens
    /// a newer store by migrating it *down* (dropping every field it does not
    /// know), so the copy is the only way back to the data as it was.
    private func loadStores() -> StoreLoadFailure? {
        if !isInMemory, preUpgradeCopyURL == nil, let url = container.persistentStoreDescriptions.first?.url {
            do {
                if let copy = try Self.copyStoreBeforeMigrationIfNeeded(at: url, model: container.managedObjectModel) {
                    preUpgradeCopyURL = copy
                    NSLog("MangoAccounting: copied the database to %@ before updating it for this version.", copy.path)
                }
            } catch {
                // Nothing has been migrated yet; a retry (after freeing disk
                // space, say) tries again.
                return .unreadable(message: String(
                    format: AppLanguage.localized("Before the database is updated for this version, a copy of it is made. The copy could not be written, so nothing was changed: %@"),
                    error.localizedDescription))
            }
        }
        return Self.attachStores(to: container)
    }

    /// Attaches the persistent stores, returning a failure description rather
    /// than trapping. Nothing on disk is modified here under any circumstances.
    private static func attachStores(to container: NSPersistentCloudKitContainer) -> StoreLoadFailure? {
        var loadError: NSError?
        container.loadPersistentStores { _, error in
            // For local stores this handler runs synchronously, once per store.
            if let error = error as NSError?, loadError == nil {
                loadError = error
            }
        }

        guard let error = loadError else { return nil }

        let detail = error.localizedDescription
        if modelMismatchCodes.contains(error.code) {
            return .incompatibleWithModel(message: detail)
        }
        return .unreadable(message: detail)
    }

    /// Re-attempts the load, for failures that may have been transient.
    func retry() {
        guard loadFailure != nil else { return }
        // Drop any half-attached stores so the retry starts clean.
        detachLoadedStores()
        loadFailure = loadStores()
        if loadFailure == nil {
            storeDidLoad()
        }
    }

    /// Moves the unreadable store aside — never deletes it — and creates a fresh
    /// one in its place. Only offered for a genuine model mismatch, and only ever
    /// called from an explicit user action.
    func backUpAndStartFresh() {
        guard let failure = loadFailure, failure.allowsStartingFresh else { return }
        guard let storeURL = container.persistentStoreDescriptions.first?.url else {
            loadFailure = .unreadable(message: AppLanguage.localized("The location of the database could not be determined."))
            return
        }

        detachLoadedStores()

        do {
            lastBackupURL = try Self.moveStoreAside(at: storeURL)
        } catch {
            loadFailure = .unreadable(message: String(
                format: AppLanguage.localized("The database could not be moved aside: %@"),
                error.localizedDescription))
            return
        }

        loadFailure = Self.attachStores(to: container)
        if loadFailure == nil {
            storeDidLoad()
        }
    }

    private func detachLoadedStores() {
        let coordinator = container.persistentStoreCoordinator
        for store in coordinator.persistentStores {
            try? coordinator.remove(store)
        }
    }

    // MARK: - Backup

    /// Every file that makes up the store at `storeURL`, paired with its
    /// counterpart for a store whose file name stem is `otherStem`: the main
    /// file, the write-ahead-log sidecars and the folder of external binary
    /// data. Only the main file is guaranteed to exist.
    ///
    /// SQLite names its sidecars "MangoAccounting.sqlite-wal" and "-shm": a
    /// suffix appended to the whole filename, not a second path extension.
    /// Getting this wrong leaves a stale write-ahead log that can bleed rows
    /// from the old database into the new one. Core Data keeps attributes
    /// stored outside the database (the change log's attachments: deleted
    /// receipts and archived PDFs) in ".MangoAccounting_SUPPORT" beside it;
    /// a store separated from that folder reads those attachments as empty.
    static func storeFiles(of storeURL: URL, pairedWithStem otherStem: String) -> [(own: URL, other: URL)] {
        let directory = storeURL.deletingLastPathComponent()
        let stem = storeURL.deletingPathExtension().lastPathComponent
        let extensionName = storeURL.pathExtension
        let otherMain = directory.appendingPathComponent(
            extensionName.isEmpty ? otherStem : "\(otherStem).\(extensionName)"
        )
        var files: [(own: URL, other: URL)] = [(storeURL, otherMain)]
        for suffix in ["-wal", "-shm"] {
            files.append((
                directory.appendingPathComponent(storeURL.lastPathComponent + suffix),
                directory.appendingPathComponent(otherMain.lastPathComponent + suffix)
            ))
        }
        files.append((
            directory.appendingPathComponent(".\(stem)_SUPPORT", isDirectory: true),
            directory.appendingPathComponent(".\(otherStem)_SUPPORT", isDirectory: true)
        ))
        return files
    }

    /// "<stem>-<label>-<timestamp>", with "-2", "-3" … appended until no file
    /// of a store with that stem exists, so two copies within the same second
    /// cannot collide.
    private static func freeStem(besides storeURL: URL, label: String) -> String {
        let fileManager = FileManager.default
        let base = "\(storeURL.deletingPathExtension().lastPathComponent)-\(label)-\(backupTimestamp())"
        var candidate = base
        var attempt = 2
        while storeFiles(of: storeURL, pairedWithStem: candidate)
            .contains(where: { fileManager.fileExists(atPath: $0.other.path) }) {
            candidate = "\(base)-\(attempt)"
            attempt += 1
        }
        return candidate
    }

    /// Renames the store, its write-ahead-log sidecars and its external-data
    /// folder out of the way, returning the new location of the main file.
    ///
    /// All or nothing: if one rename fails, the ones already done are undone
    /// and the error is rethrown, so a backup is never left half-moved.
    static func moveStoreAside(at storeURL: URL) throws -> URL {
        let fileManager = FileManager.default
        let files = storeFiles(of: storeURL, pairedWithStem: freeStem(besides: storeURL, label: "backup"))

        var moved: [(own: URL, other: URL)] = []
        do {
            for file in files where file.own == storeURL || fileManager.fileExists(atPath: file.own.path) {
                try fileManager.moveItem(at: file.own, to: file.other)
                moved.append(file)
            }
        } catch {
            for file in moved.reversed() {
                try? fileManager.moveItem(at: file.other, to: file.own)
            }
            throw error
        }
        return files[0].other
    }

    /// Copies the store before Core Data migrates it in place to `model`, and
    /// returns the copy's main file; nil when the store does not exist, cannot
    /// be read (the load then reports it) or already matches `model`.
    ///
    /// The store is not open yet, so copying its files gives a consistent
    /// copy. The copy ("MangoAccounting-before-upgrade-<time>.sqlite" with its
    /// sidecars and external-data folder) is never deleted automatically. A
    /// failed copy removes what it wrote and rethrows.
    static func copyStoreBeforeMigrationIfNeeded(at storeURL: URL, model: NSManagedObjectModel) throws -> URL? {
        let fileManager = FileManager.default
        guard storeURL.isFileURL, storeURL.path != "/dev/null",
              fileManager.fileExists(atPath: storeURL.path),
              let metadata = try? NSPersistentStoreCoordinator.metadataForPersistentStore(
                  ofType: NSSQLiteStoreType, at: storeURL, options: nil
              ),
              !model.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata)
        else { return nil }

        let files = storeFiles(of: storeURL, pairedWithStem: freeStem(besides: storeURL, label: "before-upgrade"))
        var written: [URL] = []
        do {
            for file in files where file.own == storeURL || fileManager.fileExists(atPath: file.own.path) {
                try fileManager.copyItem(at: file.own, to: file.other)
                written.append(file.other)
            }
        } catch {
            for url in written { try? fileManager.removeItem(at: url) }
            throw error
        }
        return files[0].other
    }

    private static func backupTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.string(from: Date())
    }
}
