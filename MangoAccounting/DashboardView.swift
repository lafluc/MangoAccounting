// DashboardView.swift

import SwiftUI
import CoreData
import Charts

struct DashboardView: View {
    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \TransactionItem.date, ascending: true)],
        animation: .default)
    private var transactions: FetchedResults<TransactionItem>

    @AppStorage(AppLanguage.storageKey) private var language = "en"
    @State private var selectedTimeframe: DashboardTimeframe = .allTime
    @State private var receivables = ReceivableFigures()

    private let store: DocumentStore

    init(store: DocumentStore = .shared) {
        self.store = store
    }

    private var currentYear: Int { FiscalCalendar.year(of: .now) }

    private var allEntries: [DashboardEntry] { transactions.map(DashboardEntry.init) }

    private var periodEntries: [DashboardEntry] {
        DashboardMetrics.entries(allEntries, in: selectedTimeframe)
    }

    private var recentTransactions: [TransactionItem] {
        let start = selectedTimeframe.start(now: .now)
        return transactions
            .filter { ($0.kind?.isOperating ?? false) && ($0.date ?? .distantPast) >= (start ?? .distantPast) }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            .prefix(5).map { $0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppTheme.sectionSpacing) {
                CustomTimeframePicker(selection: $selectedTimeframe)

                SummaryView(totals: DashboardMetrics.totals(periodEntries))

                twoColumns {
                    ReceivablesCard(figures: receivables)
                } second: {
                    ThresholdsCard(standings: standings, year: currentYear, untrackedInvoices: receivables.untrackedCount)
                }

                twoColumns {
                    MonthlyChartCard(
                        buckets: DashboardMetrics.monthly(allEntries, year: currentYear),
                        year: currentYear, language: language
                    )
                } second: {
                    ExpenseCategoriesCard(
                        slices: DashboardMetrics.expenseCategories(periodEntries), language: language
                    )
                }

                RecentTransactionsSection(transactions: recentTransactions)
            }
            .padding(AppTheme.sectionSpacing)
            .frame(maxWidth: 1_400)
            .frame(maxWidth: .infinity)
        }
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("Dashboard")
        .onAppear { receivables = ReceivableFigures(store: store, year: currentYear) }
    }

    /// Revenue of this year and last year against the three thresholds.
    private var standings: [ThresholdYearStanding] {
        ThresholdYearStanding.make(
            years: [currentYear, currentYear - 1],
            transactions: Array(transactions),
            receivablesAtYearEnd: receivables.atYearEnd
        )
    }

    /// Two cards side by side in a wide window, stacked in a narrow one.
    private func twoColumns<First: View, Second: View>(
        @ViewBuilder _ first: () -> First, @ViewBuilder second: () -> Second
    ) -> some View {
        let first = first(), second = second()
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                first.frame(maxWidth: .infinity)
                second.frame(maxWidth: .infinity)
            }
            .frame(minWidth: 760)
            VStack(spacing: 16) { first; second }
        }
    }
}

// MARK: - Receivables and thresholds data

/// The open customer invoices and the receivables at each year end, read from
/// the archive when the dashboard appears.
struct ReceivableFigures: Equatable {
    var open = DashboardMetrics.Receivables(count: 0, total: 0, overdueCount: 0)
    /// Open receivables (Debitoren) at 31.12. of the current and the two
    /// previous years, by year.
    var atYearEnd: [Int: Double] = [:]
    /// Invoices archived before 2.0 that have no payment status yet; they are
    /// in none of the figures above.
    var untrackedCount = 0

    init() {}

    init(store: DocumentStore, year: Int, now: Date = .now) {
        open = DashboardMetrics.receivables(store.openReceivables(asOf: now), asOf: now)
        for yearEnd in (year - 2)...year {
            atYearEnd[yearEnd] = Money.sumOfRounded(store.openReceivables(atEndOfYear: yearEnd).map { $0.total ?? 0 })
        }
        untrackedCount = store.untrackedInvoiceCount
    }
}

/// A year's revenue as the legal thresholds define it.
struct ThresholdYearStanding: Identifiable, Equatable {
    var year: Int
    var revenue: Double
    var id: Int { year }

    /// Payments received in the year plus receivables at its end minus those
    /// at its start (ESTV Form 15a), per year.
    static func make(years: [Int], transactions: [TransactionItem], receivablesAtYearEnd: [Int: Double]) -> [ThresholdYearStanding] {
        years.map { year in
            ThresholdYearStanding(
                year: year,
                revenue: ThresholdRevenue.revenue(
                    incomeBookings: ThresholdRevenue.incomeBookings(in: year, transactions: transactions),
                    receivablesAtEnd: receivablesAtYearEnd[year] ?? 0,
                    receivablesAtStart: receivablesAtYearEnd[year - 1] ?? 0
                )
            )
        }
    }
}

// MARK: - Controls

struct CustomTimeframePicker: View {
    @Binding var selection: DashboardTimeframe

