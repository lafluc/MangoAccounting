// ReportLayout.swift
//
// Page layout of the printed annual report.
//
// The report is a list of blocks (a heading, a table row, a paragraph). Every
// block gets a fixed height, measured from its text before anything is drawn,
// and the paginator fills each page with whole blocks. Page breaks are
// therefore known exactly, a row is never split between pages, and the page
// views (`AnnualReportPDFView`) draw each block in a frame of its height —
// the fixed-height single page that used to cut off long reports is gone.

import SwiftUI

// MARK: - Geometry and type

enum ReportPageMetrics {
    /// A4 portrait in points (1 mm = 72 / 25.4 pt).
    static let pageSize = CGSize(width: 595.28, height: 841.89)
    /// 20 mm on every side.
    static let margin: CGFloat = 20 * 72 / 25.4
    static let contentWidth: CGFloat = pageSize.width - 2 * margin
    /// Running header, on every page after the first.
    static let headerHeight: CGFloat = 26
    static let footerHeight: CGFloat = 26
    /// Space between the text of neighbouring table cells (see
    /// `ReportTable.insets(ofCell:cellCount:indent:)`).
    static let cellPadding: CGFloat = 3
    /// Display scale the pages are laid out at. SwiftUI snaps text and
    /// shapes to this grid, so measuring and drawing use the same one,
    /// whatever resolution an image of a page is rasterised at. A quarter
    /// point, because blocks sit at fractional positions: on a whole-point
    /// grid a rule thinner than a point could snap to nothing.
    static let layoutScale: CGFloat = 4

    static func bodyHeight(onFirstPage: Bool) -> CGFloat {
        pageSize.height - 2 * margin - footerHeight - (onFirstPage ? 0 : headerHeight)
    }
}

/// A font of the printed report: the system font at a fixed size.
struct ReportFont: Hashable {
    enum Weight: Hashable {
        case regular, medium, semibold, bold

        var swiftUI: Font.Weight {
            switch self {
            case .regular: return .regular
            case .medium: return .medium
            case .semibold: return .semibold
            case .bold: return .bold
            }
        }
    }

    let size: CGFloat
    var weight: Weight = .regular

    var font: Font { .system(size: size, weight: weight.swiftUI) }

    static let title = ReportFont(size: 20, weight: .bold)
    static let subtitle = ReportFont(size: 10)
    static let sectionTitle = ReportFont(size: 13, weight: .semibold)
    static let sectionSubtitle = ReportFont(size: 8)
    static let subheading = ReportFont(size: 10, weight: .semibold)
    static let body = ReportFont(size: 9)
    static let note = ReportFont(size: 7.5)
    static let pageFurniture = ReportFont(size: 7.5)
}

/// Text measurement by SwiftUI itself, laid out as the PDF is rendered
/// (`ImageRenderer`, display scale 1), so a block is exactly as tall as its
/// drawing. TextKit's `boundingRect` is no substitute: it rounds line heights
/// differently (a 7 pt line is 8 pt there and 9 pt in SwiftUI) and breaks
/// lines without SwiftUI's rules.
@MainActor
enum ReportTextMeasure {

    private struct Key: Hashable {
        let text: String
        let font: ReportFont
        let width: CGFloat?
    }

    private static var heights: [Key: CGFloat] = [:]
    /// Measurements kept between reports; enough for a long journal.
    private static let cacheLimit = 20_000

    /// Height SwiftUI gives `text` at `width`; nil width: one line, as wide
    /// as the text.
    static func height(_ text: String, _ font: ReportFont, width: CGFloat?) -> CGFloat {
        let key = Key(text: text, font: font, width: width)
        if let known = heights[key] { return known }
        let renderer = ImageRenderer(content: Text(verbatim: text)
            .font(font.font)
            .frame(width: width, alignment: .leading)
            .fixedSize(horizontal: width == nil, vertical: true)
            .environment(\.displayScale, ReportPageMetrics.layoutScale))
        var size = CGSize.zero
        renderer.render { measured, _ in size = measured }
        if heights.count >= cacheLimit { heights.removeAll() }
        heights[key] = size.height
        return size.height
    }

    /// Height of one line of `font`.
    static func lineHeight(_ font: ReportFont) -> CGFloat {
        height("Ag", font, width: nil)
    }

