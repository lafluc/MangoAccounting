//
//  VehiclePrivateShareVATTests.swift
//  MangoAccountingTests
//
//  The base of a vehicle's flat private share: a rate per month (0.9 % from
//  2022) of the purchase price excluding VAT (ESTV Merkblatt N 1/2007,
//  Ziff. 5). A price stored including VAT has the normal rate of its purchase
//  date taken out for the share only; the depreciation keeps the price as
//  entered. Worked example: a van for CHF 34’592 including 8.1 % VAT,
//  CHF 32’000 without, bought on 15.01.2025, 40 % declining balance,
//  full-year rule.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

private let day = ReportTestSupport.day

private func van(price: Double, includesVAT: Bool, bought: Date = day(2025, 1, 15)) -> DepreciableAsset {
    DepreciableAsset(
        id: "van", name: "VW Caddy", purchaseDate: bought, purchasePrice: price, depreciationRate: 40,
        assetClass: .vehicle, privateUseFlatRate: true, purchasePriceIncludesVAT: includesVAT, rule: .fullYear
    )
}

@Suite("Vehicle private share from a price including VAT")
struct VehiclePrivateShareVATTests {

    @Test("the normal VAT rate of the purchase date is taken out of a price that includes it")
    func baseWithoutVAT() {
        let base = DepreciableAsset.vehiclePrivateShareBase(price:includesVAT:purchaseDate:)
        #expect(base(34_592, true, day(2025, 1, 15)) == 32_000)
        // 7.7 % from 2018 to 2023, 8.0 % from 2011 to 2017.
        #expect(base(32_310, true, day(2023, 12, 31)) == 30_000)
        #expect(base(32_400, true, day(2017, 6, 1)) == 30_000)
        // Rounded to the rappen: 20 000 / 1.081 = 18 501.387…
        #expect(base(20_000, true, day(2025, 1, 15)) == 18_501.39)
        // A price without VAT is the base as it is.
        #expect(base(32_000, false, day(2025, 1, 15)) == 32_000)
    }

    @Test("not VAT-registered: the price paid is depreciated and the share comes from the price without VAT")
    func notRegistered() throws {
        let paid = van(price: 34_592, includesVAT: true)
        #expect(paid.vehiclePrivateShareBase == 32_000)
        // 32 000 × 0.9 % = 288 a month, 12 months.
        #expect(paid.vehiclePrivateShare(forYear: 2025) == 3_456)
        #expect(paid.vehiclePrivateShare(forYear: 2026) == 3_456)
        // 40 % of the price paid: 34 592 × 0.4.
        #expect(paid.depreciation(forYear: 2025) == 13_836.80)
        let row = try #require(paid.scheduleRow(forYear: 2025))
        #expect(row.cost == 34_592)
        #expect(row.vehiclePrivateShare == 3_456)
        #expect(row.vehiclePrivateShareBase == 32_000)

        // Without the flag the same price gives a share that is too high…
        let unflagged = van(price: 34_592, includesVAT: false)
        #expect(unflagged.vehiclePrivateShare(forYear: 2025) == 3_735.94)
        // …and entering the price without VAT instead, as an earlier hint
        // said, gives the right share but cuts the first year's depreciation
        // by 40 % of the VAT: 2 592 × 0.4.
        let netEntered = van(price: 32_000, includesVAT: false)
        #expect(netEntered.vehiclePrivateShare(forYear: 2025) == 3_456)
        #expect(Money.roundToCents(paid.depreciation(forYear: 2025) - netEntered.depreciation(forYear: 2025)) == 1_036.80)
    }

    @Test("VAT-registered: the price without VAT is both the cost and the base")
    func registered() throws {
        let net = van(price: 32_000, includesVAT: false)
        #expect(net.vehiclePrivateShare(forYear: 2025) == 3_456)
        #expect(net.depreciation(forYear: 2025) == 12_800)
        #expect(try #require(net.scheduleRow(forYear: 2025)).vehiclePrivateShareBase == 32_000)
    }

