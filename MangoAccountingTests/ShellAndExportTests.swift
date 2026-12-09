//
//  ShellAndExportTests.swift
//  MangoAccountingTests
//
//  The app shell's logic (tab order moves, appearance default), the Settings
//  validation, the change-log search and the full data export.
//

import CoreData
import Foundation
import SwiftUI
import Testing
@testable import MangoAccounting

private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = 10
    return FiscalCalendar.calendar.date(from: components)!
}

@Suite("Tab order moves")
struct TabOrderMoveTests {

    @Test("a tab moves up and down by one place")
    func movesByOne() {
        let order = TabItem.allCases
        let up = TabItem.moving(.assets, by: -1, in: order)
        #expect(up.prefix(3) == [.dashboard, .assets, .transactions])
        let down = TabItem.moving(.dashboard, by: 1, in: order)
        #expect(down.prefix(2) == [.transactions, .dashboard])
        #expect(Set(down) == Set(order))
    }

    @Test("moving past either end changes nothing")
    func stopsAtEnds() {
        let order = TabItem.allCases
        #expect(TabItem.moving(.dashboard, by: -1, in: order) == order)
        #expect(TabItem.moving(.settings, by: 1, in: order) == order)
    }

    @Test("a tab missing from the order leaves it as it was")
    func unknownTab() {
        let order: [TabItem] = [.dashboard, .settings]
        #expect(TabItem.moving(.assets, by: 1, in: order) == order)
    }

    @Test("an order written by the editor decodes to the same order")
    func roundTrip() throws {
        let moved = TabItem.moving(.settings, by: -6, in: TabItem.allCases)
        let data = try #require(TabItem.encodeOrder(moved))
        #expect(TabItem.decodeOrder(from: data) == moved)
    }
}

@Suite("Appearance default")
struct AppearanceDefaultTests {

    @Test("new installs follow the system")
    func defaultIsSystem() {
        #expect(AppAppearance.defaultValue == .system)
        #expect(AppAppearance.defaultValue.colorScheme == nil)
    }

    @Test("a stored choice still decodes")
    func storedChoice() {
        #expect(AppAppearance(rawValue: "dark") == .dark)
        #expect(AppAppearance(rawValue: "light")?.colorScheme == .light)
    }
}

@Suite("Settings validation")
struct SettingsValidationTests {

    @Test("IBAN status")
    func iban() {
        #expect(SettingsValidation.ibanStatus("") == .empty)
        #expect(SettingsValidation.ibanStatus("   ") == .empty)
        #expect(SettingsValidation.ibanStatus("CH93 0076 2011 6238 5295 7") == .valid)
        #expect(SettingsValidation.ibanStatus("CH9300762011623852958") == .invalid)
        #expect(SettingsValidation.ibanStatus("DE89 3704 0044 0532 0130 00") == .notSwissOrLiechtenstein)
        // A QR-IBAN: Swiss, institution number 30000-31999.
        #expect(SettingsValidation.ibanStatus("CH44 3199 9123 0008 8901 2") == .qrIBAN)
    }

    @Test("UID status carries the formatted number")
    func uid() {
        #expect(SettingsValidation.uidStatus("") == .empty)
        #expect(SettingsValidation.uidStatus("CHE-123.456.788") == .valid(formatted: "CHE-123.456.788"))
        #expect(SettingsValidation.uidStatus("che123456788") == .valid(formatted: "CHE-123.456.788"))
        #expect(SettingsValidation.uidStatus("CHE-123.456.789") == .invalid)
        #expect(SettingsValidation.uidStatus("12345") == .invalid)
    }

    @Test("QR reference prefix")
    func prefix() {
        #expect(SettingsValidation.isValidQRRPrefix(""))
        #expect(SettingsValidation.isValidQRRPrefix("210000"))
        #expect(!SettingsValidation.isValidQRRPrefix("21A"))
        #expect(!SettingsValidation.isValidQRRPrefix(String(repeating: "1", count: 26)))
    }

