//
//  ShellAndExportTests.swift
//  MangoAccountingTests
//
//  The app shell's logic (tab order moves, appearance default), the Settings
//  validation, the change-log search and the full data export.
//

import CoreData
import Foundation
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

@Suite("Data export")
struct DataExportTests {

    @Test("receipts are named after their voucher and never collide")
    func receiptNames() {
        var taken = Set<String>()
        let first = DataExport.receiptFileName(voucher: "2026-007", original: "Rechnung.pdf", type: "pdf", taken: &taken)
        let second = DataExport.receiptFileName(voucher: "2026-007", original: "Rechnung.pdf", type: "pdf", taken: &taken)
        let unsafe = DataExport.receiptFileName(voucher: "2026-008", original: "../a/b:c.pdf", type: "pdf", taken: &taken)
        let unnamed = DataExport.receiptFileName(voucher: nil, original: nil, type: "image", taken: &taken)
        #expect(first == "2026-007-Rechnung.pdf")
        #expect(second == "2026-007-Rechnung-2.pdf")
        #expect(!unsafe.contains("/") && !unsafe.contains(":"))
        #expect(unsafe.hasPrefix("2026-008-"))
        #expect(unnamed == "receipt.image")
    }

    @Test("the folder name carries the export day")
    func folderName() {
        #expect(DataExport.folderName(on: day(2026, 11, 22)) == "MangoAccounting-Export-2026-11-22")
    }

    @Test("the wrapper nests files under their folders")
    func wrapperLayout() throws {
        let wrapper = DataExport.wrapper(for: [
            ExportEntry(path: "a.csv", data: Data("a".utf8)),
            ExportEntry(path: "receipts/x.pdf", data: Data("x".utf8)),
            ExportEntry(path: "archive/sub/y.json", data: Data("y".utf8)),
        ])
        let files = try #require(wrapper.fileWrappers)
        #expect(files["a.csv"]?.regularFileContents == Data("a".utf8))
        #expect(files["receipts"]?.fileWrappers?["x.pdf"]?.regularFileContents == Data("x".utf8))
        #expect(files["archive"]?.fileWrappers?["sub"]?.fileWrappers?["y.json"] != nil)
    }

    @MainActor
    @Test("the export holds every year's bookings, assets, receipts, log and archive")
    func fullExport() throws {
        let persistence = PersistenceController(inMemory: true)
        let context = persistence.container.viewContext

        func booking(_ title: String, _ date: Date, receipt: Bool) -> TransactionItem {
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
            return item
        }
        _ = booking("Old job", day(2024, 5, 1), receipt: false)
        _ = booking("New job", day(2026, 3, 1), receipt: true)

        let asset = AssetItem(context: context)
        asset.id = UUID()
        asset.name = "Laptop"
        asset.purchasePrice = 2_000
        asset.originalPrice = 2_000
        asset.currencyCode = "CHF"
        asset.depreciationRate = 40
        asset.assetClass = AssetClass.it.rawValue
        asset.purchaseDate = day(2026, 2, 1)
        try context.save()

        let transactions = try context.fetch(TransactionItem.fetchRequest())
        let assets = try context.fetch(AssetItem.fetchRequest())
        let events = AuditTrail.allEvents(in: context)
        #expect(!events.isEmpty)

        let result = DataExport.entries(
            transactions: transactions, assets: assets, events: events,
            archiveFiles: [ExportEntry(path: "metadata.json", data: Data("[]".utf8))],
            now: day(2026, 11, 22), year: 2026, appVersion: "2.0 (4)"
        )
        let byPath = Dictionary(uniqueKeysWithValues: result.entries.map { ($0.path, $0.data) })

        #expect(result.summary == ExportSummary(
            transactionCount: 2, assetCount: 1, auditEventCount: events.count, receiptCount: 1, archiveFileCount: 1
        ))
        let journal = try #require(byPath["transactions.csv"].flatMap { String(data: $0, encoding: .utf8) })
        let journalLines = journal.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        #expect(journalLines.count == 3)
        #expect(journalLines[1].contains("Old job"), "oldest booking first")
        #expect(journalLines[2].contains("2026-001-scan.pdf"), "the receipt column names the copied file")
        #expect(byPath["receipts/2026-001-scan.pdf"] == Data("%PDF receipt".utf8))

        let assetsCSV = try #require(byPath["assets.csv"].flatMap { String(data: $0, encoding: .utf8) })
        #expect(assetsCSV.contains("Laptop"))
        #expect(assetsCSV.contains("Buchwert Jahresende CHF"))

        #expect(byPath["audit-log.csv"] != nil)
        #expect(byPath["archive/metadata.json"] == Data("[]".utf8))
        let readme = try #require(byPath["README.txt"].flatMap { String(data: $0, encoding: .utf8) })
        #expect(readme.contains("22.11.2026"))
        #expect(readme.contains("2.0 (4)"))
    }

    @Test("a row of the assets CSV matches the header")
    @MainActor
    func assetRowShape() throws {
        let context = PersistenceController(inMemory: true).container.viewContext
        let asset = AssetItem(context: context)
        asset.name = "Camera"
        asset.purchasePrice = 9_500
        asset.originalPrice = 9_500
        asset.depreciationRate = 30
        asset.assetClass = AssetClass.camera.rawValue
        asset.purchaseDate = day(2026, 6, 4)
        let row = DataExport.assetRow(for: asset, year: 2026)
        #expect(row.count == DataExport.assetsHeader.count)
        #expect(row.last == "6650.00", "9500 less 30 % degressive, full year")
    }

    @Test("the archive folder is read recursively with relative paths")
    func archiveFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("export-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data("1".utf8).write(to: root.appendingPathComponent("a.pdf"))
        try Data("2".utf8).write(to: root.appendingPathComponent("sub/b.json"))
        let files = DataExport.archiveFiles(in: root)
        #expect(files.map(\.path) == ["a.pdf", "sub/b.json"])
    }
}
