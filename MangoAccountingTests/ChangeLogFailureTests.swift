//
//  ChangeLogFailureTests.swift
//  MangoAccountingTests
//
//  What happens when the change log cannot save an event: the change it
//  describes is not kept, and the caller learns about it. Archive writes are
//  undone, a year is not closed or reopened, and a year-end figure is put
//  back. The failing log is a SQLite store opened read-only.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

/// A change log whose store refuses every save: a SQLite store opened
/// read-only after it was created.
func makeRefusingAuditedContainer() throws -> NSPersistentContainer {
    let model = PersistenceController.shared.container.managedObjectModel
    let url = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("MangoRefusingLog-\(UUID().uuidString).sqlite")
    var loadError: Error?

    let creator = NSPersistentContainer(name: "MangoAccounting", managedObjectModel: model)
    let created = NSPersistentStoreDescription(url: url)
    created.type = NSSQLiteStoreType
    creator.persistentStoreDescriptions = [created]
    creator.loadPersistentStores { _, error in loadError = error }
    if let loadError { throw loadError }
    for store in creator.persistentStoreCoordinator.persistentStores {
        try creator.persistentStoreCoordinator.remove(store)
    }

    let container = NSPersistentContainer(name: "MangoAccounting", managedObjectModel: model)
    let readOnly = NSPersistentStoreDescription(url: url)
    readOnly.type = NSSQLiteStoreType
    readOnly.isReadOnly = true
    container.persistentStoreDescriptions = [readOnly]
    container.loadPersistentStores { _, error in loadError = error }
    if let loadError { throw loadError }
    AuditTrail.install(on: container.viewContext)
    return container
}

/// The `undone` flag when `body` throws `DocumentStoreError.changeLogFailed`;
/// nil when it throws something else or nothing.
private func changeLogFailure(_ body: () throws -> Void) -> Bool? {
    do {
        try body()
    } catch DocumentStoreError.changeLogFailed(let undone) {
        return undone
    } catch {
        return nil
    }
    return nil
}

@Suite("A change log that cannot save", .serialized)
@MainActor
struct ChangeLogFailureTests {

    // MARK: The log itself

    @Test("a refused save is reported: no event, and false for a batch")
    func recordReports() throws {
        let container = try makeRefusingAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        #expect(AuditTrail.record(action: .exportData, entityKind: .app, summary: "x", in: context) == nil)
        let event = AuditTrail.PendingEvent(action: .invoicePaid, entityKind: .invoice, summary: "RE-1")
        #expect(!AuditTrail.record([event, event], in: context))
        #expect(AuditTrail.allEvents(in: context).isEmpty)

        let working = try makeAuditedContainer()
        defer { AuditTrail.uninstall(from: working.viewContext) }
        #expect(AuditTrail.record([event, event], in: working.viewContext))
        #expect(AuditTrail.allEvents(in: working.viewContext).count == 2)
    }

    // MARK: Closing and reopening

    @Test("a year is closed or reopened only once the log has its event")
    func yearLock() throws {
        let suite = "MangoChangeLogFailure.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let lock = FiscalYearLock(defaults: defaults)

        let refusing = try makeRefusingAuditedContainer()
        defer { AuditTrail.uninstall(from: refusing.viewContext) }
        #expect(!lock.close(2025, context: refusing.viewContext))
        #expect(!lock.isClosed(2025))
        #expect(defaults.data(forKey: FiscalYearLock.storageKey) == nil, "nothing stored")

        let working = try makeAuditedContainer()
        defer { AuditTrail.uninstall(from: working.viewContext) }
        #expect(lock.close(2025, context: working.viewContext))
        #expect(lock.isClosed(2025))
        #expect(AuditTrail.allEvents(in: working.viewContext).map(\.auditAction) == [.closeYear])
        let stored = defaults.data(forKey: FiscalYearLock.storageKey)

        #expect(!lock.reopen(2025, context: refusing.viewContext))
        #expect(lock.isClosed(2025))
        #expect(defaults.data(forKey: FiscalYearLock.storageKey) == stored, "still stored as closed")
        #expect(FiscalYearLock(defaults: defaults).isClosed(2025))

        #expect(lock.reopen(2025, context: working.viewContext))
        #expect(!lock.isClosed(2025))
    }

    // MARK: The archive

    /// Whether the archive's change log saves what it is handed.
    private final class LogSwitch {
        var saves = true
    }

