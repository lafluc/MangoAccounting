// AssetEditing.swift
//
// The logic behind the asset editor and the asset list, kept free of views so
// it can be unit-tested: the editable draft of an asset, its validation, the
// check which fiscal years a change touches, the depreciation preview, the
// list's sections and totals, and the wording of the delete confirmation.

import CoreData
import SwiftUI

// MARK: - Validation

/// Why an asset cannot be saved yet.
enum AssetFormIssue: Hashable {
    case nameMissing
    case priceMissing
    case currencyMissing
    case exchangeRateMissing
    case exchangeRateInvalid
    case rateMissing
    case rateTooHigh
    case disposalBeforePurchase
    case proceedsMissing

    var message: LocalizedStringKey {
        switch self {
        case .nameMissing: return "Enter a name for the asset."
        case .priceMissing: return "Enter the purchase price (more than 0)."
        case .currencyMissing: return "Enter a currency code and confirm it with OK."
        case .exchangeRateMissing: return "Enter the exchange rate."
        case .exchangeRateInvalid: return "The exchange rate must be more than 0."
        case .rateMissing: return "Enter the yearly depreciation rate (more than 0)."
        case .rateTooHigh: return "The yearly rate cannot be above 100 %."
        case .disposalBeforePurchase: return "The disposal date is before the purchase date."
        case .proceedsMissing: return "Enter the sale price or market value."
        }
    }

    /// A field that is simply still empty, as opposed to a wrong value.
    var isMissingInput: Bool {
        switch self {
        case .nameMissing, .priceMissing, .rateMissing, .proceedsMissing, .currencyMissing, .exchangeRateMissing:
            return true
        case .exchangeRateInvalid, .rateTooHigh, .disposalBeforePurchase: return false
        }
    }
}

// MARK: - The draft

/// Everything the asset editor edits, as plain values.
///
/// The form edits a draft and writes it to the managed object only on save, so
/// opening an asset and saving it without touching anything cannot change a
/// stored figure: nothing here recomputes the rate or the CHF price unless the
/// user changed the inputs it depends on.
struct AssetDraft: Equatable {

    /// The money fields as they were stored, to re-save an untouched price.
    struct StoredMoney: Equatable {
        var currency: String
        var original: Double
        var rate: Double
        var chf: Double
    }

    var name = ""
    var notes = ""
    var purchaseDate: Date
    var currency = "CHF"
    var originalPrice: Double?
    /// CHF per unit of `currency`; unused for CHF. Nil while a foreign currency
    /// has no rate yet, so that a forgotten rate is never booked as 1.0.
    var exchangeRate: Double? = 1.0
    var assetClass: AssetClass
    var isLinear = false
    /// Percent per year.
    var rate: Double?
    var rule: FirstYearDepreciationRule
    var privateUseFlatRate = false
    /// Whether the entered price includes VAT; the private share is then taken
    /// from the price less the VAT. Set through `setPriceIncludesVAT(_:)`.
    private(set) var purchasePriceIncludesVAT = false
    /// True once "Price includes VAT" is the user's own choice (set in this
    /// form, or stored with the private share), so that switching the private
    /// share on does not change it.
    private(set) var vatChoiceMade = false
    var disposalKind: AssetDisposalKind?
    var disposalDate: Date
    /// CHF; sale price or market value.
    var disposalProceeds: Double?
    /// True for an asset stored without a class: the class shown is a guess
    /// from the rate until the user confirms or changes it.
    var classNeedsConfirmation = false

    /// The first-year rule the asset had when the editor opened; nil for a new
    /// asset, whose rule is simply chosen.
    let originalRule: FirstYearDepreciationRule?
    private(set) var stored: StoredMoney?

    /// A new asset: IT & Computer at its Normalsatz, the rule from Settings.
    init(today: Date = .now, rule: FirstYearDepreciationRule = AuditTrail.newAssetRule()) {
        purchaseDate = today
        disposalDate = today
        assetClass = .it
        self.rate = AssetClass.it.normalDegressiveRate
        self.rule = rule
        originalRule = nil
    }

