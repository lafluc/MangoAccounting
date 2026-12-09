// InvoiceAmountSheet.swift
//
// Enters the amount of an invoice archived by 1.x without its invoice data.
// Its PDF shows the amount, but the archive's list did not have it, so the
// invoice could not count as an open invoice or as a receivable. The PDF is
// never rewritten: only the list changes, and the change is logged.

import SwiftUI

/// What the amount sheet does after saving.
enum InvoiceAmountPurpose: Hashable {
    /// The amount and due date only.
    case amountOnly
    /// The amount, then the status Open ("Set Status: Open" on an invoice
    /// without an amount).
    case amountThenOpen
}

/// The invoice the amount sheet is shown for.
struct InvoiceAmountTarget: Identifiable {
    let document: SavedDocument
    let purpose: InvoiceAmountPurpose
    var id: String { document.id }
}

extension SavedDocument {
    /// The entry as it would be with `total` (and `dueDate`, if given).
    func afterAmount(_ total: Double, dueDate: Date?) -> SavedDocument {
        var copy = self
        copy.total = Money.roundToCents(total)
        copy.currency = currency ?? "CHF"
        if let dueDate { copy.dueDate = dueDate }
        return copy
    }
}

struct InvoiceAmountSheet: View {
    let document: SavedDocument
    let purpose: InvoiceAmountPurpose
    let store: DocumentStore
    /// Called after the amount was saved.
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var yearLock = FiscalYearLock.shared

    @State private var amount: Double?
    @State private var amountRefusal: NumberFieldRefusal?
    @State private var hasDueDate: Bool
    @State private var dueDate: Date
    @State private var errorMessage: String?

    init(document: SavedDocument, purpose: InvoiceAmountPurpose, store: DocumentStore, onSaved: @escaping () -> Void) {
        self.document = document
        self.purpose = purpose
        self.store = store
        self.onSaved = onSaved
        let issued = document.invoiceDate ?? document.date
        _amount = State(initialValue: document.total)
        _hasDueDate = State(initialValue: document.dueDate != nil)
        _dueDate = State(initialValue: document.dueDate ?? InvoiceDraft.dueDate(from: issued, termDays: 30))
    }

    private var invoiceDate: Date { document.invoiceDate ?? document.date }
    private var currency: String { document.currency ?? "CHF" }

    /// The entered amount in rappen, when it is above 0.
    private var validAmount: Double? {
        guard let amount else { return nil }
        let rounded = Money.roundToCents(amount)
        return rounded > 0 ? rounded : nil
    }

    private var proposed: SavedDocument? {
        validAmount.map { document.afterAmount($0, dueDate: hasDueDate ? dueDate : nil) }
    }

    /// Closed years whose open receivables the amount itself changes: the
    /// archive refuses the change until they are reopened.
    private var blockedYears: [Int] {
        guard let proposed else { return [] }
        return SavedDocument.receivableYearsChanged(from: document, to: proposed).filter(yearLock.isClosed)
    }

    /// Closed years whose open receivables the status Open then changes: a
    /// warning, as when an invoice with an amount is set to open.
    private var openingClosedYears: [Int] {
        guard purpose == .amountThenOpen, let proposed, !proposed.isTracked else { return [] }
        return ReceivableImpact.closedYearsChanged(from: proposed, to: proposed.afterTracking)
    }

    private var canSave: Bool { validAmount != nil && amountRefusal == nil && blockedYears.isEmpty }

    var body: some View {
        Form {
            Section {
                Text("Invoice \(document.number) was archived without its invoice data, so the archive does not know its amount. Enter the amount payable as printed on the PDF. Only the archive's list changes: the PDF stays as it was archived, and the change is recorded in the change log.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                LabeledContent("Amount payable") {
                    HStack(spacing: 6) {
                        SwissNumberField("Amount payable", value: $amount, format: .swissAmount(fractionDigits: 0...2),
                                         prompt: Text(verbatim: "0.00"), refusal: $amountRefusal)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 140)
                        Text(verbatim: currency).foregroundStyle(.secondary)
                    }
                }
                .help("The total of the invoice, as printed on its PDF")
                NumberFieldMessage(refusal: amountRefusal)
                if amount != nil && validAmount == nil {
                    FieldMessage("The amount must be greater than zero.", kind: .error)
                }
                if document.dueDate == nil {
                    Toggle("Due date known", isOn: $hasDueDate)
                        .help("Without a due date the invoice is open, never overdue")
                }
                if hasDueDate {
                    LabeledContent("Due date") {
                        DatePicker("Due date", selection: $dueDate, in: invoiceDate..., displayedComponents: .date)
                            .labelsHidden()
                            .swissDateFormatting()
                    }
                }
                if !blockedYears.isEmpty {
                    FieldMessage(Text(verbatim: DocumentStoreError.closedYears(blockedYears).localizedDescription), kind: .error)
                }
                if !openingClosedYears.isEmpty {
                    FieldMessage(
                        Text(verbatim: String(
                            format: AppLanguage.localized("This changes the open invoices at the start or at the end of the closed fiscal years %@. Their customer receivables and their revenue figures change, and the change appears in the change log."),
                            ReceivableImpact.yearsText(openingClosedYears)
                        )),
                        kind: .warning
                    )
                }
                if let errorMessage {
                    FieldMessage(Text(verbatim: errorMessage), kind: .error)
                }
            }
        }
        .formStyle(.grouped)
        .environment(\.timeZone, FiscalCalendar.timeZone)
        .frame(minWidth: 440, idealWidth: 480)
        .navigationTitle(document.total == nil ? "Enter Amount" : "Change Amount")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(purpose == .amountThenOpen ? "Save and Set Open" : "Save Amount") {
                    PendingEdits.commit { save() }
                }
                    .disabled(!canSave)
                    .keyboardShortcut(.defaultAction)
                    .help(purpose == .amountThenOpen
                          ? "Save the amount and count the invoice as open"
                          : "Save the amount in the archive's list")
            }
        }
    }

    private func save() {
        guard canSave, let validAmount else { return }
        do {
            let updated = try store.setInvoiceAmount(
                for: document, total: validAmount, dueDate: hasDueDate ? dueDate : nil, isYearClosed: yearLock.isClosed
            )
            if purpose == .amountThenOpen, !updated.isTracked {
                try store.setStatusTracked(updated)
            }
            onSaved()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
