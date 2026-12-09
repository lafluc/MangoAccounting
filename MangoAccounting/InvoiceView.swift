// InvoiceView.swift
//
// The printed invoice: what it says (`InvoiceContent`), how it is laid out on
// A4 pages (`InvoiceLayout`), how a page is drawn (`InvoiceView`) and how the
// pages become a PDF (`InvoicePDFRenderer`).
//
// A Swiss business letter: letterhead at the top, the recipient placed for the
// window of a window envelope (window on the right), title and dates beside
// it, the line items with amounts in Swiss format, totals, terms, and the
// QR-bill at the foot of the last page. All text is in the invoice's own
// language (`InvoiceL10n`), drawn in Helvetica black on white whatever the
// app's appearance. Without a VAT registration nothing on the invoice
// mentions VAT except the optional "not VAT-registered" note (Art. 27 MWSTG).

import CoreText
import SwiftUI

// MARK: - Content

/// Everything printed on an invoice, as text in the invoice's language.
struct InvoiceContent {

    struct DetailItem: Hashable {
        let label: String
        let value: String
    }

    /// One row of the line-item table (also used for the column headings).
    struct Row: Hashable {
        let position: String
        let description: String
        let quantity: String
        let unit: String
        let unitPrice: String
        /// Only filled when the VAT column is printed.
        let vatRate: String
        let amount: String
    }

    struct TotalLine: Hashable {
        let label: String
        let amount: String
    }

    let l10n: InvoiceL10n
    let currency = "CHF"

    /// The business as it appears: the firm name if set, else the owner.
    let issuerName: String
    /// The owner's name under the firm name; nil without a firm name.
    let issuerSubtitle: String?
    /// Address, contact and registration lines of the letterhead.
    let issuerDetails: [String]
    /// The one-line return address above the recipient, then shorter forms
    /// of it for a business whose full line is too wide for the window.
    let senderLines: [String]
    let recipientName: String
    /// Street and postal line of the recipient.
    let recipientAddress: [String]
    let title: String
    let details: [DetailItem]
    let introduction: String
    let showsVATColumn: Bool
    let header: Row
    let rows: [Row]
    let columns: InvoiceColumns
    /// Subtotal and VAT per rate; empty unless VAT-registered.
    let subtotalLines: [TotalLine]
    let total: TotalLine
    let vatNote: String?
    let paymentTerms: String
    let closing: String
    /// Business and bank account at the foot of pages without the QR-bill,
    /// then shorter forms of it for when the full line is too wide.
    let footerLines: [String]

    /// The full return address.
    var senderLine: String { senderLines[0] }
    /// Name, street and postal line of the recipient, without empty lines.
    var recipientLines: [String] { ([recipientName] + recipientAddress).filter { !$0.isEmpty } }
    /// The full footer line.
    var footer: String { footerLines[0] }

