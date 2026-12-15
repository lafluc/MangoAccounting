//
//  CategoryMarkChangeTests.swift
//  MangoAccountingTests
//
//  A change of a category's mark is made only once the change log has it:
//  set, cleared, removed with a deleted category, or moved with a renamed
//  one. And before a mark change alters a closed fiscal year (its Form 15a
//  figures or its VAT turnover), Manage Categories asks; these tests cover
//  which closed years a change alters.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

/// A container whose store refuses every save, holding what `seed` saved
/// before it was opened read-only.
@MainActor
private func makeRefusingContainer(seed: (NSManagedObjectContext) throws -> Void) throws -> NSPersistentContainer {
    let model = PersistenceController.shared.container.managedObjectModel
    let url = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("MangoRefusingMarks-\(UUID().uuidString).sqlite")
    var loadError: Error?

    let writer = NSPersistentContainer(name: "MangoAccounting", managedObjectModel: model)
    let writable = NSPersistentStoreDescription(url: url)
    writable.type = NSSQLiteStoreType
    writer.persistentStoreDescriptions = [writable]
    writer.loadPersistentStores { _, error in loadError = error }
    if let loadError { throw loadError }
    try seed(writer.viewContext)
    if writer.viewContext.hasChanges { try writer.viewContext.save() }
    for store in writer.persistentStoreCoordinator.persistentStores {
        try writer.persistentStoreCoordinator.remove(store)
    }

    let container = NSPersistentContainer(name: "MangoAccounting", managedObjectModel: model)
    let readOnly = NSPersistentStoreDescription(url: url)
    readOnly.type = NSSQLiteStoreType
    readOnly.isReadOnly = true
    container.persistentStoreDescriptions = [readOnly]
    container.loadPersistentStores { _, error in loadError = error }
    if let loadError { throw loadError }
    AuditTrail.install(on: container.viewContext)
    return container
}

@discardableResult
private func booking(_ kind: TransactionKind, _ category: String, on date: Date, amount: Double = 100,
                     invoice: String? = nil, in context: NSManagedObjectContext) -> TransactionItem {
    let item = TransactionItem(context: context)
    item.id = UUID()
    item.kind = kind
    item.amount = amount
    item.date = date
    item.category = category
    item.details = "Test"
    item.linkedInvoiceNumber = invoice
    return item
}

/// Category lists and marks on a defaults domain of their own.
private final class IsolatedCategories {
    let suiteName = "MangoCategoryMarkChange.\(UUID().uuidString)"
    let defaults: UserDefaults
    let manager: CategoryManager

    init(expense: [String] = [], income: [String] = []) throws {
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.set(try JSONEncoder().encode(expense), forKey: CategoryManager.expenseStorageKey)
        defaults.set(try JSONEncoder().encode(income), forKey: CategoryManager.incomeStorageKey)
        manager = CategoryManager(defaults: defaults)
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }
}

@Suite("Category marks when the change log cannot record them", .serialized)
@MainActor
struct CategoryMarkNotLoggedTests {

    private let day = ReportTestSupport.day

    @Test("a mark is neither set nor cleared without its entry in the change log")
    func setAndClear() throws {
        let categories = try IsolatedCategories(expense: ["Material"])
        let manager = categories.manager
        let refusing = try makeRefusingContainer { _ in }
        defer { AuditTrail.uninstall(from: refusing.viewContext) }

        #expect(manager.setMark(.goodsAndMaterials, on: "Material", true, in: refusing.viewContext) == .notLogged)
        #expect(manager.mark(of: "Material", kind: .expense) == nil)
        #expect(categories.defaults.data(forKey: CategoryMarks.storageKey) == nil, "nothing stored")

        // Set without a log (as the snapshots do), then cleared through the refusing one.
        #expect(manager.setMark(.goodsAndMaterials, on: "Material", true) == .done)
        let stored = categories.defaults.data(forKey: CategoryMarks.storageKey)
        #expect(manager.setMark(.goodsAndMaterials, on: "Material", false, in: refusing.viewContext) == .notLogged)
        #expect(manager.mark(of: "Material", kind: .expense) == .goodsAndMaterials)
        #expect(categories.defaults.data(forKey: CategoryMarks.storageKey) == stored)
        #expect(CategoryManager(defaults: categories.defaults).mark(of: "Material", kind: .expense) == .goodsAndMaterials)
        #expect(AuditTrail.allEvents(in: refusing.viewContext).isEmpty)

        // No change needs no entry.
        #expect(manager.setMark(.goodsAndMaterials, on: "Material", true, in: refusing.viewContext) == .done)
    }

