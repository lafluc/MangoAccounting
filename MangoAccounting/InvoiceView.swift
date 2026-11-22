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
// mentions VAT except the optional "not VAT-registered" note (MWSTG Art. 27).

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
    /// One-line return address above the recipient.
    let senderLine: String
    let recipientLines: [String]
    let title: String
    let details: [DetailItem]
    let introduction: String
    let showsVATColumn: Bool
    let header: Row
    let rows: [Row]
    /// Subtotal and VAT per rate; empty unless VAT-registered.
    let subtotalLines: [TotalLine]
    let total: TotalLine
    let vatNote: String?
    let paymentTerms: String
    let closing: String
    /// Business and bank account, at the foot of pages without the QR-bill.
    let footer: String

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

        senderLine = ([issuerName] + issuer.address.addressLines).filter { !$0.isEmpty }.joined(separator: " · ")
        recipientLines = ([Self.trimmed(draft.client.name)] + draft.client.addressLines).filter { !$0.isEmpty }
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

        let account = IBANTools.normalize(issuer.iban)
        footer = ([issuerName, issuer.address.addressLines.joined(separator: ", ")]
            + (account.isEmpty ? [] : ["IBAN \(IBANTools.formatted(account))"]))
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    /// The line items that are printed: a line with neither a description nor
    /// an amount is an unused row of the form, not a billable line.
    static func printedItems(of draft: InvoiceDraft) -> [InvoiceLineItem] {
        draft.lineItems.filter { !(trimmed($0.description).isEmpty && $0.amount == 0) }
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
            // with its first row, and the last row with the totals.
            case .introduction, .tableHeader: keep = true
            case .row(let index): keep = index == lastRow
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

    /// Sum of the body blocks on `page`.
    func bodyHeight(of page: InvoicePage) -> CGFloat {
        page.blocks.reduce(0) { $0 + height(of: $1) }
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
    static let paragraphFont = font(10)
    static let paragraphSpacing: CGFloat = 4
    /// Line items: 9 pt with 3 pt between lines.
    static let tableFont = font(9)
    static let tableHeaderFont = font(8, bold: true)
    static let tableLineSpacing: CGFloat = 3
    /// A description longer than this many lines is cut with an ellipsis.
    static let descriptionLineLimit = 10
    static let paragraphLineLimit = 12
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
            titleAndDetails
                .offset(x: InvoiceMetrics.detailsOrigin.x, y: InvoiceMetrics.detailsOrigin.y)
            window
                .offset(x: InvoiceMetrics.windowOrigin.x, y: InvoiceMetrics.windowOrigin.y)
        }
    }

    private var letterhead: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: content.issuerName)
                    .font(InvoiceType.font(14, bold: true))
                    .lineLimit(2)
                if let subtitle = content.issuerSubtitle {
                    Text(verbatim: subtitle)
                        .font(InvoiceType.font(9))
                        .foregroundStyle(InvoiceType.secondaryInk)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 3) {
                ForEach(Array(content.issuerDetails.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line).lineLimit(1)
                }
            }
            .font(InvoiceType.font(8))
            .foregroundStyle(InvoiceType.secondaryInk)
            .multilineTextAlignment(.trailing)
        }
        .frame(width: InvoiceMetrics.contentWidth, alignment: .topLeading)
    }

    private var titleAndDetails: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: content.title)
                .font(InvoiceType.font(16, bold: true))
                .lineLimit(2)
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

    private var window: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: content.senderLine)
                .font(InvoiceType.font(7))
                .foregroundStyle(InvoiceType.secondaryInk)
                .lineLimit(1)
                .padding(.bottom, 2)
            Rectangle()
                .fill(InvoiceType.hairline)
                .frame(height: 0.5)
                .padding(.bottom, 6)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(content.recipientLines.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line).lineLimit(1)
                }
            }
            .font(InvoiceType.font(10))
        }
        .frame(width: InvoiceMetrics.windowWidth, alignment: .leading)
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
                Text(verbatim: content.footer)
                    .lineLimit(1)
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
                InvoiceTableRow(row: content.header, isHeader: true, showsVATColumn: content.showsVATColumn)
            case .row(let index):
                InvoiceTableRow(row: content.rows[index], isHeader: false, showsVATColumn: content.showsVATColumn)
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
            .lineLimit(InvoiceType.paragraphLineLimit)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A row of the line-item table, or its column headings.
struct InvoiceTableRow: View {
    let row: InvoiceContent.Row
    let isHeader: Bool
    let showsVATColumn: Bool

    var body: some View {
        HStack(alignment: .top, spacing: InvoiceMetrics.columnGap) {
            cell(row.position, width: InvoiceMetrics.positionWidth, alignment: .leading)
            // An empty description still takes one line, like every other row.
            Text(verbatim: row.description.isEmpty ? " " : row.description)
                .lineSpacing(InvoiceType.tableLineSpacing)
                .lineLimit(isHeader ? 1 : InvoiceType.descriptionLineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: InvoiceMetrics.descriptionWidth(showsVATColumn: showsVATColumn), alignment: .leading)
            cell(row.quantity, width: InvoiceMetrics.quantityWidth, alignment: .trailing)
            cell(row.unit, width: InvoiceMetrics.unitWidth, alignment: .leading)
            cell(row.unitPrice, width: InvoiceMetrics.unitPriceWidth, alignment: .trailing)
            if showsVATColumn {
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

    private func cell(_ text: String, width: CGFloat, alignment: Alignment) -> some View {
        Text(verbatim: text)
            .monospacedDigit()
            .lineLimit(1)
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
