//
//  AuditFieldCoverageTests.swift
//  MangoAccountingTests
//
//  Every key the change log records has a label. The scenario writes one
//  event of every kind through the code the app writes it with (the save hook
//  for transactions and assets, the archive, the fiscal-year lock, the
//  voucher-number backfill, the export and the editor of the year-end lists)
//  and checks each key of the details. An event of a new kind belongs in this
//  scenario.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

private let currentYear = FiscalCalendar.year(of: .now)

private func zurichDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = 9
    return FiscalCalendar.calendar.date(from: components)!
}

/// The field keys of a details object, at any depth. Two kinds of keys are
/// values rather than fields and are left out: the "old" and "new" of one
/// change, and years (the keys of "perYear").
private func fieldKeys(in value: Any) -> Set<String> {
    if let array = value as? [Any] {
        return array.reduce(into: Set<String>()) { $0.formUnion(fieldKeys(in: $1)) }
    }
    guard let object = value as? [String: Any] else { return [] }
    let isChange = Set(object.keys) == ["old", "new"]
    var keys: Set<String> = []
    for (key, nested) in object {
        if !isChange && Int(key) == nil { keys.insert(key) }
        keys.formUnion(fieldKeys(in: nested))
    }
    return keys
}

private func invoiceDraft(_ number: String, total: Double) -> InvoiceDraft {
    InvoiceDraft(
        number: number, invoiceDate: zurichDate(currentYear, 1, 10),
        client: SwissAddress(name: "Acme AG", postalCode: "8001", town: "Zürich"),
        lineItems: [InvoiceLineItem(description: "Work", amount: total)]
    )
}

/// Runs `body` with an empty archive in a temporary folder whose changes go
/// to the change log in `context`.
private func withArchive(loggingIn context: NSManagedObjectContext, _ body: (DocumentStore) throws -> Void) throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("MangoAuditCoverage-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DocumentStore(rootDirectory: root)
    store.auditHandler = AuditTrail.documentAuditHandler(context: context)
    try body(store)
}

@Suite("Change-log keys and their labels", .serialized)
@MainActor
struct AuditFieldCoverageTests {

    @Test("every key an event records has a label")
    func everyRecordedKeyLabelled() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        try recordTransactionsAndAssets(in: context)
        try recordArchiveChanges(in: context)
        try recordFiscalYearsAndBackfill(in: context)
        recordExport(in: context)
        recordYearEndLists(in: context)

        let events = AuditTrail.allEvents(in: context)
        let recorded = events.reduce(into: Set<String>()) { $0.formUnion(fieldKeys(in: $1.detailsObject)) }

