// ReportBuilder.swift
//
// Computes the annual report of a fiscal year, with the previous year as
// comparison, from the ledger, the assets, the archived invoices and the
// balance-sheet figures typed in per year.
//
// Bookings are cash-based (a customer payment is income when it is received).
// As ESTV Form 15a does for the revenue and the cost of goods, the statements
// add the goods taken for private use (Ziffer 1 b), the change in customer
// receivables (invoices unpaid on 31 December plus those not invoiced through
// the app), the change in work in progress, the change in the stock of goods
// and materials (Ziffer 2) and the change in unpaid supplier invoices, so the
// year shows what it earned and used rather than only what was paid. Other
// receivables (deposits, loans granted) and loans taken are on the balance
// sheet only: paying or receiving them is not income or expense.

import CoreData
import Foundation

struct AnnualReportBuilder {
    let year: Int
    /// Bookings of every year; the builder picks the ones it needs.
    let bookings: [ReportTransaction]
    /// Every asset, each with its own first-year rule.
    let assets: [DepreciableAsset]
    /// Every archived document (invoices and reports).
    let invoices: [SavedDocument]
    let balanceStore: BalanceSheetStore
    let identity: ReportIdentity
    /// When the year was closed, if it was and the date can be read.
    let closedOn: Date?
    /// Whether the year is closed, also when its closing date cannot be read
    /// (`FiscalYearLock.isClosed`).
    let isClosed: Bool
    /// The stored list of closed years cannot be read at all, so every year
    /// reads as open (`FiscalYearLock.isStoredValueDamaged`).
    let closedYearsUnreadable: Bool
    let generatedAt: Date
    /// The VAT on the year's invoices from the app, which the caller reads
    /// from the archive (`InvoicedVAT.of`); the report states it for a
    /// VAT-registered business.
    var invoicedVAT: InvoicedVAT? = nil
    /// Every closed year (`FiscalYearLock.closedYears`). Year-end figures
    /// that cannot be read can be started over only when neither their year
    /// nor the following one, which starts from them, is closed.
    var closedYears: Set<Int> = []
    /// The marks of the categories (Manage Categories): the goods payments
    /// of Form 15a, Ziffer 2 b, and the income that is not VAT turnover.
    var categoryMarks = CategoryMarks()

    /// `isClosed` defaults to whether there is a closing date.
    init(
        year: Int,
        bookings: [ReportTransaction],
        assets: [DepreciableAsset],
        invoices: [SavedDocument],
        balanceStore: BalanceSheetStore,
        identity: ReportIdentity,
        closedOn: Date? = nil,
        isClosed: Bool? = nil,
        closedYearsUnreadable: Bool = false,
        generatedAt: Date = .now
    ) {
        self.year = year
        self.bookings = bookings
        self.assets = assets
        self.invoices = invoices
        self.balanceStore = balanceStore
        self.identity = identity
        self.closedOn = closedOn
        self.isClosed = isClosed ?? (closedOn != nil)
        self.closedYearsUnreadable = closedYearsUnreadable
        self.generatedAt = generatedAt
    }

    /// From the stored entries; each asset keeps the first-year rule it was
    /// recorded with. Which entries carry a receipt is read as object IDs
    /// (`LedgerQuery.receiptIDsRequest`): SQLite tests the receipt column
    /// itself, so no receipt is loaded and rows saved by 1.x without a
    /// receipt type count too.
    init(
        year: Int,
        transactions: [TransactionItem],
        assets: [AssetItem],
        invoices: [SavedDocument],
        balanceStore: BalanceSheetStore,
        identity: ReportIdentity,
        closedOn: Date? = nil,
        isClosed: Bool? = nil,
        closedYearsUnreadable: Bool = false,
        generatedAt: Date = .now
    ) {
        let withReceipt = transactions.first?.managedObjectContext
            .flatMap { try? Set($0.fetch(LedgerQuery.receiptIDsRequest())) }
        self.init(
            year: year,
            bookings: transactions.compactMap { item in
                ReportTransaction(item, hasReceipt: withReceipt.map { $0.contains(item.objectID) })
            },
            assets: assets.map { $0.depreciable() },
            invoices: invoices,
            balanceStore: balanceStore,
            identity: identity,
            closedOn: closedOn,
            isClosed: isClosed,
            closedYearsUnreadable: closedYearsUnreadable,
            generatedAt: generatedAt
        )
    }

