import SwiftUI
import CoreData

/// The business assets of one fiscal year: what is in use, what has been
/// disposed of, and each asset's book value and depreciation for that year.
struct AssetsListView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var tabManager: TabSelectionManager
    /// False while this tab is kept alive behind another one.
    @Environment(\.isActiveTab) private var isActiveTab
    @ObservedObject private var yearLock = FiscalYearLock.shared

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \AssetItem.purchaseDate, ascending: false)],
        animation: .default)
    private var assets: FetchedResults<AssetItem>

    /// Which editor sheet is open. One piece of state, not one flag per sheet:
    /// SwiftUI honours a single `.sheet` modifier per view, so the two stacked
    /// here meant only one of Add and Edit ever opened.
    private enum ActiveSheet: Identifiable {
        case add
        case edit(ManagedObjectBox<AssetItem>, startsWithDisposal: Bool)

        var id: String {
            switch self {
            case .add: return "add"
            case .edit(let box, let disposal): return "edit:\(box.id):\(disposal)"
            }
        }
    }

    @State private var activeSheet: ActiveSheet?
    @State private var alert: AlertRequest?
    @State private var selectedYear = FiscalCalendar.year(of: .now)

    private var depreciables: [DepreciableAsset] { assets.map { $0.depreciable() } }

    private var model: AssetListModel {
        AssetListModel(assets: depreciables, year: selectedYear)
    }

    private var availableYears: [Int] {
        var years = AssetListModel.availableYears(for: depreciables, currentYear: FiscalCalendar.year(of: .now))
        if !years.contains(selectedYear) { years.append(selectedYear); years.sort(by: >) }
        return years
    }

    /// Stored assets by the identity the list model uses.
    private var assetsByID: [String: AssetItem] {
        Dictionary(assets.map { ($0.depreciable().id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        NavigationStack {
            Group {
                if assets.isEmpty {
                    ContentUnavailableView {
                        Label("No Assets Yet", systemImage: "briefcase")
                    } description: {
                        Text("Track your cameras, lenses, and IT equipment for automatic depreciation.")
                    } actions: {
                        Button("Add Asset") { activeSheet = .add }
                            .buttonStyle(.borderedProminent)
                            .tint(AppTheme.accent)
                    }
                } else {
                    content
                }
            }
            .background(AppTheme.background)
            .navigationTitle("Business Assets")
            .toolbar {
                // Nothing while this tab is kept alive behind another one.
                if isActiveTab {
                    ToolbarItem(placement: .primaryAction) {
                        Button { activeSheet = .add } label: { Label("Add", systemImage: "plus") }
                            .tint(AppTheme.accent)
                            .help("New Asset (⇧⌘N)")
                    }
                }
            }
            .sheet(item: $activeSheet) { sheet in
                NavigationStack {
                    switch sheet {
                    case .add:
                        AddAssetView()
                    case .edit(let box, let startsWithDisposal):
                        AddAssetView(assetToEdit: box.object, startsWithDisposal: startsWithDisposal)
                    }
                }
                // A macOS sheet is sized from the fitting size of its root, and a
                // NavigationStack does not forward its child's minimums.
                .frame(minWidth: 560, idealWidth: 620, minHeight: 640, idealHeight: 780)
            }
            .appAlert($alert)
            .onPendingCommand(.newAsset, in: tabManager) { activeSheet = .add }
        }
        #if os(macOS)
        .frame(minWidth: 700, minHeight: 520)
        #endif
    }

    // MARK: Content

    private var content: some View {
        let model = model
        return VStack(spacing: 0) {
            header(model)
            List {
                if !model.inUse.entries.isEmpty {
                    section(Text("In use"), model.inUse)
                }
                if !model.disposed.entries.isEmpty {
                    // Only assets that left the books in the selected year: an
                    // asset disposed of earlier is no longer part of this year.
                    section(Text("Disposed in \(FiscalCalendar.yearText(selectedYear))"), model.disposed)
                }
                if model.isEmpty {
                    Text("No assets in \(FiscalCalendar.yearText(selectedYear)).")
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
        }
    }

    private func header(_ model: AssetListModel) -> some View {
        HStack(spacing: 12) {
            Text("Fiscal Year:")
                .font(.headline)
                .foregroundStyle(.secondary)
            Picker("Fiscal Year", selection: $selectedYear) {
                ForEach(availableYears, id: \.self) { year in
                    Text(verbatim: FiscalCalendar.yearText(year)).tag(year)
                }
            }
            .labelsHidden()
            .fixedSize()
            if yearLock.isClosed(selectedYear) {
                StatusBadge("Closed", tone: .neutral, systemImage: "lock.fill")
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("Depreciation \(FiscalCalendar.yearText(selectedYear))")
                    .font(.caption).foregroundStyle(.secondary)
                AmountText(model.inUse.depreciation + model.disposed.depreciation)
                    .font(.title3.weight(.semibold))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    /// The section title with the three column headings, which stay visible
    /// while the rows scroll.
    private func sectionHeader(_ title: Text) -> some View {
        HStack(spacing: 12) {
            title.font(.headline).foregroundStyle(.primary)
            Spacer(minLength: 0)
            Text("Cost").frame(width: Self.amountWidth, alignment: .trailing)
            Text("Book value \(FiscalCalendar.yearText(selectedYear))")
                .frame(width: Self.amountWidth, alignment: .trailing)
            Text("Depreciation").frame(width: Self.amountWidth, alignment: .trailing)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private func section(_ title: Text, _ section: AssetListSection) -> some View {
        Section {
            ForEach(section.entries) { entry in
                if let asset = assetsByID[entry.id] {
                    Button {
                        activeSheet = .edit(ManagedObjectBox(asset), startsWithDisposal: false)
                    } label: {
                        AssetRow(entry: entry, year: selectedYear)
                            // The row is mostly Spacer, which is not hit-testable.
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu { contextMenu(for: asset, entry: entry) }
                }
            }
            totalsRow(section)
        } header: {
            sectionHeader(title)
        }
    }

    private func totalsRow(_ section: AssetListSection) -> some View {
        HStack(spacing: 12) {
            Text("Total").fontWeight(.semibold)
            Spacer(minLength: 0)
            AmountText(section.cost, showsCurrency: false).frame(width: Self.amountWidth, alignment: .trailing)
            AmountText(section.bookValue, showsCurrency: false).frame(width: Self.amountWidth, alignment: .trailing)
            AmountText(section.depreciation, showsCurrency: false).frame(width: Self.amountWidth, alignment: .trailing)
        }
        .font(.callout.weight(.semibold))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.amountsSummary(
            label: AppLanguage.localized("Total"), cost: section.cost, bookValue: section.bookValue,
            depreciation: section.depreciation, year: selectedYear)))
    }

    @ViewBuilder
    private func contextMenu(for asset: AssetItem, entry: AssetListEntry) -> some View {
        Button {
            activeSheet = .edit(ManagedObjectBox(asset), startsWithDisposal: false)
        } label: {
            Label("Edit", systemImage: "pencil")
        }
        if entry.status == .inUse {
            Button {
                activeSheet = .edit(ManagedObjectBox(asset), startsWithDisposal: true)
            } label: {
                Label("Mark as Disposed", systemImage: "archivebox")
            }
        }
        Divider()
        Button(role: .destructive) {
            requestDelete(asset)
        } label: {
            Label("Delete Asset", systemImage: "trash")
        }
    }

    static let amountWidth: CGFloat = 112

    /// "Total, Cost CHF 1’000.00, Book value 2026 CHF 600.00, Depreciation CHF 400.00",
    /// so a screen reader names the columns.
    static func amountsSummary(label: String, cost: Double, bookValue: Double, depreciation: Double, year: Int) -> String {
        let language = AppLanguage.current
        let book = String(format: AppLanguage.localized("Book value %@", language: language), FiscalCalendar.yearText(year))
        return [
            label,
            "\(AppLanguage.localized("Cost", language: language)) \(SwissFormat.chf(cost))",
            "\(book) \(SwissFormat.chf(bookValue))",
            "\(AppLanguage.localized("Depreciation", language: language)) \(SwissFormat.chf(depreciation))",
        ].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func requestDelete(_ asset: AssetItem) {
        alert = .deleteAsset(asset, isClosed: yearLock.isClosed) {
            viewContext.delete(asset)
            if let message = viewContext.saveOrRollback() {
                alert = .error("Could Not Delete", message)
            }
        }
    }
}

/// One asset: name, class and method, status, and the three amounts.
struct AssetRow: View {
    let entry: AssetListEntry
    let year: Int
    @Environment(\.locale) private var locale

    private var language: String { locale.language.languageCode?.identifier ?? "en" }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(verbatim: entry.name)
                        .font(.headline)
                        .lineLimit(2)
                    statusBadge
                }
                Text(verbatim: detailLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if entry.classIsInferred {
                    Label("Class inferred from rate — please confirm", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let result = entry.gainOrLoss {
                    HStack(spacing: 4) {
                        Text(result < 0 ? "Loss on disposal" : "Gain on disposal")
                        // The label says gain or loss, so show the size without a sign.
                        AmountText(abs(result), style: result < 0 ? .expense : .secondary)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            AmountText(entry.cost, showsCurrency: false)
                .frame(width: AssetsListView.amountWidth, alignment: .trailing)
            AmountText(entry.bookValue, showsCurrency: false)
                .frame(width: AssetsListView.amountWidth, alignment: .trailing)
            AmountText(entry.depreciation, showsCurrency: false)
                .frame(width: AssetsListView.amountWidth, alignment: .trailing)
        }
        .padding(.vertical, 6)
        .help(entry.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(entry.name), \(detailLine). " + AssetsListView.amountsSummary(
            label: "", cost: entry.cost, bookValue: entry.bookValue, depreciation: entry.depreciation, year: year)))
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch entry.status {
        case .inUse:
            StatusBadge("In use", tone: .positive)
        case .disposed(let kind):
            if let kind {
                StatusBadge(kind.label, tone: kind == .privateWithdrawal ? .info : .neutral)
            } else {
                StatusBadge("Disposed", tone: .neutral)
            }
        }
    }

    /// "Office Furniture · Declining 25 % · bought 10.02.2025".
    private var detailLine: String {
        let name = AppLanguage.localized(entry.assetClass.rawValue, language: language)
        let method = AppLanguage.localized(entry.isLinear ? "Linear" : "Declining", language: language)
        var parts = [name, "\(method) \(SwissFormat.percent(entry.ratePercent))"]
        if let date = entry.purchaseDate {
            parts.append("\(AppLanguage.localized("bought", language: language)) \(SwissFormat.date(date))")
        }
        if case .disposed = entry.status, let date = entry.disposalDate {
            parts.append("\(AppLanguage.localized("disposed", language: language)) \(SwissFormat.date(date))")
        }
        return parts.joined(separator: " · ")
    }
}
