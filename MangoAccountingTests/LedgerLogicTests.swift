//
//  LedgerLogicTests.swift
//  MangoAccountingTests
//
//  The rules behind the ledger screens: the editor's form values, receipt
//  files, list filtering/search/totals, and the category lists.
//

import AppKit
import CoreData
import Foundation
import PDFKit
import Testing
@testable import MangoAccounting

private func zurich(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = 10
    return FiscalCalendar.calendar.date(from: components)!
}

private func freshDefaults() -> UserDefaults {
    UserDefaults(suiteName: "ledger-tests-\(UUID().uuidString)")!
}

@MainActor
private func insert(
    _ title: String, amount: Double, kind: TransactionKind, category: String? = nil,
    date: Date, counterparty: String? = nil, in context: NSManagedObjectContext
) -> TransactionItem {
    let item = TransactionItem(context: context)
    item.id = UUID()
    item.details = title
    item.amount = amount
    item.originalAmount = amount
    item.currencyCode = "CHF"
    item.kind = kind
    item.category = category
    item.date = date
    item.counterparty = counterparty
    return item
}

// MARK: - Form values

@Suite("Transaction form values")
@MainActor
struct TransactionFormValuesTests {

    private func valid() -> TransactionFormValues {
        var form = TransactionFormValues()
        form.details = "Lunch"
        form.amount = 12.5
        form.category = "Travel"
        return form
    }

    @Test("a complete form can be saved")
    func completeForm() {
        #expect(valid().problems.isEmpty)
        #expect(valid().canSave)
    }

    @Test("zero and negative amounts are refused, an empty one is reported as missing")
    func amountMustBePositive() {
        var form = valid()
        form.amount = 0
        #expect(form.problems == [.amountNotPositive])
        form.amount = -5
        #expect(form.problems == [.amountNotPositive])
        form.amount = nil
        #expect(form.problems == [.amountMissing])
    }

    @Test("a foreign currency needs a rate above zero")
    func foreignRate() {
        var form = valid()
        form.currency = "EUR"
        form.rate = 0
        #expect(form.problems == [.rateNotPositive])
        form.rate = 0.94
        #expect(form.canSave)
        // CHF ignores the rate field entirely.
        form.currency = "CHF"
        form.rate = 0
        #expect(form.canSave)
    }

    @Test("private kinds need no category, operating kinds do")
    func categoryRequirement() {
        var form = valid()
        form.category = ""
        #expect(form.problems == [.categoryMissing])
        form.kind = .privateWithdrawal
        #expect(form.canSave)
    }

    @Test("a blank description is refused")
    func descriptionRequired() {
        var form = valid()
        form.details = "   "
        #expect(form.problems == [.descriptionMissing])
    }

    @Test("the CHF amount is rounded to whole rappen, half away from zero")
    func chfAmountRounding() {
        var form = valid()
        form.currency = "USD"
        form.amount = 10
        form.rate = 0.9005
        // 9.005 held in binary is a hair below; Money.roundToCents gives 9.01.
        #expect(form.chfAmount == 9.01)
        form.currency = "CHF"
        form.amount = 12.345
        #expect(form.chfAmount == 12.35)
        form.amount = nil
        #expect(form.chfAmount == nil)
    }

    @Test("currency codes are three letters, upper-cased")
    func currencyCodes() {
        #expect(TransactionFormValues.normalizedCurrencyCode(" gbp ") == "GBP")
        #expect(TransactionFormValues.normalizedCurrencyCode("OTHER") == nil)
        #expect(TransactionFormValues.normalizedCurrencyCode("12A") == nil)
        #expect(TransactionFormValues.normalizedCurrencyCode("") == nil)
        #expect(TransactionFormValues.normalizedCurrencyCode("EU") == nil)
    }

    @Test("kilometre helper multiplies by the flat rate and rounds")
    func kilometreAmount() {
        var form = valid()
        form.kilometres = 410
        #expect(form.kilometreAmount(ratePerKilometre: 0.75) == 307.5)
        form.kilometres = 33.3
        #expect(form.kilometreAmount(ratePerKilometre: 0.75) == 24.98)
        form.kilometres = nil
        #expect(form.kilometreAmount(ratePerKilometre: 0.75) == nil)
        form.kilometres = 0
        #expect(form.kilometreAmount(ratePerKilometre: 0.75) == nil)
    }

    @Test("switching kind keeps a category the new kind offers and clears the rest")
    func categoryAfterKindSwitch() {
        #expect(TransactionFormValues.category("Rent", afterSwitchingTo: .expense, offered: ["Rent"]) == "Rent")
        #expect(TransactionFormValues.category("Rent", afterSwitchingTo: .income, offered: ["Sales"]) == "")
        #expect(TransactionFormValues.category("Rent", afterSwitchingTo: .privateWithdrawal, offered: ["Rent"]) == "")
    }