    @Test("a prefix must leave room for the longest default invoice number")
    func prefixLength() {
        let sixteen = String(repeating: "2", count: 16)
        #expect(SettingsValidation.isValidQRRPrefix(sixteen))
        #expect(!SettingsValidation.isValidQRRPrefix(sixteen + "2"))
        #expect(QRReferenceTools.makeQRR(from: "RE-20991231-99", prefix: sixteen) != nil)
        #expect(QRReferenceTools.makeQRR(from: "RE-20991231-99", prefix: sixteen + "2") == nil)
    }

    @Test("spaces in a prefix are ignored, as the reference builder ignores them")
    func prefixSpaces() {
        #expect(SettingsValidation.isValidQRRPrefix("210 000"))
        #expect(!SettingsValidation.isValidQRRPrefix("210 0A0"))
    }

    @Test("kilometre rate is a plausible CHF amount")
    func kilometreRate() {
        #expect(SettingsValidation.isValidKilometreRate(0.75))
        #expect(SettingsValidation.isValidKilometreRate(0))
        #expect(!SettingsValidation.isValidKilometreRate(-0.1))
        #expect(!SettingsValidation.isValidKilometreRate(12))
        #expect(!SettingsValidation.isValidKilometreRate(.nan))
    }
}

@Suite("Change-log search")
struct AuditLogSearchTests {

    @Test("an empty query matches everything")
    func empty() {
        #expect(AuditLogSearch.matches("  ", fields: ["x"]))
        #expect(AuditLogSearch.matches("", fields: []))
    }

    @Test("every word must appear, in any field, ignoring case and accents")
    func words() {
        let fields: [String?] = ["Café Sprüngli · CHF 120.00", "2026-004", nil, "Created"]
        #expect(AuditLogSearch.matches("cafe sprungli", fields: fields))
        #expect(AuditLogSearch.matches("2026-004 created", fields: fields))
        #expect(!AuditLogSearch.matches("cafe deleted", fields: fields))
    }
}

@Suite("Appearance migration")
struct AppearanceMigrationTests {

    @Test("an existing install that never chose keeps the dark look it had")
    func existingInstall() {
        #expect(AppAppearance.migratedValue(storedAppearance: nil, isExistingInstall: true) == "dark")
    }

    @Test("a new install, or a stored choice, is left alone")
    func leftAlone() {
        #expect(AppAppearance.migratedValue(storedAppearance: nil, isExistingInstall: false) == nil)
        #expect(AppAppearance.migratedValue(storedAppearance: "light", isExistingInstall: true) == nil)
    }

    @Test("the migration runs once and only for installs with 1.x settings")
    func runsOnce() throws {
        let name = "appearance-migration-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("de", forKey: "language")
        AppAppearance.migrateLegacyDefault(defaults: defaults)
        #expect(defaults.string(forKey: AppAppearance.storageKey) == "dark")
        defaults.removeObject(forKey: AppAppearance.storageKey)
        AppAppearance.migrateLegacyDefault(defaults: defaults)
        #expect(defaults.string(forKey: AppAppearance.storageKey) == nil, "a second launch changes nothing")

        let fresh = "appearance-fresh-\(UUID().uuidString)"
        let freshDefaults = try #require(UserDefaults(suiteName: fresh))
        defer { freshDefaults.removePersistentDomain(forName: fresh) }
        AppAppearance.migrateLegacyDefault(defaults: freshDefaults)
        #expect(freshDefaults.string(forKey: AppAppearance.storageKey) == nil)
    }

    @Test("a 1.x install that only ever showed the ledger keeps the dark look")
    func ledgerOnlyInstall() throws {
        // 1.x writes the category lists the first time the ledger or the
        // transaction form appears, and nothing else until a setting changes.
        let name = "appearance-ledger-only-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["Office", "Travel"], forKey: "expense_categories")
        AppAppearance.migrateLegacyDefault(defaults: defaults)
        #expect(defaults.string(forKey: AppAppearance.storageKey) == "dark")
    }

    @Test("every key that 1.x writes counts as an existing install", arguments: [
        "income_categories", "expense_categories", "uid", "usedCurrencies", "balanceSheetInputs",
    ])
    func legacyKeys(key: String) throws {
        let name = "appearance-key-\(key)-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("x", forKey: key)
        AppAppearance.migrateLegacyDefault(defaults: defaults)
        #expect(defaults.string(forKey: AppAppearance.storageKey) == "dark", "\(key)")
    }
}

