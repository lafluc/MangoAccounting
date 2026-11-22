//
//  InvoiceLayoutTests.swift
//  MangoAccountingTests
//
//  Where an invoice breaks across pages, whether the heights used for that
//  match what is drawn, what the PDF contains, and what the invoice says.
//

import AppKit
import PDFKit
import SwiftUI
import Testing
@testable import MangoAccounting

extension InvoicePage {
    /// The line items on the page, by index.
    var rowIndices: [Int] {
        blocks.compactMap { block in
            if case .row(let index) = block { return index }
            return nil
        }
    }
}

extension InvoiceLayout {
    /// Sum of the body blocks on `page`.
    func bodyHeight(of page: InvoicePage) -> CGFloat {
        page.blocks.reduce(0) { $0 + height(of: $1) }
    }
}

// MARK: - Page breaks

@Suite("Invoice pagination")
struct InvoicePaginationTests {

    private static let capacity = InvoicePagination.Capacity(
        firstPage: 400, firstPageWithQRBill: 250, laterPage: 600, laterPageWithQRBill: 300
    )
    private static let headerHeight: CGFloat = 20

    /// An invoice's blocks with simple heights: introduction 30, header 20,
    /// rows `rowHeight`, totals 40, note 10, terms 20, closing `closingHeight`.
    private static func items(rows: Int, rowHeight: CGFloat = 20, introduction: Bool = true,
                              closingHeight: CGFloat = 20) -> [InvoicePagination.Item] {
        var items: [InvoicePagination.Item] = []
        if introduction { items.append(.init(block: .introduction, height: 30, keepWithNext: true)) }
        if rows > 0 { items.append(.init(block: .tableHeader, height: headerHeight, keepWithNext: true)) }
        for row in 0..<rows {
            items.append(.init(block: .row(row), height: rowHeight, keepWithNext: row == rows - 1))
        }
        items.append(.init(block: .totals, height: 40, keepWithNext: true))
        items.append(.init(block: .vatNote, height: 10))
        items.append(.init(block: .paymentTerms, height: 20))
        items.append(.init(block: .closing, height: closingHeight))
        return items
    }

    private static func paginate(_ items: [InvoicePagination.Item]) -> [InvoicePage] {
        InvoicePagination.paginate(items, tableHeaderHeight: headerHeight, capacity: capacity)
    }

    private static func used(_ page: InvoicePage, _ items: [InvoicePagination.Item]) -> CGFloat {
        page.blocks.reduce(0) { sum, block in
            sum + (block == .tableHeader ? headerHeight : items.first { $0.block == block }?.height ?? 0)
        }
    }

    @Test("a short invoice stays on one page, with the QR-bill")
    func shortInvoice() {
        let pages = Self.paginate(Self.items(rows: 2))
        #expect(pages.count == 1)
        #expect(pages[0].isFirst && pages[0].isLast && pages[0].carriesQRBill)
    }

    @Test("an invoice without blocks still has a page")
    func noBlocks() {
        let pages = Self.paginate([])
        #expect(pages.count == 1)
        #expect(pages[0].blocks.isEmpty && pages[0].carriesQRBill)
    }

    @Test("long invoices lose nothing, keep the order and respect every page's room",
          arguments: [1, 10, 25, 60, 200])
    func longInvoices(rows: Int) {
        let items = Self.items(rows: rows)
        let pages = Self.paginate(items)

        #expect(pages.flatMap(\.rowIndices) == Array(0..<rows))
        #expect(pages.map(\.index) == Array(0..<pages.count))
        #expect(pages.allSatisfy { $0.count == pages.count })
        #expect(pages.filter(\.carriesQRBill).map(\.index) == [pages.count - 1], "only the last page has the slip")
        for page in pages {
            let room = Self.capacity.value(pageIndex: page.index, carriesQRBill: page.carriesQRBill)
            #expect(Self.used(page, items) <= room + 0.01, "page \(page.index + 1) overflows")
        }
        for block in items.map(\.block) where !(block == .tableHeader) {
            #expect(pages.flatMap(\.blocks).filter { $0 == block }.count == 1, "\(block) is printed once")
        }
    }

    @Test("a page continuing the table repeats its header, and a header never ends a page")
    func headers() {
        let pages = Self.paginate(Self.items(rows: 80))
        #expect(pages.count > 2)
        for page in pages.dropFirst() where !page.rowIndices.isEmpty {
            #expect(page.blocks.first == .tableHeader)
        }
        for page in pages {
            #expect(page.blocks.last != .tableHeader)
        }
    }