    @Test("changes are detected against the opening values, receipt included")
    func changeDetection() {
        let opening = valid()
        var form = opening
        #expect(!form.hasChanges(comparedTo: opening))
        form.details = "Dinner"
        #expect(form.hasChanges(comparedTo: opening))
        form = opening
        form.receiptRevision += 1
        #expect(form.hasChanges(comparedTo: opening))
    }

    @Test("an untouched edit keeps the stored CHF amount and a changed rate does not")
    func storedAmountSurvivesUntouchedEdit() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        let item = insert("Adobe", amount: 71.90, kind: .expense, category: "IT", date: zurich(2026, 4, 3), in: context)
        item.currencyCode = "EUR"
        item.originalAmount = 76.50   // implied rate 0.939869…, shown as 0.939869

        let opening = TransactionFormValues(editing: item)
        #expect(opening.amount == 76.50)
        #expect(opening.currency == "EUR")

        var untouched = opening
        untouched.details = "Adobe CC"
        #expect(untouched.moneyIsUnchanged(from: opening))
        untouched.apply(to: item, keepStoredAmount: true)
        #expect(item.amount == 71.90)
        #expect(item.details == "Adobe CC")

        var changed = opening
        changed.rate = 0.95
        #expect(!changed.moneyIsUnchanged(from: opening))
        changed.apply(to: item)
        #expect(item.amount == 72.68)
    }

    @Test("applying writes kind, counterparty, rounded original amount and clears unused fields")
    func applyToItem() throws {
        let container = try makeAuditedContainer()
        let item = TransactionItem(context: container.viewContext)

        var form = valid()
        form.counterparty = "  Migrol "
        form.category = CategoryDisplay.carExpensesKey
        form.kilometres = 410
        form.tripDetails = " Zürich – Luzern "
        form.apply(to: item)
        #expect(item.kind == .expense)
        #expect(item.counterparty == "Migrol")
        #expect(item.carKilometers == 410)
        #expect(item.tripDetails == "Zürich – Luzern")
        #expect(item.amount == 12.5)

        // The same entry turned into a private withdrawal drops category and trip log.
        form.kind = .privateWithdrawal
        form.apply(to: item)
        #expect(item.category == nil)
        #expect(item.carKilometers == 0)
        #expect(item.tripDetails == nil)
    }

    @Test("a duplicate keeps classification and currency but not amount, receipt or date")
    func duplicating() throws {
        let container = try makeAuditedContainer()
        let source = insert("Fuel", amount: 95.40, kind: .expense, category: "Car Expenses",
                            date: zurich(2025, 1, 2), counterparty: "Migrol", in: container.viewContext)
        source.billImage = Data([1, 2, 3])
        let copy = TransactionFormValues(duplicating: source)
        #expect(copy.details == "Fuel")
        #expect(copy.counterparty == "Migrol")
        #expect(copy.category == "Car Expenses")
        #expect(copy.amount == nil)
        #expect(copy.receiptData == nil)
        #expect(FiscalCalendar.year(of: copy.date) == FiscalCalendar.year(of: .now))
    }

    @Test("the receipt is expected for income and expenses only")
    func receiptExpectation() {
        var form = valid()
        #expect(form.expectsReceipt)
        form.kind = .privateContribution
        #expect(!form.expectsReceipt)
    }
}

@Suite("Closed fiscal year guard")
struct ClosedYearGuardTests {

    @Test("a save that stays in an open year is not guarded")
    func openYear() {
        let lock = FiscalYearLock(defaults: freshDefaults())
        lock.close(2024, context: nil)
        #expect(ClosedYearGuard.closedYears(touchedBy: [zurich(2025, 3, 1)], lock: lock).isEmpty)
    }

    @Test("moving an entry out of a closed year touches that year too")
    func movingOutOfClosedYear() {
        let lock = FiscalYearLock(defaults: freshDefaults())
        lock.close(2024, context: nil)
        let years = ClosedYearGuard.closedYears(touchedBy: [zurich(2025, 1, 5), zurich(2024, 12, 30)], lock: lock)
        #expect(years == [2024])
    }

    @Test("the same year is reported once, in ascending order")
    func deduplicated() {
        let lock = FiscalYearLock(defaults: freshDefaults())
        lock.close(2024, context: nil)
        lock.close(2023, context: nil)
        let dates = [zurich(2024, 2, 1), zurich(2024, 5, 1), zurich(2023, 1, 1)]
        #expect(ClosedYearGuard.closedYears(touchedBy: dates, lock: lock) == [2023, 2024])
    }
}

// MARK: - Receipts

