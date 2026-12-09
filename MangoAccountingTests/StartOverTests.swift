//
//  StartOverTests.swift
//  MangoAccountingTests
//
//  A year whose stored year-end figures this version cannot read: the
//  report offers to start it over while it and the following year are open.
//  The stored JSON then moves, unchanged, to a kept copy that Export All
//  Data writes out, the year reads as empty, and the change is logged.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

@Suite("Starting an unreadable year over", .serialized)
@MainActor
struct StartOverTests {

    private static let damagedYear = #"{"liquidAssets":"zwölftausend","lines":{"liquidAssets":[{"name":"UBS","amount":12000}]}}"#
    private static let stored = #"{"2023":{"liquidAssets":800},"2024":\#(damagedYear),"2025":{"liabilities":2000,"liquidAssets":12345.67}}"#

    private func seeded() -> IsolatedBalanceStore {
        let balance = IsolatedBalanceStore()
        balance.defaults.set(Data(Self.stored.utf8), forKey: BalanceSheetStore.storageKey)
        return balance
    }

    private func kept(_ balance: IsolatedBalanceStore) -> [String: String] {
        guard let data = balance.defaults.data(forKey: BalanceSheetStore.keptUnreadableKey),
              let members = JSONObjectSlices.members(of: data) else { return [:] }
        return Dictionary(uniqueKeysWithValues: members.map { ($0.key, String(decoding: $0.value, as: UTF8.self)) })
    }

    @Test("the stored JSON moves to the kept copy unchanged, and the year reads as empty")
    func startOver() throws {
        let balance = seeded()
        let readable = balance.store.all()
        let raw = try #require(balance.store.startOver(2024))
        #expect(String(decoding: raw, as: UTF8.self) == Self.damagedYear)
        #expect(!balance.store.isUnreadable(2024))
        #expect(balance.store.inputs(for: 2024) == nil)
        #expect(balance.store.all() == readable, "the other years stay as they were")
        #expect(kept(balance) == ["2024": Self.damagedYear])

        // Export All Data writes the kept copy, under its own file.
        let exported = DataExport.keptUnreadable(in: balance.defaults)
        #expect(exported.map(\.file) == ["balance-sheet-kept-unreadable.json"])

        // A readable year is not started over.
        #expect(balance.store.startOver(2025) == nil)
        #expect(balance.store.inputs(for: 2025)?.liquidAssets == 12_345.67)
    }

    @Test("a second unreadable value of the same year is kept beside the first")
    func secondCopy() throws {
        let balance = seeded()
        try #require(balance.store.startOver(2024) != nil)
        let other = #"{"2024":{"stock":"viel"}}"#
        balance.defaults.set(Data(other.utf8), forKey: BalanceSheetStore.storageKey)
        try #require(balance.store.startOver(2024) != nil)
        #expect(kept(balance) == ["2024": Self.damagedYear, "2024-2": #"{"stock":"viel"}"#])
    }

    @Test("when the log cannot record it, the year is put back as it was")
    func notLogged() {
        let balance = seeded()
        #expect(balance.store.startOver(2024, recordingTo: { _, _ in false }) == .notLogged)
        #expect(String(decoding: balance.defaults.data(forKey: BalanceSheetStore.storageKey) ?? Data(), as: UTF8.self)
                .contains(Self.damagedYear))
        #expect(balance.store.isUnreadable(2024))
        #expect(balance.defaults.data(forKey: BalanceSheetStore.keptUnreadableKey) == nil)
    }

    @Test("the change log keeps the stored JSON of a start-over")
    func logged() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        let balance = seeded()
        let outcome = balance.store.startOver(2024, recordingTo: BalanceSheetStore.startOverLog(context: context))
        #expect(outcome == .startedOver)
        let event = try #require(AuditTrail.allEvents(in: context).first)
        #expect(event.auditAction == .update)
        #expect(event.auditEntityKind == .fiscalYear)
        #expect(event.entityID == "2024")
        let details = try #require(
            JSONSerialization.jsonObject(with: Data((event.details ?? "").utf8)) as? [String: Any]
        )
        #expect(details["storedEntry"] as? String == Self.damagedYear)
        #expect(details["reason"] as? String == "startedOver")
    }

    // MARK: The report's offer

    private func check(_ balance: IsolatedBalanceStore, year: Int, isClosed: Bool = false, closedYears: Set<Int> = []) -> ReportCheck? {
        var builder = AnnualReportBuilder(
            year: year, bookings: [], assets: [], invoices: [], balanceStore: balance.store,
            identity: ReportIdentity(ownerName: "Test"), isClosed: isClosed
        )
        builder.closedYears = closedYears
        return builder.build().checks.first { $0.id == "balanceFiguresUnreadable" }
    }

    @Test("offered for an open year whose following year is open, also from that year's report")
    func offered() throws {
        let balance = seeded()
        #expect(try #require(check(balance, year: 2024)).action == .startOver(years: [2024]))
        // 2025 starts from 2024's figures: its report names 2024 and offers the same.
        #expect(try #require(check(balance, year: 2025)).action == .startOver(years: [2024]))
    }

    @Test("a first year whose own opening values cannot be read: the check names that year, not the year before")
    func firstYear() throws {
        let balance = IsolatedBalanceStore()
        balance.defaults.set(Data(#"{"2024":{"liquidAssets":"zwoelf"}}"#.utf8), forKey: BalanceSheetStore.storageKey)
        #expect(balance.store.usesOpeningValues(for: 2024))
        let found = try #require(check(balance, year: 2024))
        // The check used to name [2023, 2024] and to offer starting 2023 over too.
        #expect(found.kind == .balanceFiguresUnreadable(years: [2024]))
        #expect(found.action == .startOver(years: [2024]))
        let report = AnnualReportBuilder(
            year: 2024, bookings: [], assets: [], invoices: [], balanceStore: balance.store,
            identity: ReportIdentity(ownerName: "Test")
        ).build()
        #expect(report.openingBalance.storedYear == 2024 && report.balance.storedYear == 2024)
        #expect(ReportBlockBuilder.unreadableYearsText(report) == "2024")

        // A closed 2025 starts from 2024's year-end figures; a closed 2023,
        // which has none of its own, ends on 2024's opening values.
        #expect(try #require(check(balance, year: 2024, closedYears: [2025])).action == nil)
        #expect(try #require(check(balance, year: 2024, closedYears: [2023])).action == nil)
        #expect(try #require(check(balance, year: 2024, closedYears: [2022, 2026])).action == .startOver(years: [2024]))
    }

    @Test("not offered in a closed year, nor when the following year is closed")
    func notOffered() throws {
        let balance = seeded()
        #expect(try #require(check(balance, year: 2024, isClosed: true)).action == nil)
        #expect(try #require(check(balance, year: 2024, closedYears: [2024])).action == nil)
        #expect(try #require(check(balance, year: 2024, closedYears: [2025])).action == nil)
        #expect(try #require(check(balance, year: 2025, isClosed: true)).action == nil)

        // Nor when the stored value is damaged as a whole: no year can be told apart.
        let damaged = IsolatedBalanceStore()
        damaged.defaults.set(Data("not json".utf8), forKey: BalanceSheetStore.storageKey)
        #expect(try #require(check(damaged, year: 2024)).action == nil)
        #expect(damaged.store.startOver(2024) == nil)
    }
}
