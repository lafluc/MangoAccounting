//
//  SwissIdentifierTests.swift
//  MangoAccountingTests
//
//  IBAN, UID and QR-bill reference checks. The IBANs, QR references and
//  creditor references are the examples printed in the SIX Implementation
//  Guidelines for the QR-bill v2.4 (Annex A and Annex B).
//

import Foundation
import Testing
@testable import MangoAccounting

@Suite("IBAN")
struct IBANToolsTests {

    @Test("the IBANs of the SIX examples are valid", arguments: [
        "CH4431999123000889012",   // QR-IBAN, Annex A example 2
        "CH6431961000004421557",   // QR-IBAN, Annex A example 1
        "CH5204835012345671000",   // IBAN, Annex A example 3
        "CH5800791123000889012",   // IBAN, Annex A examples 4–6
    ])
    func sixExamplesAreValid(iban: String) {
        #expect(IBANTools.isValid(iban))
        #expect(IBANTools.isSwissOrLiechtenstein(iban))
    }

    @Test("QR-IBANs are recognised by their institution id 30000–31999")
    func qrIBANDetection() {
        #expect(IBANTools.isQRIBAN("CH4431999123000889012"))
        #expect(IBANTools.isQRIBAN("CH64 3196 1000 0044 2155 7"))
        #expect(!IBANTools.isQRIBAN("CH5204835012345671000"))
        #expect(!IBANTools.isQRIBAN("CH5800791123000889012"))
        #expect(IBANTools.institutionID("CH5800791123000889012") == 791)
        #expect(!IBANTools.isQRIBAN("DE89370400440532013000"))
    }

    @Test("spaces and lower case are tolerated, a wrong check digit is not")
    func normalisationAndCheckDigits() {
        #expect(IBANTools.normalize(" ch93 0076 2011 6238 5295 7 ") == "CH9300762011623852957")
        #expect(IBANTools.isValid("ch93 0076 2011 6238 5295 7"))
        #expect(!IBANTools.isValid("CH9300762011623852958"), "last digit changed")
        #expect(!IBANTools.isValid("CH930076201162385295"), "one character short for CH")
        #expect(!IBANTools.isValid(""))
        #expect(!IBANTools.isValid("CH93-0076-2011"))
    }

    @Test("IBANs of other countries are checked with their own length")
    func foreignIBANs() {
        #expect(IBANTools.isValid("DE89370400440532013000"))
        #expect(IBANTools.isValid("GB82WEST12345698765432"))
        #expect(!IBANTools.isValid("DE8937040044053201300"), "German IBANs have 22 characters")
        #expect(!IBANTools.isSwissOrLiechtenstein("DE89370400440532013000"))
    }

    @Test("formatted in blocks of four")
    func formatting() {
        #expect(IBANTools.formatted("CH4431999123000889012") == "CH44 3199 9123 0008 8901 2")
    }
}

@Suite("UID")
struct UIDToolsTests {

    @Test("written forms of a UID are recognised")
    func parsing() {
        #expect(UIDTools.digits(from: "CHE-123.456.788") == "123456788")
        #expect(UIDTools.digits(from: "CHE123456788") == "123456788")
        #expect(UIDTools.digits(from: "che 123 456 788 MWST") == "123456788")
        #expect(UIDTools.digits(from: "CHE-123.456.788 TVA") == "123456788")
        #expect(UIDTools.digits(from: "CHE-123.456.788 IVA") == "123456788")
        // Firms in both registers, as printed on letterheads.
        #expect(UIDTools.digits(from: "CHE-123.456.788 HR/MWST") == "123456788")
        #expect(UIDTools.digits(from: "CHE-123.456.788 RC/TVA") == "123456788")
        #expect(UIDTools.digits(from: "CHE-123.456.788 HR") == "123456788")
        #expect(UIDTools.isValid("CHE-123.456.788 HR/MWST"))
        #expect(UIDTools.digits(from: "CHE-123.456.788 CHR") == nil, "only whole tokens are suffixes")
        #expect(UIDTools.digits(from: "CHE-123.456") == nil)
        #expect(UIDTools.digits(from: "CHE-123.456.78A") == nil)
        #expect(UIDTools.digits(from: "") == nil)
    }

    @Test("the mod-11 check digit is validated")
    func checkDigit() {
        // 1·5+2·4+3·3+4·2+5·7+6·6+7·5+8·4 = 168; 168 mod 11 = 3; 11 − 3 = 8.
        #expect(UIDTools.checkDigit(forFirstEight: "12345678") == 8)
        #expect(UIDTools.isValid("CHE-123.456.788"))
        #expect(!UIDTools.isValid("CHE-123.456.789"), "the common placeholder has a wrong check digit")
        // Schweizerische Bundesbahnen SBB, from the public UID register.
        #expect(UIDTools.isValid("CHE-102.909.703"))
        // A remainder of 0 gives 11, which becomes check digit 0.
        #expect(UIDTools.checkDigit(forFirstEight: "10000007") == 0)
        #expect(UIDTools.isValid("CHE-100.000.070"))
        // A remainder of 1 gives 10, which no valid UID has.
        #expect(UIDTools.checkDigit(forFirstEight: "10000016") == nil)
        #expect(!UIDTools.isValid("CHE-100.000.160"))
    }

