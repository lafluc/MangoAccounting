// ReportBalanceInputs.swift
//
// The balance-sheet figures the ledger cannot know, entered per fiscal year on
// the Annual Report tab as year-end lists: bank and cash, receivables not
// invoiced in the app, the stock of goods and materials, unpaid supplier
// invoices, and loans on 31 December, plus opening lists for a year whose
// previous year has no year-end figures, and the list of goods taken for
// private use during the year. Each figure is the sum of its list. A figure
// typed in as one total before the lists existed keeps counting, marked as
// not itemised, until its list is entered.
//
// A list is edited in a sheet and stored for the year the card shows when the
// sheet is saved; each save goes to the change log with the figure and the
// lines before and after. A closed year's lists are read-only; reopening the
// year (itself logged) makes them editable again.

import CoreData
import SwiftUI

/// Reads an amount of a year-end list as people type it: "12500",
/// "12’500.50", "12'500,50", "12.500,50", "1,234.56", "-350", by the rule of
/// every number field (`SwissNumberParser`) with at most two decimals.
///
/// A single "." or "," before exactly three digits ("1.234", "12,500") could
/// mean thousands or decimals, so it is reported as ambiguous instead of
/// guessed.
enum ReportAmountParser {

    enum Reading: Equatable {
        case empty
        /// Rounded to the rappen.
        case amount(Double)
        /// Thousands or decimals? ("1.234", "12,500")
        case ambiguous
        case invalid
    }

    /// The amount, rounded to the rappen; nil for an empty, ambiguous or
    /// invalid text.
    static func parse(_ text: String) -> Double? {
        if case .amount(let value) = read(text) { return value }
        return nil
    }

    static func read(_ text: String) -> Reading {
        do {
            return .amount(Money.roundToCents(try SwissNumberParser.parse(text, maxFractionDigits: 2, isAmount: true)))
        } catch SwissNumberParser.Failure.empty {
            return .empty
        } catch SwissNumberParser.Failure.ambiguous {
            return .ambiguous
        } catch {
            return .invalid
        }
    }
}

// MARK: - Editing

/// A balance-sheet figure entered per year; the raw value is the property
/// name in `BalanceSheetInputs` and the key in the change log.
enum ReportBalanceField: String, CaseIterable, Identifiable {
    case liquidAssets, otherReceivables, stock, payables, liabilities
    case openingLiquidAssets, openingOtherReceivables, openingStock, openingPayables, openingLiabilities
    case ownGoodsUse

    var id: String { rawValue }

    init(_ list: BalanceSheetList, opening: Bool) {
        // Every list has a field under the list's key.
        self = Self(rawValue: list.key(opening: opening))!
    }

    var list: BalanceSheetList {
        switch self {
        case .liquidAssets, .openingLiquidAssets: return .liquidAssets
        case .otherReceivables, .openingOtherReceivables: return .otherReceivables
        case .stock, .openingStock: return .stock
        case .payables, .openingPayables: return .payables
        case .liabilities, .openingLiabilities: return .liabilities
        case .ownGoodsUse: return .ownGoodsUse
        }
    }

    var isOpening: Bool { rawValue.hasPrefix("opening") }

    var keyPath: WritableKeyPath<BalanceSheetInputs, Double?> { list.totalKeyPath(opening: isOpening) }

    /// The change-log key of the figure's list: "liquidAssetsLines".
    var linesKey: String { rawValue + "Lines" }
}

/// One committed edit of a year's balance-sheet figures, as the change log
/// records it.
struct ReportBalanceChange: Hashable {
    static let differenceKey = "treatDifferenceAsPrivate"

    let year: Int
    let before: BalanceSheetInputs
    let after: BalanceSheetInputs

    var isEmpty: Bool { changedKeys.isEmpty }

    var yearText: String { FiscalCalendar.yearText(year) }

