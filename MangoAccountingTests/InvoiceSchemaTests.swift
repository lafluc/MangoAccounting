//
//  InvoiceSchemaTests.swift
//  MangoAccountingTests
//
//  Invoice sidecars across versions: 1.x files decode with defaults, 2.0 files
//  stay readable by 1.x, and the totals with quantities and VAT.
//

import Foundation
import Testing
@testable import MangoAccounting

/// The shapes MangoAccounting 1.2 decodes, copied from that release, so a
/// test can prove a 2.0 sidecar still opens there.
private enum ShippedV1 {
    struct LineItem: Decodable {
        var id: UUID
        var description: String
        var amount: Double
    }
    struct Issuer: Decodable {
        var name: String
        var address: String
        var uid: String
        var iban: String
    }
    struct Draft: Decodable {
        var schemaVersion: Int
        var number: String
        var invoiceDate: Date
        var dueDate: Date
        var clientName: String
        var clientAddress: String
        var customMessage: String
        var isVATExempt: Bool
        var lineItems: [LineItem]
        var issuer: Issuer
    }
}

private var decoder: JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
}

private var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    return encoder
}

@Suite("Invoice sidecar schema")
struct InvoiceSchemaTests {

    /// A sidecar exactly as 1.2 wrote it.
    private let v1JSON = """
    {
      "schemaVersion" : 1,
      "number" : "RE-20260826",
      "invoiceDate" : "2026-02-02T02:40:00Z",
      "dueDate" : "2026-03-04T02:40:00Z",
      "clientName" : "Acme AG",
      "clientAddress" : "Bahnhofstrasse 1, 8001 Zürich",
      "customMessage" : "Danke!",
      "isVATExempt" : true,
      "lineItems" : [
        { "id" : "6B7C3E1A-0000-4000-8000-000000000001", "description" : "Consulting", "amount" : 1200 },
        { "id" : "6B7C3E1A-0000-4000-8000-000000000002", "description" : "Rabatt", "amount" : -200 }
      ],
      "issuer" : {
        "name" : "Luc", "address" : "Musterweg 2, 8000 Zürich",
        "uid" : "CHE-123.456.788", "iban" : "CH9300762011623852957"
      }
    }
    """

    @Test("a sidecar written by 1.x decodes with defaults for everything new")
    func decodesV1() throws {
        let draft = try decoder.decode(InvoiceDraft.self, from: Data(v1JSON.utf8))

        #expect(draft.schemaVersion == 1)
        #expect(draft.number == "RE-20260826")
        #expect(draft.clientName == "Acme AG")
        #expect(draft.client.street == "Bahnhofstrasse")
        #expect(draft.client.buildingNumber == "1")
        #expect(draft.client.postalCode == "8001")
        #expect(draft.client.town == "Zürich")
        #expect(draft.clientAddress == "Bahnhofstrasse 1, 8001 Zürich")
        #expect(draft.customMessage == "Danke!")
        #expect(draft.isVATExempt)

        #expect(draft.language == "de")
        #expect(draft.introText == "")
        #expect(draft.paymentTermDays == 30, "derived from the two dates")
        #expect(!draft.vatRegistered)
        #expect(draft.referenceMode == "none")
        #expect(draft.servicePeriodStart == nil)

        #expect(draft.lineItems.map(\.quantity) == [1, 1])
        #expect(draft.lineItems.map(\.unitPrice) == [1200, -200])
        #expect(draft.lineItems.map(\.unit) == ["", ""])
        #expect(draft.lineItems.allSatisfy { $0.vatRate == nil })
        #expect(draft.total == 1000)

        #expect(draft.issuer.name == "Luc")
        #expect(draft.issuer.address.street == "Musterweg")
        #expect(draft.issuer.address.postalCode == "8000")
        #expect(draft.issuer.address.name == "Luc")
        #expect(draft.issuer.uid == "CHE-123.456.788")
        #expect(draft.issuer.iban == "CH9300762011623852957")
        #expect(draft.issuer.firmName == "")
        #expect(!draft.issuer.vatRegistered)
    }

