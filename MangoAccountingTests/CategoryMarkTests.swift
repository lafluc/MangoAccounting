//
//  CategoryMarkTests.swift
//  MangoAccountingTests
//
//  The marks of the categories: "Goods and materials" on an expense category
//  (Form 15a, Ziffer 2 b) and "Not VAT turnover" on an income category. They
//  are stored by name under a key of their own, follow a rename, go with a
//  delete, are logged, and are exported with the categories.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

private func freshDefaults() -> UserDefaults {
    UserDefaults(suiteName: "category-mark-tests-\(UUID().uuidString)")!
}

@Suite("Category marks: storage and rules")
@MainActor
struct CategoryMarkStorageTests {

    @Test("marks are stored under a key of their own; the category lists keep their format")
    func storedApart() throws {
        let defaults = freshDefaults()
        let manager = CategoryManager(defaults: defaults)
        _ = manager.add("Material", kind: .expense)
        _ = manager.add("Subventionen", kind: .income)
        #expect(defaults.data(forKey: CategoryMarks.storageKey) == nil)

        #expect(manager.setMark(.goodsAndMaterials, on: "Material", true) == .done)
        #expect(manager.setMark(.notVATTurnover, on: "Subventionen", true) == .done)
        let stored = try #require(defaults.data(forKey: CategoryMarks.storageKey))
        #expect(String(decoding: stored, as: UTF8.self)
            == #"{"goodsAndMaterials":["Material"],"notVATTurnover":["Subventionen"]}"#)
        // The lists are still plain arrays of names.
        let expense = try JSONDecoder().decode([String].self, from: try #require(defaults.data(forKey: CategoryManager.expenseStorageKey)))
        #expect(expense.contains("Material"))

        let reloaded = CategoryManager(defaults: defaults)
        #expect(reloaded.mark(of: "Material", kind: .expense) == .goodsAndMaterials)
        #expect(reloaded.mark(of: "Subventionen", kind: .income) == .notVATTurnover)
        // The other kind's category of the same name is a different category.
        #expect(reloaded.mark(of: "Material", kind: .income) == nil)

        // Without marks, nothing is stored, as before marks existed.
        reloaded.setMark(.goodsAndMaterials, on: "Material", false)
        reloaded.setMark(.notVATTurnover, on: "Subventionen", false)
        #expect(defaults.data(forKey: CategoryMarks.storageKey) == nil)
    }

    @Test("a mark goes only on a listed category of its kind, never on the car category")
    func rules() {
        let manager = CategoryManager(defaults: freshDefaults())
        _ = manager.add("Sales", kind: .income)
        #expect(manager.setMark(.goodsAndMaterials, on: "Sales", true) == .refused)
        #expect(manager.setMark(.goodsAndMaterials, on: CategoryDisplay.carExpensesKey, true) == .refused)
        #expect(manager.setMark(.goodsAndMaterials, on: "Not in the list", true) == .refused)
        #expect(manager.marks.isEmpty)
        #expect(CategoryMark.available(for: .expense) == .goodsAndMaterials)
        #expect(CategoryMark.available(for: .income) == .notVATTurnover)
        #expect(CategoryMark.available(for: .privateWithdrawal) == nil)
    }

    @Test("a booking's category matches its mark trimmed, as the report groups it")
    func trimmedMatch() {
        var marks = CategoryMarks()
        marks.set(.goodsAndMaterials, "Material", true)
        #expect(marks.contains(.goodsAndMaterials, " Material "))
        #expect(!marks.contains(.goodsAndMaterials, "material"))
    }

    @Test("a name 1.2 saved with surrounding spaces is marked, shown, counted and cleared like any other")
    func untrimmedName() throws {
        let defaults = freshDefaults()
        // 1.2 appended the name as typed.
        defaults.set(try JSONEncoder().encode(["Material "]), forKey: CategoryManager.expenseStorageKey)
        defaults.set(try JSONEncoder().encode([" Unterricht"]), forKey: CategoryManager.incomeStorageKey)
        let manager = CategoryManager(defaults: defaults)
        #expect(manager.setMark(.goodsAndMaterials, on: "Material ", true) == .done)
        #expect(manager.setMark(.notVATTurnover, on: " Unterricht", true) == .done)
        let stored = try #require(defaults.data(forKey: CategoryMarks.storageKey))
        #expect(String(decoding: stored, as: UTF8.self)
            == #"{"goodsAndMaterials":["Material"],"notVATTurnover":["Unterricht"]}"#)
        // The row shows the mark, and the bookings (grouped trimmed) carry it.
        #expect(manager.mark(of: "Material ", kind: .expense) == .goodsAndMaterials)
        #expect(manager.marks.contains(.goodsAndMaterials, "Material"))

        let scenario = TwoYearScenario()
        scenario.bookings.append(ReportTransaction(
            id: "goods", date: ReportTestSupport.day(2026, 5, 1), voucherNumber: 77, kind: .expense,
            category: "Material ", text: "Holz", counterparty: "Sägerei AG", amount: 900
        ))
        scenario.marks = manager.marks
        let report = scenario.report(2026)
        #expect(report.costOfGoods.payments == 900 && report.costOfGoods.paymentCategories == ["Material"])
        let standing = ThresholdRevenue.standing(
            of: 2026, incomeByCategory: ["Beratung": 60_000, "Unterricht": 50_000],
            receivablesAtEnd: 0, receivablesAtStart: 0, marks: manager.marks, businessStart: nil
        )
        #expect(standing.vatRevenue == 60_000)
        let csv = String(decoding: DataExport.categoriesCSV(income: manager.incomeCategories,
                                                            expense: manager.expenseCategories,
                                                            marks: manager.marks), as: UTF8.self)
        // The export keeps the name as stored, quoted for its trailing space.
        #expect(csv.contains(#"Ausgabe;"Material ";Waren und Material (Formular 15a, Ziffer 2 b)"#))

        // Clearing it clears it.
        #expect(manager.setMark(.goodsAndMaterials, on: "Material ", false) == .done)
        #expect(manager.mark(of: "Material ", kind: .expense) == nil)
        #expect(manager.marks.categories(.goodsAndMaterials).isEmpty)
        // Marks a pre-release build stored untrimmed read trimmed.
        defaults.set(Data(#"{"goodsAndMaterials":["Material "]}"#.utf8), forKey: CategoryMarks.storageKey)
        #expect(CategoryManager(defaults: defaults).mark(of: "Material ", kind: .expense) == .goodsAndMaterials)
    }

    @Test("names that share a mark keep it while either is listed")
    func sharedTrimmedName() throws {
        let defaults = freshDefaults()
        defaults.set(try JSONEncoder().encode(["Material", "Material "]), forKey: CategoryManager.expenseStorageKey)
        let manager = CategoryManager(defaults: defaults)
        manager.setMark(.goodsAndMaterials, on: "Material ", true)
        manager.delete("Material ", kind: .expense)
        #expect(manager.mark(of: "Material", kind: .expense) == .goodsAndMaterials)
        manager.delete("Material", kind: .expense)
        #expect(manager.marks.isEmpty)
    }

    @Test("marks a later version wrote are kept when this one writes")
    func unknownMarksKept() throws {
        let defaults = freshDefaults()
        defaults.set(Data(#"{"goodsAndMaterials":["Material"],"futureMark":["X"]}"#.utf8), forKey: CategoryMarks.storageKey)
        let manager = CategoryManager(defaults: defaults)
        _ = manager.add("Material", kind: .expense)
        manager.setMark(.goodsAndMaterials, on: "Material", false)
        let stored = try #require(defaults.data(forKey: CategoryMarks.storageKey))
        #expect(String(decoding: stored, as: UTF8.self) == #"{"futureMark":["X"]}"#)
    }

    @Test("stored marks that cannot be read are kept unchanged for the export")
    func unreadableKept() {
        let defaults = freshDefaults()
        let garbage = Data("not json".utf8)
        defaults.set(garbage, forKey: CategoryMarks.storageKey)
        let manager = CategoryManager(defaults: defaults)
        #expect(manager.marks.isEmpty)
        #expect(manager.hasUnreadableCopy)
        #expect(defaults.data(forKey: CategoryMarks.storageKey + "-unreadable") == garbage)
        #expect(DataExport.keptUnreadable(in: defaults).contains { $0.file == "category-marks-unreadable.json" && $0.data == garbage })
    }

    @Test("the export lists each category with its mark in a column after the earlier ones")
    func exported() {
        var marks = CategoryMarks()
        marks.set(.goodsAndMaterials, "Material", true)
        marks.set(.notVATTurnover, "Subventionen", true)
        let csv = String(decoding: DataExport.categoriesCSV(income: ["Honorare", "Subventionen"], expense: ["Material", "Miete"],
                                                            marks: marks), as: UTF8.self)
        let lines = csv.dropFirst().components(separatedBy: "\r\n").filter { !$0.isEmpty }
        #expect(lines == [
            "Art;Kategorie;Kennzeichnung",
            "Einnahme;Honorare;",
            "Einnahme;Subventionen;Kein MWST-Umsatz (Art. 18 Abs. 2 und Art. 21 Abs. 2 MWSTG)",
            "Ausgabe;Material;Waren und Material (Formular 15a, Ziffer 2 b)",
            "Ausgabe;Miete;",
        ])
    }
}

@Suite("Category marks: rename, delete and the change log", .serialized)
@MainActor
struct CategoryMarkLogTests {

    private func categoryEvents(_ context: NSManagedObjectContext) -> [AuditEvent] {
        AuditTrail.allEvents(in: context).filter { $0.auditEntityKind == .category }
            .sorted { ($0.timestamp ?? .distantPast) < ($1.timestamp ?? .distantPast) }
    }

    @Test("setting and clearing a mark is logged as a change of the category")
    func setAndClear() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        let manager = CategoryManager(defaults: freshDefaults())
        _ = manager.add("Material", kind: .expense)

        manager.setMark(.goodsAndMaterials, on: "Material", true, in: context)
        manager.setMark(.goodsAndMaterials, on: "Material", true, in: context)  // no change, no entry
        manager.setMark(.goodsAndMaterials, on: "Material", false, in: context)
        let events = categoryEvents(context)
        #expect(events.map(\.summary) == [
            "Kategorie «Material»: gekennzeichnet als Waren und Material (Formular 15a, Ziffer 2 b)",
            "Kategorie «Material»: Kennzeichnung Waren und Material (Formular 15a, Ziffer 2 b) entfernt",
        ])
        #expect(events.allSatisfy { $0.auditAction == .update && $0.reference == "Material" })
        let first = try #require(events.first)
        #expect(first.fieldChanges.map(\.key) == ["categoryMark"])
        #expect(first.readableDetails.contains("Kennzeichnung der Kategorie: – → Waren und Material (Formular 15a, Ziffer 2 b)"))
        #expect(first.readableDetails.contains("Art: Ausgabe"))
    }

