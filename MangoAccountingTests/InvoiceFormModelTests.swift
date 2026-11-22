//
//  InvoiceFormModelTests.swift
//  MangoAccountingTests
//
//  The invoice form's logic: the next number, the autosaved invoice, what
//  blocks generating or deserves a warning, and the client directory.
//

import Foundation
import Testing
@testable import MangoAccounting

private func zurich(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
    FiscalCalendar.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

@Suite("Invoice numbering")
struct InvoiceNumberingTests {

    private let day = zurich(2026, 11, 22)

    @Test("the first invoice of a day gets the day's number")
    func firstOfTheDay() {
        #expect(InvoiceNumbering.suggestedNumber(on: day, issued: []) == "RE-20261122")
        #expect(InvoiceNumbering.suggestedNumber(on: day, issued: ["RE-20261121", "RE-20261121-4"]) == "RE-20261122")
    }

    @Test("later invoices of the day count on from the highest number issued")
    func countsOn() {
        #expect(InvoiceNumbering.suggestedNumber(on: day, issued: ["RE-20261122"]) == "RE-20261122-1")
        #expect(InvoiceNumbering.suggestedNumber(on: day, issued: ["RE-20261122", "RE-20261122-1", "RE-20261122-3"])
                == "RE-20261122-4")
        #expect(InvoiceNumbering.suggestedNumber(on: day, issued: ["RE-20261122-2"]) == "RE-20261122-3")
    }

    @Test("numbers of deleted invoices stay taken, whatever their case or spacing")
    func registryIsRespected() {
        #expect(InvoiceNumbering.suggestedNumber(on: day, issued: [" re-20261122 "]) == "RE-20261122-1")
        #expect(InvoiceNumbering.suggestedNumber(on: day, issued: ["RE-20261122", "RE-20261122-x"]) == "RE-20261122-1")
    }

    @Test("the date is the Swiss date, whatever the time zone")
    func swissDate() {
        // 23:30 UTC on 22 November is 00:30 on 23 November in Zurich.
        let lateUTC = Date(timeIntervalSince1970: 1_795_390_200)
        #expect(InvoiceNumbering.dayStem(for: lateUTC) == "RE-20261123")
    }
}

@Suite("Invoice form autosave")
struct InvoiceFormAutosaveTests {

    @Test("the invoice in progress survives a round trip through the defaults")
    func roundTrip() throws {
        let suite = "InvoiceFormAutosaveTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(InvoiceFormAutosave.load(from: defaults) == nil)

        var draft = InvoiceDraft(number: "RE-20261122", invoiceDate: zurich(2026, 11, 22), language: "fr",
                                 client: SwissQRBuilderTests.debtor, introText: "Bonjour",
                                 lineItems: [InvoiceLineItem(description: "Travail", quantity: 2, unit: "h", unitPrice: 95)])
        draft.servicePeriodStart = zurich(2026, 11, 1)
        InvoiceFormAutosave.save(draft, to: defaults)
        #expect(InvoiceFormAutosave.load(from: defaults) == draft)

        InvoiceFormAutosave.clear(in: defaults)
        #expect(InvoiceFormAutosave.load(from: defaults) == nil)
    }
}

@Suite("Invoice drafts in the form")
struct InvoiceDraftFormTests {

    @Test("a finalized invoice drops empty rows and trims its number and texts")
    func finalized() {
        var draft = InvoiceDraft(number: "  RE-1 \n", client: SwissAddress(name: "Acme"),
                                 introText: " Hello ", customMessage: "Thanks\n",
                                 lineItems: [InvoiceLineItem(), InvoiceLineItem(description: "Work", amount: 10),
                                             InvoiceLineItem(description: "  ")])
        draft.lineItems.append(InvoiceLineItem(description: "", amount: -5))
        let final = draft.finalized
        #expect(final.number == "RE-1")
        #expect(final.introText == "Hello" && final.customMessage == "Thanks")
        #expect(final.lineItems.map(\.amount) == [10, -5], "a row with an amount stays, even without text")
    }

    /// A new invoice as the form starts one.
    private func newInvoice() -> InvoiceDraft {
        let l10n = InvoiceL10n(.de)
        return InvoiceDraft(number: "RE-20261122", invoiceDate: zurich(2026, 11, 22, hour: 9), language: "de",
                            client: SwissAddress(), introText: l10n.defaultIntroduction,
                            customMessage: l10n.defaultClosing, isVATExempt: true)
    }

