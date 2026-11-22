// DocumentListView.swift

import SwiftUI
import PDFKit
#if os(macOS)
import AppKit
#endif
import UniformTypeIdentifiers

@MainActor
final class DocumentListViewModel: ObservableObject {

    /// What the detail pane shows for the selected document.
    enum Preview {
        case none
        case loading
        case ready(Data)
        /// The archive lists the document but its PDF file is gone.
        case missing
        /// The file is there but is not a readable PDF.
        case unreadable
    }

    let store: DocumentStore

    /// Every archived document, unfiltered.
    @Published private(set) var documents: [SavedDocument] = []
    @Published var query = ArchiveQuery()
    @Published var selectedDocumentID: SavedDocument.ID? {
        didSet { if selectedDocumentID != oldValue { loadPreview() } }
    }
    @Published private(set) var preview: Preview = .none
    @Published private(set) var integrity: IntegrityStatus?
    /// Non-nil when the archive could not be read or written; presented as an alert.
    @Published var errorMessage: String?
    /// Ids of invoices that have an editable source saved beside their PDF.
    /// Anything archived before that existed is absent here and stays read-only.
    @Published private(set) var editableIDs: Set<String> = []

    private var previewGeneration = 0

    init(store: DocumentStore) {
        self.store = store
    }

    var visibleDocuments: [SavedDocument] { query.apply(to: documents) }

    var selectedDocument: SavedDocument? {
        guard let id = selectedDocumentID else { return nil }
        return documents.first { $0.id == id }
    }

    /// Re-reads the archive. The search text, filters and selection survive.
    func reload() {
        let previous = selectedDocument
        do {
            documents = try store.documents()
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        editableIDs = store.idsWithDrafts()
        ensureSelection()
        // The PDF is read again only when it may have changed, so a reload
        // after recording a payment does not blank the preview.
        if let current = selectedDocument, let previous, current.id == previous.id,
           current.sha256 == previous.sha256, current.fileName == previous.fileName,
           case .ready = preview {
            return
        }
        loadPreview()
    }

    /// Keeps a selection that is still listed; otherwise selects the first row.
    func ensureSelection() {
        let visible = visibleDocuments
        if let id = selectedDocumentID, visible.contains(where: { $0.id == id }) { return }
        selectedDocumentID = visible.first?.id
    }

    var canExport: Bool {
        if case .ready = preview { return true }
        return false
    }

    func isEditable(_ document: SavedDocument) -> Bool {
        document.type == .invoice && editableIDs.contains(document.id)
    }

    /// Reads the PDF and checks its checksum off the main thread: both read
    /// the whole file, and a long archive must not stall the list while a row
    /// is selected.
    private func loadPreview() {
        previewGeneration += 1
        let generation = previewGeneration
        guard let document = selectedDocument else {
            preview = .none
            integrity = nil
            return
        }
        preview = .loading
        integrity = nil
        let store = store
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (Preview, IntegrityStatus) in
                let status = store.verifyIntegrity(of: document)
                guard let data = store.loadPDF(for: document) else { return (.missing, .missingFile) }
                return (PDFDocument(data: data) == nil ? .unreadable : .ready(data), status)
            }.value
            // A newer selection has started loading; this result is stale.
            guard generation == previewGeneration else { return }
            preview = result.0
            integrity = result.1
        }
    }

    func delete(_ document: SavedDocument) {
        do {
            try store.delete(document: document)
        } catch {
            errorMessage = error.localizedDescription
        }
        reload()
    }

    /// Runs an archive change and reloads; a failure is shown instead of lost.
    func perform(_ change: () throws -> Void) {
        do {
            try change()
        } catch {
            errorMessage = error.localizedDescription
        }
        reload()
    }
}

struct DocumentListView: View {
    @StateObject private var viewModel: DocumentListViewModel
    // Held only to hand on to the invoice editor below. A sheet does inherit the
    // environment, but InvoiceGeneratorView requires this object and would trap if
    // it ever did not — so it is passed explicitly rather than relied upon.
    @EnvironmentObject private var tabManager: TabSelectionManager
    @State private var alert: AlertRequest?

    @State private var documentToExport: PDFFile?
    @State private var isExporting = false
    @State private var invoiceEditorTarget: InvoiceEditorTarget?
    @State private var paymentTarget: SavedDocument?