    /// The keys of the changed entries, sorted: a figure's total under its
    /// own key, its lines under the key with "Lines" appended.
    var changedKeys: [String] {
        var keys: [String] = []
        for field in ReportBalanceField.allCases {
            if before[keyPath: field.keyPath] != after[keyPath: field.keyPath] { keys.append(field.rawValue) }
            if Self.linesText(before, field) != Self.linesText(after, field) { keys.append(field.linesKey) }
        }
        if before.treatDifferenceAsPrivate != after.treatDifferenceAsPrivate {
            keys.append(Self.differenceKey)
        }
        return keys.sorted()
    }

    /// German, like the other change-log summaries of the report:
    /// "Naturalbezüge 2026" for the list of goods taken for private use,
    /// "Bilanzwerte 2026" for every other change.
    var summary: String {
        let ownGoods: Set = [ReportBalanceField.ownGoodsUse.rawValue, ReportBalanceField.ownGoodsUse.linesKey]
        let keys = Set(changedKeys)
        if !keys.isEmpty, keys.isSubset(of: ownGoods) { return "Naturalbezüge \(yearText)" }
        return "Bilanzwerte \(yearText)"
    }

    /// `{"changes": {"liquidAssets": {"old": 12605, "new": 12700},
    /// "liquidAssetsLines": {"old": "UBS: 12605.00", "new": "UBS: 12700.00"}}}`;
    /// a figure that is not entered, or a list that does not exist, is null.
    var details: String? {
        var changes: [String: Any] = [:]
        for field in ReportBalanceField.allCases {
            let old = before[keyPath: field.keyPath]
            let new = after[keyPath: field.keyPath]
            if old != new {
                changes[field.rawValue] = ["old": AuditTrail.orNull(old), "new": AuditTrail.orNull(new)]
            }
            let oldLines = Self.linesText(before, field)
            let newLines = Self.linesText(after, field)
            if oldLines != newLines {
                changes[field.linesKey] = ["old": AuditTrail.orNull(oldLines), "new": AuditTrail.orNull(newLines)]
            }
        }
        if before.treatDifferenceAsPrivate != after.treatDifferenceAsPrivate {
            changes[Self.differenceKey] = ["old": before.treatDifferenceAsPrivate, "new": after.treatDifferenceAsPrivate]
        }
        return AuditTrail.json(["changes": changes])
    }

    /// The lines of `field`'s list as the change log shows them, in German
    /// like the summary: "UBS (CH93 0076): 12500.00; Kasse: 105.75", with the
    /// kind of a receivable, the goods debts among supplier invoices and the
    /// mark "Kein MWST-Umsatz" in brackets; "keine" for an empty list; nil
    /// when the figure has no list.
    static func linesText(_ inputs: BalanceSheetInputs, _ field: ReportBalanceField) -> String? {
        guard case .itemised(let lines) = inputs.figure(field.list, opening: field.isOpening) else { return nil }
        guard !lines.isEmpty else { return "keine" }
        return lines.map { line in
            var text = line.name
            if !line.note.isEmpty { text += " (\(line.note))" }
            if let kind = line.kind { text += " [\(kind.germanLabel)]" }
            if let kind = line.payableKind { text += " [\(kind.germanLabel)]" }
            if line.isNotVATTurnover { text += " [\(CategoryMark.notVATTurnover.germanName)]" }
            return text + ": " + SwissFormat.plain(line.amount)
        }
        .joined(separator: "; ")
    }
}

/// Reads and writes the balance-sheet figures of one year. A closed year's
/// figures cannot be changed; every change of an open year is handed to `log`.
struct ReportBalanceEditor {
    /// What became of a change.
    enum Outcome: Equatable {
        /// Stored and logged, or there was nothing to change.
        case saved
        /// The year is closed, or its figures cannot be read: nothing stored.
        case refused
        /// A figure on 31 December while the following year is closed: that
        /// year starts from it. Nothing stored.
        case lockedByFollowingYear
        /// The receivables on 1 January while the previous year is closed
        /// without year-end figures of its own: its revenue counts them as
        /// unpaid on its 31 December (`BalanceSheetStore.figuresOnDecember31`).
        /// Nothing stored.
        case lockedByPreviousYear
        /// The change log could not record the change, so it was taken back.
        case notLogged
    }

