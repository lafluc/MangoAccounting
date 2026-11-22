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

    /// End of the statutory retention period (31.12. of the tenth year after
    /// the document's fiscal year).
    var retainUntil: Date {
        Retention.retainUntil(date: invoiceDate ?? date)
    }
}

/// Whether an archived PDF is still the file that was archived.
enum IntegrityStatus: Equatable {
    /// The file matches the hash recorded when it was archived.
    case verified
    /// The file differs from what was archived.
    case modified
    /// Archived before hashes were recorded; nothing to compare with.
    case noHash
    /// The PDF is not in the archive folder.
    case missingFile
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

    var errorDescription: String? {
        switch self {
        case .directoryUnavailable(let underlying):
            return "The folder for saved files could not be opened: \(underlying.localizedDescription)"
        case .indexUnreadable(let underlying):
            return "The list of saved files could not be read, so nothing was changed: \(underlying.localizedDescription)"
        case .writeFailed(let underlying):
            return "The file could not be saved: \(underlying.localizedDescription)"
        case .documentNotFound:
            return "The document is no longer in the archive."
        }
    }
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
    private let indexFileName = "metadata.json"
    private let issuedNumbersFileName = "issued-invoice-numbers.json"

    /// Overrides the parent of the archive folder. Only used by tests, so they can
    /// exercise the real read/write paths without touching the user's documents.
    private let rootOverride: URL?

    /// Receives every archive change (save, delete, payment, cancellation) after
    /// it has been written. Installed at launch to write the change log.
    var auditHandler: ((DocumentAuditRecord) -> Void)?

    private init() {
        self.rootOverride = nil
    }

    init(rootDirectory: URL) {
        self.rootOverride = rootDirectory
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
        if cleaned.count > 100 { cleaned = String(cleaned.prefix(100)) }
        return cleaned.isEmpty ? fallback : cleaned
    }

    /// A file name for `preferred` that no *other* document in `index` uses.
    ///
    /// Different invoice numbers can sanitise to the same name ("RE/1" and
    /// "RE:1" both become "RE-1"), and the default file system ignores case, so
    /// two index rows used to share one PDF and saving or deleting one destroyed
    /// the other. A clash now gets "-2", "-3", … before the extension.
    static func uniqueFileName(_ preferred: String, for ids: Set<String>, in index: [SavedDocument]) -> String {
        let safe = sanitizedFileComponent(preferred, fallback: "document.pdf")
        let taken = Set(
            index.filter { !ids.contains($0.id) }
                .map { sanitizedFileComponent($0.fileName, fallback: "document.pdf").lowercased() }
        )
        guard taken.contains(safe.lowercased()) else { return safe }

        let stem = (safe as NSString).deletingPathExtension
        let pathExtension = (safe as NSString).pathExtension
        var attempt = 2
        while true {
            let candidate = pathExtension.isEmpty ? "\(stem)-\(attempt)" : "\(stem)-\(attempt).\(pathExtension)"
            if !taken.contains(candidate.lowercased()) { return candidate }
            attempt += 1
        }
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
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode([SavedDocument].self, from: data)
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

    /// Compares the archived PDF with the hash recorded when it was saved.
    func verifyIntegrity(of document: SavedDocument) -> IntegrityStatus {
        guard let url = try? fileURL(for: document),
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url)
        else { return .missingFile }
        guard let expected = document.sha256?.lowercased(), !expected.isEmpty else { return .noHash }
        return Self.sha256Hex(data) == expected ? .verified : .modified
    }

    // MARK: - Writing

    /// Archives a PDF and records it in the index.
    ///
    /// The index is read *first*, so a corrupt index aborts before any file is
    /// written, and the caller is told rather than shown a success message.
    /// Saving under an existing id replaces that document's PDF; the change log
    /// keeps the previous file's hash.
    ///
    /// - Returns: The document as stored — its file name may carry a suffix if
    ///   another document already used the requested one.
    @discardableResult
    func save(document: SavedDocument, data: Data) throws -> SavedDocument {
        lock.lock()
        var index: [SavedDocument]
        do {
            index = try loadIndexLocked()
        } catch {
            lock.unlock()
            throw error
        }

        let previous = index.first { $0.id == document.id }
        var stored = document
        stored.fileName = Self.uniqueFileName(document.fileName, for: [document.id], in: index)
        stored.sha256 = Self.sha256Hex(data)
        stored.archivedAt = Date()
        if let previous {
            stored.paidDate = stored.paidDate ?? previous.paidDate
            stored.paidAmount = stored.paidAmount ?? previous.paidAmount
            stored.cancelledDate = stored.cancelledDate ?? previous.cancelledDate
            stored.paymentStatusTracked = stored.paymentStatusTracked ?? previous.paymentStatusTracked
        }

        do {
            let url = try fileURL(for: stored)
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                throw DocumentStoreError.writeFailed(underlying: error)
            }
            stored = Self.persisted(stored)
            index.removeAll { $0.id == stored.id }
            index.append(stored)
            try writeIndexLocked(index)
        } catch {
            lock.unlock()
            throw error
        }
        lock.unlock()

