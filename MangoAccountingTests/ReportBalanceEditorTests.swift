//
//  ReportBalanceEditorTests.swift
//  MangoAccountingTests
//
//  The balance-sheet figures typed in on the Annual Report tab: a closed
//  year's figures cannot change, and every committed change of an open year
//  reaches the change log with the value before and after.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

@Suite("Balance-sheet figures: editing and the change log")
struct ReportBalanceEditorTests {

    /// Collects what an editor hands to the change log.
    private final class LogRecorder {
        var changes: [ReportBalanceChange] = []
    }

    private func editor(
        _ balance: IsolatedBalanceStore, year: Int = 2026, locked: Bool = false, recorder: LogRecorder
    ) -> ReportBalanceEditor {
        ReportBalanceEditor(year: year, store: balance.store, isLocked: locked) { recorder.changes.append($0) }
    }

    @Test("a closed year's figures and its private-difference choice cannot change")
    func closedYearIsReadOnly() {
        let balance = IsolatedBalanceStore()
        let stored = BalanceSheetInputs(liquidAssets: 12_605, liabilities: 25_000, payables: 400, otherReceivables: 250)
        balance.store.set(stored, for: 2025)
        let recorder = LogRecorder()
        let closed = editor(balance, year: 2025, locked: true, recorder: recorder)

        for field in ReportBalanceField.allCases {
            #expect(!closed.set(field, to: 1), "\(field) changed in a closed year")
        }
        #expect(!closed.setTreatsDifferenceAsPrivate(true))
        #expect(balance.store.inputs(for: 2025) == stored)
        #expect(recorder.changes.isEmpty)
    }

    @Test("a figure is stored as typed and logged once, when the edit is committed")
    func figureLoggedOnCommit() throws {
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(liquidAssets: 12_605), for: 2026)
        let recorder = LogRecorder()
        let open = editor(balance, recorder: recorder)

        // Typing "12700" stores each step; nothing is logged yet.
        for value in [1.0, 12.0, 127.0, 1_270.0, 12_700.0] {
            #expect(open.set(.liquidAssets, to: value))
        }
        #expect(balance.store.inputs(for: 2026)?.liquidAssets == 12_700)
        #expect(recorder.changes.isEmpty)

        open.commit(.liquidAssets, from: 12_605)
        let change = try #require(recorder.changes.first)
        #expect(recorder.changes.count == 1)
        #expect(change.year == 2026)
        #expect(change.changedKeys == ["liquidAssets"])
        #expect(change.summary == "Bilanzwerte 2026")
        #expect(change.details == #"{"changes":{"liquidAssets":{"new":12700,"old":12605}}}"#)
    }

    @Test("an edit that ends where it started, or a cleared field, is logged as such")
    func noChangeNoLog() throws {
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(payables: 400), for: 2026)
        let recorder = LogRecorder()
        let open = editor(balance, recorder: recorder)

        open.set(.payables, to: 4)
        open.set(.payables, to: 400)
        open.commit(.payables, from: 400)
        #expect(recorder.changes.isEmpty, "typing the same figure again is no change")

        open.set(.payables, to: nil)
        open.commit(.payables, from: 400)
        let change = try #require(recorder.changes.first)
        #expect(change.details == #"{"changes":{"payables":{"new":null,"old":400}}}"#)
        #expect(balance.store.inputs(for: 2026) == nil, "the last figure gone, the year's entry is removed")
    }

    @Test("showing the difference as private is stored and logged at once, both ways")
    func differenceChoiceLogged() {
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(liquidAssets: 5_000), for: 2026)
        let recorder = LogRecorder()
        let open = editor(balance, recorder: recorder)

        #expect(open.setTreatsDifferenceAsPrivate(true))
        #expect(balance.store.inputs(for: 2026)?.treatDifferenceAsPrivate == true)
        #expect(open.setTreatsDifferenceAsPrivate(true), "setting it again is no change")
        #expect(open.setTreatsDifferenceAsPrivate(false))

        #expect(recorder.changes.map(\.details) == [
            #"{"changes":{"treatDifferenceAsPrivate":{"new":true,"old":false}}}"#,
            #"{"changes":{"treatDifferenceAsPrivate":{"new":false,"old":true}}}"#,
        ])
    }

    @Test("each year keeps its own figures")
    func yearsApart() {
        let balance = IsolatedBalanceStore()
        let recorder = LogRecorder()
        editor(balance, year: 2025, recorder: recorder).set(.openingLiquidAssets, to: 3_000)
        editor(balance, year: 2026, recorder: recorder).set(.liquidAssets, to: 7_000)
        #expect(balance.store.inputs(for: 2025) == BalanceSheetInputs(openingLiquidAssets: 3_000))
        #expect(balance.store.inputs(for: 2026) == BalanceSheetInputs(liquidAssets: 7_000))
    }

    @Test("in the app, a committed change becomes an update of the fiscal year in the change log")
    @MainActor
    func changeLogEntry() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        let balance = IsolatedBalanceStore()
        let open = ReportBalanceEditor.logging(year: 2026, store: balance.store, isLocked: false, context: context)

        open.set(.liabilities, to: 8_000)
        open.commit(.liabilities, from: nil)
        open.setTreatsDifferenceAsPrivate(true)

        let events = AuditTrail.allEvents(in: context).filter { $0.auditEntityKind == .fiscalYear }
        #expect(events.count == 2)
        for event in events {
            #expect(event.auditAction == .update)
            #expect(event.reference == "2026")
            #expect(event.entityID == "2026")
            #expect(event.summary == "Bilanzwerte 2026")
        }
        let changes = events.flatMap(\.fieldChanges)
        #expect(changes.contains(AuditFieldChange(key: "liabilities", oldValue: nil, newValue: "8000")))
        #expect(changes.contains(AuditFieldChange(key: "treatDifferenceAsPrivate", oldValue: "false", newValue: "true")))
    }

    @Test("a closed year's editor writes nothing to the change log either")
    @MainActor
    func closedYearLogsNothing() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        let balance = IsolatedBalanceStore()
        let closed = ReportBalanceEditor.logging(year: 2025, store: balance.store, isLocked: true, context: context)

        closed.set(.liquidAssets, to: 1)
        closed.setTreatsDifferenceAsPrivate(true)
        #expect(balance.store.inputs(for: 2025) == nil)
        #expect(AuditTrail.allEvents(in: context).filter { $0.auditEntityKind == .fiscalYear }.isEmpty)
    }
}
