//
//  SwissNumberParserTests.swift
//  MangoAccountingTests
//
//  The one rule by which every number field reads typed text.
//

import Testing
@testable import MangoAccounting

@Suite("Typed numbers")
struct SwissNumberParserTests {

    @Test("a lone point or comma is the decimal mark, also at the start or the end", arguments: [
        ("12,50", 12.5), ("12.50", 12.5), ("0,93", 0.93), ("0.93", 0.93), ("1,5", 1.5), ("95,40", 95.4),
        ("12.", 12.0), ("12,", 12.0), (",5", 0.5), (".5", 0.5), ("-.5", -0.5), ("1234", 1_234.0), ("0", 0.0),
    ])
    func loneMark(text: String, expected: Double) throws {
        #expect(try SwissNumberParser.parse(text) == expected)
    }

    @Test("with both marks the last one is the decimal mark and the other groups thousands", arguments: [
        ("1.234,50", 1_234.5), ("1,234.50", 1_234.5), ("12.345.678,9", 12_345_678.9), ("1,234,567.25", 1_234_567.25),
    ])
    func bothMarks(text: String, expected: Double) throws {
        #expect(try SwissNumberParser.parse(text) == expected)
    }

    @Test("one mark several times groups thousands", arguments: [
        ("1.234.567", 1_234_567.0), ("1,234,567", 1_234_567.0),
    ])
    func repeatedMark(text: String, expected: Double) throws {
        #expect(try SwissNumberParser.parse(text) == expected)
    }

    @Test("apostrophes and spaces group thousands between digits", arguments: [
        ("1'234.50", 1_234.5), ("1\u{2019}234.50", 1_234.5), ("1\u{2018}234.50", 1_234.5), ("1 234,50", 1_234.5),
        ("1\u{00A0}234.50", 1_234.5), ("1\u{202F}234.50", 1_234.5), ("1’234’567", 1_234_567.0), ("  42  ", 42.0),
    ])
    func groupingMarks(text: String, expected: Double) throws {
        #expect(try SwissNumberParser.parse(text) == expected)
    }

    @Test("a sign is a hyphen or the minus sign", arguments: [
        ("-12.50", -12.5), ("\u{2212}12,50", -12.5), ("-1’234.5", -1_234.5), ("-0", 0.0),
    ])
    func signs(text: String, expected: Double) throws {
        #expect(try SwissNumberParser.parse(text) == expected)
    }

    @Test("anything else is refused", arguments: [
        // Letters and trailing junk.
        "abc", "12a", "12.50 CHF", "CHF 12.50", "1e3", "inf", "nan", "12.-",
        // Two decimal marks, misplaced groups.
        "1.2.3", "12,3,4", "1.234,5,6", "1,5.3", "12.500.50", "1.5,234",
        // Grouping marks not between digits, or groups not of three.
        "’1234", "1234’", "1’’234", "12’50", "1’2345", "1 234 5", "12 ,50", "1’234.5’0", "1’234.567,50",
        // Signs.
        "--5", "+5", "5-", "- 5",
        // No digits.
        ".", ",", "-", "’",
    ])
    func refused(text: String) {
        #expect(throws: SwissNumberParser.Failure.self, "\(text)") { try SwissNumberParser.parse(text) }
    }

