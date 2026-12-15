// ReportStatementViews.swift
//
// The Annual Report tab's own presentation of `AnnualReport`, in the app's
// language: key figures, the checklist, the equity reconciliation and the
// statements of the printed report as collapsible tables. The printed report
// itself is German (`ReportBlocks.swift`); these views only show the same
// figures.

import SwiftUI

// MARK: - Tables

/// One line of an in-app statement table.
struct ReportStatementRow: Identifiable {
    enum Style {
        /// A heading inside the table ("Revenue", "Assets").
        case group
        case line
        case subtotal
        case total
        /// The year's result: bold, double rule below.
        case result
    }

    enum Value {
        case amount(Double)
        /// A number that is not money, e.g. kilometres.
        case text(String)
        /// A balance-sheet figure the user has not entered.
        case notEntered
        /// A balance-sheet figure whose stored value cannot be read.
        case unreadable
        /// A word in place of an amount ("not determined").
        case note(LocalizedStringKey)
        /// Nothing to show in this column.
        case empty
    }

    let id: String
    let label: Text
    var detail: Text?
    var values: [Value] = []
    var style: Style = .line
    var indent: CGFloat = 0
}

/// A label column and right-aligned amount columns with tabular digits.
struct ReportStatementTable: View {
    /// Titles of the amount columns ("2026", "31.12.2025").
    let columns: [Text]
    let rows: [ReportStatementRow]
    var amountWidth: CGFloat = 124

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !columns.isEmpty {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    ForEach(Array(columns.enumerated()), id: \.offset) { _, title in
                        title
                            .lineLimit(1)
                            .frame(width: amountWidth, alignment: .trailing)
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .padding(.bottom, 4)
                Divider()
            }
            ForEach(rows) { row in
                rowView(row)
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: ReportStatementRow) -> some View {
        if row.style == .total || row.style == .result {
            Divider().padding(.top, 4)
        }
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                row.label
                    .font(font(for: row.style))
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = row.detail {
                    detail
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, row.indent)
            Spacer(minLength: 12)
            ForEach(Array(row.values.enumerated()), id: \.offset) { _, value in
                valueView(value)
                    .font(font(for: row.style))
                    .frame(width: amountWidth, alignment: .trailing)
                    .overlay(alignment: .top) {
                        if row.style == .subtotal {
                            Rectangle().fill(AppTheme.separator).frame(height: 1).offset(y: -4)
                        }
                    }
            }
        }
        .padding(.top, row.style == .group ? 12 : (row.style == .subtotal ? 8 : 5))
        .padding(.bottom, row.style == .result ? 6 : 3)
        .accessibilityElement(children: .combine)
        if row.style == .result {
            VStack(spacing: 2) {
                Divider()
                Divider()
            }
        }
    }

    @ViewBuilder
    private func valueView(_ value: ReportStatementRow.Value) -> some View {
        switch value {
        case .amount(let amount):
            Text(verbatim: SwissFormat.amount(amount))
                .monospacedDigit()
                .foregroundStyle(amount < 0 ? AppTheme.negative : AppTheme.textPrimary)
        case .text(let text):
            Text(verbatim: text)
                .monospacedDigit()
        case .notEntered:
            Text("not entered")
                .foregroundStyle(.orange)
        case .unreadable:
            Text("unreadable")
                .foregroundStyle(.orange)
        case .note(let text):
            Text(text)
                .foregroundStyle(AppTheme.textSecondary)
        case .empty:
            Text(verbatim: "–")
                .foregroundStyle(AppTheme.textSecondary)
        }
    }

    private func font(for style: ReportStatementRow.Style) -> Font {
        switch style {
        case .group: return .subheadline.weight(.semibold)
        case .line: return .body
        case .subtotal: return .body.weight(.medium)
        case .total: return .body.weight(.semibold)
        case .result: return .title3.weight(.semibold)
        }
    }
}

// MARK: - Form 15a, items 2 and 3

/// ESTV Form 15a, items 2 (cost of goods and materials) and 3 (gross
/// profit) of a year with goods, as the PDF prints them
/// (`Form15aCostOfGoods`). A breakdown: the income statement does not change.
struct ReportCostOfGoodsTable: View {
    let report: AnnualReport

    /// The revenue of item 3: for a VAT-registered business it includes the
    /// VAT that item 1 e deducts (`ReportBlockBuilder.costOfGoodsRevenueLabel`).
    static func revenueLabel(isVATRegistered: Bool) -> LocalizedStringResource {
        isVATRegistered ? "Revenue (item 1 f), including VAT" : "Revenue (item 1 f)"
    }

