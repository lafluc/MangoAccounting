// RevenueThresholds.swift
//
// Revenue thresholds that change a sole proprietor's obligations, in one place
// for the annual report's checks and the dashboard, with one definition of the
// revenue they are compared with. Intended to follow MWSTG Art. 10 Abs. 2
// lit. a, OR Art. 931 Abs. 1 and OR Art. 957 Abs. 1 Ziff. 1 as in force in
// 2026; the app only points them out and does not decide them.
//
// MWSTG Art. 10 Abs. 2 lit. a counts the turnover from supplies ("Leistungen",
// Art. 3 lit. c: given to a third party in return for payment). Goods the
// owner takes for private use (Naturalbezüge) are revenue on the income
// statement (ESTV Form 15a, Ziffer 1 b) but no supply to others, so this
// revenue leaves them out. OR Art. 931 and 957 count the "Umsatzerlös"; that
// it leaves them out as well is the app's reading, not verified, and the
// dashboard leaves the decision to the tax adviser. MWSTG Art. 10 Abs. 2bis
// counts the turnover without VAT; the app does not record VAT on bookings,
// so for a VAT-registered business this revenue includes the VAT that its
// payments contained.
//
// The VAT threshold counts the turnover from supplies in Switzerland and
// abroad (MWSTG Art. 10 Abs. 2 lit. a), so exports and services to foreign
// clients count. Supplies exempt under Art. 21 Abs. 2 (medical treatment,
// teaching, renting property) and money that is no consideration under Art.
// 18 Abs. 2 (subsidies, donations) do not count: the income of categories
// marked "Not VAT turnover" (`CategoryMarks`) is left out of the VAT turnover
// only. The commercial register (OR Art. 931) and full bookkeeping (OR Art.
// 957) count the "Umsatzerlös", so their revenue keeps that income. Buying
// more than CHF 10'000 of services in a calendar year from foreign companies
// that are not in the Swiss VAT register makes a business liable for the
// acquisition tax (MWSTG Art. 45 Abs. 2 lit. b) whatever its turnover; the
// app does not check that.
//
// The revenue counts a supply when it is invoiced, not when it is paid: the
// payments plus the change in receivables (MWSTG Art. 10 Abs. 2bis counts the
// VAT turnover "nach den vereinbarten Entgelten" as well). So the VAT
// turnover leaves out what is not VAT turnover on the same basis: the
// payments in marked categories, plus the change in the receivables that are
// not VAT turnover (`YearEndReceivables.notVATTurnover`). Otherwise an exempt
// invoice open on 31 December would count as taxable in its year and be
// subtracted twice in the year it is paid. A receivable has no category of
// its own: an invoice from the app counts as its payment is booked (the
// bookings linked to it, `InvoicePayments`), and a line of the year-end list
// carries its own mark. An invoice not paid yet, or paid with a booking that
// is not linked to it, counts as VAT turnover.

import CoreData
import SwiftUI

enum RevenueThreshold: String, CaseIterable, Identifiable {
    /// VAT liability: from CHF 100'000 turnover within a year, in Switzerland
    /// and abroad (MWSTG Art. 10 Abs. 2 lit. a).
    case vatLiability
    /// Entry in the commercial register: from CHF 100'000 revenue in the last
    /// fiscal year (OR Art. 931 Abs. 1; liberal professions without a
    /// commercially run business are excepted).
    case commercialRegister
    /// Full bookkeeping instead of the simplified one: from CHF 500'000
    /// revenue in the last fiscal year (OR Art. 957 Abs. 1 Ziff. 1).
    case fullBookkeeping

    var id: String { rawValue }

    /// The threshold in CHF.
    var amount: Double {
        switch self {
        case .vatLiability, .commercialRegister: return 100_000
        case .fullBookkeeping: return 500_000
        }
    }

