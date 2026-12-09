// DataExport.swift
//
// The full export: one folder that keeps the books readable without the app
// (GeBüV asks for records that stay legible for the retention period).
//
//   transactions.csv      every booking of every year, the journal's columns
//   assets.csv            one row per asset and fiscal year (the depreciation schedule)
//   audit-log.csv         the change log
//   balance-sheet.csv     the per-year balance-sheet figures typed into the app
//   balance-sheet-lists.csv  the year-end lists behind those figures, line by line
//   closed-years.csv      the fiscal years marked as closed
//   business.json         the business identity and the bookkeeping settings
//   categories.csv        the income and expense category lists, with their marks
//   form-15a.csv          ESTV Form 15a, Ziffern 2 and 3 of each year with goods
//   receipts/             receipt files, named "<voucher>-<original name>"
//   audit-attachments/    receipts and other files kept in the change log
//   archive/              the archived PDFs, invoice sidecars and metadata.json
//   README.txt            what is what, export date, app version, skipped files
//
// The export streams into an `ExportSink` one file at a time, so memory stays
// flat however many receipts there are, and it runs on a background context.
// Anything that cannot be read is recorded and listed in README.txt and in the
// result; it never aborts the export silently.

import CoreData
import Foundation

/// One file of an in-memory export (tests).
struct ExportEntry: Equatable {
    let path: String
    let data: Data
}

/// Where the export's files go.
protocol ExportSink {
    func write(_ data: Data, to path: String) throws
    func copy(_ source: URL, to path: String) throws
}

/// Writes the export into a folder on disk.
struct DirectorySink: ExportSink {
    let root: URL

    func write(_ data: Data, to path: String) throws {
        let target = try prepare(path)
        try data.write(to: target, options: .atomic)
    }

    func copy(_ source: URL, to path: String) throws {
        let target = try prepare(path)
        try FileManager.default.copyItem(at: source, to: target)
    }

    private func prepare(_ path: String) throws -> URL {
        let target = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        return target
    }
}

/// What the export folder holds, for the README and for the confirmation shown
/// to the user.
struct ExportSummary: Equatable {
    var transactionCount = 0
    var assetCount = 0
    var auditEventCount = 0
    var receiptCount = 0
    var archiveFileCount = 0
    var balanceSheetYearCount = 0
    /// Rows of the year-end lists file.
    var balanceSheetLineCount = 0
    var closedYearCount = 0
    /// Rows of form-15a.csv: the years with goods.
    var form15aYearCount = 0
    /// Files that could not be read or copied, as "path: reason". The export
    /// is incomplete when this is not empty.
    var skipped: [String] = []
    /// Files holding stored values this version could not read, as kept
    /// unchanged (`DataExport.keptUnreadableValues`).
    var keptUnreadable: [String] = []

    /// The counts the change log records for the export, as JSON.
    var auditDetails: String? {
        AuditTrail.json([
            "bookings": transactionCount, "assets": assetCount,
            "receipts": receiptCount, "archiveFiles": archiveFileCount,
            "skipped": skipped.count,
        ])
    }
}

enum DataExport {

    static let transactionsFile = "transactions.csv"
    static let assetsFile = "assets.csv"
    static let auditLogFile = "audit-log.csv"
    static let balanceSheetFile = "balance-sheet.csv"
    static let balanceSheetListsFile = "balance-sheet-lists.csv"
    /// Written only when stored balance-sheet figures cannot be read.
    static let balanceSheetUnreadableFile = "balance-sheet-unreadable.json"

    /// Stored values this version could not read, each kept unchanged under a
    /// key of its own so that the next save does not write over it
    /// (`CategoryManager.keepUnreadableList`, `InvoiceFormAutosave.load`,
    /// `FiscalYearLock`, `BalanceSheetStore.startOver`), and the file the
    /// export writes it to.
    static let keptUnreadableValues: [(key: String, file: String)] = [
        (CategoryManager.incomeStorageKey + "-unreadable", "income-categories-unreadable.json"),
        (CategoryManager.expenseStorageKey + "-unreadable", "expense-categories-unreadable.json"),
        (CategoryMarks.storageKey + "-unreadable", "category-marks-unreadable.json"),
        (InvoiceFormAutosave.unreadableKey, "invoice-in-progress-unreadable.json"),
        (FiscalYearLock.damagedValueKey, "closed-years-unreadable.json"),
        (BalanceSheetStore.keptUnreadableKey, "balance-sheet-kept-unreadable.json"),
    ]

    /// The kept values `defaults` holds, by export file, in the order above.
    static func keptUnreadable(in defaults: UserDefaults) -> [(file: String, data: Data)] {
        keptUnreadableValues.compactMap { value in defaults.data(forKey: value.key).map { (value.file, $0) } }
    }
    static let closedYearsFile = "closed-years.csv"
    static let businessFile = "business.json"
    static let categoriesFile = "categories.csv"
    static let form15aFile = "form-15a.csv"
    static let readmeFile = "README.txt"
    static let receiptsFolder = "receipts"
    static let auditAttachmentsFolder = "audit-attachments"
    static let archiveFolder = "archive"

