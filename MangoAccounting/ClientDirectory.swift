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
        var invoiceCount: Int

        var id: String { ClientDirectory.key(for: address.name) }

        /// "Bahnhofstrasse 12a, 8001 Zürich".
        var addressSummary: String {
            address.addressLines.joined(separator: ", ")
        }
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
            if var entry = byKey[key] {
                entry.invoiceCount += 1
                if draft.invoiceDate > entry.lastInvoiceDate {
                    entry.address = address
                    entry.language = draft.language
                    entry.lastInvoiceDate = draft.invoiceDate
                }
                byKey[key] = entry
            } else {
                byKey[key] = Entry(address: address, language: draft.language,
                                   lastInvoiceDate: draft.invoiceDate, invoiceCount: 1)
            }
        }
        return byKey.values.sorted {
            $0.address.name.localizedStandardCompare($1.address.name) == .orderedAscending
        }
    }

    /// The clients of every invoice in `store` that has an editable source.
    static func load(from store: DocumentStore) -> [Entry] {
        let drafts = store.listDocuments()
            .filter { $0.type == .invoice }
            .compactMap { store.draft(for: $0) }
        return entries(from: drafts)
    }

    static func key(for name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
