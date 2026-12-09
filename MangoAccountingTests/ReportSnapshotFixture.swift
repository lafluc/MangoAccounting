//
//  ReportSnapshotFixture.swift
//  MangoAccountingTests
//
//  The annual-report screens of `ScreenSnapshotTests`: the snapshot fixture's
//  bookings and assets plus invoices, balance-sheet figures, an archived and
//  closed previous year — kept in stores of their own, so rendering never
//  touches the app's archive or settings.
//
//  The balance-sheet figures follow from the fixture's cash movements (bank
//  30’000 at the start of last year, the vehicle partly financed by a loan
//  of 10’000, 2’000 of it repaid this year), so the equity reconciliation of
//  both years ties. This year's figures are itemised lists; they add a
//  customer receivable and work in progress not invoiced in the app, which
//  count in the result as well as in the balance sheet, so the
//  reconciliation still ties. Last year's figures are single totals, as
//  entered before the lists existed (not itemised).
//
//  The stock screens add a stock of goods and materials on 31 December of
//  both years and goods taken for private use this year (ESTV Form 15a,
//  Ziffern 2 and 1 b). The stock changes the result and the closing equity
//  by the same amount, and the own goods are revenue and a withdrawal at
//  once, so the reconciliation still ties there too.
//

import SwiftUI
import XCTest
@testable import MangoAccounting

@MainActor
enum ReportSnapshots {

    static let suiteName = "MangoReportSnapshots"

    static let identity = ReportIdentity(
        ownerName: "Luc Muster", firmName: "Mango Studio", addressLines: ["Musterweg 2", "8000 Zürich"],
        uid: "CHE-123.456.788"
    )

    struct Stores {
        let balance: BalanceSheetStore
        let documents: DocumentStore
        let yearLock: FiscalYearLock
    }

    /// Fresh stores seeded for the fixture's year and the year before.
    static func stores(for fixture: SnapshotFixture) -> Stores {
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let balance = BalanceSheetStore(defaults: defaults)
        let year = fixture.year
        balance.set(BalanceSheetInputs(
            liquidAssets: 6_610, liabilities: 10_000, payables: 0, otherReceivables: 0,
            openingLiquidAssets: 30_000, openingLiabilities: 0, openingPayables: 0, openingOtherReceivables: 0
        ), for: year - 1)
        var current = BalanceSheetInputs()
        current.setLines([
            BalanceSheetLine(name: "PostFinance Geschäftskonto", note: "Kontoauszug vom 31.12.", amount: 4_655.75),
            BalanceSheetLine(name: "Kasse", amount: 100),
        ], for: .liquidAssets)
        current.setLines(receivableLines, for: .otherReceivables)
        current.setLines([
            BalanceSheetLine(name: "Swisscom (Schweiz) AG", note: "Rechnung Dezember", amount: 180),
        ], for: .payables)
        current.setLines([
            BalanceSheetLine(name: "Garage Muster AG", note: "Fahrzeugdarlehen, Restschuld", amount: 8_000),
        ], for: .liabilities)
        balance.set(current, for: year)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MangoReportSnapshots")
        try? FileManager.default.removeItem(at: root)
        let documents = DocumentStore(rootDirectory: root)
        let pdf = Data("%PDF-1.4 snapshot".utf8)
        let yearText = FiscalCalendar.yearText(year)
        let previousText = FiscalCalendar.yearText(year - 1)
        let entries = [
            ReportTestSupport.invoice("RE-\(yearText)-012", client: "Bäckerei Muster AG", total: 4_720,
                                      issued: fixture.date(0, 11, 20), due: fixture.date(0, 12, 20)),
            ReportTestSupport.invoice("RE-\(yearText)-009", client: "ZHAW", total: 900,
                                      issued: fixture.date(0, 9, 1), due: fixture.date(0, 10, 1), paid: fixture.date(0, 9, 20)),
            ReportTestSupport.invoice("RE-\(previousText)-004", client: "Café Sprüngli", total: 1_500,
                                      issued: fixture.date(-1, 10, 20), paid: fixture.date(-1, 11, 10)),
            ReportTestSupport.invoice("RE-\(FiscalCalendar.yearText(year - 2))-07", client: "Hotel Alpenblick", total: 450,
                                      issued: fixture.date(-2, 6, 1), tracked: nil),
            SavedDocument(number: previousText, fileName: ReportArchive.fileName(for: previousText),
                          date: ReportArchive.documentDate(for: year - 1), type: .report),
        ]
        for entry in entries {
            _ = try? documents.save(document: entry, data: pdf)
        }

        let yearLock = FiscalYearLock(defaults: defaults)
        yearLock.close(year - 1, context: nil, now: fixture.date(0, 3, 15))
        return Stores(balance: balance, documents: documents, yearLock: yearLock)
    }

