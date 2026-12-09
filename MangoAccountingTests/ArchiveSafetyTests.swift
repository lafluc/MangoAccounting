//
//  ArchiveSafetyTests.swift
//  MangoAccountingTests
//
//  The archive never loses what it held: replaced and removed PDFs reach the
//  change log, payment status comes only from the invoice being edited, files
//  that two old rows share survive, issued numbers stay issued, long names stay
//  distinct, and reports are kept from the end of their own fiscal year.
//

import Foundation
import Testing
@testable import MangoAccounting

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
        .appendingPathComponent("MangoArchiveSafety-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = root.appendingPathComponent("SavedDocuments")
    try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
    try body(DocumentStore(rootDirectory: root), archive)
}

private func draft(_ number: String, total: Double = 1_000) -> InvoiceDraft {
    InvoiceDraft(
        number: number,
        invoiceDate: Date(timeIntervalSince1970: 1_770_000_000),
        client: SwissAddress(name: "Acme AG", postalCode: "8001", town: "Zürich"),
        lineItems: [InvoiceLineItem(description: "Work", amount: total)]
    )
}

private func object(_ details: String?) -> [String: Any] {
    guard let data = details?.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return [:] }
    return object
}

/// Writes an index as an earlier version left it: rows without any 2.0 field.
private func writeLegacyIndex(_ rows: [(number: String, fileName: String)], to archive: URL) throws {
    let entries = rows.map {
        #"{"id":"\#($0.number)","fileName":"\#($0.fileName)","date":"2025-10-15T00:00:00Z","type":"invoice","clientName":"Old"}"#
    }
    try Data("[\(entries.joined(separator: ","))]".utf8).write(to: archive.appendingPathComponent("metadata.json"))
}

@Suite("Archive keeps what it replaces", .serialized)
struct ArchiveReplacementTests {

    @Test("editing an issued invoice keeps the PDF the client received, and its source, in the log")
    func editKeepsPreviousVersion() throws {
        try withStore { store, archive in
            var records: [DocumentAuditRecord] = []
            store.auditHandler = { records.append(contentsOf: $0); return true }
            let original = try store.save(invoice: draft("RE-12", total: 100), pdf: Data("sent".utf8), replacing: nil)
            let sentSource = try String(
                contentsOf: archive.appendingPathComponent("Invoice-RE-12.invoice.json"), encoding: .utf8
            )

            let edited = try store.save(invoice: draft("RE-12", total: 120), pdf: Data("fixed".utf8), replacing: original)
            #expect(edited.fileName == original.fileName)
            #expect(store.loadPDF(for: edited) == Data("fixed".utf8))

            let event = try #require(records.last)
            #expect(event.action == .archiveDocument)
            #expect(event.attachmentData == Data("sent".utf8))
            #expect(event.attachmentFilename == "Invoice-RE-12.pdf")
            let details = object(event.details)
            #expect(details["replaced"] as? Bool == true)
            #expect(details["previousSource"] as? String == sentSource)
            #expect(details["previousSha256"] as? String == DocumentStore.sha256Hex(Data("sent".utf8)))

            // The same PDF again: nothing to keep.
            records.removeAll()
            _ = try store.save(invoice: draft("RE-12", total: 120), pdf: Data("fixed".utf8), replacing: edited)
            #expect(records.last?.attachmentData == nil)
        }
    }

    @Test("renumbering logs the PDF it removes under the old name")
    func renumberKeepsOldPDF() throws {
        try withStore { store, archive in
            var records: [DocumentAuditRecord] = []
            store.auditHandler = { records.append(contentsOf: $0); return true }
            let original = try store.save(invoice: draft("RE-1"), pdf: Data("first".utf8), replacing: nil)
            let renamed = try store.save(invoice: draft("RE-2"), pdf: Data("second".utf8), replacing: original)

            let event = try #require(records.last)
            #expect(event.document.id == renamed.id)
            #expect(event.attachmentData == Data("first".utf8))
            #expect(event.attachmentFilename == "Invoice-RE-1.pdf")
            #expect(object(event.details)["previousNumber"] as? String == "RE-1")
            #expect(object(event.details)["previousFileName"] as? String == "Invoice-RE-1.pdf")

            let names = try FileManager.default.contentsOfDirectory(atPath: archive.path)
            #expect(!names.contains("Invoice-RE-1.pdf"))
            #expect(!names.contains("Invoice-RE-1.invoice.json"))
        }
    }

