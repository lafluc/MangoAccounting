//
//  UserSettings.swift
//  MangoAccounting
//
//  Created by Luc Lafrenaye on 14.08.2025.
//

import SwiftUI
import Combine

/// How a QR-bill on a normal IBAN carries the invoice reference. An account
/// with a QR-IBAN always uses a QR reference (QRR) regardless of this setting.
enum QRReferenceMode: String, CaseIterable, Identifiable, Codable {
    /// No structured reference; the invoice number goes into the message.
    case none
    /// ISO 11649 creditor reference ("RF…").
    case scor

    var id: String { rawValue }
}

class UserSettings: ObservableObject {
    @AppStorage("name") var name: String = ""
    /// Free-text business address as stored before 2.0. Kept unchanged for
    /// older code paths; the structured fields below are what the QR-bill uses.
    @AppStorage("address") var address: String = ""
    @AppStorage("iban") var iban: String = ""
    @AppStorage("uid") var uid: String = ""
    @AppStorage("language") var language: String = "en"
    @AppStorage("tabOrder") var tabOrderData: Data = Data()

    // Store a list of used currencies (comma separated string)
    @AppStorage("usedCurrencies") var usedCurrenciesString: String = "CHF,EUR,USD"

    // MARK: Business details (2.0)

    /// Company name as entered in the commercial register, if any.
    @AppStorage("firmName") var firmName: String = ""
    @AppStorage("street") var street: String = ""
    @AppStorage("buildingNumber") var buildingNumber: String = ""
    @AppStorage("postalCode") var postalCode: String = ""
    @AppStorage("town") var town: String = ""
    /// ISO 3166-1 alpha-2.
    @AppStorage("countryCode") var countryCode: String = "CH"
    @AppStorage("email") var email: String = ""
    @AppStorage("phone") var phone: String = ""
    @AppStorage("website") var website: String = ""
    /// Set once the legacy free-text address has been split into the fields
    /// above, so a later deliberate clearing of them is respected.
    @AppStorage("structuredAddressMigrated") var structuredAddressMigrated: Bool = false

    // MARK: VAT and invoicing (2.0)

    /// Registered for VAT (MWST). Only then may an invoice show VAT
    /// (MWSTG Art. 27: VAT shown by a non-registered person is owed anyway).
    @AppStorage("vatRegistered") var vatRegistered: Bool = false
    /// The UID under which the business is VAT-registered; printed with " MWST".
    @AppStorage("vatNumber") var vatNumber: String = ""
    /// Raw value of `QRReferenceMode`.
    @AppStorage("qrReferenceMode") var qrReferenceMode: String = QRReferenceMode.none.rawValue
    /// Optional customer-identification prefix some banks assign for QR references.
    @AppStorage("qrrPrefix") var qrrPrefix: String = ""
    /// "de", "en", "fr" or "it" — the language a new invoice is written in.
    @AppStorage("defaultInvoiceLanguage") var defaultInvoiceLanguage: String = "de"
    @AppStorage("paymentTermDays") var paymentTermDays: Int = 30
    /// Print "Nicht MWST-pflichtig" on invoices while not registered.
    @AppStorage("showNotVATRegisteredNote") var showNotVATRegisteredNote: Bool = true

    // MARK: Bookkeeping (2.0)

    /// Raw value of `FirstYearDepreciationRule`.
    @AppStorage(FirstYearDepreciationRule.storageKey)
    var firstYearDepreciationRule: String = FirstYearDepreciationRule.defaultValue.rawValue
    /// Flat rate per kilometre offered when booking car expenses, in CHF.
    @AppStorage("kilometreRate") var kilometreRate: Double = 0.75
    /// The day the business started ("2026-03-16"), empty when not set
    /// (`BusinessStart`).
    @AppStorage(BusinessStart.storageKey) var businessStartDate: String = ""

    init() {
        migrateLegacyAddressIfNeeded()
    }

    var usedCurrencies: [String] {
        get {
            usedCurrenciesString.split(separator: ",").map { String($0) }
        }
        set {
            usedCurrenciesString = newValue.joined(separator: ",")
        }
    }

    /// A locale the system can actually resolve, for formatting numbers, currency
    /// and dates: de_CH for "de" and "frk", en_CH for "en".
    ///
    /// `language` may be "frk" (Oberfränkisch), which is a real user-facing choice
    /// for *strings* but not a locale Foundation knows. Formatting against it falls
    /// back unpredictably — and numeric text fields parse against it too, so a
    /// Swiss user typing "1234,50" could get an unpredictable value.
    var formattingLocaleIdentifier: String {
        SwissFormat.uiLocale(for: language).identifier
    }

    var referenceMode: QRReferenceMode {
        get { QRReferenceMode(rawValue: qrReferenceMode) ?? .none }
        set { qrReferenceMode = newValue.rawValue }
    }

    var depreciationRule: FirstYearDepreciationRule {
        get { FirstYearDepreciationRule(rawValue: firstYearDepreciationRule) ?? .defaultValue }
        set { firstYearDepreciationRule = newValue.rawValue }
    }

    /// The business address as the QR-bill creditor: the firm name if there is
    /// one, otherwise the owner's name, with the structured address fields.
    /// Setting it writes the address fields (not the names).
    var issuerAddress: SwissAddress {
        get {
            SwissAddress(
                name: firmName.trimmingCharacters(in: .whitespaces).isEmpty ? name : firmName,
                street: street,
                buildingNumber: buildingNumber,
                postalCode: postalCode,
                town: town,
                countryCode: countryCode.isEmpty ? "CH" : countryCode
            )
        }
        set {
            street = newValue.street
            buildingNumber = newValue.buildingNumber
            postalCode = newValue.postalCode
            town = newValue.town
            countryCode = newValue.countryCode
        }
    }

    func addCurrency(_ code: String) {
        var currents = usedCurrencies
        if !currents.contains(code) {
            currents.append(code)
            currents.sort()
            usedCurrencies = currents
        }
    }

    /// One-time split of the free-text address into the structured fields.
    ///
    /// Runs only while the structured fields are still empty and the legacy
    /// text is not; the legacy text itself is left as it was.
    func migrateLegacyAddressIfNeeded() {
        guard let parsed = Self.migratedAddress(
            legacy: address, name: name, current: issuerAddress, alreadyMigrated: structuredAddressMigrated
        ) else { return }
        street = parsed.street
        buildingNumber = parsed.buildingNumber
        postalCode = parsed.postalCode
        town = parsed.town
        countryCode = parsed.countryCode
        structuredAddressMigrated = true
    }

    /// The structured address to fill in from the legacy text, or nil when
    /// there is nothing to migrate: already done once, no legacy text, or
    /// street, postal code and town already hold something.
    static func migratedAddress(
        legacy: String, name: String, current: SwissAddress, alreadyMigrated: Bool
    ) -> SwissAddress? {
        guard !alreadyMigrated else { return nil }
        let text = legacy.trimmingCharacters(in: .whitespacesAndNewlines)
        let structuredIsEmpty = [current.street, current.postalCode, current.town]
            .allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard structuredIsEmpty, !text.isEmpty else { return nil }
        return SwissAddress(parsingLegacy: name, address: text)
    }
}
