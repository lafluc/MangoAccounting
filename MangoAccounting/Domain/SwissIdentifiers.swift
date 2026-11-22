// SwissIdentifiers.swift
//
// Validation and formatting of IBANs, Swiss enterprise numbers (UID) and
// QR-bill payment references. Pure functions; unit-tested against the examples
// in the SIX Implementation Guidelines for the QR-bill (v2.4, Annex A and B).

import Foundation

// MARK: - IBAN

enum IBANTools {

    /// IBAN lengths per country (ISO 13616 registry) for the countries a Swiss
    /// business is likely to meet. Countries not listed are checked against the
    /// general bounds of 15 to 34 characters only.
    static let lengthByCountry: [String: Int] = [
        "AD": 24, "AE": 23, "AL": 28, "AT": 20, "BA": 20, "BE": 16, "BG": 22,
        "BH": 22, "BR": 29, "CH": 21, "CY": 28, "CZ": 24, "DE": 22, "DK": 18,
        "EE": 20, "ES": 24, "FI": 18, "FO": 18, "FR": 27, "GB": 22, "GI": 23,
        "GL": 18, "GR": 27, "HR": 21, "HU": 28, "IE": 22, "IL": 23, "IS": 26,
        "IT": 27, "LI": 21, "LT": 20, "LU": 20, "LV": 21, "MC": 27, "MD": 24,
        "ME": 22, "MK": 19, "MT": 31, "NL": 18, "NO": 15, "PL": 28, "PT": 25,
        "RO": 24, "RS": 22, "SA": 24, "SE": 24, "SI": 19, "SK": 24, "SM": 27,
        "TR": 26, "UA": 29, "VA": 22, "XK": 20,
    ]

    /// Uppercase without spaces: "ch93 0076 2011 6238 5295 7" → "CH9300762011623852957".
    static func normalize(_ iban: String) -> String {
        iban.uppercased().filter { !$0.isWhitespace }
    }

    /// ISO 7064 mod 97-10 check plus the length for the country.
    static func isValid(_ iban: String) -> Bool {
        let value = normalize(iban)
        guard value.count >= 15, value.count <= 34,
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
        else { return false }

        let country = String(value.prefix(2))
        guard country.allSatisfy(\.isLetter),
              value.dropFirst(2).prefix(2).allSatisfy(\.isNumber)
        else { return false }
        if let expected = lengthByCountry[country], value.count != expected { return false }

        let rearranged = value.dropFirst(4) + value.prefix(4)
        return mod97(rearranged) == 1
    }

    static func isSwissOrLiechtenstein(_ iban: String) -> Bool {
        let value = normalize(iban)
        return value.hasPrefix("CH") || value.hasPrefix("LI")
    }

    /// The institution identification (IID): characters 5 to 9 of a Swiss or
    /// Liechtenstein IBAN.
    static func institutionID(_ iban: String) -> Int? {
        let value = normalize(iban)
        guard isSwissOrLiechtenstein(value), value.count >= 9 else { return nil }
        let start = value.index(value.startIndex, offsetBy: 4)
        let end = value.index(start, offsetBy: 5)
        return Int(value[start..<end])
    }

    /// QR-IBAN: an IID in the range 30000–31999 reserved for the QR reference
    /// procedure (SIX IG section 2.10). Such an account requires a QR reference.
    static func isQRIBAN(_ iban: String) -> Bool {
        guard let iid = institutionID(iban) else { return false }
        return (30000...31999).contains(iid)
    }

    /// Groups of four: "CH93 0076 2011 6238 5295 7".
    static func formatted(_ iban: String) -> String {
        grouped(normalize(iban), size: 4)
    }

    /// Remainder modulo 97 of an alphanumeric string, letters counting as
    /// A = 10 … Z = 35 (ISO 7064 / ISO 13616 / ISO 11649).
    static func mod97<S: StringProtocol>(_ text: S) -> Int {
        var remainder = 0
        for character in text {
            guard let ascii = character.asciiValue else { return -1 }
            let value: Int
            switch ascii {
            case 48...57: value = Int(ascii) - 48
            case 65...90: value = Int(ascii) - 55
            default: return -1
            }
            if value >= 10 {
                remainder = (remainder * 100 + value) % 97
            } else {
                remainder = (remainder * 10 + value) % 97
            }
        }
        return remainder
    }

