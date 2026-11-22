//
//  SwissFormatTests.swift
//  MangoAccountingTests
//
//  Formatting of amounts, dates and rates, the retention period and the VAT
//  rate table.
//

import Foundation
import Testing
@testable import MangoAccounting

private func zurichDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    return FiscalCalendar.calendar.date(from: components)!
}

@Suite("SwissFormat")
struct SwissFormatTests {

    @Test("amounts use the Swiss apostrophe and two decimals")
    func chfAmounts() {
        #expect(SwissFormat.chf(1234.5) == "CHF 1’234.50")
        #expect(SwissFormat.chf(1234.5, withCode: false) == "1’234.50")
        #expect(SwissFormat.chf(0) == "CHF 0.00")
        #expect(SwissFormat.chf(999.999) == "CHF 1’000.00")
        #expect(SwissFormat.chf(1_234_567.891) == "CHF 1’234’567.89")
        #expect(SwissFormat.amount(12.3) == "12.30")
        #expect(SwissFormat.money(10, currency: "EUR") == "EUR 10.00")
    }

    @Test("negative amounts carry a typographic minus")
    func negativeAmounts() {
        #expect(SwissFormat.chf(-1234.5) == "CHF −1’234.50")
        #expect(SwissFormat.amount(-0.5) == "−0.50")
        // A value that rounds to zero is not printed as "−0.00".
        #expect(SwissFormat.amount(-0.001) == "0.00")
    }

    @Test("rounding is half away from zero, as everywhere else in the app")
    func roundsLikeMoney() {
        #expect(SwissFormat.amount(1.005) == "1.01")
        #expect(SwissFormat.amount(-1.005) == "−1.01")
        #expect(SwissFormat.amount(2.675) == "2.68")
    }

    @Test("the QR slip amount uses a space as thousands separator")
    func slipAmount() {
        #expect(SwissFormat.slipAmount(1590) == "1 590.00")
        #expect(SwissFormat.slipAmount(1_234_567.5) == "1 234 567.50")
        #expect(SwissFormat.slipAmount(0.1) == "0.10")
    }

    @Test("plain amounts for CSV have no grouping and an ASCII minus")
    func plainAmounts() {
        #expect(SwissFormat.plain(1234.5) == "1234.50")
        #expect(SwissFormat.plain(-88) == "-88.00")
    }

    @Test("dates are dd.MM.yyyy in Swiss time, whatever the machine's zone")
    func dates() {
        #expect(SwissFormat.date(zurichDate(2026, 11, 22)) == "22.11.2026")
        // 1 January 00:30 in Zurich is still 31 December in UTC.
        #expect(SwissFormat.date(zurichDate(2026, 1, 1, 0, 30)) == "01.01.2026")
        #expect(SwissFormat.dateTime(zurichDate(2026, 3, 5, 9, 7)) == "05.03.2026 09:07")
    }

    @Test("percentages drop trailing zeros")
    func percentages() {
        #expect(SwissFormat.percent(8.1) == "8.1 %")
        #expect(SwissFormat.percent(40) == "40 %")
        #expect(SwissFormat.percent(2.6) == "2.6 %")
        #expect(SwissFormat.percent(0.9) == "0.9 %")
        #expect(SwissFormat.percent(12.345) == "12.35 %")
    }

    @Test("plain numbers group thousands and drop trailing zeros")
    func decimals() {
        #expect(SwissFormat.decimal(1234.5) == "1’234.5")
        #expect(SwissFormat.decimal(240) == "240")
        #expect(SwissFormat.decimal(-12.25) == "−12.25")
        #expect(SwissFormat.decimal(0) == "0")
    }

    @Test("the UI locale is Swiss for every app language, including the dialect")
    func uiLocale() {
        #expect(SwissFormat.uiLocale(for: "de").identifier == "de_CH")
        #expect(SwissFormat.uiLocale(for: "frk").identifier == "de_CH")
        #expect(SwissFormat.uiLocale(for: "en").identifier == "en_CH")
        #expect(SwissFormat.uiLocale(for: "fr").identifier == "fr_CH")
    }
}

@Suite("Money rounding")
struct MoneyRoundingTests {

    @Test("a rounded amount equals the same amount written as a literal", arguments: [
        7777.77, 0.07, 1234.56, 0.01, 999_999_999.99, -7777.77, 19.99,
    ])
    func nearestDouble(amount: Double) {
        #expect(Money.roundToCents(amount) == amount)
        #expect(Money.roundToCents(Money.roundToCents(amount)) == amount)
    }

    @Test("sums of rounded amounts are exact to the rappen")
    func sums() {
        #expect(Money.sumOfRounded([0.1, 0.2]) == 0.3)
        #expect(Money.sumOfRounded([7777.77, 0.01]) == 7777.78)
        #expect(Money.roundToCents(-7777.775) == -7777.78)
    }
}

@Suite("Retention period")
struct RetentionTests {

    @Test("records are kept until 31 December of the tenth following year")
    func tenYearsAfterYearEnd() {
        #expect(Retention.retentionYears == 10)
        #expect(Retention.retainUntilText(fiscalYear: 2026) == "31.12.2036")
        #expect(Retention.retainUntilText(date: zurichDate(2026, 1, 1, 0, 5)) == "31.12.2036")
        #expect(Retention.retainUntilText(date: zurichDate(2025, 12, 31, 23, 50)) == "31.12.2035")
    }

    @Test("the period ends at the very end of the last day, Swiss time")
    func endOfDay() {
        let end = Retention.retainUntil(fiscalYear: 2026)
        #expect(FiscalCalendar.year(of: end) == 2036)
        #expect(end.addingTimeInterval(1) == FiscalCalendar.yearBounds(2037).start)
    }

    @Test("whether a record must still be kept")
    func withinRetention() {
        let record = zurichDate(2020, 6, 1)
        #expect(Retention.isWithinRetention(record, now: zurichDate(2030, 12, 31, 23, 0)))
        #expect(!Retention.isWithinRetention(record, now: zurichDate(2031, 1, 1, 0, 1)))
    }
}

@Suite("VAT rates")
struct VATRatesTests {

    @Test("the rates in force follow the dated table")
    func datedRates() {
        let current = VATRates.rates(on: zurichDate(2026, 11, 22))
        #expect(current.normal == 8.1)
        #expect(current.reduced == 2.6)
        #expect(current.accommodation == 3.8)

        let before = VATRates.rates(on: zurichDate(2023, 12, 31, 23, 59))
        #expect(before.normal == 7.7)
        #expect(before.reduced == 2.5)
        #expect(before.accommodation == 3.7)

        #expect(VATRates.rate(.normal, on: zurichDate(2024, 1, 1, 0, 0)) == 8.1)
        #expect(VATRates.rate(.normal, on: zurichDate(2015, 6, 1)) == 8.0)
    }

    @Test("VAT on a net amount is rounded to the rappen")
    func vatAmount() {
        #expect(VATRates.vat(onNet: 1000, ratePercent: 8.1) == 81)
        #expect(VATRates.vat(onNet: 99.95, ratePercent: 8.1) == 8.10)
        #expect(VATRates.vat(onNet: 12.34, ratePercent: 2.6) == 0.32)
    }
}
