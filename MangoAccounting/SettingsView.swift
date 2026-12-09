// SettingsView.swift

import SwiftUI
import UniformTypeIdentifiers
import CoreData

struct SettingsView: View {
    /// Whether this instance performs the File > Export All Data… command. The
    /// Settings window (Cmd-,) shows the same screen without it, so the command
    /// is performed once, by the Settings tab.
    var handlesMenuCommands = true

    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var tabManager: TabSelectionManager
    // Created here so the one-time split of a pre-2.0 free-text address runs
    // when Settings is first opened, whichever screen came first.
    @StateObject private var settings = UserSettings()

    @AppStorage(AppLanguage.storageKey) private var language = "en"
    @AppStorage(AppAppearance.storageKey) private var appearanceRaw = AppAppearance.defaultValue.rawValue

    var body: some View {
        Form {
            BusinessSettingsSection()
            PaymentSettingsSection()
            VATSettingsSection()
            InvoiceSettingsSection()
            BookkeepingSettingsSection()

            Section {
                Picker("Language", selection: $language) {
                    Text("English").tag("en")
                    Text("German").tag("de")
                    Text("Oberfränkisch").tag("frk")
                }
                .pickerStyle(.segmented)

                Picker("Appearance", selection: $appearanceRaw) {
                    ForEach(AppAppearance.allCases) { option in
                        Text(option.label).tag(option.rawValue)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Appearance & language")
            }

            Section {
                NavigationLink("Customize Tab Order") {
                    TabOrderSettingsView()
                }
            } header: {
                Text("Tabs")
            }

            DashboardSettingsSection()

            DataSettingsSection(handlesMenuCommands: handlesMenuCommands)
            AboutSettingsSection()
        }
        .formStyle(.grouped)
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle(Text("Settings"))
    }
}

// MARK: - Data

/// Export, change log, closed fiscal years and where the data lives.
private struct DataSettingsSection: View {
    let handlesMenuCommands: Bool

    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var tabManager: TabSelectionManager
    @ObservedObject private var lock = FiscalYearLock.shared

    @State private var isChoosingFolder = false
    /// (files done, files expected) while an export runs.
    @State private var exportProgress: (done: Int, total: Int)?
    @State private var alert: AlertRequest?

    var body: some View {
        Section {
            if let exportProgress {
                LabeledContent("Exporting…") {
                    ProgressView(value: Double(exportProgress.done), total: Double(max(exportProgress.total, 1)))
                        .frame(width: 160)
                }
            } else {
                // Shift-Cmd-E is the File menu's Export All Data…; a second
                // button with the same shortcut would make it ambiguous.
                Button("Export All Data…") { isChoosingFolder = true }
            }
            NavigationLink("Change Log") { AuditLogView() }
            keptUnreadableValues
            closedYears
            locationRow("Database", url: storeFolderURL, reveal: storeFileURL)
            locationRow("Archive", url: archiveURL, reveal: archiveURL)
        } header: {
            Text("Data")
        } footer: {
            Text("The export is a folder with every transaction, asset, receipt, archived document and the change log, readable without this app.")
        }
        // The destination is chosen first; the export folder is then written
        // inside it, in the background, so a cancelled dialog costs nothing.
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let parent): runExport(into: parent)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    alert = .error("Could Not Export", error.localizedDescription)
                }
            }
        }
        .appAlert($alert)
        .modifier(ExportCommandHandler(enabled: handlesMenuCommands, manager: tabManager) {
            if exportProgress == nil { isChoosingFolder = true }
        })
    }

    // MARK: Values that cannot be read

    /// Stored values this version could not read: kept unchanged, and
    /// written into the export, whose README names them.
    @ViewBuilder private var keptUnreadableValues: some View {
        let files = DataExport.keptUnreadable(in: .standard).map(\.file)
        if !files.isEmpty {
            FieldMessage(
                Text("Some stored values cannot be read by this version of the app. They are kept unchanged, and Export All Data… includes them:")
                    + Text(verbatim: " " + files.joined(separator: ", ")),
                kind: .warning
            )
        }
    }

    // MARK: Closed years

    @ViewBuilder private var closedYears: some View {
        if lock.isStoredValueDamaged {
            // Every year reads as open; say why instead of "None".
            VStack(alignment: .leading, spacing: 6) {
                Text("Closed fiscal years")
                FieldMessage(
                    "The stored list of closed fiscal years cannot be read by this version of the app. It is kept unchanged, and every year counts as open until you close it again.",
                    kind: .warning
                )
            }
        } else if lock.closedYears.isEmpty {
            LabeledContent("Closed fiscal years") {
                Text("None").foregroundStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("Closed fiscal years")
                ForEach(lock.closedYears.reversed(), id: \.self) { year in
                    HStack {
                        Text(verbatim: FiscalCalendar.yearText(year)).monospacedDigit()
                        if let closed = lock.closedDate(year) {
                            Text(verbatim: "· " + SwissFormat.date(closed))
                                .foregroundStyle(.secondary)
                        } else {
                            Text("· closing date unreadable")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Reopen…") { confirmReopen(year) }
                            .buttonStyle(.borderless)
                    }
                    .font(.callout)
                }
            }
        }
    }

    private func confirmReopen(_ year: Int) {
        alert = .confirm(
            title: "Reopen This Fiscal Year?",
            message: Text("Changes in a reopened year are logged. Statements you already filed for it may no longer match your records."),
            label: "Reopen"
        ) {
            if !lock.reopen(year, context: viewContext) {
                ReopenYearDialog.showFailure(reopening: true, year: year) { alert = $0 }
            }
        }
    }

    // MARK: Location

    private var storeFileURL: URL? {
        viewContext.persistentStoreCoordinator?.persistentStores.first?.url?.nonDevNull
    }

    private var storeFolderURL: URL? {
        storeFileURL?.deletingLastPathComponent()
    }

    private var archiveURL: URL? {
        try? DocumentStore.shared.archiveDirectoryURL()
    }

    @ViewBuilder private func locationRow(_ title: LocalizedStringKey, url: URL?, reveal: URL?) -> some View {
        LabeledContent(title) {
            if let url {
                HStack(spacing: 8) {
                    Text(verbatim: Self.abbreviatedPath(url))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    #if os(macOS)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([reveal ?? url])
                    }
                    .buttonStyle(.borderless)
                    #endif
                }
            } else {
                Text("Not available").foregroundStyle(.secondary)
            }
        }
    }

    /// The path with the real home folder shown as "~". `abbreviatingWithTildeInPath`
    /// would abbreviate against the sandbox container's home and show
    /// "~/Documents/…" for a folder that is really inside the container.
    static func abbreviatedPath(_ url: URL) -> String {
        let path = url.path
        guard let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir.map({ String(cString: $0) }),
              path == home || path.hasPrefix(home + "/")
        else { return path }
        return "~" + path.dropFirst(home.count)
    }

    // MARK: Export

    /// Writes the export folder inside `parent` on a background context, with
    /// progress, so a large archive neither freezes the window nor sits in memory.
    private func runExport(into parent: URL) {
        guard let coordinator = viewContext.persistentStoreCoordinator else { return }
        let archive = try? DocumentStore.shared.archiveDirectoryURL()
        let scoped = parent.startAccessingSecurityScopedResource()
        exportProgress = (0, 1)
        Task.detached(priority: .userInitiated) {
            defer { if scoped { parent.stopAccessingSecurityScopedResource() } }
            let background = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
            background.persistentStoreCoordinator = coordinator
            let outcome = Result {
                try DataExport.exportFolder(in: parent, context: background, archiveDirectory: archive) { done, total in
                    Task { @MainActor in exportProgress = (done, total) }
                }
            }
            await MainActor.run {
                exportProgress = nil
                finishExport(outcome)
            }
        }
    }

    private func finishExport(_ result: Result<(folder: URL, summary: ExportSummary), Error>) {
        switch result {
        case .success(let exported):
            let summary = exported.summary
            // A permanent record, so it is in German like the other fixed audit texts.
            let logged = AuditTrail.record(
                action: .exportData, entityKind: .app,
                summary: "Datenexport: \(summary.transactionCount) Buchungen, \(summary.assetCount) Anlagen, \(summary.receiptCount) Belege, \(summary.archiveFileCount) Archivdateien",
                details: summary.auditDetails,
                in: viewContext
            ) != nil
            // The files are written either way; the user learns that the log has no entry for them.
            let logNote = logged ? "" : " " + AppLanguage.localized("The change log could not record this export.")
            if summary.skipped.isEmpty {
                alert = .info(
                    "Export Complete",
                    String(
                        format: AppLanguage.localized("%@ transactions, %@ assets, %@ receipts and %@ archive files were exported."),
                        SwissFormat.count(summary.transactionCount), SwissFormat.count(summary.assetCount),
                        SwissFormat.count(summary.receiptCount), SwissFormat.count(summary.archiveFileCount)
                    ) + logNote
                )
            } else {
                alert = .error(
                    "Export Incomplete",
                    String(
                        format: AppLanguage.localized("%@ files could not be read and are missing from the export. They are listed in README.txt: %@"),
                        SwissFormat.count(summary.skipped.count), summary.skipped.prefix(3).joined(separator: "; ")
                    ) + logNote
                )
            }
        case .failure(let error):
            alert = .error("Could Not Export", error.localizedDescription)
        }
    }
}

/// Performs File > Export All Data… when this section is the one that owns it.
private struct ExportCommandHandler: ViewModifier {
    let enabled: Bool
    let manager: TabSelectionManager
    let action: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.onPendingCommand(.exportAllData, in: manager, perform: action)
        } else {
            content
        }
    }
}

private extension URL {
    /// nil for the placeholder location of an in-memory store.
    var nonDevNull: URL? {
        path == "/dev" || path.hasPrefix("/dev/") ? nil : self
    }
}

// MARK: - About

private struct AboutSettingsSection: View {
    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    var body: some View {
        Section {
            LabeledContent("Version") {
                Text(verbatim: versionText).textSelection(.enabled)
            }
            Text("MangoAccounting helps you prepare simplified bookkeeping under Swiss law; it does not replace advice from a tax adviser.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text("About")
        }
    }
}
