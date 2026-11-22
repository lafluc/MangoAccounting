//
//  AssetDepreciationV2Tests.swift
//  MangoAccountingTests
//
//  Depreciation with both first-year rules, disposals, the schedule identity
//  and the vehicle private share. Expected values are worked out by hand in the
//  comments.
//

import CoreData
import Foundation
import Testing
@testable import MangoAccounting

/// One in-memory stack for this file, on the model the host app loaded. Its
/// view context is main-queue, so every suite here runs on the main actor:
/// parameterised cases otherwise insert from many threads at once, which
/// corrupts the context.
private enum DepreciationStack {
    static let container: NSPersistentContainer = {
        let model = PersistenceController.shared.container.managedObjectModel
        let container = NSPersistentContainer(name: "MangoAccounting", managedObjectModel: model)
        let description = NSPersistentStoreDescription()
        description.type = NSInMemoryStoreType
        container.persistentStoreDescriptions = [description]
        container.loadPersistentStores { _, error in
            precondition(error == nil, "in-memory store failed: \(error!)")
        }
        return container
    }()
}

private func zurichDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = 12
    return FiscalCalendar.calendar.date(from: components)!
}

@MainActor
private func makeAsset(
    price: Double,
    rate: Double,
    linear: Bool = false,
    purchased: Date,
    assetClass: AssetClass? = nil,
    disposed: (date: Date, kind: AssetDisposalKind, proceeds: Double)? = nil
) -> AssetItem {
    let context = DepreciationStack.container.viewContext
    let asset = NSEntityDescription.insertNewObject(forEntityName: "AssetItem", into: context) as! AssetItem
    asset.id = UUID()
    asset.name = "Asset"
    asset.purchasePrice = price
    asset.originalPrice = price
    asset.currencyCode = "CHF"
    asset.depreciationRate = rate
    asset.isLinear = linear
    asset.purchaseDate = purchased
    asset.assetClass = assetClass?.rawValue
    if let disposed {
        asset.disposalDate = disposed.date
        asset.disposalKind = disposed.kind.rawValue
        asset.disposalProceeds = disposed.proceeds
    }
    return asset
}

@Suite("Depreciation with the first-year rules")
@MainActor
struct FirstYearRuleTests {

    @Test("full-year rule: the purchase year takes a full charge")
    func fullYear() throws {
        let asset = makeAsset(price: 10_000, rate: 40, purchased: zurichDate(2020, 4, 15))
        let first = try #require(asset.scheduleRow(forYear: 2020, rule: .fullYear))
        #expect(first.opening == 0)
        #expect(first.addition == 10_000)
        #expect(first.depreciation == 4_000)
        #expect(first.closing == 6_000)

        let second = try #require(asset.scheduleRow(forYear: 2021, rule: .fullYear))
        #expect(second.opening == 6_000)
        #expect(second.addition == 0)
        #expect(second.depreciation == 2_400)
        #expect(second.closing == 3_600)
    }

    @Test("pro-rata rule: the purchase month counts fully, then whole years")
    func proRataDegressive() {
        // April purchase: 9 of 12 months. 10'000 × 40 % × 9/12 = 3'000.
        let asset = makeAsset(price: 10_000, rate: 40, purchased: zurichDate(2020, 4, 15))
        #expect(asset.depreciation(forYear: 2020, rule: .proRataMonths) == 3_000)
        #expect(asset.bookValue(atEndOfYear: 2020, rule: .proRataMonths) == 7_000)
        // Then 40 % of the book value: 2'800, 1'680.
        #expect(asset.depreciation(forYear: 2021, rule: .proRataMonths) == 2_800)
        #expect(asset.bookValue(atEndOfYear: 2021, rule: .proRataMonths) == 4_200)
        #expect(asset.depreciation(forYear: 2022, rule: .proRataMonths) == 1_680)
        #expect(asset.openingBookValue(forYear: 2022, rule: .proRataMonths) == 4_200)
    }

