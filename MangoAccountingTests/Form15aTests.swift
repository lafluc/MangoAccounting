//
//  Form15aTests.swift
//  MangoAccountingTests
//
//  The figures of ESTV Form 15a that the bookings cannot show: the stock of
//  goods and materials (Ziffer 2 a and d), the goods taken for private use
//  (Ziffer 1 b), and how the report treats VAT. The tie-out tests work Form
//  15a out from the scenario's raw figures and compare it with the report.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

// MARK: - Shared data

/// The printed report's texts, for assertions.
@MainActor
enum PrintedReport {
    static func rows(_ report: AnnualReport) -> [[String]] {
        ReportBlockBuilder(report: report, includesJournal: false).build().blocks.compactMap { block -> [String]? in
            if case .row(let row, _) = block.content { return row.cells.map(\.text) }
            return nil
        }
    }

    static func paragraphs(_ report: AnnualReport) -> [String] {
        ReportBlockBuilder(report: report, includesJournal: false).build().blocks.compactMap { block -> String? in
            if case .paragraph(let paragraph) = block.content { return paragraph.text }
            return nil
        }
    }

    static func sectionTitles(_ report: AnnualReport) -> [String] {
        ReportBlockBuilder(report: report, includesJournal: false).build().blocks.compactMap { block -> String? in
            if case .sectionTitle(_, let title, _) = block.content { return title }
            return nil
        }
    }

    static func subheadings(_ report: AnnualReport) -> [String] {
        ReportBlockBuilder(report: report, includesJournal: false).build().blocks.compactMap { block -> String? in
            if case .subheading(let text) = block.content { return text }
            return nil
        }
    }
}

extension TwoYearScenario {

    static let stockAtEnd2025 = BalanceSheetLine(name: "Fotodrucke A3", note: "40 Stück à 30.00", amount: 1_200)
    static let stockAtEnd2026 = BalanceSheetLine(name: "Fotodrucke A3", note: "30 Stück à 30.00", amount: 900)

    /// The scenario with a stock of photo prints: 1'200 on 31.12.2025 and
    /// 900 on 31.12.2026. None on 1.1.2025, the first year kept in the app.
    static func withStock() -> TwoYearScenario {
        let scenario = TwoYearScenario()
        scenario.updateInputs(of: 2025) { $0.setLines([stockAtEnd2025], for: .stock) }
        scenario.updateInputs(of: 2026) { $0.setLines([stockAtEnd2026], for: .stock) }
        return scenario
    }

    /// Goods taken for private use in 2026: 600 in two lines.
    func addOwnGoodsUse2026() {
        updateInputs(of: 2026) {
            $0.setLines([
                BalanceSheetLine(name: "Fotodrucke für zu Hause", note: "10 Stück", amount: 450),
                BalanceSheetLine(name: "Rahmen", amount: 150),
            ], for: .ownGoodsUse)
        }
    }

    /// The scenario's bookings as the app stores them, for the dashboard.
    func storedBookings(in context: NSManagedObjectContext) -> [TransactionItem] {
        bookings.map { booking in
            let item = TransactionItem(context: context)
            item.id = UUID()
            item.kind = booking.kind
            item.amount = booking.amount
            item.date = booking.date
            item.category = booking.category
            return item
        }
    }
}

/// Collects what an editor hands to the change log.
private final class ChangeRecorder {
    var changes: [ReportBalanceChange] = []
}

// MARK: - The stored figures

@Suite("Form 15a: stock and own goods in the stored figures")
struct Form15aStoredFigureTests {

    @Test("the stock is a year-end list with opening values; the own goods are a list of the whole year")
    func lists() {
        #expect(BalanceSheetList.yearEndLists == [.liquidAssets, .otherReceivables, .stock, .payables, .liabilities])
        #expect(BalanceSheetList.stock.key(opening: true) == "openingStock")
        #expect(BalanceSheetList.ownGoodsUse.key(opening: true) == "ownGoodsUse")
        #expect(BalanceSheetList.ownGoodsUse.openings == [false])
        #expect(!BalanceSheetList.stock.hasKinds && !BalanceSheetList.ownGoodsUse.hasKinds)
    }

    @Test("both are stored with their lines and read back; a year without them is stored as before")
    func roundTrip() throws {
        var inputs = BalanceSheetInputs(liquidAssets: 100)
        let plain = try #require(BalanceSheetStore.encode(["2026": inputs]))
        #expect(String(decoding: plain, as: UTF8.self) == #"{"2026":{"liquidAssets":100}}"#)

        inputs.setLines([TwoYearScenario.stockAtEnd2026], for: .stock)
        inputs.setLines([BalanceSheetLine(name: "Rahmen", amount: 150)], for: .ownGoodsUse)
        inputs.setLines([], for: .stock, opening: true)
        let data = try #require(BalanceSheetStore.encode(["2026": inputs]))
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains(#""stock":900"#) && text.contains(#""openingStock":0"#))
        #expect(text.contains(#""ownGoodsUse":150"#))
        let read = try #require(BalanceSheetStore.decode(data)["2026"])
        #expect(read == inputs)
        #expect(read.figure(.stock) == .itemised([TwoYearScenario.stockAtEnd2026]))
        #expect(read.figure(.stock, opening: true) == .itemised([]))
    }

    @Test("the stock is a 31 December figure; the own goods are not, but keep the year")
    func closingValues() {
        #expect(BalanceSheetInputs(stock: 0).hasClosingValues)
        let ownGoodsOnly = BalanceSheetInputs(ownGoodsUse: 600)
        #expect(!ownGoodsOnly.hasClosingValues)
        #expect(!ownGoodsOnly.isEmpty)

        let balance = IsolatedBalanceStore()
        balance.store.set(ownGoodsOnly, for: 2025)
        #expect(balance.store.inputs(for: 2025)?.ownGoodsUse == 600)
        // 2025 has no year-end figure, so 2026 starts from its own opening values …
        #expect(balance.store.usesOpeningValues(for: 2026))
        // … until 2025 has a stock on 31 December.
        balance.store.set(BalanceSheetInputs(stock: 1_200, ownGoodsUse: 600), for: 2025)
        #expect(!balance.store.usesOpeningValues(for: 2026))
    }
}

// MARK: - Editing and the change log

@Suite("Form 15a: editing the stock and the own goods")
struct Form15aEditorTests {

    private func editor(_ balance: IsolatedBalanceStore, locked: Bool = false, _ recorder: ChangeRecorder) -> ReportBalanceEditor {
        ReportBalanceEditor(year: 2026, store: balance.store, isLocked: locked) { recorder.changes.append($0) }
    }