    func build() -> AnnualReport {
        let current = incomeFigures(for: year)
        let balance = closingBalance(of: year)
        let opening = openingBalance(of: year)
        // Whether there is a comparison column depends on the previous year's
        // own activity; its figures end on the balance this report shows for
        // that 31 December, so both previous-year columns agree even when the
        // previous year has no year-end figures and this year's opening
        // values stand in for them. A stock that only this year's opening
        // value gives was not part of the previous year's statements, so its
        // column ends without it, as its own report does.
        let previousYearEnd = opening.stockIsOpeningValue ? closingBalance(of: year - 1) : opening
        let previous = incomeFigures(for: year - 1).hasActivity
            ? incomeFigures(for: year - 1, endingWith: previousYearEnd)
            : nil
        let inputs = balanceStore.inputs(for: year) ?? BalanceSheetInputs()

        // Private movements and the equity they explain.
        var withdrawals = recordedPrivateEntries(of: .privateWithdrawal) + vehicleShareEntries() + assetWithdrawalEntries()
            + ownGoodsUseEntries(inputs)
        var contributions = recordedPrivateEntries(of: .privateContribution)
        let explained = Money.roundToCents(
            opening.equity + current.result
                + Money.sumOfRounded(contributions.map(\.amount)) - Money.sumOfRounded(withdrawals.map(\.amount))
        )
        let unexplained = Money.roundToCents(balance.equity - explained)
        // A difference that comes from a missing figure is never booked as
        // private money; the stored choice waits until the figures are in.
        let blocker = privateBalancingBlocker(balance: balance, opening: opening)
        let treatsDifferenceAsPrivate = inputs.treatDifferenceAsPrivate && blocker == nil
        if treatsDifferenceAsPrivate, unexplained != 0 {
            let isWithdrawal = unexplained < 0
            let entry = PrivateEntry(
                id: "balancingDifference", source: .balancingDifference(isWithdrawal: isWithdrawal),
                date: nil, voucherLabel: nil, text: "", amount: abs(unexplained)
            )
            if isWithdrawal { withdrawals.append(entry) } else { contributions.append(entry) }
        }
        let privateStatement = PrivateStatement(withdrawals: withdrawals, contributions: contributions)
        let equity = EquityReconciliation(
            openingEquity: opening.equity,
            result: current.result,
            contributions: privateStatement.totalContributions,
            withdrawals: privateStatement.totalWithdrawals,
            closingPerBalanceSheet: balance.equity,
            unexplainedDifference: unexplained,
            isDifferenceTreatedAsPrivate: treatsDifferenceAsPrivate,
            privateBalancingBlocker: blocker,
            openingIsUnreadable: opening.isUnreadable,
            closingIsUnreadable: balance.isUnreadable
        )

        let schedule = assets
            .compactMap { $0.scheduleRow(forYear: year) }
            .sorted { ($0.purchaseDate, $0.name, $0.id) < ($1.purchaseDate, $1.name, $1.id) }

        let receivables = ReceivablesList(
            invoices: ThresholdRevenue.openInvoices(atEndOf: year, in: invoices).map(ReceivableEntry.init(document:)),
            customerReceivables: inputs.figure(.otherReceivables).receivables(of: .customer),
            untrackedInvoiceCount: untrackedInvoices(upTo: year)
        )
        let yearEndLists = YearEndLists(inputs: inputs, isUnreadable: balanceStore.isUnreadable(year))

        let yearBookings = bookings(in: year)
        let logbook = LogbookSummary(trips: yearBookings.filter { $0.isCarExpense && $0.kilometres > 0 })

        // The dashboard's computation, so both show the same revenue. It
        // equals the income bookings plus the changes in trade receivables
        // and in work in progress on the income statement (not the goods
        // taken for private use; see `ThresholdRevenue`), except in a year
        // without year-end figures of its own whose following year has
        // opening values: the revenue then ends on those opening values, as
        // the following year's report does, while this year's statements show
        // its 31 December as not entered.
        // The invoices open at a year end count as their payments are booked.
        let payments = InvoicePayments(bookings: bookings)
        let standing = ThresholdRevenue.standing(
            of: year, incomeByCategory: current.incomeByCategory, documents: invoices, balanceStore: balanceStore,
            payments: payments, marks: categoryMarks, businessStart: identity.businessStart
        )
        let previousStanding = previous.map { figures in
            ThresholdRevenue.standing(
                of: year - 1, incomeByCategory: figures.incomeByCategory, documents: invoices,
                balanceStore: balanceStore, payments: payments, marks: categoryMarks,
                businessStart: identity.businessStart
            )
        }

        // Form 15a, Ziffern 2 and 3, from the balance sheets the income
        // statement used.
        let costOfGoods = Form15aCostOfGoods(figures: current, opening: opening, closing: balance, marks: categoryMarks)
        // A business without goods never enters a stock, so a stock that is
        // not entered matters only where one is expected: after a stock on
        // 1 January or earlier, or with payments for goods this year.
        let stockIsExpected = (opening.stock ?? 0) != 0 || costOfGoods.payments != 0 || stockEnteredBefore()
        let openingStockIsExpected = (balance.stock ?? 0) != 0 && existedBefore(opening: opening)

        let archivedVersions = ReportArchive.versions(of: year, in: invoices)

        let checks = makeChecks(
            balance: balance, opening: opening, equity: equity, schedule: schedule,
            receivables: receivables, yearEndLists: yearEndLists, standing: standing,
            previousStanding: previousStanding, stockIsExpected: stockIsExpected,
            openingStockIsExpected: openingStockIsExpected, archivedVersions: archivedVersions
        )

        return AnnualReport(
            year: year,
            identity: identity,
            generatedAt: generatedAt,
            current: current,
            previous: previous,
            revenueLines: revenueLines(current: current, previous: previous),
            expenseLines: expenseLines(current: current, previous: previous),
            balance: balance,
            openingBalance: opening,
            privateStatement: privateStatement,
            equity: equity,
            schedule: schedule,
            receivables: receivables,
            yearEndLists: yearEndLists,
            logbook: logbook,
            journal: yearBookings.filter { $0.kind != nil },
            standing: standing,
            previousStanding: previousStanding,
            costOfGoods: costOfGoods,
            stockIsExpected: stockIsExpected,
            openingStockIsExpected: openingStockIsExpected,
            ownGoodsUseIsExpected: ownGoodsUseEnteredBefore(),
            ownGoodsUseFigure: inputs.figure(.ownGoodsUse),
            checks: ReportCheck.sorted(checks),
            closedOn: isClosed ? closedOn : nil,
            isClosed: isClosed,
            archivedVersions: archivedVersions,
            invoicedVAT: invoicedVAT
        )
    }

