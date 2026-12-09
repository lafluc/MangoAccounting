//
//  ThresholdStandingTests.swift
//  MangoAccountingTests
//
//  The revenue thresholds: the VAT turnover without the income marked "Not
//  VAT turnover", a first year converted to a full year (MWSTV Art. 9 Abs.
//  3), no VAT threshold for a VAT-registered business, the VAT liability that
//  starts with the year after the threshold was reached, and the warning on
//  the invoice form. The dashboard, the report and the invoice form get the
//  standing from one function and must agree.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

@Suite("Revenue thresholds: the standing of a year", .serialized)
@MainActor
struct ThresholdStandingTests {

    private let day = ReportTestSupport.day

    private func marks(notVATTurnover categories: String...) -> CategoryMarks {
        var marks = CategoryMarks()
        for category in categories { marks.set(.notVATTurnover, category, true) }
        return marks
    }

    // MARK: VAT turnover

    @Test("the VAT turnover leaves out the income marked 'Not VAT turnover'; the other thresholds keep it")
    func vatTurnover() {
        let standing = ThresholdRevenue.standing(
            of: 2026, incomeByCategory: ["Beratung": 80_000, "Unterricht": 40_000],
            receivablesAtEnd: 0, receivablesAtStart: 0, marks: marks(notVATTurnover: "Unterricht"), businessStart: nil
        )
        #expect(standing.revenue == 120_000)
        #expect(standing.vatRevenue == 80_000)
        #expect(standing.figure(for: .vatLiability) == 80_000)
        #expect(standing.figure(for: .commercialRegister) == 120_000)
        #expect(standing.reachedThresholds(isVATRegistered: false) == [.commercialRegister])
    }

    @Test("the receivables carry no category and count towards the VAT turnover too")
    func receivables() {
        let standing = ThresholdRevenue.standing(
            of: 2026, incomeByCategory: ["Beratung": 80_000, "Unterricht": 40_000],
            receivablesAtEnd: 30_000, receivablesAtStart: 10_000,
            marks: marks(notVATTurnover: "Unterricht"), businessStart: nil
        )
        #expect(standing.revenue == 140_000)
        #expect(standing.vatRevenue == 100_000)
        #expect(standing.reachedThresholds(isVATRegistered: false) == [.vatLiability, .commercialRegister])
    }

    @Test("without marks the VAT turnover is the revenue, as before")
    func withoutMarks() {
        let standing = ThresholdRevenue.standing(
            of: 2026, incomeByCategory: ["Beratung": 99_999.99], receivablesAtEnd: 0, receivablesAtStart: 0,
            marks: CategoryMarks(), businessStart: nil
        )
        #expect(standing == ThresholdYearStanding(year: 2026, revenue: 99_999.99))
        #expect(standing.reachedThresholds(isVATRegistered: false).isEmpty)
    }

    // MARK: First year

    @Test("the months of a first year: full months after the start, the month of the start by its days")
    func activeMonths() throws {
        #expect(BusinessStart.activeMonths(in: 2026, start: day(2026, 7, 1)) == 6)
        let march = try #require(BusinessStart.activeMonths(in: 2026, start: day(2026, 3, 16)))
        #expect(abs(march - (9 + 16.0 / 31)) < 1e-9)
        #expect(BusinessStart.activeMonths(in: 2026, start: day(2026, 12, 31)) == 1.0 / 31)
        // A start on 1 January is a full year; other years count as booked.
        #expect(BusinessStart.activeMonths(in: 2026, start: day(2026, 1, 1)) == nil)
        #expect(BusinessStart.activeMonths(in: 2027, start: day(2026, 7, 1)) == nil)
        #expect(BusinessStart.activeMonths(in: 2025, start: day(2026, 7, 1)) == nil)
        #expect(BusinessStart.activeMonths(in: 2026, start: nil) == nil)
    }

    @Test("the start date is stored as the day, and only a real day reads back")
    func storedDay() {
        #expect(BusinessStart.text(of: day(2026, 3, 16)) == "2026-03-16")
        #expect(BusinessStart.date(from: "2026-03-16") == day(2026, 3, 16))
        #expect(BusinessStart.date(from: " 2026-03-16 ") == day(2026, 3, 16))
        for text in ["", "2026-02-30", "2026-13-01", "16.03.2026", "x"] {
            #expect(BusinessStart.date(from: text) == nil, "\(text)")
        }
        // A picker's own calendar keeps the day it shows in any time zone.
        var sydney = Calendar(identifier: .gregorian)
        sydney.timeZone = TimeZone(identifier: "Australia/Sydney")!
        let midnight = sydney.date(from: DateComponents(year: 2026, month: 3, day: 16))!
        #expect(BusinessStart.text(of: midnight, in: sydney) == "2026-03-16")
        #expect(BusinessStart.text(of: midnight) == "2026-03-15")
    }

