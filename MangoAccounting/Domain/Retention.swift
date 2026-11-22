// Retention.swift
//
// The statutory retention period for books, vouchers and statements: ten years
// from the end of the fiscal year they belong to (Art. 958f Abs. 1 OR; for the
// direct federal tax Art. 126 Abs. 3 DBG). A record of fiscal year Y must be
// kept until 31 December of Y + 10.

import Foundation

enum Retention {

    static let retentionYears = 10

    /// End of the retention period (31.12.(Y + 10), 23:59:59 Swiss time) for
    /// records of fiscal year `fiscalYear`.
    static func retainUntil(fiscalYear: Int) -> Date {
        FiscalCalendar.yearBounds(fiscalYear + retentionYears).end.addingTimeInterval(-1)
    }

    /// End of the retention period for a record dated `date`.
    static func retainUntil(date: Date) -> Date {
        retainUntil(fiscalYear: FiscalCalendar.year(of: date))
    }

    /// Whether a record dated `date` must still be kept at `now`.
    static func isWithinRetention(_ date: Date, now: Date = .now) -> Bool {
        now <= retainUntil(date: date)
    }

    /// "31.12.2036" for fiscal year 2026.
    static func retainUntilText(fiscalYear: Int) -> String {
        SwissFormat.date(retainUntil(fiscalYear: fiscalYear))
    }

    static func retainUntilText(date: Date) -> String {
        SwissFormat.date(retainUntil(date: date))
    }
}
