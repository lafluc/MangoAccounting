// ReportModel.swift
//
// The annual report (Jahresrechnung) of one fiscal year as plain values.
//
// With simplified bookkeeping (Art. 957 Abs. 2 OR) the tax return asks for
// three statements — income and expenses, the asset position, and private
// withdrawals and contributions (Art. 125 Abs. 2 lit. b DBG, ESTV Form 15a) —
// and depreciation counts only when it is shown in a depreciation table
// (Art. 28 Abs. 1 DBG). This model holds those statements plus the lists the
// tax office may ask for (open receivables, logbook, journal).
// `AnnualReportBuilder` computes it, `ReportGenerator` prints it in German and
// the Annual Report tab summarises it in the app's language. The app prepares
// the statements; it does not certify them.

import Foundation

// MARK: - Owner

/// The owner and business as printed on the report.
struct ReportIdentity: Hashable {
    var ownerName: String
    var firmName: String
    /// Street and town lines, without the name.
    var addressLines: [String]
    /// "CHE-123.456.789", or empty.
    var uid: String
    /// "CHE-123.456.789 MWST" when registered for VAT, otherwise empty.
    var vatNumber: String
    /// Registered for VAT, as set in Settings — also when no number is
    /// entered.
    var isVATRegistered: Bool
    /// The day the business started, as set in Settings; not printed. In
    /// that year the VAT turnover is converted to a full year
    /// (`BusinessStart`).
    var businessStart: Date?

    /// `isVATRegistered` nil: registered when there is a VAT number.
    init(
        ownerName: String = "",
        firmName: String = "",
        addressLines: [String] = [],
        uid: String = "",
        vatNumber: String = "",
        isVATRegistered: Bool? = nil,
        businessStart: Date? = nil
    ) {
        self.ownerName = ownerName
        self.firmName = firmName
        self.addressLines = addressLines
        self.uid = uid
        self.vatNumber = vatNumber
        self.isVATRegistered = isVATRegistered ?? !vatNumber.isEmpty
        self.businessStart = businessStart
    }

    /// The business details from Settings.
    init(settings: UserSettings) {
        self = Self.fromSettings(
            name: settings.name,
            firmName: settings.firmName,
            address: settings.issuerAddress,
            legacyAddress: settings.address,
            uid: settings.uid,
            vatNumber: settings.vatNumber,
            vatRegistered: settings.vatRegistered,
            businessStart: BusinessStart.date(from: settings.businessStartDate)
        )
    }

    /// The mapping behind `init(settings:)`, from plain values.
    ///
    /// Without a structured address the legacy free-text address is split into
    /// lines; the UID is printed in its standard form; the VAT number only
    /// when registered — the UID with "MWST" if no separate number is entered.
    static func fromSettings(
        name: String,
        firmName: String,
        address: SwissAddress,
        legacyAddress: String,
        uid: String,
        vatNumber: String,
        vatRegistered: Bool,
        businessStart: Date? = nil
    ) -> ReportIdentity {
        let trimmed: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var lines = address.addressLines
        if lines.isEmpty {
            // Before the address was split into fields it was one free text.
            lines = legacyAddress
                .components(separatedBy: CharacterSet(charactersIn: "\n,"))
                .map(trimmed)
                .filter { !$0.isEmpty }
        }
        let uidText = trimmed(uid)
        let vatSource = trimmed(vatNumber).isEmpty ? uidText : trimmed(vatNumber)
        return ReportIdentity(
            ownerName: trimmed(name),
            firmName: trimmed(firmName),
            addressLines: lines,
            uid: UIDTools.formatted(uidText) ?? uidText,
            vatNumber: vatRegistered ? (UIDTools.vatFormatted(vatSource, language: "de") ?? vatSource) : "",
            isVATRegistered: vatRegistered,
            businessStart: businessStart
        )
    }

    /// The name the report is headed with: the firm name if there is one.
    var displayName: String {
        firmName.isEmpty ? ownerName : firmName
    }
}

// MARK: - Bookings

