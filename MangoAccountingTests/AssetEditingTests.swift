//
//  AssetEditingTests.swift
//  MangoAccountingTests
//
//  The asset editor's draft, the years a change touches, the preview range,
//  the delete notice and the list model. Figures are worked out by hand in the
//  comments (full-year rule: 40 % declining on CHF 10 000 bought in 2024 gives
//  book values 6 000, 3 600, 2 160 at the ends of 2024, 2025, 2026).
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
    components.hour = 12
    return FiscalCalendar.calendar.date(from: components)!
}

private func laptop(
    id: String = "a", price: Double = 10_000, rate: Double = 40, bought: Date = day(2024, 3, 10),
    assetClass: AssetClass? = .it, rule: FirstYearDepreciationRule = .fullYear,
    disposal: (Date, AssetDisposalKind, Double)? = nil
) -> DepreciableAsset {
    DepreciableAsset(
        id: id, name: "Laptop \(id)", purchaseDate: bought, purchasePrice: price, depreciationRate: rate,
        assetClass: assetClass, disposalDate: disposal?.0, disposalKind: disposal?.1,
        disposalProceeds: disposal?.2 ?? 0, rule: rule
    )
}

/// Stored assets for the apply/init tests, on one in-memory stack.
@MainActor
private enum Store {
    static let persistence = PersistenceController(inMemory: true)

    static func asset(
        rate: Double, linear: Bool = false, assetClass: AssetClass? = nil, price: Double = 2_000,
        original: Double? = nil, currency: String = "CHF", rule: FirstYearDepreciationRule? = nil
    ) -> AssetItem {
        let item = NSEntityDescription.insertNewObject(
            forEntityName: "AssetItem", into: persistence.container.viewContext
        ) as! AssetItem
        item.id = UUID()
        item.name = "Camera"
        item.purchasePrice = price
        item.originalPrice = original ?? price
        item.currencyCode = currency
        item.depreciationRate = rate
        item.isLinear = linear
        item.assetClass = assetClass?.rawValue
        item.purchaseDate = day(2024, 5, 1)
        item.firstYearRule = rule?.rawValue
        return item
    }
}

@Suite("Asset draft")
@MainActor
struct AssetDraftTests {

    @Test func newDraftStartsAsItAtItsNormalRate() {
        let draft = AssetDraft(today: day(2026, 4, 1), rule: .proRataMonths)
        #expect(draft.assetClass == .it)
        #expect(draft.rate == 40)
        #expect(draft.rule == .proRataMonths)
        #expect(draft.originalRule == nil)
        #expect(!draft.ruleChanged)
    }

    @Test func selectingAClassSetsItsNormalRateForTheMethod() {
        var draft = AssetDraft()
        draft.selectClass(.furniture)
        #expect(draft.rate == 25)
        draft.setLinear(true)
        draft.selectClass(.camera)
        #expect(draft.rate == 15)
    }

    @Test func selectingCustomKeepsTheRateAndLeavingVehiclesClearsPrivateUse() {
        var draft = AssetDraft()
        draft.selectClass(.vehicle)
        draft.privateUseFlatRate = true
        draft.rate = 33
        draft.selectClass(.custom)
        #expect(draft.rate == 33)
        #expect(!draft.privateUseFlatRate)
    }

    @Test func switchingMethodMovesTheNormalRateBetweenHalves() {
        var draft = AssetDraft()
        draft.selectClass(.camera)
        draft.setLinear(true)
        #expect(draft.rate == 15)
        draft.setLinear(false)
        #expect(draft.rate == 30)
    }

    @Test func aRateOffTheNormalsatzIsHalvedAndDoubledAndCustomIsKept() {
        var draft = AssetDraft()
        draft.rate = 35
        draft.setLinear(true)
        #expect(draft.rate == 17.5)
        draft.setLinear(false)
        #expect(draft.rate == 35)

        var custom = AssetDraft()
        custom.selectClass(.custom)
        custom.rate = 12
        custom.setLinear(true)
        #expect(custom.rate == 12)
    }

