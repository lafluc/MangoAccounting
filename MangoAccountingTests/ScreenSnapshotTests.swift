//
//  ScreenSnapshotTests.swift
//  MangoAccountingTests
//
//  Renders the app's screens to PNG attachments in light and dark, so the UI
//  can be looked at without driving it — for example while the Mac's screen is
//  locked and UI tests cannot run. Each screen is hosted in an offscreen
//  borderless window on a seeded in-memory store.
//
//  Off by default, so the normal suite stays fast. To capture:
//
//    TEST_RUNNER_MANGO_SNAPSHOTS=1 xcodebuild test-without-building \
//      -project MangoAccounting.xcodeproj -scheme MangoAccounting \
//      -destination 'platform=macOS,arch=arm64' -derivedDataPath <dd> \
//      -only-testing:MangoAccountingTests/ScreenSnapshotTests \
//      -resultBundlePath <dir>/snapshots.xcresult
//    xcrun xcresulttool export attachments --path <dir>/snapshots.xcresult --output-path <dir>/png
//
//  The exported files are named by UUID; manifest.json maps them to the
//  attachment names. To rename them:
//
//    python3 -c 'import json,os,sys; d=sys.argv[1]; [os.rename(os.path.join(d,a["exportedFileName"]), os.path.join(d,a["suggestedHumanReadableName"].split("_")[0]+".png")) for t in json.load(open(os.path.join(d,"manifest.json"))) for a in t["attachments"]]' <dir>/png
//
//  Optional, also with the TEST_RUNNER_ prefix:
//    MANGO_SNAPSHOT_LANGUAGE=de   render in German; "frk" renders in Oberfränkisch;
//                                 "en" (the default) renders in English. Any other
//                                 value is rendered as English text.
//                                 The value sets the SwiftUI locale and also the in-app
//                                 language (AppLanguage), so strings built in code are
//                                 translated as well. The in-app language lives in a
//                                 throw-away UserDefaults suite that is removed at the
//                                 end; the user's own settings are not read or written.
//    MANGO_SNAPSHOT_FILTER=invoice   only screens whose name contains the text
//
//  Attachments are named "NN-screen-scheme", e.g. "02-transactions-dark".
//  A workstream that changes a screen's initialiser updates its entry in
//  `ScreenSnapshotTests.screens`; a new screen also goes into
//  `workstreamScreens`, which the normal suite checks.
//

import AppKit
import CoreData
import SwiftUI
import XCTest
@testable import MangoAccounting

/// A seeded in-memory store and the environment objects the screens expect.
@MainActor
final class SnapshotFixture {
    let persistence = PersistenceController(inMemory: true)
    let tabManager = TabSelectionManager()
    let language: String
    /// Holds the in-app language for the screens' `@AppStorage` and for
    /// `AppLanguage.current`; a throw-away suite, so the user's setting stays untouched.
    let defaults: UserDefaults
    private let suiteName = "MangoSnapshot-\(UUID().uuidString)"
    private(set) var transactions: [String: TransactionItem] = [:]
    private(set) var assets: [String: AssetItem] = [:]

    var context: NSManagedObjectContext { persistence.container.viewContext }

    /// The current fiscal year; the seed spreads over this one and the last.
    let year = FiscalCalendar.year(of: Date())

    init(language: String) {
        self.language = language
        defaults = UserDefaults(suiteName: suiteName) ?? UserDefaults()
        defaults.set(language, forKey: AppLanguage.storageKey)
        seed()
    }

    /// Makes `AppLanguage.current` read the suite. Call `finish()` afterwards.
    func activateLanguage() {
        AppLanguage.store = defaults
    }

    /// Puts the in-app language setting back and removes the suite.
    func finish() {
        AppLanguage.store = .standard
        defaults.removePersistentDomain(forName: suiteName)
    }

    func date(_ yearOffset: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.year = year + yearOffset
        components.month = month
        components.day = day
        components.hour = 10
        return FiscalCalendar.calendar.date(from: components) ?? Date()
    }

