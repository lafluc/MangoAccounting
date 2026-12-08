//
//  ReportLayoutTests.swift
//  MangoAccountingTests
//
//  The printed annual report: what is printed adds up, pages never overflow
//  or lose a row, measured heights match SwiftUI's rendering, and the PDF
//  carries every page, its metadata and German text.
//

import PDFKit
import SwiftUI
import Testing
@testable import MangoAccounting

/// One printed table row read back from the layout.
private struct PrintedRow {
    let section: String
    let label: String
    let style: ReportRow.Style
    /// Amount per column index, for the right-aligned columns.
    let values: [Int: Double]
}

/// Every table row of the report in print order, without column headers and
/// without the headers repeated on continuation pages.
private func printedRows(_ layout: ReportDocumentLayout) -> [PrintedRow] {
    var rows: [PrintedRow] = []
    var section = ""
    for page in layout.pages {
        for block in page.blocks {
            switch block.content {
            case .sectionTitle(_, let title, _):
                section = title
            case .row(let row, let table) where row.style != .columnHeader:
                var values: [Int: Double] = [:]
                var column = 0
                for (index, cell) in row.cells.enumerated() {
                    let span = max(1, min(cell.span, table.columns.count - column))
                    if index > 0, span == 1, table.columns[column].alignment == .trailing,
                       let value = ReportTestSupport.printedAmount(cell.text) {
                        values[column] = value
                    }
                    column += span
                }
                rows.append(PrintedRow(section: section, label: row.cells.first?.text ?? "", style: row.style, values: values))
            default:
                break
            }
        }
    }
    return rows
}

/// Checks that in `section` every total equals the sum of the lines since the
/// previous group heading or total, column by column.
private func expectLinesSumToTotals(_ rows: [PrintedRow], section: String, sourceLocation: SourceLocation = #_sourceLocation) {
    var sums: [Int: Double] = [:]
    var totalsChecked = 0
    for row in rows where row.section == section {
        switch row.style {
        case .group:
            sums = [:]
        case .line:
            for (column, value) in row.values { sums[column, default: 0] += value }
        case .total:
            for (column, value) in row.values {
                #expect(Money.roundToCents(sums[column] ?? 0) == value,
                        "\(section) – \(row.label), column \(column)", sourceLocation: sourceLocation)
            }
            totalsChecked += 1
            sums = [:]
        default:
            break
        }
    }
    #expect(totalsChecked > 0, "no total found in \(section)", sourceLocation: sourceLocation)
}

private func value(_ rows: [PrintedRow], _ section: String, _ label: String, column: Int = 1) -> Double? {
    rows.first { $0.section == section && $0.label == label }?.values[column]
}

/// A year with many categories, bookings and assets, so the report runs
/// over several pages and tables break across pages.
@MainActor
private func longReport() -> AnnualReport {
    let day = ReportTestSupport.day
    var bookings: [ReportTransaction] = []
    for index in 1...160 {
        let date = day(2026, (index % 12) + 1, (index % 27) + 1)
        let kind: TransactionKind = index % 9 == 0 ? .privateWithdrawal : (index % 3 == 0 ? .income : .expense)
        let text = index % 7 == 0
            ? "Sehr lange Beschreibung einer Buchung \(index), damit der Text in der schmalen Spalte umbrechen muss"
            : "Buchung \(index)"
        bookings.append(ReportTransaction(
            id: "b\(index)", date: date, voucherNumber: index, kind: kind,
            category: kind.isOperating ? "Kategorie \(index % 31)" : "", text: text,
            counterparty: index % 5 == 0 ? "Gegenpartei mit langem Namen \(index) AG" : "",
            amount: Double(index) * 17.35, currencyCode: index % 11 == 0 ? "EUR" : "CHF",
            originalAmount: index % 11 == 0 ? Double(index) * 18.1 : nil,
            kilometres: 0, hasReceipt: index % 4 != 0
        ))
    }
    let assets = (1...26).map { index in
        DepreciableAsset(
            id: "a\(index)", name: "Anlage \(index) mit einer etwas längeren Bezeichnung",
            purchaseDate: day(2020 + index % 7, (index % 12) + 1, 1), purchasePrice: Double(index) * 1_000,
            depreciationRate: 40, assetClass: AssetClass.allCases[index % AssetClass.allCases.count],
            disposalDate: index % 6 == 0 ? day(2026, 5, 31) : nil,
            disposalKind: index % 6 == 0 ? .sale : nil, disposalProceeds: index % 6 == 0 ? 500 : 0,
            rule: index % 2 == 0 ? .fullYear : .proRataMonths
        )
    }
    let invoices = (1...40).map { index in
        ReportTestSupport.invoice("RE-2026-\(index)", client: "Kunde \(index)", total: Double(index) * 100,
                                  issued: day(2026, 12, 1), due: day(2026, 12, 31))
    }
    let balance = IsolatedBalanceStore()
    balance.store.set(BalanceSheetInputs(liquidAssets: 10_000, liabilities: 0, payables: 0), for: 2026)
    return AnnualReportBuilder(
        year: 2026, bookings: bookings, assets: assets, invoices: invoices, balanceStore: balance.store,
        identity: ReportIdentity(ownerName: "Test")
    ).build()
}

