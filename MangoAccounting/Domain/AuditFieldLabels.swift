// AuditFieldLabels.swift
//
// Names for the keys in change-log details: the Core Data attribute names of
// transactions and assets (in "changes" and "snapshot") and the keys archive,
// payment and fiscal-year events write. One table for the per-entry history,
// the change-log viewer and exports, so they name a field the same way.

import Foundation

enum AuditField {

    /// key → (English localisation key, German export label)
    private static let labels: [String: (en: String, de: String)] = [
        // The keys events record besides the attributes and archive keys
        // below: the frame of the details, the receipt of an update, invoice
        // amounts and years, the balance-sheet figures of a year (as on the
        // balance-sheet card) and the counts of an export.
        // AuditFieldCoverageTests records one event of each kind and fails
        // on any key without a label.
        "id": ("ID", "ID"),
        "snapshot": ("Saved values", "Gespeicherte Werte"),
        "changes": ("Changes", "Änderungen"),
        "change": ("Receipt change", "Belegänderung"),
        "previousFilename": ("Previous receipt file", "Frühere Beleg-Datei"),
        "newFilename": ("New receipt file", "Neue Beleg-Datei"),
        "total": ("Invoice amount", "Rechnungsbetrag"),
        "dueDate": ("Due date", "Fälligkeitsdatum"),
        "fiscalYear": ("Fiscal year", "Geschäftsjahr"),
        "affectedYears": ("Affected fiscal years", "Betroffene Geschäftsjahre"),
        "liquidAssets": ("Liquid assets (bank and cash)", "Flüssige Mittel (Bank und Kasse)"),
        "otherReceivables": ("Receivables not invoiced in the app", "Forderungen ohne Rechnung aus der App"),
        "payables": ("Unpaid supplier invoices", "Unbezahlte Lieferantenrechnungen"),
        "liabilities": ("Loans and other liabilities", "Darlehen und übrige Verbindlichkeiten"),
        "openingLiquidAssets": ("Liquid assets on 1 January", "Flüssige Mittel per 1. Januar"),
        "openingOtherReceivables": ("Receivables not invoiced in the app on 1 January", "Forderungen ohne Rechnung aus der App per 1. Januar"),
        "openingPayables": ("Unpaid supplier invoices on 1 January", "Unbezahlte Lieferantenrechnungen per 1. Januar"),
        "openingLiabilities": ("Loans and other liabilities on 1 January", "Darlehen und übrige Verbindlichkeiten per 1. Januar"),
        "treatDifferenceAsPrivate": ("Show the difference as private", "Differenz als privat ausweisen"),
        "bookings": ("Exported transactions", "Exportierte Buchungen"),
        "assets": ("Exported assets", "Exportierte Anlagen"),
        "receipts": ("Exported receipts", "Exportierte Belege"),
        "archiveFiles": ("Exported archive files", "Exportierte Archivdateien"),
        "skipped": ("Skipped files", "Übersprungene Dateien"),
        // Transactions
        "amount": ("Amount", "Betrag"),
        "billFilename": ("Receipt file", "Beleg-Datei"),
        "billType": ("Receipt type", "Belegart"),
        "carKilometers": ("Kilometres", "Kilometer"),
        "category": ("Category", "Kategorie"),
        "counterparty": ("Counterparty", "Gegenpartei"),
        "createdAt": ("Created", "Erfasst"),
        "currencyCode": ("Currency", "Währung"),
        "date": ("Date", "Datum"),
        "details": ("Description", "Beschreibung"),
        "linkedInvoiceNumber": ("Linked invoice", "Verknüpfte Rechnung"),
        "modifiedAt": ("Changed", "Geändert"),
        "originalAmount": ("Original amount", "Originalbetrag"),
        "tripDetails": ("Trip details", "Fahrt"),
        "type": ("Type", "Art"),
        "voucherNumber": ("Voucher No.", "Beleg-Nr."),
        "voucherYear": ("Voucher year", "Belegjahr"),
        "receipt": ("Receipt", "Beleg"),
        // Assets
        "name": ("Name", "Name"),
        "purchaseDate": ("Purchase date", "Kaufdatum"),
        "purchasePrice": ("Purchase price", "Kaufpreis"),
        "originalPrice": ("Original price", "Originalpreis"),
        "depreciationRate": ("Depreciation rate", "Abschreibungssatz"),
        "isLinear": ("Linear", "Linear"),
        "assetClass": ("Asset class", "Anlageklasse"),
        "firstYearRule": ("First-year rule", "Regel für Anschaffungs- und Abgangsjahr"),
        "disposalDate": ("Disposal date", "Abgangsdatum"),
        "disposalKind": ("Disposal", "Abgang"),
        "disposalProceeds": ("Disposal proceeds", "Erlös aus Abgang"),
        "privateUseFlatRate": ("Private use flat rate", "Privatanteil pauschal"),
        "purchasePriceIncludesVAT": ("Price includes VAT", "Kaufpreis inkl. MWST"),
        "notes": ("Notes", "Notizen"),
        // Archive, payments, fiscal years
        "fileName": ("File", "Datei"),
        "sha256": ("Checksum (SHA-256)", "Prüfsumme (SHA-256)"),
        "replaced": ("Replaced", "Ersetzt"),
        "previousNumber": ("Previous number", "Frühere Nummer"),
        "previousFileName": ("Previous file", "Frühere Datei"),
        "previousSha256": ("Previous checksum", "Frühere Prüfsumme"),
        "previousSource": ("Previous invoice data", "Frühere Rechnungsdaten"),
        "source": ("Invoice data", "Rechnungsdaten"),
        "reason": ("Reason", "Grund"),
        "replacedBy": ("Replaced by", "Ersetzt durch"),
        "overwrote": ("Overwrote", "Überschrieb"),
        "sharedFileKept": ("Shared file kept", "Gemeinsame Datei behalten"),
        "paidDate": ("Paid on", "Bezahlt am"),
        "previousPaidDate": ("Previous payment date", "Früheres Zahlungsdatum"),
        "previousAmount": ("Previous amount", "Früherer Betrag"),
        "cancelledDate": ("Cancelled on", "Storniert am"),
        "tracked": ("Status tracked", "Status erfasst"),
        "closedAt": ("Closed on", "Abgeschlossen am"),
        // A closed year's entry that could not be read, as it was stored.
        "storedEntry": ("Stored entry", "Gespeicherter Eintrag"),
        "closedYear": ("Closed fiscal year", "Abgeschlossenes Geschäftsjahr"),
        "voucherNumbersAssigned": ("Voucher numbers assigned", "Vergebene Belegnummern"),
        "perYear": ("Per year", "Pro Jahr"),
        // The year-end lists behind the balance-sheet figures
        // ("Bilanzwerte <year>"); the totals have their own keys.
        "liquidAssetsLines": ("List of liquid assets", "Aufstellung flüssige Mittel"),
        "otherReceivablesLines": ("List of receivables not invoiced in the app", "Aufstellung Forderungen ohne Rechnung aus der App"),
        "payablesLines": ("List of unpaid supplier invoices", "Aufstellung unbezahlte Lieferantenrechnungen"),
        "liabilitiesLines": ("List of loans and other liabilities", "Aufstellung Darlehen und übrige Verbindlichkeiten"),
        "openingLiquidAssetsLines": ("List of liquid assets on 1 January", "Aufstellung flüssige Mittel per 1. Januar"),
        "openingOtherReceivablesLines": ("List of receivables not invoiced in the app on 1 January", "Aufstellung Forderungen ohne Rechnung aus der App per 1. Januar"),
        "openingPayablesLines": ("List of unpaid supplier invoices on 1 January", "Aufstellung unbezahlte Lieferantenrechnungen per 1. Januar"),
        "openingLiabilitiesLines": ("List of loans and other liabilities on 1 January", "Aufstellung Darlehen und übrige Verbindlichkeiten per 1. Januar"),
        // The stock of goods and materials ("Bilanzwerte <year>") and the
        // goods taken for private use ("Naturalbezüge <year>"), with lists.
        "stock": ("Stock of goods and materials", "Waren- und Materialvorräte"),
        "openingStock": ("Stock of goods and materials on 1 January", "Waren- und Materialvorräte per 1. Januar"),
        "ownGoodsUse": ("Private use of own goods", "Naturalbezüge aus dem eigenen Geschäft"),
        "stockLines": ("List of the stock of goods and materials", "Aufstellung Waren- und Materialvorräte"),
        "openingStockLines": ("List of the stock of goods and materials on 1 January", "Aufstellung Waren- und Materialvorräte per 1. Januar"),
        "ownGoodsUseLines": ("List of own goods for private use", "Aufstellung Naturalbezüge"),
        // The mark of a category (Manage Categories).
        "categoryMark": ("Category mark", "Kennzeichnung der Kategorie"),
    ]

