//
//  ReportTestSupport.swift
//  MangoAccountingTests
//
//  Shared data for the annual-report tests: dates in Swiss time, an isolated
//  balance-sheet store, and two years of books whose balance-sheet figures
//  were worked out by hand from the cash movements, so every statement must
//  tie.
//

import Foundation
@testable import MangoAccounting

enum ReportTestSupport {

    /// Noon of the day in Swiss time.
    static func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return FiscalCalendar.calendar.date(from: components)!
    }

    /// A tracked invoice as the archive stores it.
    static func invoice(
        _ number: String, client: String = "Kunde AG", total: Double, issued: Date,
        due: Date? = nil, paid: Date? = nil, cancelled: Date? = nil, tracked: Bool? = true
    ) -> SavedDocument {
        SavedDocument(
            number: number, fileName: "\(number).pdf", date: issued, type: .invoice, clientName: client,
            total: total, currency: "CHF", invoiceDate: issued, dueDate: due, paidDate: paid,
            paidAmount: paid == nil ? nil : total, cancelledDate: cancelled, paymentStatusTracked: tracked
        )
    }

    /// Reads a printed amount back: "1’234.50", "−12.00", "–" (zero),
    /// "nicht erfasst" (counted as zero). Nil for an empty cell.
    static func printedAmount(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return nil }
        if trimmed == "–" || trimmed == "nicht erfasst" { return 0 }
        let plain = trimmed
            .replacingOccurrences(of: SwissFormat.groupingSeparator, with: "")
            .replacingOccurrences(of: SwissFormat.minusSign, with: "-")
        return Double(plain)
    }
}

/// An empty balance-sheet store on its own defaults domain, removed again
/// when the owner goes away.
final class IsolatedBalanceStore {
    let suiteName = "MangoReportTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let store: BalanceSheetStore

    init() {
        defaults = UserDefaults(suiteName: suiteName)!
        store = BalanceSheetStore(defaults: defaults)
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }
}

/// Two years of a sole proprietor's books, 2025 (the first year kept in the
/// app, starting from opening values) and 2026.
///
/// 2025: opening bank CHF 10’000 and a loan of 5’000. Payments received
/// 32’000; expenses paid 8’395 (one in EUR); a laptop (2’000, IT 40 %), a
/// camera (5’000, 30 %), a tool (1’000, 45 %) and a vehicle (30’000, 40 %,
/// flat private share, financed with 20’000 more loan) bought; withdrawals
/// 4’000, contribution 1’000. Invoice RE-2025-1 (3’000) is open on 31.12.,
/// RE-2025-2 is cancelled, RE-ALT has no payment status. Payables 400,
/// other receivables 250. Bank on 31.12.: 12’605. Result 13’325, equity
/// 13’705.
///
/// 2026: payments 45’000 (incl. RE-2025-1 and RE-2026-2); expenses 7’380 (one
/// in USD); the camera sold for 3’000 (loss 500); the tool taken into
/// private use at 700 (gain 150); loan repaid 5’000; withdrawals 6’000.
/// RE-2026-1 (5’000) open on 31.12. Payables 150, other receivables 0.
/// Bank on 31.12.: 42’225. Result 34’830, equity 38’595.
final class TwoYearScenario {
    var bookings: [ReportTransaction]
    var assets: [DepreciableAsset]
    var invoices: [SavedDocument]
    var identity = ReportIdentity(
        ownerName: "Luc Muster", firmName: "Mango Studio", addressLines: ["Musterweg 2", "8000 Zürich"],
        uid: "CHE-123.456.788"
    )
    let balance = IsolatedBalanceStore()
    /// The category marks (Manage Categories); none by default.
    var marks = CategoryMarks()

    var store: BalanceSheetStore { balance.store }

    static let generatedAt = ReportTestSupport.day(2027, 2, 15)