    private func seed() {
        typealias Row = (
            title: String, amount: Double, kind: TransactionKind, category: String?,
            date: Date, counterparty: String?, km: Double, trip: String?,
            currency: String, original: Double, receipt: Bool
        )
        let rows: [Row] = [
            ("Website relaunch", 4_800, .income, "Service revenue", date(0, 3, 14), "Bäckerei Muster AG", 0, nil, "CHF", 4_800, true),
            ("Photo shoot", 2_350.50, .income, "Service revenue", date(0, 5, 2), "Hotel Alpenblick", 0, nil, "CHF", 2_350.50, false),
            ("Workshop", 900, .income, "Other income", date(0, 9, 20), "ZHAW", 0, nil, "CHF", 900, false),
            ("Logo design", 1_500, .income, "Service revenue", date(-1, 11, 10), "Café Sprüngli", 0, nil, "CHF", 1_500, true),
            ("Studio rent", 1_200, .expense, "Rent and premises", date(0, 3, 1), "Immo AG", 0, nil, "CHF", 1_200, true),
            ("Adobe Creative Cloud", 71.90, .expense, "Administration and IT", date(0, 4, 3), "Adobe", 0, nil, "EUR", 76.50, true),
            ("Fuel", 95.40, .expense, CategoryDisplay.carExpensesKey, date(0, 6, 18), "Migrol", 410,
             "Zürich – Luzern – Zürich, client shoot", "CHF", 95.40, false),
            ("Coffee with client", 12.50, .expense, "Travel and expenses", date(0, 7, 9), nil, 0, nil, "CHF", 12.50, false),
            ("Printer paper", 24.95, .expense, nil, date(0, 8, 22), nil, 0, nil, "CHF", 24.95, false),
            ("Private withdrawal", 2_000, .privateWithdrawal, nil, date(0, 4, 30), nil, 0, nil, "CHF", 2_000, false),
            ("Private contribution", 5_000, .privateContribution, nil, date(0, 1, 5), nil, 0, nil, "CHF", 5_000, false),
        ]
        for row in rows {
            let item = NSEntityDescription.insertNewObject(forEntityName: "TransactionItem", into: context) as! TransactionItem
            item.id = UUID()
            item.details = row.title
            item.amount = row.amount
            item.kind = row.kind
            item.category = row.category
            item.date = row.date
            item.counterparty = row.counterparty
            item.carKilometers = row.km
            item.tripDetails = row.trip
            item.currencyCode = row.currency
            item.originalAmount = row.original
            if row.receipt {
                item.billImage = Data("%PDF-1.4 receipt".utf8)
                item.billType = "pdf"
                item.billFilename = "\(row.title).pdf"
            }
            transactions[row.title] = item
        }

        func asset(_ name: String, _ price: Double, _ assetClass: AssetClass, rate: Double,
                   bought: Date, privateUse: Bool = false,
                   disposed: (Date, AssetDisposalKind, Double)? = nil) {
            let item = NSEntityDescription.insertNewObject(forEntityName: "AssetItem", into: context) as! AssetItem
            item.id = UUID()
            item.name = name
            item.purchasePrice = price
            item.originalPrice = price
            item.currencyCode = "CHF"
            item.depreciationRate = rate
            item.isLinear = false
            item.assetClass = assetClass.rawValue
            item.purchaseDate = bought
            item.privateUseFlatRate = privateUse
            if let disposed {
                item.disposalDate = disposed.0
                item.disposalKind = disposed.1.rawValue
                item.disposalProceeds = disposed.2
            }
            assets[name] = item
        }
        asset("MacBook Pro 14", 2_890, .it, rate: 40, bought: date(-1, 2, 10))
        asset("RED Komodo", 9_500, .camera, rate: 30, bought: date(0, 6, 4))
        asset("VW Caddy", 32_000, .vehicle, rate: 40, bought: date(-1, 8, 1), privateUse: true)
        asset("Old monitor", 600, .it, rate: 40, bought: date(-2, 5, 1), disposed: (date(0, 2, 15), .scrapped, 0))

        do {
            try context.save()
        } catch {
            XCTFail("could not seed the snapshot store: \(error)")
        }
    }

    /// The app's environment around a screen.
    func environment<V: View>(_ view: V) -> some View {
        view
            .environment(\.managedObjectContext, context)
            .environmentObject(tabManager)
            .environment(\.locale, Locale(identifier: language))
            .defaultAppStorage(defaults)
    }
}

@MainActor
final class ScreenSnapshotTests: XCTestCase {