    // MARK: - Income statement

    /// Bookings of `year` in journal order.
    private func bookings(in year: Int) -> [ReportTransaction] {
        bookings.filter { $0.fiscalYear == year }.sorted(by: ReportTransaction.journalOrder)
    }

    /// The income statement of `year`. Its changes in receivables, work in
    /// progress, stock and payables run up to `yearEnd`, by default the
    /// year's own 31 December figures.
    func incomeFigures(for year: Int, endingWith yearEnd: BalanceSheet? = nil) -> IncomeFigures {
        var income: [String: [Double]] = [:]
        var expenses: [String: [Double]] = [:]
        // Private kinds never reach the income statement.
        for booking in bookings where booking.fiscalYear == year {
            switch booking.kind {
            case .income: income[booking.category, default: []].append(booking.amount)
            case .expense: expenses[booking.category, default: []].append(booking.amount)
            case .privateWithdrawal, .privateContribution, .none: break
            }
        }

        let closing = yearEnd ?? closingBalance(of: year)
        let opening = openingBalance(of: year)
        let disposalResults = assets.map { $0.disposalGainOrLoss(forYear: year) }
        // A change against figures that cannot be read is unknown; it is left
        // out rather than computed against 0.
        let isKnown = !closing.isUnreadable && !opening.isUnreadable
        func change(_ end: Double, _ start: Double) -> Double { isKnown ? Money.roundToCents(end - start) : 0 }

        return IncomeFigures(
            year: year,
            incomeByCategory: income.mapValues { Money.sumOfRounded($0) },
            expenseByCategory: expenses.mapValues { Money.sumOfRounded($0) },
            // 0 while the year's stored figures cannot be read; the checks
            // say so.
            ownGoodsUse: balanceStore.inputs(for: year)?.figure(.ownGoodsUse).total ?? 0,
            receivablesChange: change(closing.receivables, opening.receivables),
            workInProgressChange: change(closing.workInProgress, opening.workInProgress),
            // Start minus end: a stock that went down is an expense.
            stockChange: change(opening.stock ?? 0, closing.stock ?? 0),
            payablesChange: change(closing.payables ?? 0, opening.payables ?? 0),
            depreciation: Money.sumOfRounded(assets.map { $0.depreciation(forYear: year) }),
            disposalGain: Money.sumOfRounded(disposalResults.filter { $0 > 0 }),
            disposalLoss: Money.sumOfRounded(disposalResults.filter { $0 < 0 }.map(abs)),
            vehiclePrivateShare: Money.sumOfRounded(assets.map { $0.vehiclePrivateShare(forYear: year) })
        )
    }