/// A booking as the report reads it: a value copy, so a report stays intact
/// while the ledger changes, and no receipt bytes are loaded.
struct ReportTransaction: Identifiable, Hashable {
    let id: String
    let date: Date
    let voucherNumber: Int
    /// "2026-007"; nil before a number is assigned.
    let voucherLabel: String?
    /// Nil for a stored type no version of the app writes.
    let kind: TransactionKind?
    let rawType: String
    /// The stored category, trimmed; empty when there is none.
    let category: String
    let text: String
    let counterparty: String
    /// In CHF, rounded to the rappen.
    let amount: Double
    let currencyCode: String
    let originalAmount: Double
    /// CHF per unit of the original currency; nil for CHF bookings.
    let exchangeRate: Double?
    let kilometres: Double
    let tripDetails: String
    let hasReceipt: Bool
    /// The number of the archived invoice this booking was recorded as the
    /// payment of, trimmed; empty when there is none.
    let linkedInvoiceNumber: String

    init(
        id: String = UUID().uuidString,
        date: Date,
        voucherNumber: Int = 0,
        voucherLabel: String? = nil,
        kind: TransactionKind?,
        rawType: String? = nil,
        category: String = "",
        text: String = "",
        counterparty: String = "",
        amount: Double,
        currencyCode: String = "CHF",
        originalAmount: Double? = nil,
        kilometres: Double = 0,
        tripDetails: String = "",
        hasReceipt: Bool = false,
        linkedInvoiceNumber: String = ""
    ) {
        let code = currencyCode.trimmingCharacters(in: .whitespaces).uppercased()
        let currency = code.isEmpty ? "CHF" : code
        let original = originalAmount ?? amount
        self.id = id
        self.date = date
        self.voucherNumber = voucherNumber
        self.voucherLabel = voucherLabel
            ?? VoucherNumbering.label(year: FiscalCalendar.year(of: date), number: voucherNumber)
        self.kind = kind
        self.rawType = rawType ?? kind?.rawValue ?? ""
        self.category = category.trimmingCharacters(in: .whitespacesAndNewlines)
        self.text = text
        self.counterparty = counterparty.trimmingCharacters(in: .whitespacesAndNewlines)
        self.amount = Money.roundToCents(amount)
        self.currencyCode = currency
        self.originalAmount = original
        self.exchangeRate = currency != "CHF" && original != 0 ? amount / original : nil
        self.kilometres = kilometres
        self.tripDetails = tripDetails.trimmingCharacters(in: .whitespacesAndNewlines)
        self.hasReceipt = hasReceipt
        self.linkedInvoiceNumber = linkedInvoiceNumber.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Nil for an entry without a date (the data model requires one).
    init?(_ item: TransactionItem) {
        self.init(item, hasReceipt: nil)
    }

    /// Nil for an entry without a date. `hasReceipt` comes from the object-ID
    /// fetch of the entries with receipt data (`LedgerQuery.receiptIDsRequest`);
    /// without it, a recorded receipt type or file name counts, which rows
    /// saved before the type existed do not carry.
    init?(_ item: TransactionItem, hasReceipt: Bool?) {
        guard let date = item.date else { return nil }
        self.init(
            id: item.id?.uuidString ?? item.objectID.uriRepresentation().absoluteString,
            date: date,
            voucherNumber: Int(item.voucherNumber),
            voucherLabel: item.voucherLabel,
            kind: item.kind,
            rawType: item.type,
            category: item.category ?? "",
            text: item.details ?? "",
            counterparty: item.counterparty ?? "",
            amount: item.amount,
            currencyCode: item.currencyCode ?? "",
            originalAmount: item.originalAmount,
            kilometres: item.carKilometers,
            tripDetails: item.tripDetails ?? "",
            // The receipt bytes are never read here.
            hasReceipt: hasReceipt ?? (item.billType != nil || !(item.billFilename ?? "").isEmpty),
            linkedInvoiceNumber: item.linkedInvoiceNumber ?? ""
        )
    }

    var fiscalYear: Int { FiscalCalendar.year(of: date) }

    var isForeignCurrency: Bool { currencyCode != "CHF" }

    /// A car-expense booking (the Fahrtenbuch is keyed on this category).
    var isCarExpense: Bool {
        kind == .expense && category == CategoryDisplay.carExpensesKey
    }

    /// Journal order: by date, then voucher number, then id.
    static func journalOrder(_ lhs: ReportTransaction, _ rhs: ReportTransaction) -> Bool {
        (lhs.date, lhs.voucherNumber, lhs.id) < (rhs.date, rhs.voucherNumber, rhs.id)
    }
}

// MARK: - Income statement

/// One fiscal year's income statement.
struct IncomeFigures: Hashable {
    let year: Int
    /// Income bookings per stored category ("" = none), each rounded.
    var incomeByCategory: [String: Double] = [:]
    var expenseByCategory: [String: Double] = [:]
    /// Naturalbezüge: goods taken from the business for private use during
    /// the year (ESTV Form 15a, Ziffer 1 b). Revenue on the income statement,
    /// and a private withdrawal; not part of the threshold revenue.
    var ownGoodsUse: Double = 0
    /// Trade receivables (open invoices and customer receivables) at the end
    /// of the year minus those at its start.
    var receivablesChange: Double = 0
    /// Work in progress at the end of the year minus that at its start.
    var workInProgressChange: Double = 0
    /// The stock of goods and materials at the start of the year minus that
    /// at its end, part of the cost of goods (ESTV Form 15a, Ziffer 2 a and
    /// d): positive when the stock went down.
    var stockChange: Double = 0
    /// Open payables at the end of the year minus those at its start.
    var payablesChange: Double = 0
    /// Total of the depreciation schedule.
    var depreciation: Double = 0
    var disposalGain: Double = 0
    /// A positive amount.
    var disposalLoss: Double = 0
    /// Flat private share of vehicle costs; a positive amount that reduces
    /// the expenses.
    var vehiclePrivateShare: Double = 0