    var legalReference: String {
        switch self {
        case .vatLiability: return "Art. 10 Abs. 2 lit. a MWSTG"
        case .commercialRegister: return "Art. 931 Abs. 1 OR"
        case .fullBookkeeping: return "Art. 957 Abs. 1 Ziff. 1 OR"
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .vatLiability: return "VAT registration"
        case .commercialRegister: return "Commercial register entry"
        case .fullBookkeeping: return "Full bookkeeping"
        }
    }

    /// Wording for the German annual report.
    var germanDescription: String {
        switch self {
        case .vatLiability:
            return "Umsatz ab CHF 100’000: MWST-Pflicht prüfen (\(legalReference))"
        case .commercialRegister:
            return "Umsatz ab CHF 100’000: Eintragung ins Handelsregister prüfen (\(legalReference))"
        case .fullBookkeeping:
            return "Umsatz ab CHF 500’000: ab dem folgenden Geschäftsjahr doppelte Buchführung "
                + "und Rechnungslegung nötig (\(legalReference))"
        }
    }

    /// The VAT line of the German annual report when the VAT turnover is not
    /// the revenue: without income that is not VAT turnover, or converted to
    /// a full year.
    static var germanVATTurnoverDescription: String {
        "MWST-Umsatz ab CHF 100’000: MWST-Pflicht prüfen (\(RevenueThreshold.vatLiability.legalReference))"
    }

    func isReached(by revenue: Double) -> Bool {
        Money.roundToCents(revenue) >= amount
    }

    /// The thresholds `revenue` reaches, lowest first.
    static func reached(by revenue: Double) -> [RevenueThreshold] {
        allCases.filter { $0.isReached(by: revenue) }
    }

    /// The thresholds that apply to a business, lowest first. A business
    /// registered for VAT is liable already, so the VAT-liability threshold
    /// tells it nothing. The report's checks and threshold note, the
    /// dashboard's panel and its warning row all drop it through this rule.
    static func applicable(isVATRegistered: Bool) -> [RevenueThreshold] {
        allCases.filter { $0 != .vatLiability || !isVATRegistered }
    }
}

/// The day the business started, as set in Settings ("Business started on"):
/// "2026-03-16" under its own key, absent or empty when not set.
enum BusinessStart {
    static let storageKey = "businessStartDate"

    /// The day in `text` ("2026-03-16"), at noon in `calendar` (Swiss time
    /// by default); nil for an empty or unreadable text.
    static func date(from text: String, in calendar: Calendar = FiscalCalendar.calendar) -> Date? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: "-").map { Int($0) }
        guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2],
              (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        let components = DateComponents(year: year, month: month, day: day, hour: 12)
        guard let date = calendar.date(from: components), calendar.component(.day, from: date) == day
        else { return nil }
        return date
    }

    /// "2026-03-16" for the day of `date` in `calendar` (Swiss time by
    /// default, the time a picker with `swissDateFormatting` shows).
    static func text(of date: Date, in calendar: Calendar = FiscalCalendar.calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The start stored in `defaults`, if one is set.
    static func load(from defaults: UserDefaults = .standard) -> Date? {
        date(from: defaults.string(forKey: storageKey) ?? "")
    }

    /// The months of `year` in which the business was active, when it
    /// started in `year` after 1 January; nil for every other year.
    ///
    /// MWSTV Art. 9 Abs. 3: "Wurde die für die Steuerpflicht massgebende
    /// Tätigkeit nicht während eines ganzen Jahres ausgeübt, so ist der Umsatz
    /// auf ein volles Jahr umzurechnen." The text names no unit for the
    /// conversion. The app counts the active time in months: each calendar
    /// month after the month of the start counts in full, and the month of
    /// the start counts by its days, from the day of the start to the end of
    /// the month. A start on 1 July gives 6 months; a start on 16 March 2026
    /// gives 9 + 16/31 months. The turnover is converted by 12 / months.
    static func activeMonths(in year: Int, start: Date?) -> Double? {
        guard let start, FiscalCalendar.year(of: start) == year else { return nil }
        let calendar = FiscalCalendar.calendar
        let month = calendar.component(.month, from: start)
        let day = calendar.component(.day, from: start)
        guard month > 1 || day > 1 else { return nil }
        let daysInMonth = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        return Double(12 - month) + Double(daysInMonth - day + 1) / Double(daysInMonth)
    }
}