    private func revenueLines(current: IncomeFigures, previous: IncomeFigures?) -> [ReportLine] {
        categoryLines(current.incomeByCategory, previous?.incomeByCategory, hasPrevious: previous != nil,
                      entryKind: .income) {
            .income(category: $0)
        } + specialLines([
            (.ownGoodsUse, current.ownGoodsUse, previous?.ownGoodsUse),
            (.receivablesChange, current.receivablesChange, previous?.receivablesChange),
            (.workInProgressChange, current.workInProgressChange, previous?.workInProgressChange),
            (.disposalGain, current.disposalGain, previous?.disposalGain),
        ])
    }

    private func expenseLines(current: IncomeFigures, previous: IncomeFigures?) -> [ReportLine] {
        categoryLines(current.expenseByCategory, previous?.expenseByCategory, hasPrevious: previous != nil,
                      entryKind: .expense) {
            .expense(category: $0)
        } + specialLines([
            (.stockChange, current.stockChange, previous?.stockChange),
            (.payablesChange, current.payablesChange, previous?.payablesChange),
            (.depreciation, current.depreciation, previous?.depreciation),
            (.disposalLoss, current.disposalLoss, previous?.disposalLoss),
            (.vehiclePrivateShare, -current.vehiclePrivateShare, previous.map { -$0.vehiclePrivateShare }),
        ])
    }

    /// One line per category of either year, largest first; ties by name so
    /// the order never changes between two renderings. The line without a
    /// category says "(ohne Kategorie)" when a category of the user has its
    /// name, so no two lines read alike.
    private func categoryLines(
        _ current: [String: Double],
        _ previous: [String: Double]?,
        hasPrevious: Bool,
        entryKind: TransactionKind,
        kind: (String) -> ReportLine.Kind
    ) -> [ReportLine] {
        let categories = Set(current.keys).union(previous.map { Array($0.keys) } ?? [])
        let qualifies = categories.contains { CategoryDisplay.collidesWithUncategorizedLine($0, kind: entryKind) }
        return categories
            .map { category in
                (category: category, line: ReportLine(
                    kind: kind(category),
                    amount: current[category] ?? 0,
                    previousAmount: hasPrevious ? (previous?[category] ?? 0) : nil,
                    qualifiesUncategorized: qualifies && category.isEmpty
                ))
            }
            .sorted { lhs, rhs in
                let left = (-lhs.line.amount, -(lhs.line.previousAmount ?? 0), lhs.line.germanLabel, lhs.category)
                let right = (-rhs.line.amount, -(rhs.line.previousAmount ?? 0), rhs.line.germanLabel, rhs.category)
                return left < right
            }
            .map(\.line)
    }

    /// The lines that are not zero in both years.
    private func specialLines(_ lines: [(ReportLine.Kind, Double, Double?)]) -> [ReportLine] {
        lines
            .filter { $0.1 != 0 || ($0.2 ?? 0) != 0 }
            .map { ReportLine(kind: $0.0, amount: $0.1, previousAmount: $0.2) }
    }

    // MARK: - Balance sheets

    /// 31 December of `year` from the year's own figures.
    func closingBalance(of year: Int) -> BalanceSheet {
        let inputs = balanceStore.inputs(for: year) ?? BalanceSheetInputs()
        return BalanceSheet(
            year: year,
            source: .closingInputs,
            liquidAssets: inputs.figure(.liquidAssets).total,
            invoiceReceivables: invoiceReceivables(atEndOf: year),
            listedReceivables: listedReceivables(inputs, opening: false),
            stock: inputs.figure(.stock).total,
            fixedAssets: fixedAssets(atEndOf: year),
            payables: inputs.figure(.payables).total,
            liabilities: inputs.figure(.liabilities).total,
            isUnreadable: balanceStore.isUnreadable(year),
            goodsDebts: inputs.figure(.payables).goodsDebts
        )
    }