    /// The English localisation key for `key`, or nil for a key without a
    /// label (show it raw, verbatim).
    static func labelKey(for key: String) -> String? {
        labels[key]?.en
    }

    /// `key`'s label in the language chosen in Settings; the raw key when it
    /// has none.
    static func localizedLabel(for key: String, language: String = AppLanguage.current) -> String {
        guard let english = labelKey(for: key) else { return key }
        return AppLanguage.localized(english, language: language)
    }

    /// `key`'s German label for exports; the raw key when it has none.
    static func germanLabel(for key: String) -> String {
        labels[key]?.de ?? key
    }

    /// Every key with a label.
    static var knownKeys: Set<String> { Set(labels.keys) }
}

/// One changed field of an "update" event: old and new value as text.
struct AuditFieldChange: Identifiable, Hashable {
    let key: String
    /// The value before; nil when it was empty.
    let oldValue: String?
    /// The value after; nil when it is empty.
    let newValue: String?

    var id: String { key }
}

extension AuditEvent {

    /// `details` decoded from JSON; empty when there are none.
    var detailsObject: [String: Any] {
        guard let text = details, let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return object
    }

    /// The changed fields of an "update" event, ordered by key. Dates are as
    /// logged (ISO 8601, Swiss time); numbers and booleans as JSON text.
    var fieldChanges: [AuditFieldChange] {
        guard let changes = detailsObject["changes"] as? [String: Any] else { return [] }
        return changes.keys.sorted().compactMap { key in
            guard let change = changes[key] as? [String: Any] else { return nil }
            return AuditFieldChange(
                key: key,
                oldValue: Self.text(of: change["old"]),
                newValue: Self.text(of: change["new"])
            )
        }
    }

