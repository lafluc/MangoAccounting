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

    /// Where a stored value that is not a JSON object at all is kept before
    /// the first write replaces it.
    static let damagedValueKey = "closedFiscalYears-unreadable"

    static let shared = FiscalYearLock()

    private let defaults: UserDefaults

    /// Closing date per closed year.
    @Published private(set) var closedDates: [Int: Date] = [:]

    /// Stored entries that could not be read, by key, written back unchanged
    /// on every save. A year among them counts as closed, with an unknown
    /// closing date: read as open, it would let changes through without the
    /// closed year's confirmation.
    @Published private var unreadableEntries: [String: Data] = [:]

    /// The stored value is not a JSON object, so no year could be read and
    /// every year reads as open. The first close or reopen keeps the value
    /// under `damagedValueKey` and starts a new list.
    @Published private(set) var isStoredValueDamaged = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        reload()
    }

    /// Years whose stored closing entry cannot be read, oldest first.
    var unreadableYears: [Int] { unreadableEntries.keys.compactMap { Int($0) }.sorted() }

    /// Closed years, oldest first, including those with an unreadable entry.
    var closedYears: [Int] { Set(closedDates.keys).union(unreadableYears).sorted() }

    func isClosed(_ year: Int) -> Bool {
        closedDates[year] != nil || unreadableEntries[FiscalCalendar.yearText(year)] != nil
    }

    /// Whether the fiscal year a date falls in is closed.
    func isClosed(date: Date) -> Bool {
        isClosed(FiscalCalendar.year(of: date))
    }

    func closedDate(_ year: Int) -> Date? {
        closedDates[year]
    }

    /// Marks a year as closed and logs it. Closing an already closed year keeps
    /// its original date. A year whose stored entry cannot be read already
    /// counts as closed and is left as it is; reopening it removes the entry
    /// (the log keeps its stored text), after which it can be closed again.
    ///
    /// The change log records the closing first: when it cannot, the year
    /// stays open and the result is false. Without a `context` nothing is
    /// logged.
    @discardableResult
    func close(_ year: Int, context: NSManagedObjectContext?, now: Date = .now) -> Bool {
        guard !isClosed(year) else { return true }
        if let context {
            let logged = AuditTrail.record(
                action: .closeYear, entityKind: .fiscalYear,
                entityID: FiscalCalendar.yearText(year), reference: FiscalCalendar.yearText(year),
                summary: FiscalCalendar.yearText(year), in: context
            )
            guard logged != nil else { return false }
        }
        closedDates[year] = now
        persist()
        return true
    }

    /// Reopens a closed year and logs it, including when it had been closed.
    /// A year whose stored entry cannot be read is reopened too; its closing
    /// date is logged as unknown, with the entry as it was stored.
    ///
    /// The change log records the reopening first: when it cannot, the year
    /// stays closed and the result is false. Without a `context` nothing is
    /// logged.
    @discardableResult
    func reopen(_ year: Int, context: NSManagedObjectContext?) -> Bool {
        let closedOn = closedDates[year]
        let unreadable = unreadableEntries[FiscalCalendar.yearText(year)]
        guard closedOn != nil || unreadable != nil else { return true }
        if let context {
            var details = ["closedAt": closedOn.map(AuditTrail.timestampText) ?? "?"]
            if let unreadable { details["storedEntry"] = String(decoding: unreadable, as: UTF8.self) }
            let logged = AuditTrail.record(
                action: .reopenYear, entityKind: .fiscalYear,
                entityID: FiscalCalendar.yearText(year), reference: FiscalCalendar.yearText(year),
                summary: FiscalCalendar.yearText(year),
                details: AuditTrail.json(details),
                in: context
            )
            guard logged != nil else { return false }
        }
        closedDates.removeValue(forKey: year)
        unreadableEntries.removeValue(forKey: FiscalCalendar.yearText(year))
        persist()
        return true
    }

    /// Re-reads the stored years (after another instance changed them).
    func reload() {
        let stored = Self.load(from: defaults)
        closedDates = stored.dates
        unreadableEntries = stored.unreadable
        isStoredValueDamaged = stored.isDamaged
    }

    /// Writes every readable year and each unreadable entry as it was
    /// stored. A damaged stored value is first kept under `damagedValueKey`.
    private func persist() {
        if isStoredValueDamaged {
            if defaults.data(forKey: Self.damagedValueKey) == nil,
               let damaged = defaults.data(forKey: Self.storageKey) {
                defaults.set(damaged, forKey: Self.damagedValueKey)
            }
            isStoredValueDamaged = false
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var members = unreadableEntries
        for (year, date) in closedDates {
            guard let value = try? encoder.encode(date) else { return }
            members[String(year)] = value
        }
        if let data = JSONObjectSlices.object(members) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    /// Each entry read on its own: one that cannot be read does not hide the
    /// others, and is kept to be written back.
    private static func load(from defaults: UserDefaults) -> (dates: [Int: Date], unreadable: [String: Data], isDamaged: Bool) {
        guard let data = defaults.data(forKey: storageKey), !data.isEmpty else { return ([:], [:], false) }
        guard let members = JSONObjectSlices.members(of: data) else { return ([:], [:], true) }
        var dates: [Int: Date] = [:]
        var unreadable: [String: Data] = [:]
        for (key, value) in members {
            if let year = Int(key), let text = try? JSONDecoder().decode(String.self, from: value),
               let date = Self.date(from: text) {
                dates[year] = date
            } else {
                unreadable[key] = value
            }
        }
        return (dates, unreadable, false)
    }

    /// An ISO 8601 timestamp as written by `persist()`, with or without
    /// fractional seconds.
    private static func date(from text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}
