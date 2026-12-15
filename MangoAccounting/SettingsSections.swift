// SettingsSections.swift
//
// The business-related sections of the Settings form. Each reads its keys with
// `@AppStorage` on the view itself, so what the user types is reflected at once
// in the validation messages (an `@AppStorage` inside an ObservableObject
// writes through but never refreshes a view).

import SwiftUI

// MARK: - Business

struct BusinessSettingsSection: View {
    @AppStorage("name") private var name = ""
    @AppStorage("firmName") private var firmName = ""
    @AppStorage("street") private var street = ""
    @AppStorage("buildingNumber") private var buildingNumber = ""
    @AppStorage("postalCode") private var postalCode = ""
    @AppStorage("town") private var town = ""
    @AppStorage("countryCode") private var countryCode = "CH"
    @AppStorage("uid") private var uid = ""
    @AppStorage("email") private var email = ""
    @AppStorage("phone") private var phone = ""
    @AppStorage("website") private var website = ""
    @AppStorage(UserSettings.addressPartsLeftOutKey) private var addressPartsLeftOut = ""
    /// "2026-03-16", empty when not set (`BusinessStart`).
    @AppStorage(BusinessStart.storageKey) private var businessStartText = ""

    private var businessStart: Binding<Date> {
        Self.startDate($businessStartText)
    }

    /// The date that the picker shows for the stored text ("2026-03-16"),
    /// and the text that it stores for the day picked. The picker shows
    /// Swiss time (`swissDateFormatting`), so both directions convert in
    /// Swiss time (`FiscalCalendar.calendar`). Converting in the Mac's own
    /// time zone instead would store the day before or after the day shown
    /// when a date is picked near midnight.
    static func startDate(_ text: Binding<String>) -> Binding<Date> {
        Binding(
            get: { BusinessStart.date(from: text.wrappedValue) ?? .now },
            set: { text.wrappedValue = BusinessStart.text(of: $0) }
        )
    }

    private var storedAddress: SwissAddress {
        SwissAddress(
            name: "", street: street, buildingNumber: buildingNumber,
            postalCode: postalCode, town: town, countryCode: countryCode
        )
    }

    private var address: Binding<SwissAddress> {
        Binding(
            get: { storedAddress },
            set: {
                addressPartsLeftOut = UserSettings.addressPartsLeftOut(
                    stored: addressPartsLeftOut, afterEditing: storedAddress, to: $0
                )
                street = $0.street
                buildingNumber = $0.buildingNumber
                postalCode = $0.postalCode
                town = $0.town
                countryCode = $0.countryCode
            }
        )
    }

    private var hasNoName: Bool {
        name.trimmingCharacters(in: .whitespaces).isEmpty
            && firmName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        Section {
            TextField("Name", text: $name, prompt: Text("Your full name"))
                .accessibilityIdentifier("settings-name")
            TextField("Company name", text: $firmName, prompt: Text("Only if in the commercial register"))
                .accessibilityIdentifier("settings-company-name")
            if hasNoName {
                FieldMessage("The QR-bill needs your name or company name.", kind: .warning)
            }
            SwissAddressFields(address: address, includesName: false, includesCountry: true, showsQRValidation: true,
                               identifierPrefix: "settings-address")
            legacyAddressNotice

            TextField("UID", text: $uid, prompt: Text(verbatim: "CHE-123.456.789"))
                .accessibilityIdentifier("settings-uid")
            uidMessage
            TextField("Email", text: $email)
                .accessibilityIdentifier("settings-email")
            TextField("Phone", text: $phone)
                .accessibilityIdentifier("settings-phone")
            TextField("Website", text: $website)
                .accessibilityIdentifier("settings-website")
            businessStartRow
        } header: {
            Text("Business")
        } footer: {
            Text("These details appear on invoices, the QR-bill and the annual report.")
        }
    }