@Suite("Printed annual report")
@MainActor
struct ReportPrintedFiguresTests {

    @Test("every printed column adds up to its printed total", arguments: [2025, 2026])
    func printedColumnsAddUp(year: Int) {
        let report = TwoYearScenario().report(year)
        let rows = printedRows(ReportDocumentLayout(report: report, includesJournal: true))

        for section in ["Erfolgsrechnung", "Privatentnahmen und Privateinlagen", "Anlageverzeichnis und Abschreibungstabelle",
                        "Debitorenliste", "Guthaben und Schulden", "Fahrtenbuch", "Journal \(year)"] {
            expectLinesSumToTotals(rows, section: section)
        }

        // Income statement: result = revenue − expenses, in both columns.
        let columns = report.previous == nil ? [1] : [1, 2]
        for column in columns {
            let revenue = value(rows, "Erfolgsrechnung", "Total Ertrag", column: column) ?? .nan
            let expenses = value(rows, "Erfolgsrechnung", "Total Aufwand", column: column) ?? .nan
            let resultRow = rows.first { $0.section == "Erfolgsrechnung" && $0.style == .result }
            #expect(resultRow?.values[column] == Money.roundToCents(revenue - expenses))
        }
        #expect(value(rows, "Erfolgsrechnung", "Total Ertrag") == report.current.totalRevenue)

        // Balance sheet, both dates.
        let bilanz = "Bilanz"
        for column in report.showsPreviousBalance ? [1, 2] : [1] {
            func v(_ label: String) -> Double { value(rows, bilanz, label, column: column) ?? .nan }
            // Printed only where there are any.
            func optional(_ label: String) -> Double { value(rows, bilanz, label, column: column) ?? 0 }
            #expect(Money.roundToCents(v("Flüssige Mittel") + v("Forderungen aus Lieferungen und Leistungen")
                                       + optional("Angefangene Arbeiten") + optional("Übrige Forderungen"))
                    == v("Total Umlaufvermögen"))
            #expect(v("Sachanlagen gemäss Anlageverzeichnis") == v("Total Anlagevermögen"))
            #expect(Money.roundToCents(v("Total Umlaufvermögen") + v("Total Anlagevermögen")) == v("Total Aktiven"))
            #expect(Money.roundToCents(v("Verbindlichkeiten aus Lieferungen und Leistungen")
                                       + v("Darlehen und übrige Verbindlichkeiten")) == v("Total Fremdkapital"))
            #expect(Money.roundToCents(v("Total Fremdkapital") + v("Eigenkapital")) == v("Total Passiven"))
            #expect(v("Total Aktiven") == v("Total Passiven"))
        }
        #expect(value(rows, bilanz, "Total Aktiven") == report.balance.totalAssets)

        // Equity reconciliation: printed difference is zero.
        let difference = rows.first { $0.section == "Privatentnahmen und Privateinlagen" && $0.label == "Differenz" }
        #expect(difference?.values[1] == 0)

        // Schedule totals = depreciation of the income statement and fixed assets of the balance sheet.
        let scheduleTotal = rows.first { $0.section == "Anlageverzeichnis und Abschreibungstabelle" && $0.style == .total }
        let depreciationLine = rows.first {
            $0.section == "Erfolgsrechnung" && $0.label == "Abschreibungen gemäss Abschreibungstabelle"
        }
        #expect(scheduleTotal?.values[4] == depreciationLine?.values[1])
        #expect(scheduleTotal?.values[5] == value(rows, bilanz, "Sachanlagen gemäss Anlageverzeichnis"))
    }

    @Test("an unentered figure prints as «nicht erfasst», not as 0")
    func missingFigures() {
        let scenario = TwoYearScenario()
        scenario.updateInputs(of: 2026) { $0.payables = nil }
        let layout = ReportDocumentLayout(report: scenario.report(2026), includesJournal: false)
        let texts = layout.pages.flatMap(\.blocks).compactMap { block -> [String]? in
            if case .row(let row, _) = block.content, row.cells.first?.text == "Verbindlichkeiten aus Lieferungen und Leistungen" {
                return row.cells.map(\.text)
            }
            return nil
        }
        #expect(texts.first?[1] == "nicht erfasst")
        #expect(texts.first?[2] == "400.00")
    }
}

