//
//  AuditFieldLabelTests.swift
//  MangoAccountingTests
//
//  Names for the keys of change-log details, and the decoded changes of an
//  update event.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

private func zurichDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 10) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    return FiscalCalendar.calendar.date(from: components)!
}

@Suite("Change-log field labels", .serialized)
@MainActor
struct AuditFieldLabelTests {

    @Test("an update event lists its changed fields with labels")
    func fieldChanges() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let item = NSEntityDescription.insertNewObject(forEntityName: "TransactionItem", into: context) as! TransactionItem
        item.id = UUID()
        item.kind = .expense
        item.details = "Paper"
        item.amount = 12
        item.date = zurichDate(2026, 2, 2)
        try context.save()
        item.amount = 15
        item.counterparty = "Papeterie"
        try context.save()

        let update = try #require(AuditTrail.allEvents(in: context).first { $0.auditAction == .update })
        #expect(update.fieldChanges == [
            AuditFieldChange(key: "amount", oldValue: "12", newValue: "15"),
            AuditFieldChange(key: "counterparty", oldValue: nil, newValue: "Papeterie"),
        ])
        #expect(AuditField.labelKey(for: "counterparty") == "Counterparty")
        #expect(AuditField.germanLabel(for: "voucherNumber") == "Beleg-Nr.")
        #expect(AuditField.germanLabel(for: "somethingNew") == "somethingNew")
        #expect(AuditField.localizedLabel(for: "somethingNew") == "somethingNew")
    }

    @Test("every attribute of a transaction or an asset has a label")
    func everyAttributeLabelled() {
        let model = PersistenceController.shared.container.managedObjectModel
        for entity in ["TransactionItem", "AssetItem"] {
            // The receipt itself is never a field: an update logs it as "receipt".
            let keys = Set(model.entitiesByName[entity]?.attributesByName.keys.map { $0 } ?? [])
                .subtracting(["billImage"])
            #expect(keys.subtracting(AuditField.knownKeys).isEmpty, "\(entity): \(keys.subtracting(AuditField.knownKeys))")
        }
    }
}