    /// Parts of the address from version 1.2 that the conversion to the
    /// fields above left out, until the address is edited or this is hidden.
    @ViewBuilder private var legacyAddressNotice: some View {
        let parts = UserSettings.addressNoticeParts(stored: addressPartsLeftOut)
        if !parts.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                FieldMessage(
                    Text("These parts of your address from version 1.2 were not taken over into the fields above: \(parts.joined(separator: "; ")). Check that the address is complete."),
                    kind: .warning
                )
                Button("Hide Notice") { addressPartsLeftOut = "" }
                    .buttonStyle(.link)
                    .font(.callout)
                    .accessibilityIdentifier("settings-hide-address-notice")
            }
        }
    }

    /// Optional; only the first year needs it, for the VAT threshold. The
    /// label is the row's, in the app's language: a label inside the picker
    /// would be looked up in the picker's Swiss locale, German for frk.
    @ViewBuilder private var businessStartRow: some View {
        if BusinessStart.date(from: businessStartText) != nil {
            LabeledContent("Business started on") {
                HStack {
                    DatePicker("Business started on", selection: businessStart, displayedComponents: .date)
                        .labelsHidden()
                        .swissDateFormatting()
                        .accessibilityIdentifier("settings-business-start-date")
                    Button("Remove Date") { businessStartText = "" }
                        .accessibilityIdentifier("settings-business-start-remove")
                }
            }
            FieldMessage("In the year the business started, the VAT threshold counts the turnover converted to a full year (Art. 9 Abs. 3 MWSTV).", kind: .info)
        } else {
            LabeledContent("Business started on") {
                Button("Add Date") { businessStartText = BusinessStart.text(of: .now) }
                    .accessibilityIdentifier("settings-business-start-add")
            }
        }
    }

    @ViewBuilder private var uidMessage: some View {
        switch SettingsValidation.uidStatus(uid) {
        case .empty:
            EmptyView()
        case .invalid:
            FieldMessage("This UID is not valid. Check the digits (the last one is a check digit).")
        case .valid(let formatted):
            FieldMessage(Text("Valid UID:") + Text(verbatim: " \(formatted)"), kind: .info)
        }
    }
}

// MARK: - Payment

struct PaymentSettingsSection: View {
    @AppStorage("iban") private var iban = ""
    @AppStorage("qrReferenceMode") private var referenceModeRaw = QRReferenceMode.none.rawValue
    @AppStorage("qrrPrefix") private var qrrPrefix = ""

    private var status: IBANStatus { SettingsValidation.ibanStatus(iban) }

    var body: some View {
        Section {
            TextField("IBAN", text: $iban, prompt: Text(verbatim: "CH93 0076 2011 6238 5295 7"))
                .accessibilityIdentifier("settings-iban")
                .autocorrectionDisabled()
            ibanMessage

            if status == .qrIBAN {
                LabeledContent("Reference type") { Text("QR reference (required)") }
                TextField("QR reference prefix", text: $qrrPrefix, prompt: Text("Optional, digits only"))
                if !SettingsValidation.isValidQRRPrefix(qrrPrefix) {
                    FieldMessage("The prefix must be digits only, at most 16, to leave room for the invoice number.")
                }
            } else {
                Picker("Reference type", selection: $referenceModeRaw) {
                    Text("None").tag(QRReferenceMode.none.rawValue)
                    Text("Creditor reference (RF)").tag(QRReferenceMode.scor.rawValue)
                }
            }
        } header: {
            Text("Payment")
        } footer: {
            Text("The IBAN is printed on invoices and in the QR-bill. An account with a QR-IBAN always uses a QR reference built from the invoice number.")
        }
    }

    @ViewBuilder private var ibanMessage: some View {
        switch status {
        case .empty, .valid:
            if status == .valid {
                FieldMessage(verbatim: IBANTools.formatted(iban), kind: .info)
            }
        case .invalid:
            FieldMessage("This IBAN is not valid. Check the digits.")
        case .notSwissOrLiechtenstein:
            FieldMessage("A QR-bill needs a Swiss or Liechtenstein IBAN.", kind: .warning)
        case .qrIBAN:
            FieldMessage(
                Text("QR-IBAN detected:") + Text(verbatim: " \(IBANTools.formatted(iban)) ") + Text("Invoices use a QR reference."),
                kind: .info
            )
        }
    }
}

// MARK: - VAT

struct VATSettingsSection: View {
    @AppStorage("vatRegistered") private var vatRegistered = false
    @AppStorage("vatNumber") private var vatNumber = ""

