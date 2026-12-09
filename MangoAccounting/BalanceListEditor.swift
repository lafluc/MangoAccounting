// BalanceListEditor.swift
//
// The sheet that edits one list of a year (bank and cash, receivables not
// invoiced in the app, stock, unpaid supplier invoices, loans, goods taken
// for private use) line by line. Nothing is stored until the list is saved;
// the card then stores and logs it.

import SwiftUI

/// The lines of one list while the sheet edits them: texts as typed, checked
/// before they are saved.
struct BalanceListDraft: Equatable {

    enum Problem: Equatable {
        case nameMissing, amountMissing, amountInvalid, amountAmbiguous
    }

    struct Line: Identifiable, Equatable {
        let id: UUID
        var name: String
        var note: String
        var amountText: String
        /// Used by the receivables list only.
        var kind: ReceivableKind
        /// Used by the unpaid supplier invoices only.
        var payableKind: PayableKind
        /// Used by the receivables list only, on a customer receivable or
        /// work in progress: the mark "Not VAT turnover".
        var isNotVATTurnover: Bool

        init(id: UUID = UUID(), name: String = "", note: String = "", amountText: String = "",
             kind: ReceivableKind = .customer, payableKind: PayableKind = .other, isNotVATTurnover: Bool = false) {
            self.id = id
            self.name = name
            self.note = note
            self.amountText = amountText
            self.kind = kind
            self.payableKind = payableKind
            self.isNotVATTurnover = isNotVATTurnover
        }

        init(_ line: BalanceSheetLine) {
            self.init(id: line.id, name: line.name, note: line.note, amountText: Self.amountText(line.amount),
                      kind: line.kind ?? .customer, payableKind: line.payableKind ?? .other,
                      isNotVATTurnover: line.isNotVATTurnover)
        }

        /// An amount as the app's other number fields show it, in the Swiss
        /// format of the app's language: "12’500.00".
        static func amountText(_ amount: Double) -> String {
            amount.formatted(.swissNumber(exactFractionDigits: 2))
        }

        /// No name, note or amount: left out when the list is saved.
        var isBlank: Bool {
            [name, note, amountText].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }

        var reading: ReportAmountParser.Reading { ReportAmountParser.read(amountText) }

        /// What keeps the line from being saved; none for a blank line.
        var problems: [Problem] {
            guard !isBlank else { return [] }
            var problems: [Problem] = []
            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { problems.append(.nameMissing) }
            switch reading {
            case .amount: break
            case .empty: problems.append(.amountMissing)
            case .invalid: problems.append(.amountInvalid)
            case .ambiguous: problems.append(.amountAmbiguous)
            }
            return problems
        }
    }

    let list: BalanceSheetList
    var lines: [Line]
    /// The total entered before the list existed, when the figure is one; the
    /// draft starts with it as a line still to be named.
    let notItemisedTotal: Double?

    init(list: BalanceSheetList, figure: BalanceSheetFigure) {
        self.list = list
        switch figure {
        case .notEntered:
            lines = [Line()]
            notItemisedTotal = nil
        case .notItemised(let total):
            lines = [Line(amountText: Line.amountText(total))]
            notItemisedTotal = total
        case .itemised(let stored):
            lines = stored.map(Line.init)
            notItemisedTotal = nil
        }
    }

    var isValid: Bool { lines.allSatisfy { $0.problems.isEmpty } }

    /// Whether every line is blank: the list is saved as having none.
    var isEmpty: Bool { lines.allSatisfy(\.isBlank) }

    /// The sum of the amounts typed so far; the figure once saved.
    var total: Double {
        Money.sumOfRounded(lines.compactMap { line in
            if case .amount(let amount) = line.reading { return amount }
            return nil
        })
    }

    /// The lines to store, blank ones left out; nil while a line has a problem.
    var savedLines: [BalanceSheetLine]? {
        guard isValid else { return nil }
        return lines.filter { !$0.isBlank }.compactMap { line in
            guard case .amount(let amount) = line.reading else { return nil }
            return list.normalised(BalanceSheetLine(
                id: line.id, name: line.name, note: line.note, amount: amount,
                kind: list.hasKinds ? line.kind : nil, payableKind: line.payableKind,
                isNotVATTurnover: line.isNotVATTurnover
            ))
        }
    }

    /// A new blank line, of the kind of the line before it, and with its
    /// mark "Not VAT turnover".
    mutating func addLine() {
        lines.append(Line(kind: lines.last?.kind ?? .customer, payableKind: lines.last?.payableKind ?? .other,
                          isNotVATTurnover: lines.last?.isNotVATTurnover ?? false))
    }

    /// Whether the line can take the mark "Not VAT turnover": a customer
    /// receivable or work in progress on the receivables list.
    func takesVATMark(_ line: Line) -> Bool {
        list.hasKinds && line.kind.countsAsRevenue
    }

    mutating func removeLine(_ id: UUID) {
        lines.removeAll { $0.id == id }
    }

