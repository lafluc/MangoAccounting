//
//  TransactionItem+CoreDataProperties.swift
//  MangoAccounting
//
//  Created by Luc Lafrenaye on 14.08.2025.
//

import Foundation
import CoreData

extension TransactionItem {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<TransactionItem> {
        return NSFetchRequest<TransactionItem>(entityName: "TransactionItem")
    }

    @NSManaged public var amount: Double // Always stored in CHF for reporting consistency
    @NSManaged public var category: String?
    @NSManaged public var date: Date?
    @NSManaged public var details: String?
    @NSManaged public var id: UUID?
    /// Raw value of `TransactionKind` ("Income", "Expense", "PrivateWithdrawal",
    /// "PrivateContribution"). Use `kind` for typed access.
    @NSManaged public var type: String?
    @NSManaged public var carKilometers: Double
    /// Route and purpose of a car trip (Fahrtenbuch), free text.
    @NSManaged public var tripDetails: String?
    @NSManaged public var billImage: Data?
    @NSManaged public var billType: String?
    @NSManaged public var billFilename: String?

    @NSManaged public var currencyCode: String?
    @NSManaged public var originalAmount: Double // The amount in the foreign currency

    // MARK: Added in 2.0

    /// Sequential voucher (Beleg) number within `voucherYear`; 0 = not yet
    /// assigned. Assigned by `VoucherNumbering`, never edited by hand.
    @NSManaged public var voucherNumber: Int32
    /// Fiscal year the voucher number belongs to; 0 = not yet assigned.
    @NSManaged public var voucherYear: Int16
    /// Client or supplier (Gegenpartei).
    @NSManaged public var counterparty: String?
    /// Set by `AuditTrail` on insert; nil for entries recorded before 2.0.
    @NSManaged public var createdAt: Date?
    /// Set by `AuditTrail` on every real change.
    @NSManaged public var modifiedAt: Date?
    /// Invoice number this booking settles, if it records a customer payment.
    @NSManaged public var linkedInvoiceNumber: String?
}

extension TransactionItem : Identifiable {

}
