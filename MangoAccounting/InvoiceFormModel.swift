// InvoiceFormModel.swift
//
// What the invoice form decides without drawing anything: the next invoice
// number, the autosaved invoice in progress, and what keeps an invoice from
// being generated (or deserves a warning). Kept apart from the view so it can
// be unit-tested.

import Foundation

// MARK: - Numbering

/// Invoice numbers of the form "RE-yyyyMMdd", then "RE-yyyyMMdd-1", "-2", …
/// for further invoices of the same day.
enum InvoiceNumbering {

    static let prefix = "RE-"

    private static let dayFormatter: DateFormatter = {
        // POSIX locale and the Gregorian calendar, so the digits and the year
        // never depend on the machine's settings; Swiss time, so an invoice
        // written abroad gets the Swiss date.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = FiscalCalendar.calendar
        formatter.timeZone = FiscalCalendar.timeZone
        formatter.dateFormat = "yyyyMMdd"
        return formatter
    }()

    /// "RE-20261122".
    static func dayStem(for date: Date) -> String {
        prefix + dayFormatter.string(from: date)
    }

    /// The number for the next invoice written on `date`: the day's stem if
    /// it was never issued, otherwise one more than the highest "-n" issued
    /// that day. `issued` is every number ever issued — deleted invoices
    /// included — so a number is never handed out twice. Compared trimmed and
    /// case-insensitively, as the archive's registry does.
    static func suggestedNumber(on date: Date, issued: [String]) -> String {
        let stem = dayStem(for: date)
        let key = stem.uppercased()
        let used = issued.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
        guard used.contains(key) || used.contains(where: { $0.hasPrefix(key + "-") }) else { return stem }

        let highest = used.reduce(0) { highest, number in
            guard number.hasPrefix(key + "-"), let n = Int(number.dropFirst(key.count + 1)), n > 0 else {
                return highest
            }
            return max(highest, n)
        }
        return "\(stem)-\(highest + 1)"
    }
}

// MARK: - Autosave

/// The new invoice being written, kept in the defaults so it survives leaving
/// the tab, quitting or a crash. Only the composer of new invoices uses it;
/// edits and copies opened from the archive are not autosaved.
enum InvoiceFormAutosave {

    static let storageKey = "invoiceFormInProgress"

    /// Where a stored draft that cannot be read is kept: the composer then
    /// starts empty, and its first autosave would otherwise write over it.
    static let unreadableKey = "invoiceFormInProgress-unreadable"

    static func load(from defaults: UserDefaults = .standard) -> InvoiceDraft? {
        guard let data = defaults.data(forKey: storageKey) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let draft = try? decoder.decode(InvoiceDraft.self, from: data) { return draft }
        // Kept once, unchanged; a later unreadable draft does not replace it.
        if defaults.object(forKey: unreadableKey) == nil {
            defaults.set(data, forKey: unreadableKey)
        }
        return nil
    }

    static func save(_ draft: InvoiceDraft, to defaults: UserDefaults = .standard) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(draft) else { return }
        defaults.set(data, forKey: storageKey)
    }

    static func clear(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: storageKey)
    }
}

// MARK: - Drafts

extension InvoiceLineItem {
    /// A row of the form that holds nothing: not printed, not saved.
    var isBlank: Bool {
        description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && amount == 0
    }
}

extension InvoiceDraft {

    /// The invoice as it is printed and archived: number and texts trimmed,
    /// empty rows dropped.
    var finalized: InvoiceDraft {
        var copy = self
        copy.number = number.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.lineItems = lineItems.filter { !$0.isBlank }
        copy.introText = introText.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.customMessage = customMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }

    /// Whether everything the form lets the user enter is still as in
    /// `baseline`, the invoice the form started with: the same number,
    /// invoice date (day), service date or period, payment term, language,
    /// VAT note and texts, no client and only empty rows. The issuer, VAT
    /// registration and reference mode come from the settings and do not
    /// count; nor does the due date, which follows from date and term.
    func hasSameEntries(as baseline: InvoiceDraft) -> Bool {
        let calendar = FiscalCalendar.calendar
        func sameDay(_ a: Date?, _ b: Date?) -> Bool {
            switch (a, b) {
            case (nil, nil): return true
            case let (a?, b?): return calendar.isDate(a, inSameDayAs: b)
            default: return false
            }
        }
        return Self.numberKey(number) == Self.numberKey(baseline.number)
            && sameDay(invoiceDate, baseline.invoiceDate)
            && sameDay(servicePeriodStart, baseline.servicePeriodStart)
            && sameDay(servicePeriodEnd, baseline.servicePeriodEnd)
            && paymentTermDays == baseline.paymentTermDays
            && language == baseline.language
            && isVATExempt == baseline.isVATExempt
            && introText == baseline.introText
            && customMessage == baseline.customMessage
            && client.isEmpty
            && lineItems.allSatisfy(\.isBlank)
    }

