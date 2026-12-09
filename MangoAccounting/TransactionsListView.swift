// TransactionsListView.swift

import SwiftUI
import CoreData

struct TransactionsListView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var tabManager: TabSelectionManager
    /// False while this tab is kept alive behind another one.
    @Environment(\.isActiveTab) private var isActiveTab
    @ObservedObject private var categoryManager = CategoryManager.shared
    @ObservedObject private var fiscalYearLock = FiscalYearLock.shared

    // MARK: - Sort, filter, search state
    @State private var searchQuery = ""
    @State private var sortOption: LedgerSortOption = .dateDescending
    @State private var kindFilter: LedgerKindFilter = .all
    /// nil = every category.
    @State private var categoryFilter: String?
    @State private var selectedYear = FiscalCalendar.year(of: Date())
    @State private var selection: Set<NSManagedObjectID> = []

    @FetchRequest private var transactions: FetchedResults<TransactionItem>

    /// Years the ledger spans and the categories used in the selected year,
    /// refreshed when data is saved (they used to be read once on appear, so a
    /// new entry in another year left the picker stale).
    @State private var ledgerYears: [Int] = []
    @State private var yearCategories: [String] = []
    /// The entries that have a receipt, so a row can show its paperclip
    /// without loading the receipt.
    @State private var receiptIDs: Set<NSManagedObjectID>?
    /// Saves that arrived while this tab was hidden.
    @State private var refresh = TabRefresh()

    /// Which editor sheet is open, if any.
    ///
    /// One piece of state, not one flag per sheet: SwiftUI honours a single
    /// `.sheet` modifier per view, so two stacked modifiers meant Duplicate
    /// silently did nothing.
    private enum ActiveSheet: Identifiable {
        case add
        case duplicate(ManagedObjectBox<TransactionItem>)
        case edit(ManagedObjectBox<TransactionItem>)

        var id: String {
            switch self {
            case .add: return "add"
            case .duplicate(let box): return "duplicate:\(box.id)"
            case .edit(let box): return "edit:\(box.id)"
            }
        }
    }

    @State private var activeSheet: ActiveSheet?
    @State private var alert: AlertRequest?

    init() {
        // Predicated from the start. Built unfiltered before, so the first frame
        // rendered every transaction of every year and then animated them away.
        // Without the receipt data, which a search across every year read for
        // every entry; `updateFetchRequest` keeps that when it changes the
        // predicate and the order.
        _transactions = FetchRequest(
            fetchRequest: LedgerQuery.fetchRequest(
                year: FiscalCalendar.year(of: Date()), kind: .all, category: nil, sort: .dateDescending
            ),
            animation: .default
        )
    }

    // MARK: - Derived state

    /// The rows the list shows. A search runs over every fiscal year, so the
    /// body filters once per update and hands the rows to every part that
    /// shows them (`body`).
    private var visibleTransactions: [TransactionItem] {
        let query = searchQuery.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? Array(transactions) : LedgerQuery.filter(transactions, search: query)
    }

    private var selectedTransactions: [TransactionItem] {
        visibleTransactions.filter { selection.contains($0.objectID) }
    }

    /// A search looks through every fiscal year, not only the selected one.
    private var isSearching: Bool {
        !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var hasActiveFilters: Bool {
        kindFilter != .all || categoryFilter != nil || !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var filterCategories: [String] {
        LedgerQuery.filterCategories(
            managed: categoryManager.incomeCategories + categoryManager.expenseCategories,
            used: yearCategories + [categoryFilter].compactMap { $0 }
        )
    }

    /// Years the user can switch to: every year that holds data, plus the current
    /// one and whatever is selected.
    private var availableYears: [Int] {
        var years = Set(ledgerYears)
        years.insert(FiscalCalendar.year(of: Date()))
        years.insert(selectedYear)
        return years.sorted(by: >)
    }

    // MARK: - Body

    var body: some View {
        let visible = visibleTransactions
        NavigationSplitView {
            sidebar(visible)
                .navigationSplitViewColumnWidth(min: 380, ideal: 440, max: 560)
        } detail: {
            detailColumn(selected: visible.filter { selection.contains($0.objectID) })
        }
        .onPendingCommand(.newTransaction, in: tabManager) {
            // Ignored while an editor is open: replacing it would drop unsaved work
            // without the discard confirmation.
            if activeSheet == nil {
                activeSheet = .add
            } else {
                #if os(macOS)
                NSSound.beep()
                #endif
            }
        }
        .sheet(item: $activeSheet) { sheet in
            NavigationStack {
                switch sheet {
                case .add:
                    AddTransactionView()
                case .duplicate(let box):
                    AddTransactionView(prefillSource: box.object)
                case .edit(let box):
                    AddTransactionView(transactionToEdit: box.object)
                }
            }
            // A macOS sheet is sized from the fitting size of its root, and a
            // NavigationStack does not forward its child's minimums. The frame has
            // to be here, not inside AddTransactionView.
            .frame(minWidth: 540, idealWidth: 580, minHeight: 600, idealHeight: 720)
        }
        .appAlert($alert)
        .onChange(of: sortOption) { updateFetchRequest() }
        .onChange(of: kindFilter) { updateFetchRequest() }
        .onChange(of: categoryFilter) { updateFetchRequest() }
        .onChange(of: isSearching) { updateFetchRequest() }
        .onChange(of: selectedYear) {
            updateFetchRequest()
            reloadLedgerFacts()
        }
        .onChange(of: transactions.map(\.objectID)) { _, visible in
            // A row that is filtered out or deleted cannot stay selected.
            selection.formIntersection(visible)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSManagedObjectContextDidSave, object: viewContext)) { note in
            // A hidden tab does no work and keeps its selection and year; it
            // notes that it is stale and catches up once when it is shown again
            // (see the onChange below).
            guard refresh.changed(isActive: isActiveTab) else { return }
            followSavedTransactions(note)
            reloadLedgerFacts()
        }
        .onChange(of: isActiveTab) { _, active in
            // Only a tab that missed a save reads again; showing a tab that
            // saw every change needs no reload.
            if refresh.activeChanged(to: active) { reloadLedgerFacts() }
        }
        .task {
            categoryManager.seedSwissPresetsIfNewUser(in: viewContext)
            updateFetchRequest()
            reloadLedgerFacts()
        }
        #if os(macOS)
        .frame(minWidth: 860, minHeight: 620)
        #endif
    }

    // MARK: - Sidebar

    private func sidebar(_ visible: [TransactionItem]) -> some View {
        VStack(spacing: 0) {
            TabSearchField(text: $searchQuery, prompt: "Search description, category, voucher, amount, date")
                .padding(.horizontal, 16)
                .padding(.top, 10)
            fiscalYearHeader(count: visible.count)
            if hasActiveFilters { filterChips }
            listBody(visible)
        }
        .navigationTitle("Transactions")
        .toolbar { mainToolbar }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !transactions.isEmpty { totalsBar(visible) }
        }
    }

    private func fiscalYearHeader(count: Int) -> some View {
        HStack(spacing: 8) {
            Text(isSearching ? "All fiscal years" : "Fiscal year:")
                .font(.headline)
                .foregroundStyle(AppTheme.textSecondary)

            if !isSearching { yearMenu }
            Spacer()
            entryCount(count)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func entryCount(_ count: Int) -> some View {
        Group {
            if count == 1 { Text("1 transaction") } else { Text("\(SwissFormat.count(count)) transactions") }
        }
        .font(.callout.monospacedDigit())
        .foregroundStyle(AppTheme.textSecondary)
    }

    private var yearMenu: some View {
        HStack(spacing: 8) {
            // The same picker as the asset register, so the control looks and
            // behaves the same in both lists.
            Picker("Fiscal year", selection: $selectedYear) {
                ForEach(availableYears, id: \.self) { year in
                    Text(verbatim: FiscalCalendar.yearText(year)).tag(year)
                }
            }
            .labelsHidden()
            .fixedSize()

            if fiscalYearLock.isClosed(selectedYear) {
                StatusBadge("Closed", tone: .warning, systemImage: "lock.fill")
            }
        }
    }

    private var filterChips: some View {
        HStack(alignment: .top, spacing: 8) {
            WrappingHStack(spacing: 6, lineSpacing: 6) {
                if kindFilter != .all {
                    FilterChip(text: Text(kindFilter.label)) { kindFilter = .all }
                }
                if let categoryFilter {
                    FilterChip(text: CategoryDisplay.text(categoryFilter)) { self.categoryFilter = nil }
                }
                let query = searchQuery.trimmingCharacters(in: .whitespaces)
                if !query.isEmpty {
                    FilterChip(text: Text(verbatim: "“\(query)”")) { searchQuery = "" }
                }
            }
            Spacer(minLength: 0)
            Button("Clear Filters", action: clearFilters)
                #if os(macOS)
                .buttonStyle(.link)
                #endif
                .font(.callout)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func listBody(_ visible: [TransactionItem]) -> some View {
        if transactions.isEmpty {
            if hasActiveFilters || !ledgerYears.isEmpty {
                ContentUnavailableView {
                    Label("Nothing Matches These Filters", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("No transactions in this year, type or category. Try a different fiscal year or clear the filters.")
                } actions: {
                    if hasActiveFilters { Button("Clear Filters", action: clearFilters) }
                }
            } else {
                ContentUnavailableView {
                    Label("No Transactions Yet", systemImage: "tray.fill")
                } description: {
                    Text("Add your first income or expense transaction for this year.")
                } actions: {
                    Button("New Transaction") { activeSheet = .add }
                }
            }
        } else {
            List(selection: $selection) {
                ForEach(visible, id: \.objectID) { transaction in
                    TransactionRowView(transaction: transaction, receiptStatus: .init(receiptIDs: receiptIDs, for: transaction.objectID))
                }
            }
            .contextMenu(forSelectionType: NSManagedObjectID.self) { ids in
                rowMenu(for: ids)
            } primaryAction: { ids in
                if let item = transactions.first(where: { ids.contains($0.objectID) }), ids.count == 1 {
                    activeSheet = .edit(ManagedObjectBox(item))
                }
            }
            #if os(macOS)
            .onDeleteCommand { requestDelete(selectedTransactions) }
            #endif
            .overlay {
                if visible.isEmpty { ContentUnavailableView.search(text: searchQuery) }
            }
        }
    }

    @ViewBuilder
    private func rowMenu(for ids: Set<NSManagedObjectID>) -> some View {
        let items = visibleTransactions.filter { ids.contains($0.objectID) }
        if items.count == 1, let item = items.first {
            Button { activeSheet = .edit(ManagedObjectBox(item)) } label: {
                Label("Edit", systemImage: "pencil")
            }
            Button { activeSheet = .duplicate(ManagedObjectBox(item)) } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            Divider()
        }
        if !items.isEmpty {
            Button(role: .destructive) { requestDelete(items) } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    // MARK: - Totals

    /// Sums of the rows shown, so a filter or search immediately says what the
    /// matching entries add up to.
    private func totalsBar(_ visible: [TransactionItem]) -> some View {
        let totals = LedgerTotals(visible)
        return VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                totalColumn("Total income", totals.income, style: .income)
                totalColumn("Total expenses", totals.expenses, style: .expense)
                totalColumn("Balance", totals.balance, style: .signed)
            }
            if totals.hasPrivate {
                HStack {
                    Text("Private withdrawals")
                    AmountText(totals.privateWithdrawals, style: .secondary)
                    Spacer()
                    Text("Private contributions")
                    AmountText(totals.privateContributions, style: .secondary)
                }
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func totalColumn(_ title: LocalizedStringKey, _ amount: Double, style: AmountText.Style) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(AppTheme.textSecondary)
            AmountText(amount, style: style)
                .font(.callout.weight(.semibold))
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Detail

    @ViewBuilder
    private func detailColumn(selected: [TransactionItem]) -> some View {
        if selected.count == 1, let transaction = selected.first {
            TransactionDetailView(transaction: transaction)
                .id(transaction.objectID)
        } else if selected.count > 1 {
            ContentUnavailableView {
                Label("\(SwissFormat.count(selected.count)) Transactions Selected", systemImage: "checklist")
            } description: {
                let totals = LedgerTotals(selected)
                Text("Balance \(SwissFormat.chf(totals.balance))")
            } actions: {
                Button("Delete…", role: .destructive) { requestDelete(selected) }
            }
        } else {
            ContentUnavailableView(
                "No Transaction Selected",
                systemImage: "list.bullet.rectangle",
                description: Text("Choose a transaction to see its details and attachment.")
            )
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var mainToolbar: some ToolbarContent {
        // Nothing while this tab is kept alive behind another one.
        if isActiveTab {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Picker("Sort", selection: $sortOption) {
                        ForEach(LedgerSortOption.allCases) { option in
                            Text(LocalizedStringKey(option.rawValue)).tag(option)
                        }
                    }
                    Divider()
                    Picker("Filter by Type", selection: $kindFilter) {
                        ForEach(LedgerKindFilter.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    Picker("Filter by Category", selection: $categoryFilter) {
                        Text("All").tag(String?.none)
                        ForEach(filterCategories, id: \.self) { category in
                            CategoryDisplay.text(category).tag(String?.some(category))
                        }
                    }
                    if hasActiveFilters {
                        Divider()
                        Button("Clear Filters", action: clearFilters)
                    }
                } label: {
                    Label("Sort & Filter", systemImage: "line.3.horizontal.decrease.circle")
                }
                .help("Sort and filter the list")
                .accessibilityLabel("Sort & Filter")

                Button { activeSheet = .add } label: {
                    Label("Add", systemImage: "plus")
                }
                .help("New Transaction (⌘N)")
            }
        }
    }

    // MARK: - Data

    private func clearFilters() {
        kindFilter = .all
        categoryFilter = nil
        searchQuery = ""
    }

    private func updateFetchRequest() {
        transactions.nsSortDescriptors = sortOption.sortDescriptors
        transactions.nsPredicate = LedgerQuery.predicate(
            year: isSearching ? nil : selectedYear, kind: kindFilter, category: categoryFilter)
    }

    private func reloadLedgerFacts() {
        ledgerYears = TransactionYears.spanned(in: viewContext)
        yearCategories = TransactionYears.categories(inYear: selectedYear, in: viewContext)
        receiptIDs = LedgerQuery.idsWithReceipt(in: viewContext)
    }

    /// After an entry is saved: show the year it landed in and select it, so a
    /// new entry in another year does not vanish from view.
    private func followSavedTransactions(_ note: Notification) {
        let inserted = note.userInfo?[NSInsertedObjectsKey] as? Set<NSManagedObject> ?? []
        let updated = note.userInfo?[NSUpdatedObjectsKey] as? Set<NSManagedObject> ?? []
        let saved = inserted.union(updated).compactMap { $0 as? TransactionItem }
        guard !saved.isEmpty else { return }

        if !saved.contains(where: { $0.date.map(FiscalCalendar.year(of:)) == selectedYear }),
           let year = saved.first?.date.map(FiscalCalendar.year(of:)) {
            selectedYear = year
        }
        if let created = inserted.compactMap({ $0 as? TransactionItem }).first {
            selection = [created.objectID]
        }
    }

    // MARK: - Delete

    private func requestDelete(_ targets: [TransactionItem]) {
        guard !targets.isEmpty else { return }
        alert = LedgerDeletion.confirmation(for: targets) { delete(targets) }
    }

    private func delete(_ targets: [TransactionItem]) {
        let ids = Set(targets.map(\.objectID))
        withAnimation {
            for target in targets where !target.isDeleted {
                viewContext.delete(target)
            }
            if let message = viewContext.saveOrRollback() {
                alert = .error("Could Not Delete", message)
            } else {
                selection.subtract(ids)
            }
        }
    }
}

/// An active filter shown as a removable capsule.
private struct FilterChip: View {
    let text: Text
    let onRemove: () -> Void

    var body: some View {
        Button(action: onRemove) {
            HStack(spacing: 4) {
                text.lineLimit(1)
                Image(systemName: "xmark.circle.fill").imageScale(.small)
            }
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(AppTheme.accent.opacity(0.16), in: Capsule())
            .foregroundStyle(AppTheme.textPrimary)
        }
        .buttonStyle(.plain)
        // The label states the action and keeps the filter's text, so VoiceOver
        // does not read the bare text of a button that removes it.
        .accessibilityLabel(Text("Remove filter:") + Text(verbatim: " ") + text)
        .help("Remove this filter")
    }
}
