// ReportBlocks.swift
//
// The content of the printed annual report, block by block.
//
// Always German, whatever language the app is set to: this is the statement
// handed to the Swiss tax authority. Texts are plain strings, never catalog
// keys; user data (category names, booking texts) is printed as entered.

import SwiftUI

/// Measures every text it places, which takes the main actor (see
/// `ReportTextMeasure`).
@MainActor
struct ReportBlockBuilder {
    let report: AnnualReport
    let includesJournal: Bool

    func build() -> (blocks: [ReportBlock], contents: [ReportContentsEntry]) {
        let contents = plannedSections()
        var blocks = coverBlocks(contents: contents)
        for entry in contents {
            // Space above a section that follows on the same page.
            if !Self.sectionsOnNewPage.contains(entry.section) { blocks.append(spacer(12)) }
            switch entry.section {
            case .incomeStatement: blocks += incomeStatementBlocks(entry)
            case .balanceSheet: blocks += balanceSheetBlocks(entry)
            case .privateStatement: blocks += privateStatementBlocks(entry)
            case .assetSchedule: blocks += assetScheduleBlocks(entry)
            case .receivables: blocks += receivablesBlocks(entry)
            case .yearEndLists: blocks += yearEndListsBlocks(entry)
            case .logbook: blocks += logbookBlocks(entry)
            case .confirmation: blocks += confirmationBlocks(entry)
            case .journal: blocks += journalBlocks(entry)
            }
        }
        return (blocks, contents)
    }

    // MARK: - Structure

    private var yearText: String { FiscalCalendar.yearText(report.year) }
    private var previousYearText: String { FiscalCalendar.yearText(report.year - 1) }
    private var yearEndText: String { "31.12.\(yearText)" }

    private var showsStock: Bool { report.showsStock }
    private var hasOwnGoodsUse: Bool { report.hasOwnGoodsUse }

    /// The title of the year-end lists, naming the stock when there is one.
    private var yearEndListsTitle: String {
        showsStock ? Self.yearEndListsWithStockTitle : Self.yearEndListsTitle
    }

    /// Printed for a VAT-registered business: the bookings carry no VAT of
    /// their own, so the app cannot take it out of the figures.
    static let vatNote = "MWST: Die App trennt die MWST nicht ab. Buchungen zählen mit dem erfassten Betrag, "
        + "Zahlungen also mit der MWST, die sie enthielten; offene Rechnungen aus der App zählen mit ihrem "
        + "Rechnungsbetrag einschliesslich MWST. ESTV-Formular 15a verlangt den Umsatz und den Waren- und "
        + "Materialaufwand ohne MWST (Ziffern 1 e und 2 d); auch die Umsatzgrenze der MWST-Pflicht gilt ohne MWST "
        + "(Art. 10 Abs. 2bis MWSTG)."

    /// The VAT shown on the year's invoices from the app, when it has any.
    static func invoicedVATNote(_ vat: InvoicedVAT?, yearText: String) -> String? {
        guard let vat, vat.hasInvoices else { return nil }
        let lead = "Ausgewiesene MWST der Rechnungen aus der App mit Rechnungsdatum \(yearText), ohne stornierte: "
        guard vat.invoiceCount > 0 else {
            // A total of 0.00 would read as "no VAT"; it is not known.
            return lead + "nicht bekannt. Keine dieser Rechnungen hat gespeicherte Rechnungsdaten in CHF "
                + "(Rechnungen: \(vat.unknownCount))."
        }
        var text = lead + "\(SwissFormat.chf(vat.amount))."
        if vat.unknownCount > 0 {
            text += " Darin fehlen Rechnungen ohne gespeicherte Rechnungsdaten oder nicht in CHF: \(vat.unknownCount)."
        }
        return text
    }

    /// The sections in print order, numbered; the journal is an appendix.
    private func plannedSections() -> [ReportContentsEntry] {
        var titles: [(ReportSectionID, String)] = [
            (.incomeStatement, "Erfolgsrechnung (Aufstellung der Einnahmen und Ausgaben)"),
            (.balanceSheet, "Bilanz (Aufstellung der Vermögenslage)"),
            (.privateStatement, "Privatentnahmen und Privateinlagen, Eigenkapitalnachweis"),
            (.assetSchedule, "Anlageverzeichnis und Abschreibungstabelle"),
            (.receivables, "Kundenguthaben"),
            (.yearEndLists, yearEndListsTitle),
        ]
        if report.logbook.totalKilometres > 0 {
            titles.append((.logbook, "Fahrtenbuch"))
        }
        titles.append((.confirmation, "Bestätigung"))
        var entries = titles.enumerated().map { index, item in
            ReportContentsEntry(section: item.0, number: String(index + 1), title: item.1)
        }
        if includesJournal {
            entries.append(ReportContentsEntry(section: .journal, number: "Anhang", title: "Journal \(yearText)"))
        }
        return entries
    }

    /// The number a section has in the contents ("5"), for references in notes.
    private func sectionNumber(_ section: ReportSectionID) -> String {
        plannedSections().first { $0.section == section }?.number ?? ""
    }

    // MARK: - First page

    private func coverBlocks(contents: [ReportContentsEntry]) -> [ReportBlock] {
        let identity = report.identity
        var fields: [(String, String)] = [("Inhaber/in", identity.ownerName.isEmpty ? "–" : identity.ownerName)]
        if !identity.firmName.isEmpty { fields.append(("Firma", identity.firmName)) }
        fields.append(("Adresse", identity.addressLines.isEmpty ? "–" : identity.addressLines.joined(separator: ", ")))
        if !identity.uid.isEmpty { fields.append(("UID", identity.uid)) }
        if !identity.vatNumber.isEmpty { fields.append(("MWST-Nr.", identity.vatNumber)) }
        fields.append(("Geschäftsjahr", report.periodText))
        fields.append(("Währung", "CHF (Schweizer Franken)"))

        var blocks = [
            block(.title("Jahresrechnung \(yearText)"), height: ReportTextMeasure.lineHeight(.title) + 6),
            block(
                .subtitle("Vereinfachte Buchführung nach Art. 957 Abs. 2 OR"),
                height: ReportTextMeasure.lineHeight(.subtitle) + 2
            ),
            spacer(24),
        ]
        blocks += fields.map(fieldBlock)

        let table = statementTable(amountColumns: 1)
        let current = report.current
        blocks.append(spacer(14))
        blocks.append(subheadingBlock("Übersicht", keepWithNext: true))
        blocks += [
            amountRow("", texts: [yearText], style: .columnHeader),
            amountRow("Total Ertrag", texts: [SwissFormat.amount(current.totalRevenue)], style: .line),
            amountRow("Total Aufwand", texts: [SwissFormat.amount(current.totalExpenses)], style: .line),
            amountRow(resultLabel(current.result, nil), texts: [SwissFormat.amount(current.result)], style: .subtotal),
            amountRow("Eigenkapital per \(yearEndText)", texts: [
                report.balance.isUnreadable ? Self.unreadableText : SwissFormat.amount(report.balance.equity),
            ], style: .line),
        ].map { rowBlock($0, table) }

        blocks.append(spacer(14))
        blocks.append(subheadingBlock("Inhalt", keepWithNext: true))
        blocks += contents.map {
            block(.contentsEntry($0), height: ReportTextMeasure.lineHeight(.body) + 7)
        }
        return blocks
    }

    // MARK: - 1 Income statement