/// A fiscal year's revenue against the thresholds. The annual report, the
/// dashboard and the invoice form all get it from
/// `ThresholdRevenue.standing`, so they cannot disagree.
struct ThresholdYearStanding: Identifiable, Equatable {
    var year: Int
    /// The revenue (Umsatzerlös) that the commercial-register and the
    /// full-bookkeeping thresholds count.
    var revenue: Double
    /// The turnover that the VAT threshold counts: `revenue` without the
    /// income of the categories marked "Not VAT turnover".
    var vatRevenue: Double
    /// The months the business was active in the year, when it started
    /// during the year (`BusinessStart.activeMonths`); nil for a full year.
    var activeMonths: Double?
    /// The year-end lists at the start or the end of the year cannot be
    /// read, so their receivables are missing from the revenue.
    var isIncomplete = false
    var id: Int { year }

    /// `vatRevenue` nil: the same as `revenue`.
    init(year: Int, revenue: Double, vatRevenue: Double? = nil, activeMonths: Double? = nil,
         isIncomplete: Bool = false) {
        self.year = year
        self.revenue = revenue
        self.vatRevenue = vatRevenue ?? revenue
        self.activeMonths = activeMonths
        self.isIncomplete = isIncomplete
    }

    /// The VAT turnover converted to a full year (MWSTV Art. 9 Abs. 3), in
    /// the year the business started; nil for a full year.
    var convertedVATRevenue: Double? {
        guard let activeMonths, activeMonths > 0 else { return nil }
        return Money.roundToCents(vatRevenue * 12 / activeMonths)
    }

    /// The figure `threshold` is compared with. Only the VAT threshold uses
    /// the VAT turnover, and only it is converted to a full year.
    func figure(for threshold: RevenueThreshold) -> Double {
        switch threshold {
        case .vatLiability: return convertedVATRevenue ?? vatRevenue
        case .commercialRegister, .fullBookkeeping: return revenue
        }
    }

    func isReached(_ threshold: RevenueThreshold) -> Bool {
        threshold.isReached(by: figure(for: threshold))
    }

    /// The thresholds the year reaches that apply to the business
    /// (`RevenueThreshold.applicable`), lowest first.
    func reachedThresholds(isVATRegistered: Bool) -> [RevenueThreshold] {
        RevenueThreshold.applicable(isVATRegistered: isVATRegistered).filter(isReached)
    }

    /// The dashboard's standings, per year: the income bookings from
    /// `transactions`, the receivables at each year end from
    /// `ReceivableFigures`, as the annual report reads them. The invoices
    /// open at a year end count as their linked bookings in `transactions`
    /// are booked (`InvoicePayments`).
    static func make(
        years: [Int], transactions: [TransactionItem], yearEnds: [Int: YearEndReceivables],
        unreadableYearEnds: Set<Int> = [], marks: CategoryMarks = CategoryMarks(), businessStart: Date? = nil
    ) -> [ThresholdYearStanding] {
        let payments = InvoicePayments(transactions: transactions)
        return years.map { year in
            ThresholdRevenue.standing(
                of: year,
                incomeByCategory: ThresholdRevenue.incomeByCategory(in: year, transactions: transactions),
                atEnd: yearEnds[year] ?? YearEndReceivables(),
                atStart: yearEnds[year - 1] ?? YearEndReceivables(),
                payments: payments,
                marks: marks,
                businessStart: businessStart,
                isIncomplete: unreadableYearEnds.contains(year) || unreadableYearEnds.contains(year - 1)
            )
        }
    }

