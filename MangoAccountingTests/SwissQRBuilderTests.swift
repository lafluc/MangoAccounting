//
//  SwissQRBuilderTests.swift
//  MangoAccountingTests
//
//  The QR-bill payload against the SIX Implementation Guidelines v2.4:
//  the examples of Annex A, the element layout of Table 8, the reference
//  rules, the character set of section 4.1.1 and the limits.
//

import Foundation
import Testing
@testable import MangoAccounting

@Suite("Swiss QR-bill payload")
struct SwissQRBuilderTests {

    static let creditor = SwissAddress(name: "Max Muster & Söhne", street: "Musterstrasse", buildingNumber: "123",
                                       postalCode: "8000", town: "Seldwyla")
    static let debtor = SwissAddress(name: "Simon Muster", street: "Musterstrasse", buildingNumber: "1",
                                     postalCode: "8000", town: "Seldwyla")
    static let sarah = SwissAddress(name: "Sarah Beispiel", street: "Musterstrasse", buildingNumber: "1",
                                    postalCode: "8000", town: "Seldwyla")

    /// The QR-IBAN and the ordinary IBAN of the Annex A examples.
    static let qrIBAN = "CH4431999123000889012"
    static let iban = "CH5800791123000889012"

    private func lines(_ payload: QRBillPayload) -> [String] {
        payload.text.components(separatedBy: "\n")
    }

    // MARK: - Annex A

    @Test("example 1: QR-IBAN, QR reference, debtor and message")
    func annexExample1() throws {
        let payload = try SwissQRBuilder.payload(
            iban: "CH64 3196 1000 0044 2155 7", creditor: Self.creditor, amount: 50,
            debtor: Self.debtor, reference: .qr("000008207791225857421286694"), message: "Payment of travel"
        ).get()

        let expected = [
            "SPC", "0200", "1", "CH6431961000004421557",
            "S", "Max Muster & Söhne", "Musterstrasse", "123", "8000", "Seldwyla", "CH",
            "", "", "", "", "", "", "",
            "50.00", "CHF",
            "S", "Simon Muster", "Musterstrasse", "1", "8000", "Seldwyla", "CH",
            "QRR", "000008207791225857421286694", "Payment of travel", "EPD",
        ].joined(separator: "\n")
        #expect(payload.text == expected)
    }

    @Test("example 3: no amount and no debtor, without reference")
    func annexExample3() throws {
        let foundation = SwissAddress(name: "Muster Stiftung", street: "P.O. box", postalCode: "3001", town: "Bern")
        let payload = try SwissQRBuilder.payload(
            iban: "CH5204835012345671000", creditor: foundation, amount: nil,
            debtor: nil, reference: .noReference, message: ""
        ).get()

        let elements = lines(payload)
        #expect(elements.count == 31)
        #expect(elements[18] == "", "an amount left for the payer is an empty element 19")
        #expect(elements[19] == "CHF")
        #expect(Array(elements[20...26]) == Array(repeating: "", count: 7), "no debtor: seven empty elements")
        #expect(Array(elements[27...30]) == ["NON", "", "", "EPD"])
        #expect(Array(elements[4...10]) == ["S", "Muster Stiftung", "P.O. box", "", "3001", "Bern", "CH"])
    }

