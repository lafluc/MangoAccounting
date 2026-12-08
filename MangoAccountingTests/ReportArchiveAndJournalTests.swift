//
//  ReportArchiveAndJournalTests.swift
//  MangoAccountingTests
//
//  Archiving the annual report (versions, never overwritten, retention from
//  the fiscal year) and the journal CSV of one year.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

@Suite("Annual report archive")
struct ReportArchiveTests {

    private func report(_ number: String, archivedAt: Date? = nil) -> SavedDocument {
        SavedDocument(number: number, fileName: "\(number).pdf", date: ReportArchive.documentDate(for: 2026),
                      type: .report, archivedAt: archivedAt)
    }

    @Test("the first report of a year is numbered with the year, later ones get a version")
    func numbering() {
        #expect(ReportArchive.nextNumber(for: 2026, in: []) == "2026")
        #expect(ReportArchive.nextNumber(for: 2026, in: [report("2026")]) == "2026-2")
        #expect(ReportArchive.nextNumber(for: 2026, in: [report("2026"), report("2026-2")]) == "2026-3")
        // Gaps and other years do not matter.
        #expect(ReportArchive.nextNumber(for: 2026, in: [report("2026"), report("2026-5"), report("2025")]) == "2026-6")
        // An invoice numbered like a year is not a report.
        let invoice = SavedDocument(number: "2026", fileName: "2026.pdf", date: .now, type: .invoice)
        #expect(ReportArchive.nextNumber(for: 2026, in: [invoice]) == "2026")
    }

    @Test("versions are listed oldest first")
    func versions() {
        let documents = [report("2026-3"), report("2026"), report("2026-2"), report("2025")]
        #expect(ReportArchive.versions(of: 2026, in: documents).map(\.number) == ["2026", "2026-2", "2026-3"])
        #expect(ReportArchive.versionNumber(of: report("2026")) == 1)
        #expect(ReportArchive.versionNumber(of: report("2026-12")) == 12)
        #expect(ReportArchive.versionNumber(of: report("2026-x")) == nil)
    }

    @Test("an archived report is dated 31 December of its year, so retention runs from the fiscal year")
    func retentionFromFiscalYear() {
        let date = ReportArchive.documentDate(for: 2026)
        #expect(SwissFormat.date(date) == "31.12.2026")
        #expect(FiscalCalendar.year(of: date) == 2026)
        let document = report("2026-2", archivedAt: ReportTestSupport.day(2027, 3, 31))
        #expect(document.fiscalYear == 2026)
        #expect(SwissFormat.date(document.retainUntil) == "31.12.2036")
        // Code that goes by the document's date reaches the same end.
        #expect(Retention.retainUntil(date: document.date) == document.retainUntil)
    }

    @Test("saving the same year twice keeps both PDFs")
    func savingKeepsVersions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MangoReportArchive-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentStore(rootDirectory: root)

        let first = try ReportArchive.save(pdf: Data("%PDF-1.4 first".utf8), year: 2026, in: store)
        let second = try ReportArchive.save(pdf: Data("%PDF-1.4 second".utf8), year: 2026, in: store)

        #expect(first.number == "2026")
        #expect(second.number == "2026-2")
        #expect(first.fileName == "Jahresrechnung-2026.pdf")
        #expect(second.fileName == "Jahresrechnung-2026-2.pdf")
        #expect(second.date == ReportArchive.documentDate(for: 2026))
        #expect(second.sha256 == DocumentStore.sha256Hex(Data("%PDF-1.4 second".utf8)))
        let stored = try store.documents()
        #expect(ReportArchive.versions(of: 2026, in: stored).map(\.number) == ["2026", "2026-2"])
        #expect(store.loadPDF(for: first) == Data("%PDF-1.4 first".utf8))
        #expect(store.verifyIntegrity(of: second) == .verified)
    }
}

@Suite("Journal export", .serialized)
@MainActor
struct JournalExportTests {

    private func insert(_ text: String, _ kind: TransactionKind, amount: Double, on date: Date,
                        in context: NSManagedObjectContext) {
        let item = NSEntityDescription.insertNewObject(forEntityName: "TransactionItem", into: context) as! TransactionItem
        item.id = UUID()
        item.kind = kind
        item.details = text
        item.category = kind.isOperating ? "Büro" : nil
        item.amount = amount
        item.originalAmount = amount
        item.currencyCode = "CHF"
        item.date = date
    }

    @Test("the journal holds one year's bookings by date and voucher number")
    func bookingsOfTheYear() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        let day = ReportTestSupport.day

        // Saved one by one, so the voucher numbers follow the order of entry.
        for (text, kind, amount, date) in [
            ("Dezember", TransactionKind.expense, 30.0, day(2026, 12, 30)),
            ("Vorjahr", .income, 10, day(2025, 12, 31)),
            ("März", .income, 20, day(2026, 3, 1)),
            ("Privat", .privateWithdrawal, 40, day(2026, 3, 1)),
            ("Folgejahr", .expense, 50, day(2027, 1, 1)),
        ] {
            insert(text, kind, amount: amount, on: date, in: context)
            try context.save()
        }

        let request: NSFetchRequest<TransactionItem> = TransactionItem.fetchRequest()
        let all = try context.fetch(request)
        let journal = JournalExport.bookings(of: 2026, in: all)
        #expect(journal.map(\.details) == ["März", "Privat", "Dezember"])
        #expect(journal.map(\.voucherLabel) == ["2026-002", "2026-003", "2026-001"])
    }

    @Test("the CSV file is the shared journal format: BOM, semicolons, quoted texts")
    func csvFile() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        insert("Material; \"Holz\"\nund Leim", .expense, amount: 1_234.5, on: ReportTestSupport.day(2026, 5, 4), in: context)
        try context.save()
        let request: NSFetchRequest<TransactionItem> = TransactionItem.fetchRequest()
        let all = try context.fetch(request)

        let data = JournalExport.csvData(for: 2026, transactions: all)
        #expect(data.prefix(3) == Data([0xEF, 0xBB, 0xBF]))
        let text = try #require(String(data: data, encoding: .utf8))
        let body = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let lines = body.components(separatedBy: "\r\n")
        #expect(lines[0] == JournalCSV.header.joined(separator: ";"))
        #expect(lines[1].hasPrefix("2026-001;04.05.2026;Ausgabe;\"Material; \"\"Holz\"\"\nund Leim\";;Büro;1234.50;CHF;1234.50;"))
        #expect(lines.last == "", "every line ends with CRLF")
        #expect(JournalExport.csvData(for: 2025, transactions: all) == JournalCSV.data(for: []))
    }

    @Test("the file is named after the year")
    func fileName() {
        #expect(JournalExport.fileName(for: 2026) == "Journal-2026.csv")
    }
}