    /// The standings with the receivables at each year end given as totals,
    /// none of them known to be "Not VAT turnover".
    static func make(
        years: [Int], transactions: [TransactionItem], receivablesAtYearEnd: [Int: Double],
        unreadableYearEnds: Set<Int> = [], marks: CategoryMarks = CategoryMarks(), businessStart: Date? = nil
    ) -> [ThresholdYearStanding] {
        make(
            years: years, transactions: transactions,
            yearEnds: receivablesAtYearEnd.mapValues { YearEndReceivables(listed: $0) },
            unreadableYearEnds: unreadableYearEnds, marks: marks, businessStart: businessStart
        )
    }

    /// The standing of `year` read from the stores, for a screen that does
    /// not hold the ledger (the invoice form): the year's income bookings
    /// from `context`, the receivables from the archive and the year-end
    /// lists, and the bookings linked to the invoices open at either year
    /// end, as the dashboard and the report read them.
    static func load(
        year: Int, context: NSManagedObjectContext, documents: [SavedDocument], balanceStore: BalanceSheetStore,
        marks: CategoryMarks, businessStart: Date?
    ) -> ThresholdYearStanding {
        let request = LedgerQuery.fetchRequest(year: year, kind: .income, category: nil, sort: .dateAscending)
        let income = (try? context.fetch(request)) ?? []
        let atEnd = ThresholdRevenue.yearEndReceivables(of: year, documents: documents, balanceStore: balanceStore)
        let atStart = ThresholdRevenue.yearEndReceivables(of: year - 1, documents: documents, balanceStore: balanceStore)
        // Every income booking linked to an invoice, of any year: a payment
        // is often booked in the year after the invoice was open.
        let linked: [TransactionItem]
        if atEnd.openInvoices.isEmpty && atStart.openInvoices.isEmpty {
            linked = []
        } else {
            let linkedRequest = TransactionItem.fetchRequest()
            linkedRequest.predicate = NSPredicate(
                format: "type == %@ AND linkedInvoiceNumber != nil", TransactionKind.income.rawValue
            )
            // Without the receipts, which are stored in the row.
            linkedRequest.propertiesToFetch = LedgerQuery.listedProperties
            linked = (try? context.fetch(linkedRequest)) ?? []
        }
        return ThresholdRevenue.standing(
            of: year,
            incomeByCategory: ThresholdRevenue.incomeByCategory(in: year, transactions: income),
            atEnd: atEnd,
            atStart: atStart,
            payments: InvoicePayments(transactions: linked),
            marks: marks,
            businessStart: businessStart,
            isIncomplete: balanceStore.isDecember31Unreadable(of: year) || balanceStore.isDecember31Unreadable(of: year - 1)
        )
    }

    /// `load` off the main thread, for the invoice form, which asks again
    /// whenever the invoice's year changes: the bookings are read on a
    /// context of their own on `coordinator` (what is saved), the archive
    /// from `documentStore`.
    static func loadInBackground(
        year: Int, coordinator: NSPersistentStoreCoordinator, documentStore: DocumentStore,
        balanceStore: BalanceSheetStore, marks: CategoryMarks, businessStart: Date?
    ) async -> ThresholdYearStanding {
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        context.name = "threshold standing"
        // Both are read from any thread: the archive under its lock, the
        // year-end lists from UserDefaults, which is thread-safe.
        nonisolated(unsafe) let documentStore = documentStore
        nonisolated(unsafe) let balanceStore = balanceStore
        // Runs on the context's own queue, not the main thread.
        return await context.perform {
            load(year: year, context: context, documents: documentStore.listDocuments(),
                 balanceStore: balanceStore, marks: marks, businessStart: businessStart)
        }
    }
}

/// The receivables that count as revenue on one 31 December (Form 15a,
/// Ziffer 1 c and d), with what the app knows of their VAT status: the
/// invoices from the archive still open then, by number, and the customer
/// receivables and work in progress on the year-end list.
struct YearEndReceivables: Equatable {

