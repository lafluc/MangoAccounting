//
//  ArchiveQueryTests.swift
//  MangoAccountingTests
//
//  Filtering, searching and sorting of the archive list, and the list's view
//  model on a real temporary archive.
//

import Foundation
import Testing
@testable import MangoAccounting

private func zurichDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = 10
    return FiscalCalendar.calendar.date(from: components)!
}

private let asOf = zurichDate(2026, 6, 15)

private func invoice(
    _ number: String, client: String = "Acme AG", total: Double = 100, issued: Date, due: Date? = nil,
    paid: Date? = nil, cancelled: Date? = nil, tracked: Bool? = true
) -> SavedDocument {
    SavedDocument(
        number: number, fileName: "Invoice-\(number).pdf", date: issued, type: .invoice, clientName: client,
        total: total, currency: "CHF", invoiceDate: issued, dueDate: due ?? zurichDate(2026, 12, 31),
        paidDate: paid, paidAmount: paid == nil ? nil : total, cancelledDate: cancelled, paymentStatusTracked: tracked
    )
}

private let sample: [SavedDocument] = [
    invoice("RE-1", client: "Bäckerei Muster", total: 1_234.50, issued: zurichDate(2026, 1, 10), due: zurichDate(2026, 2, 9)),
    invoice("RE-2", client: "Hotel Alpenblick", total: 80, issued: zurichDate(2026, 3, 1), paid: zurichDate(2026, 3, 20)),
    invoice("RE-10", client: "Café Sprüngli", total: 5_000, issued: zurichDate(2026, 5, 1)),
    invoice("RE-3", total: 40, issued: zurichDate(2026, 2, 1), cancelled: zurichDate(2026, 2, 5)),
    invoice("OLD", client: "Atelier Roth", total: 10, issued: zurichDate(2025, 4, 1), tracked: nil),
    SavedDocument(number: "2025", fileName: "Erfolgsrechnung-2025.pdf", date: zurichDate(2026, 2, 20), type: .report),
]

@Suite("Archive query")
struct ArchiveQueryTests {

    private func numbers(_ query: ArchiveQuery) -> [String] {
        query.apply(to: sample, now: asOf).map(\.number)
    }

    @Test("the default query lists everything, newest first")
    func defaultQuery() {
        #expect(numbers(ArchiveQuery()) == ["RE-10", "RE-2", "2025", "RE-3", "RE-1", "OLD"])
        #expect(!ArchiveQuery().isFiltering)
    }

    @Test("filtering by kind")
    func kind() {
        #expect(numbers(ArchiveQuery(kind: .reports)) == ["2025"])
        #expect(!numbers(ArchiveQuery(kind: .invoices)).contains("2025"))
    }

    @Test("status filters: open includes overdue, and reports never match a status")
    func status() {
        #expect(numbers(ArchiveQuery(status: .open)) == ["RE-10", "RE-1"])
        #expect(numbers(ArchiveQuery(status: .overdue)) == ["RE-1"])
        #expect(numbers(ArchiveQuery(status: .paid)) == ["RE-2"])
        #expect(numbers(ArchiveQuery(status: .cancelled)) == ["RE-3"])
        #expect(numbers(ArchiveQuery(status: .unknown)) == ["OLD"])
        #expect(ArchiveQuery(status: .paid).isFiltering)
    }

    @Test("search matches number, client, file name and amount")
    func search() {
        #expect(numbers(ArchiveQuery(text: "re-10")) == ["RE-10"])
        #expect(numbers(ArchiveQuery(text: "sprüngli")) == ["RE-10"])
        #expect(numbers(ArchiveQuery(text: "Erfolgsrechnung")) == ["2025"])
        #expect(numbers(ArchiveQuery(text: "1234.5")) == ["RE-1"], "typed without grouping")
        #expect(numbers(ArchiveQuery(text: "1’234.50")) == ["RE-1"], "as printed")
        #expect(numbers(ArchiveQuery(text: "1'234,50")) == ["RE-1"], "with an apostrophe and a decimal comma")
        #expect(numbers(ArchiveQuery(text: "5000")) == ["RE-10"])
        #expect(numbers(ArchiveQuery(text: "  ")).count == 6, "blank text does not filter")
        #expect(numbers(ArchiveQuery(text: "zzz")).isEmpty)
    }