@Suite("Receipt files")
@MainActor
struct ReceiptFileTests {

    private var pdfData: Data {
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        return document.dataRepresentation()!
    }

    private func imageData(_ type: NSBitmapImageRep.FileType) -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: type, properties: [:])!
    }

    @Test("a PDF is recognised by its content")
    func pdf() throws {
        let file = try ReceiptFile.make(data: pdfData, filename: "bill.pdf").get()
        #expect(file.kind == .pdf)
        // Even with a wrong extension, the bytes decide.
        #expect(try ReceiptFile.make(data: pdfData, filename: "scan.dat").get().kind == .pdf)
    }

    @Test("PNG, JPEG and TIFF files are images")
    func images() throws {
        for (type, name) in [(NSBitmapImageRep.FileType.png, "a.png"), (.jpeg, "b.jpg"), (.tiff, "c.tiff")] {
            let file = try ReceiptFile.make(data: imageData(type), filename: name).get()
            #expect(file.kind == .image)
            #expect(file.filename == name)
        }
    }

    @Test("text, empty and corrupt files are refused")
    func refused() {
        let text = Data("hello".utf8)
        #expect(ReceiptFile.make(data: text, filename: "notes.txt") == .failure(.unsupportedType))
        #expect(ReceiptFile.make(data: text, filename: "fake.jpg") == .failure(.unreadable))
        #expect(ReceiptFile.make(data: Data(), filename: "empty.pdf") == .failure(.unreadable))
        #expect(ReceiptFile.make(data: Data("%PDF-1.4 broken".utf8), filename: "broken.pdf") == .failure(.unreadable))
    }

    @Test("a stored row without a type is read as an image")
    func legacyRow() throws {
        let container = try makeAuditedContainer()
        let item = TransactionItem(context: container.viewContext)
        #expect(item.receipt == nil)
        #expect(!item.hasReceipt)
        item.billImage = Data([1, 2, 3])
        #expect(item.receipt?.kind == .image)
        #expect(item.hasReceipt)
        item.billType = "pdf"
        item.billFilename = "x.pdf"
        #expect(item.receipt?.kind == .pdf)
        #expect(item.receipt?.contentType == .pdf)
    }
}

// MARK: - List query

@Suite("Ledger query")
@MainActor
struct LedgerQueryTests {

    @Test("the predicate selects one Zurich fiscal year, kind and category")
    func predicate() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        _ = insert("A", amount: 1, kind: .income, category: "Sales", date: zurich(2026, 1, 1), in: context)
        _ = insert("B", amount: 2, kind: .expense, category: "Rent", date: zurich(2026, 6, 1), in: context)
        _ = insert("C", amount: 3, kind: .expense, category: "Rent", date: zurich(2025, 12, 31), in: context)
        _ = insert("D", amount: 4, kind: .privateWithdrawal, date: zurich(2026, 12, 31), in: context)
        try context.save()