    /// Moves the line with `id` one place up (`offset` -1) or down (+1); the
    /// order is the order of the printed list.
    mutating func moveLine(_ id: UUID, by offset: Int) {
        guard let index = lines.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard lines.indices.contains(target) else { return }
        lines.swapAt(index, target)
    }
}

/// Edits one list of one year in a sheet: Save stores it (and the card logs
/// it), Cancel leaves it as it was. The lines look and work like an invoice's
/// line items.
struct BalanceListEditorSheet: View {
    let list: BalanceSheetList
    let opening: Bool
    let year: Int
    /// The figure as stored when the sheet opened.
    let figure: BalanceSheetFigure
    /// Stores the lines, unless the year is closed or the change log cannot
    /// record the change.
    let save: ([BalanceSheetLine]) -> ReportBalanceEditor.Outcome
    /// Takes the figure back to "not entered", unless the year is closed or
    /// the change log cannot record the change.
    let delete: () -> ReportBalanceEditor.Outcome
    /// Whether a receivable can be marked "Not VAT turnover": once an income
    /// category is marked so (or a line already is), since only then the
    /// VAT turnover leaves anything out.
    let offersVATMark: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var draft: BalanceListDraft
    @State private var confirmsDelete = false
    /// Why the last save or delete was not done.
    @State private var refusal: ReportBalanceEditor.Outcome?

    init(
        list: BalanceSheetList, opening: Bool, year: Int, figure: BalanceSheetFigure,
        offersVATMark: Bool = false,
        save: @escaping ([BalanceSheetLine]) -> ReportBalanceEditor.Outcome,
        delete: @escaping () -> ReportBalanceEditor.Outcome
    ) {
        self.list = list
        self.opening = opening
        self.year = year
        self.figure = figure
        self.offersVATMark = offersVATMark || figure.lines.contains(where: \.isNotVATTurnover)
        self.save = save
        self.delete = delete
        _draft = State(initialValue: BalanceListDraft(list: list, figure: figure))
    }

    /// Room for the line number; the second row of a line starts here too.
    private static let indent: CGFloat = 28
    private static let amountWidth: CGFloat = 130
    private static let kindWidth: CGFloat = 200
    private static let actionsWidth: CGFloat = 44

    private var yearText: String { FiscalCalendar.yearText(year) }