    @Test("a new invoice has no entries of its own until something is typed")
    func sameEntries() {
        let baseline = newInvoice()
        var draft = baseline
        #expect(draft.hasSameEntries(as: baseline))
        draft.client.town = "Bern"
        #expect(!draft.hasSameEntries(as: baseline))
        draft.client.town = ""
        draft.lineItems[0].unitPrice = 5
        #expect(!draft.hasSameEntries(as: baseline))
        draft.lineItems[0].unitPrice = 0
        draft.lineItems.append(InvoiceLineItem(quantity: 1, unitPrice: 0))
        #expect(draft.hasSameEntries(as: baseline), "an added empty row is no entry")
        draft.customMessage = "Merci"
        #expect(!draft.hasSameEntries(as: baseline))
        draft.customMessage = ""
        #expect(!draft.hasSameEntries(as: baseline), "clearing a text is an entry too")
    }

    @Test("changing only the number, a date, the term, the language or the VAT note is an entry worth keeping")
    func detailsAreEntries() {
        let baseline = newInvoice()
        let changes: [(String, (inout InvoiceDraft) -> Void)] = [
            ("number", { $0.number = "2026-042" }),
            ("invoice date", { $0.invoiceDate = zurich(2026, 11, 15) }),
            ("service date", { $0.servicePeriodStart = zurich(2026, 11, 1) }),
            ("service period", { $0.servicePeriodStart = zurich(2026, 11, 1); $0.servicePeriodEnd = zurich(2026, 11, 7) }),
            ("payment term", { $0.paymentTermDays = 10 }),
            ("language", { $0.language = "fr" }),
            ("VAT note", { $0.isVATExempt = false }),
        ]
        for (name, change) in changes {
            var draft = baseline
            change(&draft)
            #expect(!draft.hasSameEntries(as: baseline), "a changed \(name) was not noticed")
        }

        var draft = baseline
        draft.invoiceDate = zurich(2026, 11, 22, hour: 17)
        draft.number = " re-20261122 "
        draft.issuer.iban = SwissQRBuilderTests.iban
        draft.vatRegistered = true
        draft.updateDueDate()
        #expect(draft.hasSameEntries(as: baseline),
                "the time of day, the number's case and what comes from Settings are no entries")
    }

    @Test("a refresh moves an untouched number and date on, and keeps those the user chose")
    func refreshUntouched() {
        var baseline = newInvoice()
        var draft = baseline
        draft.client.name = "Acme AG"
        draft.refreshUntouchedFields(baseline: &baseline, suggestedNumber: "RE-20261123", now: zurich(2026, 11, 23))
        #expect(draft.number == "RE-20261123" && baseline.number == "RE-20261123")
        #expect(SwissFormat.date(draft.invoiceDate) == "23.11.2026")
        #expect(SwissFormat.date(draft.dueDate) == "23.12.2026", "the due date follows the date")
        #expect(draft.client.name == "Acme AG")

        draft.number = "2026-042"
        draft.invoiceDate = zurich(2026, 11, 2)
        draft.refreshUntouchedFields(baseline: &baseline, suggestedNumber: "RE-20261124", now: zurich(2026, 11, 24))
        #expect(draft.number == "2026-042", "a typed number is kept")
        #expect(SwissFormat.date(draft.invoiceDate) == "02.11.2026", "a chosen date is kept")
        #expect(baseline.number == "RE-20261123")
    }

    @Test("a VAT-registered issuer gives rows without a rate the normal rate of the invoice date")
    func applyIssuer() {
        var draft = InvoiceDraft(invoiceDate: zurich(2023, 6, 1), client: SwissAddress(),
                                 lineItems: [InvoiceLineItem(description: "A", amount: 10),
                                             InvoiceLineItem(description: "B", quantity: 1, unitPrice: 5, vatRate: 2.5)])
        var issuer = InvoiceIssuer(name: "Max", iban: SwissQRBuilderTests.iban)
        issuer.vatRegistered = true
        draft.applyIssuer(issuer, referenceMode: .scor)

        #expect(draft.issuer == issuer)
        #expect(draft.vatRegistered)
        #expect(draft.referenceMode == "scor")
        #expect(draft.lineItems.map(\.vatRate) == [7.7, 2.5], "the 2023 normal rate; a chosen rate is kept")

        issuer.vatRegistered = false
        draft.applyIssuer(issuer, referenceMode: .none)
        #expect(!draft.vatRegistered && draft.vatBreakdown.isEmpty)
    }

    @Test("the due date follows the invoice date and the payment term")
    func dueDate() {
        var draft = InvoiceDraft(invoiceDate: zurich(2026, 11, 22), client: SwissAddress(), paymentTermDays: 10)
        draft.updateDueDate()
        #expect(SwissFormat.date(draft.dueDate) == "02.12.2026")
        draft.paymentTermDays = 0
        draft.updateDueDate()
        #expect(SwissFormat.date(draft.dueDate) == "22.11.2026")
    }
}

