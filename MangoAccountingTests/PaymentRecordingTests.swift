//
//  PaymentRecordingTests.swift
//  MangoAccountingTests
//
//  The rules of recording a customer payment: the booking text, parsing the
//  typed amount, and the income booking that is added to the ledger.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

private func zurichDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = 10
    return FiscalCalendar.calendar.date(from: components)!
}

private let invoice = SavedDocument(
    number: "RE-2026-014", fileName: "Invoice-RE-2026-014.pdf", date: zurichDate(2026, 3, 1), type: .invoice,
    clientName: "Bäckerei Muster AG", total: 4_200, currency: "CHF", invoiceDate: zurichDate(2026, 3, 1),
    paymentStatusTracked: true
)

@Suite("Recording a payment")
struct PaymentRecordingTests {

    @Test("the booking text is German: Rechnung <number> – <client>")
    func bookingText() {
        #expect(PaymentRecording.bookingText(number: "RE-1", client: "Acme AG") == "Rechnung RE-1 – Acme AG")
        #expect(PaymentRecording.bookingText(number: "RE-1", client: nil) == "Rechnung RE-1")
        #expect(PaymentRecording.bookingText(number: "RE-1", client: "  ") == "Rechnung RE-1")
    }

    @Test("typed amounts: plain, grouped, with a decimal comma; anything else is rejected")
    func parseAmount() {
        #expect(PaymentRecording.parseAmount("4200") == 4_200)
        #expect(PaymentRecording.parseAmount("4’200.50") == 4_200.5)
        #expect(PaymentRecording.parseAmount("4'200.50") == 4_200.5)
        #expect(PaymentRecording.parseAmount("4 200,50") == 4_200.5)
        #expect(PaymentRecording.parseAmount("12,50") == 12.5, "a lone comma is the decimal mark")
        // More decimals than an amount has are refused, not rounded: "1.005"
        // or "12,500" may be meant as thousands.
        #expect(PaymentRecording.parseAmount("1.005") == nil)
        #expect(PaymentRecording.parseAmount("12,500") == nil)
        #expect(PaymentRecording.parseAmount("1.234,50") == 1_234.5)
        #expect(PaymentRecording.parseAmount("") == nil)
        #expect(PaymentRecording.parseAmount("abc") == nil)
        #expect(PaymentRecording.parseAmount("12abc") == nil)
        #expect(PaymentRecording.parseAmount("inf") == nil)
    }

    @MainActor
    @Test("the income booking carries client, invoice number and text, and is numbered when saved")
    func incomeBooking() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        #expect(!PaymentRecording.hasBooking(for: invoice.number, in: context))
        let item = PaymentRecording.insertIncome(
            for: invoice, paidDate: zurichDate(2026, 4, 2), amount: 4_199.995, category: "Service revenue", in: context
        )
        #expect(item.kind == .income)
        #expect(item.amount == 4_200)
        #expect(item.currencyCode == "CHF" && item.originalAmount == 4_200)
        #expect(item.counterparty == "Bäckerei Muster AG")
        #expect(item.linkedInvoiceNumber == "RE-2026-014")
        #expect(item.details == "Rechnung RE-2026-014 – Bäckerei Muster AG")
        #expect(item.category == "Service revenue")
        #expect(item.voucherNumber == 0, "the view does not number it")

        try context.save()
        #expect(item.voucherYear == 2026)
        #expect(item.voucherNumber == 1, "the change log numbers it")
        #expect(PaymentRecording.hasBooking(for: invoice.number, in: context))
        #expect(!PaymentRecording.hasBooking(for: "RE-2026-015", in: context))
    }
}
