// SettingsValidation.swift
//
// What the Settings screen says about the identifiers a user types, kept apart
// from the views so it can be tested. The checks themselves are in
// SwissIdentifiers.swift; this only turns them into a status to show.

import Foundation

enum IBANStatus: Equatable {
    case empty
    /// Not an IBAN: wrong length or check digits.
    case invalid
    /// A valid IBAN outside Switzerland and Liechtenstein, which a QR-bill
    /// cannot use.
    case notSwissOrLiechtenstein
    case valid
    /// A valid IBAN with a QR institution number (30000-31999): the QR-bill
    /// then needs a QR reference.
    case qrIBAN
}

enum UIDStatus: Equatable {
    case empty
    /// Not nine digits, or the check digit does not match.
    case invalid
    /// Valid; `formatted` is "CHE-123.456.789".
    case valid(formatted: String)
}

enum SettingsValidation {

    static func ibanStatus(_ text: String) -> IBANStatus {
        let normalized = IBANTools.normalize(text)
        guard !normalized.isEmpty else { return .empty }
        guard IBANTools.isValid(normalized) else { return .invalid }
        guard IBANTools.isSwissOrLiechtenstein(normalized) else { return .notSwissOrLiechtenstein }
        return IBANTools.isQRIBAN(normalized) ? .qrIBAN : .valid
    }

    static func uidStatus(_ text: String) -> UIDStatus {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return .empty }
        guard UIDTools.isValid(text), let formatted = UIDTools.formatted(text) else { return .invalid }
        return .valid(formatted: formatted)
    }

    /// The longest prefix that still leaves room for the app's longest default
    /// invoice number ("RE-20991231-99", ten digits) in the 26 digits before the
    /// check digit.
    static let maximumQRRPrefixDigits = 16

    /// Whether `prefix` can start a QR reference: empty, or digits (spaces are
    /// ignored, as the reference builder ignores them) that leave room for any
    /// default invoice number.
    static func isValidQRRPrefix(_ prefix: String) -> Bool {
        let digits = prefix.filter { !$0.isWhitespace }
        if digits.isEmpty { return true }
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        return QRReferenceTools.makeQRR(from: "RE-20991231-99", prefix: digits) != nil
    }

    /// The kilometre rate is a plausible per-kilometre amount in CHF.
    static func isValidKilometreRate(_ rate: Double) -> Bool {
        rate.isFinite && rate >= 0 && rate <= 5
    }

    /// Payment term in days, kept to what an invoice can sensibly carry.
    static let paymentTermRange = 0...365

    /// `days` brought into `paymentTermRange`.
    static func clampedPaymentTerm(_ days: Int) -> Int {
        min(max(days, paymentTermRange.lowerBound), paymentTermRange.upperBound)
    }
}