    @Test("a rename moves the mark to the new name and logs it; a delete removes the mark and logs it")
    func renameAndDelete() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        let defaults = freshDefaults()
        let manager = CategoryManager(defaults: defaults)
        _ = manager.add("Material", kind: .expense)
        let item = TransactionItem(context: context)
        item.id = UUID()
        item.kind = .expense
        item.amount = 120
        item.date = ReportTestSupport.day(2026, 3, 1)
        item.category = "Material"
        item.details = "Holz"
        try context.save()
        manager.setMark(.goodsAndMaterials, on: "Material", true, in: context)

        #expect(manager.rename("Material", to: "Waren", kind: .expense, in: context) == .success("Waren"))
        #expect(manager.mark(of: "Waren", kind: .expense) == .goodsAndMaterials)
        #expect(manager.mark(of: "Material", kind: .expense) == nil)
        #expect(CategoryManager(defaults: defaults).mark(of: "Waren", kind: .expense) == .goodsAndMaterials)

        manager.delete("Waren", kind: .expense, in: context)
        #expect(manager.marks.isEmpty)
        #expect(defaults.data(forKey: CategoryMarks.storageKey) == nil)

        let summaries = categoryEvents(context).map(\.summary)
        #expect(summaries == [
            "Kategorie «Material»: gekennzeichnet als Waren und Material (Formular 15a, Ziffer 2 b)",
            "Kategorie «Material» umbenannt in «Waren»: Kennzeichnung Waren und Material (Formular 15a, Ziffer 2 b) übernommen",
            "Kategorie «Waren» gelöscht: Kennzeichnung Waren und Material (Formular 15a, Ziffer 2 b) entfernt",
        ])
        let renamed = try #require(categoryEvents(context).dropFirst().first)
        #expect(renamed.fieldChanges.map(\.key) == ["category"])
        let unlabelled = categoryEvents(context)
            .reduce(into: Set<String>()) { $0.formUnion($1.detailsObject.keys) }
            .union(["categoryMark", "category", "type"])
            .subtracting(AuditField.knownKeys)
        #expect(unlabelled.isEmpty, "keys without a label: \(unlabelled.sorted())")
        #expect(AuditEntityKind.category.germanLabel == "Kategorie")
    }

    @Test("a name 1.2 saved with a trailing space keeps its mark through a rename and loses it with a delete")
    func untrimmedRenameAndDelete() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        let defaults = freshDefaults()
        defaults.set(try JSONEncoder().encode(["Material "]), forKey: CategoryManager.expenseStorageKey)
        let manager = CategoryManager(defaults: defaults)
        manager.setMark(.goodsAndMaterials, on: "Material ", true, in: context)
        // Renaming to the trimmed name keeps the mark.
        #expect(manager.rename("Material ", to: "Material", kind: .expense, in: context) == .success("Material"))
        #expect(manager.mark(of: "Material", kind: .expense) == .goodsAndMaterials)
        #expect(manager.rename("Material", to: "Waren ", kind: .expense, in: context) == .success("Waren"))
        #expect(manager.marks.categories(.goodsAndMaterials) == ["Waren"])
        manager.delete("Waren", kind: .expense, in: context)
        #expect(manager.marks.isEmpty)
        #expect(categoryEvents(context).count == 4)
    }

    @Test("a category without a mark is renamed and deleted without a mark entry")
    func unmarked() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        let manager = CategoryManager(defaults: freshDefaults())
        _ = manager.add("Miete", kind: .expense)
        #expect(manager.rename("Miete", to: "Raum", kind: .expense, in: context) == .success("Raum"))
        manager.delete("Raum", kind: .expense, in: context)
        #expect(categoryEvents(context).isEmpty)
    }
}
