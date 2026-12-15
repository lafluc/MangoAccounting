// RecordPaymentSheet.swift
//
// Records that a customer paid an invoice: the payment date and amount go to the
// archive, and optionally the matching income booking goes to the ledger, or a
// booking already in the ledger is linked to the invoice. A business with
// simplified bookkeeping books revenue when the money arrives, so this is the
// step that turns an invoice into income.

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
    /// "1 234,50", read by the rule of every number field
    /// (`SwissNumberParser`) with at most two decimals. Nil when it is not
    /// such a number.
    static func parseAmount(_ text: String) -> Double? {
        guard let value = try? SwissNumberParser.parse(text, maxFractionDigits: 2, isAmount: true) else { return nil }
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

    /// The income bookings linked to the invoice `number` already, as the
    /// VAT turnover counts them (`InvoicePayments`): those of an earlier
    /// payment that was then marked unpaid.
    static func linkedPayments(for number: String, in context: NSManagedObjectContext) -> InvoicePayments {
        let request = TransactionItem.fetchRequest()
        request.predicate = NSPredicate(format: "linkedInvoiceNumber == %@", number)
        // Without the receipts, which are stored in the row.
        request.propertiesToFetch = LedgerQuery.listedProperties
        return InvoicePayments(transactions: (try? context.fetch(request)) ?? [])
    }

    /// The closed years among `closedYears` whose VAT turnover recording the
    /// payment changes although their receivables stay as they were; the
    /// years whose receivables change are `ReceivableImpact`'s. The
    /// parameters are those of `record`, with the bookings linked to the
    /// invoice already (`linkedPayments`) and the category marks.
    ///
    /// The VAT turnover counts an invoice that is open at a year end in the
    /// share of its linked bookings that are in categories marked "Not VAT
    /// turnover" (`InvoicePayments`). The booking that the payment links or
    /// records can change that share, and with it the VAT turnover of every
    /// year at whose end the invoice, as paid, is open and at whose start it
    /// is not, or the reverse. In a year at whose start and end it is open,
    /// the two shares cancel out.
    static func closedYearsWithVATTurnoverChanged(
        document: SavedDocument, paidDate: Date, amount: Double, createsBooking: Bool, category: String?,
        linking existing: TransactionItem? = nil, linkedPayments: InvoicePayments, marks: CategoryMarks,
        closedYears: [Int], now: Date = .now
    ) -> [Int] {
        let booking: (category: String, amount: Double)
        if let existing {
            booking = (existing.category ?? "", existing.amount)
        } else if createsBooking {
            booking = (category ?? "", amount)
        } else {
            return []
        }
        let number = document.number
        let shareBefore = linkedPayments.notVATTurnoverShare(of: number, marks: marks)
        let shareAfter = linkedPayments.adding(booking.amount, in: booking.category, to: number)
            .notVATTurnoverShare(of: number, marks: marks)
        guard shareAfter != shareBefore else { return [] }
        // The payment date of a linked booking is its own (`record`).
        let paid = document.afterPayment(on: existing?.date ?? paidDate, amount: amount)
        let receivableYears = Set(SavedDocument.receivableYearsChanged(from: document, to: paid, now: now))
        return closedYears.filter { year in
            guard !receivableYears.contains(year) else { return false }
            let openAtEnd = !ThresholdRevenue.openInvoices(atEndOf: year, in: [paid]).isEmpty
            let openAtStart = !ThresholdRevenue.openInvoices(atEndOf: year - 1, in: [paid]).isEmpty
            return openAtEnd != openAtStart
        }
    }

    /// Whether the sheet should switch "Also record it as income" on. An
    /// invoice archived before 2.0 has no payment status, and its payment was
    /// almost always booked by hand then, so the booking starts off for it.
    static func defaultCreatesBooking(isLegacy: Bool, hasBooking: Bool) -> Bool {
        !isLegacy && !hasBooking
    }

    /// The part of `total` that a payment of `amount` leaves unpaid, or nil
    /// when the payment covers the total or the total is unknown. The archive
    /// treats any payment as settling the whole invoice, so a short payment
    /// must be accepted explicitly.
    static func shortfall(amount: Double, total: Double?) -> Double? {
        guard let total, total > 0 else { return nil }
        let missing = Money.roundToCents(total - amount)
        return missing > 0 ? missing : nil
    }

    /// The invoice's year when `paidDate` falls after it. A payment dated in a
    /// later year makes the invoice an open receivable at the invoice year's end.
    static func yearPassedBefore(paidDate: Date, invoiceDate: Date) -> Int? {
        let year = FiscalCalendar.year(of: invoiceDate)
        return paidDate >= FiscalCalendar.yearBounds(year).end ? year : nil
    }

    /// The income bookings of exactly `amount` (to the rappen) that are not
    /// linked to any invoice and name `client` or no one, newest first:
    /// candidates for a payment that was booked by hand. Bookings made
    /// before 2.0 name no client or supplier.
    static func unlinkedIncome(amount: Double, client: String?, in context: NSManagedObjectContext) -> [TransactionItem] {
        let amount = Money.roundToCents(amount)
        guard amount > 0 else { return [] }
        let request = TransactionItem.fetchRequest()
        request.predicate = NSPredicate(
            format: "type == %@ AND (linkedInvoiceNumber == nil OR linkedInvoiceNumber == '') AND amount > %lf AND amount < %lf",
            TransactionKind.income.rawValue, amount - 0.005, amount + 0.005
        )
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        let name = client?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let items = (try? context.fetch(request)) ?? []
        return items.filter { item in
            let counterparty = item.counterparty?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            return name.isEmpty || counterparty.isEmpty || counterparty == name
        }
    }

    /// What a failed record attempt reports.
    struct Failure: Error, Equatable { var message: String }

    /// Records the payment: the archive first, then the booking, so that a
    /// failure leaves nothing half done. The booking is added to `context`
    /// before the archive is written but saved last. A failure in the archive
    /// discards the booking; a failure to save the booking takes the payment
    /// back out of the archive, including the payment-tracking flag that
    /// recording had switched on. Returns the updated archive entry.
    ///
    /// `existing` is a booking already in the ledger, from `unlinkedIncome`:
    /// instead of a new booking, it is linked to the invoice, in the same
    /// way and in the same save. The link tells the VAT turnover how the
    /// invoice counted while it was open (`InvoicePayments`); without it, an
    /// invoice open at a year end counts as VAT turnover in its year, and a
    /// payment booked in a category marked "Not VAT turnover" is left out of
    /// the next. A linked booking is the payment, so its date is the payment
    /// date, whatever `paidDate` says: an archive date in another year would
    /// leave the invoice open at the year end in which the booking counts as
    /// paid, and that year would count the amount twice.
    @MainActor
    static func record(
        document: SavedDocument, paidDate: Date, amount: Double, createsBooking: Bool, category: String?,
        linking existing: TransactionItem? = nil,
        store: DocumentStore, context: NSManagedObjectContext,
        save: (NSManagedObjectContext) -> String? = { $0.saveOrRollback() }
    ) -> Result<SavedDocument, Failure> {
        let changesLedger = createsBooking || existing != nil
        let date = existing?.date ?? paidDate
        if let existing {
            existing.linkedInvoiceNumber = document.number
        } else if createsBooking {
            insertIncome(for: document, paidDate: date, amount: amount, category: category, in: context)
        }
        let updated: SavedDocument
        do {
            updated = try store.setPayment(for: document, paidDate: date, amount: amount)
        } catch {
            context.rollback()
            return .failure(Failure(message: error.localizedDescription))
        }
        if changesLedger, let message = save(context) {
            context.rollback()
            if let cleared = try? store.clearPayment(for: updated), !document.isTracked {
                _ = try? store.setStatusTracked(cleared, tracked: false)
            }
            return .failure(Failure(message: message))
        }
        return .success(updated)
    }
}

