// UITestSupport.swift
//
// Support for driving the app from XCUITest against a known, throwaway database.
//
// Compiled only into Debug: the whole file is inside `#if DEBUG`, so nothing here
// reaches the build that goes to users. The Debug configuration also carries its
// own bundle identifier (".debug" suffix), so a Debug run lives in a separate
// sandbox container from the installed release app.

#if DEBUG

import CoreData
import Foundation

enum UITestSupport {

    /// Launch argument that switches the app onto a disposable store.
    static let launchArgument = "-MangoUITestStore"

    static var isActive: Bool {
        ProcessInfo.processInfo.arguments.contains(launchArgument)
    }

    /// Parent of every disposable location a UI-test launch uses.
    private static var temporaryRoot: URL {
        URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    }

    /// A fresh store for each launch, so a test never inherits the previous one's
    /// edits and never touches the user's real container.
    static func makeCleanStoreURL() -> URL {
        let directory = temporaryRoot.appendingPathComponent("MangoUITestStore", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("MangoAccounting.sqlite")
    }

    /// Where `DocumentStore.shared` keeps its archive during a UI-test launch.
    ///
    /// The reset below empties this folder. It used to delete
    /// `Documents/SavedDocuments` itself — the real archive of whoever ran the
    /// tests, since Debug shared the release app's container at the time.
    static var documentRoot: URL {
        temporaryRoot.appendingPathComponent("MangoUITestDocuments", isDirectory: true)
    }

    /// Defaults the app reads and the tests assert on. Cleared so every run
    /// starts from the same place; nothing else in the defaults is touched.
    static let resettableDefaultsKeys: [String] = [
        // Shell and appearance
        "tabOrder", "appearance", "language", "dashboardHiddenPanels",
        // Ledger
        "usedCurrencies", "income_categories", "expense_categories", "category_marks",
        // Business details
        "name", "address", "iban", "uid",
        "firmName", "street", "buildingNumber", "postalCode", "town", "countryCode",
        "email", "phone", "website", "structuredAddressMigrated", "legacyAddressPartsLeftOut",
        "businessStartDate",
        // VAT and invoicing
        "vatRegistered", "vatNumber", "qrReferenceMode", "qrrPrefix",
        "defaultInvoiceLanguage", "paymentTermDays", "showNotVATRegisteredNote",
        "invoiceFormInProgress",
        // Bookkeeping
        "balanceSheetInputs", "closedFiscalYears", "firstYearDepreciationRule",
        "kilometreRate",
        // Copies of stored values that could not be read
        "income_categories-unreadable", "expense_categories-unreadable", "category_marks-unreadable",
        "invoiceFormInProgress-unreadable", "closedFiscalYears-unreadable", "balanceSheetInputs-unreadable",
    ]

    /// Clears the archived-document folder and the defaults the tests assert on.
    static func resetSupportingState() {
        try? FileManager.default.removeItem(at: documentRoot)
        for key in resettableDefaultsKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// Rows the UI tests assert against. Titles repeat on purpose — that is what
    /// the suggestion chips are built from.
    static func seed(into context: NSManagedObjectContext) {
        let year = FiscalCalendar.year(of: Date())

        func day(_ monthsBack: Int, _ dayOfMonth: Int) -> Date {
            var components = DateComponents()
            components.year = year
            components.month = max(1, 12 - monthsBack)
            components.day = dayOfMonth
            return FiscalCalendar.calendar.date(from: components) ?? Date()
        }

        let rows: [(String, Double, String, String, Date, Double, String?)] = [
            ("Coffee with client", 12.50, "Expense", "Client Entertainment", day(0, 3), 0, "Café Sprüngli"),
            ("Coffee with client", 18.00, "Expense", "Client Entertainment", day(0, 11), 0, "Café Sprüngli"),
            ("Coffee with client", 9.80, "Expense", "Client Entertainment", day(0, 19), 0, nil),
            ("Train ticket", 88.00, "Expense", "Car Expenses", day(1, 22), 240, "SBB"),
            ("Studio rent", 1_200.00, "Expense", "Office Supplies", day(0, 1), 0, "Immo AG"),
            ("Project A milestone", 4_800.00, "Income", "Project A", day(0, 15), 0, "Acme AG"),
        ]

        // Voucher numbers, timestamps and the "created" change-log entries are
        // filled in by AuditTrail when this save runs, exactly as for user input.
        for (details, amount, type, category, date, kilometres, counterparty) in rows {
            let item = TransactionItem(context: context)
            item.id = UUID()
            item.details = details
            item.amount = amount
            item.originalAmount = amount
            item.currencyCode = "CHF"
            item.type = type
            item.category = category
            item.date = date
            item.carKilometers = kilometres
            item.counterparty = counterparty
        }

        let asset = AssetItem(context: context)
        asset.id = UUID()
        asset.name = "RED Komodo"
        asset.purchasePrice = 9_500
        asset.originalPrice = 9_500
        asset.currencyCode = "CHF"
        asset.depreciationRate = 30
        asset.isLinear = false
        asset.assetClass = AssetClass.camera.rawValue
        asset.purchaseDate = day(6, 4)

        try? context.save()

        // Categories the seeded rows use, so the pickers can select them.
        let manager = CategoryManager.shared
        for name in ["Client Entertainment", "Office Supplies"]
        where !manager.expenseCategories.contains(name) {
            manager.expenseCategories.append(name)
        }
        if !manager.incomeCategories.contains("Project A") {
            manager.incomeCategories.append("Project A")
        }
    }
}

#endif
