// AuditLogView.swift
//
// The change log: every booking, asset, archive and fiscal-year event the app
// recorded, newest first, with search and CSV export. Read-only.

import CoreData
import SwiftUI
import UniformTypeIdentifiers

/// Search over the text of change-log entries.
enum AuditLogSearch {

    /// Whether every word of `query` appears (ignoring case and accents) in at
    /// least one of `fields`. An empty query matches everything.
    static func matches(_ query: String, fields: [String?]) -> Bool {
        let words = fold(query).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let haystack = fields.compactMap { $0 }.map(fold)
        return words.allSatisfy { word in haystack.contains { $0.contains(word) } }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// A CSV file for `fileExporter`.
struct CSVFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    static var writableContentTypes: [UTType] { [.commaSeparatedText] }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct AuditLogView: View {
    @Environment(\.managedObjectContext) private var viewContext
    /// False while this tab is kept alive behind another one.
    @Environment(\.isActiveTab) private var isActiveTab

    @State private var events: [AuditEvent] = []
    @State private var searchText = ""
    @State private var fetchLimit: Int? = AuditLogView.pageSize
    @State private var exportDocument: CSVFileDocument?
    @State private var isExporting = false
    @State private var alert: AlertRequest?

    static let pageSize = 1_000

    /// How many entries to load: the current limit normally, all of them while
    /// searching (an older entry would otherwise look as if it never existed)
    /// or once everything was asked for.
    static func fetchLimit(searchText: String, current: Int?) -> Int? {
        let searching = !searchText.trimmingCharacters(in: .whitespaces).isEmpty
        return searching ? nil : current
    }

    private var visibleEvents: [AuditEvent] {
        events.filter { event in
            AuditLogSearch.matches(searchText, fields: [
                event.summary, event.reference, event.entityID,
                actionTitle(event), entityTitle(event),
                event.timestamp.map(SwissFormat.dateTime),
            ])
        }
    }

    var body: some View {
        Group {
            if events.isEmpty {
                ContentUnavailableView(
                    "No Changes Logged",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Every transaction, asset and archive change is recorded here.")
                )
            } else if visibleEvents.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                List {
                    ForEach(visibleEvents) { event in
                        AuditLogRow(event: event)
                    }
                    if let fetchLimit, events.count >= fetchLimit {
                        Button("Show All Entries") { self.fetchLimit = nil; reload() }
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
        .navigationTitle("Change Log")
        .safeAreaInset(edge: .top, spacing: 0) {
            TabSearchField(text: $searchText, prompt: "Search the change log")
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .toolbar {
            // Pushed inside the Settings tab, which stays alive behind other tabs.
            if isActiveTab {
                ToolbarItem {
                    Button {
                        // The file must hold every matching entry, not just the newest page.
                        if fetchLimit != nil { fetchLimit = nil; reload() }
                        exportDocument = CSVFileDocument(data: AuditLogCSV.data(for: visibleEvents))
                        isExporting = true
                    } label: {
                        Label("Export CSV…", systemImage: "square.and.arrow.up")
                    }
                    .help(Text("Export the entries shown as a CSV file"))
                    .disabled(visibleEvents.isEmpty)
                }
            }
        }
        .fileExporter(
            isPresented: $isExporting,
            document: exportDocument,
            contentType: .commaSeparatedText,
            defaultFilename: "audit-log-\(FiscalCalendar.year(of: .now))"
        ) { result in
            if case .failure(let error) = result {
                alert = .error("Could Not Export", error.localizedDescription)
            }
        }
        .appAlert($alert)
        .onAppear(perform: reload)
        .onChange(of: searchText) { _, text in
            let limit = Self.fetchLimit(searchText: text, current: fetchLimit)
            if limit != fetchLimit { fetchLimit = limit; reload() }
        }
    }

    private func reload() {
        events = AuditTrail.allEvents(in: viewContext, limit: fetchLimit)
    }

    private func actionTitle(_ event: AuditEvent) -> String? {
        event.auditAction.map { AppLanguage.localized($0.labelKey) }
    }

    private func entityTitle(_ event: AuditEvent) -> String? {
        event.auditEntityKind.map { AppLanguage.localized($0.labelKey) }
    }
}

private struct AuditLogRow: View {
    let event: AuditEvent

    var body: some View {
        let changes = event.fieldChanges
        if changes.isEmpty {
            header
        } else {
            DisclosureGroup {
                ForEach(changes) { change in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: AuditField.localizedLabel(for: change.key))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 120, alignment: .leading)
                        Text(verbatim: change.oldValue ?? "—").strikethrough()
                            .foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").imageScale(.small).foregroundStyle(.secondary)
                        Text(verbatim: change.newValue ?? "—")
                    }
                    .font(.callout)
                }
            } label: {
                header
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            StatusBadge(LocalizedStringKey(event.auditAction?.labelKey ?? ""), tone: tone)
                .frame(minWidth: 120, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: event.summary ?? "")
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if let reference = event.reference, !reference.isEmpty {
                        Text(verbatim: reference).monospacedDigit()
                    }
                    if let kind = event.auditEntityKind {
                        Text(LocalizedStringKey(kind.labelKey))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(verbatim: event.timestamp.map(SwissFormat.dateTime) ?? "")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private var tone: StatusBadge.Tone {
        switch event.auditAction {
        case .create: return .positive
        case .delete, .deleteDocument, .invoiceCancelled: return .negative
        case .update, .reopenYear, .invoiceUnpaid, .invoiceAmountSet: return .warning
        case .closeYear, .archiveDocument, .invoicePaid, .exportData: return .info
        default: return .neutral
        }
    }
}