// MARK: - Effect on closed years

/// An archive change can alter the receivables at the end of a closed fiscal
/// year (they feed the customer-receivables list and the Form 15a revenue of that year).
enum ReceivableImpact {

    /// The closed years whose receivables `old` and `new` change: at their
    /// 31 December, or at the 31 December before them, which they start from
    /// (see `SavedDocument.receivableYearsChanged`). `new` is nil for a
    /// deletion. `isClosed` says whether a year is closed.
    static func closedYearsChanged(
        from old: SavedDocument, to new: SavedDocument?, isClosed: (Int) -> Bool, now: Date = .now
    ) -> [Int] {
        SavedDocument.receivableYearsChanged(from: old, to: new, now: now).filter(isClosed)
    }

    static func closedYearsChanged(from old: SavedDocument, to new: SavedDocument?) -> [Int] {
        closedYearsChanged(from: old, to: new, isClosed: { FiscalYearLock.shared.isClosed($0) })
    }

    /// "2024, 2025" for the confirmation texts.
    static func yearsText(_ years: [Int]) -> String {
        years.map(FiscalCalendar.yearText).joined(separator: ", ")
    }

    /// The sentences that name closed fiscal years. Each has one catalog key
    /// for a single year and one for several, because the noun, the verb and
    /// (in German) the case ending differ between the two.
    enum ClosedYearsSentence {
        case openInvoicesChange
        case openInvoicesReopenFirst
        case figuresChange
        case figuresSaveConfirmation
        case yearsChange
        case rulesBlocked
    }