    @Test("a 2.0 sidecar still has every key 1.x needs, with its old meaning")
    func readableByV1() throws {
        let draft = InvoiceDraft(
            number: "RE-2026-001",
            invoiceDate: Date(timeIntervalSince1970: 1_770_000_000),
            language: "fr",
            client: SwissAddress(name: "Client SA", street: "Route de Lausanne", buildingNumber: "5",
                                 postalCode: "1203", town: "Genève"),
            introText: "Selon accord.",
            customMessage: "Merci.",
            paymentTermDays: 10,
            lineItems: [
                InvoiceLineItem(description: "Heures", quantity: 3, unit: "h", unitPrice: 40),
                InvoiceLineItem(description: "Forfait", amount: 80),
            ],
            issuer: InvoiceIssuer(
                name: "Luc", firmName: "Mango Studio",
                address: SwissAddress(name: "Mango Studio", street: "Musterweg", buildingNumber: "2",
                                      postalCode: "8000", town: "Zürich"),
                uid: "CHE-123.456.788", iban: "CH9300762011623852957"
            )
        )
        let data = try encoder.encode(draft)

        let old = try decoder.decode(ShippedV1.Draft.self, from: data)
        #expect(old.schemaVersion == 2)
        #expect(old.clientName == "Client SA")
        #expect(old.clientAddress == "Route de Lausanne 5, 1203 Genève")
        #expect(old.lineItems.map(\.amount) == [120, 80], "the line total, as 1.x printed it")
        #expect(old.issuer.address == "Musterweg 2, 8000 Zürich")
        #expect(old.issuer.name == "Luc")
    }

    @Test("a 2.0 draft survives a round trip with every field")
    func roundTrip() throws {
        var draft = InvoiceDraft(
            number: "RE-2026-002",
            invoiceDate: Date(timeIntervalSince1970: 1_770_000_000),
            dueDate: Date(timeIntervalSince1970: 1_771_000_000),
            language: "it",
            client: SwissAddress(name: "Cliente SA", street: "Via Nassa", buildingNumber: "1",
                                 postalCode: "6900", town: "Lugano"),
            servicePeriodStart: Date(timeIntervalSince1970: 1_760_000_000),
            servicePeriodEnd: Date(timeIntervalSince1970: 1_765_000_000),
            introText: "Intro",
            customMessage: "Grazie",
            paymentTermDays: 20,
            vatRegistered: true,
            referenceMode: QRReferenceMode.scor.rawValue,
            lineItems: [InvoiceLineItem(description: "Lavoro", quantity: 2.5, unit: "h", unitPrice: 120, vatRate: 8.1)],
            issuer: InvoiceIssuer(name: "Luc", vatNumber: "CHE-123.456.788", vatRegistered: true,
                                  email: "a@b.ch", phone: "+41 00", website: "example.ch")
        )
        draft.isVATExempt = false

        let restored = try decoder.decode(InvoiceDraft.self, from: try encoder.encode(draft))
        #expect(restored == draft)
        #expect(restored.schemaVersion == InvoiceDraft.currentSchemaVersion)
    }

