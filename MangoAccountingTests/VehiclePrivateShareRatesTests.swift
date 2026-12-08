//
//  VehiclePrivateShareRatesTests.swift
//  MangoAccountingTests
//
//  The flat private share of a vehicle, month by month: 0.8 % of the price
//  without VAT until December 2021, 0.9 % from January 2022, at least CHF 150
//  a month in both (ESTV Merkblatt N 1/2007, Ziff. 5 b and its footnote). The
//  asset editor and the annual report state the rate of the months they count.
//

import Foundation
import Testing
@testable import MangoAccounting

private let day = ReportTestSupport.day
private typealias Month = VehiclePrivateShareRates.Month

private func car(price: Double, bought: Date) -> DepreciableAsset {
    DepreciableAsset(
        id: "car", name: "Skoda Octavia", purchaseDate: bought, purchasePrice: price, depreciationRate: 40,
        assetClass: .vehicle, privateUseFlatRate: true, rule: .fullYear
    )
}

/// The paragraphs of the report's PDF.
@MainActor
private func paragraphs(of report: AnnualReport) -> [String] {
    ReportBlockBuilder(report: report, includesJournal: false).build().blocks.compactMap { block -> String? in
        if case .paragraph(let paragraph) = block.content { return paragraph.text }
        return nil
    }
}

@Suite("Vehicle private share by month: 0.8 % until 2021, 0.9 % from 2022")
@MainActor
struct VehiclePrivateShareRatesTests {

    @Test("the table: 0.8 % until December 2021, 0.9 % from January 2022, at least CHF 150 in both")
    func table() {
        let december2021 = VehiclePrivateShareRates.entry(for: Month(year: 2021, month: 12))
        let january2022 = VehiclePrivateShareRates.entry(for: Month(year: 2022, month: 1))
        #expect(december2021.monthlyRate == 0.008)
        #expect(january2022.monthlyRate == 0.009)
        #expect([december2021.monthlyMinimum, january2022.monthlyMinimum] == [150, 150])
        #expect([december2021.rateText, january2022.rateText] == ["0.8 %", "0.9 %"])
        #expect(january2022.minimumText == "CHF 150")
        // A month before the table's first row is charged at that row.
        #expect(VehiclePrivateShareRates.entry(for: Month(year: 2005, month: 6)) == december2021)
        // Oldest first, one row per starting month.
        let starts = VehiclePrivateShareRates.table.map(\.from)
        #expect(starts == starts.sorted())
        #expect(Set(starts).count == starts.count)
    }

    @Test("a 2021 year: 0.8 % a month")
    func year2021() {
        // 40'000 × 0.8 % = 320 a month; March to December 2021: 10 months.
        #expect(car(price: 40_000, bought: day(2021, 3, 10)).vehiclePrivateShare(forYear: 2021) == 3_200)
    }

    @Test("a 2022 year: 0.9 % a month")
    func year2022() {
        // 40'000 × 0.9 % = 360 a month, 12 months.
        #expect(car(price: 40_000, bought: day(2021, 3, 10)).vehiclePrivateShare(forYear: 2022) == 4_320)
    }

    @Test("a year using the minimum: CHF 150 a month where the rate gives less")
    func minimum() {
        // 18'000 × 0.8 % = 144 a month, less than 150: 2021 is charged at the
        // minimum. 18'000 × 0.9 % = 162 a month in 2022, above the minimum.
        let asset = car(price: 18_000, bought: day(2021, 1, 4))
        #expect(asset.vehiclePrivateShare(forYear: 2021) == 1_800)
        #expect(asset.vehiclePrivateShare(forYear: 2022) == 1_944)
        // 15'000 × 0.9 % = 135 a month: the minimum in 2022 as well.
        #expect(car(price: 15_000, bought: day(2021, 1, 4)).vehiclePrivateShare(forYear: 2022) == 1_800)
    }

