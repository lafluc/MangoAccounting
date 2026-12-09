//
//  DocumentStoreV2Tests.swift
//  MangoAccountingTests
//
//  The 2.0 archive: payment status, open receivables, integrity hashes, the
//  issued-number registry, the file-name collision fix and the change-log
//  hook — against temporary directories.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

/// The index row as MangoAccounting 1.2 decodes it.
private struct ShippedV1SavedDocument: Decodable {
    var id: String
    var fileName: String
    var date: Date
    var type: String
    var clientName: String?
}

private func zurichDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = 9
    return FiscalCalendar.calendar.date(from: components)!
}

private func withStore(_ body: (DocumentStore, URL) throws -> Void) throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("MangoArchiveV2-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try body(DocumentStore(rootDirectory: root), root.appendingPathComponent("SavedDocuments"))
}

private func draft(_ number: String, total: Double = 1_000, date: Date = Date(timeIntervalSince1970: 1_770_000_000)) -> InvoiceDraft {
    InvoiceDraft(
        number: number,
        invoiceDate: date,
        client: SwissAddress(name: "Acme AG", postalCode: "8001", town: "Zürich"),
        lineItems: [InvoiceLineItem(description: "Work", amount: total)]
    )
}

/// An invoice index row with chosen payment fields, saved through the store.
@discardableResult
private func saveInvoiceRow(
    _ store: DocumentStore, number: String, date: Date, total: Double = 500,
    tracked: Bool? = true, paid: Date? = nil, cancelled: Date? = nil
) throws -> SavedDocument {
    try store.save(
        document: SavedDocument(
            number: number, fileName: "Invoice-\(number).pdf", date: date, type: .invoice,
            clientName: "Client \(number)", total: total, currency: "CHF", invoiceDate: date,
            dueDate: InvoiceDraft.dueDate(from: date, termDays: 30), paidDate: paid,
            paidAmount: paid == nil ? nil : total, cancelledDate: cancelled, paymentStatusTracked: tracked
        ),
        data: Data(number.utf8)
    )
}

@Suite("SavedDocument 2.0 fields")
struct SavedDocumentV2Tests {

    @Test("an index written by 1.x decodes with every new field empty")
    func legacyIndex() throws {
        let json = #"[{"id":"RE-1","fileName":"Invoice-RE-1.pdf","date":"2025-10-15T00:00:00Z","type":"invoice","clientName":"Old"}]"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let document = try #require(try decoder.decode([SavedDocument].self, from: Data(json.utf8)).first)
        #expect(document.total == nil)
        #expect(document.sha256 == nil)
        #expect(document.paymentStatusTracked == nil)
        #expect(document.paymentStatus == .unknown)
        #expect(!document.isOpenReceivable(asOf: .now))
        #expect(SwissFormat.date(document.retainUntil) == "31.12.2035")
    }

    @Test("empty new fields are left out, and a full row still reads in 1.x")
    func encodingStaysReadable() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let bare = SavedDocument(number: "2025", fileName: "Erfolgsrechnung-2025.pdf", date: .now, type: .report)
        let bareObject = try #require(try JSONSerialization.jsonObject(with: encoder.encode(bare)) as? [String: Any])
        #expect(Set(bareObject.keys) == ["id", "fileName", "date", "type"])

        let full = SavedDocument(
            number: "RE-9", fileName: "Invoice-RE-9.pdf", date: .now, type: .invoice, clientName: "C",
            total: 10, currency: "CHF", invoiceDate: .now, dueDate: .now, paidDate: .now, paidAmount: 10,
            cancelledDate: nil, paymentStatusTracked: true, sha256: "ab", archivedAt: .now
        )
        let old = try decoder.decode(ShippedV1SavedDocument.self, from: encoder.encode(full))
        #expect(old.id == "RE-9")
        #expect(old.type == "invoice")
    }

    @Test("the status follows due date, payment and cancellation as of a day")
    func paymentStatus() {
        let issued = zurichDate(2026, 1, 10)
        var invoice = SavedDocument(
            number: "RE-1", fileName: "f.pdf", date: issued, type: .invoice, total: 100,
            invoiceDate: issued, dueDate: zurichDate(2026, 2, 9), paymentStatusTracked: true
        )
        #expect(invoice.paymentStatus(asOf: zurichDate(2026, 2, 1)) == .open)
        #expect(invoice.paymentStatus(asOf: zurichDate(2026, 2, 9)) == .open, "due today is not overdue yet")
        #expect(invoice.paymentStatus(asOf: zurichDate(2026, 2, 10)) == .overdue(dueDate: zurichDate(2026, 2, 9)))

        invoice.paidDate = zurichDate(2026, 2, 15)
        #expect(invoice.paymentStatus(asOf: zurichDate(2026, 2, 12)) == .overdue(dueDate: zurichDate(2026, 2, 9)))
        #expect(invoice.paymentStatus(asOf: zurichDate(2026, 2, 20)) == .paid)

        invoice.cancelledDate = zurichDate(2026, 2, 16)
        #expect(invoice.paymentStatus(asOf: zurichDate(2026, 3, 1)) == .cancelled)

        invoice.paymentStatusTracked = nil
        #expect(invoice.paymentStatus(asOf: zurichDate(2026, 3, 1)) == .unknown)

        let report = SavedDocument(number: "2025", fileName: "r.pdf", date: issued, type: .report)
        #expect(report.paymentStatus == .unknown)
    }
}

