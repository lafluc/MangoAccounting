//
//  RevenueThresholdTests.swift
//  MangoAccountingTests
//
//  The revenue thresholds of the VAT law and the Code of Obligations, and the
//  revenue they are compared with.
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

@Suite("Revenue thresholds")
struct RevenueThresholdTests {

    @Test("CHF 100'000 for VAT and the commercial register, CHF 500'000 for full bookkeeping")
    func amounts() {
        #expect(RevenueThreshold.reached(by: 99_999.99).isEmpty)
        #expect(RevenueThreshold.reached(by: 100_000) == [.vatLiability, .commercialRegister])
        #expect(RevenueThreshold.reached(by: 499_999.99) == [.vatLiability, .commercialRegister])
        #expect(RevenueThreshold.reached(by: 500_000) == RevenueThreshold.allCases)
        #expect(RevenueThreshold.fullBookkeeping.legalReference == "Art. 957 Abs. 1 Ziff. 1 OR")
        #expect(RevenueThreshold.vatLiability.germanDescription.contains("MWSTG"))
    }

    @Test("revenue is payments received plus the change in open receivables")
    func revenue() {
        #expect(ThresholdRevenue.revenue(incomeBookings: 90_000, receivablesAtEnd: 15_000, receivablesAtStart: 4_000)
                == 101_000)
        #expect(ThresholdRevenue.revenue(incomeBookings: 90_000, receivablesAtEnd: 0, receivablesAtStart: 4_000)
                == 86_000)
    }

    @Test("only income bookings of the year count")
    @MainActor
    func incomeBookings() throws {
        let container = try makeAuditedContainer()
        let context = container.viewContext
        defer { AuditTrail.uninstall(from: context) }

        func book(_ kind: TransactionKind, _ amount: Double, _ year: Int) -> TransactionItem {
            let item = NSEntityDescription.insertNewObject(forEntityName: "TransactionItem", into: context) as! TransactionItem
            item.id = UUID()
            item.kind = kind
            item.details = "x"
            item.amount = amount
            item.date = zurichDate(year, 6, 1)
            return item
        }
        let items = [
            book(.income, 1_000.004, 2026), book(.income, 2_000.004, 2026), book(.income, 5_000, 2025),
            book(.expense, 300, 2026), book(.privateContribution, 10_000, 2026),
        ]
        #expect(ThresholdRevenue.incomeBookings(in: 2026, transactions: items) == 3_000)
        context.rollback()
    }
}