    let year: Int
    let store: BalanceSheetStore
    let isLocked: Bool
    /// The following year is closed. It starts from this year's figures on
    /// 31 December, so those are locked as well; the opening values, the
    /// goods taken for private use and the equity switch stay editable.
    let isFollowingYearClosed: Bool
    /// The previous year is closed. When it has no year-end figures of its
    /// own, this year's opening values stand for its 31 December, and its
    /// revenue counts the receivables among them, so those are locked.
    let isPreviousYearClosed: Bool
    private let log: (ReportBalanceChange) -> Bool

    /// An editor whose log cannot fail, as in tests and previews.
    init(
        year: Int, store: BalanceSheetStore, isLocked: Bool, isFollowingYearClosed: Bool = false,
        isPreviousYearClosed: Bool = false, log: @escaping (ReportBalanceChange) -> Void = { _ in }
    ) {
        self.init(
            year: year, store: store, isLocked: isLocked, isFollowingYearClosed: isFollowingYearClosed,
            isPreviousYearClosed: isPreviousYearClosed,
            recordingTo: { change in
                log(change)
                return true
            }
        )
    }

    /// `log` returns whether the change log saved the change; a change it
    /// could not save is taken back.
    init(
        year: Int, store: BalanceSheetStore, isLocked: Bool, isFollowingYearClosed: Bool = false,
        isPreviousYearClosed: Bool = false, recordingTo log: @escaping (ReportBalanceChange) -> Bool
    ) {
        self.year = year
        self.store = store
        self.isLocked = isLocked
        self.isFollowingYearClosed = isFollowingYearClosed
        self.isPreviousYearClosed = isPreviousYearClosed
        self.log = log
    }

    var inputs: BalanceSheetInputs { store.inputs(for: year) ?? BalanceSheetInputs() }

    /// The year's stored figures cannot be read: they are kept unchanged and
    /// every change is refused.
    var isUnreadable: Bool { store.isUnreadable(year) }

    func figure(_ list: BalanceSheetList, opening: Bool = false) -> BalanceSheetFigure {
        inputs.figure(list, opening: opening)
    }

    /// Why a figure cannot be changed now, or nil when it can.
    func lock(for list: BalanceSheetList, opening: Bool = false) -> Outcome? {
        if isLocked || isUnreadable { return .refused }
        if isFollowingYearClosed, list.isYearEndList, !opening { return .lockedByFollowingYear }
        if isPreviousYearClosed, opening, list == .otherReceivables, store.usesOpeningValues(for: year) {
            // Of the opening values, only the receivables enter a figure of
            // the previous year: its revenue (`ThresholdRevenue`).
            return .lockedByPreviousYear
        }
        return nil
    }

    /// The closed years that keep this year from being started over
    /// (`BalanceSheetStore.yearsBlockingStartOver(of:isClosed:)`).
    var yearsBlockingStartOver: [Int] {
        store.yearsBlockingStartOver(of: year) { other in
            switch other {
            case year: return isLocked
            case year + 1: return isFollowingYearClosed
            case year - 1: return isPreviousYearClosed
            default: return false
            }
        }
    }

    /// Replaces the lines of `list`; the figure becomes their sum, and no
    /// lines means there are none (CHF 0). Stored and logged at once.
    /// Refused in a closed year, on 31 December while the following year is
    /// closed, and for the receivables on 1 January that a closed previous
    /// year ends on.
    @discardableResult
    func setLines(_ lines: [BalanceSheetLine], for list: BalanceSheetList, opening: Bool = false) -> Outcome {
        if let lock = lock(for: list, opening: opening) { return lock }
        return update { $0.setLines(lines, for: list, opening: opening) }
    }

    /// Takes the figure of `list` back to "not entered", list and all.
    /// Stored and logged at once. Refused as `setLines` is.
    @discardableResult
    func clearFigure(_ list: BalanceSheetList, opening: Bool = false) -> Outcome {
        if let lock = lock(for: list, opening: opening) { return lock }
        return update { $0.clearFigure(list, opening: opening) }
    }

