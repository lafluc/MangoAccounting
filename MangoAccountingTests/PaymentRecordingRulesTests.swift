//
//  PaymentRecordingRulesTests.swift
//  MangoAccountingTests
//
//  The rules behind the record-payment sheet, the effect of archive changes on
//  closed years, and the dashboard's receivable and threshold figures.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = 10
    return FiscalCalendar.calendar.date(from: components)!
}

private func invoice(
    _ number: String, total: Double? = 1_000, issued: Date, paid: Date? = nil, cancelled: Date? = nil,
    tracked: Bool? = true
) -> SavedDocument {
    SavedDocument(
        number: number, fileName: "Invoice-\(number).pdf", date: issued, type: .invoice, clientName: "Acme AG",
        total: total, currency: "CHF", invoiceDate: issued, dueDate: nil,
        paidDate: paid, paidAmount: paid == nil ? nil : total, cancelledDate: cancelled, paymentStatusTracked: tracked
    )
}

@Suite("Payment recording rules")
struct PaymentRecordingRuleTests {

    @Test("an invoice archived before 2.0 starts with the booking switched off")
    func legacyDefaults() {
        #expect(!PaymentRecording.defaultCreatesBooking(isLegacy: true, hasBooking: false))
        #expect(PaymentRecording.defaultCreatesBooking(isLegacy: false, hasBooking: false))
        #expect(!PaymentRecording.defaultCreatesBooking(isLegacy: false, hasBooking: true))
    }

    @Test("a short payment reports what is left; full, over and unknown totals report nothing")
    func shortfall() {
        #expect(PaymentRecording.shortfall(amount: 600, total: 1_000) == 400)
        #expect(PaymentRecording.shortfall(amount: 1_000, total: 1_000) == nil)
        #expect(PaymentRecording.shortfall(amount: 1_200, total: 1_000) == nil)
        #expect(PaymentRecording.shortfall(amount: 600, total: nil) == nil)
        #expect(PaymentRecording.shortfall(amount: 600, total: 0) == nil)
    }

    @Test("a payment dated after the invoice year is flagged with that year")
    func yearPassed() {
        #expect(PaymentRecording.yearPassedBefore(paidDate: day(2026, 12, 8), invoiceDate: day(2025, 10, 18)) == 2025)
        #expect(PaymentRecording.yearPassedBefore(paidDate: day(2025, 11, 15), invoiceDate: day(2025, 10, 18)) == nil)
        #expect(PaymentRecording.yearPassedBefore(paidDate: day(2026, 1, 1), invoiceDate: day(2025, 12, 31)) == 2025)
    }

    @Test("closed years whose year-end receivables a change alters")
    func closedYears() {
        let now = day(2026, 12, 8)
        let closed: (Int) -> Bool = { $0 <= 2025 }
        // Issued 20.11.2025, paid 15.12.2025: not open at 31.12.2025. Unpaid again: open then.
        let paid = invoice("A", issued: day(2025, 11, 20), paid: day(2025, 12, 15))
        #expect(ReceivableImpact.closedYearsChanged(from: paid, to: paid.afterUnpaid, isClosed: closed, now: now) == [2025])
        // Paid in the following year: open at 31.12.2025, not afterwards.
        let late = invoice("B", issued: day(2025, 11, 20))
        #expect(ReceivableImpact.closedYearsChanged(from: late, to: late.afterPayment(on: day(2026, 1, 10), amount: 1_000), isClosed: closed, now: now) == [])
        #expect(ReceivableImpact.closedYearsChanged(from: late, to: late.afterPayment(on: day(2025, 12, 20), amount: 1_000), isClosed: closed, now: now) == [2025])
        // Deleting an invoice that was open at 31.12.2025.
        #expect(ReceivableImpact.closedYearsChanged(from: late, to: nil, isClosed: closed, now: now) == [2025])
        // A legacy invoice set to open counts in every closed year from its issue on.
        let legacy = invoice("C", issued: day(2024, 3, 1), tracked: nil)
        #expect(ReceivableImpact.closedYearsChanged(from: legacy, to: legacy.afterTracking, isClosed: closed, now: now) == [2024, 2025])
        // A cancellation dated in an open year leaves closed years alone.
        #expect(ReceivableImpact.closedYearsChanged(from: late, to: late.afterCancellation(on: day(2026, 3, 1)), isClosed: closed, now: now) == [])
        #expect(ReceivableImpact.closedYearsChanged(from: late, to: late.afterCancellation(on: day(2025, 12, 15)), isClosed: closed, now: now) == [2025])
        // Nothing is closed: nothing to report.
        #expect(ReceivableImpact.closedYearsChanged(from: paid, to: paid.afterUnpaid, isClosed: { _ in false }, now: now).isEmpty)
    }
}