@Suite("Shell helpers")
struct ShellHelperTests {

    @Test("the UI locale carries the Swiss region")
    func locales() {
        #expect(AppEnvironmentModifier.formattingLocale(for: "de").identifier == "de_CH")
        #expect(AppEnvironmentModifier.formattingLocale(for: "en").identifier == "en_CH")
        #expect(AppEnvironmentModifier.formattingLocale(for: "frk").identifier.hasPrefix("frk"))
    }

    @Test("a toast title is announced in plain text")
    func toastPlainText() {
        #expect(ToastView.plainText(of: "Report Saved") == AppLanguage.localized("Report Saved"))
        let name = "x"
        #expect(ToastView.plainText(of: "Saved \(name)") == nil, "an interpolated title is not announced raw")
    }

    @Test("the change log loads everything while searching")
    func changeLogLimit() {
        #expect(AuditLogView.pageSize == 1_000)
        #expect(AuditLogView.fetchLimit(searchText: "", current: 1_000) == 1_000)
        #expect(AuditLogView.fetchLimit(searchText: "2024-031", current: 1_000) == nil)
        #expect(AuditLogView.fetchLimit(searchText: "  ", current: 1_000) == 1_000)
        #expect(AuditLogView.fetchLimit(searchText: "", current: nil) == nil)
    }

    @Test("every tab keeps its state while another tab is shown")
    func keepAlive() {
        for tab in TabItem.allCases { #expect(tab.keepsStateWhenInactive, "\(tab.rawValue)") }
    }

    @Test("the window title of a tab is the title its screen sets")
    func windowTitles() {
        #expect(TabItem.assets.windowTitleKey == "Business Assets")
        #expect(TabItem.saved.windowTitleKey == "Saved Files")
        #expect(TabItem.transactions.windowTitleKey == "Transactions")
        #expect(TabItem.dashboard.windowTitleKey == "Dashboard")
    }
}

@Suite("Data export")
struct DataExportTests {

    /// Collects the export in memory.
    final class MemorySink: ExportSink {
        var files: [String: Data] = [:]
        func write(_ data: Data, to path: String) throws { files[path] = data }
        func copy(_ source: URL, to path: String) throws { files[path] = try Data(contentsOf: source) }
        func text(_ path: String) -> String? { files[path].flatMap { String(data: $0, encoding: .utf8) } }
    }

    @Test("receipts are named after their voucher and never collide")
    func receiptNames() {
        var taken = Set<String>()
        let first = DataExport.receiptFileName(voucher: "2026-007", original: "Rechnung.pdf", type: "pdf", taken: &taken)
        let second = DataExport.receiptFileName(voucher: "2026-007", original: "Rechnung.pdf", type: "pdf", taken: &taken)
        let unsafe = DataExport.receiptFileName(voucher: "2026-008", original: "../a/b:c.pdf", type: "pdf", taken: &taken)
        #expect(first == "2026-007-Rechnung.pdf")
        #expect(second == "2026-007-Rechnung-2.pdf")
        #expect(!unsafe.contains("/") && !unsafe.contains(":"))
        #expect(unsafe.hasPrefix("2026-008-"))
    }

