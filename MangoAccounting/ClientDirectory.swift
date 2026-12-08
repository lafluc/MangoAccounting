// ClientDirectory.swift
//
// The clients of earlier invoices, for the invoice form's "Previous Clients"
// menu. Read from the editable sources (sidecars) the archive keeps beside
// each invoice PDF; invoices archived without one are not included.

import Foundation

enum ClientDirectory {

    struct Entry: Identifiable, Hashable {
        /// Name and address as on the client's most recent invoice.
        var address: SwissAddress
        /// Language of that invoice ("de", "en", "fr" or "it").
        var language: String
        var lastInvoiceDate: Date

        var id: String { ClientDirectory.key(for: address.name) }
    }

    /// One entry per client, alphabetically. Clients are told apart by name
    /// (ignoring case, accents and surrounding spaces); an entry carries the
    /// address and language of the client's latest invoice, so a client who
    /// moved appears once, at the new address.
    static func entries(from drafts: [InvoiceDraft]) -> [Entry] {
        var byKey: [String: Entry] = [:]
        for draft in drafts {
            let name = draft.client.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            var address = draft.client
            address.name = name
            let key = key(for: name)
            if let entry = byKey[key], entry.lastInvoiceDate >= draft.invoiceDate { continue }
            byKey[key] = Entry(address: address, language: draft.language, lastInvoiceDate: draft.invoiceDate)
        }
        return byKey.values.sorted {
            $0.address.name.localizedStandardCompare($1.address.name) == .orderedAscending
        }
    }

    /// The clients of every invoice in `store` that has an editable source.
    /// Sources read before are taken from `cache` while their invoice is
    /// unchanged, so only new or edited invoices are read from disk.
    static func load(from store: DocumentStore, cache: SidecarCache = .shared) -> [Entry] {
        let invoices = store.listDocuments().filter { $0.type == .invoice }
        return entries(from: cache.drafts(of: invoices, in: store))
    }

    /// `load(from:)` for the app's archive, off the main thread.
    static func loadInBackground() async -> [Entry] {
        await Task.detached(priority: .userInitiated) {
            load(from: .shared)
        }.value
    }

    static func key(for name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Invoice sources already read, by archive and invoice. An entry stands
    /// for as long as the invoice's index row names the same file, PDF hash
    /// and archiving time: saving an invoice again changes them.
    final class SidecarCache: @unchecked Sendable {
        static let shared = SidecarCache()

        private struct Key: Hashable {
            let archive: String
            let id: String
            let fileName: String
            let sha256: String?
            let archivedAt: Date?
        }

        private let lock = NSLock()
        private var drafts: [Key: InvoiceDraft?] = [:]

        /// The sources of `invoices` (those that have one), in their order.
        /// Keeps only the entries of `invoices`, so deleted invoices drop out.
        func drafts(of invoices: [SavedDocument], in store: DocumentStore) -> [InvoiceDraft] {
            let archive = (try? store.archiveDirectoryURL().path) ?? ""
            let keys = invoices.map {
                Key(archive: archive, id: $0.id, fileName: $0.fileName, sha256: $0.sha256, archivedAt: $0.archivedAt)
            }

            lock.lock()
            let known = drafts
            lock.unlock()

            // Read outside the lock: a slow disk must not hold up another load.
            var current: [Key: InvoiceDraft?] = [:]
            for (key, invoice) in zip(keys, invoices) {
                // A cached nil stands for "no source", which is kept too.
                let draft: InvoiceDraft? = if let cached = known[key] { cached } else { store.draft(for: invoice) }
                current.updateValue(draft, forKey: key)
            }

            lock.lock()
            // Entries of other archives stay; this archive's are replaced.
            drafts = drafts.filter { $0.key.archive != archive }.merging(current) { _, new in new }
            lock.unlock()

            return keys.compactMap { current[$0] ?? nil }
        }
    }
}
