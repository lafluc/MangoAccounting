// AppLanguage.swift
//
// The in-app language setting ("en", "de" or "frk") and lookups in it.
//
// `String(localized:)` resolves against the *system* language, not the language
// chosen in Settings, so a string that is built in code (a chart legend, an
// export) needs this explicit lookup to match the rest of the UI.

import Foundation

enum AppLanguage {

    /// UserDefaults key written by the Settings screen.
    static let storageKey = "language"

    /// The defaults that hold the language setting. Only tests replace it, so
    /// that a screen can be rendered in another language without writing the
    /// user's setting (the snapshot harness gives it a throw-away suite).
    nonisolated(unsafe) static var store: UserDefaults = .standard

    /// A language that only the current task (or thread, for synchronous code)
    /// sees. Tests use it to read texts in another language without affecting
    /// tests that run at the same time; the app itself never sets it.
    @TaskLocal static var override: String?

    /// The language chosen in Settings; English when none was chosen.
    static var current: String {
        override ?? store.string(forKey: storageKey) ?? "en"
    }

    /// Looks a catalog key up in `language`, falling back to the key itself
    /// (the English source text) when there is no translation.
    static func localized(_ key: String, language: String = current) -> String {
        guard language != "en",
              let path = Bundle.main.path(forResource: language, ofType: "lproj"),
              let bundle = Bundle(path: path)
        else { return key }
        return bundle.localizedString(forKey: key, value: key, table: "Localizable")
    }
}
