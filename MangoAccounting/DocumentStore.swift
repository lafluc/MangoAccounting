// DocumentStore.swift

import CoreData
import CryptoKit
import Foundation

// A single, unified model for any saved document's metadata
struct SavedDocument: Identifiable, Codable, Hashable {
    enum DocumentType: String, Codable {
        case invoice, report
    }

    /// Where an invoice stands. Reports are always `.unknown`.
    enum PaymentStatus: Hashable {
        case open
        /// Unpaid after its due date.
        case overdue(dueDate: Date)
        case paid
        case cancelled
        /// Archived before 2.0 and not yet given a status by the user.
        case unknown
    }

    /// The document's business key: an invoice number, or a report year.
    var number: String
    var fileName: String
    var date: Date
    var type: DocumentType
    var clientName: String? // Optional, only for invoices

    // Added in 2.0. All optional, so every metadata.json written before decodes
    // unchanged, and absent values are left out when written, so older builds
    // read the index as before.

    /// Amount payable (invoices).
    var total: Double?
    var currency: String?
    var invoiceDate: Date?
    var dueDate: Date?
    var paidDate: Date?
    var paidAmount: Double?
    /// Date of a cancellation (Storno); the PDF is kept.
    var cancelledDate: Date?
    /// True for invoices whose payment status is recorded — every invoice saved
    /// by 2.0, and older ones once the user sets a status. Nil means unknown.
    var paymentStatusTracked: Bool?
    /// SHA-256 of the PDF when it was archived, lowercase hex.
    var sha256: String?
    var archivedAt: Date?

    /// Identity that is unique across both kinds.
    ///
    /// `number` alone is not: an invoice numbered "2025" and the 2025 annual
    /// report shared it, which gave `ForEach` duplicate ids and made the sidebar
    /// preview or delete the wrong row.
    var id: String { "\(type.rawValue):\(number)" }

    /// The stored keys are unchanged — `number` is still written as "id" — so
    /// every metadata.json written by an earlier build decodes as-is.
    private enum CodingKeys: String, CodingKey {
        case number = "id"
        case fileName
        case date
        case type
        case clientName
        case total, currency, invoiceDate, dueDate, paidDate, paidAmount, cancelledDate
        case paymentStatusTracked, sha256, archivedAt
    }

    init(
        number: String,
        fileName: String,
        date: Date,
        type: DocumentType,
        clientName: String? = nil,
        total: Double? = nil,
        currency: String? = nil,
        invoiceDate: Date? = nil,
        dueDate: Date? = nil,
        paidDate: Date? = nil,
        paidAmount: Double? = nil,
        cancelledDate: Date? = nil,
        paymentStatusTracked: Bool? = nil,
        sha256: String? = nil,
        archivedAt: Date? = nil
    ) {
        self.number = number
        self.fileName = fileName
        self.date = date
        self.type = type
        self.clientName = clientName
        self.total = total
        self.currency = currency
        self.invoiceDate = invoiceDate
        self.dueDate = dueDate
        self.paidDate = paidDate
        self.paidAmount = paidAmount
        self.cancelledDate = cancelledDate
        self.paymentStatusTracked = paymentStatusTracked
        self.sha256 = sha256
        self.archivedAt = archivedAt
    }

    var isTracked: Bool { paymentStatusTracked == true }

    /// The status as it stood at `asOf`.
    func paymentStatus(asOf: Date) -> PaymentStatus {
        guard type == .invoice, isTracked else { return .unknown }
        if let cancelledDate, cancelledDate <= asOf { return .cancelled }
        if let paidDate, paidDate <= asOf { return .paid }
        if let dueDate {
            let calendar = FiscalCalendar.calendar
            if calendar.startOfDay(for: dueDate) < calendar.startOfDay(for: asOf) {
                return .overdue(dueDate: dueDate)
            }
        }
        return .open
    }

    var paymentStatus: PaymentStatus { paymentStatus(asOf: .now) }

    /// Whether the invoice was an unpaid customer receivable (Debitor) at
    /// `asOf`: tracked, issued on or before, not cancelled by then, not paid by
    /// then, and with a positive total.
    func isOpenReceivable(asOf: Date) -> Bool {
        guard type == .invoice, isTracked, (total ?? 0) > 0 else { return false }
        if let cancelledDate, cancelledDate <= asOf { return false }
        guard (invoiceDate ?? date) <= asOf else { return false }
        if let paidDate, paidDate <= asOf { return false }
        return true
    }

    /// What the invoice adds to the open receivables at `asOf`: its total
    /// while it is an open receivable then, otherwise 0.
    func openReceivableAmount(asOf: Date) -> Double {
        isOpenReceivable(asOf: asOf) ? Money.roundToCents(total ?? 0) : 0
    }

    /// The fiscal years whose receivables `old` and `new` change: each year
    /// at whose 31 December they add different amounts to the open
    /// receivables (a change of status or of the amount), and the year after
    /// it, which starts from those receivables. Checked from the earlier
    /// invoice year through the current year (`now`) or the last year a
    /// payment or cancellation date falls in; a following year after that
    /// has not started and is left out. `new` is nil for a deletion.
    static func receivableYearsChanged(from old: SavedDocument, to new: SavedDocument?, now: Date = .now) -> [Int] {
        let versions = [old] + (new.map { [$0] } ?? [])
        let invoiceYears = versions.map { FiscalCalendar.year(of: $0.invoiceDate ?? $0.date) }
        let eventYears = versions.flatMap { [$0.paidDate, $0.cancelledDate].compactMap { $0 } }.map(FiscalCalendar.year(of:))
        let first = invoiceYears.min() ?? FiscalCalendar.year(of: now)
        let last = max(FiscalCalendar.year(of: now), eventYears.max() ?? first, invoiceYears.max() ?? first)
        guard first <= last else { return [] }
        let yearEnds = (first...last).filter { year in
            let end = FiscalCalendar.yearBounds(year).end.addingTimeInterval(-1)
            return old.openReceivableAmount(asOf: end) != (new?.openReceivableAmount(asOf: end) ?? 0)
        }
        let following = yearEnds.map { $0 + 1 }.filter { $0 <= last }
        return Set(yearEnds + following).sorted()
    }

    /// The fiscal year the document belongs to: for an invoice the year of its
    /// invoice date; for a report the year in its number ("2026", "2026-2"),
    /// not the day it was archived, which is usually in the following year.
    var fiscalYear: Int {
        if type == .report, let year = Self.fiscalYear(fromReportNumber: number) { return year }
        return FiscalCalendar.year(of: invoiceDate ?? date)
    }

    /// The leading four-digit year of a report number, or nil.
    static func fiscalYear(fromReportNumber number: String) -> Int? {
        let digits = number.trimmingCharacters(in: .whitespaces).prefix { $0.isASCII && $0.isNumber }
        guard digits.count == 4, let year = Int(digits), year >= 1900 else { return nil }
        return year
    }

    /// End of the statutory retention period: 31.12. of the tenth year after
    /// the document's fiscal year (Art. 958f OR counts from the end of the
    /// fiscal year the record belongs to).
    var retainUntil: Date {
        Retention.retainUntil(fiscalYear: fiscalYear)
    }
}

/// Whether an archived PDF is still the file that was archived.
enum IntegrityStatus: Equatable {
    /// The file matches every checksum recorded when it was archived.
    case verified
    /// The file differs from a checksum recorded when it was archived.
    case modified
    /// Archived before hashes were recorded; nothing to compare with.
    case noHash
    /// The PDF is not in the archive folder.
    case missingFile