    @Test("a marked category is not deleted without the entry for its mark")
    func delete() throws {
        let categories = try IsolatedCategories(expense: ["Miete", "Material", "Material ", "Waren"])
        let manager = categories.manager
        manager.setMark(.goodsAndMaterials, on: "Material", true)
        manager.setMark(.goodsAndMaterials, on: "Waren", true)
        let storedList = categories.defaults.data(forKey: CategoryManager.expenseStorageKey)
        let refusing = try makeRefusingContainer { _ in }
        defer { AuditTrail.uninstall(from: refusing.viewContext) }

        #expect(manager.markRemoved(byDeleting: "Waren", kind: .expense) == .goodsAndMaterials)
        #expect(manager.delete("Waren", kind: .expense, in: refusing.viewContext) == .notLogged)
        #expect(manager.expenseCategories.contains("Waren"))
        #expect(manager.mark(of: "Waren", kind: .expense) == .goodsAndMaterials)
        #expect(categories.defaults.data(forKey: CategoryManager.expenseStorageKey) == storedList)

        // "Material " shares its mark with "Material", which stays listed:
        // no mark is removed, so nothing needs logging.
        #expect(manager.markRemoved(byDeleting: "Material ", kind: .expense) == nil)
        #expect(manager.delete("Material ", kind: .expense, in: refusing.viewContext) == .done)
        #expect(manager.mark(of: "Material", kind: .expense) == .goodsAndMaterials)
        // An unmarked category has nothing to log.
        #expect(manager.delete("Miete", kind: .expense, in: refusing.viewContext) == .done)
        #expect(manager.expenseCategories.filter { $0 != CategoryDisplay.carExpensesKey } == ["Material", "Waren"])
        #expect(AuditTrail.allEvents(in: refusing.viewContext).isEmpty)
    }

    @Test("a rename that the log cannot save changes neither the entries, nor the list, nor the mark")
    func rename() throws {
        let categories = try IsolatedCategories(expense: ["Material"])
        let manager = categories.manager
        manager.setMark(.goodsAndMaterials, on: "Material", true)
        let storedMarks = categories.defaults.data(forKey: CategoryMarks.storageKey)
        let refusing = try makeRefusingContainer { context in
            booking(.expense, "Material", on: day(2025, 5, 2), in: context)
        }
        let context = refusing.viewContext
        defer { AuditTrail.uninstall(from: context) }

        guard case .failure(.saveFailed) = manager.rename("Material", to: "Waren", kind: .expense, in: context) else {
            Issue.record("the rename went through")
            return
        }
        let entries = try context.fetch(TransactionItem.fetchRequest())
        #expect(entries.map(\.category) == ["Material"])
        #expect(manager.expenseCategories.contains("Material") && !manager.expenseCategories.contains("Waren"))
        #expect(manager.mark(of: "Material", kind: .expense) == .goodsAndMaterials)
        #expect(manager.mark(of: "Waren", kind: .expense) == nil)
        #expect(categories.defaults.data(forKey: CategoryMarks.storageKey) == storedMarks)
        #expect(!context.hasChanges)
    }

    @Test("with a working log, a rename saves the entries and the mark's move in one save")
    func renameLogged() throws {
        let categories = try IsolatedCategories(expense: ["Material"])
        let manager = categories.manager
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        booking(.expense, "Material", on: day(2025, 5, 2), in: context)
        try context.save()
        manager.setMark(.goodsAndMaterials, on: "Material", true)

        #expect(manager.rename("Material", to: "Waren", kind: .expense, in: context) == .success("Waren"))
        #expect(!context.hasChanges, "nothing left unsaved")
        let events = AuditTrail.allEvents(in: context)
        #expect(events.contains { $0.auditEntityKind == .category && $0.reference == "Waren" })
        #expect(events.contains { $0.auditEntityKind == .transaction })
        #expect(manager.mark(of: "Waren", kind: .expense) == .goodsAndMaterials)
    }
}

@Suite("Which closed years a change of a mark changes")
struct CategoryMarkImpactTests {

    private let day = ReportTestSupport.day
    private let all = [2023, 2024, 2025, 2026]