    /// The sentence of the rename confirmation that counts the transactions of
    /// closed years. One transaction lies in one year, so only the count of
    /// several transactions comes with several years.
    static func renamedTransactionsSentence(
        count: Int, years: [Int], language: String = AppLanguage.current
    ) -> String {
        if count == 1 {
            return String(
                format: AppLanguage.localized("Renames 1 transaction in closed fiscal year %@. The change is logged.", language: language),
                yearsText(years))
        }
        let key = years.count == 1
            ? "Renames %@ transactions in closed fiscal year %@. The change is logged."
            : "Renames %@ transactions in closed fiscal years %@. The change is logged."
        return String(format: AppLanguage.localized(key, language: language), SwissFormat.count(count), yearsText(years))
    }

    /// `sentence` for `years`, in `language`: the key for one year when `years`
    /// has one entry, else the key for several years.
    static func closedYearsSentence(
        _ sentence: ClosedYearsSentence, years: [Int], language: String = AppLanguage.current
    ) -> String {
        let one = years.count == 1
        let key: String
        switch sentence {
        case .openInvoicesChange:
            key = one
                ? "This changes the open invoices at the start or at the end of the closed fiscal year %@. Their customer receivables and their revenue figures change, and the change is recorded in the change log."
                : "This changes the open invoices at the start or at the end of the closed fiscal years %@. Their customer receivables and their revenue figures change, and the change is recorded in the change log."
        case .openInvoicesReopenFirst:
            key = one
                ? "This changes the open invoices at the start or at the end of the closed fiscal year %@. Reopen it in the Annual Report first."
                : "This changes the open invoices at the start or at the end of the closed fiscal years %@. Reopen them in the Annual Report first."
        case .figuresChange:
            key = one
                ? "This changes the figures of the closed fiscal year %@. The change is recorded in the change log."
                : "This changes the figures of the closed fiscal years %@. The change is recorded in the change log."
        case .figuresSaveConfirmation:
            key = one
                ? "Saving changes the figures of the closed fiscal year %@. You will be asked to confirm."
                : "Saving changes the figures of the closed fiscal years %@. You will be asked to confirm."
        case .yearsChange:
            key = one
                ? "This changes the closed fiscal year %@."
                : "This changes the closed fiscal years %@."
        case .rulesBlocked:
            key = one
                ? "Fiscal year %@ is closed. Reopen it before changing the rule."
                : "Fiscal years %@ are closed. Reopen them before changing the rule."
        }
        return String(format: AppLanguage.localized(key, language: language), yearsText(years))
    }
}

extension SavedDocument {
    /// The entry as it would be after the change, for `ReceivableImpact`.
    func afterPayment(on date: Date, amount: Double) -> SavedDocument {
        var copy = self
        copy.paidDate = date
        copy.paidAmount = amount
        copy.paymentStatusTracked = true
        return copy
    }

    var afterUnpaid: SavedDocument {
        var copy = self
        copy.paidDate = nil
        copy.paidAmount = nil
        return copy
    }

