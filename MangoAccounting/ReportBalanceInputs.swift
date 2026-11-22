// ReportBalanceInputs.swift
//
// The balance-sheet figures the ledger cannot know, entered per fiscal year on
// the Annual Report tab: bank and cash, receivables not invoiced in the app,
// unpaid supplier invoices and loans on 31 December, plus opening values for a
// year whose previous year has no year-end figures.
//
// Every keystroke that forms a valid amount is stored at once for the year the
// card shows, so switching the year or the tab never loses an edit (an
// uncommitted value used to vanish, or land in the year switched to).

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

/// One amount on the balance-sheet card: label, help, field and an inline
/// message when the text is not an amount.
struct ReportAmountField: View {
    let title: LocalizedStringKey
    let help: LocalizedStringKey
    @Binding var value: Double?

    @State private var text: String
    @FocusState private var isFocused: Bool

    init(_ title: LocalizedStringKey, help: LocalizedStringKey, value: Binding<Double?>) {
        self.title = title
        self.help = help
        self._value = value
        self._text = State(initialValue: value.wrappedValue.map(SwissFormat.amount) ?? "")
    }

    private var reading: ReportAmountParser.Reading { ReportAmountParser.read(text) }

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                InfoHint(title: title, message: help)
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
                        // Tidy the text once the field is left, never while typing.
                        if !focused, case .amount = reading { text = value.map(SwissFormat.amount) ?? "" }
                    }
                    .accessibilityLabel(Text(title))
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
}

/// The balance-sheet figures of one fiscal year.
struct ReportBalanceInputsCard: View {
    let report: AnnualReport
    let store: BalanceSheetStore

    private var year: Int { report.year }
    private var yearText: String { FiscalCalendar.yearText(year) }
    private var previousYearText: String { FiscalCalendar.yearText(year - 1) }

    /// A binding to one figure of the year, written through to the store.
    private func binding(_ keyPath: WritableKeyPath<BalanceSheetInputs, Double?>) -> Binding<Double?> {
        let year = year
        let store = store
        return Binding(
            get: { store.inputs(for: year)?[keyPath: keyPath] },
            set: { newValue in
                var inputs = store.inputs(for: year) ?? BalanceSheetInputs()
                inputs[keyPath: keyPath] = newValue
                store.set(inputs, for: year)
            }
        )
    }

    var body: some View {
        SectionCard("Balance-sheet figures", systemImage: "building.columns") {
            Text("Enter what the bookings cannot show. Every figure is saved as you type, for \(yearText) only.")
                .font(.callout)
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            groupTitle("On 31 December \(yearText)")
            ReportAmountField(
                "Liquid assets (bank and cash)",
                help: "The balance of every business bank and postal account plus cash on 31 December, as on the year-end statements. A negative bank balance is entered with a minus sign.",
                value: binding(\.liquidAssets)
            )
            ReportAmountField(
                "Other receivables",
                help: "Money customers owed you on 31 December for invoices not written in this app. Invoices from this app are counted automatically while they are open.",
                value: binding(\.otherReceivables)
            )
            ReportAmountField(
                "Unpaid supplier invoices",
                help: "Bills you had received but not yet paid on 31 December (Kreditoren). The change against the start of the year counts as an expense.",
                value: binding(\.payables)
            )
            ReportAmountField(
                "Loans and other liabilities",
                help: "Loans, credit-card balances and other debts of the business on 31 December. Enter 0 if there are none.",
                value: binding(\.liabilities)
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

            if store.usesOpeningValues(for: year) {
                Divider()
                HStack(spacing: 6) {
                    groupTitle("Opening values on 1 January \(yearText)")
                    InfoHint(
                        title: "Opening values",
                        message: "\(previousYearText) has no year-end figures in the app, so \(yearText) starts from these values. Once \(previousYearText) has its own figures, they are used instead and these fields disappear."
                    )
                }
                ReportAmountField(
                    "Liquid assets (bank and cash)",
                    help: "The bank and cash balance on 1 January, as on the opening statements.",
                    value: binding(\.openingLiquidAssets)
                )
                ReportAmountField(
                    "Other receivables",
                    help: "Money customers owed you on 1 January for invoices not written in this app.",
                    value: binding(\.openingOtherReceivables)
                )
                ReportAmountField(
                    "Unpaid supplier invoices",
                    help: "Bills received but not yet paid on 1 January.",
                    value: binding(\.openingPayables)
                )
                ReportAmountField(
                    "Loans and other liabilities",
                    help: "Debts of the business on 1 January.",
                    value: binding(\.openingLiabilities)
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