    var incomeBookings: Double { Money.sumOfRounded(incomeByCategory.values) }
    var expenseBookings: Double { Money.sumOfRounded(expenseByCategory.values) }

    var totalRevenue: Double {
        Money.sumOfRounded([incomeBookings, ownGoodsUse, receivablesChange, workInProgressChange, disposalGain])
    }

    var totalExpenses: Double {
        Money.sumOfRounded([expenseBookings, stockChange, payablesChange, depreciation, disposalLoss,
                            -vehiclePrivateShare])
    }

    /// Profit (positive) or loss (negative).
    var result: Double { Money.roundToCents(totalRevenue - totalExpenses) }

    /// Whether the year has anything to show.
    var hasActivity: Bool {
        !incomeByCategory.isEmpty || !expenseByCategory.isEmpty
            || [ownGoodsUse, receivablesChange, workInProgressChange, stockChange, payablesChange, depreciation,
                disposalGain, disposalLoss, vehiclePrivateShare]
                .contains { $0 != 0 }
    }
}

/// A line of the income statement with the previous year's figure.
struct ReportLine: Identifiable, Hashable {
    enum Kind: Hashable {
        case income(category: String)
        case expense(category: String)
        case ownGoodsUse
        case receivablesChange
        case workInProgressChange
        /// Shown as an expense: the stock at the start minus that at the end.
        case stockChange
        case payablesChange
        case depreciation
        case disposalGain
        case disposalLoss
        /// Shown as a negative expense.
        case vehiclePrivateShare
    }

    let kind: Kind
    let amount: Double
    /// Nil when the report has no previous-year column.
    let previousAmount: Double?
    /// The line of the entries without a category in a statement that also
    /// has a category of the user with that line's name: its label adds "(no
    /// category)" (`CategoryDisplay.collidesWithUncategorizedLine`).
    var qualifiesUncategorized = false

    var id: Kind { kind }

