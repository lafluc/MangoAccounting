// SwissNumberParser.swift
//
// The one rule by which every number field reads typed text: amounts, exchange
// rates, kilometres, purchase prices, disposal proceeds, depreciation rates,
// invoice quantities and unit prices, the invoice amount, payment terms,
// payments, year-end lists and the amounts in Settings.

import Foundation

/// Reads a number as it is typed in Switzerland, strictly.
///
/// Accepted: an optional sign ("-" or the minus sign "−"), digits, grouping
/// marks between digits, and at most one decimal mark.
/// - The grouping marks are the apostrophes (', ’, ‘) and the spaces (normal,
///   no-break, narrow no-break). Each one stands between two digits, before
///   the decimal mark, and the groups after the first have three digits.
/// - A lone "." or "," is the decimal mark: "12,50" is 12.5, "0.93", "1,5".
///   It may also start or end the number: ".5" is 0.5 and "12." is 12.
/// - When both "." and "," occur, the last one is the decimal mark and the
///   other one groups thousands in groups of three: "1.234,50" and "1,234.50"
///   are 1234.5. One of them several times, and the other not at all, groups
///   thousands: "1.234.567".
/// - A field takes no more decimals than it shows (`maxFractionDigits`):
///   "12.345" in a field with two decimals is refused, not rounded.
/// - A lone mark before exactly three digits, after one to three digits that
///   do not start with 0 ("1.500", "12,500"), may be meant to group
///   thousands. It is refused as ambiguous in every amount of money
///   (`isAmount`), whatever decimals the field takes, and in every other
///   field that takes fewer than three decimals (kilometres, days). Only a
///   rate or a quantity that takes three or more decimals reads it as the
///   decimal mark: an exchange rate "1.125". "0.125" and "1.1250" are never
///   ambiguous.
///
/// Anything else is refused: letters, a currency code, two decimal marks,
/// misplaced groups ("1.2.3", "12,3,4"), grouping marks at the start or end.
/// A number field (`SwissNumberField`) then keeps the text, gives its value
/// back the number it had before the typing, and reports the refusal, so the
/// form does not save.
enum SwissNumberParser {

    enum Failure: Error, Equatable {
        /// Nothing but spaces.
        case empty
        /// Not a number: letters, signs or marks in the wrong place.
        case invalid
        /// More decimals than the field takes.
        case tooManyDecimals
        /// One "." or "," before exactly three digits in an amount, or in a
        /// field that takes fewer decimals: "1.234" or "12,500" may be meant
        /// as thousands.
        case ambiguous
    }

    static let minusSigns: Set<Character> = ["-", "\u{2212}"]
    static let groupingMarks: Set<Character> = ["'", "\u{2019}", "\u{2018}", " ", "\u{00A0}", "\u{202F}"]

    /// The number `text` stands for.
    ///
    /// - Parameters:
    ///   - maxFractionDigits: The most decimals the field takes; nil for no
    ///     limit.
    ///   - isAmount: The field holds an amount of money, so a lone mark
    ///     before exactly three digits is ambiguous even where the field
    ///     takes three or more decimals (an invoice's unit price).
    /// - Throws: `Failure`.
    static func parse(_ text: String, maxFractionDigits: Int? = nil, isAmount: Bool = false) throws -> Double {
        var body = Array(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !body.isEmpty else { throw Failure.empty }
        var isNegative = false
        if let first = body.first, minusSigns.contains(first) {
            isNegative = true
            body.removeFirst()
        }
        guard !body.isEmpty,
              body.allSatisfy({ isDigit($0) || groupingMarks.contains($0) || $0 == "." || $0 == "," })
        else { throw Failure.invalid }

        // Which of "." and "," is the decimal mark, and which groups thousands.
        let separators = body.filter { $0 == "." || $0 == "," }
        var decimalMark: Character?
        var thousandsMark: Character?
        if let last = separators.last {
            let other: Character = last == "." ? "," : "."
            let lastCount = separators.filter { $0 == last }.count
            if separators.contains(other) {
                guard lastCount == 1 else { throw Failure.invalid }
                decimalMark = last
                thousandsMark = other
            } else if lastCount == 1 {
                decimalMark = last
            } else {
                thousandsMark = last
            }
        }

        let markIndex = decimalMark.flatMap { mark in body.firstIndex(of: mark) }
        let integerPart = Array(body[..<(markIndex ?? body.endIndex)])
        let fraction = markIndex.map { Array(body[body.index(after: $0)...]) } ?? []
        guard fraction.allSatisfy(isDigit) else { throw Failure.invalid }

        let digits = try ungrouped(integerPart, thousandsMark: thousandsMark)
        guard !(digits.isEmpty && fraction.isEmpty) else { throw Failure.invalid }

        let couldBeThousands = fraction.count == 3 && thousandsMark == nil
            && !integerPart.contains(where: groupingMarks.contains)
            && (1...3).contains(digits.count) && digits.first != "0"
        if couldBeThousands, isAmount || (maxFractionDigits ?? .max) < 3 { throw Failure.ambiguous }
        if let maxFractionDigits, fraction.count > maxFractionDigits { throw Failure.tooManyDecimals }

        let normalised = (isNegative ? "-" : "") + (digits.isEmpty ? "0" : String(digits))
            + (fraction.isEmpty ? "" : "." + String(fraction))
        guard let value = Double(normalised), value.isFinite else { throw Failure.invalid }
        return value == 0 ? 0 : value
    }

    /// The digits of the part before the decimal mark, without its grouping
    /// marks; throws unless every mark stands between digits and every group
    /// after the first has three digits.
    private static func ungrouped(_ part: [Character], thousandsMark: Character?) throws -> [Character] {
        let marks = groupingMarks.union(thousandsMark.map { [$0] } ?? [])
        var groups: [[Character]] = [[]]
        var kinds: Set<Character> = []
        for character in part {
            if marks.contains(character) {
                kinds.insert(character == thousandsMark ? character : "'")
                groups.append([])
            } else {
                groups[groups.count - 1].append(character)
            }
        }
        guard groups.count > 1 else { return part }
        // One kind of grouping per number: "1’234.567,50" is not a number.
        guard kinds.count == 1,
              let first = groups.first, (1...3).contains(first.count),
              groups.dropFirst().allSatisfy({ $0.count == 3 })
        else { throw Failure.invalid }
        return groups.flatMap { $0 }
    }

    private static func isDigit(_ character: Character) -> Bool {
        character.isASCII && character.isNumber
    }
}
