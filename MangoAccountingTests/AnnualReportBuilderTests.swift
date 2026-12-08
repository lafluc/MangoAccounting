//
//  AnnualReportBuilderTests.swift
//  MangoAccountingTests
//
//  The annual report's figures: two consistent years must tie out in every
//  statement, and a wrong input must show up as an equity difference.
//

import Foundation
import Testing
@testable import MangoAccounting

@Suite("Annual report: tie-out of two consistent years")
struct AnnualReportTieOutTests {

    @Test("the income statement of each year adds up as worked out by hand")
    func incomeStatements() {
        let scenario = TwoYearScenario()
        let first = scenario.report(2025).current
        #expect(first.incomeBookings == 32_000)
        #expect(first.expenseBookings == 8_395)
        #expect(first.receivablesChange == 3_250)
        #expect(first.payablesChange == 400)
        #expect(first.depreciation == 14_750)
        #expect(first.vehiclePrivateShare == 1_620)
        #expect(first.totalRevenue == 35_250)
        #expect(first.totalExpenses == 21_925)
        #expect(first.result == 13_325)

        let second = scenario.report(2026).current
        #expect(second.incomeBookings == 45_000)
        #expect(second.expenseBookings == 7_380)
        #expect(second.receivablesChange == 1_750)
        #expect(second.payablesChange == -250)
        #expect(second.depreciation == 7_680)
        #expect(second.disposalGain == 150)
        #expect(second.disposalLoss == 500)
        #expect(second.vehiclePrivateShare == 3_240)
        #expect(second.totalRevenue == 46_900)
        #expect(second.totalExpenses == 12_070)
        #expect(second.result == 34_830)
    }

    @Test("the lines of each side add up to the totals", arguments: [2025, 2026])
    func linesSumToTotals(year: Int) {
        let report = TwoYearScenario().report(year)
        #expect(Money.sumOfRounded(report.revenueLines.map(\.amount)) == report.current.totalRevenue)
        #expect(Money.sumOfRounded(report.expenseLines.map(\.amount)) == report.current.totalExpenses)
        if let previous = report.previous {
            #expect(Money.sumOfRounded(report.revenueLines.compactMap(\.previousAmount)) == previous.totalRevenue)
            #expect(Money.sumOfRounded(report.expenseLines.compactMap(\.previousAmount)) == previous.totalExpenses)
        }
    }

    @Test("total assets equal total liabilities and equity", arguments: [2025, 2026])
    func balanceSheetBalances(year: Int) {
        let report = TwoYearScenario().report(year)
        for sheet in [report.balance, report.openingBalance] {
            #expect(sheet.totalAssets == sheet.totalLiabilitiesAndEquity)
            #expect(Money.sumOfRounded([sheet.currentAssets, sheet.fixedAssets]) == sheet.totalAssets)
        }
        #expect(report.balance.totalAssets == (year == 2025 ? 39_105 : 58_745))
        #expect(report.balance.equity == (year == 2025 ? 13_705 : 38_595))
    }

    @Test("the equity reconciliation leaves no difference", arguments: [2025, 2026])
    func equityReconciles(year: Int) {
        let report = TwoYearScenario().report(year)
        #expect(report.equity.unexplainedDifference == 0)
        #expect(report.equity.difference == 0)
        #expect(report.equity.isReconciled)
        #expect(report.equity.closingCalculated == report.balance.equity)
        #expect(report.checks.contains { $0.kind == .equityReconciled })
        #expect(!report.checks.contains { if case .equityDifference = $0.kind { return true } else { return false } })
    }

    @Test("the depreciation table ties to the income statement and the balance sheet", arguments: [2025, 2026])
    func scheduleTies(year: Int) {
        let report = TwoYearScenario().report(year)
        let totals = report.scheduleTotals
        #expect(totals.depreciation == report.current.depreciation)
        #expect(totals.closing == report.balance.fixedAssets)
        #expect(totals.opening == report.openingBalance.fixedAssets)
        #expect(report.schedule.allSatisfy { $0.identityHolds })
        let depreciationLine = report.expenseLines.first { $0.kind == .depreciation }
        #expect(depreciationLine?.amount == totals.depreciation)
    }