    /// 31 December of the year before `year`: that year's closing figures,
    /// or `year`'s opening figures when the previous year has none. A
    /// previous year without a stock of its own takes the stock from
    /// `year`'s opening value, if one is entered.
    func openingBalance(of year: Int) -> BalanceSheet {
        guard balanceStore.usesOpeningValues(for: year) else {
            var sheet = closingBalance(of: year - 1)
            if balanceStore.usesOpeningStock(for: year),
               let stock = balanceStore.inputs(for: year)?.figure(.stock, opening: true).total {
                sheet.stock = stock
                sheet.stockIsOpeningValue = true
            }
            return sheet
        }
        let inputs = balanceStore.inputs(for: year) ?? BalanceSheetInputs()
        return BalanceSheet(
            year: year - 1,
            source: .openingInputs,
            liquidAssets: inputs.figure(.liquidAssets, opening: true).total,
            invoiceReceivables: invoiceReceivables(atEndOf: year - 1),
            listedReceivables: listedReceivables(inputs, opening: true),
            stock: inputs.figure(.stock, opening: true).total,
            fixedAssets: fixedAssets(atEndOf: year - 1),
            payables: inputs.figure(.payables, opening: true).total,
            liabilities: inputs.figure(.liabilities, opening: true).total,
            isUnreadable: balanceStore.isUnreadable(year),
            goodsDebts: inputs.figure(.payables, opening: true).goodsDebts
        )
    }

    /// The receivables list by kind; nil when it is not entered.
    private func listedReceivables(_ inputs: BalanceSheetInputs, opening: Bool) -> ReceivableTotals? {
        inputs.figure(.otherReceivables, opening: opening).isEntered ? inputs.receivables(opening: opening) : nil
    }

    private func fixedAssets(atEndOf year: Int) -> Double {
        Money.sumOfRounded(assets.map { $0.bookValue(atEndOfYear: year) })
    }

    /// Invoices unpaid on 31 December of `year`.
    private func invoiceReceivables(atEndOf year: Int) -> Double {
        Money.sumOfRounded(ThresholdRevenue.openInvoices(atEndOf: year, in: invoices).map { $0.total ?? 0 })
    }

    /// Invoices issued by the end of `year` whose payment status is unknown
    /// (archived before 2.0) and that are not cancelled.
    private func untrackedInvoices(upTo year: Int) -> Int {
        let end = FiscalCalendar.yearBounds(year).end
        return invoices.filter {
            $0.type == .invoice && !$0.isTracked && $0.cancelledDate == nil && ($0.invoiceDate ?? $0.date) < end
        }.count
    }

    // MARK: - Private movements

    private func recordedPrivateEntries(of kind: TransactionKind) -> [PrivateEntry] {
        bookings(in: year)
            .filter { $0.kind == kind }
            .map {
                PrivateEntry(
                    id: $0.id, source: .booking, date: $0.date, voucherLabel: $0.voucherLabel,
                    text: $0.text.isEmpty ? kind.germanLabel : $0.text, amount: $0.amount
                )
            }
    }

    /// The flat private share of each vehicle: a withdrawal in kind.
    private func vehicleShareEntries() -> [PrivateEntry] {
        assets
            .filter { $0.vehiclePrivateShare(forYear: year) > 0 }
            .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
            .map {
                PrivateEntry(
                    id: "vehicleShare:\($0.id)", source: .vehiclePrivateShare(assetName: $0.name),
                    date: nil, voucherLabel: nil, text: "", amount: $0.vehiclePrivateShare(forYear: year)
                )
            }
    }

    /// Goods taken for private use this year, one entry per line of the
    /// year's list (a total entered without lines is one entry).
    private func ownGoodsUseEntries(_ inputs: BalanceSheetInputs) -> [PrivateEntry] {
        func entry(_ index: Int, _ name: String, _ note: String, _ amount: Double) -> PrivateEntry {
            PrivateEntry(
                id: "ownGoodsUse:\(index)", source: .ownGoodsUse(name: name, note: note),
                date: nil, voucherLabel: nil, text: "", amount: Money.roundToCents(amount)
            )
        }
        switch inputs.figure(.ownGoodsUse) {
        case .notEntered: return []
        case .notItemised(let total): return [entry(0, "", "", total)]
        case .itemised(let lines):
            return lines.enumerated().map { entry($0.offset, $0.element.name, $0.element.note, $0.element.amount) }
        }
    }