    var body: some View {
        Form {
            Section {
                if let total = draft.notItemisedTotal {
                    FieldMessage(
                        Text("This figure was entered as one total of \(SwissFormat.chf(total)) before lists existed. Name the item, or replace it with one line per item. Until you save, the total stays as it is."),
                        kind: .info
                    )
                }
                ForEach(Array(draft.lines.enumerated()), id: \.element.id) { index, line in
                    lineEditor(index: index, line: line)
                }
                HStack {
                    Button {
                        draft.addLine()
                    } label: {
                        Label("Add Line", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("balance-list-add-line")
                    Spacer()
                }
                LabeledContent {
                    AmountText(draft.total).fontWeight(.semibold)
                } label: {
                    Text("Total")
                }
                if draft.isEmpty {
                    FieldMessage("Without lines, the list is saved as having none: CHF 0.00.", kind: .info)
                }
                switch refusal {
                case .refused:
                    FieldMessage("\(yearText) is closed. Reopen the year to change these figures.")
                case .lockedByFollowingYear:
                    FieldMessage("\(FiscalCalendar.yearText(year + 1)) is closed and starts from the figures on 31 December \(yearText). Reopen \(FiscalCalendar.yearText(year + 1)) to change them.")
                case .lockedByPreviousYear:
                    FieldMessage(ReportBalanceInputsCard.previousYearLockText(year: year))
                case .notLogged:
                    FieldMessage("The change could not be recorded in the change log, so it was not saved. Please try again.")
                case .saved, nil:
                    EmptyView()
                }
            } header: {
                if !list.isYearEndList {
                    Text("During \(yearText)")
                } else if opening {
                    Text("Opening values on 1 January \(yearText)")
                } else {
                    Text("On 31 December \(yearText)")
                }
            } footer: {
                Text(list.help(opening: opening))
            }

            if figure.isEntered {
                Section {
                    HStack {
                        Button("Delete List…", role: .destructive) { confirmsDelete = true }
                        Spacer()
                    }
                } footer: {
                    Text("The figure is then “not entered” again.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 600, idealWidth: 680, minHeight: 460, idealHeight: 620)
        .navigationTitle(list.title)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save List") { PendingEdits.commit { saveDraft() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!draft.isValid)
            }
        }
        .confirmationDialog("Delete This List?", isPresented: $confirmsDelete) {
            Button("Delete List", role: .destructive) {
                finish(delete())
            }
        } message: {
            Text("Its lines are removed and the figure is “not entered” again. The change is logged.")
        }
    }

    /// One line: its number, name, amount and buttons; below, the note and
    /// (for receivables and supplier invoices) the kind; for a customer
    /// receivable or work in progress, the mark "Not VAT turnover" once it is
    /// offered; then what keeps it from being saved.
    private func lineEditor(index: Int, line: BalanceListDraft.Line) -> some View {
        let binding = lineBinding(line.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "\(index + 1)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: Self.indent - 8, alignment: .trailing)
                    .accessibilityHidden(true)
                TextField("Name", text: binding.name, prompt: Text(list.namePrompt))
                    .accessibilityLabel(Text("Name"))
                    .accessibilityIdentifier("balance-line-name-\(index)")
                // Typed as text, so every keystroke updates the total and the
                // line's problems; `ReportAmountParser` reads the text.
                TextField("Amount (CHF)", text: binding.amountText, prompt: Text(verbatim: "0.00"))
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: Self.amountWidth)
                    .help(Text("Amount (CHF)"))
                    .accessibilityLabel(Text("Amount (CHF)"))
                    .accessibilityIdentifier("balance-line-amount-\(index)")
                actions(for: line, index: index)
            }
            .labelsHidden()
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Color.clear.frame(width: Self.indent - 8, height: 1)
                TextField("Note on this line", text: binding.note, prompt: Text(list.notePrompt))
                    .accessibilityLabel(Text("Note on this line"))
                if list.hasKinds {
                    Picker("Kind", selection: binding.kind) {
                        ForEach(ReceivableKind.allCases) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .fixedSize()
                    .frame(width: Self.kindWidth, alignment: .trailing)
                    .help(Text("Kind"))
                    .accessibilityLabel(Text("Kind"))
                }
                if list.hasPayableKinds {
                    // ESTV Form 15a counts the debts for goods and materials
                    // in the cost of goods.
                    Picker("Kind", selection: binding.payableKind) {
                        ForEach(PayableKind.allCases) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .fixedSize()
                    .frame(width: Self.kindWidth, alignment: .trailing)
                    .help(Text("Goods and materials: an invoice for goods or materials the business bought to sell or to use in its products."))
                    .accessibilityLabel(Text("Kind"))
                }
                Color.clear.frame(width: Self.actionsWidth, height: 1)
            }
            .labelsHidden()
            if offersVATMark, draft.takesVATMark(line) {
                HStack(spacing: 8) {
                    Color.clear.frame(width: Self.indent - 8, height: 1)
                    // The VAT turnover leaves out the change of a marked
                    // receivable, as the income of a marked category.
                    Toggle("Not VAT turnover", isOn: binding.isNotVATTurnover)
                        .toggleStyle(.checkbox)
                        .help(Text("Not VAT turnover: this receivable is for a supply that does not count towards the VAT threshold, such as medical treatment or teaching. The VAT turnover leaves it out, as it leaves out the income of the categories marked “Not VAT turnover”."))
                        .accessibilityIdentifier("balance-line-not-vat-turnover-\(index)")
                    Spacer()
                }
            }
            ForEach(line.problems, id: \.self) { problem in
                FieldMessage(message(for: problem))
                    .padding(.leading, Self.indent)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(.vertical, 2)
    }

    /// Moving the line, and removing it.
    private func actions(for line: BalanceListDraft.Line, index: Int) -> some View {
        HStack(spacing: 6) {
            Menu {
                Button("Move Up") { draft.moveLine(line.id, by: -1) }
                    .disabled(index == 0)
                Button("Move Down") { draft.moveLine(line.id, by: 1) }
                    .disabled(index == draft.lines.count - 1)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(Text("Move this line"))
            .accessibilityLabel(Text("Move this line"))

            Button(role: .destructive) {
                draft.removeLine(line.id)
            } label: {
                Image(systemName: "minus.circle.fill")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(AppTheme.negative)
            .help(Text("Remove this line"))
            .accessibilityLabel(Text("Remove this line"))
        }
        .frame(width: Self.actionsWidth, alignment: .trailing)
    }

    /// A binding to the line with `id`, which stays valid while lines are
    /// added, moved or removed around it.
    private func lineBinding(_ id: UUID) -> Binding<BalanceListDraft.Line> {
        Binding(
            get: { draft.lines.first { $0.id == id } ?? BalanceListDraft.Line(id: id) },
            set: { newValue in
                if let index = draft.lines.firstIndex(where: { $0.id == id }) { draft.lines[index] = newValue }
            }
        )
    }

    private func message(for problem: BalanceListDraft.Problem) -> LocalizedStringKey {
        switch problem {
        case .nameMissing: return "Give the line a name."
        case .amountMissing: return "Enter the amount."
        case .amountInvalid: return "Enter an amount, for example 12’500.00."
        case .amountAmbiguous: return "Thousands or decimals? Write 12’500 or 12.50."
        }
    }

    private func saveDraft() {
        guard let lines = draft.savedLines else { return }
        finish(save(lines))
    }

    private func finish(_ outcome: ReportBalanceEditor.Outcome) {
        if outcome == .saved { dismiss() } else { refusal = outcome }
    }
}
