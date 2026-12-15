//
//  ClosedYearsWordingTests.swift
//  MangoAccountingTests
//
//  The sentences that name closed fiscal years read correctly for one year
//  and for several, in every language of the app.
//

import Foundation
import Testing
@testable import MangoAccounting

@Suite("Closed fiscal years in a sentence")
struct ClosedYearsWordingTests {

    typealias Sentence = ReceivableImpact.ClosedYearsSentence

    private func text(_ sentence: Sentence, _ years: [Int], _ language: String) -> String {
        ReceivableImpact.closedYearsSentence(sentence, years: years, language: language)
    }

    private let sentences: [Sentence] = [
        .openInvoicesChange, .openInvoicesReopenFirst, .figuresChange,
        .figuresSaveConfirmation, .yearsChange, .rulesBlocked,
    ]

    @Test("English: one year takes the singular, two years take the plural")
    func english() {
        #expect(text(.figuresChange, [2025], "en")
            == "This changes the figures of the closed fiscal year 2025. The change is recorded in the change log.")
        #expect(text(.figuresChange, [2024, 2025], "en")
            == "This changes the figures of the closed fiscal years 2024, 2025. The change is recorded in the change log.")
        #expect(text(.openInvoicesReopenFirst, [2025], "en").hasSuffix("Reopen it in the Annual Report first."))
        #expect(text(.openInvoicesReopenFirst, [2024, 2025], "en").hasSuffix("Reopen them in the Annual Report first."))
        #expect(text(.rulesBlocked, [2025], "en") == "Fiscal year 2025 is closed. Reopen it before changing the rule.")
        #expect(text(.rulesBlocked, [2024, 2025], "en") == "Fiscal years 2024, 2025 are closed. Reopen them before changing the rule.")
    }

    @Test("German: the case and the ending change with the number of years")
    func german() {
        #expect(text(.figuresChange, [2025], "de").contains("des abgeschlossenen Geschäftsjahres 2025"))
        #expect(text(.figuresChange, [2024, 2025], "de").contains("der abgeschlossenen Geschäftsjahre 2024, 2025"))
        #expect(text(.yearsChange, [2025], "de").contains("das abgeschlossene Geschäftsjahr 2025"))
        #expect(text(.yearsChange, [2024, 2025], "de").contains("die abgeschlossenen Geschäftsjahre 2024, 2025"))
    }

    @Test("every sentence has its own translation for one year and for several")
    func everySentenceInEveryLanguage() {
        for sentence in sentences {
            for language in ["en", "de", "frk"] {
                let one = text(sentence, [2025], language)
                let several = text(sentence, [2024, 2025], language)
                #expect(one.contains("2025") && !one.contains("%@"), "\(sentence) \(language)")
                #expect(several.contains("2024, 2025") && !several.contains("%@"), "\(sentence) \(language)")
                #expect(one != several.replacingOccurrences(of: "2024, ", with: ""), "\(sentence) \(language): one wording for both")
                if language != "en" {
                    #expect(one != text(sentence, [2025], "en"), "\(sentence) \(language) is not translated")
                }
            }
        }
    }

    @Test("the rename sentence names the year of one transaction in the singular")
    func renamedTransactions() {
        #expect(ReceivableImpact.renamedTransactionsSentence(count: 1, years: [2025], language: "en")
            == "Renames 1 transaction in closed fiscal year 2025. The change is logged.")
        #expect(ReceivableImpact.renamedTransactionsSentence(count: 3, years: [2025], language: "en")
            == "Renames 3 transactions in closed fiscal year 2025. The change is logged.")
        #expect(ReceivableImpact.renamedTransactionsSentence(count: 3, years: [2024, 2025], language: "en")
            == "Renames 3 transactions in closed fiscal years 2024, 2025. The change is logged.")
        #expect(ReceivableImpact.renamedTransactionsSentence(count: 3, years: [2024, 2025], language: "de")
            .contains("in den abgeschlossenen Geschäftsjahren 2024, 2025"))
        for language in ["de", "frk"] {
            for years in [[2025], [2024, 2025]] {
                #expect(!ReceivableImpact.renamedTransactionsSentence(count: 3, years: years, language: language).contains("%@"))
            }
        }
    }
}