    @Test("the last line item stays with the total")
    func lastRowWithTotals() {
        for rows in [9, 10, 11, 12, 30, 31, 32] {
            let pages = Self.paginate(Self.items(rows: rows))
            let withTotals = pages.first { $0.blocks.contains(.totals) }
            #expect(withTotals?.rowIndices.last == rows - 1, "\(rows) rows")
        }
    }

    @Test("when the slip does not fit under the end, the end moves with it to a new page")
    func endMovesToSlipPage() {
        // 340 points fit page 1 (400) but not beside the slip (250).
        let pages = Self.paginate(Self.items(rows: 10))
        #expect(pages.count == 2)
        #expect(pages[0].rowIndices == Array(0..<9))
        #expect(pages[1].blocks == [.tableHeader, .row(9), .totals, .vatNote, .paymentTerms, .closing])
        #expect(pages[1].carriesQRBill)
    }

    @Test("when nothing could stay behind, the slip gets a page of its own")
    func slipAlone() {
        // One chain from the header to the note, and a long closing text.
        let pages = Self.paginate(Self.items(rows: 1, introduction: false, closingHeight: 200))
        #expect(pages.count == 2)
        #expect(pages[0].blocks == [.tableHeader, .row(0), .totals, .vatNote, .paymentTerms, .closing])
        #expect(pages[1].blocks.isEmpty && pages[1].carriesQRBill)
    }

    @Test("a block taller than a page does not stall the layout")
    func oversizedBlock() {
        let pages = Self.paginate(Self.items(rows: 3, rowHeight: 1_000))
        #expect(pages.flatMap(\.rowIndices) == [0, 1, 2])
    }
}

// MARK: - Rendering

@Suite("Invoice rendering")
@MainActor
struct InvoiceRenderingTests {

    nonisolated static func invoice(lines: Int, vatRegistered: Bool = false, language: String = "de") -> InvoiceDraft {
        let rate = VATRates.rate(.normal, on: .now)
        let items = (0..<lines).map { index in
            InvoiceLineItem(
                description: index % 5 == 0
                    ? "Position \(index + 1): a longer description that wraps onto a second and possibly a third line of the table"
                    : "Position \(index + 1)",
                quantity: Double(index % 3) + 1, unit: "h", unitPrice: 95.5,
                vatRate: vatRegistered ? rate : nil
            )
        }
        let issuer = InvoiceIssuer(
            name: "Luc Muster", firmName: "Mango Studio",
            address: SwissAddress(name: "Mango Studio", street: "Musterweg", buildingNumber: "2",
                                  postalCode: "8000", town: "Zürich"),
            uid: "CHE-123.456.788", vatNumber: vatRegistered ? "CHE-123.456.788" : "",
            vatRegistered: vatRegistered, iban: SwissQRBuilderTests.qrIBAN
        )
        return InvoiceDraft(
            number: "RE-2026-015", language: language, client: SwissQRBuilderTests.debtor,
            introText: "Besten Dank für Ihren Auftrag. Nachfolgend die Abrechnung der erbrachten Leistungen.",
            customMessage: "Vielen Dank für die gute Zusammenarbeit.",
            vatRegistered: vatRegistered, isVATExempt: !vatRegistered,
            lineItems: items, issuer: issuer
        )
    }

    private func layout(_ draft: InvoiceDraft) throws -> InvoiceLayout {
        try InvoiceLayout.make(for: draft).get()
    }

