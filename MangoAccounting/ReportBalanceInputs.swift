// ReportBalanceInputs.swift
//
// The balance-sheet figures the ledger cannot know, entered per fiscal year on
// the Annual Report tab: bank and cash, receivables not invoiced in the app,
// unpaid supplier invoices and loans on 31 December, plus opening values for a
// year whose previous year has no year-end figures.
//
// Every keystroke that forms a valid amount is stored at once for the year the
// card shows, so switching the year or the tab never loses an edit (an
// uncommitted value used to vanish, or land in the year switched to). Each
// edit goes to the change log once it is committed — the field is left,
// Return is pressed or the field goes away — with the value before and after.
// A closed year's figures are read-only; reopening the year (itself logged)
// makes them editable again.

import CoreData
import SwiftUI

/// Reads an amount as people type it: "12500", "12’500.50", "12'500,50",
/// "12.500,50", "1,234.56", "CHF 1 200", "-350".
///
/// When both "." and "," occur, the last one is the decimal mark and the
/// other groups thousands; one of them several times groups thousands. A
/// single "." or "," followed by exactly three digits ("1.234", "12,500")
/// could be either, so it is reported as ambiguous instead of guessed.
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
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return .empty }
        if cleaned.uppercased().hasPrefix("CHF") { cleaned.removeFirst(3) }
        if cleaned.uppercased().hasSuffix("CHF") { cleaned.removeLast(3) }
        // Apostrophes and spaces only ever group thousands.
        let apostrophes: Set<Character> = ["’", "'", "‘"]
        let spaces: Set<Character> = [" ", "\u{00A0}", "\u{202F}", "_"]
        let hasApostrophe = cleaned.contains { apostrophes.contains($0) }
        cleaned = String(cleaned.filter { !apostrophes.contains($0) && !spaces.contains($0) })
        cleaned = cleaned.replacingOccurrences(of: SwissFormat.minusSign, with: "-")

        var sign = ""
        if cleaned.first == "-" {
            sign = "-"
            cleaned.removeFirst()
        }
        guard !cleaned.isEmpty,
              cleaned.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") })
        else { return .invalid }

        let separators = cleaned.filter { $0 == "." || $0 == "," }
        var integerPart = Substring(cleaned)
        var fraction = Substring("")
        if let last = separators.last {
            let other: Character = last == "." ? "," : "."
            let lastCount = separators.filter { $0 == last }.count
            if separators.contains(other) || lastCount == 1 {
                // The last separator is the decimal mark …
                guard lastCount == 1, let mark = cleaned.lastIndex(of: last) else { return .invalid }
                integerPart = cleaned[..<mark]
                fraction = cleaned[cleaned.index(after: mark)...]
                if !separators.contains(other), !hasApostrophe, fraction.count == 3, isLeadingGroup(integerPart) {
                    return .ambiguous
                }
                // … and the other one, if there is one, groups thousands.
                guard let digits = ungrouped(integerPart, by: other) else { return .invalid }
                integerPart = digits
            } else {
                // One kind several times: thousands ("1.234.567").
                guard let digits = ungrouped(integerPart, by: last) else { return .invalid }
                integerPart = digits
            }
        }
        guard !(integerPart.isEmpty && fraction.isEmpty) else { return .invalid }
        let normalised = sign + (integerPart.isEmpty ? "0" : String(integerPart))
            + (fraction.isEmpty ? "" : "." + fraction)
        guard let value = Double(normalised), value.isFinite else { return .invalid }
        return .amount(Money.roundToCents(value))
    }

    /// `text` without its thousands separators; nil unless it is a group of
    /// one to three digits followed by groups of exactly three.
    private static func ungrouped(_ text: Substring, by separator: Character) -> Substring? {
        guard text.contains(separator) else { return text }
        let groups = text.split(separator: separator, omittingEmptySubsequences: false)
        guard let first = groups.first, (1...3).contains(first.count),
              groups.dropFirst().allSatisfy({ $0.count == 3 })
        else { return nil }
        return Substring(groups.joined())
    }

    /// Whether `digits` could begin a number grouped in thousands: one to
    /// three digits, not starting with 0 ("0.125" can only be decimals).
    private static func isLeadingGroup(_ digits: Substring) -> Bool {
        (1...3).contains(digits.count) && digits.first != "0" && digits.allSatisfy(\.isNumber)
    }
}

// MARK: - Editing