    struct Screen {
        let name: String
        var size: CGSize = ScreenSnapshotTests.windowSize
        /// Paper: rendered once, light, at the page's own size.
        var isDocumentPage = false
        let make: @MainActor (SnapshotFixture) -> AnyView
    }

    nonisolated static let windowSize = CGSize(width: 1280, height: 820)
    /// Sheets are rendered at about the size they open at.
    nonisolated static let sheetSize = CGSize(width: 680, height: 780)
    /// The asset editor is a long form; it is rendered tall enough to show all of it.
    nonisolated static let assetSheetSize = CGSize(width: 640, height: 1_250)

    /// Every screen, in attachment order.
    static let screens: [Screen] = {
        var list: [Screen] = [
            Screen(name: "shell") { _ in AnyView(ContentView()) },
        ]
        for tab in TabItem.allCases {
            let slug = tab.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")
            // The dashboard scrolls; render it tall enough to see all of it.
            let size = tab == .dashboard ? CGSize(width: windowSize.width, height: 1_500) : windowSize
            list.append(Screen(name: slug, size: size) { _ in
                // These two read the document archive, which the fixture's
                // Core Data store does not contain.
                switch tab {
                case .saved: return AnyView(DocumentListView(store: ArchiveSnapshotSupport.store))
                case .dashboard:
                    // An empty balance store of its own: never the app's figures.
                    let defaults = UserDefaults(suiteName: "MangoDashboardSnapshots")!
                    defaults.removePersistentDomain(forName: "MangoDashboardSnapshots")
                    let balance = BalanceSheetStore(defaults: defaults)
                    return AnyView(NavigationStack {
                        DashboardView(store: ArchiveSnapshotSupport.store, balanceStore: balance)
                    })
                default: return AnyView(tab.view)
                }
            })
        }
        list.append(Screen(name: "record-payment", size: CGSize(width: 520, height: 560)) { _ in
            let invoice = ArchiveSnapshotSupport.store.listDocuments().first { $0.number == "RE-0017" }!
            return AnyView(NavigationStack {
                RecordPaymentSheet(document: invoice, store: ArchiveSnapshotSupport.store) {}
            })
        })
        // A payment booked by hand before it was recorded: the sheet offers
        // to link that booking, and the booking is chosen.
        list.append(Screen(name: "record-payment-link", size: CGSize(width: 520, height: 680)) { fixture in
            let invoice = ArchiveSnapshotSupport.store.listDocuments().first { $0.number == "RE-0017" }!
            let paid = Calendar.current.date(byAdding: .day, value: 3, to: invoice.invoiceDate ?? invoice.date)
            return linkedPaymentSheet(invoice, paidOn: paid, bookedIn: "Sales", fixture: fixture,
                                      yearLock: yearLock(closing: []), categories: categories(markingAsNotVATTurnover: nil))
        })
        // An invoice of December two years ago, paid in January last year
        // by a payment booked by hand in a category marked "Not VAT
        // turnover", with both years closed: every warning of the sheet on
        // closed years. The receivables of last year change, the VAT
        // turnover of the year before, and the link is in a closed year.
        list.append(Screen(name: "record-payment-link-closed", size: CGSize(width: 520, height: 900)) { fixture in
            let issued = fixture.date(-2, 12, 1)
            let invoice = SavedDocument(
                number: "RE-0009", fileName: DocumentStore.invoiceFileName(for: "RE-0009"), date: issued,
                type: .invoice, clientName: "ZHAW Institut für Medien", total: 1_800, currency: "CHF",
                invoiceDate: issued, dueDate: fixture.date(-2, 12, 31), paymentStatusTracked: true
            )
            return linkedPaymentSheet(invoice, paidOn: fixture.date(-1, 1, 20), bookedIn: "Teaching", fixture: fixture,
                                      yearLock: yearLock(closing: [fixture.year - 2, fixture.year - 1]),
                                      categories: categories(markingAsNotVATTurnover: "Teaching"))
        })
        // The reasons a number field gives for text it refused.
        list.append(Screen(name: "number-field-messages", size: CGSize(width: 520, height: 380)) { _ in
            let refusals: [(SwissNumberParser.Failure, Bool)] = [
                (.invalid, true), (.ambiguous, true), (.invalid, false), (.ambiguous, false), (.tooManyDecimals, false),
            ]
            return AnyView(Form {
                Section {
                    ForEach(refusals.indices, id: \.self) { index in
                        NumberFieldMessage(refusal: NumberFieldRefusal(
                            failure: refusals[index].0, isAmount: refusals[index].1, isShown: true))
                    }
                    // The payment term, which takes whole days.
                    NumberFieldMessage(refusal: NumberFieldRefusal(
                        failure: .invalid, isAmount: false, isShown: true, isWholeNumber: true))
                    // The unit price of an invoice, which takes up to four decimals.
                    NumberFieldMessage(refusal: NumberFieldRefusal(
                        failure: .ambiguous, isAmount: true, isShown: true, takesThreeDecimals: true))
                }
            }
            .formStyle(.grouped))
        })
        list.append(Screen(name: "invoice-amount", size: CGSize(width: 520, height: 520)) { _ in
            let legacy = ArchiveSnapshotSupport.store.listDocuments().first { $0.number == "RE-0003" }!
            return AnyView(NavigationStack {
                InvoiceAmountSheet(document: legacy, purpose: .amountThenOpen, store: ArchiveSnapshotSupport.store) {}
            })
        })
        list += [
            Screen(name: "settings-full", size: CGSize(width: 1280, height: 2300)) { _ in
                AnyView(NavigationStack { SettingsView() })
            },
            Screen(name: "settings-address-notice", size: CGSize(width: 900, height: 820)) { fixture in
                SettingsSnapshots.addressNotice(for: fixture)
            },
            Screen(name: "change-log") { _ in AnyView(NavigationStack { AuditLogView() }) },
            Screen(name: "tab-order", size: sheetSize) { _ in AnyView(NavigationStack { TabOrderSettingsView() }) },
        ]
        list += [
            Screen(name: "add-transaction", size: sheetSize) { _ in AnyView(NavigationStack { AddTransactionView() }) },
            Screen(name: "edit-transaction", size: sheetSize) { fixture in
                AnyView(NavigationStack { AddTransactionView(transactionToEdit: fixture.transactions["Fuel"]) })
            },
            Screen(name: "edit-transaction-foreign", size: sheetSize) { fixture in
                AnyView(NavigationStack { AddTransactionView(transactionToEdit: fixture.transactions["Adobe Creative Cloud"]) })
            },
            Screen(name: "transaction-detail", size: sheetSize) { fixture in
                AnyView(TransactionDetailView(transaction: fixture.transactions["Fuel"]!))
            },
            Screen(name: "transaction-detail-foreign", size: sheetSize) { fixture in
                AnyView(TransactionDetailView(transaction: fixture.transactions["Adobe Creative Cloud"]!))
            },
            Screen(name: "add-asset", size: assetSheetSize) { _ in
                AnyView(NavigationStack { AddAssetView() })
            },
            Screen(name: "edit-asset", size: assetSheetSize) { fixture in
                AnyView(NavigationStack { AddAssetView(assetToEdit: fixture.assets["VW Caddy"]) })
            },
            Screen(name: "edit-asset-disposed", size: assetSheetSize) { fixture in
                AnyView(NavigationStack { AddAssetView(assetToEdit: fixture.assets["Old monitor"]) })
            },
            Screen(name: "edit-asset-legacy", size: assetSheetSize) { fixture in
                let legacy = AssetSnapshotFixtures.legacyAsset(in: fixture.context, fixture: fixture)
                return AnyView(NavigationStack { AddAssetView(assetToEdit: legacy) })
            },
            Screen(name: "edit-asset-vehicle-vat", size: assetSheetSize) { fixture in
                let van = AssetSnapshotFixtures.vehicleWithVAT(in: fixture.context, fixture: fixture)
                return AnyView(NavigationStack { AddAssetView(assetToEdit: van) })
            },
            Screen(name: "edit-asset-vehicle-2021", size: assetSheetSize) { fixture in
                let car = AssetSnapshotFixtures.vehicleBefore2022(in: fixture.context)
                return AnyView(NavigationStack { AddAssetView(assetToEdit: car) })
            },
            Screen(name: "categories", size: sheetSize) { _ in
                // An isolated list, so rendering never touches the app's stored categories.
                let manager = CategoryManager(defaults: UserDefaults(suiteName: "snapshot-categories")!)
                manager.addSwissStandardCategories(language: "en")
                return AnyView(CategoryManagementSheet(categoryManager: manager))
            },
        ] + InvoiceSnapshots.screens + [
            Screen(name: "annual-report-full", size: CGSize(width: 1280, height: 3400)) { fixture in
                ReportSnapshots.screen(for: fixture)
            },
            Screen(name: "annual-report-preview", size: CGSize(width: 900, height: 980)) { fixture in
                ReportSnapshots.previewSheet(for: fixture)
            },
            Screen(name: "annual-report-pdf-1", isDocumentPage: true) { fixture in
                ReportSnapshots.printedPages(for: fixture, screenName: "annual-report-pdf-1")
            },
            Screen(name: "annual-report-closed", size: CGSize(width: 1280, height: 1500)) { fixture in
                ReportSnapshots.closedYearScreen(for: fixture)
            },
            Screen(name: "annual-report-equity-blocked", size: CGSize(width: 420, height: 420)) { fixture in
                ReportSnapshots.blockedEquityCard(for: fixture)
            },
            Screen(name: "annual-report-list-editor", size: sheetSize) { fixture in
                ReportSnapshots.listEditorSheet(for: fixture)
            },
            Screen(name: "annual-report-list-not-itemised", size: sheetSize) { fixture in
                ReportSnapshots.notItemisedListSheet(for: fixture)
            },
            Screen(name: "annual-report-pdf-legacy-lists", isDocumentPage: true) { fixture in
                ReportSnapshots.legacyListPages(for: fixture, screenName: "annual-report-pdf-legacy-lists")
            },
            Screen(name: "annual-report-stock", size: CGSize(width: 1280, height: 3700)) { fixture in
                ReportSnapshots.stockScreen(for: fixture)
            },
            Screen(name: "annual-report-pdf-stock-1", isDocumentPage: true) { fixture in
                ReportSnapshots.stockPages(for: fixture, screenName: "annual-report-pdf-stock-1")
            },
            Screen(name: "annual-report-list-editor-stock", size: sheetSize) { fixture in
                ReportSnapshots.stockListEditorSheet(for: fixture)
            },
            Screen(name: "annual-report-list-editor-own-goods", size: sheetSize) { fixture in
                ReportSnapshots.ownGoodsListEditorSheet(for: fixture)
            },
            Screen(name: "annual-report-unreadable-year", size: CGSize(width: 1000, height: 800)) { fixture in
                ReportSnapshots.unreadableYear(for: fixture)
            },
            Screen(name: "annual-report-following-year-closed", size: CGSize(width: 760, height: 1150)) { fixture in
                ReportSnapshots.followingYearClosedCard(for: fixture)
            },
            Screen(name: "annual-report-previous-year-closed", size: CGSize(width: 760, height: 1250)) { fixture in
                ReportSnapshots.previousYearClosedCard(for: fixture)
            },
            Screen(name: "annual-report-previous-year-blocks-start-over", size: CGSize(width: 760, height: 800)) { fixture in
                ReportSnapshots.previousYearBlocksStartOverCard(for: fixture)
            },
            Screen(name: "annual-report-closed-without-date", size: CGSize(width: 1280, height: 1000)) { fixture in
                ReportSnapshots.closedWithoutDate(for: fixture)
            },
            Screen(name: "annual-report-opening-stock", size: CGSize(width: 760, height: 1150)) { fixture in
                ReportSnapshots.openingStockCard(for: fixture)
            },
            Screen(name: "annual-report-list-editor-payables", size: sheetSize) { fixture in
                ReportSnapshots.payablesListEditorSheet(for: fixture)
            },
            Screen(name: "annual-report-vat-notes", size: CGSize(width: 1000, height: 1100)) { fixture in
                ReportSnapshots.vatNotes(for: fixture)
            },
            Screen(name: "dashboard-thresholds-incomplete", size: CGSize(width: 640, height: 440)) { fixture in
                ReportSnapshots.incompleteThresholds(for: fixture)
            },
        ]
        list += DashboardPanelSnapshots.screens
        list += TaxRuleSnapshots.screens
        // The text pass: the ledger rows at the narrowest widths a list column can have.
        for width in [380, 440, 560] {
            list.append(Screen(name: "ledger-rows-\(width)", size: CGSize(width: CGFloat(width), height: 520)) { fixture in
                AnyView(VStack(spacing: 0) {
                    ForEach(["Fuel", "Adobe Creative Cloud", "Website relaunch", "Coffee with client"], id: \.self) { title in
                        TransactionRowView(transaction: fixture.transactions[title]!)
                            .padding(.horizontal, 12)
                        Divider()
                    }
                })
            })
        }
        return list
    }()

