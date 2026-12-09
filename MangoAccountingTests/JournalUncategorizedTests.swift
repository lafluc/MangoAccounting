//
//  JournalUncategorizedTests.swift
//  MangoAccountingTests
//
//  The journal CSV, of one year and in the full data export, labels the
//  entries without a category as the annual report does: "Sonstige Ausgaben
//  (ohne Kategorie)" when the file also holds a category of the user with
//  that name, which version 1.2 allowed. The journal of one year also counts
//  the year before, as the report's income statement shows it beside the
//  year.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

@Suite("Journal CSV: the entries without a category", .serialized)
@MainActor
struct JournalUncategorizedTests {

    private let day = ReportTestSupport.day

    @discardableResult
    private func entry(_ kind: TransactionKind, _ category: String?, on date: Date,
                       in context: NSManagedObjectContext) -> TransactionItem {
        let item = TransactionItem(context: context)
        item.id = UUID()
        item.kind = kind
        item.amount = 50
        item.date = date
        item.category = category
        item.details = "Eintrag"
        return item
    }

    /// The "Kategorie" cells of a journal file, in its order.
    private func categoryCells(_ data: Data?) throws -> [String] {
        let text = String(decoding: try #require(data), as: UTF8.self)
        let lines = text.dropFirst().components(separatedBy: "\r\n").filter { !$0.isEmpty }
        #expect(lines.first == JournalCSV.header.joined(separator: ";"))
        return lines.dropFirst().map { $0.components(separatedBy: ";")[JournalCSV.categoryColumn] }
    }

    @Test("with a category of that name, the entries without a category say so, in both exports")
    func qualified() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        entry(.expense, "", on: day(2026, 3, 1), in: context)
        entry(.expense, "Sonstige Ausgaben ", on: day(2026, 3, 2), in: context)
        entry(.expense, nil, on: day(2026, 3, 3), in: context)
        entry(.income, "", on: day(2026, 3, 4), in: context)
        entry(.expense, "Miete", on: day(2026, 3, 5), in: context)
        entry(.privateWithdrawal, "", on: day(2026, 3, 6), in: context)
        // Another year without the category keeps the plain name.
        entry(.expense, "", on: day(2025, 6, 1), in: context)
        try context.save()
        let all = try context.fetch(TransactionItem.fetchRequest())

        let expected2026 = [
            "Sonstige Ausgaben (ohne Kategorie)", "Sonstige Ausgaben", "Sonstige Ausgaben (ohne Kategorie)",
            "Sonstige Einnahmen", "Miete", "",
        ]
        #expect(try categoryCells(JournalExport.csvData(for: 2026, transactions: all)) == expected2026)
        #expect(try categoryCells(JournalExport.csvData(for: 2025, transactions: all)) == ["Sonstige Ausgaben"])

        // The full export holds every year in one file, so 2025's entry says so too.
        let suite = "MangoJournalUncategorized.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sink = DataExportTests.MemorySink()
        _ = try DataExport.export(context: context, archiveDirectory: nil, defaults: defaults,
                                  now: day(2026, 11, 1), appVersion: "2.0", sink: sink)
        #expect(try categoryCells(sink.files[DataExport.transactionsFile])
            == ["Sonstige Ausgaben (ohne Kategorie)"] + expected2026)
    }

    @Test("the app's name of the line counts too, per kind; without such a category nothing changes")
    func perKind() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        let items = [
            entry(.income, "Miscellaneous income", on: day(2026, 1, 5), in: context),
            entry(.income, " ", on: day(2026, 1, 6), in: context),
            entry(.expense, "", on: day(2026, 1, 7), in: context),
            entry(.expense, "Sonstige Einnahmen", on: day(2026, 1, 8), in: context),
        ]
        try context.save()
        #expect(try categoryCells(JournalCSV.data(for: items)) == [
            "Miscellaneous income", "Sonstige Einnahmen (ohne Kategorie)", "Sonstige Ausgaben", "Sonstige Einnahmen",
        ])
        #expect(try categoryCells(JournalCSV.data(for: [items[1], items[2]])) == [
            "Sonstige Einnahmen", "Sonstige Ausgaben",
        ])
    }

    @Test("the journal of a year counts the year before's categories, as the annual report's journal does")
    func previousYear() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        // "Sonstige Ausgaben" has entries in 2025 only.
        entry(.expense, "Sonstige Ausgaben", on: day(2025, 5, 1), in: context)
        entry(.expense, "", on: day(2025, 6, 1), in: context)
        entry(.expense, "", on: day(2026, 3, 1), in: context)
        entry(.income, "", on: day(2026, 3, 2), in: context)
        entry(.expense, "", on: day(2027, 2, 1), in: context)
        try context.save()
        let all = try context.fetch(TransactionItem.fetchRequest())
        let balance = IsolatedBalanceStore()

        let expected = [
            2025: ["Sonstige Ausgaben", "Sonstige Ausgaben (ohne Kategorie)"],
            // Only the year before counts, and only for its own kind.
            2026: ["Sonstige Ausgaben (ohne Kategorie)", "Sonstige Einnahmen"],
            2027: ["Sonstige Ausgaben"],
        ]
        for (year, cells) in expected.sorted(by: { $0.key < $1.key }) {
            #expect(try categoryCells(JournalExport.csvData(for: year, transactions: all)) == cells, "CSV \(year)")
            let report = AnnualReportBuilder(
                year: year, transactions: all, assets: [], invoices: [], balanceStore: balance.store,
                identity: ReportIdentity()
            ).build()
            #expect(report.journal.map { report.germanCategory(of: $0) } == cells, "PDF \(year)")
        }
    }
}
