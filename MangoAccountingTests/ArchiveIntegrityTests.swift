//
//  ArchiveIntegrityTests.swift
//  MangoAccountingTests
//
//  The "Verified" badge of an archived PDF: the file is compared with the
//  checksum in the archive's index and with the one the change log recorded
//  when it was archived.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

@Suite("Archive integrity", .serialized)
@MainActor
struct ArchiveIntegrityTests {

    @Test("verified only when the file matches every recorded checksum")
    func rule() {
        let file = "abc123"
        #expect(IntegrityStatus.of(actual: file, indexed: "abc123", logged: "abc123") == .verified)
        #expect(IntegrityStatus.of(actual: file, indexed: "ABC123", logged: nil) == .verified, "no event: the index alone")
        #expect(IntegrityStatus.of(actual: file, indexed: nil, logged: "abc123") == .verified, "index key deleted")
        #expect(IntegrityStatus.of(actual: file, indexed: "abc123", logged: "fff000") == .modified)
        #expect(IntegrityStatus.of(actual: file, indexed: "fff000", logged: nil) == .modified)
        #expect(IntegrityStatus.of(actual: file, indexed: nil, logged: nil) == .noHash)
        #expect(IntegrityStatus.of(actual: file, indexed: "", logged: "") == .noHash)
    }

    /// An archive in a temporary folder whose changes go to a change log.
    private func withLoggedStore(
        _ body: (DocumentStore, URL, NSManagedObjectContext) throws -> Void
    ) throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoArchiveIntegrity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentStore(rootDirectory: root)
        store.auditHandler = AuditTrail.documentAuditHandler(context: context)
        store.loggedChecksum = AuditTrail.loggedChecksumLookup(coordinator: container.persistentStoreCoordinator)
        try body(store, root.appendingPathComponent("SavedDocuments"), context)
    }

    private func report(_ number: String) -> SavedDocument {
        SavedDocument(number: number, fileName: "Report-\(number).pdf", date: .now, type: .report)
    }

    /// Rewrites the index entry of `id` in metadata.json.
    private func editIndex(in folder: URL, id: String, _ change: (inout [String: Any]) -> Void) throws {
        let url = folder.appendingPathComponent("metadata.json")
        var rows = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        let position = try #require(rows.firstIndex { $0["id"] as? String == id })
        change(&rows[position])
        try JSONSerialization.data(withJSONObject: rows).write(to: url)
    }

    @Test("a PDF edited together with the index's checksum is modified, the change log still differs")
    func pdfAndIndexEdited() throws {
        try withLoggedStore { store, folder, _ in
            let stored = try store.save(document: report("2025"), data: Data("%PDF original".utf8))
            #expect(store.verifyIntegrity(of: stored) == .verified)

            let forged = Data("%PDF forged".utf8)
            try forged.write(to: folder.appendingPathComponent(stored.fileName))
            try editIndex(in: folder, id: "2025") { $0["sha256"] = DocumentStore.sha256Hex(forged) }
            let reread = try #require(try store.documents().first { $0.id == stored.id })
            #expect(reread.sha256 == DocumentStore.sha256Hex(forged))
            #expect(store.verifyIntegrity(of: reread) == .modified)
        }
    }

    @Test("a deleted checksum in the index is not mistaken for a file from before checksums")
    func indexChecksumDeleted() throws {
        try withLoggedStore { store, folder, _ in
            let stored = try store.save(document: report("2024"), data: Data("%PDF kept".utf8))
            try editIndex(in: folder, id: "2024") { $0.removeValue(forKey: "sha256") }
            let reread = try #require(try store.documents().first { $0.id == stored.id })
            #expect(reread.sha256 == nil)
            #expect(store.verifyIntegrity(of: reread) == .verified, "the change log's checksum still matches")

            try Data("%PDF changed".utf8).write(to: folder.appendingPathComponent(stored.fileName))
            #expect(store.verifyIntegrity(of: reread) == .modified)
        }
    }

    @Test("the latest archive event counts, so a replaced PDF verifies against its new checksum")
    func replacedDocument() throws {
        try withLoggedStore { store, _, _ in
            _ = try store.save(document: report("2023"), data: Data("%PDF first".utf8))
            let second = try store.save(document: report("2023"), data: Data("%PDF second".utf8))
            #expect(store.verifyIntegrity(of: second) == .verified)
        }
    }

    @Test("a document the change log does not know is compared with the index alone")
    func noEvent() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoArchiveIntegrity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // Archived without a change log, as by 1.x or before the log was started over.
        let unlogged = DocumentStore(rootDirectory: root)
        let stored = try unlogged.save(document: report("2022"), data: Data("%PDF old".utf8))

        let container = try makeAuditedContainer()
        defer { AuditTrail.uninstall(from: container.viewContext) }
        unlogged.loggedChecksum = AuditTrail.loggedChecksumLookup(coordinator: container.persistentStoreCoordinator)
        #expect(AuditTrail.archivedChecksum(entityID: stored.id, coordinator: container.persistentStoreCoordinator) == nil)
        #expect(unlogged.verifyIntegrity(of: stored) == .verified)
        var withoutChecksum = stored
        withoutChecksum.sha256 = nil
        #expect(unlogged.verifyIntegrity(of: withoutChecksum) == .noHash, "not comparable, not modified")
    }
}