    init(draft: InvoiceDraft) {
        let l10n = InvoiceL10n(code: draft.language)
        self.l10n = l10n
        let issuer = draft.issuer

        issuerName = Self.trimmed(issuer.displayName)
        let owner = Self.trimmed(issuer.name)
        issuerSubtitle = owner.isEmpty || owner == issuerName ? nil : owner

        var letterhead = issuer.address.addressLines
        if !Self.trimmed(issuer.phone).isEmpty {
            letterhead.append("\(l10n.phoneLabel) \(Self.trimmed(issuer.phone))")
        }
        let online = [issuer.email, issuer.website].map(Self.trimmed).filter { !$0.isEmpty }
        if !online.isEmpty { letterhead.append(online.joined(separator: " · ")) }
        if let registration = Self.registrationLine(draft: draft, l10n: l10n) {
            letterhead.append(registration)
        }
        issuerDetails = letterhead

        let postalLine = issuer.address.postalLine
        senderLines = Self.variants([
            [issuerName, issuer.address.streetLine, postalLine],
            [issuerName, postalLine],
        ])
        recipientName = Self.trimmed(draft.client.name)
        recipientAddress = draft.client.addressLines
        title = l10n.title(number: draft.number)

        var items = [DetailItem(label: l10n.invoiceDate, value: SwissFormat.date(draft.invoiceDate))]
        if let service = Self.serviceItem(draft: draft, l10n: l10n) { items.append(service) }
        items.append(DetailItem(label: l10n.dueDate, value: SwissFormat.date(draft.dueDate)))
        items.append(DetailItem(label: l10n.paymentTerm, value: l10n.termDays(draft.paymentTermDays)))
        details = items

        introduction = Self.trimmed(draft.introText)
        showsVATColumn = draft.vatRegistered
        header = Row(
            position: l10n.positionHeader,
            description: l10n.descriptionHeader,
            quantity: l10n.quantityHeader,
            unit: l10n.unitHeader,
            unitPrice: l10n.unitPriceHeader,
            vatRate: draft.vatRegistered ? l10n.vatRateHeader : "",
            amount: l10n.amountHeader(currency: currency)
        )
        rows = Self.printedItems(of: draft).enumerated().map { offset, item in
            Row(
                position: String(offset + 1),
                description: Self.trimmed(item.description),
                quantity: SwissFormat.decimal(item.quantity, maxFractionDigits: 3),
                unit: Self.trimmed(item.unit),
                unitPrice: Self.unitPrice(item.unitPrice),
                vatRate: draft.vatRegistered ? SwissFormat.percent(item.vatRate ?? 0) : "",
                amount: SwissFormat.amount(item.amount)
            )
        }
        columns = InvoiceColumns(showsVATRate: draft.vatRegistered, unitHeader: header.unit, units: rows.map(\.unit))

        if draft.vatRegistered {
            subtotalLines = [TotalLine(label: l10n.subtotal, amount: SwissFormat.amount(draft.subtotal))]
                + draft.vatBreakdown.map { line in
                    TotalLine(
                        label: l10n.vatLine(rate: SwissFormat.percent(line.rate), base: SwissFormat.amount(line.base)),
                        amount: SwissFormat.amount(line.vat)
                    )
                }
        } else {
            subtotalLines = []
        }
        total = TotalLine(label: l10n.total(currency: currency), amount: SwissFormat.amount(draft.total))
        vatNote = draft.showsNotVATRegisteredNote ? l10n.notVATRegistered : nil
        paymentTerms = l10n.paymentTerms(days: draft.paymentTermDays, dueDate: draft.dueDate)
        closing = Self.trimmed(draft.customMessage)

        // A QR-IBAN is used only for payments with a QR reference (SIX IG
        // v2.4, 2.8), so it is not offered for a plain transfer; the QR-bill
        // carries it together with its reference.
        let account = IBANTools.normalize(issuer.iban)
        let printsAccount = !account.isEmpty && !IBANTools.isQRIBAN(account)
        let accountText = printsAccount ? "IBAN \(IBANTools.formatted(account))" : ""
        footerLines = Self.variants([
            [issuerName, issuer.address.addressLines.joined(separator: ", "), accountText],
            [issuerName, accountText],
            [issuerName],
        ])
    }

    /// The line items that are printed: a line with neither a description nor
    /// an amount is an unused row of the form, not a billable line.
    static func printedItems(of draft: InvoiceDraft) -> [InvoiceLineItem] {
        draft.lineItems.filter(isPrinted)
    }

    static func isPrinted(_ item: InvoiceLineItem) -> Bool {
        !(trimmed(item.description).isEmpty && item.amount == 0)
    }

    /// Each list of parts joined with " · ", leaving out empty parts and
    /// repeated results; never empty.
    private static func variants(_ candidates: [[String]]) -> [String] {
        var result: [String] = []
        for parts in candidates {
            let line = parts.map(trimmed).filter { !$0.isEmpty }.joined(separator: " · ")
            if !result.contains(line) { result.append(line) }
        }
        return result.isEmpty ? [""] : result
    }

    /// The body blocks this invoice has, in order.
    var blocks: [InvoiceBlock] {
        var blocks: [InvoiceBlock] = []
        if !introduction.isEmpty { blocks.append(.introduction) }
        if !rows.isEmpty { blocks.append(.tableHeader) }
        blocks += rows.indices.map(InvoiceBlock.row)
        blocks.append(.totals)
        if vatNote != nil { blocks.append(.vatNote) }
        blocks.append(.paymentTerms)
        if !closing.isEmpty { blocks.append(.closing) }
        return blocks
    }

    /// "Rechnung RE-20261122 · Seite 2 von 3".
    func continuationTitle(for page: InvoicePage, showsPageNumber: Bool) -> String {
        showsPageNumber ? "\(title) · \(l10n.page(page.index + 1, of: page.count))" : title
    }

    // MARK: Formatting