@Suite("DocumentStore 2.0", .serialized)
struct DocumentStoreV2Tests {

    @Test("saving an invoice records its total, dates, hash and payment tracking")
    func savesMetadata() throws {
        try withStore { store, archive in
            let pdf = Data("%PDF-1.4 invoice".utf8)
            let document = try store.save(invoice: draft("RE-2026-001", total: 1_234.5), pdf: pdf, replacing: nil)

            #expect(document.total == 1_234.5)
            #expect(document.currency == "CHF")
            #expect(document.invoiceDate == Date(timeIntervalSince1970: 1_770_000_000))
            #expect(document.dueDate != nil)
            #expect(document.paymentStatusTracked == true)
            #expect(document.sha256 == DocumentStore.sha256Hex(pdf))
            #expect(document.archivedAt != nil)
            #expect(try store.documents().first == document, "the index holds what was returned")

            #expect(store.verifyIntegrity(of: document) == .verified)
            try Data("tampered".utf8).write(to: archive.appendingPathComponent(document.fileName))
            #expect(store.verifyIntegrity(of: document) == .modified)
            try FileManager.default.removeItem(at: archive.appendingPathComponent(document.fileName))
            #expect(store.verifyIntegrity(of: document) == .missingFile)

            var legacy = document
            legacy.sha256 = nil
            try pdf.write(to: archive.appendingPathComponent(document.fileName))
            #expect(store.verifyIntegrity(of: legacy) == .noHash)
        }
    }