    @Test("a saved stock list is stored and logged as a balance-sheet change, with its lines")
    func stockIsLogged() throws {
        let balance = IsolatedBalanceStore()
        let recorder = ChangeRecorder()
        #expect(editor(balance, recorder).setLines([TwoYearScenario.stockAtEnd2026], for: .stock) == .saved)
        #expect(editor(balance, recorder).setLines([TwoYearScenario.stockAtEnd2025], for: .stock, opening: true) == .saved)

        #expect(balance.store.inputs(for: 2026)?.stock == 900)
        #expect(balance.store.inputs(for: 2026)?.openingStock == 1_200)
        #expect(recorder.changes.map(\.changedKeys) == [["stock", "stockLines"], ["openingStock", "openingStockLines"]])
        #expect(recorder.changes.map(\.summary) == ["Bilanzwerte 2026", "Bilanzwerte 2026"])
        let details = try #require(recorder.changes.first?.details)
        #expect(details.contains("Fotodrucke A3 (30 Stück à 30.00): 900.00"))
    }

    @Test("a saved own-goods list is logged as “Naturalbezüge <year>”")
    func ownGoodsAreLogged() {
        let balance = IsolatedBalanceStore()
        let recorder = ChangeRecorder()
        #expect(editor(balance, recorder).setLines([BalanceSheetLine(name: "Rahmen", amount: 150)], for: .ownGoodsUse) == .saved)
        #expect(editor(balance, recorder).clearFigure(.ownGoodsUse) == .saved)
        #expect(recorder.changes.map(\.changedKeys) == [["ownGoodsUse", "ownGoodsUseLines"], ["ownGoodsUse", "ownGoodsUseLines"]])
        #expect(recorder.changes.map(\.summary) == ["Naturalbezüge 2026", "Naturalbezüge 2026"])
        #expect(balance.store.inputs(for: 2026) == nil)
    }

    @Test("a closed year's stock and own goods cannot change, and nothing is logged")
    func closedYear() {
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(stock: 900), for: 2026)
        let recorder = ChangeRecorder()
        let closed = editor(balance, locked: true, recorder)
        #expect(closed.setLines([], for: .stock) == .refused)
        #expect(closed.setLines([BalanceSheetLine(name: "Rahmen", amount: 150)], for: .ownGoodsUse) == .refused)
        #expect(closed.clearFigure(.stock, opening: true) == .refused)
        #expect(balance.store.inputs(for: 2026) == BalanceSheetInputs(stock: 900))
        #expect(recorder.changes.isEmpty)
    }

    @Test("every new change-log key has a label")
    func labels() {
        for key in ["stock", "openingStock", "ownGoodsUse", "stockLines", "openingStockLines", "ownGoodsUseLines"] {
            #expect(AuditField.knownKeys.contains(key), "\(key)")
        }
        #expect(AuditField.germanLabel(for: "ownGoodsUse") == "Naturalbezüge aus dem eigenen Geschäft")
        #expect(AuditField.germanLabel(for: "stockLines") == "Aufstellung Waren- und Materialvorräte")
    }
}

// MARK: - The stock in the report

@Suite("Form 15a: the stock of goods and materials in the annual report")
@MainActor
struct StockReportTests {

