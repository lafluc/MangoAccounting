//
//  ToastView.swift
//  MangoAccounting
//
//  Created by Luc Lafrenaye on 21.08.2025.
//

import SwiftUI
#if os(macOS)
import AppKit
#endif

/// A short confirmation capsule ("Report Saved"). VoiceOver announces it when
/// it appears, since it takes no focus.
struct ToastView: View {
    let title: LocalizedStringKey

    var body: some View {
        Label {
            Text(title)
                .foregroundStyle(AppTheme.textPrimary)
        } icon: {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(AppTheme.positive)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(AppTheme.separator.opacity(0.6), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .padding()
        .accessibilityElement(children: .combine)
        .onAppear(perform: announce)
    }

    private func announce() {
        #if os(macOS)
        guard let message = Self.plainText(of: title) else { return }
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
        #endif
    }

    /// The in-app-language text of a catalog key. A `LocalizedStringKey` has no
    /// public accessor for its key, so it is read by reflection; if that ever
    /// stops working the toast is simply not announced.
    static func plainText(of key: LocalizedStringKey) -> String? {
        guard let raw = Mirror(reflecting: key).children.first(where: { $0.label == "key" })?.value as? String
        else { return nil }
        // An interpolated title keeps its placeholder ("%@") in the key; its
        // values are not reachable, so such a toast is not announced rather
        // than announced wrongly.
        guard !raw.contains("%") else { return nil }
        return AppLanguage.localized(raw)
    }
}