    private func incomeStatementBlocks(_ entry: ReportContentsEntry) -> [ReportBlock] {
        let current = report.current
        let previous = report.previous
        let table = statementTable(amountColumns: previous == nil ? 1 : 2)
        let header = amountRow("", texts: [yearText] + (previous == nil ? [] : [previousYearText]), style: .columnHeader)

        var rows = [groupRow("Ertrag", table)]
        if report.revenueLines.isEmpty { rows.append(mutedRow("Keine Erträge erfasst", table)) }
        rows += report.revenueLines.map { lineRow($0.germanLabel, $0.amount, $0.previousAmount) }
        rows.append(amountRow("Total Ertrag", [current.totalRevenue, previous?.totalRevenue], style: .total))

        rows.append(groupRow("Aufwand", table))
        if report.expenseLines.isEmpty { rows.append(mutedRow("Keine Aufwände erfasst", table)) }
        rows += report.expenseLines.map { lineRow($0.germanLabel, $0.amount, $0.previousAmount) }
        rows.append(amountRow("Total Aufwand", [current.totalExpenses, previous?.totalExpenses], style: .total))
        rows.append(amountRow(resultLabel(current.result, previous?.result), [current.result, previous?.result], style: .result))

        var notes = [
            "Einnahmen und Ausgaben sind bei Zahlung erfasst. Die Veränderung der Kundenguthaben, der "
                + "angefangenen Arbeiten\(showsStock ? ", der Waren- und Materialvorräte" : "") und der unbezahlten "
                + "Lieferantenrechnungen zwischen Jahresanfang und Jahresende grenzt das Ergebnis ab (vgl. "
                + "ESTV-Formular 15a, Ziffern 1 und 2). Privatentnahmen und Privateinlagen sind nicht enthalten "
                + "(Abschnitt 3).",
        ]
        if showsStock {
            notes.append(
                "Die Bestandesänderung der Waren- und Materialvorräte (Abschnitt \(sectionNumber(.yearEndLists))) "
                    + "gehört zum Waren- und Materialaufwand: Ein tieferer Bestand am Jahresende erhöht den Aufwand, "
                    + "ein höherer senkt ihn."
            )
        }
        if hasOwnGoodsUse {
            notes.append(
                "Naturalbezüge aus dem eigenen Geschäft: Waren für den Privatbedarf, einzeln aufgeführt in Abschnitt "
                    + "\(sectionNumber(.privateStatement)); als Ertrag (vgl. ESTV-Formular 15a, Ziffer 1 b) und als "
                    + "Privatentnahme."
            )
        }
        if report.identity.isVATRegistered {
            notes.append(Self.vatNote)
            if let invoiced = Self.invoicedVATNote(report.invoicedVAT, yearText: yearText) { notes.append(invoiced) }
        }
        if let previousRevenue = report.previousRevenue, RevenueThreshold.fullBookkeeping.isReached(by: previousRevenue) {
            notes.append(
                "Hinweis: Der Umsatz \(previousYearText) betrug \(SwissFormat.chf(previousRevenue)). Ab \(yearText) "
                    + "ist die doppelte Buchführung mit Rechnungslegung nötig "
                    + "(\(RevenueThreshold.fullBookkeeping.legalReference))."
            )
        }
        if report.balance.isUnreadable || report.openingBalance.isUnreadable {
            notes.append(
                "Die Bilanzwerte \(Self.unreadableYearsText(report)) sind nicht lesbar (Abschnitt "
                    + "\(sectionNumber(.balanceSheet))). Die Veränderungen der Guthaben, der angefangenen Arbeiten, "
                    + "der Vorräte und der Schulden sowie die Naturalbezüge eines nicht lesbaren Jahres sind darum im "
                    + "Ergebnis nicht enthalten."
            )
        }
        // Only the thresholds that apply (`RevenueThreshold.applicable`):
        // none for VAT once the business is registered.
        if !report.reachedThresholds.isEmpty {
            notes.append(
                "Hinweis: Umsatz \(yearText) (Zahlungseingänge zuzüglich Veränderung der Kundenguthaben und "
                    + "der angefangenen Arbeiten\(report.current.ownGoodsUse != 0 ? ", ohne Naturalbezüge" : "")"
                    + "\(report.identity.isVATRegistered ? ", inklusive MWST" : "")): "
                    + "\(SwissFormat.chf(report.revenue))."
            )
            let vatNote = report.reachedThresholds.contains(.vatLiability) ? Self.vatTurnoverNote(report) : nil
            if let vatNote { notes.append(vatNote) }
            notes += report.reachedThresholds.map { threshold in
                // Reached by the VAT turnover of the note above, which is not
                // the revenue.
                threshold == .vatLiability && vatNote != nil
                    ? "– \(RevenueThreshold.germanVATTurnoverDescription)"
                    : "– \(threshold.germanDescription)"
            }
        }

        return [sectionTitleBlock(entry, title: "Erfolgsrechnung",
                                  subtitle: "Aufstellung der Einnahmen und Ausgaben, \(report.periodText) · Beträge in CHF")]
            + tableBlocks(rows, table, header: header, continuationTitle: "Erfolgsrechnung (Fortsetzung)")
            + paragraphBlocks(notes)
            + (report.showsCostOfGoods ? costOfGoodsBlocks() : [])
    }

    /// The VAT turnover the VAT threshold counts, where it is not the
    /// revenue above: without the income and the receivables that are not
    /// VAT turnover, and converted to a full year in the year the business
    /// started (MWSTV Art. 9 Abs. 3). Nil when it is the revenue.
    static func vatTurnoverNote(_ report: AnnualReport) -> String? {
        let standing = report.standing
        let leavesOut = standing.vatRevenue != standing.revenue
        guard leavesOut || standing.convertedVATRevenue != nil else { return nil }
        let mark = "«\(CategoryMark.notVATTurnover.germanName)»"
        var text = "MWST-Umsatz \(FiscalCalendar.yearText(report.year))"
        if leavesOut {
            text += " (ohne Einnahmen und Forderungen \(mark))"
        }
        text += ": \(SwissFormat.chf(standing.vatRevenue))"
        if let converted = standing.convertedVATRevenue {
            let start = report.identity.businessStart.map { ", Geschäftsbeginn \(SwissFormat.date($0))" } ?? ""
            text += "; auf ein volles Jahr umgerechnet (Art. 9 Abs. 3 MWSTV\(start)): \(SwissFormat.chf(converted))"
        }
        text += "."
        if leavesOut {
            // A receivable has no category: an invoice counts as its linked
            // payment is booked, a line of the year-end list by its own mark.
            text += " \(mark): die Einnahmen der so gekennzeichneten Kategorien, die am 31. Dezember offenen "
                + "Rechnungen, deren Zahlung in einer dieser Kategorien gebucht und mit der Rechnung verknüpft ist, "
                + "und die so gekennzeichneten Kundenguthaben und angefangenen Arbeiten. Alle übrigen Forderungen "
                + "zählen zum MWST-Umsatz."
        }
        return text
    }

    // MARK: - Form 15a, Ziffern 2 and 3

    static let costOfGoodsTitle = "Für ESTV-Formular 15a, Ziffern 2 und 3"
    static let notDeterminedText = "nicht ermittelt"
    /// Why goods debts (c, d) read «nicht aufgeschlüsselt»: the unpaid
    /// supplier invoices are one total, so the goods debts in it are unknown.
    static let goodsDebtsNotItemisedNote = "«\(notItemisedLabel)»: Die unbezahlten Lieferantenrechnungen sind als "
        + "ein Betrag erfasst, darum sind die Warenschulden darin nicht bekannt; sie sind hier mit 0 gerechnet. "
        + "Die Erfolgsrechnung zählt die Veränderung aller unbezahlten Lieferantenrechnungen."

    /// The revenue of item 3. The app records no VAT on bookings, so for a
    /// VAT-registered business it is the revenue before item 1 e deducts
    /// the VAT, not item 1 f itself.
    static func costOfGoodsRevenueLabel(isVATRegistered: Bool) -> String {
        isVATRegistered ? "Umsatz (Erlös), Ziffer 1 f, inklusive MWST (Ziffer 1 e nicht abgezogen)" : "Umsatz (Erlös), Ziffer 1 f"
    }

    /// The VAT note of items 2 and 3 for a VAT-registered business.
    static let costOfGoodsVATNote = "MWST: Die App trennt die MWST nicht ab. Der Umsatz enthält die MWST, die "
        + "Ziffer 1 e abzieht, und die Zahlungen (b) und die Warenschulden (c, d) enthalten die Vorsteuer, die "
        + "unter d abzuziehen ist. Das Formular verlangt beide ohne MWST; der Waren- und Materialaufwand (e) und "
        + "der Bruttogewinn (Ziffer 3) hier enthalten sie."