    /// An invoice from the archive still open on the day.
    struct OpenInvoice: Equatable {
        var number: String
        var amount: Double
    }

    var openInvoices: [OpenInvoice] = []
    /// Customer receivables and work in progress on the year-end list.
    var listed: Double = 0
    /// The part of `listed` on lines marked "Not VAT turnover".
    var listedNotVATTurnover: Double = 0

    /// All of them (`ThresholdRevenue.receivablesAtEnd`).
    var total: Double {
        Money.sumOfRounded([Money.sumOfRounded(openInvoices.map(\.amount)), listed])
    }

    /// The part that is not VAT turnover: the marked lines of the list, and
    /// each open invoice in the share of its linked bookings that are in
    /// categories marked "Not VAT turnover" (`InvoicePayments`). An invoice
    /// without a linked booking counts as VAT turnover.
    func notVATTurnover(payments: InvoicePayments, marks: CategoryMarks) -> Double {
        let invoices = openInvoices.map {
            Money.roundToCents($0.amount * payments.notVATTurnoverShare(of: $0.number, marks: marks))
        }
        return Money.sumOfRounded(invoices + [listedNotVATTurnover])
    }
}

/// The income bookings linked to an invoice of the archive, per invoice
/// number: the amount booked in each category. Recording a payment in the
/// archive books it with the invoice's number (`linkedInvoiceNumber`), so
/// the category the payment is booked in tells whether the invoice, while it
/// was open, was VAT turnover.
struct InvoicePayments: Equatable {

    /// CHF per trimmed category, per trimmed invoice number.
    private(set) var byInvoice: [String: [String: Double]] = [:]

    init() {}

    /// From `(invoice number, category, amount)` of income bookings; those
    /// without an invoice number are left out.
    init(_ payments: [(number: String, category: String, amount: Double)]) {
        for payment in payments {
            add(payment.amount, in: payment.category, to: payment.number)
        }
    }

    /// These payments and one more income booking of `amount` in `category`,
    /// linked to the invoice `number`: what recording a payment links.
    func adding(_ amount: Double, in category: String, to number: String) -> InvoicePayments {
        var payments = self
        payments.add(amount, in: category, to: number)
        return payments
    }

    private mutating func add(_ amount: Double, in category: String, to number: String) {
        let number = number.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !number.isEmpty else { return }
        byInvoice[number, default: [:]][CategoryMarks.key(category), default: 0] += Money.roundToCents(amount)
    }

    /// The income bookings of `bookings` (every year) linked to an invoice.
    init(bookings: [ReportTransaction]) {
        self.init(bookings.filter { $0.kind == .income }.map {
            (number: $0.linkedInvoiceNumber, category: $0.category, amount: $0.amount)
        })
    }

    /// The income entries of `transactions` (every year) linked to an invoice.
    init(transactions: [TransactionItem]) {
        self.init(transactions.filter { $0.kind == .income }.map {
            (number: $0.linkedInvoiceNumber ?? "", category: $0.category ?? "", amount: $0.amount)
        })
    }

    /// The share, from 0 to 1, of the bookings linked to the invoice `number`
    /// that are in categories marked "Not VAT turnover"; 0 when none is
    /// linked to it.
    func notVATTurnoverShare(of number: String, marks: CategoryMarks) -> Double {
        guard let amounts = byInvoice[number.trimmingCharacters(in: .whitespacesAndNewlines)] else { return 0 }
        let total = amounts.values.reduce(0, +)
        guard total > 0 else { return 0 }
        let marked = amounts.filter { marks.contains(.notVATTurnover, $0.key) }.values.reduce(0, +)
        return min(max(marked / total, 0), 1)
    }
}

/// The revenue (Umsatz) the thresholds are compared with.
enum ThresholdRevenue {