    /// Brings the fields that still hold the values the form started with up
    /// to date: the number becomes `suggestedNumber`, the invoice date `now`
    /// (with the due date following). A number or date the user changed is
    /// kept. `baseline` is updated to the new starting values.
    mutating func refreshUntouchedFields(baseline: inout InvoiceDraft, suggestedNumber: String, now: Date) {
        if Self.numberKey(number) == Self.numberKey(baseline.number) {
            number = suggestedNumber
            baseline.number = suggestedNumber
        }
        if FiscalCalendar.calendar.isDate(invoiceDate, inSameDayAs: baseline.invoiceDate) {
            invoiceDate = now
            updateDueDate()
            baseline.invoiceDate = now
            baseline.updateDueDate()
        }
    }

    /// An invoice number as the archive compares it: trimmed, any case.
    static func numberKey(_ number: String) -> String {
        number.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// Takes over the issuer's details, VAT registration and reference mode
    /// from the settings, as a new invoice does.
    mutating func applyCurrentSettings(_ settings: UserSettings) {
        applyIssuer(InvoiceIssuer(settings: settings), referenceMode: settings.referenceMode)
    }

    /// Takes over `issuer` with its VAT registration, and the reference mode.
    /// Rows without a VAT rate get the normal rate of the invoice date when
    /// the issuer is VAT-registered.
    mutating func applyIssuer(_ issuer: InvoiceIssuer, referenceMode: QRReferenceMode) {
        self.issuer = issuer
        vatRegistered = issuer.vatRegistered
        self.referenceMode = referenceMode.rawValue
        if vatRegistered {
            let rate = VATRates.rate(.normal, on: invoiceDate)
            for index in lineItems.indices where lineItems[index].vatRate == nil {
                lineItems[index].vatRate = rate
            }
        }
    }

    /// The due date that follows from the invoice date and the payment term.
    mutating func updateDueDate() {
        dueDate = InvoiceDraft.dueDate(from: invoiceDate, termDays: max(0, paymentTermDays))
    }
}

// MARK: - Checks

/// What the archive knows about invoice numbers, read once per check.
struct InvoiceNumberRegistry: Hashable {
    /// Numbers of the invoices in the archive.
    var archived: [String] = []
    /// Every number ever issued, deleted invoices included.
    var issued: [String] = []

    static func load(from store: DocumentStore) -> InvoiceNumberRegistry {
        InvoiceNumberRegistry(
            archived: store.listDocuments().filter { $0.type == .invoice }.map(\.number),
            issued: store.issuedNumbers()
        )
    }
}

/// What keeps an invoice from being generated, and what is worth a warning.
struct InvoiceFormCheck: Hashable {

    /// Prevents generating the PDF.
    enum Blocker: Hashable {
        case clientNameMissing
        case numberMissing
        case noLineItems
        /// A row with an amount but no description, by the number the form
        /// shows beside it (empty rows counted).
        case lineWithoutDescription(position: Int)
        case totalNotPositive
        case totalTooLarge
        case servicePeriodReversed
        /// The QR-bill cannot be built; see `qrProblems`.
        case qrBill
    }