    @Test("the stock change is part of the expenses: start minus end")
    func stockChange() throws {
        let scenario = TwoYearScenario.withStock()
        let report = scenario.report(2026)
        // 1'200 on 1 January, 900 on 31 December: 300 more expense.
        #expect(report.current.stockChange == 300)
        #expect(report.current.totalExpenses == 12_070 + 300)
        #expect(report.current.result == 34_830 - 300)
        // 2025 starts without stock: the stock bought then lowers its expenses.
        let previous = try #require(report.previous)
        #expect(previous.stockChange == -1_200)
        #expect(previous.result == 13_325 + 1_200)

        let line = try #require(report.expenseLines.first { $0.kind == .stockChange })
        #expect(line.amount == 300 && line.previousAmount == -1_200)
        #expect(report.expenseLines.firstIndex { $0.kind == .stockChange }
            == report.expenseLines.firstIndex { $0.kind == .payablesChange }.map { $0 - 1 })
    }

    @Test("the stock is a current asset, so assets and equity grow by it")
    func balanceSheet() {
        let report = TwoYearScenario.withStock().report(2026)
        #expect(report.balance.stock == 900)
        #expect(report.openingBalance.stock == 1_200)
        #expect(report.balance.totalAssets == 58_745 + 900)
        #expect(report.balance.equity == 38_595 + 900)
        #expect(report.openingBalance.equity == 13_705 + 1_200)
        #expect(report.balance.totalAssets == report.balance.totalLiabilitiesAndEquity)
        #expect(report.yearEndLists.stock == .itemised([TwoYearScenario.stockAtEnd2026]))
    }

    @Test("the PDF shows the stock on the balance sheet, its change and its list")
    func printed() throws {
        let report = TwoYearScenario.withStock().report(2026)
        let rows = PrintedReport.rows(report)
        #expect(rows.contains(["Waren- und Materialvorräte", "900.00", "1’200.00"]))
        #expect(rows.contains([
            "Bestandesänderung Waren- und Materialvorräte (Anfangs- minus Endbestand)",
            "300.00", SwissFormat.amount(-1_200),
        ]))
        #expect(rows.contains(["Fotodrucke A3", "900.00"]))
        #expect(rows.contains(["Total Waren- und Materialvorräte", "900.00"]))
        #expect(PrintedReport.sectionTitles(report).contains("Vorräte, Guthaben und Schulden"))

        let paragraphs = PrintedReport.paragraphs(report)
        #expect(paragraphs.contains { $0.contains("der angefangenen Arbeiten, der Waren- und Materialvorräte und der unbezahlten") })
        #expect(paragraphs.contains { $0.hasPrefix("Die Bestandesänderung der Waren- und Materialvorräte (Abschnitt 6) gehört zum Waren- und Materialaufwand") })
        #expect(paragraphs.contains { $0.contains("Flüssige Mittel, Waren- und Materialvorräte, unbezahlte Lieferantenrechnungen und Darlehen") })
    }

    @Test("a stock at the start without one at the end is flagged and counts as used up")
    func stockMissingAtTheEnd() throws {
        let scenario = TwoYearScenario.withStock()
        scenario.updateInputs(of: 2026) { $0.clearFigure(.stock) }
        let report = scenario.report(2026)
        #expect(report.current.stockChange == 1_200)
        let check = try #require(report.checks.first { $0.id == "stockNotEntered" })
        #expect(check.severity == .warning && check.action == .enterBalanceSheet)
        #expect(PrintedReport.rows(report).contains(["Waren- und Materialvorräte", "nicht erfasst", "1’200.00"]))
        #expect(PrintedReport.paragraphs(report).contains("«nicht erfasst»: Wert nicht eingegeben, mit 0 gerechnet."))
    }

    @Test("a stock at the end without one at the start is noted when the business existed before")
    func stockMissingAtTheStart() throws {
        let scenario = TwoYearScenario()
        scenario.updateInputs(of: 2026) { $0.setLines([TwoYearScenario.stockAtEnd2026], for: .stock) }
        let report = scenario.report(2026)
        #expect(report.current.stockChange == -900)
        let check = try #require(report.checks.first { $0.id == "openingStockNotEntered" })
        #expect(check.kind == .openingStockNotEntered(previousYear: 2025))
        // The profit is too high by the missing stock: a warning while the
        // year is open, a note once it is closed.
        #expect(check.severity == .warning && check.action == .enterBalanceSheet)
        let closed = scenario.report(2026, closedOn: ReportTestSupport.day(2027, 3, 1))
        #expect(closed.checks.first { $0.id == "openingStockNotEntered" }?.severity == .info)
        // 2025 is the first year kept in the app and starts without a past.
        #expect(!TwoYearScenario.withStock().report(2025).checks.contains { $0.id == "openingStockNotEntered" })
    }

    @Test("a stock on 1 January stands in when the previous year has year-end figures but no stock")
    func openingStockAfterYearWithoutStock() throws {
        let scenario = TwoYearScenario()
        scenario.updateInputs(of: 2026) {
            $0.setLines([TwoYearScenario.stockAtEnd2026], for: .stock)
            $0.setLines([TwoYearScenario.stockAtEnd2025], for: .stock, opening: true)
        }
        // 2025 keeps its own year-end figures; only the stock comes from 2026.
        #expect(!scenario.store.usesOpeningValues(for: 2026))
        #expect(scenario.store.usesOpeningStock(for: 2026))

        let report = scenario.report(2026)
        #expect(report.openingBalance.source == .closingInputs)
        #expect(report.openingBalance.stockIsOpeningValue)
        #expect(report.openingBalance.stock == 1_200)
        #expect(report.current.stockChange == 300)
        #expect(report.current.result == 34_830 - 300)
        #expect(report.openingBalance.equity == 13_705 + 1_200)
        #expect(report.balance.equity == 38_595 + 900)
        #expect(report.equity.isReconciled)
        #expect(!report.checks.contains { $0.id == "openingStockNotEntered" })

        // 2025's statements stay as they were: its own report, and its
        // income column here.
        let previous = try #require(report.previous)
        #expect(previous.stockChange == 0 && previous.result == 13_325)
        let own2025 = scenario.report(2025)
        #expect(own2025.balance.stock == nil && own2025.balance.equity == 13_705)
        #expect(own2025.current.result == 13_325)

        #expect(PrintedReport.rows(report).contains(["Waren- und Materialvorräte", "900.00", "1’200.00"]))
        let paragraphs = PrintedReport.paragraphs(report)
        #expect(paragraphs.contains(
            "Vorjahresspalte, Waren- und Materialvorräte: Eröffnungswert per 01.01.2026; die Jahresendwerte 2025 "
                + "enthalten keine Waren- und Materialvorräte."
        ))
        #expect(paragraphs.contains { $0.hasPrefix("Die Waren- und Materialvorräte darin sind der Eröffnungswert per 01.01.2026") })
    }

    @Test("a stock the previous year has itself wins over an opening stock")
    func previousYearStockWins() {
        let scenario = TwoYearScenario.withStock()
        scenario.updateInputs(of: 2026) {
            $0.setLines([BalanceSheetLine(name: "Rahmen", amount: 500)], for: .stock, opening: true)
        }
        #expect(!scenario.store.usesOpeningStock(for: 2026))
        let report = scenario.report(2026)
        #expect(report.openingBalance.stock == 1_200)
        #expect(!report.openingBalance.stockIsOpeningValue)
        #expect(!PrintedReport.paragraphs(report).contains { $0.hasPrefix("Vorjahresspalte, Waren- und Materialvorräte") })
    }

    @Test("an empty stock list (none) shows no stock at all")
    func noStock() {
        let scenario = TwoYearScenario()
        scenario.updateInputs(of: 2026) { $0.setLines([], for: .stock) }
        let report = scenario.report(2026)
        #expect(!report.showsStock)
        #expect(report.current.stockChange == 0)
        #expect(!PrintedReport.rows(report).contains { $0.first == "Waren- und Materialvorräte" })
        #expect(PrintedReport.sectionTitles(report).contains("Guthaben und Schulden"))
        #expect(!report.checks.contains { ["stockNotEntered", "openingStockNotEntered"].contains($0.id) })
    }
}

// MARK: - Own goods in the report

@Suite("Form 15a: goods taken for private use in the annual report")
@MainActor
struct OwnGoodsReportTests {

    @Test("they are revenue and a private withdrawal, so the equity does not change")
    func revenueAndWithdrawal() throws {
        let scenario = TwoYearScenario()
        scenario.addOwnGoodsUse2026()
        let report = scenario.report(2026)

        #expect(report.current.ownGoodsUse == 600)
        #expect(report.current.totalRevenue == 46_900 + 600)
        #expect(report.current.result == 34_830 + 600)
        let line = try #require(report.revenueLines.first { $0.kind == .ownGoodsUse })
        #expect(line.amount == 600 && line.previousAmount == 0)

        let entries = report.privateStatement.withdrawals.filter {
            if case .ownGoodsUse = $0.source { return true } else { return false }
        }
        #expect(entries.map(\.germanText) == ["Naturalbezug Fotodrucke für zu Hause (10 Stück)", "Naturalbezug Rahmen"])
        #expect(entries.map(\.amount) == [450, 150])
        #expect(report.privateStatement.totalWithdrawals == 9_940 + 600)
        #expect(report.balance.equity == 38_595)
        #expect(report.equity.isReconciled)
    }

    @Test("a total entered without lines is one withdrawal, named after the figure")
    func totalWithoutLines() {
        let scenario = TwoYearScenario()
        scenario.updateInputs(of: 2026) { $0.ownGoodsUse = 600 }
        let report = scenario.report(2026)
        #expect(report.current.ownGoodsUse == 600)
        let entries = report.privateStatement.withdrawals.filter {
            if case .ownGoodsUse = $0.source { return true } else { return false }
        }
        #expect(entries.map(\.germanText) == ["Naturalbezüge aus dem eigenen Geschäft"])
        #expect(entries.map(\.amount) == [600])
    }

    @Test("they do not count towards the revenue thresholds, on the dashboard as in the report")
    func notInThresholdRevenue() {
        let scenario = TwoYearScenario()
        let before = scenario.report(2026).revenue
        scenario.addOwnGoodsUse2026()
        let report = scenario.report(2026)
        #expect(report.revenue == before)
        #expect(report.revenue == 46_750)
        Form15aTieOutTests.expectSameRevenueOnDashboard(scenario)
    }