    var germanLabel: String {
        switch kind {
        case .income(let category): return categoryLabel(category, kind: .income)
        case .expense(let category): return categoryLabel(category, kind: .expense)
        case .ownGoodsUse: return "Naturalbezüge aus dem eigenen Geschäft"
        case .receivablesChange: return "Veränderung Forderungen aus Lieferungen und Leistungen"
        case .workInProgressChange: return "Bestandesänderung angefangene Arbeiten"
        case .stockChange: return "Bestandesänderung Waren- und Materialvorräte (Anfangs- minus Endbestand)"
        case .payablesChange: return "Veränderung Verbindlichkeiten aus Lieferungen und Leistungen"
        // Never merged into a user category called "Abschreibungen".
        case .depreciation: return "Abschreibungen gemäss Abschreibungstabelle"
        case .disposalGain: return "Gewinn aus Abgang von Anlagevermögen"
        case .disposalLoss: return "Verlust aus Abgang von Anlagevermögen"
        case .vehiclePrivateShare: return "./. Privatanteil Fahrzeug"
        }
    }

    /// A category line's German label; the line without a category adds
    /// " (ohne Kategorie)" when `qualifiesUncategorized`.
    private func categoryLabel(_ category: String, kind: TransactionKind) -> String {
        let name = CategoryDisplay.germanName(category, kind: kind)
        return qualifiesUncategorized && category.isEmpty ? name + CategoryDisplay.germanNoCategorySuffix : name
    }
}

/// The VAT shown on the invoices the app wrote with an invoice date in a
/// fiscal year, cancelled ones left out, read from their stored invoice
/// data. An invoice without that data (archived before invoices kept it) or
/// not in CHF is counted apart: its VAT is not known here.
struct InvoicedVAT: Hashable {
    var amount: Double = 0
    /// Invoices whose VAT is in `amount`.
    var invoiceCount = 0
    /// Invoices of the year whose VAT is not known.
    var unknownCount = 0

    var hasInvoices: Bool { invoiceCount + unknownCount > 0 }

    static func of(year: Int, documents: [SavedDocument], draft: (SavedDocument) -> InvoiceDraft?) -> InvoicedVAT {
        var result = InvoicedVAT()
        var amounts: [Double] = []
        for document in documents where document.type == .invoice && document.cancelledDate == nil
            && FiscalCalendar.year(of: document.invoiceDate ?? document.date) == year {
            if (document.currency ?? "CHF") == "CHF", let draft = draft(document) {
                amounts.append(draft.vatTotal)
                result.invoiceCount += 1
            } else {
                result.unknownCount += 1
            }
        }
        result.amount = Money.sumOfRounded(amounts)
        return result
    }
}

// MARK: - Balance sheet

/// The balance sheet on 31 December of `year`.
///
/// Liquid assets, the receivables list, the stock, payables and loans come
/// from the user's year-end lists (nil = not entered, counted as 0 and
/// flagged); open invoices come from the archive and fixed assets from the
/// depreciation schedule. Equity is what remains; whether it is explained is the job of
/// `EquityReconciliation`.
struct BalanceSheet: Hashable {
    enum Source: Hashable {
        /// The year's own 31 December figures.
        case closingInputs
        /// The opening figures of the following year (used when this year has
        /// no 31 December figures; see `BalanceSheetStore.usesOpeningValues`).
        case openingInputs
    }

    let year: Int
    let source: Source
    let liquidAssets: Double?
    /// Open invoices from the archive.
    let invoiceReceivables: Double
    /// The list of receivables not invoiced through the app, by kind; nil
    /// when it is not entered.
    let listedReceivables: ReceivableTotals?
    /// Waren- und Materialvorräte; nil when not entered. Only a business that
    /// keeps goods or materials enters it, so a missing stock is not counted
    /// in `missingInputs`.
    var stock: Double?
    /// Book value of the fixed assets (depreciation schedule).
    let fixedAssets: Double
    let payables: Double?
    let liabilities: Double?
    /// The stored figures behind this date cannot be read (see
    /// `BalanceSheetStore.isUnreadable`): every figure but the fixed assets
    /// is unknown, and the statements say so instead of showing 0.
    var isUnreadable = false
    /// The stock is the following year's opening value although the other
    /// figures are this year's own: this year keeps no stock of its own
    /// (`BalanceSheetStore.usesOpeningStock(for:)`).
    var stockIsOpeningValue = false
    /// The part of `payables` owed for goods and materials (Warenschulden,
    /// ESTV Form 15a, Ziffer 2 c and d); nil when the payables are not
    /// entered or are one total without lines.
    var goodsDebts: Double? = nil