    /// The status of a file with the checksum `actual`, compared with the
    /// checksum in the archive's index and the one in the change log (nil
    /// where none was recorded). Either one that differs makes the file
    /// modified: whoever edits the PDF and the index alike still differs
    /// from the change log.
    static func of(actual: String, indexed: String?, logged: String?) -> IntegrityStatus {
        let recorded = [indexed, logged]
            .compactMap { $0?.lowercased() }
            .filter { !$0.isEmpty }
        guard !recorded.isEmpty else { return .noHash }
        return recorded.allSatisfy { $0 == actual.lowercased() } ? .verified : .modified
    }
}

/// An archive change for the change log. Passed to `DocumentStore.auditHandler`
/// so the store stays free of Core Data and testable on its own.
struct DocumentAuditRecord {
    let action: AuditAction
    let document: SavedDocument
    let summary: String
    let details: String?
    var attachmentData: Data?
    var attachmentFilename: String?
}

enum DocumentStoreError: LocalizedError {
    /// The archive folder could not be reached or created.
    case directoryUnavailable(underlying: Error)
    /// The index file exists but could not be read or decoded. Treated as fatal
    /// for writes, deliberately — see `loadIndexLocked()`.
    case indexUnreadable(underlying: Error)
    /// A PDF or the index could not be written.
    case writeFailed(underlying: Error)
    /// The document is no longer in the index.
    case documentNotFound
    /// An invoice amount that is not above 0.
    case invalidAmount
    /// The amount of a report, or of an invoice saved with its form data
    /// (whose amount comes from the form), cannot be set on its own.
    case amountFromInvoiceData
    /// The change would alter the open receivables at the end of these closed
    /// fiscal years.
    case closedYears([Int])
    /// The change log could not record the change. The change was undone;
    /// `undone` is false when part of it could not be put back.
    case changeLogFailed(undone: Bool)

    var errorDescription: String? { message(language: AppLanguage.current) }

    /// The description in `language` ("en", "de" or "frk").
    func message(language: String) -> String {
        switch self {
        case .directoryUnavailable(let underlying):
            return String(
                format: AppLanguage.localized("The folder for saved files could not be opened: %@", language: language),
                underlying.localizedDescription)
        case .indexUnreadable(let underlying):
            return String(
                format: AppLanguage.localized("The list of saved files could not be read, so nothing was changed: %@", language: language),
                underlying.localizedDescription)
        case .writeFailed(let underlying):
            return String(
                format: AppLanguage.localized("The file could not be saved: %@", language: language),
                underlying.localizedDescription)
        case .documentNotFound:
            return AppLanguage.localized("The document is no longer in the archive.", language: language)
        case .invalidAmount:
            return AppLanguage.localized("The amount must be greater than zero.", language: language)
        case .amountFromInvoiceData:
            return AppLanguage.localized("This invoice was saved with its invoice data, so its amount comes from there. Edit the invoice to change it.", language: language)
        case .closedYears(let years):
            return String(
                format: AppLanguage.localized("This changes the open invoices at the start or at the end of the closed fiscal years %@. Reopen them in the Annual Report first.", language: language),
                years.map(FiscalCalendar.yearText).joined(separator: ", ")
            )
        case .changeLogFailed(let undone):
            return undone
                ? AppLanguage.localized("The change could not be recorded in the change log, so it was undone. Please try again.", language: language)
                : AppLanguage.localized("The change could not be recorded in the change log, and it could not be undone completely. Check the archive before you continue.", language: language)
        }
    }
}

extension Notification.Name {
    /// Posted on the main thread after every change a `DocumentStore` wrote
    /// (a document saved, replaced or deleted; a payment recorded or removed;
    /// a status, a cancellation or an amount set). The object is the store.
    /// Screens that show figures derived from the archive refresh on it.
    static let archiveDidChange = Notification.Name("MangoAccounting.archiveDidChange")
}

/// Manages saving, loading and deleting archived PDFs plus their index.
///
/// All mutations take a process-wide lock, because the index is maintained by a
/// read-modify-write cycle and several views trigger saves from the main thread.
final class DocumentStore {
    static let shared: DocumentStore = {
        #if DEBUG
        // UI tests get a disposable archive, so a test run can never delete or
        // overwrite documents outside its own fixture.
        if UITestSupport.isActive {
            return DocumentStore(rootDirectory: UITestSupport.documentRoot)
        }
        #endif
        return DocumentStore()
    }()

    private let lock = NSLock()
    private let directoryName = "SavedDocuments"
    private let indexFileName = DocumentStore.indexFileName
    private let issuedNumbersFileName = "issued-invoice-numbers.json"

    /// Overrides the parent of the archive folder. Only used by tests, so they can
    /// exercise the real read/write paths without touching the user's documents.
    private let rootOverride: URL?

    /// Receives the change-log records of every archive change (save, delete,
    /// payment, cancellation) after it has been written, and returns whether
    /// they were saved. When they were not, the change is undone and the
    /// caller gets `DocumentStoreError.changeLogFailed`. Installed at launch
    /// to write the change log; called outside the store's lock, because it
    /// waits for the view context's queue.
    var auditHandler: (([DocumentAuditRecord]) -> Bool)?

    /// The SHA-256 that the change log recorded when the document was last
    /// archived; nil when the log has no such event (documents archived by
    /// 1.x, or a change log that was started over). Installed at launch;
    /// called off the main thread.
    var loggedChecksum: ((SavedDocument) -> String?)?

    private init() {
        self.rootOverride = nil
    }

    init(rootDirectory: URL) {
        self.rootOverride = rootDirectory
    }

    /// The index of the archive folder.
    static let indexFileName = "metadata.json"