    init() {
        let day = ReportTestSupport.day
        var voucher = [2025: 0, 2026: 0]
        func booking(
            _ date: Date, _ kind: TransactionKind, _ amount: Double, _ text: String, category: String = "",
            counterparty: String = "", currency: String = "CHF", original: Double? = nil,
            km: Double = 0, trip: String = "", receipt: Bool = true
        ) -> ReportTransaction {
            let year = FiscalCalendar.year(of: date)
            voucher[year, default: 0] += 1
            return ReportTransaction(
                id: "\(year)-\(voucher[year]!)", date: date, voucherNumber: voucher[year]!, kind: kind,
                category: category, text: text, counterparty: counterparty, amount: amount,
                currencyCode: currency, originalAmount: original, kilometres: km, tripDetails: trip,
                hasReceipt: receipt
            )
        }

        bookings = [
            // 2025
            booking(day(2025, 2, 10), .income, 30_000, "Webdesign Projekt Alpha", category: "Dienstleistungsertrag",
                    counterparty: "Alpha AG"),
            booking(day(2025, 4, 2), .income, 2_000, "Verkauf Fotodrucke", category: "Warenverkauf"),
            booking(day(2025, 1, 31), .expense, 6_000, "Miete Atelier", category: "Raumaufwand (Miete)",
                    counterparty: "Immo AG"),
            booking(day(2025, 3, 3), .expense, 1_500, "Material", category: "Materialaufwand"),
            booking(day(2025, 8, 20), .expense, 800, "Benzin und Service", category: CategoryDisplay.carExpensesKey,
                    km: 500, trip: "Zürich – Bern – Zürich, Kundentermin"),
            booking(day(2025, 9, 1), .expense, 95, "Software-Abo", category: "Verwaltung und Informatik",
                    currency: "EUR", original: 100, receipt: false),
            booking(day(2025, 6, 30), .privateWithdrawal, 4_000, "Privatbezug"),
            booking(day(2025, 1, 5), .privateContribution, 1_000, "Einlage Privatkonto"),
            // 2026
            booking(day(2026, 1, 15), .income, 3_000, "Zahlung RE-2025-1", category: "Dienstleistungsertrag",
                    counterparty: "Beta GmbH"),
            booking(day(2026, 3, 20), .income, 40_000, "Projekt Gamma", category: "Dienstleistungsertrag",
                    counterparty: "Gamma AG"),
            booking(day(2026, 7, 10), .income, 2_000, "Zahlung RE-2026-2", category: "Dienstleistungsertrag"),
            booking(day(2026, 1, 31), .expense, 6_000, "Miete Atelier", category: "Raumaufwand (Miete)",
                    counterparty: "Immo AG"),
            booking(day(2026, 5, 12), .expense, 1_200, "Benzin; Reifen \"Winter\"", category: CategoryDisplay.carExpensesKey,
                    km: 800, trip: "Fahrten Kunden Mai"),
            booking(day(2026, 6, 1), .expense, 180, "Hosting", category: "Verwaltung und Informatik",
                    currency: "USD", original: 200),
            booking(day(2026, 12, 20), .privateWithdrawal, 6_000, "Privatbezug Dezember"),
        ]

        assets = [
            DepreciableAsset(id: "laptop", name: "MacBook Pro", purchaseDate: day(2025, 3, 15), purchasePrice: 2_000,
                             depreciationRate: 40, assetClass: .it, rule: .fullYear),
            DepreciableAsset(id: "camera", name: "Kamera", purchaseDate: day(2025, 2, 1), purchasePrice: 5_000,
                             depreciationRate: 30, assetClass: .camera,
                             disposalDate: day(2026, 6, 30), disposalKind: .sale, disposalProceeds: 3_000,
                             rule: .fullYear),
            DepreciableAsset(id: "tool", name: "Werkzeugkoffer", purchaseDate: day(2025, 5, 1), purchasePrice: 1_000,
                             depreciationRate: 45, assetClass: .tools,
                             disposalDate: day(2026, 9, 1), disposalKind: .privateWithdrawal, disposalProceeds: 700,
                             rule: .fullYear),
            DepreciableAsset(id: "vehicle", name: "VW Caddy", purchaseDate: day(2025, 7, 1), purchasePrice: 30_000,
                             depreciationRate: 40, assetClass: .vehicle, privateUseFlatRate: true, rule: .fullYear),
        ]

        invoices = [
            ReportTestSupport.invoice("RE-2025-1", client: "Beta GmbH", total: 3_000, issued: day(2025, 11, 10),
                                      due: day(2025, 12, 10), paid: day(2026, 1, 15)),
            ReportTestSupport.invoice("RE-2025-2", total: 1_000, issued: day(2025, 12, 1),
                                      cancelled: day(2025, 12, 20)),
            ReportTestSupport.invoice("RE-ALT", total: 800, issued: day(2025, 5, 5), tracked: nil),
            ReportTestSupport.invoice("RE-2026-1", client: "Delta SA", total: 5_000, issued: day(2026, 12, 1),
                                      due: day(2026, 12, 31)),
            ReportTestSupport.invoice("RE-2026-2", total: 2_000, issued: day(2026, 6, 1), paid: day(2026, 7, 10)),
        ]

        store.set(BalanceSheetInputs(
            liquidAssets: 12_605, liabilities: 25_000, payables: 400, otherReceivables: 250,
            openingLiquidAssets: 10_000, openingLiabilities: 5_000, openingPayables: 0, openingOtherReceivables: 0
        ), for: 2025)
        store.set(BalanceSheetInputs(liquidAssets: 42_225, liabilities: 20_000, payables: 150, otherReceivables: 0),
                  for: 2026)
    }

    func report(_ year: Int, closedOn: Date? = nil) -> AnnualReport {
        var builder = AnnualReportBuilder(
            year: year, bookings: bookings, assets: assets, invoices: invoices, balanceStore: store,
            identity: identity, closedOn: closedOn, generatedAt: Self.generatedAt
        )
        builder.categoryMarks = marks
        return builder.build()
    }

    func updateInputs(of year: Int, _ change: (inout BalanceSheetInputs) -> Void) {
        var inputs = store.inputs(for: year) ?? BalanceSheetInputs()
        change(&inputs)
        store.set(inputs, for: year)
    }
}