    var afterTracking: SavedDocument {
        var copy = self
        copy.paymentStatusTracked = true
        return copy
    }

    func afterCancellation(on date: Date) -> SavedDocument {
        var copy = self
        copy.cancelledDate = date
        copy.paymentStatusTracked = true
        return copy
    }
}


struct RecordPaymentSheet: View {
    let document: SavedDocument
    let store: DocumentStore
    /// Which fiscal years are closed.
    let yearLock: FiscalYearLock
    let onRecorded: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.managedObjectContext) private var viewContext
    @ObservedObject private var categories: CategoryManager

    @State private var paidDate = Date()
    /// An invoice archived before 2.0 starts without a payment date: "today"
    /// would be wrong for a payment that arrived long ago.
    @State private var dateChosen: Bool
    @State private var amountText: String
    @State private var amountEdited = false
    @State private var createsBooking: Bool
    @State private var acceptsShortfall = false
    @State private var category = ""
    @State private var existingBooking = false
    /// Income bookings of the amount received that are linked to no invoice:
    /// the payment may have been booked by hand (`PaymentRecording.unlinkedIncome`).
    @State private var candidates: [TransactionItem] = []
    /// The candidate to link to the invoice instead of recording a new booking.
    @State private var linkedBookingID: NSManagedObjectID?
    /// The bookings linked to the invoice already (`PaymentRecording.linkedPayments`).
    @State private var linkedPayments = InvoicePayments()
    @State private var errorMessage: String?

    /// - Parameters:
    ///   - initial: A booking among the candidates to link from the start,
    ///     as if it had been chosen under "Existing transaction".
    ///   - yearLock: Which fiscal years are closed.
    ///   - categories: The income categories and their marks.
    init(document: SavedDocument, store: DocumentStore, linking initial: TransactionItem? = nil,
         yearLock: FiscalYearLock = .shared, categories: CategoryManager = .shared,
         onRecorded: @escaping () -> Void) {
        self.document = document
        self.store = store
        self.yearLock = yearLock
        _categories = ObservedObject(wrappedValue: categories)
        self.onRecorded = onRecorded
        let legacy = !document.isTracked
        _dateChosen = State(initialValue: !legacy || initial?.date != nil)
        _createsBooking = State(initialValue: PaymentRecording.defaultCreatesBooking(isLegacy: legacy, hasBooking: false))
        _amountText = State(initialValue: (document.total ?? 0) > 0 ? SwissFormat.plain(document.total ?? 0) : "")
        _linkedBookingID = State(initialValue: initial?.objectID)
        if let date = initial?.date { _paidDate = State(initialValue: date) }
    }

    private var isLegacy: Bool { !document.isTracked }
    private var parsedAmount: Double? { PaymentRecording.parseAmount(amountText) }
    private var knownTotal: Double? { (document.total ?? 0) > 0 ? document.total : nil }
    private var invoiceDate: Date { document.invoiceDate ?? document.date }

    private var amountProblem: LocalizedStringKey? {
        guard let amount = parsedAmount else { return "Enter the amount received." }
        return amount > 0 ? nil : "The amount must be greater than zero."
    }

    private var shortfall: Double? {
        parsedAmount.flatMap { PaymentRecording.shortfall(amount: $0, total: knownTotal) }
    }

    /// The date the archive records: the linked booking's, or the one chosen
    /// (`PaymentRecording.record`).
    private var paymentDate: Date { linkedBookingDate ?? paidDate }

    /// The closed fiscal years whose year-end receivables this payment changes.
    private var closedYearsAffected: [Int] {
        guard let amount = parsedAmount, amount > 0 else { return [] }
        return ReceivableImpact.closedYearsChanged(
            from: document, to: document.afterPayment(on: paymentDate, amount: amount),
            isClosed: { yearLock.isClosed($0) }
        )
    }

    /// The closed fiscal years whose VAT turnover the booking that this
    /// payment links or records changes, besides those of
    /// `closedYearsAffected` (`PaymentRecording.closedYearsWithVATTurnoverChanged`).
    private var closedYearsWithVATTurnoverChanged: [Int] {
        guard let amount = parsedAmount, amount > 0 else { return [] }
        let linked = linkedBooking
        return PaymentRecording.closedYearsWithVATTurnoverChanged(
            document: document, paidDate: paidDate, amount: amount, createsBooking: createsBooking && linked == nil,
            category: category.isEmpty ? nil : category, linking: linked, linkedPayments: linkedPayments,
            marks: categories.marks, closedYears: yearLock.closedYears
        )
    }

    private var canRecord: Bool {
        amountProblem == nil && dateChosen && (shortfall == nil || acceptsShortfall)
    }

    private var linkedBooking: TransactionItem? {
        linkedBookingID.flatMap { id in candidates.first { $0.objectID == id } }
    }

    /// The date of the linked booking, which is the payment date
    /// (`PaymentRecording.record`); nil while no booking is linked.
    private var linkedBookingDate: Date? { linkedBooking?.date }

    /// "20.01.2026 · 2026-004 · Zahlung Schule AG · Unterricht"
    private static func candidateLabel(_ item: TransactionItem) -> String {
        [
            item.date.map(SwissFormat.date),
            item.voucherLabel,
            item.details.flatMap { $0.isEmpty ? nil : $0 },
            CategoryDisplay.uiName(item.category),
        ].compactMap { $0 }.joined(separator: " · ")
    }

    /// The candidates for the amount typed, or for the invoice total while
    /// the amount cannot be read. None when a booking is linked already.
    private func refreshCandidates() {
        if !existingBooking, let amount = parsedAmount ?? knownTotal {
            candidates = PaymentRecording.unlinkedIncome(amount: amount, client: document.clientName, in: viewContext)
        } else {
            candidates = []
        }
        if linkedBooking == nil { linkedBookingID = nil }
    }

    private func text(_ key: String, _ arguments: CVarArg...) -> Text {
        Text(verbatim: String(format: AppLanguage.localized(key), arguments: arguments))
    }

    var body: some View {
        Form {
            Section {
                KeyValueRow("Invoice", value: document.number)
                if let client = document.clientName, !client.isEmpty {
                    KeyValueRow("Client", value: client)
                }
                if let total = knownTotal {
                    KeyValueRow("Invoice total") { AmountText(total) }
                } else {
                    KeyValueRow("Invoice total", value: AppLanguage.localized("Unknown (archived before 2.0)"))
                }
            }

            Section("Payment") {
                LabeledContent("Payment date") {
                    DatePicker("Payment date", selection: $paidDate, displayedComponents: .date)
                        .labelsHidden()
                        .swissDateFormatting()
                        .onChange(of: paidDate) { dateChosen = true }
                        .disabled(linkedBookingDate != nil)
                }
                if linkedBookingDate != nil {
                    FieldMessage("The payment date is the date of the linked transaction.", kind: .info)
                } else if !dateChosen {
                    FieldMessage("Choose the date on which the payment arrived.", kind: .info)
                }
                TextField("Amount received (CHF)", text: $amountText)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .onChange(of: amountText) {
                        amountEdited = true
                        refreshCandidates()
                    }
                if let amountProblem, amountEdited {
                    FieldMessage(amountProblem)
                } else if let amount = parsedAmount, let total = knownTotal, amount > total {
                    FieldMessage(
                        Text("This differs from the invoice total of") + Text(verbatim: " \(SwissFormat.chf(total))."),
                        kind: .info
                    )
                }
                if let missing = shortfall {
                    FieldMessage(
                        text("%@ of the invoice total is still unpaid. Recording this payment marks the invoice as paid, so that amount no longer counts as an open invoice or as a customer receivable at year end.", SwissFormat.chf(missing)),
                        kind: .warning
                    )
                    Toggle("Write off the remaining amount", isOn: $acceptsShortfall)
                }
                if paidDate < FiscalCalendar.calendar.startOfDay(for: invoiceDate) {
                    FieldMessage("The payment date is before the invoice date.", kind: .warning)
                }
                if isLegacy, dateChosen,
                   let year = PaymentRecording.yearPassedBefore(paidDate: paidDate, invoiceDate: invoiceDate) {
                    FieldMessage(
                        text("The payment date is after 31.12.%@. The invoice then counts as a customer receivable at the end of that year.", FiscalCalendar.yearText(year)),
                        kind: .warning
                    )
                }
                if !closedYearsAffected.isEmpty {
                    FieldMessage(
                        Text(verbatim: ReceivableImpact.closedYearsSentence(.openInvoicesChange, years: closedYearsAffected)),
                        kind: .warning
                    )
                }
            }

            Section {
                if !candidates.isEmpty {
                    Picker("Existing transaction", selection: $linkedBookingID) {
                        Text("Do not link").tag(NSManagedObjectID?.none)
                        ForEach(candidates, id: \.objectID) { item in
                            Text(verbatim: Self.candidateLabel(item)).tag(NSManagedObjectID?.some(item.objectID))
                        }
                    }
                    .onChange(of: linkedBookingID) {
                        // The archive's payment date is the date of the booking.
                        if let date = linkedBookingDate {
                            paidDate = date
                            dateChosen = true
                        }
                    }
                    if let linked = linkedBooking {
                        FieldMessage("The payment is linked to this transaction. No new transaction is recorded.", kind: .info)
                        if yearLock.isClosed(date: linked.date ?? paidDate) {
                            FieldMessage("This transaction is in a closed fiscal year. The link is recorded in the change log.", kind: .warning)
                        }
                    } else {
                        FieldMessage("An income transaction of this amount is not linked to any invoice. If it records this payment, choose it under “Existing transaction”. The payment is then linked to it and not recorded twice, and the VAT threshold counts the invoice as its payment is booked.", kind: .warning)
                    }
                }
                if linkedBooking == nil {
                    Toggle("Also record it as income", isOn: $createsBooking)
                    if isLegacy {
                        FieldMessage("Payments received before version 2.0 were entered by hand. Switch the transaction on only if this payment is not in your journal yet.", kind: .info)
                    }
                    if createsBooking {
                        Picker("Income category", selection: $category) {
                            Text("Uncategorized").tag("")
                            ForEach(categories.incomeCategories, id: \.self) { name in
                                CategoryDisplay.text(name).tag(name)
                            }
                        }
                        KeyValueRow("Description", value: PaymentRecording.bookingText(number: document.number, client: document.clientName))
                        if existingBooking {
                            FieldMessage("An income transaction for this invoice already exists. Recording another one counts the payment twice.", kind: .warning)
                        }
                        if yearLock.isClosed(date: paidDate) {
                            FieldMessage("This fiscal year is closed. The transaction is added to a closed year and is recorded in the change log.", kind: .warning)
                        }
                    } else {
                        FieldMessage("Without a transaction the payment is not in the journal or the annual report.", kind: .info)
                    }
                }
                // The transaction's category decides how the VAT turnover
                // counts the invoice while it was open at a year end.
                let vatYears = closedYearsWithVATTurnoverChanged
                if !vatYears.isEmpty {
                    FieldMessage(
                        Text(verbatim: ReceivableImpact.closedYearsSentence(.figuresChange, years: vatYears)),
                        kind: .warning
                    )
                }
            } header: {
                Text("Transaction")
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
                Button("Record Payment") { PendingEdits.commit { record() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canRecord)
            }
        }
        .onAppear {
            existingBooking = PaymentRecording.hasBooking(for: document.number, in: viewContext)
            linkedPayments = PaymentRecording.linkedPayments(for: document.number, in: viewContext)
            refreshCandidates()
            createsBooking = PaymentRecording.defaultCreatesBooking(isLegacy: isLegacy, hasBooking: existingBooking)
        }
    }

    private func record() {
        guard canRecord, let amount = parsedAmount else { return }
        errorMessage = nil
        let linked = linkedBooking
        switch PaymentRecording.record(
            document: document, paidDate: paidDate, amount: amount, createsBooking: createsBooking && linked == nil,
            category: category.isEmpty ? nil : category, linking: linked, store: store, context: viewContext
        ) {
        case .success:
            onRecorded()
            dismiss()
        case .failure(let failure):
            errorMessage = failure.message
        }
    }
}