    /// Shows the unexplained equity difference as private, or stops; logged
    /// at once. Refused in a closed year.
    @discardableResult
    func setTreatsDifferenceAsPrivate(_ isOn: Bool) -> Outcome {
        update { $0.treatDifferenceAsPrivate = isOn }
    }

    /// Refused, and nothing logged, in a closed year and in a year whose
    /// figures cannot be read; logged only once stored, and taken back when
    /// the change log cannot record it.
    private func update(_ change: (inout BalanceSheetInputs) -> Void) -> Outcome {
        guard !isLocked, !isUnreadable else { return .refused }
        let before = inputs
        var after = before
        change(&after)
        let logged = ReportBalanceChange(year: year, before: before, after: after)
        guard !logged.isEmpty else { return .saved }
        guard store.set(after, for: year) else { return .refused }
        guard log(logged) else {
            store.set(before, for: year)
            return .notLogged
        }
        return .saved
    }
}

extension ReportBalanceEditor {
    /// An editor whose changes go to the app's change log, as an update of
    /// the fiscal year (the same entity the year's closing is logged on).
    static func logging(
        year: Int, store: BalanceSheetStore, isLocked: Bool, isFollowingYearClosed: Bool = false,
        isPreviousYearClosed: Bool = false, context: NSManagedObjectContext
    ) -> ReportBalanceEditor {
        ReportBalanceEditor(
            year: year, store: store, isLocked: isLocked, isFollowingYearClosed: isFollowingYearClosed,
            isPreviousYearClosed: isPreviousYearClosed,
            recordingTo: { change in
                AuditTrail.record(
                    action: .update, entityKind: .fiscalYear,
                    entityID: change.yearText, reference: change.yearText,
                    summary: change.summary, details: change.details, in: context
                ) != nil
            }
        )
    }
}

extension BalanceSheetStore {
    /// What became of starting a year over.
    enum StartOverOutcome: Equatable {
        case startedOver
        /// The year's figures can be read, or the stored value is damaged as
        /// a whole: nothing changed.
        case notPossible
        /// The change log could not record it, so the year was put back.
        case notLogged
    }

    /// The closed years that starting `year` over would change, so the
    /// start-over waits until they are reopened: the year itself; the
    /// following year, which starts from its year-end figures; and the
    /// previous year when it has no year-end figures of its own, because
    /// `year`'s opening values then stand for its 31 December
    /// (`figuresOnDecember31(of:)`).
    func yearsBlockingStartOver(of year: Int, isClosed: (Int) -> Bool) -> [Int] {
        var years = [year, year + 1]
        if usesOpeningValues(for: year) { years.append(year - 1) }
        return years.filter(isClosed).sorted()
    }

    /// Starts the unreadable `year` over (`startOver(_:)`) and hands its
    /// stored JSON to `log`; when `log` returns false, the year is put back
    /// as it was.
    func startOver(_ year: Int, recordingTo log: (_ year: Int, _ storedEntry: Data) -> Bool) -> StartOverOutcome {
        guard let raw = startOver(year) else { return .notPossible }
        guard log(year, raw) else {
            putBack(year, raw: raw)
            return .notLogged
        }
        return .startedOver
    }

    /// Logs a start-over in the change log of `context`, as a change of the
    /// fiscal year that keeps the stored JSON.
    static func startOverLog(context: NSManagedObjectContext) -> (Int, Data) -> Bool {
        { year, raw in
            let yearText = FiscalCalendar.yearText(year)
            return AuditTrail.record(
                action: .update, entityKind: .fiscalYear,
                entityID: yearText, reference: yearText,
                summary: "Bilanzwerte \(yearText) neu begonnen",
                details: AuditTrail.json(["reason": "startedOver", "storedEntry": String(decoding: raw, as: UTF8.self)]),
                in: context
            ) != nil
        }
    }
}

// MARK: - Texts

