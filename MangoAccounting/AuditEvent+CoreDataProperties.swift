import Foundation
import CoreData

extension AuditEvent {
    @nonobjc public class func fetchRequest() -> NSFetchRequest<AuditEvent> {
        return NSFetchRequest<AuditEvent>(entityName: "AuditEvent")
    }

    // Every attribute is optional in the model on purpose: a missing field in a
    // log entry must never make Core Data reject the save of the user's own edit
    // that the entry describes. `AuditTrail` always fills id, timestamp, action,
    // entityKind and summary.

    @NSManaged public var id: UUID?
    @NSManaged public var timestamp: Date?
    /// Raw value of `AuditAction`, e.g. "create", "update", "delete", "closeYear".
    @NSManaged public var action: String?
    /// Raw value of `AuditEntityKind`, e.g. "transaction", "asset", "invoice".
    @NSManaged public var entityKind: String?
    /// Stable identifier of the affected record (a UUID string, or a document id).
    @NSManaged public var entityID: String?
    /// Human reference: voucher number, invoice number or year.
    @NSManaged public var reference: String?
    @NSManaged public var summary: String?
    /// JSON: changed fields with old and new values, or a full snapshot on delete.
    @NSManaged public var details: String?
    /// A copy of a receipt that was replaced or deleted (stored outside the
    /// database file when large).
    @NSManaged public var attachmentData: Data?
    @NSManaged public var attachmentFilename: String?
}

extension AuditEvent: Identifiable {}