    /// The archived documents an index file holds.
    static func decodeIndex(_ data: Data) throws -> [SavedDocument] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([SavedDocument].self, from: data)
    }

    // MARK: - Locations

    /// Resolved on demand rather than cached at init, so a transient failure at
    /// launch does not leave the store permanently broken for the session.
    private func directoryURL() throws -> URL {
        do {
            let documents = try rootOverride ?? FileManager.default.url(
                for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            let directory = documents.appendingPathComponent(directoryName)
            if !FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            return directory
        } catch {
            throw DocumentStoreError.directoryUnavailable(underlying: error)
        }
    }

    /// The archive folder (created if needed), e.g. for "Show in Finder" or an export.
    func archiveDirectoryURL() throws -> URL {
        try directoryURL()
    }

    private func indexURL() throws -> URL {
        try directoryURL().appendingPathComponent(indexFileName)
    }

    private func fileURL(for document: SavedDocument) throws -> URL {
        // A document's stored fileName is built from free text (an invoice
        // number), so it is re-sanitised on every use rather than trusted.
        let safeName = Self.sanitizedFileComponent(document.fileName, fallback: "document.pdf")
        return try directoryURL().appendingPathComponent(safeName)
    }

    /// Location of a document's PDF, or nil if the folder is unavailable.
    func pdfURL(for document: SavedDocument) -> URL? {
        try? fileURL(for: document)
    }

    /// The longest file name the archive writes, extension included.
    static let maxFileNameLength = 100

    /// Makes a string safe to use as one filename component.
    ///
    /// Invoice numbers are free text. Interpolated straight into a path, a "/"
    /// produces an unwritable name and "../" writes outside the archive folder.
    static func sanitizedFileComponent(_ raw: String, fallback: String) -> String {
        let illegal = CharacterSet(charactersIn: #"/\:*?"<>|"#)
            .union(.controlCharacters)
            .union(.newlines)
        var cleaned = raw.components(separatedBy: illegal).joined(separator: "-")
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        // A leading dot would hide the file, and "." / ".." are path traversal.
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        if cleaned.count > maxFileNameLength { cleaned = String(cleaned.prefix(maxFileNameLength)) }
        return cleaned.isEmpty ? fallback : cleaned
    }

    /// A file name for `preferred` that no *other* document in `index` uses,
    /// and that no file in the archive folder (`existingFiles`) has unless the
    /// file belongs to one of `ids`.
    ///
    /// Different invoice numbers can sanitise to the same name ("RE/1" and
    /// "RE:1" both become "RE-1"), and the default file system ignores case, so
    /// two index rows used to share one PDF and saving or deleting one destroyed
    /// the other. A clash now gets "-2", "-3", … before the extension. Names
    /// are compared by stem and ignoring case, because an invoice's PDF and its
    /// sidecar share the stem; a file left behind without a row is never
    /// overwritten either.
    ///
    /// The result is at most `maxFileNameLength` characters with its suffix
    /// and extension intact, and `sanitizedFileComponent` returns it unchanged,
    /// so the name stored in the index is exactly the name on disk.
    static func uniqueFileName(
        _ preferred: String,
        for ids: Set<String>,
        in index: [SavedDocument],
        existingFiles: [String] = []
    ) -> String {
        let safe = sanitizedFileComponent(preferred, fallback: "document.pdf")
        let ownStems = Set(index.filter { ids.contains($0.id) }.map(stemKey(of:)))
        var taken = Set(index.filter { !ids.contains($0.id) }.map(stemKey(of:)))
        for name in existingFiles {
            let stem = stemKey(ofFileName: name)
            if !ownStems.contains(stem) { taken.insert(stem) }
        }

        let stem = (safe as NSString).deletingPathExtension
        let pathExtension = (safe as NSString).pathExtension
        var attempt = 1
        while true {
            let tail = (attempt == 1 ? "" : "-\(attempt)") + (pathExtension.isEmpty ? "" : ".\(pathExtension)")
            let room = max(1, maxFileNameLength - tail.count)
            let candidate = sanitizedFileComponent(String(stem.prefix(room)) + tail, fallback: "document.pdf")
            if !taken.contains(stemKey(ofFileName: candidate)) { return candidate }
            attempt += 1
        }
    }

    /// Lowercased stem of a file in the archive folder: "invoice-re-1" for
    /// "Invoice-RE-1.pdf" and for its sidecar "Invoice-RE-1.invoice.json".
    static func stemKey(ofFileName name: String) -> String {
        let lower = name.lowercased()
        if lower.hasSuffix(draftSuffix) { return String(lower.dropLast(draftSuffix.count)) }
        return (lower as NSString).deletingPathExtension
    }

    /// Lowercased stem of the files a document uses on disk.
    static func stemKey(of document: SavedDocument) -> String {
        stemKey(ofFileName: sanitizedFileComponent(document.fileName, fallback: "document.pdf"))
    }

    /// Lowercased name of a document's PDF on disk (the file system ignores case).
    static func fileKey(of document: SavedDocument) -> String {
        sanitizedFileComponent(document.fileName, fallback: "document.pdf").lowercased()
    }

    /// Whether another row of `index` points at `document`'s PDF. Archives
    /// written before 2.0 can hold two rows that share one file.
    static func sharesPDF(_ document: SavedDocument, with index: [SavedDocument]) -> Bool {
        let key = fileKey(of: document)
        return index.contains { $0.id != document.id && fileKey(of: $0) == key }
    }

    /// Whether another invoice row of `index` reads `document`'s sidecar.
    static func sharesSidecar(_ document: SavedDocument, with index: [SavedDocument]) -> Bool {
        let key = stemKey(of: document)
        return index.contains { $0.id != document.id && $0.type == .invoice && stemKey(of: $0) == key }
    }

    /// Names of the files in the archive folder; empty when it cannot be read.
    private func existingFileNamesLocked() -> [String] {
        guard let directory = try? directoryURL() else { return [] }
        return (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    }

    /// The bytes of a document's PDF and the text of its sidecar, for the
    /// change log; nil for what does not exist.
    private func storedFilesLocked(of document: SavedDocument) -> (pdf: Data?, source: String?) {
        let pdf = (try? fileURL(for: document)).flatMap { try? Data(contentsOf: $0) }
        guard document.type == .invoice else { return (pdf, nil) }
        let source = (try? draftURL(for: document)).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        return (pdf, source)
    }

    /// Puts back what a failed save overwrote: `bytes`, or no file at all.
    private static func restore(_ bytes: Data?, at url: URL) {
        if let bytes {
            try? bytes.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// What a write changes in the archive folder: files and index rows as
    /// they were before the write and as it left them. When the change log
    /// cannot record the write, `undoLocked(_:)` puts them back.
    private struct Undo {
        var files: [(url: URL, before: Data?, after: Data?)] = []
        var rows: [(id: String, before: SavedDocument?, after: SavedDocument?)] = []

        /// Notes a file before the write changes it.
        mutating func keep(_ url: URL?) {
            guard let url, !files.contains(where: { $0.url == url }) else { return }
            files.append((url, try? Data(contentsOf: url), nil))
        }

        /// Notes the rows with these ids as `index` holds them before the write.
        mutating func keepRows(_ ids: [String], of index: [SavedDocument]) {
            for id in ids where !rows.contains(where: { $0.id == id }) {
                rows.append((id, index.first { $0.id == id }, nil))
            }
        }

        /// Notes what the write left: the files as they are now, and the rows
        /// as in `index`, the index it wrote.
        mutating func written(index: [SavedDocument]) {
            files = files.map { ($0.url, $0.before, try? Data(contentsOf: $0.url)) }
            rows = rows.map { row in (row.id, row.before, index.first { $0.id == row.id }) }
        }
    }

    /// Puts back the files and index rows of `undo` that are still as the
    /// write left them. Returns false when one of them changed since, or
    /// could not be put back.
    private func undoLocked(_ undo: Undo) -> Bool {
        var complete = true
        let rows = undo.rows.filter { $0.before != $0.after }
        if !rows.isEmpty {
            do {
                var index = try loadIndexLocked()
                for row in rows {
                    guard index.first(where: { $0.id == row.id }) == row.after else {
                        complete = false
                        continue
                    }
                    index.removeAll { $0.id == row.id }
                    if let before = row.before { index.append(before) }
                }
                try writeIndexLocked(index)
            } catch {
                complete = false
            }
        }
        for file in undo.files where file.before != file.after {
            guard (try? Data(contentsOf: file.url)) == file.after else {
                complete = false
                continue
            }
            do {
                if let before = file.before {
                    try before.write(to: file.url, options: .atomic)
                } else {
                    try FileManager.default.removeItem(at: file.url)
                }
            } catch {
                complete = false
            }
        }
        return complete
    }

    /// Hands `records` to the change log. True when they were saved, and
    /// when the store has no change log (`auditHandler` is nil, as in tests).
    private func log(_ records: [DocumentAuditRecord]) -> Bool {
        guard !records.isEmpty, let auditHandler else { return true }
        return auditHandler(records)
    }

    /// Takes back a write whose change-log records could not be saved, and
    /// returns the error to throw. The issued-number registry keeps a number
    /// the write added: the PDF may already have been printed or sent.
    private func rollBack(_ undo: Undo) -> DocumentStoreError {
        lock.lock()
        let undone = undoLocked(undo)
        lock.unlock()
        if !undone { NSLog("DocumentStore: a change the change log could not record was not undone completely") }
        postChange()
        return .changeLogFailed(undone: undone)
    }

    /// The document exactly as a later read returns it: the index stores
    /// dates without fractional seconds, so a value returned straight from a
    /// save would otherwise not compare equal to the same row read back.
    private static func persisted(_ document: SavedDocument) -> SavedDocument {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? encoder.encode(document),
              let decoded = try? decoder.decode(SavedDocument.self, from: data)
        else { return document }
        return decoded
    }

    /// Lowercase hex SHA-256 of `data`.
    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Reading

    /// The archived documents, newest first. Returns an empty list if the archive
    /// cannot be read — suitable for display, but never for a read-modify-write.
    func listDocuments() -> [SavedDocument] {
        lock.lock()
        defer { lock.unlock() }
        return (try? loadIndexLocked()) ?? []
    }

    /// The archived documents, propagating any failure. Use this wherever the
    /// result feeds a decision or a write.
    func documents() throws -> [SavedDocument] {
        lock.lock()
        defer { lock.unlock() }
        return try loadIndexLocked()
    }

    /// Reads the index.
    ///
    /// A missing or empty file means an empty archive. A file that exists but
    /// cannot be decoded is an *error*, never an empty archive: the previous
    /// behaviour returned `[]` there, and because every write is a
    /// read-modify-write, the next save then replaced the entire archive index
    /// with a single row and orphaned every earlier PDF.
    private func loadIndexLocked() throws -> [SavedDocument] {
        let url = try indexURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw DocumentStoreError.indexUnreadable(underlying: error)
        }
        guard !data.isEmpty else { return [] }

        do {
            return try Self.decodeIndex(data)
        } catch {
            throw DocumentStoreError.indexUnreadable(underlying: error)
        }
    }

    private func writeIndexLocked(_ documents: [SavedDocument]) throws {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = .prettyPrinted
            let data = try encoder.encode(Self.sorted(documents))
            try data.write(to: try indexURL(), options: .atomic)
        } catch let error as DocumentStoreError {
            throw error
        } catch {
            throw DocumentStoreError.writeFailed(underlying: error)
        }
    }

    /// Newest first; ties ordered by id so the list does not reshuffle.
    private static func sorted(_ documents: [SavedDocument]) -> [SavedDocument] {
        documents.sorted { lhs, rhs in
            lhs.date != rhs.date ? lhs.date > rhs.date : lhs.id < rhs.id
        }
    }

    func loadPDF(for document: SavedDocument) -> Data? {
        guard let url = try? fileURL(for: document) else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Compares the archived PDF with the checksums recorded when it was
    /// archived: the one in the archive's index and the one in the change log
    /// (`loggedChecksum`). A document the change log has no checksum for is
    /// compared with the index alone.
    func verifyIntegrity(of document: SavedDocument) -> IntegrityStatus {
        guard let url = try? fileURL(for: document),
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url)
        else { return .missingFile }
        return IntegrityStatus.of(
            actual: Self.sha256Hex(data), indexed: document.sha256, logged: loggedChecksum?(document)
        )
    }

    // MARK: - Writing

    /// Archives a PDF and records it in the index.
    ///
    /// The index is read *first*, so a corrupt index aborts before any file is
    /// written, and the caller is told rather than shown a success message.
    /// Saving under an existing id replaces that document's PDF; the change log
    /// keeps the previous file (bytes and hash). If the index cannot be written,
    /// the previous file is put back.
    ///
    /// - Returns: The document as stored — its file name may carry a suffix if
    ///   another document already used the requested one.
    @discardableResult
    func save(document: SavedDocument, data: Data) throws -> SavedDocument {
        lock.lock()
        var stored = document
        let previous: SavedDocument?
        var previousPDF: Data?
        var undo = Undo()
        do {
            var index = try loadIndexLocked()
            previous = index.first { $0.id == document.id }
            undo.keepRows([document.id], of: index)
            if document.type == .invoice { syncIssuedNumbersLocked(with: index) }

            stored.fileName = Self.uniqueFileName(
                document.fileName, for: [document.id], in: index, existingFiles: existingFileNamesLocked()
            )
            stored.sha256 = Self.sha256Hex(data)
            stored.archivedAt = Date()
            if let previous {
                stored.paidDate = stored.paidDate ?? previous.paidDate
                stored.paidAmount = stored.paidAmount ?? previous.paidAmount
                stored.cancelledDate = stored.cancelledDate ?? previous.cancelledDate
                stored.paymentStatusTracked = stored.paymentStatusTracked ?? previous.paymentStatusTracked
            }

            let url = try fileURL(for: stored)
            let bytesAtTarget = try? Data(contentsOf: url)
            undo.keep(url)
            if let previous {
                previousPDF = Self.fileKey(of: previous) == Self.fileKey(of: stored)
                    ? bytesAtTarget
                    : storedFilesLocked(of: previous).pdf
                undo.keep(try? fileURL(for: previous))
            }
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                throw DocumentStoreError.writeFailed(underlying: error)
            }
            stored = Self.persisted(stored)
            index.removeAll { $0.id == stored.id }
            index.append(stored)
            do {
                try writeIndexLocked(index)
            } catch {
                Self.restore(bytesAtTarget, at: url)
                throw error
            }
            if stored.type == .invoice { syncIssuedNumbersLocked(with: index) }

            // A replaced document under another file name: its old file goes
            // once the index no longer points at it, unless a row still uses it.
            if let previous, Self.fileKey(of: previous) != Self.fileKey(of: stored),
               !Self.sharesPDF(previous, with: index), let oldURL = try? fileURL(for: previous) {
                try? FileManager.default.removeItem(at: oldURL)
            }
            undo.written(index: index)
        } catch {
            lock.unlock()
            throw error
        }
        lock.unlock()

        var details: [String: Any] = ["fileName": stored.fileName, "sha256": stored.sha256 ?? ""]
        var attachment: (data: Data, name: String)?
        if let previous {
            details["replaced"] = true
            details["previousSha256"] = AuditTrail.orNull(previous.sha256)
            if previous.fileName != stored.fileName { details["previousFileName"] = previous.fileName }
            if let previousPDF, previousPDF != data { attachment = (previousPDF, previous.fileName) }
        }
        guard log([record(.archiveDocument, stored, details: details, attachment: attachment)]) else {
            throw rollBack(undo)
        }
        postChange()
        return stored
    }

    /// Removes a document from the archive. The change log keeps its PDF (and
    /// an invoice's editable source); an invoice number stays issued.
    ///
    /// The row is looked up by id in the current index, so a stale copy from
    /// the caller cannot delete a file that now belongs to another document.
    /// Files are removed only after the index no longer points at them, and a
    /// file another row still uses is kept.
    ///
    /// - Throws: `DocumentStoreError.documentNotFound` when the document is no
    ///   longer in the archive; nothing is removed then.
    func delete(document: SavedDocument) throws {
        lock.lock()
        var record: DocumentAuditRecord
        var undo = Undo()
        do {
            var index = try loadIndexLocked()
            guard let entry = index.first(where: { $0.id == document.id }) else {
                throw DocumentStoreError.documentNotFound
            }
            // Its number stays issued, also when this archive had no registry yet.
            if entry.type == .invoice { syncIssuedNumbersLocked(with: index) }
            let removed = storedFilesLocked(of: entry)
            undo.keepRows([entry.id], of: index)
            undo.keep(try? fileURL(for: entry))
            if entry.type == .invoice { undo.keep(try? draftURL(for: entry)) }

            index.removeAll { $0.id == entry.id }
            try writeIndexLocked(index)

            let keepsPDF = Self.sharesPDF(entry, with: index)
            if !keepsPDF, let url = try? fileURL(for: entry), FileManager.default.fileExists(atPath: url.path) {
                do {
                    try FileManager.default.removeItem(at: url)
                } catch {
                    // The row is gone and the bytes are in the change log; a
                    // leftover file is never reused for another document.
                    NSLog("DocumentStore: %@ could not be removed: %@", entry.fileName, error.localizedDescription)
                }
            }
            // Only an invoice has a sidecar; a report never removes one.
            let keepsSidecar = entry.type == .invoice && Self.sharesSidecar(entry, with: index)
            if entry.type == .invoice, !keepsSidecar { removeDraftFileLocked(for: entry) }

            var details: [String: Any] = ["fileName": entry.fileName, "sha256": AuditTrail.orNull(entry.sha256)]
            if keepsPDF || keepsSidecar { details["sharedFileKept"] = true }
            if let source = removed.source { details["source"] = source }
            record = DocumentAuditRecord(
                action: .deleteDocument, document: entry,
                summary: Self.summary(of: entry), details: AuditTrail.json(details)
            )
            record.attachmentData = removed.pdf
            record.attachmentFilename = removed.pdf == nil ? nil : entry.fileName
            undo.written(index: index)
        } catch {
            lock.unlock()
            throw error
        }
        lock.unlock()
        guard log([record]) else { throw rollBack(undo) }
        postChange()
    }

    /// Groups of index rows that point at the same PDF file — possible in an
    /// archive written before 2.0, where "RE/1" and "RE:1" (or "re-1" and
    /// "RE-1") mapped to one file, which then holds only one of them. Each
    /// group has at least two rows.
    func documentsSharingFiles() -> [[SavedDocument]] {
        Dictionary(grouping: listDocuments(), by: Self.fileKey(of:))
            .values
            .filter { $0.count > 1 }
            .map { $0.sorted { $0.id < $1.id } }
            .sorted { Self.fileKey(of: $0[0]) < Self.fileKey(of: $1[0]) }
    }

    // MARK: - Payment status

    /// Records a payment. Marks the invoice as tracked if it was not.
    @discardableResult
    func setPayment(for document: SavedDocument, paidDate: Date, amount: Double) throws -> SavedDocument {
        try updateEntry(document, action: .invoicePaid, details: [
            "paidDate": AuditTrail.timestampText(paidDate), "amount": Money.roundToCents(amount),
        ]) { entry in
            entry.paidDate = paidDate
            entry.paidAmount = Money.roundToCents(amount)
            entry.paymentStatusTracked = true
        }
    }

    /// Removes a recorded payment.
    @discardableResult
    func clearPayment(for document: SavedDocument) throws -> SavedDocument {
        try updateEntry(document, action: .invoiceUnpaid, details: [
            "previousPaidDate": AuditTrail.orNull(document.paidDate.map(AuditTrail.timestampText)),
            "previousAmount": AuditTrail.orNull(document.paidAmount),
        ]) { entry in
            entry.paidDate = nil
            entry.paidAmount = nil
        }
    }

    /// Cancels an invoice (Storno). The PDF and its number stay in the archive.
    @discardableResult
    func cancel(_ document: SavedDocument, on date: Date) throws -> SavedDocument {
        try updateEntry(document, action: .invoiceCancelled, details: [
            "cancelledDate": AuditTrail.timestampText(date),
        ]) { entry in
            entry.cancelledDate = date
            entry.paymentStatusTracked = true
        }
    }

    /// Starts (or stops) tracking the payment status of an invoice archived
    /// before 2.0.
    @discardableResult
    func setStatusTracked(_ document: SavedDocument, tracked: Bool = true) throws -> SavedDocument {
        try updateEntry(document, action: .invoiceStatusTracked, details: ["tracked": tracked]) { entry in
            entry.paymentStatusTracked = tracked
        }
    }

    /// Sets the amount payable, and the due date if one is given, of an
    /// invoice archived without its form data (by 1.x): its PDF shows the
    /// amount, but the index had none, so the invoice could not count as a
    /// receivable. Only the index changes; the PDF and its checksum stay as
    /// archived. A wrong amount can be set again the same way.
    ///
    /// - Throws: `.invalidAmount` unless `total` is above 0;
    ///   `.amountFromInvoiceData` for a report or an invoice saved with its
    ///   form data (edit the invoice instead); `.closedYears` when the change
    ///   alters the open receivables at the end of a year `isYearClosed`
    ///   reports as closed; nothing is written then.
    @discardableResult
    func setInvoiceAmount(
        for document: SavedDocument, total: Double, dueDate: Date? = nil,
        isYearClosed: (Int) -> Bool = AuditTrail.isYearClosed
    ) throws -> SavedDocument {
        let amount = Money.roundToCents(total)
        guard amount > 0 else { throw DocumentStoreError.invalidAmount }
        return try updateEntry(document, action: .invoiceAmountSet, details: [:]) { before, after in
            guard before.type == .invoice, draft(for: before) == nil else {
                throw DocumentStoreError.amountFromInvoiceData
            }
            let closed = SavedDocument.receivableYearsChanged(from: before, to: after).filter(isYearClosed)
            guard closed.isEmpty else { throw DocumentStoreError.closedYears(closed) }
            var changes: [String: Any] = [
                "total": ["old": AuditTrail.orNull(before.total), "new": amount],
            ]
            if before.dueDate != after.dueDate {
                changes["dueDate"] = [
                    "old": AuditTrail.orNull(before.dueDate.map(AuditTrail.timestampText)),
                    "new": AuditTrail.orNull(after.dueDate.map(AuditTrail.timestampText)),
                ]
            }
            return ["changes": changes]
        } mutate: { entry in
            entry.total = amount
            entry.currency = entry.currency ?? "CHF"
            if let dueDate { entry.dueDate = dueDate }
        }
    }

    /// Invoices that were open customer receivables at `asOf`, oldest first.
    /// Pass the end of a day (see `openReceivables(atEndOfYear:)`).
    func openReceivables(asOf: Date) -> [SavedDocument] {
        listDocuments()
            .filter { $0.isOpenReceivable(asOf: asOf) }
            .sorted { ($0.invoiceDate ?? $0.date, $0.number) < ($1.invoiceDate ?? $1.date, $1.number) }
    }

    /// Open receivables on 31 December of `year`, 23:59:59 Swiss time.
    func openReceivables(atEndOfYear year: Int) -> [SavedDocument] {
        openReceivables(asOf: FiscalCalendar.yearBounds(year).end.addingTimeInterval(-1))
    }

    /// Invoices whose payment status is unknown (archived before 2.0, not
    /// cancelled).
    var untrackedInvoiceCount: Int {
        listDocuments().filter { $0.type == .invoice && !$0.isTracked && $0.cancelledDate == nil }.count
    }

    /// Fills in total, invoice date, due date and currency from an invoice's
    /// sidecar where the index lacks them (documents archived before 2.0).
    /// Payment tracking is deliberately left unset. Returns how many documents
    /// changed; run once at launch.
    @discardableResult
    func backfillMissingInvoiceMetadata() -> Int {
        lock.lock()
        let changed = backfillMissingInvoiceMetadataLocked()
        lock.unlock()
        if changed > 0 { postChange() }
        return changed
    }

    private func backfillMissingInvoiceMetadataLocked() -> Int {
        guard var index = try? loadIndexLocked() else { return 0 }

        var changed = 0
        for position in index.indices where index[position].type == .invoice {
            let entry = index[position]
            guard entry.total == nil || entry.invoiceDate == nil || entry.dueDate == nil,
                  let draft = draft(for: entry)
            else { continue }
            index[position].total = entry.total ?? draft.total
            index[position].invoiceDate = entry.invoiceDate ?? draft.invoiceDate
            index[position].dueDate = entry.dueDate ?? draft.dueDate
            index[position].currency = entry.currency ?? "CHF"
            changed += 1
        }
        if changed > 0 {
            do {
                try writeIndexLocked(index)
            } catch {
                return 0
            }
        }
        return changed
    }

    /// Applies `mutate` to the stored entry of `document`, writes the index and
    /// logs `action` with `details`, the invoice's fiscal year and the fiscal
    /// years whose open receivables at 31 December the change alters
    /// ("affectedYears"). `review` sees the stored entry before and after the
    /// change, under the lock: it can refuse the change by throwing (nothing
    /// is written then) or return more details.
    private func updateEntry(
        _ document: SavedDocument,
        action: AuditAction,
        details: [String: Any],
        review: (_ before: SavedDocument, _ after: SavedDocument) throws -> [String: Any] = { _, _ in [:] },
        mutate: (inout SavedDocument) -> Void
    ) throws -> SavedDocument {
        lock.lock()
        let before: SavedDocument
        let updated: SavedDocument
        var details = details
        var undo = Undo()
        do {
            var index = try loadIndexLocked()
            guard let position = index.firstIndex(where: { $0.id == document.id }) else {
                throw DocumentStoreError.documentNotFound
            }
            undo.keepRows([document.id], of: index)
            before = index[position]
            mutate(&index[position])
            index[position] = Self.persisted(index[position])
            updated = index[position]
            details.merge(try review(before, updated)) { _, reviewed in reviewed }
            try writeIndexLocked(index)
            undo.written(index: index)
        } catch {
            lock.unlock()
            throw error
        }
        lock.unlock()

        details["fiscalYear"] = updated.fiscalYear
        details["affectedYears"] = SavedDocument.receivableYearsChanged(from: before, to: updated)
        guard log([record(action, updated, details: details)]) else { throw rollBack(undo) }
        postChange()
        return updated
    }

    private func record(
        _ action: AuditAction, _ document: SavedDocument, details: [String: Any],
        attachment: (data: Data, name: String)? = nil
    ) -> DocumentAuditRecord {
        DocumentAuditRecord(
            action: action, document: document,
            summary: Self.summary(of: document), details: AuditTrail.json(details),
            attachmentData: attachment?.data, attachmentFilename: attachment?.name
        )
    }

    /// Announces a written change (`Notification.Name.archiveDidChange`).
    /// Called once the lock is released, so an observer can read the store
    /// again; from another thread the notification follows on the main thread.
    private func postChange() {
        let post = { NotificationCenter.default.post(name: .archiveDidChange, object: self) }
        if Thread.isMainThread {
            post()
        } else {
            DispatchQueue.main.async(execute: post)
        }
    }

    /// "RE-2026-001 · Acme AG · CHF 1’200.00" for an invoice, "2025 · file" for a report.
    static func summary(of document: SavedDocument) -> String {
        var parts = [document.number]
        if document.type == .invoice {
            if let client = document.clientName, !client.isEmpty { parts.append(client) }
            if let total = document.total { parts.append(SwissFormat.money(total, currency: document.currency ?? "CHF")) }
        } else {
            parts.append(document.fileName)
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Change log

extension AuditTrail {

    /// Adapter for `DocumentStore.loggedChecksum`: the SHA-256 in the latest
    /// "saved to archive" event of the document, read through a context of
    /// its own, so it can be called from any thread.
    static func loggedChecksumLookup(coordinator: NSPersistentStoreCoordinator) -> (SavedDocument) -> String? {
        { [weak coordinator] document in
            guard let coordinator else { return nil }
            return archivedChecksum(entityID: document.id, coordinator: coordinator)
        }
    }

    /// The SHA-256 recorded by the latest `archiveDocument` event of
    /// `entityID`; nil when there is none, or it records no checksum.
    static func archivedChecksum(entityID: String, coordinator: NSPersistentStoreCoordinator) -> String? {
        let reader = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        reader.persistentStoreCoordinator = coordinator
        var checksum: String?
        reader.performAndWait {
            let request = NSFetchRequest<NSDictionary>(entityName: "AuditEvent")
            request.resultType = .dictionaryResultType
            request.propertiesToFetch = ["details"]
            request.predicate = NSPredicate(
                format: "entityID == %@ AND action == %@", entityID, AuditAction.archiveDocument.rawValue
            )
            request.sortDescriptors = [NSSortDescriptor(key: "timestamp", ascending: false)]
            request.fetchLimit = 1
            guard let details = (try? reader.fetch(request))?.first?["details"] as? String,
                  let object = try? JSONSerialization.jsonObject(with: Data(details.utf8)) as? [String: Any],
                  let value = object["sha256"] as? String, !value.isEmpty
            else { return }
            checksum = value.lowercased()
        }
        return checksum
    }

    /// Adapter for `DocumentStore.auditHandler`: logs the events of one
    /// archive change in one save on the store of `context`, and returns
    /// whether they were saved.
    static func documentAuditHandler(context: NSManagedObjectContext) -> ([DocumentAuditRecord]) -> Bool {
        { [weak context] records in
            guard let context else { return false }
            return AuditTrail.record(records.map { record in
                PendingEvent(
                    action: record.action,
                    entityKind: record.document.type == .invoice ? .invoice : .report,
                    entityID: record.document.id,
                    reference: record.document.number,
                    summary: record.summary,
                    details: record.details,
                    attachmentData: record.attachmentData,
                    attachmentFilename: record.attachmentFilename
                )
            }, in: context)
        }
    }
}

// MARK: - Issued invoice numbers

extension DocumentStore {

    /// Normalised form for comparing invoice numbers: trimmed, case-insensitive.
    private static func registryKey(_ number: String) -> String {
        number.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private func issuedNumbersURL() throws -> URL {
        try directoryURL().appendingPathComponent(issuedNumbersFileName)
    }

    /// Every invoice number ever issued, including deleted invoices: the
    /// registry file plus every invoice still in the index.
    ///
    /// Kept in the archive folder next to the index, so it travels with the
    /// archive. An archive written before 2.0 has no registry until
    /// `seedIssuedNumberRegistry()` runs at launch.
    func issuedNumbers() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return loadIssuedNumbersLocked()
    }

    /// Writes every invoice number of the archive into the registry if it is
    /// not there yet, creating the file for an archive written by an earlier
    /// version. Run at launch: until then, deleting or renumbering an old
    /// invoice would forget its number.
    func seedIssuedNumberRegistry() {
        lock.lock()
        defer { lock.unlock() }
        guard let index = try? loadIndexLocked() else { return }
        syncIssuedNumbersLocked(with: index)
    }

    /// The registry file as found.
    private enum RegistryFile {
        case missing
        case stored([String])
        /// Unreadable and could not be moved aside: left alone, not written.
        case blocked
    }

    /// Reads the registry file. One that exists but cannot be decoded is moved
    /// aside ("issued-invoice-numbers-unreadable-<time>.json") rather than
    /// overwritten, and then reads as missing.
    private func readIssuedNumbersFileLocked() -> RegistryFile {
        guard let url = try? issuedNumbersURL() else { return .blocked }
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        if let data = try? Data(contentsOf: url),
           let stored = try? JSONDecoder().decode([String].self, from: data) {
            return .stored(stored)
        }
        let aside = url.deletingLastPathComponent()
            .appendingPathComponent("issued-invoice-numbers-unreadable-\(Self.fileTimestamp()).json")
        do {
            try FileManager.default.moveItem(at: url, to: aside)
            NSLog("DocumentStore: the issued-number registry could not be read and was moved to %@", aside.path)
            return .missing
        } catch {
            return .blocked
        }
    }

    private func loadIssuedNumbersLocked() -> [String] {
        let fromIndex = ((try? loadIndexLocked()) ?? []).filter { $0.type == .invoice }.map(\.number)
        if case .stored(let stored) = readIssuedNumbersFileLocked() {
            return Self.mergedNumbers(stored, fromIndex)
        }
        return Self.mergedNumbers([], fromIndex)
    }

    /// Makes the registry file hold every invoice number of `index` and
    /// `extra`; writes only when something is missing.
    private func syncIssuedNumbersLocked(with index: [SavedDocument], adding extra: [String] = []) {
        let file = readIssuedNumbersFileLocked()
        let stored: [String]
        switch file {
        case .blocked: return
        case .missing: stored = []
        case .stored(let numbers): stored = numbers
        }
        let merged = Self.mergedNumbers(stored, index.filter { $0.type == .invoice }.map(\.number) + extra)
        if case .missing = file {
            writeIssuedNumbersLocked(merged)
        } else if merged.count != stored.count {
            writeIssuedNumbersLocked(merged)
        }
    }

    /// Union of two lists, compared trimmed and case-insensitively (the first
    /// spelling wins), without empty entries, sorted.
    private static func mergedNumbers(_ base: [String], _ more: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for number in base + more {
            let trimmed = number.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(registryKey(trimmed)).inserted else { continue }
            result.append(trimmed)
        }
        return result.sorted()
    }

    /// Adds a number to the registry. Idempotent.
    func registerIssuedNumber(_ number: String) {
        lock.lock()
        defer { lock.unlock() }
        registerIssuedNumberLocked(number)
    }

    private func registerIssuedNumberLocked(_ number: String) {
        syncIssuedNumbersLocked(with: (try? loadIndexLocked()) ?? [], adding: [number])
    }

    /// "20261122-130500" in UTC, for names of files set aside.
    private static func fileTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    private func writeIssuedNumbersLocked(_ numbers: [String]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        guard let url = try? issuedNumbersURL(), let data = try? encoder.encode(numbers.sorted()) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Whether an invoice with this number was ever issued (case-insensitive),
    /// whether or not it is still in the archive.
    func isNumberIssued(_ number: String) -> Bool {
        let key = Self.registryKey(number)
        guard !key.isEmpty else { return false }
        return issuedNumbers().contains { Self.registryKey($0) == key }
            || listDocuments().contains { $0.type == .invoice && Self.registryKey($0.number) == key }
    }
}

// MARK: - Editable invoice sources

extension DocumentStore {

    /// Suffix for the sidecar that holds an invoice's editable source, written
    /// beside its PDF. Its *presence* is what makes an invoice editable:
    /// documents archived by earlier versions simply have no sidecar and stay
    /// view/export-only. Nothing about them is read or rewritten.
    private static let draftSuffix = ".invoice.json"

    private func draftURL(for document: SavedDocument) throws -> URL {
        let safeName = Self.sanitizedFileComponent(document.fileName, fallback: "document.pdf")
        let stem = (safeName as NSString).deletingPathExtension
        return try directoryURL().appendingPathComponent(stem + Self.draftSuffix)
    }

    /// The editable source for a document, or `nil` when there is none — which is
    /// the normal case for anything archived before this feature existed.
    func draft(for document: SavedDocument) -> InvoiceDraft? {
        guard document.type == .invoice,
              let url = try? draftURL(for: document),
              let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(InvoiceDraft.self, from: data)
    }

    /// Ids of archived documents that have an editable source, so a list can be
    /// rendered without a filesystem check per row.
    func idsWithDrafts() -> Set<String> {
        guard let directory = try? directoryURL(),
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path)
        else { return [] }

        let stems = Set(
            names
                .filter { $0.hasSuffix(Self.draftSuffix) }
                .map { String($0.dropLast(Self.draftSuffix.count)) }
        )

        return Set(
            listDocuments()
                .filter { document in
                    let safeName = Self.sanitizedFileComponent(document.fileName, fallback: "document.pdf")
                    return stems.contains((safeName as NSString).deletingPathExtension)
                }
                .map(\.id)
        )
    }

    /// Removes the archive folder entirely. Test-only; guarded so it can never run
    /// against the user's real documents directory.
    func removeAllForTesting() throws {
        guard rootOverride != nil else {
            assertionFailure("removeAllForTesting() is only valid on an injected store")
            return
        }
        let directory = try directoryURL()
        try? FileManager.default.removeItem(at: directory)
    }

    /// The archive filename for an invoice number: "Invoice-<number>.pdf",
    /// with the number shortened so the whole name fits
    /// `maxFileNameLength` and keeps its extension.
    static func invoiceFileName(for number: String) -> String {
        let prefix = "Invoice-"
        let suffix = ".pdf"
        let room = maxFileNameLength - prefix.count - suffix.count
        let safeNumber = sanitizedFileComponent(number, fallback: "unnumbered")
        return prefix + String(safeNumber.prefix(room)) + suffix
    }

    /// Writes an invoice's PDF and its editable source together.
    ///
    /// `replacing` is the archived invoice being edited, if any. Its payment
    /// status is kept — and only its: a new invoice starts tracked and unpaid,
    /// even when saved over the number of another invoice (which the form asks
    /// about first). Every PDF and source this save replaces or removes is kept
    /// in the change log: the edited invoice's previous version on its event,
    /// an overwritten other invoice on a "deleted" event of its own.
    ///
    /// If the number changed, the old PDF and sidecar are removed once the
    /// index no longer points at them (unless another row still uses them), so
    /// an edit renames rather than leaving a duplicate behind. All numbers
    /// involved stay in the issued-number registry. If the index cannot be
    /// written, the files this save overwrote are put back.
    @discardableResult
    func save(invoice draft: InvoiceDraft, pdf: Data, replacing previous: SavedDocument?) throws -> SavedDocument {
        var document = Self.invoiceEntry(for: draft, editing: nil)

        let source: Data
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = .prettyPrinted
            source = try encoder.encode(draft)
        } catch {
            throw DocumentStoreError.writeFailed(underlying: error)
        }

        var records: [DocumentAuditRecord] = []
        var undo = Undo()
        lock.lock()
        do {
            var index = try loadIndexLocked()
            // The invoice being edited as stored now; the caller's copy may be stale.
            let edited = previous.flatMap { old in index.first { $0.id == old.id } }
            document = Self.invoiceEntry(for: draft, editing: edited)
            // A different archived invoice that already has the new number.
            let overwritten = index.first { $0.id == document.id && $0.id != edited?.id }

            // Every number in the archive stays issued, including those replaced here.
            syncIssuedNumbersLocked(with: index)

            var ownIDs: Set<String> = [document.id]
            if let edited { ownIDs.insert(edited.id) }
            undo.keepRows(ownIDs.sorted(), of: index)
            // An edit that keeps its number keeps its file.
            let preferredName = edited.flatMap { $0.id == document.id ? $0.fileName : nil } ?? document.fileName
            document.fileName = Self.uniqueFileName(
                preferredName, for: ownIDs, in: index, existingFiles: existingFileNamesLocked()
            )
            document.sha256 = Self.sha256Hex(pdf)
            document.archivedAt = Date()

            let pdfURL = try fileURL(for: document)
            let sourceURL = try draftURL(for: document)
            // What this save is about to replace: for the change log, and to
            // put back if the index cannot be written.
            let pdfAtTarget = try? Data(contentsOf: pdfURL)
            let sourceAtTarget = try? Data(contentsOf: sourceURL)
            let editedFiles = edited.map { storedFilesLocked(of: $0) }
            let overwrittenFiles = overwritten.map { storedFilesLocked(of: $0) }
            undo.keep(pdfURL)
            undo.keep(sourceURL)
            for replaced in [edited, overwritten].compactMap({ $0 }) {
                undo.keep(try? fileURL(for: replaced))
                undo.keep(try? draftURL(for: replaced))
            }

            do {
                try pdf.write(to: pdfURL, options: .atomic)
            } catch {
                throw DocumentStoreError.writeFailed(underlying: error)
            }
            do {
                try source.write(to: sourceURL, options: .atomic)
            } catch {
                Self.restore(pdfAtTarget, at: pdfURL)
                throw DocumentStoreError.writeFailed(underlying: error)
            }

            document = Self.persisted(document)
            index.removeAll { ownIDs.contains($0.id) }
            index.append(document)
            do {
                try writeIndexLocked(index)
            } catch {
                Self.restore(pdfAtTarget, at: pdfURL)
                Self.restore(sourceAtTarget, at: sourceURL)
                throw error
            }
            syncIssuedNumbersLocked(with: index)

            // Files of replaced rows under another name: removed now that the
            // index no longer points at them, unless a row still uses them.
            for replaced in [edited, overwritten].compactMap({ $0 })
            where Self.stemKey(of: replaced) != Self.stemKey(of: document) {
                if !Self.sharesPDF(replaced, with: index), let url = try? fileURL(for: replaced) {
                    try? FileManager.default.removeItem(at: url)
                }
                if !Self.sharesSidecar(replaced, with: index) { removeDraftFileLocked(for: replaced) }
            }

            if let overwritten, let files = overwrittenFiles {
                var details: [String: Any] = [
                    "fileName": overwritten.fileName, "sha256": AuditTrail.orNull(overwritten.sha256),
                    "reason": "overwritten", "replacedBy": document.number,
                ]
                if let text = files.source { details["source"] = text }
                records.append(DocumentAuditRecord(
                    action: .deleteDocument, document: overwritten,
                    summary: Self.summary(of: overwritten), details: AuditTrail.json(details),
                    attachmentData: files.pdf, attachmentFilename: files.pdf == nil ? nil : overwritten.fileName
                ))
            }

            var details: [String: Any] = ["fileName": document.fileName, "sha256": document.sha256 ?? ""]
            var attachment: Data?
            if let edited, let files = editedFiles {
                details["replaced"] = true
                details["previousSha256"] = AuditTrail.orNull(edited.sha256)
                if edited.number != document.number { details["previousNumber"] = edited.number }
                if edited.fileName != document.fileName { details["previousFileName"] = edited.fileName }
                if let text = files.source, text != String(decoding: source, as: UTF8.self) {
                    details["previousSource"] = text
                }
                if let old = files.pdf, old != pdf { attachment = old }
            }
            if let overwritten { details["overwrote"] = overwritten.number }
            details["affectedYears"] = Self.receivableYearsChanged(
                saving: document, edited: edited, overwritten: overwritten
            )
            records.append(DocumentAuditRecord(
                action: .archiveDocument, document: document,
                summary: Self.summary(of: document), details: AuditTrail.json(details),
                attachmentData: attachment, attachmentFilename: attachment == nil ? nil : edited?.fileName
            ))
            undo.written(index: index)
        } catch {
            lock.unlock()
            throw error
        }
        lock.unlock()

        guard log(records) else { throw rollBack(undo) }
        postChange()
        return document
    }

    /// The index entry `save(invoice:pdf:replacing:)` stores for `draft`,
    /// apart from its file name, checksum and archive time: the amount, the
    /// invoice date and the due date of the draft, and the payment status of
    /// `edited`, the stored invoice being edited. A new invoice is tracked
    /// and unpaid.
    static func invoiceEntry(for draft: InvoiceDraft, editing edited: SavedDocument?) -> SavedDocument {
        var document = SavedDocument(
            number: draft.number,
            fileName: invoiceFileName(for: draft.number),
            date: draft.invoiceDate,
            type: .invoice,
            clientName: draft.clientName
        )
        document.total = draft.total
        document.currency = "CHF"
        document.invoiceDate = draft.invoiceDate
        document.dueDate = draft.dueDate
        if let edited {
            document.paidDate = edited.paidDate
            document.paidAmount = edited.paidAmount
            document.cancelledDate = edited.cancelledDate
            document.paymentStatusTracked = edited.paymentStatusTracked
        } else {
            document.paymentStatusTracked = true
        }
        return document
    }

    /// The fiscal years whose receivables saving the invoice `entry` changes
    /// (see `SavedDocument.receivableYearsChanged`): compared with `edited`,
    /// the stored invoice being edited, or for a new invoice with an
    /// untracked placeholder, which adds nothing; and `overwritten`, another
    /// stored invoice with the same number, which the save removes.
    static func receivableYearsChanged(
        saving entry: SavedDocument, edited: SavedDocument?, overwritten: SavedDocument?, now: Date = .now
    ) -> [Int] {
        var years = Set<Int>()
        if let edited {
            years.formUnion(SavedDocument.receivableYearsChanged(from: edited, to: entry, now: now))
        } else {
            var placeholder = entry
            placeholder.paymentStatusTracked = false
            years.formUnion(SavedDocument.receivableYearsChanged(from: placeholder, to: entry, now: now))
        }
        if let overwritten {
            years.formUnion(SavedDocument.receivableYearsChanged(from: overwritten, to: nil, now: now))
        }
        return years.sorted()
    }

    /// The fiscal years whose receivables saving `draft` in place of
    /// `previous` would change, from the archive as it is stored now; as
    /// `save(invoice:pdf:replacing:)` will log them.
    func receivableYearsChanged(saving draft: InvoiceDraft, replacing previous: SavedDocument?, now: Date = .now) throws -> [Int] {
        let index = try documents()
        let edited = previous.flatMap { old in index.first { $0.id == old.id } }
        let entry = Self.persisted(Self.invoiceEntry(for: draft, editing: edited))
        let overwritten = index.first { $0.id == entry.id && $0.id != edited?.id }
        return Self.receivableYearsChanged(saving: entry, edited: edited, overwritten: overwritten, now: now)
    }

    fileprivate func removeDraftFileLocked(for document: SavedDocument) {
        guard let url = try? draftURL(for: document),
              FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