    @Test("the flag only changes the private share, and the CHF 150 minimum still applies")
    func onlyTheShare() throws {
        var noPrivateUse = van(price: 34_592, includesVAT: true)
        noPrivateUse.privateUseFlatRate = false
        #expect(noPrivateUse.vehiclePrivateShare(forYear: 2025) == 0)
        #expect(try #require(noPrivateUse.scheduleRow(forYear: 2025)).vehiclePrivateShareBase == nil)
        #expect(noPrivateUse.depreciation(forYear: 2025) == 13_836.80)

        var laptop = van(price: 3_243, includesVAT: true)
        laptop.assetClass = .it
        #expect(laptop.vehiclePrivateShare(forYear: 2025) == 0)

        // 16 215 including VAT is 15 000 without; 0.9 % of it is 135, so the
        // minimum of 150 applies, for October to December.
        let small = van(price: 16_215, includesVAT: true, bought: day(2025, 10, 3))
        #expect(small.vehiclePrivateShareBase == 15_000)
        #expect(small.vehiclePrivateShare(forYear: 2025) == 450)
    }

    @Test("switching the flag changes every year with a private share")
    func changeImpact() {
        let before = van(price: 34_592, includesVAT: false)
        let after = van(price: 34_592, includesVAT: true)
        #expect(AssetChangeImpact.affectedYears(old: before, new: after, through: 2026) == [2025, 2026])
    }
}

@Suite("Asset editor: price including VAT", .serialized)
@MainActor
struct AssetDraftVATTests {

    private static let persistence = PersistenceController(inMemory: true)

    private func newAsset() -> AssetItem {
        NSEntityDescription.insertNewObject(
            forEntityName: "AssetItem", into: Self.persistence.container.viewContext
        ) as! AssetItem
    }

    private func vehicleDraft(price: Double) -> AssetDraft {
        var draft = AssetDraft(today: day(2025, 1, 15), rule: .fullYear)
        draft.name = "VW Caddy"
        draft.selectClass(.vehicle)
        draft.originalPrice = price
        return draft
    }

    @Test("switching the private share on starts from the price the form asks for")
    func defaultsByRegistration() {
        var notRegistered = vehicleDraft(price: 34_592)
        notRegistered.setPrivateUse(true, vatRegistered: false)
        #expect(notRegistered.privateUseFlatRate)
        #expect(notRegistered.purchasePriceIncludesVAT, "not registered: the price paid, including VAT")

        var registered = vehicleDraft(price: 32_000)
        registered.setPrivateUse(true, vatRegistered: true)
        #expect(!registered.purchasePriceIncludesVAT, "registered: the price without VAT")

        // The user's own choice stays when the share is switched off and on.
        registered.setPriceIncludesVAT(true)
        registered.setPrivateUse(false, vatRegistered: true)
        registered.setPrivateUse(true, vatRegistered: true)
        #expect(registered.purchasePriceIncludesVAT)

        // Only a vehicle has a private share.
        var laptop = AssetDraft()
        laptop.setPrivateUse(true, vatRegistered: false)
        #expect(!laptop.privateUseFlatRate)
    }

    @Test("the form shows the base without VAT and the monthly share taken from it")
    func baseAndMonthlyShare() {
        var draft = vehicleDraft(price: 34_592)
        draft.setPrivateUse(true, vatRegistered: false)
        #expect(draft.vatRateOnPurchaseDate == 8.1)
        #expect(draft.vehiclePrivateShareBase == 32_000)
        #expect(draft.monthlyVehiclePrivateShare == 288)
        #expect(draft.depreciable().vehiclePrivateShare(forYear: 2025) == 3_456)

        draft.setPriceIncludesVAT(false)
        #expect(draft.vehiclePrivateShareBase == 34_592)
        draft.originalPrice = nil
        #expect(draft.vehiclePrivateShareBase == nil)
        #expect(draft.monthlyVehiclePrivateShare == nil)
    }

    @Test("saving stores the flag with the private share only; opening reads it back")
    func applyAndReopen() throws {
        let asset = newAsset()
        var draft = vehicleDraft(price: 34_592)
        draft.setPrivateUse(true, vatRegistered: false)
        draft.apply(to: asset)
        #expect(asset.purchasePrice == 34_592)
        #expect(asset.privateUseFlatRate)
        #expect(asset.purchasePriceIncludesVAT)
        #expect(asset.vehiclePrivateShare(forYear: 2025) == 3_456)
        #expect(asset.depreciation(forYear: 2025) == 13_836.80)

        var reopened = AssetDraft(asset: asset)
        #expect(reopened.purchasePriceIncludesVAT)
        #expect(reopened.vatChoiceMade)
        #expect(reopened.monthlyVehiclePrivateShare == 288)

        reopened.setPrivateUse(false, vatRegistered: false)
        reopened.apply(to: asset)
        #expect(!asset.privateUseFlatRate)
        #expect(!asset.purchasePriceIncludesVAT)
        #expect(asset.vehiclePrivateShare(forYear: 2025) == 0)
    }