    /// "MangoAccounting-Export-2026-11-22": the proposed folder name.
    static func folderName(on date: Date) -> String {
        "MangoAccounting-Export-" + isoDay(date)
    }

    // MARK: - Assets CSV

    static let assetsHeader = [
        "Bezeichnung", "Anlageklasse", "Kaufdatum", "Kaufpreis CHF", "Originalwährung", "Originalpreis",
        "Methode", "Satz %", "Regel Anschaffungsjahr", "Abgangsdatum", "Abgangsart", "Erlös CHF",
        "Privatanteil pauschal", "Kaufpreis inkl. MWST", "Notizen", "Erfasst am",
        "Jahr", "Buchwert Jahresanfang CHF", "Zugang CHF", "Abgang (Buchwert) CHF", "Abschreibung CHF",
        "Buchwert Jahresende CHF", "Gewinn/Verlust Abgang CHF", "Privatanteil Fahrzeug CHF",
        "Basis Privatanteil CHF", "Klasse geschätzt",
    ]

    /// The columns every row of one asset shares.
    private static func assetBaseColumns(for asset: AssetItem) -> [String] {
        let rule = asset.depreciationRule
        let currency = asset.currencyCode?.trimmingCharacters(in: .whitespaces).uppercased() ?? ""
        // 0 means "never stored" on assets recorded in CHF before 2.0.
        let original = asset.originalPrice > 0 ? asset.originalPrice : asset.purchasePrice
        return [
            asset.name ?? "",
            asset.effectiveClass.germanLabel,
            asset.purchaseDate.map(CSVFormat.date) ?? "",
            CSVFormat.amount(asset.purchasePrice),
            currency.isEmpty ? "CHF" : currency,
            CSVFormat.amount(original),
            asset.isLinear ? "linear" : "degressiv",
            CSVFormat.number(asset.depreciationRate, maxFractionDigits: 2),
            rule == .fullYear ? "Volle Abschreibung im Anschaffungsjahr" : "Anteilig nach Monaten",
            asset.disposalDate.map(CSVFormat.date) ?? "",
            asset.disposal?.germanLabel ?? "",
            asset.disposalDate == nil ? "" : CSVFormat.amount(asset.disposalProceeds),
            asset.privateUseFlatRate ? "ja" : "nein",
            asset.purchasePriceIncludesVAT ? "ja" : "nein",
            asset.notes ?? "",
            asset.createdAt.map(CSVFormat.timestamp) ?? "",
        ]
    }

    /// The rows of one asset: one per fiscal year from the year of purchase to
    /// the year of disposal, or to `currentYear` while the asset is in use (the
    /// Abschreibungstabelle DBG Art. 28 asks for). An asset without a usable
    /// schedule (no purchase price or date) gets a single row without figures.
    static func assetRows(for asset: AssetItem, currentYear: Int) -> [[String]] {
        let base = assetBaseColumns(for: asset)
        guard let first = asset.purchaseYear, first <= currentYear else {
            return [base + Array(repeating: "", count: assetsHeader.count - base.count)]
        }
        let last = min(asset.disposalYear ?? currentYear, currentYear)
        let schedule = asset.depreciable().schedule(years: first...max(first, last))
        guard !schedule.isEmpty else {
            return [base + Array(repeating: "", count: assetsHeader.count - base.count)]
        }
        return schedule.map { row in
            base + [
                String(row.year),
                CSVFormat.amount(row.opening),
                CSVFormat.amount(row.addition),
                CSVFormat.amount(row.disposal),
                CSVFormat.amount(row.depreciation),
                CSVFormat.amount(row.closing),
                row.gainOrLoss.map(CSVFormat.amount) ?? "",
                CSVFormat.amount(row.vehiclePrivateShare),
                row.vehiclePrivateShareBase.map(CSVFormat.amount) ?? "",
                row.classIsInferred ? "ja" : "nein",
            ]
        }
    }

    static func assetsCSV(for assets: [AssetItem], currentYear: Int) -> Data {
        CSVFormat.data(header: assetsHeader, rows: assets.flatMap { assetRows(for: $0, currentYear: currentYear) })
    }

    // MARK: - Other records

