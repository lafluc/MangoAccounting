// InvoicePagination.swift
//
// Page geometry of the printed invoice and where it breaks across pages.
//
// The body of a page is a column of blocks (introduction, table header, one
// block per line item, totals, notes, closing text). `InvoiceLayout` measures
// every block with the same SwiftUI view that draws it, and `InvoiceView` draws
// each block in a frame of exactly that height, so the breaks chosen here are
// the breaks on paper. (1.x estimated 24 pt per line item where about 38 pt
// was drawn, which pushed the total and the QR code off the page.)

import CoreGraphics

/// A4 geometry, in points (1 mm = 72/25.4 pt).
enum InvoiceMetrics {
    static let mm = pointsPerMillimetre

    /// 210 × 297 mm.
    static let pageSize = CGSize(width: 210 * mm, height: 297 * mm)
    static let marginLeft = 20 * mm
    static let marginRight = 20 * mm
    static let marginTop = 15 * mm
    static let marginBottom = 12 * mm
    static var contentWidth: CGFloat { pageSize.width - marginLeft - marginRight }

    // MARK: Page 1

    /// The recipient's address, placed for the window of a Swiss window
    /// envelope with the window on the right (from 118 mm, about 50 mm down).
    static let windowOrigin = CGPoint(x: 118 * mm, y: 47 * mm)
    static var windowWidth: CGFloat { pageSize.width - windowOrigin.x - marginRight }
    /// Title and dates, left of the window.
    static let detailsOrigin = CGPoint(x: marginLeft, y: 47 * mm)
    static var detailsWidth: CGFloat { windowOrigin.x - marginLeft - 6 * mm }
    /// Where the body of page 1 starts, below letterhead, title and window.
    static let firstPageBodyTop = 90 * mm

    /// Letterhead: the name on the left, the contact lines on the right. Both
    /// columns have a fixed width, so the form can measure what the PDF cuts off.
    static let letterheadGap: CGFloat = 12
    static var letterheadDetailsWidth: CGFloat { 85 * mm }
    static var letterheadNameWidth: CGFloat { contentWidth - letterheadDetailsWidth - letterheadGap }

    // MARK: Later pages

    /// Header line and rule of a continuation page, with the gap below.
    static let continuationHeaderHeight: CGFloat = 30
    static var continuationBodyTop: CGFloat { marginTop + continuationHeaderHeight }

    // MARK: Foot

    /// Rule and one line of text; on every page without the QR-bill.
    static let footerHeight: CGFloat = 16
    static var footerTop: CGFloat { pageSize.height - marginBottom - footerHeight }
    static let gapAboveFooter: CGFloat = 12
    /// The line "Vor der Einzahlung abzutrennen" above the QR-bill.
    static let slipCaptionHeight: CGFloat = 12
    static var slipTop: CGFloat { pageSize.height - QRBillView.size.height }
    static var slipAreaTop: CGFloat { slipTop - slipCaptionHeight }
    static let gapAboveSlip: CGFloat = 8

    static func bodyTop(isFirstPage: Bool) -> CGFloat {
        isFirstPage ? firstPageBodyTop : continuationBodyTop
    }

    static func bodyBottom(carriesQRBill: Bool) -> CGFloat {
        carriesQRBill ? slipAreaTop - gapAboveSlip : footerTop - gapAboveFooter
    }

    /// Height available to body blocks.
    static func bodyCapacity(isFirstPage: Bool, carriesQRBill: Bool) -> CGFloat {
        bodyBottom(carriesQRBill: carriesQRBill) - bodyTop(isFirstPage: isFirstPage)
    }

    // MARK: Line-item table

    static let columnGap: CGFloat = 6
    static let positionWidth: CGFloat = 20
    static let quantityWidth: CGFloat = 42
    /// The unit column is as wide as its widest entry, within these bounds
    /// ("Personentage" needs 56 pt at 9 pt); see `InvoiceColumns`.
    static let unitWidthRange: ClosedRange<CGFloat> = 40...60
    static let unitPriceWidth: CGFloat = 60
    static let vatRateWidth: CGFloat = 36
    static let amountWidth: CGFloat = 66

