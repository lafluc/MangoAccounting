// AppAppearance.swift

import SwiftUI

/// Which light/dark appearance the app uses.
///
/// The palette adapts to light and dark, so this is a choice. New installs follow
/// the system setting; a choice stored by an earlier version is kept as it was.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    static let storageKey = "appearance"

    /// Used while nothing is stored: follow the system.
    static let defaultValue = AppAppearance.system

    var id: String { rawValue }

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
