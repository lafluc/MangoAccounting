//
//  SwissAddressTests.swift
//  MangoAccountingTests
//
//  Splitting the free-text addresses of earlier versions into the structured
//  form the QR-bill needs, and the checks on that form.
//

import Foundation
import Testing
@testable import MangoAccounting

@Suite("SwissAddress parsing")
struct SwissAddressParsingTests {

    @Test("street, number, postal code and town on one line")
    func commaSeparated() {
        let address = SwissAddress(parsingLegacy: "Acme AG", address: "Musterstrasse 12a, 8000 Zürich")
        #expect(address.name == "Acme AG")
        #expect(address.street == "Musterstrasse")
        #expect(address.buildingNumber == "12a")
        #expect(address.postalCode == "8000")
        #expect(address.town == "Zürich")
        #expect(address.countryCode == "CH")
    }

    @Test("street and town on separate lines")
    func newlineSeparated() {
        let address = SwissAddress(parsingLegacy: "Acme AG", address: "Musterstrasse 12a\n8000 Zürich")
        #expect(address.street == "Musterstrasse")
        #expect(address.buildingNumber == "12a")
        #expect(address.postalCode == "8000")
        #expect(address.town == "Zürich")
    }

    @Test("a post-office box stays whole in the street field")
    func postBox() {
        let address = SwissAddress(parsingLegacy: "Muster GmbH", address: "Postfach 123, 3000 Bern")
        #expect(address.street == "Postfach 123")
        #expect(address.buildingNumber == "")
        #expect(address.postalCode == "3000")
        #expect(address.town == "Bern")
    }

    @Test("a French street name with the number at the end")
    func frenchStreet() {
        let address = SwissAddress(parsingLegacy: "Client SA", address: "Route de Lausanne 5, 1203 Genève")
        #expect(address.street == "Route de Lausanne")
        #expect(address.buildingNumber == "5")
        #expect(address.postalCode == "1203")
        #expect(address.town == "Genève")
    }

    @Test("only a postal code and town")
    func townOnly() {
        let address = SwissAddress(parsingLegacy: "Stadt Zürich", address: "8001 Zürich")
        #expect(address.street == "")
        #expect(address.buildingNumber == "")
        #expect(address.postalCode == "8001")
        #expect(address.town == "Zürich")
        #expect(address.addressLines == ["8001 Zürich"])
    }

    @Test("a number written before the street, or after it behind a comma")
    func numberFirst() {
        let before = SwissAddress(parsingLegacy: "x", address: "5, rue du Rhône\n1204 Genève")
        #expect(before.street == "rue du Rhône")
        #expect(before.buildingNumber == "5")

        let spaced = SwissAddress(parsingLegacy: "x", address: "5 rue du Rhône, 1204 Genève")
        #expect(spaced.street == "rue du Rhône")
        #expect(spaced.buildingNumber == "5")

        let after = SwissAddress(parsingLegacy: "x", address: "rue du Rhône, 5, 1204 Genève")
        #expect(after.street == "rue du Rhône")
        #expect(after.buildingNumber == "5")
        #expect(after.postalCode == "1204")
    }

    @Test("street and town on one line without a separator")
    func noSeparator() {
        let address = SwissAddress(parsingLegacy: "x", address: "Bahnhofstrasse 1 8001 Zürich")
        #expect(address.street == "Bahnhofstrasse")
        #expect(address.buildingNumber == "1")
        #expect(address.postalCode == "8001")
        #expect(address.town == "Zürich")
    }

    @Test("country prefixes and Liechtenstein postal codes set the country")
    func countries() {
        #expect(SwissAddress(parsingLegacy: "x", address: "Städtle 1, FL-9490 Vaduz").countryCode == "LI")
        #expect(SwissAddress(parsingLegacy: "x", address: "Städtle 1, 9490 Vaduz").countryCode == "LI")
        #expect(SwissAddress(parsingLegacy: "x", address: "Hauptstr. 3, D-78462 Konstanz").countryCode == "DE")
        let trailing = SwissAddress(parsingLegacy: "x", address: "Hauptstr. 3\n78462 Konstanz\nDeutschland")
        #expect(trailing.countryCode == "DE")
        #expect(trailing.town == "Konstanz")
        #expect(SwissAddress(parsingLegacy: "x", address: "Bahnhofstr. 1, CH-8001 Zürich").countryCode == "CH")
    }

    @Test("a repeated name or a UID line in the address text is ignored")
    func extraLines() {
        let address = SwissAddress(
            parsingLegacy: "Luc Muster",
            address: "Luc Muster\nUID: CHE-123.456.788\nMusterweg 2\n8000 Zürich"
        )
        #expect(address.street == "Musterweg")
        #expect(address.buildingNumber == "2")
        #expect(address.postalCode == "8000")
        #expect(address.town == "Zürich")
    }