    /// Lines `text` needs at `width`, at least 1 and at most `limit`.
    static func lineCount(_ text: String, _ font: ReportFont, width: CGFloat, limit: Int) -> Int {
        guard !text.isEmpty else { return 1 }
        let lines = Int((height(text, font, width: max(1, width)) / lineHeight(font)).rounded())
        return min(max(1, lines), max(1, limit))
    }
}

// MARK: - Tables

struct ReportColumn: Hashable {
    enum Alignment: Hashable { case leading, trailing }

    let width: CGFloat
    let alignment: Alignment
    /// Whether the column's texts wrap onto more lines. Dates, numbers and
    /// amounts stay on one line and shrink a little if they must.
    var wraps: Bool
}

/// Column layout and type size of one table.
struct ReportTable: Hashable {
    let columns: [ReportColumn]
    /// Size of the table's body text; headers and details are one point smaller.
    let fontSize: CGFloat

    /// `nil` width: the column takes the width the others leave. Right-aligned
    /// columns and the columns in `singleLine` never wrap.
    init(
        fontSize: CGFloat,
        _ specs: [(width: CGFloat?, alignment: ReportColumn.Alignment)],
        singleLine: Set<Int> = []
    ) {
        let fixed = specs.compactMap(\.width).reduce(0, +)
        let flexibleCount = max(1, specs.filter { $0.width == nil }.count)
        let flexible = max(0, ReportPageMetrics.contentWidth - fixed) / CGFloat(flexibleCount)
        self.columns = specs.enumerated().map { index, spec in
            ReportColumn(
                width: spec.width ?? flexible, alignment: spec.alignment,
                wraps: spec.alignment == .leading && !singleLine.contains(index)
            )
        }
        self.fontSize = fontSize
    }

    /// Space between a cell's border and its text: none at the table's
    /// outer edges, so a table lines up with the headings above it.
    static func insets(ofCell index: Int, cellCount: Int, indent: CGFloat) -> (leading: CGFloat, trailing: CGFloat) {
        (index == 0 ? indent : ReportPageMetrics.cellPadding,
         index == cellCount - 1 ? 0 : ReportPageMetrics.cellPadding)
    }
}

struct ReportCell: Hashable {
    var text: String
    /// Smaller grey lines below the text.
    var details: [String] = []
    /// Lines the text and each detail may use; set by the layout.
    var lineLimit = 1
    var detailLineLimits: [Int] = []
    /// Columns the cell covers.
    var span = 1
}

struct ReportRow: Hashable {
    enum Style: Hashable {
        /// Column titles: small, grey, rule below.
        case columnHeader
        /// A group title ("Ertrag", "Aktiven"): bold, space above.
        case group
        case line
        /// Semibold, rule above the amounts.
        case subtotal
        /// Bold, rule above the amounts.
        case total
        /// The year's result: bold, rule above, double rule below.
        case result
        /// A grey placeholder such as "Keine Privatentnahmen".
        case muted
        /// Grey notes on the line before, across the whole table.
        case detail
    }

    var cells: [ReportCell]
    var style: Style
    /// Leading indent of the first cell.
    var indent: CGFloat = 0
    /// A hairline below the row, separating the entries of a list.
    var ruleBelow = false
    /// Stays on the page of the row below it, as a line that introduces the
    /// lines after it ("d) Abzüglich:") does.
    var keepsWithNext = false

    func font(in table: ReportTable) -> ReportFont {
        switch style {
        case .columnHeader: return ReportFont(size: table.fontSize - 1, weight: .semibold)
        case .group, .subtotal: return ReportFont(size: table.fontSize, weight: .semibold)
        case .total: return ReportFont(size: table.fontSize, weight: .bold)
        case .result: return ReportFont(size: table.fontSize + 1, weight: .bold)
        case .line, .muted: return ReportFont(size: table.fontSize)
        case .detail: return Self.detailFont(in: table)
        }
    }

    static func detailFont(in table: ReportTable) -> ReportFont {
        ReportFont(size: table.fontSize - 1)
    }

    /// Space above and below the text.
    var padding: (top: CGFloat, bottom: CGFloat) {
        switch style {
        case .columnHeader: return (2, 5)
        case .group: return (8, 3)
        case .line, .muted: return (2.5, 2.5)
        case .detail: return (0, 2.5)
        case .subtotal: return (4, 4)
        case .total: return (5, 5)
        case .result: return (7, 8)
        }
    }

