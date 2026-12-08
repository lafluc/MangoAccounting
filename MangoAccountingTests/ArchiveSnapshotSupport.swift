//
//  ArchiveSnapshotSupport.swift
//  MangoAccountingTests
//
//  A throwaway archive for the screen snapshots: invoices in every payment
//  status, one archived before payments were tracked, and an annual report.
//  The snapshot fixture's Core Data store has no archived documents, and the
//  app's own archive must never be used by a test.
//

import AppKit
import Foundation
@testable import MangoAccounting

@MainActor
enum ArchiveSnapshotSupport {

    /// Created once per test process; the folder is removed with the temporary
    /// directory.
    static let store: DocumentStore = {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoSnapshotArchive-\(UUID().uuidString)")
        let store = DocumentStore(rootDirectory: root)
        do {
            try seed(store)
        } catch {
            assertionFailure("could not seed the snapshot archive: \(error)")
        }
        return store
    }()

    private static func day(_ offset: Int) -> Date {
        FiscalCalendar.calendar.date(byAdding: .day, value: offset, to: Date()) ?? Date()
    }

    private static func seed(_ store: DocumentStore) throws {
        typealias Row = (number: String, client: String, total: Double, issued: Int, term: Int)
        let rows: [Row] = [
            ("RE-0017", "Bäckerei Muster AG", 4_800, -5, 30),
            ("RE-0016", "Hotel Alpenblick", 2_350.50, -60, 30),
            ("RE-0015", "ZHAW Institut für Medien", 900, -40, 30),
            ("RE-0014", "Café Sprüngli", 1_500, -50, 30),
        ]
        var saved: [SavedDocument] = []
        for row in rows {
            let draft = InvoiceDraft(
                number: row.number, invoiceDate: day(row.issued), dueDate: day(row.issued + row.term),
                client: SwissAddress(name: row.client, street: "Bahnhofstrasse", buildingNumber: "12",
                                     postalCode: "8001", town: "Zürich"),
                lineItems: [InvoiceLineItem(description: "Services", amount: row.total)]
            )
            let pdf = samplePDF(title: "Invoice \(row.number)", lines: [row.client, SwissFormat.chf(row.total)])
            saved.append(try store.save(invoice: draft, pdf: pdf, replacing: nil))
        }
        // RE-0017 stays open and RE-0016 overdue.
        try store.setPayment(for: saved[2], paidDate: day(-10), amount: 900)
        try store.cancel(saved[3], on: day(-45))

        // Archived before payments were tracked: no status, no checksum.
        let legacyDate = day(-400)
        try store.save(
            document: SavedDocument(number: "RE-0003", fileName: "Invoice-RE-0003.pdf", date: legacyDate,
                                    type: .invoice, clientName: "Atelier Roth"),
            data: samplePDF(title: "Invoice RE-0003", lines: ["Atelier Roth"])
        )
        let reportYear = FiscalCalendar.year(of: Date()) - 1
        try store.save(
            document: SavedDocument(number: String(reportYear), fileName: "Erfolgsrechnung-\(reportYear).pdf",
                                    date: day(-200), type: .report),
            data: samplePDF(title: "Erfolgsrechnung \(reportYear)", lines: ["Annual report"])
        )
    }

    /// A one-page PDF with a title and a few lines, drawn with Core Graphics.
    static func samplePDF(title: String, lines: [String]) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            return Data()
        }
        context.beginPDFPage(nil)
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        (title as NSString).draw(at: CGPoint(x: 56, y: 760), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 22)])
        for (index, line) in lines.enumerated() {
            (line as NSString).draw(at: CGPoint(x: 56, y: 720 - CGFloat(index) * 20), withAttributes: [.font: NSFont.systemFont(ofSize: 12)])
        }
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}