    /// The screens of the 2.0 workstreams merged into this branch, in the
    /// order they are rendered: the app before 2.0 and the shell, the domain
    /// (invoice amount, vehicle VAT), the year-end lists, the private
    /// share's rate before 2022, the stock of goods and the own goods, and the
    /// tax rules (`TaxRuleSnapshots`). A merge that drops, renames or reorders one
    /// fails `testRegistryCoversEveryWorkstreamOnceInOrder`, which runs
    /// without TEST_RUNNER_MANGO_SNAPSHOTS.
    static let workstreamScreens = [
        "shell", "dashboard", "transactions", "assets", "annual-report", "new-invoice", "saved", "settings",
        "record-payment", "record-payment-link", "record-payment-link-closed", "number-field-messages", "invoice-amount",
        "settings-full",
        "change-log", "tab-order",
        "add-transaction", "edit-transaction", "edit-transaction-foreign", "transaction-detail",
        "transaction-detail-foreign",
        "add-asset", "edit-asset", "edit-asset-disposed", "edit-asset-legacy", "edit-asset-vehicle-vat",
        "edit-asset-vehicle-2021", "categories",
        "invoice-pdf-1", "invoice-pdf-vat", "invoice-qr-slip", "invoice-qr-slip-blank", "invoice-form-edit",
        "invoice-form-copy", "invoice-pdf-long-texts-1", "invoice-form-checks",
        "annual-report-full", "annual-report-preview", "annual-report-pdf-1", "annual-report-closed",
        "annual-report-equity-blocked", "annual-report-list-editor", "annual-report-list-not-itemised",
        "annual-report-pdf-legacy-lists",
        "annual-report-stock", "annual-report-pdf-stock-1", "annual-report-list-editor-stock",
        "annual-report-list-editor-own-goods",
    ] + TaxRuleSnapshots.names

