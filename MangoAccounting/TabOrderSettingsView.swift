// TabOrderSettingsView.swift

import SwiftUI

/// Reorders the tab bar: drag a row, or use the arrow buttons (which also work
/// with the keyboard and VoiceOver). The new order applies immediately.
struct TabOrderSettingsView: View {
    @AppStorage("tabOrder") private var tabOrderData: Data = Data()

    private var tabs: [TabItem] { TabItem.decodeOrder(from: tabOrderData) }

    var body: some View {
        // A List, not a grouped Form: only a List (an outline view underneath)
        // lets rows be dragged on macOS.
        List {
            Section {
                ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                    HStack(spacing: 12) {
                        Image(systemName: tab.systemImage)
                            .frame(width: 20)
                            .foregroundStyle(AppTheme.accent)
                        Text(LocalizedStringKey(tab.rawValue))
                        Spacer()
                        Text(verbatim: index < 9 ? "\u{2318}\(index + 1)" : "")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Button {
                            move(tab, by: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .disabled(index == 0)
                        .help(Text("Move Up"))
                        .accessibilityLabel(Text("Move Up"))
                        Button {
                            move(tab, by: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .disabled(index == tabs.count - 1)
                        .help(Text("Move Down"))
                        .accessibilityLabel(Text("Move Down"))
                    }
                    .buttonStyle(.borderless)
                }
                .onMove { source, destination in
                    var order = tabs
                    order.move(fromOffsets: source, toOffset: destination)
                    store(order)
                }
            } footer: {
                Text("The shortcut next to a tab follows its position.")
            }

            Section {
                Button("Reset to Default", role: .destructive) {
                    store(TabItem.allCases)
                }
                .buttonStyle(.borderless)
                .disabled(tabs == TabItem.allCases)
            }
        }
        .listStyle(.inset)
        .navigationTitle("Customize Tab Order")
    }

    private func move(_ tab: TabItem, by offset: Int) {
        store(TabItem.moving(tab, by: offset, in: tabs))
    }

    private func store(_ order: [TabItem]) {
        if let data = TabItem.encodeOrder(order) {
            tabOrderData = data
        }
    }
}
