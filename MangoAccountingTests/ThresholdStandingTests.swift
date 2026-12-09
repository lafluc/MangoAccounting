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

    @Test("the receivables count towards the VAT turnover, except the change in those that are not VAT turnover")
    func receivables() {
        let standing = ThresholdRevenue.standing(
            of: 2026, incomeByCategory: ["Beratung": 80_000, "Unterricht": 40_000],
            receivablesAtEnd: 30_000, receivablesAtStart: 10_000,
            marks: marks(notVATTurnover: "Unterricht"), businessStart: nil
        )
        #expect(standing.revenue == 140_000)
        #expect(standing.vatRevenue == 100_000)
        #expect(standing.reachedThresholds(isVATRegistered: false) == [.vatLiability, .commercialRegister])

        // 12'000 of the receivables at the end and 4'000 at the start are
        // for teaching: their change of 8'000 is no VAT turnover either.
        let exempt = ThresholdRevenue.standing(
            of: 2026, incomeByCategory: ["Beratung": 80_000, "Unterricht": 40_000],
            receivablesAtEnd: 30_000, receivablesAtStart: 10_000, notVATTurnoverAtEnd: 12_000,
            notVATTurnoverAtStart: 4_000, marks: marks(notVATTurnover: "Unterricht"), businessStart: nil
        )
        #expect(exempt.revenue == 140_000)
        #expect(exempt.vatRevenue == 92_000)
    }

    /// An exempt teaching invoice of 50'000, open on 31 December 2025 and
    /// paid in 2026 with a booking in "Unterricht" (marked "Not VAT
    /// turnover") linked to it; taxable consulting of 80'000 in 2025 and
    /// 120'000 in 2026.
    private struct ExemptInvoice {
        let context: NSManagedObjectContext
        let balance = IsolatedBalanceStore()
        let transactions: [TransactionItem]
        let invoices: [SavedDocument]
        let marks: CategoryMarks

        init(marks: CategoryMarks, linked: Bool = true) {
            let day = ReportTestSupport.day
            let context = PersistenceController(inMemory: true).container.viewContext
            func income(_ amount: Double, _ category: String, _ date: Date, invoice: String? = nil) -> TransactionItem {
                let item = TransactionItem(context: context)
                item.id = UUID()
                item.kind = .income
                item.amount = amount
                item.originalAmount = amount
                item.currencyCode = "CHF"
                item.category = category
                item.details = category
                item.date = date
                item.linkedInvoiceNumber = invoice
                return item
            }
            transactions = [
                income(80_000, "Beratung", day(2025, 6, 1)),
                income(120_000, "Beratung", day(2026, 6, 1)),
                income(50_000, "Unterricht", day(2026, 1, 20), invoice: linked ? "RE-2025-9" : nil),
            ]
            try? context.save()
            self.context = context
            invoices = [
                ReportTestSupport.invoice("RE-2025-9", total: 50_000, issued: day(2025, 12, 1), due: day(2025, 12, 31),
                                          paid: day(2026, 1, 20)),
            ]
            self.marks = marks
        }

        func report(_ year: Int) -> AnnualReport {
            var builder = AnnualReportBuilder(
                year: year, transactions: transactions, assets: [], invoices: invoices, balanceStore: balance.store,
                identity: ReportIdentity(ownerName: "Test"), generatedAt: ReportTestSupport.day(2027, 2, 1)
            )
            builder.categoryMarks = marks
            return builder.build()
        }

        func dashboard(_ year: Int) -> [ThresholdYearStanding] {
            let figures = ReceivableFigures(documents: invoices, year: year, balanceStore: balance.store,
                                            now: ReportTestSupport.day(2027, 2, 1))
            return ThresholdYearStanding.make(years: [year, year - 1], transactions: transactions,
                                              yearEnds: figures.yearEnds, marks: marks)
        }

        func invoiceForm(_ year: Int) -> ThresholdYearStanding {
            ThresholdYearStanding.load(year: year, context: context, documents: invoices, balanceStore: balance.store,
                                       marks: marks, businessStart: nil)
        }
    }

    @Test("an exempt invoice open across 31 December is left out of the VAT turnover in both years, once")
    func exemptInvoiceOpenAtYearEnd() {
        let books = ExemptInvoice(marks: marks(notVATTurnover: "Unterricht"))
        // 2025: 80'000 received plus the invoice of 50'000 open at the end;
        // the invoice was paid into "Unterricht", so it is no VAT turnover.
        let report2025 = books.report(2025)
        #expect(report2025.standing.revenue == 130_000 && report2025.standing.vatRevenue == 80_000)
        #expect(report2025.reachedThresholds == [.commercialRegister])
        // 2026: 170'000 received, the invoice of 50'000 no longer open. The
        // teaching was VAT turnover of neither year: it is not subtracted twice.
        let report2026 = books.report(2026)
        #expect(report2026.standing.revenue == 120_000 && report2026.standing.vatRevenue == 120_000)
        #expect(report2026.reachedThresholds == [.vatLiability, .commercialRegister])
        #expect(!report2026.checks.contains { $0.id == "vatLiableFromStartOfYear" })
        // The dashboard and the invoice form agree.
        let dashboard = books.dashboard(2026)
        #expect(dashboard.first { $0.year == 2026 } == report2026.standing)
        #expect(dashboard.first { $0.year == 2025 } == report2025.standing)
        #expect(report2026.previousStanding == report2025.standing)
        #expect(books.invoiceForm(2025) == report2025.standing)
        #expect(books.invoiceForm(2026) == report2026.standing)
    }

    @Test("an invoice whose payment is not linked to it, or not booked yet, counts as VAT turnover")
    func unlinkedInvoiceCounts() {
        let books = ExemptInvoice(marks: marks(notVATTurnover: "Unterricht"), linked: false)
        #expect(books.report(2025).standing.vatRevenue == 130_000)
        #expect(books.report(2026).standing.vatRevenue == 70_000)
        // Without marks, the VAT turnover is the revenue.
        let unmarked = ExemptInvoice(marks: CategoryMarks())
        #expect(unmarked.report(2025).standing.vatRevenue == 130_000)
        #expect(unmarked.report(2026).standing.vatRevenue == 120_000)
    }

    @Test("a payment booked by hand and then linked by Record Payment counts the exempt invoice in neither year")
    func handBookingLinkedLater() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoThresholdLink-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentStore(rootDirectory: root)
        let context = PersistenceController(inMemory: true).container.viewContext
        let balance = IsolatedBalanceStore()
        let marks = marks(notVATTurnover: "Unterricht")

        func income(_ amount: Double, _ category: String, _ date: Date, client: String = "") -> TransactionItem {
            var form = TransactionFormValues()
            form.kind = .income
            form.details = "Zahlung \(category)"
            form.counterparty = client
            form.date = date
            form.category = category
            form.amount = amount
            let item = TransactionItem(context: context)
            item.id = UUID()
            form.apply(to: item)
            return item
        }
        _ = income(80_000, "Beratung", day(2025, 6, 1))
        _ = income(120_000, "Beratung", day(2026, 6, 1))
        let invoice = try store.save(
            invoice: InvoiceDraft(
                number: "RE-2025-9", invoiceDate: day(2025, 12, 1), client: SwissAddress(name: "Schule AG"),
                lineItems: [InvoiceLineItem(description: "Unterricht", amount: 50_000)]
            ),
            pdf: ArchiveSnapshotSupport.samplePDF(title: "RE-2025-9", lines: []), replacing: nil
        )
        // The payment, booked by hand from the bank statement.
        let hand = income(50_000, "Unterricht", day(2026, 1, 20), client: "Schule AG")
        try context.save()

        func standings() -> [Int: ThresholdYearStanding] {
            let documents = store.listDocuments()
            let transactions = (try? context.fetch(TransactionItem.fetchRequest())) ?? []
            var result: [Int: ThresholdYearStanding] = [:]
            for year in [2025, 2026] {
                var builder = AnnualReportBuilder(
                    year: year, transactions: transactions, assets: [], invoices: documents,
                    balanceStore: balance.store, identity: ReportIdentity(ownerName: "Test"),
                    generatedAt: day(2027, 2, 1)
                )
                builder.categoryMarks = marks
                let report = builder.build()
                let form = ThresholdYearStanding.load(year: year, context: context, documents: documents,
                                                      balanceStore: balance.store, marks: marks, businessStart: nil)
                #expect(form == report.standing, "the invoice form and the report agree for \(year)")
                result[year] = report.standing
            }
            return result
        }
        // Not linked yet: the invoice open on 31 December 2025 counts as VAT
        // turnover in 2025 (`unlinkedInvoiceCounts` shows the year after).
        #expect(standings()[2025]?.vatRevenue == 130_000)

        // Record Payment offers the booking and links it.
        let candidates = PaymentRecording.unlinkedIncome(amount: 50_000, client: invoice.clientName, in: context)
        #expect(candidates.map(\.objectID) == [hand.objectID])
        let result = PaymentRecording.record(
            document: invoice, paidDate: day(2026, 1, 20), amount: 50_000, createsBooking: false, category: nil,
            linking: hand, store: store, context: context
        )
        guard case .success = result else { Issue.record("expected success"); return }
        let linked = standings()
        #expect(linked[2025]?.revenue == 130_000)
        #expect(linked[2025]?.vatRevenue == 80_000)
        #expect(linked[2026]?.revenue == 120_000)
        #expect(linked[2026]?.vatRevenue == 120_000)
    }

    @Test("an invoice paid into several categories counts in the share of the marked ones")
    func invoiceShare() {
        let payments = InvoicePayments([
            (number: "RE-1", category: "Unterricht", amount: 300),
            (number: " RE-1 ", category: "Beratung", amount: 100),
            (number: "", category: "Unterricht", amount: 999),
        ])
        let marks = marks(notVATTurnover: "Unterricht")
        #expect(payments.notVATTurnoverShare(of: "RE-1", marks: marks) == 0.75)
        #expect(payments.notVATTurnoverShare(of: "RE-2", marks: marks) == 0)
        let receivables = YearEndReceivables(openInvoices: [.init(number: "RE-1", amount: 1_000),
                                                             .init(number: "RE-2", amount: 500)],
                                             listed: 2_000, listedNotVATTurnover: 1_200)
        #expect(receivables.total == 3_500)
        #expect(receivables.notVATTurnover(payments: payments, marks: marks) == 1_950)
        #expect(receivables.notVATTurnover(payments: payments, marks: CategoryMarks()) == 1_200)
    }

    @Test("customer receivables and work in progress marked 'Not VAT turnover' leave their change out of the VAT turnover")
    func markedListLines() throws {
        let scenario = TwoYearScenario()
        scenario.marks = marks(notVATTurnover: "Dienstleistungsertrag")
        // 31.12.2026: patient invoices from another program, and work in progress.
        scenario.updateInputs(of: 2026) {
            $0.setLines([
                BalanceSheetLine(name: "Patientenrechnungen", amount: 7_000, kind: .customer, isNotVATTurnover: true),
                BalanceSheetLine(name: "Behandlungsserie", amount: 1_000, kind: .workInProgress, isNotVATTurnover: true),
                BalanceSheetLine(name: "Kaution", amount: 500, kind: .other, isNotVATTurnover: true),
            ], for: .otherReceivables)
        }
        let stored = try #require(scenario.store.inputs(for: 2026)?.figure(.otherReceivables).lines)
        // A deposit is no revenue, so it keeps no mark.
        #expect(stored.map(\.isNotVATTurnover) == [true, true, false])
        #expect(scenario.store.inputs(for: 2026)?.receivables().notVATTurnover == 8_000)
        let standing = scenario.report(2026).standing
        // 2026 revenue: 45'000 received (all "Dienstleistungsertrag", marked),
        // open invoices 5'000 at the end and 3'000 at the start, the list
        // 8'000 at the end and 250 at the start.
        #expect(standing.revenue == 45_000 + 5_000 + 8_000 - 3_000 - 250)
        // VAT turnover: the marked income and the marked lines are left out;
        // the open invoice RE-2026-1 (not paid yet) and the unmarked 250 count.
        // RE-2025-1 (3'000) was paid by a booking not linked to it, so it counts too.
        #expect(standing.vatRevenue == 5_000 - 3_000 - 250)
    }

    @Test("the mark on a list line is stored under a key of its own, only when set")
    func listLineStorage() throws {
        let marked = BalanceSheetLine(name: "Patienten", amount: 100, kind: .customer, isNotVATTurnover: true)
        let plain = BalanceSheetLine(name: "Kunde", amount: 50, kind: .customer)
        let data = try JSONEncoder().encode([marked, plain])
        let objects = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(objects[0]["notVATTurnover"] as? Bool == true)
        #expect(objects[1]["notVATTurnover"] == nil)
        #expect(try JSONDecoder().decode([BalanceSheetLine].self, from: data) == [marked, plain])
        // A line written before the mark existed reads without it.
        let old = Data(#"[{"id":"7C1B0E5A-1D2B-4F43-9B7A-1E9C1F2D3A4B","name":"Kunde","amount":50,"kind":"customer"}]"#.utf8)
        #expect(try JSONDecoder().decode([BalanceSheetLine].self, from: old).first?.isNotVATTurnover == false)
        // The editor keeps the mark, offers it on revenue lines only, and a
        // new line takes it from the line before.
        let deposit = BalanceSheetLine(name: "Kaution", amount: 500, kind: .other)
        var draft = BalanceListDraft(list: .otherReceivables, figure: .itemised([marked, plain, deposit]))
        #expect(draft.savedLines == [marked, plain, deposit])
        #expect(draft.lines.map(draft.takesVATMark) == [true, true, false])
        #expect(!BalanceListDraft(list: .payables, figure: .notEntered).takesVATMark(.init(kind: .customer)))
        draft.lines.removeLast()
        draft.addLine()
        #expect(draft.lines.last?.isNotVATTurnover == false)
        draft.lines.removeLast()
        draft.lines.swapAt(0, 1)
        draft.addLine()
        #expect(draft.lines.last?.isNotVATTurnover == true)
        // The change log and the export name the mark.
        var inputs = BalanceSheetInputs()
        inputs.setLines([marked], for: .otherReceivables)
        #expect(ReportBalanceChange.linesText(inputs, .otherReceivables) == "Patienten [Kundenguthaben] [Kein MWST-Umsatz]: 100.00")
        #expect(DataExport.balanceSheetListsRows(["2026": inputs]).first?[3] == "Kundenguthaben, Kein MWST-Umsatz")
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
        let vatNote: String = [
            "MWST-Umsatz 2026 (ohne Einnahmen und Forderungen «Kein MWST-Umsatz»): \(SwissFormat.chf(55_000)); ",
            "auf ein volles Jahr umgerechnet (Art. 9 Abs. 3 MWSTV, Geschäftsbeginn ",
            "\(SwissFormat.date(books.start))): \(SwissFormat.chf(110_000)). «Kein MWST-Umsatz»: die ",
            "Einnahmen der so gekennzeichneten Kategorien, die am 31. Dezember offenen Rechnungen, deren Zahlung ",
            "in einer dieser Kategorien gebucht und mit der Rechnung verknüpft ist, und die so gekennzeichneten ",
            "Kundenguthaben und angefangenen Arbeiten. Alle übrigen Forderungen zählen zum MWST-Umsatz.",
        ].joined()
        #expect(paragraphs.contains(vatNote), "\(paragraphs.filter { $0.hasPrefix("MWST-Umsatz") })")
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
