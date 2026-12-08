//
//  ArchiveChangeTests.swift
//  MangoAccountingTests
//
//  What the archive tells the rest of the app about a change: the change
//  notification after every write. Years are counted from the current one, so
//  the expectations hold in any year the tests run.
//

import Combine
import Foundation
import Testing
@testable import MangoAccounting

private let currentYear = FiscalCalendar.year(of: .now)

private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = 9
    return FiscalCalendar.calendar.date(from: components)!
}

private func withStore(_ body: (DocumentStore) throws -> Void) throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("MangoArchiveChange-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try body(DocumentStore(rootDirectory: root))
}

/// An invoice row as 1.x archived it: PDF only, no amount, no status.
@discardableResult
private func saveLegacyInvoice(
    _ store: DocumentStore, number: String, issued: Date, total: Double? = nil, tracked: Bool? = nil
) throws -> SavedDocument {
    try store.save(
        document: SavedDocument(
            number: number, fileName: "Invoice-\(number).pdf", date: issued, type: .invoice,
            clientName: "Atelier Roth", total: total, paymentStatusTracked: tracked
        ),
        data: Data("%PDF \(number)".utf8)
    )
}

/// An invoice saved by 2.0, with its invoice data beside the PDF.
@discardableResult
private func saveFormInvoice(_ store: DocumentStore, number: String, issued: Date, total: Double = 1_000) throws -> SavedDocument {
    try store.save(
        invoice: InvoiceDraft(
            number: number, invoiceDate: issued,
            client: SwissAddress(name: "Acme AG", postalCode: "8001", town: "Zürich"),
            lineItems: [InvoiceLineItem(description: "Work", amount: total)]
        ),
        pdf: Data("%PDF \(number)".utf8),
        replacing: nil
    )
}

/// The details object of the last change-log record.
private func lastDetails(_ records: [DocumentAuditRecord]) throws -> [String: Any] {
    let text = try #require(records.last?.details)
    return try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
}

// MARK: - Change notification

@Suite("Archive change notification", .serialized)
@MainActor
struct ArchiveChangeNotificationTests {

    /// How many change notifications `store` posts while `body` runs.
    private func notifications(from store: DocumentStore, during body: () throws -> Void) rethrows -> Int {
        var count = 0
        let subscription = NotificationCenter.default.publisher(for: .archiveDidChange, object: store)
            .sink { _ in count += 1 }
        defer { subscription.cancel() }
        try body()
        return count
    }

    @Test("every change the archive writes is announced once")
    func everyMutation() throws {
        try withStore { store in
            let issued = day(currentYear, 1, 10)
            var invoice = try saveFormInvoice(store, number: "RE-1", issued: issued)
            #expect(try notifications(from: store) { invoice = try saveFormInvoice(store, number: "RE-2", issued: issued) } == 1)
            #expect(try notifications(from: store) { try saveLegacyInvoice(store, number: "RE-0003", issued: issued) } == 1)
            let legacy = try #require(store.listDocuments().first { $0.number == "RE-0003" })

            #expect(try notifications(from: store) { invoice = try store.setPayment(for: invoice, paidDate: issued, amount: 1_000) } == 1)
            #expect(try notifications(from: store) { invoice = try store.clearPayment(for: invoice) } == 1)
            #expect(try notifications(from: store) { try store.setStatusTracked(legacy) } == 1)
            #expect(try notifications(from: store) { invoice = try store.cancel(invoice, on: issued) } == 1)
            #expect(try notifications(from: store) { try store.delete(document: invoice) } == 1)
        }
    }

    @Test("a refused or failed change announces nothing")
    func nothingWhenNothingChanged() throws {
        try withStore { store in
            let gone = SavedDocument(number: "RE-404", fileName: "x.pdf", date: .now, type: .invoice)
            #expect(notifications(from: store) { _ = try? store.setPayment(for: gone, paidDate: .now, amount: 1) } == 0)
            #expect(notifications(from: store) { store.backfillMissingInvoiceMetadata() } == 0)
        }
    }

    @Test("a change made off the main thread is announced on the main thread")
    func announcedOnMain() async throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoArchiveChange-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentStore(rootDirectory: root)
        let legacy = try saveLegacyInvoice(store, number: "RE-0003", issued: day(currentYear, 1, 10), total: 500)

        let onMain = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            var subscription: AnyCancellable?
            subscription = NotificationCenter.default.publisher(for: .archiveDidChange, object: store)
                .sink { _ in
                    subscription?.cancel()
                    continuation.resume(returning: Thread.isMainThread)
                }
            Task.detached { _ = try? store.setStatusTracked(legacy) }
        }
        #expect(onMain)
    }
}