    /// A lock of its own with `years` closed: never the app's, whose
    /// settings the hosted tests would write.
    static func yearLock(closing years: [Int]) -> FiscalYearLock {
        let suite = "MangoSnapshotYearLock-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let lock = FiscalYearLock(defaults: defaults)
        for year in years { lock.close(year, context: nil) }
        // The lock keeps its closed years in memory; the suite can go.
        defaults.removePersistentDomain(forName: suite)
        return lock
    }

    /// Categories of their own, never the app's: the Swiss standard ones,
    /// and `marked` as an income category marked "Not VAT turnover".
    static func categories(markingAsNotVATTurnover marked: String?) -> CategoryManager {
        let suite = "MangoSnapshotPaymentCategories-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let manager = CategoryManager(defaults: defaults)
        manager.addSwissStandardCategories(language: "en")
        if let marked {
            _ = manager.add(marked, kind: .income)
            manager.setMark(.notVATTurnover, on: marked, true)
        }
        // The manager keeps its lists and marks in memory; the suite can go.
        defaults.removePersistentDomain(forName: suite)
        return manager
    }

    /// Record Payment for `invoice`, whose total was booked by hand on
    /// `date` in `category` and is linked from the start. The booking is
    /// inserted into a child context of the fixture's, so the fixture's
    /// ledger stays as it is for the other screens.
    static func linkedPaymentSheet(
        _ invoice: SavedDocument, paidOn date: Date?, bookedIn category: String, fixture: SnapshotFixture,
        yearLock: FiscalYearLock, categories: CategoryManager
    ) -> AnyView {
        let scratch = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        scratch.parent = fixture.context
        let hand = TransactionItem(context: scratch)
        hand.id = UUID()
        hand.kind = .income
        hand.amount = invoice.total ?? 0
        hand.originalAmount = hand.amount
        hand.currencyCode = "CHF"
        hand.category = category
        hand.details = "Payment \(invoice.clientName ?? "")"
        hand.counterparty = invoice.clientName
        hand.date = date
        return AnyView(NavigationStack {
            RecordPaymentSheet(document: invoice, store: ArchiveSnapshotSupport.store, linking: hand,
                               yearLock: yearLock, categories: categories) {}
        }
        .environment(\.managedObjectContext, scratch))
    }