@Suite("Dashboard figures")
struct DashboardFigureTests {

    @Test("receivables are counted at the same instant for the open figure and each year end")
    func receivableFigures() {
        let now = day(2026, 6, 15)
        let documents = [
            invoice("OPEN", total: 1_000, issued: day(2026, 3, 1)),
            invoice("PAID-2026", total: 500, issued: day(2026, 2, 1), paid: day(2026, 4, 1)),
            invoice("PAID-2026-NEXT", total: 250, issued: day(2025, 11, 1), paid: day(2026, 1, 20)),
            invoice("CANCELLED", total: 80, issued: day(2025, 5, 1), cancelled: day(2025, 5, 5)),
            invoice("LEGACY", total: 70, issued: day(2025, 2, 1), tracked: nil),
            invoice("NO-AMOUNT", total: nil, issued: day(2025, 2, 1)),
        ]
        let balance = IsolatedBalanceStore()
        let figures = ReceivableFigures(documents: documents, year: 2026, balanceStore: balance.store, now: now)
        #expect(figures.open.count == 1)
        #expect(figures.open.total == 1_000)
        #expect(figures.atYearEnd[2025] == 250)
        #expect(figures.atYearEnd[2024] == 0)
        #expect(figures.atYearEnd[2026] == 1_000)
        #expect(figures.untrackedCount == 1)
        #expect(figures.withoutAmountCount == 1)
    }

    @MainActor
    @Test("threshold revenue is payments plus year-end receivables minus year-start receivables")
    func thresholdStandings() {
        let context = PersistenceController(inMemory: true).container.viewContext
        func income(_ amount: Double, _ date: Date) -> TransactionItem {
            let item = TransactionItem(context: context)
            item.id = UUID()
            item.kind = .income
            item.amount = amount
            item.date = date
            return item
        }
        let transactions = [income(900, day(2025, 5, 1)), income(400, day(2026, 2, 1))]
        let standings = ThresholdYearStanding.make(
            years: [2026, 2025], transactions: transactions, receivablesAtYearEnd: [2024: 0, 2025: 250, 2026: 1_000]
        )
        // 2026: 400 received + 1000 open at its end - 250 open at its start.
        #expect(standings.first { $0.year == 2026 }?.revenue == 1_150)
        // 2025: 900 received + 250 open at its end - 0 at its start.
        #expect(standings.first { $0.year == 2025 }?.revenue == 1_150)
    }

    @Test("the running result adds days in order and skips undated and private entries")
    func cumulativeResult() {
        let entries = [
            DashboardEntry(date: day(2026, 1, 5), amount: 100, kind: .income, category: nil),
            DashboardEntry(date: day(2026, 1, 5), amount: 30.10, kind: .expense, category: nil),
            DashboardEntry(date: day(2026, 1, 2), amount: 500, kind: .privateContribution, category: nil),
            DashboardEntry(date: nil, amount: 999, kind: .income, category: nil),
            DashboardEntry(date: day(2026, 2, 1), amount: 50, kind: .expense, category: nil),
        ]
        let points = DashboardMetrics.cumulativeResult(entries)
        #expect(points.map(\.cumulative) == [69.90, 19.90])
        #expect(points.count == 2)
        #expect(points.last?.cumulative == DashboardMetrics.totals(entries.filter { $0.date != nil }).result)
    }
}

@MainActor
@Suite("Recording a payment: failure handling", .serialized)
struct RecordPaymentFlowTests {

