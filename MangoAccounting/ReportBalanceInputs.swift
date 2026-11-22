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
/// "CHF 1 200", "-350". Nil for anything else.
enum ReportAmountParser {

    static func parse(_ text: String) -> Double? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.uppercased().hasPrefix("CHF") { cleaned.removeFirst(3) }
        if cleaned.uppercased().hasSuffix("CHF") { cleaned.removeLast(3) }
        let groupingCharacters: Set<Character> = ["’", "'", "‘", " ", "\u{00A0}", "\u{202F}", "_"]
        cleaned = String(cleaned.filter { !groupingCharacters.contains($0) })
        cleaned = cleaned.replacingOccurrences(of: SwissFormat.minusSign, with: "-")
        if cleaned.contains(",") {
            // A comma is the decimal mark only when there is no dot; otherwise
            // it groups thousands ("1,234.50").
            cleaned = cleaned.contains(".")
                ? cleaned.replacingOccurrences(of: ",", with: "")
                : cleaned.replacingOccurrences(of: ",", with: ".")
        }
        guard !cleaned.isEmpty,
              cleaned.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == "-") }),
              let value = Double(cleaned), value.isFinite
        else { return nil }
        return Money.roundToCents(value)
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

    private var isInvalid: Bool {
        !text.trimmingCharacters(in: .whitespaces).isEmpty && ReportAmountParser.parse(text) == nil
    }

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
                        if !focused, !isInvalid { text = value.map(SwissFormat.amount) ?? "" }
                    }
                    .accessibilityLabel(Text(title))
            }
            if isInvalid {
                FieldMessage("Enter an amount, for example 12’500.00.", kind: .error)
            }
        }
    }

    private func store(_ newText: String) {
        if newText.trimmingCharacters(in: .whitespaces).isEmpty {
            value = nil
        } else if let parsed = ReportAmountParser.parse(newText) {
            value = parsed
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