    /// An archive in a temporary folder whose change log saves while `log.saves` is true.
    private func withArchive(_ body: (DocumentStore, URL, LogSwitch) throws -> Void) throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoChangeLogFailure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentStore(rootDirectory: root)
        let log = LogSwitch()
        store.auditHandler = { _ in log.saves }
        try body(store, root.appendingPathComponent("SavedDocuments"), log)
    }

    /// Every file of the archive folder but the index (whose row order a
    /// write may change) and the issued-number registry (which keeps
    /// numbers on purpose), with its bytes.
    private func files(in folder: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path)
        where !["metadata.json", "issued-invoice-numbers.json"].contains(name) {
            result[name] = try Data(contentsOf: folder.appendingPathComponent(name))
        }
        return result
    }

    private func report(_ number: String) -> SavedDocument {
        SavedDocument(number: number, fileName: "Report-\(number).pdf", date: .now, type: .report)
    }

    private func draft(_ number: String, total: Double = 1_000) -> InvoiceDraft {
        InvoiceDraft(
            number: number, invoiceDate: .now,
            client: SwissAddress(name: "Acme AG", postalCode: "8001", town: "Zürich"),
            lineItems: [InvoiceLineItem(description: "Work", amount: total)]
        )
    }

    @Test("a new document is taken out again")
    func newDocument() throws {
        try withArchive { store, folder, log in
            log.saves = false
            #expect(changeLogFailure { try store.save(document: report("2025"), data: Data("%PDF a".utf8)) } == true)
            let documents = try store.documents()
            let remaining = try files(in: folder)
            #expect(documents.isEmpty)
            #expect(remaining.isEmpty)
        }
    }

    @Test("a replaced PDF gets its previous bytes back, and the index its previous row")
    func replacedDocument() throws {
        try withArchive { store, folder, log in
            let first = try store.save(document: report("2025"), data: Data("%PDF first".utf8))
            let before = try files(in: folder)
            log.saves = false
            #expect(changeLogFailure { try store.save(document: report("2025"), data: Data("%PDF second".utf8)) } == true)
            #expect(try store.documents() == [first])
            #expect(try files(in: folder) == before)
            #expect(store.verifyIntegrity(of: first) == .verified)
        }
    }

    @Test("a deleted invoice keeps its row, its PDF and its invoice data")
    func deletion() throws {
        try withArchive { store, folder, log in
            let invoice = try store.save(invoice: draft("RE-1"), pdf: Data("%PDF RE-1".utf8), replacing: nil)
            let before = try files(in: folder)
            #expect(before.keys.contains { $0.hasSuffix(".invoice.json") })
            log.saves = false
            #expect(changeLogFailure { try store.delete(document: invoice) } == true)
            #expect(try store.documents() == [invoice])
            #expect(try files(in: folder) == before)
            #expect(store.draft(for: invoice) != nil)
        }
    }

    @Test("an invoice saved under a new number is back under its old one")
    func renamedInvoice() throws {
        try withArchive { store, folder, log in
            let invoice = try store.save(invoice: draft("RE-1"), pdf: Data("%PDF RE-1".utf8), replacing: nil)
            let before = try files(in: folder)
            log.saves = false
            #expect(changeLogFailure {
                try store.save(invoice: draft("RE-2", total: 1_200), pdf: Data("%PDF RE-2".utf8), replacing: invoice)
            } == true)
            #expect(try store.documents() == [invoice])
            #expect(try files(in: folder) == before)

            // A new invoice leaves nothing behind but its number, which stays issued.
            #expect(changeLogFailure {
                try store.save(invoice: draft("RE-3"), pdf: Data("%PDF RE-3".utf8), replacing: nil)
            } == true)
            #expect(try store.documents() == [invoice])
            #expect(try files(in: folder) == before)
            #expect(store.isNumberIssued("RE-3"))
        }
    }

    @Test("a payment that the log cannot record leaves the invoice as it was")
    func payment() throws {
        try withArchive { store, _, log in
            let invoice = try store.save(invoice: draft("RE-1"), pdf: Data("%PDF RE-1".utf8), replacing: nil)
            log.saves = false
            #expect(changeLogFailure { try store.setPayment(for: invoice, paidDate: .now, amount: 1_000) } == true)
            #expect(changeLogFailure { try store.cancel(invoice, on: .now) } == true)
            #expect(try store.documents() == [invoice])
        }
    }

    @Test("with the app's own hook on a refusing log, a delete throws and keeps the file")
    func realHook() throws {
        let container = try makeRefusingAuditedContainer()
        defer { AuditTrail.uninstall(from: container.viewContext) }
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoChangeLogFailure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentStore(rootDirectory: root)
        let saved = try store.save(document: report("2024"), data: Data("%PDF 2024".utf8))

        store.auditHandler = AuditTrail.documentAuditHandler(context: container.viewContext)
        #expect(changeLogFailure { try store.delete(document: saved) } == true)
        #expect(try store.documents() == [saved])
        #expect(store.loadPDF(for: saved) == Data("%PDF 2024".utf8))
        #expect(DocumentStoreError.changeLogFailed(undone: true).message(language: "en").contains("undone"))
    }

    @Test("the hook runs outside the archive's lock, so it can read the archive")
    func hookOutsideLock() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoChangeLogFailure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentStore(rootDirectory: root)
        var readInside = false
        store.auditHandler = { _ in
            // Read from another thread: with the lock held this would wait
            // until the timeout instead of finishing at once.
            let done = DispatchSemaphore(value: 0)
            let reader = store
            DispatchQueue.global().async { [reader] in
                _ = reader.listDocuments()
                done.signal()
            }
            readInside = done.wait(timeout: .now() + 5) == .success
            return true
        }
        try store.save(document: report("2023"), data: Data("%PDF 2023".utf8))
        #expect(readInside)
    }

    // MARK: Year-end figures

    @Test("a year-end figure the log cannot record is put back")
    func yearEndFigure() throws {
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(liquidAssets: 500), for: 2026)
        let before = balance.defaults.data(forKey: BalanceSheetStore.storageKey)

        let refused = ReportBalanceEditor(year: 2026, store: balance.store, isLocked: false, recordingTo: { _ in false })
        #expect(refused.setLines([BalanceSheetLine(name: "UBS", amount: 700)], for: .liquidAssets) == .notLogged)
        #expect(refused.setTreatsDifferenceAsPrivate(true) == .notLogged)
        #expect(balance.defaults.data(forKey: BalanceSheetStore.storageKey) == before)

        let container = try makeRefusingAuditedContainer()
        defer { AuditTrail.uninstall(from: container.viewContext) }
        let logging = ReportBalanceEditor.logging(year: 2026, store: balance.store, isLocked: false, context: container.viewContext)
        #expect(logging.clearFigure(.liquidAssets) == .notLogged)
        #expect(balance.store.inputs(for: 2026)?.liquidAssets == 500)
    }
}