        // The scenario reaches every kind of event and every branch that adds a key.
        #expect(Set(events.compactMap(\.auditAction)) == [
            .create, .update, .delete, .closeYear, .reopenYear, .archiveDocument, .deleteDocument,
            .invoicePaid, .invoiceUnpaid, .invoiceCancelled, .invoiceStatusTracked, .invoiceAmountSet,
            .migration, .exportData,
        ])
        #expect(recorded.isSuperset(of: [
            "id", "snapshot", "changes", "receipt", "change", "previousFilename", "newFilename", "closedYear",
            "replaced", "previousNumber", "previousSource", "reason", "replacedBy", "overwrote", "sharedFileKept",
            "paidDate", "previousPaidDate", "cancelledDate", "tracked", "total", "dueDate", "fiscalYear",
            "affectedYears", "closedAt", "storedEntry", "voucherNumbersAssigned", "perYear", "skipped",
        ]))
        // The year-end lists are logged as an update of the fiscal year, each
        // figure under its own key and its lines under "<figure>Lines"; a
        // list added later is expected here without a change to this test.
        #expect(events.contains { $0.auditAction == .update && $0.auditEntityKind == .fiscalYear })
        let yearEndKeys = Set(ReportBalanceField.allCases.flatMap { [$0.rawValue, $0.linesKey] })
            .union([ReportBalanceChange.differenceKey])
        #expect(recorded.isSuperset(of: yearEndKeys), "not recorded: \(yearEndKeys.subtracting(recorded).sorted())")

        let unlabelled = recorded.subtracting(AuditField.knownKeys)
        #expect(unlabelled.isEmpty, "keys without a label: \(unlabelled.sorted())")
    }

    @Test("labels are in the language chosen in Settings; exports are in German")
    func languages() {
        #expect(AuditField.localizedLabel(for: "amount", language: "en") == "Amount")
        #expect(AuditField.localizedLabel(for: "amount", language: "de") == "Betrag")
        #expect(AuditField.labelKey(for: "liquidAssets") == "Liquid assets (bank and cash)")
        #expect(AuditField.germanLabel(for: "openingPayables") == "Unbezahlte Lieferantenrechnungen per 1. Januar")
        #expect(AuditField.germanLabel(for: "assets") == "Exportierte Anlagen")
    }

    // MARK: - The scenario

    /// A transaction in a closed year created, given a receipt, given another
    /// receipt and deleted; an asset created, changed and deleted.
    private func recordTransactionsAndAssets(in context: NSManagedObjectContext) throws {
        let original = AuditTrail.isYearClosed
        AuditTrail.isYearClosed = { $0 == 2024 }
        defer { AuditTrail.isYearClosed = original }

        let item = NSEntityDescription.insertNewObject(forEntityName: "TransactionItem", into: context) as! TransactionItem
        item.id = UUID()
        item.kind = .expense
        item.details = "Paper"
        item.amount = 12
        item.date = zurichDate(2024, 11, 3)
        try context.save()
        item.billImage = Data("receipt".utf8)
        item.billFilename = "receipt.pdf"
        item.amount = 15
        try context.save()
        item.billImage = Data("second receipt".utf8)
        item.billFilename = "receipt-2.pdf"
        try context.save()
        context.delete(item)
        try context.save()

        let asset = NSEntityDescription.insertNewObject(forEntityName: "AssetItem", into: context) as! AssetItem
        asset.id = UUID()
        asset.name = "Camera"
        asset.purchasePrice = 5_000
        asset.depreciationRate = 30
        asset.purchaseDate = zurichDate(2025, 6, 4)
        try context.save()
        asset.notes = "Bought used"
        try context.save()
        context.delete(asset)
        try context.save()
    }

    /// Every kind of archive change, with the branches that add keys: an
    /// invoice renumbered, a new one saved over an archived number, a payment
    /// recorded and cleared, a cancellation, a deletion, a 1.x invoice given
    /// its amount and its status, and a row deleted whose PDF another row of
    /// a 1.x archive shares.
    private func recordArchiveChanges(in context: NSManagedObjectContext) throws {
        try withArchive(loggingIn: context) { store in
            let first = try store.save(invoice: invoiceDraft("RE-1", total: 1_000), pdf: Data("%PDF 1".utf8), replacing: nil)
            _ = try store.save(invoice: invoiceDraft("RE-2", total: 1_000), pdf: Data("%PDF 2".utf8), replacing: first)
            var invoice = try store.save(invoice: invoiceDraft("RE-2", total: 900), pdf: Data("%PDF 2b".utf8), replacing: nil)
            invoice = try store.setPayment(for: invoice, paidDate: zurichDate(currentYear, 2, 1), amount: 900)
            invoice = try store.clearPayment(for: invoice)
            invoice = try store.cancel(invoice, on: zurichDate(currentYear, 2, 2))
            try store.delete(document: invoice)

            let legacy = try store.save(
                document: SavedDocument(
                    number: "RE-0003", fileName: "Invoice-RE-0003.pdf", date: zurichDate(currentYear, 1, 5),
                    type: .invoice, clientName: "Atelier Roth"
                ),
                data: Data("%PDF 3".utf8)
            )
            let priced = try store.setInvoiceAmount(
                for: legacy, total: 640, dueDate: zurichDate(currentYear, 2, 5), isYearClosed: { _ in false }
            )
            _ = try store.setStatusTracked(priced)
        }

        try withArchive(loggingIn: context) { store in
            let archive = try store.archiveDirectoryURL()
            let rows = ["RE/1", "RE:1"].map {
                #"{"id":"\#($0)","fileName":"Invoice-RE-1.pdf","date":"2025-10-15T00:00:00Z","type":"invoice","clientName":"Old"}"#
            }
            try Data("[\(rows.joined(separator: ","))]".utf8).write(to: archive.appendingPathComponent("metadata.json"))
            try Data("%PDF shared".utf8).write(to: archive.appendingPathComponent("Invoice-RE-1.pdf"))
            let slash = try #require(try store.documents().first { $0.number == "RE/1" })
            try store.delete(document: slash)
        }
    }

    /// A fiscal year closed and reopened; voucher numbers given to rows that
    /// an earlier version left without.
    private func recordFiscalYearsAndBackfill(in context: NSManagedObjectContext) throws {
        let suiteName = "MangoAuditCoverage-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        // 2022's stored entry cannot be read; reopening it logs the entry.
        defaults.set(Data(#"{"2022":{"when":"März"}}"#.utf8), forKey: FiscalYearLock.storageKey)
        let lock = FiscalYearLock(defaults: defaults)
        lock.close(2023, context: context)
        lock.reopen(2023, context: context)
        lock.reopen(2022, context: context)

        do {
            AuditTrail.isSuspended = true
            defer { AuditTrail.isSuspended = false }
            for month in [3, 5] {
                let item = NSEntityDescription.insertNewObject(forEntityName: "TransactionItem", into: context) as! TransactionItem
                item.id = UUID()
                item.kind = .income
                item.details = "Fee"
                item.amount = 100
                item.date = zurichDate(2025, month, 1)
            }
            try context.save()
        }
        #expect(try VoucherNumbering.backfill(in: context) == 2)
    }

    /// An export with a skipped file, the same way Settings logs it.
    private func recordExport(in context: NSManagedObjectContext) {
        let summary = ExportSummary(
            transactionCount: 3, assetCount: 1, receiptCount: 2, archiveFileCount: 4,
            skipped: ["Receipts/2025-001.pdf: not readable"]
        )
        AuditTrail.record(
            action: .exportData, entityKind: .app, summary: "Datenexport", details: summary.auditDetails, in: context
        )
    }

    /// The year-end lists, through the editor the Annual Report tab saves
    /// them with: a total typed before lists existed itemised; every list of
    /// a year entered, with a note and receivables of every kind; a list
    /// deleted; and the equity difference shown as private.
    private func recordYearEndLists(in context: NSManagedObjectContext) {
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(liquidAssets: 12_605), for: 2024)
        let legacy = ReportBalanceEditor.logging(year: 2024, store: balance.store, isLocked: false, context: context)
        legacy.setLines([BalanceSheetLine(name: "UBS", note: "CH93 0076", amount: 12_605)], for: .liquidAssets)

        let editor = ReportBalanceEditor.logging(year: 2025, store: balance.store, isLocked: false, context: context)
        for field in ReportBalanceField.allCases {
            let lines = field.list.hasKinds
                ? ReceivableKind.allCases.map { BalanceSheetLine(name: $0.rawValue, amount: 100, kind: $0) }
                : [BalanceSheetLine(name: "Line", note: "Note", amount: 1_000)]
            editor.setLines(lines, for: field.list, opening: field.isOpening)
        }
        editor.clearFigure(.payables, opening: true)
        editor.setTreatsDifferenceAsPrivate(true)
    }
}
