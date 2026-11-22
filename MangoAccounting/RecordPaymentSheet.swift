// RecordPaymentSheet.swift
//
// Records that a customer paid an invoice: the payment date and amount go to the
// archive, and optionally the matching income booking goes to the ledger. A
// business with simplified bookkeeping books revenue when the money arrives, so
// this is the step that turns an invoice into income.

import CoreData
import SwiftUI

/// The rules of recording a payment, separate from the sheet.
enum PaymentRecording {

    /// The booking text: "Rechnung RE-2026-014 – Bäckerei Muster AG". The
    /// ledger is kept in German, whatever language the app is shown in.
    static func bookingText(number: String, client: String?) -> String {
        let name = client?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Rechnung \(number)" : "Rechnung \(number) – \(name)"
    }

    /// An amount typed by the user: "1234.50", "1’234.50", "1'234.50",
    /// "1 234,50". Nil when it is not a number. Rounded to whole rappen.
    static func parseAmount(_ text: String) -> Double? {
        let cleaned = text
            .replacingOccurrences(of: SwissFormat.groupingSeparator, with: "")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty, let value = Double(cleaned), value.isFinite else { return nil }
        return Money.roundToCents(value)
    }

    /// Adds the income booking for a payment to `context` without saving; the
    /// voucher number is assigned by the change log when the context saves.
    @discardableResult
    static func insertIncome(
        for document: SavedDocument, paidDate: Date, amount: Double, category: String?,
        in context: NSManagedObjectContext
    ) -> TransactionItem {
        let item = TransactionItem(context: context)
        item.id = UUID()
        item.kind = .income
        item.date = paidDate
        item.amount = Money.roundToCents(amount)
        item.currencyCode = "CHF"
        item.originalAmount = item.amount
        item.category = category
        item.counterparty = document.clientName
        item.linkedInvoiceNumber = document.number
        item.details = bookingText(number: document.number, client: document.clientName)
        return item
    }

    /// Whether a booking for this invoice exists already, e.g. from an earlier
    /// payment that was then marked unpaid.
    static func hasBooking(for number: String, in context: NSManagedObjectContext) -> Bool {
        let request = TransactionItem.fetchRequest()
        request.predicate = NSPredicate(format: "linkedInvoiceNumber == %@", number)
        request.fetchLimit = 1
        return ((try? context.count(for: request)) ?? 0) > 0
    }
}

struct RecordPaymentSheet: View {
    let document: SavedDocument
    let store: DocumentStore
    let onRecorded: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.managedObjectContext) private var viewContext
    @ObservedObject private var categories = CategoryManager.shared

    @State private var paidDate = Date()
    @State private var amountText = ""
    @State private var createsBooking = true
    @State private var category = ""
    @State private var existingBooking = false
    @State private var errorMessage: String?

    private var parsedAmount: Double? { PaymentRecording.parseAmount(amountText) }
    private var total: Double { document.total ?? 0 }
    private var invoiceDate: Date { document.invoiceDate ?? document.date }

    private var amountProblem: LocalizedStringKey? {
        guard let amount = parsedAmount else { return "Enter the amount received." }
        return amount > 0 ? nil : "The amount must be greater than zero."
    }

    var body: some View {
        Form {
            Section {
                KeyValueRow("Invoice", value: document.number)
                if let client = document.clientName, !client.isEmpty {
                    KeyValueRow("Client", value: client)
                }
                KeyValueRow("Invoice total") { AmountText(total) }
            }

            Section("Payment") {
                DatePicker("Payment date", selection: $paidDate, displayedComponents: .date)
                    .environment(\.timeZone, FiscalCalendar.timeZone)
                    .environment(\.locale, SwissFormat.uiLocale)
                TextField("Amount received (CHF)", text: $amountText)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                if let amountProblem {
                    FieldMessage(amountProblem)
                } else if let amount = parsedAmount, amount != Money.roundToCents(total), total > 0 {
                    FieldMessage(
                        Text("This differs from the invoice total of") + Text(verbatim: " \(SwissFormat.chf(total))."),
                        kind: .info
                    )
                }
                if paidDate < FiscalCalendar.calendar.startOfDay(for: invoiceDate) {
                    FieldMessage("The payment date is before the invoice date.", kind: .warning)
                }
            }

            Section {
                Toggle("Also record it as income", isOn: $createsBooking)
                if createsBooking {
                    Picker("Income category", selection: $category) {
                        Text("Uncategorized").tag("")
                        ForEach(categories.incomeCategories, id: \.self) { name in
                            CategoryDisplay.text(name).tag(name)
                        }
                    }
                    KeyValueRow("Booking text", value: PaymentRecording.bookingText(number: document.number, client: document.clientName))
                    if existingBooking {
                        FieldMessage("An income booking for this invoice already exists. Recording another one counts the payment twice.", kind: .warning)
                    }
                    if FiscalYearLock.shared.isClosed(date: paidDate) {
                        FieldMessage("This fiscal year is closed. The booking is added to a closed year and shows up in the change log.", kind: .warning)
                    }
                } else {
                    FieldMessage("Without a booking the payment is not in the journal or the annual report.", kind: .info)
                }
            } header: {
                Text("Booking")
            }

            if let errorMessage {
                Section { FieldMessage(verbatim: errorMessage) }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, idealWidth: 500, minHeight: 440)
        .navigationTitle("Record Payment")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Record Payment") { record() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(amountProblem != nil)
            }
        }
        .onAppear {
            if amountText.isEmpty { amountText = SwissFormat.plain(total) }
            existingBooking = PaymentRecording.hasBooking(for: document.number, in: viewContext)
            createsBooking = !existingBooking
        }
    }

    /// Order matters: the booking is added to the context first but saved last,
    /// so a failure in the archive leaves the ledger untouched, and a failure to
    /// save the booking takes the payment back out of the archive.
    private func record() {
        guard let amount = parsedAmount, amount > 0 else { return }
        errorMessage = nil
        if createsBooking {
            PaymentRecording.insertIncome(
                for: document, paidDate: paidDate, amount: amount,
                category: category.isEmpty ? nil : category, in: viewContext
            )
        }
        do {
            try store.setPayment(for: document, paidDate: paidDate, amount: amount)
        } catch {
            viewContext.rollback()
            errorMessage = error.localizedDescription
            return
        }
        if let message = viewContext.saveOrRollback() {
            _ = try? store.clearPayment(for: document)
            errorMessage = message
            return
        }
        onRecorded()
        dismiss()
    }
}