    @Test("a currency or a unit beside the number is not a number, whatever decimals the field takes")
    func unitsAndCurrencies() {
        for text in ["CHF 12", "12 CHF", "120 km", "30 days", "3O"] {
            for maxFractionDigits in [0, 1, 2, 6] {
                #expect(throws: SwissNumberParser.Failure.invalid, "\(text), \(maxFractionDigits) decimals") {
                    try SwissNumberParser.parse(text, maxFractionDigits: maxFractionDigits)
                }
            }
            #expect(throws: SwissNumberParser.Failure.invalid, "\(text) in an amount") {
                try SwissNumberParser.parse(text, maxFractionDigits: 2, isAmount: true)
            }
        }
    }

    @Test("an empty text is reported as empty")
    func empty() {
        #expect(throws: SwissNumberParser.Failure.empty) { try SwissNumberParser.parse("") }
        #expect(throws: SwissNumberParser.Failure.empty) { try SwissNumberParser.parse("  \n") }
    }

    @Test("a field takes no more decimals than it shows")
    func decimalsOfTheField() throws {
        #expect(try SwissNumberParser.parse("12.5", maxFractionDigits: 2) == 12.5)
        #expect(try SwissNumberParser.parse("1.084", maxFractionDigits: 6) == 1.084)
        #expect(throws: SwissNumberParser.Failure.tooManyDecimals) { try SwissNumberParser.parse("12.3456", maxFractionDigits: 2) }
        #expect(throws: SwissNumberParser.Failure.tooManyDecimals) { try SwissNumberParser.parse("0.125", maxFractionDigits: 2) }
        #expect(throws: SwissNumberParser.Failure.tooManyDecimals) { try SwissNumberParser.parse("1’234.567", maxFractionDigits: 2) }
        #expect(throws: SwissNumberParser.Failure.tooManyDecimals) { try SwissNumberParser.parse("12.5", maxFractionDigits: 0) }
        // Kilometres take one decimal.
        #expect(throws: SwissNumberParser.Failure.tooManyDecimals) { try SwissNumberParser.parse("12.25", maxFractionDigits: 1) }
        #expect(try SwissNumberParser.parse("1’500", maxFractionDigits: 1) == 1_500)
        // Thousands or decimals? Refused, never read as 12.5 or 1.23.
        #expect(throws: SwissNumberParser.Failure.ambiguous) { try SwissNumberParser.parse("12,500", maxFractionDigits: 2) }
        #expect(throws: SwissNumberParser.Failure.ambiguous) { try SwissNumberParser.parse("12.345", maxFractionDigits: 2) }
        #expect(throws: SwissNumberParser.Failure.ambiguous) { try SwissNumberParser.parse("-1.234", maxFractionDigits: 2) }
        #expect(throws: SwissNumberParser.Failure.ambiguous) { try SwissNumberParser.parse("1.500", maxFractionDigits: 1) }
        #expect(throws: SwissNumberParser.Failure.ambiguous) { try SwissNumberParser.parse("1.500", maxFractionDigits: 0) }
    }

    @Test("in an amount, one mark before exactly three digits is ambiguous whatever decimals the field takes")
    func amounts() throws {
        // Amount fields take two decimals, an invoice's unit price four.
        for maxFractionDigits in [2, 4] {
            for text in ["1.500", "12,500", "123.456", "-1.234", "\u{2212}12,500"] {
                #expect(throws: SwissNumberParser.Failure.ambiguous, "\(text), \(maxFractionDigits) decimals") {
                    try SwissNumberParser.parse(text, maxFractionDigits: maxFractionDigits, isAmount: true)
                }
            }
        }
        // Never ambiguous: a zero before the mark, a fourth decimal, more than
        // three digits before it, grouped thousands, or both marks.
        #expect(try SwissNumberParser.parse("0.125", maxFractionDigits: 4, isAmount: true) == 0.125)
        #expect(try SwissNumberParser.parse("1.1250", maxFractionDigits: 4, isAmount: true) == 1.125)
        #expect(try SwissNumberParser.parse("1234.567", maxFractionDigits: 4, isAmount: true) == 1_234.567)
        #expect(try SwissNumberParser.parse("1’234.567", maxFractionDigits: 4, isAmount: true) == 1_234.567)
        #expect(try SwissNumberParser.parse("1.234,567", maxFractionDigits: 4, isAmount: true) == 1_234.567)
        #expect(try SwissNumberParser.parse("1.234.567", maxFractionDigits: 4, isAmount: true) == 1_234_567)
        #expect(try SwissNumberParser.parse("12,50", maxFractionDigits: 4, isAmount: true) == 12.5)
        // A rate or a quantity that takes three decimals reads it as the decimal mark.
        #expect(try SwissNumberParser.parse("1.125", maxFractionDigits: 6) == 1.125)
        #expect(try SwissNumberParser.parse("1,500", maxFractionDigits: 3) == 1.5)
        #expect(try SwissNumberParser.parse("1.500") == 1.5)
    }
}