    @Test("the disposals of 2026 leave the register with their gain and loss")
    func disposals() {
        let report = TwoYearScenario().report(2026)
        let camera = report.schedule.first { $0.assetID == "camera" }
        #expect(camera?.disposal == 3_500)
        #expect(camera?.closing == 0)
        #expect(camera?.gainOrLoss == -500)
        let tool = report.schedule.first { $0.assetID == "tool" }
        #expect(tool?.gainOrLoss == 150)
        #expect(report.scheduleTotals.disposal == 4_050)
        // The tool's market value is a private withdrawal in kind.
        #expect(report.privateStatement.withdrawals.contains {
            $0.source == .assetWithdrawal(assetName: "Werkzeugkoffer") && $0.amount == 700
        })
        // A year later neither asset is listed.
        let laterYear = TwoYearScenario().report(2027)
        #expect(Set(laterYear.schedule.map(\.assetID)) == ["laptop", "vehicle"])
    }

    @Test("the previous-year columns are the previous year's own figures")
    func previousYearColumns() {
        let scenario = TwoYearScenario()
        let current = scenario.report(2026)
        let previous = scenario.report(2025)

        #expect(current.previous == previous.current)
        #expect(current.openingBalance == previous.balance)
        #expect(current.equity.openingEquity == previous.balance.equity)
        for line in current.revenueLines + current.expenseLines {
            let match = (previous.revenueLines + previous.expenseLines).first { $0.kind == line.kind }
            #expect(line.previousAmount == (match?.amount ?? 0), "\(line.germanLabel)")
        }
        #expect(current.previousRevenue == previous.revenue)
    }

    @Test("private bookings never reach the income statement")
    func privateBookingsExcluded() {
        let scenario = TwoYearScenario()
        let report = scenario.report(2026)
        let privateTexts = Set(scenario.bookings.filter { !($0.kind?.isOperating ?? false) }.map(\.text))
        for line in report.revenueLines + report.expenseLines {
            #expect(!privateTexts.contains(line.germanLabel))
        }
        // Doubling every private booking changes equity movements, not the result.
        let doubled = TwoYearScenario()
        doubled.bookings = doubled.bookings.map { booking in
            guard booking.kind == .privateWithdrawal || booking.kind == .privateContribution else { return booking }
            return ReportTransaction(id: booking.id, date: booking.date, voucherNumber: booking.voucherNumber,
                                     kind: booking.kind, text: booking.text, amount: booking.amount * 2)
        }
        #expect(doubled.report(2026).current == report.current)
        #expect(doubled.report(2026).privateStatement.totalWithdrawals == report.privateStatement.totalWithdrawals + 6_000)
    }

    @Test("private withdrawals and contributions are listed with their sources")
    func privateStatement() {
        let report = TwoYearScenario().report(2026)
        let statement = report.privateStatement
        #expect(statement.totalWithdrawals == 9_940)
        #expect(statement.totalContributions == 0)
        #expect(statement.withdrawals.map(\.germanText) == [
            "Privatbezug Dezember",
            "Privatanteil Fahrzeug (Naturalbezug) VW Caddy",
            "Privatentnahme Anlage Werkzeugkoffer (Verkehrswert)",
        ])
        #expect(statement.withdrawals.first?.voucherLabel == "2026-007")
    }

    @Test("the vehicle's private share lowers the expenses and is a withdrawal of the same amount")
    func vehiclePrivateShare() {
        let report = TwoYearScenario().report(2026)
        let line = report.expenseLines.first { $0.kind == .vehiclePrivateShare }
        #expect(line?.amount == -3_240)
        #expect(line?.previousAmount == -1_620)
        #expect(report.privateStatement.withdrawals.contains {
            $0.source == .vehiclePrivateShare(assetName: "VW Caddy") && $0.amount == 3_240
        })
    }

    @Test("receivables are the tracked invoices open on 31 December plus the customer receivables listed")
    func receivables() {
        let first = TwoYearScenario().report(2025)
        // RE-2025-1 is paid only in January; RE-2025-2 is cancelled; RE-ALT has no status.
        #expect(first.receivables.invoices.map(\.number) == ["RE-2025-1"])
        // Entered as one total before the lists existed: a customer receivable, not itemised.
        #expect(first.receivables.customerReceivables == .notItemised(250))
        #expect(first.receivables.total == 3_250)
        #expect(first.receivables.untrackedInvoiceCount == 1)
        #expect(first.balance.receivables == first.receivables.total)

        let second = TwoYearScenario().report(2026)
        #expect(second.receivables.invoices.map(\.number) == ["RE-2026-1"])
        #expect(second.receivables.invoices.first?.client == "Delta SA")
        #expect(second.receivables.total == 5_000)
    }

    @Test("the journal holds every booking of the year in order and ties to the bookings")
    func journal() {
        let report = TwoYearScenario().report(2026)
        #expect(report.journal.count == 7)
        #expect(report.journal.map(\.date) == report.journal.map(\.date).sorted())
        #expect(report.journalTotals.income == report.current.incomeBookings)
        #expect(report.journalTotals.expenses == report.current.expenseBookings)
        #expect(report.journalTotals.privateNet == -6_000)
        let hosting = report.journal.first { $0.text == "Hosting" }
        #expect(hosting?.currencyCode == "USD")
        #expect(hosting?.originalAmount == 200)
        #expect(hosting?.exchangeRate == 0.9)
    }

    @Test("the logbook sums kilometres of the car-expense bookings only")
    func logbook() {
        let report = TwoYearScenario().report(2025)
        #expect(report.logbook.tripCount == 1)
        #expect(report.logbook.totalKilometres == 500)
        #expect(report.logbook.totalAmount == 800)
    }

    @Test("revenue for the thresholds follows ESTV Form 15a")
    func thresholdRevenue() {
        let report = TwoYearScenario().report(2026)
        // Payments 45’000 + receivables at the end 5’000 − at the start 3’250.
        #expect(report.revenue == 46_750)
        #expect(report.previousRevenue == 35_250)
        #expect(report.reachedThresholds.isEmpty)
    }
}