    init(store: DocumentStore = .shared) {
        _viewModel = StateObject(wrappedValue: DocumentListViewModel(store: store))
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                // Without a width the sidebar collapses so far that the empty-state
                // text wrapped to one word per line.
                .navigationSplitViewColumnWidth(min: 320, ideal: 360, max: 480)
        } detail: {
            detail
        }
        .onAppear { viewModel.reload() }
        .onChange(of: viewModel.query) { viewModel.ensureSelection() }
        .sheet(item: $invoiceEditorTarget, onDismiss: { viewModel.reload() }) { target in
            NavigationStack {
                InvoiceGeneratorView(
                    editingDocument: target.document,
                    initialDraft: target.draft
                )
            }
            .environmentObject(tabManager)
            .frame(minWidth: 560, idealWidth: 680, minHeight: 560, idealHeight: 760)
        }
        .sheet(item: $paymentTarget) { document in
            NavigationStack {
                RecordPaymentSheet(document: document, store: viewModel.store) { viewModel.reload() }
            }
        }
        .fileExporter(isPresented: $isExporting, document: documentToExport, contentType: .pdf) { result in
            if case .failure(let error) = result {
                viewModel.errorMessage = error.localizedDescription
            }
        }
        .appAlert($alert)
        // The view model reports store failures; surface them through the same
        // single alert slot rather than a second .alert modifier, which SwiftUI
        // would silently ignore.
        .onChange(of: viewModel.errorMessage) {
            guard let message = viewModel.errorMessage else { return }
            alert = .error("Saved Files", message)
            viewModel.errorMessage = nil
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            if !viewModel.documents.isEmpty {
                filterBar
                Divider()
            }
            if viewModel.documents.isEmpty {
                PlaceholderView(
                    systemImageName: "archivebox.fill",
                    title: "No Saved Files",
                    subtitle: "Saved invoices and reports will appear here."
                )
            } else {
                List(selection: $viewModel.selectedDocumentID) {
                    ForEach(viewModel.visibleDocuments) { document in
                        DocumentRow(document: document)
                            .tag(document.id)
                            .contextMenu { actionMenu(for: document, includesRecordPayment: true) }
                    }
                }
                .scrollContentBackground(.hidden)
                .onDeleteCommand {
                    if let document = viewModel.selectedDocument { requestDelete(document) }
                }
                .overlay {
                    if viewModel.visibleDocuments.isEmpty {
                        ContentUnavailableView.search(text: viewModel.query.text)
                    }
                }
            }
        }
        .background(AppTheme.background)
        // Attached whether or not the archive is empty, so the field does not
        // appear and disappear as files come and go.
        .searchable(text: $viewModel.query.text, prompt: "Search number, client or amount")
        .navigationTitle("Saved Files")
    }

    private var filterBar: some View {
        VStack(spacing: 8) {
            Picker("Show", selection: $viewModel.query.kind) {
                ForEach(ArchiveKindFilter.allCases) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 8) {
                Picker("Payment status", selection: $viewModel.query.status) {
                    ForEach(ArchiveStatusFilter.allCases) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                }
                .help(Text("Filter by payment status"))
                Picker("Sort", selection: $viewModel.query.sort) {
                    ForEach(ArchiveSort.allCases) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                }
                .help(Text("Sort order"))
            }
            .labelsHidden()
        }
        .padding(12)
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        if let document = viewModel.selectedDocument {
            VStack(spacing: 0) {
                DocumentHeader(
                    document: document,
                    integrity: viewModel.integrity,
                    isEditable: viewModel.isEditable(document),
                    primaryActions: { primaryActions(for: document) },
                    moreMenu: { actionMenu(for: document, includesRecordPayment: false) }
                )
                Divider()
                preview(of: document)
            }
            .background(AppTheme.background)
        } else {
            PlaceholderView(
                systemImageName: "doc.text.magnifyingglass",
                title: "No File Selected",
                subtitle: "Select a file from the list to see a preview."
            )
        }
    }

    @ViewBuilder
    private func preview(of document: SavedDocument) -> some View {
        switch viewModel.preview {
        case .ready(let data):
            PDFKitView(data: data)
        case .none, .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .missing:
            ContentUnavailableView {
                Label("The PDF file is missing", systemImage: "exclamationmark.triangle")
            } description: {
                Text("The archive lists this document, but its file is no longer in the archive folder. Restore the file from a backup or export, or delete the entry.")
            } actions: {
                Button("Show Archive Folder") { revealArchive() }
            }
        case .unreadable:
            ContentUnavailableView {
                Label("The PDF file cannot be read", systemImage: "exclamationmark.triangle")
            } description: {
                Text("The file exists but is not a valid PDF. Restore it from a backup or export.")
            } actions: {
                Button("Show in Finder") { reveal(document) }
            }
        }
    }

    // MARK: - Actions

    /// The buttons that stay visible in the detail header.
    @ViewBuilder
    private func primaryActions(for document: SavedDocument) -> some View {
        if document.type == .invoice {
            switch document.paymentStatus {
            case .open, .overdue:
                Button {
                    paymentTarget = document
                } label: {
                    Label("Record Payment…", systemImage: "banknote")
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accentFill)
                .help("Record the customer's payment of this invoice")
            case .unknown:
                Menu {
                    Button("Paid…") { paymentTarget = document }
                    Button("Open") { viewModel.perform { try viewModel.store.setStatusTracked(document) } }
                } label: {
                    Label("Set Status", systemImage: "questionmark.circle")
                }
                .help("This invoice was archived before payments were tracked. Set where it stands.")
            case .paid, .cancelled:
                EmptyView()
            }
        }
        if viewModel.isEditable(document) {
            Button { openEditor(for: document) } label: {
                Label("Edit", systemImage: "pencil")
            }
            .help("Reopen this invoice and change it")
        }
        Button { export(document) } label: {
            Label("Save As…", systemImage: "square.and.arrow.down")
        }
        .disabled(!viewModel.canExport)
        .help("Save a copy of the PDF")
    }

    /// Everything else, in the header's menu and in the row's context menu.
    @ViewBuilder
    private func actionMenu(for document: SavedDocument, includesRecordPayment: Bool) -> some View {
        if document.type == .invoice {
            let status = document.paymentStatus
            if includesRecordPayment {
                switch status {
                case .open, .overdue:
                    Button { paymentTarget = document } label: { Label("Record Payment…", systemImage: "banknote") }
                case .unknown:
                    Button { paymentTarget = document } label: { Label("Set Status: Paid…", systemImage: "checkmark.circle") }
                    Button {
                        viewModel.perform { try viewModel.store.setStatusTracked(document) }
                    } label: { Label("Set Status: Open", systemImage: "clock") }
                case .paid, .cancelled:
                    EmptyView()
                }
                if viewModel.isEditable(document) {
                    Button { openEditor(for: document) } label: { Label("Edit Invoice", systemImage: "pencil") }
                }
            }
            Button { openDuplicate(of: document) } label: {
                Label("Duplicate as New Invoice", systemImage: "plus.square.on.square")
            }
            if case .paid = status {
                Button { requestMarkUnpaid(document) } label: { Label("Mark as Unpaid", systemImage: "arrow.uturn.backward") }
            }
            if case .cancelled = status {} else {
                Button { requestCancel(document) } label: { Label("Cancel Invoice", systemImage: "xmark.circle") }
            }
        }
        Button { reveal(document) } label: { Label("Show in Finder", systemImage: "folder") }
        Divider()
        Button(role: .destructive) { requestDelete(document) } label: { Label("Delete", systemImage: "trash") }
    }

    private func export(_ document: SavedDocument) {
        guard case .ready(let data) = viewModel.preview else { return }
        documentToExport = PDFFile(data: data, preferredFileName: document.fileName)
        isExporting = true
    }

    private func reveal(_ document: SavedDocument) {
        guard let url = viewModel.store.pdfURL(for: document) else { return }
        showInFinder(url)
    }

    private func revealArchive() {
        guard let url = try? viewModel.store.archiveDirectoryURL() else { return }
        showInFinder(url)
    }

    private func showInFinder(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        #endif
    }

    private func openEditor(for document: SavedDocument) {
        guard let draft = viewModel.store.draft(for: document) else {
            alert = .error(
                "Invoice",
                AppLanguage.localized("This invoice was saved before editing was supported, so its details are not stored. Use \"Duplicate as New Invoice\" to re-enter them once.")
            )
            return
        }
        invoiceEditorTarget = InvoiceEditorTarget(document: document, draft: draft)
    }

    /// Opens a new invoice prefilled from an existing one.
    ///
    /// For an invoice with no stored source this is the migration path: whatever
    /// the archive still knows — the client — is carried over, and the result is
    /// editable from then on. The original is left untouched.
    private func openDuplicate(of document: SavedDocument) {
        var draft = viewModel.store.draft(for: document) ?? {
            var fresh = InvoiceDraft.newInvoice(settings: UserSettings())
            fresh.client.name = document.clientName ?? ""
            return fresh
        }()
        // An empty number makes the editor assign the next free one.
        draft.number = ""
        invoiceEditorTarget = InvoiceEditorTarget(document: nil, draft: draft)
    }

    // MARK: - Confirmations

    private func text(_ key: String, _ arguments: CVarArg...) -> Text {
        Text(verbatim: String(format: AppLanguage.localized(key), arguments: arguments))
    }

    private func requestMarkUnpaid(_ document: SavedDocument) {
        alert = .confirm(
            title: "Mark as Unpaid",
            message: text("The recorded payment of invoice %@ is removed and the invoice counts as open again. The income booking that was created for it stays in the Transactions list; delete it there if it was recorded by mistake.", document.number),
            label: "Mark as Unpaid",
            role: nil
        ) {
            viewModel.perform { try viewModel.store.clearPayment(for: document) }
        }
    }

    private func requestCancel(_ document: SavedDocument) {
        alert = .confirm(
            title: "Cancel Invoice",
            message: text("Invoice %@ is marked as cancelled (Storno). Its PDF stays in the archive, its number stays reserved, and it no longer counts as an open invoice. The change is recorded in the change log. Adjust any income booking in Transactions yourself.", document.number),
            label: "Cancel Invoice"
        ) {
            viewModel.perform { try viewModel.store.cancel(document, on: .now) }
        }
    }

    private func requestDelete(_ document: SavedDocument) {
        let key = Date.now <= document.retainUntil
            ? (document.type == .invoice
                ? "Invoice %@ must be kept until %@ (Art. 958f OR). Deleting it removes it from the archive. A copy of the PDF is kept in the change log, and the invoice number stays reserved and is never issued again."
                : "Report %@ must be kept until %@ (Art. 958f OR). Deleting it removes it from the archive. A copy of the PDF is kept in the change log.")
            : (document.type == .invoice
                ? "The retention period of invoice %@ ended on %@. Deleting it removes it from the archive. A copy of the PDF is kept in the change log, and the invoice number stays reserved and is never issued again."
                : "The retention period of report %@ ended on %@. Deleting it removes it from the archive. A copy of the PDF is kept in the change log.")
        alert = .confirm(
            title: "Delete File",
            message: text(key, document.number, SwissFormat.date(document.retainUntil)),
            label: "Delete"
        ) {
            viewModel.delete(document)
        }
    }
}

