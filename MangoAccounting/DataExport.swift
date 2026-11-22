// DataExport.swift
//
// The full export: one folder that keeps the books readable without the app
// (GeBüV asks for records that stay legible for the retention period).
//
//   transactions.csv      every booking of every year, the journal's columns
//   assets.csv            every asset with its schedule figures for the current year
//   audit-log.csv         the change log
//   receipts/             receipt files, named "<voucher>-<original name>"
//   audit-attachments/    receipts and other files kept in the change log
//   archive/              the archived PDFs, invoice sidecars and metadata.json
//   README.txt            what is what, export date, app version
//
// `DataExport.entries` builds the files as plain (path, bytes) pairs, so the
// layout and the CSV columns can be unit-tested; `wrapper(for:)` turns them into
// a directory for `fileExporter`.

import CoreData
import SwiftUI
import UniformTypeIdentifiers

/// One file of the export, at a path relative to the export folder.
struct ExportEntry: Equatable {
    let path: String
    let data: Data
}

/// What the export folder holds, for the README and for the confirmation shown
/// to the user.
struct ExportSummary: Equatable {
    var transactionCount = 0
    var assetCount = 0
    var auditEventCount = 0
    var receiptCount = 0
    var archiveFileCount = 0
}

enum DataExport {

    static let transactionsFile = "transactions.csv"
    static let assetsFile = "assets.csv"
    static let auditLogFile = "audit-log.csv"
    static let readmeFile = "README.txt"
    static let receiptsFolder = "receipts"
    static let auditAttachmentsFolder = "audit-attachments"
    static let archiveFolder = "archive"

    /// "MangoAccounting-Export-2026-11-22": the proposed folder name.
    static func folderName(on date: Date) -> String {
        "MangoAccounting-Export-" + isoDay(date)
    }

    // MARK: - Assets CSV

    static let assetsHeader = [
        "Bezeichnung", "Anlageklasse", "Kaufdatum", "Kaufpreis CHF", "Originalwährung", "Originalpreis",
        "Methode", "Satz %", "Regel Anschaffungsjahr", "Abgangsdatum", "Abgangsart", "Erlös CHF",
        "Privatanteil pauschal", "Notizen", "Erfasst am",
        "Jahr", "Buchwert Jahresanfang CHF", "Abschreibung CHF", "Buchwert Jahresende CHF",
    ]

    /// The row of one asset. The last four columns are the schedule figures for
    /// `year`, under the asset's own first-year rule.
    static func assetRow(for asset: AssetItem, year: Int) -> [String] {
        let rule = asset.depreciationRule
        let currency = asset.currencyCode?.trimmingCharacters(in: .whitespaces).uppercased() ?? ""
        return [
            asset.name ?? "",
            asset.effectiveClass.germanLabel,
            asset.purchaseDate.map(CSVFormat.date) ?? "",
            CSVFormat.amount(asset.purchasePrice),
            currency.isEmpty ? "CHF" : currency,
            CSVFormat.amount(asset.originalPrice),
            asset.isLinear ? "linear" : "degressiv",
            CSVFormat.number(asset.depreciationRate, maxFractionDigits: 2),
            rule == .fullYear ? "Volle Abschreibung im Anschaffungsjahr" : "Anteilig nach Monaten",
            asset.disposalDate.map(CSVFormat.date) ?? "",
            asset.disposal?.germanLabel ?? "",
            asset.disposalDate == nil ? "" : CSVFormat.amount(asset.disposalProceeds),
            asset.privateUseFlatRate ? "ja" : "nein",
            asset.notes ?? "",
            asset.createdAt.map(CSVFormat.timestamp) ?? "",
            String(year),
            CSVFormat.amount(asset.openingBookValue(forYear: year, rule: rule)),
            CSVFormat.amount(asset.depreciation(forYear: year, rule: rule)),
            CSVFormat.amount(asset.bookValue(atEndOfYear: year, rule: rule)),
        ]
    }

    static func assetsCSV(for assets: [AssetItem], year: Int) -> Data {
        CSVFormat.data(header: assetsHeader, rows: assets.map { assetRow(for: $0, year: year) })
    }

    // MARK: - File names