    @Test("pro-rata linear: the remainder is charged in the last year and the asset reaches zero")
    func proRataLinear() {
        // October purchase: 3 of 12 months. 1'200 × 20 % × 3/12 = 60, then 240 a
        // year; 60 + 4 × 240 = 1'020, so 180 remain for 2025.
        let asset = makeAsset(price: 1_200, rate: 20, linear: true, purchased: zurichDate(2020, 10, 1))
        #expect(asset.depreciation(forYear: 2020, rule: .proRataMonths) == 60)
        #expect(asset.depreciation(forYear: 2021, rule: .proRataMonths) == 240)
        #expect(asset.bookValue(atEndOfYear: 2024, rule: .proRataMonths) == 180)
        #expect(asset.depreciation(forYear: 2025, rule: .proRataMonths) == 180)
        #expect(asset.bookValue(atEndOfYear: 2025, rule: .proRataMonths) == 0)
        #expect(asset.depreciation(forYear: 2026, rule: .proRataMonths) == 0)

        let total = (2020...2030).reduce(0.0) { $0 + asset.depreciation(forYear: $1, rule: .proRataMonths) }
        #expect(abs(total - 1_200) < 0.000_1)
    }

    @Test("a December purchase gets one month under the pro-rata rule")
    func decemberPurchase() {
        // 12'000 × 25 % × 1/12 = 250.
        let asset = makeAsset(price: 12_000, rate: 25, purchased: zurichDate(2025, 12, 20))
        #expect(asset.depreciation(forYear: 2025, rule: .proRataMonths) == 250)
        #expect(asset.depreciation(forYear: 2025, rule: .fullYear) == 3_000)
    }

    @Test("a declining balance keeps CHF 1 while the asset is owned")
    func residualWhileOwned() {
        let asset = makeAsset(price: 1_000, rate: 45, purchased: zurichDate(2000, 1, 1))
        #expect(asset.bookValue(atEndOfYear: 2040, rule: .fullYear) == 1)
        #expect(asset.depreciation(forYear: 2040, rule: .fullYear) == 0)
    }

    @Test("nothing exists before the purchase year")
    func beforePurchase() {
        let asset = makeAsset(price: 5_000, rate: 40, purchased: zurichDate(2026, 3, 1))
        #expect(asset.scheduleRow(forYear: 2025, rule: .fullYear) == nil)
        #expect(asset.bookValue(atEndOfYear: 2025, rule: .proRataMonths) == 0)
        #expect(asset.openingBookValue(forYear: 2026, rule: .fullYear) == 0)
    }
}

@Suite("Asset disposal")
@MainActor
struct AssetDisposalTests {

    @Test("full-year rule: no charge in the year of sale, book value removed")
    func saleFullYear() throws {
        let asset = makeAsset(price: 10_000, rate: 40, purchased: zurichDate(2020, 1, 10),
                              disposed: (zurichDate(2022, 6, 15), .sale, 3_000))
        #expect(asset.disposalYear == 2022)
        #expect(!asset.isDisposed(byEndOf: 2021))
        #expect(asset.isDisposed(byEndOf: 2022))

        let row = try #require(asset.scheduleRow(forYear: 2022, rule: .fullYear))
        #expect(row.opening == 3_600)
        #expect(row.depreciation == 0)
        #expect(row.disposal == 3_600)
        #expect(row.closing == 0)
        #expect(row.disposalProceeds == 3_000)
        #expect(row.gainOrLoss == -600)
        #expect(row.disposalKind == .sale)
        #expect(row.disposalNote == "Verkauf am 15.06.2022 für CHF 3’000.00")

        #expect(asset.bookValueAtDisposal(rule: .fullYear) == 3_600)
        #expect(asset.disposalGainOrLoss(forYear: 2022, rule: .fullYear) == -600)
        #expect(asset.disposalGainOrLoss(forYear: 2021, rule: .fullYear) == 0)
        #expect(asset.bookValue(atEndOfYear: 2022, rule: .fullYear) == 0)
        #expect(asset.scheduleRow(forYear: 2023, rule: .fullYear) == nil)
        #expect(asset.depreciation(forYear: 2023, rule: .fullYear) == 0)
    }

    @Test("pro-rata rule: the months before the disposal month are charged")
    func saleProRata() throws {
        // 2020: 9/12 → 7'000; 2021: 4'200; 2022 until May: 4'200 × 40 % × 5/12 = 700.
        let asset = makeAsset(price: 10_000, rate: 40, purchased: zurichDate(2020, 4, 15),
                              disposed: (zurichDate(2022, 6, 15), .sale, 3_000))
        let row = try #require(asset.scheduleRow(forYear: 2022, rule: .proRataMonths))
        #expect(row.opening == 4_200)
        #expect(row.depreciation == 700)
        #expect(row.disposal == 3_500)
        #expect(row.closing == 0)
        #expect(row.gainOrLoss == -500)
    }

