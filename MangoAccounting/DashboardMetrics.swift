// DashboardMetrics.swift
//
// The figures behind the dashboard, as plain functions over plain values so they
// can be unit-tested without Core Data or a view.
//
// Only operating bookings count: income and expense. Private withdrawals and
// contributions move money between the business and its owner and are neither
// revenue nor cost. Every sum goes through `Money.sumOfRounded`, so the rows the
// user sees add up to the printed total.
//
// The result shown here is income minus expenses *before* depreciation. The
// official figure, with depreciation and the private share of vehicle costs, is
// in the annual report.

import Foundation

/// How far back the dashboard looks.
enum DashboardTimeframe: String, CaseIterable, Identifiable {
    // The raw values are the catalog keys of the chip labels.
    case last30Days = "Last 30 Days"
    case last90Days = "Last 90 Days"
    case yearToDate = "Year to Date"
    case allTime = "All Time"

    var id: Self { self }

    /// First instant that belongs to the window; nil for all time.
    ///
    /// Rolling windows start at the beginning of that day, not at the current
    /// time of day, so an entry booked at 09:00 thirty days ago is still in
    /// "Last 30 Days" when the dashboard is opened at 15:00.
    func start(now: Date) -> Date? {
        let calendar = FiscalCalendar.calendar
        switch self {
        case .last30Days:
            return calendar.date(byAdding: .day, value: -30, to: calendar.startOfDay(for: now))
        case .last90Days:
            return calendar.date(byAdding: .day, value: -90, to: calendar.startOfDay(for: now))
        case .yearToDate:
            return FiscalCalendar.yearBounds(FiscalCalendar.year(of: now)).start
        case .allTime:
            return nil
        }
    }

    /// First instant after the window: the start of tomorrow in Zurich for
    /// the bounded windows, so that an entry dated in the future (rent paid in
    /// advance, a booking for next January) counts in none of them; nil for
    /// all time, which keeps future-dated entries.
    ///
    /// Calendar arithmetic rather than 86’400 seconds, because a day with a
    /// clock change is 23 or 25 hours long.
    func end(now: Date) -> Date? {
        guard self != .allTime else { return nil }
        let calendar = FiscalCalendar.calendar
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
    }

    /// The items dated inside the window: the one rule behind every figure
    /// and list on the dashboard. An undated item belongs to "All Time" only.
    func filter<Item>(_ items: some Sequence<Item>, now: Date, date: (Item) -> Date?) -> [Item] {
        guard let start = start(now: now) else { return Array(items) }
        let end = end(now: now) ?? .distantFuture
        return items.filter { item in
            guard let itemDate = date(item) else { return false }
            return itemDate >= start && itemDate < end
        }
    }
}

/// The part of a booking the dashboard needs.
struct DashboardEntry: Hashable {
    var date: Date?
    /// Always CHF.
    var amount: Double
    var kind: TransactionKind?
    var category: String?

    init(date: Date?, amount: Double, kind: TransactionKind?, category: String? = nil) {
        self.date = date
        self.amount = amount
        self.kind = kind
        self.category = category
    }

    init(_ transaction: TransactionItem) {
        self.init(
            date: transaction.date, amount: transaction.amount,
            kind: transaction.kind, category: transaction.category
        )
    }
}

enum DashboardMetrics {

    struct Totals: Equatable {
        var income: Double
        var expense: Double
        /// Income minus expenses, before depreciation.
        var result: Double { Money.roundToCents(income - expense) }
    }

    struct MonthBucket: Identifiable, Equatable {
        /// 1...12.
        var month: Int
        var income: Double
        var expense: Double
        var id: Int { month }
    }

    /// The running result after one day's entries.
    struct ResultPoint: Identifiable, Equatable {
        /// Start of the Zurich day.
        var date: Date
        /// Income minus expenses of all days up to and including this one.
        var cumulative: Double
        var id: Date { date }
    }

    struct CategorySlice: Identifiable, Equatable {
        /// The stored category; empty for entries without one. Shown through
        /// `CategoryDisplay`.
        var category: String
        var total: Double
        /// True for the slice that gathers the smallest categories.
        var isOther = false
        var id: String { isOther ? "\u{1}other" : category }
    }

    struct Receivables: Equatable {
        var count: Int
        var total: Double
        var overdueCount: Int
    }

