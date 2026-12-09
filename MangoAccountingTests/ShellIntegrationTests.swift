//
//  ShellIntegrationTests.swift
//  MangoAccountingTests
//
//  Logic behind the integration fixes of the app shell: the PDF document
//  cache, the Swiss number format of input fields and the letterhead
//  cut-off check.
//

import Foundation
import PDFKit
import Testing
@testable import MangoAccounting

@Suite("PDF document cache")
struct PDFDocumentCacheTests {

    /// A small valid PDF, written by Core Graphics.
    private func pdf(text: String) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 200, height: 200)
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        let context = CGContext(consumer: consumer, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.setFillColor(gray: text.count % 2 == 0 ? 0 : 0.5, alpha: 1)
        context.fill(CGRect(x: 10, y: 10, width: CGFloat(10 * text.count), height: 20))
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    @Test("unchanged data gives the same document, so the viewer keeps its place")
    func sameData() {
        var cache = PDFDocumentCache()
        let data = pdf(text: "a")
        let first = cache.document(for: data)
        let second = cache.document(for: Data(data))
        #expect(first != nil)
        #expect(first === second)
    }

    @Test("changed data gives a new document, so a preview shows the new PDF")
    func changedData() {
        var cache = PDFDocumentCache()
        let first = cache.document(for: pdf(text: "a"))
        let second = cache.document(for: pdf(text: "abc"))
        #expect(second != nil)
        #expect(first !== second)
    }

    @Test("data that is not a PDF gives no document, and the old one returns with the old data")
    func unreadableData() {
        var cache = PDFDocumentCache()
        let data = pdf(text: "a")
        _ = cache.document(for: data)
        #expect(cache.document(for: Data("not a pdf".utf8)) == nil)
        #expect(cache.document(for: data) != nil)
    }
}

@Suite("Swiss number fields")
struct SwissNumberFieldTests {

    @Test("de, frk and en all group with an apostrophe and use a decimal point")
    func swissSeparators() {
        for language in ["de", "frk", "en"] {
            let style = SwissNumberFormatStyle.swissNumber(exactFractionDigits: 2, language: language)
            // The field shows the typographic apostrophe, as every displayed amount does.
            #expect(style.format(9_550.5) == "9\u{2019}550.50", "\(language): \(style.format(9_550.5))")
            #expect(style.format(9_550.5) == SwissFormat.amount(9_550.5))
        }
    }

    @Test("the fraction range limits the decimals")
    func fractionRange() {
        let style = SwissNumberFormatStyle.swissNumber(fractionDigits: 0...1, language: "de")
        #expect(style.format(12.0) == "12")
        #expect(style.format(12.34) == "12.3")
    }

    @Test("a typed number is read with the same separators")
    func parsing() throws {
        let style = SwissNumberFormatStyle.swissNumber(fractionDigits: 0...2, language: "frk")
        #expect(try style.parseStrategy.parse("1’234.50") == 1_234.5)
        #expect(try style.parseStrategy.parse("0.93") == 0.93)
    }

    @Test("a typed number accepts ', ’ and spaces as grouping in en, de and frk")
    func parsingGrouping() throws {
        for language in ["en", "de", "frk"] {
            let style = SwissNumberFormatStyle.swissNumber(fractionDigits: 0...2, language: language)
            for text in ["1'200.50", "1\u{2019}200.50", "1 200.50", "1\u{00A0}200.50", "1\u{202F}200.50", "1200.50"] {
                #expect(try style.parseStrategy.parse(text) == 1_200.5, "\(language): \(text)")
            }
            // Text that is not a number is still rejected.
            #expect(throws: (any Error).self) { try style.parseStrategy.parse("abc") }
        }
    }

    @Test("the text a field shows is read back as the same number")
    func roundTrip() throws {
        for language in ["en", "de", "frk"] {
            let style = SwissNumberFormatStyle.swissNumber(exactFractionDigits: 2, language: language)
            #expect(try style.parseStrategy.parse(style.format(1_234_567.89)) == 1_234_567.89)
        }
    }

    @Test("the other amount parsers accept ', ’ and spaces as grouping")
    func otherParsers() {
        for text in ["1'234.50", "1\u{2019}234.50", "1 234.50"] {
            #expect(PaymentRecording.parseAmount(text) == 1_234.5, "\(text)")
            #expect(ReportAmountParser.parse(text) == 1_234.5, "\(text)")
        }
        #expect(ReportAmountParser.read("1.234") == .ambiguous)
    }