    /// "120.00"; a price with more than two decimals keeps up to four
    /// ("0.125"), so the printed price times the quantity gives the amount.
    static func unitPrice(_ value: Double) -> String {
        let cents = value * 100
        if abs(cents - cents.rounded()) < 0.000_001 {
            return SwissFormat.amount(value)
        }
        return SwissFormat.decimal(value, maxFractionDigits: 4)
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "MWST-Nr. CHE-123.456.789 MWST" for a VAT-registered invoice (MWSTG
    /// Art. 26 Abs. 2 lit. a), otherwise "UID CHE-123.456.789" if there is one.
    private static func registrationLine(draft: InvoiceDraft, l10n: InvoiceL10n) -> String? {
        let issuer = draft.issuer
        if draft.vatRegistered {
            let number = trimmed(issuer.vatNumber).isEmpty ? trimmed(issuer.uid) : trimmed(issuer.vatNumber)
            guard !number.isEmpty else { return nil }
            let printed = UIDTools.vatFormatted(number, language: l10n.language.rawValue) ?? number
            return "\(l10n.vatNumberLabel) \(printed)"
        }
        let uid = trimmed(issuer.uid)
        guard !uid.isEmpty else { return nil }
        return "\(l10n.uidLabel) \(UIDTools.formatted(uid) ?? uid)"
    }

    /// Date or period of the service, printed only when it differs from the
    /// invoice date (MWSTG Art. 26 Abs. 2 lit. c).
    private static func serviceItem(draft: InvoiceDraft, l10n: InvoiceL10n) -> DetailItem? {
        guard let start = draft.servicePeriodStart else { return nil }
        let calendar = FiscalCalendar.calendar
        if let end = draft.servicePeriodEnd, !calendar.isDate(start, inSameDayAs: end) {
            return DetailItem(label: l10n.servicePeriod, value: l10n.period(from: start, to: end))
        }
        guard !calendar.isDate(start, inSameDayAs: draft.invoiceDate) else { return nil }
        return DetailItem(label: l10n.serviceDate, value: SwissFormat.date(start))
    }
}

// MARK: - Layout

/// Why an invoice could not be rendered.
enum InvoiceRenderError: Error, Equatable {
    case qrBill(QRBillError)
    /// Core Image produced no QR code for the payload.
    case qrCodeUnavailable
    case pdfUnavailable
}

/// An invoice laid out on pages, with every body block measured.
@MainActor
struct InvoiceLayout {
    let draft: InvoiceDraft
    let content: InvoiceContent
    let payload: QRBillPayload
    let matrix: QRCodeMatrix
    /// Measured height of every body block of the invoice.
    let heights: [InvoiceBlock: CGFloat]
    let pages: [InvoicePage]

    init(draft: InvoiceDraft, payload: QRBillPayload, matrix: QRCodeMatrix) {
        self.draft = draft
        self.payload = payload
        self.matrix = matrix
        let content = InvoiceContent(draft: draft)
        self.content = content

        var heights: [InvoiceBlock: CGFloat] = [:]
        for block in content.blocks {
            heights[block] = Self.measuredHeight(of: InvoiceBlockView(block: block, content: content))
        }
        // Measured even without rows: a continuation page may need one.
        if heights[.tableHeader] == nil {
            heights[.tableHeader] = Self.measuredHeight(of: InvoiceBlockView(block: .tableHeader, content: content))
        }
        self.heights = heights

        let blocks = content.blocks
        let lastRow = content.rows.indices.last
        let items = blocks.map { block -> InvoicePagination.Item in
            let keep: Bool
            switch block {
            // The introduction stays with the start of the table, the header
            // with its first row, and the last two rows with the totals, so the
            // last page never starts with one carried-over row.
            case .introduction, .tableHeader: keep = true
            case .row(let index): keep = lastRow.map { index >= $0 - 1 } ?? false
            // The VAT note belongs under the total.
            case .totals: keep = content.vatNote != nil
            default: keep = false
            }
            return InvoicePagination.Item(block: block, height: heights[block] ?? 0, keepWithNext: keep)
        }
        pages = InvoicePagination.paginate(
            items,
            tableHeaderHeight: heights[.tableHeader] ?? 0,
            capacity: .a4
        )
    }

    /// The layout of an invoice whose QR-bill can be built.
    static func make(for draft: InvoiceDraft) -> Result<InvoiceLayout, InvoiceRenderError> {
        switch SwissQRBuilder.payload(for: draft) {
        case .failure(let error):
            return .failure(.qrBill(error))
        case .success(let payload):
            guard let matrix = QRCodeMatrix(text: payload.text) else { return .failure(.qrCodeUnavailable) }
            return .success(InvoiceLayout(draft: draft, payload: payload, matrix: matrix))
        }
    }

    func height(of block: InvoiceBlock) -> CGFloat {
        heights[block] ?? 0
    }

    /// The height SwiftUI gives `view` at the content width — measured with
    /// the renderer that later draws it, so the two cannot disagree.
    static func measuredHeight<V: View>(of view: V) -> CGFloat {
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: InvoiceMetrics.contentWidth, height: nil)
        var height: CGFloat = 0
        renderer.render { size, _ in height = size.height }
        return height
    }
}

// MARK: - Rendering to PDF

@MainActor
enum InvoicePDFRenderer {