@Suite("Invoice form checks")
struct InvoiceFormCheckTests {

    private func completeInvoice(number: String = "RE-20261122", iban: String = SwissQRBuilderTests.iban) -> InvoiceDraft {
        InvoiceDraft(
            number: number, client: SwissQRBuilderTests.debtor,
            lineItems: [InvoiceLineItem(description: "Work", quantity: 2, unitPrice: 100)],
            issuer: InvoiceIssuer(name: "Max Muster", address: SwissQRBuilderTests.creditor, iban: iban)
        )
    }

    private func check(_ draft: InvoiceDraft, archived: [String] = [], issued: [String] = [],
                       ownNumber: String? = nil) -> InvoiceFormCheck {
        InvoiceFormCheck(draft: draft, registry: InvoiceNumberRegistry(archived: archived, issued: issued),
                         ownNumber: ownNumber)
    }

    @Test("a complete invoice can be generated without warnings")
    func complete() {
        let result = check(completeInvoice())
        #expect(result.canGenerate)
        #expect(result.blockers.isEmpty && result.warnings.isEmpty && result.qrProblems.isEmpty)
    }

    @Test("an empty form says what is missing")
    func emptyForm() {
        var draft = completeInvoice(number: "")
        draft.client = SwissAddress()
        draft.lineItems = [InvoiceLineItem()]
        let result = check(draft)
        #expect(result.blockers == [.clientNameMissing, .numberMissing, .noLineItems])
        #expect(result.warnings.isEmpty, "an empty address is not a warning yet")
    }

    @Test("rows need a description and the total must be positive and within the QR-bill's range")
    func rowsAndTotal() {
        var draft = completeInvoice()
        draft.lineItems = [InvoiceLineItem(description: "Work", amount: 100), InvoiceLineItem(description: "", amount: -100)]
        #expect(check(draft).blockers == [.lineWithoutDescription(position: 2), .totalNotPositive])

        // The form numbers every row, empty ones included.
        draft.lineItems = [InvoiceLineItem(), InvoiceLineItem(description: "", amount: 100),
                           InvoiceLineItem(description: "Work", amount: 50)]
        #expect(check(draft).blockers == [.lineWithoutDescription(position: 2)],
                "the row is the second in the form, behind an empty one")

        draft.lineItems = [InvoiceLineItem(description: "Discount", amount: -50)]
        #expect(check(draft).blockers == [.totalNotPositive])