    /// "2026-007-Invoice.pdf": the receipt's own name behind its voucher number,
    /// made safe as a file name. A second receipt with the same resulting name
    /// gets "-2", "-3" … before the extension; `taken` records the names used.
    static func receiptFileName(
        voucher: String?, original: String?, type: String?, taken: inout Set<String>
    ) -> String {
        let fallbackExtension = (type ?? "").lowercased() == "pdf" ? "pdf" : (type?.isEmpty == false ? type!.lowercased() : "bin")
        let base = DocumentStore.sanitizedFileComponent(original ?? "", fallback: "receipt.\(fallbackExtension)")
        let prefix = (voucher?.isEmpty == false) ? voucher! + "-" : ""
        return uniqueName(prefix + base, taken: &taken)
    }

    private static func uniqueName(_ name: String, taken: inout Set<String>) -> String {
        var candidate = name
        var counter = 2
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        while taken.contains(candidate.lowercased()) {
            candidate = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
            counter += 1
        }
        taken.insert(candidate.lowercased())
        return candidate
    }

    // MARK: - README

    static func readme(on date: Date, appVersion: String, summary: ExportSummary) -> String {
        """
        MangoAccounting – Datenexport / data export
        ===========================================

        Exportiert am / exported on: \(SwissFormat.dateTime(date))
        App-Version / app version: \(appVersion)

        Deutsch
        -------
        Dieser Ordner enthält alle Daten der App, damit die Buchhaltung auch ohne die App lesbar bleibt.
        Aufbewahrungsfrist: 10 Jahre ab Ende des Geschäftsjahres (OR 958f).
        Die CSV-Dateien sind UTF-8 mit Trennzeichen Semikolon und lassen sich in Excel öffnen.

          transactions.csv    Alle Buchungen aller Jahre (\(summary.transactionCount)), mit Beleg-Nr., Datum, Art, Text, Gegenpartei, Kategorie und Betrag.
          assets.csv          Alle Anlagen (\(summary.assetCount)) mit Abschreibungsangaben für das laufende Jahr.
          audit-log.csv       Änderungsprotokoll (\(summary.auditEventCount) Einträge): wer was wann erfasst, geändert oder gelöscht hat.
          receipts/           Belegdateien (\(summary.receiptCount)), benannt "<Beleg-Nr.>-<Originalname>".
          audit-attachments/  Belege und Dateien, die im Änderungsprotokoll aufbewahrt werden.
          archive/            Archivierte PDF-Dokumente (Rechnungen, Jahresrechnungen), Rechnungsdaten (.invoice.json) und metadata.json (\(summary.archiveFileCount) Dateien).

        English
        -------
        This folder holds all data of the app so the books stay readable without it.
        Retention period: 10 years from the end of the fiscal year (Swiss Code of Obligations art. 958f).
        The CSV files are UTF-8 with semicolon separators and open in Excel.

          transactions.csv    All bookings of all years (\(summary.transactionCount)).
          assets.csv          All assets (\(summary.assetCount)) with this year's depreciation figures.
          audit-log.csv       Change log (\(summary.auditEventCount) entries).
          receipts/           Receipt files (\(summary.receiptCount)), named "<voucher>-<original name>".
          audit-attachments/  Receipts and files kept in the change log.
          archive/            Archived PDF documents, invoice data (.invoice.json) and metadata.json (\(summary.archiveFileCount) files).

        """
    }

    // MARK: - Assembly

