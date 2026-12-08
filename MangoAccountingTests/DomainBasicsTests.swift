//
//  DomainBasicsTests.swift
//  MangoAccountingTests
//
//  Transaction kinds, category display names and presets, balance-sheet
//  inputs and menu commands.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

@Suite("TransactionKind")
struct TransactionKindTests {

    @Test("the stored values of earlier builds map onto the first two kinds")
    func rawValues() {
        #expect(TransactionKind(rawValue: "Income") == .income)
        #expect(TransactionKind(rawValue: "Expense") == .expense)
        #expect(TransactionKind.privateWithdrawal.rawValue == "PrivateWithdrawal")
        #expect(TransactionKind.privateContribution.rawValue == "PrivateContribution")
        #expect(TransactionKind.allCases.count == 4)
    }

    @Test("only income and expenses are operating and carry a category")
    func operatingKinds() {
        #expect(TransactionKind.allCases.filter(\.isOperating) == [.income, .expense])
        #expect(TransactionKind.allCases.filter(\.usesCategory) == [.income, .expense])
        #expect(TransactionKind.allCases.filter(\.isInflow) == [.income, .privateContribution])
    }

    @Test("German terms for the report")
    func germanLabels() {
        #expect(TransactionKind.income.germanLabel == "Einnahme")
        #expect(TransactionKind.expense.germanLabel == "Ausgabe")
        #expect(TransactionKind.privateWithdrawal.germanLabel == "Privatentnahme")
        #expect(TransactionKind.privateContribution.germanLabel == "Privateinlage")
    }
}

@Suite("Category display")
struct CategoryDisplayTests {

    @Test("the reserved key is the one the report uses")
    func reservedKey() {
        #expect(CategoryDisplay.carExpensesKey == ReportGenerator.carExpensesCategory)
        #expect(CategoryDisplay.isReserved("Car Expenses"))
        #expect(!CategoryDisplay.isReserved("Office"))
    }

    @Test("German report names")
    func germanNames() {
        #expect(CategoryDisplay.germanName("Car Expenses") == "Fahrzeugaufwand")
        #expect(CategoryDisplay.germanName("Werbung") == "Werbung")
        #expect(CategoryDisplay.germanName("", kind: .income) == "Sonstige Einnahmen")
        #expect(CategoryDisplay.germanName(nil, kind: .expense) == "Sonstige Ausgaben")
        #expect(CategoryDisplay.germanName("  ", kind: .privateWithdrawal) == "Privatentnahme")
        #expect(CategoryDisplay.germanName("", kind: .income) == ReportGenerator.uncategorizedIncome)
        #expect(CategoryDisplay.germanName("", kind: .expense) == ReportGenerator.uncategorizedExpense)
    }

    @Test("user categories are shown verbatim in every language")
    func verbatimUserData() {
        #expect(CategoryDisplay.uiName("Save", language: "de") == "Save")
        #expect(CategoryDisplay.uiName("**bold**", language: "frk") == "**bold**")
        #expect(CategoryDisplay.uiName("Car Expenses", language: "en") == "Car expenses")
        // The display key differs from the stored name only in case; stored names are never rewritten.
        #expect(CategoryDisplay.displayKey("Car Expenses") == "Car expenses")
        #expect(CategoryDisplay.displayKey("Rent and premises") == "Rent and premises")
        #expect(CategoryDisplay.carExpensesKey == "Car Expenses")
    }
}

@Suite("Swiss category presets")
struct SwissCategoryPresetsTests {

    @Test("German for de and frk, English otherwise, same length")
    func languages() {
        let german = SwissCategoryPresets.presets(for: "de")
        let dialect = SwissCategoryPresets.presets(for: "frk")
        let english = SwissCategoryPresets.presets(for: "en")
        #expect(german == dialect)
        #expect(german.income.first == "Dienstleistungsertrag")
        #expect(english.income.first == "Service revenue")
        #expect(german.income.count == english.income.count)
        #expect(german.expense.count == english.expense.count)
        #expect(german.expense.contains("AHV/IV/EO-Beiträge (eigene)"))
    }

    @Test("the reserved car-expenses key is in both expense lists and names are unique")
    func reservedAndUnique() {
        for language in ["de", "en"] {
            let lists = SwissCategoryPresets.presets(for: language)
            #expect(lists.expense.contains(CategoryDisplay.carExpensesKey))
            #expect(Set(lists.expense).count == lists.expense.count)
            #expect(Set(lists.income).count == lists.income.count)
        }
    }
}

