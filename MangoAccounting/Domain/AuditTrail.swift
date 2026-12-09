// AuditTrail.swift
//
// The change log. Every insert, real change and deletion of a transaction or
// asset is recorded as an `AuditEvent` in the same save, with the old and new
// values; a deleted entry is kept as a full snapshot and a replaced or deleted
// receipt is copied into the log. Intended to make changes to the books
// detectable as the GeBüV (Art. 3 and 9) asks; it does not make them
// impossible.

import CoreData
import Foundation

/// What happened. A struct rather than an enum so other parts of the app can
/// add actions in their own files (`extension AuditAction { static let … }`).
struct AuditAction: RawRepresentable, Hashable, Codable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(_ rawValue: String) { self.rawValue = rawValue }

    static let create = AuditAction("create")
    static let update = AuditAction("update")
    static let delete = AuditAction("delete")
    static let closeYear = AuditAction("closeYear")
    static let reopenYear = AuditAction("reopenYear")
    static let archiveDocument = AuditAction("archiveDocument")
    static let deleteDocument = AuditAction("deleteDocument")
    static let invoicePaid = AuditAction("invoicePaid")
    static let invoiceUnpaid = AuditAction("invoiceUnpaid")
    static let invoiceCancelled = AuditAction("invoiceCancelled")
    static let invoiceStatusTracked = AuditAction("invoiceStatusTracked")
    static let invoiceAmountSet = AuditAction("invoiceAmountSet")
    static let migration = AuditAction("migration")
    static let exportData = AuditAction("exportData")

    /// UI label for the known actions; the raw value otherwise.
    var labelKey: String {
        switch self {
        case .create: return "Created"
        case .update: return "Changed"
        case .delete: return "Deleted"
        case .closeYear: return "Fiscal year closed"
        case .reopenYear: return "Fiscal year reopened"
        case .archiveDocument: return "Saved to archive"
        case .deleteDocument: return "Deleted from archive"
        case .invoicePaid: return "Marked as paid"
        case .invoiceUnpaid: return "Marked as unpaid"
        case .invoiceCancelled: return "Invoice cancelled"
        case .invoiceStatusTracked: return "Payment status set"
        case .invoiceAmountSet: return "Invoice amount entered"
        case .migration: return "Data updated"
        case .exportData: return "Data exported"
        default: return rawValue
        }
    }

    /// German wording for exports (CSV), which stay German like the reports.
    var germanLabel: String {
        switch self {
        case .create: return "Erfasst"
        case .update: return "Geändert"
        case .delete: return "Gelöscht"
        case .closeYear: return "Geschäftsjahr abgeschlossen"
        case .reopenYear: return "Geschäftsjahr wieder geöffnet"
        case .archiveDocument: return "Im Archiv gespeichert"
        case .deleteDocument: return "Aus dem Archiv gelöscht"
        case .invoicePaid: return "Als bezahlt markiert"
        case .invoiceUnpaid: return "Als unbezahlt markiert"
        case .invoiceCancelled: return "Rechnung storniert"
        case .invoiceStatusTracked: return "Zahlungsstatus gesetzt"
        case .invoiceAmountSet: return "Rechnungsbetrag erfasst"
        case .migration: return "Daten aktualisiert"
        case .exportData: return "Daten exportiert"
        default: return rawValue
        }
    }
}

/// What kind of record an event is about.
struct AuditEntityKind: RawRepresentable, Hashable, Codable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(_ rawValue: String) { self.rawValue = rawValue }

    static let transaction = AuditEntityKind("transaction")
    static let asset = AuditEntityKind("asset")
    static let invoice = AuditEntityKind("invoice")
    static let report = AuditEntityKind("report")
    static let fiscalYear = AuditEntityKind("fiscalYear")
    static let app = AuditEntityKind("app")
    /// A category of the income or expense list (its mark).
    static let category = AuditEntityKind("category")

    var labelKey: String {
        switch self {
        case .transaction: return "Transaction"
        case .asset: return "Asset"
        case .invoice: return "Invoice"
        case .report: return "Annual Report"
        case .fiscalYear: return "Fiscal year"
        case .app: return "App"
        case .category: return "Category"
        default: return rawValue
        }
    }

    /// German wording for exports (CSV).
    var germanLabel: String {
        switch self {
        case .transaction: return "Buchung"
        case .asset: return "Anlage"
        case .invoice: return "Rechnung"
        case .report: return "Jahresrechnung"
        case .fiscalYear: return "Geschäftsjahr"
        case .app: return "App"
        case .category: return "Kategorie"
        default: return rawValue
        }
    }
}