    /// The details as text for the change-log CSV, in German like the other CSV
    /// exports: "Feld: alt → neu" for every changed field of an update, then
    /// "Feld: Wert" for the other plain values and one line with the saved
    /// values of a deleted record. One line per item; an empty value is "–".
    /// Nested values other than the two above are left to the raw JSON column.
    var readableDetails: String {
        var lines: [String] = []
        if let changes = detailsObject["changes"] as? [String: Any] {
            for key in changes.keys.sorted() {
                guard let change = changes[key] as? [String: Any] else { continue }
                let old = Self.readableValue(change["old"], key: key) ?? "–"
                let new = Self.readableValue(change["new"], key: key) ?? "–"
                lines.append("\(AuditField.germanLabel(for: key)): \(old) → \(new)")
            }
        }
        let details = detailsObject
        for key in details.keys.sorted() where key != "changes" && key != "snapshot" {
            if key == "receipt", let receipt = details[key] as? [String: Any] {
                lines.append(Self.readableReceipt(receipt))
            } else if let text = Self.plainText(of: details[key], key: key) {
                lines.append("\(AuditField.germanLabel(for: key)): \(text)")
            }
        }
        if let snapshot = details["snapshot"] as? [String: Any] {
            let values = snapshot.keys.sorted().filter { !Self.snapshotSkippedKeys.contains($0) }.compactMap { key in
                Self.plainText(of: snapshot[key], key: key).map { "\(AuditField.germanLabel(for: key)) = \($0)" }
            }
            if !values.isEmpty {
                lines.append("\(AuditField.germanLabel(for: "snapshot")): " + values.joined(separator: "; "))
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Keys that identify or time-stamp a record; they say nothing about what it was.
    private static let snapshotSkippedKeys: Set<String> = ["id", "createdAt", "modifiedAt"]

    private static let moneyKeys: Set<String> = [
        "amount", "originalAmount", "purchasePrice", "originalPrice", "disposalProceeds", "total",
        "previousAmount", "liquidAssets", "otherReceivables", "payables", "liabilities",
        "openingLiquidAssets", "openingOtherReceivables", "openingPayables", "openingLiabilities",
        "stock", "openingStock", "ownGoodsUse",
    ]
    private static let dateKeys: Set<String> = [
        "date", "purchaseDate", "disposalDate", "dueDate", "paidDate", "previousPaidDate",
        "cancelledDate", "closedAt",
    ]
    private static let booleanKeys: Set<String> = [
        "isLinear", "purchasePriceIncludesVAT", "privateUseFlatRate", "tracked", "sharedFileKept",
        "treatDifferenceAsPrivate", "replaced",
    ]

    private static let isoParser: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// One value as German text for the field `key`: amounts to the rappen,
    /// dates as dd.MM.yyyy, booleans as ja/nein and stored raw values (kind,
    /// category, class, rule, disposal) by their German name. nil for an empty value.
    static func readableValue(_ value: Any?, key: String) -> String? {
        guard let raw = text(of: value) else { return nil }
        if booleanKeys.contains(key), let number = value as? NSNumber { return number.boolValue ? "ja" : "nein" }
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue ? "ja" : "nein"
        }
        if moneyKeys.contains(key), let number = value as? NSNumber { return SwissFormat.plain(number.doubleValue) }
        if dateKeys.contains(key), let date = isoParser.date(from: raw) { return CSVFormat.date(date) }
        switch key {
        case "type": return TransactionKind(rawValue: raw)?.germanLabel ?? raw
        case "disposalKind": return AssetDisposalKind(rawValue: raw)?.germanLabel ?? raw
        case "assetClass": return AssetClass(rawValue: raw)?.germanLabel ?? raw
        case "firstYearRule":
            switch FirstYearDepreciationRule(rawValue: raw) {
            case .fullYear?: return "Volles Jahr"
            case .proRataMonths?: return "Anteilig nach Monaten"
            case nil: return raw
            }
        case "category": return CategoryDisplay.germanName(raw)
        case "categoryMark": return CategoryMark(rawValue: raw)?.germanLabel ?? raw
        case "change": return receiptChangeText(raw)
        default: return raw
        }
    }

    private static func receiptChangeText(_ change: String) -> String {
        switch change {
        case "added": return "hinzugefügt"
        case "removed": return "entfernt"
        case "replaced": return "ersetzt"
        default: return change
        }
    }

    /// "Beleg: ersetzt (alt.pdf → neu.pdf)"; the file names are left out when there are none.
    private static func readableReceipt(_ receipt: [String: Any]) -> String {
        let change = (receipt["change"] as? String).map(receiptChangeText) ?? "–"
        var text = "\(AuditField.germanLabel(for: "receipt")): \(change)"
        let old = receipt["previousFilename"] as? String
        let new = receipt["newFilename"] as? String
        if old != nil || new != nil { text += " (\(old ?? "–") → \(new ?? "–"))" }
        return text
    }

    /// A string, number, boolean or flat list of those as text; nil for anything nested.
    private static func plainText(of value: Any?, key: String) -> String? {
        switch value {
        case is [String: Any]: return nil
        case let list as [Any]:
            let items = list.compactMap { $0 is [String: Any] || $0 is [Any] ? nil : text(of: $0) }
            return items.count == list.count ? items.joined(separator: ", ") : nil
        default: return readableValue(value, key: key) ?? "–"
        }
    }

    private static func text(of value: Any?) -> String? {
        switch value {
        case nil, is NSNull: return nil
        case let string as String: return string
        case let number as NSNumber:
            // JSONSerialization returns booleans as NSNumber too.
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            return number.stringValue
        case let other?: return String(describing: other)
        }
    }
}