    private func withStore(_ body: (DocumentStore) throws -> Void) throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoRecordPayment-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(DocumentStore(rootDirectory: root))
    }

    private func save(_ store: DocumentStore, _ number: String) throws -> SavedDocument {
        try store.save(
            invoice: InvoiceDraft(
                number: number, invoiceDate: day(2026, 1, 1), client: SwissAddress(name: "Acme AG"),
                lineItems: [InvoiceLineItem(description: "Work", amount: 100)]
            ),
            pdf: ArchiveSnapshotSupport.samplePDF(title: number, lines: []), replacing: nil
        )
    }

    private func bookingCount(_ context: NSManagedObjectContext) -> Int {
        (try? context.count(for: TransactionItem.fetchRequest())) ?? -1
    }

    @Test("success: the archive has the payment and the booking is saved without voucher number set here")
    func success() throws {
        try withStore { store in
            let context = PersistenceController(inMemory: true).container.viewContext
            let document = try save(store, "RE-1")
            let result = PaymentRecording.record(
                document: document, paidDate: day(2026, 2, 1), amount: 100, createsBooking: true, category: nil,
                store: store, context: context
            )
            guard case .success(let updated) = result else { Issue.record("expected success"); return }
            #expect(updated.paidDate != nil)
            #expect(store.listDocuments().first?.paidAmount == 100)
            #expect(bookingCount(context) == 1)
        }
    }

    @Test("archive failure: no booking is left behind")
    func archiveFailure() throws {
        try withStore { store in
            let context = PersistenceController(inMemory: true).container.viewContext
            let missing = invoice("NOT-IN-ARCHIVE", issued: day(2026, 1, 1))
            let result = PaymentRecording.record(
                document: missing, paidDate: day(2026, 2, 1), amount: 100, createsBooking: true, category: nil,
                store: store, context: context
            )
            guard case .failure = result else { Issue.record("expected failure"); return }
            #expect(context.insertedObjects.isEmpty)
            #expect(bookingCount(context) == 0)
        }
    }

    @Test("booking failure: the payment and the tracking flag are taken back out of the archive")
    func bookingFailureRestoresArchive() throws {
        try withStore { store in
            let context = PersistenceController(inMemory: true).container.viewContext
            let saved = try save(store, "RE-1")
            // An invoice from before 2.0: not tracked.
            let legacy = try store.setStatusTracked(saved, tracked: false)
            #expect(!legacy.isTracked)
            let result = PaymentRecording.record(
                document: legacy, paidDate: day(2026, 2, 1), amount: 100, createsBooking: true, category: nil,
                store: store, context: context, save: { _ in "disk full" }
            )
            guard case .failure(let failure) = result else { Issue.record("expected failure"); return }
            #expect(failure.message == "disk full")
            let stored = try #require(store.listDocuments().first)
            #expect(stored.paidDate == nil)
            #expect(stored.paidAmount == nil)
            #expect(!stored.isTracked)
            #expect(stored.paymentStatus == .unknown)
            #expect(bookingCount(context) == 0)
        }
    }
}

@MainActor
@Suite("Recording a payment: linking a booking made by hand", .serialized)
struct RecordPaymentLinkTests {