extension AuditEvent {
    var auditAction: AuditAction? { action.map(AuditAction.init(rawValue:)) }
    var auditEntityKind: AuditEntityKind? { entityKind.map(AuditEntityKind.init(rawValue:)) }
}

enum AuditTrail {

    /// While true, saves are not logged and get no timestamps or voucher
    /// numbers from the hook. For migrations and tests; main thread only.
    static var isSuspended = false

    /// Whether a fiscal year is closed, to flag changes made in closed years.
    /// Replaceable in tests.
    static var isYearClosed: (Int) -> Bool = { FiscalYearLock.shared.isClosed($0) }

    /// The first-year depreciation rule stamped on a newly recorded asset that
    /// has none yet: the setting. Replaceable in tests.
    static var newAssetRule: () -> FirstYearDepreciationRule = { FirstYearDepreciationRule.current }

    /// Called when a context other than the logged one saves transactions or
    /// assets to the same store. Those changes get no voucher number and no
    /// change-log entry, so bookings must be saved through the view context
    /// (child contexts of it are fine). Stops a debug build; logs in release.
    /// Replaceable in tests.
    static var unloggedSaveHandler: (String) -> Void = { message in
        #if DEBUG
        assertionFailure(message)
        #else
        NSLog("%@", message)
        #endif
    }

    /// Properties never written to the change details: the receipt bytes are
    /// stored as an attachment instead, the timestamps are the log's own.
    private static let untrackedKeys: Set<String> = ["billImage", "createdAt", "modifiedAt"]

    // MARK: - Installation

    private final class Registration {
        weak var context: NSManagedObjectContext?
        let tokens: [NSObjectProtocol]
        init(context: NSManagedObjectContext, tokens: [NSObjectProtocol]) {
            self.context = context
            self.tokens = tokens
        }

        func removeObservers() {
            for token in tokens { NotificationCenter.default.removeObserver(token) }
        }
    }

    private static var registrations: [Registration] = []