    @Test("a receipt always gets an extension Finder can open")
    func receiptExtensions() {
        var taken = Set<String>()
        let pdf = Data("%PDF-1.7".utf8)
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 0])
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0, 0])
        let heic = Data([0, 0, 0, 24]) + Data("ftypheic".utf8)
        #expect(DataExport.detectedExtension(of: pdf) == "pdf")
        #expect(DataExport.detectedExtension(of: jpeg) == "jpg")
        #expect(DataExport.detectedExtension(of: png) == "png")
        #expect(DataExport.detectedExtension(of: heic) == "heic")
        #expect(DataExport.detectedExtension(of: Data("hello".utf8)) == nil)
        #expect(DataExport.receiptFileName(voucher: nil, original: nil, type: "image", data: jpeg, taken: &taken) == "receipt.jpg")
        taken = []
        #expect(DataExport.receiptFileName(voucher: nil, original: nil, type: "image", taken: &taken) == "receipt.jpg")
        #expect(DataExport.receiptFileName(voucher: "2026-001", original: nil, type: nil, data: pdf, taken: &taken) == "2026-001-receipt.pdf")
        #expect(DataExport.receiptFileName(voucher: "2026-002", original: "scan", type: "pdf", taken: &taken) == "2026-002-scan.pdf")
        #expect(DataExport.receiptFileName(voucher: "2026-003", original: "scan.jpeg", type: "image", taken: &taken) == "2026-003-scan.jpeg")
    }

    @Test("the folder name carries the export day")
    func folderName() {
        #expect(DataExport.folderName(on: day(2026, 11, 22)) == "MangoAccounting-Export-2026-11-22")
    }

    @MainActor
    private func seededContext() throws -> NSManagedObjectContext {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext
        func booking(_ title: String, _ date: Date, receipt: Bool) {
            let item = TransactionItem(context: context)
            item.id = UUID()
            item.details = title
            item.amount = 100
            item.kind = .income
            item.category = "Service revenue"
            item.date = date
            item.currencyCode = "CHF"
            item.originalAmount = 100
            if receipt {
                item.billImage = Data("%PDF receipt".utf8)
                item.billType = "pdf"
                item.billFilename = "scan.pdf"
            }
        }
        booking("Old job", day(2024, 5, 1), receipt: false)
        booking("New job", day(2026, 3, 1), receipt: true)

        let laptop = AssetItem(context: context)
        laptop.id = UUID()
        laptop.name = "Laptop"
        laptop.purchasePrice = 2_000
        laptop.originalPrice = 0
        laptop.currencyCode = "CHF"
        laptop.depreciationRate = 40
        laptop.assetClass = AssetClass.it.rawValue
        laptop.purchaseDate = day(2024, 2, 1)
        laptop.disposalDate = day(2025, 6, 1)
        laptop.disposalKind = AssetDisposalKind.sale.rawValue
        laptop.disposalProceeds = 500
        try context.save()
        return context
    }

    private func isolatedDefaults() throws -> (UserDefaults, () -> Void) {
        let name = "export-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        return (defaults, { defaults.removePersistentDomain(forName: name) })
    }

    @MainActor
    @Test("the export holds every year's bookings, assets, receipts, log, archive and settings")
    func fullExport() throws {
        let context = try seededContext()
        let (defaults, cleanup) = try isolatedDefaults()
        defer { cleanup() }
        defaults.set("Muster GmbH", forKey: "firmName")
        BalanceSheetStore(defaults: defaults).set(
            BalanceSheetInputs(liquidAssets: 12_345.5, liabilities: 0, treatDifferenceAsPrivate: true), for: 2025
        )
        FiscalYearLock(defaults: defaults).close(2024, context: nil, now: day(2025, 3, 1))
        defaults.set(try JSONEncoder().encode(["Service revenue"]), forKey: "income_categories")

        let archive = FileManager.default.temporaryDirectory.appendingPathComponent("export-archive-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: archive) }
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        try Data("[]".utf8).write(to: archive.appendingPathComponent("metadata.json"))

        let sink = MemorySink()
        let summary = try DataExport.export(
            context: context, archiveDirectory: archive, defaults: defaults, now: day(2026, 11, 22),
            appVersion: "2.0 (4)", sink: sink
        )
        let events = AuditTrail.allEvents(in: context)
        #expect(!events.isEmpty)
        #expect(summary.transactionCount == 2)
        #expect(summary.assetCount == 1)
        #expect(summary.receiptCount == 1)
        #expect(summary.archiveFileCount == 1)
        #expect(summary.auditEventCount == events.count)
        #expect(summary.skipped.isEmpty)

        let journal = try #require(sink.text("transactions.csv"))
        let lines = journal.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        #expect(lines.count == 3)
        #expect(lines[1].contains("Old job"), "oldest booking first")
        #expect(lines[2].contains("2026-001-scan.pdf"), "the receipt column names the copied file")
        #expect(sink.files["receipts/2026-001-scan.pdf"] == Data("%PDF receipt".utf8))
        #expect(sink.files["archive/metadata.json"] == Data("[]".utf8))
        #expect(sink.files["audit-log.csv"] != nil)

        let assets = try #require(sink.text("assets.csv"))
        let assetLines = assets.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        #expect(assetLines.count == 3, "header plus 2024 and 2025: the sold laptop has no 2026 row")
        #expect(assetLines[1].contains("Laptop") && assetLines[2].contains("Laptop"))
        #expect(assetLines[1].contains("2000.00"), "a legacy asset without a stored original price shows its purchase price")

        #expect(sink.text("balance-sheet.csv")?.contains("12345.50") == true)
        #expect(sink.text("closed-years.csv")?.contains("2024") == true)
        #expect(sink.text("business.json")?.contains("Muster GmbH") == true)
        #expect(sink.text("categories.csv")?.contains("Service revenue") == true)
        let readme = try #require(sink.text("README.txt"))
        #expect(readme.contains("22.11.2026") && readme.contains("2.0 (4)"))
        #expect(!readme.contains("ACHTUNG"))
    }

    @MainActor
    @Test("an unreadable archive file is reported, never dropped silently")
    func unreadableArchiveFile() throws {
        let context = try seededContext()
        let (defaults, cleanup) = try isolatedDefaults()
        defer { cleanup() }
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent("export-archive-\(UUID().uuidString)")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: archive.appendingPathComponent("locked.pdf").path)
            try? FileManager.default.removeItem(at: archive)
        }
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        try Data("ok".utf8).write(to: archive.appendingPathComponent("fine.pdf"))
        let locked = archive.appendingPathComponent("locked.pdf")
        try Data("secret".utf8).write(to: locked)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)

        let sink = MemorySink()
        let summary = try DataExport.export(
            context: context, archiveDirectory: archive, defaults: defaults, now: day(2026, 11, 22),
            appVersion: "2.0 (4)", sink: sink
        )
        #expect(summary.archiveFileCount == 1)
        #expect(summary.skipped.count == 1)
        #expect(summary.skipped.first?.contains("locked.pdf") == true)
        #expect(sink.text("README.txt")?.contains("locked.pdf") == true)
    }

    @MainActor
    @Test("a missing archive folder is reported")
    func missingArchive() throws {
        let context = try seededContext()
        let (defaults, cleanup) = try isolatedDefaults()
        defer { cleanup() }
        let summary = try DataExport.export(
            context: context, archiveDirectory: nil, defaults: defaults, now: day(2026, 11, 22),
            appVersion: "2.0 (4)", sink: MemorySink()
        )
        #expect(summary.skipped.count == 1)
    }

    @MainActor
    @Test("stored values that cannot be read are exported unchanged and named in the README")
    func keptUnreadableValues() throws {
        let context = try seededContext()
        let (defaults, cleanup) = try isolatedDefaults()
        defer { cleanup() }
        defaults.set(Data("[1,2".utf8), forKey: CategoryManager.incomeStorageKey)
        #expect(CategoryManager(defaults: defaults).hasUnreadableCopy)
        defaults.set(Data(#"{"number":7}"#.utf8), forKey: InvoiceFormAutosave.storageKey)
        #expect(InvoiceFormAutosave.load(from: defaults) == nil)
        // Not a JSON object, and not yet kept apart by a close or reopen.
        defaults.set(Data("nicht json".utf8), forKey: FiscalYearLock.storageKey)

        let sink = MemorySink()
        let summary = try DataExport.export(
            context: context, archiveDirectory: nil, defaults: defaults, now: day(2026, 11, 22),
            appVersion: "2.0 (4)", sink: sink
        )
        #expect(summary.keptUnreadable == [
            "income-categories-unreadable.json", "invoice-in-progress-unreadable.json", "closed-years-unreadable.json",
        ])
        #expect(sink.files["income-categories-unreadable.json"] == Data("[1,2".utf8))
        #expect(sink.files["invoice-in-progress-unreadable.json"] == Data(#"{"number":7}"#.utf8))
        #expect(sink.files["closed-years-unreadable.json"] == Data("nicht json".utf8))
        let readme = try #require(sink.text("README.txt"))
        #expect(readme.contains("NICHT LESBARE WERTE / UNREADABLE VALUES"))
        #expect(readme.contains("  invoice-in-progress-unreadable.json\n"))
        #expect(!summary.skipped.contains { $0.contains("unreadable.json") })
    }

    @MainActor
    @Test("the export writes a folder on disk, next to an existing one of the same name")
    func writesFolder() throws {
        let context = try seededContext()
        let (defaults, cleanup) = try isolatedDefaults()
        defer { cleanup() }
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("export-parent-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: parent) }
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let now = day(2026, 11, 22)
        let first = try DataExport.exportFolder(in: parent, context: context, archiveDirectory: nil, defaults: defaults, now: now)
        let second = try DataExport.exportFolder(in: parent, context: context, archiveDirectory: nil, defaults: defaults, now: now)
        #expect(first.folder.lastPathComponent == "MangoAccounting-Export-2026-11-22")
        #expect(second.folder.lastPathComponent == "MangoAccounting-Export-2026-11-22-2")
        #expect(FileManager.default.fileExists(atPath: first.folder.appendingPathComponent("receipts/2026-001-scan.pdf").path))
        #expect(FileManager.default.fileExists(atPath: first.folder.appendingPathComponent("README.txt").path))
    }

    @Test("balance-sheet rows keep a missing figure blank, not zero")
    func balanceSheetBlank() throws {
        let csv = DataExport.balanceSheetCSV(["2025": BalanceSheetInputs(liquidAssets: 100, liabilities: 0)])
        let line = try #require(String(data: csv, encoding: .utf8)?.components(separatedBy: "\r\n").dropFirst().first)
        #expect(line.contains("100.00;0.00;;"))
    }

    @MainActor
    @Test("a row of the assets CSV matches the header, and a year's row follows the schedule")
    func assetRowShape() throws {
        let context = PersistenceController(inMemory: true).container.viewContext
        let asset = AssetItem(context: context)
        asset.name = "Camera"
        asset.purchasePrice = 9_500
        asset.originalPrice = 9_500
        asset.depreciationRate = 30
        asset.assetClass = AssetClass.camera.rawValue
        asset.purchaseDate = day(2026, 6, 4)
        let rows = DataExport.assetRows(for: asset, currentYear: 2026)
        #expect(rows.count == 1)
        #expect(rows[0].count == DataExport.assetsHeader.count)
        let closingIndex = try #require(DataExport.assetsHeader.firstIndex(of: "Buchwert Jahresende CHF"))
        #expect(rows[0][closingIndex] == "6650.00", "9500 less 30 % degressive, full year")
        #expect(DataExport.assetRows(for: asset, currentYear: 2028).count == 3, "one row per year since the purchase")
    }

    @Test("the archive folder is read recursively with relative paths")
    func archiveFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("export-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data("1".utf8).write(to: root.appendingPathComponent("a.pdf"))
        try Data("2".utf8).write(to: root.appendingPathComponent("sub/b.json"))
        let found = DataExport.archiveFileURLs(in: root)
        #expect(found.files.map(\.path) == ["a.pdf", "sub/b.json"])
        #expect(found.unreadable.isEmpty)
    }
}

@Suite("Design system rendering")
@MainActor
struct DesignSystemRenderTests {

    private func renders<V: View>(_ view: V, scheme: ColorScheme) -> Bool {
        let renderer = ImageRenderer(
            content: view.environment(\.colorScheme, scheme).frame(width: 320).background(AppTheme.background)
        )
        renderer.scale = 1
        return renderer.cgImage != nil
    }

    @Test("cards, buttons and shared components render in light and dark")
    func components() {
        let gallery = VStack(spacing: 12) {
            CardView { Text(verbatim: "Card") }
            Button(action: {}) { Text(verbatim: "Pill") }.buttonStyle(PillButtonStyle())
            AmountText(1234.5)
            StatusBadge(verbatim: "Paid", tone: .positive)
            FieldMessage(verbatim: "Message")
        }
        for scheme in [ColorScheme.light, .dark] {
            #expect(renders(gallery, scheme: scheme), "gallery in \(scheme)")
        }
    }
}