    /// Assets taken into private use this year, at their market value.
    private func assetWithdrawalEntries() -> [PrivateEntry] {
        assets
            .filter { $0.disposalYear == year && $0.disposalKind == .privateWithdrawal }
            .sorted { ($0.effectiveDisposalDate ?? .distantPast, $0.name) < ($1.effectiveDisposalDate ?? .distantPast, $1.name) }
            .map {
                PrivateEntry(
                    id: "assetWithdrawal:\($0.id)", source: .assetWithdrawal(assetName: $0.name),
                    date: $0.effectiveDisposalDate, voucherLabel: nil, text: "",
                    amount: Money.roundToCents($0.disposalProceeds)
                )
            }
    }

    /// Whether the latest stock entered before this year was not zero: the
    /// stock on 31 December, then on 1 January, of each earlier year, latest
    /// first. A business that had a stock is expected to have one still,
    /// also when a year in between has a stock entered on 1 January only;
    /// after a stock entered as none (zero) it is not.
    private func stockEnteredBefore() -> Bool {
        let earlier = balanceStore.storedYears().filter { $0 < year }.sorted(by: >)
        for earlierYear in earlier {
            guard let inputs = balanceStore.inputs(for: earlierYear) else { continue }
            for opening in [false, true] {
                if let total = inputs.figure(.stock, opening: opening).total { return total != 0 }
            }
        }
        return false
    }

    /// Whether the latest earlier year that has goods taken for private use
    /// entered had any: a year after one with goods taken is expected to
    /// have them too, one after an explicit "none" is not.
    private func ownGoodsUseEnteredBefore() -> Bool {
        let earlier = balanceStore.storedYears().filter { $0 < year }.sorted(by: >)
        for earlierYear in earlier {
            let figure = balanceStore.inputs(for: earlierYear)?.figure(.ownGoodsUse) ?? .notEntered
            if let total = figure.total { return total != 0 }
        }
        return false
    }

    // MARK: - Equity difference

    /// Whether the business has a past before `year` that its opening balance
    /// should show: earlier bookings, or assets or invoices still on the books.
    private func existedBefore(opening: BalanceSheet) -> Bool {
        bookings.contains { $0.fiscalYear < year } || opening.fixedAssets != 0 || opening.invoiceReceivables != 0
    }

    /// Starting over the unreadable `years`, offered only when the stored
    /// value is not damaged as a whole and no closed year depends on their
    /// figures (`BalanceSheetStore.yearsBlockingStartOver(of:isClosed:)`).
    private func startOverAction(for years: [Int]) -> ReportCheck.Action? {
        guard !balanceStore.contents().isDamaged else { return nil }
        let isClosed = { (year: Int) in self.closedYears.contains(year) || (year == self.year && self.isClosed) }
        guard years.allSatisfy({ balanceStore.yearsBlockingStartOver(of: $0, isClosed: isClosed).isEmpty }) else {
            return nil
        }
        return .startOver(years: years)
    }

    /// Whether the year starts from opening values of which none are entered,
    /// although the business existed before.
    private func isOpeningBalanceMissing(_ opening: BalanceSheet) -> Bool {
        opening.source == .openingInputs && !opening.hasEnteredValues && existedBefore(opening: opening)
    }

    /// What keeps the equity difference from being shown as private: figures
    /// that cannot be read, then a missing bank balance, debts or opening
    /// balance, in that order. Against figures that cannot be read, the
    /// difference is unknown, not private money.
    private func privateBalancingBlocker(balance: BalanceSheet, opening: BalanceSheet) -> PrivateBalancingBlocker? {
        if balance.isUnreadable || opening.isUnreadable { return .balanceUnreadable }
        if balance.liquidAssets == nil { return .liquidAssetsMissing }
        if balance.payables == nil || balance.liabilities == nil { return .debtsMissing }
        if isOpeningBalanceMissing(opening) { return .openingBalanceMissing }
        return nil
    }

    // MARK: - Double bookings

    /// How far apart an asset's purchase or sale and a booking of the same
    /// amount may be to look like the same payment.
    static let doubleBookingWindow: TimeInterval = 31 * 24 * 60 * 60
    /// Amounts this close count as the same (rounding, small fees).
    static let doubleBookingTolerance = 1.0

