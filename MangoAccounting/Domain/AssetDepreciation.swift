// AssetDepreciation.swift
//
// Depreciation, book values and the per-year row of the depreciation schedule
// (Abschreibungstabelle) for one asset.
//
// The figures are computed by `DepreciableAsset`, a plain value, so an asset
// that is still being edited can be previewed without Core Data; `AssetItem`
// hands its stored values to it.
//
// Every value is computed in closed form from the purchase price and rounded
// once; the yearly charge is then the drop in rounded book value. That keeps
// the schedule identity  opening + addition − disposal − depreciation = closing
// exact to the rappen, and makes the charges of all years add up to the cost
// minus the remaining book value.

import CoreData
import Foundation

/// One asset's line in the depreciation schedule of one fiscal year.
struct AssetScheduleRow: Identifiable, Hashable {
    /// Unique per asset *and* year ("<asset id>#2026"), so a list that shows
    /// several years of one asset has distinct identities.
    let id: String
    /// The asset the row belongs to.
    let assetID: String
    let year: Int
    let name: String
    /// The class the figures use (`DepreciableAsset.effectiveClass`).
    let assetClass: AssetClass
    /// Short German class name (`AssetClass.germanLabel`).
    let classLabelGerman: String
    /// The ESTV Merkblatt A category the rate refers to.
    let estvCategoryGerman: String
    /// True when the asset has no stored class and the class above was
    /// inferred from its rate (assets recorded before 2.0). A 40 % vehicle
    /// then reads as IT, so the printed class is a guess.
    let classIsInferred: Bool
    let purchaseDate: Date
    let cost: Double
    let isLinear: Bool
    let ratePercent: Double
    /// "degressiv 40 %" / "linear 20 %".
    let methodText: String
    /// How the year of purchase and the year of disposal are charged for this
    /// asset.
    let firstYearRule: FirstYearDepreciationRule
    /// Book value on 1 January (0 in the year of purchase).
    let opening: Double
    /// Cost added this year (the purchase price in the year of purchase).
    let addition: Double
    /// Book value removed by a disposal this year.
    let disposal: Double
    let depreciation: Double
    /// Book value on 31 December (0 from the year of disposal on).
    let closing: Double
    /// The disposal date the figures use (see
    /// `DepreciableAsset.effectiveDisposalDate`), in the year of disposal only.
    let disposalDate: Date?
    let disposalKind: AssetDisposalKind?
    /// Sale price or market value, in the year of disposal only.
    let disposalProceeds: Double?
    /// Proceeds minus book value at disposal, in the year of disposal only.
    let gainOrLoss: Double?
    /// German note for the year of disposal, e.g. "Verkauf am 15.06.2026 für CHF 3’000.00".
    let disposalNote: String?
    /// Flat private share of vehicle costs this year (0 when not applicable).
    let vehiclePrivateShare: Double
    /// The price excluding VAT the share is taken from; nil when there is no
    /// share this year.
    let vehiclePrivateShareBase: Double?
    /// Whether the rate is above the class's ESTV Normalsatz.
    let exceedsNormalRate: Bool

    /// opening + addition − disposal − depreciation = closing, to the rappen.
    var identityHolds: Bool {
        Money.roundToCents(opening + addition - disposal - depreciation) == Money.roundToCents(closing)
    }
}

/// Column totals of a depreciation schedule.
struct AssetScheduleTotals: Hashable {
    var opening: Double
    var addition: Double
    var disposal: Double
    var depreciation: Double
    var closing: Double

    init(rows: [AssetScheduleRow]) {
        opening = Money.sumOfRounded(rows.map(\.opening))
        addition = Money.sumOfRounded(rows.map(\.addition))
        disposal = Money.sumOfRounded(rows.map(\.disposal))
        depreciation = Money.sumOfRounded(rows.map(\.depreciation))
        closing = Money.sumOfRounded(rows.map(\.closing))
    }
}