        func titles(_ kind: LedgerKindFilter, _ category: String? = nil, year: Int = 2026) throws -> Set<String> {
            let request = TransactionItem.fetchRequest()
            request.predicate = LedgerQuery.predicate(year: year, kind: kind, category: category)
            return Set(try context.fetch(request).compactMap(\.details))
        }
        #expect(try titles(.all) == ["A", "B", "D"])
        #expect(try titles(.expense) == ["B"])
        #expect(try titles(.privateWithdrawal) == ["D"])
        #expect(try titles(.all, "Rent") == ["B"])
        #expect(try titles(.all, year: 2025) == ["C"])
    }

    @Test("search covers description, category, counterparty, voucher, amount and date")
    func search() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        let item = insert("Train ticket", amount: 88, kind: .expense, category: "Travel and expenses",
                          date: zurich(2026, 3, 1), counterparty: "SBB", in: context)
        try context.save()
        let voucher = try #require(item.voucherLabel)

        for query in ["train", "TRAIN tick", "travel", "sbb", voucher, "88", "88.00", "88,00", "01.03.2026", "ausgabe"] {
            #expect(LedgerQuery.matches(item, search: query), "should match \(query)")
        }
        for query in ["bus", "89", "02.03.2026", "train bus"] {
            #expect(!LedgerQuery.matches(item, search: query), "should not match \(query)")
        }
        #expect(LedgerQuery.matches(item, search: "   "))
    }

    @Test("search ignores accents and Swiss thousands separators")
    func searchFormatting() throws {
        let container = try makeAuditedContainer()
        let item = insert("Café Sprüngli", amount: 1234.5, kind: .income, category: "Sales",
                          date: zurich(2026, 3, 1), in: container.viewContext)
        #expect(LedgerQuery.matches(item, search: "cafe sprungli"))
        #expect(LedgerQuery.matches(item, search: "1’234.50"))
        #expect(LedgerQuery.matches(item, search: "1234.50"))
    }

    @Test("a search filters the rows with the language given once, and finds a category as it is shown")
    func searchFilter() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        let car = insert("Tanken", amount: 95.4, kind: .expense, category: CategoryDisplay.carExpensesKey,
                         date: zurich(2026, 3, 1), in: context)
        let rent = insert("Miete Atelier", amount: 1_200, kind: .expense, category: "Rent",
                          date: zurich(2026, 3, 2), in: context)
        let rows = [car, rent]

        let german = CategoryDisplay.uiName(CategoryDisplay.carExpensesKey, language: "de")
        #expect(german == "Fahrzeugaufwand")
        #expect(LedgerQuery.filter(rows, search: german, language: "de") == [car])
        #expect(LedgerQuery.filter(rows, search: german, language: "en").isEmpty)
        #expect(LedgerQuery.filter(rows, search: "car expenses", language: "en") == [car])
        #expect(LedgerQuery.filter(rows, search: "  ", language: "de") == rows)
        // The same rows, in the same order, as one match per row.
        for search in ["tanken", "1200", "2026", "e", "atelier rent", "bus"] {
            #expect(LedgerQuery.filter(rows, search: search, language: "de")
                    == rows.filter { LedgerQuery.matches($0, search: search, language: "de") }, "\(search)")
        }
    }

    @Test("totals add the rounded rows by kind; private bookings stay out of the balance")
    func totals() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        let rows = [
            insert("I1", amount: 100.004, kind: .income, category: "S", date: zurich(2026, 1, 1), in: context),
            insert("I2", amount: 50.004, kind: .income, category: "S", date: zurich(2026, 1, 2), in: context),
            insert("E1", amount: 30.25, kind: .expense, category: "R", date: zurich(2026, 1, 3), in: context),
            insert("P1", amount: 500, kind: .privateWithdrawal, date: zurich(2026, 1, 4), in: context),
            insert("P2", amount: 200, kind: .privateContribution, date: zurich(2026, 1, 5), in: context),
        ]
        let totals = LedgerTotals(rows)
        #expect(totals.income == 150)
        #expect(totals.expenses == 30.25)
        #expect(totals.balance == 119.75)
        #expect(totals.privateWithdrawals == 500)
        #expect(totals.privateContributions == 200)
        #expect(totals.hasPrivate)
        #expect(totals.count == 5)
        #expect(!LedgerTotals([]).hasPrivate)
    }

    @Test("filter categories merge managed and used names, sorted, without blanks")
    func filterCategories() {
        let result = LedgerQuery.filterCategories(managed: ["Rent", "Sales"], used: ["Zebra", "rent2", "", " "])
        #expect(result == ["Rent", "rent2", "Sales", "Zebra"])
    }

    @Test("an entry is kept until 31 December ten years after its fiscal year; the latest one counts")
    func retention() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        let old = insert("old", amount: 1, kind: .expense, category: "R", date: zurich(2022, 5, 1), in: context)
        let recent = insert("recent", amount: 1, kind: .expense, category: "R", date: zurich(2026, 5, 1), in: context)
        #expect(SwissFormat.date(try #require(LedgerDeletion.retainUntil([old]))) == "31.12.2032")
        #expect(SwissFormat.date(try #require(LedgerDeletion.retainUntil([old, recent]))) == "31.12.2036")
        #expect(LedgerDeletion.retainUntil([]) == nil)
    }

    @Test("ties in amount sort stably by date and voucher")
    func stableSorting() {
        let keys = LedgerSortOption.amountDescending.sortDescriptors.compactMap(\.key)
        #expect(keys == ["amount", "date", "voucherNumber"])
    }

    @Test("distinct categories of a year are read without loading rows")
    func yearCategories() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        _ = insert("a", amount: 1, kind: .expense, category: "Rent", date: zurich(2026, 1, 1), in: context)
        _ = insert("b", amount: 1, kind: .expense, category: "Rent", date: zurich(2026, 2, 1), in: context)
        _ = insert("c", amount: 1, kind: .income, category: "Sales", date: zurich(2026, 3, 1), in: context)
        _ = insert("d", amount: 1, kind: .expense, category: "Old", date: zurich(2025, 3, 1), in: context)
        try context.save()
        #expect(Set(TransactionYears.categories(inYear: 2026, in: context)) == ["Rent", "Sales"])
    }
}

// MARK: - Categories

@Suite("Category rules and lists")
@MainActor
struct CategoryManagerTests {

