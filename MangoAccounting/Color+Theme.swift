// Color+Theme.swift

import SwiftUI

struct Shadow {
    let color: Color
    let radius: CGFloat
    let x: CGFloat
    let y: CGFloat
}

enum AppTheme {

    // MARK: - Colours
    //
    // Asset-catalog colours, not `Color(hex:)`. A hex colour is a fixed value, so
    // the whole app had to be pinned to dark mode; `Color("name")` resolves against
    // the environment at render time, which makes every view adaptive without any
    // call site changing. Values and their contrast checks live in
    // scripts/generate_theme_colors.py.

    static let background = Color("AppBackground")
    static let cardBackground = Color("AppCardBackground")
    static let separator = Color("AppSeparator")

    /// Accent for text, icons and tints — dark enough to read on a light surface.
    static let accent = Color("AppAccent")
    /// Accent as a filled area, e.g. the primary button. A fill needs saturation
    /// where text needs darkness, so the two cannot share one value in light mode.
    static let accentFill = Color("AppAccentFill")
    /// Text and glyphs drawn on top of `accentFill`.
    static let accentOnFill = Color("AppAccentOnFill")
    static let accentSecondary = Color("AppAccentSecondary")

    static let textPrimary = Color("AppTextPrimary")
    static let textSecondary = Color("AppTextSecondary")

    static let positive = Color("AppPositive")
    static let negative = Color("AppNegative")
    /// Destructive button fill. Deeper than `negative`, which is tuned to read as
    /// text; as a filled button that lighter red leaves white lettering illegible.
    static let negativeFill = Color("AppNegativeFill")
    static let negativeOnFill = Color("AppNegativeOnFill")

    /// Chart series, in order. Eight hues rather than four, so a sixth expense
    /// category no longer reuses the colour of the first.
    static let chartSeries: [Color] = (1...8).map { Color("ChartSeries\($0)") }

    // MARK: - Typography
    //
    // System font only, in the text styles macOS provides. Text styles scale with
    // the system's text-size setting where macOS supports it (it has no Dynamic
    // Type slider); the PDF views keep fixed point sizes because a page is fixed.

    /// Page titles.
    static let pageTitleFont = Font.title2.weight(.semibold)
    /// Large figures such as dashboard totals.
    static let titleFont = Font.title.weight(.bold)
    static let headlineFont = Font.headline
    static let bodyFont = Font.body
    static let captionFont = Font.caption.weight(.medium)

    // MARK: - Metrics

    static let cornerRadius: CGFloat = 10.0
    static let generalPadding: CGFloat = 16.0
    static let sectionSpacing: CGFloat = 24.0

    static let shadow = Shadow(color: Color.black.opacity(0.10), radius: 8, x: 0, y: 2)
}

// MARK: - Custom Views and Styles

/// Card surface: the card colour, one corner radius, a hairline border and, in
/// light mode, a soft shadow. A shadow does not show on a dark surface, so dark
/// mode gets a slightly stronger border instead.
struct CardChrome: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
        content
            .background(AppTheme.cardBackground, in: shape)
            .overlay(shape.strokeBorder(AppTheme.separator.opacity(colorScheme == .dark ? 0.9 : 0.5), lineWidth: 0.5))
            .shadow(color: colorScheme == .dark ? .clear : AppTheme.shadow.color,
                    radius: AppTheme.shadow.radius, x: AppTheme.shadow.x, y: AppTheme.shadow.y)
    }
}

extension View {
    /// Puts the view on a card surface (no padding of its own).
    func cardChrome() -> some View {
        modifier(CardChrome())
    }
}

/// A robust container view for generic cards.
struct CardView<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(AppTheme.generalPadding)
            .cardChrome()
    }
}

/// The app's primary call to action.
///
/// Reads `\.isEnabled`, which the previous version ignored: a disabled Save button
/// looked exactly like an enabled one and simply did nothing when clicked. The
/// destructive variant exists for the same reason — Delete used to render as the
/// same mango pill as the primary action.
struct PillButtonStyle: ButtonStyle {
    enum Role {
        case primary
        case destructive
    }

    var role: Role = .primary

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppTheme.headlineFont)
            .padding(.vertical, 12)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
            .background(fill)
            .foregroundColor(label)
            .clipShape(Capsule())
            .opacity(isEnabled ? 1.0 : 0.55)
            .scaleEffect(configuration.isPressed && isEnabled ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.2), value: configuration.isPressed)
    }

    private var fill: Color {
        guard isEnabled else { return AppTheme.separator }
        switch role {
        case .primary: return AppTheme.accentFill
        case .destructive: return AppTheme.negativeFill
        }
    }

    private var label: Color {
        guard isEnabled else { return AppTheme.textSecondary }
        switch role {
        case .primary: return AppTheme.accentOnFill
        case .destructive: return AppTheme.negativeOnFill
        }
    }
}

/// A card with a coloured bar on its leading edge, for summary figures.
struct AccentBarCardStyle: ViewModifier {
    var accentColor: Color

    func body(content: Content) -> some View {
        HStack(spacing: 0) {
            // Laid out beside the content rather than as an overlay, which used to
            // paint the bar on top of the card's leading edge.
            Rectangle()
                .fill(accentColor)
                .frame(width: 4)
            content
                .padding(AppTheme.generalPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous))
        .cardChrome()
    }
}

extension View {
    func accentBarCard(color: Color) -> some View {
        modifier(AccentBarCardStyle(accentColor: color))
    }
}

extension Color {
    /// Builds a colour from a six-digit hex string, for one-off values. The theme's
    /// own colours come from the asset catalog so they can adapt to the appearance.
    init(hex: String) {
        let scanner = Scanner(string: hex)
        _ = scanner.scanString("#")
        var rgb: UInt64 = 0
        guard scanner.scanHexInt64(&rgb) else {
            assertionFailure("Color(hex:) given a value it cannot parse: \(hex)")
            self = .gray
            return
        }
        self.init(red: Double((rgb >> 16) & 0xFF) / 255.0,
                  green: Double((rgb >> 8) & 0xFF) / 255.0,
                  blue: Double(rgb & 0xFF) / 255.0)
    }
}