    @Test("bought and scrapped in the same year, under each rule")
    func sameYear() throws {
        let asset = makeAsset(price: 10_000, rate: 40, purchased: zurichDate(2024, 3, 1),
                              disposed: (zurichDate(2024, 9, 30), .scrapped, 0))

        let full = try #require(asset.scheduleRow(forYear: 2024, rule: .fullYear))
        #expect(full.addition == 10_000)
        #expect(full.depreciation == 0)
        #expect(full.disposal == 10_000)
        #expect(full.closing == 0)
        #expect(full.gainOrLoss == -10_000)
        #expect(full.disposalNote == "Entsorgt am 30.09.2024")

        // March to August: 6 months. 10'000 × 40 % × 6/12 = 2'000.
        let proRata = try #require(asset.scheduleRow(forYear: 2024, rule: .proRataMonths))
        #expect(proRata.depreciation == 2_000)
        #expect(proRata.disposal == 8_000)
        #expect(proRata.gainOrLoss == -8_000)
    }

    @Test("a transfer into private use is valued at market value")
    func privateWithdrawal() throws {
        let asset = makeAsset(price: 10_000, rate: 40, purchased: zurichDate(2020, 1, 10),
                              disposed: (zurichDate(2022, 2, 1), .privateWithdrawal, 5_000))
        let row = try #require(asset.scheduleRow(forYear: 2022, rule: .fullYear))
        #expect(row.gainOrLoss == 1_400)
        #expect(row.disposalNote == "Privatentnahme am 01.02.2022 zum Verkehrswert von CHF 5’000.00")
    }

    @Test("a declining residual of CHF 1 leaves the books with the asset")
    func residualRemovedOnDisposal() throws {
        let asset = makeAsset(price: 1_000, rate: 45, purchased: zurichDate(2000, 1, 1),
                              disposed: (zurichDate(2030, 5, 1), .scrapped, 0))
        let row = try #require(asset.scheduleRow(forYear: 2030, rule: .fullYear))
        #expect(row.opening == 1)
        #expect(row.disposal == 1)
        #expect(row.closing == 0)
        #expect(row.gainOrLoss == -1)
    }
}

@Suite("Depreciation schedule")
@MainActor
struct AssetScheduleTests {

    struct Case: CustomTestStringConvertible, Sendable {
        let rate: Double
        let linear: Bool
        let month: Int
        let disposal: (years: Int, month: Int)?
        var testDescription: String {
            "\(linear ? "linear" : "degressive") \(rate)% from month \(month), disposal \(disposal.map { "+\($0.years)y m\($0.month)" } ?? "none")"
        }
    }

    nonisolated static let cases: [Case] = {
        var all: [Case] = []
        for rate in [12.5, 25, 40, 45, 100] {
            for linear in [false, true] {
                for month in [1, 7, 12] {
                    for disposal in [nil, (0, 12), (2, 1), (3, 7), (30, 12)] as [(Int, Int)?] {
                        if let disposal, disposal.0 == 0, disposal.1 < month { continue }
                        all.append(Case(rate: rate, linear: linear, month: month,
                                        disposal: disposal.map { (years: $0.0, month: $0.1) }))
                    }
                }
            }
        }
        return all
    }()