    /// Categories of their own, without marks: never the app's.
    static func categories() -> CategoryManager {
        let name = "MangoReportSnapshotCategories"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return CategoryManager(defaults: defaults)
    }

    /// This year's receivables not invoiced in the app: one customer
    /// receivable and one piece of work in progress.
    static let receivableLines = [
        BalanceSheetLine(name: "Velo Huber GmbH", note: "Rechnung aus Excel vom 15.12.", amount: 650, kind: .customer),
        BalanceSheetLine(name: "Bäckerei Muster AG", note: "Website, 2. Etappe, noch nicht verrechnet",
                         amount: 1_200, kind: .workInProgress),
    ]

    static func report(for fixture: SnapshotFixture) -> AnnualReport {
        let stores = stores(for: fixture)
        return AnnualReportBuilder(
            year: fixture.year,
            transactions: Array(fixture.transactions.values),
            assets: Array(fixture.assets.values),
            invoices: stores.documents.listDocuments(),
            balanceStore: stores.balance,
            identity: identity,
            generatedAt: fixture.date(0, 11, 22)
        ).build()
    }

    /// The whole Annual Report tab with every section open.
    static func screen(for fixture: SnapshotFixture) -> AnyView {
        let stores = stores(for: fixture)
        return AnyView(NavigationStack {
            AnnualReportView(
                balanceStore: stores.balance, documentStore: stores.documents, yearLock: stores.yearLock,
                expandedSections: Set(ReportSectionID.allCases),
                categories: categories()
            )
        })
    }

    /// The previous year, closed and archived: its figures are read-only.
    static func closedYearScreen(for fixture: SnapshotFixture) -> AnyView {
        let stores = stores(for: fixture)
        return AnyView(NavigationStack {
            AnnualReportView(
                balanceStore: stores.balance, documentStore: stores.documents, yearLock: stores.yearLock,
                expandedSections: [], selectedYear: fixture.year - 1,
                categories: categories()
            )
        })
    }

    /// The equity card while the bank balance is missing: the private-
    /// difference choice is stored but cannot apply.
    static func blockedEquityCard(for fixture: SnapshotFixture) -> AnyView {
        let stores = stores(for: fixture)
        var inputs = stores.balance.inputs(for: fixture.year) ?? BalanceSheetInputs()
        inputs.clearFigure(.liquidAssets)
        inputs.treatDifferenceAsPrivate = true
        stores.balance.set(inputs, for: fixture.year)
        let report = AnnualReportBuilder(
            year: fixture.year,
            transactions: Array(fixture.transactions.values),
            assets: Array(fixture.assets.values),
            invoices: stores.documents.listDocuments(),
            balanceStore: stores.balance,
            identity: identity,
            generatedAt: fixture.date(0, 11, 22)
        ).build()
        return AnyView(
            ReportEquityCard(report: report, treatsDifferenceAsPrivate: .constant(report.equity.isDifferenceTreatedAsPrivate))
                .padding(20)
                .frame(width: 420, alignment: .top)
                .background(AppTheme.background)
        )
    }

    /// The sheet that edits the receivables list, with a line of each kind.
    static func listEditorSheet(for fixture: SnapshotFixture) -> AnyView {
        let lines = receivableLines + [
            BalanceSheetLine(name: "Immobilien Zürich AG", note: "Mietkaution Atelier", amount: 3_000, kind: .other),
        ]
        return AnyView(NavigationStack {
            BalanceListEditorSheet(
                list: .otherReceivables, opening: false, year: fixture.year, figure: .itemised(lines),
                save: { _ in .saved }, delete: { .saved }
            )
        })
    }

    /// The sheet for a figure entered as one total before the lists existed:
    /// the total waits as a line without a name.
    static func notItemisedListSheet(for fixture: SnapshotFixture) -> AnyView {
        AnyView(NavigationStack {
            BalanceListEditorSheet(
                list: .liquidAssets, opening: false, year: fixture.year, figure: .notItemised(4_755.75),
                save: { _ in .saved }, delete: { .saved }
            )
        })
    }