    /// Bookings of the year that look like an asset purchase booked as an
    /// expense (the asset is deducted through depreciation) or a sale's
    /// proceeds booked as income (the sale counts through the disposal gain
    /// or loss): the same amount within a month of the purchase or sale.
    func possibleDoubleBookings(in yearBookings: [ReportTransaction]) -> [ReportTransaction] {
        func matches(_ booking: ReportTransaction, _ date: Date?, _ amount: Double) -> Bool {
            guard let date, amount > Self.doubleBookingTolerance else { return false }
            return abs(date.timeIntervalSince(booking.date)) <= Self.doubleBookingWindow
                && abs(Money.roundToCents(amount) - booking.amount) <= Self.doubleBookingTolerance
        }
        return yearBookings.filter { booking in
            switch booking.kind {
            case .expense:
                return assets.contains { matches(booking, $0.purchaseDate, $0.purchasePrice) }
            case .income:
                return assets.contains {
                    $0.disposalKind == .sale && matches(booking, $0.effectiveDisposalDate, $0.disposalProceeds)
                }
            case .privateWithdrawal, .privateContribution, .none:
                return false
            }
        }
    }

    // MARK: - Checks

    private func makeChecks(
        balance: BalanceSheet,
        opening: BalanceSheet,
        equity: EquityReconciliation,
        schedule: [AssetScheduleRow],
        receivables: ReceivablesList,
        yearEndLists: YearEndLists,
        standing: ThresholdYearStanding,
        previousStanding: ThresholdYearStanding?,
        stockIsExpected: Bool,
        openingStockIsExpected: Bool,
        archivedVersions: [SavedDocument]
    ) -> [ReportCheck] {
        var checks: [ReportCheck] = []
        let yearBookings = bookings(in: year)

        if let previousStanding, previousStanding.isReached(.fullBookkeeping) {
            checks.append(ReportCheck(
                .fullBookkeepingRequired(previousYear: year - 1, revenue: previousStanding.revenue), .error
            ))
        }

        // The exemption ends after the fiscal year in which the VAT turnover
        // reached the threshold (MWSTG Art. 14 Abs. 3, MWSTV Art. 9 Abs. 3):
        // liable from 1 January, to register within 30 days (Art. 66 Abs. 1).
        if !identity.isVATRegistered, let previousStanding, previousStanding.isReached(.vatLiability) {
            checks.append(ReportCheck(
                .vatLiableFromStartOfYear(previousYear: year - 1, vatRevenue: previousStanding.vatRevenue,
                                          convertedRevenue: previousStanding.convertedVATRevenue),
                .warning
            ))
        }

        // Without the bank balance the difference says nothing new: the
        // missing figure is flagged on its own. Against figures that cannot
        // be read there is no difference to speak of; the error below says
        // why.
        if !equity.isUnknown, equity.unexplainedDifference != 0, balance.liquidAssets != nil {
            checks.append(equity.isDifferenceTreatedAsPrivate
                ? ReportCheck(.equityDifferenceShownAsPrivate(equity.unexplainedDifference), .info)
                : ReportCheck(.equityDifference(equity.unexplainedDifference), .warning, action: .reviewEquity))
        }

        // Figures that cannot be read are unknown, not missing: one error
        // instead of the checks for figures not entered.
        let unreadableYears = [balance, opening].filter(\.isUnreadable).map(\.storedYear)
        if !unreadableYears.isEmpty {
            let years = Array(Set(unreadableYears)).sorted()
            checks.append(ReportCheck(
                .balanceFiguresUnreadable(years: years), .error, action: startOverAction(for: years)
            ))
        }

        if balance.liquidAssets == nil, !balance.isUnreadable {
            checks.append(ReportCheck(.liquidAssetsMissing, .warning, action: .enterBalanceSheet))
        }
        if balance.payables == nil || balance.liabilities == nil, !balance.isUnreadable {
            checks.append(ReportCheck(.debtsNotEntered, .info, action: .enterBalanceSheet))
        }

        if isOpeningBalanceMissing(opening), !opening.isUnreadable {
            checks.append(ReportCheck(.openingBalanceMissing(previousYear: year - 1), .warning, action: .enterBalanceSheet))
        }

        // Only a business that keeps goods or materials enters a stock, so a
        // stock that is not entered is flagged only where one is expected:
        // next to one that is entered, or in a year with payments for goods
        // and materials. At the start without the end, the whole stock counts
        // as used up; at the end without the start, as bought this year.
        if !balance.isUnreadable, !opening.isUnreadable {
            if balance.stock == nil, stockIsExpected {
                checks.append(ReportCheck(.stockNotEntered, isClosed ? .info : .warning,
                                          action: .enterBalanceSheet))
            }
            // While the year is open, a warning: without the stock on 1
            // January, the year's profit is too high by that stock.
            if opening.stock == nil, openingStockIsExpected {
                checks.append(ReportCheck(.openingStockNotEntered(previousYear: year - 1), isClosed ? .info : .warning,
                                          action: .enterBalanceSheet))
            }
        }

        // A filed and closed year is not pushed to change; it is still noted.
        if !yearEndLists.notItemised.isEmpty {
            checks.append(ReportCheck(
                .figuresNotItemised(yearEndLists.notItemised.count), isClosed ? .info : .warning,
                action: .enterBalanceSheet
            ))
        }

        if receivables.untrackedInvoiceCount > 0 {
            checks.append(ReportCheck(.untrackedInvoices(receivables.untrackedInvoiceCount), .warning, action: .showArchive))
        }

        let withoutReceipt = yearBookings.filter { $0.kind == .expense && !$0.hasReceipt }.count
        if withoutReceipt > 0 {
            checks.append(ReportCheck(.expensesWithoutReceipt(withoutReceipt), .warning, action: .showTransactions))
        }

        // ESTV Wegleitung 15b: the records of the expenses name the date,
        // the recipient and the kind of each expense.
        let withoutCounterparty = yearBookings.filter { $0.kind == .expense && $0.counterparty.isEmpty }.count
        if withoutCounterparty > 0 {
            checks.append(ReportCheck(.expensesWithoutCounterparty(withoutCounterparty), .info, action: .showTransactions))
        }
        let withoutCategory = yearBookings.filter { $0.kind == .expense && $0.category.isEmpty }.count
        if withoutCategory > 0 {
            checks.append(ReportCheck(.expensesWithoutCategory(withoutCategory), .info, action: .showTransactions))
        }

        let unknownTypes = yearBookings.filter { $0.kind == nil }.count
        if unknownTypes > 0 {
            checks.append(ReportCheck(.unknownEntryTypes(unknownTypes), .warning, action: .showTransactions))
        }

        let doubleBookings = possibleDoubleBookings(in: yearBookings).count
        if doubleBookings > 0 {
            checks.append(ReportCheck(.possibleDoubleBookings(doubleBookings), .warning, action: .showTransactions))
        }

        let aboveNormal = schedule.filter(\.exceedsNormalRate).count
        if aboveNormal > 0 {
            checks.append(ReportCheck(.ratesAboveNormal(aboveNormal), .warning, action: .showAssets))
        }

        let inferred = schedule.filter(\.classIsInferred).count
        if inferred > 0 {
            checks.append(ReportCheck(.assetsWithoutClass(inferred), .info, action: .showAssets))
        }

        // Only the thresholds that apply: none for VAT once registered.
        for threshold in standing.reachedThresholds(isVATRegistered: identity.isVATRegistered).reversed() {
            let kind = ReportCheck.Kind.revenueThreshold(
                threshold, revenue: threshold == .vatLiability ? standing.vatRevenue : standing.revenue,
                convertedRevenue: threshold == .vatLiability ? standing.convertedVATRevenue : nil
            )
            switch threshold {
            case .fullBookkeeping, .vatLiability:
                checks.append(ReportCheck(kind, .warning))
            case .commercialRegister:
                checks.append(ReportCheck(kind, .info))
            }
        }

        if !equity.isUnknown, equity.unexplainedDifference == 0 {
            checks.append(ReportCheck(.equityReconciled, .ok))
        }

        // A year that has not ended is neither archived nor closed yet; the
        // checklist does not push for either.
        let inProgress = year >= FiscalCalendar.year(of: generatedAt)
        if let latest = archivedVersions.last {
            checks.append(ReportCheck(.archived(number: latest.number, archivedOn: latest.archivedAt ?? latest.date), .ok))
        } else if !inProgress {
            checks.append(ReportCheck(.notArchived, .info, action: .generatePDF))
        }

        // Without the stored list of closed years, every year reads as open.
        if closedYearsUnreadable {
            checks.append(ReportCheck(.closedYearsUnreadable, .warning))
        }
        if isClosed {
            checks.append(ReportCheck(.yearClosed(closedOn), .ok))
        } else if inProgress {
            checks.append(ReportCheck(.yearInProgress, .info))
        } else {
            checks.append(ReportCheck(.yearOpen, .info, action: .closeYear))
        }

        return checks
    }
}
