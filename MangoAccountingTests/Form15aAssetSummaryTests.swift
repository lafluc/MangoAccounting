//
//  Form15aAssetSummaryTests.swift
//  MangoAccountingTests
//
//  ESTV Form 15a, Ziffern 8 m, 8 n and 9: the asset schedule summed by the
//  columns of the form's depreciation table. Every column and every total
//  must tie to the asset schedule, and the depreciation of 8 m and 8 n to
//  the depreciation of the income statement.
//

import Foundation
import Testing
@testable import MangoAccounting

@Suite("Form 15a: the depreciation table (Ziffern 8 m, 8 n and 9)")
@MainActor
struct Form15aAssetSummaryTests {

    private let day = ReportTestSupport.day

    @Test("each asset class goes to the column the form names for it; the others stay unassigned")
    func mapping() {
        #expect(Form15aAssetColumn.column(for: .vehicle) == .vehicles)
        #expect(Form15aAssetColumn.column(for: .machinery) == .machineryAndTools)
        #expect(Form15aAssetColumn.column(for: .tools) == .machineryAndTools)
        #expect(Form15aAssetColumn.column(for: .camera) == .machineryAndTools)
        #expect(Form15aAssetColumn.column(for: .furniture) == .furniture)
        for unclear in [AssetClass.it, .intangible, .custom] {
            #expect(Form15aAssetColumn.column(for: unclear) == .unassigned, "\(unclear)")
        }
        // A class inferred from the rate is a guess: a 40 % vehicle recorded
        // before 2.0 reads as IT, so it is not placed.
        #expect(Form15aAssetColumn.column(for: .vehicle, classIsInferred: true) == .unassigned)
        #expect(Form15aAssetColumn.allCases.map(\.germanTitle) == [
            "Geschäftsliegenschaft", "Fahrzeuge", "Maschinen/Werkzeuge", "Einrichtungen", "Mobilien", "nicht zugeordnet",
        ])
    }

    @Test("the columns sum the schedule rows of their assets, and together the whole schedule")
    func tiesToSchedule() throws {
        let scenario = TwoYearScenario()
        for year in [2025, 2026] {
            let report = scenario.report(year)
            let summary = report.assetSummary
            let totals = report.scheduleTotals
            // 2025 and 2026 alike: the vehicle, the camera and the tool
            // (Maschinen/Werkzeuge), the laptop (IT, not assigned).
            #expect(summary.columns.map(\.column) == [.vehicles, .machineryAndTools, .unassigned])
            for column in summary.columns {
                let rows = report.schedule.filter {
                    Form15aAssetColumn.column(for: $0.assetClass, classIsInferred: $0.classIsInferred) == column.column
                }
                #expect(column.opening == Money.sumOfRounded(rows.map(\.opening)))
                #expect(column.additions == Money.sumOfRounded(rows.map(\.addition)))
                #expect(column.disposals == Money.sumOfRounded(rows.map(\.disposal)))
                #expect(column.depreciation == Money.sumOfRounded(rows.map(\.depreciation)))
                #expect(column.closing == Money.sumOfRounded(rows.map(\.closing)))
                // 9.4 = 9.1 + 9.2 − 9.3, and 9.7 = 9.4 − 9.5.
                #expect(column.beforeDepreciation == Money.roundToCents(column.opening + column.additions - column.disposals))
                #expect(column.closing == Money.roundToCents(column.beforeDepreciation - column.depreciation))
            }
            #expect(Money.sumOfRounded(summary.columns.map(\.opening)) == totals.opening)
            #expect(Money.sumOfRounded(summary.columns.map(\.additions)) == totals.addition)
            #expect(Money.sumOfRounded(summary.columns.map(\.disposals)) == totals.disposal)
            #expect(Money.sumOfRounded(summary.columns.map(\.depreciation)) == totals.depreciation)
            #expect(Money.sumOfRounded(summary.columns.map(\.closing)) == totals.closing)

            // 8 m and 8 n together are the depreciation of the income statement.
            #expect(Money.roundToCents(summary.vehicleDepreciation + summary.otherDepreciation) == report.current.depreciation)
            let vehicle = try #require(report.schedule.first { $0.assetID == "vehicle" })
            #expect(summary.vehicleDepreciation == vehicle.depreciation)
        }
    }

    @Test("9.6 is the depreciation in % of 9.4, and has no value when 9.4 is 0")
    func rate() {
        let column = Form15aAssetSummary.Column(column: .vehicles, opening: 18_000, depreciation: 7_200, closing: 10_800)
        #expect(column.beforeDepreciation == 18_000)
        #expect(column.ratePercent == 40)
        let empty = Form15aAssetSummary.Column(column: .machineryAndTools, opening: 550, disposals: 550)
        #expect(empty.beforeDepreciation == 0 && empty.ratePercent == nil)
    }

    @Test("the PDF prints the table at the end of the asset schedule, with 8 m, 8 n and the unassigned assets")
    func printed() throws {
        let report = TwoYearScenario().report(2026)
        let summary = report.assetSummary
        #expect(PrintedReport.subheadings(report).contains(ReportBlockBuilder.assetSummaryTitle))
        let rows = PrintedReport.rows(report)
        #expect(rows.contains(["", "Fahrzeuge", "Maschinen/Werkzeuge", "nicht zugeordnet"]))
        let closing = try #require(rows.first { $0.first == "9.7 Buchwert Ende Geschäftsjahr" })
        #expect(closing == ["9.7 Buchwert Ende Geschäftsjahr"] + summary.columns.map { SwissFormat.amount($0.closing) })
        let rate = try #require(rows.first { $0.first == "9.6 Abschreibung in % (von 9.4)" })
        #expect(rate[2] == "–", "the camera and the tool were disposed of: 9.4 is 0")

        let paragraphs = PrintedReport.paragraphs(report)
        #expect(paragraphs.contains(
            "Ziffer 8 m, Autokosten – Abschreibung (Spalte Fahrzeuge): \(SwissFormat.chf(summary.vehicleDepreciation)). "
                + "Ziffer 8 n, Abschreibung auf der Betriebseinrichtung (übrige Spalten): "
                + "\(SwissFormat.chf(summary.otherDepreciation))."
        ))
        #expect(paragraphs.contains { $0.hasPrefix("«nicht zugeordnet»: Anlagen, deren Klasse keiner Spalte") })
        #expect(!paragraphs.contains { $0.contains("9.8 bis 9.14") })
    }

    @Test("the note on the unassigned assets marks the derived class with ° only when the asset schedule explains °")
    func derivedClassMark() {
        let scenario = TwoYearScenario()
        func unassignedNote(_ paragraphs: [String]) -> String? {
            paragraphs.first { $0.hasPrefix("«nicht zugeordnet»: Anlagen, deren Klasse keiner Spalte") }
        }
        let legendStart = "° Anlageklasse aus dem Abschreibungssatz abgeleitet"

        let classesChosen = PrintedReport.paragraphs(scenario.report(2026))
        #expect(unassignedNote(classesChosen)?.contains("aus dem Satz abgeleitete Klasse). ") == true,
                "the laptop's class is chosen: no ° and no note on °")
        #expect(!classesChosen.contains { $0.hasPrefix(legendStart) })

        // An asset recorded before 2.0, without a class: the class is derived from its rate.
        scenario.assets.append(DepreciableAsset(id: "printer", name: "Drucker", purchaseDate: day(2025, 4, 1),
                                                purchasePrice: 900, depreciationRate: 40, rule: .fullYear))
        let classDerived = PrintedReport.paragraphs(scenario.report(2026))
        #expect(unassignedNote(classDerived)?.contains("aus dem Satz abgeleitete Klasse °). ") == true)
        #expect(classDerived.contains { $0.hasPrefix(legendStart) })
    }

    @Test("furniture adds the note on 9.8 to 9.14; books without assets print no table")
    func furnitureAndNoAssets() {
        let scenario = TwoYearScenario()
        scenario.assets = [
            DepreciableAsset(id: "desk", name: "Schreibtisch", purchaseDate: day(2026, 2, 1), purchasePrice: 1_200,
                             depreciationRate: 25, assetClass: .furniture, rule: .fullYear),
        ]
        let report = scenario.report(2026)
        #expect(report.assetSummary.columns.map(\.column) == [.furniture])
        #expect(report.assetSummary.vehicleDepreciation == 0)
        #expect(report.assetSummary.otherDepreciation == report.current.depreciation)
        let paragraphs = PrintedReport.paragraphs(report)
        #expect(paragraphs.contains("Einrichtungen und Mobilien stehen im Formular unter den Ziffern 9.8 bis 9.14."))
        #expect(!paragraphs.contains { $0.hasPrefix("«nicht zugeordnet»") })

        scenario.assets = []
        let without = scenario.report(2026)
        #expect(without.assetSummary.isEmpty)
        #expect(!PrintedReport.subheadings(without).contains(ReportBlockBuilder.assetSummaryTitle))
    }
}