    init(asset: AssetItem) {
        let purchase = asset.purchaseDate ?? .now
        let chf = asset.purchasePrice
        let code = (asset.currencyCode?.isEmpty == false ? asset.currencyCode : "CHF") ?? "CHF"
        let original = asset.originalPrice > 0 ? asset.originalPrice : chf
        let impliedRate = original > 0 ? chf / original : 1.0

        name = asset.name ?? ""
        notes = asset.notes ?? ""
        purchaseDate = purchase
        currency = code
        originalPrice = original
        exchangeRate = code == "CHF" ? 1.0 : impliedRate
        stored = StoredMoney(currency: code, original: original, rate: code == "CHF" ? 1.0 : impliedRate, chf: chf)
        assetClass = asset.effectiveClass
        classNeedsConfirmation = !asset.hasStoredClass
        isLinear = asset.isLinear
        rate = asset.depreciationRate
        rule = asset.depreciationRule
        originalRule = asset.depreciationRule
        privateUseFlatRate = asset.privateUseFlatRate
        purchasePriceIncludesVAT = asset.purchasePriceIncludesVAT
        vatChoiceMade = asset.privateUseFlatRate
        disposalKind = asset.disposal ?? (asset.disposalDate != nil ? .scrapped : nil)
        disposalDate = asset.disposalDate ?? max(.now, purchase)
        disposalProceeds = asset.disposalDate != nil || asset.disposal != nil ? asset.disposalProceeds : nil
    }

    // MARK: Derived values

    /// The purchase price in CHF: the stored figure while the amount, currency
    /// and rate are as stored, otherwise amount × rate rounded to the rappen.
    var priceCHF: Double? {
        guard let original = originalPrice, original > 0 else { return nil }
        if let stored, stored.currency == currency, stored.original == original,
           currency == "CHF" || stored.rate == exchangeRate {
            return stored.chf
        }
        if currency == "CHF" { return Money.roundToCents(original) }
        guard let exchangeRate else { return nil }
        return Money.roundToCents(original * exchangeRate)
    }

    /// True while the currency is the picker's "Other..." placeholder or empty.
    var currencyIsUnset: Bool { currency.isEmpty || currency == "OTHER" }

    var isForeignCurrency: Bool { currency != "CHF" }

    /// The rate the figures use, with the class's Normalsatz for reference.
    var exceedsNormalRate: Bool {
        guard let rate else { return false }
        return assetClass.exceedsNormalRate(rate, isLinear: isLinear)
    }

    var isVehicle: Bool { assetClass == .vehicle }

    /// The normal VAT rate on the purchase date: the rate taken out of a
    /// price that includes VAT.
    var vatRateOnPurchaseDate: Double { VATRates.rate(.normal, on: purchaseDate) }

    /// The base of the flat private share: the CHF price, less the VAT when
    /// the price includes it.
    var vehiclePrivateShareBase: Double? {
        guard let price = priceCHF else { return nil }
        return DepreciableAsset.vehiclePrivateShareBase(
            price: price, includesVAT: purchasePriceIncludesVAT, purchaseDate: purchaseDate)
    }

    /// The months of business use the private share counts, split where
    /// the ESTV rate changes (`VehiclePrivateShareRates`); oldest first. For a
    /// vehicle still in use they run to the month of `now`.
    func vehiclePrivateSharePeriods(asOf now: Date = .now) -> [VehiclePrivateShareRates.Period] {
        guard let months = depreciable().monthsInUse(asOf: now) else { return [] }
        return VehiclePrivateShareRates.periods(from: months.lowerBound, through: months.upperBound)
    }

