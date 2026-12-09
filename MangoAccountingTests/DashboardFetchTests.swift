//
//  DashboardFetchTests.swift
//  MangoAccountingTests
//
//  The Dashboard and the Annual Report read the entries without their receipt
//  data. Every figure must be the same as from a fetch of whole rows.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

@Suite("Dashboard and report fetch without receipt data", .serialized)
@MainActor
struct DashboardFetchTests {

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        ReportTestSupport.day(year, month, day)
    }

    @discardableResult
    private func entry(
        _ details: String, _ kind: TransactionKind, _ amount: Double, on date: Date,
        category: String? = nil, receipt: Data? = nil, in context: NSManagedObjectContext
    ) -> TransactionItem {
        let item = NSEntityDescription.insertNewObject(forEntityName: "TransactionItem", into: context) as! TransactionItem
        item.id = UUID()
        item.kind = kind
        item.details = details
        item.amount = amount
        item.originalAmount = amount
        item.currencyCode = "CHF"
        item.category = category
        item.date = date
        item.billImage = receipt
        item.billType = receipt == nil ? nil : "pdf"
        item.billFilename = receipt == nil ? nil : "\(details).pdf"
        return item
    }

    @Test("the request reads every entry oldest first, without the receipt")
    func request() {
        let request = LedgerQuery.everyEntryRequest()
        #expect((request.propertiesToFetch as? [String]) == LedgerQuery.listedProperties)
        #expect(request.sortDescriptors == LedgerSortOption.dateAscending.sortDescriptors)
    }

    @Test("every dashboard and report figure equals the one from whole rows, and no receipt is read")
    func sameFigures() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let scan = Data(repeating: 0xAB, count: 150_000)
        entry("Consulting", .income, 61_000.50, on: day(2025, 3, 1), in: context)
        entry("Workshop", .income, 52_000, on: day(2026, 2, 10), in: context)
        entry("Paper", .expense, 88.15, on: day(2026, 2, 11), category: "Office", receipt: scan, in: context)
        entry("Fuel", .expense, 70.05, on: day(2026, 3, 3), category: "Car Expenses", receipt: scan, in: context)
        entry("Hosting", .expense, 12.5, on: day(2026, 3, 3), category: "Office", in: context)
        entry("Cash", .privateWithdrawal, 500, on: day(2026, 4, 1), in: context)
        entry("Deposit", .privateContribution, 900, on: day(2026, 4, 2), in: context)
        entry("Rent", .expense, 1_200, on: day(2025, 12, 31), category: "Rent", receipt: scan, in: context)
        try context.save()
        context.reset()

        // The receipt-free fetch first, before any whole row is in memory.
        let lean = try context.fetch(LedgerQuery.everyEntryRequest())
        let leanDashboard = figures(of: lean)
        let leanStillFaults = lean.allSatisfy { $0.isFault }
        #expect(lean.count == 8)
        #expect(leanStillFaults, "reading the figures loaded a whole row, receipt included")

        let full = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        full.persistentStoreCoordinator = container.persistentStoreCoordinator
        let request = NSFetchRequest<TransactionItem>(entityName: "TransactionItem")
        request.sortDescriptors = LedgerSortOption.dateAscending.sortDescriptors
        let whole = try full.fetch(request)
        let wholeDashboard = figures(of: whole)
        // The contrast: reading the figures from these loaded the whole rows.
        let wholeLoaded = whole.allSatisfy { !$0.isFault }
        #expect(wholeLoaded)
        #expect(lean.map(\.objectID) == whole.map(\.objectID))
        #expect(leanDashboard == wholeDashboard)

        // The annual report's figures and checks, and the journal export.
        let balance = IsolatedBalanceStore()
        func report(_ items: [TransactionItem]) -> AnnualReport {
            AnnualReportBuilder(
                year: 2026, transactions: items, assets: [], invoices: [], balanceStore: balance.store,
                identity: ReportIdentity(ownerName: "Test")
            ).build()
        }
        let leanReport = report(lean), wholeReport = report(whole)
        #expect(leanReport.current == wholeReport.current)
        #expect(leanReport.previous == wholeReport.previous)
        #expect(leanReport.journal.count == wholeReport.journal.count)
        #expect(leanReport.checks.map(\.kind) == wholeReport.checks.map(\.kind))
        #expect(JournalExport.csvData(for: 2026, transactions: lean) == JournalExport.csvData(for: 2026, transactions: whole))
        #expect(wholeReport.checks.map(\.kind).contains { if case .expensesWithoutReceipt(1) = $0 { true } else { false } })
    }

    @Test("the no-receipt check counts receipts by object ID, the same as reading them, 1.x rows included")
    func receiptCountByObjectID() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let scan = Data(repeating: 0xCD, count: 120_000)
        entry("Paper", .expense, 88.15, on: day(2026, 2, 11), category: "Office", receipt: scan, in: context)
        // Saved by 1.x: the image only, no receipt type and no file name.
        let legacy = entry("Toner", .expense, 64, on: day(2026, 2, 12), category: "Office", in: context)
        legacy.billImage = scan
        entry("Hosting", .expense, 12.5, on: day(2026, 3, 3), category: "Office", in: context)
        entry("Stamps", .expense, 9, on: day(2026, 3, 4), category: "Office", in: context)
        entry("Workshop", .income, 2_000, on: day(2026, 3, 5), in: context)
        try context.save()
        context.reset()

        let lean = try context.fetch(LedgerQuery.everyEntryRequest())
        let balance = IsolatedBalanceStore()
        let report = AnnualReportBuilder(
            year: 2026, transactions: lean, assets: [], invoices: [], balanceStore: balance.store,
            identity: ReportIdentity(ownerName: "Test")
        ).build()
        #expect(lean.allSatisfy { $0.isFault }, "the check loaded a whole row, receipt included")

        // The count from reading every receipt itself.
        let full = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        full.persistentStoreCoordinator = container.persistentStoreCoordinator
        let whole = try full.fetch(NSFetchRequest<TransactionItem>(entityName: "TransactionItem"))
        let readCount = whole.filter { $0.kind == .expense && !$0.hasReceipt }.count
        #expect(readCount == 2)
        let checked = report.checks.compactMap { check -> Int? in
            if case .expensesWithoutReceipt(let count) = check.kind { return count }
            return nil
        }
        #expect(checked == [readCount], "Hosting and Stamps lack a receipt; Toner from 1.x has one")
    }

    /// Everything the Dashboard computes from the entries.
    private struct Figures: Equatable {
        var totals: DashboardMetrics.Totals
        var monthly: [DashboardMetrics.MonthBucket]
        var trend: [DashboardMetrics.ResultPoint]
        var categories: [DashboardMetrics.CategorySlice]
        var incomeBookings: [Int: Double]
    }

    private func figures(of items: [TransactionItem]) -> Figures {
        let entries = items.map(DashboardEntry.init)
        return Figures(
            totals: DashboardMetrics.totals(entries),
            monthly: DashboardMetrics.monthly(entries, year: 2026),
            trend: DashboardMetrics.cumulativeResult(entries),
            categories: DashboardMetrics.expenseCategories(entries),
            incomeBookings: Dictionary(uniqueKeysWithValues: [2025, 2026].map {
                ($0, ThresholdRevenue.incomeBookings(in: $0, transactions: items))
            })
        )
    }
}
