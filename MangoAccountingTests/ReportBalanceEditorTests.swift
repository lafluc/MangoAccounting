//
//  ReportBalanceEditorTests.swift
//  MangoAccountingTests
//
//  The year-end lists entered on the Annual Report tab: a closed year's lists
//  cannot change, and every saved change of an open year reaches the change
//  log with the figure and the lines before and after.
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

    private let bank = BalanceSheetLine(name: "UBS Geschäftskonto", note: "CH93 0076 2011 6238 5295 7", amount: 12_500)
    private let cash = BalanceSheetLine(name: "Kasse", amount: 105)

    @Test("a closed year's lists and its private-difference choice cannot change")
    func closedYearIsReadOnly() {
        let balance = IsolatedBalanceStore()
        let stored = BalanceSheetInputs(liquidAssets: 12_605, liabilities: 25_000, payables: 400, otherReceivables: 250)
        balance.store.set(stored, for: 2025)
        let recorder = LogRecorder()
        let closed = editor(balance, year: 2025, locked: true, recorder: recorder)

        for list in BalanceSheetList.allCases {
            for opening in [false, true] {
                #expect(closed.setLines([cash], for: list, opening: opening) == .refused, "\(list) changed in a closed year")
                #expect(closed.clearFigure(list, opening: opening) == .refused, "\(list) cleared in a closed year")
            }
        }
        #expect(closed.setTreatsDifferenceAsPrivate(true) == .refused)
        #expect(balance.store.inputs(for: 2025) == stored)
        #expect(recorder.changes.isEmpty)
    }

    @Test("itemising a total with the same sum logs the new list, not a new figure")
    func itemisingKeepsTheFigure() throws {
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(liquidAssets: 12_605), for: 2026)
        let recorder = LogRecorder()
        let open = editor(balance, recorder: recorder)

        #expect(open.setLines([bank, cash], for: .liquidAssets) == .saved)
        let stored = try #require(balance.store.inputs(for: 2026))
        #expect(stored.figure(.liquidAssets) == .itemised([bank, cash]))
        #expect(stored.liquidAssets == 12_605)

        let change = try #require(recorder.changes.first)
        #expect(recorder.changes.count == 1)
        #expect(change.year == 2026)
        #expect(change.changedKeys == ["liquidAssetsLines"])
        #expect(change.summary == "Bilanzwerte 2026")
        #expect(change.details == #"{"changes":{"liquidAssetsLines":{"new":"UBS Geschäftskonto (CH93 0076 2011 6238 5295 7): 12500.00; Kasse: 105.00","old":null}}}"#)
    }

    @Test("a changed amount logs the figure and the lines before and after")
    func changedAmountLogged() throws {
        let balance = IsolatedBalanceStore()
        let recorder = LogRecorder()
        let open = editor(balance, recorder: recorder)
        open.setLines([bank, cash], for: .liquidAssets)

        var counted = cash
        counted.amount = 205
        #expect(open.setLines([bank, counted], for: .liquidAssets) == .saved)
        #expect(balance.store.inputs(for: 2026)?.liquidAssets == 12_705)

        let change = try #require(recorder.changes.last)
        #expect(recorder.changes.count == 2)
        #expect(change.changedKeys == ["liquidAssets", "liquidAssetsLines"])
        #expect(change.details == #"{"changes":{"liquidAssets":{"new":12705,"old":12605},"liquidAssetsLines":{"new":"UBS Geschäftskonto (CH93 0076 2011 6238 5295 7): 12500.00; Kasse: 205.00","old":"UBS Geschäftskonto (CH93 0076 2011 6238 5295 7): 12500.00; Kasse: 105.00"}}}"#)
    }

    @Test("saving the same list again is no change and is not logged")
    func sameListNotLogged() {
        let balance = IsolatedBalanceStore()
        let recorder = LogRecorder()
        let open = editor(balance, recorder: recorder)
        open.setLines([bank], for: .liquidAssets)
        #expect(open.setLines([bank], for: .liquidAssets) == .saved)
        #expect(recorder.changes.count == 1)
    }

    @Test("an empty list says there are none (CHF 0); deleting the list makes the figure not entered again")
    func emptyListAndDeletedList() throws {
        let balance = IsolatedBalanceStore()
        let recorder = LogRecorder()
        let open = editor(balance, recorder: recorder)

        #expect(open.setLines([], for: .payables) == .saved)
        #expect(balance.store.inputs(for: 2026)?.figure(.payables) == .itemised([]))
        #expect(balance.store.inputs(for: 2026)?.payables == 0)
        #expect(recorder.changes.last?.details == #"{"changes":{"payables":{"new":0,"old":null},"payablesLines":{"new":"keine","old":null}}}"#)

        #expect(open.clearFigure(.payables) == .saved)
        #expect(balance.store.inputs(for: 2026) == nil, "the last figure gone, the year's entry is removed")
        #expect(recorder.changes.last?.details == #"{"changes":{"payables":{"new":null,"old":0},"payablesLines":{"new":null,"old":"keine"}}}"#)
        #expect(recorder.changes.count == 2)
    }

    @Test("receivable lines keep their kind in the store and the log; other lists carry none")
    func kinds() throws {
        let balance = IsolatedBalanceStore()
        let recorder = LogRecorder()
        let open = editor(balance, recorder: recorder)

        open.setLines([
            BalanceSheetLine(name: "Hotel Alpenblick", note: "Rechnung 2026-03", amount: 1_200, kind: .customer),
            BalanceSheetLine(name: "Website Bäckerei", amount: 800, kind: .workInProgress),
            BalanceSheetLine(name: "Mietkaution", amount: 3_000, kind: .other),
        ], for: .otherReceivables)
        open.setLines([BalanceSheetLine(name: "Kasse", amount: 50, kind: .other)], for: .liquidAssets)

        let stored = try #require(balance.store.inputs(for: 2026))
        #expect(stored.receivables() == ReceivableTotals(customer: 1_200, workInProgress: 800, other: 3_000))
        #expect(stored.otherReceivables == 5_000)
        #expect(stored.figure(.liquidAssets).lines.map(\.kind) == [nil])
        let receivables = try #require(recorder.changes.first?.details)
        #expect(receivables.contains("Hotel Alpenblick (Rechnung 2026-03) [Kundenguthaben]: 1200.00"))
        #expect(receivables.contains("Website Bäckerei [Angefangene Arbeiten]: 800.00"))
        #expect(receivables.contains("Mietkaution [Übrige Forderungen]: 3000.00"))
    }

    @Test("showing the difference as private is stored and logged at once, both ways")
    func differenceChoiceLogged() {
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(liquidAssets: 5_000), for: 2026)
        let recorder = LogRecorder()
        let open = editor(balance, recorder: recorder)

        #expect(open.setTreatsDifferenceAsPrivate(true) == .saved)
        #expect(balance.store.inputs(for: 2026)?.treatDifferenceAsPrivate == true)
        #expect(open.setTreatsDifferenceAsPrivate(true) == .saved, "setting it again is no change")
        #expect(open.setTreatsDifferenceAsPrivate(false) == .saved)

        #expect(recorder.changes.map(\.details) == [
            #"{"changes":{"treatDifferenceAsPrivate":{"new":true,"old":false}}}"#,
            #"{"changes":{"treatDifferenceAsPrivate":{"new":false,"old":true}}}"#,
        ])
    }

    @Test("each year keeps its own lists, and opening lists stay apart from year-end lists")
    func yearsApart() throws {
        let balance = IsolatedBalanceStore()
        let recorder = LogRecorder()
        editor(balance, year: 2025, recorder: recorder).setLines([cash], for: .liquidAssets, opening: true)
        editor(balance, year: 2026, recorder: recorder).setLines([bank], for: .liquidAssets)

        let first = try #require(balance.store.inputs(for: 2025))
        #expect(first.figure(.liquidAssets, opening: true) == .itemised([cash]))
        #expect(first.openingLiquidAssets == 105)
        #expect(first.figure(.liquidAssets) == .notEntered)
        #expect(balance.store.inputs(for: 2026)?.figure(.liquidAssets) == .itemised([bank]))
        #expect(recorder.changes.map(\.changedKeys) == [
            ["openingLiquidAssets", "openingLiquidAssetsLines"], ["liquidAssets", "liquidAssetsLines"],
        ])
    }

    @Test("every key the editor logs for a list has a label in the change log")
    func listKeysHaveLabels() {
        let keys = Set(ReportBalanceField.allCases.map(\.linesKey))
        // Five year-end lists on two dates, and the goods taken for private use.
        #expect(keys.count == 11)
        #expect(keys.isSubset(of: AuditField.knownKeys), "\(keys.subtracting(AuditField.knownKeys))")
        #expect(AuditField.germanLabel(for: "payablesLines") == "Aufstellung unbezahlte Lieferantenrechnungen")
    }

    @Test("in the app, a saved list becomes an update of the fiscal year in the change log")
    @MainActor
    func changeLogEntry() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        let balance = IsolatedBalanceStore()
        let open = ReportBalanceEditor.logging(year: 2026, store: balance.store, isLocked: false, context: context)

        open.setLines([BalanceSheetLine(name: "Bankkredit", amount: 8_000)], for: .liabilities)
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
        #expect(changes.contains(AuditFieldChange(key: "liabilitiesLines", oldValue: nil, newValue: "Bankkredit: 8000.00")))
        #expect(changes.contains(AuditFieldChange(key: "treatDifferenceAsPrivate", oldValue: "false", newValue: "true")))
    }

    @Test("a closed year's editor writes nothing to the change log either")
    @MainActor
    func closedYearLogsNothing() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        let balance = IsolatedBalanceStore()
        let closed = ReportBalanceEditor.logging(year: 2025, store: balance.store, isLocked: true, context: context)

        closed.setLines([cash], for: .liquidAssets)
        closed.clearFigure(.payables)
        closed.setTreatsDifferenceAsPrivate(true)
        #expect(balance.store.inputs(for: 2025) == nil)
        #expect(AuditTrail.allEvents(in: context).filter { $0.auditEntityKind == .fiscalYear }.isEmpty)
    }
}
