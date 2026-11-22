// SwissQRBuilder.swift
//
// Builds the data of a Swiss QR-bill: the text encoded in the QR code and the
// values printed on the receipt and the payment part, from one struct so the
// two cannot disagree.
//
// Intended to follow the SIX Swiss Implementation Guidelines for the QR-bill,
// version 2.4, chapter 4 ("Swiss QR Code database"): structured addresses
// (type "S") only, all 31 elements up to the trailer "EPD", billing information
// and alternative procedures omitted (status "A": left out with no further
// line), LF as the separator and none after the last element, the character
// set of section 4.1.1, and the 997-character limit of section 6.2. The unit
// tests compare the output with the examples of Annex A.

import Foundation

/// The content of one Swiss QR-bill.
struct QRBillPayload: Hashable {

    /// Element 28, "Reference type".
    enum ReferenceType: String, Hashable {
        /// 27-digit QR reference; requires a QR-IBAN.
        case qrReference = "QRR"
        /// ISO 11649 creditor reference ("RF…"); requires an ordinary IBAN.
        case creditorReference = "SCOR"
        /// No structured reference.
        case noReference = "NON"
    }

    /// IBAN or QR-IBAN, uppercase without spaces.
    let iban: String
    /// "Payable to": the account holder.
    let creditor: SwissAddress
    /// Nil when the payer writes the amount in by hand.
    let amount: Double?
    /// "CHF" or "EUR".
    let currency: String
    /// "Payable by"; nil when the payer writes their name and address in by hand.
    let debtor: SwissAddress?
    let referenceType: ReferenceType
    /// Empty for `.noReference`.
    let reference: String
    /// Unstructured message (element 30); may be empty.
    let message: String

    /// The 31 elements in the order of SIX IG Table 8.
    var elements: [String] {
        var lines = ["SPC", "0200", "1", iban]
        lines += Self.addressElements(creditor)
        // Ultimate creditor (elements 12–18): reserved, must stay empty.
        lines += Array(repeating: "", count: 7)
        lines += [amount.map(SwissFormat.plain) ?? "", currency]
        lines += debtor.map(Self.addressElements) ?? Array(repeating: "", count: 7)
        lines += [referenceType.rawValue, reference, message, "EPD"]
        return lines
    }

    /// The QR code's content.
    var text: String {
        elements.joined(separator: SwissQRBuilder.separator)
    }

    private static func addressElements(_ address: SwissAddress) -> [String] {
        ["S", address.name, address.street, address.buildingNumber,
         address.postalCode, address.town, address.countryCode]
    }

    // MARK: - Printed values

    /// "CH44 3199 9123 0008 8901 2" (SIX IG 3.5.4: blocks of four).
    var formattedIBAN: String { IBANTools.formatted(iban) }

    /// The reference in the blocks SIX IG 3.5.4 prescribes; nil without one.
    var formattedReference: String? {
        switch referenceType {
        case .qrReference: return QRReferenceTools.formattedQRR(reference)
        case .creditorReference: return QRReferenceTools.formattedSCOR(reference)
        case .noReference: return nil
        }
    }

    /// "1 949.75" (SIX IG 3.5.3: space as the thousands separator).
    var formattedAmount: String? { amount.map(SwissFormat.slipAmount) }

    /// Name and address lines of the creditor as printed.
    var creditorLines: [String] { [creditor.name] + creditor.addressLines }

    /// Name and address lines of the debtor as printed; nil without a debtor.
    var debtorLines: [String]? { debtor.map { [$0.name] + $0.addressLines } }
}

/// Why no QR-bill can be built. Each case names one thing to fix.
enum QRBillError: Error, Hashable {
    case missingIBAN
    /// Wrong check digits or length.
    case invalidIBAN
    /// The QR-bill accepts only CH and LI accounts.
    case ibanNotSwiss
    /// Required creditor fields that are empty (name, postal code, town) or a
    /// country that is not a two-letter code.
    case creditorAddressIncomplete([SwissAddress.Field])
    case creditorFieldsTooLong([SwissAddress.Field])
    /// A QR-IBAN needs a QR reference, which is made from the digits of the
    /// invoice number; this number has none (or only zeros).
    case invoiceNumberWithoutDigits
    /// A creditor reference needs letters or digits in the invoice number.
    case invoiceNumberWithoutReferenceCharacters
    /// The bank prefix for QR references contains something other than digits.
    case invalidReferencePrefix
    /// Prefix and invoice number together exceed 26 digits (QR reference), or
    /// the invoice number exceeds 21 letters and digits (creditor reference).
    case referenceTooLong
    /// A given reference fails its check digits.
    case invalidReference
    /// A QR-IBAN is used without a QR reference.
    case qrIBANRequiresQRReference
    /// A QR reference is used with an ordinary IBAN.
    case qrReferenceRequiresQRIBAN
    /// Outside 0.01 to 999 999 999.99.
    case amountOutOfRange
    /// Only CHF and EUR (QR reference: only CHF).
    case unsupportedCurrency
    /// More than 997 UTF-8 bytes in total.
    case payloadTooLong(bytes: Int)
}