    /// Ziffer 2 (Waren- und Materialaufwand) and Ziffer 3 (Bruttogewinn) of
    /// ESTV Form 15a, worked out as the form does (`Form15aCostOfGoods`),
    /// for a year with goods. They break down figures of the income
    /// statement and change none. As in every table of the report, a total
    /// row is the sum of the lines above it ("Zusammen"); the figures the
    /// form subtracts to (2 e, 3) are result rows.
    private func costOfGoodsBlocks() -> [ReportBlock] {
        let figures = report.costOfGoods
        let table = statementTable(amountColumns: 1)
        let header = amountRow("", texts: [yearText], style: .columnHeader)
        let knowsPayments = figures.hasMarkedCategories
        let isComputed = knowsPayments && !figures.isUnreadable
        // Which of the two labels for a missing amount the table shows; each
        // gets its own note.
        var showsNotEntered = false
        var showsNotItemised = false

        /// A stock or goods debt: its amount, or why there is none. Goods
        /// debts are unknown, not missing, when the Kreditoren are entered as
        /// one total (`payables` not nil).
        func balanceText(_ value: Double?, isDebt: Bool = false, payables: Double? = nil) -> String {
            if figures.isUnreadable { return Self.unreadableText }
            if let value { return SwissFormat.amount(value) }
            if isDebt && payables != nil {
                showsNotItemised = true
                return Self.notItemisedLabel
            }
            showsNotEntered = true
            return "nicht erfasst"
        }
        func computed(_ value: Double) -> String {
            isComputed ? SwissFormat.amount(value) : Self.notDeterminedText
        }

        var rows = [
            groupRow("Ziffer 2: Ermittlung des Waren- und Materialaufwandes", table),
            amountRow("a) Waren- und Materialvorräte am Anfang des Jahres",
                      texts: [balanceText(figures.stockAtStart)], style: .line, indent: 10),
            amountRow("b) Zahlungen für Waren- und Materialeinkäufe",
                      texts: [knowsPayments ? SwissFormat.amount(figures.payments) : Self.notDeterminedText],
                      style: .line, indent: 10),
            amountRow("c) Waren- und Materialschulden am Ende des Jahres",
                      texts: [balanceText(figures.goodsDebtsAtEnd, isDebt: true, payables: report.balance.payables)],
                      style: .line, indent: 10),
            amountRow("Zusammen", texts: [computed(figures.subtotal)], style: .total, indent: 10),
        ]
        // d) and its lines stay together, and with e).
        var deductions = [
            amountRow("d) Abzüglich:", texts: [""], style: .line, indent: 10),
            amountRow("Waren- und Materialvorräte am Ende des Jahres",
                      texts: [balanceText(figures.stockAtEnd)], style: .line, indent: 20),
            amountRow("Waren- und Materialschulden am Anfang des Jahres",
                      texts: [balanceText(figures.goodsDebtsAtStart, isDebt: true, payables: report.openingBalance.payables)],
                      style: .line, indent: 20),
        ]
        if report.identity.isVATRegistered {
            deductions.append(amountRow("MWST (Vorsteuerabzug)", texts: ["nicht abgetrennt"], style: .line, indent: 20))
        }
        rows += deductions.map { row in
            var kept = row
            kept.keepsWithNext = true
            return kept
        }
        var revenueRow = amountRow(Self.costOfGoodsRevenueLabel(isVATRegistered: report.identity.isVATRegistered),
                                   texts: [SwissFormat.amount(figures.revenue)], style: .line, indent: 10)
        revenueRow.keepsWithNext = true
        rows += [
            amountRow("e) Waren- und Materialaufwand", texts: [computed(figures.costOfGoods)], style: .result),
            groupRow("Ziffer 3: Bruttogewinn", table),
            revenueRow,
            amountRow("abzüglich Waren- und Materialaufwand, Ziffer 2 e", texts: [computed(figures.costOfGoods)],
                      style: .line, indent: 10),
            amountRow("Bruttogewinn (Ziffer 1 f abzüglich Ziffer 2 e)", texts: [computed(figures.grossProfit)],
                      style: .result),
        ]

        var notes: [String] = []
        let markName = "«\(CategoryMark.goodsAndMaterials.germanName)»"
        if !knowsPayments {
            notes.append(
                "Zahlungen für Waren- und Materialeinkäufe (b): Keine Ausgabenkategorie ist als \(markName) "
                    + "gekennzeichnet, darum kennt die App diese Zahlungen nicht. Der Waren- und Materialaufwand (e) "
                    + "und der Bruttogewinn (Ziffer 3) sind nicht ermittelt."
            )
        } else if figures.paymentCategories.isEmpty {
            notes.append(
                "Zahlungen für Waren- und Materialeinkäufe (b): die Ausgaben der als \(markName) gekennzeichneten "
                    + "Kategorien; \(yearText) keine."
            )
        } else {
            notes.append(
                "Zahlungen für Waren- und Materialeinkäufe (b): die Ausgaben der als \(markName) gekennzeichneten "
                    + "Kategorien: "
                    + figures.paymentCategories.map { "«\($0)»" }.joined(separator: ", ") + "."
            )
        }
        notes.append(
            report.identity.isVATRegistered
                ? Self.costOfGoodsVATNote
                : "MWST: Die App trennt die Vorsteuer nicht ab. Die Zahlungen (b) und die Warenschulden (c, d) zählen "
                    + "mit der MWST, die sie enthalten; ohne MWST-Registrierung gibt es keinen Vorsteuerabzug."
        )
        notes.append(
            "Umsatz (Erlös), Ziffer 1 f: die Einnahmen-Buchungen, die Naturalbezüge und die Veränderung der "
                + "Kundenguthaben und der angefangenen Arbeiten"
                + (report.current.disposalGain != 0 ? ", ohne Gewinne aus Anlageabgängen" : "")
                + ". Andere Geschäftserträge, die das Formular unter Ziffer 4 verlangt, sind darin enthalten, wenn "
                + "sie als Einnahmen gebucht sind."
        )
        if figures.isUnreadable {
            notes.append(
                "Die Bilanzwerte \(Self.unreadableYearsText(report)) sind nicht lesbar; der Waren- und "
                    + "Materialaufwand (e) und der Bruttogewinn (Ziffer 3) sind darum nicht ermittelt."
            )
        } else {
            // A stock or goods debt not entered counts as 0 here and in the
            // income statement. Goods debts inside Kreditoren entered as one
            // total count as 0 here, while the income statement counts the
            // change of the whole total.
            if showsNotEntered {
                notes.append("«nicht erfasst»: mit 0 gerechnet, wie in der Erfolgsrechnung.")
            }
            if showsNotItemised {
                notes.append(Self.goodsDebtsNotItemisedNote)
            }
        }

        return [subheadingBlock(Self.costOfGoodsTitle, keepWithNext: true)]
            + tableBlocks(rows, table, header: header, continuationTitle: "\(Self.costOfGoodsTitle) (Fortsetzung)",
                          keepsGroupsTogether: true)
            + paragraphBlocks(notes)
    }

    // MARK: - 2 Balance sheet

    private func balanceSheetBlocks(_ entry: ReportContentsEntry) -> [ReportBlock] {
        let balance = report.balance
        let opening = report.openingBalance
        let showsPrevious = report.showsPreviousBalance
        let table = statementTable(amountColumns: showsPrevious ? 2 : 1)
        let header = amountRow(
            "", texts: [yearEndText] + (showsPrevious ? ["31.12.\(previousYearText)"] : []), style: .columnHeader
        )

        /// A sheet whose stored figures cannot be read prints every figure
        /// as «nicht lesbar», except the fixed assets.
        func values(_ value: (BalanceSheet) -> Double?, style: ReportRow.Style = .line, label: String,
                    indent: CGFloat = 10, fromInputs: Bool = true) -> ReportRow {
            let sheets = showsPrevious ? [balance, opening] : [balance]
            return amountRow(
                label,
                texts: sheets.map { sheet in
                    if fromInputs, sheet.isUnreadable { return Self.unreadableText }
                    return value(sheet).map(SwissFormat.amount) ?? "nicht erfasst"
                },
                style: style, indent: indent
            )
        }

        // Work in progress, other receivables and the stock only where there
        // are any.
        let lists = report.yearEndLists
        let showsWorkInProgress = balance.workInProgress != 0 || !lists.workInProgress.lines.isEmpty
            || (showsPrevious && opening.workInProgress != 0)
        let showsOtherReceivables = balance.otherReceivables != 0 || !lists.otherReceivables.lines.isEmpty
            || (showsPrevious && opening.otherReceivables != 0)

        var rows = [
            groupRow("Aktiven", table),
            groupRow("Umlaufvermögen", table, indent: 10),
            values({ $0.liquidAssets }, label: "Flüssige Mittel", indent: 20),
            values({ $0.receivables }, label: "Kundenguthaben", indent: 20),
        ]
        if showsWorkInProgress {
            rows.append(values({ $0.workInProgress }, label: "Angefangene Arbeiten", indent: 20))
        }
        if showsOtherReceivables {
            rows.append(values({ $0.otherReceivables }, label: "Übrige Forderungen", indent: 20))
        }
        if showsStock {
            rows.append(values({ $0.stock }, label: "Waren- und Materialvorräte", indent: 20))
        }
        rows += [
            values({ $0.currentAssets }, style: .subtotal, label: "Total Umlaufvermögen"),
            groupRow("Anlagevermögen", table, indent: 10),
            values({ $0.fixedAssets }, label: "Anlagen gemäss Anlageverzeichnis", indent: 20, fromInputs: false),
            values({ $0.fixedAssets }, style: .subtotal, label: "Total Anlagevermögen", fromInputs: false),
            values({ $0.totalAssets }, style: .total, label: "Total Aktiven", indent: 0),
            groupRow("Passiven", table),
            groupRow("Fremdkapital", table, indent: 10),
            values({ $0.payables }, label: "Unbezahlte Lieferantenrechnungen", indent: 20),
            values({ $0.liabilities }, label: "Darlehen und übrige Verbindlichkeiten", indent: 20),
            values({ $0.debt }, style: .subtotal, label: "Total Fremdkapital"),
            values({ $0.equity }, style: .subtotal, label: "Eigenkapital"),
            values({ $0.totalLiabilitiesAndEquity }, style: .total, label: "Total Passiven", indent: 0),
        ]

        var notes: [String] = []
        let stockMissing = showsStock && ((balance.stock == nil && !balance.isUnreadable)
            || (showsPrevious && opening.stock == nil && !opening.isUnreadable))
        if (balance.missingInputs > 0 && !balance.isUnreadable)
            || (showsPrevious && opening.missingInputs > 0 && !opening.isUnreadable) || stockMissing {
            notes.append("«nicht erfasst»: Wert nicht eingegeben, mit 0 gerechnet.")
        }
        if balance.isUnreadable || (showsPrevious && opening.isUnreadable) {
            notes.append(Self.unreadableNote)
        }
        notes.append(
            "Kundenguthaben: gemäss Abschnitt "
                + "\(sectionNumber(.receivables)). Flüssige Mittel, \(showsWorkInProgress ? "angefangene Arbeiten, " : "")"
                + "\(showsOtherReceivables ? "übrige Forderungen, " : "")"
                + "\(showsStock ? "Waren- und Materialvorräte, " : "")unbezahlte Lieferantenrechnungen und Darlehen: gemäss "
                + "Aufstellungen per \(yearEndText) (Abschnitt \(sectionNumber(.yearEndLists))). Anlagen: "
                + "Buchwerte gemäss Anlageverzeichnis (Abschnitt 4). Das Eigenkapital ergibt sich aus den Aktiven "
                + "abzüglich Fremdkapital; der Nachweis steht in Abschnitt 3."
        )
        if showsPrevious, opening.source == .openingInputs {
            notes.append("Vorjahresspalte: Eröffnungswerte per 01.01.\(yearText).")
        }
        if showsPrevious, opening.stockIsOpeningValue {
            notes.append(
                "Vorjahresspalte, Waren- und Materialvorräte: Eröffnungswert per 01.01.\(yearText); die "
                    + "Jahresendwerte \(previousYearText) enthalten keine Waren- und Materialvorräte."
            )
        }

        return [sectionTitleBlock(entry, title: "Bilanz",
                                  subtitle: "Aufstellung der Vermögenslage per \(yearEndText) · Beträge in CHF")]
            + tableBlocks(rows, table, header: header, continuationTitle: "Bilanz (Fortsetzung)")
            + paragraphBlocks(notes)
    }