    @Test("the PDF lists them under private withdrawals and explains them")
    func printed() {
        let scenario = TwoYearScenario()
        scenario.addOwnGoodsUse2026()
        // 60'000 more received in 2026, so the revenue reaches the thresholds.
        scenario.bookings.append(ReportTransaction(
            id: "2026-extra", date: ReportTestSupport.day(2026, 11, 2), voucherNumber: 99, kind: .income,
            category: "Dienstleistungsertrag", text: "Projekt Delta", counterparty: "", amount: 60_000,
            currencyCode: "CHF", originalAmount: nil, kilometres: 0, tripDetails: "", hasReceipt: true
        ))
        let report = scenario.report(2026)
        let rows = PrintedReport.rows(report)
        #expect(rows.contains(["Naturalbezüge aus dem eigenen Geschäft", "600.00", "–"]))
        #expect(rows.contains(["", "", "Naturalbezug Fotodrucke für zu Hause (10 Stück)", "450.00"]))
        let paragraphs = PrintedReport.paragraphs(report)
        #expect(paragraphs.contains { $0.hasPrefix("Naturalbezüge aus dem eigenen Geschäft: Waren für den Privatbedarf, einzeln aufgeführt in Abschnitt 3") })
        #expect(paragraphs.contains { $0.hasPrefix("Naturalbezüge: Waren aus dem eigenen Geschäft für den Privatbedarf") })
        #expect(paragraphs.contains {
            $0.hasPrefix("Hinweis: Umsatz 2026 (Zahlungseingänge zuzüglich Veränderung der Kundenguthaben und der angefangenen Arbeiten, ohne Naturalbezüge): ")
        })
    }
}

// MARK: - VAT

@Suite("Form 15a: VAT for registered businesses")
@MainActor
struct Form15aVATTests {

    private func scenario(registered: Bool) -> TwoYearScenario {
        let scenario = TwoYearScenario()
        scenario.identity.isVATRegistered = registered
        scenario.identity.vatNumber = registered ? "CHE-123.456.788 MWST" : ""
        return scenario
    }

    @Test("the app records no VAT on bookings, so the figures are the same with and without registration")
    func sameFigures() {
        let registered = scenario(registered: true).report(2026)
        let unregistered = scenario(registered: false).report(2026)
        #expect(registered.revenue == unregistered.revenue)
        #expect(registered.current.result == unregistered.current.result)
        #expect(registered.balance.equity == unregistered.balance.equity)
    }

    @Test("a registered business's PDF says that the figures include VAT; an unregistered one's does not")
    func note() {
        let registered = PrintedReport.paragraphs(scenario(registered: true).report(2026))
        let unregistered = PrintedReport.paragraphs(scenario(registered: false).report(2026))
        #expect(registered.contains(ReportBlockBuilder.vatNote))
        #expect(!unregistered.contains(ReportBlockBuilder.vatNote))
        #expect(ReportBlockBuilder.vatNote.contains("Art. 10 Abs. 2bis MWSTG"))
        // Bookings count as entered; open invoices with their total including VAT.
        #expect(ReportBlockBuilder.vatNote.contains("Buchungen zählen mit dem erfassten Betrag"))
        #expect(ReportBlockBuilder.vatNote.contains("offene Rechnungen aus der App zählen mit ihrem Rechnungsbetrag einschliesslich MWST"))
    }

    @Test("the VAT shown on the year's invoices is summed from their invoice data; the others are counted apart")
    func invoicedVAT() {
        var draft = InvoiceDraft.newInvoice(issuer: InvoiceIssuer(name: "Luc", vatRegistered: true))
        draft.lineItems = [
            InvoiceLineItem(description: "Fotos", quantity: 2, unitPrice: 500, vatRate: 8.1),
            InvoiceLineItem(description: "Spesen", quantity: 1, unitPrice: 40, vatRate: 0),
        ]
        let day = ReportTestSupport.day
        var euro = ReportTestSupport.invoice("RE-4", total: 500, issued: day(2026, 4, 1))
        euro.currency = "EUR"
        let documents = [
            ReportTestSupport.invoice("RE-1", total: 1_121, issued: day(2026, 3, 1)),
            ReportTestSupport.invoice("RE-2", total: 1_121, issued: day(2026, 3, 2), cancelled: day(2026, 3, 9)),
            ReportTestSupport.invoice("RE-3", total: 800, issued: day(2026, 3, 3), tracked: nil),
            euro,
            ReportTestSupport.invoice("RE-0", total: 1_121, issued: day(2025, 12, 30)),
        ]
        // RE-3 was archived without invoice data.
        let vat = InvoicedVAT.of(year: 2026, documents: documents) { $0.number == "RE-3" ? nil : draft }
        #expect(vat == InvoicedVAT(amount: 81, invoiceCount: 1, unknownCount: 2))
        #expect(!InvoicedVAT.of(year: 2024, documents: documents) { _ in draft }.hasInvoices)
    }

    @Test("a registered business's PDF states the VAT on the year's invoices, and which are missing")
    func invoicedVATNote() {
        for registered in [true, false] {
            let scenario = scenario(registered: registered)
            var builder = AnnualReportBuilder(
                year: 2026, bookings: scenario.bookings, assets: scenario.assets, invoices: scenario.invoices,
                balanceStore: scenario.store, identity: scenario.identity, generatedAt: TwoYearScenario.generatedAt
            )
            builder.invoicedVAT = InvoicedVAT(amount: 81, invoiceCount: 1, unknownCount: 2)
            let paragraphs = PrintedReport.paragraphs(builder.build())
            let expected = "Ausgewiesene MWST der Rechnungen aus der App mit Rechnungsdatum 2026, ohne stornierte: "
                + "\(SwissFormat.chf(81)). Darin fehlen Rechnungen ohne gespeicherte Rechnungsdaten oder nicht in CHF: 2."
            #expect(paragraphs.contains(expected) == registered)
        }
        #expect(ReportBlockBuilder.invoicedVATNote(InvoicedVAT(), yearText: "2026") == nil)
        #expect(ReportBlockBuilder.invoicedVATNote(nil, yearText: "2026") == nil)
    }

    @Test("without a single invoice whose VAT is known, the PDF says the VAT is not known instead of 0.00")
    func invoicedVATNoteWithoutKnownInvoices() {
        let note = ReportBlockBuilder.invoicedVATNote(InvoicedVAT(amount: 0, invoiceCount: 0, unknownCount: 3), yearText: "2026")
        #expect(note == "Ausgewiesene MWST der Rechnungen aus der App mit Rechnungsdatum 2026, ohne stornierte: "
            + "nicht bekannt. Keine dieser Rechnungen hat gespeicherte Rechnungsdaten in CHF (Rechnungen: 3).")
    }

    @Test("the threshold note says “inklusive MWST” for a registered business")
    func thresholdNote() {
        for registered in [true, false] {
            let scenario = scenario(registered: registered)
            scenario.bookings.append(ReportTransaction(
                id: "2026-extra", date: ReportTestSupport.day(2026, 11, 2), voucherNumber: 99, kind: .income,
                category: "Dienstleistungsertrag", text: "Projekt Delta", counterparty: "", amount: 60_000,
                currencyCode: "CHF", originalAmount: nil, kilometres: 0, tripDetails: "", hasReceipt: true
            ))
            let note = PrintedReport.paragraphs(scenario.report(2026)).first { $0.hasPrefix("Hinweis: Umsatz 2026") }
            #expect(note?.contains(", inklusive MWST)") == registered)
        }
    }
}

