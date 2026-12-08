// ReportArchive.swift
//
// Annual reports in the archive. Saving never replaces an earlier PDF of the
// same year: the first version of 2026 is numbered "2026", later ones
// "2026-2", "2026-3", … The entry is dated 31 December of the fiscal year, so
// its retention period runs from the end of the year it documents (Art. 958f
// OR: ten years from the end of the fiscal year), not from the day it was
// archived.

import Foundation

enum ReportArchive {

    /// The archived reports of `year`, oldest version first.
    static func versions(of year: Int, in documents: [SavedDocument]) -> [SavedDocument] {
        documents
            .filter { $0.type == .report && $0.fiscalYear == year }
            .sorted {
                (versionNumber(of: $0) ?? Int.max, $0.archivedAt ?? $0.date, $0.number)
                    < (versionNumber(of: $1) ?? Int.max, $1.archivedAt ?? $1.date, $1.number)
            }
    }

    /// 1 for "2026", n for "2026-n"; nil for a report number in any other form.
    static func versionNumber(of document: SavedDocument) -> Int? {
        let number = document.number.trimmingCharacters(in: .whitespaces)
        guard let year = SavedDocument.fiscalYear(fromReportNumber: number) else { return nil }
        let yearText = FiscalCalendar.yearText(year)
        if number == yearText { return 1 }
        guard number.hasPrefix(yearText + "-"),
              let version = Int(number.dropFirst(yearText.count + 1)), version >= 2
        else { return nil }
        return version
    }

    /// The number the next save of `year` gets: "2026" when there is none
    /// yet, otherwise one above the highest version.
    static func nextNumber(for year: Int, in documents: [SavedDocument]) -> String {
        let existing = versions(of: year, in: documents)
        guard !existing.isEmpty else { return FiscalCalendar.yearText(year) }
        let highest = existing.compactMap(versionNumber(of:)).max() ?? 1
        // A report of the year numbered in another form still counts.
        let next = max(highest, existing.count) + 1
        return "\(FiscalCalendar.yearText(year))-\(next)"
    }

    static func fileName(for number: String) -> String {
        "Jahresrechnung-\(number).pdf"
    }

    /// 31 December of `year` at noon, Swiss time — a date that reads as
    /// 31.12. in every time zone and belongs to the fiscal year.
    static func documentDate(for year: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = 12
        components.day = 31
        components.hour = 12
        return FiscalCalendar.calendar.date(from: components)
            ?? FiscalCalendar.yearBounds(year).end.addingTimeInterval(-12 * 3_600)
    }

    /// Archives `pdf` as a new version of the year's report and returns the
    /// stored entry. Earlier versions stay in the archive.
    @discardableResult
    static func save(pdf: Data, year: Int, in store: DocumentStore) throws -> SavedDocument {
        let number = nextNumber(for: year, in: try store.documents())
        let document = SavedDocument(
            number: number,
            fileName: fileName(for: number),
            date: documentDate(for: year),
            type: .report
        )
        return try store.save(document: document, data: pdf)
    }
}