    private func withStore(_ body: (DocumentStore) throws -> Void) throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoRecordPaymentLink-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(DocumentStore(rootDirectory: root))
    }

    private func saveInvoice(_ store: DocumentStore, _ number: String, client: String = "Acme AG") throws -> SavedDocument {
        try store.save(
            invoice: InvoiceDraft(
                number: number, invoiceDate: day(2026, 1, 1), client: SwissAddress(name: client),
                lineItems: [InvoiceLineItem(description: "Work", amount: 100)]
            ),
            pdf: ArchiveSnapshotSupport.samplePDF(title: number, lines: []), replacing: nil
        )
    }

    @discardableResult
    private func income(
        _ amount: Double, on date: Date, counterparty: String? = nil, invoice: String? = nil,
        in context: NSManagedObjectContext
    ) -> TransactionItem {
        let item = TransactionItem(context: context)
        item.id = UUID()
        item.kind = .income
        item.amount = amount
        item.originalAmount = amount
        item.currencyCode = "CHF"
        item.category = "Beratung"
        item.details = "Zahlung"
        item.date = date
        item.counterparty = counterparty
        item.linkedInvoiceNumber = invoice
        return item
    }

    @Test("the candidates are unlinked income of the amount that names the client or no one, newest first")
    func candidates() throws {
        let context = PersistenceController(inMemory: true).container.viewContext
        let named = income(100, on: day(2026, 2, 1), counterparty: " acme ag ", in: context)
        let unnamed = income(100, on: day(2026, 3, 1), in: context)
        income(100, on: day(2026, 2, 2), counterparty: "Other AG", in: context)
        income(100, on: day(2026, 2, 3), counterparty: "Acme AG", invoice: "RE-0", in: context)
        income(100.05, on: day(2026, 2, 4), counterparty: "Acme AG", in: context)
        let expense = income(100, on: day(2026, 2, 5), in: context)
        expense.kind = .expense
        try context.save()

        let found = PaymentRecording.unlinkedIncome(amount: 100, client: "Acme AG", in: context)
        #expect(found.map(\.objectID) == [unnamed.objectID, named.objectID])
        #expect(PaymentRecording.unlinkedIncome(amount: 100, client: nil, in: context).count == 3)
        #expect(PaymentRecording.unlinkedIncome(amount: 0, client: "Acme AG", in: context).isEmpty)
    }

    @Test("linking: the booking gets the invoice number in the same save, and no booking is added")
    func linking() throws {
        try withStore { store in
            let context = PersistenceController(inMemory: true).container.viewContext
            let hand = income(100, on: day(2026, 2, 1), counterparty: "Acme AG", in: context)
            try context.save()
            let document = try saveInvoice(store, "RE-1")

            let result = PaymentRecording.record(
                document: document, paidDate: day(2026, 2, 1), amount: 100, createsBooking: true, category: nil,
                linking: hand, store: store, context: context
            )
            guard case .success = result else { Issue.record("expected success"); return }
            #expect(hand.linkedInvoiceNumber == "RE-1")
            #expect(!context.hasChanges)
            #expect((try? context.count(for: TransactionItem.fetchRequest())) == 1, "no second booking")
            #expect(store.listDocuments().first?.paidAmount == 100)
            #expect(PaymentRecording.hasBooking(for: "RE-1", in: context))
            #expect(PaymentRecording.unlinkedIncome(amount: 100, client: "Acme AG", in: context).isEmpty)
        }
    }

    @Test("linking: the payment takes the booking's date, so the year of the booking does not count the invoice as open")
    func linkingTakesTheBookingDate() throws {
        try withStore { store in
            let context = PersistenceController(inMemory: true).container.viewContext
            let hand = income(100, on: day(2026, 12, 30), counterparty: "Acme AG", in: context)
            try context.save()
            let document = try saveInvoice(store, "RE-1")

            // A date changed in the sheet after the booking was linked, in the next year.
            let result = PaymentRecording.record(
                document: document, paidDate: day(2027, 1, 4), amount: 100, createsBooking: false, category: nil,
                linking: hand, store: store, context: context
            )
            guard case .success(let updated) = result else { Issue.record("expected success"); return }
            #expect(updated.paidDate == day(2026, 12, 30))
            #expect(store.listDocuments().first?.paidDate == day(2026, 12, 30))
            // With 4.1.2027 the invoice was open at 31.12.2026 while its booking
            // counted as a 2026 payment: 2026 counted the 100 twice.
            #expect(store.openReceivables(atEndOfYear: 2026).isEmpty)
            #expect(hand.date == day(2026, 12, 30))
        }
    }

    @Test("without a link the payment keeps the date it is given")
    func unlinkedPaymentKeepsItsDate() throws {
        try withStore { store in
            let context = PersistenceController(inMemory: true).container.viewContext
            let document = try saveInvoice(store, "RE-1")
            let result = PaymentRecording.record(
                document: document, paidDate: day(2027, 1, 4), amount: 100, createsBooking: true, category: nil,
                store: store, context: context
            )
            guard case .success(let updated) = result else { Issue.record("expected success"); return }
            #expect(updated.paidDate == day(2027, 1, 4))
            let booking = try #require(try context.fetch(TransactionItem.fetchRequest()).first)
            #expect(booking.date == day(2027, 1, 4))
            #expect(store.openReceivables(atEndOfYear: 2026).map(\.number) == ["RE-1"])
        }
    }

    @Test("linking fails to save: the link and the payment are taken back")
    func linkingFailure() throws {
        try withStore { store in
            let context = PersistenceController(inMemory: true).container.viewContext
            let hand = income(100, on: day(2026, 2, 1), in: context)
            try context.save()
            let document = try saveInvoice(store, "RE-1")

            let result = PaymentRecording.record(
                document: document, paidDate: day(2026, 2, 1), amount: 100, createsBooking: false, category: nil,
                linking: hand, store: store, context: context, save: { _ in "disk full" }
            )
            guard case .failure(let failure) = result else { Issue.record("expected failure"); return }
            #expect(failure.message == "disk full")
            #expect(hand.linkedInvoiceNumber == nil)
            #expect(store.listDocuments().first?.paidDate == nil)
        }
    }
}