    /// The year under which the figures behind this date are stored: the
    /// year itself for its own 31 December figures, the following year for
    /// that year's opening values. A start-over or an unreadable mark
    /// concerns this year.
    var storedYear: Int { source == .openingInputs ? year + 1 : year }

    /// Forderungen aus Lieferungen und Leistungen: open invoices from the
    /// archive plus the customer receivables on the list.
    var receivables: Double { Money.sumOfRounded([invoiceReceivables, listedReceivables?.customer ?? 0]) }
    /// Angefangene Arbeiten: work done but not invoiced yet.
    var workInProgress: Double { listedReceivables?.workInProgress ?? 0 }
    /// Übrige Forderungen: deposits, loans granted, refunds due. Not revenue.
    var otherReceivables: Double { listedReceivables?.other ?? 0 }
    var currentAssets: Double {
        Money.sumOfRounded([liquidAssets ?? 0, receivables, workInProgress, otherReceivables, stock ?? 0])
    }
    var totalAssets: Double { Money.sumOfRounded([currentAssets, fixedAssets]) }
    var debt: Double { Money.sumOfRounded([payables ?? 0, liabilities ?? 0]) }
    var equity: Double { Money.roundToCents(totalAssets - debt) }
    var totalLiabilitiesAndEquity: Double { Money.sumOfRounded([debt, equity]) }

    /// Whether the user entered any of the figures.
    var hasEnteredValues: Bool {
        [liquidAssets, payables, liabilities, stock].contains { $0 != nil } || listedReceivables != nil
    }

    /// Whether there is anything to show at all.
    var hasAnyValue: Bool {
        hasEnteredValues || invoiceReceivables != 0 || fixedAssets != 0
    }

    /// Typed-in figures that are missing and counted as 0.
    var missingInputs: Int {
        [liquidAssets, payables, liabilities].filter { $0 == nil }.count
    }
}

// MARK: - Private withdrawals and contributions

struct PrivateEntry: Identifiable, Hashable {
    enum Source: Hashable {
        /// A recorded private withdrawal or contribution.
        case booking
        /// Flat private share of a vehicle (Naturalbezug).
        case vehiclePrivateShare(assetName: String)
        /// An asset taken into private use at market value.
        case assetWithdrawal(assetName: String)
        /// Goods of the business taken for private use (Naturalbezug), one
        /// line of the year's list.
        case ownGoodsUse(name: String, note: String)
        /// The unexplained equity difference, shown as private by choice.
        case balancingDifference(isWithdrawal: Bool)
    }

    let id: String
    let source: Source
    let date: Date?
    let voucherLabel: String?
    /// The booking's text; empty for the other sources.
    let text: String
    let amount: Double

    var germanText: String {
        switch source {
        case .booking:
            return text
        case .vehiclePrivateShare(let name):
            return "Privatanteil Fahrzeug (Naturalbezug) \(name)"
        case .assetWithdrawal(let name):
            return "Privatentnahme Anlage \(name) (Verkehrswert)"
        case .ownGoodsUse(let name, let note):
            // A total entered without lines has no name.
            let text = name.isEmpty ? "Naturalbezüge aus dem eigenen Geschäft" : "Naturalbezug \(name)"
            return text + (note.isEmpty ? "" : " (\(note))")
        case .balancingDifference(let isWithdrawal):
            return isWithdrawal
                ? "Privatentnahmen (Saldo, rechnerisch ermittelt)"
                : "Privateinlagen (Saldo, rechnerisch ermittelt)"
        }
    }
}

struct PrivateStatement: Hashable {
    let withdrawals: [PrivateEntry]
    let contributions: [PrivateEntry]

