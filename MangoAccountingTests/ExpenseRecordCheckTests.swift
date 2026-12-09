//
//  ExpenseRecordCheckTests.swift
//  MangoAccountingTests
//
//  ESTV Wegleitung 15b asks that the records of the expenses name the
//  recipient and the kind of each expense. The report counts the expenses
//  without a client or supplier, and those without a category (possible
//  only for entries from version 1.0 and 1.1), and names the line of the
//  uncategorised entries alike in the app and in the PDF.
//

import Foundation
import Testing
@testable import MangoAccounting

@Suite("Annual report: expenses without a recipient or a category")
@MainActor
struct ExpenseRecordCheckTests {

    @Test("expenses without a client or supplier are counted in an info check that shows the transactions")
    func withoutCounterparty() throws {
        // 2026: the rent names Immo AG; the car expenses and the hosting
        // name no one. Income without a counterparty is not counted.
        let report = TwoYearScenario().report(2026)
        let check = try #require(report.checks.first { $0.id == "expensesWithoutCounterparty" })
        #expect(check.kind == .expensesWithoutCounterparty(2))
        #expect(check.severity == .info)
        #expect(check.action == .showTransactions)
    }

    @Test("legacy expenses without a category are counted in an info check as well")
    func withoutCategory() throws {
        let scenario = TwoYearScenario()
        #expect(!scenario.report(2026).checks.contains { $0.id == "expensesWithoutCategory" })
        scenario.bookings.append(ReportTransaction(
            id: "legacy", date: ReportTestSupport.day(2026, 2, 2), voucherNumber: 50, kind: .expense,
            category: "  ", text: "Porto", counterparty: "Post", amount: 12
        ))
        let report = scenario.report(2026)
        let check = try #require(report.checks.first { $0.id == "expensesWithoutCategory" })
        #expect(check.kind == .expensesWithoutCategory(1))
        #expect(check.severity == .info)
        #expect(check.action == .showTransactions)
        #expect(report.checks.first { $0.id == "expensesWithoutCounterparty" }?.kind == .expensesWithoutCounterparty(2))

        // The PDF names the line "Sonstige Ausgaben"; the app's label for it
        // has the same German text and is reserved, so no category can take it.
        #expect(PrintedReport.rows(report).contains { $0.first == "Sonstige Ausgaben" })
        #expect(CategoryDisplay.germanName("", kind: .expense) == "Sonstige Ausgaben")
        #expect(CategoryRules.reservedNames.isSuperset(of: CategoryDisplay.uncategorizedLineKeys))
    }

    /// The German of `key` in the translation files of the repository
    /// (scripts/translations/*.json), from which the catalog is generated.
    private func germanTranslation(of key: String) throws -> String? {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/translations")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        #expect(!files.isEmpty)
        for file in files {
            let entries = try JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: file))
            if let german = entries[key]?["de"] { return german }
        }
        return nil
    }

    @Test("the translations give the app's uncategorised lines the PDF's names")
    func sameNameInAppAndPDF() throws {
        #expect(try germanTranslation(of: "Miscellaneous income") == CategoryDisplay.germanName("", kind: .income))
        #expect(try germanTranslation(of: "Miscellaneous expenses") == CategoryDisplay.germanName("", kind: .expense))
    }
}