    @Test("names are trimmed and collapsed; empty, long, reserved and duplicate names are refused")
    func validation() {
        #expect(CategoryRules.validate("  Office   supplies ", existing: []) == .success("Office supplies"))
        #expect(CategoryRules.validate("   ", existing: []) == .failure(.empty))
        #expect(CategoryRules.validate(String(repeating: "x", count: 61), existing: []) == .failure(.tooLong))
        #expect(CategoryRules.validate("car expenses", existing: []) == .failure(.reserved))
        #expect(CategoryRules.validate("Fahrzeugaufwand", existing: []) == .failure(.reserved))
        #expect(CategoryRules.validate("Sonstige Ausgaben", existing: []) == .failure(.reserved))
        #expect(CategoryRules.validate("RENT", existing: ["Rent"]) == .failure(.duplicate))
        #expect(CategoryRules.validate("Büro", existing: ["Buro"]) == .failure(.duplicate))
    }

    @Test("renaming may change a name's capitalisation but not collide with another")
    func renamingValidation() {
        #expect(CategoryRules.validate("rent", existing: ["Rent", "Sales"], renaming: "Rent") == .success("rent"))
        #expect(CategoryRules.validate("Sales", existing: ["Rent", "Sales"], renaming: "Rent") == .failure(.duplicate))
    }

    @Test("standard presets already present in either language are not added again")
    func missingPresets() {
        let income = SwissCategoryPresets.income
        let missing = CategoryRules.missingPresets(income, existing: ["Dienstleistungsertrag", "sales of goods"], language: "en")
        #expect(missing == ["Other income"])
        #expect(CategoryRules.missingPresets(income, existing: [], language: "de") == income.map(\.german))
    }

    @Test("a new user gets the Swiss presets in their language")
    func seedsNewUser() {
        let manager = CategoryManager(defaults: freshDefaults())
        #expect(manager.isUnconfigured)
        #expect(manager.seedSwissPresetsForNewUser(hasTransactions: false, language: "de"))
        #expect(manager.incomeCategories == SwissCategoryPresets.income.map(\.german))
        #expect(manager.expenseCategories.contains(CategoryDisplay.carExpensesKey))
        #expect(manager.expenseCategories.count == SwissCategoryPresets.expense.count)
        #expect(!manager.isUnconfigured)
    }

    @Test("a user with transactions or categories of their own is not seeded")
    func doesNotSeedExistingUsers() {
        let withTransactions = CategoryManager(defaults: freshDefaults())
        #expect(!withTransactions.seedSwissPresetsForNewUser(hasTransactions: true, language: "en"))
        #expect(withTransactions.incomeCategories.isEmpty)

        let withCategories = CategoryManager(defaults: freshDefaults())
        _ = withCategories.add("Consulting", kind: .income)
        #expect(!withCategories.seedSwissPresetsForNewUser(hasTransactions: false, language: "en"))
        #expect(withCategories.incomeCategories == ["Consulting"])
    }

    @Test("adding the standard set twice adds nothing the second time and keeps custom names")
    func addsOnlyMissing() {
        let manager = CategoryManager(defaults: freshDefaults())
        _ = manager.add("Consulting", kind: .income)
        let first = manager.addSwissStandardCategories(language: "en")
        #expect(first == SwissCategoryPresets.income.count + SwissCategoryPresets.expense.count - 1)
        #expect(manager.incomeCategories.contains("Consulting"))
        #expect(manager.addSwissStandardCategories(language: "en") == 0)
    }

    @Test("lists survive a restart")
    func persistence() {
        let defaults = freshDefaults()
        let manager = CategoryManager(defaults: defaults)
        _ = manager.add("Consulting", kind: .income)
        let reloaded = CategoryManager(defaults: defaults)
        #expect(reloaded.incomeCategories == ["Consulting"])
        #expect(reloaded.expenseCategories == [CategoryDisplay.carExpensesKey])
    }

    @Test("the car category cannot be deleted")
    func carCategoryIsPermanent() {
        let manager = CategoryManager(defaults: freshDefaults())
        manager.delete(CategoryDisplay.carExpensesKey, kind: .expense)
        #expect(manager.expenseCategories.contains(CategoryDisplay.carExpensesKey))
    }

    @Test("categories can be reordered")
    func reordering() {
        let manager = CategoryManager(defaults: freshDefaults())
        _ = manager.add("A", kind: .income)
        _ = manager.add("B", kind: .income)
        _ = manager.add("C", kind: .income)
        manager.move(kind: .income, from: IndexSet(integer: 2), to: 0)
        #expect(manager.incomeCategories == ["C", "A", "B"])
    }

    @Test("renaming updates entries of the same kind only and the list afterwards")
    func renameWithinKind() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        let manager = CategoryManager(defaults: freshDefaults())
        _ = manager.add("Misc", kind: .income)
        _ = manager.add("Misc", kind: .expense)
        let income = insert("in", amount: 1, kind: .income, category: "Misc", date: zurich(2026, 1, 1), in: context)
        let expense = insert("out", amount: 1, kind: .expense, category: "Misc", date: zurich(2026, 1, 2), in: context)
        try context.save()

