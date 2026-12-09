//
//  TaxRuleSnapshots.swift
//  MangoAccountingTests
//
//  The screens of the tax rules for `ScreenSnapshotTests`: categories marked
//  "Goods and materials" and "Not VAT turnover"; a year with goods, in the
//  app and printed (ESTV Form 15a, items 2, 3 and 9); a stock that is
//  expected but not entered; the VAT liability from 1 January after a year
//  that reached CHF 100'000; a first year converted to a full year (MWSTV
//  Art. 9 Abs. 3), in the checklist, printed and on the dashboard; the
//  thresholds of a VAT-registered business; the business start in Settings;
//  the invoice form's warning beside the "not subject to VAT" note, for a
//  year as booked and for a first year converted to a full year; and the
//  receivables list with lines marked "Not VAT turnover".
//
//  Every screen keeps its figures in stores of its own, so rendering never
//  touches the app's data or settings.
//

import CoreData
import SwiftUI
import XCTest
@testable import MangoAccounting

@MainActor
enum TaxRuleSnapshots {

    static let screens: [ScreenSnapshotTests.Screen] = [
        // The width the sheet opens at.
        .init(name: "categories-marked", size: CGSize(width: 500, height: 1000)) { fixture in
            AnyView(CategoryManagementSheet(categoryManager: markedCategories(language: fixture.language)))
        },
        .init(name: "annual-report-goods", size: CGSize(width: 1000, height: 1800)) { fixture in
            AnyView(ScrollView {
                ReportStatementSections(report: goodsReport(for: fixture), expanded: .constant([.incomeStatement]))
                    .padding(24)
            })
        },
        .init(name: "annual-report-pdf-goods-1", isDocumentPage: true) { fixture in
            ReportSnapshots.pages(of: goodsReport(for: fixture), includesJournal: false,
                                  screenName: "annual-report-pdf-goods-1")
        },
        .init(name: "annual-report-stock-expected", size: CGSize(width: 1000, height: 1400)) { fixture in
            stockExpected(for: fixture)
        },
        .init(name: "annual-report-vat-liable", size: CGSize(width: 1000, height: 900)) { fixture in
            AnyView(ScrollView {
                ReportChecklistCard(report: vatLiableReport(for: fixture)) { _ in }.padding(24)
            })
        },
        .init(name: "annual-report-first-year", size: CGSize(width: 1000, height: 800)) { fixture in
            AnyView(ScrollView {
                ReportChecklistCard(report: firstYearReport(for: fixture)) { _ in }.padding(24)
            })
        },
        .init(name: "annual-report-pdf-first-year", isDocumentPage: true) { fixture in
            let layout = ReportDocumentLayout(report: firstYearReport(for: fixture), includesJournal: false)
            return AnyView(AnnualReportPDFView(layout: layout, pageNumber: layout.sectionPages[.incomeStatement] ?? 1))
        },
        .init(name: "dashboard-thresholds-first-year", size: CGSize(width: 640, height: 480)) { fixture in
            let standings = [
                ThresholdYearStanding(year: fixture.year, revenue: firstYearRevenue, vatRevenue: firstYearVATRevenue,
                                      activeMonths: BusinessStart.activeMonths(in: fixture.year, start: businessStart(fixture))),
                ThresholdYearStanding(year: fixture.year - 1, revenue: 0),
            ]
            return thresholdsCard(standings, year: fixture.year, isVATRegistered: false)
        },
        .init(name: "dashboard-thresholds-registered", size: CGSize(width: 640, height: 440)) { fixture in
            let standings = [
                ThresholdYearStanding(year: fixture.year, revenue: 112_400),
                ThresholdYearStanding(year: fixture.year - 1, revenue: 96_800),
            ]
            return thresholdsCard(standings, year: fixture.year, isVATRegistered: true)
        },
        .init(name: "settings-business-start", size: CGSize(width: 680, height: 950)) { fixture in
            AnyView(
                Form {
                    BusinessSettingsSection()
                    VATSettingsSection()
                }
                .formStyle(.grouped)
                .defaultAppStorage(settings(start: businessStart(fixture)))
            )
        },
        .init(name: "invoice-form-vat-warning", size: CGSize(width: 1000, height: 2000)) { fixture in
            invoiceFormWithWarning(for: fixture)
        },
        .init(name: "invoice-vat-warning-texts", size: CGSize(width: 640, height: 320)) { fixture in
            invoiceWarningTexts(for: fixture)
        },
        // The width the sheet opens at.
        .init(name: "balance-list-vat-mark", size: CGSize(width: 680, height: 620)) { fixture in
            receivablesWithVATMark(for: fixture)
        },
    ]