enum SwissQRBuilder {

    /// LF; SIX IG 4.1.4 allows CR LF or LF, used consistently.
    static let separator = "\n"
    static let amountRange: ClosedRange<Double> = 0.01...999_999_999.99
    /// SIX IG 6.2: at most 997 characters, which is what a version-25 code at
    /// correction level M holds in byte mode. Counted in UTF-8 bytes, so an
    /// accented letter (two bytes) cannot push the code past version 25.
    static let maximumPayloadBytes = 997
    /// SIX IG Table 8, element 30.
    static let maximumMessageLength = 140

    /// The reference of a QR-bill.
    enum Reference: Hashable {
        case noReference
        case qr(String)
        case creditor(String)
    }

    // MARK: - From an invoice

    /// The QR-bill of an invoice: creditor from the issuer snapshot, amount the
    /// invoice total, debtor the client when the client's address is complete,
    /// reference by account type and the invoice's reference mode, message
    /// "Rechnung <number>" in the invoice's language.
    static func payload(for draft: InvoiceDraft) -> Result<QRBillPayload, QRBillError> {
        let iban = IBANTools.normalize(draft.issuer.iban)
        if let problem = check(iban: iban) { return .failure(problem) }
        if let problem = check(creditor: draft.issuer.address).first { return .failure(problem) }
        let reference: Reference
        switch self.reference(for: draft, iban: iban) {
        case .success(let value): reference = value
        case .failure(let error): return .failure(error)
        }
        return payload(
            iban: iban,
            creditor: draft.issuer.address,
            amount: draft.total,
            currency: "CHF",
            debtor: draft.client,
            reference: reference,
            message: InvoiceL10n(code: draft.language).qrMessage(number: draft.number)
        )
    }

    /// Everything that keeps an invoice from having a QR-bill, so a form can
    /// list all of it at once. Empty exactly when `payload(for:)` succeeds.
    static func problems(for draft: InvoiceDraft) -> [QRBillError] {
        var problems: [QRBillError] = []
        let iban = IBANTools.normalize(draft.issuer.iban)
        let ibanProblem = check(iban: iban)
        if let ibanProblem { problems.append(ibanProblem) }
        problems += check(creditor: draft.issuer.address)
        if ibanProblem == nil, case .failure(let error) = reference(for: draft, iban: iban) {
            problems.append(error)
        }
        if !amountRange.contains(Money.roundToCents(draft.total)) {
            problems.append(.amountOutOfRange)
        }
        if problems.isEmpty, case .failure(let error) = payload(for: draft) {
            problems.append(error)
        }
        return problems
    }

    private static func reference(for draft: InvoiceDraft, iban: String) -> Result<Reference, QRBillError> {
        reference(
            forInvoiceNumber: draft.number,
            iban: iban,
            mode: QRReferenceMode(rawValue: draft.referenceMode) ?? .none,
            prefix: draft.issuer.qrrPrefix
        )
    }

    /// The reference for an invoice number: a QR reference for a QR-IBAN
    /// (from the number's digits behind the bank prefix), otherwise a creditor
    /// reference in mode `.scor` and none in mode `.none`.
    static func reference(
        forInvoiceNumber number: String, iban: String, mode: QRReferenceMode, prefix: String
    ) -> Result<Reference, QRBillError> {
        if IBANTools.isQRIBAN(iban) {
            let prefixDigits = prefix.filter { !$0.isWhitespace }
            guard prefixDigits.allSatisfy({ $0.isASCII && $0.isNumber }) else {
                return .failure(.invalidReferencePrefix)
            }
            let digits = number.filter { $0.isASCII && $0.isNumber }
            guard digits.contains(where: { $0 != "0" }) else { return .failure(.invoiceNumberWithoutDigits) }
            guard let reference = QRReferenceTools.makeQRR(from: number, prefix: prefixDigits) else {
                return .failure(.referenceTooLong)
            }
            return .success(.qr(reference))
        }
        switch mode {
        case .none:
            return .success(.noReference)
        case .scor:
            let characters = number.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
            guard !characters.isEmpty else { return .failure(.invoiceNumberWithoutReferenceCharacters) }
            guard let reference = QRReferenceTools.makeSCOR(from: number) else {
                return .failure(.referenceTooLong)
            }
            return .success(.creditor(reference))
        }
    }