    /// Worth knowing; does not prevent generating.
    enum Warning: Hashable {
        /// The QR-bill leaves "Payable by" blank for the client to fill in,
        /// because the debtor lacks fields it requires: `missing` are empty,
        /// `unusable` hold nothing the QR-bill can carry (characters outside
        /// its character set, or a country that is not a two-letter code).
        case clientAddressIncomplete(missing: [SwissAddress.Field], unusable: [SwissAddress.Field])
        /// Another archived invoice has exactly this number: saving asks
        /// before replacing it.
        case numberInArchive
        /// The number was issued before (its invoice may have been deleted).
        case numberIssuedBefore
        /// These issued invoices get the same QR or creditor reference.
        case referenceSharedWith([String])
        /// VAT-registered without a valid VAT number (MWSTG Art. 26 Abs. 2
        /// lit. a requires it on the invoice).
        case vatNumberMissing
        /// The invoice says "not subject to VAT", but the VAT turnover of
        /// `year`, the year before the invoice's, reached CHF 100'000: the
        /// business has been liable since 1 January (MWSTG Art. 14 Abs. 3).
        /// `vatRevenue` is the VAT turnover as booked; `convertedRevenue` the
        /// one converted to a full year, which reached the threshold, in the
        /// year the business started (MWSTV Art. 9 Abs. 3), nil otherwise.
        case vatThresholdReached(year: Int, vatRevenue: Double, convertedRevenue: Double? = nil)
        /// Too long for its place on the PDF, which cuts it off with "…".
        case textCut(CutText)
    }

    /// A text the PDF prints only in part.
    enum CutText: Hashable {
        /// The client's name or address, in the envelope window.
        case recipient
        /// The title, which carries the invoice number.
        case title
        /// A row's unit or description, by the number the form shows.
        case unit(position: Int)
        case description(position: Int)
        case introduction
        case closing
        /// The issuer's name or a contact line in the letterhead.
        case letterhead
    }

    var blockers: [Blocker] = []
    var warnings: [Warning] = []
    /// Why the QR-bill cannot be built, in the order to fix them.
    var qrProblems: [QRBillError] = []

    var canGenerate: Bool { blockers.isEmpty }

    /// Checks `draft` as it would be finalized. `ownNumber` is the number the
    /// invoice had when the edit started (nil for a new one): it is not a
    /// collision with itself. `previousYear` is the standing of the year
    /// before the invoice's against the thresholds
    /// (`ThresholdYearStanding.load`), nil when not known.
    init(draft: InvoiceDraft, registry: InvoiceNumberRegistry, ownNumber: String? = nil,
         previousYear: ThresholdYearStanding? = nil) {
        let invoice = draft.finalized

        if invoice.client.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            blockers.append(.clientNameMissing)
        }
        if invoice.number.isEmpty { blockers.append(.numberMissing) }
        if invoice.lineItems.isEmpty { blockers.append(.noLineItems) }
        // Counted over the form's rows, empty ones included, so the position
        // is the number shown beside the row.
        for (offset, item) in draft.lineItems.enumerated()
        where !item.isBlank && item.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            blockers.append(.lineWithoutDescription(position: offset + 1))
        }
        let total = Money.roundToCents(invoice.total)
        if !invoice.lineItems.isEmpty, total < SwissQRBuilder.amountRange.lowerBound {
            blockers.append(.totalNotPositive)
        }
        if total > SwissQRBuilder.amountRange.upperBound { blockers.append(.totalTooLarge) }
        if let start = invoice.servicePeriodStart, let end = invoice.servicePeriodEnd,
           FiscalCalendar.calendar.startOfDay(for: end) < FiscalCalendar.calendar.startOfDay(for: start) {
            blockers.append(.servicePeriodReversed)
        }

        // The amount has its own blockers above.
        qrProblems = SwissQRBuilder.problems(for: invoice).filter { $0 != .amountOutOfRange }
        if !qrProblems.isEmpty { blockers.append(.qrBill) }