    /// Revenue of a fiscal year as ESTV Form 15a defines it for simplified
    /// bookkeeping: customer payments received (income bookings), plus the
    /// receivables that count as revenue at the end of the year, minus those
    /// at its start (`receivablesAtEnd(of:documents:balanceStore:)`). Unlike
    /// Form 15a, without the goods taken for private use (Ziffer 1 b) and
    /// without deducting VAT (Ziffer 1 e); see the comment at the top.
    static func revenue(incomeBookings: Double, receivablesAtEnd: Double, receivablesAtStart: Double) -> Double {
        Money.roundToCents(incomeBookings + receivablesAtEnd - receivablesAtStart)
    }

    /// Revenue of `year` (see `revenue(incomeBookings:receivablesAtEnd:receivablesAtStart:)`).
    static func revenue(
        of year: Int, incomeBookings: Double, documents: [SavedDocument], balanceStore: BalanceSheetStore
    ) -> Double {
        revenue(
            incomeBookings: incomeBookings,
            receivablesAtEnd: receivablesAtEnd(of: year, documents: documents, balanceStore: balanceStore),
            receivablesAtStart: receivablesAtEnd(of: year - 1, documents: documents, balanceStore: balanceStore)
        )
    }

    /// The standing of a year against the thresholds: the one computation
    /// behind the annual report, the dashboard and the invoice form.
    ///
    /// `incomeByCategory` holds the year's income bookings per trimmed
    /// category, each sum rounded. The revenue counts all of them, plus the
    /// change in the receivables. The VAT turnover leaves out what is not VAT
    /// turnover on the same basis: the categories marked "Not VAT turnover",
    /// and the change in the receivables that are not VAT turnover
    /// (`notVATTurnoverAtEnd` minus `notVATTurnoverAtStart`, parts of
    /// `receivablesAtEnd` and `receivablesAtStart`).
    static func standing(
        of year: Int, incomeByCategory: [String: Double], receivablesAtEnd: Double, receivablesAtStart: Double,
        notVATTurnoverAtEnd: Double = 0, notVATTurnoverAtStart: Double = 0,
        marks: CategoryMarks, businessStart: Date?, isIncomplete: Bool = false
    ) -> ThresholdYearStanding {
        let revenue = revenue(
            incomeBookings: Money.sumOfRounded(incomeByCategory.values),
            receivablesAtEnd: receivablesAtEnd, receivablesAtStart: receivablesAtStart
        )
        let markedIncome = Money.sumOfRounded(
            incomeByCategory.filter { marks.contains(.notVATTurnover, $0.key) }.map(\.value)
        )
        let notVATTurnover = Money.sumOfRounded([markedIncome, notVATTurnoverAtEnd, -notVATTurnoverAtStart])
        return ThresholdYearStanding(
            year: year, revenue: revenue, vatRevenue: Money.roundToCents(revenue - notVATTurnover),
            activeMonths: BusinessStart.activeMonths(in: year, start: businessStart), isIncomplete: isIncomplete
        )
    }

    /// The standing of `year` from its receivables on 31 December
    /// (`atEnd`) and on the 31 December before (`atStart`); the invoices
    /// among them count as `payments` books them.
    static func standing(
        of year: Int, incomeByCategory: [String: Double], atEnd: YearEndReceivables, atStart: YearEndReceivables,
        payments: InvoicePayments, marks: CategoryMarks, businessStart: Date?, isIncomplete: Bool = false
    ) -> ThresholdYearStanding {
        standing(
            of: year, incomeByCategory: incomeByCategory,
            receivablesAtEnd: atEnd.total, receivablesAtStart: atStart.total,
            notVATTurnoverAtEnd: atEnd.notVATTurnover(payments: payments, marks: marks),
            notVATTurnoverAtStart: atStart.notVATTurnover(payments: payments, marks: marks),
            marks: marks, businessStart: businessStart, isIncomplete: isIncomplete
        )
    }