    @Test("every block is drawn at the height the page breaks were computed with", arguments: [false, true])
    func measuredHeightsMatchDrawing(vatRegistered: Bool) throws {
        let layout = try layout(Self.invoice(lines: 12, vatRegistered: vatRegistered))
        for block in layout.content.blocks {
            // Measured a second way: AppKit's fitting size of the same view.
            let host = NSHostingView(rootView: InvoiceBlockView(block: block, content: layout.content))
            let fitting = host.fittingSize.height
            #expect(abs(fitting - layout.height(of: block)) < 0.5,
                    "\(block): laid out at \(layout.height(of: block)) pt, draws at \(fitting) pt")
        }
        // A wrapped row really is taller than a one-line row, unlike the fixed 24 pt of 1.x.
        #expect(layout.height(of: .row(0)) > layout.height(of: .row(1)) + 8)
    }

    @Test("every page's body fits between its header and its footer or slip", arguments: [1, 12, 30, 80])
    func bodiesFit(lines: Int) throws {
        let layout = try layout(Self.invoice(lines: lines))
        for page in layout.pages {
            let room = InvoiceMetrics.bodyCapacity(isFirstPage: page.isFirst, carriesQRBill: page.carriesQRBill)
            #expect(layout.bodyHeight(of: page) <= room + 0.01, "page \(page.index + 1) of \(lines) lines overflows")
        }
        #expect(layout.pages.flatMap(\.rowIndices) == Array(0..<lines))
        #expect(layout.pages.last?.carriesQRBill == true)
    }

    @Test("the PDF has one A4 page per layout page, and the slip's code decodes to the payload")
    func pdf() throws {
        let layout = try layout(Self.invoice(lines: 30))
        let data = try InvoicePDFRenderer.render(layout).get()
        let document = try #require(PDFDocument(data: data))
        #expect(document.pageCount == layout.pages.count)
        #expect(layout.pages.count > 1)

        for index in 0..<document.pageCount {
            let bounds = try #require(document.page(at: index)).bounds(for: .mediaBox)
            #expect(abs(bounds.width - 595.28) < 0.01 && abs(bounds.height - 841.89) < 0.01)
        }
        let attributes = document.documentAttributes ?? [:]
        #expect(attributes[PDFDocumentAttribute.titleAttribute] as? String == "Rechnung RE-2026-015")
        #expect(attributes[PDFDocumentAttribute.authorAttribute] as? String == "Mango Studio")

        let last = try #require(document.page(at: document.pageCount - 1))
        let image = try #require(Self.rasterize(last, scale: 3))
        #expect(QRTestSupport.decode(image).map(\.text) == [layout.payload.text])
    }

    @Test("an invoice page stays black on white in dark mode")
    func staysLight() throws {
        let layout = try layout(Self.invoice(lines: 3))
        let view = InvoiceView(layout: layout, page: layout.pages[0]).environment(\.colorScheme, .dark)
        let image = try #require(QRTestSupport.render(view, scale: 1))
        let corner = QRTestSupport.pixel(image, x: 5, y: 5)
        #expect(corner.red > 250 && corner.green > 250 && corner.blue > 250)
    }

    @Test("an invoice whose QR-bill cannot be built is not rendered")
    func refusesWithoutQRBill() {
        var draft = Self.invoice(lines: 2)
        draft.issuer.iban = ""
        #expect(InvoicePDFRenderer.render(draft) == .failure(.qrBill(.missingIBAN)))
    }

    static func rasterize(_ page: PDFPage, scale: CGFloat) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let width = Int(bounds.width * scale), height = Int(bounds.height * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: context)
        return context.makeImage()
    }
}

// MARK: - Content

@Suite("Invoice content")
struct InvoiceContentTests {

    private func strings(_ content: InvoiceContent) -> [String] {
        var all = [content.issuerName, content.senderLine, content.title, content.introduction,
                   content.paymentTerms, content.closing, content.footer, content.total.label, content.total.amount]
        all += content.issuerDetails + content.recipientLines
        all += content.details.flatMap { [$0.label, $0.value] }
        all += ([content.header] + content.rows).flatMap {
            [$0.position, $0.description, $0.quantity, $0.unit, $0.unitPrice, $0.vatRate, $0.amount]
        }
        all += content.subtotalLines.flatMap { [$0.label, $0.amount] }
        if let note = content.vatNote { all.append(note) }
        return all
    }

    @Test("without a VAT registration nothing mentions VAT unless the note is chosen")
    func noVATWording() {
        var draft = InvoiceRenderingTests.invoice(lines: 3)
        draft.isVATExempt = false
        let content = InvoiceContent(draft: draft)
        #expect(!content.showsVATColumn)
        #expect(content.subtotalLines.isEmpty)
        #expect(content.vatNote == nil)
        for text in strings(content) {
            #expect(!text.contains("MWST") && !text.contains("VAT"), "\"\(text)\" mentions VAT")
        }

        draft.isVATExempt = true
        #expect(InvoiceContent(draft: draft).vatNote == "Nicht MWST-pflichtig (Art. 10 Abs. 2 MWSTG).")
    }

