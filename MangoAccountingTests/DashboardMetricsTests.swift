//
//  DashboardMetricsTests.swift
//  MangoAccountingTests
//
//  The dashboard's figures: totals without private bookings, windows that start
//  at the beginning of a day, monthly and category buckets, open receivables.
//

import Foundation
import Testing
@testable import MangoAccounting

private func zurichDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 10) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    return FiscalCalendar.calendar.date(from: components)!
}

private func entry(_ kind: TransactionKind?, _ amount: Double, _ date: Date? = zurichDate(2026, 3, 1), _ category: String? = nil) -> DashboardEntry {
    DashboardEntry(date: date, amount: amount, kind: kind, category: category)
}

@Suite("Dashboard figures")
struct DashboardMetricsTests {

    @Test("totals count income and expenses only, never private bookings")
    func totalsExcludePrivate() {
        let totals = DashboardMetrics.totals([
            entry(.income, 1_000), entry(.expense, 300),
            entry(.privateContribution, 5_000), entry(.privateWithdrawal, 2_000),
            entry(nil, 77),
        ])
        #expect(totals.income == 1_000)
        #expect(totals.expense == 300)
        #expect(totals.result == 700)
    }

    @Test("every amount is rounded before it is summed, so the column adds up")
    func totalsSumRoundedAmounts() {
        // 0.004 + 0.004 + 0.004 prints as three times 0.00, so the total is 0.00,
        // not 0.01.
        let small = DashboardMetrics.totals([entry(.income, 0.004), entry(.income, 0.004), entry(.income, 0.004)])
        #expect(small.income == 0)
        // Three amounts of 10.005 each print as 10.01.
        let three = DashboardMetrics.totals([entry(.expense, 10.005), entry(.expense, 10.005), entry(.expense, 10.005)])
        #expect(three.expense == 30.03)
    }

    @Test("a result below zero is a loss")
    func negativeResult() {
        #expect(DashboardMetrics.totals([entry(.income, 100), entry(.expense, 250.5)]).result == -150.5)
    }

    @Test("rolling windows start at the beginning of the day, not at the current time")
    func windowStartsAtMidnight() {
        let now = zurichDate(2026, 11, 22, hour: 15)
        let start = DashboardTimeframe.last30Days.start(now: now)
        #expect(start == zurichDate(2026, 10, 23, hour: 0))
        #expect(DashboardTimeframe.last90Days.start(now: now) == zurichDate(2026, 8, 24, hour: 0))
        #expect(DashboardTimeframe.yearToDate.start(now: now) == zurichDate(2026, 1, 1, hour: 0))
        #expect(DashboardTimeframe.allTime.start(now: now) == nil)

        let early = entry(.income, 1, zurichDate(2026, 10, 23, hour: 9))
        let before = entry(.income, 1, zurichDate(2026, 10, 22, hour: 23))
        let kept = DashboardMetrics.entries([early, before], in: .last30Days, now: now)
        #expect(kept == [early])
    }

    @Test("bounded windows end at the start of tomorrow; all time keeps future-dated entries")
    func windowsEndToday() {
        let now = zurichDate(2026, 12, 9, hour: 15)
        #expect(DashboardTimeframe.last30Days.end(now: now) == zurichDate(2026, 12, 10, hour: 0))
        #expect(DashboardTimeframe.yearToDate.end(now: now) == zurichDate(2026, 12, 10, hour: 0))
        #expect(DashboardTimeframe.allTime.end(now: now) == nil)

        let today = entry(.expense, 50, zurichDate(2026, 12, 9, hour: 23))
        let tomorrow = entry(.expense, 400, zurichDate(2026, 12, 10, hour: 0))
        let nextJanuary = entry(.expense, 2_000, zurichDate(2027, 1, 15))
        let all = [today, tomorrow, nextJanuary]
        for timeframe in [DashboardTimeframe.last30Days, .last90Days, .yearToDate] {
            #expect(DashboardMetrics.entries(all, in: timeframe, now: now) == [today], "\(timeframe)")
        }
        #expect(DashboardMetrics.entries(all, in: .allTime, now: now) == all)
        #expect(DashboardMetrics.totals(DashboardMetrics.entries(all, in: .yearToDate, now: now)).expense == 50)
    }

    @Test("the end of a day with a clock change is found by the calendar, not by adding 24 hours")
    func windowEndOnClockChange() {
        // 25 October 2026 has 25 hours in Zurich: clocks go back at 03:00.
        let now = zurichDate(2026, 10, 25, hour: 12)
        #expect(DashboardTimeframe.last30Days.end(now: now) == zurichDate(2026, 10, 26, hour: 0))
        var lateEvening = DateComponents()
        (lateEvening.year, lateEvening.month, lateEvening.day, lateEvening.hour, lateEvening.minute) = (2026, 10, 25, 23, 30)
        let late = entry(.income, 1, FiscalCalendar.calendar.date(from: lateEvening))
        #expect(DashboardMetrics.entries([late], in: .last30Days, now: now) == [late])
    }