    /// The rate the editor states: the one of the latest month of business
    /// use (the disposal month, or the current month while in use).
    func vehiclePrivateShareEntry(asOf now: Date = .now) -> VehiclePrivateShareRates.Entry {
        vehiclePrivateSharePeriods(asOf: now).last?.entry
            ?? VehiclePrivateShareRates.entry(for: .init(purchaseDate))
    }

    /// The monthly flat private share for a vehicle at the entered price, at
    /// the rate of its latest month of business use.
    var monthlyVehiclePrivateShare: Double? {
        let entry = vehiclePrivateShareEntry()
        return vehiclePrivateShareBase.map { Money.roundToCents(entry.monthlyShare(base: $0)) }
    }

    var ruleChanged: Bool {
        guard let originalRule else { return false }
        return rule != originalRule
    }

    /// The figures' inputs; `id` ties the preview rows to the stored asset.
    func depreciable(id: String = "draft") -> DepreciableAsset {
        DepreciableAsset(
            id: id,
            name: name,
            purchaseDate: purchaseDate,
            purchasePrice: priceCHF ?? 0,
            depreciationRate: rate ?? 0,
            isLinear: isLinear,
            assetClass: assetClass,
            disposalDate: disposalKind == nil ? nil : disposalDate,
            disposalKind: disposalKind,
            disposalProceeds: disposalProceeds ?? 0,
            privateUseFlatRate: privateUseFlatRate && isVehicle,
            purchasePriceIncludesVAT: purchasePriceIncludesVAT,
            rule: rule
        )
    }

    /// Blocking problems, in the order the form shows them.
    var issues: [AssetFormIssue] {
        var found: [AssetFormIssue] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { found.append(.nameMissing) }
        if (originalPrice ?? 0) <= 0 { found.append(.priceMissing) }
        if currencyIsUnset {
            found.append(.currencyMissing)
        } else if isForeignCurrency {
            if let exchangeRate {
                if !(exchangeRate > 0) { found.append(.exchangeRateInvalid) }
            } else {
                found.append(.exchangeRateMissing)
            }
        }
        if let rate {
            if rate <= 0 { found.append(.rateMissing) } else if rate > 100 { found.append(.rateTooHigh) }
        } else {
            found.append(.rateMissing)
        }
        if disposalKind != nil {
            // Compare calendar days: a date picker keeps the time of day of the
            // value it edits, which must not decide a same-day disposal.
            let calendar = FiscalCalendar.calendar
            if calendar.startOfDay(for: disposalDate) < calendar.startOfDay(for: purchaseDate) {
                found.append(.disposalBeforePurchase)
            }
            if (disposalKind != .scrapped && disposalProceeds == nil) || (disposalProceeds ?? 0) < 0 {
                found.append(.proceedsMissing)
            }
        }
        return found
    }

    var canSave: Bool { issues.isEmpty }

    // MARK: Changes the form makes

    /// Picking a currency. A rate is kept only where it is known to be right:
    /// 1 for CHF, the stored rate when going back to the stored currency;
    /// every other foreign currency starts without a rate.
    mutating func setCurrency(_ code: String) {
        guard code != currency else { return }
        currency = code
        if code == "CHF" {
            exchangeRate = 1.0
        } else if let stored, stored.currency == code {
            exchangeRate = stored.rate
        } else {
            exchangeRate = nil
        }
    }

    /// Picking a class sets its Normalsatz for the current method; a custom
    /// rate keeps whatever is entered.
    mutating func selectClass(_ newClass: AssetClass) {
        assetClass = newClass
        classNeedsConfirmation = false
        if newClass != .custom { rate = newClass.normalRate(isLinear: isLinear) }
        if newClass != .vehicle { privateUseFlatRate = false }
    }

    /// Switching the flat private share on or off. Switched on before
    /// "Price includes VAT" was chosen, the flag starts from the price the
    /// form asks for: without VAT when VAT-registered (the input tax is
    /// recovered), the price paid including VAT when not.
    mutating func setPrivateUse(_ on: Bool, vatRegistered: Bool) {
        privateUseFlatRate = on && isVehicle
        if privateUseFlatRate, !vatChoiceMade { purchasePriceIncludesVAT = !vatRegistered }
    }