    // MARK: - 3 Private withdrawals and contributions, equity

    private func privateStatementBlocks(_ entry: ReportContentsEntry) -> [ReportBlock] {
        let statement = report.privateStatement
        let table = ReportTable(fontSize: 8, [(54, .leading), (52, .leading), (nil, .leading), (84, .trailing)],
                                singleLine: [0, 1])
        let header = ReportRow(
            cells: ["Datum", "Beleg-Nr.", "Text", "Betrag"].map { ReportCell(text: $0) }, style: .columnHeader
        )

        func entryRow(_ entry: PrivateEntry) -> ReportRow {
            ReportRow(cells: [
                ReportCell(text: entry.date.map(SwissFormat.date) ?? ""),
                ReportCell(text: entry.voucherLabel ?? ""),
                ReportCell(text: entry.germanText),
                ReportCell(text: SwissFormat.amount(entry.amount)),
            ], style: .line)
        }

        var rows = [groupRow("Privatentnahmen", table)]
        if statement.withdrawals.isEmpty { rows.append(mutedRow("Keine Privatentnahmen", table)) }
        rows += statement.withdrawals.map(entryRow)
        rows.append(spanningTotal("Total Privatentnahmen", SwissFormat.amount(statement.totalWithdrawals), table))
        rows.append(groupRow("Privateinlagen", table))
        if statement.contributions.isEmpty { rows.append(mutedRow("Keine Privateinlagen", table)) }
        rows += statement.contributions.map(entryRow)
        rows.append(spanningTotal("Total Privateinlagen", SwissFormat.amount(statement.totalContributions), table))

        let equity = report.equity
        let equityTable = statementTable(amountColumns: 1)
        // An equity whose figures cannot be read is printed as such, and so
        // is everything calculated from it; without both ends there is no
        // difference to show.
        func equityText(_ amount: Double, unreadable: Bool) -> String {
            unreadable ? Self.unreadableText : SwissFormat.amount(amount)
        }
        var equityRows = [
            amountRow("Eigenkapital per 01.01.\(yearText)",
                      texts: [equityText(equity.openingEquity, unreadable: equity.openingIsUnreadable)], style: .line),
            amountRow(resultLabel(equity.result, nil), [equity.result], style: .line),
            amountRow("Privateinlagen", [equity.contributions], style: .line),
            amountRow("Privatentnahmen", [-equity.withdrawals], style: .line),
            amountRow("Eigenkapital per \(yearEndText) (rechnerisch)",
                      texts: [equityText(equity.closingCalculated, unreadable: equity.openingIsUnreadable)], style: .total),
            amountRow("Eigenkapital per \(yearEndText) gemäss Bilanz",
                      texts: [equityText(equity.closingPerBalanceSheet, unreadable: equity.closingIsUnreadable)], style: .line),
        ]
        if !equity.isUnknown {
            equityRows.append(amountRow("Differenz", [equity.difference], style: .result))
        }

        var notes = [
            report.openingBalance.source == .openingInputs
                ? "Eigenkapital per 01.01.\(yearText): aus den Eröffnungswerten per 01.01.\(yearText)."
                : "Eigenkapital per 01.01.\(yearText): gemäss Bilanz per 31.12.\(previousYearText).",
        ]
        if report.openingBalance.stockIsOpeningValue {
            notes.append(
                "Die Waren- und Materialvorräte darin sind der Eröffnungswert per 01.01.\(yearText), denn die "
                    + "Jahresendwerte \(previousYearText) enthalten keine. Das Eigenkapital per 01.01.\(yearText) "
                    + "ist darum um diesen Wert höher als im Abschluss \(previousYearText)."
            )
        }
        if equity.isUnknown {
            notes.append(
                "Der Eigenkapitalnachweis ist nicht möglich: Die Bilanzwerte \(Self.unreadableYearsText(report)) sind "
                    + "nicht lesbar. Eine Differenz lässt sich darum weder berechnen noch als Privatentnahme oder "
                    + "Privateinlage ausweisen."
            )
        } else if equity.isDifferenceTreatedAsPrivate, equity.unexplainedDifference != 0 {
            notes.append(
                "Die Differenz von \(SwissFormat.chf(abs(equity.unexplainedDifference))) ist als "
                    + (equity.unexplainedDifference < 0 ? "Privatentnahme" : "Privateinlage")
                    + " (Saldo, rechnerisch ermittelt) ausgewiesen."
            )
        } else if !equity.isReconciled {
            notes.append(
                "Die Differenz ist nicht erklärt. Sie weist auf nicht erfasste Privatentnahmen oder "
                    + "Privateinlagen oder auf unvollständige Bilanzwerte hin."
            )
        }
        if statement.withdrawals.contains(where: { if case .vehiclePrivateShare = $0.source { return true } else { return false } }) {
            notes.append("Privatanteil Fahrzeug: Pauschale gemäss Anlageverzeichnis (Abschnitt 4).")
        }
        if statement.withdrawals.contains(where: { if case .ownGoodsUse = $0.source { return true } else { return false } }) {
            notes.append(
                "Naturalbezüge: Waren aus dem eigenen Geschäft für den Privatbedarf; in der Erfolgsrechnung "
                    + "(Abschnitt 1) als Ertrag (vgl. ESTV-Formular 15a, Ziffer 1 b)."
            )
        } else if report.ownGoodsUseFigure == .itemised([]), !report.balance.isUnreadable {
            notes.append("Naturalbezüge aus dem eigenen Geschäft \(yearText): keine.")
        }

        return [sectionTitleBlock(entry, title: "Privatentnahmen und Privateinlagen",
                                  subtitle: "mit Eigenkapitalnachweis, \(report.periodText) · Beträge in CHF")]
            + tableBlocks(rows, table, header: header, continuationTitle: "Privatentnahmen und Privateinlagen (Fortsetzung)")
            + [subheadingBlock("Eigenkapitalnachweis", keepWithNext: true)]
            + tableBlocks(equityRows, equityTable, header: nil, continuationTitle: "Eigenkapitalnachweis (Fortsetzung)")
            + paragraphBlocks(notes)
    }

    /// The note on the flat private share, with the rate and minimum in
    /// force in the report's year (`VehiclePrivateShareRates`), and the
    /// previous year's rate when its column shows a share at another rate.
    static func vehicleShareNote(for report: AnnualReport) -> String {
        let year = report.year
        var rate = VehiclePrivateShareRates.germanRateText(forYear: year)
        if (report.previous?.vehiclePrivateShare ?? 0) > 0 {
            let previousRate = VehiclePrivateShareRates.germanRateText(forYear: year - 1)
            if previousRate != rate { rate += " (\(FiscalCalendar.yearText(year - 1)): \(previousRate))" }
        }
        return "Privatanteil Fahrzeug: Pauschale von \(rate) des Kaufpreises ohne MWST pro Monat, mindestens "
            + "\(VehiclePrivateShareRates.germanMinimumText(forYear: year)) pro Monat (ESTV-Merkblatt N 1/2007, "
            + "Ziffer 5), für die Monate der geschäftlichen Nutzung; in der Erfolgsrechnung als Minderung des "
            + "Aufwands, in Abschnitt 3 als Privatentnahme."
    }

    /// Added when an asset's share is taken from a price that includes VAT.
    static let vehicleShareVATNote =
        "Ist der Anschaffungswert eines Fahrzeugs inklusive MWST erfasst, ist die Basis des Privatanteils "
        + "der Anschaffungswert ohne die MWST zum Normalsatz am Kaufdatum (beim Fahrzeug vermerkt)."

    /// The asset row's note on its private share, with the base when the VAT
    /// was taken out of the cost.
    static func vehicleShareRowNote(_ row: AssetScheduleRow, yearText: String) -> String {
        var text = "Privatanteil \(yearText): \(SwissFormat.chf(row.vehiclePrivateShare)) (Pauschale"
        if let base = row.vehiclePrivateShareBase, base != row.cost {
            text += " auf \(SwissFormat.chf(base)) ohne MWST"
        }
        return text + ", Abschnitt 3)"
    }

