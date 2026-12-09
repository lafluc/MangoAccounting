// CategoryMarkImpact.swift
//
// Which fiscal years a change of a category's mark changes. The marks feed
// two figures of every year's annual report: ESTV Form 15a, Ziffern 2 and 3
// (the payments in the categories marked "Goods and materials") and the VAT
// turnover (without the income of the categories marked "Not VAT
// turnover"). Manage Categories asks before a mark change that changes a
// closed year, as the other editors ask before they change one.

import CoreData
import Foundation

enum CategoryMarkImpact {

    /// A booking of the mark's kind, as far as the marks read it.
    struct Booking: Equatable {
        var date: Date
        var category: String
        var linkedInvoiceNumber: String?
    }

    /// The years among `years` whose figures change when `mark` is set on
    /// (`isOn`) or cleared from the category `name`, `marks` being the marks
    /// before the change:
    ///
    /// - every year with a booking in the category, compared trimmed as the
    ///   marks compare names: its payments for goods and materials (Ziffer
    ///   2 b) or its VAT turnover change;
    /// - for "Not VAT turnover", also every year at whose start or end an
    ///   invoice of the archive was open that a booking in the category
    ///   paid: the VAT turnover counts the change in such receivables in the
    ///   share of their linked payments (`InvoicePayments`);
    /// - for "Goods and materials", when the change marks the first category
    ///   or clears the last one, also every year of `yearsWithGoods`: their
    ///   Ziffer 2 shows the payments as "nicht ermittelt" while no category
    ///   is marked, and as an amount once one is.
    static func years(
        _ years: [Int], changing mark: CategoryMark, on name: String, to isOn: Bool, marks: CategoryMarks,
        bookings: [Booking], documents: [SavedDocument], yearsWithGoods: Set<Int>
    ) -> [Int] {
        guard marks.contains(mark, name) != isOn else { return [] }
        let key = CategoryMarks.key(name)
        let inCategory = bookings.filter { CategoryMarks.key($0.category) == key }
        var changed = Set(inCategory.map { FiscalCalendar.year(of: $0.date) })
        switch mark {
        case .notVATTurnover:
            let numbers = Set(inCategory.compactMap { booking -> String? in
                let number = (booking.linkedInvoiceNumber ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return number.isEmpty ? nil : number
            })
            guard !numbers.isEmpty else { break }
            let paid = documents.filter { numbers.contains($0.number.trimmingCharacters(in: .whitespacesAndNewlines)) }
            for year in years where !changed.contains(year) {
                if !ThresholdRevenue.openInvoices(atEndOf: year, in: paid).isEmpty
                    || !ThresholdRevenue.openInvoices(atEndOf: year - 1, in: paid).isEmpty {
                    changed.insert(year)
                }
            }
        case .goodsAndMaterials:
            var after = marks
            after.set(mark, name, isOn)
            if marks.categories(.goodsAndMaterials).isEmpty != after.categories(.goodsAndMaterials).isEmpty {
                changed.formUnion(yearsWithGoods)
            }
        }
        return years.filter(changed.contains).sorted()
    }

    /// Whether the annual report of `year` shows Form 15a, Ziffern 2 and 3
    /// whatever the payments for goods: whether it shows a stock or goods
    /// debts (`AnnualReport.showsStock` and `showsGoodsDebts`). A stock thus
    /// counts for each year whose balance sheet shows it and for the year
    /// after the last of them, whose report shows the year before's stock
    /// change in its previous-year column.
    ///
    /// The report decides, built from the year-end figures alone, read once
    /// (`BalanceSheetStore.snapshot()`). The bookings, assets and invoices it
    /// leaves out decide only whether it has the previous-year column
    /// (`IncomeFigures.hasActivity`). Without them, that column still
    /// appears whenever its stock change could show the stock: unless another
    /// figure shows the stock anyway, the year before's own stock change is
    /// then not zero, and a stock change counts as activity.
    static func hasGoods(in year: Int, balanceStore: BalanceSheetStore) -> Bool {
        AnnualReportBuilder(
            year: year, bookings: [], assets: [], invoices: [], balanceStore: balanceStore.snapshot(),
            identity: ReportIdentity()
        ).build().showsCostOfGoods
    }

    /// The closed years that `years(_:changing:on:to:marks:bookings:documents:yearsWithGoods:)`
    /// finds, with the bookings read from `context`, the archive from
    /// `documents` (read only when an invoice could matter) and the year-end
    /// figures from `balanceStore`. None while no year is closed.
    static func closedYears(
        changing mark: CategoryMark, on name: String, to isOn: Bool, marks: CategoryMarks,
        in context: NSManagedObjectContext,
        documents: () -> [SavedDocument] = { DocumentStore.shared.listDocuments() },
        balanceStore: BalanceSheetStore = BalanceSheetStore(),
        lock: FiscalYearLock = .shared
    ) -> [Int] {
        let closed = lock.closedYears
        guard !closed.isEmpty, marks.contains(mark, name) != isOn else { return [] }
        let request = NSFetchRequest<NSDictionary>(entityName: "TransactionItem")
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = ["date", "category", "linkedInvoiceNumber"]
        request.predicate = NSPredicate(format: "type == %@", mark.kind.rawValue)
        let bookings = ((try? context.fetch(request)) ?? []).compactMap { row -> Booking? in
            guard let date = row["date"] as? Date else { return nil }
            return Booking(date: date, category: row["category"] as? String ?? "",
                           linkedInvoiceNumber: row["linkedInvoiceNumber"] as? String)
        }
        let key = CategoryMarks.key(name)
        let paysInvoices = mark == .notVATTurnover && bookings.contains {
            CategoryMarks.key($0.category) == key && !($0.linkedInvoiceNumber ?? "").isEmpty
        }
        // The years with goods matter only when the change marks the first
        // goods category or clears the last one, so only then is a report
        // built for each closed year (`hasGoods`).
        var after = marks
        after.set(mark, name, isOn)
        let togglesGoods = mark == .goodsAndMaterials
            && marks.categories(.goodsAndMaterials).isEmpty != after.categories(.goodsAndMaterials).isEmpty
        var withGoods: Set<Int> = []
        if togglesGoods {
            let figures = balanceStore.snapshot()
            withGoods = Set(closed.filter { hasGoods(in: $0, balanceStore: figures) })
        }
        return years(
            closed, changing: mark, on: name, to: isOn, marks: marks, bookings: bookings,
            documents: paysInvoices ? documents() : [], yearsWithGoods: withGoods
        )
    }
}