    var totalWithdrawals: Double { Money.sumOfRounded(withdrawals.map(\.amount)) }
    var totalContributions: Double { Money.sumOfRounded(contributions.map(\.amount)) }
}

/// Why an unexplained equity difference may not be shown as private: while a
/// balance-sheet figure is missing, the difference is that gap, not money the
/// owner took out or put in.
enum PrivateBalancingBlocker: Hashable {
    /// The stored figures of 31 December or of the opening balance cannot be
    /// read, so the equity on that date is unknown.
    case balanceUnreadable
    /// The bank and cash balance on 31 December is not entered.
    case liquidAssetsMissing
    /// Unpaid supplier invoices or loans on 31 December are not entered
    /// (0 is an entry).
    case debtsMissing
    /// The year starts from opening values, none are entered, and the
    /// business existed before.
    case openingBalanceMissing
}

/// Eigenkapitalnachweis: opening equity plus the year's result and private
/// movements, compared with the equity of the balance sheet.
struct EquityReconciliation: Hashable {
    let openingEquity: Double
    let result: Double
    /// Including a balancing difference shown as private.
    let contributions: Double
    let withdrawals: Double
    let closingPerBalanceSheet: Double
    /// Balance-sheet equity minus the equity the year's figures explain,
    /// before any of it is shown as private.
    let unexplainedDifference: Double
    /// Whether the difference is shown as private: chosen by the user and not
    /// blocked.
    let isDifferenceTreatedAsPrivate: Bool
    /// Set while the difference cannot be shown as private; the user's choice
    /// is then ignored.
    var privateBalancingBlocker: PrivateBalancingBlocker? = nil
    /// The stored figures of the opening balance cannot be read: the equity
    /// on 1 January, and so the calculated closing equity, are unknown.
    var openingIsUnreadable = false
    /// The stored figures of 31 December cannot be read: the equity of the
    /// balance sheet is unknown.
    var closingIsUnreadable = false

    var closingCalculated: Double {
        Money.roundToCents(openingEquity + result + contributions - withdrawals)
    }

    /// Whether the reconciliation cannot be made because the figures of
    /// either date cannot be read. `difference` then means nothing.
    var isUnknown: Bool { openingIsUnreadable || closingIsUnreadable }

    /// What is still unexplained after the private movements: 0 when the
    /// statements tie.
    var difference: Double {
        Money.roundToCents(closingPerBalanceSheet - closingCalculated)
    }

    /// Whether the statements tie; never while either date is unreadable.
    var isReconciled: Bool { !isUnknown && difference == 0 }
}

// MARK: - Lists

/// An invoice that was unpaid on 31 December.
struct ReceivableEntry: Identifiable, Hashable {
    let id: String
    let number: String
    let client: String
    let invoiceDate: Date
    let dueDate: Date?
    let amount: Double

    init(document: SavedDocument) {
        id = document.id
        number = document.number
        client = document.clientName ?? ""
        invoiceDate = document.invoiceDate ?? document.date
        dueDate = document.dueDate
        amount = Money.roundToCents(document.total ?? 0)
    }
}

/// Debitorenliste: open invoices and the other customer receivables on 31
/// December.
struct ReceivablesList: Hashable {
    let invoices: [ReceivableEntry]
    /// Customer receivables not invoiced through the app: the customer lines
    /// of the year-end list, a total entered before the lists existed, or not
    /// entered.
    let customerReceivables: BalanceSheetFigure
    /// Invoices archived without a payment status (left out of the list).
    let untrackedInvoiceCount: Int

    var invoiceTotal: Double { Money.sumOfRounded(invoices.map(\.amount)) }
    var customerTotal: Double { customerReceivables.total ?? 0 }
    /// Equals `BalanceSheet.receivables`.
    var total: Double { Money.sumOfRounded([invoiceTotal, customerTotal]) }
}

/// The year-end lists on 31 December apart from the customer receivables
/// (in `ReceivablesList`) and the fixed assets (in the depreciation
/// schedule). Each total equals its line on the balance sheet.
struct YearEndLists: Hashable {
    let liquidAssets: BalanceSheetFigure
    /// The work-in-progress lines of the receivables list.
    let workInProgress: BalanceSheetFigure
    /// The other-receivable lines of the receivables list.
    let otherReceivables: BalanceSheetFigure
    let stock: BalanceSheetFigure
    let payables: BalanceSheetFigure
    let liabilities: BalanceSheetFigure
    /// The year-end figures that are one total without a list, in
    /// balance-sheet order.
    let notItemised: [BalanceSheetList]
    /// The year's stored figures cannot be read; the lists are unknown.
    let isUnreadable: Bool