    /// Every file of the export. `archiveFiles` are the archive folder's files
    /// as (path relative to it, bytes). Reads receipt and attachment bytes, so
    /// call it off the UI path for big data sets if that ever matters.
    static func entries(
        transactions: [TransactionItem],
        assets: [AssetItem],
        events: [AuditEvent],
        archiveFiles: [ExportEntry],
        now: Date,
        year: Int,
        appVersion: String
    ) -> (entries: [ExportEntry], summary: ExportSummary) {
        var result: [ExportEntry] = []
        var summary = ExportSummary()

        let sorted = transactions.sorted {
            ($0.date ?? .distantPast, $0.voucherYear, $0.voucherNumber)
                < ($1.date ?? .distantPast, $1.voucherYear, $1.voucherNumber)
        }
        var receiptNames = Set<String>()
        var rows: [[String]] = []
        for item in sorted {
            var receiptName = ""
            if let bytes = item.billImage, !bytes.isEmpty {
                receiptName = receiptFileName(
                    voucher: item.voucherLabel, original: item.billFilename, type: item.billType, taken: &receiptNames
                )
                result.append(ExportEntry(path: "\(receiptsFolder)/\(receiptName)", data: bytes))
                summary.receiptCount += 1
            }
            rows.append(JournalCSV.row(for: item, receiptFileName: receiptName))
        }
        result.append(ExportEntry(path: transactionsFile, data: CSVFormat.data(header: JournalCSV.header, rows: rows)))
        summary.transactionCount = sorted.count

        let sortedAssets = assets.sorted { ($0.purchaseDate ?? .distantPast) < ($1.purchaseDate ?? .distantPast) }
        result.append(ExportEntry(path: assetsFile, data: assetsCSV(for: sortedAssets, year: year)))
        summary.assetCount = sortedAssets.count

        var attachmentNames = Set<String>()
        var eventRows: [[String]] = []
        for event in events {
            var written = ""
            if let bytes = event.attachmentData, !bytes.isEmpty {
                let prefix = event.reference.flatMap { $0.isEmpty ? nil : $0 + "-" } ?? ""
                let base = DocumentStore.sanitizedFileComponent(event.attachmentFilename ?? "", fallback: "attachment")
                written = uniqueName(prefix + base, taken: &attachmentNames)
                result.append(ExportEntry(path: "\(auditAttachmentsFolder)/\(written)", data: bytes))
            }
            eventRows.append(AuditLogCSV.row(for: event, attachmentFileName: written))
        }
        result.append(ExportEntry(path: auditLogFile, data: CSVFormat.data(header: AuditLogCSV.header, rows: eventRows)))
        summary.auditEventCount = events.count

        for file in archiveFiles {
            result.append(ExportEntry(path: "\(archiveFolder)/\(file.path)", data: file.data))
        }
        summary.archiveFileCount = archiveFiles.count

        let text = readme(on: now, appVersion: appVersion, summary: summary)
        result.append(ExportEntry(path: readmeFile, data: Data(text.utf8)))
        return (result, summary)
    }

    /// A directory wrapper holding `entries` at their relative paths.
    static func wrapper(for entries: [ExportEntry]) -> FileWrapper {
        let root = FileWrapper(directoryWithFileWrappers: [:])
        for entry in entries {
            let parts = entry.path.split(separator: "/").map(String.init)
            guard let name = parts.last else { continue }
            var directory = root
            for folder in parts.dropLast() {
                if let existing = directory.fileWrappers?[folder] {
                    directory = existing
                } else {
                    let created = FileWrapper(directoryWithFileWrappers: [:])
                    created.preferredFilename = folder
                    directory.addFileWrapper(created)
                    directory = created
                }
            }
            let file = FileWrapper(regularFileWithContents: entry.data)
            file.preferredFilename = name
            directory.addFileWrapper(file)
        }
        return root
    }

    /// The archive folder's files, recursively, as relative paths.
    static func archiveFiles(in directory: URL) -> [ExportEntry] {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        var files: [ExportEntry] = []
        let basePath = directory.standardizedFileURL.path
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let data = try? Data(contentsOf: url) else { continue }
            let full = url.standardizedFileURL.path
            let relative = full.hasPrefix(basePath + "/") ? String(full.dropFirst(basePath.count + 1)) : url.lastPathComponent
            files.append(ExportEntry(path: relative, data: data))
        }
        return files.sorted { $0.path < $1.path }
    }

    /// Reads everything from the store and the archive and builds the export.
    @MainActor
    static func build(
        context: NSManagedObjectContext, store: DocumentStore = .shared, now: Date = .now
    ) throws -> (entries: [ExportEntry], summary: ExportSummary) {
        let transactions = try context.fetch(TransactionItem.fetchRequest())
        let assets = try context.fetch(AssetItem.fetchRequest())
        let events = AuditTrail.allEvents(in: context)
        let archive = (try? store.archiveDirectoryURL()).map(archiveFiles(in:)) ?? []
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let built = entries(
            transactions: transactions, assets: assets, events: events, archiveFiles: archive,
            now: now, year: FiscalCalendar.year(of: now), appVersion: "\(version) (\(build))"
        )
        return built
    }

    private static func isoDay(_ date: Date) -> String {
        let parts = FiscalCalendar.calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// The export as a document for `fileExporter`: a folder.
struct ExportFolderDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.folder] }
    static var writableContentTypes: [UTType] { [.folder] }

    let entries: [ExportEntry]

    init(entries: [ExportEntry]) {
        self.entries = entries
    }

    /// Exports are only written, never opened.
    init(configuration: ReadConfiguration) throws {
        throw CocoaError(.fileReadUnsupportedScheme)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        DataExport.wrapper(for: entries)
    }
}
