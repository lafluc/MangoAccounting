// CSVExport.swift
//
// CSV files for Swiss spreadsheet programs, shared by every export so the
// journal of the annual report, the full data export and the change-log export
// write the same columns the same way: UTF-8 with a byte-order mark (without
// it, Excel reads UTF-8 as a legacy encoding and garbles umlauts), semicolons
// between fields (the list separator of Swiss Excel), CRLF line ends, dates as
// dd.MM.yyyy in Swiss time, amounts with a dot and no grouping. Headers and
// fixed texts are German, like the reports.

import Foundation

enum CSVFormat {

    static let separator = ";"
    static let lineEnding = "\r\n"
    static let byteOrderMark = "\u{FEFF}"

    /// One field. Quoted when it contains the separator, a quote or a line
    /// break, or starts or ends with a space; quotes inside are doubled
    /// (RFC 4180).
    static func field(_ text: String) -> String {
        let needsQuotes = text.contains { $0 == ";" || $0 == "\"" || $0.isNewline }
            || text.hasPrefix(" ") || text.hasSuffix(" ")
        guard needsQuotes else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// One line without its line end.
    static func line(_ fields: [String]) -> String {
        fields.map(field).joined(separator: separator)
    }

    /// A whole file: byte-order mark, then the header and every row, each
    /// ended by CRLF.
    static func document(header: [String], rows: [[String]]) -> String {
        byteOrderMark + ([header] + rows).map { line($0) + lineEnding }.joined()
    }

    static func data(header: [String], rows: [[String]]) -> Data {
        Data(document(header: header, rows: rows).utf8)
    }

    /// "1234.50", "-12.00": rounded to the rappen, a dot, no grouping.
    static func amount(_ value: Double) -> String {
        SwissFormat.plain(value)
    }

    /// A plain number with at most `maxFractionDigits` decimals and no
    /// trailing zeros: "1.0725", "240". Empty for a value that is not finite.
    static func number(_ value: Double, maxFractionDigits: Int = 4) -> String {
        guard value.isFinite else { return "" }
        var text = String(format: "%.\(max(0, min(8, maxFractionDigits)))f", value)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text == "-0" ? "0" : text
    }

    /// "22.11.2026" in Swiss time.
    static func date(_ date: Date) -> String {
        SwissFormat.date(date)
    }

    /// "22.11.2026 13:05:07" in Swiss time.
    static func timestamp(_ date: Date) -> String {
        timestampFormatter.string(from: date)
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = FiscalCalendar.timeZone
        formatter.dateFormat = "dd.MM.yyyy HH:mm:ss"
        return formatter
    }()
}

/// The journal: one row per booking. Written by the annual report's journal
/// export and by the full data export, so both have exactly these columns.
enum JournalCSV {

    static let header = [
        "Beleg-Nr.", "Datum", "Art", "Text", "Gegenpartei", "Kategorie", "Betrag CHF",
        "Originalwährung", "Originalbetrag", "Kurs", "Kilometer", "Fahrt", "Beleg-Datei", "Erfasst am",
    ]

    /// The row of one booking. Reads no receipt bytes.
    ///
    /// - Parameter receiptFileName: what "Beleg-Datei" shows; by default the
    ///   receipt's original file name. An export that copies the receipts
    ///   under other names passes the copy's name ("" for none).
    static func row(for item: TransactionItem, receiptFileName: String? = nil) -> [String] {
        let kind = item.kind
        let code = item.currencyCode?.trimmingCharacters(in: .whitespaces).uppercased() ?? ""
        let currency = code.isEmpty ? "CHF" : code
        let isForeign = currency != "CHF"
        let rate = isForeign && item.originalAmount != 0
            ? CSVFormat.number(item.amount / item.originalAmount, maxFractionDigits: 6)
            : ""
        return [
            item.voucherLabel ?? "",
            item.date.map(CSVFormat.date) ?? "",
            kind?.germanLabel ?? (item.type ?? ""),
            item.details ?? "",
            item.counterparty ?? "",
            (kind?.usesCategory ?? true) ? CategoryDisplay.germanName(item.category, kind: kind) : "",
            CSVFormat.amount(item.amount),
            currency,
            CSVFormat.amount(isForeign ? item.originalAmount : item.amount),
            rate,
            item.carKilometers > 0 ? CSVFormat.number(item.carKilometers, maxFractionDigits: 2) : "",
            item.tripDetails ?? "",
            receiptFileName ?? defaultReceiptName(of: item),
            item.createdAt.map(CSVFormat.timestamp) ?? "",
        ]
    }

