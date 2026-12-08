// CategoryManager.swift
//
// The user's category lists. They are stored as JSON in UserDefaults, not in
// Core Data; a transaction refers to a category by its name.

import CoreData
import SwiftUI

/// Why a category name was refused.
enum CategoryNameError: Error, Equatable {
    case empty
    case tooLong
    /// A name the app uses itself (the car category, the report's fallback lines).
    case reserved
    case duplicate
}

enum CategoryRules {

    static let maximumLength = 60

    /// Names that would collide with something the app shows or keys on: the
    /// reserved car category and the labels of the report's catch-all lines.
    ///
    /// The shown names of the car and the uncategorised labels are included in
    /// every UI language, so a German user cannot add "Fahrkosten" next to the
    /// reserved car category, which has no kilometre fields.
    static var reservedNames: Set<String> {
        var names: Set<String> = [
            CategoryDisplay.carExpensesKey, CategoryDisplay.carExpensesDisplayKey, CategoryDisplay.uncategorizedKey,
            "Fahrzeugaufwand", "Sonstige Einnahmen", "Sonstige Ausgaben",
            // Fixed lines of the annual report's profit and loss.
            "Abschreibungen", "Privatanteil Fahrzeug",
            "Gewinn/Verlust aus Abgang von Anlagevermögen",
        ]
        for language in ["en", "de", "frk"] {
            names.insert(AppLanguage.localized(CategoryDisplay.carExpensesDisplayKey, language: language))
            names.insert(AppLanguage.localized(CategoryDisplay.uncategorizedKey, language: language))
        }
        return names
    }

