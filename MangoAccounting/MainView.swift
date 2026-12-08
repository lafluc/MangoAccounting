//
//  MainView.swift
//  MangoAccounting
//
//  Created by Luc Lafrenaye on 19.08.2025.
//

import SwiftUI

/// The language, appearance and accent every window of the app shares.
///
/// Read straight from UserDefaults through `@AppStorage` on a View rather than
/// through `UserSettings`: `@AppStorage` only publishes changes when it is
/// installed on a View. Inside an ObservableObject it writes through but never
/// notifies, which is why switching language did nothing until a relaunch.
struct AppEnvironmentModifier: ViewModifier {
    @AppStorage(AppLanguage.storageKey) private var language: String = "en"
    @AppStorage(AppAppearance.storageKey) private var appearanceRaw: String =
        AppAppearance.defaultValue.rawValue

    private var appearance: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .defaultValue
    }

    /// The locale SwiftUI formats with and looks strings up in.
    static func formattingLocale(for language: String) -> Locale {
        switch language {
        case "de": return Locale(identifier: "de_CH")
        case "en": return Locale(identifier: "en_CH")
        case "frk": return Locale(identifier: "frk_CH")
        default: return Locale(identifier: language)
        }
    }

    func body(content: Content) -> some View {
        content
            // The language with the Swiss region: de_CH and en_CH make amounts and
            // dates Swiss ("CHF 9'550.50", "22.11.2026") wherever SwiftUI formats
            // them from the environment. String lookup is unaffected by the
            // region (checked against the compiled de and frk lproj folders).
            // "frk" (Oberfränkisch) has no CLDR data, so its numbers and dates
            // fall back to root formats here; the screens format money and dates
            // through SwissFormat/AmountText for that reason.
            .environment(\.locale, Self.formattingLocale(for: language))
            .preferredColorScheme(appearance.colorScheme)
            .tint(AppTheme.accent)
            // Rebuilds the hierarchy so every localized string is re-read. The
            // selected tab lives above this point and survives it.
            .id(language)
    }
}

extension View {
    func appEnvironment() -> some View {
        modifier(AppEnvironmentModifier())
    }
}

struct MainView: View {
    var body: some View {
        ContentView()
            .appEnvironment()
    }
}
