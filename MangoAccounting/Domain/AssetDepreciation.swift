// AssetDepreciation.swift
//
// Depreciation, book values and the per-year row of the depreciation schedule
// (Abschreibungstabelle) for one asset.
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
    let id: String
    let year: Int
    let name: String
    /// Short German class name (`AssetClass.germanLabel`).
    let classLabelGerman: String
    /// The ESTV Merkblatt A category the rate refers to.
    let estvCategoryGerman: String
    let purchaseDate: Date
    let cost: Double
    let isLinear: Bool
    let ratePercent: Double
    /// "degressiv 40 %" / "linear 20 %".
    let methodText: String
    /// Book value on 1 January (0 in the year of purchase).
    let opening: Double
    /// Cost added this year (the purchase price in the year of purchase).
    let addition: Double
    /// Book value removed by a disposal this year.
    let disposal: Double
    let depreciation: Double
    /// Book value on 31 December (0 from the year of disposal on).
    let closing: Double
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

extension AssetItem {

    /// Residual value a declining-balance schedule stops at while the asset is
    /// owned (Erinnerungswert).
    ///
    /// Declining-balance depreciation never mathematically reaches zero, so
    /// leaving CHF 1 on the books is the usual convention. Linear depreciation
    /// does reach zero and is not floored.
    static let degressiveResidual: Double = 1.0

    /// ESTV flat private share for vehicles: 0.9 % of the purchase price per
    /// month, at least CHF 150 per month (ESTV Merkblatt N1/2007, Ziff. 5,
    /// as amended for tax periods from 2022).
    static let vehiclePrivateShareMonthlyRate = 0.009
    static let vehiclePrivateShareMonthlyMinimum = 150.0

    // MARK: - Classification

    /// The stored class, or for assets recorded before 2.0 the class inferred
    /// from their rate.
    var effectiveClass: AssetClass {
        if let raw = assetClass, let stored = AssetClass(rawValue: raw) { return stored }
        return AssetClass.inferLegacy(rate: depreciationRate, isLinear: isLinear)
    }

    var disposal: AssetDisposalKind? {
        disposalKind.flatMap(AssetDisposalKind.init(rawValue:))
    }

    /// Fiscal year of purchase.
    var purchaseYear: Int? {
        purchaseDate.map(FiscalCalendar.year(of:))
    }

