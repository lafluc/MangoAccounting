// ReportGenerator.swift
//
// Writes the annual report as a PDF: the A4 pages of `ReportDocumentLayout`,
// drawn as vector text and shapes, with title, author and creator in the
// document's metadata. The figures come from `AnnualReportBuilder`.

import SwiftUI

enum ReportGenerator {

    /// Reserved category the logbook (Fahrtenbuch) is keyed on. The same
    /// key as `CategoryDisplay.carExpensesKey`, which is how it is displayed.
    static let carExpensesCategory = CategoryDisplay.carExpensesKey

    /// What the German report and journal call an income or expense without
    /// a category (`CategoryDisplay.germanName`).
    static let uncategorizedIncome = "Sonstige Einnahmen"
    static let uncategorizedExpense = "Sonstige Ausgaben"

    /// The laid-out report as PDF data, or nil if no PDF context could be
    /// created.
    @MainActor
    static func pdfData(for layout: ReportDocumentLayout) -> Data? {
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: ReportPageMetrics.pageSize)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, documentInfo(for: layout.report) as CFDictionary)
        else { return nil }

        for page in layout.pages {
            // ImageRenderer does not inherit the app's environment: the page
            // pins its own light scheme, and every text is verbatim German.
            let renderer = ImageRenderer(content: AnnualReportPDFView(layout: layout, pageNumber: page.number))
            renderer.proposedSize = ProposedViewSize(ReportPageMetrics.pageSize)
            context.beginPDFPage(nil)
            renderer.render { _, draw in draw(context) }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// PDF metadata: title, author, subject and the creating app.
    static func documentInfo(for report: AnnualReport) -> [CFString: Any] {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        var info: [CFString: Any] = [
            kCGPDFContextTitle: "Jahresrechnung \(FiscalCalendar.yearText(report.year))",
            kCGPDFContextSubject: "Vereinfachte Buchführung nach Art. 957 Abs. 2 OR, \(report.periodText)",
            kCGPDFContextCreator: ["MangoAccounting", version].compactMap { $0 }.joined(separator: " "),
        ]
        let author = report.identity.ownerName.isEmpty ? report.identity.displayName : report.identity.ownerName
        if !author.isEmpty { info[kCGPDFContextAuthor] = author }
        return info
    }
}