/// A balance-sheet figure typed in per year; the raw value is the property
/// name in `BalanceSheetInputs` and the key in the change log.
enum ReportBalanceField: String, CaseIterable, Identifiable {
    case liquidAssets, otherReceivables, payables, liabilities
    case openingLiquidAssets, openingOtherReceivables, openingPayables, openingLiabilities

    var id: String { rawValue }

    var keyPath: WritableKeyPath<BalanceSheetInputs, Double?> {
        switch self {
        case .liquidAssets: return \.liquidAssets
        case .otherReceivables: return \.otherReceivables
        case .payables: return \.payables
        case .liabilities: return \.liabilities
        case .openingLiquidAssets: return \.openingLiquidAssets
        case .openingOtherReceivables: return \.openingOtherReceivables
        case .openingPayables: return \.openingPayables
        case .openingLiabilities: return \.openingLiabilities
        }
    }
}

/// One committed edit of a year's balance-sheet figures, as the change log
/// records it.
struct ReportBalanceChange: Hashable {
    static let differenceKey = "treatDifferenceAsPrivate"

    let year: Int
    let before: BalanceSheetInputs
    let after: BalanceSheetInputs

    var isEmpty: Bool { before == after }

    var yearText: String { FiscalCalendar.yearText(year) }

    /// The keys of the changed entries, sorted.
    var changedKeys: [String] {
        var keys = ReportBalanceField.allCases
            .filter { before[keyPath: $0.keyPath] != after[keyPath: $0.keyPath] }
            .map(\.rawValue)
        if before.treatDifferenceAsPrivate != after.treatDifferenceAsPrivate {
            keys.append(Self.differenceKey)
        }
        return keys.sorted()
    }

    /// German, like the other change-log summaries of the report.
    var summary: String { "Bilanzwerte \(yearText)" }

    /// `{"changes": {"liquidAssets": {"old": 12605, "new": 12700}}}`; a
    /// figure that is not entered is null.
    var details: String? {
        var changes: [String: Any] = [:]
        for field in ReportBalanceField.allCases {
            let old = before[keyPath: field.keyPath]
            let new = after[keyPath: field.keyPath]
            if old != new {
                changes[field.rawValue] = ["old": AuditTrail.orNull(old), "new": AuditTrail.orNull(new)]
            }
        }
        if before.treatDifferenceAsPrivate != after.treatDifferenceAsPrivate {
            changes[Self.differenceKey] = ["old": before.treatDifferenceAsPrivate, "new": after.treatDifferenceAsPrivate]
        }
        return AuditTrail.json(["changes": changes])
    }
}

/// Reads and writes the balance-sheet figures of one year. A closed year's
/// figures cannot be changed; every committed change of an open year is
/// handed to `log`.
struct ReportBalanceEditor {
    let year: Int
    let store: BalanceSheetStore
    let isLocked: Bool
    let log: (ReportBalanceChange) -> Void

    init(year: Int, store: BalanceSheetStore, isLocked: Bool, log: @escaping (ReportBalanceChange) -> Void = { _ in }) {
        self.year = year
        self.store = store
        self.isLocked = isLocked
        self.log = log
    }

    var inputs: BalanceSheetInputs { store.inputs(for: year) ?? BalanceSheetInputs() }

    func value(of field: ReportBalanceField) -> Double? {
        inputs[keyPath: field.keyPath]
    }

    /// Stores a figure at once (not yet logged: see `commit`). Refused in a
    /// closed year.
    @discardableResult
    func set(_ field: ReportBalanceField, to value: Double?) -> Bool {
        guard !isLocked else { return false }
        var updated = inputs
        guard updated[keyPath: field.keyPath] != value else { return true }
        updated[keyPath: field.keyPath] = value
        store.set(updated, for: year)
        return true
    }

    /// Logs the edit of `field` that started from `old`, if the figure changed.
    func commit(_ field: ReportBalanceField, from old: Double?) {
        let after = inputs
        var before = after
        before[keyPath: field.keyPath] = old
        let change = ReportBalanceChange(year: year, before: before, after: after)
        if !change.isEmpty { log(change) }
    }

    /// Shows the unexplained equity difference as private, or stops; logged
    /// at once. Refused in a closed year.
    @discardableResult
    func setTreatsDifferenceAsPrivate(_ isOn: Bool) -> Bool {
        guard !isLocked else { return false }
        let before = inputs
        guard before.treatDifferenceAsPrivate != isOn else { return true }
        var after = before
        after.treatDifferenceAsPrivate = isOn
        store.set(after, for: year)
        log(ReportBalanceChange(year: year, before: before, after: after))
        return true
    }
}