    /// The standing of `year` with the receivables read from the archive and
    /// the year-end lists, and the invoices among them counted as the
    /// bookings linked to them (`payments`) are booked.
    static func standing(
        of year: Int, incomeByCategory: [String: Double], documents: [SavedDocument], balanceStore: BalanceSheetStore,
        payments: InvoicePayments, marks: CategoryMarks, businessStart: Date?
    ) -> ThresholdYearStanding {
        standing(
            of: year, incomeByCategory: incomeByCategory,
            atEnd: yearEndReceivables(of: year, documents: documents, balanceStore: balanceStore),
            atStart: yearEndReceivables(of: year - 1, documents: documents, balanceStore: balanceStore),
            payments: payments, marks: marks, businessStart: businessStart,
            isIncomplete: balanceStore.isDecember31Unreadable(of: year) || balanceStore.isDecember31Unreadable(of: year - 1)
        )
    }

    /// The receivables that count as revenue on 31 December of `year`
    /// (Form 15a, Ziffer 1 c and d): invoices from the archive still unpaid
    /// then, plus the customer receivables and the work in progress on the
    /// year-end list. Other receivables on that list (deposits, loans
    /// granted, refunds due) are not revenue and do not count.
    ///
    /// The list is the one that stands for that date
    /// (`BalanceSheetStore.figuresOnDecember31(of:)`), so the end of one year
    /// and the start of the next are always the same figure.
    static func receivablesAtEnd(of year: Int, documents: [SavedDocument], balanceStore: BalanceSheetStore) -> Double {
        yearEndReceivables(of: year, documents: documents, balanceStore: balanceStore).total
    }

    /// The receivables of `receivablesAtEnd(of:documents:balanceStore:)`,
    /// with the open invoices by number and the part of the list marked "Not
    /// VAT turnover".
    static func yearEndReceivables(
        of year: Int, documents: [SavedDocument], balanceStore: BalanceSheetStore
    ) -> YearEndReceivables {
        let figures = balanceStore.figuresOnDecember31(of: year)
        let list = figures.inputs.receivables(opening: figures.opening)
        return YearEndReceivables(
            openInvoices: openInvoices(atEndOf: year, in: documents).map {
                YearEndReceivables.OpenInvoice(number: $0.number, amount: $0.total ?? 0)
            },
            listed: list.revenueRelevant,
            listedNotVATTurnover: list.notVATTurnover
        )
    }

    /// Invoices written in the app and unpaid on 31 December of `year`,
    /// 23:59:59 Swiss time (as `DocumentStore.openReceivables(atEndOfYear:)`),
    /// oldest first.
    static func openInvoices(atEndOf year: Int, in documents: [SavedDocument]) -> [SavedDocument] {
        let asOf = FiscalCalendar.yearBounds(year).end.addingTimeInterval(-1)
        return documents
            .filter { $0.isOpenReceivable(asOf: asOf) }
            .sorted { ($0.invoiceDate ?? $0.date, $0.number) < ($1.invoiceDate ?? $1.date, $1.number) }
    }

    /// The income bookings of `year` in CHF, summed as displayed. Private
    /// contributions and every other kind are not revenue.
    static func incomeBookings(in year: Int, transactions: [TransactionItem]) -> Double {
        Money.sumOfRounded(incomeByCategory(in: year, transactions: transactions).values)
    }

    /// The income bookings of `year` per category, trimmed, each rounded to
    /// the rappen and summed as the annual report groups them
    /// (`AnnualReportBuilder.incomeFigures`).
    static func incomeByCategory(in year: Int, transactions: [TransactionItem]) -> [String: Double] {
        var amounts: [String: [Double]] = [:]
        for item in transactions where item.kind == .income && item.date.map(FiscalCalendar.year(of:)) == year {
            let category = (item.category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            amounts[category, default: []].append(Money.roundToCents(item.amount))
        }
        return amounts.mapValues { Money.sumOfRounded($0) }
    }
}