    @Test("a VAT-registered invoice shows the rate per line, VAT per rate and the VAT number")
    func vatRegistered() {
        var draft = InvoiceRenderingTests.invoice(lines: 2, vatRegistered: true)
        draft.lineItems.append(InvoiceLineItem(description: "Buch", quantity: 1, unitPrice: 48, vatRate: 2.6))
        let content = InvoiceContent(draft: draft)

        #expect(content.showsVATColumn)
        #expect(content.header.vatRate == "MWST")
        #expect(content.rows.last?.vatRate == "2.6 %")
        #expect(content.subtotalLines.map(\.label)
                == ["Zwischentotal", "MWST 8.1 % auf \(SwissFormat.amount(draft.vatBreakdown[0].base))",
                    "MWST 2.6 % auf 48.00"])
        #expect(content.total.amount == SwissFormat.amount(draft.total))
        #expect(content.issuerDetails.last == "MWST-Nr. CHE-123.456.788 MWST")
        #expect(content.vatNote == nil, "a registered issuer never prints the exemption note")
    }

    @Test("the service date is printed only when it differs from the invoice date")
    func serviceDate() throws {
        var draft = InvoiceRenderingTests.invoice(lines: 1)
        let labels = { InvoiceContent(draft: draft).details.map(\.label) }
        #expect(labels() == ["Rechnungsdatum", "Zahlbar bis", "Zahlungsfrist"])

        draft.servicePeriodStart = draft.invoiceDate
        #expect(labels() == ["Rechnungsdatum", "Zahlbar bis", "Zahlungsfrist"])

        let calendar = FiscalCalendar.calendar
        let start: Date = try #require(calendar.date(byAdding: .day, value: -20, to: draft.invoiceDate))
        draft.servicePeriodStart = start
        #expect(labels() == ["Rechnungsdatum", "Leistungsdatum", "Zahlbar bis", "Zahlungsfrist"])

        let end: Date = try #require(calendar.date(byAdding: .day, value: -1, to: draft.invoiceDate))
        draft.servicePeriodEnd = end
        let period = InvoiceContent(draft: draft).details[1]
        #expect(period.label == "Leistungszeitraum")
        #expect(period.value == "\(SwissFormat.date(start)) – \(SwissFormat.date(end))")
    }

    @Test("amounts are in Swiss format, prices keep up to four decimals")
    func numbers() {
        #expect(InvoiceContent.unitPrice(1_250) == "1’250.00")
        #expect(InvoiceContent.unitPrice(0.125) == "0.125")
        #expect(InvoiceContent.unitPrice(2.35) == "2.35")
        var draft = InvoiceRenderingTests.invoice(lines: 1)
        draft.lineItems = [InvoiceLineItem(description: "Studio", quantity: 2.5, unit: "Tag", unitPrice: 1_400)]
        let row = InvoiceContent(draft: draft).rows[0]
        #expect([row.position, row.quantity, row.unit, row.unitPrice, row.amount] == ["1", "2.5", "Tag", "1’400.00", "3’500.00"])
    }

    @Test("the letterhead shows the firm with the owner, the recipient sits in the window")
    func letterhead() {
        let content = InvoiceContent(draft: InvoiceRenderingTests.invoice(lines: 1))
        #expect(content.issuerName == "Mango Studio")
        #expect(content.issuerSubtitle == "Luc Muster")
        #expect(content.issuerDetails == ["Musterweg 2", "8000 Zürich", "UID CHE-123.456.788"])
        #expect(content.senderLine == "Mango Studio · Musterweg 2 · 8000 Zürich")
        #expect(content.recipientLines == ["Simon Muster", "Musterstrasse 1", "8000 Seldwyla"])
        #expect(content.title == "Rechnung RE-2026-015")
        #expect(content.footer == "Mango Studio · Musterweg 2, 8000 Zürich · IBAN CH44 3199 9123 0008 8901 2")
    }

    @Test("empty rows of the form are not printed")
    func blankRows() {
        var draft = InvoiceRenderingTests.invoice(lines: 2)
        draft.lineItems.insert(InvoiceLineItem(), at: 1)
        #expect(InvoiceContent(draft: draft).rows.map(\.description) == ["Position 1: a longer description that wraps onto a second and possibly a third line of the table", "Position 2"])
        #expect(InvoiceContent(draft: draft).rows.map(\.position) == ["1", "2"])
    }

    @Test("an English invoice is English throughout")
    func english() {
        let content = InvoiceContent(draft: InvoiceRenderingTests.invoice(lines: 1, language: "en"))
        #expect(content.title == "Invoice RE-2026-015")
        #expect(content.header.description == "Description")
        #expect(content.total.label == "Total CHF")
        #expect(content.vatNote == "Not liable for Swiss VAT (Art. 10 para. 2 VAT Act).")
    }
}