    /// Fiscal year the asset left the business; never before the purchase year.
    var disposalYear: Int? {
        guard let disposalDate else { return nil }
        let year = FiscalCalendar.year(of: disposalDate)
        return max(year, purchaseYear ?? year)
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
    private func chargeFraction(forYear year: Int, rule: FirstYearDepreciationRule) -> Double {
        guard let purchaseDate, let firstYear = purchaseYear, year >= firstYear else { return 0 }

        if let disposalYear, let disposalDate {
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
    private func rawBookValue(throughYear year: Int, rule: FirstYearDepreciationRule) -> Double {
        guard purchasePrice > 0, let firstYear = purchaseYear else { return 0 }
        guard year >= firstYear else { return purchasePrice }

        let rate = clampedRate
        guard rate > 0 else { return purchasePrice }

        let lastChargedYear = min(year, disposalYear ?? year)
        let firstFraction = chargeFraction(forYear: firstYear, rule: rule)

        if isLinear {
            var units = 0.0
            if lastChargedYear >= firstYear {
                units = firstFraction
                let fullYears = max(0, min(lastChargedYear, (disposalYear ?? Int.max) - 1) - firstYear)
                units += Double(fullYears)
                if let disposalYear, disposalYear <= year, disposalYear > firstYear {
                    units += chargeFraction(forYear: disposalYear, rule: rule)
                }
            }
            return max(0, purchasePrice * (1 - rate * units))
        }

        var factor = 1 - rate * firstFraction
        let fullYears = max(0, min(lastChargedYear, (disposalYear ?? Int.max) - 1) - firstYear)
        factor *= pow(1 - rate, Double(fullYears))
        if let disposalYear, disposalYear <= year, disposalYear > firstYear {
            factor *= 1 - rate * chargeFraction(forYear: disposalYear, rule: rule)
        }
        let floor = min(Self.degressiveResidual, purchasePrice)
        return max(floor, purchasePrice * factor)
    }

    // MARK: - Figures per year

    /// Book value on 31 December; 0 before the purchase and from the year of
    /// disposal on.
    func bookValue(atEndOfYear year: Int, rule: FirstYearDepreciationRule) -> Double {
        guard purchasePrice > 0, let firstYear = purchaseYear, year >= firstYear else { return 0 }
        if isDisposed(byEndOf: year) { return 0 }
        return Money.roundToCents(rawBookValue(throughYear: year, rule: rule))
    }

    /// Book value on 1 January: 0 in the year of purchase (the asset arrives
    /// during the year as an addition) and after the year of disposal.
    func openingBookValue(forYear year: Int, rule: FirstYearDepreciationRule) -> Double {
        guard let firstYear = purchaseYear, year > firstYear else { return 0 }
        return bookValue(atEndOfYear: year - 1, rule: rule)
    }

    /// Book value on the day of disposal, or nil when the asset is still owned.
    func bookValueAtDisposal(rule: FirstYearDepreciationRule) -> Double? {
        guard let disposalYear, purchaseYear != nil else { return nil }
        guard purchasePrice > 0 else { return 0 }
        return Money.roundToCents(rawBookValue(throughYear: disposalYear, rule: rule))
    }

    /// The year's depreciation charge — the same figure as the schedule row.
    func depreciation(forYear year: Int, rule: FirstYearDepreciationRule) -> Double {
        scheduleRow(forYear: year, rule: rule)?.depreciation ?? 0
    }

    /// Proceeds (or market value) minus book value at disposal, in the year of
    /// disposal; 0 in every other year. Positive is a gain.
    func disposalGainOrLoss(forYear year: Int, rule: FirstYearDepreciationRule) -> Double {
        guard year == disposalYear, let atDisposal = bookValueAtDisposal(rule: rule) else { return 0 }
        return Money.roundToCents(disposalProceeds - atDisposal)
    }

    /// Flat private share of a business vehicle's costs for `year`: the months
    /// in business use (purchase month counts, months after the disposal month
    /// do not) × max(0.9 % of the purchase price, CHF 150). 0 unless the asset
    /// is a vehicle with the flat rate switched on.
    ///
    /// The ESTV base is the purchase price excluding VAT; the stored purchase
    /// price is used as entered.
    func vehiclePrivateShare(forYear year: Int) -> Double {
        guard privateUseFlatRate, effectiveClass == .vehicle,
              purchasePrice > 0, let purchaseDate, let firstYear = purchaseYear,
              year >= firstYear
        else { return 0 }

        let startMonth = year == firstYear ? Self.month(of: purchaseDate) : 1
        var endMonth = 12
        if let disposalYear, let disposalDate {
            if year > disposalYear { return 0 }
            if year == disposalYear { endMonth = Self.month(of: disposalDate) }
        }
        let months = max(0, endMonth - startMonth + 1)
        let monthly = max(purchasePrice * Self.vehiclePrivateShareMonthlyRate,
                          Self.vehiclePrivateShareMonthlyMinimum)
        return Money.roundToCents(Double(months) * monthly)
    }

    // MARK: - Schedule row

    /// The asset's row in the schedule of `year`, or nil when it did not exist
    /// in that year (bought later, or disposed of in an earlier year).
    func scheduleRow(forYear year: Int, rule: FirstYearDepreciationRule) -> AssetScheduleRow? {
        guard purchasePrice > 0, let purchaseDate, let firstYear = purchaseYear,
              year >= firstYear
        else { return nil }
        if let disposalYear, year > disposalYear { return nil }

        let isDisposalYear = year == disposalYear
        let opening = openingBookValue(forYear: year, rule: rule)
        let addition = year == firstYear ? Money.roundToCents(purchasePrice) : 0
        let disposed = isDisposalYear ? (bookValueAtDisposal(rule: rule) ?? 0) : 0
        let closing = bookValue(atEndOfYear: year, rule: rule)
        let depreciation = Money.roundToCents(opening + addition - disposed - closing)

        let assetClass = effectiveClass
        let methodText = "\(isLinear ? "linear" : "degressiv") \(SwissFormat.percent(depreciationRate))"

        var proceeds: Double?
        var gainOrLoss: Double?
        var note: String?
        if isDisposalYear, let disposalDate {
            proceeds = Money.roundToCents(disposalProceeds)
            gainOrLoss = disposalGainOrLoss(forYear: year, rule: rule)
            note = Self.germanDisposalNote(
                kind: disposal, date: disposalDate, proceeds: disposalProceeds
            )
        }

        return AssetScheduleRow(
            id: id?.uuidString ?? objectID.uriRepresentation().absoluteString,
            year: year,
            name: name ?? "",
            classLabelGerman: assetClass.germanLabel,
            estvCategoryGerman: assetClass.estvCategoryGerman,
            purchaseDate: purchaseDate,
            cost: Money.roundToCents(purchasePrice),
            isLinear: isLinear,
            ratePercent: depreciationRate,
            methodText: methodText,
            opening: opening,
            addition: addition,
            disposal: disposed,
            depreciation: depreciation,
            closing: closing,
            disposalDate: isDisposalYear ? disposalDate : nil,
            disposalKind: isDisposalYear ? disposal : nil,
            disposalProceeds: proceeds,
            gainOrLoss: gainOrLoss,
            disposalNote: note,
            vehiclePrivateShare: vehiclePrivateShare(forYear: year),
            exceedsNormalRate: assetClass.exceedsNormalRate(depreciationRate, isLinear: isLinear)
        )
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

    // MARK: - Default rule

    /// This year's charge under the rule chosen in Settings.
    func depreciation(forYear targetYear: Int) -> Double {
        depreciation(forYear: targetYear, rule: .current)
    }

    /// Book value on 31 December under the rule chosen in Settings.
    func bookValue(atEndOfYear targetYear: Int) -> Double {
        bookValue(atEndOfYear: targetYear, rule: .current)
    }
}