    var body: some View {
        Section {
            Toggle("Registered for VAT (MWST)", isOn: $vatRegistered)
            if vatRegistered {
                TextField("VAT number", text: $vatNumber, prompt: Text(verbatim: "CHE-123.456.789"))
                switch SettingsValidation.uidStatus(vatNumber) {
                case .empty:
                    FieldMessage("Invoices of a VAT-registered business must show the VAT number.", kind: .warning)
                case .invalid:
                    FieldMessage("This UID is not valid. Check the digits (the last one is a check digit).")
                case .valid(let formatted):
                    FieldMessage(Text("Printed as:") + Text(verbatim: " \(formatted) MWST"), kind: .info)
                }
            }
        } header: {
            Text("VAT")
        } footer: {
            Text("Only a VAT-registered business may show VAT on an invoice. If you are not registered, VAT shown on an invoice would still be owed to the tax authority (Art. 27 MWSTG), so the app leaves it off. A business must register once its turnover from supplies in Switzerland and abroad reaches CHF 100’000 a year (Art. 10 Abs. 2 MWSTG). Supplies exempt under Art. 21 Abs. 2 MWSTG, such as medical treatment or teaching, and subsidies or donations do not count; mark their income categories as “Not VAT turnover” in Manage Categories. Services to foreign clients and exports count; do not mark them. When a business starts, the turnover expected in the next 12 months decides (Art. 9 Abs. 1 MWSTV); a first year that is not a full year is converted to a full year (Art. 9 Abs. 3 MWSTV). Buying more than CHF 10’000 of services in a calendar year from foreign companies that are not in the Swiss VAT register also makes a business liable, for the acquisition tax (Art. 45 MWSTG); the app does not check this.")
        }
    }
}

// MARK: - Invoices

struct InvoiceSettingsSection: View {
    @AppStorage("defaultInvoiceLanguage") private var invoiceLanguage = "de"
    @AppStorage("paymentTermDays") private var paymentTermDays = 30
    @AppStorage("showNotVATRegisteredNote") private var showNote = true
    @AppStorage("vatRegistered") private var vatRegistered = false
    @State private var paymentTermRefusal: NumberFieldRefusal?

    /// The term as typed, kept inside `SettingsValidation.paymentTermRange`.
    private var clampedPaymentTerm: Binding<Int> {
        Binding(
            get: { paymentTermDays },
            set: { paymentTermDays = SettingsValidation.clampedPaymentTerm($0) }
        )
    }

    var body: some View {
        Section {
            Picker("Invoice language", selection: $invoiceLanguage) {
                Text("German").tag("de")
                Text("English").tag("en")
                Text("French").tag("fr")
                Text("Italian").tag("it")
            }
            LabeledContent("Payment term") {
                // As in the invoice form. Refused text leaves the stored term
                // as it was before the typing.
                PaymentTermField(days: clampedPaymentTerm, refusal: $paymentTermRefusal)
            }
            NumberFieldMessage(refusal: paymentTermRefusal)
            Toggle("Note \"not VAT-registered\" on invoices", isOn: $showNote)
                .disabled(vatRegistered)
        } header: {
            Text("Invoices")
        } footer: {
            Text("The language and payment term are the defaults for a new invoice; each invoice can change them.")
        }
    }
}

// MARK: - Bookkeeping

struct BookkeepingSettingsSection: View {
    @AppStorage(FirstYearDepreciationRule.storageKey)
    private var ruleRaw = FirstYearDepreciationRule.defaultValue.rawValue
    @AppStorage("kilometreRate") private var kilometreRate = 0.75
    @State private var kilometreRateRefusal: NumberFieldRefusal?

    var body: some View {
        Section {
            Picker("Depreciation in the purchase year", selection: $ruleRaw) {
                ForEach(FirstYearDepreciationRule.allCases) { rule in
                    Text(rule.label).tag(rule.rawValue)
                }
            }
            Text("Cantons differ: some allow a full year's depreciation in the year of purchase, others require it pro rata for the months owned. Ask your cantonal tax office. A change applies to assets you record from now on; existing assets keep the rule they were recorded under.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            LabeledContent("Rate per kilometre") {
                HStack(spacing: 4) {
                    Text(verbatim: "CHF")
                    SwissNumberField("Rate per kilometre", value: $kilometreRate,
                                     format: .swissAmount(exactFractionDigits: 2), refusal: $kilometreRateRefusal)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 70)
                        .labelsHidden()
                }
            }
            NumberFieldMessage(refusal: kilometreRateRefusal)
            if !SettingsValidation.isValidKilometreRate(kilometreRate) {
                FieldMessage("Enter a rate between 0 and 5 CHF per kilometre.")
            }
        } header: {
            Text("Bookkeeping")
        } footer: {
            Text("Books, vouchers and statements must be kept for 10 years from the end of the fiscal year (Art. 958f OR). The app never deletes archived files on its own, and the change log records every change to transactions, assets, archived documents and closed years.")
        }
    }
}