    @Test("months on both sides of the change are each charged at their own rate")
    func split() {
        let october2021 = Month(year: 2021, month: 10)
        let march2022 = Month(year: 2022, month: 3)
        let periods = VehiclePrivateShareRates.periods(from: october2021, through: march2022)
        #expect(periods.map(\.monthCount) == [3, 3])
        #expect(periods.map(\.entry.rateText) == ["0.8 %", "0.9 %"])
        #expect(periods.map(\.last) == [Month(year: 2021, month: 12), march2022])
        // 3 × 320 + 3 × 360.
        #expect(VehiclePrivateShareRates.share(base: 40_000, from: october2021, through: march2022) == 2_040)
        // Months within one row are one period; a range that runs backwards has none.
        #expect(VehiclePrivateShareRates.periods(from: Month(year: 2022, month: 1), through: Month(year: 2026, month: 12)).count == 1)
        #expect(VehiclePrivateShareRates.periods(from: Month(year: 2022, month: 5), through: Month(year: 2022, month: 4)).isEmpty)
    }

    @Test("the annual report states the rate used for its year, and the previous year's when it differs")
    func reportNote() {
        let scenario = TwoYearScenario()
        scenario.assets = [car(price: 40_000, bought: day(2021, 3, 10))]

        let report2021 = scenario.report(2021)
        #expect(report2021.current.vehiclePrivateShare == 3_200)
        let note2021 = ReportBlockBuilder.vehicleShareNote(for: report2021)
        #expect(note2021.contains("Pauschale von 0.8 % des Kaufpreises ohne MWST pro Monat, mindestens CHF 150 pro Monat"))
        #expect(paragraphs(of: report2021).contains(note2021))

        // 2022 at 0.9 %, beside a 2021 column charged at 0.8 %.
        let report2022 = scenario.report(2022)
        #expect(report2022.current.vehiclePrivateShare == 4_320)
        #expect(report2022.previous?.vehiclePrivateShare == 3_200)
        let note2022 = ReportBlockBuilder.vehicleShareNote(for: report2022)
        #expect(note2022.contains("Pauschale von 0.9 % (2021: 0.8 %) des Kaufpreises"))
        #expect(paragraphs(of: report2022).contains(note2022))

        // 2023: both columns at 0.9 %.
        #expect(ReportBlockBuilder.vehicleShareNote(for: scenario.report(2023)).contains("Pauschale von 0.9 % des Kaufpreises"))
    }

    @Test("the asset editor states the rate of the vehicle's latest month of business use")
    func editor() {
        var draft = AssetDraft(today: day(2021, 3, 10), rule: .fullYear)
        draft.assetClass = .vehicle
        draft.originalPrice = 40_000
        draft.privateUseFlatRate = true

        // Seen in November 2021: only months of 2021, at 0.8 %.
        let november2021 = day(2021, 11, 30)
        #expect(draft.vehiclePrivateSharePeriods(asOf: november2021).map(\.entry.rateText) == ["0.8 %"])
        #expect(draft.vehiclePrivateShareEntry(asOf: november2021).rateText == "0.8 %")

        // Still in use in December 2026: 0.9 % now, the months of 2021 at 0.8 %.
        let december2026 = day(2026, 12, 8)
        let periods = draft.vehiclePrivateSharePeriods(asOf: december2026)
        #expect(periods.map(\.entry.rateText) == ["0.8 %", "0.9 %"])
        #expect(periods.map(\.first) == [Month(year: 2021, month: 3), Month(year: 2022, month: 1)])
        #expect(periods.map(\.last) == [Month(year: 2021, month: 12), Month(year: 2026, month: 12)])
        #expect(draft.vehiclePrivateShareEntry(asOf: december2026).rateText == "0.9 %")

        // Sold in September 2021: the 2021 rate throughout.
        draft.disposalKind = .sale
        draft.disposalDate = day(2021, 9, 30)
        #expect(draft.vehiclePrivateShareEntry().rateText == "0.8 %")
        #expect(draft.monthlyVehiclePrivateShare == 320)
    }
}