@Suite("Annual report pagination")
@MainActor
struct ReportPaginationTests {

    @Test("no page holds more than fits between header and footer")
    func pagesFit() {
        let layout = ReportDocumentLayout(report: longReport(), includesJournal: true)
        #expect(layout.pageCount > 6)
        for page in layout.pages {
            let used = page.blocks.reduce(0) { $0 + $1.height }
            #expect(used <= ReportPageMetrics.bodyHeight(onFirstPage: page.number == 1) + 0.001, "page \(page.number)")
        }
    }

    @Test("every block is placed once and in order; only table headers are repeated")
    func nothingLost() {
        let report = longReport()
        let built = ReportBlockBuilder(report: report, includesJournal: true).build().blocks
        let placed = ReportDocumentLayout(report: report, includesJournal: true).pages.flatMap(\.blocks)
        var next = 0
        for block in placed {
            if next < built.count, block == built[next] {
                next += 1
                continue
            }
            // A repeated header: the continuation title or the column header.
            switch block.content {
            case .subheading(let text): #expect(text.hasSuffix("(Fortsetzung)"))
            case .row(let row, _): #expect(row.style == .columnHeader)
            default: Issue.record("unexpected extra block \(block.content)")
            }
        }
        #expect(next == built.count, "\(built.count - next) blocks were not placed")
    }

    @Test("a page never ends on a heading or a line that belongs to the next block")
    func keepWithNext() {
        let layout = ReportDocumentLayout(report: longReport(), includesJournal: true)
        for page in layout.pages.dropLast() {
            #expect(page.blocks.last?.keepWithNext == false, "page \(page.number)")
        }
    }

    @Test("the main statements start on a new page and the contents list points to it")
    func sectionsStartPages() {
        let layout = ReportDocumentLayout(report: longReport(), includesJournal: true)
        for section in ReportBlockBuilder.sectionsOnNewPage {
            guard let pageNumber = layout.sectionPages[section] else {
                Issue.record("\(section) has no page")
                continue
            }
            let first = layout.pages[pageNumber - 1].blocks.first
            #expect(first?.section == section, "\(section) is not first on page \(pageNumber)")
        }
        #expect(layout.contents.map(\.section).last == .journal)
        #expect(layout.contents.first { $0.section == .journal }?.number == "Anhang")
    }

