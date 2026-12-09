// ReportChecks.swift
//
// What still needs attention before a year's report can be filed: missing
// balance-sheet figures or lists (including the stock of goods and
// materials), an equity difference, bookings without receipts, expenses
// without a recipient or a category, possible double bookings of assets,
// invoices without a payment status, the revenue thresholds of OR and MWSTG
// (and a VAT liability that started with the year), and whether the year is
// closed and archived (and whether the closed years can be read). Computed by
// `AnnualReportBuilder`; shown as the checklist on the Annual Report tab.

import Foundation

struct ReportCheck: Identifiable, Hashable {

    enum Severity: Int, Comparable, Hashable {
        case ok, info, warning, error

        static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    enum Kind: Hashable {
        /// The previous year's revenue reached CHF 500'000: this year needs
        /// full bookkeeping (Art. 957 Abs. 1 Ziff. 1 OR).
        case fullBookkeepingRequired(previousYear: Int, revenue: Double)
        /// Balance-sheet equity differs from what the year explains.
        case equityDifference(Double)
        /// The difference is shown as a private withdrawal or contribution.
        case equityDifferenceShownAsPrivate(Double)
        case equityReconciled
        case liquidAssetsMissing
        /// Payables or loans are not entered, so the balance sheet prints
        /// "nicht erfasst" for them; 0 is a valid entry.
        case debtsNotEntered
        /// The year starts from opening figures, none are entered, and the
        /// business existed before.
        case openingBalanceMissing(previousYear: Int)
        /// The stored year-end figures of these years cannot be read; they
        /// are kept unchanged and the statements show them as unreadable.
        case balanceFiguresUnreadable(years: [Int])
        /// The year started with a stock of goods and materials, and its
        /// stock on 31 December is not entered: the whole opening stock then
        /// counts as used up.
        case stockNotEntered
        /// There is a stock on 31 December, none is entered for the start of
        /// the year, and the business existed before: the whole stock then
        /// lowers the year's cost of goods.
        case openingStockNotEntered(previousYear: Int)
        /// Year-end figures entered as one total before the lists existed;
        /// ESTV Wegleitung 15b asks for the lists themselves.
        case figuresNotItemised(Int)
        /// Archived before 2.0 without a payment status; not in receivables.
        case untrackedInvoices(Int)
        case expensesWithoutReceipt(Int)
        /// Expenses with no client or supplier: ESTV Wegleitung 15b asks
        /// for the recipient of every expense.
        case expensesWithoutCounterparty(Int)
        /// Expenses without a category, recorded before a category was
        /// required; they count as miscellaneous expenses.
        case expensesWithoutCategory(Int)
        /// Recorded before 2.0; the class is inferred from the rate.
        case assetsWithoutClass(Int)
        /// Rate above the ESTV Normalsatz: the excess may be added back.
        case ratesAboveNormal(Int)
        /// Bookings with a type no version of the app writes; left out.
        case unknownEntryTypes(Int)
        /// Bookings that look like an asset purchase booked as an expense, or
        /// a sale's proceeds booked as income: each would count twice.
        case possibleDoubleBookings(Int)
        /// The year reaches a threshold that applies to the business.
        /// `revenue` is the figure the threshold counts (the VAT turnover for
        /// the VAT threshold); `convertedRevenue` the VAT turnover converted
        /// to a full year, in the year the business started.
        case revenueThreshold(RevenueThreshold, revenue: Double, convertedRevenue: Double? = nil)
        /// Not registered for VAT, and the previous year's VAT turnover
        /// reached CHF 100'000: the business is liable from 1 January of
        /// this year (MWSTG Art. 14 Abs. 3, MWSTV Art. 9 Abs. 3) and must
        /// register within 30 days (MWSTG Art. 66 Abs. 1).
        case vatLiableFromStartOfYear(previousYear: Int, vatRevenue: Double, convertedRevenue: Double?)
        /// The year has not ended yet: closing and archiving come later.
        case yearInProgress
        case yearOpen
        /// The year is closed; nil when its stored closing date cannot be
        /// read.
        case yearClosed(Date?)
        /// The stored list of closed years cannot be read at all: it is kept
        /// unchanged, and every year reads as open.
        case closedYearsUnreadable
        case notArchived
        case archived(number: String, archivedOn: Date)
    }

    /// What the checklist offers to do about it.
    enum Action: Hashable {
        /// Go to the balance-sheet figures.
        case enterBalanceSheet
        /// Start the years whose stored figures cannot be read over without
        /// figures, keeping a copy of what was stored.
        case startOver(years: [Int])
        /// Go to the equity reconciliation, where the difference can be shown
        /// as private.
        case reviewEquity
        case showTransactions
        case showAssets
        case showArchive
        case closeYear
        case generatePDF
    }

    let kind: Kind
    let severity: Severity
    let action: Action?

    init(_ kind: Kind, _ severity: Severity, action: Action? = nil) {
        self.kind = kind
        self.severity = severity
        self.action = action
    }

    var id: String {
        switch kind {
        case .fullBookkeepingRequired: return "fullBookkeepingRequired"
        case .equityDifference: return "equityDifference"
        case .equityDifferenceShownAsPrivate: return "equityDifferenceShownAsPrivate"
        case .equityReconciled: return "equityReconciled"
        case .liquidAssetsMissing: return "liquidAssetsMissing"
        case .debtsNotEntered: return "debtsNotEntered"
        case .openingBalanceMissing: return "openingBalanceMissing"
        case .balanceFiguresUnreadable: return "balanceFiguresUnreadable"
        case .stockNotEntered: return "stockNotEntered"
        case .openingStockNotEntered: return "openingStockNotEntered"
        case .figuresNotItemised: return "figuresNotItemised"
        case .untrackedInvoices: return "untrackedInvoices"
        case .expensesWithoutReceipt: return "expensesWithoutReceipt"
        case .expensesWithoutCounterparty: return "expensesWithoutCounterparty"
        case .expensesWithoutCategory: return "expensesWithoutCategory"
        case .assetsWithoutClass: return "assetsWithoutClass"
        case .ratesAboveNormal: return "ratesAboveNormal"
        case .unknownEntryTypes: return "unknownEntryTypes"
        case .possibleDoubleBookings: return "possibleDoubleBookings"
        case .revenueThreshold(let threshold, _, _): return "revenueThreshold.\(threshold.rawValue)"
        case .vatLiableFromStartOfYear: return "vatLiableFromStartOfYear"
        case .yearInProgress: return "yearInProgress"
        case .yearOpen: return "yearOpen"
        case .yearClosed: return "yearClosed"
        case .closedYearsUnreadable: return "closedYearsUnreadable"
        case .notArchived: return "notArchived"
        case .archived: return "archived"
        }
    }

    /// Most severe first; the builder's order within a severity.
    static func sorted(_ checks: [ReportCheck]) -> [ReportCheck] {
        checks.enumerated()
            .sorted { ($0.element.severity, -$0.offset) > ($1.element.severity, -$1.offset) }
            .map(\.element)
    }
}
