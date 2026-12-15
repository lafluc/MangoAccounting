//
//  TextAndDetailTests.swift
//  MangoAccountingTests
//
//  The wording rules of the 2.0 text pass (one term per concept, Swiss
//  citations, one spelling per Oberfränkisch word) and a few small view rules:
//  the journal note of the PDF, the payment-term field and the large receipt
//  preview.
//

import Foundation
import Testing
@testable import MangoAccounting

/// The compiled translations of `language` (the catalog as the app reads it).
private func compiledStrings(_ language: String) -> [String: String] {
    guard let path = Bundle.main.path(forResource: language, ofType: "lproj"),
          let dictionary = NSDictionary(contentsOfFile: path + "/Localizable.strings") as? [String: String]
    else { return [:] }
    return dictionary
}

@Suite("Wording of the text pass")
struct TextPassTests {

    @Test("one German term for customer receivables, unpaid supplier invoices and assets")
    func germanTerms() {
        let expected: [(String, String)] = [
            ("Change in customer receivables", "Veränderung Kundenguthaben"),
            ("Customer receivables", "Kundenguthaben"),
            ("Unpaid supplier invoices", "Unbezahlte Lieferantenrechnungen"),
            ("Change in unpaid supplier invoices", "Veränderung unbezahlte Lieferantenrechnungen"),
            ("Assets (asset register)", "Anlagen (Anlageverzeichnis)"),
        ]
        for (key, german) in expected {
            #expect(AppLanguage.localized(key, language: "de") == german, "\(key)")
        }
    }

    @Test("German and Oberfränkisch never use the retired terms for these concepts")
    func retiredTerms() {
        let retired = ["Forderungen aus Lieferungen", "Sachanlagen", "Debitoren", "Kreditoren",
                       "Verbindlichkeiten aus Lieferungen", "offene Forderung", "Offene Forderung"]
        for language in ["de", "frk"] {
            for (key, value) in compiledStrings(language) {
                for term in retired {
                    #expect(!value.contains(term), "\(term) in \(language): \(key.prefix(60))")
                }
            }
        }
    }

    @Test("English texts say 'transaction' and cite the Swiss way: Art. N OR, Art. N MWSTG")
    func englishWording() {
        let keys = Array(compiledStrings("de").keys)
        #expect(!keys.isEmpty)
        for key in keys {
            #expect(!key.localizedCaseInsensitiveContains("booking"), "booking in: \(key.prefix(60))")
            #expect(!key.contains("Art. 957 para"), "para. citation in: \(key.prefix(60))")
            #expect(!key.contains("MWSTG Art."), "MWSTG Art. in: \(key.prefix(60))")
            #expect(!key.contains("OR Art."), "OR Art. in: \(key.prefix(60))")
            #expect(!key.contains(" CO)"), "CO citation in: \(key.prefix(60))")
        }
    }

    @Test("the depreciation add-back text names the condition and Art. 28 DBG, in every language")
    func addBackText() {
        let key = "Depreciation above the ESTV standard rates (Merkblatt A 1995) is deductible only if a higher loss in value is shown; otherwise the tax office may add the excess back (Art. 28 DBG)."
        for language in ["de", "frk"] {
            let value = AppLanguage.localized(key, language: language)
            #expect(value != key, "no \(language) text")
            #expect(value.contains("Art. 28 DBG") && value.contains("Merkblatt A 1995"))
        }
    }

    @Test("Oberfränkisch spells each word one way")
    func frkSpelling() {
        let variants = [
            "Geschäftsjahr", "Gschäftsjahr", "Geschäftsjohr", "Jahr", "Rechnungen", "Buchungen", "Dateien", "Dateia",
            "Anlagen", "Anlachen", "Warn-", "Ändrung", "ändrung", "Änderungen", "änderungen",
        ]
        for (key, value) in compiledStrings("frk") {
            for variant in variants {
                #expect(!value.contains(variant), "\(variant) in: \(key.prefix(60))")
            }
            #expect(value.range(of: #"\bnet\b"#, options: .regularExpression) == nil, "net in: \(key.prefix(60))")
            // One dialect form of "wird", "abgeschlossen" and "von" in every value.
            for pattern in [#"\b[Ww]ird\b"#, #"\b[Ww]ärd\b"#, #"[Aa]bgeschlossen"#, #"[Aa]bgschlossnen\b"#,
                            #"\bvo dä\b"#, #"\bvon die\b"#] {
                #expect(value.range(of: pattern, options: .regularExpression) == nil,
                        "\(pattern) in: \(key.prefix(60))")
            }
        }
    }
}

@Suite("Journal note")
struct JournalNoteTests {

    private func line(_ kind: ReportLine.Kind) -> ReportLine {
        ReportLine(kind: kind, amount: 10, previousAmount: nil)
    }

    @Test("without derived lines the note names no exceptions")
    func noExceptions() {
        let note = ReportBlockBuilder.journalReconciliationNote(
            revenueLines: [line(.income(category: "Sales"))], expenseLines: [line(.expense(category: "Rent"))]
        )
        #expect(note == "Die Summen der Einnahmen und Ausgaben entsprechen den gebuchten Erträgen und Aufwänden der Erfolgsrechnung.")
    }

    @Test("the note names the lines of the statement that do not come from bookings, as the statement prints them")
    func namesTheStatementLines() {
        let revenue = [line(.income(category: "Sales")), line(.ownGoodsUse), line(.receivablesChange), line(.workInProgressChange)]
        let expenses = [line(.expense(category: "Rent")), line(.stockChange), line(.depreciation), line(.vehiclePrivateShare)]
        let note = ReportBlockBuilder.journalReconciliationNote(revenueLines: revenue, expenseLines: expenses)
        for named in [revenue[1], revenue[2], revenue[3], expenses[1], expenses[2]] {
            #expect(note.contains(named.germanLabel), "\(named.germanLabel)")
        }
        #expect(note.contains("Privatanteil Fahrzeug") && !note.contains("./."))
        #expect(note.contains(" und Privatanteil Fahrzeug)."))
        #expect(!note.contains("Rent") && !note.contains("Sales"))
    }

    @Test("a line that the statement does not print is not named")
    func leavesOutAbsentLines() {
        let note = ReportBlockBuilder.journalReconciliationNote(
            revenueLines: [line(.receivablesChange)], expenseLines: []
        )
        #expect(note.hasSuffix("(ohne Veränderung Kundenguthaben)."))
        #expect(!note.contains("Abschreibungen") && !note.contains("Anlagevermögen"))
    }
}

@Suite("Small view rules")
struct SmallViewRuleTests {

    @Test("a typed payment term is kept inside the range an invoice can carry")
    func paymentTermClamp() {
        #expect(SettingsValidation.clampedPaymentTerm(-5) == 0)
        #expect(SettingsValidation.clampedPaymentTerm(0) == 0)
        #expect(SettingsValidation.clampedPaymentTerm(30) == 30)
        #expect(SettingsValidation.clampedPaymentTerm(365) == 365)
        #expect(SettingsValidation.clampedPaymentTerm(4_000) == 365)
    }

    @Test("a PDF in the large receipt preview is at least 500 points high, as in 1.2")
    func largePDFHeight() {
        #expect(ReceiptPreview.largePDFHeight >= 500)
    }

    @Test("the Customize popover is wider than before, for the longest panel names")
    func customizeWidth() {
        #expect(DashboardCustomizeList.width > 340)
    }
}