    @Test("a decimal comma is a decimal mark in every field, never a thousands mark", arguments: ["en", "de", "frk"])
    func decimalComma(language: String) throws {
        let amount = SwissNumberFormatStyle.swissNumber(exactFractionDigits: 2, language: language).parseStrategy
        let rate = SwissNumberFormatStyle.swissNumber(fractionDigits: 0...6, language: language).parseStrategy
        let kilometres = SwissNumberFormatStyle.swissNumber(fractionDigits: 0...1, language: language).parseStrategy
        // The system's lenient parser read these as 1250, 9540, 93 and 1.
        #expect(try amount.parse("12,50") == 12.5)
        #expect(try amount.parse("95,40") == 95.4)
        #expect(try rate.parse("0,93") == 0.93)
        #expect(try rate.parse("0.93") == 0.93)
        #expect(try kilometres.parse("1,5") == 1.5)
        // Both marks: the last one is the decimal mark (it read "1.234,50" as 1.234).
        #expect(try amount.parse("1.234,50") == 1_234.5)
        #expect(try amount.parse("1,234.50") == 1_234.5)
        #expect(try amount.parse("−12.50") == -12.5)
        #expect(try amount.parse("1’234’567.89") == 1_234_567.89)
    }

    @Test("text that is not one number is refused, so the field keeps its value", arguments: ["en", "de", "frk"])
    func refusals(language: String) throws {
        let amount = SwissNumberFormatStyle.swissNumber(fractionDigits: 0...2, language: language).parseStrategy
        let rate = SwissNumberFormatStyle.swissNumber(fractionDigits: 0...6, language: language).parseStrategy
        // The system read "1.2.3" as 1.2.
        for text in ["1.2.3", "12,3,4", "1.234,5,6", "12.50abc", "12a", "abc", "CHF 12", "1,5.3", "12’50", "’1234",
                     "1234’", "1’’234", "12 ,50", "--5", "+5", "1e3", "", "  ", ".", "-"] {
            #expect(throws: (any Error).self, "\(language): \(text)") { try amount.parse(text) }
            #expect(throws: (any Error).self, "\(language): \(text)") { try rate.parse(text) }
        }
        // An amount takes two decimals: "12,500" may be meant as twelve thousand.
        #expect(throws: SwissNumberParser.Failure.ambiguous) { try amount.parse("12,500") }
        #expect(throws: SwissNumberParser.Failure.tooManyDecimals) { try amount.parse("0.125") }
        // An exchange rate takes six.
        #expect(try rate.parse("1,234") == 1.234)
    }

    @Test("every amount field refuses one mark before three digits, whatever its decimals", arguments: ["en", "de", "frk"])
    func amountFields(language: String) throws {
        let amounts = [
            // The transaction amount and the rate per kilometre.
            SwissNumberFormatStyle.swissAmount(exactFractionDigits: 2, language: language),
            // The purchase price, the disposal proceeds, the invoice amount.
            SwissNumberFormatStyle.swissAmount(fractionDigits: 0...2, language: language),
            // An invoice's unit price, which takes up to four decimals.
            SwissNumberFormatStyle.swissAmount(fractionDigits: 2...4, language: language),
        ]
        for amount in amounts {
            for text in ["1.500", "12,500", "−1.234"] {
                #expect(throws: SwissNumberParser.Failure.ambiguous, "\(language): \(text)") {
                    try amount.parseStrategy.parse(text)
                }
            }
            #expect(try amount.parseStrategy.parse("1’500") == 1_500)
            #expect(try amount.parseStrategy.parse("1.234,50") == 1_234.5)
            #expect(try amount.parseStrategy.parse("12,50") == 12.5)
        }
        #expect(PaymentRecording.parseAmount("1.500") == nil)
        #expect(ReportAmountParser.read("12,500") == .ambiguous)
        // Rates and quantities read it as the decimal mark.
        #expect(try SwissNumberFormatStyle.swissNumber(fractionDigits: 0...6, language: language).parseStrategy.parse("1.125") == 1.125)
        #expect(try SwissNumberFormatStyle.swissNumber(fractionDigits: 0...3, language: language).parseStrategy.parse("1,500") == 1.5)
        // An amount is shown as before.
        #expect(SwissNumberFormatStyle.swissAmount(exactFractionDigits: 2, language: language).format(9_550.5) == "9\u{2019}550.50")
    }

    @Test("an optional field shows nothing as empty, reads empty text as no value and refuses what the rule refuses",
          arguments: ["en", "de", "frk"])
    func optionalFields(language: String) throws {
        let amount = SwissOptionalNumberFormatStyle.swissOptionalAmount(exactFractionDigits: 2, language: language)
        #expect(amount.format(nil) == "")
        #expect(amount.format(9_550.5) == "9\u{2019}550.50")
        #expect(try amount.parseStrategy.parse("") == nil)
        #expect(try amount.parseStrategy.parse("  ") == nil)
        #expect(try amount.parseStrategy.parse("12,50") == 12.5)
        #expect(try amount.parseStrategy.parse(amount.format(-1_234_567.89)) == -1_234_567.89)
        #expect(throws: SwissNumberParser.Failure.ambiguous) { try amount.parseStrategy.parse("1.500") }
        #expect(throws: SwissNumberParser.Failure.invalid) { try amount.parseStrategy.parse("CHF 12") }
        #expect(throws: SwissNumberParser.Failure.tooManyDecimals) { try amount.parseStrategy.parse("0.125") }

        let kilometres = SwissOptionalNumberFormatStyle.swissOptionalNumber(fractionDigits: 0...1, language: language)
        #expect(kilometres.format(85.5) == "85.5")
        #expect(try kilometres.parseStrategy.parse("1’500") == 1_500)
        #expect(throws: SwissNumberParser.Failure.tooManyDecimals) { try kilometres.parseStrategy.parse("12.25") }
        #expect(throws: SwissNumberParser.Failure.invalid) { try kilometres.parseStrategy.parse("120 km") }
        let rate = SwissOptionalNumberFormatStyle.swissOptionalNumber(fractionDigits: 0...6, language: language)
        #expect(try rate.parseStrategy.parse("0,93") == 0.93)
        #expect(try rate.parseStrategy.parse("1.125") == 1.125)
    }

    @Test("a whole number of days is read by the same rule", arguments: ["en", "de", "frk"])
    func wholeNumbers(language: String) throws {
        // The format of the payment term field (`PaymentTermField`).
        let days = SwissNumberFormatStyle.swissNumber(exactFractionDigits: 0, language: language)
        #expect(days.format(30) == "30")
        #expect(days.format(365) == "365")
        #expect(try days.parseStrategy.parse("30") == 30)
        #expect(try days.parseStrategy.parse(" 45 ") == 45)
        #expect(throws: SwissNumberParser.Failure.tooManyDecimals) { try days.parseStrategy.parse("30,5") }
        #expect(throws: SwissNumberParser.Failure.ambiguous) { try days.parseStrategy.parse("1.500") }
        #expect(throws: SwissNumberParser.Failure.invalid) { try days.parseStrategy.parse("30 days") }
        #expect(throws: SwissNumberParser.Failure.invalid) { try days.parseStrategy.parse("3O") }
    }
}