    private func marks(_ mark: CategoryMark, _ names: String...) -> CategoryMarks {
        var marks = CategoryMarks()
        for name in names { marks.set(mark, name, true) }
        return marks
    }

    @Test("the years with bookings in the category, compared trimmed")
    func bookingYears() {
        let bookings = [
            CategoryMarkImpact.Booking(date: day(2024, 3, 1), category: "Material "),
            CategoryMarkImpact.Booking(date: day(2026, 3, 1), category: "Material"),
            CategoryMarkImpact.Booking(date: day(2025, 3, 1), category: "Miete"),
        ]
        let goods = CategoryMarkImpact.years(
            all, changing: .goodsAndMaterials, on: "Material", to: true, marks: marks(.goodsAndMaterials, "Waren"),
            bookings: bookings, documents: [], yearsWithGoods: [2023]
        )
        #expect(goods == [2024, 2026], "2023 has goods, but another category is marked already")
        // Clearing is a change too; setting what is set is none.
        #expect(CategoryMarkImpact.years(
            all, changing: .goodsAndMaterials, on: "Material", to: false, marks: marks(.goodsAndMaterials, "Material"),
            bookings: bookings, documents: [], yearsWithGoods: []
        ) == [2024, 2026])
        #expect(CategoryMarkImpact.years(
            all, changing: .goodsAndMaterials, on: "Material", to: true, marks: marks(.goodsAndMaterials, "Material"),
            bookings: bookings, documents: [], yearsWithGoods: [2023]
        ).isEmpty)
        // Only the given years count.
        #expect(CategoryMarkImpact.years(
            [2024], changing: .goodsAndMaterials, on: "Material", to: true, marks: CategoryMarks(),
            bookings: bookings, documents: [], yearsWithGoods: []
        ) == [2024])
    }

    @Test("the first goods category marked, or the last one cleared, changes every year with goods")
    func firstGoodsMark() {
        #expect(CategoryMarkImpact.years(
            all, changing: .goodsAndMaterials, on: "Material", to: true, marks: CategoryMarks(),
            bookings: [], documents: [], yearsWithGoods: [2023, 2025]
        ) == [2023, 2025])
        #expect(CategoryMarkImpact.years(
            all, changing: .goodsAndMaterials, on: "Material", to: false, marks: marks(.goodsAndMaterials, "Material"),
            bookings: [], documents: [], yearsWithGoods: [2025]
        ) == [2025])
    }

    @Test("an invoice open at a year end and paid in the category changes that year and the next")
    func openInvoices() {
        let invoice = ReportTestSupport.invoice("RE-2024-9", total: 5_000, issued: day(2024, 12, 15),
                                                paid: day(2026, 1, 20))
        let payment = CategoryMarkImpact.Booking(date: day(2026, 1, 20), category: "Unterricht",
                                                 linkedInvoiceNumber: " RE-2024-9")
        // Open on 31.12.2024 and 31.12.2025: 2024, 2025 and, through the payment, 2026.
        #expect(CategoryMarkImpact.years(
            all, changing: .notVATTurnover, on: "Unterricht", to: true, marks: CategoryMarks(),
            bookings: [payment], documents: [invoice], yearsWithGoods: [2023]
        ) == [2024, 2025, 2026])
        // A payment not linked to the invoice changes only its own year.
        var unlinked = payment
        unlinked.linkedInvoiceNumber = nil
        #expect(CategoryMarkImpact.years(
            all, changing: .notVATTurnover, on: "Unterricht", to: true, marks: CategoryMarks(),
            bookings: [unlinked], documents: [invoice], yearsWithGoods: []
        ) == [2026])
        // A payment in another category leaves the invoice's years alone.
        var other = payment
        other.category = "Beratung"
        #expect(CategoryMarkImpact.years(
            all, changing: .notVATTurnover, on: "Unterricht", to: true, marks: CategoryMarks(),
            bookings: [other], documents: [invoice], yearsWithGoods: []
        ).isEmpty)
    }

    @Test("read from the stores: only closed years, with the stock that shows Ziffer 2")
    @MainActor
    func fromStores() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        booking(.expense, "Material", on: day(2024, 2, 1), in: context)
        booking(.expense, "Material", on: day(2026, 2, 1), in: context)
        booking(.income, "Unterricht", on: day(2026, 1, 20), invoice: "RE-2025-4", in: context)
        try context.save()

        let suite = "MangoCategoryMarkImpact.\(UUID().uuidString)"
        let lockDefaults = try #require(UserDefaults(suiteName: suite))
        defer { lockDefaults.removePersistentDomain(forName: suite) }
        let lock = FiscalYearLock(defaults: lockDefaults)
        let balance = IsolatedBalanceStore()
        balance.store.set(BalanceSheetInputs(stock: 800), for: 2023)

        // Nothing closed: nothing to ask, and nothing read.
        var documentReads = 0
        let invoice = ReportTestSupport.invoice("RE-2025-4", total: 900, issued: day(2025, 12, 10), paid: day(2026, 1, 20))
        let documents = { documentReads += 1; return [invoice] }
        #expect(CategoryMarkImpact.closedYears(
            changing: .goodsAndMaterials, on: "Material", to: true, marks: CategoryMarks(), in: context,
            documents: documents, balanceStore: balance.store, lock: lock
        ).isEmpty)

        lock.close(2023, context: nil)
        lock.close(2024, context: nil)
        lock.close(2025, context: nil)
        #expect(CategoryMarkImpact.closedYears(
            changing: .goodsAndMaterials, on: "Material", to: true, marks: CategoryMarks(), in: context,
            documents: documents, balanceStore: balance.store, lock: lock
        ) == [2023, 2024, 2025], """
            No category was marked: 2023 ends and 2024 starts with the stock, and 2025 shows 2024's stock \
            change in its previous-year column; 2024 also has a booking; 2026 is open
            """)
        #expect(documentReads == 0, "the goods mark needs no archive")
        #expect(CategoryMarkImpact.closedYears(
            changing: .goodsAndMaterials, on: "Material", to: true, marks: marks(.goodsAndMaterials, "Waren"),
            in: context, documents: documents, balanceStore: balance.store, lock: lock
        ) == [2024])
        // 2025 ends with RE-2025-4 open, paid in 2026 in the category.
        #expect(CategoryMarkImpact.closedYears(
            changing: .notVATTurnover, on: "Unterricht", to: true, marks: CategoryMarks(), in: context,
            documents: documents, balanceStore: balance.store, lock: lock
        ) == [2025])
        #expect(documentReads == 1)
    }

    @Test("a stock that only the previous year's column shows counts too, also while the previous year is open")
    @MainActor
    func stockOfThePreviousYear() throws {
        // 2025 starts with a stock of 2'000 and ends with none. 2026 has no
        // stock of its own, but its report shows 2025's stock change.
        let scenario = TwoYearScenario()
        scenario.updateInputs(of: 2025) { $0.openingStock = 2_000; $0.stock = 0 }
        #expect(CategoryMarkImpact.hasGoods(in: 2026, balanceStore: scenario.store))
        #expect(!CategoryMarkImpact.hasGoods(in: 2027, balanceStore: scenario.store))
        let before = PrintedReport.rows(scenario.report(2026))
        scenario.marks.set(.goodsAndMaterials, "Materialaufwand", true)
        #expect(PrintedReport.rows(scenario.report(2026)) != before, "Ziffer 2 e and Ziffer 3 get amounts")

        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        let suite = "MangoCategoryMarkImpact.\(UUID().uuidString)"
        let lockDefaults = try #require(UserDefaults(suiteName: suite))
        defer { lockDefaults.removePersistentDomain(forName: suite) }
        let lock = FiscalYearLock(defaults: lockDefaults)
        func asked() -> [Int] {
            CategoryMarkImpact.closedYears(
                changing: .goodsAndMaterials, on: "Materialaufwand", to: true, marks: CategoryMarks(), in: context,
                documents: { [] }, balanceStore: scenario.store, lock: lock
            )
        }
        lock.close(2026, context: nil)
        #expect(asked() == [2026])
        lock.close(2025, context: nil)
        #expect(asked() == [2025, 2026])
    }

    @Test("the years with goods are those whose report shows a stock or goods debts, with or without bookings")
    @MainActor
    func hasGoodsFollowsTheReport() {
        let goodsDebt = BalanceSheetLine(name: "Papeterie AG", amount: 300, payableKind: .goodsAndMaterials)
        // A stock counts for each year whose balance sheet shows it and for
        // the year after the last of them, through the stock change in that
        // year's previous-year column. An opening value is on the balance
        // sheet of its own year only.
        let setups: [(name: String, expected: [Int], apply: (TwoYearScenario) -> Void)] = [
            ("no stock and no goods debts", [], { _ in }),
            ("a stock at the start of 2025 only", [2025, 2026], { scenario in
                scenario.updateInputs(of: 2025) { $0.openingStock = 2_000; $0.stock = 0 }
            }),
            ("a stock list at the end of 2025", [2025, 2026, 2027], { scenario in
                scenario.updateInputs(of: 2025) { $0.setLines([TwoYearScenario.stockAtEnd2025], for: .stock) }
            }),
            ("an empty stock list at the end of 2025", [], { scenario in
                scenario.updateInputs(of: 2025) { $0.setLines([], for: .stock) }
            }),
            ("goods debts at the end of 2025", [2025, 2026], { scenario in
                scenario.updateInputs(of: 2025) { $0.setLines([goodsDebt], for: .payables) }
            }),
            ("a stock at the start of 2026 after a year-end without one", [2026, 2027], { scenario in
                scenario.updateInputs(of: 2026) { $0.openingStock = 500 }
            }),
            ("a stock at the end of 2024 only", [2024, 2025, 2026], { scenario in
                scenario.store.set(BalanceSheetInputs(stock: 800), for: 2024)
            }),
        ]
        for setup in setups {
            let scenario = TwoYearScenario()
            setup.apply(scenario)
            let found = (2024...2028).filter { CategoryMarkImpact.hasGoods(in: $0, balanceStore: scenario.store) }
            let shown = (2024...2028).filter { year in
                let report = scenario.report(year)
                return report.showsStock || report.showsGoodsDebts
            }
            #expect(shown == setup.expected, "report: \(setup.name)")
            #expect(found == setup.expected, "hasGoods: \(setup.name)")
        }
    }
}