    /// Splits from the left into groups of `size` characters.
    static func grouped(_ text: String, size: Int) -> String {
        var groups: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if current.count == size {
                groups.append(current)
                current = ""
            }
        }
        if !current.isEmpty { groups.append(current) }
        return groups.joined(separator: " ")
    }
}

// MARK: - UID (Unternehmens-Identifikationsnummer)

enum UIDTools {

    /// Register suffixes that can follow a UID: the VAT register ("MWST",
    /// "TVA", "IVA", "VAT") and the commercial register ("HR"; "RC" in French
    /// and Italian), also combined as on letterheads: "CHE-123.456.788 HR/MWST".
    private static let suffixes = ["MWST", "TVA", "IVA", "VAT", "HR", "RC"]

    /// The nine digits of a UID written as "CHE-123.456.789", "CHE123456789",
    /// "CHE 123 456 789", or followed by register suffixes such as "MWST",
    /// "TVA", "IVA" or "HR/MWST". Nil when the text is not shaped like a UID;
    /// the check digit is not tested here.
    static func digits(from text: String) -> String? {
        var value = text.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        var removedSuffix = true
        while removedSuffix {
            removedSuffix = false
            for suffix in suffixes where value.hasSuffix(suffix) {
                let rest = value.dropLast(suffix.count)
                // A whole token only: after a separator or the last digit.
                guard let before = rest.last, before == " " || before == "/" || before.isNumber else { continue }
                value = String(rest).trimmingCharacters(in: CharacterSet(charactersIn: " /"))
                removedSuffix = true
                break
            }
        }
        if value.hasPrefix("CHE") { value = String(value.dropFirst(3)) }

        let separators: Set<Character> = ["-", ".", " ", "\u{2010}", "\u{2011}"]
        guard value.allSatisfy({ $0.isASCII && ($0.isNumber || separators.contains($0)) }) else {
            return nil
        }
        let digits = value.filter(\.isNumber)
        return digits.count == 9 ? digits : nil
    }

    /// Check digit for the first eight digits: weights 5,4,3,2,7,6,5,4;
    /// 11 − (sum mod 11), where 11 becomes 0 and 10 is not a valid UID.
    static func checkDigit(forFirstEight digits: String) -> Int? {
        let values = digits.compactMap(\.wholeNumberValue)
        guard values.count == 8, digits.count == 8 else { return nil }
        let weights = [5, 4, 3, 2, 7, 6, 5, 4]
        let sum = zip(values, weights).reduce(0) { $0 + $1.0 * $1.1 }
        let check = 11 - (sum % 11)
        switch check {
        case 11: return 0
        case 10: return nil
        default: return check
        }
    }

    /// Whether the text is a UID with a correct check digit.
    static func isValid(_ text: String) -> Bool {
        guard let digits = digits(from: text),
              let last = digits.last?.wholeNumberValue,
              let expected = checkDigit(forFirstEight: String(digits.prefix(8)))
        else { return false }
        return last == expected
    }

    /// "CHE-123.456.789", or nil when the text is not shaped like a UID.
    static func formatted(_ text: String) -> String? {
        guard let digits = digits(from: text) else { return nil }
        let d = Array(digits)
        return "CHE-\(String(d[0..<3])).\(String(d[3..<6])).\(String(d[6..<9]))"
    }

    /// The VAT number as printed on invoices: "CHE-123.456.789 MWST" in German
    /// and English, "… TVA" in French, "… IVA" in Italian.
    static func vatFormatted(_ text: String, language: String) -> String? {
        guard let uid = formatted(text) else { return nil }
        let suffix: String
        switch language {
        case "fr": suffix = "TVA"
        case "it": suffix = "IVA"
        default: suffix = "MWST"
        }
        return "\(uid) \(suffix)"
    }
}

// MARK: - QR-bill references

enum QRReferenceTools {