    /// The PDF preview sheet.
    static func previewSheet(for fixture: SnapshotFixture) -> AnyView {
        let layout = ReportDocumentLayout(report: report(for: fixture), includesJournal: true)
        let preview = ReportPreview(
            year: fixture.year, data: ReportGenerator.pdfData(for: layout) ?? Data(),
            pageCount: layout.pageCount, includesJournal: true
        )
        return AnyView(ReportPreviewSheet(
            preview: preview, archivedVersions: [], save: { throw CocoaError(.featureUnsupported) },
            onSaved: { _ in }, onClose: {}
        ))
    }

    /// The previous year's printed report, whose figures were typed in as
    /// totals before the lists existed: the page with its year-end lists as
    /// the screen's image, and the customer-receivables page, when another one,
    /// attached as "NN-<screen>-<page>-light".
    static func legacyListPages(for fixture: SnapshotFixture, screenName: String) -> AnyView {
        let stores = stores(for: fixture)
        let report = AnnualReportBuilder(
            year: fixture.year - 1,
            transactions: Array(fixture.transactions.values),
            assets: Array(fixture.assets.values),
            invoices: stores.documents.listDocuments(),
            balanceStore: stores.balance,
            identity: identity,
            generatedAt: fixture.date(0, 11, 22)
        ).build()
        let layout = ReportDocumentLayout(report: report, includesJournal: false)
        let listsPage = layout.sectionPages[.yearEndLists] ?? 1
        let index = ScreenSnapshotTests.screens.firstIndex { $0.name == screenName } ?? 0
        if let receivablesPage = layout.sectionPages[.receivables], receivablesPage != listsPage,
           let png = ScreenSnapshotTests.renderPage(AnnualReportPDFView(layout: layout, pageNumber: receivablesPage)) {
            XCTContext.runActivity(named: "Kundenguthaben of the previous year") { activity in
                let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
                attachment.name = String(format: "%02d-%@-%d-light", index, screenName, receivablesPage)
                attachment.lifetime = .keepAlways
                activity.add(attachment)
            }
        }
        return AnyView(AnnualReportPDFView(layout: layout, pageNumber: listsPage))
    }

    /// Page 1 of the printed report as the screen's image. Every further page
    /// is attached as "NN-<screen>-<page>-light" (NN as the harness numbers
    /// the screen, "-1" replaced by the page number), and the PDF itself as
    /// "NN-<screen>-document".
    static func printedPages(for fixture: SnapshotFixture, screenName: String) -> AnyView {
        pages(of: report(for: fixture), includesJournal: true, screenName: screenName)
    }

    static func pages(of report: AnnualReport, includesJournal: Bool, screenName: String) -> AnyView {
        let layout = ReportDocumentLayout(report: report, includesJournal: includesJournal)
        let index = ScreenSnapshotTests.screens.firstIndex { $0.name == screenName } ?? 0
        let stem = String(format: "%02d-%@", index, String(screenName.dropLast(2)))

        XCTContext.runActivity(named: "Annual report, \(layout.pageCount) pages") { activity in
            for page in layout.pages.dropFirst() {
                guard let png = ScreenSnapshotTests.renderPage(AnnualReportPDFView(layout: layout, pageNumber: page.number))
                else {
                    XCTFail("page \(page.number) could not be rendered")
                    continue
                }
                let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
                attachment.name = "\(stem)-\(page.number)-light"
                attachment.lifetime = .keepAlways
                activity.add(attachment)
            }
            guard let pdf = ReportGenerator.pdfData(for: layout) else {
                XCTFail("the PDF could not be created")
                return
            }
            let attachment = XCTAttachment(data: pdf, uniformTypeIdentifier: "com.adobe.pdf")
            attachment.name = "\(stem)-document"
            attachment.lifetime = .keepAlways
            activity.add(attachment)
        }
        return AnyView(AnnualReportPDFView(layout: layout, pageNumber: 1))
    }

    // MARK: - Stock of goods and own goods

    /// The stock on 31 December of this year: two kinds of material.
    static let stockLines = [
        BalanceSheetLine(name: "Fotopapier A3, matt", note: "12 Packungen à 38.00", amount: 456),
        BalanceSheetLine(name: "Bilderrahmen 30 × 40", note: "20 Stück à 14.50", amount: 290),
    ]

    /// The stock on 31 December of last year, this year's opening stock.
    static let previousStockLines = [
        BalanceSheetLine(name: "Fotopapier A3, matt", note: "20 Packungen à 38.00", amount: 760),
    ]