    @Test("example 5: creditor in Liechtenstein, creditor reference")
    func annexExample5() throws {
        let vaduz = SwissAddress(name: "Max Muster & Söhne", street: "Musterstrasse", buildingNumber: "123",
                                 postalCode: "9490", town: "Vaduz", countryCode: "LI")
        let payload = try SwissQRBuilder.payload(
            iban: Self.iban, creditor: vaduz, amount: 199.95, debtor: Self.sarah,
            reference: .creditor("RF18539007547034"), message: ""
        ).get()

        let elements = lines(payload)
        #expect(elements[10] == "LI")
        #expect(elements[18] == "199.95")
        #expect(Array(elements[27...30]) == ["SCOR", "RF18539007547034", "", "EPD"])
        #expect(payload.creditorLines == ["Max Muster & Söhne", "Musterstrasse 123", "LI-9490 Vaduz"],
                "a creditor outside Switzerland is printed with its country code (IG 3.5.4)")
    }

    @Test("example 6: debtor outside Switzerland")
    func annexExample6() throws {
        let konstanz = SwissAddress(name: "Sarah Beispiel", street: "Musterstrasse", buildingNumber: "1",
                                    postalCode: "78462", town: "Konstanz", countryCode: "DE")
        let payload = try SwissQRBuilder.payload(
            iban: Self.iban, creditor: Self.creditor, amount: 199.95, debtor: konstanz,
            reference: .creditor("RF18539007547034"), message: ""
        ).get()

        #expect(Array(lines(payload)[20...26]) == ["S", "Sarah Beispiel", "Musterstrasse", "1", "78462", "Konstanz", "DE"])
        #expect(payload.debtorLines?.last == "DE-78462 Konstanz")
    }

    @Test("the creditor reference printed in Annex A example 4 fails its check digits and is refused")
    func annexExample4ReferenceIsRejected() {
        let result = SwissQRBuilder.payload(
            iban: Self.iban, creditor: Self.creditor, amount: 211, debtor: Self.sarah,
            reference: .creditor("RF720191230100405JSH0438"), message: ""
        )
        #expect(result == .failure(.invalidReference))
    }

    // MARK: - Structure

    @Test("every variant has 31 elements, ends with EPD and has no separator after it",
          arguments: [true, false])
    func structure(withDebtor: Bool) throws {
        for (iban, reference) in [
            (Self.qrIBAN, SwissQRBuilder.Reference.qr("210000000003139471430009017")),
            (Self.iban, .creditor("RF18539007547034")),
            (Self.iban, .noReference),
        ] {
            let payload = try SwissQRBuilder.payload(
                iban: iban, creditor: Self.creditor, amount: 1949.75,
                debtor: withDebtor ? Self.debtor : nil, reference: reference, message: "Order of 15.10.2020"
            ).get()
            let elements = lines(payload)
            #expect(elements.count == 31)
            #expect(elements.first == "SPC" && elements[1] == "0200" && elements[2] == "1")
            #expect(elements.last == "EPD")
            #expect(!payload.text.hasSuffix("\n"))
            #expect(!payload.text.contains("\r"))
            #expect(elements[4] == "S", "only structured addresses (type S) since IG 2.3")
            #expect(Array(elements[11...17]) == Array(repeating: "", count: 7),
                    "the ultimate creditor must not be filled in")
            #expect(withDebtor ? elements[20] == "S" : elements[20] == "")
        }
    }

    @Test("amounts carry two decimals and no grouping")
    func amountFormat() throws {
        for (amount, text) in [(1949.75, "1949.75"), (50.0, "50.00"), (0.01, "0.01"), (999_999_999.99, "999999999.99")] {
            let payload = try SwissQRBuilder.payload(
                iban: Self.iban, creditor: Self.creditor, amount: amount, debtor: nil, reference: .noReference, message: ""
            ).get()
            #expect(lines(payload)[18] == text)
        }
    }

    @Test("the printed values use the blocks of IG 3.5.3 and 3.5.4")
    func printedValues() throws {
        let payload = try SwissQRBuilder.payload(
            iban: Self.qrIBAN, creditor: Self.creditor, amount: 1949.75, debtor: Self.debtor,
            reference: .qr("21 00000 00003 13947 14300 09017"), message: ""
        ).get()
        #expect(payload.formattedIBAN == "CH44 3199 9123 0008 8901 2")
        #expect(payload.formattedReference == "21 00000 00003 13947 14300 09017")
        #expect(payload.formattedAmount == "1 949.75")
        #expect(payload.reference == "210000000003139471430009017", "the code carries the reference without spaces")

        let scor = try SwissQRBuilder.payload(
            iban: Self.iban, creditor: Self.creditor, amount: nil, debtor: nil,
            reference: .creditor("rf18 5390 0754 7034"), message: ""
        ).get()
        #expect(scor.formattedReference == "RF18 5390 0754 7034")
        #expect(scor.reference == "RF18539007547034")
        #expect(scor.formattedAmount == nil)
    }

    // MARK: - References from an invoice

    private func invoice(number: String = "RE-2026-015", iban: String, mode: QRReferenceMode = .none,
                         prefix: String = "", client: SwissAddress = Self.debtor, language: String = "de") -> InvoiceDraft {
        InvoiceDraft(
            number: number, language: language, client: client, referenceMode: mode.rawValue,
            lineItems: [InvoiceLineItem(description: "Work", amount: 1_000)],
            issuer: InvoiceIssuer(name: "Max Muster", address: Self.creditor, iban: iban, qrrPrefix: prefix)
        )
    }

    @Test("a QR-IBAN gets a QR reference from the digits of the invoice number, behind the bank prefix")
    func qrReferenceFromInvoiceNumber() throws {
        let payload = try SwissQRBuilder.payload(for: invoice(iban: Self.qrIBAN, prefix: "123456")).get()
        #expect(payload.referenceType == .qrReference)
        #expect(payload.reference == QRReferenceTools.makeQRR(from: "2026015", prefix: "123456"))
        #expect(payload.reference.hasPrefix("123456"))
        #expect(QRReferenceTools.isValidQRR(payload.reference))
    }

    @Test("a QR-IBAN uses a QR reference even when the setting asks for a creditor reference")
    func qrIBANAlwaysUsesQRR() throws {
        let payload = try SwissQRBuilder.payload(for: invoice(iban: Self.qrIBAN, mode: .scor)).get()
        #expect(payload.referenceType == .qrReference)
    }

    @Test("an ordinary IBAN gets a creditor reference or none, as set")
    func ibanReferenceModes() throws {
        let none = try SwissQRBuilder.payload(for: invoice(iban: Self.iban, mode: .none)).get()
        #expect(none.referenceType == .noReference)
        #expect(none.reference.isEmpty)
        #expect(none.formattedReference == nil)

        let scor = try SwissQRBuilder.payload(for: invoice(iban: Self.iban, mode: .scor)).get()
        #expect(scor.referenceType == .creditorReference)
        #expect(scor.reference == QRReferenceTools.makeSCOR(from: "RE-2026-015"))
        #expect(QRReferenceTools.isValidSCOR(scor.reference))
    }

    @Test("the message names the invoice in the invoice's language", arguments: [
        ("de", "Rechnung RE-2026-015"), ("en", "Invoice RE-2026-015"),
        ("fr", "Facture RE-2026-015"), ("it", "Fattura RE-2026-015"),
    ])
    func messageLanguage(language: String, message: String) throws {
        let payload = try SwissQRBuilder.payload(for: invoice(iban: Self.iban, language: language)).get()
        #expect(payload.message == message)
    }

    @Test("an incomplete client address leaves the debtor out instead of failing")
    func incompleteClientLeavesDebtorEmpty() throws {
        let nameOnly = SwissAddress(name: "Acme AG")
        let payload = try SwissQRBuilder.payload(for: invoice(iban: Self.iban, client: nameOnly)).get()
        #expect(payload.debtor == nil)
        #expect(Array(lines(payload)[20...26]) == Array(repeating: "", count: 7))
    }

    @Test("the amount is the invoice total")
    func amountIsTotal() throws {
        var draft = invoice(iban: Self.iban)
        draft.lineItems = [InvoiceLineItem(description: "A", quantity: 3, unitPrice: 33.335),
                           InvoiceLineItem(description: "Discount", amount: -10)]
        let payload = try SwissQRBuilder.payload(for: draft).get()
        #expect(payload.amount == draft.total)
        #expect(lines(payload)[18] == SwissFormat.plain(draft.total))
    }

    // MARK: - Errors

    @Test("account problems are named")
    func accountErrors() {
        #expect(SwissQRBuilder.payload(for: invoice(iban: "")) == .failure(.missingIBAN))
        #expect(SwissQRBuilder.payload(for: invoice(iban: "CH4431999123000889013")) == .failure(.invalidIBAN))
        #expect(SwissQRBuilder.payload(for: invoice(iban: "DE89370400440532013000")) == .failure(.ibanNotSwiss))
    }

    @Test("an incomplete or oversized creditor address is named field by field")
    func creditorErrors() {
        var draft = invoice(iban: Self.iban)
        draft.issuer.address = SwissAddress(name: "Max Muster", street: "Musterstrasse")
        #expect(SwissQRBuilder.payload(for: draft) == .failure(.creditorAddressIncomplete([.postalCode, .town])))

        draft.issuer.address = Self.creditor
        draft.issuer.address.name = String(repeating: "N", count: 71)
        #expect(SwissQRBuilder.payload(for: draft) == .failure(.creditorFieldsTooLong([.name])),
                "the creditor must match the account holder, so it is never shortened")
    }

    @Test("a QR-IBAN with an invoice number without digits is a clear error")
    func numberWithoutDigits() {
        #expect(SwissQRBuilder.payload(for: invoice(number: "RE-ABC", iban: Self.qrIBAN))
                == .failure(.invoiceNumberWithoutDigits))
        #expect(SwissQRBuilder.payload(for: invoice(number: "RE-000", iban: Self.qrIBAN))
                == .failure(.invoiceNumberWithoutDigits), "a reference of zeros is not allowed")
        #expect(SwissQRBuilder.payload(for: invoice(number: "---", iban: Self.iban, mode: .scor))
                == .failure(.invoiceNumberWithoutReferenceCharacters))
    }

    @Test("reference prefix and length problems are named")
    func referenceErrors() {
        #expect(SwissQRBuilder.payload(for: invoice(iban: Self.qrIBAN, prefix: "12a4"))
                == .failure(.invalidReferencePrefix))
        #expect(SwissQRBuilder.payload(for: invoice(number: "RE-20261122-1", iban: Self.qrIBAN,
                                                    prefix: String(repeating: "9", count: 20)))
                == .failure(.referenceTooLong))
        #expect(SwissQRBuilder.payload(for: invoice(number: String(repeating: "A", count: 22), iban: Self.iban, mode: .scor))
                == .failure(.referenceTooLong))
    }

    @Test("reference types must match the account")
    func referenceAccountMismatch() {
        #expect(SwissQRBuilder.payload(iban: Self.qrIBAN, creditor: Self.creditor, amount: 1, debtor: nil,
                                       reference: .noReference, message: "") == .failure(.qrIBANRequiresQRReference))
        #expect(SwissQRBuilder.payload(iban: Self.qrIBAN, creditor: Self.creditor, amount: 1, debtor: nil,
                                       reference: .creditor("RF18539007547034"), message: "")
                == .failure(.qrIBANRequiresQRReference))
        #expect(SwissQRBuilder.payload(iban: Self.iban, creditor: Self.creditor, amount: 1, debtor: nil,
                                       reference: .qr("210000000003139471430009017"), message: "")
                == .failure(.qrReferenceRequiresQRIBAN))
        #expect(SwissQRBuilder.payload(iban: Self.qrIBAN, creditor: Self.creditor, amount: 1, debtor: nil,
                                       reference: .qr("210000000003139471430009018"), message: "")
                == .failure(.invalidReference))
    }

    @Test("amounts outside 0.01 to 999 999 999.99 are refused", arguments: [0, -5, 0.004, 1_000_000_000])
    func amountRange(amount: Double) {
        #expect(SwissQRBuilder.payload(iban: Self.iban, creditor: Self.creditor, amount: amount, debtor: nil,
                                       reference: .noReference, message: "") == .failure(.amountOutOfRange))
    }

    @Test("only CHF and EUR, and a QR reference only in CHF")
    func currencies() {
        #expect(SwissQRBuilder.payload(iban: Self.iban, creditor: Self.creditor, amount: 1, currency: "USD",
                                       debtor: nil, reference: .noReference, message: "") == .failure(.unsupportedCurrency))
        #expect((try? SwissQRBuilder.payload(iban: Self.iban, creditor: Self.creditor, amount: 1, currency: "EUR",
                                             debtor: nil, reference: .noReference, message: "").get()) != nil)
        #expect(SwissQRBuilder.payload(iban: Self.qrIBAN, creditor: Self.creditor, amount: 1, currency: "EUR",
                                       debtor: nil, reference: .qr("210000000003139471430009017"), message: "")
                == .failure(.unsupportedCurrency))
    }

    @Test("everything wrong is listed at once, in the order to fix it")
    func problemsList() {
        var draft = invoice(iban: "CH12")
        draft.issuer.address = SwissAddress(name: "Max Muster")
        draft.lineItems = []
        #expect(SwissQRBuilder.problems(for: draft)
                == [.invalidIBAN, .creditorAddressIncomplete([.postalCode, .town]), .amountOutOfRange])
        #expect(SwissQRBuilder.problems(for: invoice(iban: Self.iban)).isEmpty)
    }

    // MARK: - Characters and limits

    @Test("typographic characters become ASCII, other scripts are dropped, permitted letters stay")
    func sanitiser() {
        #expect(SwissQRBuilder.sanitize("Müller’s „Bäckerei“ – Zürich…") == "Müller's \"Bäckerei\" - Zürich...")
        #expect(SwissQRBuilder.sanitize("Ștefan Țepeș, ŁÓDŹ, €") == "Ștefan Țepeș, ŁÓDŹ, €")
        #expect(SwissQRBuilder.sanitize("Grüße 🎉 Привет") == "Grüße", "emoji and Cyrillic are not in the set")
        #expect(SwissQRBuilder.sanitize("Hǎo Dàjiā") == "Hao Dàjiā", "letters outside the set lose their accent")
        #expect(SwissQRBuilder.sanitize("  a\u{00A0}b\tc  ") == "a b c")
        #expect(SwissQRBuilder.sanitize("so\u{00AD}ft") == "soft", "a soft hyphen is invisible")
        for scalar in SwissQRBuilder.sanitize("Ā€ș\u{2603}\u{1F600}x").unicodeScalars {
            #expect(SwissQRBuilder.isPermitted(scalar))
        }
    }

    @Test("a line break inside a field cannot shift the elements after it")
    func lineBreaksInFields() throws {
        var street = Self.debtor
        street.street = "Musterstrasse\nHinterhaus"
        let payload = try SwissQRBuilder.payload(
            iban: Self.iban, creditor: Self.creditor, amount: 10, debtor: street,
            reference: .noReference, message: "Line one\r\nline two"
        ).get()
        let elements = lines(payload)
        #expect(elements.count == 31)
        #expect(elements[22] == "Musterstrasse Hinterhaus")
        #expect(elements[29] == "Line one line two")
    }

    @Test("the message is cut to 140 characters and the debtor to its field lengths")
    func lengthLimits() throws {
        var longDebtor = Self.debtor
        longDebtor.name = String(repeating: "D", count: 90)
        longDebtor.town = String(repeating: "T", count: 50)
        let payload = try SwissQRBuilder.payload(
            iban: Self.iban, creditor: Self.creditor, amount: 10, debtor: longDebtor,
            reference: .noReference, message: String(repeating: "m", count: 200)
        ).get()
        #expect(payload.message.count == 140)
        #expect(payload.debtor?.name.count == 70)
        #expect(payload.debtor?.town.count == 35)
    }

    @Test("a payload over 997 bytes is refused")
    func payloadLimit() {
        let wide = { (count: Int) in String(repeating: "ö", count: count) }
        let creditor = SwissAddress(name: wide(70), street: wide(70), buildingNumber: wide(16),
                                    postalCode: wide(16), town: wide(35))
        let result = SwissQRBuilder.payload(
            iban: Self.iban, creditor: creditor, amount: 10, debtor: creditor,
            reference: .noReference, message: wide(140)
        )
        guard case .failure(.payloadTooLong(let bytes)) = result else {
            Issue.record("expected payloadTooLong, got \(result)")
            return
        }
        #expect(bytes > SwissQRBuilder.maximumPayloadBytes)
    }

    // MARK: - Shared references

    @Test("invoice numbers that differ only in what the reference drops get the same reference")
    func sharedReferences() {
        let numbers = ["RE-1", "AB-1", "RE1", "RE-12", "re-1"]
        #expect(SwissQRBuilder.numbersSharingReference(with: "RE-1", among: numbers, iban: Self.qrIBAN,
                                                       mode: .none, prefix: "") == ["AB-1", "RE1"],
                "a QR reference keeps only the digits; the number itself (in any case) is not a collision")
        #expect(SwissQRBuilder.numbersSharingReference(with: "RE-1", among: numbers, iban: Self.iban,
                                                       mode: .scor, prefix: "") == ["RE1"],
                "a creditor reference keeps letters and digits")
        #expect(SwissQRBuilder.numbersSharingReference(with: "RE-1", among: numbers, iban: Self.iban,
                                                       mode: .none, prefix: "").isEmpty,
                "without a reference nothing can be confused")
    }
}
