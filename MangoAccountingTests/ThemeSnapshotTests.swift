//
//  ThemeSnapshotTests.swift
//  MangoAccountingTests
//
//  Renders representative UI to PNGs so the light and dark palettes can actually
//  be looked at, rather than asserted about. Set MANGO_SNAPSHOT_DIR to collect
//  them; the test is a no-op otherwise, so it costs nothing in a normal run.
//

import SwiftUI
import Testing
@testable import MangoAccounting

@Suite("Theme snapshots")
@MainActor
struct ThemeSnapshotTests {

    /// Writes into the test host's temporary directory. Harmless, and the path is
    /// printed so the images can be found and looked at.
    private var outputDirectory: URL? {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("mango-theme-snapshots")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        print("MANGO_SNAPSHOTS_AT \(url.path)")
        return url
    }

    private func write<V: View>(_ view: V, named name: String, scheme: ColorScheme, to directory: URL) {
        let renderer = ImageRenderer(
            content: view
                .environment(\.colorScheme, scheme)
                .frame(width: 520)
                .background(AppTheme.background)
                .environment(\.colorScheme, scheme)
        )
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:])
        else {
            Issue.record("could not render \(name)")
            return
        }
        try? png.write(to: directory.appendingPathComponent("\(name)-\(scheme == .dark ? "dark" : "light").png"))
    }

    @Test("renders the component gallery in both appearances")
    func componentGallery() {
        guard let directory = outputDirectory else { return }
        for scheme in [ColorScheme.light, .dark] {
            write(ThemeGallery(), named: "gallery", scheme: scheme, to: directory)
        }
    }
}

/// Every themed component on one sheet, so a palette change can be judged at a
/// glance in both appearances.
private struct ThemeGallery: View {
    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.sectionSpacing) {
            Text("Mango Accounting").font(AppTheme.titleFont).foregroundColor(AppTheme.textPrimary)

            SectionView(title: "Cards") {
                CardView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Coffee with client")
                            .font(AppTheme.headlineFont).foregroundColor(AppTheme.textPrimary)
                        Text("Client Entertainment")
                            .font(AppTheme.bodyFont).foregroundColor(AppTheme.textSecondary)
                        HStack {
                            Text("CHF 42.50").foregroundColor(AppTheme.negative)
                            Spacer()
                            Text("CHF 1'200.00").foregroundColor(AppTheme.positive)
                        }
                        .font(AppTheme.headlineFont)
                    }
                }
            }

            SectionView(title: "Accent Bar") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Net Profit").font(AppTheme.captionFont).foregroundColor(AppTheme.textSecondary)
                    Text("CHF 18'420.15").font(AppTheme.titleFont).foregroundColor(AppTheme.textPrimary)
                }
                .accentBarCard(color: AppTheme.accentSecondary)
            }

            SectionView(title: "Title suggestions") {
                TitleSuggestionRow(
                    suggestions: [
                        TitleSuggestion(title: "Coffee with client", useCount: 12, lastUsed: .now),
                        TitleSuggestion(title: "Train ticket", useCount: 7, lastUsed: .now),
                        TitleSuggestion(title: "Coworking desk", useCount: 2, lastUsed: .now),
                        TitleSuggestion(title: "Adobe subscription", useCount: 11, lastUsed: .now),
                        TitleSuggestion(title: "Studio rent", useCount: 9, lastUsed: .now),
                        TitleSuggestion(title: "Camera insurance", useCount: 4, lastUsed: .now),
                    ],
                    onSelect: { _ in }
                )
            }

            SectionView(title: "Buttons") {
                VStack(spacing: 10) {
                    Button("Save") {}.buttonStyle(PillButtonStyle())
                    Button("Save") {}.buttonStyle(PillButtonStyle()).disabled(true)
                    Button("Delete Asset") {}.buttonStyle(PillButtonStyle(role: .destructive))
                }
            }

            SectionView(title: "Tags") {
                HStack {
                    TagLabel(text: "Editable", tint: AppTheme.accent)
                    TagLabel(text: "PDF only", tint: AppTheme.textSecondary)
                }
            }
        }
        .padding(20)
    }
}