    @Test("a first year is converted to a full year for the VAT threshold only")
    func converted() {
        let standing = ThresholdRevenue.standing(
            of: 2026, incomeByCategory: ["Beratung": 60_000], receivablesAtEnd: 0, receivablesAtStart: 0,
            marks: CategoryMarks(), businessStart: day(2026, 7, 1)
        )
        #expect(standing.activeMonths == 6)
        #expect(standing.convertedVATRevenue == 120_000)
        #expect(standing.figure(for: .vatLiability) == 120_000)
        #expect(standing.figure(for: .commercialRegister) == 60_000)
        #expect(standing.reachedThresholds(isVATRegistered: false) == [.vatLiability])

        let next = ThresholdRevenue.standing(
            of: 2027, incomeByCategory: ["Beratung": 60_000], receivablesAtEnd: 0, receivablesAtStart: 0,
            marks: CategoryMarks(), businessStart: day(2026, 7, 1)
        )
        #expect(next.convertedVATRevenue == nil && next.figure(for: .vatLiability) == 60_000)
    }

    // MARK: One function for the dashboard, the report and the invoice form

    /// A business started on 1 July 2026: consulting 50'000 and teaching
    /// 20'000 (marked "Not VAT turnover") in 2026, an invoice of 5'000 open
    /// on 31 December 2026 and paid in 2027, consulting 70'000 in 2027.
    private struct FirstYear {
        let context: NSManagedObjectContext
        let balance = IsolatedBalanceStore()
        let transactions: [TransactionItem]
        let invoices: [SavedDocument]
        let marks: CategoryMarks
        let start = ReportTestSupport.day(2026, 7, 1)

        init(marks: CategoryMarks) {
            let day = ReportTestSupport.day
            let context = PersistenceController(inMemory: true).container.viewContext
            func income(_ amount: Double, _ category: String, _ date: Date) -> TransactionItem {
                let item = TransactionItem(context: context)
                item.id = UUID()
                item.kind = .income
                item.amount = amount
                item.originalAmount = amount
                item.currencyCode = "CHF"
                item.category = category
                item.details = category
                item.date = date
                return item
            }
            transactions = [
                income(50_000, "Beratung", day(2026, 8, 1)),
                income(20_000, " Unterricht ", day(2026, 9, 1)),
                income(5_000, "Beratung", day(2027, 1, 15)),
                income(70_000, "Beratung", day(2027, 3, 1)),
            ]
            try? context.save()
            self.context = context
            invoices = [
                ReportTestSupport.invoice("RE-2026-1", total: 5_000, issued: day(2026, 12, 1), due: day(2026, 12, 31),
                                          paid: day(2027, 1, 15)),
            ]
            self.marks = marks
        }

        func report(_ year: Int, registered: Bool = false) -> AnnualReport {
            var builder = AnnualReportBuilder(
                year: year, transactions: transactions, assets: [], invoices: invoices, balanceStore: balance.store,
                identity: ReportIdentity(ownerName: "Test", isVATRegistered: registered, businessStart: start),
                generatedAt: ReportTestSupport.day(2028, 2, 1)
            )
            builder.categoryMarks = marks
            return builder.build()
        }

        func dashboard(_ year: Int) -> [ThresholdYearStanding] {
            let figures = ReceivableFigures(documents: invoices, year: year, balanceStore: balance.store,
                                            now: ReportTestSupport.day(2028, 2, 1))
            return ThresholdYearStanding.make(
                years: [year, year - 1], transactions: transactions, receivablesAtYearEnd: figures.atYearEnd,
                unreadableYearEnds: figures.unreadableYearEnds, marks: marks, businessStart: start
            )
        }

        func invoiceForm(_ year: Int) -> ThresholdYearStanding {
            ThresholdYearStanding.load(year: year, context: context, documents: invoices, balanceStore: balance.store,
                                       marks: marks, businessStart: start)
        }
    }