    @Test("opening + addition − disposal − depreciation = closing in every year", arguments: cases)
    func identityHolds(testCase: Case) {
        let purchase = zurichDate(2020, testCase.month, 17)
        let disposal = testCase.disposal.map { zurichDate(2020 + $0.years, $0.month, 5) }
        let asset = makeAsset(
            price: 7_777.77, rate: testCase.rate, linear: testCase.linear, purchased: purchase,
            disposed: disposal.map { ($0, .sale, 100) }
        )

        for rule in FirstYearDepreciationRule.allCases {
            var rows: [AssetScheduleRow] = []
            var previousClosing = 0.0
            for year in 2019...2060 {
                guard let row = asset.scheduleRow(forYear: year, rule: rule) else { continue }
                #expect(row.identityHolds, "\(rule) \(year): \(row.opening) + \(row.addition) − \(row.disposal) − \(row.depreciation) ≠ \(row.closing)")
                #expect(row.depreciation >= 0, "\(rule) \(year): negative charge")
                #expect(row.opening == previousClosing, "\(rule) \(year): opening must equal last closing")
                #expect(row.depreciation == asset.depreciation(forYear: year, rule: rule))
                #expect(row.closing == asset.bookValue(atEndOfYear: year, rule: rule))
                previousClosing = row.closing
                rows.append(row)
            }
            #expect(rows.first?.year == 2020)

            // Over the whole life, cost leaves the books exactly once: as
            // depreciation, as the disposal, or as the remaining book value.
            let totals = AssetScheduleTotals(rows: rows)
            #expect(Money.roundToCents(totals.depreciation + totals.disposal + (rows.last?.closing ?? 0)) == 7_777.77)
            #expect(Money.roundToCents(totals.opening + totals.addition - totals.disposal - totals.depreciation)
                    == Money.roundToCents(totals.closing))
        }
    }

    @Test("rows describe the method and the ESTV class in German")
    func rowTexts() throws {
        let degressive = makeAsset(price: 9_500, rate: 30, purchased: zurichDate(2026, 6, 4), assetClass: .camera)
        let row = try #require(degressive.scheduleRow(forYear: 2026, rule: .fullYear))
        #expect(row.methodText == "degressiv 30 %")
        #expect(row.classLabelGerman == "Kamera- und Produktionsausrüstung")
        #expect(row.estvCategoryGerman.hasPrefix("Apparate und Maschinen zu Produktionszwecken"))
        #expect(!row.exceedsNormalRate)

        let linear = makeAsset(price: 1_000, rate: 25, linear: true, purchased: zurichDate(2026, 1, 1), assetClass: .it)
        let linearRow = try #require(linear.scheduleRow(forYear: 2026, rule: .fullYear))
        #expect(linearRow.methodText == "linear 25 %")
        #expect(linearRow.exceedsNormalRate, "the linear IT rate is 20 %")
    }
}

@Suite("Vehicle private share")
@MainActor
struct VehiclePrivateShareTests {

    @Test("0.9 % of the price per month in business use, from the purchase month")
    func monthlyShare() {
        // 40'000 × 0.9 % = 360 a month. March–December 2025: 10 months.
        let car = makeAsset(price: 40_000, rate: 40, purchased: zurichDate(2025, 3, 10), assetClass: .vehicle,
                            disposed: (zurichDate(2027, 5, 20), .sale, 20_000))
        car.privateUseFlatRate = true
        #expect(car.vehiclePrivateShare(forYear: 2024) == 0)
        #expect(car.vehiclePrivateShare(forYear: 2025) == 3_600)
        #expect(car.vehiclePrivateShare(forYear: 2026) == 4_320)
        // January to May 2027, the disposal month included: 5 months.
        #expect(car.vehiclePrivateShare(forYear: 2027) == 1_800)
        #expect(car.vehiclePrivateShare(forYear: 2028) == 0)
        #expect(car.scheduleRow(forYear: 2026, rule: .fullYear)?.vehiclePrivateShare == 4_320)
    }

    @Test("at least CHF 150 a month")
    func minimum() {
        let car = makeAsset(price: 10_000, rate: 40, purchased: zurichDate(2025, 1, 1), assetClass: .vehicle)
        car.privateUseFlatRate = true
        #expect(car.vehiclePrivateShare(forYear: 2025) == 1_800)
    }

    @Test("only for vehicles with the flat rate switched on")
    func onlyWhenApplicable() {
        let off = makeAsset(price: 40_000, rate: 40, purchased: zurichDate(2025, 1, 1), assetClass: .vehicle)
        #expect(off.vehiclePrivateShare(forYear: 2025) == 0)

        let notACar = makeAsset(price: 40_000, rate: 40, purchased: zurichDate(2025, 1, 1), assetClass: .it)
        notACar.privateUseFlatRate = true
        #expect(notACar.vehiclePrivateShare(forYear: 2025) == 0)
    }
}

@Suite("Asset classes")
@MainActor
struct AssetClassTests {

    @Test("ESTV Normalsätze from Merkblatt A 1995; linear is half")
    func rates() {
        #expect(AssetClass.it.normalDegressiveRate == 40)
        #expect(AssetClass.intangible.normalDegressiveRate == 40)
        #expect(AssetClass.vehicle.normalDegressiveRate == 40)
        #expect(AssetClass.camera.normalDegressiveRate == 30)
        #expect(AssetClass.machinery.normalDegressiveRate == 30)
        #expect(AssetClass.furniture.normalDegressiveRate == 25)
        #expect(AssetClass.tools.normalDegressiveRate == 45)
        #expect(AssetClass.custom.normalDegressiveRate == 0)
        #expect(AssetClass.allCases.allSatisfy { $0.normalLinearRate == $0.normalDegressiveRate / 2 })
    }