/// Everything the depreciation of one asset depends on, as plain values.
///
/// Use it directly for an asset that is not saved yet (an editor's live
/// preview), or get it from a stored asset with `AssetItem.depreciable()`.
struct DepreciableAsset: Hashable {

    /// Residual value a declining-balance schedule stops at while the asset is
    /// owned (Erinnerungswert).
    ///
    /// Declining-balance depreciation never mathematically reaches zero, so
    /// leaving CHF 1 on the books is the usual convention. Linear depreciation
    /// does reach zero and is not floored.
    static let degressiveResidual: Double = 1.0

    /// The base of the flat private share: the purchase price excluding VAT.
    /// A price that includes VAT is divided by 1 + the normal VAT rate in
    /// force on the purchase date (`VATRates`) and rounded to the rappen; a
    /// price without VAT is used as it is.
    static func vehiclePrivateShareBase(price: Double, includesVAT: Bool, purchaseDate: Date) -> Double {
        guard includesVAT else { return Money.roundToCents(price) }
        let rate = VATRates.rate(.normal, on: purchaseDate)
        return Money.roundToCents(price / (1 + rate / 100))
    }

    /// Identity used for schedule rows; the asset's UUID for a stored asset.
    var id: String
    var name: String
    var purchaseDate: Date?
    /// In CHF.
    var purchasePrice: Double
    /// Percent per year.
    var depreciationRate: Double
    var isLinear: Bool
    /// Nil for an asset recorded before 2.0; the class is then inferred from
    /// the rate.
    var assetClass: AssetClass?
    var disposalDate: Date?
    var disposalKind: AssetDisposalKind?
    /// Sale price, or market value for a transfer into private use, in CHF.
    var disposalProceeds: Double
    /// Vehicles only: deduct the ESTV flat private share.
    var privateUseFlatRate: Bool
    /// Whether `purchasePrice` includes VAT; only the private share's base
    /// depends on it.
    var purchasePriceIncludesVAT: Bool
    /// How the year of purchase and the year of disposal are charged.
    var rule: FirstYearDepreciationRule

    /// `rule` defaults to the one a newly recorded asset gets (the setting).
    init(
        id: String = UUID().uuidString,
        name: String = "",
        purchaseDate: Date?,
        purchasePrice: Double,
        depreciationRate: Double,
        isLinear: Bool = false,
        assetClass: AssetClass? = nil,
        disposalDate: Date? = nil,
        disposalKind: AssetDisposalKind? = nil,
        disposalProceeds: Double = 0,
        privateUseFlatRate: Bool = false,
        purchasePriceIncludesVAT: Bool = false,
        rule: FirstYearDepreciationRule = .current
    ) {
        self.id = id
        self.name = name
        self.purchaseDate = purchaseDate
        self.purchasePrice = purchasePrice
        self.depreciationRate = depreciationRate
        self.isLinear = isLinear
        self.assetClass = assetClass
        self.disposalDate = disposalDate
        self.disposalKind = disposalKind
        self.disposalProceeds = disposalProceeds
        self.privateUseFlatRate = privateUseFlatRate
        self.purchasePriceIncludesVAT = purchasePriceIncludesVAT
        self.rule = rule
    }

    // MARK: - Classification and dates

    /// The stored class, or for assets recorded before 2.0 the class inferred
    /// from their rate.
    var effectiveClass: AssetClass {
        assetClass ?? AssetClass.inferLegacy(rate: depreciationRate, isLinear: isLinear)
    }

    /// Whether `effectiveClass` is a guess from the rate.
    var isClassInferred: Bool { assetClass == nil }

    /// Fiscal year of purchase.
    var purchaseYear: Int? {
        purchaseDate.map(FiscalCalendar.year(of:))
    }