    // MARK: - 4 Asset register and depreciation

    private func assetScheduleBlocks(_ entry: ReportContentsEntry) -> [ReportBlock] {
        let schedule = report.schedule
        let totals = report.scheduleTotals
        let table = ReportTable(fontSize: 8, [
            (nil, .leading), (60, .trailing), (60, .trailing), (60, .trailing), (60, .trailing), (60, .trailing),
        ])
        let header = ReportRow(cells: [
            "Anlage", "Buchwert 01.01.", "Zugang", "Abgang", "Abschreibung", "Buchwert 31.12.",
        ].map { ReportCell(text: $0) }, style: .columnHeader)
        let rules = report.firstYearRules
        let marksProRata = rules.count > 1

        var rows: [ReportRow] = []
        if schedule.isEmpty { rows.append(mutedRow("Keine Anlagen im Geschäftsjahr", table)) }
        for row in schedule {
            var summary = "\(row.classLabelGerman) · \(row.methodText) · Anschaffung \(SwissFormat.date(row.purchaseDate))"
                + " · Anschaffungswert \(SwissFormat.amount(row.cost))"
            if marksProRata, row.firstYearRule == .proRataMonths { summary += " · pro rata" }
            if row.exceedsNormalRate { summary += " *" }
            if row.classIsInferred { summary += " °" }
            var notes = [summary]
            if let note = row.disposalNote {
                var text = note
                if let result = row.gainOrLoss {
                    text += "; Buchwert bei Abgang \(SwissFormat.amount(row.disposal)), "
                        + (result >= 0 ? "Gewinn \(SwissFormat.amount(result))" : "Verlust \(SwissFormat.amount(-result))")
                }
                notes.append(text)
            }
            if row.vehiclePrivateShare > 0 {
                notes.append(Self.vehicleShareRowNote(row, yearText: yearText))
            }
            rows.append(ReportRow(cells: [
                ReportCell(text: row.name.isEmpty ? "–" : row.name),
                ReportCell(text: lineAmount(row.opening)),
                ReportCell(text: lineAmount(row.addition)),
                ReportCell(text: lineAmount(row.disposal)),
                ReportCell(text: lineAmount(row.depreciation)),
                ReportCell(text: lineAmount(row.closing)),
            ], style: .line))
            rows += notes.map { detailRow($0, table) }
        }
        rows.append(ReportRow(cells: [
            ReportCell(text: "Total"),
            ReportCell(text: SwissFormat.amount(totals.opening)),
            ReportCell(text: SwissFormat.amount(totals.addition)),
            ReportCell(text: SwissFormat.amount(totals.disposal)),
            ReportCell(text: SwissFormat.amount(totals.depreciation)),
            ReportCell(text: SwissFormat.amount(totals.closing)),
        ], style: .total))

        var notes = [
            "Abschreibungssätze: Normalsätze gemäss ESTV-Merkblatt A 1995 «Abschreibungen auf dem Anlagevermögen "
                + "geschäftlicher Betriebe». Degressiv: Satz auf dem Buchwert, bis auf einen Erinnerungswert von "
                + "CHF 1; linear: halber Satz auf dem Anschaffungswert. Die Abschreibungen entsprechen der "
                + "Erfolgsrechnung, die Buchwerte per 31.12. den Anlagen der Bilanz.",
        ]
        let classes = AssetClass.allCases.filter { assetClass in
            schedule.contains { $0.classLabelGerman == assetClass.germanLabel }
        }
        for assetClass in classes where assetClass != .custom {
            notes.append(
                "\(assetClass.germanLabel): \(assetClass.estvCategoryGerman), Normalsatz "
                    + "\(SwissFormat.percent(assetClass.normalDegressiveRate)) degressiv / "
                    + "\(SwissFormat.percent(assetClass.normalLinearRate)) linear."
            )
        }
        if classes.contains(.custom) {
            notes.append("\(AssetClass.custom.germanLabel): Satz ohne Normalsatz des Merkblatts.")
        }
        if marksProRata {
            for rule in rules {
                notes.append(
                    (rule == .proRataMonths ? "Anlagen mit Vermerk «pro rata»: " : "Übrige Anlagen: ")
                        + rule.germanDescription
                )
            }
        } else if let rule = rules.first {
            notes.append("Anschaffungs- und Abgangsjahr: \(rule.germanDescription)")
        }
        if schedule.contains(where: { $0.vehiclePrivateShare > 0 }) {
            notes.append(Self.vehicleShareNote(for: report))
        }
        if schedule.contains(where: { $0.vehiclePrivateShare > 0 && $0.vehiclePrivateShareBase != $0.cost }) {
            notes.append(Self.vehicleShareVATNote)
        }
        if schedule.contains(where: \.exceedsNormalRate) {
            notes.append("* Satz über dem Normalsatz: Die Steuerverwaltung kann den Mehrbetrag aufrechnen (Art. 28 DBG).")
        }
        if schedule.contains(where: \.classIsInferred) {
            notes.append("° Anlageklasse aus dem Abschreibungssatz abgeleitet (Anlage vor Version 2.0 erfasst).")
        }

        return [sectionTitleBlock(entry, title: "Anlageverzeichnis und Abschreibungstabelle",
                                  subtitle: "Geschäftsjahr \(yearText) · Beträge in CHF")]
            + tableBlocks(rows, table, header: header, continuationTitle: "Anlageverzeichnis (Fortsetzung)")
            + paragraphBlocks(notes)
            + assetSummaryBlocks()
    }

    static let assetSummaryTitle = "Für ESTV-Formular 15a, Ziffern 8 m, 8 n und 9 (Abschreibungstabelle)"

    /// The asset schedule summed by the columns of ESTV Form 15a, Ziffer 9
    /// (`Form15aAssetSummary`), and the depreciation for Ziffern 8 m and
    /// 8 n; none without assets. Printed at the end of the asset schedule.
    /// Rows 9.4 and 9.7 are worked out from the rows above, not their sum,
    /// so they are subtotals, never totals.
    func assetSummaryBlocks() -> [ReportBlock] {
        let summary = report.assetSummary
        guard !summary.isEmpty else { return [] }
        let columns = summary.columns
        let table = ReportTable(fontSize: 8, [(nil, .leading)] + Array(repeating: (84, .trailing), count: columns.count))
        let header = ReportRow(
            cells: [ReportCell(text: "")] + columns.map { ReportCell(text: $0.column.germanTitle) }, style: .columnHeader
        )
        func row(_ label: String, style: ReportRow.Style = .line, _ text: (Form15aAssetSummary.Column) -> String) -> ReportRow {
            ReportRow(cells: [ReportCell(text: label)] + columns.map { ReportCell(text: text($0)) }, style: style)
        }
        let rows = [
            row("9.1 Buchwert zu Beginn Geschäftsjahr") { SwissFormat.amount($0.opening) },
            row("9.2 Zugänge") { SwissFormat.amount($0.additions) },
            row("9.3 Abgänge") { SwissFormat.amount($0.disposals) },
            row("9.4 Buchwert vor Abschreibung (9.1 + 9.2 − 9.3)", style: .subtotal) {
                SwissFormat.amount($0.beforeDepreciation)
            },
            row("9.5 Verbuchte Abschreibung") { SwissFormat.amount($0.depreciation) },
            row("9.6 Abschreibung in % (von 9.4)") { $0.ratePercent.map(SwissFormat.percent) ?? "–" },
            row("9.7 Buchwert Ende Geschäftsjahr", style: .subtotal) { SwissFormat.amount($0.closing) },
        ]

        var notes = [
            "Ziffer 8 m, Autokosten – Abschreibung (Spalte Fahrzeuge): \(SwissFormat.chf(summary.vehicleDepreciation)). "
                + "Ziffer 8 n, Abschreibung auf der Betriebseinrichtung (übrige Spalten): "
                + "\(SwissFormat.chf(summary.otherDepreciation)).",
        ]
        if columns.contains(where: { $0.column == .fittings || $0.column == .furniture }) {
            notes.append("Einrichtungen und Mobilien stehen im Formular unter den Ziffern 9.8 bis 9.14.")
        }
        if summary.column(.unassigned) != nil {
            // "°" refers to the note of the asset schedule, which only an
            // asset with a class derived from its rate brings.
            let derivedMark = report.schedule.contains(where: \.classIsInferred) ? " °" : ""
            notes.append(
                "«\(Form15aAssetColumn.unassigned.germanTitle)»: Anlagen, deren Klasse keiner Spalte des Formulars "
                    + "eindeutig entspricht (Informatik, Software und immaterielle Anlagen, eigener Satz, aus dem Satz "
                    + "abgeleitete Klasse\(derivedMark)). Sie sind im Formular selbst einer Spalte zuzuordnen; ihre "
                    + "Abschreibung ist hier in Ziffer 8 n gezählt."
            )
        }
        return [subheadingBlock(Self.assetSummaryTitle, keepWithNext: true)]
            + tableBlocks(rows, table, header: header, continuationTitle: "\(Self.assetSummaryTitle) (Fortsetzung)")
            + paragraphBlocks(notes)
    }