    /// The invoice as a PDF, one A4 page per layout page.
    static func render(_ draft: InvoiceDraft) -> Result<Data, InvoiceRenderError> {
        switch InvoiceLayout.make(for: draft) {
        case .failure(let error): return .failure(error)
        case .success(let layout): return render(layout)
        }
    }

    static func render(_ layout: InvoiceLayout) -> Result<Data, InvoiceRenderError> {
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: InvoiceMetrics.pageSize)
        let info = [
            kCGPDFContextTitle as String: layout.content.title,
            kCGPDFContextAuthor as String: layout.content.issuerName,
            kCGPDFContextCreator as String: "MangoAccounting",
        ] as CFDictionary
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, info)
        else { return .failure(.pdfUnavailable) }

        for page in layout.pages {
            let renderer = ImageRenderer(content: InvoiceView(layout: layout, page: page))
            renderer.proposedSize = ProposedViewSize(InvoiceMetrics.pageSize)
            context.beginPDFPage(nil)
            renderer.render { _, draw in draw(context) }
            context.endPDFPage()
        }
        context.closePDF()
        return .success(data as Data)
    }
}

// MARK: - Page

/// Type and colours of the printed invoice.
enum InvoiceType {
    static func font(_ size: CGFloat, bold: Bool = false) -> Font {
        QRBillFont.helvetica(size, bold: bold)
    }

    static let ink = Color.black
    static let secondaryInk = Color(white: 0.32)
    static let hairline = Color(white: 0.75)

    /// Body text: 10 pt with 4 pt between lines.
    static let paragraphSize: CGFloat = 10
    static let paragraphFont = font(paragraphSize)
    static let paragraphSpacing: CGFloat = 4
    /// Line items: 9 pt with 3 pt between lines.
    static let tableSize: CGFloat = 9
    static let tableFont = font(tableSize)
    static let tableHeaderSize: CGFloat = 8
    static let tableHeaderFont = font(tableHeaderSize, bold: true)
    static let tableLineSpacing: CGFloat = 3
    /// The recipient in the envelope window: 10 pt, 3 pt between lines.
    static let recipientSize: CGFloat = 10
    static let recipientLineSpacing: CGFloat = 3
    /// The title "Rechnung RE-…": 16 pt bold.
    static let titleSize: CGFloat = 16
    /// The letterhead: the name 14 pt bold, the owner under it 9 pt, the
    /// address and contact lines 8 pt.
    static let letterheadNameSize: CGFloat = 14
    static let letterheadSubtitleSize: CGFloat = 9
    static let letterheadDetailSize: CGFloat = 8
}

/// How much of a text fits where the invoice prints it. The page is drawn
/// with these limits, and the form checks texts with the same measurements,
/// so it can warn before the PDF cuts a text off with "…".
enum InvoiceTextFit {

    /// Lines of a line item's description. With 12 pt per line a row stays
    /// well under a page, so the pagination can always place it.
    static let descriptionLineLimit = 30
    /// Lines of the introduction and of the closing text.
    static let paragraphLineLimit = 20
    /// Lines of the title, which carries the invoice number.
    static let titleLineLimit = 2
    /// Lines of the client's name in the envelope window, and of its street
    /// and postal line. The window holds them all (see `InvoiceAddressWindow`).
    static let recipientNameLineLimit = 3
    static let recipientAddressLineLimit = 2
    /// Lines of the issuer's name in the letterhead.
    static let letterheadNameLineLimit = 2
    /// One line of fixed width (a table cell, the return address, the
    /// footer) shrinks its text to this scale at most before cutting it off.
    static let cellMinimumScale: CGFloat = 0.8

