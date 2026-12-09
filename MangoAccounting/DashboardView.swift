// DashboardView.swift

import SwiftUI
import CoreData
import Charts
#if os(macOS)
import AppKit
#endif

struct DashboardView: View {
    /// Every entry, oldest first, without its receipt data: the start screen
    /// does not read the receipts (`LedgerQuery.everyEntryRequest`).
    @FetchRequest private var transactions: FetchedResults<TransactionItem>

    // The tab stack keeps this view alive while another tab is shown. A
    // change that arrives meanwhile marks the figures stale; they are read
    // again once, when the tab is selected again.
    /// False while the Dashboard is kept alive behind another tab.
    @Environment(\.isActiveTab) private var isActiveTab
    @AppStorage(AppLanguage.storageKey) private var language = "en"
    @State private var selectedTimeframe: DashboardTimeframe = .allTime
    @State private var receivables = ReceivableFigures()
    @State private var refresh = TabRefresh()
    /// The stored balance-sheet figures, observed because the customer
    /// receivables and work in progress of the year-end lists count towards
    /// the revenue thresholds.
    @AppStorage private var balanceSheetData: Data
    /// The hidden panels (`DashboardPanelVisibility`).
    @AppStorage private var hiddenPanels: String
    /// A registered business has no VAT threshold to watch
    /// (`RevenueThreshold.applicable`).
    @AppStorage("vatRegistered") private var vatRegistered = false
    /// The first year's VAT turnover is converted to a full year
    /// (`BusinessStart`).
    @AppStorage(BusinessStart.storageKey) private var businessStartText = ""
    /// The marks leave the "Not VAT turnover" income out of the VAT turnover.
    @ObservedObject private var categories: CategoryManager

    private let store: DocumentStore
    private let balanceStore: BalanceSheetStore
    private let panelDefaults: UserDefaults

    /// The defaults are the app's stores; tests and snapshots pass their own.
    init(
        store: DocumentStore = .shared, balanceStore: BalanceSheetStore = BalanceSheetStore(),
        panelDefaults: UserDefaults = .standard, categories: CategoryManager = .shared
    ) {
        self.store = store
        self.balanceStore = balanceStore
        self.panelDefaults = panelDefaults
        _categories = ObservedObject(wrappedValue: categories)
        _balanceSheetData = AppStorage(wrappedValue: Data(), BalanceSheetStore.storageKey, store: balanceStore.defaults)
        _hiddenPanels = AppStorage(wrappedValue: "", DashboardPanelVisibility.storageKey, store: panelDefaults)
        _transactions = FetchRequest(fetchRequest: LedgerQuery.everyEntryRequest(), animation: .default)
    }

    private var visibility: DashboardPanelVisibility { DashboardPanelVisibility(storedValue: hiddenPanels) }

    private func setVisible(_ visible: Bool, _ panel: DashboardPanel) {
        var updated = visibility
        updated.setVisible(visible, panel)
        hiddenPanels = updated.storedValue
    }

    private var currentYear: Int { FiscalCalendar.year(of: .now) }

    private var allEntries: [DashboardEntry] { transactions.map(DashboardEntry.init) }

    private var periodEntries: [DashboardEntry] {
        DashboardMetrics.entries(allEntries, in: selectedTimeframe)
    }

    /// The latest five bookings of the window, by the same rule as the figures.
    private var recentTransactions: [TransactionItem] {
        selectedTimeframe.filter(transactions, now: .now, date: \.date)
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            .prefix(5).map { $0 }
    }

