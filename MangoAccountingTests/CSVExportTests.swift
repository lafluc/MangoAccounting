//
//  CSVExportTests.swift
//  MangoAccountingTests
//
//  The CSV format shared by every export, and the journal and change-log
//  rows written in it.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

private func zurichDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 10) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    return FiscalCalendar.calendar.date(from: components)!
}

@Suite("CSV format")
struct CSVFormatTests {

    @Test("fields are quoted only when needed, with quotes doubled")
    func quoting() {
        #expect(CSVFormat.field("plain") == "plain")
        #expect(CSVFormat.field("a;b") == "\"a;b\"")
        #expect(CSVFormat.field("say \"hi\"") == "\"say \"\"hi\"\"\"")
        #expect(CSVFormat.field("two\nlines") == "\"two\nlines\"")
        #expect(CSVFormat.field("crlf\r\nline") == "\"crlf\r\nline\"")
        #expect(CSVFormat.field(" padded") == "\" padded\"")
        #expect(CSVFormat.field("") == "")
    }

    @Test("a file starts with a byte-order mark and ends every line with CRLF")
    func document() {
        let text = CSVFormat.document(header: ["A", "B"], rows: [["1", "x;y"], ["2", ""]])
        #expect(text == "\u{FEFF}A;B\r\n1;\"x;y\"\r\n2;\r\n")
        #expect(CSVFormat.data(header: ["Ä"], rows: []).prefix(3) == Data([0xEF, 0xBB, 0xBF]))
    }

    @Test("amounts, numbers and dates in the fixed machine-readable forms")
    func values() {
        #expect(CSVFormat.amount(1_234.5) == "1234.50")
        #expect(CSVFormat.amount(-12) == "-12.00")
        #expect(CSVFormat.number(1.072_5) == "1.0725")
        #expect(CSVFormat.number(240) == "240")
        #expect(CSVFormat.number(-0.000_01) == "0")
        #expect(CSVFormat.number(.nan) == "")
        #expect(CSVFormat.date(zurichDate(2026, 11, 22)) == "22.11.2026")
        // Half past midnight on New Year's Day in Zurich is still 31 December in UTC.
        #expect(CSVFormat.date(zurichDate(2027, 1, 1, hour: 0).addingTimeInterval(1_800)) == "01.01.2027")
        #expect(CSVFormat.timestamp(zurichDate(2026, 11, 22, hour: 13)) == "22.11.2026 13:00:00")
    }
}

@Suite("Journal and change-log rows", .serialized)
@MainActor
struct JournalCSVTests {

    @Test("a booking becomes one row with the journal's columns")
    func journalRow() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let item = NSEntityDescription.insertNewObject(forEntityName: "TransactionItem", into: context) as! TransactionItem
        item.id = UUID()
        item.kind = .expense
        item.details = "Hotel; 2 nights"
        item.counterparty = "Hotel \"Alpenblick\""
        item.category = CategoryDisplay.carExpensesKey
        item.amount = 214.5
        item.currencyCode = "EUR"
        item.originalAmount = 200
        item.carKilometers = 412.5
        item.tripDetails = "Zürich – Chur"
        item.billFilename = "hotel.pdf"
        item.billType = "pdf"
        item.date = zurichDate(2026, 3, 14)
        try context.save()