    func testRegistryCoversEveryWorkstreamOnceInOrder() {
        let names = Self.screens.map(\.name)
        let repeated = Dictionary(grouping: names, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted()
        XCTAssertEqual(repeated, [], "screens registered more than once")
        // The export is renamed by cutting each attachment name at "_".
        for name in names where name.range(of: "^[a-z0-9]+(-[a-z0-9]+)*$", options: .regularExpression) == nil {
            XCTFail("\(name): use lowercase letters, digits and hyphens")
        }
        // The files list in render order only while the two-digit prefix suffices.
        let attachments = names.enumerated().map { String(format: "%02d-%@", $0.offset, $0.element) }
        XCTAssertEqual(attachments, attachments.sorted(), "more than 100 screens: widen the prefix")

        let missing = Self.workstreamScreens.filter { !names.contains($0) }
        XCTAssertEqual(missing, [], "screens no longer rendered")
        let positions = Self.workstreamScreens.compactMap { names.firstIndex(of: $0) }
        XCTAssertEqual(positions, positions.sorted(), "screens rendered out of order")
        for tab in TabItem.allCases {
            let slug = tab.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")
            XCTAssertTrue(names.contains(slug), "the \(tab.rawValue) tab is not rendered")
        }
    }

    private var isEnabled: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["MANGO_SNAPSHOTS"] == "1"
            || ProcessInfo.processInfo.arguments.contains("MANGO_SNAPSHOTS=1")
            || UserDefaults.standard.bool(forKey: "MANGO_SNAPSHOTS")
    }