    @Test("a report saved again under its year keeps the previous PDF in the log")
    func reportResaveKeepsPrevious() throws {
        try withStore { store, _ in
            var records: [DocumentAuditRecord] = []
            store.auditHandler = { records.append(contentsOf: $0); return true }
            let report = SavedDocument(number: "2026", fileName: "Erfolgsrechnung-2026.pdf", date: .now, type: .report)
            try store.save(document: report, data: Data("v1".utf8))
            let again = try store.save(document: report, data: Data("v2".utf8))

            #expect(store.loadPDF(for: again) == Data("v2".utf8))
            #expect(records.last?.attachmentData == Data("v1".utf8))
            #expect(records.last?.attachmentFilename == "Erfolgsrechnung-2026.pdf")
            #expect(object(records.last?.details)["replaced"] as? Bool == true)
        }
    }

    @Test("a stale file name from the caller is never deleted; a vanished row deletes nothing")
    func deleteUsesTheStoredRow() throws {
        try withStore { store, archive in
            let saved = try store.save(invoice: draft("RE-1"), pdf: Data("a".utf8), replacing: nil)
            let bystander = archive.appendingPathComponent("Other.pdf")
            try Data("someone else's".utf8).write(to: bystander)

            var stale = saved
            stale.fileName = "Other.pdf"
            try store.delete(document: stale)

            #expect(try store.documents().isEmpty)
            #expect(!FileManager.default.fileExists(atPath: archive.appendingPathComponent("Invoice-RE-1.pdf").path))
            #expect(try Data(contentsOf: bystander) == Data("someone else's".utf8))

            #expect(throws: DocumentStoreError.self) { try store.delete(document: saved) }
            #expect(try Data(contentsOf: bystander) == Data("someone else's".utf8))
        }
    }
}

@Suite("Payment status on overwrite", .serialized)
struct ArchiveOverwriteStatusTests {

    @Test("a new invoice saved over a paid number starts open; the paid one is logged with its PDF")
    func newInvoiceOverPaidNumber() throws {
        try withStore { store, _ in
            var records: [DocumentAuditRecord] = []
            let paidOne = try store.save(invoice: draft("RE-5", total: 800), pdf: Data("paid one".utf8), replacing: nil)
            _ = try store.setPayment(for: paidOne, paidDate: zurichDate(2026, 3, 1), amount: 800)
            store.auditHandler = { records.append(contentsOf: $0); return true }

            let fresh = try store.save(invoice: draft("RE-5", total: 50), pdf: Data("new one".utf8), replacing: nil)
            #expect(fresh.paidDate == nil)
            #expect(fresh.paidAmount == nil)
            #expect(fresh.cancelledDate == nil)
            #expect(fresh.paymentStatusTracked == true)
            #expect(store.openReceivables(asOf: zurichDate(2030, 1, 1)).map(\.number) == ["RE-5"])

            #expect(records.map(\.action) == [.deleteDocument, .archiveDocument])
            #expect(records[0].attachmentData == Data("paid one".utf8))
            #expect(object(records[0].details)["reason"] as? String == "overwritten")
            #expect(records[0].document.paidDate == zurichDate(2026, 3, 1), "the log shows what was replaced")
            #expect(object(records[1].details)["overwrote"] as? String == "RE-5")
        }
    }

    @Test("renumbering onto a paid invoice's number keeps the edited invoice's own status")
    func renumberOntoPaidInvoice() throws {
        try withStore { store, archive in
            var records: [DocumentAuditRecord] = []
            let open = try store.save(invoice: draft("RE-1"), pdf: Data("A".utf8), replacing: nil)
            let other = try store.save(invoice: draft("RE-2"), pdf: Data("B".utf8), replacing: nil)
            _ = try store.setPayment(for: other, paidDate: zurichDate(2026, 3, 1), amount: 1_000)
            store.auditHandler = { records.append(contentsOf: $0); return true }

            let moved = try store.save(invoice: draft("RE-2", total: 900), pdf: Data("A2".utf8), replacing: open)
            #expect(moved.paidDate == nil, "RE-1 was unpaid")
            #expect(moved.paymentStatusTracked == true)
            #expect(try store.documents().map(\.number) == ["RE-2"])
            #expect(store.loadPDF(for: moved) == Data("A2".utf8))
            #expect(!FileManager.default.fileExists(atPath: archive.appendingPathComponent("Invoice-RE-1.pdf").path))

            #expect(records.map(\.action) == [.deleteDocument, .archiveDocument])
            #expect(records[0].document.number == "RE-2")
            #expect(records[0].attachmentData == Data("B".utf8), "the overwritten invoice's PDF")
            #expect(records[1].attachmentData == Data("A".utf8), "the edited invoice's previous PDF")
            #expect(store.isNumberIssued("RE-1"))
        }
    }
}