        #expect(JournalCSV.header.count == 14)
        let row = JournalCSV.row(for: item)
        #expect(row.count == JournalCSV.header.count)
        #expect(row == [
            "2026-001", "14.03.2026", "Ausgabe", "Hotel; 2 nights", "Hotel \"Alpenblick\"", "Fahrzeugaufwand",
            "214.50", "EUR", "200.00", "1.0725", "412.5", "Zürich – Chur", "hotel.pdf",
            CSVFormat.timestamp(try #require(item.createdAt)),
        ])
        #expect(JournalCSV.row(for: item, receiptFileName: "2026-001-hotel.pdf")[12] == "2026-001-hotel.pdf")

        let line = CSVFormat.line(row)
        #expect(line.hasPrefix("2026-001;14.03.2026;Ausgabe;\"Hotel; 2 nights\";\"Hotel \"\"Alpenblick\"\"\";"))

        // A private withdrawal has no category; a CHF booking no rate.
        let withdrawal = NSEntityDescription.insertNewObject(forEntityName: "TransactionItem", into: context) as! TransactionItem
        withdrawal.id = UUID()
        withdrawal.kind = .privateWithdrawal
        withdrawal.details = "Own use"
        withdrawal.amount = 500
        withdrawal.currencyCode = "CHF"
        withdrawal.originalAmount = 500
        withdrawal.date = zurichDate(2026, 4, 1)
        try context.save()
        let privateRow = JournalCSV.row(for: withdrawal)
        #expect(privateRow[2] == "Privatentnahme")
        #expect(privateRow[5] == "")
        #expect(privateRow[7] == "CHF")
        #expect(privateRow[8] == "500.00")
        #expect(privateRow[9] == "")
        #expect(privateRow[12] == "", "no receipt")
    }

    @Test("a change-log event becomes one row with German labels")
    func auditRow() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let event = try #require(AuditTrail.record(
            action: .deleteDocument, entityKind: .invoice, entityID: "invoice:RE-1", reference: "RE-1",
            summary: "RE-1 · Acme AG", details: AuditTrail.json(["fileName": "Invoice-RE-1.pdf"]),
            attachmentData: Data("pdf".utf8), attachmentFilename: "Invoice-RE-1.pdf", in: context
        ))
        let row = AuditLogCSV.row(for: event)
        #expect(row.count == AuditLogCSV.header.count)
        #expect(row[1] == "Aus dem Archiv gelöscht")
        #expect(row[2] == "Rechnung")
        #expect(row[3] == "RE-1")
        #expect(row[5].hasSuffix("Invoice-RE-1.pdf"))
        #expect(row[6] == #"{"fileName":"Invoice-RE-1.pdf"}"#)
        #expect(row[7] == "Invoice-RE-1.pdf")
        #expect(AuditLogCSV.row(for: event, attachmentFileName: "attachments/1.pdf")[7] == "attachments/1.pdf")
    }

    @Test("the readable column shows 'Feld: alt → neu' and the raw JSON column stays")
    func auditReadableColumn() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let raw = #"{"changes":{"amount":{"old":12.5,"new":20},"details":{"old":null,"new":"Hotel"}}}"#
        let event = try #require(AuditTrail.record(
            action: .update, entityKind: .transaction, entityID: "t1", reference: "B-1",
            summary: "B-1", details: raw, in: context
        ))
        let row = AuditLogCSV.row(for: event)
        #expect(row[5] == "Betrag: 12.50 → 20.00\n\(AuditField.germanLabel(for: "details")): – → Hotel")
        #expect(row[6] == raw)
    }

    @Test("plain values and the saved values of a deleted record are readable too; nested values are left to the raw column")
    func auditReadablePlainValues() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let event = try #require(AuditTrail.record(
            action: .delete, entityKind: .asset, entityID: "a1", reference: "MacBook",
            summary: "MacBook",
            details: #"{"snapshot":{"name":"MacBook","purchasePrice":2890},"nested":{"x":1},"fiscalYear":2025}"#,
            in: context
        ))
        let text = event.readableDetails
        #expect(text.contains("\(AuditField.germanLabel(for: "fiscalYear")): 2025"))
        #expect(text.contains("\(AuditField.germanLabel(for: "snapshot")): "))
        #expect(text.contains("Kaufpreis = 2890.00"))
        #expect(!text.contains("nested"))
    }

    @Test("the readable column shows amounts, dates, booleans and stored raw values as German text")
    func auditReadableValueFormats() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let raw = #"""
        {"changes":{"amount":{"old":88,"new":95.40000000000001},
        "date":{"old":"2026-03-01T10:00:00+01:00","new":"2026-03-05T10:00:00+01:00"},
        "privateUseFlatRate":{"old":0,"new":1},"tracked":{"old":false,"new":true},
        "category":{"old":"Car Expenses","new":"Rent and premises"},"type":{"old":"Expense","new":"Income"},
        "firstYearRule":{"old":"fullYear","new":"proRataMonths"}},
        "receipt":{"change":"replaced","previousFilename":"Photo.jpeg","newFilename":"Photo.jpeg"},
        "snapshot":{"id":"X","createdAt":"2026-03-01T10:00:00+01:00","modifiedAt":"2026-03-01T10:00:00+01:00","amount":12}}
        """#
        let event = try #require(AuditTrail.record(
            action: .update, entityKind: .transaction, entityID: "t2", reference: "B-2",
            summary: "B-2", details: raw, in: context
        ))
        let text = event.readableDetails
        #expect(text.contains("Betrag: 88.00 → 95.40"))
        #expect(text.contains("Datum: 01.03.2026 → 05.03.2026"))
        #expect(text.contains("Privatanteil pauschal: nein → ja"))
        #expect(text.contains("Status erfasst: nein → ja"))
        #expect(text.contains("Kategorie: Fahrzeugaufwand → Rent and premises"))
        #expect(text.contains("Art: Ausgabe → Einnahme"))
        #expect(text.contains("Beleg: ersetzt (Photo.jpeg → Photo.jpeg)"))
        #expect(text.contains("Gespeicherte Werte: Betrag = 12.00"))
        #expect(!text.contains("Erfasst"))
        #expect(!text.contains("ID ="))
    }

    @Test("every balance-sheet figure of the change log, stock and own goods included, reads as an amount")
    func auditReadableBalanceFigures() throws {
        for field in ReportBalanceField.allCases {
            #expect(AuditEvent.readableValue(NSNumber(value: 1_200.5), key: field.rawValue) == "1200.50", "\(field.rawValue)")
        }

        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        var before = BalanceSheetInputs()
        before.stock = 1_200
        var after = before
        after.stock = 900
        after.openingStock = 1_200
        after.ownGoodsUse = 350.5
        let change = ReportBalanceChange(year: 2026, before: before, after: after)
        let event = try #require(AuditTrail.record(
            action: .update, entityKind: .fiscalYear, entityID: "fiscalYear:2026", reference: "2026",
            summary: change.summary, details: change.details, in: context
        ))
        let text = event.readableDetails
        #expect(text.contains("\(AuditField.germanLabel(for: "stock")): 1200.00 → 900.00"))
        #expect(text.contains("\(AuditField.germanLabel(for: "openingStock")): – → 1200.00"))
        #expect(text.contains("\(AuditField.germanLabel(for: "ownGoodsUse")): – → 350.50"))
    }

    @Test("an event without details has an empty readable column")
    func auditReadableEmpty() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        let event = try #require(AuditTrail.record(
            action: .closeYear, entityKind: .fiscalYear, entityID: "y2025", reference: "2025",
            summary: "2025", details: nil, in: context
        ))
        #expect(event.readableDetails.isEmpty)
        #expect(AuditLogCSV.row(for: event).count == AuditLogCSV.header.count)
    }
}
