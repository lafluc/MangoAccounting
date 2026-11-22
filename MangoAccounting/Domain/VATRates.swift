// VATRates.swift
//
// Swiss VAT rates (MWSTG Art. 25) as a dated table, so an invoice for a supply
// in an earlier period can use the rates in force then.

import Foundation

enum VATRates {

    enum RateKind: String, CaseIterable, Identifiable, Codable {
        /// Normalsatz.
        case normal
        /// Reduzierter Satz (e.g. food, books, medicines).
        case reduced
        /// Sondersatz für Beherbergungsleistungen.
        case accommodation

        var id: String { rawValue }
    }

    struct Entry: Hashable {
        /// First day the rates apply (Swiss time).
        let validFrom: Date
        let normal: Double
        let reduced: Double
        let accommodation: Double

        func rate(_ kind: RateKind) -> Double {
            switch kind {
            case .normal: return normal
            case .reduced: return reduced
            case .accommodation: return accommodation
            }
        }

        /// The three rates, highest first.
        var allRates: [Double] { [normal, accommodation, reduced] }
    }

    /// Oldest first.
    static let table: [Entry] = [
        Entry(validFrom: FiscalCalendar.yearBounds(2011).start, normal: 8.0, reduced: 2.5, accommodation: 3.8),
        Entry(validFrom: FiscalCalendar.yearBounds(2018).start, normal: 7.7, reduced: 2.5, accommodation: 3.7),
        Entry(validFrom: FiscalCalendar.yearBounds(2024).start, normal: 8.1, reduced: 2.6, accommodation: 3.8),
    ]

    /// The rates in force on `date` (the oldest table row for earlier dates).
    static func rates(on date: Date) -> Entry {
        table.last { $0.validFrom <= date } ?? table[0]
    }

    static func rate(_ kind: RateKind, on date: Date) -> Double {
        rates(on: date).rate(kind)
    }

    /// VAT on a net amount, rounded to the rappen.
    static func vat(onNet net: Double, ratePercent: Double) -> Double {
        Money.roundToCents(net * ratePercent / 100)
    }
}
