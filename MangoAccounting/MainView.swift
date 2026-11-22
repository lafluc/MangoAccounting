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
private struct AppEnvironmentModifier: ViewModifier {
    @AppStorage(AppLanguage.storageKey) private var language: String = "en"
    @AppStorage(AppAppearance.storageKey) private var appearanceRaw: String =
        AppAppearance.defaultValue.rawValue

    private var appearance: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .defaultValue
    }

    func body(content: Content) -> some View {
        content
            // Deliberately the raw language, not a resolvable formatting locale:
            // SwiftUI looks up localized strings through this, and "frk"
            // (Oberfränkisch) has to stay here for its translations to resolve.
            // Money and dates are formatted by SwissFormat, and the generated
            // PDFs pass a resolvable locale to their renderer explicitly.
            .environment(\.locale, Locale(identifier: language))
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