    init(inputs: BalanceSheetInputs, isUnreadable: Bool = false) {
        self.isUnreadable = isUnreadable
        let receivables = inputs.figure(.otherReceivables)
        liquidAssets = inputs.figure(.liquidAssets)
        workInProgress = receivables.receivables(of: .workInProgress)
        otherReceivables = receivables.receivables(of: .other)
        stock = inputs.figure(.stock)
        payables = inputs.figure(.payables)
        liabilities = inputs.figure(.liabilities)
        notItemised = BalanceSheetList.allCases.filter { inputs.figure($0).isNotItemised }
    }
}

/// Fahrtenbuch: car-expense bookings with kilometres.
struct LogbookSummary: Hashable {
    let trips: [ReportTransaction]

    var tripCount: Int { trips.count }
    var totalKilometres: Double { trips.reduce(0) { $0 + $1.kilometres } }
    var totalAmount: Double { Money.sumOfRounded(trips.map(\.amount)) }
}

/// Column totals of the journal.
struct JournalTotals: Hashable {
    var income: Double
    var expenses: Double
    /// Contributions minus withdrawals.
    var privateNet: Double
}

// MARK: - The report

struct AnnualReport {
    let year: Int
    let identity: ReportIdentity
    let generatedAt: Date

    let current: IncomeFigures
    /// Nil when the previous year has nothing to compare with.
    let previous: IncomeFigures?
    let revenueLines: [ReportLine]
    let expenseLines: [ReportLine]

    /// 31 December of `year`.
    let balance: BalanceSheet
    /// 31 December of the previous year: the opening balance.
    let openingBalance: BalanceSheet

    let privateStatement: PrivateStatement
    let equity: EquityReconciliation

    let schedule: [AssetScheduleRow]
    let receivables: ReceivablesList
    let yearEndLists: YearEndLists
    let logbook: LogbookSummary
    /// Every booking of the year with a known kind, in journal order.
    let journal: [ReportTransaction]

    /// The year's revenue against the thresholds, the same computation as
    /// the dashboard's (`ThresholdRevenue.standing`): payments received plus
    /// the change in customer receivables and work in progress, and the VAT
    /// turnover without the income that is not VAT turnover. Unlike ESTV
    /// Form 15a, without the goods taken for private use, which
    /// `current.totalRevenue` includes, and without deducting VAT.
    let standing: ThresholdYearStanding
    /// The previous year's; nil when it has nothing to compare with.
    let previousStanding: ThresholdYearStanding?

    /// ESTV Form 15a, Ziffern 2 and 3 of the year.
    let costOfGoods: Form15aCostOfGoods
    /// The year is expected to have a stock on 31 December: the year
    /// started with one, or goods and materials were paid for during it.
    /// A stock that is then not entered is a warning; otherwise it is only
    /// not entered.
    let stockIsExpected: Bool
    /// The year is expected to have a stock on 1 January: there is one on
    /// 31 December and the business existed before.
    let openingStockIsExpected: Bool
    /// Goods were taken for private use in the latest earlier year that has
    /// the figure entered.
    let ownGoodsUseIsExpected: Bool
    /// The goods taken for private use during the year, as entered.
    let ownGoodsUseFigure: BalanceSheetFigure

    let checks: [ReportCheck]
    /// When the year was closed; nil while it is open, and for a closed
    /// year whose stored closing date cannot be read.
    let closedOn: Date?
    /// Whether the year is closed, with or without a readable date.
    let isClosed: Bool
    /// Archived PDFs of this year's report, oldest first.
    let archivedVersions: [SavedDocument]
    /// The VAT shown on the year's invoices from the app; nil when the
    /// report was built without reading the invoice data.
    var invoicedVAT: InvoicedVAT? = nil