extension BalanceSheetList {
    /// The figure's name on the card and the title of its sheet.
    var title: LocalizedStringKey {
        switch self {
        case .liquidAssets: return "Liquid assets (bank and cash)"
        case .otherReceivables: return "Receivables not invoiced in the app"
        case .stock: return "Stock of goods and materials"
        case .payables: return "Unpaid supplier invoices"
        case .liabilities: return "Loans and other liabilities"
        case .ownGoodsUse: return "Private use of own goods"
        }
    }

    /// The name VoiceOver reads for an opening figure, whose group heading
    /// gives the date.
    var openingTitle: LocalizedStringKey {
        switch self {
        case .liquidAssets: return "Liquid assets on 1 January"
        case .otherReceivables: return "Receivables not invoiced in the app on 1 January"
        case .stock: return "Stock of goods and materials on 1 January"
        case .payables: return "Unpaid supplier invoices on 1 January"
        case .liabilities: return "Loans and other liabilities on 1 January"
        // A figure of the whole year has no opening value.
        case .ownGoodsUse: return title
        }
    }

    func help(opening: Bool) -> LocalizedStringKey {
        switch (self, opening) {
        case (.liquidAssets, false):
            return "One line for each business bank or postal account and for the cash, with the balance on 31 December as on the year-end statements. An overdrawn account is entered with a minus sign."
        case (.otherReceivables, false):
            return "Money owed to the business on 31 December that no open invoice of this app shows: invoices written elsewhere (customer receivables), work done but not invoiced yet (work in progress), and deposits, loans you granted or refunds due (other receivables). Customer receivables and work in progress count towards the revenue; other receivables do not."
        case (.payables, false):
            return "One line for each supplier invoice you had received but not yet paid on 31 December. The change against the start of the year counts as an expense. Mark invoices for goods and materials as such: ESTV Form 15a counts them in the cost of goods (item 2)."
        case (.stock, false):
            return "One line for each kind of goods or materials on hand on 31 December: merchandise, raw materials, and finished or unfinished products. Value each at most at what it cost to buy or make (Art. 960a OR); if it will sell for less, after the costs still to come, enter that lower value (Art. 960c OR). The stock at the start of the year minus the stock at its end counts towards the cost of goods."
        case (.liabilities, false):
            return "Loans, credit-card balances and other debts of the business on 31 December, one line each."
        case (.liquidAssets, true):
            return "The bank and cash balance on 1 January, as on the opening statements."
        case (.otherReceivables, true):
            return "Money owed to the business on 1 January that no invoice of this app shows: customer receivables, work in progress and other receivables."
        case (.payables, true):
            return "Supplier invoices received but not yet paid on 1 January. Mark invoices for goods and materials as such."
        case (.stock, true):
            return "The stock of goods and materials on 1 January, valued as on 31 December of the year before."
        case (.liabilities, true):
            return "Debts of the business on 1 January."
        case (.ownGoodsUse, _):
            return "Goods from your business that you, your family or your household staff used privately during the year (Naturalbezüge, ESTV Form 15a, item 1 b). Enter them at the price you would have paid for them elsewhere (ESTV Merkblatt N 1/2007, item 1); for bakeries, food shops, dairies, butchers, restaurants and hotels, the Merkblatt gives yearly flat rates per adult and child. They count as revenue and as a private withdrawal, but not towards the revenue thresholds."
        }
    }

    /// What the name field of a line asks for.
    var namePrompt: LocalizedStringKey {
        switch self {
        case .liquidAssets: return "Account or cash"
        case .otherReceivables: return "Customer or debtor"
        case .stock: return "Goods or material"
        case .payables: return "Supplier"
        case .liabilities: return "Lender or creditor"
        case .ownGoodsUse: return "Goods taken"
        }
    }

    /// What the note field of a line asks for. Beside the kind picker of
    /// the receivables and the supplier invoices, the field has about 250
    /// points at the sheet's smallest width, so their prompt is shorter.
    var notePrompt: LocalizedStringKey {
        switch self {
        case .stock: return "Note, e.g. quantity and unit cost (optional)"
        case .ownGoodsUse: return "Note, e.g. period or flat rate (optional)"
        case .otherReceivables, .payables: return "Note, e.g. invoice number"
        case .liquidAssets, .liabilities: return "Note, e.g. account or invoice number (optional)"
        }
    }
}