@Suite("Files shared by rows of an older archive", .serialized)
struct ArchiveSharedFileTests {

    /// "RE/1" and "RE:1" as 1.x stored them: both rows on one PDF and one sidecar.
    private func makeSharedArchive(_ archive: URL) throws {
        try writeLegacyIndex([("RE/1", "Invoice-RE-1.pdf"), ("RE:1", "Invoice-RE-1.pdf")], to: archive)
        try Data("shared".utf8).write(to: archive.appendingPathComponent("Invoice-RE-1.pdf"))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(draft("RE:1")).write(to: archive.appendingPathComponent("Invoice-RE-1.invoice.json"))
    }

    @Test("rows sharing a file are reported")
    func reported() throws {
        try withStore { store, archive in
            try makeSharedArchive(archive)
            let groups = store.documentsSharingFiles()
            #expect(groups.count == 1)
            #expect(Set(groups.first?.map(\.number) ?? []) == ["RE/1", "RE:1"])
        }
    }

    @Test("deleting one of them keeps the file for the other")
    func deleteKeepsSharedFile() throws {
        try withStore { store, archive in
            try makeSharedArchive(archive)
            var records: [DocumentAuditRecord] = []
            store.auditHandler = { records.append(contentsOf: $0); return true }
            let rows = try store.documents()
            let slash = try #require(rows.first { $0.number == "RE/1" })
            let colon = try #require(rows.first { $0.number == "RE:1" })

            try store.delete(document: slash)
            #expect(store.loadPDF(for: colon) == Data("shared".utf8))
            #expect(store.draft(for: colon)?.number == "RE:1")
            #expect(object(records.last?.details)["sharedFileKept"] as? Bool == true)
            #expect(records.last?.attachmentData == Data("shared".utf8))
            #expect(store.documentsSharingFiles().isEmpty)
        }
    }

    @Test("renumbering one of them leaves the file to the other")
    func renumberKeepsSharedFile() throws {
        try withStore { store, archive in
            try makeSharedArchive(archive)
            let rows = try store.documents()
            let slash = try #require(rows.first { $0.number == "RE/1" })
            let colon = try #require(rows.first { $0.number == "RE:1" })

            let renamed = try store.save(invoice: draft("RE-100"), pdf: Data("renamed".utf8), replacing: slash)
            #expect(store.loadPDF(for: renamed) == Data("renamed".utf8))
            #expect(store.loadPDF(for: colon) == Data("shared".utf8))
            #expect(store.draft(for: colon)?.number == "RE:1")
        }
    }
}

@Suite("Issued numbers of an older archive", .serialized)
struct ArchiveIssuedNumberTests {

    @Test("deleting an invoice archived before 2.0 keeps its number issued")
    func legacyDeleteKeepsNumber() throws {
        try withStore { store, archive in
            try writeLegacyIndex([("RE-1", "Invoice-RE-1.pdf"), ("RE-2", "Invoice-RE-2.pdf")], to: archive)
            let registry = archive.appendingPathComponent("issued-invoice-numbers.json")
            #expect(!FileManager.default.fileExists(atPath: registry.path))

            let row = try #require(try store.documents().first { $0.number == "RE-2" })
            try store.delete(document: row)
            #expect(store.isNumberIssued("RE-2"))
            #expect(store.isNumberIssued("RE-1"))
            #expect(FileManager.default.fileExists(atPath: registry.path))
        }
    }

    @Test("renumbering an invoice archived before 2.0 keeps the old number issued")
    func legacyRenumberKeepsNumber() throws {
        try withStore { store, archive in
            try writeLegacyIndex([("RE-5", "Invoice-RE-5.pdf")], to: archive)
            let row = try #require(try store.documents().first)
            _ = try store.save(invoice: draft("RE-6"), pdf: Data("x".utf8), replacing: row)
            #expect(store.isNumberIssued("RE-5"))
            #expect(store.isNumberIssued("RE-6"))
        }
    }