    var body: some View {
        let figures = report.costOfGoods
        let knowsPayments = figures.hasMarkedCategories
        let isComputed = knowsPayments && !figures.isUnreadable

        /// A stock or goods debt: goods debts are not itemised, rather than
        /// not entered, when the supplier invoices are one total. A stock
        /// that the year is not expected to have is only "not entered", in
        /// grey (`AnnualReport.stockIsExpected`).
        func balance(_ value: Double?, isDebt: Bool = false, payables: Double? = nil,
                     isExpected: Bool = true) -> ReportStatementRow.Value {
            if figures.isUnreadable { return .unreadable }
            if let value { return .amount(value) }
            if isDebt, payables != nil { return .note("not itemised") }
            return isExpected ? .notEntered : .note("not entered")
        }
        func computed(_ value: Double) -> ReportStatementRow.Value {
            isComputed ? .amount(value) : .note("not determined")
        }

        var rows = [
            ReportStatementRow(id: "a", label: Text("a) Stock of goods and materials at the start of the year"),
                               values: [balance(figures.stockAtStart, isExpected: report.openingStockIsExpected)],
                               indent: 12),
            ReportStatementRow(id: "b", label: Text("b) Payments for goods and materials"),
                               values: [knowsPayments ? .amount(figures.payments) : .note("not determined")], indent: 12),
            ReportStatementRow(id: "c", label: Text("c) Debts for goods and materials at the end of the year"),
                               values: [balance(figures.goodsDebtsAtEnd, isDebt: true, payables: report.balance.payables)],
                               indent: 12),
            ReportStatementRow(id: "subtotal", label: Text("Subtotal"), values: [computed(figures.subtotal)], style: .subtotal),
            ReportStatementRow(id: "d-stock", label: Text("d) Less the stock of goods and materials at the end of the year"),
                               values: [balance(figures.stockAtEnd, isExpected: report.stockIsExpected)], indent: 12),
            ReportStatementRow(id: "d-debts", label: Text("d) Less the debts for goods and materials at the start of the year"),
                               values: [balance(figures.goodsDebtsAtStart, isDebt: true,
                                                payables: report.openingBalance.payables)],
                               indent: 12),
        ]
        if report.identity.isVATRegistered {
            rows.append(ReportStatementRow(id: "d-vat", label: Text("d) Less the input VAT"),
                                           values: [.note("not split off")], indent: 12))
        }
        rows += [
            ReportStatementRow(id: "e", label: Text("e) Cost of goods and materials"),
                               values: [computed(figures.costOfGoods)], style: .total),
            ReportStatementRow(id: "1f", label: Text(Self.revenueLabel(isVATRegistered: report.identity.isVATRegistered)),
                               values: [.amount(figures.revenue)], indent: 12),
            ReportStatementRow(id: "3", label: Text("Gross profit (item 3: 1 f minus 2 e)"),
                               values: [computed(figures.grossProfit)], style: .total),
        ]

        return VStack(alignment: .leading, spacing: 8) {
            Text("ESTV Form 15a, items 2 and 3")
                .font(.subheadline.weight(.semibold))
            ReportStatementTable(columns: [Text(verbatim: FiscalCalendar.yearText(report.year))], rows: rows)
            Group {
                if !knowsPayments {
                    Text("No expense category is marked “Goods and materials”, so the app does not know the payments for goods and materials (b): the cost of goods (e) and the gross profit (3) are not determined. Mark the categories in Manage Categories.")
                } else if figures.paymentCategories.isEmpty {
                    Text("Payments (b): the expenses in the categories marked “Goods and materials”; none in \(FiscalCalendar.yearText(report.year)).")
                } else {
                    Text("Payments (b): the expenses in the categories marked “Goods and materials”: \(figures.paymentCategories.joined(separator: ", ")).")
                }
                if report.identity.isVATRegistered {
                    Text("The app does not split off VAT: the revenue includes the VAT that item 1 e deducts, and the payments (b) and the debts (c, d) include the input VAT to deduct under d. The form asks for both without VAT; the cost of goods (e) and the gross profit (3) here include them.")
                } else {
                    Text("The app does not split off the input VAT: the payments (b) and the debts (c, d) count with the VAT they contained.")
                }
                Text("Revenue (1 f): the income transactions, the goods taken for private use and the change in customer receivables and work in progress. Other business income, which the form asks for in item 4, is included if it is booked as income.")
                if figures.isUnreadable {
                    Text("The year-end figures cannot be read, so the cost of goods (e) and the gross profit (3) are not determined.")
                }
            }
            .font(.caption)
            .foregroundStyle(AppTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("report-form15a-cost-of-goods")
    }
}

// MARK: - Collapsible section

/// A card whose content folds away; its header keeps the key figure visible.
struct ReportDisclosureCard<Content: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    let summary: Text?
    @Binding var isExpanded: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        SectionCard {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { isExpanded.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 12)
                    Label(title, systemImage: systemImage)
                        .font(.headline)
                    Spacer(minLength: 12)
                    if let summary {
                        summary
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(title))
            .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
            .help(isExpanded ? Text("Collapse") : Text("Expand"))

            if isExpanded {
                content()
            }
        }
    }
}

// MARK: - Key figures

struct ReportKeyFigures: View {
    let report: AnnualReport