    /// Invoice numbers among `others` that would get the same reference as
    /// `number`: QR references keep only the digits and creditor references
    /// only letters and digits, so "RE-1" and "AB-1" collide. Empty when the
    /// invoice has no reference.
    static func numbersSharingReference(
        with number: String, among others: [String], iban: String, mode: QRReferenceMode, prefix: String
    ) -> [String] {
        let account = IBANTools.normalize(iban)
        guard case .success(let own) = reference(forInvoiceNumber: number, iban: account, mode: mode, prefix: prefix),
              own != .noReference
        else { return [] }
        let ownKey = number.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return others.filter { other in
            other.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() != ownKey
                && (try? reference(forInvoiceNumber: other, iban: account, mode: mode, prefix: prefix).get()) == own
        }
    }

    // MARK: - From explicit values

    /// Checks and assembles a QR-bill. The creditor's fields must fit their
    /// limits (it has to match the account holder exactly); the debtor is
    /// shortened where needed (SIX IG 3.5.4 allows it) and left out when its
    /// address is incomplete. The message is shortened to 140 characters.
    static func payload(
        iban: String,
        creditor: SwissAddress,
        amount: Double?,
        currency: String = "CHF",
        debtor: SwissAddress?,
        reference: Reference,
        message: String
    ) -> Result<QRBillPayload, QRBillError> {
        let account = IBANTools.normalize(iban)
        if let problem = check(iban: account) { return .failure(problem) }
        guard currency == "CHF" || currency == "EUR" else { return .failure(.unsupportedCurrency) }

        let cleanCreditor = sanitized(creditor)
        if let problem = check(creditor: cleanCreditor).first { return .failure(problem) }

        var printedAmount: Double?
        if let amount {
            let rounded = Money.roundToCents(amount)
            guard amountRange.contains(rounded) else { return .failure(.amountOutOfRange) }
            printedAmount = rounded
        }

        let isQRIBAN = IBANTools.isQRIBAN(account)
        let referenceType: QRBillPayload.ReferenceType
        let referenceText: String
        switch reference {
        case .noReference:
            guard !isQRIBAN else { return .failure(.qrIBANRequiresQRReference) }
            referenceType = .noReference
            referenceText = ""
        case .qr(let value):
            guard isQRIBAN else { return .failure(.qrReferenceRequiresQRIBAN) }
            guard currency == "CHF" else { return .failure(.unsupportedCurrency) }
            let digits = value.filter { !$0.isWhitespace }
            guard QRReferenceTools.isValidQRR(digits) else { return .failure(.invalidReference) }
            referenceType = .qrReference
            referenceText = digits
        case .creditor(let value):
            guard !isQRIBAN else { return .failure(.qrIBANRequiresQRReference) }
            let compact = value.uppercased().filter { !$0.isWhitespace }
            guard QRReferenceTools.isValidSCOR(compact) else { return .failure(.invalidReference) }
            referenceType = .creditorReference
            referenceText = compact
        }

        let result = QRBillPayload(
            iban: account,
            creditor: cleanCreditor,
            amount: printedAmount,
            currency: currency,
            debtor: debtor.flatMap(qrDebtor),
            referenceType: referenceType,
            reference: referenceText,
            message: truncated(sanitize(message), to: maximumMessageLength)
        )
        let bytes = result.text.utf8.count
        guard bytes <= maximumPayloadBytes else { return .failure(.payloadTooLong(bytes: bytes)) }
        return .success(result)
    }

    // MARK: - Checks

    static func check(iban: String) -> QRBillError? {
        let account = IBANTools.normalize(iban)
        if account.isEmpty { return .missingIBAN }
        if !IBANTools.isValid(account) { return .invalidIBAN }
        if !IBANTools.isSwissOrLiechtenstein(account) { return .ibanNotSwiss }
        return nil
    }