@Suite("Letterhead cut-off")
struct LetterheadCutOffTests {

    private func draft(firm: String = "", owner: String = "Max Muster", email: String = "", website: String = "",
                       phone: String = "") -> InvoiceDraft {
        var issuer = InvoiceIssuer(name: owner, address: SwissQRBuilderTests.creditor, iban: SwissQRBuilderTests.iban)
        issuer.firmName = firm
        issuer.email = email
        issuer.website = website
        issuer.phone = phone
        return InvoiceDraft(
            number: "RE-20261122", client: SwissQRBuilderTests.debtor,
            lineItems: [InvoiceLineItem(description: "Work", quantity: 1, unitPrice: 100)],
            issuer: issuer
        )
    }

    @Test("an ordinary letterhead is not cut")
    func ordinary() {
        let result = draft(firm: "Muster Fotografie", email: "max@muster.ch", website: "muster.ch", phone: "+41 79 000 00 00")
        #expect(!InvoiceFormCheck.cutTexts(in: result).contains(.letterhead))
        #expect(!InvoiceFormCheck(draft: result, registry: InvoiceNumberRegistry(archived: [], issued: []))
            .warnings.contains(.textCut(.letterhead)))
    }

    @Test("a firm name of more than two lines is cut")
    func longName() {
        let name = String(repeating: "Wolkenkratzer Beratung ", count: 6)
        let result = draft(firm: name)
        #expect(InvoiceFormCheck.cutTexts(in: result).contains(.letterhead))
        #expect(InvoiceFormCheck(draft: result, registry: InvoiceNumberRegistry(archived: [], issued: []))
            .warnings.contains(.textCut(.letterhead)))
    }

    @Test("a name that fits in two lines is not cut")
    func twoLines() {
        let result = draft(firm: "Muster Fotografie und Videoproduktion GmbH")
        #expect(!InvoiceFormCheck.cutTexts(in: result).contains(.letterhead))
    }

    @Test("a contact line wider than its column is cut")
    func longContactLine() {
        let result = draft(email: "vorname.nachname.mit.sehr.langem.namen@sehr-lange-firmenbezeichnung-ohne-leerzeichen.example.ch")
        #expect(InvoiceFormCheck.cutTexts(in: result).contains(.letterhead))
    }

    @Test("a long owner name under the firm name is cut too")
    func longOwner() {
        let result = draft(firm: "Muster", owner: String(repeating: "Maximiliane ", count: 12))
        #expect(InvoiceFormCheck.cutTexts(in: result).contains(.letterhead))
    }

    @Test("the two letterhead columns and their gap fill the content width")
    func columns() {
        let total = InvoiceMetrics.letterheadNameWidth + InvoiceMetrics.letterheadGap + InvoiceMetrics.letterheadDetailsWidth
        #expect(abs(total - InvoiceMetrics.contentWidth) < 0.001)
    }
}
