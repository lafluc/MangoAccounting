// ReportPreviewSheet.swift
//
// The generated annual-report PDF in a resizable sheet, with Export, Print,
// Save to Archive and Close. Saving never replaces an archived report: when
// the year already has one, the sheet says so and adds a new version.

import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// A generated report PDF waiting in the preview.
struct ReportPreview: Identifiable {
    let id = UUID()
    let year: Int
    let data: Data
    let pageCount: Int
    let includesJournal: Bool
}

struct ReportPreviewSheet: View {
    let preview: ReportPreview
    /// Reports of the year already in the archive, oldest first.
    let archivedVersions: [SavedDocument]
    /// Archives the PDF and returns the stored entry.
    let save: () throws -> SavedDocument
    let onSaved: (SavedDocument) -> Void
    let onClose: () -> Void

    @State private var isExporting = false
    @State private var alert: AlertRequest?

    private var yearText: String { FiscalCalendar.yearText(preview.year) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            #if os(macOS)
            ReportPDFView(data: preview.data)
                .frame(minWidth: 640, minHeight: 640)
            #else
            PDFKitView(data: preview.data)
                .frame(minWidth: 640, minHeight: 640)
            #endif
        }
        .frame(minWidth: 720, idealWidth: 880, maxWidth: .infinity,
               minHeight: 820, idealHeight: 960, maxHeight: .infinity)
        .fileExporter(
            isPresented: $isExporting,
            document: PDFFile(data: preview.data, preferredFileName: ReportArchive.fileName(for: yearText)),
            contentType: .pdf,
            defaultFilename: ReportArchive.fileName(for: yearText)
        ) { result in
            if case .failure(let error) = result {
                alert = .error("Could Not Export", error.localizedDescription)
            }
        }
        .appAlert($alert)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Annual Report \(yearText)")
                    .font(.headline)
                subtitle
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            Spacer(minLength: 16)
            Button {
                isExporting = true
            } label: {
                Label("Export…", systemImage: "square.and.arrow.up")
            }
            .keyboardShortcut("e", modifiers: .command)
            .help(Text("Save a copy of the PDF in a folder of your choice"))

            #if os(macOS)
            Button {
                print()
            } label: {
                Label("Print…", systemImage: "printer")
            }
            .keyboardShortcut("p", modifiers: .command)
            .help(Text("Print the report"))
            #endif

            Button {
                requestSave()
            } label: {
                Label("Save to Archive", systemImage: "archivebox")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("s", modifiers: .command)
            .help(Text("Keep this PDF in the archive for the 10-year retention period"))

            Button("Close", role: .cancel, action: onClose)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var subtitle: Text {
        let pages = Text("Pages: \(preview.pageCount)")
        let journal = preview.includesJournal ? Text("with journal") : Text("without journal")
        return pages + Text(verbatim: " · ") + journal + Text(verbatim: " · ") + Text("German, as filed with the tax return")
    }

    // MARK: - Actions

    private func requestSave() {
        guard let latest = archivedVersions.last else {
            performSave()
            return
        }
        let next = ReportArchive.nextNumber(for: preview.year, in: archivedVersions)
        let savedOn = SwissFormat.date(latest.archivedAt ?? latest.date)
        alert = .confirm(
            title: "Save a New Version?",
            message: Text("The archive already holds the \(yearText) report as \(latest.number), saved on \(savedOn). It stays in the archive; this PDF is added as \(next)."),
            label: "Save as \(next)",
            role: nil,
            action: performSave
        )
    }

    private func performSave() {
        do {
            onSaved(try save())
        } catch {
            // The preview stays open so the user can retry or export instead.
            alert = .error("Could Not Save", error.localizedDescription)
        }
    }

    #if os(macOS)
    private func print() {
        guard let document = PDFDocument(data: preview.data),
              // Shrinks an A4 page onto smaller paper (US Letter) instead of
              // cutting off its footer; A4 paper prints at 100 %.
              let operation = document.printOperation(for: .shared, scalingMode: .pageScaleDownToFit, autoRotate: false)
        else {
            alert = AlertRequest(
                title: "Could Not Print", message: Text("The PDF could not be opened for printing."), confirm: nil
            )
            return
        }
        operation.jobTitle = ReportArchive.fileName(for: yearText)
        if let window = NSApp.keyWindow {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }
    #endif
}

#if os(macOS)
/// The preview's PDF view. It keeps its document — and with it the page and
/// zoom the reader is on — while the sheet's other state changes (an alert,
/// the export panel), and loads a new one only when the PDF itself changes.
private struct ReportPDFView: NSViewRepresentable {
    let data: Data

    final class Coordinator {
        var loadedData: Data?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        load(into: view, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        load(into: view, coordinator: context.coordinator)
    }

    private func load(into view: PDFView, coordinator: Coordinator) {
        guard coordinator.loadedData != data else { return }
        coordinator.loadedData = data
        view.document = PDFDocument(data: data)
    }
}
#endif