// MARK: - Row

private struct DocumentRow: View {
    let document: SavedDocument

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: document.type == .invoice ? "doc.text.fill" : "chart.bar.doc.horizontal.fill")
                .font(.title3)
                .foregroundStyle(AppTheme.accent)
                .frame(width: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                title.font(.headline).foregroundStyle(AppTheme.textPrimary).lineLimit(1)
                HStack(spacing: 6) {
                    Text(verbatim: subtitle)
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
            }
            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 3) {
                if document.type == .invoice {
                    if let total = document.total {
                        AmountText(total, currency: document.currency ?? "CHF", showsCurrency: false)
                            .font(.callout.weight(.medium))
                    }
                    document.paymentStatus.badge
                } else {
                    Text(verbatim: SwissFormat.date(document.date))
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private var title: Text {
        document.type == .invoice ? Text("Invoice \(document.number)") : Text("Annual Report \(document.number)")
    }

    private var subtitle: String {
        guard document.type == .invoice else { return SwissFormat.date(document.date) }
        let client = document.clientName ?? ""
        let date = SwissFormat.date(document.invoiceDate ?? document.date)
        return client.isEmpty ? date : "\(client) · \(date)"
    }
}

// MARK: - Header

private struct DocumentHeader<Primary: View, More: View>: View {
    let document: SavedDocument
    let integrity: IntegrityStatus?
    let isEditable: Bool
    @ViewBuilder let primaryActions: Primary
    @ViewBuilder let moreMenu: More

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                (document.type == .invoice ? Text("Invoice \(document.number)") : Text("Annual Report \(document.number)"))
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                if document.type == .invoice { document.paymentStatus.badge }
                if document.type == .invoice, !isEditable {
                    TagLabel(text: "PDF only", tint: AppTheme.textSecondary)
                        .help("Archived before invoices could be edited, so only the PDF is stored.")
                }
                Spacer(minLength: 12)
                primaryActions
                Menu {
                    moreMenu
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More actions")
            }
            .labelStyle(.titleAndIcon)

            HStack(alignment: .top, spacing: 28) {
                if document.type == .invoice {
                    facts
                } else {
                    fact("Archived") { Text(verbatim: SwissFormat.date(document.archivedAt ?? document.date)) }
                }
                fact("Keep until") { Text(verbatim: SwissFormat.date(document.retainUntil)) }
                fact("Integrity") { integrityBadge }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(.bar)
    }

    @ViewBuilder
    private var facts: some View {
        if let client = document.clientName, !client.isEmpty {
            fact("Client") { Text(verbatim: client).lineLimit(1) }
        }
        fact("Invoice date") { Text(verbatim: SwissFormat.date(document.invoiceDate ?? document.date)) }
        if let due = document.dueDate {
            fact("Due") { Text(verbatim: SwissFormat.date(due)) }
        }
        if let total = document.total {
            fact("Total") { AmountText(total, currency: document.currency ?? "CHF") }
        }
        if let paid = document.paidDate {
            fact("Paid") {
                Text(verbatim: SwissFormat.date(paid) + (document.paidAmount.map { " · " + SwissFormat.chf($0) } ?? ""))
            }
        }
        if let cancelled = document.cancelledDate {
            fact("Cancelled") { Text(verbatim: SwissFormat.date(cancelled)) }
        }
    }

    private func fact<Value: View>(_ label: LocalizedStringKey, @ViewBuilder _ value: () -> Value) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(AppTheme.textSecondary)
            value().font(.callout)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var integrityBadge: some View {
        switch integrity {
        case .verified:
            StatusBadge("Verified", tone: .positive, systemImage: "checkmark.seal")
                .help("The PDF is unchanged since it was archived.")
        case .modified:
            StatusBadge("Modified", tone: .negative, systemImage: "exclamationmark.triangle")
                .help("The PDF differs from the copy that was archived. It was changed outside the app.")
        case .noHash:
            StatusBadge("No checksum", tone: .neutral, systemImage: "questionmark.circle")
                .help("Archived before checksums were recorded, so it cannot be verified.")
        case .missingFile:
            StatusBadge("File missing", tone: .negative, systemImage: "xmark.octagon")
        case nil:
            ProgressView().controlSize(.small)
        }
    }
}

// MARK: - Status presentation

extension SavedDocument.PaymentStatus {
    /// The badge shown in rows and in the detail header.
    var badge: StatusBadge {
        switch self {
        case .open: return StatusBadge("Open", tone: .info, systemImage: "clock")
        case .overdue: return StatusBadge("Overdue", tone: .negative, systemImage: "exclamationmark.circle")
        case .paid: return StatusBadge("Paid", tone: .positive, systemImage: "checkmark.circle")
        case .cancelled: return StatusBadge("Cancelled", tone: .neutral, systemImage: "xmark.circle")
        case .unknown: return StatusBadge("Status unknown", tone: .warning, systemImage: "questionmark.circle")
        }
    }
}

// MARK: - Supporting types

struct PDFFile: FileDocument, Transferable {
    static var readableContentTypes: [UTType] { [.pdf] }
    var data: Data
    var preferredFileName: String = "Document.pdf"

    init(data: Data = Data(), preferredFileName: String? = nil) {
        self.data = data
        if let name = preferredFileName { self.preferredFileName = name }
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
        self.preferredFileName = configuration.file.filename ?? "Document.pdf"
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        return FileWrapper(regularFileWithContents: data)
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { file in file.data }
        .suggestedFileName { file in file.preferredFileName }
    }
}

/// Identifies which invoice the editor sheet should open.
struct InvoiceEditorTarget: Identifiable {
    /// `nil` when composing a new invoice (a duplicate) rather than editing one.
    let document: SavedDocument?
    let draft: InvoiceDraft

    var id: String { document?.id ?? "new:\(draft.number)" }
}

/// Small inline chip, matching the pill already used for foreign-currency amounts.
struct TagLabel: View {
    let text: LocalizedStringKey
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(tint.opacity(0.18))
            .foregroundColor(tint)
            .clipShape(Capsule())
    }
}