    @Test func exceedingTheNormalsatzIsFlaggedButNotForCustom() {
        var draft = AssetDraft()
        draft.rate = 50
        #expect(draft.exceedsNormalRate)
        draft.rate = 40
        #expect(!draft.exceedsNormalRate)
        draft.selectClass(.custom)
        draft.rate = 90
        #expect(!draft.exceedsNormalRate)
    }

    @Test func issuesNameTheMissingAndWrongFields() {
        var draft = AssetDraft()
        draft.rate = nil
        #expect(draft.issues == [.nameMissing, .priceMissing, .rateMissing])
        #expect(!draft.canSave)

        draft.name = "  "
        draft.originalPrice = 500
        draft.rate = 120
        #expect(draft.issues == [.nameMissing, .rateTooHigh])

        draft.name = "Lens"
        draft.rate = 30
        #expect(draft.canSave)

        draft.currency = "USD"
        draft.exchangeRate = 0
        #expect(draft.issues == [.exchangeRateInvalid])
    }

    @Test func disposalIssues() {
        var draft = AssetDraft(today: day(2026, 1, 1))
        draft.name = "Lens"
        draft.originalPrice = 500
        draft.setDisposal(.sale, now: day(2026, 6, 1))
        #expect(draft.issues == [.proceedsMissing])
        draft.disposalProceeds = 100
        #expect(draft.canSave)
        draft.disposalDate = day(2025, 12, 31)
        #expect(draft.issues == [.disposalBeforePurchase])
    }

    @Test func settingADisposalDatesItAfterThePurchaseAndScrappingDefaultsToZero() {
        var draft = AssetDraft(today: day(2026, 3, 1))
        draft.setDisposal(.scrapped, now: day(2020, 1, 1))
        #expect(draft.disposalDate == day(2026, 3, 1))
        #expect(draft.disposalProceeds == 0)
        draft.setDisposal(nil)
        #expect(draft.disposalKind == nil)
        #expect(draft.disposalProceeds == nil)
    }

    @Test func theCHFPriceIsRoundedAndTheStoredOneSurvivesAnUntouchedEdit() {
        // Stored: 1 100 USD = CHF 1 000.03. 1 100 x 0.9093 = 1 000.23.
        let stored = Store.asset(rate: 40, assetClass: .it, price: 1_000.03, original: 1_100, currency: "USD")
        var draft = AssetDraft(asset: stored)
        #expect(draft.priceCHF == 1_000.03)

        draft.exchangeRate = 0.9093
        #expect(draft.priceCHF == 1_000.23)
        draft.originalPrice = 1_000
        draft.exchangeRate = 0.91
        #expect(draft.priceCHF == 910)
    }

    @Test func aLegacyAssetKeepsItsRateAndGetsItsClassAndRuleStoredExplicitly() {
        let legacy = Store.asset(rate: 30, assetClass: nil)
        #expect(!legacy.hasStoredClass)
        let draft = AssetDraft(asset: legacy)
        #expect(draft.assetClass == .camera)
        #expect(draft.classNeedsConfirmation)
        #expect(draft.rate == 30)
        #expect(!draft.isLinear)

        draft.apply(to: legacy)
        #expect(legacy.assetClass == AssetClass.camera.rawValue)
        #expect(legacy.hasStoredClass)
        #expect(legacy.depreciationRate == 30)
        #expect(legacy.isLinear == false)
        #expect(legacy.purchasePrice == 2_000)
        #expect(legacy.firstYearRule == FirstYearDepreciationRule.fullYear.rawValue)
    }

    @Test func aStoredAssetKeepsItsOwnRuleAndChangingItIsDetected() {
        let stored = Store.asset(rate: 40, assetClass: .it, rule: .proRataMonths)
        var draft = AssetDraft(asset: stored)
        #expect(draft.rule == .proRataMonths)
        #expect(!draft.classNeedsConfirmation)
        #expect(!draft.ruleChanged)
        draft.rule = .fullYear
        #expect(draft.ruleChanged)
    }

