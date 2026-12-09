// Form15aFigures.swift
//
// Figures of ESTV Form 15a ("Fragebogen für Selbstständigerwerbende mit
// vereinfachter Buchführung") that the annual report works out from the
// books: the cost of goods and the gross profit (Ziffern 2 and 3), and the
// depreciation table by the form's columns (Ziffern 8 m, 8 n and 9). They
// break down figures the statements already contain; they change none.

import Foundation

// MARK: - Ziffern 2 and 3

/// ESTV Form 15a, Ziffer 2 (Waren- und Materialaufwand) and Ziffer 3
/// (Bruttogewinn) of one fiscal year, computed as the form does:
///
///     2 a  stock at the start
///   + 2 b  payments for goods and materials
///   + 2 c  goods debts at the end
///   = Zusammen
///   − 2 d  stock at the end, goods debts at the start (and the input VAT)
///   = 2 e  cost of goods
///     3    = 1 f revenue − 2 e
///
/// The payments (b) are the expense bookings of the categories marked "Goods
/// and materials" (`CategoryMarks`). The app does not split off VAT, so the
/// input VAT of 2 d is not deducted and the figures include it. Everything
/// here is part of the income statement already: the payments are expenses,
/// and the stock and the goods debts are in the changes of the stock and of
/// the unpaid supplier invoices.
struct Form15aCostOfGoods: Hashable {
    /// 1 f: Umsatz (Erlös) as the income statement counts it: income
    /// bookings, goods taken for private use, and the change in customer
    /// receivables and in work in progress. VAT is not deducted.
    var revenue: Double = 0
    /// 2 a; nil when not entered (counted as 0, as on the income statement).
    var stockAtStart: Double?
    /// 2 b.
    var payments: Double = 0
    /// The marked categories with payments in the year, sorted.
    var paymentCategories: [String] = []
    /// Whether any expense category is marked "Goods and materials". Without
    /// one, the app does not know the payments (b).
    var hasMarkedCategories = false
    /// 2 c; nil when the payables are not entered, or are one total without
    /// lines (counted as 0).
    var goodsDebtsAtEnd: Double?
    /// 2 d; nil when not entered.
    var stockAtEnd: Double?
    /// 2 d; nil as `goodsDebtsAtEnd`.
    var goodsDebtsAtStart: Double?
    /// The year-end figures on either date cannot be read. The income
    /// statement then leaves the changes in stock and debts out, and so do
    /// 2 a, 2 c and 2 d.
    var isUnreadable = false

    /// a + b + c.
    var subtotal: Double {
        Money.sumOfRounded([stockAtStart ?? 0, payments, goodsDebtsAtEnd ?? 0])
    }

    /// d without the input VAT: the stock at the end plus the goods debts at
    /// the start.
    var deduction: Double {
        Money.sumOfRounded([stockAtEnd ?? 0, goodsDebtsAtStart ?? 0])
    }

    /// 2 e: a + b + c − d.
    var costOfGoods: Double { Money.roundToCents(subtotal - deduction) }

    /// 3: 1 f − 2 e.
    var grossProfit: Double { Money.roundToCents(revenue - costOfGoods) }

    /// The figures of `figures`' year, with the balance sheets the income
    /// statement used: `opening` on 31 December of the year before, `closing`
    /// on 31 December of the year.
    init(figures: IncomeFigures, opening: BalanceSheet, closing: BalanceSheet, marks: CategoryMarks) {
        revenue = Money.sumOfRounded([
            figures.incomeBookings, figures.ownGoodsUse, figures.receivablesChange, figures.workInProgressChange,
        ])
        let marked = figures.expenseByCategory.filter { marks.contains(.goodsAndMaterials, $0.key) }
        payments = Money.sumOfRounded(marked.values)
        paymentCategories = marked.filter { $0.value != 0 }.keys.sorted()
        hasMarkedCategories = !marks.categories(.goodsAndMaterials).isEmpty
        isUnreadable = opening.isUnreadable || closing.isUnreadable
        guard !isUnreadable else { return }
        stockAtStart = opening.stock
        goodsDebtsAtEnd = closing.goodsDebts
        stockAtEnd = closing.stock
        goodsDebtsAtStart = opening.goodsDebts
    }

    init() {}
}

// MARK: - Ziffern 8 m, 8 n and 9

