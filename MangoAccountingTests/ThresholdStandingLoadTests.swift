//
//  ThresholdStandingLoadTests.swift
//  MangoAccountingTests
//
//  The invoice form reads the previous year's standing against the revenue
//  thresholds off the main thread; read there, it is the same standing.
//
//  The probe times it in books of 5'000 bookings (a third with a 64 KB
//  receipt) and an archive of 300 invoices. It prints its times and runs
//  only when asked for:
//
//    TEST_RUNNER_MANGO_PROBES=1 xcodebuild test-without-building … \
//      -only-testing:MangoAccountingTests/ThresholdStandingProbeTests
//
//  and then `grep PROBE` in the output.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

enum Probes {
    /// Set by `TEST_RUNNER_MANGO_PROBES=1`.
    static var areOn: Bool { ProcessInfo.processInfo.environment["MANGO_PROBES"] == "1" }

    /// Milliseconds since `start` (`DispatchTime.now().uptimeNanoseconds`).
    static func milliseconds(since start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    static func median(_ values: some Collection<Double>) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        return sorted[sorted.count / 2]
    }

    static func text(_ milliseconds: Double) -> String {
        String(format: "%.1f ms", milliseconds)
    }
}

/// Books of several years on disk: the bookings in an SQLite store, the
/// invoices in an archive index, the year-end lists in defaults of their own.
/// Built from the index of each booking alone, so every run is the same.
final class LargeBooks {
    static let years = Array(2021...2026)
    let root: URL
    let storeURL: URL
    let documentStore: DocumentStore
    let suiteName = "MangoLargeBooks.\(UUID().uuidString)"
    let defaults: UserDefaults
    let marks: CategoryMarks
    private(set) var invoiceCount = 0
    private(set) var bookingCount = 0

    init(bookings: Int = 5_000, invoices: Int = 300, receiptBytes: Int = 65_536) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("MangoLargeBooks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        storeURL = root.appendingPathComponent("Books.sqlite")
        documentStore = DocumentStore(rootDirectory: root)
        defaults = UserDefaults(suiteName: suiteName)!
        var marks = CategoryMarks()
        marks.set(.notVATTurnover, "Unterricht", true)
        self.marks = marks

        let balanceStore = BalanceSheetStore(defaults: defaults)
        for year in Self.years {
            balanceStore.set(BalanceSheetInputs(liquidAssets: 10_000, otherReceivables: 1_500), for: year)
        }

        let incomeCategories = ["Beratung", "Unterricht", "Honorare", "Verkauf", ""]
        let expenseCategories = ["Miete", "Material", "Reisen", "Büro", CategoryDisplay.carExpensesKey]
        var documents: [SavedDocument] = []
        var linked: [(number: String, paid: Date, amount: Double, category: String)] = []
        for index in 0..<invoices {
            let year = Self.years[index % Self.years.count]
            let issued = ReportTestSupport.day(year, 1 + (index * 5) % 12, 1 + index % 27)
            let number = String(format: "RE-%d-%03d", year, index)
            let total = 500 + Double((index * 13) % 4_000)
            // A quarter stays unpaid; the rest is paid 45 days on, some in the next year.
            let paid = index % 4 == 0 ? nil : issued.addingTimeInterval(45 * 86_400)
            documents.append(ReportTestSupport.invoice(
                number, client: "Kunde \(index % 40)", total: total, issued: issued,
                due: issued.addingTimeInterval(30 * 86_400), paid: paid
            ))
            if let paid {
                linked.append((number, paid, total, incomeCategories[index % incomeCategories.count]))
            }
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted
        try encoder.encode(documents).write(
            to: try documentStore.archiveDirectoryURL().appendingPathComponent(DocumentStore.indexFileName)
        )
        invoiceCount = documents.count

        let container = try Self.container(at: storeURL)
        let context = container.viewContext
        func insert(_ index: Int, _ fill: (TransactionItem) -> Void) {
            let item = TransactionItem(context: context)
            item.id = UUID()
            item.createdAt = ReportTestSupport.day(2021, 1, 1)
            item.details = "Buchung \(index)"
            fill(item)
            if index % 3 == 0 {
                item.billImage = Data(repeating: UInt8(index % 251), count: receiptBytes)
                item.billType = "pdf"
                item.billFilename = "beleg-\(index).pdf"
            }
        }
        for (index, payment) in linked.enumerated() {
            insert(index) { item in
                item.kind = .income
                item.date = payment.paid
                item.amount = payment.amount
                item.category = payment.category
                item.linkedInvoiceNumber = payment.number
            }
        }
        for index in linked.count..<bookings {
            let year = Self.years[index % Self.years.count]
            insert(index) { item in
                switch index % 10 {
                case 0..<5:
                    item.kind = .income
                    item.category = incomeCategories[index % incomeCategories.count]
                case 9:
                    item.kind = .privateWithdrawal
                default:
                    item.kind = .expense
                    item.category = expenseCategories[index % expenseCategories.count]
                }
                item.date = ReportTestSupport.day(year, 1 + (index * 7) % 12, 1 + (index * 11) % 28)
                item.amount = Double(50 + (index * 7_919) % 5_000) + 0.35
            }
            if index % 500 == 0 {
                try context.save()
                context.reset()
            }
        }
        try context.save()
        bookingCount = bookings
        for store in container.persistentStoreCoordinator.persistentStores {
            try container.persistentStoreCoordinator.remove(store)
        }
    }

    /// A container on the books' store, as the app opens it after launch:
    /// nothing read yet.
    func openContainer() throws -> NSPersistentContainer {
        try Self.container(at: storeURL)
    }

    var balanceStore: BalanceSheetStore { BalanceSheetStore(defaults: defaults) }

    /// The store's size on disk, with its write-ahead log.
    var storeMegabytes: Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let bytes = files.filter { $0.lastPathComponent.hasPrefix("Books.sqlite") }
            .compactMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }
            .reduce(0, +)
        return bytes / 1_000_000
    }

    func remove() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: root)
    }

    private static func container(at url: URL) throws -> NSPersistentContainer {
        let model = PersistenceController.shared.container.managedObjectModel
        let container = NSPersistentContainer(name: "MangoAccounting", managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: url)
        description.type = NSSQLiteStoreType
        container.persistentStoreDescriptions = [description]
        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
        return container
    }
}