    /// Typographic width of `text` on one line, in Helvetica.
    static func width(of text: String, size: CGFloat, bold: Bool = false) -> CGFloat {
        QRBillText.width(of: text, size: size, bold: bold)
    }

    /// The number of lines Core Text breaks `text` into at `width`, in
    /// Helvetica; line breaks in the text start new lines. 0 for no text.
    static func lineCount(of text: String, size: CGFloat, width: CGFloat, bold: Bool = false) -> Int {
        guard !text.isEmpty else { return 0 }
        let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
        let attributed = NSAttributedString(
            string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
        )
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 1_000_000), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        return CFArrayGetCount(CTFrameGetLines(frame))
    }

    /// Whether `text` fits in `lineLimit` lines at `width`.
    static func fits(_ text: String, size: CGFloat, width: CGFloat, lineLimit: Int, bold: Bool = false) -> Bool {
        lineCount(of: text, size: size, width: width, bold: bold) <= lineLimit
    }

    /// Room kept free at the end of a cell, so a rounding difference between
    /// this measurement and the drawing never cuts a text that just fits.
    private static let cellMargin: CGFloat = 1

    /// The scale a one-line cell of `width` draws `text` at: 1 when it fits,
    /// else just small enough to fit, but not below `cellMinimumScale`.
    static func cellScale(of text: String, size: CGFloat, width: CGFloat, bold: Bool = false) -> CGFloat {
        let natural = self.width(of: text, size: size, bold: bold)
        let room = width - cellMargin
        guard natural > room, natural > 0 else { return 1 }
        return max(room / natural, cellMinimumScale)
    }

    /// Whether `text` fits a one-line cell of `width`, shrunk as far as
    /// `cellMinimumScale` allows.
    static func fitsCell(_ text: String, size: CGFloat, width: CGFloat, bold: Bool = false) -> Bool {
        self.width(of: text, size: size, bold: bold) * cellMinimumScale <= width - cellMargin
    }

    /// Whether `text` fits one line of `width` without shrinking; longer text
    /// is cut off with "…".
    static func fitsLine(_ text: String, size: CGFloat, width: CGFloat, bold: Bool = false) -> Bool {
        self.width(of: text, size: size, bold: bold) <= width - cellMargin
    }

    /// Whether the letterhead prints `content` whole: the issuer's name in
    /// `letterheadNameLineLimit` lines, the owner's name under it and each
    /// contact line in one line, at the sizes and widths the page is drawn with.
    static func letterheadFits(_ content: InvoiceContent) -> Bool {
        let nameWidth = InvoiceMetrics.letterheadNameWidth
        guard fits(content.issuerName, size: InvoiceType.letterheadNameSize, width: nameWidth,
                   lineLimit: letterheadNameLineLimit, bold: true) else { return false }
        if let subtitle = content.issuerSubtitle,
           !fitsLine(subtitle, size: InvoiceType.letterheadSubtitleSize, width: nameWidth) { return false }
        return content.issuerDetails.allSatisfy {
            fitsLine($0, size: InvoiceType.letterheadDetailSize, width: InvoiceMetrics.letterheadDetailsWidth)
        }
    }

    /// Height of Helvetica's ascender at `size`.
    static func ascent(size: CGFloat, bold: Bool = false) -> CGFloat {
        CTFontGetAscent(CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil))
    }
}

/// Column widths of the line-item table, the same on every page.
struct InvoiceColumns: Hashable {
    let showsVATRate: Bool
    /// As wide as the heading and the widest unit, within
    /// `InvoiceMetrics.unitWidthRange`; a wider unit is shrunk to fit.
    let unit: CGFloat

    var description: CGFloat {
        InvoiceMetrics.descriptionWidth(showsVATColumn: showsVATRate, unitWidth: unit)
    }

    init(showsVATRate: Bool, unitHeader: String, units: [String]) {
        self.showsVATRate = showsVATRate
        let widths = units.map { InvoiceTextFit.width(of: $0, size: InvoiceType.tableSize) }
            + [InvoiceTextFit.width(of: unitHeader, size: InvoiceType.tableHeaderSize, bold: true)]
        // One point of room, so rounding in the drawing never cuts a unit
        // that measured exactly as wide as the column.
        let needed = ((widths.max() ?? 0) + 1).rounded(.up)
        let range = InvoiceMetrics.unitWidthRange
        unit = min(max(needed, range.lowerBound), range.upperBound)
    }
}

