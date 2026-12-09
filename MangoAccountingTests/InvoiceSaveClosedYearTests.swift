//
//  InvoiceSaveClosedYearTests.swift
//  MangoAccountingTests
//
//  The closed years that saving an invoice from the generator changes: from
//  the stored invoice being edited, from the invoice that the save
//  overwrites, or for a new invoice from nothing. The generator asks before
//  such a save, and the archive event logs the same years.
//

import Foundation
import Testing
@testable import MangoAccounting

@Suite("Closed years of an invoice save", .serialized)
struct InvoiceSaveClosedYearTests {

    private let currentYear = FiscalCalendar.year(of: .now)
    private let now = ReportTestSupport.day(2026, 12, 8)

    private final class RecordLog {
        var records: [DocumentAuditRecord] = []
    }

    private func draft(_ number: String, issued: Date, total: Double = 1_000) -> InvoiceDraft {
        InvoiceDraft(
            number: number, invoiceDate: issued,
            client: SwissAddress(name: "Acme AG", postalCode: "8001", town: "Zürich"),
            lineItems: [InvoiceLineItem(description: "Work", amount: total)]
        )
    }

    @Test("the years come from nothing for a new invoice, from the stored invoice for an edit, and from an overwritten invoice")
    func years() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoInvoiceSaveYears-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentStore(rootDirectory: root)
        let december = ReportTestSupport.day(2025, 12, 1)

        // New: open on 31.12.2025 and on 31.12.2026.
        let new = draft("RE-1", issued: december)
        #expect(try store.receivableYearsChanged(saving: new, replacing: nil, now: now) == [2025, 2026])

        // Edited: only a change of the amount or the dates counts.
        let saved = try store.save(invoice: new, pdf: Data("%PDF 1".utf8), replacing: nil)
        var renamedClient = new
        renamedClient.client.name = "Acme Holding AG"
        #expect(try store.receivableYearsChanged(saving: renamedClient, replacing: saved, now: now).isEmpty)
        #expect(try store.receivableYearsChanged(saving: draft("RE-1", issued: december, total: 1_200), replacing: saved, now: now)
                == [2025, 2026])

        // A paid invoice stays paid when edited, so a new amount changes no year-end.
        let paid = try store.setPayment(for: saved, paidDate: ReportTestSupport.day(2025, 12, 15), amount: 1_000)
        #expect(try store.receivableYearsChanged(saving: draft("RE-1", issued: december, total: 1_200), replacing: paid, now: now)
                .isEmpty)

        // Overwriting another invoice removes it from the receivables of its years.
        let other = draft("RE-7", issued: ReportTestSupport.day(2024, 6, 1), total: 400)
        try store.save(invoice: other, pdf: Data("%PDF 7".utf8), replacing: nil)
        let overwrite = draft("RE-7", issued: ReportTestSupport.day(2026, 2, 1), total: 400)
        #expect(try store.receivableYearsChanged(saving: overwrite, replacing: nil, now: now) == [2024, 2025, 2026])
    }

    @Test("the archive event logs the years the confirmation names")
    func logged() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoInvoiceSaveYears-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentStore(rootDirectory: root)
        let log = RecordLog()
        store.auditHandler = { records in
            log.records.append(contentsOf: records)
            return true
        }
        let lastYear = currentYear - 1
        let new = draft("RE-1", issued: ReportTestSupport.day(lastYear, 11, 10))
        let expected = try store.receivableYearsChanged(saving: new, replacing: nil)
        #expect(expected == [lastYear, currentYear])
        try store.save(invoice: new, pdf: Data("%PDF 1".utf8), replacing: nil)

        let event = try #require(log.records.last { $0.action == .archiveDocument })
        let details = try #require(
            JSONSerialization.jsonObject(with: Data((event.details ?? "").utf8)) as? [String: Any]
        )
        #expect(details["affectedYears"] as? [Int] == expected)
    }
}
