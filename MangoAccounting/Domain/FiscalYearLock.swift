// FiscalYearLock.swift
//
// Which fiscal years the user has closed ("abgeschlossen"). Closing does not
// make the data read-only — editors ask for confirmation in a closed year and
// every change is logged — but it records that the year's statements were
// final, and when.

import Combine
import CoreData
import Foundation

final class FiscalYearLock: ObservableObject {

    /// UserDefaults key; JSON `{ "2025": "2026-03-01T09:30:00Z", … }`.
    static let storageKey = "closedFiscalYears"

    static let shared = FiscalYearLock()

    private let defaults: UserDefaults

    /// Closing date per closed year.
    @Published private(set) var closedDates: [Int: Date] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        closedDates = Self.load(from: defaults)
    }

    /// Closed years, oldest first.
    var closedYears: [Int] { closedDates.keys.sorted() }

    func isClosed(_ year: Int) -> Bool {
        closedDates[year] != nil
    }

    /// Whether the fiscal year a date falls in is closed.
    func isClosed(date: Date) -> Bool {
        isClosed(FiscalCalendar.year(of: date))
    }

    func closedDate(_ year: Int) -> Date? {
        closedDates[year]
    }

    /// Marks a year as closed and logs it. Closing an already closed year keeps
    /// its original date.
    func close(_ year: Int, context: NSManagedObjectContext?, now: Date = .now) {
        guard closedDates[year] == nil else { return }
        closedDates[year] = now
        persist()
        if let context {
            AuditTrail.record(
                action: .closeYear, entityKind: .fiscalYear,
                entityID: FiscalCalendar.yearText(year), reference: FiscalCalendar.yearText(year),
                summary: FiscalCalendar.yearText(year), in: context
            )
        }
    }

    /// Reopens a closed year and logs it, including when it had been closed.
    func reopen(_ year: Int, context: NSManagedObjectContext?) {
        guard let closedOn = closedDates.removeValue(forKey: year) else { return }
        persist()
        if let context {
            AuditTrail.record(
                action: .reopenYear, entityKind: .fiscalYear,
                entityID: FiscalCalendar.yearText(year), reference: FiscalCalendar.yearText(year),
                summary: FiscalCalendar.yearText(year),
                details: AuditTrail.json(["closedAt": AuditTrail.timestampText(closedOn)]),
                in: context
            )
        }
    }

    /// Re-reads the stored years (after another instance changed them).
    func reload() {
        closedDates = Self.load(from: defaults)
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        let byText = Dictionary(uniqueKeysWithValues: closedDates.map { (String($0.key), $0.value) })
        if let data = try? encoder.encode(byText) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    private static func load(from defaults: UserDefaults) -> [Int: Date] {
        guard let data = defaults.data(forKey: storageKey) else { return [:] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let byText = try? decoder.decode([String: Date].self, from: data) else { return [:] }
        var result: [Int: Date] = [:]
        for (key, date) in byText {
            if let year = Int(key) { result[year] = date }
        }
        return result
    }
}
