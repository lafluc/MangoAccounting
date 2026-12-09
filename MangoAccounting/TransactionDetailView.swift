// TransactionDetailView.swift

import SwiftUI
#if os(macOS)
import AppKit
#endif

struct TransactionDetailView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    /// False while this tab is kept alive behind another one.
    @Environment(\.isActiveTab) private var isActiveTab
    @ObservedObject var transaction: TransactionItem
    @ObservedObject private var fiscalYearLock = FiscalYearLock.shared

    @State private var alert: AlertRequest?
    @State private var showEditSheet = false
    @State private var showReceiptExporter = false
    @State private var history: [AuditEvent] = []

    private var kind: TransactionKind { transaction.kind ?? .expense }

    var body: some View {
        // After a delete, `dismiss()` on a pushed destination does not reliably pop
        // in the macOS split view, and the body would then re-evaluate against a
        // deleted object — nil-and-zero garbage at best, a raised exception at
        // worst.
        if transaction.isDeleted || transaction.managedObjectContext == nil {
            ContentUnavailableView(
                "Transaction Deleted",
                systemImage: "trash",
                description: Text("Pick another transaction from the list.")
            )
        } else {
            content
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                detailsCard
                receiptCard
                historyCard
            }
            .padding(20)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Transaction Details")
        .background(AppTheme.background.ignoresSafeArea())
        .toolbar { detailToolbar }
        .sheet(isPresented: $showEditSheet) {
            NavigationStack {
                AddTransactionView(transactionToEdit: transaction)
            }
            .frame(minWidth: 540, idealWidth: 580, minHeight: 600, idealHeight: 720)
        }
        .fileExporter(
            isPresented: $showReceiptExporter,
            document: ReceiptDocument(data: transaction.billImage ?? Data()),
            contentType: transaction.receipt?.contentType ?? .pdf,
            defaultFilename: transaction.receipt?.filename ?? "Receipt"
        ) { result in
            if case .failure(let error) = result {
                alert = .error("Could Not Save", error.localizedDescription)
            }
        }
        .task(id: transaction.modifiedAt) { loadHistory() }
        .appAlert($alert)
        #if os(macOS)
        .frame(minWidth: 380, idealWidth: 480, minHeight: 560)
        #endif
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: transaction.details ?? "—")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                HStack(spacing: 6) {
                    StatusBadge(kind.label, tone: badgeTone, systemImage: kind.symbolName)
                    if let date = transaction.date, fiscalYearLock.isClosed(date: date) {
                        StatusBadge("Closed fiscal year", tone: .warning, systemImage: "lock.fill")
                            .help("This fiscal year is closed. Changes are allowed and are logged.")
                    }
                }
            }
            Spacer(minLength: 12)
            AmountText(transaction.amount, style: amountStyle)
                .font(.title2.weight(.semibold))
        }
    }

    private var badgeTone: StatusBadge.Tone {
        switch kind {
        case .income: return .positive
        case .expense: return .negative
        case .privateWithdrawal, .privateContribution: return .neutral
        }
    }

    private var amountStyle: AmountText.Style {
        switch kind {
        case .income: return .income
        case .expense: return .expense
        case .privateWithdrawal, .privateContribution: return .plain
        }
    }

    // MARK: - Receipt

    private var receiptCard: some View {
        SectionCard("Receipt", systemImage: "paperclip") {
            if let receipt = transaction.receipt {
                ReceiptPreview(file: receipt, maxHeight: nil)
                HStack(spacing: 12) {
                    #if os(macOS)
                    Button { openInPreview(receipt) } label: {
                        Label("Open in Preview", systemImage: "eye")
                    }
                    #endif
                    Button { showReceiptExporter = true } label: {
                        Label("Save Receipt As…", systemImage: "square.and.arrow.down")
                    }
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "doc.questionmark").font(.system(size: 36, weight: .light))
                    Text("No Receipt").font(.headline)
                    if kind.isOperating && !transaction.hasVoucher {
                        FieldMessage("No receipt attached. Use Edit to add one.", kind: .warning)
                    }
                }
                .foregroundStyle(AppTheme.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 100)
            }
        }
    }

    #if os(macOS)
    /// Writes the receipt to a temporary file and opens it in Preview.
    private func openInPreview(_ receipt: ReceiptFile) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MangoReceipt-\(UUID().uuidString)", isDirectory: true)
        let name = (receipt.filename as NSString).lastPathComponent
        let url = directory.appendingPathComponent(name.isEmpty ? "Receipt" : name)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try receipt.data.write(to: url)
        } catch {
            alert = .error("Could Not Open Receipt", error.localizedDescription)
            return
        }
        if let preview = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") {
            NSWorkspace.shared.open([url], withApplicationAt: preview, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }
    #endif

    // MARK: - Details

    private var detailsCard: some View {
        SectionCard("Details", systemImage: "doc.text") {
            VStack(spacing: 10) {
                KeyValueRow("Voucher No.", value: transaction.voucherLabel ?? "—")
                Divider()
                KeyValueRow("Date", value: SwissFormat.date(transaction.date ?? .now))
                Divider()
                KeyValueRow("Type") { Text(kind.label) }
                if kind.usesCategory {
                    Divider()
                    KeyValueRow("Category") { CategoryDisplay.text(transaction.category) }
                }
                if let counterparty = transaction.counterparty, !counterparty.isEmpty {
                    Divider()
                    KeyValueRow("Client / supplier", value: counterparty)
                }
                if let invoice = transaction.linkedInvoiceNumber, !invoice.isEmpty {
                    Divider()
                    KeyValueRow("Invoice", value: invoice)
                }
                foreignCurrencyRows
                carRows
                Divider()
                KeyValueRow("Retain until", value: Retention.retainUntilText(date: transaction.date ?? .now))
                if let created = transaction.createdAt {
                    Divider()
                    KeyValueRow("Created", value: SwissFormat.dateTime(created))
                }
                if let modified = transaction.modifiedAt, modified != transaction.createdAt {
                    Divider()
                    KeyValueRow("Last changed", value: SwissFormat.dateTime(modified))
                }
            }
        }
    }

    @ViewBuilder
    private var foreignCurrencyRows: some View {
        if let code = transaction.currencyCode, code != "CHF", transaction.originalAmount > 0 {
            Divider()
            KeyValueRow("Original amount") {
                AmountText(transaction.originalAmount, currency: code)
            }
            Divider()
            KeyValueRow("Exchange rate", value: "1 \(code) = CHF \(SwissFormat.decimal(transaction.amount / transaction.originalAmount, maxFractionDigits: 6))")
        }
    }

    @ViewBuilder
    private var carRows: some View {
        if transaction.carKilometers > 0 {
            Divider()
            KeyValueRow("Kilometres", value: "\(SwissFormat.decimal(transaction.carKilometers, maxFractionDigits: 1)) km")
        }
        if let trip = transaction.tripDetails, !trip.isEmpty {
            Divider()
            KeyValueRow("Trip details", value: trip)
        }
    }

    // MARK: - History

    private var historyCard: some View {
        SectionCard("Change log", systemImage: "clock.arrow.circlepath") {
            if history.isEmpty {
                Text("No changes recorded for this transaction.")
                    .font(.callout)
                    .foregroundStyle(AppTheme.textSecondary)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(history, id: \.objectID) { event in
                        HistoryRow(event: event)
                        if event.objectID != history.last?.objectID { Divider() }
                    }
                }
            }
        }
    }

    private func loadHistory() {
        history = AuditTrail.events(for: AuditTrail.entityID(of: transaction), in: viewContext)
    }

    // MARK: - Toolbar and delete

    @ToolbarContentBuilder
    private var detailToolbar: some ToolbarContent {
        // This view is also pushed from the Dashboard's navigation stack, which
        // stays alive behind other tabs: its toolbar items must not stay in the
        // window toolbar after a tab switch.
        if isActiveTab {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { showEditSheet = true } label: { Label("Edit", systemImage: "pencil") }
                    .help("Edit this transaction")

                Button(role: .destructive) { requestDelete() } label: { Label("Delete", systemImage: "trash") }
                    .help("Delete this transaction")
            }
        }
    }

    private func requestDelete() {
        alert = LedgerDeletion.confirmation(for: [transaction]) { deleteTransaction() }
    }

    private func deleteTransaction() {
        viewContext.delete(transaction)
        if let message = viewContext.saveOrRollback() {
            alert = .error("Could Not Delete", message)
            return
        }
        dismiss()
    }
}

/// One change-log entry of a transaction: when, what, and which fields changed.
private struct HistoryRow: View {
    let event: AuditEvent

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(LocalizedStringKey(event.auditAction?.labelKey ?? event.action ?? ""))
                    .font(.callout.weight(.medium))
                Spacer()
                Text(verbatim: event.timestamp.map(SwissFormat.dateTime) ?? "")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
            }
            ForEach(event.fieldChanges) { change in
                Text(verbatim: "\(AuditField.localizedLabel(for: change.key)): \(change.oldValue ?? "–") → \(change.newValue ?? "–")")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let change = (event.detailsObject["receipt"] as? [String: Any])?["change"] as? String {
                receiptChange(change)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
    }

    private func receiptChange(_ change: String) -> Text {
        switch change {
        case "added": return Text("Receipt added")
        case "removed": return Text("Receipt removed")
        default: return Text("Receipt replaced")
        }
    }
}