    @Test("seeding at launch writes the registry, so later index changes cannot drop a number")
    func seedAtLaunch() throws {
        try withStore { store, archive in
            try writeLegacyIndex([("RE-1", "Invoice-RE-1.pdf")], to: archive)
            store.seedIssuedNumberRegistry()
            let registry = archive.appendingPathComponent("issued-invoice-numbers.json")
            #expect(try JSONDecoder().decode([String].self, from: Data(contentsOf: registry)) == ["RE-1"])

            // An index that no longer lists it, e.g. after a 1.x build deleted it.
            try writeLegacyIndex([], to: archive)
            #expect(store.isNumberIssued("RE-1"))
        }
    }

    @Test("an unreadable registry is moved aside, never overwritten")
    func unreadableRegistry() throws {
        try withStore { store, archive in
            try writeLegacyIndex([("RE-1", "Invoice-RE-1.pdf")], to: archive)
            let registry = archive.appendingPathComponent("issued-invoice-numbers.json")
            try Data("not a list".utf8).write(to: registry)

            store.seedIssuedNumberRegistry()
            let names = try FileManager.default.contentsOfDirectory(atPath: archive.path)
            let aside = try #require(names.first { $0.hasPrefix("issued-invoice-numbers-unreadable-") })
            #expect(try Data(contentsOf: archive.appendingPathComponent(aside)) == Data("not a list".utf8))
            #expect(try JSONDecoder().decode([String].self, from: Data(contentsOf: registry)) == ["RE-1"])
        }
    }
}

@Suite("Archive file names and retention", .serialized)
struct ArchiveNamingTests {

    @Test("very long invoice numbers that start alike get separate files of at most 100 characters")
    func longNumbersStayApart() throws {
        try withStore { store, archive in
            let start = String(repeating: "A", count: 95)
            let first = try store.save(invoice: draft(start + "-1"), pdf: Data("one".utf8), replacing: nil)
            let second = try store.save(invoice: draft(start + "-2"), pdf: Data("two".utf8), replacing: nil)

            #expect(first.fileName != second.fileName)
            for document in [first, second] {
                #expect(document.fileName.count <= DocumentStore.maxFileNameLength)
                #expect(document.fileName.hasSuffix(".pdf"))
                #expect(DocumentStore.sanitizedFileComponent(document.fileName, fallback: "") == document.fileName,
                        "the stored name is the name on disk")
            }
            #expect(store.loadPDF(for: first) == Data("one".utf8))
            #expect(store.loadPDF(for: second) == Data("two".utf8))
            #expect(store.draft(for: first)?.number == start + "-1")
            #expect(store.draft(for: second)?.number == start + "-2")
            #expect(try FileManager.default.contentsOfDirectory(atPath: archive.path).filter { $0.hasSuffix(".pdf") }.count == 2)
        }
    }

    @Test("a file left in the folder without a row is not overwritten")
    func orphanIsNotOverwritten() throws {
        try withStore { store, archive in
            let orphan = archive.appendingPathComponent("Invoice-RE-9.pdf")
            try Data("left behind".utf8).write(to: orphan)
            let saved = try store.save(invoice: draft("RE-9"), pdf: Data("new".utf8), replacing: nil)
            #expect(saved.fileName == "Invoice-RE-9-2.pdf")
            #expect(try Data(contentsOf: orphan) == Data("left behind".utf8))
        }
    }

    @Test("a report is kept ten years from the end of its own fiscal year, not the day it was archived")
    func reportRetention() {
        let archivedNextSpring = zurichDate(2027, 3, 15)
        let report = SavedDocument(number: "2026", fileName: "r.pdf", date: archivedNextSpring, type: .report)
        #expect(report.fiscalYear == 2026)
        #expect(SwissFormat.date(report.retainUntil) == "31.12.2036")

        let secondVersion = SavedDocument(number: "2026-2", fileName: "r2.pdf", date: archivedNextSpring, type: .report)
        #expect(SwissFormat.date(secondVersion.retainUntil) == "31.12.2036")

        let unnamed = SavedDocument(number: "Jahresrechnung", fileName: "r3.pdf", date: archivedNextSpring, type: .report)
        #expect(SwissFormat.date(unnamed.retainUntil) == "31.12.2037", "no year in the number: the date counts")

        let invoice = SavedDocument(number: "2026", fileName: "i.pdf", date: archivedNextSpring, type: .invoice,
                                    invoiceDate: zurichDate(2026, 12, 30))
        #expect(SwissFormat.date(invoice.retainUntil) == "31.12.2036")
    }
}