    @Test("VAT is added per rate, and only for a VAT-registered issuer")
    func vatBreakdown() {
        var draft = InvoiceDraft(client: SwissAddress(), lineItems: [
            InvoiceLineItem(description: "A", quantity: 2, unitPrice: 100, vatRate: 8.1),
            InvoiceLineItem(description: "B", quantity: 1, unitPrice: 50, vatRate: 2.6),
            InvoiceLineItem(description: "C", quantity: 1, unitPrice: 10, vatRate: nil),
        ])
        #expect(draft.subtotal == 260)
        #expect(draft.vatBreakdown.isEmpty)
        #expect(draft.total == 260, "no VAT without a registration")

        draft.vatRegistered = true
        #expect(draft.vatBreakdown == [
            VATBreakdownLine(rate: 8.1, base: 200, vat: 16.20),
            VATBreakdownLine(rate: 2.6, base: 50, vat: 1.30),
        ])
        #expect(draft.vatTotal == 17.50)
        #expect(draft.total == 277.50)
    }

    @Test("a line amount is quantity × unit price, rounded once")
    func lineAmounts() {
        var line = InvoiceLineItem(description: "x", quantity: 3, unitPrice: 33.333)
        #expect(line.amount == 100.00)

        line.amount = 50
        #expect(line.quantity == 3)
        #expect(abs(line.unitPrice - 50.0 / 3.0) < 0.000_001)
        #expect(line.amount == 50)

        var empty = InvoiceLineItem(description: "y", quantity: 0, unitPrice: 0)
        empty.amount = 12
        #expect(empty.quantity == 1)
        #expect(empty.unitPrice == 12)

        #expect(InvoiceLineItem(description: "legacy", amount: 99.95).quantity == 1)
    }

    @Test("the 1.x issuer initialiser parses its free-text address")
    func legacyIssuer() {
        let issuer = InvoiceIssuer(name: "Luc", address: "Musterweg 2, 8000 Zürich",
                                   uid: "CHE-123.456.788", iban: "CH9300762011623852957")
        #expect(issuer.address.street == "Musterweg")
        #expect(issuer.address.buildingNumber == "2")
        #expect(issuer.address.town == "Zürich")
        #expect(issuer.displayName == "Luc")

        var firm = issuer
        firm.firmName = "Mango Studio GmbH"
        #expect(firm.displayName == "Mango Studio GmbH")
    }

    @Test("due dates and terms are counted in Swiss calendar days")
    func dueDates() {
        let start = FiscalCalendar.yearBounds(2026).start
        let due = InvoiceDraft.dueDate(from: start, termDays: 30)
        #expect(InvoiceDraft.days(from: start, to: due) == 30)
        #expect(SwissFormat.date(due) == "31.01.2026")
        #expect(InvoiceDraft.days(from: due, to: start) == 0, "never negative")

        let draft = InvoiceDraft(invoiceDate: start, client: SwissAddress(), paymentTermDays: 10)
        #expect(SwissFormat.date(draft.dueDate) == "11.01.2026")
        #expect(InvoiceDraft().paymentTermDays == InvoiceDraft.defaultPaymentTermDays)
    }
}

@Suite("Invoice sidecar: what schema 1 cannot express")
struct InvoiceLegacyTextTests {

    /// A 1.2 sidecar whose client address has a contact line and whose issuer
    /// address has a post box beside the street.
    private let v1JSON = """
    {
      "schemaVersion" : 1,
      "number" : "RE-7",
      "invoiceDate" : "2025-05-02T08:00:00Z",
      "dueDate" : "2025-06-01T08:00:00Z",
      "clientName" : "Acme AG",
      "clientAddress" : "z.Hd. Frau Muster\\nBahnhofstrasse 1\\n8001 Zürich",
      "customMessage" : "",
      "isVATExempt" : false,
      "lineItems" : [ { "id" : "6B7C3E1A-0000-4000-8000-000000000001", "description" : "Work", "amount" : 100 } ],
      "issuer" : { "name" : "Luc", "address" : "Musterweg 2, Postfach, 8000 Zürich", "uid" : "", "iban" : "" }
    }
    """