    mutating func setPriceIncludesVAT(_ includes: Bool) {
        purchasePriceIncludesVAT = includes
        vatChoiceMade = true
    }

    /// Switching the method moves the rate between the declining-balance rate
    /// and its linear half. A rate that is not the class's Normalsatz is
    /// halved or doubled; a custom class keeps its rate.
    mutating func setLinear(_ linear: Bool) {
        guard linear != isLinear else { return }
        let previousNormal = assetClass.normalRate(isLinear: isLinear)
        isLinear = linear
        guard assetClass != .custom, let current = rate else { return }
        if abs(current - previousNormal) < 0.000_1 {
            rate = assetClass.normalRate(isLinear: linear)
        } else {
            rate = linear ? current / 2 : current * 2
        }
    }

    /// Marks the asset as disposed of (or, with nil, in use again).
    mutating func setDisposal(_ kind: AssetDisposalKind?, now: Date = .now) {
        guard kind != disposalKind else { return }
        let wasInUse = disposalKind == nil
        disposalKind = kind
        guard let kind else {
            disposalProceeds = nil
            return
        }
        if wasInUse { disposalDate = max(now, purchaseDate) }
        if kind == .scrapped, disposalProceeds == nil { disposalProceeds = 0 }
    }

    // MARK: Saving

    /// Writes the draft to `asset`, storing the class and the first-year rule
    /// explicitly (assets recorded before 2.0 had neither). A class that is
    /// only a guess from the rate is not stored until the user confirms it, so
    /// that the list and the reports keep flagging the asset.
    func apply(to asset: AssetItem) {
        if asset.id == nil { asset.id = UUID() }
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)

        asset.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        asset.notes = trimmedNotes.isEmpty ? nil : trimmedNotes
        asset.purchaseDate = purchaseDate
        asset.purchasePrice = priceCHF ?? 0
        asset.originalPrice = originalPrice ?? 0
        asset.currencyCode = currency
        asset.depreciationRate = rate ?? 0
        asset.isLinear = isLinear
        if !classNeedsConfirmation { asset.assetClass = assetClass.rawValue }
        asset.privateUseFlatRate = privateUseFlatRate && isVehicle
        // Stored only with the private share, the one figure that uses it.
        asset.purchasePriceIncludesVAT = purchasePriceIncludesVAT && privateUseFlatRate && isVehicle
        asset.depreciationRule = rule

        if let disposalKind {
            asset.disposalKind = disposalKind.rawValue
            asset.disposalDate = disposalDate
            asset.disposalProceeds = Money.roundToCents(disposalProceeds ?? 0)
        } else {
            asset.disposalKind = nil
            asset.disposalDate = nil
            asset.disposalProceeds = 0
        }
    }
}

// MARK: - Which years a change touches

enum AssetChangeImpact {

    /// The figures of one year that end up in the annual report.
    private struct Figures: Equatable {
        let opening, addition, disposal, depreciation, closing, vehicleShare: Double
        let gainOrLoss: Double?
        let disposalKind: AssetDisposalKind?

        init(_ row: AssetScheduleRow) {
            opening = row.opening
            addition = row.addition
            disposal = row.disposal
            depreciation = row.depreciation
            closing = row.closing
            vehicleShare = row.vehiclePrivateShare
            gainOrLoss = row.gainOrLoss
            disposalKind = row.disposalKind
        }
    }

    /// The years before `currentYear` whose figures an edit of an existing
    /// asset changes and that are not closed: a return for them may already be
    /// filed.
    static func openPastYears(
        old: DepreciableAsset?, new: DepreciableAsset?, currentYear: Int, isClosed: (Int) -> Bool
    ) -> [Int] {
        guard old != nil else { return [] }
        return affectedYears(old: old, new: new, through: currentYear - 1).filter { !isClosed($0) }
    }