/// One A4 page of an invoice.
struct InvoiceView: View {
    let layout: InvoiceLayout
    let page: InvoicePage

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.white

            if page.isFirst {
                InvoiceFirstPageHeader(content: layout.content)
            } else {
                InvoiceContinuationHeader(
                    content: layout.content,
                    title: layout.content.continuationTitle(for: page, showsPageNumber: page.carriesQRBill)
                )
                .offset(x: InvoiceMetrics.marginLeft, y: InvoiceMetrics.marginTop)
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(page.blocks, id: \.self) { block in
                    InvoiceBlockView(block: block, content: layout.content)
                        .frame(height: layout.height(of: block), alignment: .top)
                }
            }
            .offset(x: InvoiceMetrics.marginLeft, y: InvoiceMetrics.bodyTop(isFirstPage: page.isFirst))

            if page.carriesQRBill {
                Text(verbatim: layout.content.l10n.separateBeforePayingIn)
                    .font(InvoiceType.font(7))
                    .frame(width: InvoiceMetrics.pageSize.width, height: InvoiceMetrics.slipCaptionHeight)
                    .offset(y: InvoiceMetrics.slipAreaTop)
                QRBillView(payload: layout.payload, l10n: layout.content.l10n, matrix: layout.matrix)
                    .offset(y: InvoiceMetrics.slipTop)
            } else {
                InvoiceFooter(content: layout.content, page: page)
                    .offset(x: InvoiceMetrics.marginLeft, y: InvoiceMetrics.footerTop)
            }
        }
        .frame(width: InvoiceMetrics.pageSize.width, height: InvoiceMetrics.pageSize.height, alignment: .topLeading)
        .foregroundStyle(InvoiceType.ink)
        // The page is paper: light whatever the app's appearance.
        .environment(\.colorScheme, .light)
    }
}

/// Letterhead, title with dates, and the recipient in the envelope window.
struct InvoiceFirstPageHeader: View {
    let content: InvoiceContent

    var body: some View {
        ZStack(alignment: .topLeading) {
            letterhead
                .offset(x: InvoiceMetrics.marginLeft, y: InvoiceMetrics.marginTop)
            InvoiceTitleBlock(content: content)
                .offset(x: InvoiceMetrics.detailsOrigin.x, y: InvoiceMetrics.detailsOrigin.y)
            InvoiceAddressWindow(content: content)
                .offset(x: InvoiceMetrics.windowOrigin.x, y: InvoiceMetrics.windowOrigin.y)
        }
    }

    private var letterhead: some View {
        HStack(alignment: .top, spacing: InvoiceMetrics.letterheadGap) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: content.issuerName)
                    .font(InvoiceType.font(InvoiceType.letterheadNameSize, bold: true))
                    .lineLimit(InvoiceTextFit.letterheadNameLineLimit)
                if let subtitle = content.issuerSubtitle {
                    Text(verbatim: subtitle)
                        .font(InvoiceType.font(InvoiceType.letterheadSubtitleSize))
                        .foregroundStyle(InvoiceType.secondaryInk)
                        .lineLimit(1)
                }
            }
            .frame(width: InvoiceMetrics.letterheadNameWidth, alignment: .topLeading)
            VStack(alignment: .trailing, spacing: 3) {
                ForEach(Array(content.issuerDetails.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line).lineLimit(1)
                }
            }
            .frame(width: InvoiceMetrics.letterheadDetailsWidth, alignment: .topTrailing)
            .font(InvoiceType.font(InvoiceType.letterheadDetailSize))
            .foregroundStyle(InvoiceType.secondaryInk)
            .multilineTextAlignment(.trailing)
        }
        .frame(width: InvoiceMetrics.contentWidth, alignment: .topLeading)
    }
}

/// Title and dates, left of the envelope window.
struct InvoiceTitleBlock: View {
    let content: InvoiceContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: content.title)
                .font(InvoiceType.font(InvoiceType.titleSize, bold: true))
                .lineLimit(InvoiceTextFit.titleLineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 10)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                ForEach(content.details, id: \.self) { item in
                    GridRow {
                        Text(verbatim: item.label)
                            .foregroundStyle(InvoiceType.secondaryInk)
                        Text(verbatim: item.value)
                            .monospacedDigit()
                    }
                    .lineLimit(1)
                }
            }
            .font(InvoiceType.font(9))
        }
        .frame(width: InvoiceMetrics.detailsWidth, alignment: .leading)
    }
}