    /// The receivables columns are the whole list of receivables not
    /// invoiced in the app (customer receivables, work in progress and other
    /// receivables); balance-sheet-lists.csv splits them by kind. The stock
    /// and the goods taken for private use, added in 2.0, come last, so the
    /// earlier columns keep their places; after them, the part of the
    /// Kreditoren owed for goods and materials (ESTV Form 15a, Ziffer 2 c and
    /// d), blank when the Kreditoren are not entered or not itemised.
    static let balanceSheetHeader = [
        "Jahr", "Flüssige Mittel CHF", "Darlehen und übrige Verbindlichkeiten CHF", "Kreditoren CHF",
        "Forderungen ohne Rechnung aus der App CHF", "Anfangsbestand Flüssige Mittel CHF",
        "Anfangsbestand Verbindlichkeiten CHF", "Anfangsbestand Kreditoren CHF",
        "Anfangsbestand Forderungen ohne Rechnung aus der App CHF", "Differenz als Privatanteil",
        "Waren- und Materialvorräte CHF", "Anfangsbestand Waren- und Materialvorräte CHF",
        "Naturalbezüge aus dem eigenen Geschäft CHF",
        "davon Warenschulden CHF", "Anfangsbestand davon Warenschulden CHF",
    ]

    /// One row per year with balance-sheet figures. A blank cell is a figure
    /// that was never entered, which is not the same as zero.
    static func balanceSheetCSV(_ inputs: [String: BalanceSheetInputs]) -> Data {
        func cell(_ value: Double?) -> String { value.map(CSVFormat.amount) ?? "" }
        let rows = inputs.keys.sorted().compactMap { year -> [String]? in
            guard let value = inputs[year] else { return nil }
            return [
                year, cell(value.liquidAssets), cell(value.liabilities), cell(value.payables),
                cell(value.otherReceivables), cell(value.openingLiquidAssets),
                cell(value.openingLiabilities), cell(value.openingPayables),
                cell(value.openingOtherReceivables), value.treatDifferenceAsPrivate ? "ja" : "nein",
                cell(value.stock), cell(value.openingStock), cell(value.ownGoodsUse),
                cell(value.figure(.payables).goodsDebts), cell(value.figure(.payables, opening: true).goodsDebts),
            ]
        }
        return CSVFormat.data(header: balanceSheetHeader, rows: rows)
    }

    // MARK: - Form 15a

    static let form15aHeader = [
        "Jahr", "1 f Umsatz (Erlös) CHF", "2 a Waren- und Materialvorräte am Anfang CHF",
        "2 b Zahlungen für Waren- und Materialeinkäufe CHF", "2 c Waren- und Materialschulden am Ende CHF",
        "Zusammen CHF", "2 d Waren- und Materialvorräte am Ende CHF", "2 d Waren- und Materialschulden am Anfang CHF",
        "2 e Waren- und Materialaufwand CHF", "3 Bruttogewinn CHF", "Kategorien Waren und Material",
    ]

    /// One row per year with goods (`AnnualReport.showsCostOfGoods`): the
    /// figures of ESTV Form 15a, Ziffern 2 and 3, as the annual report of
    /// that year prints them. A blank cell is a figure not entered, or not
    /// determined: without a category marked "Goods and materials" the app
    /// does not know the payments (2 b), and against year-end figures that
    /// cannot be read it does not know the stock and the debts.
    static func form15aRows(
        bookings: [ReportTransaction], assets: [DepreciableAsset], documents: [SavedDocument],
        balanceStore: BalanceSheetStore, marks: CategoryMarks, identity: ReportIdentity
    ) -> [[String]] {
        func cell(_ value: Double?) -> String { value.map(CSVFormat.amount) ?? "" }
        let years = Set(bookings.map(\.fiscalYear)).union(balanceStore.storedYears()).sorted()
        return years.compactMap { year -> [String]? in
            var builder = AnnualReportBuilder(
                year: year, bookings: bookings, assets: assets, invoices: documents,
                balanceStore: balanceStore, identity: identity
            )
            builder.categoryMarks = marks
            let report = builder.build()
            guard report.showsCostOfGoods else { return nil }
            let figures = report.costOfGoods
            let knowsPayments = figures.hasMarkedCategories
            let isComputed = knowsPayments && !figures.isUnreadable
            return [
                FiscalCalendar.yearText(year), cell(figures.revenue), cell(figures.stockAtStart),
                cell(knowsPayments ? figures.payments : nil), cell(figures.goodsDebtsAtEnd),
                cell(isComputed ? figures.subtotal : nil), cell(figures.stockAtEnd), cell(figures.goodsDebtsAtStart),
                cell(isComputed ? figures.costOfGoods : nil), cell(isComputed ? figures.grossProfit : nil),
                figures.paymentCategories.joined(separator: ", "),
            ]
        }
    }

    /// The archived documents listed in the archive folder's index; none
    /// when it cannot be read (the export lists the folder's files anyway).
    static func archivedDocuments(in directory: URL?) -> [SavedDocument] {
        guard let directory,
              let data = try? Data(contentsOf: directory.appendingPathComponent(DocumentStore.indexFileName)),
              !data.isEmpty
        else { return [] }
        return (try? DocumentStore.decodeIndex(data)) ?? []
    }

    static let balanceSheetListsHeader = [
        "Jahr", "Stichtag", "Aufstellung", "Art", "Bezeichnung", "Bemerkung", "Betrag CHF",
    ]