    @Test("formatted with the VAT suffix of the invoice language")
    func formatting() {
        #expect(UIDTools.formatted("che123456788") == "CHE-123.456.788")
        #expect(UIDTools.vatFormatted("CHE123456788", language: "de") == "CHE-123.456.788 MWST")
        #expect(UIDTools.vatFormatted("CHE123456788", language: "en") == "CHE-123.456.788 MWST")
        #expect(UIDTools.vatFormatted("CHE123456788", language: "fr") == "CHE-123.456.788 TVA")
        #expect(UIDTools.vatFormatted("CHE123456788", language: "it") == "CHE-123.456.788 IVA")
        #expect(UIDTools.formatted("not a uid") == nil)
    }
}

@Suite("QR-bill references")
struct QRReferenceToolsTests {

    @Test("the modulo-10-recursive check digit of the Annex B example is 7")
    func annexBExample() {
        #expect(QRReferenceTools.qrrCheckDigit("21000000000313947143000901") == 7)
        #expect(QRReferenceTools.isValidQRR("210000000003139471430009017"))
        #expect(QRReferenceTools.isValidQRR("21 00000 00003 13947 14300 09017"))
    }

    @Test("the QR reference of Annex A example 1 is valid")
    func annexAExample() {
        #expect(QRReferenceTools.isValidQRR("000008207791225857421286694"))
        #expect(!QRReferenceTools.isValidQRR("000008207791225857421286695"), "wrong check digit")
        #expect(!QRReferenceTools.isValidQRR("00000820779122585742128669"), "26 digits only")
        #expect(!QRReferenceTools.isValidQRR(String(repeating: "0", count: 27)), "all zeros")
    }

    @Test("a QR reference is built from the digits of the invoice number")
    func makeQRR() throws {
        let reference = try #require(QRReferenceTools.makeQRR(from: "RE-2026-001"))
        #expect(reference.count == 27)
        #expect(reference.hasPrefix("0000000000000000000"))
        #expect(reference.dropLast().hasSuffix("2026001"))
        #expect(QRReferenceTools.isValidQRR(reference))

        let withPrefix = try #require(QRReferenceTools.makeQRR(from: "42", prefix: "123456"))
        #expect(withPrefix.hasPrefix("123456"))
        #expect(withPrefix.dropLast().hasSuffix("42"))
        #expect(QRReferenceTools.isValidQRR(withPrefix))

        // Rebuilding the Annex B example from its parts.
        #expect(QRReferenceTools.makeQRR(from: "313947143000901", prefix: "21000000000")
                == "210000000003139471430009017")
    }

    @Test("no QR reference without a usable number")
    func makeQRRRejects() {
        #expect(QRReferenceTools.makeQRR(from: "RE-ABC") == nil, "no digits")
        #expect(QRReferenceTools.makeQRR(from: "000") == nil, "all zeros")
        #expect(QRReferenceTools.makeQRR(from: String(repeating: "9", count: 27)) == nil, "too long")
        #expect(QRReferenceTools.makeQRR(from: "1", prefix: "12AB") == nil, "prefix must be digits")
    }

    @Test("the creditor reference of the SIX examples 4 and 5 is valid", arguments: [
        "RF18539007547034", "RF18 5390 0754 7034", "rf18 5390 0754 7034",
    ])
    func scorExamples(reference: String) {
        #expect(QRReferenceTools.isValidSCOR(reference))
    }

    /// Annex A example 3 (v2.3 and v2.4) prints "RF720191230100405JSH0438". Its
    /// check digits do not verify under ISO 7064 mod 97-10 — checked with an
    /// independent implementation too; the same algorithm accepts the letter
    /// IBAN GB82WEST12345698765432 above. For that body the check digits are 24.
    @Test("the creditor reference printed in SIX example 3 does not verify")
    func scorExampleThree() {
        #expect(!QRReferenceTools.isValidSCOR("RF720191230100405JSH0438"))
        #expect(QRReferenceTools.makeSCOR(from: "0191230100405JSH0438") == "RF240191230100405JSH0438")
        #expect(QRReferenceTools.isValidSCOR("RF240191230100405JSH0438"))
    }

    @Test("a creditor reference is built from an invoice number")
    func makeSCOR() throws {
        #expect(QRReferenceTools.makeSCOR(from: "539007547034") == "RF18539007547034")

        let fromInvoice = try #require(QRReferenceTools.makeSCOR(from: "re-2026/001"))
        #expect(fromInvoice.hasPrefix("RF"))
        #expect(fromInvoice.hasSuffix("RE2026001"))
        #expect(QRReferenceTools.isValidSCOR(fromInvoice))

        #expect(QRReferenceTools.makeSCOR(from: "---") == nil)
        #expect(QRReferenceTools.makeSCOR(from: String(repeating: "A", count: 22)) == nil, "over 21 characters")
        #expect(!QRReferenceTools.isValidSCOR("RF19539007547034"), "wrong check digits")
        #expect(!QRReferenceTools.isValidSCOR("XX18539007547034"))
    }

    @Test("references are printed in the grouping the guidelines prescribe")
    func formatting() {
        #expect(QRReferenceTools.formattedQRR("210000000003139471430009017") == "21 00000 00003 13947 14300 09017")
        #expect(QRReferenceTools.formattedSCOR("RF18539007547034") == "RF18 5390 0754 7034")
        #expect(QRReferenceTools.formattedSCOR("RF720191230100405JSH0438") == "RF72 0191 2301 0040 5JSH 0438")
    }
}
