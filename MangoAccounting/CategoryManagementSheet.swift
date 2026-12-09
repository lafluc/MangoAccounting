// CategoryManagementSheet.swift

import SwiftUI
import CoreData

struct CategoryManagementSheet: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var categoryManager: CategoryManager

    @State private var newName: [TransactionKind: String] = [:]
    @State private var addError: [TransactionKind: CategoryNameError] = [:]
    /// How many entries use each category, by `CategoryManager.usageKey`.
    @State private var usage: [String: Int] = [:]

    // Renaming
    @State private var renaming: (kind: TransactionKind, name: String)?
    @State private var renamedText = ""
    @State private var showRenameAlert = false

    @State private var alert: AlertRequest?
    /// The kind whose "New ... Category" field has the keyboard focus, if any.
    @FocusState private var focusedAddField: TransactionKind?

    private let kinds: [TransactionKind] = [.income, .expense]

    init(categoryManager: CategoryManager = .shared) {
        self.categoryManager = categoryManager
    }

    var body: some View {
        NavigationStack {
            List {
                if categoryManager.hasUnreadableCopy {
                    Section {
                        FieldMessage(
                            "A stored category list could not be read by this version of the app. It is kept unchanged, and Export All Data… includes it.",
                            kind: .warning
                        )
                    }
                }
                ForEach(kinds) { kind in
                    section(for: kind)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Manage Categories")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: addStandardCategories) {
                        Label("Add Swiss Standard Categories", systemImage: "text.badge.plus")
                    }
                    .help("Add the Swiss standard categories that are not in your lists yet")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        // Return in an add field adds the category; it must not close the sheet.
                        .keyboardShortcut(focusedAddField == nil ? .defaultAction : nil)
                }
            }
            .alert("Rename Category", isPresented: $showRenameAlert) {
                TextField("New category name", text: $renamedText)
                Button("Save") { commitRename() }
                Button("Cancel", role: .cancel) { renaming = nil }
            } message: {
                Text("This will also update all existing transactions that use this category.")
            }
        }
        // Attached to the outer view: the rename alert holds a text field and has
        // to keep its own slot, so results are reported through this one.
        .appAlert($alert)
        .task { loadUsage() }
        // Escape closes the sheet like Return on Done. While a text field is
        // being edited, the first Escape ends the edit (the typed text stays)
        // and a second Escape closes the sheet.
        .onExitCommand { dismiss() }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 500, minHeight: 520, idealHeight: 620)
        #endif
    }

    // MARK: - Sections

    private func section(for kind: TransactionKind) -> some View {
        let names = categoryManager.categories(for: kind)
        return Section {
            ForEach(names, id: \.self) { name in
                row(name, kind: kind)
            }
            .onMove { offsets, destination in
                categoryManager.move(kind: kind, from: offsets, to: destination)
            }
            addRow(kind)
            markExplanation(kind)
        } header: {
            Text(kind == .income ? "Income categories" : "Expense categories")
                .font(.headline)
        }
    }

    /// What the mark of `kind`'s categories is for, under the list: a row,
    /// because a section footer of a macOS list keeps to one line.
    private func markExplanation(_ kind: TransactionKind) -> some View {
        Label {
            Text(kind == .income
                ? "Mark the categories whose income is not VAT turnover, such as exempt supplies or subsidies: they are left out of the VAT threshold."
                : "Mark the categories in which you book goods and materials: the annual report then works out the cost of goods for Form 15a.")
        } icon: {
            Image(systemName: "tag")
        }
        .font(.caption)
        .foregroundStyle(AppTheme.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ name: String, kind: TransactionKind) -> some View {
        let reserved = CategoryDisplay.isReserved(name)
        let uses = usage[CategoryManager.usageKey(kind: kind.rawValue, name: name)] ?? 0
        let mark = categoryManager.mark(of: name, kind: kind)
        return HStack(spacing: 10) {
            CategoryDisplay.text(name)
            if reserved {
                Image(systemName: "lock.fill")
                    .imageScale(.small)
                    .foregroundStyle(AppTheme.textSecondary)
                    .help("The car logbook depends on this category, so it cannot be renamed or deleted.")
            }
            if let mark {
                StatusBadge(mark.label, tone: .info, systemImage: "tag.fill")
                    .help(Text(mark.help))
            }
            Spacer()
            if uses > 0 {
                Text(verbatim: SwissFormat.decimal(Double(uses), maxFractionDigits: 0))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
                    .help("Transactions using this category")
            }
            if let available = CategoryMark.available(for: kind) {
                markButton(available, name: name, isOn: mark == available, disabled: reserved)
            }
            Button {
                renaming = (kind, name)
                renamedText = name
                showRenameAlert = true
            } label: { Image(systemName: "pencil") }
                .buttonStyle(.borderless)
                .disabled(reserved)
                .help("Rename category")
                .accessibilityLabel("Rename category")

            Button { requestDelete(name, kind: kind, uses: uses) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .disabled(reserved)
                .help("Delete category")
                .accessibilityLabel("Delete category")
        }
    }

    /// Sets or clears the mark; the badge beside the name shows it.
    private func markButton(_ mark: CategoryMark, name: String, isOn: Bool, disabled: Bool) -> some View {
        Button {
            categoryManager.setMark(mark, on: name, !isOn, in: viewContext)
        } label: {
            Image(systemName: isOn ? "tag.fill" : "tag")
        }
        .buttonStyle(.borderless)
        .disabled(disabled)
        .help(Text(mark.help))
        .accessibilityLabel(Text(mark.label))
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityIdentifier("category-mark-\(name)")
    }

    private func addRow(_ kind: TransactionKind) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                TextField(
                    kind == .income ? "New Income Category" : "New Expense Category",
                    text: Binding(get: { newName[kind] ?? "" }, set: { newName[kind] = $0; addError[kind] = nil })
                )
                .textFieldStyle(.roundedBorder)
                .focused($focusedAddField, equals: kind)
                .onSubmit { add(kind) }
                Button("Add") { add(kind) }
                    .disabled(CategoryRules.cleaned(newName[kind] ?? "").isEmpty)
            }
            if let error = addError[kind] { nameMessage(error) }
        }
    }

    private func nameMessage(_ error: CategoryNameError) -> some View {
        switch error {
        case .empty: return FieldMessage("Enter a name.")
        case .tooLong: return FieldMessage("The name is too long (60 characters at most).")
        case .reserved: return FieldMessage("This name is used by the app itself. Choose another one.")
        case .duplicate: return FieldMessage("There is already a category with this name.")
        }
    }

    // MARK: - Actions

    private func add(_ kind: TransactionKind) {
        switch categoryManager.add(newName[kind] ?? "", kind: kind) {
        case .success:
            newName[kind] = ""
            addError[kind] = nil
        case .failure(let error):
            addError[kind] = error
        }
    }

    private func addStandardCategories() {
        let added = categoryManager.addSwissStandardCategories()
        alert = AlertRequest(
            title: "Swiss Standard Categories",
            message: added == 0
                ? Text("All Swiss standard categories are already in your lists.")
                : added == 1 ? Text("1 category was added.") : Text("\(added) categories were added."),
            confirm: nil
        )
    }

    private func commitRename() {
        guard let target = renaming else { return }
        renaming = nil
        // Renaming changes every entry that uses the category, closed fiscal
        // years included; say so before touching books that are already closed.
        let closed = CategoryManager.closedYearImpact(of: target.name, kind: target.kind, in: viewContext)
        let newName = CategoryRules.cleaned(renamedText)
        guard !closed.isEmpty, newName != target.name,
              CategoryRules.validate(renamedText, existing: categoryManager.categories(for: target.kind),
                                     renaming: target.name) == .success(newName) else {
            performRename(target)
            return
        }
        let count = closed.values.reduce(0, +)
        let years = closed.keys.sorted().map(FiscalCalendar.yearText).joined(separator: ", ")
        alert = .confirm(
            title: "Rename in a Closed Fiscal Year?",
            message: count == 1
                ? Text("Renames 1 transaction in closed fiscal year \(years). The change is logged.")
                : Text("Renames \(SwissFormat.count(count)) transactions in closed fiscal year \(years). The change is logged."),
            label: "Rename",
            role: nil
        ) { performRename(target) }
    }

    private func performRename(_ target: (kind: TransactionKind, name: String)) {
        switch categoryManager.rename(target.name, to: renamedText, kind: target.kind, in: viewContext) {
        case .success:
            loadUsage()
        case .failure(.name(let error)):
            alert = .error("Could Not Rename", message(for: error))
        case .failure(.saveFailed(let message)):
            alert = .error("Could Not Rename", message)
        }
    }

    private func message(for error: CategoryNameError) -> String {
        switch error {
        case .empty: return AppLanguage.localized("Enter a name.")
        case .tooLong: return AppLanguage.localized("The name is too long (60 characters at most).")
        case .reserved: return AppLanguage.localized("This name is used by the app itself. Choose another one.")
        case .duplicate: return AppLanguage.localized("There is already a category with this name.")
        }
    }

    private func requestDelete(_ name: String, kind: TransactionKind, uses: Int) {
        let usageText = uses == 0
            ? Text("No transactions use this category.")
            : uses == 1
            ? Text("Used by 1 transaction. It keeps this category name and still appears under it in reports, but it will no longer be offered for new transactions.")
            : Text("Used by \(SwissFormat.count(uses)) transactions. They keep this category name and still appear under it in reports, but it will no longer be offered for new transactions.")
        // The mark goes with the category: its entries then count as unmarked.
        let markText: Text? = switch categoryManager.mark(of: name, kind: kind) {
        case .goodsAndMaterials?: Text("Its mark “Goods and materials” is removed, so its payments no longer count for Form 15a, item 2 b.")
        case .notVATTurnover?: Text("Its mark “Not VAT turnover” is removed, so its income counts towards the VAT threshold again.")
        case nil: nil
        }
        alert = .confirm(
            title: "Delete Category?",
            message: markText.map { usageText + Text(verbatim: " ") + $0 } ?? usageText,
            label: "Delete"
        ) {
            withAnimation { categoryManager.delete(name, kind: kind, in: viewContext) }
            loadUsage()
        }
    }

    private func loadUsage() {
        usage = CategoryManager.usageCounts(in: viewContext)
    }
}