// MARK: - Tie-out

@Suite("Form 15a: the report ties out")
@MainActor
struct Form15aTieOutTests {

    /// The dashboard's revenue for 2026 and 2025, from the stored bookings,
    /// equals the report's.
    static func expectSameRevenueOnDashboard(_ scenario: TwoYearScenario,
                                             sourceLocation: SourceLocation = #_sourceLocation) {
        let context = PersistenceController(inMemory: true).container.viewContext
        let transactions = scenario.storedBookings(in: context)
        let report = AnnualReportBuilder(
            year: 2026, transactions: transactions, assets: [], invoices: scenario.invoices,
            balanceStore: scenario.store, identity: scenario.identity, generatedAt: TwoYearScenario.generatedAt
        ).build()
        let figures = ReceivableFigures(
            documents: scenario.invoices, year: 2026, balanceStore: scenario.store, now: TwoYearScenario.generatedAt
        )
        let standings = ThresholdYearStanding.make(
            years: [2026, 2025], transactions: transactions, receivablesAtYearEnd: figures.atYearEnd
        )
        #expect(standings.first { $0.year == 2026 }?.revenue == report.revenue, sourceLocation: sourceLocation)
        #expect(standings.first { $0.year == 2025 }?.revenue == report.previousRevenue, sourceLocation: sourceLocation)
    }

    /// Stock and own goods together: the case every figure below is worked
    /// out for.
    private func scenario() -> TwoYearScenario {
        let scenario = TwoYearScenario.withStock()
        scenario.addOwnGoodsUse2026()
        return scenario
    }

    /// Payments of `year` with `kind`, in `category` when one is given.
    private func payments(_ scenario: TwoYearScenario, _ year: Int, _ kind: TransactionKind,
                          category: String? = nil) -> Double {
        Money.sumOfRounded(scenario.bookings.filter {
            $0.fiscalYear == year && $0.kind == kind && (category == nil || $0.category == category)
        }.map(\.amount))
    }