    /// The disposal date the figures use: never before the purchase date. A
    /// disposal entered with an earlier date counts as on the day of purchase
    /// (editors should reject such a date; see `hasDisposalBeforePurchase`).
    var effectiveDisposalDate: Date? {
        guard let disposalDate else { return nil }
        guard let purchaseDate else { return disposalDate }
        return max(disposalDate, purchaseDate)
    }

    /// True when the entered disposal date lies before the purchase date.
    var hasDisposalBeforePurchase: Bool {
        guard let disposalDate, let purchaseDate else { return false }
        return disposalDate < purchaseDate
    }

    /// Fiscal year the asset left the business; never before the purchase year.
    var disposalYear: Int? {
        effectiveDisposalDate.map(FiscalCalendar.year(of:))
    }

    /// Whether the asset had left the business by 31 December of `year`.
    func isDisposed(byEndOf year: Int) -> Bool {
        guard let disposalYear else { return false }
        return disposalYear <= year
    }

    private static func month(of date: Date) -> Int {
        FiscalCalendar.calendar.component(.month, from: date)
    }

    // MARK: - Closed form

    private var clampedRate: Double {
        min(max(depreciationRate / 100.0, 0), 1)
    }

    /// Share of a full annual charge taken in `year`, before any rounding.
    private func chargeFraction(forYear year: Int) -> Double {
        guard let purchaseDate, let firstYear = purchaseYear, year >= firstYear else { return 0 }

        if let disposalYear, let disposalDate = effectiveDisposalDate {
            if year > disposalYear { return 0 }
            if year == disposalYear {
                switch rule {
                case .fullYear:
                    return 0
                case .proRataMonths:
                    let disposalMonth = Self.month(of: disposalDate)
                    if disposalYear == firstYear {
                        return Double(max(0, disposalMonth - Self.month(of: purchaseDate))) / 12.0
                    }
                    return Double(disposalMonth - 1) / 12.0
                }
            }
        }

        if year == firstYear, rule == .proRataMonths {
            return Double(13 - Self.month(of: purchaseDate)) / 12.0
        }
        return 1
    }

    /// Book value after the charges of every year up to and including `year`,
    /// unrounded, as if the asset were still owned at the end of `year` (in
    /// the disposal year this is the value at disposal).
    private func rawBookValue(throughYear year: Int) -> Double {
        guard purchasePrice > 0, let firstYear = purchaseYear else { return 0 }
        guard year >= firstYear else { return purchasePrice }

        let rate = clampedRate
        guard rate > 0 else { return purchasePrice }

        let lastChargedYear = min(year, disposalYear ?? year)
        let firstFraction = chargeFraction(forYear: firstYear)

        if isLinear {
            var units = 0.0
            if lastChargedYear >= firstYear {
                units = firstFraction
                let fullYears = max(0, min(lastChargedYear, (disposalYear ?? Int.max) - 1) - firstYear)
                units += Double(fullYears)
                if let disposalYear, disposalYear <= year, disposalYear > firstYear {
                    units += chargeFraction(forYear: disposalYear)
                }
            }
            return max(0, purchasePrice * (1 - rate * units))
        }

        var factor = 1 - rate * firstFraction
        let fullYears = max(0, min(lastChargedYear, (disposalYear ?? Int.max) - 1) - firstYear)
        factor *= pow(1 - rate, Double(fullYears))
        if let disposalYear, disposalYear <= year, disposalYear > firstYear {
            factor *= 1 - rate * chargeFraction(forYear: disposalYear)
        }
        let floor = min(Self.degressiveResidual, purchasePrice)
        return max(floor, purchasePrice * factor)
    }

    // MARK: - Figures per year

    /// Book value on 31 December; 0 before the purchase and from the year of
    /// disposal on.
    func bookValue(atEndOfYear year: Int) -> Double {
        guard purchasePrice > 0, let firstYear = purchaseYear, year >= firstYear else { return 0 }
        if isDisposed(byEndOf: year) { return 0 }
        return Money.roundToCents(rawBookValue(throughYear: year))
    }