    /// Goods taken for private use this year, at the price charged elsewhere.
    static let ownGoodsLines = [
        BalanceSheetLine(name: "Fotodrucke für die Wohnung", note: "6 Stück A3", amount: 240),
        BalanceSheetLine(name: "Bilderrahmen 30 × 40", note: "2 Stück", amount: 58),
    ]

    /// The fixture's stores with the stock of both years and this year's own
    /// goods.
    static func storesWithStock(for fixture: SnapshotFixture) -> Stores {
        let stores = stores(for: fixture)
        var previous = stores.balance.inputs(for: fixture.year - 1) ?? BalanceSheetInputs()
        previous.setLines(previousStockLines, for: .stock)
        stores.balance.set(previous, for: fixture.year - 1)
        var current = stores.balance.inputs(for: fixture.year) ?? BalanceSheetInputs()
        current.setLines(stockLines, for: .stock)
        current.setLines(ownGoodsLines, for: .ownGoodsUse)
        current.setLines(payableLinesWithGoods, for: .payables)
        stores.balance.set(current, for: fixture.year)
        return stores
    }

    /// This year's unpaid supplier invoices: one for goods, one other.
    static let payableLinesWithGoods = [
        BalanceSheetLine(name: "Papeterie Zürich AG", note: "Fotopapier, Rechnung 4711", amount: 320,
                         payableKind: .goodsAndMaterials),
        BalanceSheetLine(name: "Swisscom (Schweiz) AG", note: "Rechnung Dezember", amount: 180),
    ]

    /// The Annual Report tab with the stock and the own goods, every section
    /// open.
    static func stockScreen(for fixture: SnapshotFixture) -> AnyView {
        let stores = storesWithStock(for: fixture)
        return AnyView(NavigationStack {
            AnnualReportView(
                balanceStore: stores.balance, documentStore: stores.documents, yearLock: stores.yearLock,
                expandedSections: Set(ReportSectionID.allCases),
                categories: categories()
            )
        })
    }

    /// The printed report with the stock and the own goods, without the
    /// journal: page 1 as the screen's image, the others attached.
    static func stockPages(for fixture: SnapshotFixture, screenName: String) -> AnyView {
        let stores = storesWithStock(for: fixture)
        let report = AnnualReportBuilder(
            year: fixture.year,
            transactions: Array(fixture.transactions.values),
            assets: Array(fixture.assets.values),
            invoices: stores.documents.listDocuments(),
            balanceStore: stores.balance,
            identity: identity,
            generatedAt: fixture.date(0, 11, 22)
        ).build()
        return pages(of: report, includesJournal: false, screenName: screenName)
    }

    /// The sheet that edits the stock on 31 December.
    static func stockListEditorSheet(for fixture: SnapshotFixture) -> AnyView {
        AnyView(NavigationStack {
            BalanceListEditorSheet(
                list: .stock, opening: false, year: fixture.year, figure: .itemised(stockLines),
                save: { _ in .saved }, delete: { .saved }
            )
        })
    }

    /// The sheet that edits the goods taken for private use during the year.
    static func ownGoodsListEditorSheet(for fixture: SnapshotFixture) -> AnyView {
        AnyView(NavigationStack {
            BalanceListEditorSheet(
                list: .ownGoodsUse, opening: false, year: fixture.year, figure: .itemised(ownGoodsLines),
                save: { _ in .saved }, delete: { .saved }
            )
        })
    }
}

// MARK: - Unreadable figures, the opening stock, goods debts

extension ReportSnapshots {

    /// Replaces the stored figures of `year` with `json`, as a later version
    /// of the app might have written them.
    private static func storeFigures(_ json: String, for year: Int) {
        let defaults = UserDefaults(suiteName: suiteName)!
        let stored = defaults.data(forKey: BalanceSheetStore.storageKey) ?? Data("{}".utf8)
        var members = Dictionary(uniqueKeysWithValues: (JSONObjectSlices.members(of: stored) ?? []).map { ($0.key, $0.value) })
        members[String(year)] = Data(json.utf8)
        defaults.set(JSONObjectSlices.object(members), forKey: BalanceSheetStore.storageKey)
    }

    private static func buildReport(_ stores: Stores, year: Int, fixture: SnapshotFixture) -> AnnualReport {
        AnnualReportBuilder(
            year: year,
            transactions: Array(fixture.transactions.values),
            assets: Array(fixture.assets.values),
            invoices: stores.documents.listDocuments(),
            balanceStore: stores.balance,
            identity: identity,
            closedOn: stores.yearLock.closedDate(year),
            isClosed: stores.yearLock.isClosed(year),
            generatedAt: fixture.date(0, 11, 22)
        ).build()
    }