    @Test func applyWritesDisposalAndClearsItOnUndo() {
        let stored = Store.asset(rate: 40, assetClass: .it)
        var draft = AssetDraft(asset: stored)
        draft.setDisposal(.sale, now: day(2025, 2, 1))
        draft.disposalProceeds = 750.456
        draft.apply(to: stored)
        #expect(stored.disposal == .sale)
        #expect(stored.disposalDate == day(2025, 2, 1))
        #expect(stored.disposalProceeds == 750.46)

        var undone = AssetDraft(asset: stored)
        #expect(undone.disposalKind == .sale)
        undone.setDisposal(nil)
        undone.apply(to: stored)
        #expect(stored.disposalKind == nil)
        #expect(stored.disposalDate == nil)
        #expect(stored.disposalProceeds == 0)
    }

    @Test func applyTrimsTextAndDropsPrivateUseForNonVehicles() {
        let stored = Store.asset(rate: 40, assetClass: .it)
        var draft = AssetDraft(asset: stored)
        draft.name = "  Laptop  "
        draft.notes = "  \n"
        draft.privateUseFlatRate = true
        draft.apply(to: stored)
        #expect(stored.name == "Laptop")
        #expect(stored.notes == nil)
        #expect(!stored.privateUseFlatRate)
    }

    @Test func vehiclePrivateShareIsTheLargerOfTheRateAndTheMinimum() {
        var draft = AssetDraft()
        draft.originalPrice = 32_000
        #expect(draft.monthlyVehiclePrivateShare == 288)
        draft.originalPrice = 10_000
        #expect(draft.monthlyVehiclePrivateShare == 150)
        draft.originalPrice = nil
        #expect(draft.monthlyVehiclePrivateShare == nil)
    }

    @Test func theDraftFeedsThePreviewSchedule() {
        var draft = AssetDraft(today: day(2024, 3, 10), rule: .fullYear)
        draft.originalPrice = 10_000
        let rows = draft.depreciable().schedule(years: 2024...2026)
        #expect(rows.map(\.closing) == [6_000, 3_600, 2_160])
        #expect(rows.map(\.depreciation) == [4_000, 2_400, 1_440])
    }
}

@Suite("Asset change impact")
struct AssetChangeImpactTests {

    @Test func aRateChangeTouchesEveryYearFromPurchase() {
        let years = AssetChangeImpact.affectedYears(old: laptop(rate: 40), new: laptop(rate: 30), through: 2026)
        #expect(years == [2024, 2025, 2026])
    }

    @Test func anUnchangedAssetOrANewNameTouchesNothing() {
        var renamed = laptop()
        renamed.name = "Other"
        #expect(AssetChangeImpact.affectedYears(old: laptop(), new: renamed, through: 2026).isEmpty)
    }

    @Test func aDisposalLeavesEarlierYearsAlone() {
        let sold = laptop(disposal: (day(2026, 2, 1), .sale, 1_000))
        let years = AssetChangeImpact.affectedYears(old: laptop(), new: sold, through: 2027)
        #expect(!years.contains(2024))
        #expect(!years.contains(2025))
        #expect(years == [2026, 2027])
    }

    @Test func changingTheFirstYearRuleTouchesThePurchaseYear() {
        let years = AssetChangeImpact.affectedYears(
            old: laptop(rule: .fullYear), new: laptop(rule: .proRataMonths), through: 2026
        )
        #expect(years.contains(2024))
    }

    @Test func aNewOrDeletedAssetTouchesItsWholeLife() {
        #expect(AssetChangeImpact.affectedYears(old: nil, new: laptop(), through: 2025) == [2024, 2025])
        #expect(AssetChangeImpact.affectedYears(old: laptop(), new: nil, through: 2025) == [2024, 2025])
        #expect(AssetChangeImpact.affectedYears(old: nil, new: laptop(bought: day(2030, 1, 1)), through: 2026).isEmpty)
    }

    @Test func movingThePurchaseDateIncludesTheOldYear() {
        let years = AssetChangeImpact.affectedYears(
            old: laptop(bought: day(2024, 3, 10)), new: laptop(bought: day(2025, 3, 10)), through: 2025
        )
        #expect(years == [2024, 2025])
    }
}