    private var previousYearText: String { FiscalCalendar.yearText(report.year - 1) }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            figure(
                "Total revenue", value: report.current.totalRevenue,
                previous: report.previous?.totalRevenue, color: AppTheme.positive
            )
            figure(
                "Total operating expenses", value: report.current.totalExpenses,
                previous: report.previous?.totalExpenses, color: AppTheme.negative
            )
            figure(
                report.current.result >= 0 ? "Annual profit" : "Annual loss", value: report.current.result,
                previous: report.previous?.result, color: AppTheme.accentSecondary
            )
            equityFigure
        }
    }

    private func figure(_ title: LocalizedStringKey, value: Double, previous: Double?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.callout)
                .foregroundStyle(AppTheme.textSecondary)
            AmountText(value, style: .signed)
                .font(.title3.weight(.semibold))
            if let previous {
                Text("\(previousYearText): \(SwissFormat.chf(previous))")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .monospacedDigit()
            } else {
                Text("No previous year")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accentBarCard(color: color)
    }

    private var equityFigure: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Equity on 31 December")
                .font(.callout)
                .foregroundStyle(AppTheme.textSecondary)
            if report.balance.isUnreadable {
                // The figures behind it cannot be read, so it is unknown.
                Text("unreadable")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.orange)
                Label("Balance sheet unreadable", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if report.balance.liquidAssets == nil {
                AmountText(report.balance.equity, style: .signed)
                    .font(.title3.weight(.semibold))
                Label("Liquid assets not entered", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                AmountText(report.balance.equity, style: .signed)
                    .font(.title3.weight(.semibold))
                Text("Total assets \(SwissFormat.chf(report.balance.totalAssets))")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
        .accentBarCard(color: AppTheme.accent)
    }
}

// MARK: - Checklist

struct ReportChecklistCard: View {
    let report: AnnualReport
    let perform: (ReportCheck.Action) -> Void

    private var attentionCount: Int {
        report.checks.filter { $0.severity >= .warning }.count
    }

    var body: some View {
        SectionCard {
            HStack(alignment: .firstTextBaseline) {
                Label("Before you file", systemImage: "checklist")
                    .font(.headline)
                Spacer()
                if attentionCount == 0 {
                    StatusBadge("Nothing open", tone: .positive, systemImage: "checkmark")
                } else {
                    StatusBadge(text: "To review: \(SwissFormat.count(attentionCount))", tone: .warning)
                }
            }
            VStack(spacing: 0) {
                ForEach(Array(report.checks.enumerated()), id: \.element.id) { index, check in
                    if index > 0 { Divider() }
                    row(check)
                }
            }
        }
    }

    private func row(_ check: ReportCheck) -> some View {
        let text = ReportCheckText(check: check, report: report)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: Self.symbol(for: check.severity))
                .foregroundStyle(Self.color(for: check.severity))
                .frame(width: 18)
                .accessibilityLabel(Self.severityLabel(for: check.severity))
            VStack(alignment: .leading, spacing: 2) {
                text.title
                    .fontWeight(.medium)
                text.detail
                    .font(.callout)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if let action = check.action {
                Button {
                    perform(action)
                } label: {
                    Text(Self.label(for: action))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 8)
    }

    static func symbol(for severity: ReportCheck.Severity) -> String {
        switch severity {
        case .ok: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    static func color(for severity: ReportCheck.Severity) -> Color {
        switch severity {
        case .ok: return AppTheme.positive
        case .info: return .blue
        case .warning: return .orange
        case .error: return AppTheme.negative
        }
    }

    static func severityLabel(for severity: ReportCheck.Severity) -> Text {
        switch severity {
        case .ok: return Text("Done")
        case .info: return Text("Note")
        case .warning: return Text("Warning")
        case .error: return Text("Error")
        }
    }

    static func label(for action: ReportCheck.Action) -> LocalizedStringKey {
        switch action {
        case .enterBalanceSheet: return "Enter Figures"
        case .startOver: return "Start Over…"
        case .reviewEquity: return "Review"
        case .showTransactions: return "Show Transactions"
        case .showAssets: return "Show Assets"
        case .showArchive: return "Open Archive"
        case .closeYear: return "Close Year…"
        case .generatePDF: return "Generate PDF…"
        }
    }
}

/// The title and explanation of a check in the app's language.
struct ReportCheckText {
    let title: Text
    let detail: Text

    /// What the VAT threshold counts, and how a first year counts.
    static let vatTurnoverRule = Text("The turnover from supplies in Switzerland and abroad counts, except supplies exempt under Art. 21 Abs. 2 MWSTG: income in categories marked “Not VAT turnover” is left out, and so are lines of “Receivables not invoiced in the app” marked “Not VAT turnover” and invoices open at a year end whose payment is booked in such a category and linked to the invoice. All other open invoices and receivables count. If you booked the payment of an exempt invoice by hand, link it to the invoice in Record Payment: until then, the invoice counts in the year at whose end it was open, and the next year’s VAT turnover is too low by its amount. When a business starts, the turnover expected in the next 12 months decides (Art. 9 Abs. 1 MWSTV); a first year that is not a full year is converted to a full year.")

    /// The records name the recipient of each expense (ESTV Wegleitung 15b),
    /// in the client / supplier field or in the description; entries from
    /// before 2.0 have no such field. Entries of a closed year are not edited.
    static func counterpartyDetail(isClosed: Bool) -> LocalizedStringResource {
        isClosed
            ? "The records of the expenses name the recipient of each expense (ESTV Wegleitung 15b), in the client / supplier field or in the description. Entries from before version 2.0 have no client / supplier field. This year is closed: check that the descriptions or the receipts name the recipients."
            : "The records of the expenses name the recipient of each expense (ESTV Wegleitung 15b), in the client / supplier field or in the description. Entries from before version 2.0 have no client / supplier field. Where the description does not name the recipient, add the client or supplier in Transactions."
    }

    init(check: ReportCheck, report: AnnualReport) {
        let yearText = FiscalCalendar.yearText(report.year)
        switch check.kind {
        case .fullBookkeepingRequired(let previousYear, let revenue):
            title = Text("Full bookkeeping required")
            detail = Text("Revenue \(FiscalCalendar.yearText(previousYear)) was \(SwissFormat.chf(revenue)). From \(yearText) on, the law requires double-entry bookkeeping with financial statements (\(RevenueThreshold.fullBookkeeping.legalReference)); this report does not replace it.")
        case .equityDifference(let difference):
            title = Text("Equity does not reconcile")
            detail = Text("Difference \(SwissFormat.chf(difference)). Unrecorded private withdrawals or contributions, or incomplete balance-sheet figures, usually explain it.")
        case .equityDifferenceShownAsPrivate(let difference):
            title = Text("Equity difference shown as private")
            detail = difference < 0
                ? Text("\(SwissFormat.chf(-difference)) appears as a private withdrawal (balance, calculated).")
                : Text("\(SwissFormat.chf(difference)) appears as a private contribution (balance, calculated).")
        case .equityReconciled:
            title = Text("Equity reconciles")
            detail = Text("Opening equity, the result and the private movements explain the balance sheet.")
        case .liquidAssetsMissing:
            title = Text("Liquid assets not entered")
            detail = Text("Enter the bank and cash balance on 31 December; without it the balance sheet is incomplete.")
        case .debtsNotEntered:
            title = Text("Unpaid supplier invoices or loans not entered")
            detail = Text("The PDF shows them as “nicht erfasst”. Save an empty list if there are none.")
        case .balanceFiguresUnreadable(let years):
            let yearsText = years.map(FiscalCalendar.yearText).joined(separator: ", ")
            title = Text("Year-end figures cannot be read")
            detail = Text("The stored year-end figures of \(yearsText) cannot be read by this version of the app. They are kept unchanged and cannot be edited here. The balance sheet shows them as “unreadable”; the changes in customer receivables, work in progress, stock and debts, and the private use of own goods, are left out, so the result and the revenue are incomplete.")
        case .stockNotEntered:
            title = Text("Stock on 31 December not entered")
            if (report.openingBalance.stock ?? 0) != 0 {
                detail = Text("The year started with a stock of goods and materials. Without the stock on 31 December, all of it counts as used up in the cost of goods. If nothing is left, choose “Enter None”.")
            } else {
                detail = Text("Goods and materials were paid for during the year. Enter what was left of them on 31 December, or choose “Enter None” if nothing was left: without the stock, all of them count as used up in the cost of goods.")
            }
        case .openingStockNotEntered(let previousYear):
            title = Text("Stock on 1 January not entered")
            detail = Text("The stock on 31 December \(FiscalCalendar.yearText(previousYear)) is not entered, so the whole stock at the end of this year lowers its cost of goods and the profit is too high. If the business had goods or materials then, enter them in this year's balance-sheet figures as the stock on 1 January.")
        case .figuresNotItemised(let count):
            title = Text("Year-end figures without a list: \(SwissFormat.count(count))")
            detail = Text("They were entered as one total. With simplified bookkeeping, the tax office expects lists of bank and cash, receivables and debts on 31 December. Open each figure marked “Not itemised” and enter its items.")
        case .openingBalanceMissing(let previousYear):
            title = Text("Opening balance missing")
            detail = Text("\(FiscalCalendar.yearText(previousYear)) has no year-end figures. Enter the opening values on 1 January so the equity can be reconciled.")
        case .untrackedInvoices(let count):
            title = Text("Invoices without payment status: \(SwissFormat.count(count))")
            detail = Text("Invoices archived before version 2.0 count as customer receivables only once you set whether they are paid.")
        case .expensesWithoutReceipt(let count):
            title = Text("Expenses without a receipt: \(SwissFormat.count(count))")
            detail = Text("Every transaction needs a voucher (Art. 957a OR). Attach the receipts, or keep the paper ones.")
        case .expensesWithoutCounterparty(let count):
            title = Text("Expenses without client / supplier: \(SwissFormat.count(count))")
            detail = Text(Self.counterpartyDetail(isClosed: report.isClosed))
        case .expensesWithoutCategory(let count):
            title = Text("Expenses without a category: \(SwissFormat.count(count))")
            detail = Text("Recorded before a category was required. They count as miscellaneous expenses; the records name the kind of each expense (ESTV Wegleitung 15b). Choose a category in Transactions.")
        case .assetsWithoutClass(let count):
            title = Text("Assets without a class: \(SwissFormat.count(count))")
            detail = Text("Recorded before version 2.0; the class was inferred from the rate. Check it in the asset editor.")
        case .ratesAboveNormal(let count):
            title = Text("Rates above the ESTV standard rate: \(SwissFormat.count(count))")
            detail = Text("Depreciation above the ESTV standard rates (Merkblatt A 1995) is deductible only if a higher loss in value is shown; otherwise the tax office may add the excess back (Art. 28 DBG).")
        case .unknownEntryTypes(let count):
            title = Text("Transactions of unknown type: \(SwissFormat.count(count))")
            detail = Text("They are left out of the report. Open them in Transactions and choose a type.")
        case .possibleDoubleBookings(let count):
            title = Text("Possible duplicate transactions: \(SwissFormat.count(count))")
            detail = Text("An expense matches the price of an asset bought within a month, or an income matches what an asset was sold for. Assets count through depreciation and sales through their gain or loss, so recording them as transactions as well counts the amount twice.")
        case .revenueThreshold(let threshold, let revenue, let converted):
            switch threshold {
            case .vatLiability:
                title = Text("Check VAT registration")
                var text = Text("VAT turnover \(yearText): \(SwissFormat.chf(revenue)); threshold \(SwissFormat.chf(threshold.amount)) (\(threshold.legalReference)).")
                if let converted {
                    text = text + Text(verbatim: " ")
                        + Text("Converted to a full year: \(SwissFormat.chf(converted)) (Art. 9 Abs. 3 MWSTV).")
                }
                detail = text + Text(verbatim: " ") + Self.vatTurnoverRule
            case .commercialRegister:
                title = Text("Check the commercial register entry")
                detail = Text("Revenue \(yearText): \(SwissFormat.chf(revenue)); threshold \(SwissFormat.chf(threshold.amount)) (\(threshold.legalReference)).")
            case .fullBookkeeping:
                title = Text("Full bookkeeping from next year")
                detail = Text("Revenue \(yearText): \(SwissFormat.chf(revenue)); threshold \(SwissFormat.chf(threshold.amount)) (\(threshold.legalReference)).")
            }
        case .vatLiableFromStartOfYear(let previousYear, let vatRevenue, let converted):
            title = Text("VAT liability from 1 January \(yearText)")
            var text = Text("VAT turnover \(FiscalCalendar.yearText(previousYear)): \(SwissFormat.chf(vatRevenue)).")
            if let converted {
                text = text + Text(verbatim: " ")
                    + Text("Converted to a full year: \(SwissFormat.chf(converted)) (Art. 9 Abs. 3 MWSTV).")
            }
            detail = text + Text(verbatim: " ")
                + Text("From CHF 100’000, the exemption ends with the fiscal year, so the business is liable for VAT from 1 January \(yearText) (Art. 14 Abs. 3 MWSTG). Register with the ESTV in writing within 30 days (Art. 66 Abs. 1 MWSTG), then set the registration in Settings.")
        case .yearInProgress:
            title = Text("Year in progress")
            detail = Text("Archive the report and close \(yearText) once the year has ended and its figures are final.")
        case .yearOpen:
            title = Text("Fiscal year not closed")
            detail = Text("Close the year once its statements are final. Transactions stay editable, but changes need a confirmation and are logged.")
        case .yearClosed(let date):
            title = date.map { Text("Fiscal year closed on \(SwissFormat.date($0))") }
                ?? Text("Fiscal year closed (closing date unreadable)")
            detail = Text("Changes to \(yearText) need a confirmation and are logged.")
        case .closedYearsUnreadable:
            title = Text("Closed years cannot be read")
            detail = Text("The stored list of closed fiscal years cannot be read by this version of the app. It is kept unchanged, and every year counts as open until you close it again.")
        case .notArchived:
            title = Text("Report not archived")
            detail = Text("Generate the PDF and save it to the archive. It must be kept until \(Retention.retainUntilText(fiscalYear: report.year)).")
        case .archived(let number, let archivedOn):
            title = Text("Archived as \(number) on \(SwissFormat.date(archivedOn))")
            detail = Text("Kept until \(Retention.retainUntilText(fiscalYear: report.year)) (Art. 958f OR).")
        }
    }
}

// MARK: - Equity reconciliation

struct ReportEquityCard: View {
    let report: AnnualReport
    /// The choice as it applies: off while a figure it depends on is missing.
    @Binding var treatsDifferenceAsPrivate: Bool
    /// A closed year's choice is shown but cannot change.
    var isLocked = false

    private var equity: EquityReconciliation { report.equity }
    private var yearText: String { FiscalCalendar.yearText(report.year) }
    private var canChooseTreatment: Bool { !isLocked && equity.privateBalancingBlocker == nil }

    var body: some View {
        SectionCard {
            HStack(alignment: .firstTextBaseline) {
                Label("Equity reconciliation", systemImage: "equal.circle")
                    .font(.headline)
                InfoHint(
                    title: "Equity reconciliation",
                    message: "Equity at the start of the year, plus the profit (or minus the loss), plus private contributions, minus private withdrawals, must equal the equity of the balance sheet. A difference means a private movement or a balance-sheet figure is missing."
                )
                Spacer()
                if equity.isUnknown {
                    StatusBadge("Unreadable", tone: .warning, systemImage: "exclamationmark.triangle")
                } else if equity.isReconciled {
                    StatusBadge("Reconciled", tone: .positive, systemImage: "checkmark")
                } else {
                    StatusBadge("Difference", tone: .warning, systemImage: "exclamationmark.triangle")
                }
            }

            ReportStatementTable(columns: [], rows: rows)

            if equity.isUnknown {
                Text("The stored year-end figures cannot be read, so the equity cannot be reconciled.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if equity.unexplainedDifference != 0 || treatsDifferenceAsPrivate {
                Divider()
                Toggle(isOn: $treatsDifferenceAsPrivate) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show the difference as private")
                        Text(caption)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(!canChooseTreatment)
                .accessibilityIdentifier("report-difference-as-private")
            }
        }
    }

    /// The reconciliation's rows. An equity whose figures cannot be read is
    /// shown as unreadable, and so is the closing equity calculated from it;
    /// without both ends there is no difference to show.
    private var rows: [ReportStatementRow] {
        func value(_ amount: Double, unreadable: Bool) -> [ReportStatementRow.Value] {
            [unreadable ? .unreadable : .amount(amount)]
        }
        var rows = [
            ReportStatementRow(id: "opening", label: Text("Equity on 1 January \(yearText)"),
                               values: value(equity.openingEquity, unreadable: equity.openingIsUnreadable)),
            ReportStatementRow(id: "result", label: equity.result >= 0 ? Text("Annual profit") : Text("Annual loss"),
                               values: [.amount(equity.result)]),
            ReportStatementRow(id: "contributions", label: Text("Private contributions"),
                               values: [.amount(equity.contributions)]),
            ReportStatementRow(id: "withdrawals", label: Text("Private withdrawals"),
                               values: [.amount(-equity.withdrawals)]),
            ReportStatementRow(id: "calculated", label: Text("Equity on 31 December, calculated"),
                               values: value(equity.closingCalculated, unreadable: equity.openingIsUnreadable),
                               style: .total),
            ReportStatementRow(id: "balance", label: Text("Equity per balance sheet"),
                               values: value(equity.closingPerBalanceSheet, unreadable: equity.closingIsUnreadable)),
        ]
        if !equity.isUnknown {
            rows.append(ReportStatementRow(id: "difference", label: Text("Difference"),
                                           values: [.amount(equity.difference)], style: .subtotal))
        }
        return rows
    }

    /// Why the choice is unavailable, or what it prints.
    private var caption: LocalizedStringKey {
        if isLocked { return "\(yearText) is closed. Reopen the year to change this." }
        switch equity.privateBalancingBlocker {
        case .balanceUnreadable:
            return "The stored year-end figures cannot be read, so the equity cannot be reconciled."
        case .liquidAssetsMissing:
            return "Enter the liquid assets on 31 December first: without them, the difference is the missing bank balance."
        case .debtsMissing:
            return "Enter the lists of unpaid supplier invoices and loans on 31 December first (an empty list if there are none)."
        case .openingBalanceMissing:
            return "Enter the opening values on 1 January first."
        case nil:
            return differenceExplanation
        }
    }

    private var differenceExplanation: LocalizedStringKey {
        let amount = SwissFormat.chf(abs(equity.unexplainedDifference))
        if equity.unexplainedDifference < 0 {
            return "Prints \(amount) as “Privatentnahmen (Saldo, rechnerisch ermittelt)”. Only if the difference really is private money taken out of the business."
        }
        if equity.unexplainedDifference > 0 {
            return "Prints \(amount) as “Privateinlagen (Saldo, rechnerisch ermittelt)”. Only if the difference really is private money put into the business."
        }
        return "The statements reconcile without it."
    }
}

// MARK: - Statements

/// The statements of the printed report, one collapsible card each.
struct ReportStatementSections: View {
    let report: AnnualReport
    @Binding var expanded: Set<ReportSectionID>

    private var yearText: String { FiscalCalendar.yearText(report.year) }
    private var previousYearText: String { FiscalCalendar.yearText(report.year - 1) }

    private func isExpanded(_ section: ReportSectionID) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(section) },
            set: { isOn in
                if isOn { expanded.insert(section) } else { expanded.remove(section) }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ReportDisclosureCard(
                title: "Income statement", systemImage: "chart.bar.doc.horizontal",
                summary: Text(verbatim: SwissFormat.chf(report.current.result)),
                isExpanded: isExpanded(.incomeStatement)
            ) { incomeStatement }

            ReportDisclosureCard(
                title: "Balance sheet", systemImage: "building.columns",
                summary: report.balance.isUnreadable
                    ? Text("Balance sheet unreadable")
                    : Text("Total assets \(SwissFormat.chf(report.balance.totalAssets))"),
                isExpanded: isExpanded(.balanceSheet)
            ) { balanceSheet }

            ReportDisclosureCard(
                title: "Private withdrawals and contributions", systemImage: "person.crop.circle",
                summary: Text("Withdrawals \(SwissFormat.chf(report.privateStatement.totalWithdrawals)) · Contributions \(SwissFormat.chf(report.privateStatement.totalContributions))"),
                isExpanded: isExpanded(.privateStatement)
            ) { privateStatement }

            ReportDisclosureCard(
                title: "Asset register and depreciation", systemImage: "shippingbox",
                summary: Text("Depreciation \(SwissFormat.chf(report.scheduleTotals.depreciation))"),
                isExpanded: isExpanded(.assetSchedule)
            ) { assetSchedule }

            ReportDisclosureCard(
                title: "Customer receivables", systemImage: "doc.text.magnifyingglass",
                summary: Text(verbatim: SwissFormat.chf(report.receivables.total)),
                isExpanded: isExpanded(.receivables)
            ) { receivables }

            if report.logbook.totalKilometres > 0 {
                ReportDisclosureCard(
                    title: "Logbook", systemImage: "car",
                    summary: logbookSummary,
                    isExpanded: isExpanded(.logbook)
                ) { logbook }
            }
        }
    }

    // MARK: Income statement

    private var incomeStatement: some View {
        let current = report.current
        let previous = report.previous
        let columns = [Text(verbatim: yearText)] + (previous == nil ? [] : [Text(verbatim: previousYearText)])

        func values(_ value: Double, _ previousValue: Double?) -> [ReportStatementRow.Value] {
            [.amount(value)] + (previous == nil ? [] : [.amount(previousValue ?? 0)])
        }
        func lineValues(_ line: ReportLine) -> [ReportStatementRow.Value] {
            [line.amount == 0 ? .empty : .amount(line.amount)]
                + (line.previousAmount.map { [$0 == 0 ? .empty : .amount($0)] } ?? [])
        }

        var rows = [ReportStatementRow(id: "revenue", label: Text("Revenue"), style: .group)]
        rows += report.revenueLines.map {
            ReportStatementRow(id: "r-\($0.id)", label: $0.uiLabel, values: lineValues($0), indent: 12)
        }
        rows.append(ReportStatementRow(id: "revenue-total", label: Text("Total revenue"),
                                       values: values(current.totalRevenue, previous?.totalRevenue), style: .total))
        rows.append(ReportStatementRow(id: "expenses", label: Text("Expenses"), style: .group))
        rows += report.expenseLines.map {
            ReportStatementRow(id: "e-\($0.id)", label: $0.uiLabel, values: lineValues($0), indent: 12)
        }
        rows.append(ReportStatementRow(id: "expenses-total", label: Text("Total operating expenses"),
                                       values: values(current.totalExpenses, previous?.totalExpenses), style: .total))
        rows.append(ReportStatementRow(id: "result", label: Self.resultLabel(current.result, previous?.result),
                                       values: values(current.result, previous?.result), style: .result))

        return VStack(alignment: .leading, spacing: 8) {
            ReportStatementTable(columns: columns, rows: rows)
            footnote("Payments received and made, plus the change in customer receivables, work in progress and unpaid supplier invoices. Private withdrawals and contributions are not part of the result.")
            if report.showsStock {
                footnote("The change in the stock of goods and materials, the stock at the start of the year minus that at its end, is part of the cost of goods.")
            }
            if report.hasOwnGoodsUse {
                footnote("Goods taken for private use count as revenue and as a private withdrawal, but not towards the revenue thresholds.")
            }
            if report.identity.isVATRegistered {
                footnote("The app does not split off VAT: transactions count with the amount entered, so payments with the VAT they contained, and open invoices from the app with their total including VAT. ESTV Form 15a and the VAT threshold count revenue without VAT.")
                if let vat = report.invoicedVAT, vat.hasInvoices {
                    if vat.invoiceCount > 0 {
                        footnote("VAT shown on the invoices from the app dated \(yearText), cancelled ones left out: \(SwissFormat.chf(vat.amount)).")
                        if vat.unknownCount > 0 {
                            footnote("Not included: invoices without stored invoice data or not in CHF, \(SwissFormat.count(vat.unknownCount)).")
                        }
                    } else {
                        footnote("VAT shown on the invoices from the app dated \(yearText), cancelled ones left out: not known. None of these invoices has stored invoice data in CHF (invoices: \(SwissFormat.count(vat.unknownCount))).")
                    }
                }
            }
            if report.showsCostOfGoods {
                ReportCostOfGoodsTable(report: report)
                    .padding(.top, 8)
            }
        }
    }

    // MARK: Balance sheet

    private var balanceSheet: some View {
        let showsPrevious = report.showsPreviousBalance
        let sheets = showsPrevious ? [report.balance, report.openingBalance] : [report.balance]
        let columns = [Text(verbatim: "31.12.\(yearText)")] + (showsPrevious ? [Text(verbatim: "31.12.\(previousYearText)")] : [])

        /// A sheet whose stored figures cannot be read shows every figure
        /// as unreadable, except the fixed assets from the asset register.
        func values(fromInputs: Bool = true, _ value: (BalanceSheet) -> Double?) -> [ReportStatementRow.Value] {
            sheets.map { sheet in
                if fromInputs, sheet.isUnreadable { return .unreadable }
                return value(sheet).map { .amount($0) } ?? .notEntered
            }
        }

        // Work in progress, other receivables and the stock only where there
        // are any, as in the PDF.
        let lists = report.yearEndLists
        let showsWorkInProgress = sheets.contains { $0.workInProgress != 0 } || !lists.workInProgress.lines.isEmpty
        let showsOtherReceivables = sheets.contains { $0.otherReceivables != 0 } || !lists.otherReceivables.lines.isEmpty

        var rows = [
            // Its own key: "Assets" names the Assets tab (de "Inventar").
            ReportStatementRow(id: "assets", label: Text("Assets (balance sheet)"), style: .group),
            ReportStatementRow(id: "liquid", label: Text("Liquid assets"), values: values { $0.liquidAssets }, indent: 12),
            ReportStatementRow(id: "receivables", label: Text("Customer receivables"), values: values { $0.receivables }, indent: 12),
        ]
        if showsWorkInProgress {
            rows.append(ReportStatementRow(id: "work", label: Text("Work in progress"), values: values { $0.workInProgress }, indent: 12))
        }
        if showsOtherReceivables {
            rows.append(ReportStatementRow(id: "other-receivables", label: Text("Other receivables"),
                                           values: values { $0.otherReceivables }, indent: 12))
        }
        if report.showsStock {
            rows.append(ReportStatementRow(id: "stock", label: Text("Stock of goods and materials"),
                                           values: values { $0.stock }, indent: 12))
        }
        rows += [
            ReportStatementRow(id: "fixed", label: Text("Assets (asset register)"),
                               values: values(fromInputs: false) { $0.fixedAssets }, indent: 12),
            ReportStatementRow(id: "assets-total", label: Text("Total assets"), values: values { $0.totalAssets }, style: .total),
            ReportStatementRow(id: "liabilities", label: Text("Liabilities and equity"), style: .group),
            ReportStatementRow(id: "payables", label: Text("Unpaid supplier invoices"), values: values { $0.payables }, indent: 12),
            ReportStatementRow(id: "loans", label: Text("Loans and other liabilities"), values: values { $0.liabilities }, indent: 12),
            ReportStatementRow(id: "debt", label: Text("Total liabilities"), values: values { $0.debt }, style: .subtotal),
            ReportStatementRow(id: "equity", label: Text("Equity"), values: values { $0.equity }, indent: 12),
            ReportStatementRow(id: "liabilities-total", label: Text("Total liabilities and equity"),
                               values: values { $0.totalLiabilitiesAndEquity }, style: .total),
        ]

        return VStack(alignment: .leading, spacing: 8) {
            ReportStatementTable(columns: columns, rows: rows)
            if showsPrevious, report.openingBalance.source == .openingInputs {
                footnote("The previous-year column shows the opening values entered for 1 January \(yearText).")
            }
            if showsPrevious, report.openingBalance.stockIsOpeningValue {
                footnote("The previous-year column shows the stock entered for 1 January \(yearText): the year-end figures of \(previousYearText) have no stock.")
            }
            if sheets.contains(where: \.isUnreadable) {
                footnote("“unreadable”: the stored figures cannot be read by this version of the app; they are kept unchanged.")
            }
        }
    }

    // MARK: Private movements

    private var privateStatement: some View {
        let statement = report.privateStatement

        func entryRows(_ entries: [PrivateEntry], prefix: String) -> [ReportStatementRow] {
            entries.map { entry in
                var details: [String] = []
                if let date = entry.date { details.append(SwissFormat.date(date)) }
                if let voucher = entry.voucherLabel { details.append(voucher) }
                return ReportStatementRow(
                    id: "\(prefix)-\(entry.id)",
                    label: entry.uiLabel,
                    detail: details.isEmpty ? nil : Text(verbatim: details.joined(separator: " · ")),
                    values: [.amount(entry.amount)],
                    indent: 12
                )
            }
        }

        var rows = [ReportStatementRow(id: "withdrawals", label: Text("Private withdrawals"), style: .group)]
        rows += entryRows(statement.withdrawals, prefix: "w")
        if statement.withdrawals.isEmpty {
            rows.append(ReportStatementRow(id: "w-none", label: Text("None"), values: [.empty], indent: 12))
        }
        rows.append(ReportStatementRow(id: "w-total", label: Text("Total private withdrawals"),
                                       values: [.amount(statement.totalWithdrawals)], style: .total))
        rows.append(ReportStatementRow(id: "contributions", label: Text("Private contributions"), style: .group))
        rows += entryRows(statement.contributions, prefix: "c")
        if statement.contributions.isEmpty {
            rows.append(ReportStatementRow(id: "c-none", label: Text("None"), values: [.empty], indent: 12))
        }
        rows.append(ReportStatementRow(id: "c-total", label: Text("Total private contributions"),
                                       values: [.amount(statement.totalContributions)], style: .total))

        return ReportStatementTable(columns: [Text(verbatim: yearText)], rows: rows)
    }

    // MARK: Asset register

    private var assetSchedule: some View {
        let totals = report.scheduleTotals
        let columns = [Text("Opening"), Text("Additions"), Text("Disposals"), Text("Depreciation"), Text("Closing")]

        func amounts(_ values: [Double]) -> [ReportStatementRow.Value] {
            values.map { $0 == 0 ? .empty : .amount($0) }
        }

        var rows = report.schedule.map { row -> ReportStatementRow in
            ReportStatementRow(
                id: row.id,
                label: Text(verbatim: row.name.isEmpty ? "–" : row.name),
                detail: Self.assetDetail(row),
                values: amounts([row.opening, row.addition, row.disposal, row.depreciation, row.closing])
            )
        }
        rows.append(ReportStatementRow(
            id: "total", label: Text("Total"),
            values: [totals.opening, totals.addition, totals.disposal, totals.depreciation, totals.closing].map { .amount($0) },
            style: .total
        ))

        return VStack(alignment: .leading, spacing: 8) {
            if report.schedule.isEmpty {
                footnote("No assets in this fiscal year.")
            } else {
                ReportStatementTable(columns: columns, rows: rows, amountWidth: 104)
                footnote("Book value on 1 January, additions, disposals, depreciation and book value on 31 December.")
            }
        }
    }

    /// "IT & Computer · Declining balance 40 % · 10.02.2025 · Sold 15.06.2026"
    private static func assetDetail(_ row: AssetScheduleRow) -> Text {
        let assetClass = AssetClass.allCases.first { $0.germanLabel == row.classLabelGerman }
        let rate = SwissFormat.percent(row.ratePercent)
        var detail = assetClass.map { Text($0.label) } ?? Text(verbatim: row.classLabelGerman)
        detail = detail + Text(verbatim: " · ")
            + (row.isLinear ? Text("Linear \(rate)") : Text("Declining balance \(rate)"))
            + Text(verbatim: " · \(SwissFormat.date(row.purchaseDate))")
        if let kind = row.disposalKind, let date = row.disposalDate {
            detail = detail + Text(verbatim: " · ") + Text(kind.label) + Text(verbatim: " \(SwissFormat.date(date))")
        }
        return detail
    }

    // MARK: Receivables

    private var receivables: some View {
        let list = report.receivables
        var rows = list.invoices.map { invoice in
            ReportStatementRow(
                id: invoice.id,
                label: Text(verbatim: invoice.client.isEmpty ? invoice.number : "\(invoice.number) · \(invoice.client)"),
                detail: invoice.dueDate.map {
                    Text("Invoice date \(SwissFormat.date(invoice.invoiceDate)), due \(SwissFormat.date($0))")
                } ?? Text("Invoice date \(SwissFormat.date(invoice.invoiceDate))"),
                values: [.amount(invoice.amount)]
            )
        }
        switch list.customerReceivables {
        case .notEntered:
            break
        case .notItemised(let total):
            rows.append(ReportStatementRow(
                id: "customers-total", label: Text("Customer receivables not invoiced in the app"),
                detail: Text("Not itemised"), values: [.amount(total)]
            ))
        case .itemised(let lines):
            rows += lines.map { line in
                ReportStatementRow(
                    id: "customer-\(line.id)", label: Text(verbatim: line.name.isEmpty ? "–" : line.name),
                    detail: line.note.isEmpty
                        ? Text("Not invoiced in the app")
                        : Text("Not invoiced in the app") + Text(verbatim: " · \(line.note)"),
                    values: [.amount(line.amount)]
                )
            }
        }
        rows.append(ReportStatementRow(id: "total", label: Text("Total"), values: [.amount(list.total)], style: .total))

        return VStack(alignment: .leading, spacing: 8) {
            if list.invoices.isEmpty, list.customerReceivables.lines.isEmpty, !list.customerReceivables.isNotItemised {
                footnote("No customer receivables on 31 December \(yearText).")
            } else {
                ReportStatementTable(columns: [Text(verbatim: "31.12.\(yearText)")], rows: rows)
            }
            if list.untrackedInvoiceCount > 0 {
                FieldMessage(
                    Text("Not included: invoices without a payment status: \(SwissFormat.count(list.untrackedInvoiceCount))"),
                    kind: .warning
                )
            }
        }
    }

    // MARK: Logbook

    private var logbook: some View {
        let logbook = report.logbook
        var rows = logbook.trips.map { trip in
            ReportStatementRow(
                id: trip.id,
                label: Text(verbatim: trip.tripDetails.isEmpty ? (trip.text.isEmpty ? "–" : trip.text) : trip.tripDetails),
                detail: Text(verbatim: [SwissFormat.date(trip.date), trip.voucherLabel].compactMap { $0 }.joined(separator: " · ")),
                values: [.text(SwissFormat.decimal(trip.kilometres, maxFractionDigits: 1)), .amount(trip.amount)]
            )
        }
        rows.append(ReportStatementRow(
            id: "total", label: Text("Total"),
            values: [.text(SwissFormat.decimal(logbook.totalKilometres, maxFractionDigits: 1)), .amount(logbook.totalAmount)],
            style: .total
        ))
        return ReportStatementTable(columns: [Text(verbatim: "km"), Text(verbatim: "CHF")], rows: rows)
    }

    /// "Annual profit" or "Annual loss"; "Annual result" when the two years differ.
    static func resultLabel(_ result: Double, _ previous: Double?) -> Text {
        if let previous, (previous >= 0) != (result >= 0) { return Text("Annual result") }
        return result >= 0 ? Text("Annual profit") : Text("Annual loss")
    }

    private var logbookSummary: Text {
        let kilometres = SwissFormat.decimal(report.logbook.totalKilometres, maxFractionDigits: 1)
        return report.logbook.tripCount == 1
            ? Text("\(kilometres) km in 1 trip")
            : Text("\(kilometres) km in \(SwissFormat.count(report.logbook.tripCount)) trips")
    }

    private func footnote(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(AppTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Labels in the app's language

extension ReportLine {
    /// The line's label in the app's language; categories as entered.
    var uiLabel: Text {
        switch kind {
        // The line of the entries without a category, named as in the PDF
        // (`CategoryDisplay.germanName`), with "(no category)" next to a
        // category of the user with the same name.
        case .income(let category) where category.isEmpty:
            return Text(qualifiesUncategorized
                ? CategoryDisplay.qualifiedUncategorizedIncomeLineKey : CategoryDisplay.uncategorizedIncomeLineKey)
        case .expense(let category) where category.isEmpty:
            return Text(qualifiesUncategorized
                ? CategoryDisplay.qualifiedUncategorizedExpenseLineKey : CategoryDisplay.uncategorizedExpenseLineKey)
        case .income(let category), .expense(let category):
            return CategoryDisplay.text(category)
        case .ownGoodsUse: return Text("Private use of own goods")
        case .receivablesChange: return Text("Change in customer receivables")
        case .workInProgressChange: return Text("Change in work in progress")
        case .stockChange: return Text("Change in stock of goods and materials (start minus end)")
        case .payablesChange: return Text("Change in unpaid supplier invoices")
        case .depreciation: return Text("Depreciation (asset register)")
        case .disposalGain: return Text("Gain on disposal of assets")
        case .disposalLoss: return Text("Loss on disposal of assets")
        case .vehiclePrivateShare: return Text("Less private share of vehicle costs")
        }
    }
}

extension PrivateEntry {
    /// The entry's label in the app's language; booking texts as entered.
    var uiLabel: Text {
        switch source {
        case .booking:
            return Text(verbatim: text)
        case .vehiclePrivateShare(let name):
            return Text("Private share of vehicle \(name) (flat rate)")
        case .assetWithdrawal(let name):
            return Text("Asset taken into private use: \(name) (market value)")
        case .ownGoodsUse(let name, let note):
            // A total entered without lines has no name.
            if name.isEmpty { return Text("Private use of own goods") }
            return note.isEmpty
                ? Text("Own goods for private use: \(name)")
                : Text("Own goods for private use: \(name) (\(note))")
        case .balancingDifference(let isWithdrawal):
            return isWithdrawal
                ? Text("Private withdrawals (balance, calculated)")
                : Text("Private contributions (balance, calculated)")
        }
    }
}