    var body: some View {
        HStack(spacing: 4) {
            ForEach(DashboardTimeframe.allCases) { timeframe in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { selection = timeframe }
                } label: {
                    Text(LocalizedStringKey(timeframe.rawValue))
                        .font(.callout)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 12)
                        // The selected chip uses the primary button's fill and
                        // label pair, which is legible in light and dark.
                        .background(selection == timeframe ? AppTheme.accentFill : Color.clear)
                        .foregroundColor(selection == timeframe ? AppTheme.accentOnFill : AppTheme.textSecondary)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                }
                // Without this macOS draws its own bordered button underneath.
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == timeframe ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(4)
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Summary

struct SummaryView: View {
    let totals: DashboardMetrics.Totals

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { cards }
                    .frame(minWidth: 600)
                VStack(spacing: 12) { cards }
            }
            Text("The result is income minus expenses before depreciation. The official figure is in the Annual Report.")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var cards: some View {
        SummaryCard(title: "Total Income", value: totals.income, color: AppTheme.positive, style: .plain)
        SummaryCard(title: "Total Expense", value: totals.expense, color: AppTheme.negative, style: .plain)
        SummaryCard(title: "Result before depreciation", value: totals.result, color: AppTheme.accentSecondary, style: .signed)
    }
}

struct SummaryCard: View {
    let title: LocalizedStringKey
    let value: Double
    let color: Color
    let style: AmountText.Style

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.callout)
                .foregroundStyle(AppTheme.textSecondary)
            AmountText(value, style: style)
                .font(.title2.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .modifier(AccentBarCardStyle(accentColor: color))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Receivables and thresholds cards

struct ReceivablesCard: View {
    let figures: ReceivableFigures

    var body: some View {
        SectionCard("Open invoices", systemImage: "tray.full") {
            if figures.open.count == 0 {
                Text("No open invoices.")
                    .foregroundStyle(AppTheme.textSecondary)
            } else {
                AmountText(figures.open.total)
                    .font(.title2.weight(.semibold))
                KeyValueRow("Open invoices") { Text(verbatim: "\(figures.open.count)").monospacedDigit() }
                KeyValueRow("Overdue") {
                    if figures.open.overdueCount > 0 {
                        StatusBadge(verbatim: "\(figures.open.overdueCount)", tone: .negative, systemImage: "exclamationmark.circle")
                    } else {
                        Text(verbatim: "0").monospacedDigit()
                    }
                }
            }
            if figures.untrackedCount > 0 {
                FieldMessage(
                    Text("Invoices without a payment status are not counted:") + Text(verbatim: " \(figures.untrackedCount)"),
                    kind: .info
                )
            }
        }
    }
}

struct ThresholdsCard: View {
    let standings: [ThresholdYearStanding]
    let year: Int
    let untrackedInvoices: Int

    var body: some View {
        SectionCard("Revenue thresholds", systemImage: "gauge.with.dots.needle.33percent") {
            HStack(alignment: .firstTextBaseline) {
                ForEach(standings) { standing in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Revenue \(FiscalCalendar.yearText(standing.year))")
                            .font(.callout)
                            .foregroundStyle(AppTheme.textSecondary)
                        AmountText(standing.revenue).font(.headline)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                InfoHint(
                    title: "Revenue thresholds",
                    message: "Revenue is the payments received in the year plus open invoices at its end minus those at its start. From CHF 100’000 check VAT liability and the commercial register; from CHF 500’000 full bookkeeping is required. The app only points these out; your tax adviser decides."
                )
            }
            ForEach(RevenueThreshold.allCases) { threshold in
                thresholdRow(threshold)
            }
        }
    }

    private func thresholdRow(_ threshold: RevenueThreshold) -> some View {
        let current = ThresholdStanding(threshold: threshold, revenue: standings.first { $0.year == year }?.revenue ?? 0)
        let reachedYears = standings.filter { threshold.isReached(by: $0.revenue) }.map(\.year)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(threshold.label).font(.callout)
                Spacer(minLength: 8)
                if !reachedYears.isEmpty {
                    StatusBadge(
                        verbatim: reachedYears.sorted().map(FiscalCalendar.yearText).joined(separator: ", "),
                        tone: .warning, systemImage: "exclamationmark.triangle"
                    )
                }
                Text(verbatim: SwissFormat.chf(threshold.amount))
                    .font(.callout).monospacedDigit()
                    .foregroundStyle(AppTheme.textSecondary)
            }
            ProgressView(value: current.fraction)
                .tint(current.isReached ? .orange : AppTheme.accent)
            Text(verbatim: threshold.legalReference)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Charts

struct MonthlyChartCard: View {
    let buckets: [DashboardMetrics.MonthBucket]
    let year: Int
    let language: String

    private var incomeName: String { AppLanguage.localized("Income", language: language) }
    private var expenseName: String { AppLanguage.localized("Expense", language: language) }

    private func monthStart(_ month: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = 1
        return FiscalCalendar.calendar.date(from: components) ?? .now
    }

    private func monthName(_ month: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = SwissFormat.uiLocale(for: language)
        formatter.timeZone = FiscalCalendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMMM")
        return formatter.string(from: monthStart(month))
    }

    private var hasData: Bool { buckets.contains { $0.income != 0 || $0.expense != 0 } }

    var body: some View {
        SectionCard("Income and expenses by month", systemImage: "chart.bar") {
            Text(verbatim: FiscalCalendar.yearText(year))
                .font(.callout)
                .foregroundStyle(AppTheme.textSecondary)
            if hasData {
                chart.frame(height: 240)
            } else {
                Text("No income or expenses booked this year.")
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 240, alignment: .center)
            }
        }
    }

    private var chart: some View {
        Chart {
            ForEach(buckets) { bucket in
                BarMark(x: .value("Month", monthStart(bucket.month), unit: .month), y: .value("Amount", bucket.income))
                    .foregroundStyle(by: .value("Type", incomeName))
                    .position(by: .value("Type", incomeName))
                    .accessibilityLabel(monthName(bucket.month))
                    .accessibilityValue("\(incomeName) \(SwissFormat.chf(bucket.income))")
                BarMark(x: .value("Month", monthStart(bucket.month), unit: .month), y: .value("Amount", bucket.expense))
                    .foregroundStyle(by: .value("Type", expenseName))
                    .position(by: .value("Type", expenseName))
                    .accessibilityLabel(monthName(bucket.month))
                    .accessibilityValue("\(expenseName) \(SwissFormat.chf(bucket.expense))")
            }
        }
        .chartForegroundStyleScale([incomeName: AppTheme.positive, expenseName: AppTheme.negative])
        .chartXAxis {
            AxisMarks(values: .stride(by: .month)) { value in
                AxisValueLabel(format: .dateTime.month(.narrow).locale(SwissFormat.uiLocale(for: language)))
            }
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let amount = value.as(Double.self) { Text(verbatim: SwissFormat.decimal(amount, maxFractionDigits: 0)) }
                }
            }
        }
        .chartLegend(position: .bottom, alignment: .leading)
        .accessibilityLabel(Text("Income and expenses by month"))
    }
}

struct ExpenseCategoriesCard: View {
    let slices: [DashboardMetrics.CategorySlice]
    let language: String