    // MARK: - 5 Receivables

    private func receivablesBlocks(_ entry: ReportContentsEntry) -> [ReportBlock] {
        let list = report.receivables
        let table = ReportTable(fontSize: 8, [
            (78, .leading), (nil, .leading), (60, .leading), (56, .leading), (84, .trailing),
        ], singleLine: [0, 2, 3])
        let header = ReportRow(cells: [
            "Rechnung", "Kunde", "Datum", "Fällig", "Betrag",
        ].map { ReportCell(text: $0) }, style: .columnHeader)

        var rows = list.invoices.map { invoice in
            ReportRow(cells: [
                ReportCell(text: invoice.number),
                ReportCell(text: invoice.client.isEmpty ? "–" : invoice.client),
                ReportCell(text: SwissFormat.date(invoice.invoiceDate)),
                ReportCell(text: invoice.dueDate.map(SwissFormat.date) ?? "–"),
                ReportCell(text: SwissFormat.amount(invoice.amount)),
            ], style: .line)
        }
        // Customer receivables not invoiced through the app follow the
        // invoices under a grey label (a group heading would start a new
        // sum), their lines indented below it.
        switch list.customerReceivables {
        case .notEntered:
            break
        case .notItemised(let total):
            rows.append(ReportRow(cells: [
                ReportCell(text: "Kundenguthaben ohne Rechnung aus der App, \(Self.notItemisedLabel)", span: 4),
                ReportCell(text: SwissFormat.amount(total)),
            ], style: .line))
        case .itemised(let lines):
            if !lines.isEmpty {
                rows.append(ReportRow(
                    cells: [ReportCell(text: "Kundenguthaben ohne Rechnung aus der App", span: table.columns.count)],
                    style: .muted
                ))
                rows += lines.map { line in
                    ReportRow(cells: [
                        Self.lineCell(line, span: 4),
                        ReportCell(text: SwissFormat.amount(line.amount)),
                    ], style: .line, indent: 10)
                }
            }
        }
        if rows.isEmpty { rows.append(mutedRow("Keine Kundenguthaben per \(yearEndText)", table)) }
        rows.append(spanningTotal("Total Kundenguthaben", SwissFormat.amount(list.total), table))

        var notes = [
            "Rechnungen, die am \(yearEndText) ausgestellt, nicht storniert und noch nicht bezahlt waren, und "
                + "Kundenguthaben ohne Rechnung aus der App gemäss Aufstellung. Das Total entspricht den "
                + "Kundenguthaben der Bilanz.",
        ]
        if list.customerReceivables.isNotItemised {
            notes.append(Self.notItemisedNote)
        }
        if list.untrackedInvoiceCount > 0 {
            notes.append(
                "Nicht enthalten: \(list.untrackedInvoiceCount) vor Version 2.0 archivierte Rechnung(en) ohne "
                    + "erfassten Zahlungsstatus."
            )
        }

        return [sectionTitleBlock(entry, title: "Kundenguthaben",
                                  subtitle: "Offene Kundenguthaben per \(yearEndText) · Beträge in CHF")]
            + tableBlocks(rows, table, header: header, continuationTitle: "Kundenguthaben (Fortsetzung)")
            + paragraphBlocks(notes)
    }

    // MARK: - 6 Year-end lists

    static let yearEndListsTitle = "Guthaben und Schulden"
    static let yearEndListsWithStockTitle = "Vorräte, Guthaben und Schulden"
    static let unreadableText = "nicht lesbar"
    static let unreadableNote = "«nicht lesbar»: Die gespeicherten Bilanzwerte können von dieser Version der App "
        + "nicht gelesen werden. Sie sind unverändert aufbewahrt; die betroffenen Werte und Totale sind unbekannt."

    /// The years whose stored balance-sheet figures this report cannot read.
    static func unreadableYearsText(_ report: AnnualReport) -> String {
        Set([report.balance, report.openingBalance].filter(\.isUnreadable).map(\.storedYear))
            .sorted().map(FiscalCalendar.yearText).joined(separator: ", ")
    }
    static let notItemisedLabel = "nicht aufgeschlüsselt"
    static let notItemisedNote = "«nicht aufgeschlüsselt»: als ein Betrag erfasst, bevor die App Aufstellungen "
        + "führte; die einzelnen Positionen sind nicht erfasst."

    /// A line of a year-end list: its name, with the note in grey below, and
    /// the marks for goods debts and for receivables that are not VAT turnover.
    private static func lineCell(_ line: BalanceSheetLine, span: Int = 1) -> ReportCell {
        var details = line.note.isEmpty ? [] : [line.note]
        if let kind = line.payableKind { details.append(kind.germanLabel) }
        if line.isNotVATTurnover { details.append(CategoryMark.notVATTurnover.germanName) }
        return ReportCell(text: line.name.isEmpty ? "–" : line.name, details: details, span: span)
    }

    /// Bank and cash, work in progress, other receivables, the stock, payables
    /// and loans on 31 December, each list with its total, which is the
    /// balance-sheet line of the same name.
    private func yearEndListsBlocks(_ entry: ReportContentsEntry) -> [ReportBlock] {
        let lists = report.yearEndLists
        let table = ReportTable(fontSize: 8, [(nil, .leading), (84, .trailing)])
        let header = ReportRow(cells: ["Position", "Betrag"].map { ReportCell(text: $0) }, style: .columnHeader)

        var rows: [ReportRow] = []
        var hasMissing = false
        func append(_ title: String, _ figure: BalanceSheetFigure) {
            rows.append(groupRow(title, table))
            if lists.isUnreadable {
                rows.append(mutedRow("Nicht lesbar", table))
                rows.append(spanningTotal("Total \(title)", Self.unreadableText, table))
                return
            }
            switch figure {
            case .notEntered:
                hasMissing = true
                rows.append(mutedRow("Nicht erfasst", table))
                rows.append(spanningTotal("Total \(title)", "nicht erfasst", table))
            case .notItemised(let total):
                rows.append(ReportRow(cells: [
                    ReportCell(text: "\(title), \(Self.notItemisedLabel)"),
                    ReportCell(text: SwissFormat.amount(total)),
                ], style: .line, indent: 10))
                rows.append(spanningTotal("Total \(title)", SwissFormat.amount(total), table))
            case .itemised(let lines):
                if lines.isEmpty { rows.append(mutedRow("Keine", table)) }
                rows += lines.map { line in
                    ReportRow(cells: [Self.lineCell(line), ReportCell(text: SwissFormat.amount(line.amount))], style: .line, indent: 10)
                }
                rows.append(spanningTotal("Total \(title)", SwissFormat.amount(figure.total ?? 0), table))
            }
        }

        append("Flüssige Mittel", lists.liquidAssets)
        if !lists.workInProgress.lines.isEmpty { append("Angefangene Arbeiten", lists.workInProgress) }
        if !lists.otherReceivables.lines.isEmpty { append("Übrige Forderungen", lists.otherReceivables) }
        if showsStock { append("Waren- und Materialvorräte", lists.stock) }
        append("Unbezahlte Lieferantenrechnungen", lists.payables)
        if !lists.isUnreadable, lists.payables.lines.contains(where: { $0.payableKind == .goodsAndMaterials }) {
            rows.append(ReportRow(cells: [
                ReportCell(text: "davon Warenschulden (ESTV-Formular 15a, Ziffer 2 c)"),
                ReportCell(text: SwissFormat.amount(lists.payables.goodsDebts ?? 0)),
            ], style: .line, indent: 10))
        }
        append("Darlehen und übrige Verbindlichkeiten", lists.liabilities)

        var notes = [
            "Jedes Total entspricht der Position gleichen Namens in der Bilanz (Abschnitt "
                + "\(sectionNumber(.balanceSheet))). Kundenguthaben: Abschnitt "
                + "\(sectionNumber(.receivables)); Anlagen: Anlageverzeichnis (Abschnitt "
                + "\(sectionNumber(.assetSchedule))).",
        ]
        // A stock stated as none is part of the complete year-end lists
        // (ESTV Wegleitung 15b); one not entered is left out, as before.
        if !showsStock, !lists.isUnreadable, lists.stock == .itemised([]) {
            notes.append("Waren- und Materialvorräte per \(yearEndText): keine.")
        }
        if !lists.notItemised.isEmpty { notes.append(Self.notItemisedNote) }
        if hasMissing { notes.append("«nicht erfasst»: Wert nicht eingegeben, in der Bilanz mit 0 gerechnet.") }
        if lists.isUnreadable { notes.append(Self.unreadableNote) }

        return [sectionTitleBlock(entry, title: yearEndListsTitle,
                                  subtitle: "Aufstellungen per \(yearEndText) · Beträge in CHF")]
            + tableBlocks(rows, table, header: header, continuationTitle: "\(yearEndListsTitle) (Fortsetzung)",
                          keepsGroupsTogether: true)
            + paragraphBlocks(notes)
    }

    // MARK: - 7 Logbook