    /// Starts logging saves of `context`. Installing twice has no effect.
    ///
    /// Only this context is logged. Every other top-level context on the same
    /// store that saves transactions or assets is reported through
    /// `unloggedSaveHandler`, because its changes would bypass voucher
    /// numbering and the change log.
    static func install(on context: NSManagedObjectContext) {
        registrations.removeAll { registration in
            if registration.context == nil {
                registration.removeObservers()
                return true
            }
            return false
        }
        guard !registrations.contains(where: { $0.context === context }) else { return }

        let token = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextWillSave, object: context, queue: nil
        ) { [weak context] _ in
            guard let context else { return }
            handleWillSave(in: context)
        }
        var tokens = [token]
        if let coordinator = context.persistentStoreCoordinator {
            tokens.append(NotificationCenter.default.addObserver(
                forName: .NSManagedObjectContextWillSave, object: nil, queue: nil
            ) { [weak context, weak coordinator] notification in
                // Runs on the saving context's own queue, inside its save.
                guard let other = notification.object as? NSManagedObjectContext,
                      let context, other !== context,
                      other.parent == nil, // a child's changes reach the store through its parent
                      let coordinator, other.persistentStoreCoordinator === coordinator
                else { return }
                checkUnloggedSave(in: other)
            })
        }
        registrations.append(Registration(context: context, tokens: tokens))
    }

    static func uninstall(from context: NSManagedObjectContext) {
        registrations.removeAll { registration in
            guard registration.context === context || registration.context == nil else { return false }
            registration.removeObservers()
            return true
        }
    }

    /// Reports a save of transactions or assets through a context that is not
    /// logged. Saves of change-log events only (`record`) are fine.
    private static func checkUnloggedSave(in context: NSManagedObjectContext) {
        guard !isSuspended else { return }
        let changed = context.insertedObjects.union(context.updatedObjects).union(context.deletedObjects)
        let bookkeeping = changed.filter { $0 is TransactionItem || $0 is AssetItem }
        guard !bookkeeping.isEmpty else { return }
        unloggedSaveHandler(
            "AuditTrail: \(bookkeeping.count) transaction or asset change(s) saved through a context "
                + "that is not logged (\(context.name ?? "unnamed")). Save bookings through the view "
                + "context, or they get no voucher number and no change-log entry."
        )
    }

    static func isInstalled(on context: NSManagedObjectContext) -> Bool {
        registrations.contains { $0.context === context }
    }

    // MARK: - The save hook

    /// Stamps, numbers and logs the pending changes of `context`. Runs inside
    /// the save, so the events are written atomically with the change.
    static func handleWillSave(in context: NSManagedObjectContext) {
        guard !isSuspended else { return }
        let now = Date()

        let inserted = context.insertedObjects
        let updated = context.updatedObjects
        let deleted = context.deletedObjects

        let newTransactions = inserted.compactMap { $0 as? TransactionItem }
            .sorted { ($0.date ?? .distantPast, $0.id?.uuidString ?? "") < ($1.date ?? .distantPast, $1.id?.uuidString ?? "") }
        for item in newTransactions {
            if item.createdAt == nil { item.createdAt = now }
            item.modifiedAt = now
            VoucherNumbering.assign(to: item, in: context)
            var details: [String: Any] = ["snapshot": snapshot(of: item, committed: false)]
            if let year = item.date.map(FiscalCalendar.year(of:)), isYearClosed(year) {
                details["closedYear"] = year
            }
            insertEvent(
                action: .create, entityKind: .transaction, entityID: entityID(of: item),
                reference: item.voucherLabel, summary: summary(of: item),
                details: json(details), timestamp: now, in: context
            )
        }

        for asset in inserted.compactMap({ $0 as? AssetItem }) {
            if asset.createdAt == nil { asset.createdAt = now }
            // The asset keeps the first-year rule that is set when it is
            // recorded; a later change of the setting must not rewrite it.
            if asset.firstYearRule == nil { asset.firstYearRule = newAssetRule().rawValue }
            insertEvent(
                action: .create, entityKind: .asset, entityID: entityID(of: asset),
                reference: nil, summary: summary(of: asset),
                details: json(["snapshot": snapshot(of: asset, committed: false)]),
                timestamp: now, in: context
            )
        }

        for object in updated where !object.isDeleted {
            if let item = object as? TransactionItem {
                logUpdate(of: item, now: now, in: context)
            } else if let asset = object as? AssetItem {
                logUpdate(of: asset, now: now, in: context)
            }
        }

        for object in deleted {
            if let item = object as? TransactionItem {
                logDeletion(of: item, kind: .transaction, now: now, in: context)
            } else if let asset = object as? AssetItem {
                logDeletion(of: asset, kind: .asset, now: now, in: context)
            }
        }
    }

    /// Changed persistent values whose new value really differs from the
    /// committed one. Setting a property to the value it already had still
    /// marks an object as updated; such no-op saves are not logged.
    static func realChanges(of object: NSManagedObject) -> [String: (old: Any?, new: Any?)] {
        let changed = object.changedValues()
        let keys = changed.keys.filter { $0 != "createdAt" && $0 != "modifiedAt" }
        guard !keys.isEmpty else { return [:] }
        let committed = object.committedValues(forKeys: Array(keys))

        var result: [String: (old: Any?, new: Any?)] = [:]
        for key in keys {
            let new = unwrapNull(changed[key])
            let old = unwrapNull(committed[key])
            if !valuesEqual(old, new) { result[key] = (old, new) }
        }
        return result
    }

    private static func logUpdate(of item: TransactionItem, now: Date, in context: NSManagedObjectContext) {
        var changes = realChanges(of: item)
        guard !changes.isEmpty else { return }

        let previousLabel = VoucherNumbering.label(
            year: Int(committedInt(item, "voucherYear") ?? Int(item.voucherYear)),
            number: Int(committedInt(item, "voucherNumber") ?? Int(item.voucherNumber))
        )
        item.modifiedAt = now
        VoucherNumbering.assign(to: item, in: context)
        if item.voucherLabel != previousLabel {
            changes["voucherNumber"] = (previousLabel, item.voucherLabel)
            changes.removeValue(forKey: "voucherYear")
        }

        var details: [String: Any] = [:]
        var attachment: Data?
        var attachmentName: String?
        if let receipt = changes.removeValue(forKey: "billImage") {
            let previousName = committedString(item, "billFilename")
            let previousType = committedString(item, "billType")
            let change: String
            switch (receipt.old as? Data, receipt.new as? Data) {
            case (nil, _): change = "added"
            case (_, nil): change = "removed"
            default: change = "replaced"
            }
            details["receipt"] = [
                "change": change,
                "previousFilename": orNull(previousName),
                "newFilename": orNull(item.billFilename),
            ] as [String: Any]
            if let previous = receipt.old as? Data {
                attachment = previous
                attachmentName = previousName ?? receiptFallbackName(type: previousType)
            }
        }
        details["changes"] = describe(changes)
        if let year = item.date.map(FiscalCalendar.year(of:)), isYearClosed(year) {
            details["closedYear"] = year
        } else if let old = changes["date"]?.old as? Date, isYearClosed(FiscalCalendar.year(of: old)) {
            details["closedYear"] = FiscalCalendar.year(of: old)
        }

        insertEvent(
            action: .update, entityKind: .transaction, entityID: entityID(of: item),
            reference: item.voucherLabel, summary: summary(of: item),
            details: json(details), attachmentData: attachment, attachmentFilename: attachmentName,
            timestamp: now, in: context
        )
    }

    private static func logUpdate(of asset: AssetItem, now: Date, in context: NSManagedObjectContext) {
        let changes = realChanges(of: asset)
        guard !changes.isEmpty else { return }
        insertEvent(
            action: .update, entityKind: .asset, entityID: entityID(of: asset),
            reference: nil, summary: summary(of: asset),
            details: json(["changes": describe(changes)]), timestamp: now, in: context
        )
    }

    private static func logDeletion(
        of object: NSManagedObject, kind: AuditEntityKind, now: Date, in context: NSManagedObjectContext
    ) {
        let committed = object.committedValues(forKeys: nil)
        var snapshot = jsonSafe(committed, excluding: ["billImage"])
        if snapshot.isEmpty { snapshot = self.snapshot(of: object, committed: false) }

        var attachment: Data?
        var attachmentName: String?
        var reference: String?
        let summaryText: String
        if let item = object as? TransactionItem {
            attachment = (committed["billImage"] as? Data) ?? item.billImage
            if attachment != nil {
                attachmentName = (committed["billFilename"] as? String)
                    ?? receiptFallbackName(type: committed["billType"] as? String)
            }
            reference = VoucherNumbering.label(
                year: (committed["voucherYear"] as? NSNumber)?.intValue ?? Int(item.voucherYear),
                number: (committed["voucherNumber"] as? NSNumber)?.intValue ?? Int(item.voucherNumber)
            )
            summaryText = summary(
                details: committed["details"] as? String ?? item.details,
                amount: (committed["amount"] as? NSNumber)?.doubleValue ?? item.amount,
                date: committed["date"] as? Date ?? item.date
            )
        } else if let asset = object as? AssetItem {
            summaryText = summary(
                name: committed["name"] as? String ?? asset.name,
                price: (committed["purchasePrice"] as? NSNumber)?.doubleValue ?? asset.purchasePrice
            )
        } else {
            summaryText = object.entity.name ?? ""
        }

        var details: [String: Any] = ["snapshot": snapshot]
        if let date = committed["date"] as? Date, isYearClosed(FiscalCalendar.year(of: date)) {
            details["closedYear"] = FiscalCalendar.year(of: date)
        }
        insertEvent(
            action: .delete, entityKind: kind, entityID: entityID(of: object),
            reference: reference, summary: summaryText, details: json(details),
            attachmentData: attachment, attachmentFilename: attachmentName,
            timestamp: now, in: context
        )
    }

    // MARK: - Recording other events

    /// Logs an event that is not a Core Data change: an archived invoice or
    /// report, a payment, a closed year.
    ///
    /// By default the event is written at once through a private context of
    /// its own on the same store, and returned as an object of `context`.
    /// `context` itself is not saved, so edits pending in it (say, an editor
    /// bound to a managed object) are never committed along with the event,
    /// and a pending invalid edit cannot make the event fail. With `save:
    /// false` the event is inserted into `context` and goes out with the
    /// caller's own next save.
    ///
    /// Returns nil when the store is not available or the save failed.
    @discardableResult
    static func record(
        action: AuditAction,
        entityKind: AuditEntityKind,
        entityID: String? = nil,
        reference: String? = nil,
        summary: String,
        details: String? = nil,
        attachmentData: Data? = nil,
        attachmentFilename: String? = nil,
        in context: NSManagedObjectContext,
        save: Bool = true
    ) -> AuditEvent? {
        var coordinator: NSPersistentStoreCoordinator?
        context.performAndWait {
            if context.persistentStoreCoordinator?.persistentStores.isEmpty == false {
                coordinator = context.persistentStoreCoordinator
            }
        }
        guard let coordinator else { return nil }

        func makeEvent(in target: NSManagedObjectContext) -> AuditEvent {
            insertEvent(
                action: action, entityKind: entityKind, entityID: entityID, reference: reference,
                summary: summary, details: details, attachmentData: attachmentData,
                attachmentFilename: attachmentFilename, timestamp: Date(), in: target
            )
        }

        guard save else {
            var event: AuditEvent?
            context.performAndWait { event = makeEvent(in: context) }
            return event
        }

        let writer = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        writer.persistentStoreCoordinator = coordinator
        writer.name = "AuditTrail.record"
        var savedID: NSManagedObjectID?
        writer.performAndWait {
            let event = makeEvent(in: writer)
            do {
                try writer.save()
                savedID = event.objectID
            } catch {
                NSLog("AuditTrail: could not save %@ event: %@", action.rawValue, error.localizedDescription)
            }
        }
        guard let savedID else { return nil }

        var result: AuditEvent?
        context.performAndWait { result = context.object(with: savedID) as? AuditEvent }
        return result
    }

    /// An event that is not a Core Data change, for `record(_:in:)`.
    struct PendingEvent {
        var action: AuditAction
        var entityKind: AuditEntityKind
        var entityID: String?
        var reference: String?
        var summary: String
        var details: String?
        var attachmentData: Data?
        var attachmentFilename: String?
    }

    /// Writes `events` in one save through a private context of their own on
    /// the store of `context`: all of them are saved, or none. Returns whether
    /// they were saved; false when the store is not available or the save
    /// failed, so the caller can undo the change they describe.
    @discardableResult
    static func record(_ events: [PendingEvent], in context: NSManagedObjectContext) -> Bool {
        guard !events.isEmpty else { return true }
        var coordinator: NSPersistentStoreCoordinator?
        context.performAndWait {
            if context.persistentStoreCoordinator?.persistentStores.isEmpty == false {
                coordinator = context.persistentStoreCoordinator
            }
        }
        guard let coordinator else { return false }

        let writer = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        writer.persistentStoreCoordinator = coordinator
        writer.name = "AuditTrail.record"
        var saved = false
        writer.performAndWait {
            for event in events {
                // A timestamp each, so the log lists them in this order.
                insertEvent(
                    action: event.action, entityKind: event.entityKind, entityID: event.entityID,
                    reference: event.reference, summary: event.summary, details: event.details,
                    attachmentData: event.attachmentData, attachmentFilename: event.attachmentFilename,
                    timestamp: Date(), in: writer
                )
            }
            do {
                try writer.save()
                saved = true
            } catch {
                NSLog("AuditTrail: could not save %ld events: %@", events.count, error.localizedDescription)
                writer.rollback()
            }
        }
        return saved
    }

    // MARK: - Reading

    /// Events for one record, newest first.
    static func events(for entityID: String, in context: NSManagedObjectContext) -> [AuditEvent] {
        let request = NSFetchRequest<AuditEvent>(entityName: "AuditEvent")
        request.predicate = NSPredicate(format: "entityID == %@", entityID)
        request.sortDescriptors = [NSSortDescriptor(key: "timestamp", ascending: false)]
        return (try? context.fetch(request)) ?? []
    }

    /// Every event, newest first.
    static func allEvents(in context: NSManagedObjectContext, limit: Int? = nil) -> [AuditEvent] {
        let request = NSFetchRequest<AuditEvent>(entityName: "AuditEvent")
        request.sortDescriptors = [NSSortDescriptor(key: "timestamp", ascending: false)]
        if let limit { request.fetchLimit = limit }
        return (try? context.fetch(request)) ?? []
    }

    /// The identifier events use for a transaction or asset: its UUID, or the
    /// Core Data URI for a legacy row without one.
    static func entityID(of object: NSManagedObject) -> String {
        if let uuid = object.value(forKey: "id") as? UUID { return uuid.uuidString }
        return object.objectID.uriRepresentation().absoluteString
    }

    // MARK: - Helpers

    @discardableResult
    private static func insertEvent(
        action: AuditAction,
        entityKind: AuditEntityKind,
        entityID: String?,
        reference: String?,
        summary: String,
        details: String?,
        attachmentData: Data? = nil,
        attachmentFilename: String? = nil,
        timestamp: Date,
        in context: NSManagedObjectContext
    ) -> AuditEvent {
        let event = NSEntityDescription.insertNewObject(forEntityName: "AuditEvent", into: context) as! AuditEvent
        event.id = UUID()
        event.timestamp = timestamp
        event.action = action.rawValue
        event.entityKind = entityKind.rawValue
        event.entityID = entityID
        event.reference = reference
        event.summary = summary
        event.details = details
        event.attachmentData = attachmentData
        event.attachmentFilename = attachmentFilename
        return event
    }

    static func summary(of item: TransactionItem) -> String {
        summary(details: item.details, amount: item.amount, date: item.date)
    }

    static func summary(of asset: AssetItem) -> String {
        summary(name: asset.name, price: asset.purchasePrice)
    }

    private static func summary(details: String?, amount: Double, date: Date?) -> String {
        var parts = [details?.isEmpty == false ? details! : "—", SwissFormat.chf(amount)]
        if let date { parts.append(SwissFormat.date(date)) }
        return parts.joined(separator: " · ")
    }

    private static func summary(name: String?, price: Double) -> String {
        [name?.isEmpty == false ? name! : "—", SwissFormat.chf(price)].joined(separator: " · ")
    }

    /// All persistent attribute values except the receipt bytes, JSON-ready.
    private static func snapshot(of object: NSManagedObject, committed: Bool) -> [String: Any] {
        let keys = object.entity.attributesByName.keys.filter { $0 != "billImage" }
        let values = committed
            ? object.committedValues(forKeys: Array(keys))
            : object.dictionaryWithValues(forKeys: Array(keys))
        return jsonSafe(values, excluding: [])
    }

    private static func describe(_ changes: [String: (old: Any?, new: Any?)]) -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, change) in changes where !untrackedKeys.contains(key) {
            result[key] = ["old": jsonValue(change.old), "new": jsonValue(change.new)]
        }
        return result
    }

    private static func jsonSafe(_ values: [String: Any], excluding: Set<String>) -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, value) in values where !excluding.contains(key) {
            if value is Data { continue }
            result[key] = jsonValue(value)
        }
        return result
    }

    private static func jsonValue(_ value: Any?) -> Any {
        switch unwrapNull(value) {
        case nil: return NSNull()
        case let date as Date: return timestampText(date)
        case let uuid as UUID: return uuid.uuidString
        case let data as Data: return "<\(data.count) bytes>"
        case let number as NSNumber: return number
        case let string as String: return string
        case let other?: return String(describing: other)
        }
    }

    private static func unwrapNull(_ value: Any?) -> Any? {
        if value is NSNull { return nil }
        return value
    }

    private static func valuesEqual(_ lhs: Any?, _ rhs: Any?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case (nil, _), (_, nil): return false
        case let (left as NSObject, right as NSObject): return left.isEqual(right)
        default: return false
        }
    }

    private static func committedString(_ object: NSManagedObject, _ key: String) -> String? {
        object.committedValues(forKeys: [key])[key] as? String
    }

    private static func committedInt(_ object: NSManagedObject, _ key: String) -> Int? {
        (object.committedValues(forKeys: [key])[key] as? NSNumber)?.intValue
    }

    private static func receiptFallbackName(type: String?) -> String {
        switch type?.lowercased() {
        case "pdf": return "receipt.pdf"
        case "image", "jpeg", "jpg": return "receipt.jpg"
        case "png": return "receipt.png"
        case let other?: return "receipt.\(other)"
        case nil: return "receipt"
        }
    }

    private static let timestampFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = FiscalCalendar.timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// ISO 8601 in Swiss time: "2026-11-22T13:05:00+01:00".
    static func timestampText(_ date: Date) -> String {
        timestampFormatter.string(from: date)
    }

    /// `value`, or JSON null when it is nil — for building `details` dictionaries.
    static func orNull(_ value: Any?) -> Any {
        value ?? NSNull()
    }

    /// Compact JSON with sorted keys, or nil if the object cannot be encoded.
    static func json(_ object: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