@Suite("Annual report: a wrong figure shows up")
struct AnnualReportDifferenceTests {

    @Test("CHF 100 too much in the bank is an equity difference of CHF 100")
    func liquidAssetsOff() {
        let scenario = TwoYearScenario()
        scenario.updateInputs(of: 2026) { $0.liquidAssets = 42_325 }
        let report = scenario.report(2026)
        #expect(report.equity.unexplainedDifference == 100)
        #expect(report.equity.difference == 100)
        #expect(!report.equity.isReconciled)
        #expect(report.checks.contains { $0.kind == .equityDifference(100) && $0.severity == .warning })
        #expect(report.balance.totalAssets == report.balance.totalLiabilitiesAndEquity)
    }

    @Test("a forgotten private withdrawal is a negative difference")
    func missingWithdrawal() {
        let scenario = TwoYearScenario()
        scenario.bookings.removeAll { $0.text == "Privatbezug Dezember" }
        let report = scenario.report(2026)
        #expect(report.equity.difference == -6_000)
    }

    @Test("shown as private, the difference becomes a calculated withdrawal and the statements tie")
    func differenceShownAsPrivate() {
        let scenario = TwoYearScenario()
        scenario.bookings.removeAll { $0.text == "Privatbezug Dezember" }
        scenario.updateInputs(of: 2026) { $0.treatDifferenceAsPrivate = true }
        let report = scenario.report(2026)
        #expect(report.equity.unexplainedDifference == -6_000)
        #expect(report.equity.difference == 0)
        #expect(report.privateStatement.withdrawals.last?.source == .balancingDifference(isWithdrawal: true))
        #expect(report.privateStatement.withdrawals.last?.germanText == "Privatentnahmen (Saldo, rechnerisch ermittelt)")
        #expect(report.privateStatement.totalWithdrawals == 9_940)
        #expect(report.checks.contains { $0.kind == .equityDifferenceShownAsPrivate(-6_000) })
    }

    @Test("a surplus shown as private is a calculated contribution")
    func surplusShownAsPrivate() {
        let scenario = TwoYearScenario()
        scenario.updateInputs(of: 2026) {
            $0.liquidAssets = 42_725
            $0.treatDifferenceAsPrivate = true
        }
        let report = scenario.report(2026)
        #expect(report.privateStatement.contributions.map(\.germanText) == ["Privateinlagen (Saldo, rechnerisch ermittelt)"])
        #expect(report.privateStatement.totalContributions == 500)
        #expect(report.equity.difference == 0)
    }

    @Test("without the bank balance the difference is never shown as private, whatever was chosen")
    func noBalancingWithoutLiquidAssets() {
        let scenario = TwoYearScenario()
        scenario.updateInputs(of: 2026) {
            $0.liquidAssets = nil
            $0.treatDifferenceAsPrivate = true
        }
        let report = scenario.report(2026)
        #expect(report.equity.privateBalancingBlocker == .liquidAssetsMissing)
        #expect(!report.equity.isDifferenceTreatedAsPrivate)
        #expect(report.equity.unexplainedDifference != 0)
        #expect(!report.equity.isReconciled)
        #expect(!report.privateStatement.withdrawals.contains { $0.id == "balancingDifference" })
        #expect(!report.privateStatement.contributions.contains { $0.id == "balancingDifference" })
        #expect(report.privateStatement.totalWithdrawals == 9_940, "only the recorded withdrawals")
        #expect(report.checks.contains { $0.kind == .liquidAssetsMissing })
        #expect(!report.checks.contains { $0.kind == .equityReconciled })
    }

