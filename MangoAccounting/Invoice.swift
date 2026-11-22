// Invoice.swift
//
// The editable source of an invoice.
//
// Before this existed, an invoice was only ever a rendered PDF plus five fields
// in the archive index: the line items, client address, due date, message and VAT
// flag lived in view state and were discarded the moment the form reset. Saving
// this alongside the PDF is what makes an invoice re-openable and re-exportable.
//
// Schema 2 (MangoAccounting 2.0) adds structured addresses, quantities, VAT and
// texts. Sidecars written by 1.x decode with defaults for everything new, and a
// schema-2 sidecar still carries every key 1.x requires (with its old meaning),
// so an older build can still open it.

import Foundation

/// One billable line on an invoice.
struct InvoiceLineItem: Identifiable, Hashable, Codable {
    var id: UUID
    var description: String
    var quantity: Double
    /// Free text such as "h", "Stk.", "Pauschal"; empty for none.
    var unit: String
    /// Price per unit in CHF; net of VAT when the issuer is VAT-registered.
    var unitPrice: Double
    /// VAT rate in percent for this line; only used when the issuer is
    /// VAT-registered.
    var vatRate: Double?

    /// quantity × unit price, rounded to the rappen. Setting it keeps the
    /// quantity and adjusts the unit price (quantity 1 when there is none).
    var amount: Double {
        get { Money.roundToCents(quantity * unitPrice) }
        set {
            if quantity == 0 { quantity = 1 }
            unitPrice = newValue / quantity
        }
    }

    /// A single-quantity line, as every line was before 2.0.
    init(id: UUID = UUID(), description: String = "", amount: Double = 0) {
        self.id = id
        self.description = description
        self.quantity = 1
        self.unit = ""
        self.unitPrice = amount
        self.vatRate = nil
    }

    init(
        id: UUID = UUID(),
        description: String = "",
        quantity: Double,
        unit: String = "",
        unitPrice: Double,
        vatRate: Double? = nil
    ) {
        self.id = id
        self.description = description
        self.quantity = quantity
        self.unit = unit
        self.unitPrice = unitPrice
        self.vatRate = vatRate
    }

    private enum CodingKeys: String, CodingKey {
        case id, description, amount, quantity, unit, unitPrice, vatRate
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        description = try container.decode(String.self, forKey: .description)
        if let price = try container.decodeIfPresent(Double.self, forKey: .unitPrice) {
            unitPrice = price
            quantity = try container.decodeIfPresent(Double.self, forKey: .quantity) ?? 1
        } else {
            // Schema 1: one amount per line.
            unitPrice = try container.decode(Double.self, forKey: .amount)
            quantity = 1
        }
        unit = try container.decodeIfPresent(String.self, forKey: .unit) ?? ""
        vatRate = try container.decodeIfPresent(Double.self, forKey: .vatRate)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(description, forKey: .description)
        // Written for 1.x readers, which know only the line amount.
        try container.encode(amount, forKey: .amount)
        try container.encode(quantity, forKey: .quantity)
        try container.encode(unit, forKey: .unit)
        try container.encode(unitPrice, forKey: .unitPrice)
        try container.encodeIfPresent(vatRate, forKey: .vatRate)
    }
}

/// The issuer's details as they stood when the invoice was written.
///
/// Snapshotted per invoice instead of read from `UserSettings` at render time.
/// Without this, re-exporting last year's invoice after changing your IBAN or
/// business address would quietly produce a document you never sent.
struct InvoiceIssuer: Hashable, Codable {
    /// Owner's name.
    var name: String
    /// Company name, if registered; empty otherwise.
    var firmName: String
    /// Postal address; its `name` is the creditor name for the QR-bill.
    var address: SwissAddress
    var uid: String
    /// UID of the VAT registration (printed as "CHE-… MWST").
    var vatNumber: String
    var vatRegistered: Bool
    var iban: String
    /// The bank-assigned customer prefix of QR references for a QR-IBAN,
    /// snapshotted with the IBAN: re-rendering an old invoice after a change
    /// of bank must pair the old QR-IBAN with the old prefix. Empty for none.
    var qrrPrefix: String
    var email: String
    var phone: String
    var website: String
    /// The free-text address exactly as a schema-1 sidecar stored it, kept
    /// because the parse into `address` drops lines it has no field for (see
    /// `SwissAddress.partsNotRepresented(inLegacy:)`). Nil for schema 2.
    var legacyAddress: String?