        draft.lineItems = [InvoiceLineItem(description: "Huge", amount: 1_000_000_000)]
        #expect(check(draft).blockers == [.totalTooLarge])
        #expect(check(draft).qrProblems.isEmpty, "the amount is reported once, not again as a QR problem")
    }

    @Test("a service period that ends before it starts is blocked")
    func reversedPeriod() {
        var draft = completeInvoice()
        draft.servicePeriodStart = zurich(2026, 11, 20)
        draft.servicePeriodEnd = zurich(2026, 11, 19)
        #expect(check(draft).blockers == [.servicePeriodReversed])
        draft.servicePeriodEnd = zurich(2026, 11, 20, hour: 8)
        #expect(check(draft).canGenerate, "a one-day period is fine")
    }

    @Test("QR-bill problems block generating and are listed")
    func qrProblems() {
        var draft = completeInvoice(iban: "")
        draft.issuer.address.town = ""
        let result = check(draft)
        #expect(result.blockers == [.qrBill])
        #expect(result.qrProblems == [.missingIBAN, .creditorAddressIncomplete([.town])])

        #expect(check(completeInvoice(number: "RE-X", iban: SwissQRBuilderTests.qrIBAN)).qrProblems
                == [.invoiceNumberWithoutDigits])
    }

    @Test("an incomplete client address is a warning: the QR-bill leaves the debtor blank")
    func incompleteClient() {
        var draft = completeInvoice()
        draft.client = SwissAddress(name: "Acme AG", street: "Weg")
        #expect(check(draft).warnings == [.clientAddressIncomplete(missing: [.postalCode, .town], unusable: [])])
        #expect(check(draft).canGenerate)
    }

    @Test("the address warning follows what the QR code carries, and names the fields")
    func debtorAsCarried() throws {
        var draft = completeInvoice()

        // The QR-bill uppercases the country, so "ch" is fine.
        draft.client.countryCode = "ch"
        #expect(check(draft).warnings.isEmpty)
        #expect(try SwissQRBuilder.payload(for: draft).get().debtor != nil)

        // A name the QR-bill cannot carry leaves the debtor out, so it is named.
        draft.client.countryCode = "CH"
        draft.client.name = "北京公司"
        #expect(check(draft).warnings == [.clientAddressIncomplete(missing: [], unusable: [.name])])
        #expect(try SwissQRBuilder.payload(for: draft).get().debtor == nil)

        draft.client.name = "Acme AG"
        draft.client.countryCode = "Schweiz"
        draft.client.town = ""
        #expect(check(draft).warnings == [.clientAddressIncomplete(missing: [.town], unusable: [.countryCode])])
    }

    @Test("texts the PDF would cut off are named, by the row number the form shows")
    func cutTexts() {
        var draft = completeInvoice()
        let sentences = (1...70).map { "Arbeitsschritt \($0) erledigt." }.joined(separator: " ")
        draft.lineItems = [
            InvoiceLineItem(),
            InvoiceLineItem(description: "Konzept", quantity: 1, unit: "Pauschale", unitPrice: 1_200),
            InvoiceLineItem(description: "Begleitung", quantity: 3, unit: "Personentage", unitPrice: 900),
            InvoiceLineItem(description: "Lizenz", quantity: 1, unit: "Jahreslizenz für Unternehmenskunden", unitPrice: 300),
            InvoiceLineItem(description: sentences, quantity: 1, unitPrice: 100),
        ]
        let warnings = check(draft).warnings
        #expect(warnings == [.textCut(.unit(position: 4)), .textCut(.description(position: 5))],
                "Pauschale and Personentage fit; a long unit and a description over the limit do not: \(warnings)")

        draft = completeInvoice()
        draft.introText = Array(repeating: "Eine Zeile.", count: InvoiceTextFit.paragraphLineLimit + 1).joined(separator: "\n")
        draft.customMessage = "Vielen Dank."
        draft.client.name = String(repeating: "Wolkenkratzer ", count: 20)
        draft.number = "RE-" + String(repeating: "W", count: 60)
        #expect(Set(InvoiceFormCheck.cutTexts(in: draft)) == [.recipient, .title, .introduction])
    }

    @Test("reusing a number is a warning; the invoice's own number is not")
    func numberReuse() {
        let draft = completeInvoice(number: "RE-20261122")
        #expect(check(draft, archived: ["RE-20261122"]).warnings == [.numberInArchive])
        #expect(check(draft, issued: ["re-20261122"]).warnings == [.numberIssuedBefore])
        #expect(check(draft, archived: ["RE-20261122"], ownNumber: "RE-20261122").warnings.isEmpty)
    }

    @Test("a number whose reference another invoice already has is a warning")
    func sharedReference() {
        let draft = completeInvoice(number: "RE-1", iban: SwissQRBuilderTests.qrIBAN)
        #expect(check(draft, issued: ["AB-1", "RE-2"]).warnings == [.referenceSharedWith(["AB-1"])])
        #expect(check(draft, issued: ["AB-1"], ownNumber: "AB-1").warnings.isEmpty,
                "an edit renumbering an invoice does not collide with its old number")
    }

    @Test("a VAT-registered issuer without a valid VAT number gets a warning")
    func vatNumber() {
        var draft = completeInvoice()
        draft.vatRegistered = true
        draft.issuer.vatRegistered = true
        #expect(check(draft).warnings == [.vatNumberMissing])
        draft.issuer.vatNumber = "CHE-123.456.788 MWST"
        #expect(check(draft).warnings.isEmpty)
    }

    @Test("reference problems belong to the number; the others name where the business details come from")
    func problemPlacement() {
        let numberProblems: [QRBillError] = [.invoiceNumberWithoutDigits, .invoiceNumberWithoutReferenceCharacters,
                                             .referenceTooLong]
        #expect(numberProblems.allSatisfy { $0.concernsInvoiceNumber })

        let detailProblems: [QRBillError] = [.missingIBAN, .invalidIBAN, .creditorAddressIncomplete([.town]),
                                             .invalidReferencePrefix]
        #expect(!detailProblems.contains { $0.concernsInvoiceNumber })
        for problem in detailProblems {
            #expect(problem.message(for: .settings) != problem.message(for: .savedInvoice),
                    "\(problem) points to Settings for an archived invoice")
        }
        #expect(QRBillError.ibanNotSwiss.message(for: .settings) == QRBillError.ibanNotSwiss.message(for: .savedInvoice))
    }
}