    @Test("the raw values stay the stored keys of earlier versions")
    func rawValues() {
        #expect(AssetClass(rawValue: "IT & Computer") == .it)
        #expect(AssetClass(rawValue: "Camera & Production Gear") == .camera)
        #expect(AssetClass(rawValue: "Vehicles") == .vehicle)
        #expect(AssetClass(rawValue: "Office Furniture") == .furniture)
        #expect(AssetClass(rawValue: "Custom Rate") == .custom)
        #expect(AssetCategory.camera.defaultDegressiveRate == 30, "the old name still works")
    }

    @Test("legacy assets are classified the way the editor did before 2.0", arguments: [
        (40.0, false, AssetClass.it), (30, false, .camera), (25, false, .furniture),
        (20, true, .it), (15, true, .camera), (12.5, true, .furniture),
        (45, false, .custom), (35, false, .custom), (0, false, .custom), (40, true, .custom),
    ])
    func inference(rate: Double, linear: Bool, expected: AssetClass) {
        #expect(AssetClass.inferLegacy(rate: rate, isLinear: linear) == expected)
    }

    @Test("a stored class wins over inference")
    func effectiveClass() {
        let stored = makeAsset(price: 1, rate: 40, purchased: zurichDate(2025, 1, 1), assetClass: .vehicle)
        #expect(stored.effectiveClass == .vehicle)
        let legacy = makeAsset(price: 1, rate: 40, purchased: zurichDate(2025, 1, 1))
        #expect(legacy.effectiveClass == .it)
    }

    @Test("rates above the Normalsatz are flagged, custom rates never")
    func exceedsNormalRate() {
        #expect(AssetClass.it.exceedsNormalRate(50, isLinear: false))
        #expect(!AssetClass.it.exceedsNormalRate(40, isLinear: false))
        #expect(AssetClass.it.exceedsNormalRate(21, isLinear: true))
        #expect(!AssetClass.custom.exceedsNormalRate(99, isLinear: false))
    }
}

@Suite("Each asset keeps its own first-year rule")
@MainActor
struct AssetOwnRuleTests {

    /// Bought 1.7.2024 for CHF 10'000 at 40 % declining, the example of a user
    /// who filed 2024 and 2025 under the full-year rule.
    private func filedAsset(rule: FirstYearDepreciationRule?) -> AssetItem {
        let asset = makeAsset(price: 10_000, rate: 40, purchased: zurichDate(2024, 7, 1))
        asset.firstYearRule = rule?.rawValue
        return asset
    }

    @Test("an asset recorded before 2.0 is depreciated with the full-year rule")
    func legacyAssetsUseFullYear() {
        let legacy = filedAsset(rule: nil)
        #expect(legacy.depreciationRule == .fullYear)
        // Filed: 6'000 at the end of 2024, 3'600 at the end of 2025.
        #expect(legacy.bookValue(atEndOfYear: 2024) == 6_000)
        #expect(legacy.bookValue(atEndOfYear: 2025) == 3_600)
        #expect(legacy.depreciation(forYear: 2026) == 1_440)
        #expect(legacy.openingBookValue(forYear: 2026) == 3_600, "2026 opens at the filed value")
    }

    @Test("the figures without a rule argument follow the asset's stored rule, never the setting")
    func storedRuleWins() throws {
        let proRata = filedAsset(rule: .proRataMonths)
        // July to December: 6 months. 10'000 × 40 % × 6/12 = 2'000.
        #expect(proRata.depreciation(forYear: 2024) == 2_000)
        #expect(proRata.bookValue(atEndOfYear: 2024) == 8_000)
        #expect(try #require(proRata.scheduleRow(forYear: 2024)).firstYearRule == .proRataMonths)

        let full = filedAsset(rule: .fullYear)
        #expect(full.depreciation(forYear: 2024) == 4_000)

        // The explicit-rule figures stay available for a comparison.
        #expect(full.depreciation(forYear: 2024, rule: .proRataMonths) == 2_000)

        full.depreciationRule = .proRataMonths
        #expect(full.firstYearRule == "proRataMonths")
    }

