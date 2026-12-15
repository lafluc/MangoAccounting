// AnnualReportView.swift
//
// The Annual Report tab: the year's key figures, what still needs attention
// before filing, the balance-sheet figures only the user knows, the equity
// reconciliation and the statements — and the actions that produce the PDF,
// export the journal, archive the report and close the year.
//
// The figures come from `AnnualReportBuilder`; this screen shows them in the
// app's language, the PDF prints them in German.

import CoreData
import SwiftUI
import UniformTypeIdentifiers

struct AnnualReportView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var tabManager: TabSelectionManager
    /// False while this tab is kept alive behind another one.
    @Environment(\.isActiveTab) private var isActiveTab
    @StateObject private var userSettings = UserSettings()
    @ObservedObject private var yearLock: FiscalYearLock
    /// The category marks: the goods payments of Form 15a and the income
    /// that is not VAT turnover.
    @ObservedObject private var categories: CategoryManager

    /// Every entry, oldest first, without its receipt data
    /// (`LedgerQuery.everyEntryRequest`). The check for expenses without a
    /// receipt still reads the receipt of each expense of the shown year.
    @FetchRequest private var transactions: FetchedResults<TransactionItem>

    @FetchRequest(sortDescriptors: [NSSortDescriptor(keyPath: \AssetItem.purchaseDate, ascending: true)])
    private var assets: FetchedResults<AssetItem>

    /// The stored balance-sheet figures, observed so the screen follows every
    /// edit; read and written through `balanceStore`.
    @AppStorage private var balanceSheetData: Data
    @State private var selectedYear: Int
    @AppStorage("annualReport.includesJournal") private var includesJournal = false

    @State private var documents: [SavedDocument] = []
    /// The stored invoice data of the archived invoices, by document id, for
    /// the VAT they show.
    @State private var invoiceDrafts: [String: InvoiceDraft] = [:]
    @State private var expanded: Set<ReportSectionID>
    @State private var preview: ReportPreview?
    @State private var alert: AlertRequest?
    @State private var journalFile: JournalCSVFile?
    @State private var isExportingJournal = false
    @State private var toast: ToastMessage?
    @State private var scrollTarget: ScrollTarget?
    /// Archive changes that arrived while this tab was hidden.
    @State private var refresh = TabRefresh()
    /// The report last built while this tab was shown (see `body`).
    @State private var reportCache = ShownValueCache<Int, AnnualReport>()

    private let balanceStore: BalanceSheetStore
    private let documentStore: DocumentStore

    /// The year last shown, kept for the session: the tab stays built while
    /// another tab is shown, but a change of the app's language rebuilds it.
    @MainActor private static var lastSelectedYear: Int?

    private enum ScrollTarget: Hashable {
        case figures, equity
    }

    private struct ToastMessage: Identifiable {
        let id = UUID()
        let title: LocalizedStringKey
    }

    /// The defaults are the app's stores; tests and snapshots pass their own,
    /// and may open the screen on a given year.
    init(
        balanceStore: BalanceSheetStore = BalanceSheetStore(),
        documentStore: DocumentStore = .shared,
        yearLock: FiscalYearLock = .shared,
        expandedSections: Set<ReportSectionID> = [.incomeStatement, .balanceSheet],
        selectedYear: Int? = nil,
        categories: CategoryManager = .shared
    ) {
        self.balanceStore = balanceStore
        self.documentStore = documentStore
        _categories = ObservedObject(wrappedValue: categories)
        _transactions = FetchRequest(fetchRequest: LedgerQuery.everyEntryRequest())
        _yearLock = ObservedObject(wrappedValue: yearLock)
        _balanceSheetData = AppStorage(wrappedValue: Data(), BalanceSheetStore.storageKey, store: balanceStore.defaults)
        _expanded = State(initialValue: expandedSections)
        _selectedYear = State(initialValue: selectedYear ?? Self.lastSelectedYear ?? FiscalCalendar.year(of: .now))
    }

    private var yearText: String { FiscalCalendar.yearText(selectedYear) }

    var body: some View {
        // Read so that every stored figure re-renders the screen.
        _ = balanceSheetData
        // While the tab is hidden the last report is reused: this body still
        // runs when the fetched data changes, and building the report is the
        // heavy part. Showing the tab runs the body again with a fresh one.
        let report = reportCache.value(for: selectedYear, isActive: isActiveTab, compute: makeReport)
        let editor = balanceEditor(for: report)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header(report)
                    actionBar(report)
                    ReportKeyFigures(report: report)
                    ReportChecklistCard(report: report, perform: perform)
                    HStack(alignment: .top, spacing: 20) {
                        ReportBalanceInputsCard(report: report, editor: editor)
                            // A new year, or closing and reopening, starts with fresh fields.
                            .id(BalanceCardIdentity(
                                year: report.year, isLocked: editor.isLocked,
                                isFollowingYearClosed: editor.isFollowingYearClosed,
                                isPreviousYearClosed: editor.isPreviousYearClosed
                            ))
                            .id(ScrollTarget.figures)
                        ReportEquityCard(
                            report: report,
                            treatsDifferenceAsPrivate: Binding(
                                get: { report.equity.isDifferenceTreatedAsPrivate },
                                set: { isOn in
                                    if editor.setTreatsDifferenceAsPrivate(isOn) == .notLogged {
                                        alert = .error(
                                            "Could Not Save",
                                            AppLanguage.localized("The change could not be recorded in the change log, so it was not saved. Please try again.")
                                        )
                                    }
                                }
                            ),
                            isLocked: editor.isLocked
                        )
                        .frame(width: 380)
                        .id(ScrollTarget.equity)
                    }
                    ReportStatementSections(report: report, expanded: $expanded)
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: scrollTarget) { _, target in
                guard let target else { return }
                withAnimation { proxy.scrollTo(target, anchor: .top) }
                scrollTarget = nil
            }
        }
        .background(AppTheme.background)
        .navigationTitle("Annual Report")
        // The archive changes in other tabs and windows (payments, new or
        // deleted invoices and reports): the store announces each change, and
        // the app or a window coming to the front may follow changes made
        // outside the app. Shown, the tab reads the archive again at once;
        // hidden, it reads it once when it is shown again.
        .onAppear(perform: reloadDocuments)
        .onChange(of: isActiveTab) { _, active in
            if refresh.activeChanged(to: active) { reloadDocuments() }
        }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            archiveMayHaveChanged()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            archiveMayHaveChanged()
        }
        #endif
        .onChange(of: selectedYear) { _, year in Self.lastSelectedYear = year }
        .onReceive(NotificationCenter.default.publisher(for: .archiveDidChange, object: documentStore)) { _ in
            archiveMayHaveChanged()
        }
        .sheet(item: $preview) { item in
            ReportPreviewSheet(
                preview: item,
                archivedVersions: ReportArchive.versions(of: item.year, in: documents),
                save: { try ReportArchive.save(pdf: item.data, year: item.year, in: documentStore) },
                onSaved: { saved in
                    preview = nil
                    reloadDocuments()
                    showToast("Saved to the archive as \(saved.number)")
                },
                onClose: { preview = nil }
            )
        }
        .fileExporter(
            isPresented: $isExportingJournal,
            document: journalFile,
            contentType: .commaSeparatedText,
            defaultFilename: JournalExport.fileName(for: selectedYear)
        ) { result in
            if case .failure(let error) = result {
                alert = .error("Could Not Export", error.localizedDescription)
            }
        }
        .appAlert($alert)
        .overlay(alignment: .bottom) {
            if let toast {
                ToastView(title: toast.title)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    // MARK: - Header

    private func header(_ report: AnnualReport) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Annual Report \(yearText)")
                    .font(.title2.weight(.semibold))
                Text("Simplified bookkeeping (Art. 957 Abs. 2 OR) · \(report.periodText)")
                    .font(.callout)
                    .foregroundStyle(AppTheme.textSecondary)
                HStack(spacing: 6) {
                    if let closedOn = report.closedOn {
                        StatusBadge("Closed on \(SwissFormat.date(closedOn))", tone: .positive, systemImage: "lock.fill")
                    } else if report.isClosed {
                        StatusBadge("Closed (date unreadable)", tone: .positive, systemImage: "lock.fill")
                    } else {
                        StatusBadge("Open", tone: .neutral, systemImage: "lock.open")
                    }
                    if let latest = report.archivedVersions.last {
                        StatusBadge("Archived as \(latest.number)", tone: .info, systemImage: "archivebox")
                    } else {
                        StatusBadge("Not archived", tone: .neutral, systemImage: "archivebox")
                    }
                }
            }
            Spacer(minLength: 16)
            Picker("Fiscal year", selection: $selectedYear) {
                ForEach(availableYears, id: \.self) { year in
                    Text(verbatim: FiscalCalendar.yearText(year)).tag(year)
                }
            }
            .pickerStyle(.menu)
            .fixedSize()
            .help(Text("The fiscal year the report covers"))
            .accessibilityIdentifier("report-fiscal-year")
        }
    }

    private func actionBar(_ report: AnnualReport) -> some View {
        HStack(spacing: 10) {
            Button(action: generatePDF) {
                Label("Generate PDF…", systemImage: "doc.richtext")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: .command)
            .help(Text("Create the German annual report as a PDF to check, print, export or archive (⌘↩)"))

            Toggle("Include journal", isOn: $includesJournal)
                .toggleStyle(.checkbox)
                .help(Text("Add every transaction of the year as an appendix"))

            Spacer(minLength: 16)

            Button(action: exportJournal) {
                Label("Export Journal…", systemImage: "tablecells")
            }
            .help(Text("Save the year's transactions as a CSV file for Excel or your tax adviser"))

            Button {
                requestCloseOrReopen()
            } label: {
                if report.isClosed {
                    Label("Reopen Year…", systemImage: "lock.open")
                } else {
                    Label("Close Year…", systemImage: "lock")
                }
            }
            .help(report.isClosed
                  ? Text("Allow changes to \(yearText) again; reopening is logged")
                  : Text("Record that the statements of \(yearText) are final"))
        }
    }

    // MARK: - Data

    /// Every year from the earliest to the latest year with bookings, assets,
    /// invoices, reports or balance figures, the current and the selected
    /// year; newest first. A quiet year in between stays selectable, because
    /// its assets keep depreciating and it can still be closed.
    private var availableYears: [Int] {
        var years = Set(transactions.compactMap { $0.date.map(FiscalCalendar.year(of:)) })
        years.formUnion(assets.compactMap(\.purchaseYear))
        years.formUnion(documents.map(\.fiscalYear))
        years.formUnion(balanceStore.storedYears())
        years.insert(FiscalCalendar.year(of: .now))
        years.insert(selectedYear)
        return TransactionYears.newestFirst(spanning: years)
    }

    private func makeReport() -> AnnualReport {
        let identity = ReportIdentity(settings: userSettings)
        var builder = AnnualReportBuilder(
            year: selectedYear,
            transactions: Array(transactions),
            assets: Array(assets),
            invoices: documents,
            balanceStore: balanceStore,
            identity: identity,
            closedOn: yearLock.closedDate(selectedYear),
            // A year whose closing entry cannot be read counts as closed, as
            // the editors of its entries treat it.
            isClosed: yearLock.isClosed(selectedYear),
            closedYearsUnreadable: yearLock.isStoredValueDamaged
        )
        builder.closedYears = Set(yearLock.closedYears)
        if identity.isVATRegistered {
            builder.invoicedVAT = InvoicedVAT.of(year: selectedYear, documents: documents) { invoiceDrafts[$0.id] }
        }
        builder.categoryMarks = categories.marks
        return builder.build()
    }

    private func reloadDocuments() {
        let current = documentStore.listDocuments()
        guard current != documents else { return }
        documents = current
        // Read with the archive, not on every redraw.
        invoiceDrafts = Dictionary(
            current.filter { $0.type == .invoice }.compactMap { document in
                documentStore.draft(for: document).map { (document.id, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Reads the archive again now if the tab is shown, or once it is shown.
    private func archiveMayHaveChanged() {
        if refresh.changed(isActive: isActiveTab) { reloadDocuments() }
    }

    /// Writes the year's balance-sheet figures and logs each change; read-only
    /// once the year is closed.
    /// The following year starts from this year's figures on 31 December,
    /// so they are locked while it is closed; a closed previous year without
    /// year-end figures of its own ends on this year's opening receivables,
    /// so those are locked while it is closed.
    private func balanceEditor(for report: AnnualReport) -> ReportBalanceEditor {
        .logging(
            year: report.year, store: balanceStore, isLocked: report.isClosed,
            isFollowingYearClosed: yearLock.isClosed(report.year + 1),
            isPreviousYearClosed: yearLock.isClosed(report.year - 1), context: viewContext
        )
    }

    /// Fresh fields per year and lock state.
    private struct BalanceCardIdentity: Hashable {
        let year: Int
        let isLocked: Bool
        let isFollowingYearClosed: Bool
        let isPreviousYearClosed: Bool
    }

    // MARK: - Actions

    private func perform(_ action: ReportCheck.Action) {
        switch action {
        case .enterBalanceSheet: scrollTarget = .figures
        case .startOver(let years): requestStartOver(years)
        case .reviewEquity: scrollTarget = .equity
        case .showTransactions: tabManager.selectedTab = .transactions
        case .showAssets: tabManager.selectedTab = .assets
        case .showArchive: tabManager.selectedTab = .saved
        case .closeYear: requestCloseOrReopen()
        case .generatePDF: generatePDF()
        }
    }

    private func generatePDF() {
        // The archive may have changed in another tab since the screen appeared.
        reloadDocuments()
        let layout = ReportDocumentLayout(report: makeReport(), includesJournal: includesJournal)
        guard let data = ReportGenerator.pdfData(for: layout) else {
            alert = AlertRequest(
                title: "Could Not Create the PDF", message: Text("The PDF could not be created. Please try again."),
                confirm: nil
            )
            return
        }
        preview = ReportPreview(
            year: selectedYear, data: data, pageCount: layout.pageCount, includesJournal: includesJournal
        )
    }

    private func exportJournal() {
        journalFile = JournalCSVFile(data: JournalExport.csvData(for: selectedYear, transactions: Array(transactions)))
        isExportingJournal = true
    }

    private func requestCloseOrReopen() {
        // Decide on the archive as it is now. The year-end lists are edited
        // in a sheet, so no figure can be half typed here.
        reloadDocuments()
        let report = makeReport()
        let year = report.year
        let yearText = FiscalCalendar.yearText(year)
        if report.isClosed {
            let closed = report.closedOn.map { Text("\(yearText) was closed on \(SwissFormat.date($0)).") }
                ?? Text("\(yearText) is closed; its closing date cannot be read.")
            alert = .confirm(
                title: "Reopen This Fiscal Year?",
                message: closed + Text(verbatim: " ") + ReopenYearDialog.message(year: year, lock: yearLock),
                label: "Reopen",
                role: nil
            ) {
                if !yearLock.reopen(year, context: viewContext) {
                    ReopenYearDialog.showFailure(reopening: true, year: year) { alert = $0 }
                }
            }
            return
        }
        var message = Text("Closing records that the \(yearText) statements are final. Transactions stay editable, but every change in \(yearText) asks for a confirmation and is logged.")
        if year >= FiscalCalendar.year(of: .now) {
            message = Text("\(yearText) has not ended yet.") + Text(verbatim: " ") + message
        }
        if report.archivedVersions.isEmpty {
            message = message + Text(verbatim: "\n\n")
                + Text("The report is not archived yet. Generate the PDF and save it to the archive first, so the filed version is kept.")
        }
        alert = .confirm(title: "Close fiscal year \(yearText)?", message: message, label: "Close Year", role: nil) {
            if !yearLock.close(year, context: viewContext) {
                ReopenYearDialog.showFailure(reopening: false, year: year) { alert = $0 }
            }
        }
    }

    /// Starts year-end figures that this version cannot read over without
    /// figures, after a confirmation. Their stored JSON stays as a copy that
    /// Export All Data includes, and each year's start-over is logged. Not
    /// while a closed year depends on the figures
    /// (`BalanceSheetStore.yearsBlockingStartOver(of:isClosed:)`).
    private func requestStartOver(_ years: [Int]) {
        let yearsText = years.map(FiscalCalendar.yearText).joined(separator: ", ")
        alert = .confirm(
            title: "Start Over Without Figures?",
            message: Text("This version of the app cannot read the stored year-end figures of \(yearsText). They stay saved as a copy, which Export All Data… includes as the file balance-sheet-kept-unreadable.json. \(yearsText) then starts without year-end figures, and the change is logged."),
            label: "Start Over"
        ) {
            let log = BalanceSheetStore.startOverLog(context: viewContext)
            var notLogged: [Int] = []
            for year in years where balanceStore.yearsBlockingStartOver(of: year, isClosed: yearLock.isClosed).isEmpty {
                if balanceStore.startOver(year, recordingTo: log) == .notLogged { notLogged.append(year) }
            }
            guard !notLogged.isEmpty else { return }
            let notLoggedText = notLogged.map(FiscalCalendar.yearText).joined(separator: ", ")
            DispatchQueue.main.async {
                alert = AlertRequest(
                    title: "Could Not Start Over",
                    message: Text("The change log could not record the start-over, so the stored figures of \(notLoggedText) stay as they were. Please try again."),
                    confirm: nil
                )
            }
        }
    }

    private func showToast(_ title: LocalizedStringKey) {
        let message = ToastMessage(title: title)
        withAnimation { toast = message }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            if toast?.id == message.id {
                withAnimation { toast = nil }
            }
        }
    }
}

/// Texts of the dialogs that close and reopen a fiscal year, shared by the
/// annual report and the settings.
enum ReopenYearDialog {

    /// What reopening `year` means. Closed later years are named: the
    /// following year starts from the figures on 31 December, which stay
    /// locked while it is closed, and later years carry over the book values
    /// of the assets.
    static func message(year: Int, lock: FiscalYearLock) -> Text {
        let yearText = FiscalCalendar.yearText(year)
        var message = Text("Changes in a reopened year are logged. Statements you already filed for it may no longer match your records.")
        let later = lock.closedYears.filter { $0 > year }
        guard !later.isEmpty else { return message }
        let laterText = later.map(FiscalCalendar.yearText).joined(separator: ", ")
        message = message + Text(verbatim: "\n\n")
            + Text("These later years stay closed: \(laterText). Changes in \(yearText) that carry over into them are treated as changes in a closed year.")
        if later.contains(year + 1) {
            message = message + Text(verbatim: " ")
                + Text("The figures on 31 December \(yearText) stay locked, because \(FiscalCalendar.yearText(year + 1)) starts from them.")
        }
        return message
    }

    /// Shows that the change log could not record the closing or reopening,
    /// once the confirmation has gone.
    static func showFailure(reopening: Bool, year: Int, present: @escaping (AlertRequest) -> Void) {
        let yearText = FiscalCalendar.yearText(year)
        let request = reopening
            ? AlertRequest(
                title: "Could Not Reopen Year",
                message: Text("The change log could not record the reopening, so \(yearText) stays closed. Please try again."),
                confirm: nil
            )
            : AlertRequest(
                title: "Could Not Close Year",
                message: Text("The change log could not record the closing, so \(yearText) stays open. Please try again."),
                confirm: nil
            )
        DispatchQueue.main.async { present(request) }
    }
}