    /// What is left for the description after the other columns.
    static func descriptionWidth(showsVATColumn: Bool, unitWidth: CGFloat) -> CGFloat {
        var fixed = positionWidth + quantityWidth + unitWidth + unitPriceWidth + amountWidth
        var gaps = 5
        if showsVATColumn {
            fixed += vatRateWidth
            gaps += 1
        }
        return contentWidth - fixed - CGFloat(gaps) * columnGap
    }

    /// Width of the totals block at the right of the page.
    static let totalsWidth: CGFloat = 250
}

/// One block of a page body, in reading order.
enum InvoiceBlock: Hashable {
    case introduction
    case tableHeader
    /// A printed line item, by its index among the printed rows.
    case row(Int)
    case totals
    case vatNote
    case paymentTerms
    case closing

    var isTableContent: Bool {
        switch self {
        case .tableHeader, .row: return true
        default: return false
        }
    }
}

/// One page of a laid-out invoice.
struct InvoicePage: Identifiable, Hashable {
    let index: Int
    let count: Int
    /// Body blocks from top to bottom.
    let blocks: [InvoiceBlock]
    /// Whether the QR-bill is printed at the foot of this page (only ever the
    /// last page). Pages without it carry the footer instead.
    let carriesQRBill: Bool

    var id: Int { index }
    var isFirst: Bool { index == 0 }
    var isLast: Bool { index == count - 1 }
}

enum InvoicePagination {

    /// A body block with its measured height.
    struct Item: Hashable {
        let block: InvoiceBlock
        let height: CGFloat
        /// Moves to the next page together with the following item: a table
        /// header with its first row, the last row with the totals.
        var keepWithNext = false
    }

    /// Height available to body blocks on a page.
    struct Capacity: Hashable {
        var firstPage: CGFloat
        var firstPageWithQRBill: CGFloat
        var laterPage: CGFloat
        var laterPageWithQRBill: CGFloat

        func value(pageIndex: Int, carriesQRBill: Bool) -> CGFloat {
            switch (pageIndex == 0, carriesQRBill) {
            case (true, false): return firstPage
            case (true, true): return firstPageWithQRBill
            case (false, false): return laterPage
            case (false, true): return laterPageWithQRBill
            }
        }

        /// The capacities of the A4 layout in `InvoiceMetrics`.
        static let a4 = Capacity(
            firstPage: InvoiceMetrics.bodyCapacity(isFirstPage: true, carriesQRBill: false),
            firstPageWithQRBill: InvoiceMetrics.bodyCapacity(isFirstPage: true, carriesQRBill: true),
            laterPage: InvoiceMetrics.bodyCapacity(isFirstPage: false, carriesQRBill: false),
            laterPageWithQRBill: InvoiceMetrics.bodyCapacity(isFirstPage: false, carriesQRBill: true)
        )
    }

    /// Rounding slack for comparing summed heights with a capacity.
    private static let tolerance: CGFloat = 0.01

