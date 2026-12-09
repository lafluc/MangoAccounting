//
//  ArchiveChangeTests.swift
//  MangoAccountingTests
//
//  What the archive tells the rest of the app about a change: the change
//  notification after every write, the fiscal years in the change log's
//  details, and the amount of an invoice archived by 1.x without its invoice
//  data. Years are counted from the current one, so the expectations hold in
//  any year the tests run.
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
            #expect(try notifications(from: store) { try store.setInvoiceAmount(for: legacy, total: 640) } == 1)
            #expect(try notifications(from: store) { try store.setStatusTracked(legacy) } == 1)
            #expect(try notifications(from: store) { invoice = try store.cancel(invoice, on: issued) } == 1)
            #expect(try notifications(from: store) { try store.delete(document: invoice) } == 1)
        }
    }

    @Test("a refused or failed change announces nothing")
    func nothingWhenNothingChanged() throws {
        try withStore { store in
            let legacy = try saveLegacyInvoice(store, number: "RE-0003", issued: day(currentYear, 1, 10))
            let gone = SavedDocument(number: "RE-404", fileName: "x.pdf", date: .now, type: .invoice)
            #expect(notifications(from: store) { _ = try? store.setInvoiceAmount(for: legacy, total: 0) } == 0)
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

// MARK: - Fiscal years in the change log

@Suite("Archive change log: fiscal years")
struct ArchiveAuditYearsTests {

    @Test("payments, status changes and cancellations name the invoice's year and the years they change")
    func yearsInDetails() throws {
        try withStore { store in
            var records: [DocumentAuditRecord] = []
            store.auditHandler = { records.append(contentsOf: $0); return true }
            let lastYear = currentYear - 1

            // Issued last November, open at its end; paid this January.
            var invoice = try saveFormInvoice(store, number: "RE-1", issued: day(lastYear, 11, 10))
            invoice = try store.setPayment(for: invoice, paidDate: day(currentYear, 1, 15), amount: 1_000)
            var details = try lastDetails(records)
            #expect(details["fiscalYear"] as? Int == lastYear)
            #expect(details["affectedYears"] as? [Int] == [currentYear])

            invoice = try store.clearPayment(for: invoice)
            details = try lastDetails(records)
            #expect(details["affectedYears"] as? [Int] == [currentYear])

            // Cancelled within its own year: no year-end sees it open any more.
            invoice = try store.cancel(invoice, on: day(lastYear, 12, 1))
            details = try lastDetails(records)
            #expect(details["fiscalYear"] as? Int == lastYear)
            #expect(details["affectedYears"] as? [Int] == [lastYear, currentYear])

            // A 1.x invoice with an amount, set to open: open at every year-end since.
            let legacy = try saveLegacyInvoice(store, number: "RE-0003", issued: day(currentYear - 2, 5, 5), total: 800)
            try store.setStatusTracked(legacy)
            details = try lastDetails(records)
            #expect(details["fiscalYear"] as? Int == currentYear - 2)
            #expect(details["affectedYears"] as? [Int] == [currentYear - 2, lastYear, currentYear])
            #expect(details["tracked"] as? Bool == true)

            // Without an amount the status changes no figure.
            let noAmount = try saveLegacyInvoice(store, number: "RE-0004", issued: day(lastYear, 5, 5))
            try store.setStatusTracked(noAmount)
            #expect(try lastDetails(records)["affectedYears"] as? [Int] == [])
        }
    }

    @Test("the receivable years see changes of the amount as well as of the status")
    func amountAwareYears() {
        let lastYear = currentYear - 1
        let open = SavedDocument(
            number: "RE-1", fileName: "a.pdf", date: day(lastYear, 3, 1), type: .invoice,
            total: 500, invoiceDate: day(lastYear, 3, 1), paymentStatusTracked: true
        )
        var larger = open
        larger.total = 650
        #expect(SavedDocument.receivableYearsChanged(from: open, to: larger) == [lastYear, currentYear])
        #expect(SavedDocument.receivableYearsChanged(from: open, to: open).isEmpty)
        #expect(SavedDocument.receivableYearsChanged(from: open, to: nil) == [lastYear, currentYear])
        // The closed-year warnings use the same years.
        #expect(ReceivableImpact.closedYearsChanged(from: open, to: larger, isClosed: { $0 == lastYear }) == [lastYear])
    }
}

// MARK: - Amount of a 1.x invoice

@Suite("Amount of an invoice archived without its invoice data")
struct LegacyInvoiceAmountTests {

    @Test("the amount and due date go into the archive's list; the PDF stays as archived")
    func setsAmount() throws {
        try withStore { store in
            var records: [DocumentAuditRecord] = []
            store.auditHandler = { records.append(contentsOf: $0); return true }
            let issued = day(currentYear - 1, 6, 3)
            let legacy = try saveLegacyInvoice(store, number: "RE-0003", issued: issued)
            let pdfBefore = try #require(store.loadPDF(for: legacy))

            let due = day(currentYear - 1, 7, 3)
            let updated = try store.setInvoiceAmount(for: legacy, total: 1_234.567, dueDate: due, isYearClosed: { _ in false })
            #expect(updated.total == 1_234.57)
            #expect(updated.currency == "CHF")
            #expect(updated.dueDate == due)
            #expect(updated.paymentStatusTracked == nil, "the status is set separately")
            #expect(store.listDocuments().first { $0.id == legacy.id } == updated)
            #expect(store.loadPDF(for: updated) == pdfBefore)
            #expect(updated.sha256 == legacy.sha256)
            #expect(store.verifyIntegrity(of: updated) == .verified)

            let record = try #require(records.last)
            #expect(record.action == .invoiceAmountSet)
            #expect(record.document.number == "RE-0003")
            let details = try lastDetails(records)
            let changes = try #require(details["changes"] as? [String: [String: Any]])
            #expect(changes["total"]?["old"] is NSNull)
            #expect(changes["total"]?["new"] as? Double == 1_234.57)
            #expect(changes["dueDate"]?["new"] as? String == AuditTrail.timestampText(due))
            #expect(details["fiscalYear"] as? Int == currentYear - 1)
            // Not tracked, so no year-end figure changes yet.
            #expect(details["affectedYears"] as? [Int] == [])

            // A wrong amount is corrected the same way.
            let corrected = try store.setInvoiceAmount(for: updated, total: 1_200, isYearClosed: { _ in false })
            #expect(corrected.total == 1_200)
            #expect(corrected.dueDate == due, "no due date given: the stored one stays")
            let second = try #require(try lastDetails(records)["changes"] as? [String: [String: Any]])
            #expect(second["total"]?["old"] as? Double == 1_234.57)
            #expect(second["dueDate"] == nil)
        }
    }

    @Test("with the status Open afterwards, the invoice counts as a receivable with its amount")
    func amountThenOpen() throws {
        try withStore { store in
            let lastYear = currentYear - 1
            let legacy = try saveLegacyInvoice(store, number: "RE-0003", issued: day(lastYear, 6, 3))
            let withAmount = try store.setInvoiceAmount(for: legacy, total: 640, isYearClosed: { _ in false })
            try store.setStatusTracked(withAmount)
            #expect(store.openReceivables(atEndOfYear: lastYear).map(\.number) == ["RE-0003"])
            #expect(store.openReceivables(atEndOfYear: lastYear).first?.total == 640)
        }
    }

    @Test("refused for reports, invoices with invoice data and amounts not above 0")
    func refusals() throws {
        try withStore { store in
            var records: [DocumentAuditRecord] = []
            store.auditHandler = { records.append(contentsOf: $0); return true }
            let issued = day(currentYear, 2, 2)
            let form = try saveFormInvoice(store, number: "RE-1", issued: issued)
            let report = try store.save(
                document: SavedDocument(number: String(currentYear - 1), fileName: "Report.pdf", date: issued, type: .report),
                data: Data("%PDF report".utf8)
            )
            let legacy = try saveLegacyInvoice(store, number: "RE-0003", issued: issued)
            let before = store.listDocuments()
            let logged = records.count

            #expect(throws: DocumentStoreError.self) { try store.setInvoiceAmount(for: form, total: 900) }
            #expect(throws: DocumentStoreError.self) { try store.setInvoiceAmount(for: report, total: 900) }
            #expect(throws: DocumentStoreError.self) { try store.setInvoiceAmount(for: legacy, total: 0) }
            #expect(throws: DocumentStoreError.self) { try store.setInvoiceAmount(for: legacy, total: -5) }
            #expect(store.listDocuments() == before)
            #expect(records.count == logged)
        }
    }

    @Test("refused when it changes the receivables of a closed year; allowed while it changes none")
    func closedYears() throws {
        try withStore { store in
            let lastYear = currentYear - 1
            let closed: (Int) -> Bool = { $0 == lastYear }
            // Set to open by 1.x-era hand without an amount: open at last year's end.
            let tracked = try saveLegacyInvoice(store, number: "RE-0003", issued: day(lastYear, 6, 3), tracked: true)
            let before = store.listDocuments()
            do {
                try store.setInvoiceAmount(for: tracked, total: 500, isYearClosed: closed)
                Issue.record("a closed year's receivables were changed")
            } catch DocumentStoreError.closedYears(let years) {
                #expect(years == [lastYear])
            }
            #expect(store.listDocuments() == before)

            // Untracked, it is no receivable anywhere: the amount changes no figure.
            let untracked = try saveLegacyInvoice(store, number: "RE-0004", issued: day(lastYear, 6, 3))
            #expect(try store.setInvoiceAmount(for: untracked, total: 500, isYearClosed: closed).total == 500)
        }
    }
}