    /// The entries inside the window. An undated entry belongs to "All Time" only.
    static func entries(_ entries: [DashboardEntry], in timeframe: DashboardTimeframe, now: Date = .now) -> [DashboardEntry] {
        timeframe.filter(entries, now: now, date: \.date)
    }

    static func totals(_ entries: [DashboardEntry]) -> Totals {
        Totals(
            income: Money.sumOfRounded(entries.filter { $0.kind == .income }.map(\.amount)),
            expense: Money.sumOfRounded(entries.filter { $0.kind == .expense }.map(\.amount))
        )
    }

    /// Income and expenses of each month of `year`; always twelve buckets.
    static func monthly(_ entries: [DashboardEntry], year: Int) -> [MonthBucket] {
        let calendar = FiscalCalendar.calendar
        var income = [Int: [Double]](), expense = [Int: [Double]]()
        for entry in entries {
            guard let date = entry.date, FiscalCalendar.year(of: date) == year else { continue }
            let month = calendar.component(.month, from: date)
            switch entry.kind {
            case .income: income[month, default: []].append(entry.amount)
            case .expense: expense[month, default: []].append(entry.amount)
            default: break
            }
        }
        return (1...12).map {
            MonthBucket(month: $0, income: Money.sumOfRounded(income[$0] ?? []),
                        expense: Money.sumOfRounded(expense[$0] ?? []))
        }
    }

    /// The running result day by day: one point per day that has entries,
    /// oldest first. Undated entries are skipped (they have no place on a time
    /// axis), private kinds do not count, and every step is rounded to whole
    /// rappen so the last point equals `totals(...).result`.
    static func cumulativeResult(_ entries: [DashboardEntry]) -> [ResultPoint] {
        let calendar = FiscalCalendar.calendar
        var perDay = [Date: [Double]]()
        for entry in entries {
            guard let date = entry.date else { continue }
            switch entry.kind {
            case .income: perDay[calendar.startOfDay(for: date), default: []].append(entry.amount)
            case .expense: perDay[calendar.startOfDay(for: date), default: []].append(-entry.amount)
            default: break
            }
        }
        var running = 0.0
        return perDay.keys.sorted().map { day in
            running = Money.roundToCents(running + Money.sumOfRounded(perDay[day] ?? []))
            return ResultPoint(date: day, cumulative: running)
        }
    }

    /// Expenses per category, largest first. Entries without a category share
    /// one slice, so the donut is not split by blank and missing names.
    static func expenseCategories(_ entries: [DashboardEntry]) -> [CategorySlice] {
        let expenses = entries.filter { $0.kind == .expense }
        let grouped = Dictionary(grouping: expenses) {
            $0.category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        return grouped
            .map { CategorySlice(category: $0.key, total: Money.sumOfRounded($0.value.map(\.amount))) }
            .sorted { $0.total != $1.total ? $0.total > $1.total : $0.category < $1.category }
    }

    /// At most `max` slices: the largest ones, and when there are more, the rest
    /// gathered in one "other" slice, so the chart never runs out of colours.
    static func topSlices(_ slices: [CategorySlice], max: Int) -> [CategorySlice] {
        guard slices.count > max, max > 1 else { return slices }
        let rest = slices.dropFirst(max - 1)
        return Array(slices.prefix(max - 1))
            + [CategorySlice(category: "", total: Money.sumOfRounded(rest.map(\.total)), isOther: true)]
    }

    /// Count, total and overdue count of the open customer invoices.
    static func receivables(_ documents: [SavedDocument], asOf: Date = .now) -> Receivables {
        Receivables(
            count: documents.count,
            total: Money.sumOfRounded(documents.map { $0.total ?? 0 }),
            overdueCount: documents.filter {
                if case .overdue = $0.paymentStatus(asOf: asOf) { return true }
                return false
            }.count
        )
    }
}

/// How close a revenue figure is to one of the legal thresholds.
struct ThresholdStanding: Identifiable, Equatable {
    var threshold: RevenueThreshold
    var revenue: Double

    var id: String { threshold.id }
    var isReached: Bool { threshold.isReached(by: revenue) }

    /// Share of the threshold reached, 0...1, for a progress bar.
    var fraction: Double {
        guard threshold.amount > 0 else { return 0 }
        return min(1, max(0, revenue / threshold.amount))
    }
}
