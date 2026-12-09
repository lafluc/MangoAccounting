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

    @Test("the recipient may stand in the description; a closed year is not asked to be edited")
    func counterpartyDetail() throws {
        let open = ReportCheckText.counterpartyDetail(isClosed: false).key
        let closed = ReportCheckText.counterpartyDetail(isClosed: true).key
        for text in [open, closed] {
            #expect(text.contains("in the client / supplier field or in the description"))
            #expect(text.contains("Entries from before version 2.0 have no client / supplier field"))
        }
        #expect(open.contains("Where the description does not name the recipient, add the client or supplier"))
        #expect(!closed.contains("add the client"))
        #expect(closed.contains("This year is closed"))
        // Both have their German text in the translation files.
        #expect(try germanTranslation(of: open)?.contains("im Feld Kunde / Lieferant oder in der Beschreibung") == true)
        #expect(try germanTranslation(of: closed)?.contains("abgeschlossen") == true)

        // The report of a closed year still counts them, with the same action.
        let scenario = TwoYearScenario()
        let report = scenario.report(2026, closedOn: ReportTestSupport.day(2027, 3, 1))
        #expect(report.isClosed)
        let check = try #require(report.checks.first { $0.id == "expensesWithoutCounterparty" })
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
        #expect(try germanTranslation(of: "Miscellaneous income (no category)")
            == CategoryDisplay.germanName("", kind: .income) + CategoryDisplay.germanNoCategorySuffix)
        #expect(try germanTranslation(of: "Miscellaneous expenses (no category)")
            == CategoryDisplay.germanName("", kind: .expense) + CategoryDisplay.germanNoCategorySuffix)
    }

    @Test("a 1.2 category named like the uncategorised line leaves that line saying '(ohne Kategorie)'")
    func nameCollision() throws {
        let scenario = TwoYearScenario()
        // 1.2 reserved no names, so a ledger can hold this category.
        scenario.bookings += [
            ReportTransaction(id: "named", date: ReportTestSupport.day(2026, 4, 4), voucherNumber: 51, kind: .expense,
                              category: "Sonstige Ausgaben", text: "Diverses", counterparty: "Laden", amount: 40),
            ReportTransaction(id: "legacy", date: ReportTestSupport.day(2026, 2, 2), voucherNumber: 50, kind: .expense,
                              category: "", text: "Porto", counterparty: "Post", amount: 12),
        ]
        let report = scenario.report(2026)
        let labels = report.expenseLines.map(\.germanLabel)
        #expect(labels.contains("Sonstige Ausgaben") && labels.contains("Sonstige Ausgaben (ohne Kategorie)"))
        #expect(Set(labels).count == labels.count, "no two lines read alike: \(labels)")
        let rows = PrintedReport.rows(report)
        #expect(rows.contains { $0.first == "Sonstige Ausgaben (ohne Kategorie)" })
        // Only the line without a category is qualified, and the journal names its entries alike.
        #expect(report.expenseLines.filter(\.qualifiesUncategorized).map(\.kind) == [.expense(category: "")])
        let legacy = try #require(report.journal.first { $0.id == "legacy" })
        #expect(report.germanCategory(of: legacy) == "Sonstige Ausgaben (ohne Kategorie)")
        // The income line is not touched.
        #expect(!report.revenueLines.contains { $0.qualifiesUncategorized })

        // The app's label in any of its languages collides too, ignoring case.
        #expect(CategoryDisplay.collidesWithUncategorizedLine("miscellaneous expenses", kind: .expense))
        #expect(CategoryDisplay.collidesWithUncategorizedLine(" Sonstige Einnahmen", kind: .income))
        #expect(!CategoryDisplay.collidesWithUncategorizedLine("Sonstige Einnahmen", kind: .expense))
        #expect(!CategoryDisplay.collidesWithUncategorizedLine("", kind: .expense))
        // Without such a category, the line keeps its plain name.
        let plain = TwoYearScenario()
        plain.bookings.append(ReportTransaction(id: "legacy", date: ReportTestSupport.day(2026, 2, 2), voucherNumber: 50,
                                                kind: .expense, category: "", text: "Porto", counterparty: "Post", amount: 12))
        #expect(plain.report(2026).expenseLines.map(\.germanLabel).contains("Sonstige Ausgaben"))
        #expect(!plain.report(2026).expenseLines.contains { $0.qualifiesUncategorized })
    }
}