    @Test("the confirmation with the signature lines is in every report, the logbook only with kilometres")
    func optionalSections() {
        let withoutKilometres = ReportDocumentLayout(report: longReport(), includesJournal: false)
        #expect(withoutKilometres.contents.map(\.section) == [
            .incomeStatement, .balanceSheet, .privateStatement, .assetSchedule, .receivables, .yearEndLists,
            .confirmation,
        ])
        #expect(withoutKilometres.contents.last?.number == "7")
        let withKilometres = ReportDocumentLayout(report: TwoYearScenario().report(2026), includesJournal: false)
        #expect(withKilometres.contents.map(\.section).contains(.logbook))
        let signatures = withKilometres.pages.flatMap(\.blocks).filter {
            if case .signature(let name) = $0.content { return name == "Luc Muster" }
            return false
        }
        #expect(signatures.count == 1)
    }

    @Test("the paginator moves a group that does not fit to the next page and repeats its header")
    func paginatorBasics() {
        func block(_ height: CGFloat, keep: Bool = false, starts: Bool = false, continuation: [ReportBlock] = []) -> ReportBlock {
            var block = ReportBlock(content: .spacer, height: height, keepWithNext: keep)
            block.startsPage = starts
            block.continuation = continuation
            return block
        }
        let header = ReportBlock(content: .subheading("T (Fortsetzung)"), height: 10)
        // B is kept with C; together they no longer fit after A, so both move
        // and the page starts with B's table header.
        let pages = ReportPaginator.paginate([
            block(60), block(30, keep: true, continuation: [header]), block(30, continuation: [header]),
            block(50, starts: true),
        ], firstPageHeight: 100, pageHeight: 100)
        #expect(pages.map(\.count) == [1, 3, 1])
        #expect(pages[1].first == header)
        #expect(pages[2].first?.startsPage == true)
    }
}

@Suite("Annual report rendering")
@MainActor
struct ReportRenderingTests {

    /// The size SwiftUI lays `view` out at in the PDF: `ImageRenderer` on the
    /// page's layout scale.
    private func pdfSize<V: View>(_ view: V) -> CGSize {
        let renderer = ImageRenderer(content: view.environment(\.displayScale, ReportPageMetrics.layoutScale))
        var size = CGSize.zero
        renderer.render { measured, _ in size = measured }
        return size
    }

    @Test("line counts grow as the column narrows and stay whole lines")
    func lineCounts() {
        let note = String(repeating: "Abschreibungen auf dem Anlagevermögen geschäftlicher Betriebe. ", count: 6)
        let wide = ReportTextMeasure.lineCount(note, .note, width: ReportPageMetrics.contentWidth, limit: 50)
        let narrow = ReportTextMeasure.lineCount(note, .note, width: ReportPageMetrics.contentWidth / 2, limit: 50)
        #expect(wide >= 2)
        #expect(narrow > wide)
        #expect(ReportTextMeasure.lineCount("Flüssige Mittel", .body, width: 300, limit: 5) == 1)
        #expect(ReportTextMeasure.lineCount(note, .note, width: 100, limit: 4) == 4, "capped at the limit")
        let height = ReportTextMeasure.height(note, .note, width: 200)
        let lineHeight = ReportTextMeasure.lineHeight(.note)
        #expect(abs(height / lineHeight - (height / lineHeight).rounded()) < 0.01)
    }

    @Test("every block renders within its measured height and no text is cut", arguments: [false, true])
    func blocksFitTheirHeight(long: Bool) {
        let report = long ? longReport() : TwoYearScenario().report(2026)
        let layout = ReportDocumentLayout(report: report, includesJournal: true)
        for page in layout.pages {
            for block in page.blocks {
                let size = pdfSize(ReportBlockView(block: block, layout: layout)
                    .frame(width: ReportPageMetrics.contentWidth, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true))
                #expect(size.height <= block.height + 0.01, "page \(page.number): \(block.content)")

                guard case .row(let row, let table) = block.content else { continue }
                let frames = table.frames(for: row)
                for (index, frame) in frames.enumerated() where !row.cells[index].text.isEmpty {
                    let cell = row.cells[index]
                    let insets = ReportTable.insets(ofCell: index, cellCount: frames.count, indent: row.indent)
                    let width = frame.width - insets.leading - insets.trailing
                    let font = row.font(in: table)
                    if frame.wraps || row.style == .columnHeader {
                        // Wrapping text gets every line it needs.
                        let needed = pdfSize(Text(verbatim: cell.text).font(font.font)
                            .frame(width: width, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)).height
                        let allowed = CGFloat(cell.lineLimit) * ReportTextMeasure.lineHeight(font)
                        #expect(needed <= allowed + 0.01, "cut: “\(cell.text)”")
                    } else {
                        // A single-line text fits, at worst shrunk to 70 %.
                        let natural = pdfSize(Text(verbatim: cell.text).font(font.font).monospacedDigit().fixedSize()).width
                        #expect(natural * 0.7 <= width, "too wide: “\(cell.text)”")
                    }
                }
            }
        }
    }