extension ReportBalanceEditor {
    /// An editor whose changes go to the app's change log, as an update of
    /// the fiscal year (the same entity the year's closing is logged on).
    static func logging(
        year: Int, store: BalanceSheetStore, isLocked: Bool, context: NSManagedObjectContext
    ) -> ReportBalanceEditor {
        ReportBalanceEditor(year: year, store: store, isLocked: isLocked) { change in
            AuditTrail.record(
                action: .update, entityKind: .fiscalYear,
                entityID: change.yearText, reference: change.yearText,
                summary: change.summary, details: change.details, in: context
            )
        }
    }
}

// MARK: - Views

/// One amount on the balance-sheet card: label, help, field and an inline
/// message when the text is not an amount.
struct ReportAmountField: View {
    let title: LocalizedStringKey
    /// The name VoiceOver reads and the help popover shows; differs from the
    /// visible title where the group heading tells figures apart.
    let accessibilityTitle: LocalizedStringKey
    let help: LocalizedStringKey
    @Binding var value: Double?
    /// Called with the value before the edit once it is committed.
    let onCommit: (Double?) -> Void

    @State private var text: String
    /// Set while an edit is under way: the value it started from.
    @State private var editStart: EditStart?
    @FocusState private var isFocused: Bool

    private struct EditStart {
        let value: Double?
    }

    init(
        _ title: LocalizedStringKey,
        accessibilityTitle: LocalizedStringKey? = nil,
        help: LocalizedStringKey,
        value: Binding<Double?>,
        onCommit: @escaping (Double?) -> Void = { _ in }
    ) {
        self.title = title
        self.accessibilityTitle = accessibilityTitle ?? title
        self.help = help
        self._value = value
        self.onCommit = onCommit
        self._text = State(initialValue: value.wrappedValue.map(SwissFormat.amount) ?? "")
    }

    private var reading: ReportAmountParser.Reading { ReportAmountParser.read(text) }

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                InfoHint(title: accessibilityTitle, message: help)
                Spacer(minLength: 12)
                TextField(title, text: $text, prompt: Text("not entered"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 150)
                    .focused($isFocused)
                    .onChange(of: text) { _, newText in store(newText) }
                    .onChange(of: isFocused) { _, focused in
                        if focused {
                            beginEdit()
                        } else {
                            commit()
                            // Tidy the text once the field is left, never while typing.
                            if case .amount = reading { text = value.map(SwissFormat.amount) ?? "" }
                        }
                    }
                    .onSubmit {
                        commit()
                        beginEdit()
                    }
                    .onDisappear(perform: commit)
                    #if os(macOS)
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                        commit()
                    }
                    #endif
                    .accessibilityLabel(Text(accessibilityTitle))
            }
            switch reading {
            case .invalid:
                FieldMessage("Enter an amount, for example 12’500.00.", kind: .error)
            case .ambiguous:
                FieldMessage("Thousands or decimals? Write 12’500 or 12.50.", kind: .error)
            case .empty, .amount:
                EmptyView()
            }
        }
    }

    /// A text that is not an amount stores nothing ("not entered"), so the
    /// report never keeps a figure the field no longer shows.
    private func store(_ newText: String) {
        if case .amount(let parsed) = ReportAmountParser.read(newText) {
            value = parsed
        } else {
            value = nil
        }
    }

    private func beginEdit() {
        editStart = EditStart(value: value)
    }

    private func commit() {
        guard let start = editStart else { return }
        editStart = nil
        if start.value != value { onCommit(start.value) }
    }
}

/// The balance-sheet figures of one fiscal year.
struct ReportBalanceInputsCard: View {
    let report: AnnualReport
    let editor: ReportBalanceEditor

    private var yearText: String { FiscalCalendar.yearText(report.year) }
    private var previousYearText: String { FiscalCalendar.yearText(report.year - 1) }

    /// A binding to one figure of the year, written through the editor.
    private func binding(_ field: ReportBalanceField) -> Binding<Double?> {
        let editor = editor
        return Binding(
            get: { editor.value(of: field) },
            set: { editor.set(field, to: $0) }
        )
    }