@Suite("Asset preview and delete notice")
struct AssetPreviewTests {

    @Test func theRangeStartsAtPurchaseOrLastYear() {
        #expect(AssetPreview.years(purchaseYear: 2026, currentYear: 2026) == 2026...2031)
        #expect(AssetPreview.years(purchaseYear: 2020, currentYear: 2026) == 2025...2030)
        #expect(AssetPreview.years(purchaseYear: 2028, currentYear: 2026) == 2028...2033)
    }

    @Test func theNoticeNamesRetentionAndClosedYears() {
        let notice = AssetDeletionNotice(
            asset: laptop(), isClosed: { $0 == 2025 }, currentYear: 2026, now: day(2026, 11, 22)
        )
        #expect(notice.name == "Laptop a")
        #expect(notice.retainUntilText == "31.12.2034")
        #expect(notice.closedYears == [2025])
    }

    @Test func noRetentionNoticeOnceThePeriodHasPassed() {
        let notice = AssetDeletionNotice(
            asset: laptop(bought: day(2010, 1, 5)), isClosed: { _ in false }, currentYear: 2026,
            now: day(2026, 11, 22)
        )
        #expect(notice.retainUntilText == nil)
        #expect(notice.closedYears.isEmpty)
    }
}

@Suite("Asset list model")
struct AssetListModelTests {

    private let assets = [
        laptop(id: "old", bought: day(2023, 1, 5), disposal: (day(2025, 6, 1), .scrapped, 0)),
        laptop(id: "mid", bought: day(2024, 3, 10)),
        laptop(id: "new", price: 3_000, bought: day(2026, 2, 1)),
    ]

    @Test func sectionsFollowTheSelectedYear() {
        let model = AssetListModel(assets: assets, year: 2026)
        #expect(model.inUse.entries.map(\.id) == ["new", "mid"])
        #expect(model.disposed.entries.map(\.id) == ["old"])

        let earlier = AssetListModel(assets: assets, year: 2024)
        #expect(earlier.inUse.entries.map(\.id) == ["mid", "old"])
        #expect(earlier.disposed.entries.isEmpty)
    }

    @Test func entriesCarryBookValueAndDepreciationOfTheYear() {
        let model = AssetListModel(assets: assets, year: 2026)
        let mid = model.inUse.entries.first { $0.id == "mid" }
        #expect(mid?.bookValue == 2_160)
        #expect(mid?.depreciation == 1_440)
        #expect(mid?.cost == 10_000)
        let new = model.inUse.entries.first { $0.id == "new" }
        #expect(new?.bookValue == 1_800)
        #expect(new?.depreciation == 1_200)
    }

    @Test func totalsAddUpTheRoundedRows() {
        let model = AssetListModel(assets: assets, year: 2026)
        #expect(model.inUse.cost == 13_000)
        #expect(model.inUse.bookValue == 3_960)
        #expect(model.inUse.depreciation == 2_640)
        #expect(model.disposed.bookValue == 0)
    }

    @Test func aDisposedAssetShowsItsGainOrLossOnlyInTheDisposalYear() {
        // 10 000 bought 2023, 40 %: book value 6 000 at the end of 2023,
        // 3 600 at the end of 2024; scrapped in 2025 for 0 -> loss of 3 600.
        let inYear = AssetListModel(assets: assets, year: 2025).disposed.entries.first
        #expect(inYear?.gainOrLoss == -3_600)
        #expect(inYear?.status == .disposed(.scrapped))
        #expect(inYear?.depreciation == 0)
        let later = AssetListModel(assets: assets, year: 2026).disposed.entries.first
        #expect(later?.gainOrLoss == nil)
    }

    @Test func yearsCoverEarliestPurchaseThroughNowNewestFirst() {
        #expect(AssetListModel.availableYears(for: assets, currentYear: 2026) == [2026, 2025, 2024, 2023])
        #expect(AssetListModel.availableYears(for: [], currentYear: 2026) == [2026])
    }

    @Test func anEmptyYearIsEmpty() {
        #expect(AssetListModel(assets: assets, year: 2020).isEmpty)
    }
}