        let result = manager.rename("Misc", to: " Other ", kind: .income, in: context)
        #expect(result == .success("Other"))
        #expect(income.category == "Other")
        #expect(expense.category == "Misc")
        #expect(manager.incomeCategories == ["Other"])
        #expect(manager.expenseCategories.contains("Misc"))
    }

    @Test("a refused rename changes nothing")
    func refusedRename() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        let manager = CategoryManager(defaults: freshDefaults())
        _ = manager.add("A", kind: .income)
        _ = manager.add("B", kind: .income)
        let item = insert("x", amount: 1, kind: .income, category: "A", date: zurich(2026, 1, 1), in: context)

        #expect(manager.rename("A", to: "b", kind: .income, in: context) == .failure(.name(.duplicate)))
        #expect(manager.rename(CategoryDisplay.carExpensesKey, to: "Cars", kind: .expense, in: context) == .failure(.name(.reserved)))
        #expect(item.category == "A")
        #expect(manager.incomeCategories == ["A", "B"])
    }

    @Test("usage is counted per kind and name")
    func usage() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        _ = insert("1", amount: 1, kind: .expense, category: "Rent", date: zurich(2026, 1, 1), in: context)
        _ = insert("2", amount: 1, kind: .expense, category: "Rent", date: zurich(2026, 1, 2), in: context)
        _ = insert("3", amount: 1, kind: .income, category: "Rent", date: zurich(2026, 1, 3), in: context)
        _ = insert("4", amount: 1, kind: .privateWithdrawal, date: zurich(2026, 1, 4), in: context)
        try context.save()

        let counts = CategoryManager.usageCounts(in: context)
        #expect(counts[CategoryManager.usageKey(kind: "Expense", name: "Rent")] == 2)
        #expect(counts[CategoryManager.usageKey(kind: "Income", name: "Rent")] == 1)
        #expect(counts.count == 2)
    }
}

// MARK: - Review follow-ups

@Suite("Editor rules after review")
@MainActor
struct EditorReviewTests {

    private func valid() -> TransactionFormValues {
        var form = TransactionFormValues()
        form.details = "Lunch"
        form.amount = 100
        form.category = "Travel"
        return form
    }

    @Test("switching CHF to a foreign currency needs a rate before saving")
    func rateRequiredAfterSwitch() {
        var form = valid()
        #expect(form.canSave)
        form.setCurrency("EUR")
        #expect(form.problems == [.rateMissing])
        #expect(!form.canSave)
        #expect(form.chfAmount == nil)
        form.rate = 0.94
        #expect(form.canSave)
        #expect(form.chfAmount == 94)
    }

    @Test("changing the foreign currency clears the rate, choosing the same one keeps it")
    func rateBelongsToOneCurrency() {
        var form = valid()
        form.setCurrency("EUR")
        form.rate = 0.94
        form.setCurrency("EUR")
        #expect(form.rate == 0.94)
        form.setCurrency("USD")
        #expect(form.rate == nil)
        #expect(form.problems == [.rateMissing])
    }

    @Test("an edited foreign entry opens with its stored rate")
    func editedForeignKeepsRate() throws {
        let container = try makeAuditedContainer()
        let item = insert("Adobe", amount: 94, kind: .expense, category: "IT", date: zurich(2026, 4, 3), in: container.viewContext)
        item.currencyCode = "EUR"
        item.originalAmount = 100
        let form = TransactionFormValues(editing: item)
        #expect(form.rate == 0.94)
        #expect(form.canSave)
    }

    @Test("negative kilometres are refused on a car entry only")
    func negativeKilometres() {
        var form = valid()
        form.kilometres = -5
        #expect(form.canSave)
        form.category = CategoryDisplay.carExpensesKey
        #expect(form.problems == [.kilometresNegative])
        form.kilometres = 12
        #expect(form.canSave)
    }

    @Test("currency options drop junk codes and duplicates but keep the selected one")
    func currencyOptions() {
        let options = TransactionFormValues.currencyOptions(
            used: ["CHF", "EUR", "OTHER", "gb", "EUR", "usd", "12A"], selected: "CHF")
        #expect(options == ["CHF", "EUR", "USD"])
        #expect(TransactionFormValues.currencyOptions(used: ["CHF"], selected: "GBP") == ["CHF", "GBP"])
    }