    private func logbookBlocks(_ entry: ReportContentsEntry) -> [ReportBlock] {
        let logbook = report.logbook
        let table = ReportTable(fontSize: 8, [
            (54, .leading), (52, .leading), (nil, .leading), (58, .trailing), (72, .trailing),
        ], singleLine: [0, 1])
        let header = ReportRow(cells: [
            "Datum", "Beleg-Nr.", "Fahrt", "Kilometer", "Betrag",
        ].map { ReportCell(text: $0) }, style: .columnHeader)

        var rows = logbook.trips.map { trip in
            let route = trip.tripDetails.isEmpty ? trip.text : trip.tripDetails
            let details = trip.tripDetails.isEmpty || trip.text.isEmpty ? [] : [trip.text]
            return ReportRow(cells: [
                ReportCell(text: SwissFormat.date(trip.date)),
                ReportCell(text: trip.voucherLabel ?? ""),
                ReportCell(text: route, details: details),
                ReportCell(text: SwissFormat.decimal(trip.kilometres, maxFractionDigits: 1)),
                ReportCell(text: SwissFormat.amount(trip.amount)),
            ], style: .line)
        }
        rows.append(ReportRow(cells: [
            ReportCell(text: "Total (\(logbook.tripCount) \(logbook.tripCount == 1 ? "Fahrt" : "Fahrten"))", span: 3),
            ReportCell(text: SwissFormat.decimal(logbook.totalKilometres, maxFractionDigits: 1)),
            ReportCell(text: SwissFormat.amount(logbook.totalAmount)),
        ], style: .total))

        return [sectionTitleBlock(entry, title: "Fahrtenbuch",
                                  subtitle: "Geschäftsfahrten \(yearText): Fahrzeugaufwand mit Kilometerangabe · Beträge in CHF")]
            + tableBlocks(rows, table, header: header, continuationTitle: "Fahrtenbuch (Fortsetzung)")
    }

    // MARK: - 8 Confirmation

    private func confirmationBlocks(_ entry: ReportContentsEntry) -> [ReportBlock] {
        let title = sectionTitleBlock(entry, title: "Bestätigung", subtitle: "")
        let name = report.identity.ownerName.isEmpty ? report.identity.displayName : report.identity.ownerName
        return [title, block(.signature(name: name), height: Self.signatureHeight)]
    }

    static let signatureHeight: CGFloat = 104

    // MARK: - Appendix: journal

    /// The sentence that says how the journal's sums relate to the income
    /// statement. The parenthesis names the lines of the statement that do not
    /// come from bookings, each as the statement prints it, so the note
    /// explains exactly the difference that this report has.
    nonisolated static func journalReconciliationNote(revenueLines: [ReportLine], expenseLines: [ReportLine]) -> String {
        let sentence = "Die Summen der Einnahmen und Ausgaben entsprechen den gebuchten Erträgen und Aufwänden der Erfolgsrechnung"
        let derived = (revenueLines + expenseLines).filter { line in
            switch line.kind {
            case .income, .expense: return false
            default: return true
            }
        }
        // "./." only marks the sign of a line in the statement.
        let names = derived.map { $0.germanLabel.replacingOccurrences(of: "./. ", with: "") }
        guard let last = names.last else { return sentence + "." }
        let list = names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " und " + last
        return sentence + " (ohne \(list))."
    }

    private func journalBlocks(_ entry: ReportContentsEntry) -> [ReportBlock] {
        let journal = report.journal
        let totals = report.journalTotals
        let table = ReportTable(fontSize: 7.5, [
            (44, .leading), (50, .leading), (nil, .leading), (66, .leading), (74, .leading),
            (52, .trailing), (52, .trailing), (52, .trailing),
        ], singleLine: [0, 1])
        let header = ReportRow(cells: [
            "Beleg-Nr.", "Datum", "Text", "Gegenpartei", "Kategorie", "Einnahmen", "Ausgaben", "Privat",
        ].map { ReportCell(text: $0) }, style: .columnHeader)

        var rows = journal.map { booking -> ReportRow in
            var details: [String] = []
            if booking.isForeignCurrency {
                var text = "\(booking.currencyCode) \(SwissFormat.amount(booking.originalAmount))"
                if let rate = booking.exchangeRate {
                    text += " · Kurs \(SwissFormat.decimal(rate, maxFractionDigits: 4))"
                }
                details.append(text)
            }
            if booking.kilometres > 0 {
                let distance = "\(SwissFormat.decimal(booking.kilometres, maxFractionDigits: 1)) km"
                details.append(booking.tripDetails.isEmpty ? distance : "\(distance) · \(booking.tripDetails)")
            }
            let category: String
            switch booking.kind {
            case .income, .expense: category = report.germanCategory(of: booking)
            case .privateWithdrawal, .privateContribution: category = booking.kind?.germanLabel ?? ""
            case .none: category = booking.rawType
            }
            let amount = SwissFormat.amount(booking.amount)
            return ReportRow(cells: [
                ReportCell(text: booking.voucherLabel ?? ""),
                ReportCell(text: SwissFormat.date(booking.date)),
                ReportCell(text: booking.text.isEmpty ? "–" : booking.text, details: details),
                ReportCell(text: booking.counterparty),
                ReportCell(text: category),
                ReportCell(text: booking.kind == .income ? amount : ""),
                ReportCell(text: booking.kind == .expense ? amount : ""),
                ReportCell(text: booking.kind == .privateWithdrawal
                           ? SwissFormat.amount(-booking.amount)
                           : (booking.kind == .privateContribution ? amount : "")),
            ], style: .line)
        }
        if rows.isEmpty { rows.append(mutedRow("Keine Buchungen im Geschäftsjahr", table)) }
        rows.append(ReportRow(cells: [
            ReportCell(text: "Total (\(journal.count) \(journal.count == 1 ? "Buchung" : "Buchungen"))", span: 5),
            ReportCell(text: SwissFormat.amount(totals.income)),
            ReportCell(text: SwissFormat.amount(totals.expenses)),
            ReportCell(text: SwissFormat.amount(totals.privateNet)),
        ], style: .total))

        let notes = [
            "Beträge in CHF; Fremdwährungsbuchungen mit Originalbetrag und Kurs. Privat: Privateinlagen positiv, "
                + "Privatentnahmen negativ. "
                + Self.journalReconciliationNote(revenueLines: report.revenueLines, expenseLines: report.expenseLines),
        ]

        return [sectionTitleBlock(entry, title: "Journal \(yearText)",
                                  subtitle: "Alle Buchungen in zeitlicher Reihenfolge · Beträge in CHF")]
            + tableBlocks(rows, table, header: header, continuationTitle: "Journal \(yearText) (Fortsetzung)")
            + paragraphBlocks(notes)
    }

    // MARK: - Rows

    /// Sections that begin on a new page; the others follow on.
    static let sectionsOnNewPage: Set<ReportSectionID> = [
        .incomeStatement, .balanceSheet, .privateStatement, .assetSchedule, .journal,
    ]

    /// A label column and one or two amount columns.
    private func statementTable(amountColumns: Int) -> ReportTable {
        ReportTable(fontSize: 9, [(nil, .leading)] + Array(repeating: (86, .trailing), count: amountColumns))
    }

    /// "Jahresgewinn" or "Jahresverlust"; both when the two years differ.
    private func resultLabel(_ result: Double, _ previous: Double?) -> String {
        guard let previous, (previous >= 0) != (result >= 0) else {
            return result >= 0 ? "Jahresgewinn" : "Jahresverlust"
        }
        return "Jahresgewinn / Jahresverlust (−)"
    }

    /// "–" for zero in a line; totals always show their figure.
    private func lineAmount(_ value: Double) -> String {
        value == 0 ? "–" : SwissFormat.amount(value)
    }

    private func lineRow(_ label: String, _ amount: Double, _ previous: Double?) -> ReportRow {
        amountRow(label, texts: [lineAmount(amount)] + (previous.map { [lineAmount($0)] } ?? []), style: .line, indent: 10)
    }

    /// `values` of nil are left out (no previous-year column).
    private func amountRow(_ label: String, _ values: [Double?], style: ReportRow.Style, indent: CGFloat = 0) -> ReportRow {
        amountRow(label, texts: values.compactMap { $0.map(SwissFormat.amount) }, style: style, indent: indent)
    }

    private func amountRow(_ label: String, texts: [String], style: ReportRow.Style, indent: CGFloat = 0) -> ReportRow {
        ReportRow(cells: [ReportCell(text: label)] + texts.map { ReportCell(text: $0) }, style: style, indent: indent)
    }

    private func groupRow(_ title: String, _ table: ReportTable, indent: CGFloat = 0) -> ReportRow {
        ReportRow(cells: [ReportCell(text: title, span: table.columns.count)], style: .group, indent: indent)
    }

    private func mutedRow(_ text: String, _ table: ReportTable) -> ReportRow {
        ReportRow(cells: [ReportCell(text: text, span: table.columns.count)], style: .muted, indent: 10)
    }

    /// Notes on the row before, across the whole table.
    private func detailRow(_ text: String, _ table: ReportTable) -> ReportRow {
        ReportRow(cells: [ReportCell(text: text, span: table.columns.count)], style: .detail)
    }

    /// A total whose label spans every column but the last.
    private func spanningTotal(_ label: String, _ amount: String, _ table: ReportTable) -> ReportRow {
        ReportRow(cells: [
            ReportCell(text: label, span: table.columns.count - 1),
            ReportCell(text: amount),
        ], style: .total)
    }

