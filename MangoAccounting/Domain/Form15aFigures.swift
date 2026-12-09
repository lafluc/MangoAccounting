// Form15aFigures.swift
//
// Figures of ESTV Form 15a ("Fragebogen für Selbstständigerwerbende mit
// vereinfachter Buchführung") that the annual report works out from the
// books: the cost of goods and the gross profit (Ziffern 2 and 3). They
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