    /// Missing fields first, then fields over their length limit.
    static func check(creditor: SwissAddress) -> [QRBillError] {
        let clean = sanitized(creditor)
        var problems: [QRBillError] = []
        if !clean.missingFieldsForQR.isEmpty { problems.append(.creditorAddressIncomplete(clean.missingFieldsForQR)) }
        if !clean.fieldsTooLongForQR.isEmpty { problems.append(.creditorFieldsTooLong(clean.fieldsTooLongForQR)) }
        return problems
    }

    /// The debtor as the QR-bill carries it: cleaned, shortened to the field
    /// limits, or nil when name, postal code, town or country is missing.
    static func qrDebtor(_ address: SwissAddress) -> SwissAddress? {
        var clean = sanitized(address)
        clean.name = truncated(clean.name, to: SwissAddress.Field.name.maxLength)
        clean.street = truncated(clean.street, to: SwissAddress.Field.street.maxLength)
        clean.buildingNumber = truncated(clean.buildingNumber, to: SwissAddress.Field.buildingNumber.maxLength)
        clean.postalCode = truncated(clean.postalCode, to: SwissAddress.Field.postalCode.maxLength)
        clean.town = truncated(clean.town, to: SwissAddress.Field.town.maxLength)
        return clean.isCompleteForQR ? clean : nil
    }

    // MARK: - Characters

    /// Every field as the QR code may carry it; the country code uppercased.
    static func sanitized(_ address: SwissAddress) -> SwissAddress {
        SwissAddress(
            name: sanitize(address.name),
            street: sanitize(address.street),
            buildingNumber: sanitize(address.buildingNumber),
            postalCode: sanitize(address.postalCode),
            town: sanitize(address.town),
            countryCode: sanitize(address.countryCode).uppercased()
        )
    }

    /// Typographic characters outside the permitted set and their plain
    /// equivalents.
    private static let replacements: [Unicode.Scalar: String] = [
        "\u{2018}": "'", "\u{2019}": "'", "\u{201A}": "'", "\u{201B}": "'", "\u{2032}": "'",
        "\u{201C}": "\"", "\u{201D}": "\"", "\u{201E}": "\"", "\u{201F}": "\"", "\u{2033}": "\"",
        "\u{2010}": "-", "\u{2011}": "-", "\u{2012}": "-", "\u{2013}": "-", "\u{2014}": "-",
        "\u{2015}": "-", "\u{2212}": "-", "\u{2022}": "-",
        "\u{2026}": "...",
        "\u{00AD}": "",   // soft hyphen: invisible
        "\u{200B}": "", "\u{200C}": "", "\u{200D}": "", "\u{FEFF}": "",
    ]

    /// Whether the Swiss QR Code may carry `scalar` (SIX IG 4.1.1): Basic Latin,
    /// Latin-1 Supplement, Latin Extended-A, Ș ș Ț ț and €.
    static func isPermitted(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x20...0x7E, 0xA0...0xFF, 0x100...0x17F, 0x218...0x21B, 0x20AC: return true
        default: return false
        }
    }

    /// Text reduced to the permitted character set: composed, typographic
    /// quotes and dashes replaced by their ASCII forms, accented letters from
    /// other blocks replaced by their base letter, every other character
    /// dropped. Whitespace (line breaks included, which would shift every later
    /// element) becomes single spaces; the ends are trimmed.
    static func sanitize(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.precomposedStringWithCanonicalMapping.unicodeScalars {
            if let replacement = replacements[scalar] {
                result.append(contentsOf: replacement.unicodeScalars)
            } else if scalar.properties.isWhitespace {
                result.append(" ")
            } else if isPermitted(scalar) {
                result.append(scalar)
            } else {
                let base = String(scalar).folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
                if !base.unicodeScalars.isEmpty, base.unicodeScalars.allSatisfy(isPermitted) {
                    result.append(contentsOf: base.unicodeScalars)
                }
            }
        }
        let words = String(result).split(separator: " ", omittingEmptySubsequences: true)
        return words.joined(separator: " ")
    }

    /// The first `length` characters, without a trailing space.
    static func truncated(_ text: String, to length: Int) -> String {
        guard text.count > length else { return text }
        return String(text.prefix(length)).trimmingCharacters(in: .whitespaces)
    }
}