    @Test("cost of goods and profit follow Form 15a, Ziffern 1 to 3")
    func form15a() {
        let scenario = scenario()
        let report = scenario.report(2026)
        let inputs2025 = scenario.store.inputs(for: 2025)!
        let inputs2026 = scenario.store.inputs(for: 2026)!

        // Ziffer 1: payments, own goods, customer receivables at the end
        // (open invoice RE-2026-1) less those at the start (RE-2025-1 and the
        // 250 entered for 2025).
        let umsatz = 45_000.0 + 600 + 5_000 - (3_000 + 250)
        #expect(payments(scenario, 2026, .income) == 45_000)
        #expect(inputs2026.ownGoodsUse == 600)
        // Ziffer 2: stock at the start, payments for goods and materials,
        // goods debts at the end, less the stock at the end and goods debts
        // at the start (the supplier invoices here are not for goods).
        let goodsPayments = payments(scenario, 2026, .expense, category: "Materialaufwand")
        let warenaufwand = (inputs2025.stock ?? 0) + goodsPayments + 0 - (inputs2026.stock ?? 0) - 0
        #expect(warenaufwand == 300)
        // Ziffer 3: Bruttogewinn.
        let bruttogewinn = umsatz - warenaufwand

        // The report: revenue lines from sales, the stock change on top of
        // the goods payments.
        let current = report.current
        #expect(Money.sumOfRounded([current.incomeBookings, current.ownGoodsUse, current.receivablesChange,
                                    current.workInProgressChange]) == umsatz)
        #expect(Money.sumOfRounded([current.expenseByCategory["Materialaufwand"] ?? 0, current.stockChange]) == warenaufwand)

        // Everything else: other payments, the change in (non-goods)
        // supplier invoices, depreciation and disposals, less the vehicle's
        // private share.
        let otherExpenses = Money.sumOfRounded([payments(scenario, 2026, .expense) - goodsPayments,
                                                current.payablesChange, current.depreciation, current.disposalLoss,
                                                -current.vehiclePrivateShare])
        #expect(current.result == Money.roundToCents(bruttogewinn + current.disposalGain - otherExpenses))
        #expect(current.result == 34_830 - 300 + 600)

        // 2025 the same way: no stock at the start, 1'500 of material paid,
        // 1'200 left at the end.
        let previous = report.previous!
        #expect(Money.sumOfRounded([previous.expenseByCategory["Materialaufwand"] ?? 0, previous.stockChange])
            == 0 + 1_500 - 1_200)
    }

    /// The stock scenario with goods bought in 2026 in the category marked
    /// "Goods and materials", and goods debts of 300 at the start and 120 at
    /// the end of 2026.
    private func goodsScenario() -> TwoYearScenario {
        let scenario = scenario()
        scenario.bookings.append(ReportTransaction(
            id: "goods-2026", date: ReportTestSupport.day(2026, 4, 8), voucherNumber: 90, kind: .expense,
            category: "Materialaufwand", text: "Fotopapier", counterparty: "Papeterie AG", amount: 2_000
        ))
        scenario.updateInputs(of: 2025) {
            $0.setLines([GoodsDebtTests.goods2025, BalanceSheetLine(name: "Grafikerin", amount: 100)], for: .payables)
        }
        scenario.updateInputs(of: 2026) {
            $0.setLines([GoodsDebtTests.goods2026, BalanceSheetLine(name: "Druckerei", amount: 30)], for: .payables)
        }
        scenario.marks.set(.goodsAndMaterials, "Materialaufwand", true)
        return scenario
    }

    @Test("2 b, 2 e and 3 equal the figures worked out by hand from the bookings and the lists")
    func costOfGoodsByHand() throws {
        let scenario = goodsScenario()
        let report = scenario.report(2026)
        let inputs2025 = try #require(scenario.store.inputs(for: 2025))
        let inputs2026 = try #require(scenario.store.inputs(for: 2026))

        // 1 f: payments received, own goods, customer receivables at the end
        // (RE-2026-1) less those at the start (RE-2025-1 and the 250 listed).
        let umsatz = payments(scenario, 2026, .income) + 600 + 5_000 - (3_000 + 250)
        // 2 a to 2 e as the form computes them.
        let a = try #require(inputs2025.stock)
        let b = payments(scenario, 2026, .expense, category: "Materialaufwand")
        let c = 120.0
        let zusammen = a + b + c
        let d = try #require(inputs2026.stock) + 300
        let e = zusammen - d
        let bruttogewinn = umsatz - e
        #expect((a, b, zusammen, d, e, bruttogewinn) == (1_200, 2_000, 3_320, 1_200, 2_120, 45_230))

        let figures = report.costOfGoods
        #expect(figures.revenue == umsatz)
        #expect(figures.stockAtStart == a && figures.payments == b && figures.goodsDebtsAtEnd == c)
        #expect(figures.subtotal == zusammen && figures.deduction == d)
        #expect(figures.costOfGoods == e && figures.grossProfit == bruttogewinn)
        #expect(figures.paymentCategories == ["Materialaufwand"])

        // The income statement counts the same cost of goods: the goods
        // payments, the stock change and the change in goods debts.
        let current = report.current
        #expect(Money.sumOfRounded([b, current.stockChange, 120 - 300]) == e)

        // Printed as the form numbers them.
        let rows = PrintedReport.rows(report)
        for row in [
            ["b) Zahlungen für Waren- und Materialeinkäufe", "2’000.00"],
            ["Zusammen", "3’320.00"],
            ["e) Waren- und Materialaufwand", "2’120.00"],
            ["Umsatz (Erlös), Ziffer 1 f", "47’350.00"],
            ["Bruttogewinn (Ziffer 1 f abzüglich Ziffer 2 e)", "45’230.00"],
        ] {
            #expect(rows.contains(row), "\(row)")
        }
        #expect(PrintedReport.paragraphs(report).contains(
            "Zahlungen für Waren- und Materialeinkäufe (b): die Ausgaben der als «Waren und Material» "
                + "gekennzeichneten Kategorien: «Materialaufwand»."
        ))
    }

    @Test("for a VAT-registered business, item 3 says that its revenue includes the VAT of item 1 e")
    func registeredRevenueIncludesVAT() {
        let unregistered = goodsScenario().report(2026)
        let scenario = goodsScenario()
        scenario.identity.isVATRegistered = true
        scenario.identity.vatNumber = "CHE-123.456.788 MWST"
        let registered = scenario.report(2026)
        // The same figures: only the label and the note change.
        #expect(registered.costOfGoods == unregistered.costOfGoods)

        let rows = PrintedReport.rows(registered)
        #expect(rows.contains(["Umsatz (Erlös), Ziffer 1 f, inklusive MWST (Ziffer 1 e nicht abgezogen)", "47’350.00"]))
        #expect(!rows.contains { $0.first == "Umsatz (Erlös), Ziffer 1 f" })
        #expect(PrintedReport.rows(unregistered).contains(["Umsatz (Erlös), Ziffer 1 f", "47’350.00"]))

        let note = ReportBlockBuilder.costOfGoodsVATNote
        #expect(note.contains("Der Umsatz enthält die MWST, die Ziffer 1 e abzieht"))
        #expect(PrintedReport.paragraphs(registered).contains(note))
        #expect(!PrintedReport.paragraphs(unregistered).contains(note))
        #expect(PrintedReport.paragraphs(unregistered).contains(
            "MWST: Die App trennt die Vorsteuer nicht ab. Die Zahlungen (b) und die Warenschulden (c, d) zählen mit "
                + "der MWST, die sie enthalten; ohne MWST-Registrierung gibt es keinen Vorsteuerabzug."
        ))

        // The app's label.
        #expect(ReportCostOfGoodsTable.revenueLabel(isVATRegistered: true).key == "Revenue (item 1 f), including VAT")
        #expect(ReportCostOfGoodsTable.revenueLabel(isVATRegistered: false).key == "Revenue (item 1 f)")
    }

    @Test("the marks add a breakdown and change no figure of the statements")
    func marksChangeNoFigure() {
        let marked = goodsScenario()
        let unmarked = goodsScenario()
        unmarked.marks = CategoryMarks()
        for year in [2025, 2026] {
            let withMarks = marked.report(year)
            let withoutMarks = unmarked.report(year)
            #expect(withMarks.current == withoutMarks.current)
            #expect(withMarks.balance == withoutMarks.balance)
            #expect(withMarks.revenueLines == withoutMarks.revenueLines)
            #expect(withMarks.expenseLines == withoutMarks.expenseLines)
            #expect(withMarks.revenue == withoutMarks.revenue)
        }
        // Without a marked category the payments are not known.
        let figures = unmarked.report(2026).costOfGoods
        #expect(!figures.hasMarkedCategories && figures.payments == 0)
        #expect(PrintedReport.rows(unmarked.report(2026)).contains(["e) Waren- und Materialaufwand", "nicht ermittelt"]))
    }

    @Test("a year with goods payments but no stock or goods debts shows items 2 and 3")
    func paymentsAlone() {
        let scenario = TwoYearScenario()
        scenario.marks.set(.goodsAndMaterials, "Materialaufwand", true)
        let report2025 = scenario.report(2025)
        #expect(report2025.showsCostOfGoods)
        #expect(report2025.costOfGoods.payments == 1_500 && report2025.costOfGoods.costOfGoods == 1_500)
        // 2026 has no goods payments, no stock and no goods debts.
        #expect(!scenario.report(2026).showsCostOfGoods)
    }

    @Test("the data export writes items 2 and 3 for each year with goods, as the report prints them")
    func exported() throws {
        let scenario = goodsScenario()
        let rows = DataExport.form15aRows(
            bookings: scenario.bookings, assets: scenario.assets, documents: scenario.invoices,
            balanceStore: scenario.store, marks: scenario.marks, identity: scenario.identity
        )
        #expect(rows.count == 2)
        let row2026 = try #require(rows.first { $0.first == "2026" })
        #expect(row2026 == ["2026", "47350.00", "1200.00", "2000.00", "120.00", "3320.00", "900.00", "300.00",
                            "2120.00", "45230.00", "Materialaufwand"])
        #expect(DataExport.form15aHeader.count == row2026.count)

        // Without a marked category, 2 b and what depends on it stay blank.
        let unmarked = DataExport.form15aRows(
            bookings: scenario.bookings, assets: scenario.assets, documents: scenario.invoices,
            balanceStore: scenario.store, marks: CategoryMarks(), identity: scenario.identity
        )
        let blank = try #require(unmarked.first { $0.first == "2026" })
        #expect(blank[3] == "" && blank[5] == "" && blank[8] == "" && blank[9] == "")
        #expect(blank[2] == "1200.00")
    }

    @Test("assets equal liabilities and equity on both dates, in the figures and in the PDF")
    func balanceSheetBalances() {
        let report = scenario().report(2026)
        for sheet in [report.balance, report.openingBalance] {
            #expect(sheet.totalAssets == sheet.totalLiabilitiesAndEquity)
            #expect(sheet.totalAssets == Money.sumOfRounded([sheet.liquidAssets ?? 0, sheet.receivables,
                                                             sheet.workInProgress, sheet.otherReceivables,
                                                             sheet.stock ?? 0, sheet.fixedAssets]))
        }
        let rows = PrintedReport.rows(report)
        let assets = rows.first { $0.first == "Total Aktiven" }
        let liabilities = rows.first { $0.first == "Total Passiven" }
        #expect(assets != nil && assets?.dropFirst() == liabilities?.dropFirst())
        #expect(assets?[1] == SwissFormat.amount(58_745 + 900))
    }

    @Test("the change in equity is the profit less withdrawals plus contributions")
    func equityChange() {
        let report = scenario().report(2026)
        let equity = report.equity
        #expect(equity.isReconciled)
        #expect(Money.roundToCents(equity.closingPerBalanceSheet - equity.openingEquity)
            == Money.roundToCents(report.current.result - report.privateStatement.totalWithdrawals
                + report.privateStatement.totalContributions))
        #expect(equity.closingPerBalanceSheet == 38_595 + 900)
        #expect(equity.openingEquity == 13_705 + 1_200)
    }

    @Test("the dashboard and the report show the same threshold revenue")
    func thresholds() {
        let scenario = scenario()
        #expect(scenario.report(2026).revenue == 46_750)
        Self.expectSameRevenueOnDashboard(scenario)
    }
}