    @Test("an invoice-linked entry is vouched for without a receipt")
    func invoiceVoucher() throws {
        let container = try makeAuditedContainer()
        let item = insert("Payment", amount: 500, kind: .income, category: "Sales", date: zurich(2026, 4, 3), in: container.viewContext)
        #expect(!item.hasVoucher)
        #expect(TransactionFormValues(editing: item).expectsReceipt)
        item.linkedInvoiceNumber = "2026-004"
        #expect(item.hasVoucher)
        #expect(!TransactionFormValues(editing: item).expectsReceipt)
        item.linkedInvoiceNumber = "  "
        #expect(!item.hasVoucher)
    }

    @Test("renames made while an editor is open are followed, per kind and in order")
    func renameMapping() {
        let log: [CategoryManager.Rename] = [
            .init(kind: .expense, old: "Travel", new: "Trips"),
            .init(kind: .income, old: "Trips", new: "Other"),
            .init(kind: .expense, old: "Trips", new: "Journeys"),
        ]
        #expect(CategoryManager.applying(log[...], to: "Travel", kind: .expense) == "Journeys")
        #expect(CategoryManager.applying(log[...], to: "Trips", kind: .income) == "Other")
        #expect(CategoryManager.applying(log[...], to: "Rent", kind: .expense) == "Rent")
        #expect(CategoryManager.applying(log.dropFirst(), to: "Travel", kind: .expense) == "Travel")
    }
}

@Suite("Category manager after review")
@MainActor
struct CategoryReviewTests {

    @Test("a rename is logged for open editors")
    func renameIsLogged() throws {
        let container = try makeAuditedContainer()
        let manager = CategoryManager(defaults: freshDefaults())
        _ = manager.add("Travel", kind: .expense)
        _ = insert("x", amount: 1, kind: .expense, category: "Travel", date: zurich(2026, 1, 1), in: container.viewContext)
        #expect(manager.rename("Travel", to: "Trips", kind: .expense, in: container.viewContext) == .success("Trips"))
        #expect(manager.renameLog == [.init(kind: .expense, old: "Travel", new: "Trips")])
    }

    @Test("a failed save leaves the list and the entries as they were")
    func renameRollsBack() throws {
        // A real store on disk, reopened read-only: loading and editing work,
        // saving cannot.
        let model = PersistenceController.shared.container.managedObjectModel
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rename-\(UUID().uuidString).sqlite")
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        func open(readOnly: Bool) throws -> NSPersistentContainer {
            let container = NSPersistentContainer(name: "MangoAccounting", managedObjectModel: model)
            let description = NSPersistentStoreDescription(url: url)
            description.isReadOnly = readOnly
            container.persistentStoreDescriptions = [description]
            var failure: Error?
            container.loadPersistentStores { _, error in failure = error }
            if let failure { throw failure }
            return container
        }
        let writable = try open(readOnly: false)
        AuditTrail.install(on: writable.viewContext)
        _ = insert("x", amount: 1, kind: .expense, category: "Travel", date: zurich(2026, 1, 1), in: writable.viewContext)
        try writable.viewContext.save()
        AuditTrail.uninstall(from: writable.viewContext)
        for store in writable.persistentStoreCoordinator.persistentStores {
            try writable.persistentStoreCoordinator.remove(store)
        }

        let container = try open(readOnly: true)
        let context = container.viewContext
        AuditTrail.install(on: context)
        defer { AuditTrail.uninstall(from: context) }
        let manager = CategoryManager(defaults: freshDefaults())
        _ = manager.add("Travel", kind: .expense)

        let result = manager.rename("Travel", to: "Trips", kind: .expense, in: context)
        guard case .failure(.saveFailed) = result else {
            Issue.record("expected a save failure, got \(result)"); return
        }
        let item = try #require(try context.fetch(TransactionItem.fetchRequest()).first)
        #expect(item.category == "Travel")
        #expect(manager.expenseCategories.contains("Travel"))
        #expect(!manager.expenseCategories.contains("Trips"))
        #expect(manager.renameLog.isEmpty)
    }

    @Test("names that look like reserved ones in German, Franconian or the report are refused")
    func reservedNamesInEveryLanguage() {
        for name in ["Car Expenses", "Fahrzeugaufwand", "Abschreibungen", "Privatanteil Fahrzeug",
                     "Gewinn/Verlust aus Abgang von Anlagevermögen", "Sonstige Ausgaben"] {
            #expect(CategoryRules.validate(name, existing: []) == .failure(.reserved), "\(name)")
        }
        for language in ["de", "frk", "en"] {
            let shown = AppLanguage.localized(CategoryDisplay.carExpensesKey, language: language)
            #expect(CategoryRules.validate(shown, existing: []) == .failure(.reserved), "\(shown)")
        }
        #expect(CategoryRules.validate("Parking", existing: []) == .success("Parking"))
    }

