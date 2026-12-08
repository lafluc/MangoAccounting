// VehiclePrivateShareRates.swift
//
// The flat private share of a business vehicle that is also used privately,
// as a dated table. ESTV Merkblatt N 1/2007, Ziffer 5 b: "pro Monat 0,9%** des
// Kaufpreises (exkl. MWST), mindestens aber CHF 150", with the footnote
// "** Gültig ab 1. Januar 2022 (bis 31. Dezember 2021: 0,8 %)". The footnote
// changes only the rate, so the CHF 150 minimum is in both rows. Each month of
// business use is charged at the row in force in that month.

import Foundation

enum VehiclePrivateShareRates {

    /// A calendar month, Swiss time.
    struct Month: Hashable, Comparable {
        let year: Int
        /// 1 to 12.
        let month: Int

        init(year: Int, month: Int) {
            self.year = year
            self.month = month
        }

        /// The month `date` falls in, in Zurich.
        init(_ date: Date) {
            let components = FiscalCalendar.calendar.dateComponents([.year, .month], from: date)
            self.init(year: components.year ?? 0, month: components.month ?? 1)
        }

        static func < (lhs: Month, rhs: Month) -> Bool {
            (lhs.year, lhs.month) < (rhs.year, rhs.month)
        }

        var previous: Month { month == 1 ? Month(year: year - 1, month: 12) : Month(year: year, month: month - 1) }

        var next: Month { month == 12 ? Month(year: year + 1, month: 1) : Month(year: year, month: month + 1) }

        /// The months from this one through `last`, both counted; 0 when
        /// `last` is earlier.
        func count(through last: Month) -> Int {
            max(0, (last.year - year) * 12 + last.month - month + 1)
        }

        /// Noon of the month's first day in Zurich, for formatting.
        var firstDay: Date {
            var components = DateComponents()
            components.year = year
            components.month = month
            components.day = 1
            components.hour = 12
            return FiscalCalendar.calendar.date(from: components) ?? .distantPast
        }
    }

    /// One row of the table.
    struct Entry: Hashable {
        /// The first month the row applies to.
        let from: Month
        /// The share of the base per month, as a fraction: 0.009 is 0.9 %.
        let monthlyRate: Double
        /// The least share per month, in CHF.
        let monthlyMinimum: Double

        /// The rate in percent: 0.9.
        var ratePercent: Double { monthlyRate * 100 }

        /// "0.9 %".
        var rateText: String { SwissFormat.percent(ratePercent) }

        /// "CHF 150".
        var minimumText: String { "CHF \(SwissFormat.decimal(monthlyMinimum))" }

        /// One month's share on `base` (the purchase price without VAT):
        /// the rate, at least the minimum; not rounded.
        func monthlyShare(base: Double) -> Double {
            max(base * monthlyRate, monthlyMinimum)
        }
    }

    /// Oldest first. The first row is also used for months before it: the
    /// Merkblatt N 1/2007 applies to business years closed after 30 June
    /// 2007 (Vorbemerkung a), and the rates of the Merkblatt N 1/2001 before
    /// it are not in this table.
    static let table: [Entry] = [
        Entry(from: Month(year: 2007, month: 1), monthlyRate: 0.008, monthlyMinimum: 150),
        Entry(from: Month(year: 2022, month: 1), monthlyRate: 0.009, monthlyMinimum: 150),
    ]

    /// The row in force in `month`.
    static func entry(for month: Month) -> Entry {
        table.last { $0.from <= month } ?? table[0]
    }

    /// Consecutive months charged at one row of the table.
    struct Period: Hashable, Identifiable {
        let entry: Entry
        let first: Month
        let last: Month

        var id: Month { first }

        var monthCount: Int { first.count(through: last) }
    }

    /// The months `first` through `last`, split where the row in force
    /// changes; oldest first, empty when `last` is before `first`.
    static func periods(from first: Month, through last: Month) -> [Period] {
        var periods: [Period] = []
        var start = first
        while start <= last {
            let entry = entry(for: start)
            let nextRow = table.first { $0.from > start && $0 != entry }
            let end = nextRow.map { min($0.from.previous, last) } ?? last
            periods.append(Period(entry: entry, first: start, last: end))
            start = end.next
        }
        return periods
    }

    /// The share for the months `first` through `last` on `base`: each month
    /// at the row in force in it, rounded to the rappen once.
    static func share(base: Double, from first: Month, through last: Month) -> Double {
        let total = periods(from: first, through: last).reduce(0.0) { sum, period in
            sum + Double(period.monthCount) * period.entry.monthlyShare(base: base)
        }
        return Money.roundToCents(total)
    }

    /// The rate the German report states for `year`: "0.9 %"; for a year in
    /// which the rate changes, each rate with its months, "0.8 % (Januar bis
    /// Juni) bzw. 0.9 % (Juli bis Dezember)".
    static func germanRateText(forYear year: Int) -> String {
        let periods = periods(from: Month(year: year, month: 1), through: Month(year: year, month: 12))
        guard periods.count > 1 else { return periods.first?.entry.rateText ?? entry(for: Month(year: year, month: 1)).rateText }
        return periods.map { period in
            let first = germanMonthNames[period.first.month - 1]
            let last = germanMonthNames[period.last.month - 1]
            return "\(period.entry.rateText) (\(first == last ? first : "\(first) bis \(last)"))"
        }
        .joined(separator: " bzw. ")
    }

    /// The minimum the German report states for `year`: "CHF 150"; the
    /// rows' minimums joined if they differ within the year.
    static func germanMinimumText(forYear year: Int) -> String {
        let periods = periods(from: Month(year: year, month: 1), through: Month(year: year, month: 12))
        var texts: [String] = []
        for period in periods where !texts.contains(period.entry.minimumText) {
            texts.append(period.entry.minimumText)
        }
        return texts.joined(separator: " bzw. ")
    }

    static let germanMonthNames = [
        "Januar", "Februar", "März", "April", "Mai", "Juni",
        "Juli", "August", "September", "Oktober", "November", "Dezember",
    ]
}