    func testCaptureScreens() throws {
        try XCTSkipUnless(isEnabled, "Set TEST_RUNNER_MANGO_SNAPSHOTS=1 to render the screens.")

        let environment = ProcessInfo.processInfo.environment
        let language = environment["MANGO_SNAPSHOT_LANGUAGE"] ?? "en"
        let filter = environment["MANGO_SNAPSHOT_FILTER"]?.lowercased()
        let fixture = SnapshotFixture(language: language)
        fixture.activateLanguage()
        defer { fixture.finish() }

        var captured = 0
        for (index, screen) in Self.screens.enumerated() {
            if let filter, !filter.isEmpty, !screen.name.contains(filter) { continue }
            let prefix = String(format: "%02d-%@", index, screen.name)
            let schemes: [ColorScheme] = screen.isDocumentPage ? [.light] : [.light, .dark]
            for scheme in schemes {
                let name = "\(prefix)-\(scheme == .dark ? "dark" : "light")"
                let png = screen.isDocumentPage
                    ? Self.renderPage(screen.make(fixture))
                    : Self.renderWindow(fixture.environment(screen.make(fixture)), size: screen.size, scheme: scheme)
                guard let png else {
                    XCTFail("\(name) could not be rendered")
                    continue
                }
                let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
                attachment.name = name
                attachment.lifetime = .keepAlways
                add(attachment)
                captured += 1
            }
        }
        XCTAssertGreaterThan(captured, 0, "no screen matched the filter")
    }

    // MARK: - Rendering

    /// Hosts the view in a borderless window placed off screen, lets SwiftUI
    /// settle (fetches, onAppear, tasks), then draws the hosting view into a
    /// bitmap.
    static func renderWindow<V: View>(_ view: V, size: CGSize, scheme: ColorScheme) -> Data? {
        let hosting = NSHostingView(
            rootView: view
                .frame(width: size.width, height: size.height)
                .background(AppTheme.background)
                .environment(\.colorScheme, scheme)
        )
        hosting.frame = CGRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }

        for _ in 0..<6 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            hosting.layoutSubtreeIfNeeded()
        }
        hosting.display()

        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        return bitmap.representation(using: .png, properties: [:])
    }

    /// A printed page, rendered the way the app renders its PDFs.
    static func renderPage<V: View>(_ view: V) -> Data? {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .light))
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: image)
        return bitmap.representation(using: .png, properties: [:])
    }
}
