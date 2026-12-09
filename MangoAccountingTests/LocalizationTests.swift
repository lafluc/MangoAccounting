//
//  LocalizationTests.swift
//  MangoAccountingTests
//
//  The in-app language switch, the messages built from plain strings, the
//  number format of counts, and a few invariants of the compiled catalog
//  (Swiss spelling, no "Inventar", the glossary's terms).
//

import Foundation
import Testing
@testable import MangoAccounting

/// Runs `body` with `AppLanguage.current` returning `language`, for this task only
/// (a task-local value), so tests that run at the same time are not affected.
private func withInAppLanguage<T>(_ language: String, _ body: () throws -> T) rethrows -> T {
    try AppLanguage.$override.withValue(language, operation: body)
}

/// The compiled translations of `language` (the catalog as the app reads it).
private func compiledStrings(_ language: String) -> [String: String] {
    guard let path = Bundle.main.path(forResource: language, ofType: "lproj"),
          let dictionary = NSDictionary(contentsOfFile: path + "/Localizable.strings") as? [String: String]
    else { return [:] }
    return dictionary
}

@Suite("In-app language", .serialized)
struct InAppLanguageTests {

    @Test("AppLanguage.current reads the store that tests can replace, and the user's setting stays untouched")
    func storeCanBeReplaced() {
        let before = UserDefaults.standard.string(forKey: AppLanguage.storageKey)
        withInAppLanguage("de") {
            #expect(AppLanguage.current == "de")
        }
        withInAppLanguage("frk") {
            #expect(AppLanguage.current == "frk")
        }
        #expect(UserDefaults.standard.string(forKey: AppLanguage.storageKey) == before)
    }

    @Test("a key is looked up in the language that is asked for")
    func lookupByLanguage() {
        #expect(AppLanguage.localized("Cancel", language: "en") == "Cancel")
        #expect(AppLanguage.localized("Cancel", language: "de") == "Abbrechen")
        #expect(AppLanguage.localized("Cancel", language: "frk") == "Abbrechn")
    }
}

@Suite("Messages built in code")
struct CodeMessageLocalizationTests {

    private struct Underlying: LocalizedError {
        var errorDescription: String? { "disk full" }
    }

    private var errors: [DocumentStoreError] {
        [.directoryUnavailable(underlying: Underlying()), .indexUnreadable(underlying: Underlying()),
         .writeFailed(underlying: Underlying()), .documentNotFound, .invalidAmount,
         .amountFromInvoiceData, .closedYears([2024, 2025]),
         .changeLogFailed(undone: true), .changeLogFailed(undone: false)]
    }

    @Test("every DocumentStoreError has an English text and a different German and Oberfränkisch text")
    func documentStoreErrors() {
        let english = errors.map { $0.message(language: "en") }
        let german = errors.map { $0.message(language: "de") }
        let franconian = errors.map { $0.message(language: "frk") }
        for index in errors.indices {
            #expect(!english[index].isEmpty)
            #expect(german[index] != english[index], "German text missing for case \(index)")
            #expect(franconian[index] != english[index], "frk text missing for case \(index)")
        }
    }

    @Test("an underlying reason and the years are carried into the translated text")
    func argumentsSurvive() {
        #expect(DocumentStoreError.writeFailed(underlying: Underlying()).message(language: "de").contains("disk full"))
        #expect(DocumentStoreError.closedYears([2024, 2025]).message(language: "de").contains("2024, 2025"))
    }
}

@Suite("Counts")
struct CountFormatTests {

    @Test("counts are grouped with the Swiss apostrophe from 1000 on")
    func grouping() {
        #expect(SwissFormat.count(0) == "0")
        #expect(SwissFormat.count(7) == "7")
        #expect(SwissFormat.count(999) == "999")
        #expect(SwissFormat.count(1_000) == "1’000")
        #expect(SwissFormat.count(12_345) == "12’345")
        #expect(SwissFormat.count(1_234_567) == "1’234’567")
    }
}

@Suite("Compiled catalog")
struct CompiledCatalogTests {

    @Test("German and Oberfränkisch use Swiss spelling (ss, never ß)")
    func swissSpelling() {
        for language in ["de", "frk"] {
            let strings = compiledStrings(language)
            #expect(!strings.isEmpty, "no compiled \(language) strings found")
            let offenders = strings.filter { $0.value.contains("ß") }.map(\.key)
            #expect(offenders.isEmpty, "ß in \(language): \(offenders.prefix(3))")
        }
    }

    @Test("fixed assets are called Anlagen, never Inventar")
    func assetsAreAnlagen() {
        for language in ["de", "frk"] {
            let offenders = compiledStrings(language).filter { $0.value.contains("Inventar") }.map(\.key)
            #expect(offenders.isEmpty, "Inventar in \(language): \(offenders.prefix(3))")
        }
        #expect(AppLanguage.localized("Assets", language: "de") == "Anlagen")
        #expect(AppLanguage.localized("Show Assets", language: "de") == "Anlagen anzeigen")
    }

    @Test("German is informal (du): no Sie imperatives, no 'Ihr' possessives addressed to the user")
    func informalAddress() {
        let formal = try! NSRegularExpression(pattern: #"\b(\w+en Sie|Ihre[mnrs]? (?:Daten|Änderungen|Listen|Einstellungen|Steuerberatung|Fahrzeugs|Aufzeichnungen|Name|vollständiger)|Ihr vollständiger)\b"#)
        let offenders = compiledStrings("de").filter { entry in
            formal.firstMatch(in: entry.value, range: NSRange(entry.value.startIndex..., in: entry.value)) != nil
        }.map(\.key)
        #expect(offenders.isEmpty, "formal address in: \(offenders.prefix(3))")
    }

    @Test("an ellipsis is attached to its word in German and Oberfränkisch")
    func ellipsisSpacing() {
        for language in ["de", "frk"] {
            let offenders = compiledStrings(language).filter { $0.value.contains(" …") }.map(\.key)
            #expect(offenders.isEmpty, "space before … in \(language): \(offenders.prefix(3))")
        }
    }

    @Test("the glossary's terms are used for the same concept in every language")
    func glossaryTerms() {
        let expected: [(String, String)] = [
            ("Transactions", "Buchungen"), ("New Transaction (⌘N)", "Neue Buchung (⌘N)"),
            ("Annual Report", "Jahresrechnung"), ("Change Log", "Änderungsprotokoll"),
            ("Customer receivables", "Kundenguthaben"), ("Car expenses", "Fahrzeugaufwand"),
            ("Private Withdrawal", "Privatentnahme"), ("Depreciation", "Abschreibung"),
            ("Receipt", "Beleg"), ("No Receipt", "Kein Beleg"), ("Saved", "Archiv"),
            ("Show All Entries", "Alle Einträge anzeigen"), ("Total expenses", "Total Ausgaben"),
            ("Total operating expenses", "Total Aufwand"), ("Invoice", "Rechnung"), ("Fiscal year", "Geschäftsjahr"),
        ]
        for (key, german) in expected {
            #expect(AppLanguage.localized(key, language: "de") == german, "\(key)")
        }
    }

    @Test("the renamed keys of the casing pass resolve in German")
    func renamedKeys() {
        for key in ["Invoice date", "Payment term", "Total expenses", "Total operating expenses", "Recent transactions", "Expenses by category",
                    "Client information", "Appearance & language"] {
            #expect(AppLanguage.localized(key, language: "de") != key, "\(key) has no German text")
            #expect(AppLanguage.localized(key, language: "frk") != key, "\(key) has no frk text")
        }
    }
}
