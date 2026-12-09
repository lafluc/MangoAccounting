// UIComponents.swift

import CoreData
import SwiftUI

/// An empty state: a symbol, a title and one line of explanation.
struct PlaceholderView: View {
    let systemImageName: String
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImageName)
        } description: {
            Text(subtitle)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.background.ignoresSafeArea())
    }
}

struct TransactionRowView: View {
    @ObservedObject var transaction: TransactionItem
    /// Where the row learns whether the entry has a receipt.
    enum ReceiptStatus: Equatable {
        /// From the entry itself, which loads the receipt data.
        case readFromEntry
        /// Known without reading the receipt data (`LedgerQuery.idsWithReceipt`).
        case attached, missing
        /// Not known yet: neither the paperclip nor the warning is drawn.
        case unknown

        init(receiptIDs: Set<NSManagedObjectID>?, for id: NSManagedObjectID) {
            guard let receiptIDs else { self = .unknown; return }
            self = receiptIDs.contains(id) ? .attached : .missing
        }
    }

    var receiptStatus: ReceiptStatus = .readFromEntry

    private var kind: TransactionKind { transaction.kind ?? .expense }

    /// Income is green and expenses red; private bookings are neither profit nor
    /// cost, so they stay neutral.
    private var tint: Color {
        switch kind {
        case .income: return AppTheme.positive
        case .expense: return AppTheme.negative
        case .privateWithdrawal, .privateContribution: return AppTheme.textSecondary
        }
    }

    private var amountStyle: AmountText.Style {
        switch kind {
        case .income: return .income
        case .expense: return .expense
        case .privateWithdrawal, .privateContribution: return .plain
        }
    }

    private var badgeTone: StatusBadge.Tone {
        switch kind {
        case .income: return .positive
        case .expense: return .negative
        case .privateWithdrawal, .privateContribution: return .neutral
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Direction is otherwise conveyed by icon and colour alone, which is
            // invisible to VoiceOver and to anyone who cannot distinguish the two.
            Image(systemName: kind.symbolName)
                .font(.title2)
                .foregroundStyle(tint)
                .frame(width: 26)
                .padding(.top, 1)
                .accessibilityLabel(Text(kind.label))

            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: transaction.details ?? "—")
                    .font(.body.weight(.medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    StatusBadge(kind.label, tone: badgeTone)
                        .fixedSize()
                    if let voucher = transaction.voucherLabel {
                        Text(verbatim: voucher)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(AppTheme.textSecondary)
                            .fixedSize()
                    }
                }

                HStack(spacing: 6) {
                    if kind.usesCategory {
                        CategoryDisplay.text(transaction.category)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    } else if let counterparty = transaction.counterparty, !counterparty.isEmpty {
                        Text(verbatim: counterparty)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }
                    // Original amount when the entry was not booked in CHF.
                    if let code = transaction.currencyCode, code != "CHF", transaction.originalAmount > 0 {
                        Text(verbatim: SwissFormat.money(transaction.originalAmount, currency: code))
                            .font(.caption2.monospacedDigit())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .foregroundStyle(AppTheme.textSecondary)
                            .background(AppTheme.textSecondary.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                            .fixedSize()
                    }
                    receiptIndicator
                }
            }
            // Layout priority for the text column and a fixed width for the
            // amount column (below): the amount and the date are never cut,
            // a long description is.
            .layoutPriority(1)

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                // Main display is always CHF so the math checks out visually.
                AmountText(transaction.amount, style: amountStyle)
                    .font(.body.weight(.semibold))
                Text(verbatim: SwissFormat.date(transaction.date ?? .now))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    /// A paperclip when a receipt is attached; a warning when an income or
    /// expense entry has none (private bookings do not need one).
    private var hasAttachedReceipt: Bool {
        switch receiptStatus {
        case .readFromEntry: return transaction.hasReceipt
        case .attached: return true
        case .missing, .unknown: return false
        }
    }

    @ViewBuilder
    private var receiptIndicator: some View {
        if hasAttachedReceipt {
            Image(systemName: "paperclip")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .help("Receipt attached")
                .accessibilityLabel("Receipt attached")
        } else if let invoice = transaction.linkedInvoiceNumber, !invoice.isEmpty {
            // The archived invoice is this entry's voucher.
            Image(systemName: "doc.text")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .help("Invoice \(invoice)")
                .accessibilityLabel("Invoice \(invoice)")
        } else if kind.isOperating, receiptStatus != .unknown {
            // An explicit amber: `Color.orange` drew as black inside the list's
            // sidebar style in the snapshot render.
            let amber = Color(red: 0.80, green: 0.45, blue: 0.0)
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(amber)
                Text("No receipt").foregroundStyle(amber)
            }
            .font(.caption.weight(.semibold))
            .fixedSize()
        }
    }
}

struct SectionView<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
                .foregroundStyle(AppTheme.textSecondary)
            content
        }
    }
}

