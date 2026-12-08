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
            return "Umsatz ab CHF 500’000: ab dem folgenden Geschäftsjahr doppelte Buchhaltung "
                + "und Rechnungslegung nötig (\(legalReference))"
        }
    }

    func isReached(by revenue: Double) -> Bool {
        Money.roundToCents(revenue) >= amount
    }

    /// The thresholds `revenue` reaches, lowest first.
    static func reached(by revenue: Double) -> [RevenueThreshold] {
        allCases.filter { $0.isReached(by: revenue) }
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
    /// The dashboard and the annual report both use this computation, so
    /// they show the same figure for the same year.
    static func revenue(
        of year: Int, incomeBookings: Double, documents: [SavedDocument], balanceStore: BalanceSheetStore
    ) -> Double {
        revenue(
            incomeBookings: incomeBookings,
            receivablesAtEnd: receivablesAtEnd(of: year, documents: documents, balanceStore: balanceStore),
            receivablesAtStart: receivablesAtEnd(of: year - 1, documents: documents, balanceStore: balanceStore)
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
        let invoices = Money.sumOfRounded(openInvoices(atEndOf: year, in: documents).map { $0.total ?? 0 })
        let figures = balanceStore.figuresOnDecember31(of: year)
        let list = figures.inputs.receivables(opening: figures.opening)
        return Money.sumOfRounded([invoices, list.revenueRelevant])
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
        Money.sumOfRounded(
            transactions
                .filter { $0.kind == .income && $0.date.map(FiscalCalendar.year(of:)) == year }
                .map(\.amount)
        )
    }
}
