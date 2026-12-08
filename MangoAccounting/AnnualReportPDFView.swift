// AnnualReportPDFView.swift
//
// One printed page of the annual report. What goes on the page comes from
// `ReportDocumentLayout`; this view only draws it: every block in a frame of
// its measured height, the running header from page 2 on, and the footer.
//
// The printed report is German in every app language — it is the statement
// handed to the Swiss tax authority — so every text here is verbatim.

import SwiftUI

/// Colours of the printed page (always light).
private enum ReportInk {
    static let primary = Color.black
    static let secondary = Color(white: 0.36)
    static let rule = Color(white: 0.5)
    static let hairline = Color(white: 0.82)
}

struct AnnualReportPDFView: View {
    let layout: ReportDocumentLayout
    /// 1-based.
    let pageNumber: Int

    private var blocks: [ReportBlock] {
        layout.pages.indices.contains(pageNumber - 1) ? layout.pages[pageNumber - 1].blocks : []
    }

    var body: some View {
        VStack(spacing: 0) {
            if pageNumber > 1 {
                runningHeader
                    .frame(height: ReportPageMetrics.headerHeight, alignment: .top)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    ReportBlockView(block: block, layout: layout)
                        .frame(width: ReportPageMetrics.contentWidth, height: block.height, alignment: .topLeading)
                        .clipped()
                }
            }
            .frame(
                width: ReportPageMetrics.contentWidth,
                height: ReportPageMetrics.bodyHeight(onFirstPage: pageNumber == 1),
                alignment: .topLeading
            )
            footer
                .frame(height: ReportPageMetrics.footerHeight, alignment: .bottom)
        }
        .padding(ReportPageMetrics.margin)
        .frame(width: ReportPageMetrics.pageSize.width, height: ReportPageMetrics.pageSize.height)
        .background(Color.white)
        .foregroundStyle(ReportInk.primary)
        .environment(\.colorScheme, .light)
        // Laid out on the grid the blocks were measured on, also when an
        // image of the page is rendered at a higher resolution.
        .environment(\.displayScale, ReportPageMetrics.layoutScale)
    }

    private var runningHeader: some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: layout.report.identity.displayName)
                Spacer(minLength: 16)
                Text(verbatim: "Jahresrechnung \(FiscalCalendar.yearText(layout.report.year))")
            }
            .font(ReportFont.pageFurniture.font)
            .foregroundStyle(ReportInk.secondary)
            .lineLimit(1)
            Rectangle().fill(ReportInk.hairline).frame(height: 0.5)
        }
    }

    private var footer: some View {
        VStack(spacing: 4) {
            Rectangle().fill(ReportInk.hairline).frame(height: 0.5)
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: "Erstellt am \(SwissFormat.date(layout.report.generatedAt))")
                Spacer(minLength: 16)
                Text(verbatim: "Seite \(pageNumber) von \(layout.pageCount)")
                    .monospacedDigit()
            }
            .font(ReportFont.pageFurniture.font)
            .foregroundStyle(ReportInk.secondary)
            .lineLimit(1)
        }
    }
}

/// One block of a page.
struct ReportBlockView: View {
    let block: ReportBlock
    let layout: ReportDocumentLayout

    var body: some View {
        switch block.content {
        case .title(let text):
            Text(verbatim: text)
                .font(ReportFont.title.font)
                .lineLimit(1)
                .padding(.top, 2)

        case .subtitle(let text):
            Text(verbatim: text)
                .font(ReportFont.subtitle.font)
                .foregroundStyle(ReportInk.secondary)
                .lineLimit(1)

        case .spacer:
            Color.clear

        case .field(let label, let value, let lineLimit):
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(verbatim: label)
                    .foregroundStyle(ReportInk.secondary)
                    .frame(width: ReportBlockBuilder.fieldLabelWidth, alignment: .leading)
                Text(verbatim: value)
                    .lineLimit(lineLimit)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(ReportFont.body.font)
            .padding(.top, 2)

        case .sectionTitle(let number, let title, let subtitle):
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: number)
                        .foregroundStyle(ReportInk.secondary)
                    Text(verbatim: title)
                }
                .font(ReportFont.sectionTitle.font)
                .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .font(ReportFont.sectionSubtitle.font)
                        .foregroundStyle(ReportInk.secondary)
                        .lineLimit(3)
                }
            }
            .padding(.top, 6)

        case .subheading(let text):
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: text)
                    .font(ReportFont.subheading.font)
                    .lineLimit(1)
                Rectangle().fill(ReportInk.hairline).frame(height: 0.5)
            }
            .padding(.top, 9)

        case .row(let row, let table):
            ReportRowView(row: row, table: table)

        case .paragraph(let paragraph):
            Text(verbatim: paragraph.text)
                .font(ReportFont.note.font)
                .foregroundStyle(ReportInk.secondary)
                .lineLimit(paragraph.lineLimit)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, paragraph.topPadding)

        case .contentsEntry(let entry):
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(verbatim: entry.number)
                    .frame(width: 52, alignment: .leading)
                Text(verbatim: entry.title)
                    .lineLimit(1)
                Spacer(minLength: 12)
                Text(verbatim: layout.sectionPages[entry.section].map(String.init) ?? "")
                    .monospacedDigit()
            }
            .font(ReportFont.body.font)
            .padding(.top, 3)
            // The rule runs along the bottom of the block, clear of descenders.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .bottom) {
                Rectangle().fill(ReportInk.hairline).frame(height: 0.5)
            }

        case .signature(let name):
            ReportSignatureView(name: name)
        }
    }
}

