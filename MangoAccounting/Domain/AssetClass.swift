// AssetClass.swift
//
// Asset classes with the ESTV standard depreciation rates ("Normalsätze") from
// Merkblatt A 1995 "Abschreibungen auf dem Anlagevermögen geschäftlicher
// Betriebe". The rates there are declining-balance rates on the book value; for
// straight-line depreciation on the acquisition cost they are halved ("um die
// Hälfte zu reduzieren"). Rates above the Normalsatz may be added back by the
// tax office unless the higher wear is shown.

import SwiftUI

enum AssetClass: String, CaseIterable, Identifiable, Codable {
    // Raw values of the first five cases are the localisation keys and stored
    // labels used before 2.0; do not change them.
    case it = "IT & Computer"
    case intangible = "Software & Intangibles"
    case camera = "Camera & Production Gear"
    case machinery = "Machines & Equipment"
    case vehicle = "Vehicles"
    case furniture = "Office Furniture"
    case tools = "Tools & Devices"
    case custom = "Custom Rate"

    var id: String { rawValue }

    var label: LocalizedStringKey { LocalizedStringKey(rawValue) }

    /// Declining-balance Normalsatz in percent (0 for a custom rate).
    var normalDegressiveRate: Double {
        switch self {
        case .it, .intangible, .vehicle: return 40
        case .camera, .machinery: return 30
        case .furniture: return 25
        case .tools: return 45
        case .custom: return 0
        }
    }

    /// Straight-line equivalent: half the declining-balance rate.
    var normalLinearRate: Double { normalDegressiveRate / 2 }

    /// The name `AddAssetView` used before 2.0.
    var defaultDegressiveRate: Double { normalDegressiveRate }

    func normalRate(isLinear: Bool) -> Double {
        isLinear ? normalLinearRate : normalDegressiveRate
    }

    /// Whether a rate is above this class's Normalsatz, in which case the tax
    /// office may add the excess back. Never true for a custom rate, which has
    /// no reference rate.
    func exceedsNormalRate(_ rate: Double, isLinear: Bool) -> Bool {
        guard self != .custom else { return false }
        return rate > normalRate(isLinear: isLinear) + 0.000_1
    }

    /// The Merkblatt A 1995 category the rate is taken from, in its wording.
    var estvCategoryGerman: String {
        switch self {
        case .it: return "Büromaschinen, Datenverarbeitungsanlagen (Hardware und Software)"
        case .intangible: return "Immaterielle Werte, die der Erwerbstätigkeit dienen"
        case .camera: return "Apparate und Maschinen zu Produktionszwecken (Kamera- und Produktionsausrüstung)"
        case .machinery: return "Apparate und Maschinen zu Produktionszwecken"
        case .vehicle: return "Motorfahrzeuge aller Art"
        case .furniture: return "Geschäftsmobiliar, Werkstatt- und Lagereinrichtungen mit Mobiliarcharakter"
        case .tools: return "Werkzeuge, Werkgeschirr, Maschinenwerkzeuge, Geräte"
        case .custom: return "Eigener Satz"
        }
    }

    /// Short German class name for tables.
    var germanLabel: String {
        switch self {
        case .it: return "Informatik und Büromaschinen"
        case .intangible: return "Software und immaterielle Werte"
        case .camera: return "Kamera- und Produktionsausrüstung"
        case .machinery: return "Apparate und Maschinen"
        case .vehicle: return "Fahrzeuge"
        case .furniture: return "Mobiliar und Einrichtungen"
        case .tools: return "Werkzeuge und Geräte"
        case .custom: return "Übrige (eigener Satz)"
        }
    }

    /// The classes that existed before 2.0, in the order `AddAssetView` tried
    /// them; inference never yields a class introduced later.
    static let legacyClasses: [AssetClass] = [.it, .camera, .vehicle, .furniture]

    /// The class an asset stored without one most likely had: the first legacy
    /// class whose declining rate (or, for linear assets, half of it) equals
    /// the stored rate; otherwise `.custom`. This is how `AddAssetView`
    /// displayed a stored asset before 2.0. IT and vehicles share 40 %, so
    /// a 40 % asset reads as IT — a display guess, never fed back into the rate.
    static func inferLegacy(rate: Double, isLinear: Bool) -> AssetClass {
        legacyClasses.first { candidate in
            abs(candidate.normalRate(isLinear: isLinear) - rate) < 0.000_1
        } ?? .custom
    }
}

/// The name used before 2.0.
typealias AssetCategory = AssetClass

/// How an asset left the business.
enum AssetDisposalKind: String, CaseIterable, Identifiable, Codable {
    /// Sold to a third party; proceeds are the sale price.
    case sale
    /// Scrapped or given away; proceeds are usually zero.
    case scrapped
    /// Taken into private use; proceeds are the market value (Verkehrswert),
    /// which is also a private withdrawal.
    case privateWithdrawal

    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .sale: return "Sold"
        case .scrapped: return "Scrapped"
        case .privateWithdrawal: return "Taken into private use"
        }
    }

    var germanLabel: String {
        switch self {
        case .sale: return "Verkauf"
        case .scrapped: return "Entsorgung"
        case .privateWithdrawal: return "Privatentnahme"
        }
    }
}

/// How the year of purchase and the year of disposal are depreciated.
///
/// The Merkblatt does not say. Cantonal practice differs (some cantons require
/// pro rata temporis, others accept a full first-year charge), so it is a
/// setting; the default is the full year, which is what the app always did.
///
/// The setting only chooses the rule for assets recorded from then on: each
/// asset stores its rule (`AssetItem.depreciationRule`) when it is first saved,
/// so switching the setting never recomputes years that were already filed.
enum FirstYearDepreciationRule: String, CaseIterable, Identifiable, Codable {
    /// Purchase year: full annual charge. Disposal year: no charge.
    case fullYear
    /// Purchase year: months from the purchase month (inclusive) / 12.
    /// Disposal year: months before the disposal month / 12.
    case proRataMonths

    static let storageKey = "firstYearDepreciationRule"
    static let defaultValue = FirstYearDepreciationRule.fullYear

    var id: String { rawValue }

    /// The rule chosen in Settings: the one a newly recorded asset gets.
    static var current: FirstYearDepreciationRule {
        UserDefaults.standard.string(forKey: storageKey)
            .flatMap(FirstYearDepreciationRule.init(rawValue:)) ?? defaultValue
    }

    var label: LocalizedStringKey {
        switch self {
        case .fullYear: return "Full year in the year of purchase"
        case .proRataMonths: return "Pro rata by month"
        }
    }

    /// Footnote wording for the German annual report.
    var germanDescription: String {
        switch self {
        case .fullYear:
            return "Im Anschaffungsjahr volle Jahresabschreibung, im Abgangsjahr keine Abschreibung."
        case .proRataMonths:
            return "Anschaffungs- und Abgangsjahr pro rata temporis nach Monaten "
                + "(Anschaffungsmonat zählt voll, Abgangsmonat nicht)."
        }
    }
}