    // MARK: - Blocks

    private func block(_ content: ReportBlockContent, height: CGFloat, keepWithNext: Bool = false) -> ReportBlock {
        ReportBlock(content: content, height: height, keepWithNext: keepWithNext)
    }

    private func spacer(_ height: CGFloat) -> ReportBlock {
        block(.spacer, height: height)
    }

    /// Width of the label column of the first page's fields.
    static let fieldLabelWidth: CGFloat = 110

    private func fieldBlock(_ field: (label: String, value: String)) -> ReportBlock {
        let lines = ReportTextMeasure.lineCount(
            field.value, .body, width: ReportPageMetrics.contentWidth - Self.fieldLabelWidth, limit: 3
        )
        return block(
            .field(label: field.label, value: field.value, lineLimit: lines),
            height: CGFloat(lines) * ReportTextMeasure.lineHeight(.body) + 5
        )
    }

    /// Space around a subheading's line.
    static let subheadingSpacing: CGFloat = 14

    private func subheadingBlock(_ text: String, keepWithNext: Bool) -> ReportBlock {
        block(.subheading(text), height: ReportTextMeasure.lineHeight(.subheading) + Self.subheadingSpacing,
              keepWithNext: keepWithNext)
    }

    private func sectionTitleBlock(_ entry: ReportContentsEntry, title: String, subtitle: String) -> ReportBlock {
        let width = ReportPageMetrics.contentWidth
        var height = 6 + ReportTextMeasure.lineHeight(.sectionTitle) + 10
        if !subtitle.isEmpty {
            let lines = ReportTextMeasure.lineCount(subtitle, .sectionSubtitle, width: width, limit: 3)
            height += 2 + CGFloat(lines) * ReportTextMeasure.lineHeight(.sectionSubtitle)
        }
        var result = block(
            .sectionTitle(number: entry.number, title: title, subtitle: subtitle), height: height, keepWithNext: true
        )
        result.startsPage = Self.sectionsOnNewPage.contains(entry.section)
        result.section = entry.section
        return result
    }

    private func paragraphBlocks(_ texts: [String]) -> [ReportBlock] {
        texts.enumerated().map { index, text in
            let lines = ReportTextMeasure.lineCount(text, .note, width: ReportPageMetrics.contentWidth, limit: 12)
            let paragraph = ReportParagraph(text: text, lineLimit: lines, topPadding: index == 0 ? 8 : 2)
            return block(
                .paragraph(paragraph),
                height: paragraph.topPadding + CGFloat(lines) * ReportTextMeasure.lineHeight(.note) + 2
            )
        }
    }

    /// The column header, then the rows; a page break inside the table
    /// repeats the table's title and header on the new page. With
    /// `keepsGroupsTogether`, a short group (its title, lines and total)
    /// moves to the next page whole instead of being split.
    private func tableBlocks(
        _ rows: [ReportRow], _ table: ReportTable, header: ReportRow?, continuationTitle: String,
        keepsGroupsTogether: Bool = false
    ) -> [ReportBlock] {
        var continuation = [subheadingBlock(continuationTitle, keepWithNext: true)]
        var blocks: [ReportBlock] = []
        if let header {
            var headerBlock = rowBlock(header, table)
            headerBlock.keepWithNext = true
            blocks.append(headerBlock)
            continuation.append(headerBlock)
        }
        let firstRowBlock = blocks.count
        for (index, row) in rows.enumerated() {
            let next = index + 1 < rows.count ? rows[index + 1].style : nil
            var row = row
            // Lists (the smaller type) separate their entries with a hairline,
            // after an entry's last note and not above a total.
            row.ruleBelow = table.fontSize < 9 && (row.style == .line || row.style == .detail)
                && next != .detail && next != .subtotal && next != .total && next != .result
            var placed = rowBlock(row, table)
            // A group title and a grey caption stay with their first line, a
            // line with its notes, and the last line with its total.
            placed.keepWithNext = row.keepsWithNext || row.style == .group || (row.style == .muted && next == .line)
                || next == .detail || next == .subtotal || next == .total || next == .result
            placed.continuation = continuation
            blocks.append(placed)
        }
        if keepsGroupsTogether {
            for group in Self.groupRanges(rows) {
                let range = (group.lowerBound + firstRowBlock)...(group.upperBound + firstRowBlock)
                guard blocks[range].reduce(0, { $0 + $1.height }) <= Self.maxKeptGroupHeight else { continue }
                for index in range.dropLast() { blocks[index].keepWithNext = true }
            }
        }
        return blocks
    }

    /// The tallest group that `tableBlocks` keeps on one page: a third of a
    /// page. A longer group is split like any table, so that it does not
    /// leave most of a page empty.
    static let maxKeptGroupHeight: CGFloat = ReportPageMetrics.bodyHeight(onFirstPage: false) / 3

    /// The rows of each group: from a group title to the next total.
    static func groupRanges(_ rows: [ReportRow]) -> [ClosedRange<Int>] {
        var ranges: [ClosedRange<Int>] = []
        var start: Int?
        for (index, row) in rows.enumerated() {
            if row.style == .group {
                start = index
            } else if row.style == .total, let first = start {
                ranges.append(first...index)
                start = nil
            }
        }
        return ranges
    }

    /// Measures the row and records the lines each text may use.
    private func rowBlock(_ row: ReportRow, _ table: ReportTable) -> ReportBlock {
        let measured = Self.measure(row, in: table)
        return block(.row(measured.row, table), height: measured.height)
    }

    static func measure(_ row: ReportRow, in table: ReportTable) -> (row: ReportRow, height: CGFloat) {
        var row = row
        let font = row.font(in: table)
        let detailFont = ReportRow.detailFont(in: table)
        let lineHeight = ReportTextMeasure.lineHeight(font)
        let detailLineHeight = ReportTextMeasure.lineHeight(detailFont)
        let padding = row.padding
        // A row gets every line its texts need, up to what fits on an empty
        // page below the table's repeated title and header.
        let available = maxRowHeight(in: table) - padding.top - padding.bottom
        var content: CGFloat = 0
        let frames = table.frames(for: row)
        for (index, frame) in frames.enumerated() {
            let insets = ReportTable.insets(ofCell: index, cellCount: frames.count, indent: row.indent)
            let width = frame.width - insets.leading - insets.trailing
            let cell = row.cells[index]
            // Column titles may take two lines; other texts wrap where the
            // column allows it.
            let limit = row.style == .columnHeader ? 2 : (frame.wraps ? Self.lineCapacity(available, lineHeight: lineHeight) : 1)
            var lines = limit == 1 ? 1 : ReportTextMeasure.lineCount(cell.text, font, width: width, limit: limit)
            var detailLines = cell.details.map {
                ReportTextMeasure.lineCount($0, detailFont, width: width, limit: Self.lineCapacity(available, lineHeight: detailLineHeight))
            }
            func height() -> CGFloat {
                detailLines.reduce(CGFloat(lines) * lineHeight) {
                    $0 + ReportRow.detailSpacing + CGFloat($1) * detailLineHeight
                }
            }
            // Only a cell longer than a whole page is cut: its notes first.
            while height() > available + 0.001, let longest = detailLines.indices.max(by: { detailLines[$0] < detailLines[$1] }),
                  detailLines[longest] > 1 {
                detailLines[longest] -= 1
            }
            while height() > available + 0.001, lines > 1 {
                lines -= 1
            }
            row.cells[index].lineLimit = lines
            row.cells[index].detailLineLimits = detailLines
            content = max(content, height())
        }
        return (row, padding.top + content + padding.bottom)
    }

    /// The tallest a row of `table` may be: the body of a page after the first,
    /// less the table's title and a two-line column header repeated at its top.
    static func maxRowHeight(in table: ReportTable) -> CGFloat {
        let title = ReportTextMeasure.lineHeight(.subheading) + subheadingSpacing
        let headerRow = ReportRow(cells: [], style: .columnHeader)
        let header = headerRow.padding.top + headerRow.padding.bottom
            + 2 * ReportTextMeasure.lineHeight(headerRow.font(in: table))
        return ReportPageMetrics.bodyHeight(onFirstPage: false) - title - header
    }

    /// Whole lines of `lineHeight` in `height`; at least one.
    private static func lineCapacity(_ height: CGFloat, lineHeight: CGFloat) -> Int {
        max(1, Int((height + 0.001) / lineHeight))
    }
}

extension ReportTable {
    /// Width and alignment of each cell of `row`, spans resolved.
    func frames(for row: ReportRow) -> [ReportColumn] {
        var frames: [ReportColumn] = []
        var column = 0
        for cell in row.cells {
            let span = max(1, min(cell.span, columns.count - column))
            guard column < columns.count else { break }
            let covered = columns[column..<(column + span)]
            let width = covered.reduce(0) { $0 + $1.width }
            // A spanning cell is a label: it reads from the leading edge and wraps.
            frames.append(span > 1
                ? ReportColumn(width: width, alignment: .leading, wraps: true)
                : columns[column])
            column += span
        }
        return frames
    }
}