    /// The fiscal years, up to `lastYear`, in which `old` and `new` give a
    /// different row of the depreciation schedule. `old` is nil for a new
    /// asset and `new` nil for a deleted one.
    static func affectedYears(old: DepreciableAsset?, new: DepreciableAsset?, through lastYear: Int) -> [Int] {
        let firstYears = [old?.purchaseYear, new?.purchaseYear].compactMap { $0 }
        guard let first = firstYears.min(), first <= lastYear else { return [] }
        return (first...lastYear).filter { year in
            let before = old?.scheduleRow(forYear: year).map(Figures.init)
            let after = new?.scheduleRow(forYear: year).map(Figures.init)
            return before != after
        }
    }
}

// MARK: - Preview

enum AssetPreview {
    static let yearCount = 6

    /// The years the editor previews: from the purchase year, or from last
    /// year for an older asset, for `yearCount` years. An asset disposed of
    /// before last year starts at its disposal year, so that row is shown.
    static func years(purchaseYear: Int, currentYear: Int, disposalYear: Int? = nil) -> ClosedRange<Int> {
        let start = max(purchaseYear, min(currentYear - 1, disposalYear ?? Int.max))
        return start...(start + yearCount - 1)
    }
}

// MARK: - Delete confirmation

/// What the delete confirmation tells the user.
struct AssetDeletionNotice: Equatable {
    let name: String
    /// The last fiscal year in which the asset is in the books.
    let lastYear: Int
    /// Set while the books of `lastYear` must still be kept.
    let retainUntilText: String?
    /// False once the asset was sold, scrapped or taken into private use.
    let isInUse: Bool
    /// Closed fiscal years whose figures deleting the asset would change.
    let closedYears: [Int]

    init(asset: DepreciableAsset, isClosed: (Int) -> Bool, currentYear: Int, now: Date = .now) {
        name = asset.name
        // The asset appears in the depreciation table of every year up to its
        // disposal (or today), and each year's books are kept for ten years.
        lastYear = min(asset.disposalYear ?? currentYear, currentYear)
        isInUse = asset.disposalYear == nil
        retainUntilText = now <= Retention.retainUntil(fiscalYear: lastYear)
            ? Retention.retainUntilText(fiscalYear: lastYear) : nil
        let years = AssetChangeImpact.affectedYears(old: asset, new: nil, through: currentYear)
        closedYears = years.filter(isClosed)
    }

    var message: Text {
        var text = Text("This removes “\(name)” from every depreciation table. The deletion stays in the change log and cannot be undone.")
        if let retainUntilText {
            text = text + Text(verbatim: "\n\n")
                + Text("Its figures are part of the books up to \(FiscalCalendar.yearText(lastYear)). These records must be kept until \(retainUntilText) (Art. 958f OR).")
            if isInUse {
                text = text + Text(verbatim: " ")
                    + Text("If the asset was only sold or scrapped, mark it as disposed instead of deleting it.")
            }
        }
        if !closedYears.isEmpty {
            let years = closedYears.map(FiscalCalendar.yearText).joined(separator: ", ")
            text = text + Text(verbatim: "\n\n")
                + Text("This changes the closed fiscal year(s) \(years).")
        }
        return text
    }
}

extension AlertRequest {
    /// The confirmation shown before an asset is deleted.
    static func deleteAsset(
        _ asset: AssetItem, isClosed: (Int) -> Bool, action: @escaping () -> Void
    ) -> AlertRequest {
        let notice = AssetDeletionNotice(
            asset: asset.depreciable(), isClosed: isClosed, currentYear: FiscalCalendar.year(of: .now)
        )
        return .confirm(title: "Delete Asset", message: notice.message, label: "Delete", action: action)
    }
}

// MARK: - The list

/// One asset's line in the list of a fiscal year.
struct AssetListEntry: Identifiable, Hashable {
    enum Status: Hashable {
        case inUse
        case disposed(AssetDisposalKind?)
    }