@Suite("Client directory")
struct ClientDirectoryTests {

    private func invoice(_ name: String, town: String, date: Date, language: String = "de") -> InvoiceDraft {
        InvoiceDraft(invoiceDate: date, language: language,
                     client: SwissAddress(name: name, street: "Weg", buildingNumber: "1", postalCode: "8000", town: town))
    }

    @Test("one entry per client, with the address and language of the latest invoice")
    func latestWins() {
        let entries = ClientDirectory.entries(from: [
            invoice("Zeta AG", town: "Bern", date: zurich(2026, 1, 1)),
            invoice("Acme AG", town: "Basel", date: zurich(2026, 2, 1)),
            invoice(" acme ag ", town: "Zürich", date: zurich(2026, 5, 1), language: "fr"),
            invoice("Äcme AG", town: "Luzern", date: zurich(2026, 3, 1)),
            invoice("", town: "Chur", date: zurich(2026, 4, 1)),
        ])
        #expect(entries.map(\.address.name) == ["acme ag", "Zeta AG"],
                "case, accents and spaces do not make a new client; nameless clients are left out")
        let acme = entries[0]
        #expect(acme.address.town == "Zürich")
        #expect(acme.language == "fr")
        #expect(acme.address.addressLines == ["Weg 1", "8000 Zürich"])
    }

    @Test("no invoices, no clients")
    func empty() {
        #expect(ClientDirectory.entries(from: []).isEmpty)
    }

    @Test("a load reads only new and edited invoices, and drops deleted ones")
    func cachedLoad() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MangoClients-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentStore(rootDirectory: root)
        let cache = ClientDirectory.SidecarCache()
        let names = { ClientDirectory.load(from: store, cache: cache).map(\.address.name) }

        var draft = invoice("Acme AG", town: "Basel", date: zurich(2026, 2, 1))
        draft.number = "RE-1"
        draft.lineItems = [InvoiceLineItem(description: "Work", amount: 100)]
        let saved = try store.save(invoice: draft, pdf: Data("a".utf8), replacing: nil)
        #expect(names() == ["Acme AG"])

        // An unchanged invoice is not read again: a source changed behind the
        // archive's back shows only to a fresh cache.
        let sidecars = try FileManager.default.contentsOfDirectory(at: store.archiveDirectoryURL(),
                                                                   includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".invoice.json") }
        let sidecar = try #require(sidecars.first)
        var changed = draft
        changed.client.name = "Beta AG"
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(changed).write(to: sidecar)
        #expect(names() == ["Acme AG"])
        #expect(ClientDirectory.load(from: store, cache: ClientDirectory.SidecarCache()).map(\.address.name) == ["Beta AG"])

        // Saving the invoice again is noticed.
        changed.client.name = "Gamma AG"
        let edited = try store.save(invoice: changed, pdf: Data("b".utf8), replacing: saved)
        #expect(names() == ["Gamma AG"])

        try store.delete(document: edited)
        #expect(names().isEmpty)
    }
}