    @Test("the PDF has every page, German text with umlauts, page numbers and metadata")
    func pdfDocument() throws {
        let report = TwoYearScenario().report(2026)
        let layout = ReportDocumentLayout(report: report, includesJournal: true)
        let data = try #require(ReportGenerator.pdfData(for: layout))
        let document = try #require(PDFDocument(data: data))

        #expect(document.pageCount == layout.pageCount)
        let bounds = try #require(document.page(at: 0)).bounds(for: .mediaBox)
        #expect(abs(bounds.width - 595.28) < 0.5 && abs(bounds.height - 841.89) < 0.5)

        let attributes = document.documentAttributes ?? [:]
        #expect(attributes[PDFDocumentAttribute.titleAttribute] as? String == "Jahresrechnung 2026")
        #expect(attributes[PDFDocumentAttribute.authorAttribute] as? String == "Luc Muster")
        #expect((attributes[PDFDocumentAttribute.creatorAttribute] as? String)?.hasPrefix("MangoAccounting") == true)

        let pages = (0..<document.pageCount).map {
            (document.page(at: $0)?.string ?? "").precomposedStringWithCanonicalMapping
        }
        #expect(pages[0].contains("Jahresrechnung 2026"))
        #expect(pages[0].contains("Vereinfachte Buchführung nach Art. 957 Abs. 2 OR"))
        #expect(pages[0].contains("Seite 1 von \(layout.pageCount)"))
        #expect(pages[1].contains("Mango Studio"), "running header from page 2")
        let all = pages.joined(separator: "\n")
        for text in ["Flüssige Mittel", "Anlagevermögen", "Veränderung Forderungen aus Lieferungen und Leistungen",
                     "Die Richtigkeit und Vollständigkeit der Angaben bezeugt:", "Ort und Datum", "Unterschrift",
                     "Erstellt am 15.02.2027"] {
            #expect(all.contains(text), "missing: \(text)")
        }
        for booking in report.journal {
            #expect(all.contains(booking.voucherLabel ?? "–"), "journal row \(booking.text)")
        }
    }