    @Test("schedule rows of one asset have a distinct id per year")
    func rowIDsPerYear() throws {
        let asset = filedAsset(rule: nil)
        let rows = (2024...2027).compactMap { asset.scheduleRow(forYear: $0) }
        #expect(rows.count == 4)
        #expect(Set(rows.map(\.id)).count == 4)
        let assetID = try #require(asset.id?.uuidString)
        #expect(rows.allSatisfy { $0.assetID == assetID })
        #expect(rows.first?.id == "\(assetID)#2024")
    }

    @Test("a class inferred from the rate is marked as a guess")
    func inferredClassIsMarked() throws {
        let legacy = makeAsset(price: 40_000, rate: 40, purchased: zurichDate(2024, 1, 1))
        #expect(!legacy.hasStoredClass)
        #expect(try #require(legacy.scheduleRow(forYear: 2024)).classIsInferred)

        let stored = makeAsset(price: 40_000, rate: 40, purchased: zurichDate(2024, 1, 1), assetClass: .vehicle)
        #expect(stored.hasStoredClass)
        let storedRow = try #require(stored.scheduleRow(forYear: 2024))
        #expect(!storedRow.classIsInferred)
    }
}

@Suite("Disposal dated before the purchase")
@MainActor
struct DisposalBeforePurchaseTests {

    @Test("counts as on the day of purchase, for the year and for the months")
    func clampedToPurchase() throws {
        // Bought 15.06.2026; the disposal was typed as 10.09.2025.
        let car = makeAsset(price: 20_000, rate: 40, purchased: zurichDate(2026, 6, 15), assetClass: .vehicle,
                            disposed: (zurichDate(2025, 9, 10), .sale, 18_000))
        car.privateUseFlatRate = true
        let figures = car.depreciable()
        #expect(figures.hasDisposalBeforePurchase)
        #expect(figures.effectiveDisposalDate == zurichDate(2026, 6, 15))
        #expect(car.disposalYear == 2026)

        // Disposed in its purchase month: no month of depreciation…
        let row = try #require(car.scheduleRow(forYear: 2026, rule: .proRataMonths))
        #expect(row.depreciation == 0)
        #expect(row.disposal == 20_000)
        #expect(row.gainOrLoss == -2_000)
        #expect(row.disposalDate == zurichDate(2026, 6, 15))
        #expect(row.disposalNote == "Verkauf am 15.06.2026 für CHF 18’000.00")
        // …and one month of private use (June), not June to September.
        #expect(car.vehiclePrivateShare(forYear: 2026) == 180)
    }
}

@Suite("Depreciation of an asset that is not saved")
struct DepreciableAssetTests {

    @Test("plain values give the same figures as a stored asset")
    @MainActor
    func sameAsStored() throws {
        let stored = makeAsset(price: 9_500, rate: 30, purchased: zurichDate(2026, 6, 4), assetClass: .camera,
                               disposed: (zurichDate(2029, 3, 1), .privateWithdrawal, 2_000))
        stored.firstYearRule = FirstYearDepreciationRule.proRataMonths.rawValue
        let preview = DepreciableAsset(
            id: try #require(stored.id?.uuidString), name: "Asset", purchaseDate: zurichDate(2026, 6, 4),
            purchasePrice: 9_500, depreciationRate: 30, assetClass: .camera,
            disposalDate: zurichDate(2029, 3, 1), disposalKind: .privateWithdrawal, disposalProceeds: 2_000,
            rule: .proRataMonths
        )
        #expect(preview == stored.depreciable())
        #expect(preview.schedule(years: 2025...2030) == (2025...2030).compactMap { stored.scheduleRow(forYear: $0) })
        #expect(preview.schedule(years: 2025...2030).map(\.year) == [2026, 2027, 2028, 2029])
        #expect(preview.bookValueAtDisposal() == stored.bookValueAtDisposal())
        #expect(preview.disposalGainOrLoss(forYear: 2029) == stored.disposalGainOrLoss(forYear: 2029))
    }

    @Test("a half-entered asset yields no rows rather than failing")
    func incomplete() {
        let blank = DepreciableAsset(purchaseDate: nil, purchasePrice: 0, depreciationRate: 40, rule: .fullYear)
        #expect(blank.scheduleRow(forYear: 2026) == nil)
        #expect(blank.bookValue(atEndOfYear: 2026) == 0)
        #expect(blank.effectiveClass == .it)
        #expect(blank.isClassInferred)
    }
}