    @Test("SHA-256 of a known input")
    func knownHash() {
        #expect(DocumentStore.sha256Hex(Data("abc".utf8))
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test("different numbers that map to the same file name get separate files")
    func fileNameCollision() throws {
        try withStore { store, archive in
            let slash = try store.save(invoice: draft("RE/1"), pdf: Data("slash".utf8), replacing: nil)
            let colon = try store.save(invoice: draft("RE:1"), pdf: Data("colon".utf8), replacing: nil)
            let lower = try store.save(invoice: draft("re-1"), pdf: Data("lower".utf8), replacing: nil)

            #expect(slash.fileName == "Invoice-RE-1.pdf")
            #expect(colon.fileName == "Invoice-RE-1-2.pdf")
            #expect(lower.fileName == "Invoice-re-1-3.pdf", "the file system ignores case")
            #expect(store.loadPDF(for: slash) == Data("slash".utf8))
            #expect(store.loadPDF(for: colon) == Data("colon".utf8))
            #expect(store.loadPDF(for: lower) == Data("lower".utf8))
            #expect(store.draft(for: colon)?.number == "RE:1")
            #expect(store.idsWithDrafts().count == 3)

            // Re-saving keeps each document on its own file.
            let resaved = try store.save(invoice: draft("RE:1", total: 5), pdf: Data("colon 2".utf8), replacing: colon)
            #expect(resaved.fileName == "Invoice-RE-1-2.pdf")
            #expect(store.loadPDF(for: slash) == Data("slash".utf8))

            // Deleting one leaves the others intact.
            try store.delete(document: slash)
            #expect(store.loadPDF(for: resaved) == Data("colon 2".utf8))
            #expect(store.loadPDF(for: lower) == Data("lower".utf8))
            let names = try FileManager.default.contentsOfDirectory(atPath: archive.path)
            #expect(!names.contains("Invoice-RE-1.pdf"))

            // A report can no longer silently take an invoice's file either.
            let report = try store.save(
                document: SavedDocument(number: "2025", fileName: "Invoice-RE-1-2.pdf", date: .now, type: .report),
                data: Data("report".utf8)
            )
            #expect(report.fileName == "Invoice-RE-1-2-2.pdf")
            #expect(store.loadPDF(for: resaved) == Data("colon 2".utf8))
        }
    }

    @Test("payments, cancellations and tracking are stored in the index")
    func paymentUpdates() throws {
        try withStore { store, _ in
            let invoice = try store.save(invoice: draft("RE-1"), pdf: Data("a".utf8), replacing: nil)

            let paid = try store.setPayment(for: invoice, paidDate: zurichDate(2026, 3, 1), amount: 999.995)
            #expect(paid.paidDate == zurichDate(2026, 3, 1))
            #expect(paid.paidAmount == 1_000)
            #expect(try store.documents().first?.paidDate == zurichDate(2026, 3, 1))

            let unpaid = try store.clearPayment(for: paid)
            #expect(unpaid.paidDate == nil)
            #expect(unpaid.paidAmount == nil)

            let cancelled = try store.cancel(unpaid, on: zurichDate(2026, 3, 5))
            #expect(cancelled.cancelledDate == zurichDate(2026, 3, 5))
            #expect(cancelled.paymentStatus(asOf: zurichDate(2026, 4, 1)) == .cancelled)

            let missing = SavedDocument(number: "nope", fileName: "x.pdf", date: .now, type: .invoice)
            #expect(throws: DocumentStoreError.self) { try store.setPayment(for: missing, paidDate: .now, amount: 1) }
        }
    }

    @Test("an edit keeps the invoice's payment status, also when renumbered")
    func editKeepsStatus() throws {
        try withStore { store, _ in
            let original = try store.save(invoice: draft("RE-1"), pdf: Data("a".utf8), replacing: nil)
            let paid = try store.setPayment(for: original, paidDate: zurichDate(2026, 3, 1), amount: 1_000)

            let edited = try store.save(invoice: draft("RE-1", total: 1_100), pdf: Data("b".utf8), replacing: paid)
            #expect(edited.paidDate == zurichDate(2026, 3, 1))
            #expect(edited.total == 1_100)

            let renumbered = try store.save(invoice: draft("RE-2"), pdf: Data("c".utf8), replacing: edited)
            #expect(renumbered.paidDate == zurichDate(2026, 3, 1))
            #expect(try store.documents().count == 1)
        }
    }

    @Test("an invoice archived before 2.0 starts untracked and can be tracked")
    func legacyTracking() throws {
        try withStore { store, _ in
            let legacy = try saveInvoiceRow(store, number: "RE-OLD", date: zurichDate(2025, 5, 1), tracked: nil)
            #expect(store.untrackedInvoiceCount == 1)
            let tracked = try store.setStatusTracked(legacy)
            #expect(tracked.paymentStatusTracked == true)
            #expect(store.untrackedInvoiceCount == 0)
        }
    }

    @Test("open receivables at year end: issued by then, unpaid or paid later, not cancelled")
    func openReceivables() throws {
        try withStore { store, _ in
            let endOf2025 = FiscalCalendar.yearBounds(2026).start.addingTimeInterval(-1)
            try saveInvoiceRow(store, number: "A", date: zurichDate(2025, 12, 1))
            try saveInvoiceRow(store, number: "B", date: zurichDate(2025, 11, 1), paid: zurichDate(2026, 1, 15))
            try saveInvoiceRow(store, number: "C", date: zurichDate(2025, 10, 1), paid: zurichDate(2025, 12, 20))
            try saveInvoiceRow(store, number: "D", date: zurichDate(2025, 9, 1), cancelled: zurichDate(2025, 12, 31))
            try saveInvoiceRow(store, number: "E", date: zurichDate(2025, 8, 1), tracked: nil)
            try saveInvoiceRow(store, number: "F", date: zurichDate(2026, 1, 5))
            try saveInvoiceRow(store, number: "G", date: zurichDate(2025, 7, 1), total: 0)
            try saveInvoiceRow(store, number: "H", date: zurichDate(2025, 6, 1), cancelled: zurichDate(2026, 2, 1))

            let open = store.openReceivables(atEndOfYear: 2025).map(\.number)
            #expect(open == ["H", "B", "A"])
            #expect(store.openReceivables(asOf: endOf2025).map(\.number) == open)
            #expect(store.openReceivables(atEndOfYear: 2026).map(\.number) == ["A", "F"], "A is still unpaid")
            #expect(store.untrackedInvoiceCount == 1)
        }
    }

    @Test("every archive change reaches the change-log hook")
    func auditHook() throws {
        try withStore { store, _ in
            var records: [DocumentAuditRecord] = []
            store.auditHandler = { records.append(contentsOf: $0); return true }

            let pdf = Data("pdf".utf8)
            let invoice = try store.save(invoice: draft("RE-1"), pdf: pdf, replacing: nil)
            let paid = try store.setPayment(for: invoice, paidDate: .now, amount: 1_000)
            let unpaid = try store.clearPayment(for: paid)
            _ = try store.setStatusTracked(unpaid)
            let cancelled = try store.cancel(unpaid, on: .now)
            _ = try store.save(invoice: draft("RE-1"), pdf: pdf, replacing: cancelled)
            try store.delete(document: cancelled)

            #expect(records.map(\.action) == [
                .archiveDocument, .invoicePaid, .invoiceUnpaid, .invoiceStatusTracked,
                .invoiceCancelled, .archiveDocument, .deleteDocument,
            ])
            #expect(records.allSatisfy { $0.document.id == "invoice:RE-1" })
            #expect(records[0].summary == "RE-1 · Acme AG · CHF 1’000.00")
            #expect(records[5].details?.contains("\"replaced\":true") == true)
            #expect(records[6].attachmentData == pdf, "the deleted PDF is kept in the log")
            #expect(records[6].attachmentFilename == "Invoice-RE-1.pdf")
        }
    }

    @Test("deleted invoice numbers stay issued")
    func registryKeepsDeletedNumbers() throws {
        try withStore { store, archive in
            let invoice = try store.save(invoice: draft("RE-2026-7"), pdf: Data("a".utf8), replacing: nil)
            try store.delete(document: invoice)

            #expect(store.isNumberIssued("RE-2026-7"))
            #expect(store.isNumberIssued(" re-2026-7 "), "compared trimmed and case-insensitively")
            #expect(!store.isNumberIssued("RE-2026-8"))
            #expect(!store.isNumberIssued(""))
            #expect(store.issuedNumbers() == ["RE-2026-7"])
            #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent("issued-invoice-numbers.json").path))
        }
    }

    @Test("an older archive's invoice numbers seed the registry")
    func registrySeededFromIndex() throws {
        try withStore { store, archive in
            try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
            try Data(#"[{"id":"RE-OLD","fileName":"Invoice-RE-OLD.pdf","date":"2025-10-15T00:00:00Z","type":"invoice"}]"#.utf8)
                .write(to: archive.appendingPathComponent("metadata.json"))

            #expect(store.isNumberIssued("RE-OLD"))
            store.registerIssuedNumber("RE-NEW")
            #expect(Set(store.issuedNumbers()) == ["RE-OLD", "RE-NEW"])
        }
    }

    @Test("missing totals and dates are filled in from the sidecar; tracking is not")
    func backfillFromSidecars() throws {
        try withStore { store, archive in
            try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
            try Data(#"[{"id":"RE-5","fileName":"Invoice-RE-5.pdf","date":"2026-02-02T02:40:00Z","type":"invoice","clientName":"Acme AG"},{"id":"RE-4","fileName":"Invoice-RE-4.pdf","date":"2026-01-02T02:40:00Z","type":"invoice"}]"#.utf8)
                .write(to: archive.appendingPathComponent("metadata.json"))
            let source = draft("RE-5", total: 750)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(source).write(to: archive.appendingPathComponent("Invoice-RE-5.invoice.json"))

            #expect(store.backfillMissingInvoiceMetadata() == 1, "RE-4 has no sidecar to read from")
            let filled = try #require(try store.documents().first { $0.number == "RE-5" })
            #expect(filled.total == 750)
            #expect(filled.invoiceDate == source.invoiceDate)
            #expect(filled.dueDate == source.dueDate)
            #expect(filled.paymentStatusTracked == nil)
            #expect(filled.paymentStatus == .unknown)

            #expect(store.backfillMissingInvoiceMetadata() == 0, "nothing left to do")
        }
    }
}

@Suite("Archive change log", .serialized)
@MainActor
struct ArchiveAuditTests {

    @Test("archive changes reach the log through the document hook")
    func documentHook() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let handler = AuditTrail.documentAuditHandler(context: context)
        let document = SavedDocument(number: "RE-7", fileName: "Invoice-RE-7.pdf", date: .now, type: .invoice)
        #expect(handler([DocumentAuditRecord(action: .invoicePaid, document: document, summary: "RE-7", details: nil)]))

        let event = try #require(AuditTrail.allEvents(in: context).first)
        #expect(event.auditAction == .invoicePaid)
        #expect(event.auditEntityKind == .invoice)
        #expect(event.entityID == "invoice:RE-7")
        #expect(event.reference == "RE-7")
    }
}