    @Test("a stored list with a repeated name loads once and is written back")
    func duplicatesDroppedOnLoad() throws {
        let defaults = freshDefaults()
        defaults.set(try JSONEncoder().encode(["Sales", "Fees", "Sales"]), forKey: CategoryManager.incomeStorageKey)
        let manager = CategoryManager(defaults: defaults)
        #expect(manager.incomeCategories == ["Sales", "Fees"])
        let stored = try JSONDecoder().decode([String].self, from: try #require(defaults.data(forKey: CategoryManager.incomeStorageKey)))
        #expect(stored == ["Sales", "Fees"])
    }

    @Test("entries a rename would change in closed years are counted per year")
    func closedYearImpact() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        _ = insert("a", amount: 1, kind: .expense, category: "Travel", date: zurich(2025, 5, 1), in: context)
        _ = insert("b", amount: 1, kind: .expense, category: "Travel", date: zurich(2025, 6, 1), in: context)
        _ = insert("c", amount: 1, kind: .expense, category: "Travel", date: zurich(2026, 6, 1), in: context)
        _ = insert("d", amount: 1, kind: .income, category: "Travel", date: zurich(2025, 6, 1), in: context)
        try context.save()
        let lock = FiscalYearLock(defaults: freshDefaults())
        #expect(CategoryManager.closedYearImpact(of: "Travel", kind: .expense, in: context, lock: lock).isEmpty)
        lock.close(2025, context: nil)
        let impact = CategoryManager.closedYearImpact(of: "Travel", kind: .expense, in: context, lock: lock)
        #expect(impact == [2025: 2])
    }
}

@Suite("Ledger query after review")
@MainActor
struct LedgerQueryReviewTests {

    @Test("a predicate without a year spans every fiscal year")
    func searchSpansYears() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        _ = insert("Old", amount: 1, kind: .expense, category: "Rent", date: zurich(2025, 3, 14), in: context)
        _ = insert("New", amount: 1, kind: .expense, category: "Rent", date: zurich(2026, 3, 14), in: context)
        try context.save()
        let request = TransactionItem.fetchRequest()
        request.predicate = LedgerQuery.predicate(year: nil, kind: .all, category: nil)
        let all = try context.fetch(request)
        #expect(all.count == 2)
        let old = try #require(all.first { $0.details == "Old" })
        #expect(LedgerQuery.matches(old, search: "14.03.2025"))
        #expect(LedgerQuery.matches(old, search: "2025-001"))
    }

    @Test("numeric words accept apostrophes and a decimal comma, text words keep their comma")
    func searchNormalisation() throws {
        let container = try makeAuditedContainer()
        let item = insert("Consulting", amount: 1234.5, kind: .income, category: "Sales",
                          date: zurich(2026, 3, 1), counterparty: "Muster, Hans", in: container.viewContext)
        #expect(LedgerQuery.searchWords("1'234,50 Muster,") == ["1234.50", "Muster,"])
        for query in ["1'234.50", "1’234.50", "1234,50", "Muster, Hans", "muster,"] {
            #expect(LedgerQuery.matches(item, search: query), "should match \(query)")
        }
        #expect(!LedgerQuery.matches(item, search: "Muster. Hans"))
    }

    @Test("a retention period in the past is reported as ended, one still running as an obligation")
    func retentionStates() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        let old = insert("old", amount: 1, kind: .expense, category: "Rent", date: zurich(2014, 5, 1), in: context)
        let recent = insert("new", amount: 1, kind: .expense, category: "Rent", date: zurich(2024, 5, 1), in: context)
        let now = zurich(2026, 11, 22)
        guard case .ended = LedgerDeletion.retention(of: [old], now: now) else {
            Issue.record("2014 should be past retention"); return
        }
        guard case .until = LedgerDeletion.retention(of: [recent], now: now) else {
            Issue.record("2024 should still be retained"); return
        }
        // The latest date decides for a mixed selection.
        guard case .until = LedgerDeletion.retention(of: [old, recent], now: now) else {
            Issue.record("a mixed selection is still bound"); return
        }
        #expect(LedgerDeletion.retention(of: [], now: now) == nil)
    }

    @Test("the chip of a title saved with spaces still finds its entry")
    func titleWithTrailingSpace() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        _ = insert("Fuel ", amount: 50, kind: .expense, category: "Car Expenses", date: zurich(2026, 1, 1), counterparty: "Migrol", in: context)
        try context.save()
        let chip = try #require(TitleSuggestionStore.loadAll(in: context).first)
        #expect(chip.title == "Fuel")
        let found = TitleSuggestionStore.mostRecentTransaction(withTitle: chip.lookupTitle ?? chip.title, in: context)
        #expect(found?.counterparty == "Migrol")
    }
}