// MARK: - Export

@Suite("Form 15a: stock and own goods in the export")
struct Form15aExportTests {

    private func inputs() -> BalanceSheetInputs {
        var inputs = BalanceSheetInputs(liquidAssets: 500)
        inputs.setLines([TwoYearScenario.stockAtEnd2026], for: .stock)
        inputs.setLines([TwoYearScenario.stockAtEnd2025], for: .stock, opening: true)
        inputs.setLines([BalanceSheetLine(name: "Rahmen", note: "2 Stück", amount: 150)], for: .ownGoodsUse)
        return inputs
    }

    @Test("balance-sheet.csv has the stock and the own goods in columns after the earlier ones")
    func figures() {
        let header = DataExport.balanceSheetHeader
        #expect(Array(header[10...12]) == ["Waren- und Materialvorräte CHF", "Anfangsbestand Waren- und Materialvorräte CHF",
                                           "Naturalbezüge aus dem eigenen Geschäft CHF"])
        #expect(header[9] == "Differenz als Privatanteil")
        let text = String(decoding: DataExport.balanceSheetCSV(["2026": inputs()]), as: UTF8.self)
        #expect(text.contains("nein;900.00;1200.00;150.00"))
    }

    @Test("balance-sheet-lists.csv lists the stock by date and the own goods for the year")
    func lists() {
        let rows = DataExport.balanceSheetListsRows(["2026": inputs()])
        #expect(rows == [
            ["2026", "31.12.2026", "Flüssige Mittel", "", "(nicht aufgeschlüsselt)", "", "500.00"],
            ["2026", "31.12.2026", "Waren- und Materialvorräte", "", "Fotodrucke A3", "30 Stück à 30.00", "900.00"],
            ["2026", "01.01.2026", "Waren- und Materialvorräte", "", "Fotodrucke A3", "40 Stück à 30.00", "1200.00"],
            ["2026", "01.01.–31.12.2026", "Naturalbezüge aus dem eigenen Geschäft", "", "Rahmen", "2 Stück", "150.00"],
        ])
    }
}

// MARK: - Debts for goods and materials

@Suite("Form 15a: unpaid bills for goods and materials (Warenschulden)")
@MainActor
struct GoodsDebtTests {

    static let goods2025 = BalanceSheetLine(name: "Papeterie AG", amount: 300, payableKind: .goodsAndMaterials)
    static let goods2026 = BalanceSheetLine(name: "Papeterie AG", note: "Fotopapier", amount: 120,
                                            payableKind: .goodsAndMaterials)

    /// The stock scenario with its supplier invoices itemised, totals
    /// unchanged: 2025 owes 300 for goods and 100 for a service, 2026 120
    /// and 30.
    static func scenario() -> TwoYearScenario {
        let scenario = TwoYearScenario.withStock()
        scenario.updateInputs(of: 2025) {
            $0.setLines([goods2025, BalanceSheetLine(name: "Grafikerin", amount: 100)], for: .payables)
        }
        scenario.updateInputs(of: 2026) {
            $0.setLines([goods2026, BalanceSheetLine(name: "Druckerei", amount: 30)], for: .payables)
        }
        return scenario
    }

    @Test("the mark is stored under the kind key, only on supplier invoices, and read back")
    func stored() throws {
        let json = String(decoding: try JSONEncoder().encode(Self.goods2026), as: UTF8.self)
        #expect(json.contains(#""kind":"goodsAndMaterials""#))
        let read = try JSONDecoder().decode(BalanceSheetLine.self, from: Data(json.utf8))
        #expect(read.payableKind == .goodsAndMaterials && read.kind == nil)
        let receivable = try JSONDecoder().decode(BalanceSheetLine.self, from: Data(#"{"name":"X","amount":5,"kind":"other"}"#.utf8))
        #expect(receivable.kind == .other && receivable.payableKind == nil)

        #expect(BalanceSheetList.payables.normalised(Self.goods2026).payableKind == .goodsAndMaterials)
        let otherBill = BalanceSheetLine(name: "Druckerei", amount: 30, payableKind: .other)
        #expect(BalanceSheetList.payables.normalised(otherBill).payableKind == nil)
        #expect(BalanceSheetList.liabilities.normalised(Self.goods2026).payableKind == nil)
        #expect(BalanceSheetList.otherReceivables.normalised(Self.goods2026).payableKind == nil)
    }

    @Test("the editor keeps the mark on supplier invoices only, and a new line takes the one before it")
    func draft() throws {
        var draft = BalanceListDraft(list: .payables, figure: .itemised([Self.goods2026]))
        #expect(draft.lines.first?.payableKind == .goodsAndMaterials)
        draft.addLine()
        #expect(draft.lines.last?.payableKind == .goodsAndMaterials)
        draft.lines[1].name = "Druckerei"
        draft.lines[1].amountText = "30"
        draft.lines[1].payableKind = .other
        let saved = try #require(draft.savedLines)
        #expect(saved.map(\.payableKind) == [.goodsAndMaterials, nil])
        #expect(BalanceSheetFigure.itemised(saved).goodsDebts == 120)

        var loans = BalanceListDraft(list: .liabilities, figure: .notEntered)
        loans.lines[0] = BalanceListDraft.Line(name: "Bank", amountText: "1000", payableKind: .goodsAndMaterials)
        #expect(loans.savedLines?.first?.payableKind == nil)
    }

    @Test("the goods debts are none of a figure without lines, and the change log names them")
    func figureAndLog() {
        #expect(BalanceSheetFigure.notEntered.goodsDebts == nil)
        #expect(BalanceSheetFigure.notItemised(400).goodsDebts == nil)
        #expect(BalanceSheetFigure.itemised([]).goodsDebts == 0)
        var inputs = BalanceSheetInputs()
        inputs.setLines([Self.goods2026], for: .payables)
        #expect(ReportBalanceChange.linesText(inputs, .payables) == "Papeterie AG (Fotopapier) [Warenschulden]: 120.00")
    }

    @Test("the report prints the figures of Form 15a, Ziffer 2, and they tie out with the stock change")
    func printed() throws {
        let report = Self.scenario().report(2026)
        #expect(report.openingBalance.goodsDebts == 300 && report.balance.goodsDebts == 120)
        // The totals and so the result are unchanged by the mark.
        #expect(report.current.result == 34_830 - 300)

        // Without a category marked "Goods and materials", the payments (b)
        // and so 2 e and 3 are not determined; a, c and d are.
        #expect(PrintedReport.subheadings(report).contains("Für ESTV-Formular 15a, Ziffern 2 und 3"))
        let printedRows = PrintedReport.rows(report)
        for row in [
            ["a) Waren- und Materialvorräte am Anfang des Jahres", SwissFormat.amount(1_200)],
            ["b) Zahlungen für Waren- und Materialeinkäufe", "nicht ermittelt"],
            ["c) Waren- und Materialschulden am Ende des Jahres", "120.00"],
            ["Zusammen", "nicht ermittelt"],
            ["Waren- und Materialvorräte am Ende des Jahres", "900.00"],
            ["Waren- und Materialschulden am Anfang des Jahres", "300.00"],
            ["e) Waren- und Materialaufwand", "nicht ermittelt"],
            ["Bruttogewinn (Ziffer 1 f abzüglich Ziffer 2 e)", "nicht ermittelt"],
        ] {
            #expect(printedRows.contains(row), "\(row)")
        }
        #expect(PrintedReport.paragraphs(report).contains {
            $0.hasPrefix("Zahlungen für Waren- und Materialeinkäufe (b): Keine Ausgaben-Kategorie ist als «Waren und Material» gekennzeichnet")
        })
        // a + c - d is what the stock and the goods debts add to the cost of
        // goods: the stock change plus the change in goods debts.
        let goodsDebtChange = 120.0 - 300
        #expect(Money.sumOfRounded([1_200, 120, -900, -300]) == Money.sumOfRounded([report.current.stockChange, goodsDebtChange]))

        let rows = PrintedReport.rows(report)
        #expect(rows.contains(["davon Warenschulden (ESTV-Formular 15a, Ziffer 2 c)", "120.00"]))
        #expect(rows.contains(["Total Unbezahlte Lieferantenrechnungen", "150.00"]))
    }