    /// One row per line of the year-end lists, by year, 31 December before
    /// 1 January, in balance-sheet order, then the goods taken for private
    /// use during the year (dated with the whole year). A figure entered as
    /// one total before the lists existed is one row named "(nicht
    /// aufgeschlüsselt)", so every list adds up to its figure in
    /// balance-sheet.csv. A list with no lines (there are none) and a figure
    /// not entered have no rows.
    static func balanceSheetListsRows(_ inputs: [String: BalanceSheetInputs]) -> [[String]] {
        inputs.keys.sorted().flatMap { year -> [[String]] in
            guard let value = inputs[year] else { return [] }
            let figures = [false, true].flatMap { opening in
                BalanceSheetList.yearEndLists.map { (list: $0, opening: opening) }
            } + [(list: BalanceSheetList.ownGoodsUse, opening: false)]
            return figures.flatMap { list, opening -> [[String]] in
                let date = list.isYearEndList ? (opening ? "01.01.\(year)" : "31.12.\(year)") : "01.01.–31.12.\(year)"
                switch value.figure(list, opening: opening) {
                case .notEntered:
                    return []
                case .notItemised(let total):
                    return [[year, date, list.germanTitle, "", "(nicht aufgeschlüsselt)", "", CSVFormat.amount(total)]]
                case .itemised(let lines):
                    return lines.map { line in
                        // A receivable marked "Not VAT turnover" says so after its kind.
                        let kind = [line.kind?.germanLabel ?? line.payableKind?.germanLabel,
                                    line.isNotVATTurnover ? CategoryMark.notVATTurnover.germanName : nil]
                        return [year, date, list.germanTitle, kind.compactMap { $0 }.joined(separator: ", "),
                                line.name, line.note,
                                CSVFormat.amount(line.amount)]
                    }
                }
            }
        }
    }

    static func balanceSheetListsCSV(_ inputs: [String: BalanceSheetInputs]) -> Data {
        CSVFormat.data(header: balanceSheetListsHeader, rows: balanceSheetListsRows(inputs))
    }

    /// A year whose stored closing entry cannot be read counts as closed; its
    /// date reads "nicht lesbar".
    static func closedYearsCSV(_ closed: [Int: Date], unreadable: [Int] = []) -> Data {
        let rows = Set(closed.keys).union(unreadable).sorted().map { year in
            [FiscalCalendar.yearText(year), closed[year].map(CSVFormat.timestamp) ?? "nicht lesbar"]
        }
        return CSVFormat.data(header: ["Geschäftsjahr", "Abgeschlossen am"], rows: rows)
    }

    /// One row per category, with its mark (`CategoryMark.germanLabel`) in
    /// a column after the earlier ones; empty for a category without one.
    static func categoriesCSV(income: [String], expense: [String], marks: CategoryMarks = CategoryMarks()) -> Data {
        func row(_ name: String, _ kind: TransactionKind) -> [String] {
            [kind.germanLabel, name, marks.mark(of: name, kind: kind)?.germanLabel ?? ""]
        }
        let rows = income.map { row($0, .income) } + expense.map { row($0, .expense) }
        return CSVFormat.data(header: ["Art", "Kategorie", "Kennzeichnung"], rows: rows)
    }

    /// The UserDefaults keys that make up the business identity and the
    /// bookkeeping settings.
    static let businessKeys = [
        "name", "firmName", "street", "buildingNumber", "postalCode", "town", "countryCode", "address",
        "email", "phone", "website", "uid", "vatRegistered", "vatNumber", "iban",
        "qrReferenceMode", "qrrPrefix", "defaultInvoiceLanguage", "paymentTermDays",
        "showNotVATRegisteredNote", FirstYearDepreciationRule.storageKey, "kilometreRate",
        BusinessStart.storageKey,
    ]

    static func businessJSON(defaults: UserDefaults) -> Data {
        var values: [String: Any] = [:]
        for key in businessKeys {
            switch defaults.object(forKey: key) {
            case let text as String: values[key] = text
            case let number as NSNumber: values[key] = number
            default: break
            }
        }
        return (try? JSONSerialization.data(
            withJSONObject: values, options: [.prettyPrinted, .sortedKeys]
        )) ?? Data("{}".utf8)
    }