    @Test("the original address texts survive decoding and re-saving, and the lost parts are named")
    func keepsLegacyText() throws {
        let draft = try decoder.decode(InvoiceDraft.self, from: Data(v1JSON.utf8))
        #expect(draft.client.street == "Bahnhofstrasse")
        #expect(draft.legacyClientAddress == "z.Hd. Frau Muster\nBahnhofstrasse 1\n8001 Zürich")
        #expect(draft.legacyClientAddressPartsDropped == ["z.Hd. Frau Muster"])
        #expect(draft.issuer.address.street == "Musterweg")
        #expect(draft.issuer.legacyAddressPartsDropped == ["Postfach"])

        // Re-saved by 2.0 (schema 2) and read again: still there.
        let resaved = try decoder.decode(InvoiceDraft.self, from: try encoder.encode(draft))
        #expect(resaved.schemaVersion == 2)
        #expect(resaved.legacyClientAddress == draft.legacyClientAddress)
        #expect(resaved.issuer.legacyAddress == "Musterweg 2, Postfach, 8000 Zürich")
        var expected = draft
        expected.schemaVersion = InvoiceDraft.currentSchemaVersion
        #expect(resaved == expected)

        // Once the user confirms the structured address, the old text goes.
        var confirmed = resaved
        confirmed.confirmClientAddress()
        let final = try decoder.decode(InvoiceDraft.self, from: try encoder.encode(confirmed))
        #expect(final.legacyClientAddress == nil)
        #expect(final.legacyClientAddressPartsDropped.isEmpty)
    }

    @Test("an invoice written by 2.0 has no legacy text")
    func noLegacyTextForSchema2() throws {
        let draft = InvoiceDraft(client: SwissAddress(name: "Client", postalCode: "8000", town: "Zürich"))
        let restored = try decoder.decode(InvoiceDraft.self, from: try encoder.encode(draft))
        #expect(restored.legacyClientAddress == nil)
        #expect(restored.issuer.legacyAddress == nil)
        let json = String(decoding: try encoder.encode(draft), as: UTF8.self)
        #expect(!json.contains("legacyClientAddress"))
    }

    @Test("the QR-reference prefix travels with the issuer's IBAN")
    func qrrPrefixSnapshot() throws {
        let issuer = InvoiceIssuer(name: "Luc", iban: "CH4431999123000889012", qrrPrefix: "210000")
        let restored = try decoder.decode(InvoiceIssuer.self, from: try encoder.encode(issuer))
        #expect(restored.qrrPrefix == "210000")
        #expect(restored == issuer)

        let v1 = try decoder.decode(InvoiceDraft.self, from: Data(v1JSON.utf8))
        #expect(v1.issuer.qrrPrefix == "", "a 1.x invoice had none")
    }

    @Test("a new invoice takes VAT, the note, terms and reference mode from the settings values")
    func newInvoice() {
        let unregistered = InvoiceDraft.newInvoice(
            number: "RE-1", issuer: InvoiceIssuer(name: "Luc", vatRegistered: false),
            language: "fr", paymentTermDays: 10, showNotVATRegisteredNote: true, referenceMode: .scor
        )
        #expect(!unregistered.vatRegistered)
        #expect(unregistered.isVATExempt)
        #expect(unregistered.showsNotVATRegisteredNote)
        #expect(unregistered.language == "fr")
        #expect(unregistered.paymentTermDays == 10)
        #expect(InvoiceDraft.days(from: unregistered.invoiceDate, to: unregistered.dueDate) == 10)
        #expect(unregistered.referenceMode == "scor")
        #expect(unregistered.schemaVersion == InvoiceDraft.currentSchemaVersion)

        let withoutNote = InvoiceDraft.newInvoice(issuer: InvoiceIssuer(name: "Luc"), showNotVATRegisteredNote: false)
        #expect(!withoutNote.showsNotVATRegisteredNote)

        let registered = InvoiceDraft.newInvoice(
            issuer: InvoiceIssuer(name: "Luc", vatRegistered: true), showNotVATRegisteredNote: true
        )
        #expect(registered.vatRegistered)
        #expect(!registered.isVATExempt, "a registered issuer never prints the note")
        #expect(!registered.showsNotVATRegisteredNote)
    }
}
