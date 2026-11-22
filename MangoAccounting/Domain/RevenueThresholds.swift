// RevenueThresholds.swift
//
// Revenue thresholds that change a sole proprietor's obligations, in one place
// for the annual report's checks and the dashboard, with one definition of the
// revenue they are compared with. Intended to follow MWSTG Art. 10 Abs. 2
// lit. a, OR Art. 931 Abs. 1 and OR Art. 957 Abs. 1 Ziff. 1 as in force in
// 2026; the app only points them out and does not decide them.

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
    /// open receivables at the end of the year, minus those at its start.
    static func revenue(incomeBookings: Double, receivablesAtEnd: Double, receivablesAtStart: Double) -> Double {
        Money.roundToCents(incomeBookings + receivablesAtEnd - receivablesAtStart)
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