    @Test("ranges and suffixes in house numbers")
    func houseNumbers() {
        #expect(SwissAddress.splitStreet("Hauptstrasse 3-5") == ("Hauptstrasse", "3-5"))
        #expect(SwissAddress.splitStreet("Im Grund 7 b") == ("Im Grund", "7 b"))
        #expect(SwissAddress.splitStreet("Bahnhofplatz") == ("Bahnhofplatz", ""))
    }

    @Test("empty text gives an empty address with the default country")
    func emptyText() {
        let address = SwissAddress(parsingLegacy: "", address: "  ")
        #expect(address.isEmpty)
        #expect(address.countryCode == "CH")
        #expect(address.addressLines.isEmpty)
    }

    @Test("a post box between street and town gives way to the street", arguments: [
        ("Hauptstrasse 10, Postfach, 8000 Zürich", "Hauptstrasse", "10", "8000", "Zürich"),
        ("Avenue de la Gare 10, CP 123, 1001 Lausanne", "Avenue de la Gare", "10", "1001", "Lausanne"),
        ("Bahnhofplatz 2\nPostfach 77\n3001 Bern", "Bahnhofplatz", "2", "3001", "Bern"),
    ])
    func postBoxAfterStreet(text: String, street: String, number: String, code: String, town: String) {
        let address = SwissAddress(parsingLegacy: "Muster AG", address: text)
        #expect(address.street == street)
        #expect(address.buildingNumber == number)
        #expect(address.postalCode == code)
        #expect(address.town == town)
    }

    @Test("what the parse drops from a free-text address is reported")
    func droppedParts() {
        let text = "z.Hd. Frau Muster\nBahnhofstrasse 1\n8001 Zürich"
        let address = SwissAddress(parsingLegacy: "Acme AG", address: text)
        #expect(address.street == "Bahnhofstrasse")
        #expect(address.partsNotRepresented(inLegacy: text) == ["z.Hd. Frau Muster"])

        let postBox = "Hauptstrasse 10, Postfach, 8000 Zürich"
        #expect(SwissAddress(parsingLegacy: "", address: postBox).partsNotRepresented(inLegacy: postBox) == ["Postfach"])

        // Nothing lost: a repeated name, a country prefix or name, a split house number.
        for complete in ["Acme AG\nMusterstrasse 12a\n8000 Zürich", "Musterstrasse 12a, CH-8000 Zürich, Schweiz",
                         "rue du Rhône, 5, 1204 Genève", "Musterstrasse 12a 8000 Zürich", "D-78462 Konstanz"] {
            let parsed = SwissAddress(parsingLegacy: "Acme AG", address: complete)
            #expect(parsed.partsNotRepresented(inLegacy: complete).isEmpty, "\(complete)")
        }
    }
}

@Suite("SwissAddress for the QR-bill")
struct SwissAddressQRTests {

    @Test("name, postal code, town and country are required")
    func requiredFields() {
        var address = SwissAddress()
        #expect(address.missingFieldsForQR == [.name, .postalCode, .town])
        #expect(!address.isCompleteForQR)

        address = SwissAddress(name: "Acme AG", postalCode: "8000", town: "Zürich")
        #expect(address.missingFieldsForQR.isEmpty, "street and number are optional")
        #expect(address.isCompleteForQR)

        address.countryCode = "Schweiz"
        #expect(address.missingFieldsForQR == [.countryCode], "a two-letter code is needed")
    }

    @Test("lengths are limited per field")
    func lengths() {
        #expect(SwissAddress.Field.name.maxLength == 70)
        #expect(SwissAddress.Field.street.maxLength == 70)
        #expect(SwissAddress.Field.buildingNumber.maxLength == 16)
        #expect(SwissAddress.Field.postalCode.maxLength == 16)
        #expect(SwissAddress.Field.town.maxLength == 35)
        #expect(SwissAddress.Field.countryCode.maxLength == 2)

        let address = SwissAddress(name: "Acme", postalCode: "8000", town: String(repeating: "x", count: 36))
        #expect(address.fieldsTooLongForQR == [.town])
        #expect(!address.isCompleteForQR)
    }

    @Test("printed lines, with a country prefix outside Switzerland")
    func lines() {
        let swiss = SwissAddress(name: "A", street: "Musterstrasse", buildingNumber: "12a", postalCode: "8000", town: "Zürich")
        #expect(swiss.addressLines == ["Musterstrasse 12a", "8000 Zürich"])
        let liechtenstein = SwissAddress(name: "B", street: "Städtle", buildingNumber: "1",
                                         postalCode: "9490", town: "Vaduz", countryCode: "LI")
        #expect(liechtenstein.addressLines == ["Städtle 1", "LI-9490 Vaduz"])
    }

    @Test("survives a JSON round trip")
    func codable() throws {
        let address = SwissAddress(name: "A", street: "S", buildingNumber: "1", postalCode: "8000", town: "Z", countryCode: "CH")
        let restored = try JSONDecoder().decode(SwissAddress.self, from: try JSONEncoder().encode(address))
        #expect(restored == address)
    }
}