@Suite("Renaming a marked category to the name of entries in a closed year", .serialized)
@MainActor
struct CategoryRenameMarkTests {

    private let day = ReportTestSupport.day

    @Test(
        "the mark goes to the entries of a deleted category that carry the new name, and Manage Categories asks for their closed years",
        arguments: [
            (TransactionKind.expense, "Waren", "Material", CategoryMark.goodsAndMaterials),
            (TransactionKind.income, "Unterricht", "Kurse", CategoryMark.notVATTurnover),
        ]
    )
    func entriesOfTheNewName(kind: TransactionKind, marked: String, deleted: String, mark: CategoryMark) throws {
        let names = [marked, deleted, "Diverses"]
        let categories = try IsolatedCategories(expense: kind == .expense ? names : [],
                                                income: kind == .income ? names : [])
        let manager = categories.manager
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }
        booking(kind, deleted, on: day(2024, 5, 1), amount: 1_000, in: context)
        booking(kind, marked, on: day(2026, 3, 1), amount: 2_000, in: context)
        try context.save()
        manager.setMark(mark, on: marked, true)
        // The entries of a deleted category keep its name.
        #expect(manager.delete(deleted, kind: kind) == .done)

        let suite = "MangoCategoryRenameMark.\(UUID().uuidString)"
        let lockDefaults = try #require(UserDefaults(suiteName: suite))
        defer { lockDefaults.removePersistentDomain(forName: suite) }
        let lock = FiscalYearLock(defaults: lockDefaults)
        let balance = IsolatedBalanceStore()
        func asked(renaming old: String, to new: String) -> (mark: CategoryMark, years: [Int])? {
            manager.closedYearsMarked(byRenaming: old, to: new, kind: kind, in: context,
                                      documents: { [] }, balanceStore: balance.store, lock: lock)
        }

        #expect(asked(renaming: marked, to: deleted) == nil, "no year is closed")
        lock.close(2024, context: nil)
        let changed = try #require(asked(renaming: marked, to: deleted), "the entries of 2024 get the mark")
        #expect(changed.mark == mark)
        #expect(changed.years == [2024])
        #expect(asked(renaming: marked, to: "Neu") == nil, "no entry carries the new name")
        #expect(asked(renaming: "Diverses", to: deleted) == nil, "a category without a mark moves none")

        // The rename then gives the 2024 entry the mark.
        #expect(manager.rename(marked, to: deleted, kind: kind, in: context) == .success(deleted))
        #expect(manager.mark(of: deleted, kind: kind) == mark)
        #expect(manager.mark(of: marked, kind: kind) == nil)
    }
}
