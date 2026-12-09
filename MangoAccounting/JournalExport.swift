// JournalExport.swift
//
// The journal of one fiscal year as a CSV file for Swiss Excel, with the
// columns of `JournalCSV` (the full data export writes the same columns):
// UTF-8 with a byte-order mark, semicolons, dates as dd.MM.yyyy, amounts with
// a dot and no grouping.

import SwiftUI
import UniformTypeIdentifiers

enum JournalExport {

    /// The bookings of `year` in journal order: by date, then voucher number
    /// (the order of the journal in the annual report).
    static func bookings(of year: Int, in transactions: [TransactionItem]) -> [TransactionItem] {
        transactions
            .compactMap { item in ReportTransaction(item).map { (item: item, order: $0) } }
            .filter { $0.order.fiscalYear == year }
            .sorted { ReportTransaction.journalOrder($0.order, $1.order) }
            .map(\.item)
    }

    /// The journal of `year` as CSV. Its entries without a category read as
    /// in the annual report's journal of the year: "(ohne Kategorie)" also
    /// when only the year before has a category with that line's name
    /// (`JournalCSV.Rows.countCategory(of:)`).
    static func csvData(for year: Int, transactions: [TransactionItem]) -> Data {
        var rows = JournalCSV.Rows()
        for item in transactions where item.date.map(FiscalCalendar.year(of:)) == year - 1 {
            rows.countCategory(of: item)
        }
        for item in bookings(of: year, in: transactions) { rows.append(item) }
        return CSVFormat.data(header: JournalCSV.header, rows: rows.finished)
    }

    static func fileName(for year: Int) -> String {
        "Journal-\(FiscalCalendar.yearText(year)).csv"
    }
}

/// A CSV file for `fileExporter`.
struct JournalCSVFile: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