    var body: some View {
        SectionCard("Balance-sheet figures", systemImage: "building.columns") {
            intro

            groupTitle("On 31 December \(yearText)")
            figure(
                .liquidAssets, "Liquid assets (bank and cash)",
                help: "The balance of every business bank and postal account plus cash on 31 December, as on the year-end statements. A negative bank balance is entered with a minus sign."
            )
            figure(
                .otherReceivables, "Other receivables",
                help: "Money customers owed you on 31 December for invoices not written in this app. Invoices from this app are counted automatically while they are open."
            )
            figure(
                .payables, "Unpaid supplier invoices",
                help: "Bills you had received but not yet paid on 31 December (Kreditoren). The change against the start of the year counts as an expense."
            )
            figure(
                .liabilities, "Loans and other liabilities",
                help: "Loans, credit-card balances and other debts of the business on 31 December. Enter 0 if there are none."
            )

            Divider()
            derivedRow(
                "Open invoices from the archive",
                value: report.receivables.invoiceTotal,
                detail: Text("Invoices: \(report.receivables.invoices.count)")
            )
            derivedRow(
                "Fixed assets (asset register)",
                value: report.balance.fixedAssets,
                detail: Text("Book value on 31 December")
            )

            if editor.store.usesOpeningValues(for: report.year) {
                Divider()
                HStack(spacing: 6) {
                    groupTitle("Opening values on 1 January \(yearText)")
                    InfoHint(
                        title: "Opening values",
                        message: "\(previousYearText) has no year-end figures in the app, so \(yearText) starts from these values. Once \(previousYearText) has its own figures, they are used instead and these fields disappear."
                    )
                }
                figure(
                    .openingLiquidAssets, "Liquid assets (bank and cash)",
                    accessibilityTitle: "Liquid assets on 1 January",
                    help: "The bank and cash balance on 1 January, as on the opening statements."
                )
                figure(
                    .openingOtherReceivables, "Other receivables",
                    accessibilityTitle: "Other receivables on 1 January",
                    help: "Money customers owed you on 1 January for invoices not written in this app."
                )
                figure(
                    .openingPayables, "Unpaid supplier invoices",
                    accessibilityTitle: "Unpaid supplier invoices on 1 January",
                    help: "Bills received but not yet paid on 1 January."
                )
                figure(
                    .openingLiabilities, "Loans and other liabilities",
                    accessibilityTitle: "Loans and other liabilities on 1 January",
                    help: "Debts of the business on 1 January."
                )
            } else {
                Divider()
                Label {
                    Text("Opening values come from the year-end figures of \(previousYearText).")
                } icon: {
                    Image(systemName: "arrow.uturn.down")
                }
                .font(.callout)
                .foregroundStyle(AppTheme.textSecondary)
            }
        }
    }

    @ViewBuilder
    private var intro: some View {
        if editor.isLocked {
            Label {
                Text("\(yearText) is closed. Reopen the year to change these figures.")
            } icon: {
                Image(systemName: "lock.fill")
            }
            .font(.callout)
            .foregroundStyle(AppTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Enter what the bookings cannot show. Every figure is saved as you type, for \(yearText) only, and each change is logged.")
                .font(.callout)
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// An editable field, or the stored figure when the year is closed.
    @ViewBuilder
    private func figure(
        _ field: ReportBalanceField,
        _ title: LocalizedStringKey,
        accessibilityTitle: LocalizedStringKey? = nil,
        help: LocalizedStringKey
    ) -> some View {
        if editor.isLocked {
            lockedRow(title, accessibilityTitle: accessibilityTitle ?? title, help: help, value: editor.value(of: field))
        } else {
            let editor = editor
            ReportAmountField(
                title, accessibilityTitle: accessibilityTitle, help: help, value: binding(field)
            ) { old in
                editor.commit(field, from: old)
            }
        }
    }

    /// A figure of a closed year: title, help and the stored amount.
    private func lockedRow(
        _ title: LocalizedStringKey, accessibilityTitle: LocalizedStringKey, help: LocalizedStringKey, value: Double?
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .accessibilityHidden(true)
            InfoHint(title: accessibilityTitle, message: help)
            Spacer(minLength: 12)
            Group {
                if let value {
                    AmountText(value, showsCurrency: false)
                } else {
                    Text("not entered")
                        .foregroundStyle(.orange)
                }
            }
            .frame(width: 150, alignment: .trailing)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(accessibilityTitle))
            .accessibilityValue(value.map { Text(verbatim: SwissFormat.chf($0)) } ?? Text("not entered"))
        }
        .padding(.vertical, 3)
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
