//
//  LedgerFetchTests.swift
//  MangoAccountingTests
//
//  The transactions list fetches its entries without their receipt data. It
//  must still show the same entries in the same order and find the same ones
//  in a search, and an entry edited or deleted from the list must keep its
//  receipt.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

private func zurich(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = 9
    return FiscalCalendar.calendar.date(from: components)!
}

@discardableResult
private func entry(
    _ details: String, _ kind: TransactionKind, amount: Double, on date: Date,
    counterparty: String? = nil, currency: String = "CHF",
    receipt: Data? = nil, receiptType: ReceiptFile.Kind? = nil,
    in context: NSManagedObjectContext
) -> TransactionItem {
    let item = NSEntityDescription.insertNewObject(forEntityName: "TransactionItem", into: context) as! TransactionItem
    item.id = UUID()
    item.kind = kind
    item.details = details
    item.amount = amount
    item.originalAmount = amount
    item.currencyCode = currency
    item.counterparty = counterparty
    item.category = kind == .expense ? "Office" : nil
    item.date = date
    item.billImage = receipt
    item.billType = receiptType?.rawValue
    item.billFilename = receiptType.map { $0 == .pdf ? "\(details).pdf" : "\(details).jpg" }
    return item
}

@Suite("Ledger fetch without receipt data", .serialized)
@MainActor
struct LedgerFetchTests {

    private let searches = ["paper", "2025-00", "88", "01.03.2025", "EUR", "Papeterie office", "nothing like this"]

    @Test("the list fetches every attribute except the receipt")
    func listedProperties() {
        let model = PersistenceController.shared.container.managedObjectModel
        let attributes = Set(model.entitiesByName["TransactionItem"]?.attributesByName.keys.map { $0 } ?? [])
        #expect(Set(LedgerQuery.listedProperties) == attributes.subtracting(["billImage"]))
        let request = LedgerQuery.fetchRequest(year: nil, kind: .all, category: nil, sort: .amountAscending)
        #expect((request.propertiesToFetch as? [String]) == LedgerQuery.listedProperties)
        #expect(request.sortDescriptors == LedgerSortOption.amountAscending.sortDescriptors)
    }

    @Test("every filter, order and search gives the same entries as a full fetch; no receipt is read")
    func sameResults() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let scan = Data(repeating: 0xFF, count: 200_000)
        entry("Paper", .expense, amount: 88, on: zurich(2024, 12, 30), counterparty: "Papeterie", receipt: scan, receiptType: .pdf, in: context)
        entry("Paper", .expense, amount: 88, on: zurich(2025, 3, 1), counterparty: "Papeterie", receipt: scan, receiptType: .image, in: context)
        entry("Printer paper", .expense, amount: 88, on: zurich(2025, 3, 1), receipt: scan, in: context)
        entry("Hosting", .expense, amount: 12.5, on: zurich(2025, 6, 2), currency: "EUR", in: context)
        entry("Workshop", .income, amount: 1_200, on: zurich(2025, 3, 1), counterparty: "Acme AG", in: context)
        entry("Withdrawal", .privateWithdrawal, amount: 500, on: zurich(2026, 1, 15), in: context)
        entry("Paper", .expense, amount: 45, on: zurich(2026, 2, 3), receipt: scan, receiptType: .pdf, in: context)
        try context.save()
        context.reset()

        // The list's way first, before any full fetch has put whole rows in memory.
        typealias Query = (year: Int?, kind: LedgerKindFilter, sort: LedgerSortOption)
        var queries: [Query] = []
        for year in [nil, 2025] as [Int?] {
            for kind in LedgerKindFilter.allCases {
                for sort in LedgerSortOption.allCases { queries.append((year, kind, sort)) }
            }
        }
        var listed: [[NSManagedObjectID]] = []
        var found: [[[NSManagedObjectID]]] = []
        var fetchedObjects: [TransactionItem] = []
        for query in queries {
            let items = try context.fetch(
                LedgerQuery.fetchRequest(year: query.year, kind: query.kind, category: nil, sort: query.sort)
            )
            listed.append(items.map(\.objectID))
            found.append(searches.map { search in items.filter { LedgerQuery.matches($0, search: search) }.map(\.objectID) })
            fetchedObjects += items
        }
        // Reading the fetched values left every entry a fault: its full row,
        // with the receipt, was never loaded.
        let stillFaults = fetchedObjects.allSatisfy { $0.isFault }
        #expect(!fetchedObjects.isEmpty)
        #expect(stillFaults)

        // A full fetch, in a context of its own, gives the same.
        let full = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        full.persistentStoreCoordinator = container.persistentStoreCoordinator
        var fullObjects: [TransactionItem] = []
        for (index, query) in queries.enumerated() {
            let request = NSFetchRequest<TransactionItem>(entityName: "TransactionItem")
            request.predicate = LedgerQuery.predicate(year: query.year, kind: query.kind, category: nil)
            request.sortDescriptors = query.sort.sortDescriptors
            let items = try full.fetch(request)
            #expect(listed[index] == items.map(\.objectID), "\(query)")
            for (searchIndex, search) in searches.enumerated() {
                let expected = items.filter { LedgerQuery.matches($0, search: search) }.map(\.objectID)
                #expect(found[index][searchIndex] == expected, "\(query) \(search)")
            }
            fullObjects += items
        }
        // The contrast: there, reading a value loaded the whole row.
        let allLoaded = fullObjects.allSatisfy { !$0.isFault }
        #expect(allLoaded)
        // Every year and kind, newest first: all seven entries, and "paper"
        // in three years.
        #expect(queries[0].year == nil && queries[0].kind == .all && searches[0] == "paper")
        #expect(listed[0].count == 7)
        #expect(found[0][0].count == 4)
    }

    @Test("a receipt is still there when asked for, and stays through an edit and a deletion from the list")
    func receiptsKept() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let pdf = Data("%PDF receipt".utf8)
        let jpeg = Data("JPEG receipt from 1.x".utf8)
        entry("Paper", .expense, amount: 88, on: zurich(2025, 3, 1), receipt: pdf, receiptType: .pdf, in: context)
        entry("Toner", .expense, amount: 60, on: zurich(2025, 3, 2), receipt: jpeg, in: context)
        entry("Stamps", .expense, amount: 9, on: zurich(2025, 3, 3), in: context)
        try context.save()
        context.reset()

        func listed() throws -> [String: TransactionItem] {
            let items = try context.fetch(LedgerQuery.fetchRequest(year: 2025, kind: .all, category: nil, sort: .dateAscending))
            return Dictionary(uniqueKeysWithValues: items.map { ($0.details ?? "", $0) })
        }

        var items = try listed()
        #expect(items["Paper"]?.billImage == pdf)
        #expect(items["Toner"]?.hasReceipt == true, "a receipt saved without its type")
        #expect(items["Stamps"]?.hasReceipt == false)

        // Edited without touching the receipt.
        context.reset()
        items = try listed()
        items["Paper"]?.details = "Printer paper"
        try context.save()

        // Deleted: the change log keeps the receipt.
        context.delete(try #require(items["Toner"]))
        try context.save()

        let check = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        check.persistentStoreCoordinator = container.persistentStoreCoordinator
        let request = NSFetchRequest<TransactionItem>(entityName: "TransactionItem")
        request.predicate = NSPredicate(format: "details == %@", "Printer paper")
        #expect(try check.fetch(request).first?.billImage == pdf)

        let deletion = try #require(AuditTrail.allEvents(in: context).first { $0.auditAction == .delete })
        #expect(deletion.attachmentData == jpeg)
    }
}