    @Test("a long journal reaches the PDF whole: every text, untruncated, on the measured pages")
    func longJournalUntruncated() throws {
        let report = longReport()
        let layout = ReportDocumentLayout(report: report, includesJournal: true)
        let data = try #require(ReportGenerator.pdfData(for: layout))
        let document = try #require(PDFDocument(data: data))
        #expect(document.pageCount == layout.pageCount)

        func normalised(_ text: String) -> String {
            text.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let all = normalised((0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined(separator: " "))
        #expect(!all.contains("…"), "a text was truncated")
        for booking in report.journal {
            #expect(all.contains(normalised(booking.text)), "missing or cut: \(booking.text)")
        }
    }

    @Test("texts many lines long — booking text, trip, counterparty, category — reach the PDF whole")
    func veryLongTextsUntruncated() throws {
        let day = ReportTestSupport.day
        let text = (1...13).map { "Teil \($0): Material und Arbeit für den Umbau im Atelier." }.joined(separator: " ")
        let trip = (1...8).map { "Etappe \($0) Zürich – Winterthur – Schaffhausen, Kundentermin" }.joined(separator: "; ")
        let counterparty = "Genossenschaft für gemeinschaftliche Atelierräume, Werkstätten und Ausstellungsflächen "
            + "der Region Winterthur und Umgebung, Abteilung Liegenschaften und Unterhalt"
        let category = "Unterhalt, Reparaturen und Ersatz von Einrichtungen, Maschinen, Werkzeugen und Geräten "
            + "des Ateliers (ohne aktivierte Anlagen)"
        #expect(text.count >= 600)
        #expect(trip.count >= 400)
        let bookings = [
            ReportTransaction(id: "long-1", date: day(2026, 5, 5), voucherNumber: 1, kind: .expense,
                              category: CategoryDisplay.carExpensesKey, text: text, counterparty: counterparty,
                              amount: 480, kilometres: 640, tripDetails: trip, hasReceipt: true),
            ReportTransaction(id: "long-2", date: day(2026, 6, 6), voucherNumber: 2, kind: .expense,
                              category: category, text: "Reparatur Drehbank", amount: 210, hasReceipt: true),
        ]
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(liquidAssets: 1_000, liabilities: 0, payables: 0), for: 2026)
        let report = AnnualReportBuilder(
            year: 2026, bookings: bookings, assets: [], invoices: [], balanceStore: balance.store,
            identity: ReportIdentity(ownerName: "Test")
        ).build()
        let layout = ReportDocumentLayout(report: report, includesJournal: true)

        // Every page still holds what fits between its header and footer.
        for page in layout.pages {
            let used = page.blocks.reduce(0) { $0 + $1.height }
            #expect(used <= ReportPageMetrics.bodyHeight(onFirstPage: page.number == 1) + 0.01, "page \(page.number)")
        }

        let data = try #require(ReportGenerator.pdfData(for: layout))
        let document = try #require(PDFDocument(data: data))
        // Compared without whitespace: a word longer than its narrow column
        // breaks inside the word ("Genossenschaf t"), which is wrapping, not
        // a cut.
        func compact(_ text: String) -> String {
            text.precomposedStringWithCanonicalMapping.filter { !$0.isWhitespace }
        }
        let all = compact((0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined())
        #expect(!all.contains("…"), "a text was truncated")
        for expected in [text, trip, counterparty, category] {
            #expect(all.contains(compact(expected)), "missing or cut: \(expected.prefix(40))…")
        }
    }
}

@Suite("Balance-sheet amount entry")
struct ReportAmountParserTests {

    @Test("amounts are read as people type them", arguments: [
        ("12500", 12_500.0), ("12’500.50", 12_500.5), ("12'500,50", 12_500.5), ("CHF 1 200", 1_200.0),
        ("-350", -350.0), ("−350.25", -350.25), ("1,234.56", 1_234.56), ("0", 0.0), ("12’007.005", 12_007.01),
        // German style: the last separator is the decimal mark, the other groups thousands.
        ("12.500,50", 12_500.5), ("1.234.567,89", 1_234_567.89), ("-1.234,5", -1_234.5),
        // One separator several times groups thousands.
        ("1.234.567", 1_234_567.0), ("1,234,567", 1_234_567.0),
        // One separator with other than three digits after it is the decimal mark.
        ("12.5", 12.5), ("12,50", 12.5), ("1234.567", 1_234.57), ("0.125", 0.13), ("12.", 12.0), (",5", 0.5),
        // With an apostrophe for the thousands, the separator is the decimal mark.
        ("1’234.567", 1_234.57),
    ])
    func parses(text: String, expected: Double) {
        #expect(ReportAmountParser.parse(text) == expected)
        #expect(ReportAmountParser.read(text) == .amount(expected))
    }

    @Test("one separator before exactly three digits is ambiguous, never divided by 1000",
          arguments: ["1.234", "12,500", "-1.234", "CHF 999.000", " 7.005 "])
    func ambiguous(text: String) {
        #expect(ReportAmountParser.read(text) == .ambiguous)
        #expect(ReportAmountParser.parse(text) == nil)
    }

    @Test("anything else is rejected", arguments: [
        "abc", "12a", "1.2.3", "--5", "CHF", "12.500.50", "1,5.3", "1.234,5,6", ".", "-",
    ])
    func rejects(text: String) {
        #expect(ReportAmountParser.read(text) == .invalid)
        #expect(ReportAmountParser.parse(text) == nil)
    }

    @Test("an empty field is not an amount, and not an error")
    func empty() {
        #expect(ReportAmountParser.read("") == .empty)
        #expect(ReportAmountParser.read("   ") == .empty)
        #expect(ReportAmountParser.parse("") == nil)
    }

    @Test("every amount the field shows reads back as the same amount", arguments: [
        0.0, 5.0, 999.99, 1_000.0, 12_500.5, 1_234_567.89, -350.25, -12_000.0,
    ])
    func roundTrip(amount: Double) {
        #expect(ReportAmountParser.parse(SwissFormat.amount(amount)) == amount)
    }
}

@Suite("Printed year-end lists")
@MainActor
struct ReportPrintedListsTests {

    private let section = "Guthaben und Schulden"

    @Test("the lists are a section of their own, each total printed as its balance-sheet line")
    func listsTieToThePrintedBalanceSheet() throws {
        let report = TwoYearScenario.withWorkAndDeposit().report(2026)
        let layout = ReportDocumentLayout(report: report, includesJournal: false)
        let rows = printedRows(layout)

        let entry = try #require(layout.contents.first { $0.section == .yearEndLists })
        #expect(entry.title == section)
        #expect(entry.number == "6")
        #expect(layout.contents.map(\.section).firstIndex(of: .yearEndLists)
                == layout.contents.map(\.section).firstIndex(of: .receivables).map { $0 + 1 })

        expectLinesSumToTotals(rows, section: section)
        expectLinesSumToTotals(rows, section: "Debitorenliste")
        for (list, line) in [
            ("Flüssige Mittel", "Flüssige Mittel"),
            ("Angefangene Arbeiten", "Angefangene Arbeiten"),
            ("Übrige Forderungen", "Übrige Forderungen"),
            ("Verbindlichkeiten aus Lieferungen und Leistungen", "Verbindlichkeiten aus Lieferungen und Leistungen"),
            ("Darlehen und übrige Verbindlichkeiten", "Darlehen und übrige Verbindlichkeiten"),
        ] {
            let total = try #require(value(rows, section, "Total \(list)"), "no total for \(list)")
            #expect(total == value(rows, "Bilanz", line), "\(list)")
        }
        let debtors = rows.first { $0.section == "Debitorenliste" && $0.style == .total }
        #expect(debtors?.values[4] == value(rows, "Bilanz", "Forderungen aus Lieferungen und Leistungen"))
        #expect(value(rows, "Bilanz", "Angefangene Arbeiten") == 800)
        #expect(value(rows, "Bilanz", "Übrige Forderungen") == 3_000)
        #expect(value(rows, "Bilanz", "Total Aktiven") == value(rows, "Bilanz", "Total Passiven"))
        #expect(value(rows, "Erfolgsrechnung", "Bestandesänderung angefangene Arbeiten") == 800)
        #expect(rows.contains { $0.section == section && $0.label == "Mietkaution Atelier" && $0.values[1] == 3_000 })
    }

    @Test("a total without a list prints as one line marked «nicht aufgeschlüsselt»")
    func notItemisedLine() {
        let report = TwoYearScenario().report(2025)
        let layout = ReportDocumentLayout(report: report, includesJournal: false)
        let rows = printedRows(layout)
        #expect(value(rows, section, "Flüssige Mittel, nicht aufgeschlüsselt") == 12_605)
        #expect(value(rows, "Debitorenliste", "Kundenguthaben ohne Rechnung aus der App, nicht aufgeschlüsselt",
                      column: 4) == 250)
        let notes = layout.pages.flatMap(\.blocks).compactMap { block -> String? in
            if case .paragraph(let paragraph) = block.content { return paragraph.text }
            return nil
        }
        #expect(notes.contains { $0.hasPrefix("«nicht aufgeschlüsselt»") })
    }

    @Test("customer receivables listed by hand follow the invoices in the Debitorenliste")
    func customerLines() {
        let scenario = TwoYearScenario()
        scenario.itemiseFigures()
        let rows = printedRows(ReportDocumentLayout(report: scenario.report(2025), includesJournal: false))
        let debtors = rows.filter { $0.section == "Debitorenliste" }
        #expect(debtors.map(\.label) == [
            "RE-2025-1", "Kundenguthaben ohne Rechnung aus der App", "Hotel Alpenblick",
            "Total Forderungen aus Lieferungen und Leistungen",
        ])
        #expect(debtors.last?.values[4] == 3_250)
    }

    @Test("a list not entered prints «nicht erfasst», as the balance sheet does")
    func listNotEntered() {
        let scenario = TwoYearScenario()
        scenario.itemiseFigures()
        scenario.updateInputs(of: 2026) { $0.clearFigure(.payables) }
        let layout = ReportDocumentLayout(report: scenario.report(2026), includesJournal: false)
        let texts = layout.pages.flatMap(\.blocks).compactMap { block -> [String]? in
            if case .row(let row, _) = block.content,
               row.cells.first?.text == "Total Verbindlichkeiten aus Lieferungen und Leistungen" {
                return row.cells.map(\.text)
            }
            return nil
        }
        #expect(texts == [["Total Verbindlichkeiten aus Lieferungen und Leistungen", "nicht erfasst"]])
    }

    /// The index of the table row whose first cell is `text`.
    private func rowIndex(_ blocks: [ReportBlock], _ text: String, _ style: ReportRow.Style) -> Int? {
        blocks.firstIndex { block in
            if case .row(let row, _) = block.content { return row.style == style && row.cells.first?.text == text }
            return false
        }
    }

    /// The blocks of the year-end lists section, from its title to its notes.
    private func yearEndSection(_ report: AnnualReport) throws -> [ReportBlock] {
        let blocks = ReportBlockBuilder(report: report, includesJournal: false).build().blocks
        let start = try #require(blocks.firstIndex { $0.section == .yearEndLists })
        let end = blocks[(start + 1)...].firstIndex { $0.section != nil } ?? blocks.endIndex
        return Array(blocks[start..<end])
    }

    @Test("a short list moves to the next page whole instead of leaving its title and first line behind")
    func shortListsStayTogether() throws {
        let scenario = TwoYearScenario()
        scenario.itemiseFigures()
        scenario.updateInputs(of: 2026) {
            $0.setLines([
                BalanceSheetLine(name: "UBS Geschäftskonto", amount: 40_000),
                BalanceSheetLine(name: "PostFinance", amount: 2_000),
                BalanceSheetLine(name: "Kasse", amount: 225),
            ], for: .liquidAssets)
        }
        // Something else fills the top of the page; the page ends just after
        // the first line of bank and cash.
        let blocks = [ReportBlock(content: .spacer, height: 100)] + (try yearEndSection(scenario.report(2026)))
        let title = try #require(rowIndex(blocks, "Flüssige Mittel", .group))
        let total = try #require(rowIndex(blocks, "Total Flüssige Mittel", .total))
        #expect(total == title + 4)
        let firstPage = blocks[...(title + 1)].reduce(0) { $0 + $1.height } + 1

        let pages = ReportPaginator.paginate(
            blocks, firstPageHeight: firstPage, pageHeight: ReportPageMetrics.bodyHeight(onFirstPage: false)
        )
        #expect(pages.count == 2)
        #expect(pages.first == [blocks[0]], "the section title goes along with its first list")
        let page = { (index: Int) in pages.firstIndex { $0.contains(blocks[index]) } }
        #expect(page(title) == 1)
        #expect(page(total) == 1)
    }

    @Test("a list longer than a third of a page breaks like any table, its title kept with its first line")
    func longListsBreak() throws {
        let scenario = TwoYearScenario()
        scenario.itemiseFigures()
        scenario.updateInputs(of: 2026) {
            $0.setLines((1...60).map { BalanceSheetLine(name: "Darlehen \($0)", amount: 100) }, for: .liabilities)
        }
        let blocks = try yearEndSection(scenario.report(2026))
        let title = try #require(rowIndex(blocks, "Darlehen und übrige Verbindlichkeiten", .group))
        let total = try #require(rowIndex(blocks, "Total Darlehen und übrige Verbindlichkeiten", .total))
        #expect(blocks[title...total].reduce(0) { $0 + $1.height } > ReportBlockBuilder.maxKeptGroupHeight)
        #expect(blocks[title].keepWithNext)
        #expect(blocks[(title + 1)..<(total - 1)].allSatisfy { !$0.keepWithNext })
        #expect(blocks[total - 1].keepWithNext, "the last line stays with the total")

        let payablesTitle = try #require(rowIndex(blocks, "Verbindlichkeiten aus Lieferungen und Leistungen", .group))
        let payablesTotal = try #require(rowIndex(blocks, "Total Verbindlichkeiten aus Lieferungen und Leistungen", .total))
        #expect(blocks[payablesTitle..<payablesTotal].allSatisfy { $0.keepWithNext })
    }
}