        // Judged on the address as the QR code carries it (cleaned, country
        // uppercased), so the warning appears exactly when the debtor is left
        // out of the QR-bill.
        if !invoice.client.isEmpty, SwissQRBuilder.qrDebtor(invoice.client) == nil {
            let lacking = SwissQRBuilder.sanitized(invoice.client).missingFieldsForQR
            let isEmpty = { (field: SwissAddress.Field) in
                invoice.client.value(of: field).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            // An empty name has its own blocker.
            let missing = lacking.filter { isEmpty($0) && $0 != .name }
            let unusable = lacking.filter { !isEmpty($0) }
            if !missing.isEmpty || !unusable.isEmpty {
                warnings.append(.clientAddressIncomplete(missing: missing, unusable: unusable))
            }
        }

        let key = Self.key(invoice.number)
        let isOwnNumber = ownNumber.map { Self.key($0) == key } ?? false
        if !key.isEmpty, !isOwnNumber {
            if registry.archived.contains(invoice.number) {
                warnings.append(.numberInArchive)
            } else if registry.issued.contains(where: { Self.key($0) == key })
                        || registry.archived.contains(where: { Self.key($0) == key }) {
                warnings.append(.numberIssuedBefore)
            }
        }

        if !invoice.number.isEmpty {
            let others = (registry.issued + registry.archived).filter { number in
                ownNumber.map { Self.key($0) != Self.key(number) } ?? true
            }
            let shared = SwissQRBuilder.numbersSharingReference(
                with: invoice.number,
                among: Array(Set(others)).sorted(),
                iban: invoice.issuer.iban,
                mode: QRReferenceMode(rawValue: invoice.referenceMode) ?? .none,
                prefix: invoice.issuer.qrrPrefix
            )
            if !shared.isEmpty { warnings.append(.referenceSharedWith(shared)) }
        }

        if invoice.vatRegistered {
            let number = invoice.issuer.vatNumber.trimmingCharacters(in: .whitespaces).isEmpty
                ? invoice.issuer.uid : invoice.issuer.vatNumber
            if !UIDTools.isValid(number) { warnings.append(.vatNumberMissing) }
        }

        // The same standing as the dashboard and the annual report; only for
        // the year right before the invoice's.
        if draft.showsNotVATRegisteredNote, let previousYear,
           previousYear.year == FiscalCalendar.year(of: draft.invoiceDate) - 1,
           previousYear.isReached(.vatLiability) {
            // Both figures, as the dashboard and the report show them.
            warnings.append(.vatThresholdReached(
                year: previousYear.year, vatRevenue: previousYear.vatRevenue,
                convertedRevenue: previousYear.convertedVATRevenue
            ))
        }

        warnings += Self.cutTexts(in: draft).map(Warning.textCut)
    }

    /// The texts of `draft` the PDF would cut off, measured with the fonts,
    /// widths and line limits the PDF is drawn with. Rows are named by the
    /// number the form shows beside them.
    static func cutTexts(in draft: InvoiceDraft) -> [CutText] {
        let invoice = draft.finalized
        let content = InvoiceContent(draft: invoice)
        var cut: [CutText] = []

        let window = InvoiceMetrics.windowWidth
        let size = InvoiceType.recipientSize
        if !InvoiceTextFit.fits(content.recipientName, size: size, width: window,
                                lineLimit: InvoiceTextFit.recipientNameLineLimit)
            || !content.recipientAddress.allSatisfy({
                InvoiceTextFit.fits($0, size: size, width: window, lineLimit: InvoiceTextFit.recipientAddressLineLimit)
            }) {
            cut.append(.recipient)
        }
        if !InvoiceTextFit.fits(content.title, size: InvoiceType.titleSize, width: InvoiceMetrics.detailsWidth,
                                lineLimit: InvoiceTextFit.titleLineLimit, bold: true) {
            cut.append(.title)
        }

        if !InvoiceTextFit.letterheadFits(content) { cut.append(.letterhead) }

        let columns = content.columns
        for (offset, item) in draft.lineItems.enumerated() where InvoiceContent.isPrinted(item) {
            let unit = item.unit.trimmingCharacters(in: .whitespacesAndNewlines)
            if !InvoiceTextFit.fitsCell(unit, size: InvoiceType.tableSize, width: columns.unit) {
                cut.append(.unit(position: offset + 1))
            }
            let description = item.description.trimmingCharacters(in: .whitespacesAndNewlines)
            if !InvoiceTextFit.fits(description, size: InvoiceType.tableSize, width: columns.description,
                                    lineLimit: InvoiceTextFit.descriptionLineLimit) {
                cut.append(.description(position: offset + 1))
            }
        }

        let paragraph = InvoiceType.paragraphSize
        let limit = InvoiceTextFit.paragraphLineLimit
        if !InvoiceTextFit.fits(content.introduction, size: paragraph, width: InvoiceMetrics.contentWidth, lineLimit: limit) {
            cut.append(.introduction)
        }
        if !InvoiceTextFit.fits(content.closing, size: paragraph, width: InvoiceMetrics.contentWidth, lineLimit: limit) {
            cut.append(.closing)
        }
        return cut
    }

    private static func key(_ number: String) -> String {
        InvoiceDraft.numberKey(number)
    }
}