    private static func storedCategories(_ key: String, defaults: UserDefaults) -> [String] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
    }

    // MARK: - File names

    /// The extension a receipt's own bytes call for: "pdf", "jpg", "png" or
    /// "heic"; nil when they match none.
    static func detectedExtension(of data: Data) -> String? {
        let head = [UInt8](data.prefix(12))
        if head.starts(with: Array("%PDF".utf8)) { return "pdf" }
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if head.count >= 12, Array(head[4..<8]) == Array("ftyp".utf8),
           ["heic", "heix", "mif1", "msf1"].contains(String(decoding: head[8..<12], as: UTF8.self)) {
            return "heic"
        }
        return nil
    }

    /// The extension for a stored `billType` when the bytes say nothing.
    private static func extensionForType(_ type: String?) -> String {
        switch (type ?? "").lowercased() {
        case "pdf": return "pdf"
        case "image", "jpeg", "jpg": return "jpg"
        case "png": return "png"
        case "heic": return "heic"
        case "": return "bin"
        case let other: return other
        }
    }

    /// "2026-007-Invoice.pdf": the receipt's own name behind its voucher number,
    /// made safe as a file name, and always with an extension Finder can open
    /// (taken from the bytes when `data` is given, else from the stored type).
    /// A second receipt with the same resulting name gets "-2", "-3" … before
    /// the extension; `taken` records the names used.
    static func receiptFileName(
        voucher: String?, original: String?, type: String?, data: Data? = nil, taken: inout Set<String>
    ) -> String {
        let fallbackExtension = data.flatMap(detectedExtension(of:)) ?? extensionForType(type)
        var base = DocumentStore.sanitizedFileComponent(original ?? "", fallback: "receipt")
        if (base as NSString).pathExtension.isEmpty { base += "." + fallbackExtension }
        let prefix = (voucher?.isEmpty == false) ? voucher! + "-" : ""
        return uniqueName(prefix + base, taken: &taken)
    }

    private static func uniqueName(_ name: String, taken: inout Set<String>) -> String {
        var candidate = name
        var counter = 2
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        while taken.contains(candidate.lowercased()) {
            candidate = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
            counter += 1
        }
        taken.insert(candidate.lowercased())
        return candidate
    }

    // MARK: - README

    static func readme(on date: Date, appVersion: String, summary: ExportSummary) -> String {
        var text = """
        MangoAccounting – Datenexport / data export
        ===========================================

        Exportiert am / exported on: \(SwissFormat.dateTime(date))
        App-Version / app version: \(appVersion)

        Deutsch
        -------
        Dieser Ordner enthält die Buchungen, Anlagen, Belege, archivierten Dokumente, das Änderungsprotokoll,
        die Bilanzangaben, die abgeschlossenen Geschäftsjahre, die Geschäftsangaben und die Kategorien aus der App,
        damit die Buchführung auch ohne die App lesbar bleibt.
        Aufbewahrungsfrist: 10 Jahre ab Ende des Geschäftsjahres (Art. 958f OR).
        Die CSV-Dateien sind UTF-8 mit Trennzeichen Semikolon und lassen sich in Excel öffnen.

          transactions.csv    Alle Buchungen aller Jahre (\(summary.transactionCount)), mit Beleg-Nr., Datum, Art, Text, Gegenpartei, Kategorie und Betrag.
          assets.csv          Alle Anlagen (\(summary.assetCount)), eine Zeile pro Anlage und Geschäftsjahr: Abschreibungstabelle mit Anfangs-, Zugangs-, Abgangs- und Endwerten.
          audit-log.csv       Änderungsprotokoll (\(summary.auditEventCount) Einträge): Änderungen an Buchungen, Anlagen, archivierten Dokumenten und abgeschlossenen Jahren. «Änderungen» zeigt sie lesbar (Feld: alt → neu), «Details» die Rohdaten (JSON).
          balance-sheet.csv   Bilanzangaben pro Jahr (\(summary.balanceSheetYearCount) Jahre), wie in der App eingegeben, mit den Naturalbezügen des Jahres und den Warenschulden (unbezahlte Lieferantenrechnungen für Waren und Material). Die Spalten «Kreditoren CHF» und «Anfangsbestand Kreditoren CHF» enthalten die unbezahlten Lieferantenrechnungen; die Spaltennamen sind aus Version 1.2 unverändert. Leer heisst nicht eingegeben. Änderungen ab Version 2.0 stehen im Änderungsprotokoll ("Bilanzwerte <Jahr>", "Naturalbezüge <Jahr>").
          balance-sheet-lists.csv  Die Aufstellungen hinter diesen Angaben (\(summary.balanceSheetLineCount) Zeilen): Bank und Kasse, Forderungen ohne Rechnung aus der App, Waren- und Materialvorräte, unbezahlte Lieferantenrechnungen, Darlehen und übrige Verbindlichkeiten sowie die Naturalbezüge, je Position mit Betrag.
          closed-years.csv    Abgeschlossene Geschäftsjahre (\(summary.closedYearCount)).
          business.json       Geschäftsangaben (Name, Adresse, UID, MWST, IBAN) und Einstellungen der Buchführung.
          categories.csv      Die Kategorien für Einnahmen und Ausgaben, mit ihrer Kennzeichnung (Waren und Material; kein MWST-Umsatz).
          form-15a.csv        ESTV-Formular 15a, Ziffern 2 und 3, für jedes Jahr mit Waren (\(summary.form15aYearCount) Jahre), wie in der Jahresrechnung: Waren- und Materialaufwand und Bruttogewinn. Leer heisst nicht eingegeben oder nicht ermittelt.
          receipts/           Belegdateien (\(summary.receiptCount)), benannt "<Beleg-Nr.>-<Originalname>".
          audit-attachments/  Belege und Dateien, die im Änderungsprotokoll aufbewahrt werden.
          archive/            Archivierte PDF-Dokumente (Rechnungen, Jahresrechnungen), Rechnungsdaten (.invoice.json) und metadata.json (\(summary.archiveFileCount) Dateien).

        English
        -------
        This folder holds the transactions, assets, receipts, archived documents, change log, balance-sheet figures,
        closed fiscal years, business details and categories of the app, so the books stay readable without it.
        Retention period: 10 years from the end of the fiscal year (Art. 958f OR, Swiss Code of Obligations).
        The CSV files are UTF-8 with semicolon separators and open in Excel.

          transactions.csv    All transactions of all years (\(summary.transactionCount)).
          assets.csv          All assets (\(summary.assetCount)), one row per asset and fiscal year: the depreciation schedule.
          audit-log.csv       Change log (\(summary.auditEventCount) entries): changes to transactions, assets, archived documents and closed years. "Änderungen" shows them readably (field: old → new), "Details" holds the raw data (JSON).
          balance-sheet.csv   Balance-sheet figures per year (\(summary.balanceSheetYearCount) years) as typed into the app, with the year's private use of own goods and the unpaid bills for goods and materials. Blank means not entered. Edits since version 2.0 are in the change log ("Bilanzwerte <year>", "Naturalbezüge <year>").
          balance-sheet-lists.csv  The lists behind those figures (\(summary.balanceSheetLineCount) rows): bank and cash, receivables not invoiced in the app, stock of goods and materials, unpaid supplier invoices, loans and other debts, and the private use of own goods, item by item.
          closed-years.csv    Closed fiscal years (\(summary.closedYearCount)).
          business.json       Business details (name, address, UID, VAT, IBAN) and bookkeeping settings.
          categories.csv      The income and expense categories, with their marks (goods and materials; not VAT turnover).
          form-15a.csv        ESTV Form 15a, items 2 and 3, for each year with goods (\(summary.form15aYearCount) years), as in the annual report: cost of goods and materials and gross profit. Blank means not entered or not determined.
          receipts/           Receipt files (\(summary.receiptCount)), named "<voucher>-<original name>".
          audit-attachments/  Receipts and files kept in the change log.
          archive/            Archived PDF documents, invoice data (.invoice.json) and metadata.json (\(summary.archiveFileCount) files).

        """
        if !summary.keptUnreadable.isEmpty {
            text += """

            NICHT LESBARE WERTE / UNREADABLE VALUES
            ---------------------------------------
            Diese gespeicherten Werte kann diese Version der App nicht lesen. Sie sind unverändert aufbewahrt und hier als Datei enthalten.
            This version of the app cannot read these stored values. They are kept unchanged and included here as files.

            """
            for file in summary.keptUnreadable { text += "  \(file)\n" }
        }
        if !summary.skipped.isEmpty {
            text += """

            ACHTUNG / WARNING
            -----------------
            Diese Dateien konnten nicht gelesen werden und fehlen im Export / these files could not be read and are missing from this export:

            """
            for entry in summary.skipped { text += "  \(entry)\n" }
        }
        return text
    }

    // MARK: - Export

    /// Reads the store and the archive and writes the export into `sink`, one
    /// file at a time. Run it on `context`'s own queue (a background context):
    /// it blocks until done. `progress` receives (files done, files expected).
    static func export(
        context: NSManagedObjectContext,
        archiveDirectory: URL?,
        defaults: UserDefaults = .standard,
        now: Date = .now,
        appVersion: String,
        sink: ExportSink,
        progress: ((Int, Int) -> Void)? = nil
    ) throws -> ExportSummary {
        var summary = ExportSummary()
        var failure: Error?
        let archiveFiles = archiveDirectory.map(archiveFileURLs(in:))
        let archiveCount = archiveFiles?.files.count ?? 0
        let documents = archivedDocuments(in: archiveDirectory)

        context.performAndWait {
            do {
                try writeStore(context: context, defaults: defaults, now: now, sink: sink, documents: documents,
                               summary: &summary, archiveCount: archiveCount, progress: progress)
            } catch {
                failure = error
            }
        }
        if let failure { throw failure }

        if let archiveFiles {
            summary.skipped += archiveFiles.unreadable
            for (index, file) in archiveFiles.files.enumerated() {
                do {
                    try sink.copy(file.url, to: "\(archiveFolder)/\(file.path)")
                    summary.archiveFileCount += 1
                } catch {
                    summary.skipped.append("\(archiveFolder)/\(file.path): \(error.localizedDescription)")
                }
                progress?(summary.transactionCount + summary.auditEventCount + index + 1,
                          summary.transactionCount + summary.auditEventCount + archiveCount)
            }
        } else {
            summary.skipped.append("\(archiveFolder): archive folder not available")
        }

        try sink.write(balanceSheetCSVData(defaults: defaults, summary: &summary), to: balanceSheetFile)
        try sink.write(balanceSheetListsCSVData(defaults: defaults, summary: &summary), to: balanceSheetListsFile)
        try writeUnreadableBalanceSheet(defaults: defaults, sink: sink, summary: &summary)
        let lock = FiscalYearLock(defaults: defaults)
        var kept = keptUnreadable(in: defaults)
        // A damaged list of closed years stays under its own key until the
        // first close or reopen keeps it apart.
        let damagedClosedYears = "closed-years-unreadable.json"
        if lock.isStoredValueDamaged, !kept.contains(where: { $0.file == damagedClosedYears }),
           let raw = defaults.data(forKey: FiscalYearLock.storageKey) {
            kept.append((damagedClosedYears, raw))
        }
        for value in kept {
            try sink.write(value.data, to: value.file)
            summary.keptUnreadable.append(value.file)
        }
        summary.closedYearCount = lock.closedYears.count
        try sink.write(closedYearsCSV(lock.closedDates, unreadable: lock.unreadableYears), to: closedYearsFile)
        try sink.write(businessJSON(defaults: defaults), to: businessFile)
        try sink.write(
            categoriesCSV(
                income: storedCategories("income_categories", defaults: defaults),
                expense: storedCategories("expense_categories", defaults: defaults),
                marks: CategoryMarks(data: defaults.data(forKey: CategoryMarks.storageKey) ?? Data("{}".utf8))
                    ?? CategoryMarks()
            ),
            to: categoriesFile
        )
        try sink.write(Data(readme(on: now, appVersion: appVersion, summary: summary).utf8), to: readmeFile)
        return summary
    }

    private static func balanceSheetCSVData(defaults: UserDefaults, summary: inout ExportSummary) -> Data {
        let inputs = BalanceSheetStore(defaults: defaults).all()
        summary.balanceSheetYearCount = inputs.count
        return balanceSheetCSV(inputs)
    }

    /// The stored balance-sheet figures exactly as kept, when a year (or the
    /// whole value) cannot be read: the CSV files leave such a year out, so
    /// the export carries the stored bytes and the README says why.
    private static func writeUnreadableBalanceSheet(defaults: UserDefaults, sink: ExportSink,
                                                    summary: inout ExportSummary) throws {
        let stored = BalanceSheetStore(defaults: defaults).contents()
        guard stored.isDamaged || !stored.unreadable.isEmpty,
              let raw = defaults.data(forKey: BalanceSheetStore.storageKey) else { return }
        try sink.write(raw, to: balanceSheetUnreadableFile)
        let years = stored.isDamaged ? "all years" : stored.unreadable.keys.sorted().joined(separator: ", ")
        summary.skipped.append(
            "\(balanceSheetFile): figures that cannot be read (\(years)) are left out; "
                + "the stored data is in \(balanceSheetUnreadableFile), unchanged"
        )
    }

    private static func balanceSheetListsCSVData(defaults: UserDefaults, summary: inout ExportSummary) -> Data {
        let rows = balanceSheetListsRows(BalanceSheetStore(defaults: defaults).all())
        summary.balanceSheetLineCount = rows.count
        return CSVFormat.data(header: balanceSheetListsHeader, rows: rows)
    }

    /// The store-backed files: bookings with their receipts, assets, change
    /// log, and the Form 15a figures worked out from them.
    private static func writeStore(
        context: NSManagedObjectContext, defaults: UserDefaults, now: Date, sink: ExportSink,
        documents: [SavedDocument], summary: inout ExportSummary, archiveCount: Int,
        progress: ((Int, Int) -> Void)?
    ) throws {
        let transactionRequest = NSFetchRequest<TransactionItem>(entityName: "TransactionItem")
        transactionRequest.sortDescriptors = [
            NSSortDescriptor(key: "date", ascending: true),
            NSSortDescriptor(key: "voucherYear", ascending: true),
            NSSortDescriptor(key: "voucherNumber", ascending: true),
        ]
        transactionRequest.fetchBatchSize = 50
        let transactions = try context.fetch(transactionRequest)

        let eventRequest = NSFetchRequest<AuditEvent>(entityName: "AuditEvent")
        eventRequest.sortDescriptors = [NSSortDescriptor(key: "timestamp", ascending: false)]
        eventRequest.fetchBatchSize = 50
        let events = try context.fetch(eventRequest)

        let total = transactions.count + events.count + archiveCount
        var done = 0

        var receiptNames = Set<String>()
        var rows: [[String]] = []
        var bookings: [ReportTransaction] = []
        for item in transactions {
            autoreleasepool {
                if let booking = ReportTransaction(item) { bookings.append(booking) }
                var receiptName = ""
                if let bytes = item.billImage, !bytes.isEmpty {
                    receiptName = receiptFileName(
                        voucher: item.voucherLabel, original: item.billFilename, type: item.billType,
                        data: bytes, taken: &receiptNames
                    )
                    do {
                        try sink.write(bytes, to: "\(receiptsFolder)/\(receiptName)")
                        summary.receiptCount += 1
                    } catch {
                        summary.skipped.append("\(receiptsFolder)/\(receiptName): \(error.localizedDescription)")
                        receiptName = ""
                    }
                }
                rows.append(JournalCSV.row(for: item, receiptFileName: receiptName))
                // Lets Core Data drop the receipt's bytes again.
                context.refresh(item, mergeChanges: false)
            }
            done += 1
            progress?(done, total)
        }
        try sink.write(CSVFormat.data(header: JournalCSV.header, rows: rows), to: transactionsFile)
        summary.transactionCount = transactions.count

        let assets = try context.fetch(NSFetchRequest<AssetItem>(entityName: "AssetItem"))
            .sorted { ($0.purchaseDate ?? .distantPast) < ($1.purchaseDate ?? .distantPast) }
        try sink.write(assetsCSV(for: assets, currentYear: FiscalCalendar.year(of: now)), to: assetsFile)
        summary.assetCount = assets.count

        let form15a = form15aRows(
            bookings: bookings, assets: assets.map { $0.depreciable() }, documents: documents,
            balanceStore: BalanceSheetStore(defaults: defaults),
            marks: CategoryMarks(data: defaults.data(forKey: CategoryMarks.storageKey) ?? Data("{}".utf8))
                ?? CategoryMarks(),
            identity: ReportIdentity(isVATRegistered: defaults.bool(forKey: "vatRegistered"))
        )
        try sink.write(CSVFormat.data(header: form15aHeader, rows: form15a), to: form15aFile)
        summary.form15aYearCount = form15a.count

        var attachmentNames = Set<String>()
        var eventRows: [[String]] = []
        for event in events {
            autoreleasepool {
                var written = ""
                if let bytes = event.attachmentData, !bytes.isEmpty {
                    let prefix = event.reference.flatMap { $0.isEmpty ? nil : $0 + "-" } ?? ""
                    let base = DocumentStore.sanitizedFileComponent(event.attachmentFilename ?? "", fallback: "attachment")
                    written = uniqueName(prefix + base, taken: &attachmentNames)
                    do {
                        try sink.write(bytes, to: "\(auditAttachmentsFolder)/\(written)")
                    } catch {
                        summary.skipped.append("\(auditAttachmentsFolder)/\(written): \(error.localizedDescription)")
                        written = ""
                    }
                }
                eventRows.append(AuditLogCSV.row(for: event, attachmentFileName: written))
                context.refresh(event, mergeChanges: false)
            }
            done += 1
            progress?(done, total)
        }
        try sink.write(CSVFormat.data(header: AuditLogCSV.header, rows: eventRows), to: auditLogFile)
        summary.auditEventCount = events.count
    }

    /// The archive folder's regular files, recursively, as (relative path, url),
    /// plus the entries the walk itself could not read.
    static func archiveFileURLs(in directory: URL) -> (files: [(path: String, url: URL)], unreadable: [String]) {
        var unreadable: [String] = []
        guard let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles],
            errorHandler: { url, error in
                unreadable.append("\(archiveFolder)/\(url.lastPathComponent): \(error.localizedDescription)")
                return true
            }
        ) else { return ([], ["\(archiveFolder): could not be opened"]) }
        var files: [(path: String, url: URL)] = []
        let basePath = directory.standardizedFileURL.path
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let full = url.standardizedFileURL.path
            let relative = full.hasPrefix(basePath + "/") ? String(full.dropFirst(basePath.count + 1)) : url.lastPathComponent
            files.append((relative, url))
        }
        return (files.sorted { $0.path < $1.path }, unreadable)
    }

    /// Creates "<parent>/MangoAccounting-Export-<day>" (a numbered variant if it
    /// exists) and exports into it. Returns the folder and what it holds.
    static func exportFolder(
        in parent: URL,
        context: NSManagedObjectContext,
        archiveDirectory: URL?,
        defaults: UserDefaults = .standard,
        now: Date = .now,
        progress: ((Int, Int) -> Void)? = nil
    ) throws -> (folder: URL, summary: ExportSummary) {
        var taken = Set<String>()
        let existing = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        taken.formUnion(existing.map { $0.lowercased() })
        let folder = parent.appendingPathComponent(uniqueName(folderName(on: now), taken: &taken))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let summary = try export(
            context: context, archiveDirectory: archiveDirectory, defaults: defaults, now: now,
            appVersion: "\(version) (\(build))", sink: DirectorySink(root: folder), progress: progress
        )
        return (folder, summary)
    }

    private static func isoDay(_ date: Date) -> String {
        let parts = FiscalCalendar.calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