// MARK: - Card

/// Which list the sheet edits.
struct BalanceListTarget: Identifiable, Hashable {
    let list: BalanceSheetList
    let opening: Bool

    var id: String { list.key(opening: opening) }
}

/// The year-end lists of one fiscal year, with their totals.
struct ReportBalanceInputsCard: View {
    let report: AnnualReport
    let editor: ReportBalanceEditor

    @State private var editing: BalanceListTarget?
    /// Says that "Enter None" could not be saved.
    @State private var alert: AlertRequest?

    private var yearText: String { FiscalCalendar.yearText(report.year) }
    private var previousYearText: String { FiscalCalendar.yearText(report.year - 1) }
    private var nextYearText: String { FiscalCalendar.yearText(report.year + 1) }

    /// Why the receivables on 1 January of `year` are locked
    /// (`ReportBalanceEditor.Outcome.lockedByPreviousYear`); the list's
    /// editor says the same.
    static func previousYearLockText(year: Int) -> LocalizedStringKey {
        let previous = FiscalCalendar.yearText(year - 1)
        return "\(previous) is closed and has no year-end figures of its own, so its revenue counts the receivables on 1 January \(FiscalCalendar.yearText(year)) as unpaid on 31 December \(previous). Reopen \(previous) to change them."
    }

    /// The stock on 1 January, for a year whose other opening values come
    /// from the previous year's year-end figures while that year has no stock
    /// (`BalanceSheetStore.usesOpeningStock(for:)`). Offered once the year
    /// has a stock list, so a business without goods never sees it.
    private var showsOpeningStock: Bool {
        let store = editor.store
        guard !store.usesOpeningValues(for: report.year), store.usesOpeningStock(for: report.year) else { return false }
        return editor.figure(.stock).isEntered || editor.figure(.stock, opening: true).isEntered
    }