    @Test("the dashboard, the report and the invoice form compute the same standing")
    func agree() throws {
        let books = FirstYear(marks: marks(notVATTurnover: "Unterricht"))
        let report2026 = books.report(2026)
        let report2027 = books.report(2027)
        let dashboard = books.dashboard(2027)

        #expect(report2026.standing == dashboard.first { $0.year == 2026 })
        #expect(report2027.standing == dashboard.first { $0.year == 2027 })
        #expect(report2027.previousStanding == dashboard.first { $0.year == 2026 })
        #expect(books.invoiceForm(2026) == report2026.standing)
        #expect(books.invoiceForm(2027) == report2027.standing)

        // 2026: 70'000 received and 5'000 open at the end; the teaching is
        // left out of the VAT turnover, which half a year makes 110'000.
        let standing = report2026.standing
        #expect(standing.revenue == 75_000 && standing.vatRevenue == 55_000)
        #expect(standing.activeMonths == 6 && standing.convertedVATRevenue == 110_000)
        // 2027: 75'000 received, the open invoice of 5'000 paid.
        #expect(report2027.standing.revenue == 70_000 && report2027.standing.convertedVATRevenue == nil)
    }

    @Test("the report's check and the PDF show the booked and the converted VAT turnover")
    func reportShowsBoth() throws {
        let books = FirstYear(marks: marks(notVATTurnover: "Unterricht"))
        let report = books.report(2026)
        let check = try #require(report.checks.first { $0.id == "revenueThreshold.vatLiability" })
        #expect(check.kind == .revenueThreshold(.vatLiability, revenue: 55_000, convertedRevenue: 110_000))
        #expect(check.severity == .warning)
        // The commercial register counts the revenue as booked: 75'000.
        #expect(!report.checks.contains { $0.id == "revenueThreshold.commercialRegister" })

        let paragraphs = PrintedReport.paragraphs(report)
        #expect(paragraphs.contains(
            "MWST-Umsatz 2026 (ohne die Einnahmen der Kategorien «Kein MWST-Umsatz»): \(SwissFormat.chf(55_000)); "
                + "auf ein volles Jahr umgerechnet (Art. 9 Abs. 3 MWSTV, Geschäftsbeginn "
                + "\(SwissFormat.date(books.start))): \(SwissFormat.chf(110_000))."
        ))
        // The VAT turnover, not the revenue of 75'000, reached the threshold.
        #expect(paragraphs.contains("– MWST-Umsatz ab CHF 100’000: MWST-Pflicht prüfen (Art. 10 Abs. 2 lit. a MWSTG)"))
        #expect(!paragraphs.contains("– \(RevenueThreshold.vatLiability.germanDescription)"))
    }

    @Test("the year after the VAT turnover reached CHF 100'000, a business not registered is told it is liable")
    func liableFromStartOfYear() throws {
        let books = FirstYear(marks: marks(notVATTurnover: "Unterricht"))
        let check = try #require(books.report(2027).checks.first { $0.id == "vatLiableFromStartOfYear" })
        #expect(check.kind == .vatLiableFromStartOfYear(previousYear: 2026, vatRevenue: 55_000, convertedRevenue: 110_000))
        #expect(check.severity == .warning)
        #expect(!books.report(2027, registered: true).checks.contains { $0.id == "vatLiableFromStartOfYear" })
        // Below the threshold, no check: the teaching marked as not VAT
        // turnover is what keeps 2026 below it here.
        let unconverted = FirstYear(marks: marks(notVATTurnover: "Unterricht", "Beratung"))
        #expect(!unconverted.report(2027).checks.contains { $0.id == "vatLiableFromStartOfYear" })
    }

    // MARK: VAT-registered

    @Test("one rule drops the VAT threshold for a registered business")
    func registeredRule() {
        #expect(RevenueThreshold.applicable(isVATRegistered: false) == RevenueThreshold.allCases)
        #expect(RevenueThreshold.applicable(isVATRegistered: true) == [.commercialRegister, .fullBookkeeping])
        let standings = [ThresholdYearStanding(year: 2026, revenue: 120_000)]
        #expect(standings[0].reachedThresholds(isVATRegistered: true) == [.commercialRegister])
        #expect(ThresholdSafetyNet.reachedYears(of: .vatLiability, in: standings, isVATRegistered: true).isEmpty)
        #expect(ThresholdSafetyNet.reachedYears(of: .vatLiability, in: standings) == [2026])
        var hidden = DashboardPanelVisibility()
        hidden.setVisible(false, .revenueThresholds)
        #expect(ThresholdSafetyNet.warnings(for: standings, visibility: hidden, isVATRegistered: true).map(\.threshold)
            == [.commercialRegister])
        #expect(ThresholdSafetyNet.warnings(for: standings, visibility: hidden).map(\.threshold)
            == [.vatLiability, .commercialRegister])
    }

    @Test("a registered business's report has no VAT check and its PDF no 'MWST-Pflicht prüfen'")
    func registeredReport() {
        let scenario = TwoYearScenario()
        scenario.bookings.append(ReportTransaction(
            id: "big", date: day(2026, 10, 1), voucherNumber: 99, kind: .income, category: "Dienstleistungsertrag",
            text: "Grossauftrag", counterparty: "Omega AG", amount: 80_000
        ))
        let open = scenario.report(2026)
        #expect(open.reachedThresholds == [.vatLiability, .commercialRegister])
        #expect(PrintedReport.paragraphs(open).contains { $0.contains("MWST-Pflicht prüfen") })

        scenario.identity.vatNumber = "CHE-123.456.788 MWST"
        scenario.identity.isVATRegistered = true
        let registered = scenario.report(2026)
        #expect(registered.reachedThresholds == [.commercialRegister])
        #expect(!registered.checks.contains { $0.id == "revenueThreshold.vatLiability" })
        #expect(registered.checks.contains { $0.id == "revenueThreshold.commercialRegister" })
        let paragraphs = PrintedReport.paragraphs(registered)
        #expect(!paragraphs.contains { $0.contains("MWST-Pflicht prüfen") })
        #expect(paragraphs.contains("– \(RevenueThreshold.commercialRegister.germanDescription)"))
    }

    // MARK: Invoice form

    private func invoice(on date: Date, registered: Bool = false, note: Bool = true) -> InvoiceDraft {
        var draft = InvoiceDraft(
            number: "RE-1", invoiceDate: date, client: SwissQRBuilderTests.debtor,
            lineItems: [InvoiceLineItem(description: "Work", quantity: 2, unitPrice: 100)],
            issuer: InvoiceIssuer(name: "Max Muster", address: SwissQRBuilderTests.creditor, iban: SwissQRBuilderTests.iban)
        )
        draft.vatRegistered = registered
        draft.isVATExempt = note
        return draft
    }

    private func warnings(_ draft: InvoiceDraft, _ previous: ThresholdYearStanding?) -> [InvoiceFormCheck.Warning] {
        InvoiceFormCheck(draft: draft, registry: InvoiceNumberRegistry(archived: [], issued: []),
                         previousYear: previous).warnings
    }

    @Test("the invoice form warns beside the 'not subject to VAT' note once last year's VAT turnover reached CHF 100'000")
    func invoiceWarning() {
        let reached = ThresholdYearStanding(year: 2026, revenue: 130_000, vatRevenue: 100_000)
        let date = day(2027, 2, 1)
        #expect(warnings(invoice(on: date), reached) == [.vatThresholdReached(year: 2026, vatRevenue: 100_000)])
        // Not when the note is off, the business is registered, the figure
        // is below the threshold or belongs to another year.
        #expect(warnings(invoice(on: date, note: false), reached).isEmpty)
        #expect(!warnings(invoice(on: date, registered: true), reached).contains(.vatThresholdReached(year: 2026, vatRevenue: 100_000)))
        #expect(warnings(invoice(on: date), ThresholdYearStanding(year: 2026, revenue: 130_000, vatRevenue: 99_999.99)).isEmpty)
        #expect(warnings(invoice(on: day(2028, 2, 1)), reached).isEmpty)
        #expect(warnings(invoice(on: date), nil).isEmpty)
        // A first year converted to a full year counts as converted, and
        // the warning names both figures, as the dashboard and the report do.
        let firstYear = ThresholdYearStanding(year: 2026, revenue: 60_000, activeMonths: 6)
        #expect(warnings(invoice(on: date), firstYear)
            == [.vatThresholdReached(year: 2026, vatRevenue: 60_000, convertedRevenue: 120_000)])
    }

    @Test("the start date is part of the business settings that the export and the UI tests reset")
    func storedSetting() {
        #expect(DataExport.businessKeys.contains(BusinessStart.storageKey))
        #expect(UITestSupport.resettableDefaultsKeys.contains(BusinessStart.storageKey))
        #expect(UITestSupport.resettableDefaultsKeys.contains(CategoryMarks.storageKey))
    }
}