    /// Revenue for the commercial-register and full-bookkeeping thresholds.
    var revenue: Double { standing.revenue }
    var previousRevenue: Double? { previousStanding?.revenue }

    var scheduleTotals: AssetScheduleTotals { AssetScheduleTotals(rows: schedule) }

    /// The schedule by the columns of ESTV Form 15a, Ziffer 9.
    var assetSummary: Form15aAssetSummary { Form15aAssetSummary(rows: schedule) }

    var showsPreviousBalance: Bool { previous != nil || openingBalance.hasAnyValue }

    /// Whether the statements show a stock of goods and materials: one on
    /// either date of the balance sheet, an entered list with lines, or a
    /// change in either year. A business without goods never enters one, and
    /// its statements show no stock at all.
    var showsStock: Bool {
        (balance.stock ?? 0) != 0 || !yearEndLists.stock.lines.isEmpty
            || (showsPreviousBalance && (openingBalance.stock ?? 0) != 0)
            || current.stockChange != 0 || (previous?.stockChange ?? 0) != 0
    }

    /// Whether either date of the balance sheet has debts for goods and
    /// materials.
    var showsGoodsDebts: Bool {
        (balance.goodsDebts ?? 0) != 0 || (openingBalance.goodsDebts ?? 0) != 0
    }

    /// Whether the year has goods, so the report shows Form 15a, Ziffern 2
    /// and 3: payments in a category marked "Goods and materials", a stock,
    /// or goods debts.
    var showsCostOfGoods: Bool {
        costOfGoods.payments != 0 || showsStock || showsGoodsDebts
    }

    /// Whether either year of the income statement has goods taken for
    /// private use.
    var hasOwnGoodsUse: Bool {
        current.ownGoodsUse != 0 || (previous?.ownGoodsUse ?? 0) != 0
    }

    /// "01.01.2026 – 31.12.2026"
    var periodText: String {
        let bounds = FiscalCalendar.yearBounds(year)
        return "\(SwissFormat.date(bounds.start)) – \(SwissFormat.date(bounds.end.addingTimeInterval(-1)))"
    }

    /// The first-year rules the schedule's assets use, in a fixed order.
    var firstYearRules: [FirstYearDepreciationRule] {
        let used = Set(schedule.map(\.firstYearRule))
        return FirstYearDepreciationRule.allCases.filter(used.contains)
    }

    var journalTotals: JournalTotals {
        JournalTotals(
            income: Money.sumOfRounded(journal.filter { $0.kind == .income }.map(\.amount)),
            expenses: Money.sumOfRounded(journal.filter { $0.kind == .expense }.map(\.amount)),
            privateNet: Money.sumOfRounded(journal.compactMap { entry -> Double? in
                switch entry.kind {
                case .privateContribution: return entry.amount
                case .privateWithdrawal: return -entry.amount
                default: return nil
                }
            })
        )
    }

    /// The thresholds this year reaches that apply to the business: none
    /// for VAT once it is registered (`RevenueThreshold.applicable`).
    var reachedThresholds: [RevenueThreshold] {
        standing.reachedThresholds(isVATRegistered: identity.isVATRegistered)
    }

    /// The German category of a journal entry: as on its income-statement
    /// line, so an entry without a category also says "(ohne Kategorie)"
    /// where its line does (`ReportLine.qualifiesUncategorized`).
    func germanCategory(of booking: ReportTransaction) -> String {
        let name = CategoryDisplay.germanName(booking.category, kind: booking.kind)
        guard booking.category.isEmpty else { return name }
        let lines: [ReportLine]
        switch booking.kind {
        case .income: lines = revenueLines
        case .expense: lines = expenseLines
        case .privateWithdrawal, .privateContribution, .none: return name
        }
        return lines.contains(where: \.qualifiesUncategorized) ? name + CategoryDisplay.germanNoCategorySuffix : name
    }
}