/// The columns of the depreciation table of ESTV Form 15a, Ziffer 9, in the
/// form's order, and a column for the assets the app cannot place.
enum Form15aAssetColumn: Int, CaseIterable, Hashable, Comparable {
    case businessProperty
    case vehicles
    case machineryAndTools
    case fittings
    case furniture
    /// IT, software and intangibles, custom rates, and assets whose class is
    /// only inferred: the form has no column that clearly fits them.
    case unassigned

    var germanTitle: String {
        switch self {
        case .businessProperty: return "Geschäftsliegenschaft"
        case .vehicles: return "Fahrzeuge"
        case .machineryAndTools: return "Maschinen/Werkzeuge"
        case .fittings: return "Einrichtungen"
        case .furniture: return "Mobilien"
        case .unassigned: return "nicht zugeordnet"
        }
    }

    /// The column of an asset of `assetClass`, where the class names it
    /// clearly. The app has no class for business property or fittings, so
    /// those columns stay empty. An asset whose class was inferred from its
    /// rate (recorded before 2.0) is not placed: a 40 % vehicle reads as IT.
    static func column(for assetClass: AssetClass, classIsInferred: Bool = false) -> Form15aAssetColumn {
        guard !classIsInferred else { return .unassigned }
        switch assetClass {
        case .vehicle: return .vehicles
        case .machinery, .tools, .camera: return .machineryAndTools
        case .furniture: return .furniture
        case .it, .intangible, .custom: return .unassigned
        }
    }

    static func < (lhs: Form15aAssetColumn, rhs: Form15aAssetColumn) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// The depreciation schedule summed by the columns of Form 15a, Ziffer 9,
/// with the depreciation for Ziffer 8 m (vehicles) and 8 n (the rest).
struct Form15aAssetSummary: Hashable {

    /// One column of Ziffer 9: rows 9.1 to 9.7 (9.8 to 9.14 for Einrichtungen
    /// and Mobilien, which the form numbers on).
    struct Column: Hashable, Identifiable {
        let column: Form15aAssetColumn
        /// 9.1: book value at the start of the year.
        var opening: Double = 0
        /// 9.2: additions.
        var additions: Double = 0
        /// 9.3: book value of the disposals.
        var disposals: Double = 0
        /// 9.5: depreciation booked.
        var depreciation: Double = 0
        /// 9.7: book value at the end of the year.
        var closing: Double = 0

        var id: Form15aAssetColumn { column }

        /// 9.4: book value before depreciation, 9.1 + 9.2 − 9.3.
        var beforeDepreciation: Double { Money.roundToCents(opening + additions - disposals) }

        /// 9.6: depreciation in % of 9.4; nil when 9.4 is 0.
        var ratePercent: Double? {
            beforeDepreciation == 0 ? nil : depreciation / beforeDepreciation * 100
        }
    }

    /// The columns that have assets in the year, in the form's order.
    let columns: [Column]

    init(rows: [AssetScheduleRow]) {
        var byColumn: [Form15aAssetColumn: [AssetScheduleRow]] = [:]
        for row in rows {
            byColumn[Form15aAssetColumn.column(for: row.assetClass, classIsInferred: row.classIsInferred), default: []]
                .append(row)
        }
        columns = byColumn.keys.sorted().map { column in
            let rows = byColumn[column] ?? []
            return Column(
                column: column,
                opening: Money.sumOfRounded(rows.map(\.opening)),
                additions: Money.sumOfRounded(rows.map(\.addition)),
                disposals: Money.sumOfRounded(rows.map(\.disposal)),
                depreciation: Money.sumOfRounded(rows.map(\.depreciation)),
                closing: Money.sumOfRounded(rows.map(\.closing))
            )
        }
    }

    var isEmpty: Bool { columns.isEmpty }

    /// Ziffer 8 m: the depreciation of the vehicles.
    var vehicleDepreciation: Double {
        Money.sumOfRounded(columns.filter { $0.column == .vehicles }.map(\.depreciation))
    }

    /// Ziffer 8 n: the depreciation of every other column, the unassigned
    /// one included.
    var otherDepreciation: Double {
        Money.sumOfRounded(columns.filter { $0.column != .vehicles }.map(\.depreciation))
    }

    func column(_ column: Form15aAssetColumn) -> Column? {
        columns.first { $0.column == column }
    }
}