    @Test("filters and search combine")
    func combined() {
        #expect(numbers(ArchiveQuery(text: "acme", status: .open)).isEmpty)
        #expect(numbers(ArchiveQuery(text: "Alpen", kind: .invoices, status: .paid)) == ["RE-2"])
    }

    @Test("sort orders")
    func sorting() {
        #expect(numbers(ArchiveQuery(sort: .oldest)) == ["OLD", "RE-1", "RE-3", "2025", "RE-2", "RE-10"])
        #expect(numbers(ArchiveQuery(kind: .invoices, sort: .amount)) == ["RE-10", "RE-1", "RE-2", "RE-3", "OLD"])
        #expect(numbers(ArchiveQuery(kind: .invoices, sort: .number)) == ["OLD", "RE-1", "RE-2", "RE-3", "RE-10"],
                "numbers compare as numbers: RE-2 before RE-10")
    }
}

@MainActor
@Suite("Archive list view model", .serialized)
struct DocumentListViewModelTests {

    private func withStore(_ body: (DocumentStore, URL) async throws -> Void) async throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoArchiveList-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(DocumentStore(rootDirectory: root), root.appendingPathComponent("SavedDocuments"))
    }

    private func waitForPreview(_ model: DocumentListViewModel) async {
        for _ in 0..<200 {
            if case .loading = model.preview { try? await Task.sleep(nanoseconds: 10_000_000) } else { return }
        }
    }

    private func save(_ store: DocumentStore, _ number: String, client: String = "Acme AG", date: Date) throws -> SavedDocument {
        try store.save(
            invoice: InvoiceDraft(
                number: number, invoiceDate: date, client: SwissAddress(name: client),
                lineItems: [InvoiceLineItem(description: "Work", amount: 100)]
            ),
            pdf: ArchiveSnapshotSupport.samplePDF(title: number, lines: []), replacing: nil
        )
    }

    @Test("a reload keeps the search text, the filters and the selection")
    func reloadKeepsQuery() async throws {
        try await withStore { store, _ in
            _ = try save(store, "RE-1", client: "Acme AG", date: zurichDate(2026, 1, 1))
            _ = try save(store, "RE-2", client: "Other GmbH", date: zurichDate(2026, 2, 1))
            let model = DocumentListViewModel(store: store)
            model.reload()
            model.query.text = "other"
            model.ensureSelection()
            #expect(model.visibleDocuments.map(\.number) == ["RE-2"])
            #expect(model.selectedDocumentID == "invoice:RE-2")

            model.reload()
            #expect(model.query.text == "other")
            #expect(model.visibleDocuments.map(\.number) == ["RE-2"])
            #expect(model.selectedDocumentID == "invoice:RE-2")
        }
    }

    @Test("a selection that a filter hides moves to the first visible row")
    func selectionFollowsFilter() async throws {
        try await withStore { store, _ in
            _ = try save(store, "RE-1", client: "Acme AG", date: zurichDate(2026, 1, 1))
            _ = try save(store, "RE-2", client: "Other GmbH", date: zurichDate(2026, 2, 1))
            let model = DocumentListViewModel(store: store)
            model.reload()
            #expect(model.selectedDocumentID == "invoice:RE-2")
            model.query.text = "acme"
            model.ensureSelection()
            #expect(model.selectedDocumentID == "invoice:RE-1")
            model.query.text = "nothing"
            model.ensureSelection()
            #expect(model.selectedDocumentID == nil)
        }
    }

    @Test("the preview loads and the checksum is verified")
    func previewLoads() async throws {
        try await withStore { store, _ in
            _ = try save(store, "RE-1", date: zurichDate(2026, 1, 1))
            let model = DocumentListViewModel(store: store)
            model.reload()
            await waitForPreview(model)
            guard case .ready = model.preview else { Issue.record("preview is \(model.preview)"); return }
            #expect(model.integrity == .verified)
            #expect(model.canExport)
        }
    }

    @Test("a document whose file is gone shows the missing state, not a blank preview")
    func missingFile() async throws {
        try await withStore { store, folder in
            let document = try save(store, "RE-1", date: zurichDate(2026, 1, 1))
            try FileManager.default.removeItem(at: folder.appendingPathComponent(document.fileName))
            let model = DocumentListViewModel(store: store)
            model.reload()
            await waitForPreview(model)
            guard case .missing = model.preview else { Issue.record("preview is \(model.preview)"); return }
            #expect(model.integrity == .missingFile)
            #expect(!model.canExport)
        }
    }

    @Test("a file that is not a PDF shows the unreadable state, and a changed file is flagged")
    func unreadableAndModified() async throws {
        try await withStore { store, folder in
            let document = try save(store, "RE-1", date: zurichDate(2026, 1, 1))
            try Data("not a pdf".utf8).write(to: folder.appendingPathComponent(document.fileName))
            let model = DocumentListViewModel(store: store)
            model.reload()
            await waitForPreview(model)
            guard case .unreadable = model.preview else { Issue.record("preview is \(model.preview)"); return }
            #expect(model.integrity == .modified)
        }
    }

    @Test("delete removes the row and reserves its number")
    func deleteReservesNumber() async throws {
        try await withStore { store, _ in
            let document = try save(store, "RE-1", date: zurichDate(2026, 1, 1))
            let model = DocumentListViewModel(store: store)
            model.reload()
            model.delete(document)
            #expect(model.documents.isEmpty)
            #expect(model.selectedDocumentID == nil)
            #expect(store.isNumberIssued("RE-1"))
        }
    }

    @Test("a failed change is reported and the list still reloads")
    func failedChangeIsReported() async throws {
        try await withStore { store, _ in
            _ = try save(store, "RE-1", date: zurichDate(2026, 1, 1))
            let model = DocumentListViewModel(store: store)
            model.reload()
            let missing = SavedDocument(number: "nope", fileName: "x.pdf", date: .now, type: .invoice)
            model.perform { _ = try store.cancel(missing, on: .now) }
            #expect(model.errorMessage != nil)
            #expect(model.documents.count == 1)
        }
    }

    @Test("a successful change reads the archive once, not once for the action and once for the announcement")
    func changeReadsOnce() async throws {
        try await withStore { store, _ in
            let document = try save(store, "RE-1", date: zurichDate(2026, 1, 1))
            let model = DocumentListViewModel(store: store)
            model.loadIfNeeded()
            let before = model.reloadCount
            model.perform { _ = try store.setStatusTracked(document) }
            #expect(model.reloadCount == before + 1)
            model.delete(document)
            #expect(model.reloadCount == before + 2)
            #expect(model.documents.isEmpty)
        }
    }

    @Test("a failed change reads the archive once")
    func failedChangeReadsOnce() async throws {
        try await withStore { store, _ in
            _ = try save(store, "RE-1", date: zurichDate(2026, 1, 1))
            let model = DocumentListViewModel(store: store)
            model.loadIfNeeded()
            let before = model.reloadCount
            let missing = SavedDocument(number: "nope", fileName: "x.pdf", date: .now, type: .invoice)
            model.perform { _ = try store.cancel(missing, on: .now) }
            #expect(model.reloadCount == before + 1)
        }
    }

    @Test("the first appearance reads the archive, later ones do not")
    func loadsOnce() async throws {
        try await withStore { store, _ in
            let model = DocumentListViewModel(store: store)
            #expect(!model.hasLoaded)
            model.loadIfNeeded()
            model.loadIfNeeded()
            #expect(model.reloadCount == 1)
        }
    }

    @Test("a hidden list reads the archive once when it is shown again, however many changes arrived")
    func hiddenListCatchesUpOnce() async throws {
        try await withStore { store, _ in
            let model = DocumentListViewModel(store: store)
            model.loadIfNeeded()
            model.setActive(false)
            let before = model.reloadCount
            _ = try save(store, "RE-1", date: zurichDate(2026, 1, 1))
            _ = try save(store, "RE-2", date: zurichDate(2026, 1, 2))
            #expect(model.reloadCount == before)
            model.setActive(true)
            #expect(model.reloadCount == before + 1)
            #expect(model.documents.count == 2)
            model.setActive(false)
            model.setActive(true)
            #expect(model.reloadCount == before + 1)
        }
    }
}