/// The return address and the recipient, placed for the window of a window
/// envelope. A long name takes up to three lines, a long street or postal
/// line two, so the address is printed whole; even then the block ends well
/// above the body of the letter (tested in `InvoiceLayoutTests`).
struct InvoiceAddressWindow: View {
    let content: InvoiceContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            sender
                .font(InvoiceType.font(7))
                .foregroundStyle(InvoiceType.secondaryInk)
                .padding(.bottom, 2)
            Rectangle()
                .fill(InvoiceType.hairline)
                .frame(height: 0.5)
                .padding(.bottom, 6)
            VStack(alignment: .leading, spacing: InvoiceType.recipientLineSpacing) {
                if !content.recipientName.isEmpty {
                    recipientLine(content.recipientName, lineLimit: InvoiceTextFit.recipientNameLineLimit)
                }
                ForEach(Array(content.recipientAddress.enumerated()), id: \.offset) { _, line in
                    recipientLine(line, lineLimit: InvoiceTextFit.recipientAddressLineLimit)
                }
            }
            .font(InvoiceType.font(InvoiceType.recipientSize))
        }
        .frame(width: InvoiceMetrics.windowWidth, alignment: .leading)
    }

    /// The full return address if it fits on one line, else a shorter form,
    /// shrunk a little if even that is too wide.
    private var sender: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(content.senderLines, id: \.self) { line in
                Text(verbatim: line).lineLimit(1)
            }
            Text(verbatim: content.senderLines[content.senderLines.count - 1])
                .lineLimit(1)
                .minimumScaleFactor(InvoiceTextFit.cellMinimumScale)
        }
    }

    /// A line of the address; when it wraps, its lines are as far apart as
    /// the address lines.
    private func recipientLine(_ text: String, lineLimit: Int) -> some View {
        Text(verbatim: text)
            .lineSpacing(InvoiceType.recipientLineSpacing)
            .lineLimit(lineLimit)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Business, document title and (on the QR-bill page) page number.
struct InvoiceContinuationHeader: View {
    let content: InvoiceContent
    let title: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: content.issuerName)
                .font(InvoiceType.font(9, bold: true))
                .lineLimit(1)
            Spacer(minLength: 12)
            Text(verbatim: title)
                .font(InvoiceType.font(8))
                .foregroundStyle(InvoiceType.secondaryInk)
                .lineLimit(1)
        }
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) {
            Rectangle().fill(InvoiceType.hairline).frame(height: 0.5)
        }
        .frame(width: InvoiceMetrics.contentWidth)
    }
}

/// Business, bank account and page number at the foot of a page.
struct InvoiceFooter: View {
    let content: InvoiceContent
    let page: InvoicePage

    var body: some View {
        VStack(spacing: 5) {
            Rectangle().fill(InvoiceType.hairline).frame(height: 0.5)
            HStack(alignment: .firstTextBaseline) {
                // The whole line if it fits, else without the address, else
                // the name alone.
                ViewThatFits(in: .horizontal) {
                    ForEach(content.footerLines, id: \.self) { line in
                        Text(verbatim: line).lineLimit(1)
                    }
                    Text(verbatim: content.footerLines[content.footerLines.count - 1])
                        .lineLimit(1)
                        .minimumScaleFactor(InvoiceTextFit.cellMinimumScale)
                }
                Spacer(minLength: 12)
                Text(verbatim: content.l10n.page(page.index + 1, of: page.count))
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(InvoiceType.font(7))
            .foregroundStyle(InvoiceType.secondaryInk)
        }
        .frame(width: InvoiceMetrics.contentWidth, height: InvoiceMetrics.footerHeight, alignment: .top)
    }
}

// MARK: - Body blocks

/// One body block at its natural height and the content width. Drawn on the
/// page in a frame of the height measured from this very view.
struct InvoiceBlockView: View {
    let block: InvoiceBlock
    let content: InvoiceContent