/// A payment of an invoice that was open at the end of a closed year, booked
/// in a category marked "Not VAT turnover", lowers that year's VAT turnover
/// although its receivables stay as they were: the VAT turnover counts the
/// invoice, while it was open, in the share of its linked bookings in such
/// categories (`InvoicePayments`). Record Payment names that year.
@MainActor
@Suite("Recording a payment: the closed years whose VAT turnover changes", .serialized)
struct RecordPaymentVATTurnoverTests {

    /// "Unterricht" (teaching, exempt) is marked "Not VAT turnover";
    /// "Beratung" (consulting) is not.
    private let marks: CategoryMarks = {
        var marks = CategoryMarks()
        marks.set(.notVATTurnover, "Unterricht", true)
        return marks
    }()

    @discardableResult
    private func booking(
        _ amount: Double, in category: String, on date: Date, in context: NSManagedObjectContext
    ) -> TransactionItem {
        let item = TransactionItem(context: context)
        item.id = UUID()
        item.kind = .income
        item.amount = amount
        item.originalAmount = amount
        item.currencyCode = "CHF"
        item.category = category
        item.details = "Zahlung"
        item.date = date
        return item
    }

    @Test("a payment linked or recorded in a category marked “Not VAT turnover” changes the closed year at whose end the invoice was open")
    func namesTheYear() {
        let context = PersistenceController(inMemory: true).container.viewContext
        // RE-2025-9 of 1.12.2025, open on 31.12.2025, paid on 20.1.2026.
        let document = invoice("RE-2025-9", total: 50_000, issued: day(2025, 12, 1))
        let teaching = booking(50_000, in: "Unterricht", on: day(2026, 1, 20), in: context)
        let consulting = booking(50_000, in: "Beratung", on: day(2026, 1, 20), in: context)
        func years(linking existing: TransactionItem? = nil, recording category: String? = nil,
                   closed: [Int] = [2025], linked: InvoicePayments = InvoicePayments()) -> [Int] {
            PaymentRecording.closedYearsWithVATTurnoverChanged(
                document: document, paidDate: day(2026, 1, 20), amount: 50_000,
                createsBooking: existing == nil && category != nil, category: category, linking: existing,
                linkedPayments: linked, marks: marks, closedYears: closed, now: day(2026, 12, 8)
            )
        }
        // The receivables of 2025 stay as they were: the invoice was open on 31.12.2025 either way.
        let paid = document.afterPayment(on: day(2026, 1, 20), amount: 50_000)
        #expect(ReceivableImpact.closedYearsChanged(from: document, to: paid, isClosed: { $0 == 2025 }, now: day(2026, 12, 8)).isEmpty)

        // Linked or recorded in the marked category: 2025 counted the
        // invoice as VAT turnover, and no longer does.
        #expect(years(linking: teaching) == [2025])
        #expect(years(recording: "Unterricht") == [2025])
        // In a category without the mark, the invoice stays VAT turnover.
        #expect(years(linking: consulting).isEmpty)
        #expect(years(recording: "Beratung").isEmpty)
        // No transaction recorded and none linked.
        #expect(years().isEmpty)
        // 2026 is closed too: its receivables change, and the sheet names it
        // in the sentence on the receivables.
        #expect(years(linking: teaching, closed: [2025, 2026]) == [2025])
        // An open year is not named.
        #expect(years(linking: teaching, closed: [2024]).isEmpty)
        // An earlier payment in the marked category is linked already: the
        // invoice is not VAT turnover either way. With a second payment in
        // the other category, half of it is VAT turnover again.
        let earlier = InvoicePayments([(number: "RE-2025-9", category: "Unterricht", amount: 50_000)])
        #expect(years(recording: "Unterricht", linked: earlier).isEmpty)
        #expect(years(recording: "Beratung", linked: earlier) == [2025])
    }