    init(
        name: String = "",
        firmName: String = "",
        address: SwissAddress = SwissAddress(),
        uid: String = "",
        vatNumber: String = "",
        vatRegistered: Bool = false,
        iban: String = "",
        qrrPrefix: String = "",
        email: String = "",
        phone: String = "",
        website: String = "",
        legacyAddress: String? = nil
    ) {
        self.name = name
        self.firmName = firmName
        self.address = address
        self.uid = uid
        self.vatNumber = vatNumber
        self.vatRegistered = vatRegistered
        self.iban = iban
        self.qrrPrefix = qrrPrefix
        self.email = email
        self.phone = phone
        self.website = website
        self.legacyAddress = legacyAddress
    }

    /// Schema-1 shape: a free-text address, parsed into the structured one.
    init(name: String, address: String, uid: String = "", iban: String = "") {
        self.init(
            name: name,
            address: SwissAddress(parsingLegacy: name, address: address),
            uid: uid,
            iban: iban
        )
    }

    init(settings: UserSettings) {
        self.init(
            name: settings.name,
            firmName: settings.firmName,
            address: settings.issuerAddress,
            uid: settings.uid,
            vatNumber: settings.vatNumber,
            vatRegistered: settings.vatRegistered,
            iban: settings.iban,
            qrrPrefix: settings.qrrPrefix,
            email: settings.email,
            phone: settings.phone,
            website: settings.website
        )
    }

    /// The name printed as the business: the firm name if set, else the owner.
    var displayName: String {
        firmName.trimmingCharacters(in: .whitespaces).isEmpty ? name : firmName
    }

    /// Parts of the schema-1 address text that `address` lost in the parse;
    /// empty when nothing was lost or there is no schema-1 text.
    var legacyAddressPartsDropped: [String] {
        legacyAddress.map { address.partsNotRepresented(inLegacy: $0) } ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case name, firmName
        case address            // schema 1: free text; still written for 1.x readers
        case structuredAddress  // schema 2
        case uid, vatNumber, vatRegistered, iban, qrrPrefix, email, phone, website
        case legacyAddress
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        firmName = try container.decodeIfPresent(String.self, forKey: .firmName) ?? ""
        if let structured = try container.decodeIfPresent(SwissAddress.self, forKey: .structuredAddress) {
            address = structured
            legacyAddress = try container.decodeIfPresent(String.self, forKey: .legacyAddress)
        } else {
            let legacy = try container.decodeIfPresent(String.self, forKey: .address) ?? ""
            address = SwissAddress(parsingLegacy: name, address: legacy)
            legacyAddress = legacy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : legacy
        }
        uid = try container.decodeIfPresent(String.self, forKey: .uid) ?? ""
        vatNumber = try container.decodeIfPresent(String.self, forKey: .vatNumber) ?? ""
        vatRegistered = try container.decodeIfPresent(Bool.self, forKey: .vatRegistered) ?? false
        iban = try container.decodeIfPresent(String.self, forKey: .iban) ?? ""
        qrrPrefix = try container.decodeIfPresent(String.self, forKey: .qrrPrefix) ?? ""
        email = try container.decodeIfPresent(String.self, forKey: .email) ?? ""
        phone = try container.decodeIfPresent(String.self, forKey: .phone) ?? ""
        website = try container.decodeIfPresent(String.self, forKey: .website) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(firmName, forKey: .firmName)
        try container.encode(address.addressLines.joined(separator: ", "), forKey: .address)
        try container.encode(address, forKey: .structuredAddress)
        try container.encode(uid, forKey: .uid)
        try container.encode(vatNumber, forKey: .vatNumber)
        try container.encode(vatRegistered, forKey: .vatRegistered)
        try container.encode(iban, forKey: .iban)
        try container.encode(qrrPrefix, forKey: .qrrPrefix)
        try container.encode(email, forKey: .email)
        try container.encode(phone, forKey: .phone)
        try container.encode(website, forKey: .website)
        try container.encodeIfPresent(legacyAddress, forKey: .legacyAddress)
    }
}