    @Test("an income year without any bank balance is not turned into a private withdrawal")
    func noBalancingForAMissingBankBalance() {
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(treatDifferenceAsPrivate: true), for: 2026)
        let income = ReportTransaction(date: ReportTestSupport.day(2026, 4, 1), kind: .income, category: "Ertrag",
                                       amount: 50_000)
        let report = AnnualReportBuilder(
            year: 2026, bookings: [income], assets: [], invoices: [], balanceStore: balance.store,
            identity: ReportIdentity(ownerName: "Test")
        ).build()
        #expect(report.equity.unexplainedDifference == -50_000)
        #expect(report.privateStatement.withdrawals.isEmpty)
        #expect(report.equity.difference == -50_000)
    }

    @Test("with debts or the opening balance missing, the choice waits as well")
    func otherBlockers() {
        let debts = TwoYearScenario()
        debts.bookings.removeAll { $0.text == "Privatbezug Dezember" }
        debts.updateInputs(of: 2026) {
            $0.payables = nil
            $0.treatDifferenceAsPrivate = true
        }
        let withoutDebts = debts.report(2026)
        #expect(withoutDebts.equity.privateBalancingBlocker == .debtsMissing)
        #expect(!withoutDebts.equity.isDifferenceTreatedAsPrivate)
        #expect(withoutDebts.checks.contains {
            if case .equityDifference = $0.kind { return $0.action == .reviewEquity } else { return false }
        })

        // 2025's year-end figures gone: 2026 starts from opening values, and none are entered.
        let opening = TwoYearScenario()
        opening.store.set(nil, for: 2025)
        opening.updateInputs(of: 2026) { $0.treatDifferenceAsPrivate = true }
        let withoutOpening = opening.report(2026)
        #expect(withoutOpening.openingBalance.source == .openingInputs)
        #expect(withoutOpening.equity.privateBalancingBlocker == .openingBalanceMissing)
        #expect(!withoutOpening.equity.isDifferenceTreatedAsPrivate)

        // Every figure in: the choice applies.
        let complete = TwoYearScenario()
        complete.bookings.removeAll { $0.text == "Privatbezug Dezember" }
        complete.updateInputs(of: 2026) { $0.treatDifferenceAsPrivate = true }
        #expect(complete.report(2026).equity.privateBalancingBlocker == nil)
        #expect(complete.report(2026).equity.isDifferenceTreatedAsPrivate)
    }

    @Test("a wrong previous year carries into the opening equity, not into this year's difference")
    func previousYearOff() {
        let scenario = TwoYearScenario()
        scenario.updateInputs(of: 2025) { $0.liabilities = 24_000 }
        #expect(scenario.report(2025).equity.difference == 1_000)
        let report = scenario.report(2026)
        // Opening equity is 1’000 higher, so 2026 is now 1’000 short.
        #expect(report.equity.openingEquity == 14_705)
        #expect(report.equity.difference == -1_000)
    }
}

@Suite("Annual report: building rules")
struct AnnualReportBuilderRuleTests {

    /// By default generated after the year has ended, as a report is filed.
    private func build(
        year: Int = 2026,
        bookings: [ReportTransaction] = [],
        assets: [DepreciableAsset] = [],
        invoices: [SavedDocument] = [],
        store: BalanceSheetStore,
        identity: ReportIdentity = ReportIdentity(ownerName: "Test"),
        closedOn: Date? = nil,
        generatedAt: Date = ReportTestSupport.day(2027, 2, 15)
    ) -> AnnualReport {
        AnnualReportBuilder(
            year: year, bookings: bookings, assets: assets, invoices: invoices, balanceStore: store,
            identity: identity, closedOn: closedOn, generatedAt: generatedAt
        ).build()
    }

    private func income(_ amount: Double, _ category: String = "Ertrag", on date: Date = ReportTestSupport.day(2026, 5, 1))
        -> ReportTransaction {
        ReportTransaction(date: date, kind: .income, category: category, text: "Zahlung", amount: amount)
    }

    private func expense(_ amount: Double, _ category: String, receipt: Bool = true) -> ReportTransaction {
        ReportTransaction(date: ReportTestSupport.day(2026, 5, 1), kind: .expense, category: category,
                          text: "Ausgabe", amount: amount, hasReceipt: receipt)
    }

    @Test("depreciation stays its own line next to a user category called Abschreibungen")
    func depreciationNeverMerged() {
        let balance = IsolatedBalanceStore()
        let asset = DepreciableAsset(name: "Laptop", purchaseDate: ReportTestSupport.day(2026, 1, 10),
                                     purchasePrice: 1_000, depreciationRate: 20, isLinear: true, assetClass: .it,
                                     rule: .fullYear)
        let report = build(bookings: [expense(300, "Abschreibungen")], assets: [asset], store: balance.store)
        #expect(report.expenseLines.count == 2)
        #expect(report.expenseLines.contains { $0.kind == .expense(category: "Abschreibungen") && $0.amount == 300 })
        #expect(report.expenseLines.contains { $0.kind == .depreciation && $0.amount == 200 })
        #expect(report.current.totalExpenses == 500)
    }

    @Test("rows with rounding remainders still add up to the printed totals")
    func roundedRowsSum() {
        let balance = IsolatedBalanceStore()
        let bookings = ["A", "B", "C"].map { income(1_000.0 / 3.0, $0) }
            + [expense(10.005, "X"), expense(20.005, "Y")]
        let report = build(bookings: bookings, store: balance.store)
        #expect(report.current.totalRevenue == Money.sumOfRounded(report.revenueLines.map(\.amount)))
        // Three printed rows of 333.33, not the unrounded 1’000.00.
        #expect(report.current.totalRevenue == 999.99)
        #expect(report.current.totalExpenses == 30.02)
        #expect(report.current.result == Money.roundToCents(report.current.totalRevenue - report.current.totalExpenses))
    }