    /// Spacing between a cell's text and each of its details. A row grows to
    /// fit every line of its texts; only one longer than a whole page is cut
    /// (`ReportBlockBuilder.maxRowHeight(in:)`).
    static let detailSpacing: CGFloat = 1
}

// MARK: - Blocks

enum ReportSectionID: String, CaseIterable, Hashable {
    case incomeStatement, balanceSheet, privateStatement, assetSchedule, receivables, yearEndLists, logbook, confirmation
    case journal
}

/// A line of the contents list on the first page.
struct ReportContentsEntry: Hashable {
    let section: ReportSectionID
    let number: String
    let title: String
}

/// A note below a table, in the small grey type.
struct ReportParagraph: Hashable {
    var text: String
    var lineLimit = 1
    var topPadding: CGFloat = 2
}

enum ReportBlockContent: Hashable {
    case title(String)
    case subtitle(String)
    case spacer
    /// A label and its value on the first page ("Inhaber/in", "Luc Muster").
    case field(label: String, value: String, lineLimit: Int)
    case sectionTitle(number: String, title: String, subtitle: String)
    case subheading(String)
    case row(ReportRow, ReportTable)
    case paragraph(ReportParagraph)
    case contentsEntry(ReportContentsEntry)
    case signature(name: String)
}

struct ReportBlock: Hashable {
    let content: ReportBlockContent
    let height: CGFloat
    /// Never the last block on a page.
    var keepWithNext = false
    /// Begins a new page unless the page is still empty.
    var startsPage = false
    /// Set on the block a section starts with, for the contents list.
    var section: ReportSectionID?
    /// Repeated at the top of a page when a page break falls just before
    /// this block (a table's title and column header).
    var continuation: [ReportBlock] = []
}

struct ReportPage: Hashable {
    /// 1-based.
    let number: Int
    let blocks: [ReportBlock]
}

// MARK: - Pagination

enum ReportPaginator {

    /// Fills pages with whole blocks in order.
    static func paginate(_ blocks: [ReportBlock], firstPageHeight: CGFloat, pageHeight: CGFloat) -> [[ReportBlock]] {
        var pages: [[ReportBlock]] = [[]]
        var used: CGFloat = 0

        func capacity() -> CGFloat { pages.count == 1 ? firstPageHeight : pageHeight }

        func startPage(continuing headers: [ReportBlock]) {
            pages.append(headers)
            used = headers.reduce(0) { $0 + $1.height }
        }

        for (index, block) in blocks.enumerated() {
            if block.startsPage, !pages[pages.count - 1].isEmpty {
                startPage(continuing: [])
            }

            // The block plus every following block it is kept with.
            var groupHeight = block.height
            var last = index
            while blocks[last].keepWithNext, last + 1 < blocks.count, !blocks[last + 1].startsPage {
                last += 1
                groupHeight += blocks[last].height
            }

            if used + groupHeight > capacity() + 0.001, !pages[pages.count - 1].isEmpty {
                startPage(continuing: block.continuation)
            }
            pages[pages.count - 1].append(block)
            used += block.height
        }
        return pages
    }
}

// MARK: - The document

/// The printed report, laid out into pages.
struct ReportDocumentLayout {
    let report: AnnualReport
    let contents: [ReportContentsEntry]
    let pages: [ReportPage]
    /// The page each section starts on.
    let sectionPages: [ReportSectionID: Int]

    @MainActor
    init(report: AnnualReport, includesJournal: Bool) {
        let built = ReportBlockBuilder(report: report, includesJournal: includesJournal).build()
        let paged = ReportPaginator.paginate(
            built.blocks,
            firstPageHeight: ReportPageMetrics.bodyHeight(onFirstPage: true),
            pageHeight: ReportPageMetrics.bodyHeight(onFirstPage: false)
        )
        var sectionPages: [ReportSectionID: Int] = [:]
        for (index, blocks) in paged.enumerated() {
            for section in blocks.compactMap(\.section) where sectionPages[section] == nil {
                sectionPages[section] = index + 1
            }
        }
        self.report = report
        self.contents = built.contents
        self.pages = paged.enumerated().map { ReportPage(number: $0.offset + 1, blocks: $0.element) }
        self.sectionPages = sectionPages
    }

    var pageCount: Int { pages.count }
}