/// VAT at one rate on an invoice.
struct VATBreakdownLine: Hashable {
    /// Percent.
    let rate: Double
    /// Sum of the rounded net line amounts at this rate.
    let base: Double
    /// VAT on `base`, rounded to the rappen.
    let vat: Double
}

/// Everything needed to re-render an invoice exactly as it was saved.
struct InvoiceDraft: Hashable, Codable {

    /// Shape written by this build. 1 = MangoAccounting 1.x, 2 = 2.0.
    static let currentSchemaVersion = 2

    /// Shape the draft was read from (1 for a sidecar written by 1.x); always
    /// written as `currentSchemaVersion`.
    var schemaVersion: Int
    var number: String
    var invoiceDate: Date
    var dueDate: Date
    /// "de", "en", "fr" or "it": the language of the PDF and the QR-bill.
    var language: String
    /// Recipient with structured address.
    var client: SwissAddress
    /// Start and end of the service period; only the start for a single date.
    var servicePeriodStart: Date?
    var servicePeriodEnd: Date?
    /// Optional text above the line items.
    var introText: String
    /// Closing text below the totals.
    var customMessage: String
    var paymentTermDays: Int
    /// Snapshot of the VAT registration when the invoice was written; VAT is
    /// only calculated and shown when true.
    var vatRegistered: Bool
    /// Schema-1 flag: print the "not subject to VAT" note.
    var isVATExempt: Bool
    /// Raw value of `QRReferenceMode` when the invoice was written.
    var referenceMode: String
    var lineItems: [InvoiceLineItem]
    var issuer: InvoiceIssuer
    /// The client address text exactly as a schema-1 sidecar stored it. The
    /// parse into `client` drops what a structured address has no field for
    /// (a contact line such as "z.Hd. Frau Muster", a post box next to a
    /// street), so the text is kept and written back unchanged until the user
    /// confirms the structured address (`confirmClientAddress()`). Nil for an
    /// invoice written by 2.0.
    var legacyClientAddress: String?

    /// Schema-1 initialiser: the client is given as name plus free text, which
    /// is parsed into the structured address.
    init(
        schemaVersion: Int = InvoiceDraft.currentSchemaVersion,
        number: String = "",
        invoiceDate: Date = .now,
        dueDate: Date = InvoiceDraft.defaultDueDate(from: .now),
        clientName: String = "",
        clientAddress: String = "",
        customMessage: String = "",
        isVATExempt: Bool = false,
        lineItems: [InvoiceLineItem] = [InvoiceLineItem()],
        issuer: InvoiceIssuer = InvoiceIssuer()
    ) {
        self.schemaVersion = schemaVersion
        self.number = number
        self.invoiceDate = invoiceDate
        self.dueDate = dueDate
        self.language = "de"
        self.client = SwissAddress(parsingLegacy: clientName, address: clientAddress)
        self.servicePeriodStart = nil
        self.servicePeriodEnd = nil
        self.introText = ""
        self.customMessage = customMessage
        self.paymentTermDays = Self.days(from: invoiceDate, to: dueDate)
        self.vatRegistered = false
        self.isVATExempt = isVATExempt
        self.referenceMode = QRReferenceMode.none.rawValue
        self.lineItems = lineItems
        self.issuer = issuer
    }

    init(
        number: String = "",
        invoiceDate: Date = .now,
        dueDate: Date? = nil,
        language: String = "de",
        client: SwissAddress,
        servicePeriodStart: Date? = nil,
        servicePeriodEnd: Date? = nil,
        introText: String = "",
        customMessage: String = "",
        paymentTermDays: Int = InvoiceDraft.defaultPaymentTermDays,
        vatRegistered: Bool = false,
        isVATExempt: Bool = false,
        referenceMode: String = QRReferenceMode.none.rawValue,
        lineItems: [InvoiceLineItem] = [InvoiceLineItem()],
        issuer: InvoiceIssuer = InvoiceIssuer()
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.number = number
        self.invoiceDate = invoiceDate
        self.dueDate = dueDate ?? Self.dueDate(from: invoiceDate, termDays: paymentTermDays)
        self.language = language
        self.client = client
        self.servicePeriodStart = servicePeriodStart
        self.servicePeriodEnd = servicePeriodEnd
        self.introText = introText
        self.customMessage = customMessage
        self.paymentTermDays = paymentTermDays
        self.vatRegistered = vatRegistered
        self.isVATExempt = isVATExempt
        self.referenceMode = referenceMode
        self.lineItems = lineItems
        self.issuer = issuer
    }