    @Test("an entry without a category is grouped, not dropped")
    func uncategorised() {
        let balance = IsolatedBalanceStore()
        let report = build(bookings: [expense(100, "  ")], store: balance.store)
        #expect(report.expenseLines.map(\.germanLabel) == ["Sonstige Ausgaben"])
        #expect(report.current.totalExpenses == 100)
    }

    @Test("categories are ordered by amount, then by name, every time")
    func deterministicOrder() {
        let balance = IsolatedBalanceStore()
        let bookings = [income(100, "Beta"), income(100, "Alpha"), income(250, "Gamma")]
        let first = build(bookings: bookings, store: balance.store).revenueLines.map(\.germanLabel)
        let second = build(bookings: bookings.reversed(), store: balance.store).revenueLines.map(\.germanLabel)
        #expect(first == ["Gamma", "Alpha", "Beta"])
        #expect(first == second)
    }

    @Test("the reserved car category prints as Fahrzeugaufwand")
    func carCategoryName() {
        let balance = IsolatedBalanceStore()
        let report = build(bookings: [expense(80, CategoryDisplay.carExpensesKey)], store: balance.store)
        #expect(report.expenseLines.first?.germanLabel == "Fahrzeugaufwand")
    }

    @Test("opening values count only when the previous year has no year-end figures")
    func openingValuesRule() {
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(liquidAssets: 1_000, openingLiquidAssets: 400), for: 2026)
        var report = build(store: balance.store)
        #expect(report.openingBalance.source == .openingInputs)
        #expect(report.openingBalance.liquidAssets == 400)

