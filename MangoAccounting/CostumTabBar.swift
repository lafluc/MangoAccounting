// CustomTabBar.swift

import SwiftUI

struct CustomTabBar: View {
    @Binding var selectedTab: TabItem
    let tabs: [TabItem]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                TabBarButton(tab: tab, isSelected: selectedTab == tab) {
                    selectedTab = tab
                }
                // Cmd-1 through Cmd-9 jump straight to a tab.
                .modifier(TabKeyboardShortcut(index: index))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(AppTheme.background)
        .animation(.easeInOut(duration: 0.15), value: selectedTab)
    }
}

/// One tab: icon above label. The selected tab is tinted and sits on a soft
/// accent-coloured plate, which reads in light and dark mode; a hovered tab
/// gets a faint plate so the bar feels clickable.
private struct TabBarButton: View {
    let tab: TabItem
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                    .frame(height: 18)
                Text(LocalizedStringKey(tab.rawValue))
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    // Seven tabs truncate on a narrow window.
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .foregroundStyle(isSelected ? AppTheme.accent : AppTheme.textSecondary)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(plate)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(LocalizedStringKey(tab.rawValue))
        .accessibilityLabel(LocalizedStringKey(tab.rawValue))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var plate: Color {
        if isSelected { return AppTheme.accent.opacity(0.16) }
        return isHovering ? AppTheme.textSecondary.opacity(0.10) : .clear
    }
}

/// Attaches Cmd-1 … Cmd-9 to a tab button, by position.
private struct TabKeyboardShortcut: ViewModifier {
    let index: Int

    func body(content: Content) -> some View {
        if let key = Self.keys[safe: index] {
            content.keyboardShortcut(key, modifiers: .command)
        } else {
            content
        }
    }

    private static let keys: [KeyEquivalent] = ["1", "2", "3", "4", "5", "6", "7", "8", "9"]
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