@Suite("The previous year's standing, read off the main thread", .serialized)
@MainActor
struct ThresholdStandingBackgroundTests {

    @Test("it is the standing read on the main thread, for every year")
    func sameStanding() async throws {
        let books = try LargeBooks(bookings: 400, invoices: 40, receiptBytes: 1_024)
        defer { books.remove() }
        let container = try books.openContainer()
        for year in LargeBooks.years {
            let onMain = ThresholdYearStanding.load(
                year: year, context: container.viewContext, documents: books.documentStore.listDocuments(),
                balanceStore: books.balanceStore, marks: books.marks, businessStart: nil
            )
            let inBackground = await ThresholdYearStanding.loadInBackground(
                year: year, coordinator: container.persistentStoreCoordinator, documentStore: books.documentStore,
                balanceStore: books.balanceStore, marks: books.marks, businessStart: nil
            )
            #expect(inBackground == onMain, "\(year)")
            #expect(onMain.revenue > 0)
        }
    }
}

@Suite("Probe: the previous year's standing in the invoice form", .serialized, .enabled(if: Probes.areOn))
@MainActor
struct ThresholdStandingProbeTests {

    @Test("time on the main thread, 5'000 bookings and 300 invoices")
    func timings() async throws {
        let books = try LargeBooks()
        defer { books.remove() }
        print("PROBE books: \(books.bookingCount) bookings, \(books.invoiceCount) archived invoices, "
            + "\(books.storeMegabytes) MB store")

        // The parts, each on a container of its own so none reads what another cached.
        do {
            let start = DispatchTime.now().uptimeNanoseconds
            let documents = books.documentStore.listDocuments()
            print("PROBE part: archive index, \(documents.count) documents: \(Probes.text(Probes.milliseconds(since: start)))")
        }
        do {
            let own = try books.openContainer()
            let start = DispatchTime.now().uptimeNanoseconds
            let request = LedgerQuery.fetchRequest(year: 2025, kind: .income, category: nil, sort: .dateAscending)
            let income = try own.viewContext.fetch(request)
            let byCategory = ThresholdRevenue.incomeByCategory(in: 2025, transactions: income)
            print("PROBE part: the year's income, \(income.count) bookings, \(byCategory.count) categories: "
                + Probes.text(Probes.milliseconds(since: start)))
        }
        for withReceipts in [true, false] {
            let own = try books.openContainer()
            let start = DispatchTime.now().uptimeNanoseconds
            let request = TransactionItem.fetchRequest()
            request.predicate = NSPredicate(format: "type == %@ AND linkedInvoiceNumber != nil",
                                            TransactionKind.income.rawValue)
            if !withReceipts { request.propertiesToFetch = LedgerQuery.listedProperties }
            let linked = try own.viewContext.fetch(request)
            let payments = InvoicePayments(transactions: linked)
            print("PROBE part: income linked to invoices, \(withReceipts ? "whole rows" : "without receipts"), "
                + "\(linked.count) bookings, \(payments.byInvoice.count) invoices: "
                + Probes.text(Probes.milliseconds(since: start)))
        }

        // As the form did before: on the main thread, on the view context.
        let container = try books.openContainer()
        var times: [Double] = []
        var onMain: ThresholdYearStanding?
        for _ in 0..<6 {
            let start = DispatchTime.now().uptimeNanoseconds
            onMain = ThresholdYearStanding.load(
                year: 2025, context: container.viewContext, documents: books.documentStore.listDocuments(),
                balanceStore: books.balanceStore, marks: books.marks, businessStart: nil
            )
            times.append(Probes.milliseconds(since: start))
        }
        print("PROBE load on the main thread: first \(Probes.text(times[0])), "
            + "then median \(Probes.text(Probes.median(times.dropFirst()))) of \(times.count - 1)")

        // As the form does now: what the main thread does to ask, and how long until the standing arrives.
        let other = try books.openContainer()
        var asking: [Double] = []
        var arriving: [Double] = []
        var inBackground: ThresholdYearStanding?
        for _ in 0..<6 {
            let start = DispatchTime.now().uptimeNanoseconds
            let marks = books.marks
            let businessStart = BusinessStart.load(from: books.defaults)
            let task = Task {
                await ThresholdYearStanding.loadInBackground(
                    year: 2025, coordinator: other.persistentStoreCoordinator, documentStore: books.documentStore,
                    balanceStore: books.balanceStore, marks: marks, businessStart: businessStart
                )
            }
            asking.append(Probes.milliseconds(since: start))
            inBackground = await task.value
            arriving.append(Probes.milliseconds(since: start))
        }
        print("PROBE off the main thread, the main thread's part: first \(Probes.text(asking[0])), "
            + "then median \(Probes.text(Probes.median(asking.dropFirst())))")
        print("PROBE off the main thread, until the standing arrives: first \(Probes.text(arriving[0])), "
            + "then median \(Probes.text(Probes.median(arriving.dropFirst())))")

        let result = try #require(onMain)
        print("PROBE standing 2025: revenue \(result.revenue), VAT turnover \(result.vatRevenue)")
        #expect(inBackground == result)
        #expect(result.revenue > 0)
    }
}