        balance.store.set(BalanceSheetInputs(liquidAssets: 700), for: 2025)
        report = build(store: balance.store)
        #expect(report.openingBalance.source == .closingInputs)
        #expect(report.openingBalance.liquidAssets == 700)
        #expect(report.equity.openingEquity == 700)
    }

    @Test("without year-end figures for the previous year, both previous-year columns use the opening values")
    func previousYearEndsOnOpeningValues() throws {
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(
            liquidAssets: 9_000, liabilities: 0, payables: 0, otherReceivables: 0,
            openingLiquidAssets: 1_350, openingLiabilities: 0, openingPayables: 400, openingOtherReceivables: 250
        ), for: 2026)
        let day = ReportTestSupport.day
        let bookings = [
            ReportTransaction(date: day(2025, 3, 1), kind: .income, category: "Ertrag", amount: 10_000),
            ReportTransaction(date: day(2025, 4, 1), kind: .expense, category: "Miete", amount: 2_000),
            income(8_000),
        ]
        let report = build(bookings: bookings, store: balance.store)
        let previous = try #require(report.previous)

        // The balance-sheet column for 31.12.2025 …
        #expect(report.openingBalance.source == .openingInputs)
        #expect(report.openingBalance.payables == 400)
        #expect(report.openingBalance.receivables == 250)
        // … is where the 2025 income statement ends.
        #expect(previous.payablesChange == 400)
        #expect(previous.receivablesChange == 250)
        #expect(previous.result == 7_850)
        #expect(report.revenueLines.first { $0.kind == .receivablesChange }?.previousAmount == 250)
        #expect(report.expenseLines.first { $0.kind == .payablesChange }?.previousAmount == 400)
        // Revenue per Form 15a for 2025: payments plus the receivables at its end.
        #expect(report.previousRevenue == 10_250)
        // This year's changes start from the same figures.
        #expect(report.current.payablesChange == -400)
        #expect(report.current.receivablesChange == -250)
    }

    @Test("a year without a previous year has no comparison column")
    func noPreviousYear() {
        let balance = IsolatedBalanceStore()
        let report = build(bookings: [income(500)], store: balance.store)
        #expect(report.previous == nil)
        #expect(report.revenueLines.allSatisfy { $0.previousAmount == nil })
        #expect(!report.showsPreviousBalance)
    }

    @Test("without a bank balance the equity difference is not flagged twice")
    func noDifferenceWarningWithoutLiquidAssets() {
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(liabilities: 500), for: 2026)
        let report = build(bookings: [income(1_000)], store: balance.store)
        #expect(report.equity.unexplainedDifference != 0)
        #expect(report.checks.contains { $0.kind == .liquidAssetsMissing })
        #expect(!report.checks.contains { if case .equityDifference = $0.kind { return true } else { return false } })
    }

    @Test("missing figures and receipts are flagged")
    func completenessChecks() {
        let balance = IsolatedBalanceStore()
        let invoices = [ReportTestSupport.invoice("ALT-1", total: 100, issued: ReportTestSupport.day(2026, 2, 2), tracked: nil)]
        let report = build(
            bookings: [expense(50, "Büro", receipt: false), expense(60, "Büro", receipt: false), expense(70, "Büro")],
            invoices: invoices, store: balance.store
        )
        let kinds = report.checks.map(\.kind)
        #expect(kinds.contains(.liquidAssetsMissing))
        #expect(kinds.contains(.debtsNotEntered))
        #expect(kinds.contains(.expensesWithoutReceipt(2)))
        #expect(kinds.contains(.untrackedInvoices(1)))
        #expect(kinds.contains(.yearOpen))
        #expect(kinds.contains(.notArchived))
        #expect(report.checks.first { $0.kind == .liquidAssetsMissing }?.action == .enterBalanceSheet)
    }

    @Test("an empty first year does not ask for an opening balance; a later one does")
    func openingBalanceCheck() {
        let balance = IsolatedBalanceStore()
        let firstYear = build(bookings: [income(10)], store: balance.store)
        #expect(!firstYear.checks.contains { $0.kind == .openingBalanceMissing(previousYear: 2025) })

        let earlier = ReportTransaction(date: ReportTestSupport.day(2025, 3, 3), kind: .income, amount: 10)
        let laterYear = build(bookings: [earlier, income(10)], store: balance.store)
        #expect(laterYear.checks.contains { $0.kind == .openingBalanceMissing(previousYear: 2025) })
    }

    @Test("revenue thresholds are pointed out")
    func revenueThresholds() {
        let balance = IsolatedBalanceStore()
        var report = build(bookings: [income(120_000)], store: balance.store)
        #expect(report.checks.contains { $0.kind == .revenueThreshold(.vatLiability, revenue: 120_000) && $0.severity == .warning })
        #expect(report.checks.contains { $0.kind == .revenueThreshold(.commercialRegister, revenue: 120_000) && $0.severity == .info })

        // Registered for VAT: no reminder to check the registration.
        report = build(bookings: [income(120_000)], store: balance.store,
                       identity: ReportIdentity(ownerName: "Test", vatNumber: "CHE-123.456.788 MWST"))
        #expect(!report.checks.contains { $0.kind == .revenueThreshold(.vatLiability, revenue: 120_000) })

        report = build(bookings: [income(520_000)], store: balance.store)
        #expect(report.checks.contains { $0.kind == .revenueThreshold(.fullBookkeeping, revenue: 520_000) })
    }

    @Test("last year's revenue from CHF 500’000 requires full bookkeeping this year")
    func fullBookkeepingRequired() {
        let balance = IsolatedBalanceStore()
        let lastYear = ReportTransaction(date: ReportTestSupport.day(2025, 6, 1), kind: .income, amount: 500_000)
        let report = build(bookings: [lastYear, income(1_000)], store: balance.store)
        let check = report.checks.first { $0.kind == .fullBookkeepingRequired(previousYear: 2025, revenue: 500_000) }
        #expect(check?.severity == .error)
        #expect(report.checks.first == check, "the most severe check comes first")
    }

    @Test("rates above the standard rate and inferred classes are flagged")
    func assetChecks() {
        let balance = IsolatedBalanceStore()
        let assets = [
            DepreciableAsset(name: "Server", purchaseDate: ReportTestSupport.day(2026, 1, 1), purchasePrice: 900,
                             depreciationRate: 60, assetClass: .it, rule: .fullYear),
            DepreciableAsset(name: "Old", purchaseDate: ReportTestSupport.day(2026, 1, 1), purchasePrice: 900,
                             depreciationRate: 25, rule: .fullYear),
        ]
        let kinds = build(assets: assets, store: balance.store).checks.map(\.kind)
        #expect(kinds.contains(.ratesAboveNormal(1)))
        #expect(kinds.contains(.assetsWithoutClass(1)))
    }

    @Test("bookings of an unknown type are left out and flagged")
    func unknownTypes() {
        let balance = IsolatedBalanceStore()
        let odd = ReportTransaction(date: ReportTestSupport.day(2026, 4, 4), kind: nil, rawType: "Transfer", amount: 99)
        let report = build(bookings: [odd, income(10)], store: balance.store)
        #expect(report.current.totalRevenue == 10)
        #expect(report.journal.count == 1)
        #expect(report.checks.contains { $0.kind == .unknownEntryTypes(1) })
    }

    @Test("closing and archiving show in the checks")
    func closedAndArchived() {
        let balance = IsolatedBalanceStore()
        let archived = SavedDocument(number: "2026", fileName: "Jahresrechnung-2026.pdf",
                                     date: ReportArchive.documentDate(for: 2026), type: .report,
                                     archivedAt: ReportTestSupport.day(2027, 3, 1))
        let closedOn = ReportTestSupport.day(2027, 3, 2)
        let report = build(invoices: [archived], store: balance.store, closedOn: closedOn)
        #expect(report.checks.contains { $0.kind == .yearClosed(closedOn) && $0.severity == .ok })
        #expect(report.checks.contains { $0.kind == .archived(number: "2026", archivedOn: ReportTestSupport.day(2027, 3, 1)) })
        #expect(report.archivedVersions.map(\.number) == ["2026"])
    }

    @Test("checks are sorted from errors to confirmations, keeping the builder's order within a severity")
    func checkOrder() {
        let checks = [
            ReportCheck(.yearOpen, .info),
            ReportCheck(.liquidAssetsMissing, .warning),
            ReportCheck(.equityReconciled, .ok),
            ReportCheck(.notArchived, .info),
            ReportCheck(.fullBookkeepingRequired(previousYear: 2025, revenue: 600_000), .error),
        ]
        #expect(ReportCheck.sorted(checks).map(\.id) == [
            "fullBookkeepingRequired", "liquidAssetsMissing", "yearOpen", "notArchived", "equityReconciled",
        ])
    }

    @Test("the report heads with the firm name if there is one")
    func displayName() {
        let identity = ReportIdentity(ownerName: "Anna", firmName: "", addressLines: ["Weg 1", "3000 Bern"], uid: "CHE-123.456.788")
        #expect(identity.displayName == "Anna")
        #expect(!identity.isVATRegistered)
        #expect(ReportIdentity(ownerName: "Anna", firmName: "Studio A").displayName == "Studio A")
    }

    @Test("a year that has not ended is neither pushed to be closed nor to be archived")
    func yearInProgress() {
        let balance = IsolatedBalanceStore()
        let running = build(store: balance.store, generatedAt: ReportTestSupport.day(2026, 11, 22))
        let kinds = running.checks.map(\.kind)
        #expect(kinds.contains(.yearInProgress))
        #expect(!kinds.contains(.yearOpen))
        #expect(!kinds.contains(.notArchived))
        #expect(running.checks.first { $0.kind == .yearInProgress }?.action == nil)
        #expect(running.checks.first { $0.kind == .yearInProgress }?.severity == .info)

        // Closed early or archived anyway: that is still shown.
        let closedOn = ReportTestSupport.day(2026, 11, 20)
        let closedEarly = build(store: balance.store, closedOn: closedOn, generatedAt: ReportTestSupport.day(2026, 11, 22))
        #expect(closedEarly.checks.map(\.kind).contains(.yearClosed(closedOn)))
        #expect(!closedEarly.checks.map(\.kind).contains(.yearInProgress))

        // Once the year has ended, both come back with their actions.
        let ended = build(store: balance.store, generatedAt: ReportTestSupport.day(2027, 1, 2))
        #expect(ended.checks.first { $0.kind == .yearOpen }?.action == .closeYear)
        #expect(ended.checks.first { $0.kind == .notArchived }?.action == .generatePDF)
    }

    @Test("an asset purchase booked as an expense, or a sale booked as income, is pointed out")
    func possibleDoubleBookings() {
        let balance = IsolatedBalanceStore()
        let day = ReportTestSupport.day
        let assets = [
            DepreciableAsset(id: "laptop", name: "Laptop", purchaseDate: day(2026, 3, 15), purchasePrice: 2_000,
                             depreciationRate: 40, assetClass: .it, rule: .fullYear),
            DepreciableAsset(id: "camera", name: "Kamera", purchaseDate: day(2024, 2, 1), purchasePrice: 5_000,
                             depreciationRate: 30, assetClass: .camera,
                             disposalDate: day(2026, 6, 30), disposalKind: .sale, disposalProceeds: 3_000, rule: .fullYear),
            DepreciableAsset(id: "tool", name: "Werkzeug", purchaseDate: day(2024, 5, 1), purchasePrice: 900,
                             depreciationRate: 45, assetClass: .tools,
                             disposalDate: day(2026, 9, 1), disposalKind: .privateWithdrawal, disposalProceeds: 400,
                             rule: .fullYear),
        ]
        let laptopAsExpense = ReportTransaction(date: day(2026, 3, 20), kind: .expense, category: "Informatik",
                                                text: "MacBook", amount: 2_000.40)
        let saleAsIncome = ReportTransaction(date: day(2026, 7, 2), kind: .income, category: "Ertrag",
                                             text: "Verkauf Kamera", amount: 3_000)
        let unrelated = [
            // Same amount, but three months after the purchase.
            ReportTransaction(date: day(2026, 6, 20), kind: .expense, category: "Miete", amount: 2_000),
            // Close in time, different amount.
            ReportTransaction(date: day(2026, 3, 16), kind: .expense, category: "Material", amount: 1_500),
            // An asset taken into private use brings in no money.
            ReportTransaction(date: day(2026, 9, 2), kind: .income, category: "Ertrag", amount: 400),
            // Private movements are never part of it.
            ReportTransaction(date: day(2026, 3, 15), kind: .privateWithdrawal, amount: 2_000),
        ]
        let builder = AnnualReportBuilder(
            year: 2026, bookings: [laptopAsExpense, saleAsIncome] + unrelated, assets: assets, invoices: [],
            balanceStore: balance.store, identity: ReportIdentity(ownerName: "Test")
        )
        let found = builder.possibleDoubleBookings(in: builder.bookings)
        #expect(Set(found.map(\.id)) == [laptopAsExpense.id, saleAsIncome.id])

        let check = builder.build().checks.first { $0.kind == .possibleDoubleBookings(2) }
        #expect(check?.severity == .warning)
        #expect(check?.action == .showTransactions)

        // Without the two, nothing is flagged.
        let clean = build(bookings: unrelated, assets: assets, store: balance.store)
        #expect(!clean.checks.contains { if case .possibleDoubleBookings = $0.kind { return true } else { return false } })
    }

    @Test("the two years of the scenario raise no double-booking warning")
    func noFalseDoubleBookings() {
        let scenario = TwoYearScenario()
        for year in [2025, 2026] {
            #expect(!scenario.report(year).checks.contains {
                if case .possibleDoubleBookings = $0.kind { return true } else { return false }
            })
        }
    }

    @Test("registered for VAT without a number entered: no reminder to register")
    func registeredWithoutNumber() {
        let balance = IsolatedBalanceStore()
        let identity = ReportIdentity(ownerName: "Test", vatNumber: "", isVATRegistered: true)
        let report = build(bookings: [income(120_000)], store: balance.store, identity: identity)
        #expect(!report.checks.contains { $0.kind == .revenueThreshold(.vatLiability, revenue: 120_000) })
    }
}