        var details: [String: Any] = ["fileName": stored.fileName, "sha256": stored.sha256 ?? ""]
        if let previous {
            details["replaced"] = true
            details["previousSha256"] = AuditTrail.orNull(previous.sha256)
        }
        audit(.archiveDocument, stored, details: details)
        return stored
    }

    func delete(document: SavedDocument) throws {
        lock.lock()
        var removedPDF: Data?
        do {
            var index = try loadIndexLocked()
            let url = try fileURL(for: document)

            if FileManager.default.fileExists(atPath: url.path) {
                removedPDF = try? Data(contentsOf: url)
                do {
                    try FileManager.default.removeItem(at: url)
                } catch {
                    throw DocumentStoreError.writeFailed(underlying: error)
                }
            }
            removeDraftFileLocked(for: document)

            index.removeAll { $0.id == document.id }
            try writeIndexLocked(index)
        } catch {
            lock.unlock()
            throw error
        }
        lock.unlock()

        // The invoice number stays in the issued-number registry, so it is
        // never offered again; the PDF is kept in the change log.
        var record = DocumentAuditRecord(
            action: .deleteDocument, document: document,
            summary: Self.summary(of: document),
            details: AuditTrail.json(["fileName": document.fileName, "sha256": AuditTrail.orNull(document.sha256)])
        )
        record.attachmentData = removedPDF
        record.attachmentFilename = removedPDF == nil ? nil : document.fileName
        auditHandler?(record)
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
        defer { lock.unlock() }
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
    /// logs `action`.
    private func updateEntry(
        _ document: SavedDocument,
        action: AuditAction,
        details: [String: Any],
        mutate: (inout SavedDocument) -> Void
    ) throws -> SavedDocument {
        lock.lock()
        let updated: SavedDocument
        do {
            var index = try loadIndexLocked()
            guard let position = index.firstIndex(where: { $0.id == document.id }) else {
                throw DocumentStoreError.documentNotFound
            }
            mutate(&index[position])
            index[position] = Self.persisted(index[position])
            updated = index[position]
            try writeIndexLocked(index)
        } catch {
            lock.unlock()
            throw error
        }
        lock.unlock()

        audit(action, updated, details: details)
        return updated
    }

    private func audit(_ action: AuditAction, _ document: SavedDocument, details: [String: Any]) {
        guard let auditHandler else { return }
        auditHandler(DocumentAuditRecord(
            action: action, document: document,
            summary: Self.summary(of: document), details: AuditTrail.json(details)
        ))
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

    /// Adapter for `DocumentStore.auditHandler`: logs archive events in `context`.
    static func documentAuditHandler(context: NSManagedObjectContext) -> (DocumentAuditRecord) -> Void {
        { [weak context] record in
            guard let context else { return }
            AuditTrail.record(
                action: record.action,
                entityKind: record.document.type == .invoice ? .invoice : .report,
                entityID: record.document.id,
                reference: record.document.number,
                summary: record.summary,
                details: record.details,
                attachmentData: record.attachmentData,
                attachmentFilename: record.attachmentFilename,
                in: context
            )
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

    /// Every invoice number ever issued, including deleted invoices.
    ///
    /// Kept in the archive folder next to the index, so it travels with the
    /// archive. Before the file exists it is seeded from the index.
    func issuedNumbers() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return loadIssuedNumbersLocked()
    }

    private func loadIssuedNumbersLocked() -> [String] {
        if let url = try? issuedNumbersURL(),
           let data = try? Data(contentsOf: url),
           let stored = try? JSONDecoder().decode([String].self, from: data) {
            return stored
        }
        let fromIndex = ((try? loadIndexLocked()) ?? [])
            .filter { $0.type == .invoice }
            .map(\.number)
        return Array(Set(fromIndex)).sorted()
    }

    /// Adds a number to the registry. Idempotent.
    func registerIssuedNumber(_ number: String) {
        lock.lock()
        defer { lock.unlock() }
        registerIssuedNumberLocked(number)
    }

    private func registerIssuedNumberLocked(_ number: String) {
        let trimmed = number.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var numbers = loadIssuedNumbersLocked()
        guard !numbers.contains(where: { Self.registryKey($0) == Self.registryKey(trimmed) }) else {
            // Make sure a seeded-but-unwritten registry reaches disk.
            if let url = try? issuedNumbersURL(), !FileManager.default.fileExists(atPath: url.path) {
                writeIssuedNumbersLocked(numbers)
            }
            return
        }
        numbers.append(trimmed)
        writeIssuedNumbersLocked(numbers)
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

    /// The archive filename for an invoice number.
    static func invoiceFileName(for number: String) -> String {
        "Invoice-\(sanitizedFileComponent(number, fallback: "unnumbered")).pdf"
    }

    /// Writes an invoice's PDF and its editable source together.
    ///
    /// If `replacing` is given and its number changed, the old PDF and sidecar are
    /// removed so an edit renames rather than leaving a duplicate behind. A new
    /// invoice is tracked for payment and its number is registered as issued; an
    /// edit keeps the payment status it had.
    @discardableResult
    func save(invoice draft: InvoiceDraft, pdf: Data, replacing previous: SavedDocument?) throws -> SavedDocument {
        let target = SavedDocument(
            number: draft.number,
            fileName: Self.invoiceFileName(for: draft.number),
            date: draft.invoiceDate,
            type: .invoice,
            clientName: draft.clientName
        )

        lock.lock()
        var document = target
        let existing: SavedDocument?
        do {
            var index = try loadIndexLocked()
            existing = index.first { $0.id == target.id } ?? previous.flatMap { old in
                index.first { $0.id == old.id }
            }

            var ownIDs: Set<String> = [target.id]
            if let previous { ownIDs.insert(previous.id) }
            document.fileName = Self.uniqueFileName(target.fileName, for: ownIDs, in: index)
            document.total = draft.total
            document.currency = "CHF"
            document.invoiceDate = draft.invoiceDate
            document.dueDate = draft.dueDate
            document.sha256 = Self.sha256Hex(pdf)
            document.archivedAt = Date()
            if let existing {
                document.paidDate = existing.paidDate
                document.paidAmount = existing.paidAmount
                document.cancelledDate = existing.cancelledDate
                document.paymentStatusTracked = existing.paymentStatusTracked
            } else {
                document.paymentStatusTracked = true
            }

            let pdfURL = try fileURL(for: document)
            do {
                try pdf.write(to: pdfURL, options: .atomic)
            } catch {
                throw DocumentStoreError.writeFailed(underlying: error)
            }

            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = .prettyPrinted
            do {
                let data = try encoder.encode(draft)
                try data.write(to: try draftURL(for: document), options: .atomic)
            } catch let error as DocumentStoreError {
                throw error
            } catch {
                throw DocumentStoreError.writeFailed(underlying: error)
            }

            // An edit that changed the invoice number leaves files under the old name.
            // Unless both numbers map to the same file, which was just written.
            if let previous, previous.id != document.id {
                let oldEntry = index.first { $0.id == previous.id } ?? previous
                let oldName = Self.sanitizedFileComponent(oldEntry.fileName, fallback: "document.pdf")
                let newName = Self.sanitizedFileComponent(document.fileName, fallback: "document.pdf")
                if oldName.lowercased() != newName.lowercased() {
                    if let oldPDF = try? fileURL(for: oldEntry),
                       FileManager.default.fileExists(atPath: oldPDF.path) {
                        try? FileManager.default.removeItem(at: oldPDF)
                    }
                    removeDraftFileLocked(for: oldEntry)
                }
                index.removeAll { $0.id == previous.id }
            }

            document = Self.persisted(document)
            index.removeAll { $0.id == document.id }
            index.append(document)
            try writeIndexLocked(index)
            registerIssuedNumberLocked(draft.number)
        } catch {
            lock.unlock()
            throw error
        }
        lock.unlock()

        var details: [String: Any] = ["fileName": document.fileName, "sha256": document.sha256 ?? ""]
        if let existing {
            details["replaced"] = true
            details["previousNumber"] = existing.number
            details["previousSha256"] = AuditTrail.orNull(existing.sha256)
        }
        audit(.archiveDocument, document, details: details)
        return document
    }

    fileprivate func removeDraftFileLocked(for document: SavedDocument) {
        guard let url = try? draftURL(for: document),
              FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