    /// The key figures, the equity card and the checklist of a year whose
    /// stored figures cannot be read.
    static func unreadableYear(for fixture: SnapshotFixture) -> AnyView {
        let stores = stores(for: fixture)
        storeFigures(#"{"liquidAssets":"viertausend"}"#, for: fixture.year)
        let report = buildReport(stores, year: fixture.year, fixture: fixture)
        return AnyView(ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ReportKeyFigures(report: report)
                ReportEquityCard(report: report, treatsDifferenceAsPrivate: .constant(false))
                ReportChecklistCard(report: report) { _ in }
            }
            .padding(24)
        })
    }

    /// The Annual Report tab on last year, which is closed but whose stored
    /// closing entry cannot be read.
    static func closedWithoutDate(for fixture: SnapshotFixture) -> AnyView {
        let stores = stores(for: fixture)
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.set(Data(#"{"\#(fixture.year - 1)":{"when":"März"}}"#.utf8), forKey: FiscalYearLock.storageKey)
        let yearLock = FiscalYearLock(defaults: defaults)
        return AnyView(NavigationStack {
            AnnualReportView(
                balanceStore: stores.balance, documentStore: stores.documents, yearLock: yearLock,
                expandedSections: [], selectedYear: fixture.year - 1,
                categories: categories()
            )
        })
    }

    /// The balance-sheet card of a year that keeps a stock while last year's
    /// year-end figures have none: the stock on 1 January is entered here.
    static func openingStockCard(for fixture: SnapshotFixture) -> AnyView {
        let stores = stores(for: fixture)
        var current = stores.balance.inputs(for: fixture.year) ?? BalanceSheetInputs()
        current.setLines(stockLines, for: .stock)
        current.setLines(previousStockLines, for: .stock, opening: true)
        stores.balance.set(current, for: fixture.year)
        let report = buildReport(stores, year: fixture.year, fixture: fixture)
        let editor = ReportBalanceEditor(year: fixture.year, store: stores.balance, isLocked: false)
        return AnyView(ScrollView {
            ReportBalanceInputsCard(report: report, editor: editor).padding(24)
        })
    }

    /// The sheet that edits the unpaid supplier invoices, one for goods.
    static func payablesListEditorSheet(for fixture: SnapshotFixture) -> AnyView {
        AnyView(NavigationStack {
            BalanceListEditorSheet(
                list: .payables, opening: false, year: fixture.year, figure: .itemised(payableLinesWithGoods),
                save: { _ in .saved }, delete: { .saved }
            )
        })
    }

    /// The income statement of a VAT-registered business: its notes say how
    /// VAT is counted and state the VAT on the year's invoices.
    static func vatNotes(for fixture: SnapshotFixture) -> AnyView {
        let stores = stores(for: fixture)
        var vatIdentity = identity
        vatIdentity.vatNumber = "\(identity.uid) MWST"
        vatIdentity.isVATRegistered = true
        let documents = stores.documents.listDocuments()
        var builder = AnnualReportBuilder(
            year: fixture.year,
            transactions: Array(fixture.transactions.values),
            assets: Array(fixture.assets.values),
            invoices: documents,
            balanceStore: stores.balance,
            identity: vatIdentity,
            generatedAt: fixture.date(0, 11, 22)
        )
        builder.invoicedVAT = InvoicedVAT.of(year: fixture.year, documents: documents) { stores.documents.draft(for: $0) }
        let report = builder.build()
        return AnyView(ScrollView {
            ReportStatementSections(report: report, expanded: .constant([.incomeStatement])).padding(24)
        })
    }

    /// The thresholds card while last year's year-end figures cannot be
    /// read: both revenues are incomplete.
    static func incompleteThresholds(for fixture: SnapshotFixture) -> AnyView {
        var figures = ReceivableFigures()
        figures.unreadableYearEnds = [fixture.year - 1]
        let standings = [
            ThresholdYearStanding(year: fixture.year, revenue: 84_250, isIncomplete: true),
            ThresholdYearStanding(year: fixture.year - 1, revenue: 61_900, isIncomplete: true),
        ]
        return AnyView(VStack {
            ThresholdsCard(standings: standings, year: fixture.year, figures: figures)
            Spacer(minLength: 0)
        }
        .padding(24))
    }
}