    var body: some View {
        let visibility = self.visibility
        ScrollView {
            VStack(alignment: .leading, spacing: AppTheme.sectionSpacing) {
                // Only while the Revenue thresholds panel is hidden.
                let warnings = ThresholdSafetyNet.warnings(
                    for: hiddenPanelStandings(visibility), visibility: visibility, isVATRegistered: vatRegistered
                )
                if !warnings.isEmpty {
                    ThresholdSafetyNetRow(warnings: warnings) { setVisible(true, .revenueThresholds) }
                }

                if visibility.isEverythingHidden {
                    DashboardAllHiddenNote { hiddenPanels = "" }
                } else {
                    CustomTimeframePicker(selection: $selectedTimeframe)
                    // The figures of a panel are computed only when its row is built.
                    ForEach(DashboardLayout.rows(for: visibility), id: \.first) { row in
                        rowView(row)
                    }
                }
            }
            .padding(AppTheme.sectionSpacing)
            .frame(maxWidth: 1_400)
            .frame(maxWidth: .infinity)
        }
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("Dashboard")
        .toolbar {
            // Nothing while the Dashboard is kept alive behind another tab.
            if isActiveTab {
                ToolbarItem(placement: .primaryAction) { DashboardCustomizeButton(defaults: panelDefaults) }
            }
        }
        .onAppear(perform: reloadReceivables)
        .onChange(of: isActiveTab) { _, active in
            if refresh.activeChanged(to: active) { reloadReceivables() }
        }
        .onChange(of: transactions.count) { figuresMayHaveChanged() }
        .onChange(of: balanceSheetData) { figuresMayHaveChanged() }
        // Open invoices, payments and the receivables at each year end.
        .onReceive(NotificationCenter.default.publisher(for: .archiveDidChange)) { _ in figuresMayHaveChanged() }
        // Overdue status and the current year follow the date.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            figuresMayHaveChanged()
        }
        #if os(macOS)
        // A Mac left running overnight shows today's figures when the app is
        // brought back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            figuresMayHaveChanged()
        }
        #endif
    }

    private func reloadReceivables() {
        receivables = ReceivableFigures(store: store, year: currentYear, balanceStore: balanceStore)
    }

    /// Reads the figures again now if the Dashboard is shown; a hidden
    /// Dashboard reads them once, when it is shown again.
    private func figuresMayHaveChanged() {
        if refresh.changed(isActive: isActiveTab) { reloadReceivables() }
    }

    /// Revenue of this year and last year against the three thresholds, as
    /// the annual report computes it.
    private var standings: [ThresholdYearStanding] {
        ThresholdYearStanding.make(
            years: [currentYear, currentYear - 1],
            transactions: Array(transactions),
            yearEnds: receivables.yearEnds,
            unreadableYearEnds: receivables.unreadableYearEnds,
            marks: categories.marks,
            businessStart: BusinessStart.date(from: businessStartText)
        )
    }

    /// The standings for the safety net: computed only while the Revenue
    /// thresholds panel is hidden, because only then the net needs them.
    private func hiddenPanelStandings(_ visibility: DashboardPanelVisibility) -> [ThresholdYearStanding] {
        visibility.isVisible(.revenueThresholds) ? [] : standings
    }

    // MARK: Rows

    @ViewBuilder
    private func rowView(_ row: [DashboardPanel]) -> some View {
        if row.first?.group == .summaryCards {
            SummaryView(panels: row, totals: DashboardMetrics.totals(periodEntries)) { setVisible(false, $0) }
        } else if row.count == 2 {
            twoColumns {
                panelView(row[0])
            } second: {
                panelView(row[1])
            }
        } else if let panel = row.first {
            panelView(panel)
        }
    }

    @ViewBuilder
    private func panelView(_ panel: DashboardPanel) -> some View {
        Group {
            switch panel {
            case .openInvoices:
                ReceivablesCard(figures: receivables)
            case .revenueThresholds:
                ThresholdsCard(standings: standings, year: currentYear, figures: receivables,
                               isVATRegistered: vatRegistered)
            case .resultTrend:
                ResultTrendCard(points: DashboardMetrics.cumulativeResult(periodEntries))
            case .monthlyChart:
                MonthlyChartCard(
                    buckets: DashboardMetrics.monthly(allEntries, year: currentYear),
                    year: currentYear, language: language
                )
            case .expenseCategories:
                ExpenseCategoriesCard(
                    slices: DashboardMetrics.expenseCategories(periodEntries), language: language
                )
            case .recentTransactions:
                RecentTransactionsSection(transactions: recentTransactions)
            case .totalIncome, .totalExpense, .result:
                EmptyView()  // built by SummaryView
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(panel.accessibilityIdentifier)
        .dashboardPanelMenu { setVisible(false, panel) }
    }

    /// Two cards side by side in a wide window, stacked in a narrow one.
    private func twoColumns<First: View, Second: View>(
        @ViewBuilder _ first: () -> First, @ViewBuilder second: () -> Second
    ) -> some View {
        let first = first(), second = second()
        return ViewThatFits(in: .horizontal) {
            // The fixed vertical size makes both cards as tall as the taller one.
            HStack(alignment: .top, spacing: 16) {
                first.frame(maxWidth: .infinity)
                second.frame(maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 760)
            VStack(spacing: 16) { first; second }
        }
    }
}

// MARK: - Receivables and thresholds data

/// The open customer invoices and the receivables at each year end, read from
/// the archive. All figures come from one reading of the archive and one
/// instant, so they cannot disagree with each other.
struct ReceivableFigures: Equatable {
    var open = DashboardMetrics.Receivables(count: 0, total: 0, overdueCount: 0)
    /// The receivables that count towards the revenue at 31.12. of the
    /// current and the two previous years, by year: open invoices plus the
    /// customer receivables and work in progress on the year-end lists
    /// (`ThresholdRevenue.receivablesAtEnd`, as in the annual report).
    var atYearEnd: [Int: Double] = [:]
    /// The same receivables with the open invoices by number and the part of
    /// the lists marked "Not VAT turnover", for the VAT turnover.
    var yearEnds: [Int: YearEndReceivables] = [:]
    /// The year ends among `atYearEnd` whose year-end lists cannot be read:
    /// their receivables count as zero, so the revenue next to them is
    /// incomplete.
    var unreadableYearEnds: Set<Int> = []
    /// Invoices archived before 2.0 that have no payment status yet; they are
    /// in none of the figures above.
    var untrackedCount = 0
    /// Invoices set to open that have no amount in the archive (archived
    /// before 2.0 without a source file); they cannot be counted either.
    var withoutAmountCount = 0

    init() {}

    init(store: DocumentStore, year: Int, balanceStore: BalanceSheetStore, now: Date = .now) {
        self.init(documents: store.listDocuments(), year: year, balanceStore: balanceStore, now: now)
    }

    init(documents: [SavedDocument], year: Int, balanceStore: BalanceSheetStore, now: Date = .now) {
        open = DashboardMetrics.receivables(documents.filter { $0.isOpenReceivable(asOf: now) }, asOf: now)
        for yearEnd in (year - 2)...year {
            let receivables = ThresholdRevenue.yearEndReceivables(
                of: yearEnd, documents: documents, balanceStore: balanceStore
            )
            yearEnds[yearEnd] = receivables
            atYearEnd[yearEnd] = receivables.total
            if balanceStore.isDecember31Unreadable(of: yearEnd) { unreadableYearEnds.insert(yearEnd) }
        }
        untrackedCount = documents.filter { $0.type == .invoice && !$0.isTracked && $0.cancelledDate == nil }.count
        withoutAmountCount = documents.filter {
            $0.type == .invoice && $0.isTracked && $0.cancelledDate == nil && $0.paidDate == nil && ($0.total ?? 0) <= 0
        }.count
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

/// The summary cards that are shown, in one row that they share equally.
struct SummaryView: View {
    let panels: [DashboardPanel]
    let totals: DashboardMetrics.Totals
    /// Hides a card (its context menu).
    let hide: (DashboardPanel) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { cards }
                    .frame(minWidth: 200 * CGFloat(panels.count))
                VStack(spacing: 12) { cards }
            }
            if panels.contains(.result) {
                Text("The result is income minus expenses before depreciation. The official figure is in the Annual Report.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var cards: some View {
        ForEach(panels) { panel in
            card(panel)
                .frame(maxWidth: .infinity)
                .dashboardPanelMenu { hide(panel) }
        }
    }

    @ViewBuilder
    private func card(_ panel: DashboardPanel) -> some View {
        switch panel {
        case .totalIncome:
            SummaryCard(title: panel.title, value: totals.income, color: AppTheme.positive, style: .plain, identifier: panel.accessibilityIdentifier)
        case .totalExpense:
            SummaryCard(title: panel.title, value: totals.expense, color: AppTheme.negative, style: .plain, identifier: panel.accessibilityIdentifier)
        case .result:
            SummaryCard(title: panel.title, value: totals.result, color: AppTheme.accentSecondary, style: .signed, identifier: panel.accessibilityIdentifier)
        default:
            EmptyView()
        }
    }
}

struct SummaryCard: View {
    let title: LocalizedStringKey
    let value: Double
    let color: Color
    let style: AmountText.Style
    let identifier: String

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
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - Receivables and thresholds cards

struct ReceivablesCard: View {
    let figures: ReceivableFigures

    var body: some View {
        DashboardCard("Open invoices", systemImage: "tray.full") {
            if figures.open.count == 0 {
                EmptyNote("No open invoices.", systemImage: "checkmark.circle")
            } else {
                AmountText(figures.open.total)
                    .font(.title2.weight(.semibold))
                KeyValueRow("Number of invoices") { Text(verbatim: SwissFormat.count(figures.open.count)).monospacedDigit() }
                KeyValueRow("Overdue") {
                    if figures.open.overdueCount > 0 {
                        StatusBadge(verbatim: "\(figures.open.overdueCount)", tone: .negative, systemImage: "exclamationmark.circle")
                    } else {
                        Text(verbatim: "0").monospacedDigit()
                    }
                }
            }
            ReceivableNotes(figures: figures)
        }
    }
}

/// What the receivables figures leave out, shown wherever they are used.
struct ReceivableNotes: View {
    let figures: ReceivableFigures

    var body: some View {
        if !figures.unreadableYearEnds.isEmpty {
            let dates = figures.unreadableYearEnds.sorted().map { "31.12.\(FiscalCalendar.yearText($0))" }
            FieldMessage(
                Text("The year-end figures on \(dates.joined(separator: ", ")) cannot be read by this version of the app, so their receivables count as zero and the revenue is incomplete. They are kept unchanged."),
                kind: .warning
            )
        }
        if figures.untrackedCount > 0 {
            FieldMessage(
                Text("Invoices without a payment status are not counted:") + Text(verbatim: " \(figures.untrackedCount)"),
                kind: .info
            )
        }
        if figures.withoutAmountCount > 0 {
            FieldMessage(
                Text("Open invoices without an amount in the archive are not counted:") + Text(verbatim: " \(figures.withoutAmountCount)"),
                kind: .info
            )
        }
    }
}

struct ThresholdsCard: View {
    let standings: [ThresholdYearStanding]
    let year: Int
    let figures: ReceivableFigures
    var isVATRegistered = false

    var body: some View {
        DashboardCard("Revenue thresholds", systemImage: "gauge.with.dots.needle.33percent") {
            HStack(alignment: .firstTextBaseline) {
                ForEach(standings) { standing in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Revenue \(FiscalCalendar.yearText(standing.year))")
                            .font(.callout)
                            .foregroundStyle(AppTheme.textSecondary)
                        AmountText(standing.revenue).font(.headline)
                        vatTurnover(of: standing)
                        if standing.isIncomplete {
                            Label("Incomplete", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .help(Text("Year-end figures that this version of the app cannot read are missing from this revenue."))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                InfoHint(
                    title: "Revenue thresholds",
                    message: "Revenue is the payments received in the year, plus the customer receivables and work in progress at its end (open invoices and the year-end lists of the annual report), minus those at its start. Goods taken for private use do not count: the VAT threshold counts only supplies to others, and the app counts the commercial-register and bookkeeping thresholds the same way. The VAT threshold counts the turnover from supplies in Switzerland and abroad, except supplies exempt under Art. 21 Abs. 2 MWSTG, such as medical treatment or teaching; subsidies or donations do not count either. So the income of categories marked “Not VAT turnover” is left out of the VAT turnover, and so are receivables marked “Not VAT turnover” and open invoices whose payment is booked in such a category and linked to the invoice. If you booked the payment of such an invoice by hand, link it to the invoice in Record Payment: until then, the invoice counts as VAT turnover in the year at whose end it was open, and the next year’s VAT turnover is too low by its amount. Services to foreign clients and exports count; do not mark them. When a business starts, the turnover expected in the next 12 months decides (Art. 9 Abs. 1 MWSTV); a first year that is not a full year is converted to a full year (Art. 9 Abs. 3 MWSTV). Buying more than CHF 10’000 of services in a calendar year from foreign companies that are not in the Swiss VAT register also makes a business liable, for the acquisition tax (Art. 45 MWSTG); the app does not check this. If you are registered for VAT, the figures include VAT: the app does not split it off, so payments count as entered and open invoices from the app with their total including VAT. From CHF 100’000 check VAT liability and the commercial register. If revenue reaches CHF 500’000 in a fiscal year, full bookkeeping is required from the following year (Art. 957 Abs. 1 Ziff. 1 OR). The app only points these out; your tax adviser decides."
                )
            }
            ForEach(RevenueThreshold.allCases) { threshold in
                thresholdRow(threshold)
            }
            ReceivableNotes(figures: figures)
        }
    }

    /// The VAT turnover under the revenue, where it differs: without the
    /// income that is not VAT turnover, and converted to a full year in the
    /// year the business started.
    @ViewBuilder
    private func vatTurnover(of standing: ThresholdYearStanding) -> some View {
        if !isVATRegistered, standing.vatRevenue != standing.revenue || standing.convertedVATRevenue != nil {
            VStack(alignment: .leading, spacing: 0) {
                Text("VAT turnover \(SwissFormat.chf(standing.vatRevenue))")
                if let converted = standing.convertedVATRevenue {
                    Text("Converted to a full year: \(SwissFormat.chf(converted))")
                }
            }
            .font(.caption)
            .foregroundStyle(AppTheme.textSecondary)
        }
    }

    private func thresholdRow(_ threshold: RevenueThreshold) -> some View {
        let applies = RevenueThreshold.applicable(isVATRegistered: isVATRegistered).contains(threshold)
        let current = standings.first { $0.year == year }
        let standing = ThresholdStanding(threshold: threshold, revenue: current?.figure(for: threshold) ?? 0)
        let reachedYears = ThresholdSafetyNet.reachedYears(of: threshold, in: standings, isVATRegistered: isVATRegistered)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(threshold.label).font(.callout)
                Spacer(minLength: 8)
                if !applies {
                    StatusBadge("Registered", tone: .positive, systemImage: "checkmark")
                } else if !reachedYears.isEmpty {
                    StatusBadge(
                        verbatim: reachedYears.sorted().map(FiscalCalendar.yearText).joined(separator: ", "),
                        tone: .warning, systemImage: "exclamationmark.triangle"
                    )
                }
                Text(verbatim: SwissFormat.chf(threshold.amount))
                    .font(.callout).monospacedDigit()
                    .foregroundStyle(AppTheme.textSecondary)
            }
            if applies {
                ProgressView(value: standing.fraction)
                    .tint(standing.isReached ? .orange : AppTheme.accent)
            }
            Text(verbatim: threshold.legalReference)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Card building blocks

/// `SectionCard` that also stretches to the height it is given, so two cards
/// side by side have the same height.
struct DashboardCard<Content: View>: View {
    private let title: LocalizedStringKey
    private let systemImage: String
    private let content: Content

    init(_ title: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: systemImage).font(.headline)
            content
        }
        .padding(AppTheme.generalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            AppTheme.cardBackground,
            in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
                .strokeBorder(AppTheme.separator.opacity(0.6), lineWidth: 0.5)
        )
        .shadow(color: AppTheme.shadow.color, radius: AppTheme.shadow.radius,
                x: AppTheme.shadow.x, y: AppTheme.shadow.y)
    }
}

/// The one style of "nothing here yet" used by every dashboard card.
struct EmptyNote: View {
    let text: LocalizedStringKey
    let systemImage: String
    var minHeight: CGFloat = 0

    init(_ text: LocalizedStringKey, systemImage: String, minHeight: CGFloat = 0) {
        self.text = text
        self.systemImage = systemImage
        self.minHeight = minHeight
    }

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.callout)
            .foregroundStyle(AppTheme.textSecondary)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: minHeight > 0 ? .center : .leading)
    }
}

// MARK: - Charts

/// The running result (income minus expenses) over the selected timeframe, with
/// the value at the hovered or dragged position.
struct ResultTrendCard: View {
    let points: [DashboardMetrics.ResultPoint]
    @State private var selectedDate: Date?

    private var selectedPoint: DashboardMetrics.ResultPoint? {
        guard let selectedDate else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate)) }
    }

    var body: some View {
        DashboardCard("Result trend", systemImage: "chart.line.uptrend.xyaxis") {
            if points.isEmpty {
                EmptyNote("No transactions in this period.", systemImage: "chart.line.uptrend.xyaxis", minHeight: 120)
            } else {
                chart.frame(height: 200)
            }
        }
    }

    private var chart: some View {
        Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Date", point.date, unit: .day), y: .value("Result", point.cumulative))
                    .interpolationMethod(.linear)
                    .foregroundStyle(AppTheme.accent.opacity(0.15))
                LineMark(x: .value("Date", point.date, unit: .day), y: .value("Result", point.cumulative))
                    .interpolationMethod(.linear)
                    .foregroundStyle(AppTheme.accent)
                if points.count == 1 {
                    PointMark(x: .value("Date", point.date, unit: .day), y: .value("Result", point.cumulative))
                        .foregroundStyle(AppTheme.accent)
                }
            }
            if let point = selectedPoint {
                RuleMark(x: .value("Date", point.date, unit: .day))
                    .foregroundStyle(AppTheme.textSecondary.opacity(0.5))
                    .annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: SwissFormat.date(point.date)).font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                            Text(verbatim: SwissFormat.chf(point.cumulative)).font(.callout.weight(.semibold))
                        }
                        .padding(6)
                        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(AppTheme.separator.opacity(0.6), lineWidth: 0.5))
                    }
            }
        }
        .chartXSelection(value: $selectedDate)
        // Days are Zurich days, whatever the Mac's own time zone is.
        .environment(\.timeZone, FiscalCalendar.timeZone)
        .environment(\.calendar, FiscalCalendar.calendar)
        // Dates in Swiss format whatever the app language: the chart would
        // format them with the window's locale, which has no formats for frk.
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisTick()
                AxisValueLabel {
                    if let date = value.as(Date.self) { Text(verbatim: SwissFormat.date(date)) }
                }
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
        .accessibilityLabel(Text("Result trend"))
        .accessibilityValue(Text(verbatim: points.last.map { SwissFormat.chf($0.cumulative) } ?? ""))
    }
}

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
        components.hour = 12
        return FiscalCalendar.calendar.date(from: components) ?? .now
    }

    /// The month as text ("Jan", "Feb", ...). The bars are placed by this text,
    /// not by a date, so the Mac's own time zone cannot move a bar to another month.
    private func monthName(_ month: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = SwissFormat.uiLocale(for: language)
        formatter.timeZone = FiscalCalendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMM")
        return formatter.string(from: monthStart(month))
    }

    private var monthLabel: String { AppLanguage.localized("Month", language: language) }

    private var hasData: Bool { buckets.contains { $0.income != 0 || $0.expense != 0 } }

    var body: some View {
        DashboardCard("Income and expenses by month", systemImage: "chart.bar") {
            Text(verbatim: FiscalCalendar.yearText(year))
                .font(.callout)
                .foregroundStyle(AppTheme.textSecondary)
            if hasData {
                chart.frame(height: 240)
            } else {
                EmptyNote("No income or expenses booked this year.", systemImage: "chart.bar", minHeight: 240)
            }
        }
    }

    private var chart: some View {
        Chart {
            ForEach(buckets) { bucket in
                BarMark(x: .value(monthLabel, monthName(bucket.month)), y: .value("Amount", bucket.income))
                    .foregroundStyle(by: .value("Type", incomeName))
                    .position(by: .value("Type", incomeName))
                    .accessibilityLabel(monthName(bucket.month))
                    .accessibilityValue(Text(verbatim: incomeName + " " + SwissFormat.chf(bucket.income)))
                BarMark(x: .value(monthLabel, monthName(bucket.month)), y: .value("Amount", bucket.expense))
                    .foregroundStyle(by: .value("Type", expenseName))
                    .position(by: .value("Type", expenseName))
                    .accessibilityLabel(monthName(bucket.month))
                    .accessibilityValue(Text(verbatim: expenseName + " " + SwissFormat.chf(bucket.expense)))
            }
        }
        .chartForegroundStyleScale([incomeName: AppTheme.positive, expenseName: AppTheme.negative])
        .chartXScale(domain: (1...12).map(monthName))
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
        DashboardCard("Expenses by category", systemImage: "chart.pie") {
            if shown.isEmpty {
                EmptyNote("No expenses in this period.", systemImage: "chart.pie", minHeight: 240)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 20) {
                        donut(shown)
                        legend(shown)
                    }
                    .frame(minWidth: 420)
                    VStack(alignment: .center, spacing: 16) {
                        donut(shown)
                        legend(shown)
                    }
                }
                .frame(minHeight: 240)
            }
        }
    }

    private func donut(_ shown: [DashboardMetrics.CategorySlice]) -> some View {
        Chart(Array(shown.enumerated()), id: \.element.id) { index, slice in
            SectorMark(angle: .value("Amount", slice.total), innerRadius: .ratio(0.62), angularInset: 1.5)
                .foregroundStyle(color(at: index))
                .cornerRadius(4)
                .accessibilityLabel(name(slice))
                .accessibilityValue(Text(verbatim: SwissFormat.chf(slice.total)))
        }
        .frame(width: 200, height: 200)
        .overlay {
            VStack(spacing: 0) {
                Text("Total").font(.caption).foregroundStyle(AppTheme.textSecondary)
                AmountText(total, showsCurrency: false).font(.headline)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Expenses by category"))
    }

    private func legend(_ shown: [DashboardMetrics.CategorySlice]) -> some View {
        VStack(spacing: 8) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, slice in
                HStack(spacing: 8) {
                    Circle().fill(color(at: index)).frame(width: 10, height: 10)
                    Text(verbatim: name(slice)).lineLimit(2).help(name(slice))
                    Spacer(minLength: 8)
                    AmountText(slice.total, showsCurrency: false).foregroundStyle(AppTheme.textSecondary)
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Recent entries

struct RecentTransactionsSection: View {
    let transactions: [TransactionItem]

    var body: some View {
        DashboardCard("Recent transactions", systemImage: "list.bullet") {
            if transactions.isEmpty {
                EmptyNote("No transactions in this period.", systemImage: "tray", minHeight: 60)
            } else {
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