    @Test("the recent-transactions list and the figures use the same rule")
    func sharedFilter() {
        let now = zurichDate(2026, 12, 9, hour: 15)
        let dates: [Date?] = [zurichDate(2026, 12, 1), zurichDate(2026, 12, 20), zurichDate(2027, 1, 15), nil]
        #expect(DashboardTimeframe.last30Days.filter(dates, now: now) { $0 } == [zurichDate(2026, 12, 1)])
        #expect(DashboardTimeframe.allTime.filter(dates, now: now) { $0 }.count == 4)
    }

    @Test("an undated entry belongs to all time only")
    func undatedEntries() {
        let undated = entry(.income, 5, nil)
        let now = zurichDate(2026, 6, 1)
        #expect(DashboardMetrics.entries([undated], in: .allTime, now: now) == [undated])
        #expect(DashboardMetrics.entries([undated], in: .yearToDate, now: now).isEmpty)
    }

    @Test("monthly buckets: twelve months of the chosen year, other years and private kinds left out")
    func monthly() {
        let months = DashboardMetrics.monthly([
            entry(.income, 100, zurichDate(2026, 1, 31, hour: 23)),
            entry(.income, 50.5, zurichDate(2026, 1, 2)),
            entry(.expense, 20, zurichDate(2026, 12, 31, hour: 23)),
            entry(.income, 999, zurichDate(2025, 12, 31, hour: 23)),
            entry(.privateWithdrawal, 500, zurichDate(2026, 5, 5)),
            entry(.income, 7, nil),
        ], year: 2026)
        #expect(months.count == 12)
        #expect(months[0].income == 150.5)
        #expect(months[11].expense == 20)
        #expect(months[4].income == 0 && months[4].expense == 0)
        #expect(months.map(\.month) == Array(1...12))
    }

    @Test("expense categories: blank and missing names share one slice, largest first")
    func categories() {
        let slices = DashboardMetrics.expenseCategories([
            entry(.expense, 10, nil, nil), entry(.expense, 5, nil, "  "), entry(.expense, 40, nil, "Rent"),
            entry(.expense, 15, nil, "Car Expenses"), entry(.expense, 15, nil, "Admin"),
            entry(.income, 9_999, nil, "Rent"), entry(.privateWithdrawal, 9_999, nil, "Rent"),
        ])
        #expect(slices.map(\.category) == ["Rent", "", "Admin", "Car Expenses"], "ties by name")
        #expect(slices.map(\.total) == [40, 15, 15, 15])
    }

    @Test("a long tail of categories collapses into one 'other' slice")
    func topSlices() {
        let slices = (1...10).map { DashboardMetrics.CategorySlice(category: "C\($0)", total: Double(11 - $0)) }
        let top = DashboardMetrics.topSlices(slices, max: 4)
        #expect(top.count == 4)
        #expect(top.prefix(3).map(\.category) == ["C1", "C2", "C3"])
        #expect(top[3].isOther)
        #expect(top[3].total == Money.sumOfRounded((4...10).map { Double(11 - $0) }))
        #expect(Set(top.map(\.id)).count == 4)
        #expect(DashboardMetrics.topSlices(Array(slices.prefix(3)), max: 4) == Array(slices.prefix(3)))
    }

    @Test("open receivables: count, total and how many are overdue")
    func receivables() {
        let now = zurichDate(2026, 6, 15)
        func invoice(_ number: String, total: Double, due: Date) -> SavedDocument {
            SavedDocument(number: number, fileName: "\(number).pdf", date: now, type: .invoice, clientName: "C",
                          total: total, currency: "CHF", invoiceDate: zurichDate(2026, 5, 1), dueDate: due,
                          paymentStatusTracked: true)
        }
        let figures = DashboardMetrics.receivables([
            invoice("A", total: 100.10, due: zurichDate(2026, 7, 1)),
            invoice("B", total: 200.20, due: zurichDate(2026, 6, 1)),
            invoice("C", total: 300, due: zurichDate(2026, 6, 15)),
        ], asOf: now)
        #expect(figures.count == 3)
        #expect(figures.total == 600.30)
        #expect(figures.overdueCount == 1, "due today is not yet overdue")
        #expect(DashboardMetrics.receivables([], asOf: now) == .init(count: 0, total: 0, overdueCount: 0))
    }

    @Test("a threshold's progress is the share of it reached, between 0 and 1")
    func thresholdFraction() {
        #expect(ThresholdStanding(threshold: .vatLiability, revenue: 25_000).fraction == 0.25)
        #expect(ThresholdStanding(threshold: .vatLiability, revenue: 250_000).fraction == 1)
        #expect(ThresholdStanding(threshold: .fullBookkeeping, revenue: -5).fraction == 0)
        #expect(ThresholdStanding(threshold: .vatLiability, revenue: 100_000).isReached)
        #expect(!ThresholdStanding(threshold: .vatLiability, revenue: 99_999.99).isReached)
    }
}