    /// Distributes `items` over pages. Always returns at least one page, and
    /// the last page always carries the QR-bill.
    ///
    /// Items are placed in order until one does not fit; a chain of items
    /// joined by `keepWithNext` moves to the next page as a whole. A page that
    /// continues the line items starts with a repeated table header
    /// (`tableHeaderHeight`). When the last page has no room left for the
    /// QR-bill, a page is added for it, and the end of the invoice — from the
    /// last line item on (with the chain it belongs to) — moves there too, so
    /// the total stays with the slip. Only when that would leave the page
    /// before empty, or the end does not fit beside the slip, does the slip get
    /// the new page to itself.
    static func paginate(_ items: [Item], tableHeaderHeight: CGFloat, capacity: Capacity) -> [InvoicePage] {
        var pages: [[InvoiceBlock]] = []
        var current: [InvoiceBlock] = []
        var used: CGFloat = 0
        var pageIndex = 0

        func startNewPage() {
            pages.append(current)
            current = []
            used = 0
            pageIndex += 1
        }

        var index = 0
        while index < items.count {
            var end = index
            while end < items.count - 1 && items[end].keepWithNext { end += 1 }

            // A row opening a page (or following non-table content) needs a header.
            let needsHeader: Bool
            if case .row = items[index].block {
                needsHeader = !(current.last?.isTableContent ?? false)
            } else {
                needsHeader = false
            }
            let headerHeight = needsHeader ? tableHeaderHeight : 0
            let chainHeight = items[index...end].reduce(headerHeight) { $0 + $1.height }
            let available = capacity.value(pageIndex: pageIndex, carriesQRBill: false)
            let chainFits = used + chainHeight <= available + tolerance

            if !chainFits && !current.isEmpty {
                startNewPage()
                continue
            }

            // On an empty page a chain taller than the page is placed item by
            // item, so an oversized block cannot stall the loop.
            let placed = chainFits ? end - index + 1 : 1
            if needsHeader {
                current.append(.tableHeader)
                used += tableHeaderHeight
            }
            for item in items[index..<(index + placed)] {
                current.append(item.block)
                used += item.height
            }
            index += placed
        }

        if used <= capacity.value(pageIndex: pageIndex, carriesQRBill: true) + tolerance {
            pages.append(current)
        } else if let (kept, moved) = splitEnd(
            of: current, items: items, tableHeaderHeight: tableHeaderHeight,
            room: capacity.value(pageIndex: pageIndex + 1, carriesQRBill: true) + tolerance
        ) {
            pages.append(kept)
            pages.append(moved)
        } else {
            pages.append(current)
            pages.append([])
        }

        return pages.enumerated().map { offset, blocks in
            InvoicePage(
                index: offset,
                count: pages.count,
                blocks: blocks,
                carriesQRBill: offset == pages.count - 1
            )
        }
    }

    /// The last page split before the end of the invoice: the chain that holds
    /// its last line item (or, without one, its totals) and everything after
    /// it. Nil when nothing would remain on the page, or when the end (with a
    /// repeated table header if it starts with a line item) is taller than
    /// `room`.
    private static func splitEnd(
        of page: [InvoiceBlock], items: [Item], tableHeaderHeight: CGFloat, room: CGFloat
    ) -> (kept: [InvoiceBlock], moved: [InvoiceBlock])? {
        var heights: [InvoiceBlock: CGFloat] = [:]
        var keeps: [InvoiceBlock: Bool] = [:]
        for item in items {
            heights[item.block] = item.height
            keeps[item.block] = item.keepWithNext
        }
        heights[.tableHeader] = tableHeaderHeight

        let isRow: (InvoiceBlock) -> Bool = { if case .row = $0 { return true } else { return false } }
        guard let minStart = page.lastIndex(where: isRow) ?? page.firstIndex(of: .totals) else { return nil }
        var longestStart = minStart
        while longestStart > 0, keeps[page[longestStart - 1]] == true { longestStart -= 1 }

        // Prefer the longest chain of kept-together blocks. When that chain
        // is too tall for the page, or would leave nothing on it (an invoice
        // with two line items), fall back to the last line item alone, so the
        // totals still end up on the page that carries the QR-bill.
        // The shorter chain is only used when a line item stays behind: an
        // introduction and a header alone on a page would be worse.
        for start in Set([longestStart, minStart]).sorted() where start > 0 {
            if start != longestStart, !page[..<start].contains(where: isRow) { continue }
            var moved = Array(page[start...])
            if let first = moved.first, isRow(first) { moved.insert(.tableHeader, at: 0) }
            let height = moved.reduce(0) { $0 + (heights[$1] ?? 0) }
            if height <= room { return (Array(page[..<start]), moved) }
        }
        return nil
    }
}