    /// Carry table of the modulo-10-recursive check digit (SIX IG, Annex B).
    private static let carryTable = [0, 9, 4, 6, 8, 2, 7, 1, 3, 5]

    /// Check digit for a string of digits by modulo 10 recursive. Nil when the
    /// input contains anything but digits or is empty.
    static func qrrCheckDigit(_ digits: String) -> Int? {
        guard !digits.isEmpty else { return nil }
        var carry = 0
        for character in digits {
            guard let digit = character.wholeNumberValue, character.isASCII else { return nil }
            carry = carryTable[(carry + digit) % 10]
        }
        return (10 - carry) % 10
    }

    /// A 27-digit QR reference from the digits of an invoice number, behind an
    /// optional bank-assigned prefix and zero padding, plus the check digit.
    ///
    /// Nil when the invoice number contains no non-zero digit (a reference of
    /// zeros is not allowed) or prefix and number do not fit into 26 digits.
    static func makeQRR(from invoiceNumber: String, prefix: String = "") -> String? {
        let prefixDigits = prefix.filter { !$0.isWhitespace }
        guard prefixDigits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let numberDigits = invoiceNumber.filter { $0.isASCII && $0.isNumber }
        guard numberDigits.contains(where: { $0 != "0" }) else { return nil }
        guard prefixDigits.count + numberDigits.count <= 26 else { return nil }

        let padding = String(repeating: "0", count: 26 - prefixDigits.count - numberDigits.count)
        let body = prefixDigits + padding + numberDigits
        guard let check = qrrCheckDigit(body) else { return nil }
        return body + String(check)
    }

    /// 27 digits, not all zero, with a correct check digit. Spaces are ignored.
    static func isValidQRR(_ reference: String) -> Bool {
        let value = reference.filter { !$0.isWhitespace }
        guard value.count == 27,
              value.allSatisfy({ $0.isASCII && $0.isNumber }),
              value.contains(where: { $0 != "0" }),
              let check = qrrCheckDigit(String(value.prefix(26)))
        else { return false }
        return value.last?.wholeNumberValue == check
    }

    /// An ISO 11649 creditor reference ("RF" + 2 check digits + up to 21
    /// characters) from the letters and digits of an invoice number. Nil when
    /// nothing usable remains or more than 21 characters would be needed.
    static func makeSCOR(from invoiceNumber: String) -> String? {
        let body = invoiceNumber.uppercased().filter {
            $0.isASCII && ($0.isLetter || $0.isNumber)
        }
        guard !body.isEmpty, body.count <= 21 else { return nil }
        let remainder = IBANTools.mod97(body + "RF00")
        guard remainder >= 0 else { return nil }
        let check = 98 - remainder
        return "RF" + (check < 10 ? "0\(check)" : "\(check)") + body
    }

    /// "RF" + check digits + 1 to 21 alphanumerics, mod 97 = 1. Spaces and case
    /// are ignored.
    static func isValidSCOR(_ reference: String) -> Bool {
        let value = reference.uppercased().filter { !$0.isWhitespace }
        guard value.hasPrefix("RF"), value.count >= 5, value.count <= 25,
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              value.dropFirst(2).prefix(2).allSatisfy(\.isNumber)
        else { return false }
        return IBANTools.mod97(value.dropFirst(4) + value.prefix(4)) == 1
    }

    /// QR reference in blocks of five from the right:
    /// "21 00000 00003 13947 14300 09017".
    static func formattedQRR(_ reference: String) -> String {
        let value = reference.filter { !$0.isWhitespace }
        var groups: [String] = []
        var remainder = Substring(value)
        while remainder.count > 5 {
            groups.insert(String(remainder.suffix(5)), at: 0)
            remainder = remainder.dropLast(5)
        }
        if !remainder.isEmpty { groups.insert(String(remainder), at: 0) }
        return groups.joined(separator: " ")
    }

    /// Creditor reference in blocks of four: "RF18 5390 0754 7034".
    static func formattedSCOR(_ reference: String) -> String {
        IBANTools.grouped(reference.uppercased().filter { !$0.isWhitespace }, size: 4)
    }
}