    /// Trimmed, single-spaced name.
    static func cleaned(_ raw: String) -> String {
        raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func key(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func isReservedName(_ name: String) -> Bool {
        reservedNames.contains { key($0) == key(name) }
    }

    /// Checks a new or renamed category name against the names already used for
    /// the same kind of entry (case and accents ignored).
    ///
    /// - Parameter renaming: the current name when renaming, which is allowed to
    ///   match itself (a change of capitalisation).
    static func validate(_ raw: String, existing: [String], renaming: String? = nil) -> Result<String, CategoryNameError> {
        let name = cleaned(raw)
        if name.isEmpty { return .failure(.empty) }
        if name.count > maximumLength { return .failure(.tooLong) }
        if isReservedName(name) { return .failure(.reserved) }
        let others = existing.filter { $0 != renaming }
        if others.contains(where: { key($0) == key(name) }) { return .failure(.duplicate) }
        return .success(name)
    }

    /// The Swiss standard categories of `presets` that `existing` does not have
    /// yet, named in `language`. A preset counts as present if either its German
    /// or its English name is there, so switching the app language does not add
    /// every category a second time.
    static func missingPresets(_ presets: [SwissCategoryPresets.Preset], existing: [String], language: String) -> [String] {
        let german = language == "de" || language == "frk"
        let present = Set(existing.map(key))
        return presets.compactMap { preset in
            if present.contains(key(preset.german)) || present.contains(key(preset.english)) { return nil }
            return german ? preset.german : preset.english
        }
    }
}

final class CategoryManager: ObservableObject {
    static let shared = CategoryManager()

    static let incomeStorageKey = "income_categories"
    static let expenseStorageKey = "expense_categories"

    private let defaults: UserDefaults

    @Published var incomeCategories: [String] = [] {
        didSet { save(incomeCategories, key: Self.incomeStorageKey) }
    }
    @Published var expenseCategories: [String] = [] {
        didSet { save(expenseCategories, key: Self.expenseStorageKey) }
    }

    /// A rename done through `rename`, oldest first.
    struct Rename: Equatable {
        let kind: TransactionKind
        let old: String
        let new: String
    }

    /// Every rename this manager performed. An open editor holds a copy of its
    /// entry's category; it reads the renames made meanwhile from here.
    private(set) var renameLog: [Rename] = []

    /// `category` after `renames` (applied in order) for entries of `kind`.
    static func applying(_ renames: ArraySlice<Rename>, to category: String, kind: TransactionKind) -> String {
        renames.reduce(category) { current, rename in
            rename.kind == kind && rename.old == current ? rename.new : current
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        for key in [Self.incomeStorageKey, Self.expenseStorageKey] {
            Self.keepUnreadableList(key, in: defaults)
        }
        incomeCategories = Self.uniquePreservingOrder(Self.load(defaults.data(forKey: Self.incomeStorageKey)))
        expenseCategories = Self.uniquePreservingOrder(Self.load(defaults.data(forKey: Self.expenseStorageKey)))
        ensureReservedCategories()
        // Persist a de-duplicated list (assigning in `init` skips `didSet`).
        for (key, list) in [(Self.incomeStorageKey, incomeCategories), (Self.expenseStorageKey, expenseCategories)] {
            if let data = defaults.data(forKey: key), Self.load(data) != list { save(list, key: key) }
        }
    }

    /// Drops repeated names, keeping the first. Lists saved by old builds could
    /// hold the same name twice, which broke list identity and made a delete
    /// remove both copies. Assigning in `init` does not fire `didSet`, so the
    /// cleaned lists are written back explicitly when they changed.
    private static func uniquePreservingOrder(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }

    func categories(for kind: TransactionKind) -> [String] {
        switch kind {
        case .income: return incomeCategories
        case .expense: return expenseCategories
        case .privateWithdrawal, .privateContribution: return []
        }
    }

    /// The car category is keyed on by the Fahrtenbuch, so it always exists.
    private func ensureReservedCategories() {
        if !expenseCategories.contains(CategoryDisplay.carExpensesKey) {
            expenseCategories.append(CategoryDisplay.carExpensesKey)
        }
    }

    // MARK: - Seeding

    /// Whether nothing has been set up yet: no income categories and no expense
    /// categories beyond the reserved one.
    var isUnconfigured: Bool {
        incomeCategories.isEmpty && expenseCategories.allSatisfy(CategoryDisplay.isReserved)
    }

    /// Gives a new user the Swiss standard categories. Existing users — anyone
    /// with a category of their own or any transaction — are left alone; they can
    /// add the standard set with `addSwissStandardCategories`.
    @discardableResult
    func seedSwissPresetsForNewUser(hasTransactions: Bool, language: String = AppLanguage.current) -> Bool {
        guard isUnconfigured, !hasTransactions else { return false }
        addSwissStandardCategories(language: language)
        return true
    }

    /// `seedSwissPresetsForNewUser` for views: looks up whether the ledger has
    /// any transaction. If that cannot be read, nothing is seeded.
    @discardableResult
    func seedSwissPresetsIfNewUser(in context: NSManagedObjectContext, language: String = AppLanguage.current) -> Bool {
        guard isUnconfigured else { return false }
        let count = (try? context.count(for: TransactionItem.fetchRequest())) ?? 1
        return seedSwissPresetsForNewUser(hasTransactions: count > 0, language: language)
    }

    /// Adds the Swiss standard categories that are missing; returns how many.
    @discardableResult
    func addSwissStandardCategories(language: String = AppLanguage.current) -> Int {
        let income = CategoryRules.missingPresets(SwissCategoryPresets.income, existing: incomeCategories, language: language)
        let expense = CategoryRules.missingPresets(SwissCategoryPresets.expense, existing: expenseCategories, language: language)
        incomeCategories += income
        expenseCategories += expense
        return income.count + expense.count
    }

    // MARK: - Editing

    /// Adds a category to `kind`'s list; returns the stored (cleaned) name.
    func add(_ raw: String, kind: TransactionKind) -> Result<String, CategoryNameError> {
        let result = CategoryRules.validate(raw, existing: categories(for: kind))
        if case .success(let name) = result { append(name, kind: kind) }
        return result
    }

    func delete(_ name: String, kind: TransactionKind) {
        guard !CategoryDisplay.isReserved(name) else { return }
        switch kind {
        case .income: incomeCategories.removeAll { $0 == name }
        case .expense: expenseCategories.removeAll { $0 == name }
        case .privateWithdrawal, .privateContribution: break
        }
    }

    func move(kind: TransactionKind, from offsets: IndexSet, to destination: Int) {
        switch kind {
        case .income: incomeCategories.move(fromOffsets: offsets, toOffset: destination)
        case .expense: expenseCategories.move(fromOffsets: offsets, toOffset: destination)
        case .privateWithdrawal, .privateContribution: break
        }
    }

    enum RenameError: Error, Equatable {
        case name(CategoryNameError)
        /// The transactions could not be updated; nothing was changed.
        case saveFailed(String)
    }

    /// Renames a category and the transactions of the same kind that use it.
    ///
    /// The transactions are updated and saved first; the list is changed only
    /// once that succeeded, so a failed save cannot leave the list renamed while
    /// the entries keep the old name. Entries of the other kind with the same
    /// name keep it — they are a different category.
    func rename(_ old: String, to raw: String, kind: TransactionKind,
                in context: NSManagedObjectContext) -> Result<String, RenameError> {
        guard !CategoryDisplay.isReserved(old) else { return .failure(.name(.reserved)) }
        let name: String
        switch CategoryRules.validate(raw, existing: categories(for: kind), renaming: old) {
        case .failure(let error): return .failure(.name(error))
        case .success(let cleaned): name = cleaned
        }
        guard name != old else { return .success(name) }

        let request: NSFetchRequest<TransactionItem> = TransactionItem.fetchRequest()
        request.predicate = NSPredicate(format: "category == %@ AND type == %@", old, kind.rawValue)
        do {
            for item in try context.fetch(request) { item.category = name }
        } catch {
            return .failure(.saveFailed((error as NSError).localizedDescription))
        }
        if let message = context.saveOrRollback() { return .failure(.saveFailed(message)) }
        renameLog.append(Rename(kind: kind, old: old, new: name))

        switch kind {
        case .income: if let index = incomeCategories.firstIndex(of: old) { incomeCategories[index] = name }
        case .expense: if let index = expenseCategories.firstIndex(of: old) { expenseCategories[index] = name }
        case .privateWithdrawal, .privateContribution: break
        }
        return .success(name)
    }

    /// Entries of `kind` in `category` that lie in a closed fiscal year, counted
    /// per year: what a rename would change in books that are already closed.
    static func closedYearImpact(of category: String, kind: TransactionKind,
                                 in context: NSManagedObjectContext,
                                 lock: FiscalYearLock = .shared) -> [Int: Int] {
        let request = NSFetchRequest<NSDictionary>(entityName: "TransactionItem")
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = ["date"]
        request.predicate = NSPredicate(format: "category == %@ AND type == %@", category, kind.rawValue)
        var result: [Int: Int] = [:]
        for row in (try? context.fetch(request)) ?? [] {
            guard let date = row["date"] as? Date else { continue }
            let year = FiscalCalendar.year(of: date)
            if lock.isClosed(year) { result[year, default: 0] += 1 }
        }
        return result
    }

    // MARK: - Usage

    /// How many entries of `kind` use each category name, in one grouped fetch.
    static func usageCounts(in context: NSManagedObjectContext) -> [String: Int] {
        let request = NSFetchRequest<NSDictionary>(entityName: "TransactionItem")
        request.resultType = .dictionaryResultType
        request.propertiesToGroupBy = ["type", "category"]
        request.predicate = NSPredicate(format: "category != nil")

        let count = NSExpressionDescription()
        count.name = "uses"
        count.expression = NSExpression(forFunction: "count:", arguments: [NSExpression(forKeyPath: "category")])
        count.expressionResultType = .integer64AttributeType
        request.propertiesToFetch = ["type", "category", count]

        var result: [String: Int] = [:]
        for row in (try? context.fetch(request)) ?? [] {
            guard let type = row["type"] as? String, let category = row["category"] as? String else { continue }
            result[usageKey(kind: type, name: category)] = row["uses"] as? Int ?? 0
        }
        return result
    }

    static func usageKey(kind: String, name: String) -> String { "\(kind)|\(name)" }

    // MARK: - Persistence

    private func append(_ name: String, kind: TransactionKind) {
        switch kind {
        case .income: incomeCategories.append(name)
        case .expense: expenseCategories.append(name)
        case .privateWithdrawal, .privateContribution: break
        }
    }

    private func save(_ categories: [String], key: String) {
        if let data = try? JSONEncoder().encode(categories) {
            defaults.set(data, forKey: key)
        }
    }

    /// Whether a stored category list could not be read and is kept
    /// unchanged (`keepUnreadableList`); the data export includes the copy.
    var hasUnreadableCopy: Bool {
        [Self.incomeStorageKey, Self.expenseStorageKey].contains { defaults.object(forKey: $0 + "-unreadable") != nil }
    }

    /// A stored list that cannot be read reads as empty, and the next change
    /// writes over it. So it is first copied, once and unchanged, to
    /// "<key>-unreadable", where it stays for a support case to restore.
    static func keepUnreadableList(_ key: String, in defaults: UserDefaults) {
        guard let data = defaults.data(forKey: key),
              (try? JSONDecoder().decode([String].self, from: data)) == nil,
              defaults.object(forKey: key + "-unreadable") == nil
        else { return }
        defaults.set(data, forKey: key + "-unreadable")
    }

    private static func load(_ data: Data?) -> [String] {
        guard let data, let decoded = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return decoded
    }
}