    /// The journal of `items` in the order given.
    static func data(for items: [TransactionItem]) -> Data {
        var rows = Rows()
        for item in items { rows.append(item) }
        return CSVFormat.data(header: header, rows: rows.finished)
    }

    /// The column of "Kategorie".
    static let categoryColumn = 5

    /// The rows of one journal file. As in the annual report, the entries
    /// without a category read "Sonstige Ausgaben (ohne Kategorie)" when the
    /// file also holds entries of a category of the user with that line's
    /// name (`CategoryDisplay.collidesWithUncategorizedLine`), which version
    /// 1.2 allowed; otherwise both would read "Sonstige Ausgaben". The
    /// journal of one year counts the year before's categories too
    /// (`countCategory(of:)`).
    struct Rows {
        private var rows: [[String]] = []
        /// The rows of the entries without a category, by kind.
        private var uncategorized: [TransactionKind: [Int]] = [:]
        /// The kinds with a category that reads like their line.
        private var collidingKinds: Set<TransactionKind> = []
        /// The categories checked already, so each name is checked once.
        private var checked: [TransactionKind: Set<String>] = [:]

        mutating func append(_ item: TransactionItem, receiptFileName: String? = nil) {
            // An unknown kind reads as an expense (`CategoryDisplay.germanName`).
            let kind = item.kind ?? .expense
            if kind.usesCategory {
                let category = Self.category(of: item)
                if category.isEmpty {
                    uncategorized[kind, default: []].append(rows.count)
                } else {
                    check(category, kind: kind)
                }
            }
            rows.append(JournalCSV.row(for: item, receiptFileName: receiptFileName))
        }

        /// Counts the category of `item` as if the file held the entry, but
        /// writes no row. The journal of one year does this with the entries
        /// of the year before: the annual report's income statement shows
        /// that year's categories beside the year's own, and its journal
        /// labels the entries without a category by both
        /// (`AnnualReport.germanCategory(of:)`). As there, an entry of an
        /// unknown kind counts for neither line.
        mutating func countCategory(of item: TransactionItem) {
            guard let kind = item.kind, kind.usesCategory else { return }
            let category = Self.category(of: item)
            guard !category.isEmpty else { return }
            check(category, kind: kind)
        }

        private mutating func check(_ category: String, kind: TransactionKind) {
            if !collidingKinds.contains(kind), checked[kind, default: []].insert(category).inserted,
               CategoryDisplay.collidesWithUncategorizedLine(category, kind: kind) {
                collidingKinds.insert(kind)
            }
        }

        private static func category(of item: TransactionItem) -> String {
            item.category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }

        /// The rows in the order appended.
        var finished: [[String]] {
            var result = rows
            for kind in collidingKinds {
                for index in uncategorized[kind] ?? [] {
                    result[index][categoryColumn] += CategoryDisplay.germanNoCategorySuffix
                }
            }
            return result
        }
    }

    /// The receipt's file name, a placeholder for a receipt without one, or
    /// "" when there is no receipt.
    private static func defaultReceiptName(of item: TransactionItem) -> String {
        if let name = item.billFilename, !name.isEmpty { return name }
        return item.billType == nil ? "" : "(Beleg ohne Dateiname)"
    }
}

/// The change log as CSV: one row per event, newest first as given.
enum AuditLogCSV {

    /// "Änderungen" is the readable form of "Details" (see
    /// `AuditEvent.readableDetails`); "Details" keeps the raw JSON, so the
    /// record is complete even where the readable text leaves something out.
    static let header = ["Zeitpunkt", "Aktion", "Bereich", "Referenz", "Beschreibung", "Änderungen", "Details", "Anhang"]

    /// The row of one event. Reads no attachment bytes.
    ///
    /// - Parameter attachmentFileName: what "Anhang" shows; by default the
    ///   attachment's original file name. An export that writes attachments
    ///   to files passes the written name.
    static func row(for event: AuditEvent, attachmentFileName: String? = nil) -> [String] {
        [
            event.timestamp.map(CSVFormat.timestamp) ?? "",
            event.auditAction?.germanLabel ?? "",
            event.auditEntityKind?.germanLabel ?? "",
            event.reference ?? "",
            event.summary ?? "",
            event.readableDetails,
            event.details ?? "",
            attachmentFileName ?? event.attachmentFilename ?? "",
        ]
    }

    static func data(for events: [AuditEvent]) -> Data {
        CSVFormat.data(header: header, rows: events.map { row(for: $0) })
    }
}