@Suite("Balance-sheet inputs")
struct BalanceSheetInputsTests {

    @Test("the two-field JSON written before 2.0 decodes unchanged")
    func decodesLegacy() throws {
        let legacy = Data(#"{"2025":{"liquidAssets":12345.67,"liabilities":2000},"2024":{"liquidAssets":800}}"#.utf8)
        let decoded = BalanceSheetStore.decode(legacy)
        #expect(decoded["2025"]?.liquidAssets == 12_345.67)
        #expect(decoded["2025"]?.liabilities == 2_000)
        #expect(decoded["2025"]?.payables == nil)
        #expect(decoded["2025"]?.treatDifferenceAsPrivate == false)
        #expect(decoded["2024"]?.liabilities == nil)
    }

    @Test("an entry with only the original figures is written in the original shape")
    func encodesLegacyShape() throws {
        let data = try JSONEncoder().encode(BalanceSheetInputs(liquidAssets: 1, liabilities: 2))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["liquidAssets", "liabilities"])
    }

    @Test("all fields survive a round trip")
    func roundTrip() throws {
        let inputs = BalanceSheetInputs(
            liquidAssets: 1, liabilities: 2, payables: 3, otherReceivables: 4,
            openingLiquidAssets: 5, openingLiabilities: 6, openingPayables: 7,
            openingOtherReceivables: 8, treatDifferenceAsPrivate: true
        )
        let restored = try JSONDecoder().decode(BalanceSheetInputs.self, from: JSONEncoder().encode(inputs))
        #expect(restored == inputs)
        #expect(!restored.isEmpty)
        #expect(BalanceSheetInputs().isEmpty)
        #expect(!BalanceSheetInputs().hasClosingValues)
    }

    @Test("the store reads and writes per year, removing empty years")
    func store() throws {
        let suiteName = "MangoBalanceSheetTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = BalanceSheetStore(defaults: defaults)
        #expect(!store.hasInputs(for: 2025))
        store.set(BalanceSheetInputs(liquidAssets: 100), for: 2025)
        #expect(store.hasInputs(for: 2025))
        #expect(store.inputs(for: 2025)?.liquidAssets == 100)
        #expect(store.inputs(for: 2026) == nil)

        store.set(BalanceSheetInputs(), for: 2025)
        #expect(!store.hasInputs(for: 2025))
        #expect(store.all().isEmpty)
    }

    @Test("opening values apply unless the previous year has a 31 December figure")
    func openingValuesRule() throws {
        let suiteName = "MangoBalanceSheetTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = BalanceSheetStore(defaults: defaults)

        // 2025 holds only the switch: that is an input, but nothing to carry over.
        store.set(BalanceSheetInputs(treatDifferenceAsPrivate: true), for: 2025)
        #expect(store.hasInputs(for: 2025))
        #expect(!store.hasClosingValues(for: 2025))
        #expect(store.usesOpeningValues(for: 2026))

        // Only opening values count the same way.
        store.set(BalanceSheetInputs(openingLiquidAssets: 5_000), for: 2025)
        #expect(store.usesOpeningValues(for: 2026))

        store.set(BalanceSheetInputs(liabilities: 0), for: 2025)
        #expect(store.hasClosingValues(for: 2025))
        #expect(!store.usesOpeningValues(for: 2026))
        #expect(store.usesOpeningValues(for: 2025), "2024 has nothing")
    }
}

@Suite("Menu commands")
struct PendingCommandTests {

    @Test("sending a command switches to its tab and leaves it pending")
    func send() {
        let manager = TabSelectionManager()
        manager.send(.newAsset)
        #expect(manager.selectedTab == .assets)
        #expect(manager.pendingCommand == .newAsset)
        #expect(PendingCommand.newTransaction.targetTab == .transactions)
        #expect(PendingCommand.newInvoice.targetTab == .newInvoice)
        #expect(PendingCommand.exportAllData.targetTab == .settings)
    }

    @Test("a pending command is consumed once, and only by its own handler")
    func consume() {
        let manager = TabSelectionManager()
        #expect(!manager.consume(.newAsset))
        manager.send(.newAsset)
        #expect(!manager.consume(.newTransaction))
        #expect(manager.pendingCommand == .newAsset)
        #expect(manager.consume(.newAsset))
        #expect(manager.pendingCommand == nil)
        #expect(!manager.consume(.newAsset))
    }
}