/// A table row: cells in their columns, with the rules its style calls for.
private struct ReportRowView: View {
    let row: ReportRow
    let table: ReportTable

    var body: some View {
        let frames = table.frames(for: row)
        // Column titles of different lengths line up on their last line.
        HStack(alignment: row.style == .columnHeader ? .bottom : .top, spacing: 0) {
            ForEach(Array(frames.enumerated()), id: \.offset) { index, frame in
                cell(row.cells[index], frame: frame,
                     insets: ReportTable.insets(ofCell: index, cellCount: frames.count, indent: row.indent))
            }
        }
        .padding(.top, row.padding.top)
        .padding(.bottom, row.style == .columnHeader ? row.padding.bottom : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: row.style == .columnHeader ? .bottomLeading : .topLeading)
        .overlay(alignment: .bottom) { bottomRules }
        .overlay(alignment: .top) {
            if row.style == .result {
                Rectangle().fill(ReportInk.primary).frame(height: 0.9)
            }
        }
    }

    @ViewBuilder
    private var bottomRules: some View {
        switch row.style {
        case .columnHeader:
            Rectangle().fill(ReportInk.rule).frame(height: 0.5)
        case .result:
            VStack(spacing: 1.5) {
                Rectangle().fill(ReportInk.primary).frame(height: 0.6)
                Rectangle().fill(ReportInk.primary).frame(height: 0.6)
            }
            .padding(.bottom, 1)
        default:
            if row.ruleBelow {
                Rectangle().fill(ReportInk.hairline).frame(height: 0.5)
            }
        }
    }

    private func cell(_ cell: ReportCell, frame: ReportColumn, insets: (leading: CGFloat, trailing: CGFloat)) -> some View {
        let trailing = frame.alignment == .trailing
        let secondary = row.style == .muted || row.style == .columnHeader || row.style == .detail
        let detailFont = ReportRow.detailFont(in: table).font
        // Tabular digits only in the single-line amount cells: texts are
        // measured with proportional digits, which wrap differently.
        let text = Text(verbatim: cell.text).font(row.font(in: table).font)
        let shrinks = !frame.wraps && row.style != .columnHeader
        return VStack(alignment: trailing ? .trailing : .leading, spacing: ReportRow.detailSpacing) {
            // An empty Text is a full line tall in any font, which would make
            // the row taller than measured.
            if !cell.text.isEmpty {
                (trailing ? text.monospacedDigit() : text)
                    .foregroundStyle(secondary ? ReportInk.secondary : ReportInk.primary)
                    .lineLimit(cell.lineLimit)
                    .minimumScaleFactor(shrinks ? 0.7 : 1)
                    .multilineTextAlignment(trailing ? .trailing : .leading)
            }
            ForEach(Array(cell.details.enumerated()), id: \.offset) { index, detail in
                Text(verbatim: detail)
                    .font(detailFont)
                    .foregroundStyle(ReportInk.secondary)
                    .lineLimit(index < cell.detailLineLimits.count ? cell.detailLineLimits[index] : 1)
            }
        }
        .padding(.leading, insets.leading)
        .padding(.trailing, insets.trailing)
        .frame(width: frame.width, alignment: trailing ? .topTrailing : .topLeading)
        .overlay(alignment: .top) {
            // Accounting rule above the amounts of a total.
            if trailing, row.style == .total || row.style == .subtotal {
                Rectangle()
                    .fill(row.style == .total ? ReportInk.primary : ReportInk.rule)
                    .frame(height: row.style == .total ? 0.75 : 0.5)
                    .padding(.leading, insets.leading)
                    .padding(.trailing, insets.trailing)
                    .offset(y: -(row.padding.top - 1.5))
            }
        }
    }
}

/// "Die Richtigkeit und Vollständigkeit der Angaben bezeugt:" with lines for
/// place and date and for the signature (ESTV Form 15a).
private struct ReportSignatureView: View {
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "Die Richtigkeit und Vollständigkeit der Angaben bezeugt:")
                .font(ReportFont.body.font)
            HStack(alignment: .top, spacing: 36) {
                signatureLine(caption: "Ort und Datum", name: "")
                    .frame(width: 190)
                signatureLine(caption: "Unterschrift", name: name)
                    .frame(width: 230)
            }
            .padding(.top, 46)
        }
        .padding(.top, 8)
    }

    private func signatureLine(caption: String, name: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Rectangle().fill(ReportInk.primary).frame(height: 0.6)
            Text(verbatim: caption)
                .font(ReportFont.note.font)
                .foregroundStyle(ReportInk.secondary)
            if !name.isEmpty {
                Text(verbatim: name)
                    .font(ReportFont.body.font)
                    .lineLimit(1)
            }
        }
    }
}
