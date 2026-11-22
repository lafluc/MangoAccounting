// SwissAddress.swift
//
// A postal address in the structured form the QR-bill requires (address type
// "S"): since SIX IG v2.3 (21 November 2025) combined free-text addresses are no
// longer accepted in the Swiss QR Code.

import SwiftUI

struct SwissAddress: Codable, Hashable {
    var name: String
    var street: String
    var buildingNumber: String
    var postalCode: String
    var town: String
    /// ISO 3166-1 alpha-2 country code.
    var countryCode: String

    init(
        name: String = "",
        street: String = "",
        buildingNumber: String = "",
        postalCode: String = "",
        town: String = "",
        countryCode: String = "CH"
    ) {
        self.name = name
        self.street = street
        self.buildingNumber = buildingNumber
        self.postalCode = postalCode
        self.town = town
        self.countryCode = countryCode
    }

    // MARK: - Fields

    enum Field: String, CaseIterable, Identifiable {
        case name, street, buildingNumber, postalCode, town, countryCode

        var id: String { rawValue }

        /// Maximum length in the Swiss QR Code (SIX IG v2.4, section 4.2.2).
        var maxLength: Int {
            switch self {
            case .name, .street: return 70
            case .buildingNumber, .postalCode: return 16
            case .town: return 35
            case .countryCode: return 2
            }
        }

        /// Fields the QR-bill requires for a structured address.
        var isRequiredForQR: Bool {
            switch self {
            case .name, .postalCode, .town, .countryCode: return true
            case .street, .buildingNumber: return false
            }
        }

        var label: LocalizedStringKey {
            switch self {
            case .name: return "Name"
            case .street: return "Street"
            case .buildingNumber: return "Building Number"
            case .postalCode: return "Postal Code"
            case .town: return "Town"
            case .countryCode: return "Country"
            }
        }
    }

    func value(of field: Field) -> String {
        switch field {
        case .name: return name
        case .street: return street
        case .buildingNumber: return buildingNumber
        case .postalCode: return postalCode
        case .town: return town
        case .countryCode: return countryCode
        }
    }

    /// Required fields that are empty, plus the country when it is not a
    /// two-letter code. Empty means the address can go into a QR-bill as far as
    /// presence is concerned; see also `fieldsTooLongForQR`.
    var missingFieldsForQR: [Field] {
        Field.allCases.filter { field in
            let text = value(of: field).trimmingCharacters(in: .whitespacesAndNewlines)
            if field == .countryCode {
                return !(text.count == 2 && text.allSatisfy { $0.isASCII && $0.isUppercase })
            }
            return field.isRequiredForQR && text.isEmpty
        }
    }

    /// Fields longer than the QR-bill allows.
    var fieldsTooLongForQR: [Field] {
        Field.allCases.filter {
            value(of: $0).trimmingCharacters(in: .whitespacesAndNewlines).count > $0.maxLength
        }
    }

    var isCompleteForQR: Bool {
        missingFieldsForQR.isEmpty && fieldsTooLongForQR.isEmpty
    }

