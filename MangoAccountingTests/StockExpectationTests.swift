//
//  StockExpectationTests.swift
//  MangoAccountingTests
//
//  A stock of goods and materials, or goods taken for private use, that a
//  business does not have is only "not entered"; the report warns only
//  where one is expected. One click states "none", which the PDF prints.
//

import Foundation
import Testing
@testable import MangoAccounting

@Suite("Stock and own goods: expected or only not entered")
@MainActor
struct StockExpectationTests {

    @Test("books without goods expect no stock and get no stock check")
    func noGoods() {
        let report = TwoYearScenario().report(2026)
        #expect(!report.stockIsExpected && !report.openingStockIsExpected)
        #expect(!report.checks.contains { $0.id == "stockNotEntered" })
    }

    @Test("payments in a category marked 'Goods and materials' make the stock expected")
    func goodsPayments() throws {
        let scenario = TwoYearScenario()
        scenario.marks.set(.goodsAndMaterials, "Materialaufwand", true)
        let report = scenario.report(2025)
        #expect(report.stockIsExpected)
        let check = try #require(report.checks.first { $0.id == "stockNotEntered" })
        #expect(check.severity == .warning)
        #expect(check.action == .enterBalanceSheet)
        // A closed year is only told.
        let closed = scenario.report(2025, closedOn: ReportTestSupport.day(2026, 3, 1))
        #expect(closed.checks.first { $0.id == "stockNotEntered" }?.severity == .info)
        // Stating that none was left answers it.
        scenario.updateInputs(of: 2025) { $0.setLines([], for: .stock) }
        #expect(!scenario.report(2025).checks.contains { $0.id == "stockNotEntered" })
    }

    @Test("a stock at the start of the year makes the one at its end expected")
    func openingStock() {
        let scenario = TwoYearScenario.withStock()
        scenario.updateInputs(of: 2026) { $0.clearFigure(.stock) }
        let report = scenario.report(2026)
        #expect(report.stockIsExpected)
        #expect(report.checks.contains { $0.id == "stockNotEntered" })
        // The stock on 31 December 2025 is expected to have one on 1 January
        // only in a business that existed before.
        #expect(!scenario.report(2025).openingStockIsExpected)
    }

    @Test("a stock in an earlier year makes this year's expected, even when the year between has none entered at its end")
    func earlierStock() throws {
        let scenario = TwoYearScenario()
        // 2025 starts with a stock, and its stock on 31 December is not entered.
        scenario.updateInputs(of: 2025) {
            $0.setLines([BalanceSheetLine(name: "Papierlager", amount: 5_000)], for: .stock, opening: true)
        }
        #expect(scenario.report(2025).stockIsExpected)
        let report = scenario.report(2026)
        #expect(report.openingBalance.stock == nil)
        #expect(report.stockIsExpected)
        let check = try #require(report.checks.first { $0.id == "stockNotEntered" })
        #expect(check.severity == .warning)
        // The latest figure decides: none on 31 December 2025 says the goods are gone.
        scenario.updateInputs(of: 2025) { $0.setLines([], for: .stock) }
        #expect(!scenario.report(2026).stockIsExpected)
        #expect(!scenario.report(2026).checks.contains { $0.id == "stockNotEntered" })
    }

    @Test("goods taken for private use are expected only after a year that had them")
    func ownGoods() {
        let scenario = TwoYearScenario()
        #expect(!scenario.report(2026).ownGoodsUseIsExpected)
        scenario.updateInputs(of: 2025) {
            $0.setLines([BalanceSheetLine(name: "Brot und Gebäck", amount: 300)], for: .ownGoodsUse)
        }
        #expect(scenario.report(2026).ownGoodsUseIsExpected)
        scenario.updateInputs(of: 2025) { $0.setLines([], for: .ownGoodsUse) }
        #expect(!scenario.report(2026).ownGoodsUseIsExpected)
    }

    @Test("the PDF states an explicit none, and says nothing of a figure not entered")
    func explicitNone() {
        let scenario = TwoYearScenario()
        let plain = PrintedReport.paragraphs(scenario.report(2026))
        #expect(!plain.contains { $0.hasSuffix(": keine.") })

        scenario.updateInputs(of: 2026) {
            $0.setLines([], for: .stock)
            $0.setLines([], for: .ownGoodsUse)
        }
        let report = scenario.report(2026)
        #expect(report.ownGoodsUseFigure == .itemised([]))
        let paragraphs = PrintedReport.paragraphs(report)
        #expect(paragraphs.contains("Waren- und Materialvorräte per 31.12.2026: keine."))
        #expect(paragraphs.contains("Naturalbezüge aus dem eigenen Geschäft 2026: keine."))
        // Still no stock line or section: the business keeps no goods.
        #expect(!PrintedReport.rows(report).contains { $0.first == "Waren- und Materialvorräte" })
    }

    @Test("'Enter None' is offered for the stock and own goods only, and saves an empty list that is logged")
    func enterNone() {
        #expect(ReportBalanceInputsCard.offersNone(.stock) && ReportBalanceInputsCard.offersNone(.ownGoodsUse))
        #expect(!BalanceSheetList.allCases.contains { ![.stock, .ownGoodsUse].contains($0) && ReportBalanceInputsCard.offersNone($0) })

        final class Log { var changes: [ReportBalanceChange] = [] }
        let balance = IsolatedBalanceStore()
        let log = Log()
        let editor = ReportBalanceEditor(year: 2026, store: balance.store, isLocked: false) { log.changes.append($0) }
        #expect(editor.setLines([], for: .stock) == .saved)
        #expect(balance.store.inputs(for: 2026)?.figure(.stock) == .itemised([]))
        #expect(log.changes.count == 1)
    }

    @Test("'Enter None' is taken back, and says so, when the change log cannot record it")
    func enterNoneNotLogged() {
        let balance = IsolatedBalanceStore()
        let target = BalanceListTarget(list: .ownGoodsUse, opening: false)

        let refused = ReportBalanceEditor(year: 2026, store: balance.store, isLocked: false, recordingTo: { _ in false })
        #expect(ReportBalanceInputsCard.enterNone(target, editor: refused) != nil)
        #expect(refused.figure(.ownGoodsUse) == .notEntered)

        let logged = ReportBalanceEditor(year: 2026, store: balance.store, isLocked: false)
        #expect(ReportBalanceInputsCard.enterNone(target, editor: logged) == nil)
        #expect(logged.figure(.ownGoodsUse) == .itemised([]))
    }
}