    @Test("an asset stored before the flag opens with it off and keeps its share")
    func legacyAssetKeepsItsFigures() {
        let asset = newAsset()
        var draft = vehicleDraft(price: 34_592)
        draft.setPrivateUse(true, vatRegistered: true)
        draft.apply(to: asset)
        #expect(!asset.purchasePriceIncludesVAT)

        let reopened = AssetDraft(asset: asset)
        #expect(!reopened.purchasePriceIncludesVAT)
        #expect(reopened.vatChoiceMade, "a stored private share keeps its flag when switched off and on")
        #expect(asset.vehiclePrivateShare(forYear: 2025) == 3_735.94)
    }

    @Test("the asset export carries the flag and the base of the share")
    func exportColumns() throws {
        let asset = newAsset()
        var draft = vehicleDraft(price: 34_592)
        draft.setPrivateUse(true, vatRegistered: false)
        draft.apply(to: asset)

        let rows = DataExport.assetRows(for: asset, currentYear: 2025)
        let header = DataExport.assetsHeader
        let flag = try #require(header.firstIndex(of: "Kaufpreis inkl. MWST"))
        let base = try #require(header.firstIndex(of: "Basis Privatanteil CHF"))
        let share = try #require(header.firstIndex(of: "Privatanteil Fahrzeug CHF"))
        #expect(rows.count == 1)
        #expect(rows[0].count == header.count)
        #expect(rows[0][flag] == "ja")
        #expect(rows[0][base] == CSVFormat.amount(32_000))
        #expect(rows[0][share] == CSVFormat.amount(3_456))
    }
}

@Suite("Annual report: vehicle bought including VAT")
@MainActor
struct VehicleVATReportTests {

    /// The two-year scenario with the van, bought including VAT, in place of
    /// its vehicle.
    private func scenario(includesVAT: Bool) -> TwoYearScenario {
        let scenario = TwoYearScenario()
        scenario.assets.removeAll { $0.id == "vehicle" }
        scenario.assets.append(van(price: 34_592, includesVAT: includesVAT))
        return scenario
    }

    @Test("the expense reduction and the withdrawal both use the share without VAT")
    func figures() {
        let report = scenario(includesVAT: true).report(2025)
        #expect(report.current.vehiclePrivateShare == 3_456)
        let line = report.expenseLines.first { $0.kind == .vehiclePrivateShare }
        #expect(line?.amount == -3_456)
        #expect(report.privateStatement.withdrawals.contains {
            $0.source == .vehiclePrivateShare(assetName: "VW Caddy") && $0.amount == 3_456
        })
        let row = report.schedule.first { $0.assetID == "van" }
        #expect(row?.depreciation == 13_836.80)
        #expect(row?.vehiclePrivateShareBase == 32_000)

        // Without the flag, the stored price is the base, as before.
        let unflagged = scenario(includesVAT: false).report(2025)
        #expect(unflagged.current.vehiclePrivateShare == 3_735.94)
    }

    @Test("the asset register names the base without VAT")
    func registerNotes() {
        let report = scenario(includesVAT: true).report(2025)
        let texts = ReportBlockBuilder(report: report, includesJournal: false).build().blocks.compactMap { block -> String? in
            switch block.content {
            case .row(let row, _): return row.cells.first?.text
            case .paragraph(let paragraph): return paragraph.text
            default: return nil
            }
        }
        #expect(texts.contains("Privatanteil 2025: CHF 3’456.00 (Pauschale auf CHF 32’000.00 ohne MWST, Abschnitt 3)"))
        #expect(texts.contains(ReportBlockBuilder.vehicleShareNote(for: report)))
        #expect(texts.contains(ReportBlockBuilder.vehicleShareVATNote))

        let unflagged = scenario(includesVAT: false).report(2025)
        let plain = ReportBlockBuilder(report: unflagged, includesJournal: false).build().blocks.compactMap { block -> String? in
            if case .paragraph(let paragraph) = block.content { return paragraph.text }
            return nil
        }
        #expect(!plain.contains(ReportBlockBuilder.vehicleShareVATNote))
    }
}