    /// Book value on 1 January: 0 in the year of purchase (the asset arrives
    /// during the year as an addition) and after the year of disposal.
    func openingBookValue(forYear year: Int) -> Double {
        guard let firstYear = purchaseYear, year > firstYear else { return 0 }
        return bookValue(atEndOfYear: year - 1)
    }

    /// Book value on the day of disposal, or nil when the asset is still owned.
    func bookValueAtDisposal() -> Double? {
        guard let disposalYear, purchaseYear != nil else { return nil }
        guard purchasePrice > 0 else { return 0 }
        return Money.roundToCents(rawBookValue(throughYear: disposalYear))
    }

    /// The year's depreciation charge — the same figure as the schedule row.
    func depreciation(forYear year: Int) -> Double {
        scheduleRow(forYear: year)?.depreciation ?? 0
    }

    /// Proceeds (or market value) minus book value at disposal, in the year of
    /// disposal; 0 in every other year. Positive is a gain.
    func disposalGainOrLoss(forYear year: Int) -> Double {
        guard year == disposalYear, let atDisposal = bookValueAtDisposal() else { return 0 }
        return Money.roundToCents(disposalProceeds - atDisposal)
    }

    /// The base of the flat private share: the purchase price, less the VAT
    /// when `purchasePriceIncludesVAT` is set (see the static
    /// `vehiclePrivateShareBase(price:includesVAT:purchaseDate:)`).
    var vehiclePrivateShareBase: Double {
        guard let purchaseDate else { return Money.roundToCents(purchasePrice) }
        return Self.vehiclePrivateShareBase(
            price: purchasePrice, includesVAT: purchasePriceIncludesVAT, purchaseDate: purchaseDate)
    }

    /// Flat private share of a business vehicle's costs for `year`: for each
    /// month in business use (the purchase month counts, months after the
    /// disposal month do not) the ESTV rate of that month times
    /// `vehiclePrivateShareBase`, at least the month's minimum
    /// (`VehiclePrivateShareRates`: 0.8 % until December 2021, 0.9 % from
    /// January 2022, at least CHF 150). 0 unless the asset is a vehicle with
    /// the flat rate switched on.
    func vehiclePrivateShare(forYear year: Int) -> Double {
        guard privateUseFlatRate, effectiveClass == .vehicle,
              purchasePrice > 0, let purchaseDate, let firstYear = purchaseYear,
              year >= firstYear
        else { return 0 }

        let startMonth = year == firstYear ? Self.month(of: purchaseDate) : 1
        var endMonth = 12
        if let disposalYear, let disposalDate = effectiveDisposalDate {
            if year > disposalYear { return 0 }
            if year == disposalYear { endMonth = Self.month(of: disposalDate) }
        }
        return VehiclePrivateShareRates.share(
            base: vehiclePrivateShareBase,
            from: .init(year: year, month: startMonth),
            through: .init(year: year, month: endMonth)
        )
    }

    /// The months the asset is in business use: from the purchase month to
    /// the disposal month, or to the month of `now` while it is still in use
    /// (at least the purchase month). Nil without a purchase date.
    func monthsInUse(asOf now: Date) -> ClosedRange<VehiclePrivateShareRates.Month>? {
        guard let purchaseDate else { return nil }
        let first = VehiclePrivateShareRates.Month(purchaseDate)
        let last = VehiclePrivateShareRates.Month(effectiveDisposalDate ?? now)
        return first...max(first, last)
    }

    // MARK: - Schedule row

