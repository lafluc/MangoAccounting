//
//  YearEndListTests.swift
//  MangoAccountingTests
//
//  The year-end lists behind the balance-sheet figures (bank and cash,
//  receivables not invoiced in the app, unpaid supplier invoices, loans):
//  how they are stored next to the totals written before they existed, how
//  the sheet's draft turns typed text into lines, how the annual report ties
//  each list to its balance-sheet line, and that the dashboard and the report
//  compute the same threshold revenue.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

// MARK: - Storage

@Suite("Year-end lists: storage")
struct YearEndListStorageTests {

    @Test("a total written before the lists existed reads as not itemised and is written back unchanged")
    func legacyTotals() throws {
        let legacy = Data(#"{"2025":{"liquidAssets":12605,"otherReceivables":250}}"#.utf8)
        let stored = try #require(BalanceSheetStore.decode(legacy)["2025"])
        #expect(stored.figure(.liquidAssets) == .notItemised(12_605))
        #expect(stored.figure(.otherReceivables) == .notItemised(250))
        #expect(stored.figure(.payables) == .notEntered)
        #expect(stored.lines.isEmpty)
        let written = try #require(BalanceSheetStore.encode(["2025": stored]))
        #expect(String(data: written, encoding: .utf8) == #"{"2025":{"liquidAssets":12605,"otherReceivables":250}}"#)
    }

    @Test("a total of zero written before the lists existed reads as an empty list and is written back unchanged")
    func legacyZero() throws {
        let legacy = Data(#"{"2025":{"openingPayables":0,"payables":0}}"#.utf8)
        let stored = try #require(BalanceSheetStore.decode(legacy)["2025"])
        #expect(stored.figure(.payables) == .itemised([]))
        #expect(stored.figure(.payables, opening: true) == .itemised([]))
        #expect(stored.payables == 0)
        #expect(stored.lines.isEmpty)
        let written = try #require(BalanceSheetStore.encode(["2025": stored]))
        #expect(String(data: written, encoding: .utf8) == #"{"2025":{"openingPayables":0,"payables":0}}"#)
    }

    @Test("lines set the figure to their sum, rounded to the rappen and tidied")
    func linesSetTheTotal() {
        var inputs = BalanceSheetInputs(liquidAssets: 999)
        inputs.setLines([
            BalanceSheetLine(name: "  UBS ", note: " CH93 ", amount: 1_000.004, kind: .workInProgress),
            BalanceSheetLine(name: "Kasse", amount: 20.506),
        ], for: .liquidAssets)
        #expect(inputs.liquidAssets == 1_020.51)
        let lines = inputs.figure(.liquidAssets).lines
        #expect(lines.map(\.name) == ["UBS", "Kasse"])
        #expect(lines.map(\.note) == ["CH93", ""])
        #expect(lines.map(\.amount) == [1_000, 20.51])
        #expect(lines.map(\.kind) == [nil, nil], "only receivables have a kind")

        inputs.setLines([BalanceSheetLine(name: "Kunde", amount: 10)], for: .otherReceivables)
        #expect(inputs.figure(.otherReceivables).lines.first?.kind == .customer, "a receivable without a kind is a customer's")
    }

    @Test("an older build reads the totals; a total that disagrees with its lines is corrected on reading")
    func totalsFollowTheLines() throws {
        var inputs = BalanceSheetInputs()
        inputs.setLines([BalanceSheetLine(name: "Bankkredit", amount: 8_000)], for: .liabilities, opening: true)
        let written = try #require(BalanceSheetStore.encode(["2026": inputs]))
        let object = try #require(JSONSerialization.jsonObject(with: written) as? [String: [String: Any]])
        #expect(object["2026"]?["openingLiabilities"] as? Double == 8_000, "the total is stored for readers without lists")

        let edited = Data(#"{"2026":{"payables":999,"lines":{"payables":[{"name":"Swisscom","amount":150}],"unknown":[]}}}"#.utf8)
        let read = try #require(BalanceSheetStore.decode(edited)["2026"])
        #expect(read.payables == 150)
        #expect(read.figure(.payables).lines.map(\.name) == ["Swisscom"])
        #expect(Set(read.lines.keys) == ["payables"], "a list of an unknown figure is dropped")
    }

    @Test("a line of a kind this version does not know counts as a customer receivable")
    func unknownKind() throws {
        let data = Data(#"{"2026":{"lines":{"otherReceivables":[{"name":"X","amount":10,"kind":"future"}]}}}"#.utf8)
        let read = try #require(BalanceSheetStore.decode(data)["2026"])
        #expect(read.figure(.otherReceivables).lines.first?.kind == .customer)
        #expect(read.receivables() == ReceivableTotals(customer: 10))
    }

    @Test("an empty list is an entry (there are none), unlike a figure not entered")
    func emptyListIsAnEntry() {
        var inputs = BalanceSheetInputs()
        inputs.setLines([], for: .payables)
        #expect(inputs.figure(.payables) == .itemised([]))
        #expect(inputs.figure(.payables).total == 0)
        #expect(!inputs.isEmpty)
        #expect(inputs.hasClosingValues)
        inputs.clearFigure(.payables)
        #expect(inputs.figure(.payables) == .notEntered)
        #expect(inputs.isEmpty)
    }

    @Test("the receivables list splits by kind; a total that is not itemised counts as customer receivables")
    func receivableKinds() {
        #expect(ReceivableTotals(.notItemised(250)) == ReceivableTotals(customer: 250))
        #expect(ReceivableTotals(.notEntered) == ReceivableTotals())
        let totals = ReceivableTotals(.itemised([
            BalanceSheetLine(name: "A", amount: 100, kind: .customer),
            BalanceSheetLine(name: "B", amount: 40, kind: .workInProgress),
            BalanceSheetLine(name: "C", amount: 3_000, kind: .other),
            BalanceSheetLine(name: "D", amount: 1, kind: nil),
        ]))
        #expect(totals == ReceivableTotals(customer: 101, workInProgress: 40, other: 3_000))
        #expect(totals.revenueRelevant == 141)
        #expect(BalanceSheetFigure.notItemised(250).receivables(of: .workInProgress) == .itemised([]))
    }

    @Test("31 December of a year is its own year-end figures, or else the next year's opening values")
    func figuresOnDecember31() {
        let balance = IsolatedBalanceStore()
        var next = BalanceSheetInputs()
        next.setLines([BalanceSheetLine(name: "Kunde", amount: 700)], for: .otherReceivables, opening: true)
        balance.store.set(next, for: 2026)
        let fromOpening = balance.store.figuresOnDecember31(of: 2025)
        #expect(fromOpening.opening)
        #expect(fromOpening.inputs.receivables(opening: true).customer == 700)

        balance.store.set(BalanceSheetInputs(liquidAssets: 10), for: 2025)
        let own = balance.store.figuresOnDecember31(of: 2025)
        #expect(!own.opening)
        #expect(own.inputs.liquidAssets == 10)
    }

    @Test("a list that cannot be read keeps its stored total, and the other lists stay")
    func unreadableList() throws {
        let stored = Data(#"{"2026":{"liquidAssets":500,"payables":150,"lines":{"liquidAssets":[{"name":"UBS","amount":"500"}],"payables":[{"name":"Swisscom","amount":150}]}}}"#.utf8)
        let read = try #require(BalanceSheetStore.decode(stored)["2026"])
        #expect(read.figure(.liquidAssets) == .notItemised(500))
        #expect(read.figure(.payables).lines.map(\.name) == ["Swisscom"])
        #expect(read.payables == 150)
    }
}