    var body: some View {
        Group {
            switch block {
            case .introduction:
                paragraph(content.introduction)
                    .padding(.bottom, 14)
            case .tableHeader:
                InvoiceTableRow(row: content.header, isHeader: true, columns: content.columns)
            case .row(let index):
                InvoiceTableRow(row: content.rows[index], isHeader: false, columns: content.columns)
            case .totals:
                InvoiceTotals(content: content)
            case .vatNote:
                Text(verbatim: content.vatNote ?? "")
                    .font(InvoiceType.font(8))
                    .foregroundStyle(InvoiceType.secondaryInk)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, 8)
            case .paymentTerms:
                paragraph(content.paymentTerms)
                    .padding(.top, 16)
            case .closing:
                paragraph(content.closing)
                    .padding(.top, 10)
            }
        }
        .frame(width: InvoiceMetrics.contentWidth, alignment: .topLeading)
    }

    private func paragraph(_ text: String) -> some View {
        Text(verbatim: text)
            .font(InvoiceType.paragraphFont)
            .lineSpacing(InvoiceType.paragraphSpacing)
            .lineLimit(InvoiceTextFit.paragraphLineLimit)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A row of the line-item table, or its column headings.
struct InvoiceTableRow: View {
    let row: InvoiceContent.Row
    let isHeader: Bool
    let columns: InvoiceColumns

    var body: some View {
        HStack(alignment: .top, spacing: InvoiceMetrics.columnGap) {
            cell(row.position, width: InvoiceMetrics.positionWidth, alignment: .leading)
            // An empty description still takes one line, like every other row.
            Text(verbatim: row.description.isEmpty ? " " : row.description)
                .lineSpacing(InvoiceType.tableLineSpacing)
                .lineLimit(isHeader ? 1 : InvoiceTextFit.descriptionLineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: columns.description, alignment: .leading)
            cell(row.quantity, width: InvoiceMetrics.quantityWidth, alignment: .trailing)
            cell(row.unit, width: columns.unit, alignment: .leading)
            cell(row.unitPrice, width: InvoiceMetrics.unitPriceWidth, alignment: .trailing)
            if columns.showsVATRate {
                cell(row.vatRate, width: InvoiceMetrics.vatRateWidth, alignment: .trailing)
            }
            cell(row.amount, width: InvoiceMetrics.amountWidth, alignment: .trailing)
        }
        .font(isHeader ? InvoiceType.tableHeaderFont : InvoiceType.tableFont)
        .padding(.top, isHeader ? 4 : 5)
        .padding(.bottom, 5)
        .frame(width: InvoiceMetrics.contentWidth, alignment: .topLeading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(isHeader ? InvoiceType.ink : InvoiceType.hairline)
                .frame(height: isHeader ? 0.75 : 0.5)
        }
    }

    /// A one-line cell. Text wider than the column is set smaller, as far as
    /// `InvoiceTextFit.cellMinimumScale`, and moved down to stay on the
    /// baseline of its row; only then is it cut off.
    private func cell(_ text: String, width: CGFloat, alignment: Alignment) -> some View {
        let size = isHeader ? InvoiceType.tableHeaderSize : InvoiceType.tableSize
        let scale = InvoiceTextFit.cellScale(of: text, size: size, width: width, bold: isHeader)
        let drop = InvoiceTextFit.ascent(size: size, bold: isHeader) * (1 - scale)
        return Text(verbatim: text)
            .font(InvoiceType.font(size * scale, bold: isHeader))
            .monospacedDigit()
            .lineLimit(1)
            .padding(.top, drop)
            .frame(width: width, alignment: alignment)
    }
}

/// Subtotal and VAT (when registered), then the total between a single and a
/// double rule.
struct InvoiceTotals: View {
    let content: InvoiceContent

    var body: some View {
        VStack(spacing: 0) {
            ForEach(content.subtotalLines, id: \.self) { line in
                amountLine(line)
                    .font(InvoiceType.font(10))
                    .padding(.bottom, 5)
            }
            amountLine(content.total)
                .font(InvoiceType.font(11, bold: true))
                .padding(.vertical, 5)
                .overlay(alignment: .top) {
                    Rectangle().fill(InvoiceType.ink).frame(height: 0.75)
                }
            VStack(spacing: 1.5) {
                Rectangle().fill(InvoiceType.ink).frame(height: 0.75)
                Rectangle().fill(InvoiceType.ink).frame(height: 0.75)
            }
        }
        .frame(width: InvoiceMetrics.totalsWidth)
        .padding(.top, 10)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func amountLine(_ line: InvoiceContent.TotalLine) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: line.label).lineLimit(1)
            Spacer(minLength: 12)
            Text(verbatim: line.amount)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
    }
}