    // MARK: - Schema-1 accessors

    /// The client's name; same as `client.name`.
    var clientName: String {
        get { client.name }
        set { client.name = newValue }
    }

    /// The client's address lines joined with ", ", as schema 1 stored it.
    var clientAddress: String {
        client.addressLines.joined(separator: ", ")
    }

    /// Parts of the schema-1 client address that the structured address lost
    /// in the parse; empty when nothing was lost or there is no schema-1 text.
    /// An editor shows them next to the structured fields for confirmation.
    var legacyClientAddressPartsDropped: [String] {
        legacyClientAddress.map { client.partsNotRepresented(inLegacy: $0) } ?? []
    }

    /// Marks the structured client address as checked by the user: the
    /// schema-1 text is no longer kept.
    mutating func confirmClientAddress() {
        legacyClientAddress = nil
    }

    // MARK: - Starting a new invoice

    /// A new invoice as the form starts one, from the settings: issuer
    /// snapshot (including the QR-reference prefix), language, payment term,
    /// VAT registration, reference mode and the "not VAT-registered" note.
    static func newInvoice(number: String = "", invoiceDate: Date = .now, settings: UserSettings) -> InvoiceDraft {
        newInvoice(
            number: number,
            invoiceDate: invoiceDate,
            issuer: InvoiceIssuer(settings: settings),
            language: settings.defaultInvoiceLanguage,
            paymentTermDays: settings.paymentTermDays,
            showNotVATRegisteredNote: settings.showNotVATRegisteredNote,
            referenceMode: settings.referenceMode
        )
    }

    /// A new invoice from explicit values. VAT follows the issuer's
    /// registration. `isVATExempt` — the schema-1 name of the flag that prints
    /// the "not subject to VAT" note — is set only for an issuer that is not
    /// registered and wants the note.
    static func newInvoice(
        number: String = "",
        invoiceDate: Date = .now,
        issuer: InvoiceIssuer,
        language: String = "de",
        paymentTermDays: Int = InvoiceDraft.defaultPaymentTermDays,
        showNotVATRegisteredNote: Bool = true,
        referenceMode: QRReferenceMode = .none
    ) -> InvoiceDraft {
        InvoiceDraft(
            number: number,
            invoiceDate: invoiceDate,
            language: language,
            client: SwissAddress(),
            paymentTermDays: paymentTermDays,
            vatRegistered: issuer.vatRegistered,
            isVATExempt: !issuer.vatRegistered && showNotVATRegisteredNote,
            referenceMode: referenceMode.rawValue,
            issuer: issuer
        )
    }

    /// Whether the PDF prints the "not subject to VAT" note: only for an
    /// issuer that is not VAT-registered (a registered one shows VAT instead).
    var showsNotVATRegisteredNote: Bool {
        !vatRegistered && isVATExempt
    }

    // MARK: - Totals

    /// Sum of the rounded line amounts (net of VAT when VAT-registered).
    ///
    /// Negative lines are included, so a discount row actually reduces the
    /// total. Each line is summed *after* rounding, which is what makes the
    /// printed column add up to the printed total.
    var subtotal: Double {
        Money.sumOfRounded(lineItems.map(\.amount))
    }

    /// VAT per rate, highest rate first; empty unless VAT-registered.
    var vatBreakdown: [VATBreakdownLine] {
        guard vatRegistered else { return [] }
        var bases: [Double: [Double]] = [:]
        for item in lineItems {
            guard let rate = item.vatRate, rate > 0 else { continue }
            bases[rate, default: []].append(item.amount)
        }
        return bases.keys.sorted(by: >).map { rate in
            let base = Money.sumOfRounded(bases[rate] ?? [])
            return VATBreakdownLine(rate: rate, base: base, vat: VATRates.vat(onNet: base, ratePercent: rate))
        }
    }

    var vatTotal: Double {
        Money.sumOfRounded(vatBreakdown.map(\.vat))
    }

    /// Amount payable: subtotal plus VAT.
    var total: Double {
        Money.roundToCents(subtotal + vatTotal)
    }

