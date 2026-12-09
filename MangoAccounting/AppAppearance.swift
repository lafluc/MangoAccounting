// AppAppearance.swift

import SwiftUI

/// Which light/dark appearance the app uses.
///
/// The palette adapts to light and dark, so this is a choice. New installs follow
/// the system setting; an install from before that default keeps the dark look it had (see `migrateLegacyDefault`).
enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    static let storageKey = "appearance"

    /// Used while nothing is stored: follow the system.
    static let defaultValue = AppAppearance.system

    var id: String { rawValue }

    /// Settings a 1.x install has written. Version 1 never stored an appearance
    /// (Dark was the implicit default), so these identify an install that
    /// predates the System default. The category lists are written by every
    /// 1.x install the first time the ledger or the transaction form appears;
    /// the other keys only once the user changed a setting, reordered the tabs
    /// or saved an invoice or year-end figures. The migration runs before any
    /// view of this version can write one of them.
    static let legacyInstallKeys = [
        "language", "tabOrder", "name", "firmName", "iban", "address", "street",
        "income_categories", "expense_categories", "uid", "usedCurrencies", "balanceSheetInputs",
    ]

    /// What to store once, at the first launch of a version with the System
    /// default: "dark" for an existing install that never chose an appearance,
    /// nil (leave unset, so System) otherwise.
    static func migratedValue(storedAppearance: String?, isExistingInstall: Bool) -> String? {
        guard storedAppearance == nil, isExistingInstall else { return nil }
        return AppAppearance.dark.rawValue
    }

    /// Runs `migratedValue` once per install.
    static func migrateLegacyDefault(defaults: UserDefaults = .standard) {
        let doneKey = "appearanceDefaultMigrated"
        guard !defaults.bool(forKey: doneKey) else { return }
        defaults.set(true, forKey: doneKey)
        let existing = legacyInstallKeys.contains { defaults.object(forKey: $0) != nil }
        if let value = migratedValue(storedAppearance: defaults.string(forKey: storageKey), isExistingInstall: existing) {
            defaults.set(value, forKey: storageKey)
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var symbolName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    /// `nil` follows the system setting.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