    /// The asset's row in the schedule of `year`, or nil when it did not exist
    /// in that year (bought later, or disposed of in an earlier year).
    func scheduleRow(forYear year: Int) -> AssetScheduleRow? {
        guard purchasePrice > 0, let purchaseDate, let firstYear = purchaseYear,
              year >= firstYear
        else { return nil }
        if let disposalYear, year > disposalYear { return nil }

        let isDisposalYear = year == disposalYear
        let opening = openingBookValue(forYear: year)
        let addition = year == firstYear ? Money.roundToCents(purchasePrice) : 0
        let disposed = isDisposalYear ? (bookValueAtDisposal() ?? 0) : 0
        let closing = bookValue(atEndOfYear: year)
        let depreciation = Money.roundToCents(opening + addition - disposed - closing)

        let assetClass = effectiveClass
        let methodText = "\(isLinear ? "linear" : "degressiv") \(SwissFormat.percent(depreciationRate))"

        var proceeds: Double?
        var gainOrLoss: Double?
        var note: String?
        let disposedOn = isDisposalYear ? effectiveDisposalDate : nil
        let privateShare = vehiclePrivateShare(forYear: year)
        if let disposedOn {
            proceeds = Money.roundToCents(disposalProceeds)
            gainOrLoss = disposalGainOrLoss(forYear: year)
            note = Self.germanDisposalNote(kind: disposalKind, date: disposedOn, proceeds: disposalProceeds)
        }

        return AssetScheduleRow(
            id: "\(id)#\(year)",
            assetID: id,
            year: year,
            name: name,
            assetClass: assetClass,
            classLabelGerman: assetClass.germanLabel,
            estvCategoryGerman: assetClass.estvCategoryGerman,
            classIsInferred: isClassInferred,
            purchaseDate: purchaseDate,
            cost: Money.roundToCents(purchasePrice),
            isLinear: isLinear,
            ratePercent: depreciationRate,
            methodText: methodText,
            firstYearRule: rule,
            opening: opening,
            addition: addition,
            disposal: disposed,
            depreciation: depreciation,
            closing: closing,
            disposalDate: disposedOn,
            disposalKind: isDisposalYear ? disposalKind : nil,
            disposalProceeds: proceeds,
            gainOrLoss: gainOrLoss,
            disposalNote: note,
            vehiclePrivateShare: privateShare,
            vehiclePrivateShareBase: privateShare > 0 ? vehiclePrivateShareBase : nil,
            exceedsNormalRate: assetClass.exceedsNormalRate(depreciationRate, isLinear: isLinear)
        )
    }

    /// The rows of the years `years` in which the asset existed.
    func schedule(years: ClosedRange<Int>) -> [AssetScheduleRow] {
        years.compactMap(scheduleRow(forYear:))
    }

    static func germanDisposalNote(kind: AssetDisposalKind?, date: Date, proceeds: Double) -> String {
        let day = SwissFormat.date(date)
        switch kind {
        case .sale:
            return "Verkauf am \(day) für \(SwissFormat.chf(proceeds))"
        case .privateWithdrawal:
            return "Privatentnahme am \(day) zum Verkehrswert von \(SwissFormat.chf(proceeds))"
        case .scrapped:
            return proceeds > 0
                ? "Entsorgt am \(day), Erlös \(SwissFormat.chf(proceeds))"
                : "Entsorgt am \(day)"
        case .none:
            return "Abgang am \(day)"
        }
    }
}

extension AssetItem {

    // MARK: - Stored values

    /// The stored class, or for assets recorded before 2.0 the class inferred
    /// from their rate.
    var effectiveClass: AssetClass {
        depreciable().effectiveClass
    }

    /// Whether a class is stored. False for assets recorded before 2.0, whose
    /// `effectiveClass` is only a guess from the rate.
    var hasStoredClass: Bool {
        assetClass.flatMap(AssetClass.init(rawValue:)) != nil
    }

    var disposal: AssetDisposalKind? {
        disposalKind.flatMap(AssetDisposalKind.init(rawValue:))
    }