    var body: some View {
        SectionCard("Balance-sheet figures", systemImage: "building.columns") {
            intro

            groupTitle("On 31 December \(yearText)")
            ForEach(BalanceSheetList.yearEndLists) { list in
                figureRow(BalanceListTarget(list: list, opening: false))
            }

            Divider()
            derivedRow(
                "Open invoices from the archive",
                value: report.receivables.invoiceTotal,
                detail: Text("Invoices: \(SwissFormat.count(report.receivables.invoices.count))")
            )
            derivedRow(
                "Assets (asset register)",
                value: report.balance.fixedAssets,
                detail: Text("Book value on 31 December")
            )

            Divider()
            groupTitle("During \(yearText)")
            figureRow(BalanceListTarget(list: .ownGoodsUse, opening: false))

            if editor.store.usesOpeningValues(for: report.year) {
                Divider()
                HStack(spacing: 6) {
                    groupTitle("Opening values on 1 January \(yearText)")
                    InfoHint(
                        title: "Opening values",
                        message: "\(previousYearText) has no year-end figures in the app, so \(yearText) starts from these values. Once \(previousYearText) has its own figures, they are used instead and these lists disappear."
                    )
                }
                if editor.lock(for: .otherReceivables, opening: true) == .lockedByPreviousYear {
                    Label {
                        Text(Self.previousYearLockText(year: report.year))
                    } icon: {
                        Image(systemName: "lock.fill")
                    }
                    .font(.callout)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(BalanceSheetList.yearEndLists) { list in
                    figureRow(BalanceListTarget(list: list, opening: true))
                }
            } else {
                Divider()
                Label {
                    if showsOpeningStock {
                        Text("Opening values come from the year-end figures of \(previousYearText). Those have no stock, so the stock on 1 January is listed below.")
                    } else {
                        Text("Opening values come from the year-end figures of \(previousYearText).")
                    }
                } icon: {
                    Image(systemName: "arrow.uturn.down")
                }
                .font(.callout)
                .foregroundStyle(AppTheme.textSecondary)
                if showsOpeningStock {
                    HStack(spacing: 6) {
                        groupTitle("On 1 January \(yearText)")
                        InfoHint(
                            title: "Stock on 1 January",
                            message: "The year-end figures of \(previousYearText) have no stock of goods and materials. If the business had goods or materials then, enter them here: \(yearText) starts from this stock, and the statements of \(previousYearText) stay as they are."
                        )
                    }
                    figureRow(BalanceListTarget(list: .stock, opening: true))
                }
            }
        }
        .sheet(item: $editing) { target in
            let editor = editor
            NavigationStack {
                BalanceListEditorSheet(
                    list: target.list, opening: target.opening, year: report.year,
                    figure: editor.figure(target.list, opening: target.opening),
                    offersVATMark: !CategoryManager.shared.marks.categories(.notVATTurnover).isEmpty,
                    save: { editor.setLines($0, for: target.list, opening: target.opening) },
                    delete: { editor.clearFigure(target.list, opening: target.opening) }
                )
            }
        }
        .appAlert($alert)
    }

    /// Saves an empty list for `target` ("Enter None"). Returns the alert to
    /// show when the change log could not record the change, which is then
    /// taken back, as the list's editor and the equity switch report it.
    static func enterNone(_ target: BalanceListTarget, editor: ReportBalanceEditor) -> AlertRequest? {
        guard editor.setLines([], for: target.list, opening: target.opening) == .notLogged else { return nil }
        return .error(
            "Could Not Save",
            AppLanguage.localized("The change could not be recorded in the change log, so it was not saved. Please try again.")
        )
    }

    @ViewBuilder
    private var intro: some View {
        if editor.isUnreadable {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text("The stored figures of \(yearText) cannot be read by this version of the app. They are kept unchanged and cannot be edited here.")
                    // The checklist offers to start the year over only while
                    // no closed year depends on its figures.
                    if !editor.store.contents().isDamaged {
                        let blocking = editor.yearsBlockingStartOver
                        if blocking.contains(report.year) {
                            Text("To start \(yearText) over without figures, reopen it first.")
                        } else if !blocking.isEmpty {
                            Text("To start \(yearText) over without figures, reopen \(blocking.map(FiscalCalendar.yearText).joined(separator: ", ")) first.")
                        }
                    }
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .font(.callout)
            .foregroundStyle(AppTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        } else if editor.isLocked {
            Label {
                Text("\(yearText) is closed. Reopen the year to change these figures.")
            } icon: {
                Image(systemName: "lock.fill")
            }
            .font(.callout)
            .foregroundStyle(AppTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("List what the transactions cannot show, item by item; each figure is the total of its list. Lists are saved for \(yearText) only, and each change is logged.")
                .font(.callout)
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if editor.isFollowingYearClosed {
                Label {
                    Text("\(nextYearText) is closed and starts from the figures on 31 December \(yearText). Reopen \(nextYearText) to change them.")
                } icon: {
                    Image(systemName: "lock.fill")
                }
                .font(.callout)
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A figure: its name, help and total, the lines below, and the button
    /// that opens its list (not in a closed year).
    private func figureRow(_ target: BalanceListTarget) -> some View {
        let figure = editor.figure(target.list, opening: target.opening)
        let accessibilityTitle = target.opening ? target.list.openingTitle : target.list.title
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(target.list.title)
                    .accessibilityHidden(true)
                InfoHint(title: accessibilityTitle, message: target.list.help(opening: target.opening))
                Spacer(minLength: 12)
                if figure.isNotItemised {
                    // A warning where the report's check counts the figure: on
                    // 31 December of a year still open.
                    StatusBadge("Not itemised", tone: editor.isLocked || target.opening ? .neutral : .warning)
                }
                Group {
                    if editor.isUnreadable {
                        Text("unreadable")
                            .foregroundStyle(.orange)
                    } else if let total = figure.total {
                        AmountText(total)
                    } else {
                        Text("not entered")
                            .foregroundStyle(isExpected(target) ? Color.orange : AppTheme.textSecondary)
                    }
                }
                .frame(width: 150, alignment: .trailing)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(accessibilityTitle))
                .accessibilityValue(editor.isUnreadable
                    ? Text("unreadable")
                    : figure.total.map { Text(verbatim: SwissFormat.chf($0)) } ?? Text("not entered"))
            }
            lines(of: figure, target: target)
            if editor.lock(for: target.list, opening: target.opening) == nil {
                HStack(spacing: 16) {
                    Button(editTitle(for: figure)) { editing = target }
                        .buttonStyle(.link)
                        .accessibilityIdentifier("balance-list-\(target.id)")
                    if figure == .notEntered, Self.offersNone(target.list) {
                        Button("Enter None") { alert = Self.enterNone(target, editor: editor) }
                            .buttonStyle(.link)
                            .help(Text("Saves an empty list: there are none. The report then says so, and the change is logged."))
                            .accessibilityIdentifier("balance-list-none-\(target.id)")
                    }
                }
                .font(.callout)
            }
        }
        .padding(.vertical, 4)
    }

    /// The figures a business may simply not have, which one click states
    /// as none (an empty list).
    static func offersNone(_ list: BalanceSheetList) -> Bool {
        list == .stock || list == .ownGoodsUse
    }

    /// Whether the year is expected to have the figure. A stock or goods
    /// taken for private use that the business does not keep is only "not
    /// entered", in grey; the report warns only where one is expected
    /// (`AnnualReport.stockIsExpected`). Every other figure is expected.
    private func isExpected(_ target: BalanceListTarget) -> Bool {
        switch target.list {
        case .stock: return target.opening ? report.openingStockIsExpected : report.stockIsExpected
        case .ownGoodsUse: return report.ownGoodsUseIsExpected
        default: return true
        }
    }

    /// The lines under a figure, or what stands in for them.
    @ViewBuilder
    private func lines(of figure: BalanceSheetFigure, target: BalanceListTarget) -> some View {
        let list = target.list
        switch figure {
        case .notEntered:
            EmptyView()
        case .notItemised:
            Group {
                switch editor.lock(for: list, opening: target.opening) {
                case .lockedByFollowingYear:
                    Text("Entered as one total before lists existed. Reopen \(nextYearText) to itemise it.")
                case .lockedByPreviousYear:
                    Text("Entered as one total before lists existed. Reopen \(previousYearText) to itemise it.")
                case .some:
                    Text("Entered as one total before lists existed. Reopen the year to itemise it.")
                case .none:
                    Text("Entered as one total before lists existed. Itemise it so the report lists each item.")
                }
            }
            .font(.caption)
            .foregroundStyle(AppTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 12)
        case .itemised(let lines) where lines.isEmpty:
            Text("None")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .padding(.leading, 12)
        case .itemised(let lines):
            VStack(alignment: .leading, spacing: 2) {
                ForEach(lines) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: line.name.isEmpty ? "–" : line.name)
                            if !line.note.isEmpty {
                                Text(verbatim: line.note)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        Spacer(minLength: 8)
                        if line.isNotVATTurnover {
                            Label("Not VAT turnover", systemImage: "tag.fill")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        if list.hasKinds, let kind = line.kind {
                            Text(kind.label)
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        AmountText(line.amount, style: .secondary, showsCurrency: false)
                            .frame(width: 120, alignment: .trailing)
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.leading, 12)
        }
    }

    private func editTitle(for figure: BalanceSheetFigure) -> LocalizedStringKey {
        switch figure {
        case .notEntered: return "Enter List…"
        case .notItemised: return "Itemise…"
        case .itemised: return "Edit List…"
        }
    }

    private func groupTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppTheme.textSecondary)
            .padding(.top, 4)
    }

    private func derivedRow(_ title: LocalizedStringKey, value: Double, detail: Text) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                detail
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            Spacer(minLength: 12)
            AmountText(value, style: .secondary)
                .frame(width: 150, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