    @Test("without a stock or goods debts, the report has no Form 15a note")
    func notPrinted() {
        let report = TwoYearScenario().report(2026)
        #expect(!report.showsCostOfGoods)
        #expect(!PrintedReport.subheadings(report).contains { $0.hasPrefix("Für ESTV-Formular 15a, Ziffern 2") })
        #expect(!PrintedReport.paragraphs(report).contains { $0.hasPrefix("Für ESTV-Formular 15a, Ziffer 2") })
        #expect(!PrintedReport.rows(report).contains { $0.first?.hasPrefix("davon Warenschulden") == true })
    }

    @Test("opening values carry the mark, and one total says nothing about goods")
    func openingValues() throws {
        let scenario = TwoYearScenario()
        scenario.updateInputs(of: 2025) { $0.setLines([Self.goods2025], for: .payables, opening: true) }
        #expect(scenario.report(2025).openingBalance.goodsDebts == 300)
        // 2026's opening is 2025's year end: 400 typed in as one total.
        let report = scenario.report(2026)
        #expect(report.openingBalance.payables == 400 && report.openingBalance.goodsDebts == nil)
        scenario.updateInputs(of: 2026) { $0.setLines([Self.goods2026], for: .payables) }
        let printed = PrintedReport.rows(scenario.report(2026))
        #expect(printed.contains(["Waren- und Materialschulden am Anfang des Jahres", "nicht aufgeschlüsselt"]))
    }

    @Test("goods debts in Kreditoren entered as one total get a note of their own, apart from «nicht erfasst»")
    func notItemisedNote() {
        let scenario = TwoYearScenario()
        scenario.marks.set(.goodsAndMaterials, "Materialaufwand", true)
        // 2026 starts from 2025's Kreditoren, 400 typed in as one total; no stock is entered.
        scenario.updateInputs(of: 2026) { $0.setLines([Self.goods2026], for: .payables) }
        let report = scenario.report(2026)
        #expect(report.showsCostOfGoods)
        let rows = PrintedReport.rows(report)
        #expect(rows.contains(["Waren- und Materialschulden am Anfang des Jahres", "nicht aufgeschlüsselt"]))
        #expect(rows.contains(["a) Waren- und Materialvorräte am Anfang des Jahres", "nicht erfasst"]))
        let paragraphs = PrintedReport.paragraphs(report)
        #expect(paragraphs.contains("«nicht erfasst»: mit 0 gerechnet, wie in der Erfolgsrechnung."))
        #expect(paragraphs.contains(ReportBlockBuilder.goodsDebtsNotItemisedNote))
        #expect(ReportBlockBuilder.goodsDebtsNotItemisedNote.hasPrefix("«nicht aufgeschlüsselt»: Die unbezahlten Lieferantenrechnungen"))
        // The glossary's one term for the payables (GLOSSARY.md), in the PDF too.
        #expect(!ReportBlockBuilder.goodsDebtsNotItemisedNote.contains("Kreditoren"))
        // The income statement counts all unpaid supplier invoices: 120 at the end minus 400 at the start.
        #expect(report.current.payablesChange == -280)

        // With the goods debts itemised at both ends, neither note is printed for them.
        scenario.updateInputs(of: 2025) { $0.setLines([Self.goods2025], for: .payables) }
        let itemised = PrintedReport.paragraphs(scenario.report(2026))
        #expect(!itemised.contains(ReportBlockBuilder.goodsDebtsNotItemisedNote))
        #expect(itemised.contains("«nicht erfasst»: mit 0 gerechnet, wie in der Erfolgsrechnung."))
    }

    @Test("the export has the goods debts in columns of their own and marks the lines")
    func exported() {
        var inputs = BalanceSheetInputs()
        inputs.setLines([Self.goods2026, BalanceSheetLine(name: "Druckerei", amount: 30)], for: .payables)
        inputs.setLines([Self.goods2025], for: .payables, opening: true)
        #expect(DataExport.balanceSheetHeader.suffix(2) == ["davon Warenschulden CHF", "Anfangsbestand davon Warenschulden CHF"])
        let text = String(decoding: DataExport.balanceSheetCSV(["2026": inputs]), as: UTF8.self)
        #expect(text.contains(";120.00;300.00"))
        let rows = DataExport.balanceSheetListsRows(["2026": inputs])
        #expect(rows.contains(["2026", "31.12.2026", "Unbezahlte Lieferantenrechnungen", "Warenschulden",
                               "Papeterie AG", "Fotopapier", "120.00"]))
        #expect(rows.contains(["2026", "31.12.2026", "Unbezahlte Lieferantenrechnungen", "",
                               "Druckerei", "", "30.00"]))
    }
}