    // MARK: - Dates

    /// Standard payment window used for a new invoice.
    static let defaultPaymentTermDays = 30

    static func defaultDueDate(from date: Date) -> Date {
        dueDate(from: date, termDays: defaultPaymentTermDays)
    }

    /// The day `termDays` days after `date`, counted in Swiss time.
    static func dueDate(from date: Date, termDays: Int) -> Date {
        FiscalCalendar.calendar.date(byAdding: .day, value: termDays, to: date) ?? date
    }

    /// Whole days between two dates in Swiss time (never negative).
    static func days(from start: Date, to end: Date) -> Int {
        let calendar = FiscalCalendar.calendar
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)
        ).day ?? 0
        return max(0, days)
    }

    // MARK: - Coding

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, number, invoiceDate, dueDate
        case clientName, clientAddress   // schema 1
        case client                      // schema 2
        case language, servicePeriodStart, servicePeriodEnd, introText
        case customMessage, paymentTermDays, vatRegistered, isVATExempt, referenceMode
        case lineItems, issuer
        case legacyClientAddress
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        number = try container.decode(String.self, forKey: .number)
        invoiceDate = try container.decode(Date.self, forKey: .invoiceDate)
        dueDate = try container.decode(Date.self, forKey: .dueDate)
        if let structured = try container.decodeIfPresent(SwissAddress.self, forKey: .client) {
            client = structured
            legacyClientAddress = try container.decodeIfPresent(String.self, forKey: .legacyClientAddress)
        } else {
            let legacy = try container.decodeIfPresent(String.self, forKey: .clientAddress) ?? ""
            client = SwissAddress(
                parsingLegacy: try container.decodeIfPresent(String.self, forKey: .clientName) ?? "",
                address: legacy
            )
            legacyClientAddress = legacy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : legacy
        }
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "de"
        servicePeriodStart = try container.decodeIfPresent(Date.self, forKey: .servicePeriodStart)
        servicePeriodEnd = try container.decodeIfPresent(Date.self, forKey: .servicePeriodEnd)
        introText = try container.decodeIfPresent(String.self, forKey: .introText) ?? ""
        customMessage = try container.decodeIfPresent(String.self, forKey: .customMessage) ?? ""
        paymentTermDays = try container.decodeIfPresent(Int.self, forKey: .paymentTermDays)
            ?? Self.days(from: invoiceDate, to: dueDate)
        vatRegistered = try container.decodeIfPresent(Bool.self, forKey: .vatRegistered) ?? false
        isVATExempt = try container.decodeIfPresent(Bool.self, forKey: .isVATExempt) ?? false
        referenceMode = try container.decodeIfPresent(String.self, forKey: .referenceMode)
            ?? QRReferenceMode.none.rawValue
        lineItems = try container.decodeIfPresent([InvoiceLineItem].self, forKey: .lineItems) ?? []
        issuer = try container.decodeIfPresent(InvoiceIssuer.self, forKey: .issuer) ?? InvoiceIssuer()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.currentSchemaVersion, forKey: .schemaVersion)
        try container.encode(number, forKey: .number)
        try container.encode(invoiceDate, forKey: .invoiceDate)
        try container.encode(dueDate, forKey: .dueDate)
        try container.encode(client.name, forKey: .clientName)
        try container.encode(clientAddress, forKey: .clientAddress)
        try container.encode(client, forKey: .client)
        try container.encode(language, forKey: .language)
        try container.encodeIfPresent(servicePeriodStart, forKey: .servicePeriodStart)
        try container.encodeIfPresent(servicePeriodEnd, forKey: .servicePeriodEnd)
        try container.encode(introText, forKey: .introText)
        try container.encode(customMessage, forKey: .customMessage)
        try container.encode(paymentTermDays, forKey: .paymentTermDays)
        try container.encode(vatRegistered, forKey: .vatRegistered)
        try container.encode(isVATExempt, forKey: .isVATExempt)
        try container.encode(referenceMode, forKey: .referenceMode)
        try container.encode(lineItems, forKey: .lineItems)
        try container.encode(issuer, forKey: .issuer)
        try container.encodeIfPresent(legacyClientAddress, forKey: .legacyClientAddress)
    }
}