@Suite("Annual report: the owner's details from the settings")
struct ReportIdentityTests {

    private func identity(
        name: String = " Anna Muster ",
        firmName: String = "",
        address: SwissAddress = SwissAddress(street: "Weg", buildingNumber: "1", postalCode: "3000", town: "Bern"),
        legacyAddress: String = "",
        uid: String = "",
        vatNumber: String = "",
        vatRegistered: Bool = false
    ) -> ReportIdentity {
        ReportIdentity.fromSettings(
            name: name, firmName: firmName, address: address, legacyAddress: legacyAddress,
            uid: uid, vatNumber: vatNumber, vatRegistered: vatRegistered
        )
    }

    @Test("names are trimmed and the structured address gives the lines")
    func structuredAddress() {
        let result = identity(firmName: " Studio A ", legacyAddress: "Alte Strasse 9, 8000 Zürich")
        #expect(result.ownerName == "Anna Muster")
        #expect(result.firmName == "Studio A")
        #expect(result.addressLines == ["Weg 1", "3000 Bern"])
    }

    @Test("without a structured address, the old free-text address is split into lines")
    func legacyAddress() {
        #expect(identity(address: SwissAddress(), legacyAddress: "Musterweg 2\n8000 Zürich").addressLines
                == ["Musterweg 2", "8000 Zürich"])
        #expect(identity(address: SwissAddress(), legacyAddress: " Musterweg 2 , 8000 Zürich ,").addressLines
                == ["Musterweg 2", "8000 Zürich"])
        #expect(identity(address: SwissAddress(), legacyAddress: "").addressLines.isEmpty)
    }

    @Test("the UID is printed in its standard form; text that is no UID stays as entered")
    func uid() {
        #expect(identity(uid: "CHE123456788").uid == "CHE-123.456.788")
        #expect(identity(uid: " CHE-123.456.788 ").uid == "CHE-123.456.788")
        #expect(identity(uid: "pending").uid == "pending")
        #expect(identity().uid.isEmpty)
    }

    @Test("the VAT number only when registered; the UID stands in for a missing number")
    func vatNumber() {
        let notRegistered = identity(uid: "CHE-123.456.788", vatNumber: "CHE-123.456.788", vatRegistered: false)
        #expect(notRegistered.vatNumber.isEmpty)
        #expect(!notRegistered.isVATRegistered)

        let registered = identity(vatNumber: "CHE123456788", vatRegistered: true)
        #expect(registered.vatNumber == "CHE-123.456.788 MWST")
        #expect(registered.isVATRegistered)

        let fromUID = identity(uid: "CHE-123.456.788", vatRegistered: true)
        #expect(fromUID.vatNumber == "CHE-123.456.788 MWST")

        // Registered, but no number at all: registered still counts.
        let withoutNumber = identity(vatRegistered: true)
        #expect(withoutNumber.vatNumber.isEmpty)
        #expect(withoutNumber.isVATRegistered)
    }
}