    /// `DepreciableAsset.id`.
    let id: String
    let name: String
    let assetClass: AssetClass
    let classIsInferred: Bool
    let purchaseDate: Date?
    let isLinear: Bool
    let ratePercent: Double
    /// Purchase price in CHF.
    let cost: Double
    /// Book value on 31 December of the year.
    let bookValue: Double
    /// Depreciation charged in the year.
    let depreciation: Double
    let status: Status
    let disposalDate: Date?
    let disposalProceeds: Double?
    /// Proceeds minus book value at disposal, in the year of disposal only.
    let gainOrLoss: Double?
}

struct AssetListSection: Hashable {
    let entries: [AssetListEntry]
    let cost: Double
    let bookValue: Double
    let depreciation: Double

    init(entries: [AssetListEntry]) {
        self.entries = entries
        cost = Money.sumOfRounded(entries.map(\.cost))
        bookValue = Money.sumOfRounded(entries.map(\.bookValue))
        depreciation = Money.sumOfRounded(entries.map(\.depreciation))
    }
}

/// The list for one fiscal year: assets in use at its end, and those disposed
/// of during it. Assets bought after the year, and assets disposed of in an
/// earlier year, are left out.
struct AssetListModel: Hashable {
    let year: Int
    let inUse: AssetListSection
    let disposed: AssetListSection

    var isEmpty: Bool { inUse.entries.isEmpty && disposed.entries.isEmpty }

    init(assets: [DepreciableAsset], year: Int) {
        self.year = year
        var current: [AssetListEntry] = []
        var gone: [AssetListEntry] = []
        for asset in assets {
            guard let purchaseYear = asset.purchaseYear, purchaseYear <= year else { continue }
            let isDisposed = asset.isDisposed(byEndOf: year)
            // An asset that left the books in an earlier year is not part of this year.
            if isDisposed && asset.disposalYear != year { continue }
            let entry = AssetListEntry(
                id: asset.id,
                name: asset.name,
                assetClass: asset.effectiveClass,
                classIsInferred: asset.isClassInferred,
                purchaseDate: asset.purchaseDate,
                isLinear: asset.isLinear,
                ratePercent: asset.depreciationRate,
                cost: Money.roundToCents(asset.purchasePrice),
                bookValue: asset.bookValue(atEndOfYear: year),
                depreciation: asset.depreciation(forYear: year),
                status: isDisposed ? .disposed(asset.disposalKind) : .inUse,
                disposalDate: isDisposed ? asset.effectiveDisposalDate : nil,
                disposalProceeds: isDisposed ? asset.disposalProceeds : nil,
                gainOrLoss: asset.disposalYear == year ? asset.disposalGainOrLoss(forYear: year) : nil
            )
            if isDisposed { gone.append(entry) } else { current.append(entry) }
        }
        inUse = AssetListSection(entries: current.sorted(by: Self.newestFirst))
        disposed = AssetListSection(entries: gone.sorted {
            ($0.disposalDate ?? .distantPast, $0.name) > ($1.disposalDate ?? .distantPast, $1.name)
        })
    }

    private static func newestFirst(_ a: AssetListEntry, _ b: AssetListEntry) -> Bool {
        (a.purchaseDate ?? .distantPast, a.name) > (b.purchaseDate ?? .distantPast, b.name)
    }

    /// The years worth choosing: from the earliest purchase to the current
    /// year or the latest purchase or disposal, newest first.
    static func availableYears(for assets: [DepreciableAsset], currentYear: Int) -> [Int] {
        var years: Set<Int> = [currentYear]
        for asset in assets {
            if let year = asset.purchaseYear { years.insert(year) }
            if let year = asset.disposalYear { years.insert(year) }
        }
        guard let first = years.min(), let last = years.max() else { return [currentYear] }
        return Array(first...last).sorted(by: >)
    }
}