    /// The first-year rule this asset is depreciated under: the one stored
    /// when it was recorded, or the full-year rule for an asset recorded
    /// before 2.0 (the only rule earlier versions had). Changing the setting
    /// does not change it, so filed years keep their figures.
    var depreciationRule: FirstYearDepreciationRule {
        get { firstYearRule.flatMap(FirstYearDepreciationRule.init(rawValue:)) ?? .fullYear }
        set { firstYearRule = newValue.rawValue }
    }

    /// The asset's values for the depreciation figures, under its own rule
    /// unless `rule` is given (for a what-if comparison).
    func depreciable(rule: FirstYearDepreciationRule? = nil) -> DepreciableAsset {
        DepreciableAsset(
            id: id?.uuidString ?? objectID.uriRepresentation().absoluteString,
            name: name ?? "",
            purchaseDate: purchaseDate,
            purchasePrice: purchasePrice,
            depreciationRate: depreciationRate,
            isLinear: isLinear,
            assetClass: assetClass.flatMap(AssetClass.init(rawValue:)),
            disposalDate: disposalDate,
            disposalKind: disposal,
            disposalProceeds: disposalProceeds,
            privateUseFlatRate: privateUseFlatRate,
            purchasePriceIncludesVAT: purchasePriceIncludesVAT,
            rule: rule ?? depreciationRule
        )
    }

    /// Fiscal year of purchase.
    var purchaseYear: Int? {
        purchaseDate.map(FiscalCalendar.year(of:))
    }

    /// Fiscal year the asset left the business; never before the purchase year.
    var disposalYear: Int? {
        depreciable().disposalYear
    }

    /// Whether the asset had left the business by 31 December of `year`.
    func isDisposed(byEndOf year: Int) -> Bool {
        depreciable().isDisposed(byEndOf: year)
    }

    // MARK: - Figures under the asset's own rule

    /// This year's charge under the asset's own first-year rule.
    func depreciation(forYear year: Int) -> Double {
        depreciable().depreciation(forYear: year)
    }

    /// Book value on 31 December under the asset's own first-year rule.
    func bookValue(atEndOfYear year: Int) -> Double {
        depreciable().bookValue(atEndOfYear: year)
    }

    func openingBookValue(forYear year: Int) -> Double {
        depreciable().openingBookValue(forYear: year)
    }

    func bookValueAtDisposal() -> Double? {
        depreciable().bookValueAtDisposal()
    }

    func disposalGainOrLoss(forYear year: Int) -> Double {
        depreciable().disposalGainOrLoss(forYear: year)
    }

    func scheduleRow(forYear year: Int) -> AssetScheduleRow? {
        depreciable().scheduleRow(forYear: year)
    }

    /// Flat private share of a business vehicle's costs for `year` (see
    /// `DepreciableAsset.vehiclePrivateShare(forYear:)`).
    func vehiclePrivateShare(forYear year: Int) -> Double {
        depreciable().vehiclePrivateShare(forYear: year)
    }

    // MARK: - Figures under a given rule (what-if)

    func bookValue(atEndOfYear year: Int, rule: FirstYearDepreciationRule) -> Double {
        depreciable(rule: rule).bookValue(atEndOfYear: year)
    }

    func openingBookValue(forYear year: Int, rule: FirstYearDepreciationRule) -> Double {
        depreciable(rule: rule).openingBookValue(forYear: year)
    }

    func bookValueAtDisposal(rule: FirstYearDepreciationRule) -> Double? {
        depreciable(rule: rule).bookValueAtDisposal()
    }

    func depreciation(forYear year: Int, rule: FirstYearDepreciationRule) -> Double {
        depreciable(rule: rule).depreciation(forYear: year)
    }

    func disposalGainOrLoss(forYear year: Int, rule: FirstYearDepreciationRule) -> Double {
        depreciable(rule: rule).disposalGainOrLoss(forYear: year)
    }

    func scheduleRow(forYear year: Int, rule: FirstYearDepreciationRule) -> AssetScheduleRow? {
        depreciable(rule: rule).scheduleRow(forYear: year)
    }
}