/// A tappable chip, used for previously-used transaction titles.
///
/// The app had no reusable chip: the nearest visuals were inlined in
/// `TransactionRowView` and the dashboard's timeframe picker.
struct SuggestionChip: View {
    let title: String
    let detail: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .foregroundColor(AppTheme.textSecondary)
                }
            }
            .font(.caption)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(AppTheme.accent.opacity(0.16))
            .foregroundColor(AppTheme.textPrimary)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(AppTheme.accent.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// Strip of title suggestions shown beneath the description field.
///
/// Wraps onto further lines rather than scrolling horizontally: with up to eight
/// chips a scroller would hide most of them behind an edge the user has no reason
/// to suspect, and a nested horizontal scroller also fights the form's own
/// vertical one for space.
struct TitleSuggestionRow: View {
    let suggestions: [TitleSuggestion]
    let onSelect: (TitleSuggestion) -> Void

    var body: some View {
        WrappingHStack(spacing: 6, lineSpacing: 6) {
            ForEach(suggestions) { suggestion in
                SuggestionChip(
                    title: suggestion.title,
                    detail: suggestion.useCount > 1 ? "\(suggestion.useCount)\u{00D7}" : nil
                ) {
                    onSelect(suggestion)
                }
                .help("Use this title and fill in its usual type, category and currency")
            }
        }
    }
}

/// Lays subviews out left to right, wrapping to a new line when the next one will
/// not fit.
///
/// SwiftUI has no built-in wrapping stack, and the alternatives — a horizontal
/// `ScrollView`, or a `LazyVGrid` with fixed columns — either hide content or
/// force every item to a common width, which looks wrong for chips of varying
/// length.
struct WrappingHStack: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = arrange(subviews: subviews, in: maxWidth)

        let height = rows.reduce(into: CGFloat.zero) { total, row in
            total += row.height
        } + lineSpacing * CGFloat(max(0, rows.count - 1))

        let widest = rows.map(\.width).max() ?? 0
        return CGSize(width: min(widest, maxWidth), height: height)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let rows = arrange(subviews: subviews, in: bounds.width)
        var y = bounds.minY

        for row in rows {
            var x = bounds.minX
            for index in row.indices {
                let size = fittedSize(of: subviews[index], in: bounds.width)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    /// The subview's natural size, narrowed to the available width so a single
    /// very long chip truncates instead of overflowing its container.
    private func fittedSize(of subview: LayoutSubview, in maxWidth: CGFloat) -> CGSize {
        let natural = subview.sizeThatFits(.unspecified)
        guard natural.width > maxWidth, maxWidth.isFinite else { return natural }
        return subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(subviews: Subviews, in maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()

        for index in subviews.indices {
            let size = fittedSize(of: subviews[index], in: maxWidth)
            let widthIfAdded = current.indices.isEmpty
                ? size.width
                : current.width + spacing + size.width

            if !current.indices.isEmpty && widthIfAdded > maxWidth {
                rows.append(current)
                current = Row()
                current.indices = [index]
                current.width = size.width
                current.height = size.height
            } else {
                current.indices.append(index)
                current.width = widthIfAdded
                current.height = max(current.height, size.height)
            }
        }

        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