    @Test("an invoice open at two year ends: the year between them keeps its VAT turnover")
    func yearBetween() {
        // RE-2024-7 of 1.12.2024, open on 31.12.2024 and 31.12.2025, paid on 20.1.2026.
        let document = invoice("RE-2024-7", total: 50_000, issued: day(2024, 12, 1))
        let years = PaymentRecording.closedYearsWithVATTurnoverChanged(
            document: document, paidDate: day(2026, 1, 20), amount: 50_000, createsBooking: true,
            category: "Unterricht", linkedPayments: InvoicePayments(), marks: marks, closedYears: [2024, 2025],
            now: day(2026, 12, 8)
        )
        // 2025 starts and ends with the invoice open: its two shares cancel out.
        #expect(years == [2024])
    }

    private func withStore(_ body: (DocumentStore) throws -> Void) throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoRecordPaymentVAT-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(DocumentStore(rootDirectory: root))
    }

    /// The VAT turnover and the revenue of each year, as the report and the dashboard read them.
    private func standings(
        _ years: [Int], context: NSManagedObjectContext, store: DocumentStore, balance: BalanceSheetStore
    ) -> [Int: ThresholdYearStanding] {
        Dictionary(uniqueKeysWithValues: years.map { year in
            (year, ThresholdYearStanding.load(year: year, context: context, documents: store.listDocuments(),
                                              balanceStore: balance, marks: marks, businessStart: nil))
        })
    }

    @Test("the years named are those whose VAT turnover the recorded payment changes, for a link and for a new booking",
          arguments: [
            // Invoice year, linked (or recorded), category of the payment, the closed years named.
            (2025, true, "Unterricht", [2025]),
            (2025, false, "Unterricht", [2025]),
            (2024, false, "Unterricht", [2024]),
            (2024, true, "Unterricht", [2024]),
            (2025, true, "Beratung", []),
            (2025, false, "Beratung", []),
          ] as [(Int, Bool, String, [Int])])
    func matchesTheFigures(issued: Int, link: Bool, category: String, named: [Int]) throws {
        try withStore { store in
            let context = PersistenceController(inMemory: true).container.viewContext
            let balance = IsolatedBalanceStore()
            booking(80_000, in: "Beratung", on: day(2025, 3, 1), in: context)
            let hand = link ? booking(50_000, in: category, on: day(2026, 1, 20), in: context) : nil
            try context.save()
            let document = try store.save(
                invoice: InvoiceDraft(
                    number: "RE-9", invoiceDate: day(issued, 12, 1), client: SwissAddress(name: "Schule AG"),
                    lineItems: [InvoiceLineItem(description: "Kurs", amount: 50_000)]
                ),
                pdf: ArchiveSnapshotSupport.samplePDF(title: "RE-9", lines: []), replacing: nil
            )
            let closed = [2024, 2025, 2026]
            let years = PaymentRecording.closedYearsWithVATTurnoverChanged(
                document: document, paidDate: day(2026, 1, 20), amount: 50_000, createsBooking: !link,
                category: category, linking: hand,
                linkedPayments: PaymentRecording.linkedPayments(for: document.number, in: context),
                marks: marks, closedYears: closed
            )
            #expect(years == named)

            let before = standings(closed, context: context, store: store, balance: balance.store)
            let result = PaymentRecording.record(
                document: document, paidDate: day(2026, 1, 20), amount: 50_000, createsBooking: !link,
                category: category, linking: hand, store: store, context: context
            )
            guard case .success(let paid) = result else { Issue.record("expected success"); return }
            let after = standings(closed, context: context, store: store, balance: balance.store)

            // The years whose receivables change have their own sentence.
            let receivableYears = SavedDocument.receivableYearsChanged(from: document, to: paid)
            for year in closed where !receivableYears.contains(year) {
                let changed = before[year]?.vatRevenue != after[year]?.vatRevenue
                #expect(changed == years.contains(year), "\(year): \(before[year]?.vatRevenue ?? 0) → \(after[year]?.vatRevenue ?? 0)")
                #expect(before[year]?.revenue == after[year]?.revenue, "\(year): the revenue stays")
            }
            // 2025 counted the invoice as VAT turnover while it was open on 31 December.
            if named.contains(2025) {
                #expect(before[2025]?.vatRevenue == 130_000)
                #expect(after[2025]?.vatRevenue == 80_000)
            }
        }
    }
}