    private var total: Double { Money.sumOfRounded(slices.map(\.total)) }

    private func name(_ slice: DashboardMetrics.CategorySlice) -> String {
        slice.isOther ? AppLanguage.localized("Other categories", language: language)
            : CategoryDisplay.uiName(slice.category, language: language)
    }

    private func color(at index: Int) -> Color {
        AppTheme.chartSeries[index % AppTheme.chartSeries.count]
    }

    var body: some View {
        let shown = DashboardMetrics.topSlices(slices, max: AppTheme.chartSeries.count)
        SectionCard("Expense categories", systemImage: "chart.pie") {
            if shown.isEmpty {
                Text("No expenses in this period.")
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 240, alignment: .center)
            } else {
                HStack(alignment: .center, spacing: 20) {
                    Chart(Array(shown.enumerated()), id: \.element.id) { index, slice in
                        SectorMark(angle: .value("Amount", slice.total), innerRadius: .ratio(0.62), angularInset: 1.5)
                            .foregroundStyle(color(at: index))
                            .cornerRadius(4)
                            .accessibilityLabel(name(slice))
                            .accessibilityValue(SwissFormat.chf(slice.total))
                    }
                    .frame(width: 200, height: 200)
                    .overlay {
                        VStack(spacing: 0) {
                            Text("Total").font(.caption).foregroundStyle(AppTheme.textSecondary)
                            AmountText(total, showsCurrency: false).font(.headline)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(Text("Expense categories"))

                    VStack(spacing: 8) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, slice in
                            HStack(spacing: 8) {
                                Circle().fill(color(at: index)).frame(width: 10, height: 10)
                                Text(verbatim: name(slice)).lineLimit(1)
                                Spacer(minLength: 8)
                                AmountText(slice.total, showsCurrency: false).foregroundStyle(AppTheme.textSecondary)
                            }
                            .font(.callout)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .frame(minHeight: 240)
            }
        }
    }
}

// MARK: - Recent entries

struct RecentTransactionsSection: View {
    let transactions: [TransactionItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recent Transactions")
                .font(.headline)
                .foregroundColor(AppTheme.textPrimary)

            if transactions.isEmpty {
                CardView {
                    Text("No transactions in this period.")
                        .font(.headline)
                        .foregroundColor(AppTheme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 100, alignment: .center)
                }
            } else {
                CardView {
                    VStack(spacing: 0) {
                        ForEach(transactions, id: \.objectID) { t in
                            NavigationLink(destination: TransactionDetailView(transaction: t)) {
                                TransactionRowView(transaction: t)
                                    .padding(.vertical, 8)
                                    // The row is mostly Spacer, and a Spacer is
                                    // not hit-testable: without this, clicking
                                    // anywhere but the text did nothing.
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if t.objectID != transactions.last?.objectID {
                                Divider().background(AppTheme.background)
                            }
                        }
                    }
                }
            }
        }
    }
}