    /// True when nothing but the default country is filled in.
    var isEmpty: Bool {
        [name, street, buildingNumber, postalCode, town]
            .allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    // MARK: - Printing

    /// "Musterstrasse 12a"; empty when there is no street.
    var streetLine: String {
        [street, buildingNumber]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// "8000 Zürich"; "LI-9490 Vaduz" for an address outside Switzerland.
    var postalLine: String {
        let code = postalCode.trimmingCharacters(in: .whitespaces)
        let place = town.trimmingCharacters(in: .whitespaces)
        let country = countryCode.trimmingCharacters(in: .whitespaces).uppercased()
        let local = [code, place].filter { !$0.isEmpty }.joined(separator: " ")
        guard !local.isEmpty else { return "" }
        if country.isEmpty || country == "CH" || code.isEmpty { return local }
        return "\(country)-\(local)"
    }

    /// Address lines without the name: ["Musterstrasse 12a", "8000 Zürich"].
    var addressLines: [String] {
        [streetLine, postalLine].filter { !$0.isEmpty }
    }

    // MARK: - Parsing free text

    /// Best-effort split of a free-text address as earlier versions stored it,
    /// for example "Musterstrasse 12a, 8000 Zürich" or "Postfach 123\n3000 Bern".
    ///
    /// Lines (or comma-separated parts) are read from the end: the last one
    /// starting with a postal code gives code and town, the one before it the
    /// street and building number. Anything earlier (a repeated name, a c/o
    /// line) has no field in a structured address and is dropped. The result
    /// should be shown to the user for checking.
    init(parsingLegacy name: String, address: String) {
        self.init(name: name.trimmingCharacters(in: .whitespacesAndNewlines))

        var parts = address
            .components(separatedBy: CharacterSet(charactersIn: "\n\r,;"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            // Earlier builds let users keep the UID inside the address field.
            .filter { !$0.uppercased().hasPrefix("UID") }

        // A trailing country name ("Schweiz", "Liechtenstein").
        if let last = parts.last, let code = Self.countryCode(forName: last) {
            countryCode = code
            parts.removeLast()
        }

        guard !parts.isEmpty else { return }

        // Street and town on one line without a separator:
        // "Musterstrasse 12a 8000 Zürich".
        if !parts.contains(where: { Self.parsePostalLine($0) != nil }),
           let last = parts.last,
           let groups = Self.captures(#"^(.*?\S)\s+((?:[A-Za-z]{1,3}\s?-\s?)?\d{4,5}\s+\D.*)$"#, in: last),
           Self.parsePostalLine(groups[1]) != nil {
            parts.removeLast()
            parts.append(groups[0])
            parts.append(groups[1])
        }

        if let index = parts.lastIndex(where: { Self.parsePostalLine($0) != nil }),
           let postal = Self.parsePostalLine(parts[index]) {
            postalCode = postal.code
            town = postal.town
            if let country = postal.country {
                countryCode = country
            } else if Self.isLiechtensteinPostalCode(postal.code), countryCode == "CH" {
                countryCode = "LI"
            }
            if index > 0 {
                let previous = parts[index - 1]
                // "Hauptstrasse 10, Postfach, 8000 Zürich": a post box between
                // the street and the town. The street is kept and the post box
                // dropped; post-box details are irrelevant for the payer of a
                // QR-bill (SIX IG v2.4, 3.5.4).
                let streetBeforePostBox: (street: String, number: String)? = {
                    guard Self.isPostBox(previous), index > 1, !Self.isPostBox(parts[index - 2]) else { return nil }
                    let split = Self.splitStreet(parts[index - 2])
                    return split.number.isEmpty ? nil : split
                }()
                if let streetBeforePostBox {
                    (street, buildingNumber) = streetBeforePostBox
                } else if Self.isBareHouseNumber(previous), index > 1 {
                    // "rue du Rhône, 5" split at the comma.
                    street = parts[index - 2]
                    buildingNumber = previous
                } else {
                    (street, buildingNumber) = Self.splitStreet(previous)
                    if buildingNumber.isEmpty, !Self.isPostBox(previous),
                       index > 1, Self.isBareHouseNumber(parts[index - 2]) {
                        // "5, rue du Rhône" split at the comma.
                        buildingNumber = parts[index - 2]
                    }
                }
            }
            return
        }

        // No postal code anywhere: keep what we can rather than nothing.
        if parts.count == 1 {
            if parts[0].contains(where: \.isNumber) {
                (street, buildingNumber) = Self.splitStreet(parts[0])
            } else {
                town = parts[0]
            }
        } else {
            (street, buildingNumber) = Self.splitStreet(parts[parts.count - 2])
            town = parts[parts.count - 1]
        }
    }

    /// The parts of a free-text address that this structured address does not
    /// contain: what `init(parsingLegacy:address:)` dropped, such as a contact
    /// line ("z.Hd. Frau Muster"), a post box next to a street, or a UID.
    /// Empty when every word of the text is represented. Compared word by
    /// word, ignoring case and punctuation.
    func partsNotRepresented(inLegacy text: String) -> [String] {
        let known = Set(Self.words(of: [name, street, buildingNumber, postalCode, town, countryCode]
            .joined(separator: " ")))
        return text
            .components(separatedBy: CharacterSet(charactersIn: "\n\r,;"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .filter { part in
                if let code = Self.countryCode(forName: part), code == countryCode { return false }
                if let postal = Self.parsePostalLine(part), postal.code == postalCode, postal.town == town {
                    return false
                }
                return !Self.words(of: part).allSatisfy(known.contains)
            }
    }

    private static func words(of text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Words that start a post-office-box line, which stays whole in "street".
    private static let postBoxPrefixes = [
        "postfach", "case postale", "casella postale", "p.o. box", "po box", "postbox", "cp ",
    ]

    static func isPostBox(_ line: String) -> Bool {
        let lower = line.trimmingCharacters(in: .whitespaces).lowercased()
        return postBoxPrefixes.contains { lower.hasPrefix($0) }
    }

    /// "5", "12a", "7 b": a part that is nothing but a house number.
    static func isBareHouseNumber(_ part: String) -> Bool {
        captures(#"^(\d+\s?[A-Za-z]?)$"#, in: part.trimmingCharacters(in: .whitespaces)) != nil
    }

    /// "Musterstrasse 12a" → ("Musterstrasse", "12a"); "5 rue du Lac" → ("rue du Lac", "5").
    static func splitStreet(_ line: String) -> (street: String, number: String) {
        let text = line.trimmingCharacters(in: .whitespaces)
        if isPostBox(text) {
            return (text, "")
        }
        // A house number: digits, an optional letter, an optional range ("3-5").
        let number = #"\d+\s?[A-Za-z]?(?:\s?[-/]\s?\d+\s?[A-Za-z]?)?"#
        if let groups = captures(#"^(.*\D)\s+("# + number + #")$"#, in: text) {
            return (groups[0].trimmingCharacters(in: .whitespaces), groups[1])
        }
        if let groups = captures(#"^("# + number + #")\s*,?\s+(\D.*)$"#, in: text) {
            return (groups[1].trimmingCharacters(in: .whitespaces), groups[0])
        }
        return (text, "")
    }

    /// The capture groups of the first match, or nil when there is none.
    private static func captures(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return nil }
        return (1..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }

    /// "8000 Zürich", "CH-8000 Zürich", "LI-9490 Vaduz", "D-78462 Konstanz".
    static func parsePostalLine(_ line: String) -> (code: String, town: String, country: String?)? {
        let pattern = #"^(?:([A-Za-z]{1,3})\s?-\s?)?(\d{4,5})\s+(.+)$"#
        guard let groups = captures(pattern, in: line.trimmingCharacters(in: .whitespaces)) else {
            return nil
        }
        let code = groups[1]
        let town = groups[2].trimmingCharacters(in: .whitespaces)
        guard !town.isEmpty, town.first?.isLetter == true else { return nil }

        var country: String?
        if !groups[0].isEmpty {
            guard let mapped = countryPrefixes[groups[0].uppercased()] else { return nil }
            country = mapped
        }
        return (code, town, country)
    }

    /// Country prefixes seen in front of postal codes, including the old
    /// vehicle codes ("FL" for Liechtenstein, "D" for Germany).
    private static let countryPrefixes: [String: String] = [
        "CH": "CH", "LI": "LI", "FL": "LI", "D": "DE", "DE": "DE", "A": "AT", "AT": "AT",
        "F": "FR", "FR": "FR", "I": "IT", "IT": "IT",
    ]

    private static let countryNames: [String: String] = [
        "schweiz": "CH", "suisse": "CH", "svizzera": "CH", "switzerland": "CH",
        "liechtenstein": "LI", "fürstentum liechtenstein": "LI",
        "deutschland": "DE", "germany": "DE", "allemagne": "DE", "germania": "DE",
        "österreich": "AT", "austria": "AT", "autriche": "AT",
        "frankreich": "FR", "france": "FR", "francia": "FR",
        "italien": "IT", "italia": "IT", "italy": "IT", "italie": "IT",
    ]

    static func countryCode(forName name: String) -> String? {
        countryNames[name.trimmingCharacters(in: .whitespaces).lowercased()]
    }

    /// Swiss Post assigns 9485–9498 to Liechtenstein.
    static func isLiechtensteinPostalCode(_ code: String) -> Bool {
        guard code.count == 4, let value = Int(code) else { return false }
        return (9485...9498).contains(value)
    }
}