    /// The names of `screens`, in order, for `ScreenSnapshotTests.workstreamScreens`.
    nonisolated static let names = [
        "categories-marked", "annual-report-goods", "annual-report-pdf-goods-1", "annual-report-stock-expected",
        "annual-report-vat-liable", "annual-report-first-year", "annual-report-pdf-first-year",
        "dashboard-thresholds-first-year", "dashboard-thresholds-registered", "settings-business-start",
        "invoice-form-vat-warning", "invoice-vat-warning-texts", "balance-list-vat-mark",
    ]

    // MARK: - Category marks

    /// Defaults of their own, emptied first.
    private static func emptyDefaults(_ name: String) -> UserDefaults {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// The standard categories with the materials marked "Goods and
    /// materials" and the other income marked "Not VAT turnover".
    private static func markedCategories(language: String) -> CategoryManager {
        let manager = CategoryManager(defaults: emptyDefaults("MangoTaxRuleSnapshotCategories"))
        manager.addSwissStandardCategories(language: language == "en" ? "en" : "de")
        let presets = SwissCategoryPresets.presets(for: language == "en" ? "en" : "de")
        if let materials = presets.expense.first { manager.setMark(.goodsAndMaterials, on: materials, true) }
        if let other = presets.income.last { manager.setMark(.notVATTurnover, on: other, true) }
        return manager
    }

    // MARK: - A year with goods

    /// The goods category of the fixture's bookings and the income that is
    /// teaching (MWSTG Art. 21 Abs. 2 Ziff. 11).
    private static let goodsCategory = "Materials and goods"
    private static let teachingCategory = "Other income"

    private static var goodsMarks: CategoryMarks {
        var marks = CategoryMarks()
        marks.set(.goodsAndMaterials, goodsCategory, true)
        marks.set(.notVATTurnover, teachingCategory, true)
        return marks
    }

    /// The fixture's bookings, as the report reads them.
    private static func bookings(of fixture: SnapshotFixture) -> [ReportTransaction] {
        fixture.transactions.values.compactMap(ReportTransaction.init)
    }

    /// The stock and own goods of `ReportSnapshots.storesWithStock`, the
    /// goods debts among the supplier invoices, and two goods purchases.
    private static func goodsReport(for fixture: SnapshotFixture) -> AnnualReport {
        let stores = ReportSnapshots.storesWithStock(for: fixture)
        let purchases = [
            ReportTransaction(date: fixture.date(0, 2, 12), kind: .expense, category: goodsCategory,
                              text: "Fotopapier A3, 30 Packungen", counterparty: "Papeterie Zürich AG",
                              amount: 1_140, hasReceipt: true),
            ReportTransaction(date: fixture.date(0, 9, 3), kind: .expense, category: goodsCategory,
                              text: "Bilderrahmen 30 × 40, 40 Stück", counterparty: "Rahmen Huber AG",
                              amount: 580, hasReceipt: true),
        ]
        var builder = AnnualReportBuilder(
            year: fixture.year,
            bookings: bookings(of: fixture) + purchases,
            assets: fixture.assets.values.map { $0.depreciable() },
            invoices: stores.documents.listDocuments(),
            balanceStore: stores.balance,
            identity: ReportSnapshots.identity,
            generatedAt: fixture.date(0, 11, 22)
        )
        builder.categoryMarks = goodsMarks
        return builder.build()
    }

    // MARK: - A stock that is expected

    /// Last year ended with a stock; this year's stock and own goods are not
    /// entered. The stock is expected (orange, with a warning), the own
    /// goods are not (grey); both offer "Enter None".
    private static func stockExpected(for fixture: SnapshotFixture) -> AnyView {
        let stores = ReportSnapshots.stores(for: fixture)
        var previous = stores.balance.inputs(for: fixture.year - 1) ?? BalanceSheetInputs()
        previous.setLines(ReportSnapshots.previousStockLines, for: .stock)
        stores.balance.set(previous, for: fixture.year - 1)
        let report = AnnualReportBuilder(
            year: fixture.year,
            bookings: bookings(of: fixture),
            assets: fixture.assets.values.map { $0.depreciable() },
            invoices: stores.documents.listDocuments(),
            balanceStore: stores.balance,
            identity: ReportSnapshots.identity,
            generatedAt: fixture.date(0, 11, 22)
        ).build()
        let editor = ReportBalanceEditor(year: fixture.year, store: stores.balance, isLocked: false)
        return AnyView(ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ReportBalanceInputsCard(report: report, editor: editor)
                ReportChecklistCard(report: report) { _ in }
            }
            .padding(24)
        })
    }

    // MARK: - VAT liability from 1 January

    /// A business not registered for VAT whose revenue last year reached
    /// CHF 100'000: liable from 1 January of this year.
    private static func vatLiableReport(for fixture: SnapshotFixture) -> AnnualReport {
        let stores = ReportSnapshots.stores(for: fixture)
        let contract = ReportTransaction(
            date: fixture.date(-1, 6, 30), kind: .income, category: "Service revenue",
            text: "Corporate Design, Jahresauftrag", counterparty: "Bäckerei Muster AG", amount: 104_000, hasReceipt: true
        )
        return AnnualReportBuilder(
            year: fixture.year,
            bookings: bookings(of: fixture) + [contract],
            assets: fixture.assets.values.map { $0.depreciable() },
            invoices: stores.documents.listDocuments(),
            balanceStore: stores.balance,
            identity: ReportSnapshots.identity,
            generatedAt: fixture.date(0, 11, 22)
        ).build()
    }

    // MARK: - The first year

    /// The business started on 16 April: 8.5 months of the year.
    private static func businessStart(_ fixture: SnapshotFixture) -> Date {
        fixture.date(0, 4, 16)
    }

    /// The first year's revenue, and the VAT turnover without the teaching.
    private static let firstYearRevenue: Double = 78_300
    private static let firstYearVATRevenue: Double = 74_300

    /// A business that started on 16 April with no figures before: its VAT
    /// turnover of 74'300, converted to a full year, reaches CHF 100'000.
    private static func firstYearReport(for fixture: SnapshotFixture) -> AnnualReport {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MangoTaxRuleSnapshots")
        try? FileManager.default.removeItem(at: root)
        let bookings = [
            ReportTransaction(date: fixture.date(0, 5, 2), kind: .income, category: "Service revenue",
                              text: "Website", counterparty: "Bäckerei Muster AG", amount: 38_000, hasReceipt: true),
            ReportTransaction(date: fixture.date(0, 9, 15), kind: .income, category: "Service revenue",
                              text: "Corporate Design", counterparty: "Hotel Alpenblick", amount: 36_300, hasReceipt: true),
            ReportTransaction(date: fixture.date(0, 10, 20), kind: .income, category: teachingCategory,
                              text: "Kurs Bildbearbeitung", counterparty: "ZHAW", amount: firstYearRevenue - firstYearVATRevenue,
                              hasReceipt: true),
            ReportTransaction(date: fixture.date(0, 5, 1), kind: .expense, category: "Rent and premises",
                              text: "Atelier", counterparty: "Immo AG", amount: 7_200, hasReceipt: true),
        ]
        var identity = ReportSnapshots.identity
        identity.businessStart = businessStart(fixture)
        var builder = AnnualReportBuilder(
            year: fixture.year,
            bookings: bookings,
            assets: [],
            invoices: DocumentStore(rootDirectory: root).listDocuments(),
            balanceStore: BalanceSheetStore(defaults: emptyDefaults("MangoTaxRuleSnapshotBalance")),
            identity: identity,
            generatedAt: fixture.date(0, 11, 22)
        )
        builder.categoryMarks = goodsMarks
        return builder.build()
    }

    // MARK: - Dashboard and Settings

    private static func thresholdsCard(_ standings: [ThresholdYearStanding], year: Int, isVATRegistered: Bool) -> AnyView {
        AnyView(VStack {
            ThresholdsCard(standings: standings, year: year, figures: ReceivableFigures(), isVATRegistered: isVATRegistered)
            Spacer(minLength: 0)
        }
        .padding(24))
    }

    /// Settings with a name, a UID and the business start.
    private static func settings(start: Date) -> UserDefaults {
        let defaults = emptyDefaults("MangoTaxRuleSnapshotSettings")
        defaults.set("Luc Muster", forKey: "name")
        defaults.set("CHE-123.456.788", forKey: "uid")
        defaults.set(BusinessStart.text(of: start, in: .current), forKey: BusinessStart.storageKey)
        return defaults
    }

    // MARK: - Invoice form

    /// Kept for as long as the screen is rendered.
    private static var invoicePersistence: PersistenceController?

    /// An invoice with the "not subject to VAT" note, from a business whose
    /// revenue last year reached CHF 100'000.
    private static func invoiceFormWithWarning(for fixture: SnapshotFixture) -> AnyView {
        let persistence = PersistenceController(inMemory: true)
        invoicePersistence = persistence
        let context = persistence.container.viewContext
        let item = NSEntityDescription.insertNewObject(forEntityName: "TransactionItem", into: context) as! TransactionItem
        item.id = UUID()
        item.details = "Corporate Design, Jahresauftrag"
        item.amount = 104_000
        item.kind = .income
        item.category = "Service revenue"
        item.date = fixture.date(-1, 6, 30)
        item.counterparty = "Bäckerei Muster AG"
        item.currencyCode = "CHF"
        item.originalAmount = 104_000
        try? context.save()

        var invoice = InvoiceSnapshots.multiPageInvoice()
        invoice.lineItems = Array(invoice.lineItems.prefix(2))
        let document = SavedDocument(
            number: invoice.number, fileName: DocumentStore.invoiceFileName(for: invoice.number),
            date: invoice.invoiceDate, type: .invoice, clientName: invoice.client.name
        )
        return AnyView(
            NavigationStack {
                InvoiceGeneratorView(editingDocument: document, initialDraft: invoice)
            }
            .environment(\.managedObjectContext, context)
        )
    }

    /// The invoice form's warning for a year as booked, and for the first
    /// year of `firstYearReport`, converted to a full year (MWSTV Art. 9
    /// Abs. 3), as the form shows them beside the "not subject to VAT" note.
    private static func invoiceWarningTexts(for fixture: SnapshotFixture) -> AnyView {
        let firstYear = ThresholdYearStanding(
            year: fixture.year - 1, revenue: firstYearRevenue, vatRevenue: firstYearVATRevenue,
            activeMonths: BusinessStart.activeMonths(in: fixture.year - 1, start: fixture.date(-1, 4, 16))
        )
        return AnyView(VStack(alignment: .leading, spacing: 16) {
            FieldMessage(InvoiceGeneratorView.vatThresholdText(year: fixture.year - 1, vatRevenue: 104_000,
                                                               converted: nil), kind: .warning)
            FieldMessage(InvoiceGeneratorView.vatThresholdText(year: firstYear.year, vatRevenue: firstYear.vatRevenue,
                                                               converted: firstYear.convertedVATRevenue), kind: .warning)
            Spacer(minLength: 0)
        }
        .padding(24))
    }

    // MARK: - Receivables marked "Not VAT turnover"

    /// The receivables list of a therapy practice that also sells courses:
    /// patient invoices and an unfinished course marked "Not VAT turnover",
    /// a customer invoice and a deposit not marked.
    private static func receivablesWithVATMark(for fixture: SnapshotFixture) -> AnyView {
        let lines = [
            BalanceSheetLine(name: "Patientenrechnungen Dezember", note: "Praxissoftware", amount: 6_850,
                             kind: .customer, isNotVATTurnover: true),
            BalanceSheetLine(name: "Kurs Achtsamkeit, 3 von 8 Abenden", amount: 1_200, kind: .workInProgress,
                             isNotVATTurnover: true),
            BalanceSheetLine(name: "Hotel Alpenblick", note: "Workshop Team", amount: 2_400, kind: .customer),
            BalanceSheetLine(name: "Mietkaution Praxis", amount: 3_000, kind: .other),
        ].map(BalanceSheetList.otherReceivables.normalised)
        return AnyView(BalanceListEditorSheet(
            list: .otherReceivables, opening: false, year: fixture.year, figure: .itemised(lines),
            offersVATMark: true, save: { _ in .saved }, delete: { .saved }
        ))
    }
}
