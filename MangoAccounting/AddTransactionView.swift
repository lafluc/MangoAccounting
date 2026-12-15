// AddTransactionView.swift

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// The editor for one ledger entry, used for "New", "Duplicate" and "Edit".
///
/// All field state lives in one `TransactionFormValues`; the rules (validation,
/// CHF amount, what is written to the entry) are there and are unit tested.
struct AddTransactionView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss

    @ObservedObject private var categoryManager = CategoryManager.shared
    @ObservedObject private var closedYears = FiscalYearLock.shared
    @StateObject private var userSettings = UserSettings()

    var transactionToEdit: TransactionItem?
    /// When set, the form opens as a *new* transaction prefilled from this one.
    /// Used by the Duplicate action; the source object is never modified.
    var prefillSource: TransactionItem?

    @State private var form: TransactionFormValues
    /// The values the form opened with, to tell whether Cancel would lose work.
    @State private var initial: TransactionFormValues

    // MARK: Currency entry ("Other…")
    @State private var isEnteringCurrency = false
    /// Text that a number field refused (`SwissNumberField`).
    @State private var amountRefusal: NumberFieldRefusal?
    @State private var rateRefusal: NumberFieldRefusal?
    @State private var kilometreRefusal: NumberFieldRefusal?
    @State private var customCurrencyCode = ""

    // MARK: Sheets, alerts
    @State private var showCategorySheet = false
    /// How many category renames had happened when the category sheet opened.
    @State private var renameLogMark = 0
    @State private var alert: AlertRequest?

    // MARK: Title suggestions
    @State private var allTitleSuggestions: [TitleSuggestion] = []

    // MARK: Receipt
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showingFileImporter = false
    @State private var isDropTargeted = false

    init(transactionToEdit: TransactionItem? = nil, prefillSource: TransactionItem? = nil) {
        self.transactionToEdit = transactionToEdit
        self.prefillSource = prefillSource
        let values: TransactionFormValues
        if let transactionToEdit {
            values = TransactionFormValues(editing: transactionToEdit)
        } else if let prefillSource {
            values = TransactionFormValues(duplicating: prefillSource)
        } else {
            values = TransactionFormValues()
        }
        _form = State(initialValue: values)
        _initial = State(initialValue: values)
    }

    // MARK: - Derived state

    private var isEditing: Bool { transactionToEdit != nil }

    private var navigationTitle: LocalizedStringKey {
        isEditing ? "Edit Transaction" : "New Transaction"
    }

    private var isDirty: Bool { form.hasChanges(comparedTo: initial) }

    /// Suggestions are only offered while composing; an edit already has a title.
    private var titleSuggestions: [TitleSuggestion] {
        isEditing ? [] : TitleSuggestionStore.rank(allTitleSuggestions, matching: form.details)
    }

    /// Categories for the current kind, plus whatever this entry already uses.
    ///
    /// A stored category that is no longer in the list — renamed since, or never
    /// registered — would otherwise leave the picker blank while the value was
    /// still held and saved, which looked like data loss.
    private var availableCategories: [String] {
        let known = categoryManager.categories(for: form.kind)
        guard !form.category.isEmpty, !known.contains(form.category) else { return known }
        return known + [form.category]
    }

    private var currencyOptions: [String] {
        TransactionFormValues.currencyOptions(used: userSettings.usedCurrencies, selected: form.currency)
    }

    /// Closed fiscal years this save would change: the entry's new year and, when
    /// editing, the year it is leaving.
    private var touchedClosedYears: [Int] {
        var dates = [form.date]
        if let old = transactionToEdit?.date { dates.append(old) }
        return ClosedYearGuard.closedYears(touchedBy: dates, lock: closedYears)
    }

    private var yearsText: String {
        touchedClosedYears.map(FiscalCalendar.yearText).joined(separator: ", ")
    }

    /// Whether the date is after today in Swiss time.
    private var isDateInFuture: Bool {
        let endOfToday = FiscalCalendar.calendar.startOfDay(for: .now).addingTimeInterval(86_400)
        return form.date >= endOfToday
    }

    // MARK: - Body

    var body: some View {
        Form {
            generalSection
            amountSection
            if form.isCarExpense { carSection }
            receiptSection
            if !form.problems.isEmpty || isEnteringCurrency || !refusedFields.isEmpty { requirementsSection }
        }
        .formStyle(.grouped)
        .navigationTitle(Text(navigationTitle))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { requestCancel() }
                    .keyboardShortcut(.cancelAction)
            }
            // The confirm action lives in the toolbar rather than in the content.
            // macOS renders it in the sheet's bottom bar, which cannot be clipped
            // at any window size — the original bug was a Save button that could be.
            ToolbarItem(placement: .confirmationAction) {
                // Commits an amount still being typed before the form is read.
                Button(isEditing ? "Update" : "Save") { PendingEdits.commit { requestSave() } }
                    .disabled(!canSave)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .interactiveDismissDisabled(isDirty)
        .sheet(isPresented: $showCategorySheet, onDismiss: followCategoryRenames) {
            CategoryManagementSheet()
        }
        .task(id: selectedPhotoItem) { await importPickedPhoto() }
        .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: ReceiptFile.importableTypes) { result in
            switch result {
            case .success(let url): importReceipt(from: url)
            case .failure(let error): alert = .error("Could Not Attach Receipt", error.localizedDescription)
            }
        }
        .task {
            categoryManager.seedSwissPresetsIfNewUser(in: viewContext)
            allTitleSuggestions = TitleSuggestionStore.loadAll(in: viewContext)
        }
        .appAlert($alert)
    }

    // MARK: - General

    private var kindBinding: Binding<TransactionKind> {
        Binding(
            get: { form.kind },
            set: { newKind in
                // Only a change the user makes arrives here, so restoring stored
                // values never clears a category (the old onChange could not tell).
                form.category = TransactionFormValues.category(
                    form.category, afterSwitchingTo: newKind,
                    offered: categoryManager.categories(for: newKind))
                form.kind = newKind
            }
        )
    }

    private var generalSection: some View {
        Section("Details") {
            Picker("Type", selection: kindBinding) {
                ForEach(TransactionKind.allCases) { kind in
                    Text(kind.label).tag(kind)
                }
            }
            .accessibilityIdentifier("transaction-type")

            TextField("Description", text: $form.details, prompt: Text("Description (e.g., Lunch with client)"))
            if !titleSuggestions.isEmpty {
                TitleSuggestionRow(suggestions: titleSuggestions) { apply($0) }
            }

            TextField("Client / supplier", text: $form.counterparty)

            LabeledContent("Date") {
                DatePicker("Date", selection: $form.date, displayedComponents: .date)
                    .labelsHidden()
                    .swissDateFormatting()
            }
            if isDateInFuture {
                FieldMessage("This date is in the future.", kind: .warning)
            }
            if !touchedClosedYears.isEmpty {
                FieldMessage(touchedClosedYears.count == 1
                    ? Text("Fiscal year \(yearsText) is closed. You can still save; the change is logged.")
                    : Text("Fiscal years \(yearsText) are closed. You can still save; the change is logged."),
                    kind: .warning)
            }

            if form.kind.usesCategory { categoryRow }

            LabeledContent("Voucher No.") {
                if let label = transactionToEdit?.voucherLabel {
                    Text(verbatim: label).monospacedDigit()
                } else {
                    Text("Assigned on save").foregroundStyle(.secondary)
                }
            }
            if let item = transactionToEdit, item.voucherYear != 0,
               Int(item.voucherYear) != FiscalCalendar.year(of: form.date) {
                FieldMessage(Text("The voucher number will change because the date moves to fiscal year \(FiscalCalendar.yearText(FiscalCalendar.year(of: form.date)))."), kind: .info)
            }
        }
    }

    private var categoryRow: some View {
        HStack {
            Picker("Category", selection: $form.category) {
                Text("Select a category").tag("")
                ForEach(availableCategories, id: \.self) { name in
                    CategoryDisplay.text(name).tag(name)
                }
            }
            .accessibilityIdentifier("transaction-category")
            Button {
                renameLogMark = categoryManager.renameLog.count
                showCategorySheet = true
            } label: {
                Image(systemName: "pencil.and.list.clipboard")
            }
            .buttonStyle(.borderless)
            .help("Manage categories")
            .accessibilityLabel("Manage categories")
        }
    }

    // MARK: - Amount

    private var currencyBinding: Binding<String> {
        Binding(
            get: { form.currency },
            set: { choice in
                if choice == TransactionFormValues.otherCurrencyTag {
                    customCurrencyCode = ""
                    isEnteringCurrency = true
                } else {
                    form.setCurrency(choice)
                    isEnteringCurrency = false
                }
            }
        )
    }

    private var amountSection: some View {
        Section("Amount") {
            Picker("Currency", selection: currencyBinding) {
                ForEach(currencyOptions, id: \.self) { Text(verbatim: $0).tag($0) }
                Text("Other…").tag(TransactionFormValues.otherCurrencyTag)
            }
            .accessibilityLabel("Currency")

            if isEnteringCurrency { customCurrencyRow }

            SwissNumberField("Amount", value: $form.amount, format: .swissAmount(exactFractionDigits: 2),
                             prompt: Text("Amount"), refusal: $amountRefusal)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
            NumberFieldMessage(refusal: amountRefusal)
            if form.problems.contains(.amountNotPositive) {
                FieldMessage("The amount must be greater than zero.")
            }

            if form.currency != "CHF" {
                SwissNumberField(
                    "Rate (1 \(form.currency) = ? CHF)",
                    value: $form.rate,
                    format: .swissNumber(fractionDigits: 0...6),
                    prompt: Text("Rate"),
                    refusal: $rateRefusal
                )
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                NumberFieldMessage(refusal: rateRefusal)
                if form.problems.contains(.rateMissing) {
                    FieldMessage("Enter the exchange rate for this currency.")
                }
                if form.problems.contains(.rateNotPositive) {
                    FieldMessage("The exchange rate must be greater than zero.")
                }
                LabeledContent("Total in CHF") {
                    if let chf = form.chfAmount {
                        AmountText(chf)
                    } else {
                        Text(verbatim: "–").foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var customCurrencyRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Currency code", text: $customCurrencyCode, prompt: Text("e.g. GBP"))
                    .onSubmit(confirmCustomCurrency)
                Button("OK", action: confirmCustomCurrency)
                    .disabled(TransactionFormValues.normalizedCurrencyCode(customCurrencyCode) == nil)
                Button("Cancel") { isEnteringCurrency = false }
            }
            if !customCurrencyCode.isEmpty,
               TransactionFormValues.normalizedCurrencyCode(customCurrencyCode) == nil {
                FieldMessage("A currency code has three letters, for example GBP.")
            }
        }
    }

    private func confirmCustomCurrency() {
        guard let code = TransactionFormValues.normalizedCurrencyCode(customCurrencyCode) else { return }
        form.setCurrency(code)
        isEnteringCurrency = false
    }

    /// A category renamed in the management sheet is renamed in every stored entry,
    /// including the one open here. Follow it, or saving would write the old name
    /// back. The same mapping goes into `initial` so the rename is not an unsaved
    /// change.
    private func followCategoryRenames() {
        let renames = categoryManager.renameLog.dropFirst(renameLogMark)
        form.category = CategoryManager.applying(renames, to: form.category, kind: form.kind)
        initial.category = CategoryManager.applying(renames, to: initial.category, kind: initial.kind)
    }

    // MARK: - Car expenses

    private var carSection: some View {
        Section("Car expenses") {
            SwissNumberField("Kilometres", value: $form.kilometres, format: .swissNumber(fractionDigits: 0...1),
                             refusal: $kilometreRefusal)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
            NumberFieldMessage(refusal: kilometreRefusal)
            if form.problems.contains(.kilometresNegative) {
                FieldMessage("The kilometres cannot be negative.")
            }
            TextField("Trip details", text: $form.tripDetails,
                      prompt: Text("From – to, purpose (e.g. Zurich – Lucerne, client shoot)"), axis: .vertical)

            HStack {
                // The kilometres may still be typed in their field: commit them first.
                Button {
                    PendingEdits.commit { applyKilometreAmount() }
                } label: {
                    Text("Amount = km × CHF \(SwissFormat.decimal(userSettings.kilometreRate))")
                }
                .disabled(form.kilometreAmount(ratePerKilometre: userSettings.kilometreRate) == nil || form.currency != "CHF"
                          || kilometreRefusal != nil)
                .help("Fills in the amount from the kilometres at the flat rate set in Settings")
                InfoHint(
                    title: "Kilometre flat rate",
                    message: "A flat rate per kilometre, set in Settings. It is a simplification: a flat rate may not match the actual costs of your vehicle."
                )
            }
        }
    }

    private func applyKilometreAmount() {
        form.amount = form.kilometreAmount(ratePerKilometre: userSettings.kilometreRate)
    }

    // MARK: - Receipt

    private var receiptSection: some View {
        Section("Receipt") {
            VStack(spacing: 12) {
                if let data = form.receiptData {
                    // Rows saved before the type was stored hold only an image.
                    let kind = form.receiptType.flatMap(ReceiptFile.Kind.init(rawValue:)) ?? .image
                    ReceiptPreview(
                        file: ReceiptFile(data: data, kind: kind, filename: form.receiptFilename ?? "Receipt"),
                        maxHeight: 200
                    )
                } else {
                    Label("Drop a receipt here or choose a file.", systemImage: "arrow.down.doc")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 64)
                }

                HStack(spacing: 12) {
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images, photoLibrary: .shared()) {
                        Label("Select Photo", systemImage: "photo.on.rectangle.angled")
                    }
                    Button { showingFileImporter = true } label: {
                        Label(form.hasReceipt ? "Replace File…" : "Choose File…", systemImage: "doc")
                    }
                    if form.hasReceipt {
                        Button(role: .destructive, action: removeReceipt) {
                            Label("Remove", systemImage: "xmark.circle")
                        }
                        .help("Remove the receipt")
                        .accessibilityLabel("Remove attachment")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(8)
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.cornerRadius)
                    .strokeBorder(AppTheme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                    .opacity(isDropTargeted ? 1 : 0)
            )
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                importReceipt(from: url)
                return true
            } isTargeted: { isDropTargeted = $0 }

            if !form.hasReceipt && form.expectsReceipt {
                FieldMessage("No receipt attached. You can still save, but every transaction should be backed by a receipt.", kind: .warning)
            }
        }
    }

    private func importPickedPhoto() async {
        guard let item = selectedPhotoItem else { return }
        defer { selectedPhotoItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            alert = .error("Could Not Attach Receipt", AppLanguage.localized("That file could not be read."))
            return
        }
        let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
        attach(ReceiptFile.make(data: data, filename: "Photo.\(ext)"))
    }

    private func importReceipt(from url: URL) {
        attach(ReceiptFile.load(from: url))
    }

    private func attach(_ result: Result<ReceiptFile, ReceiptFile.ImportError>) {
        switch result {
        case .success(let file):
            form.receiptData = file.data
            form.receiptType = file.kind.rawValue
            form.receiptFilename = file.filename
            form.receiptRevision += 1
        case .failure(let error):
            let message = error == .unsupportedType
                ? "Only PDF files and images (JPG, PNG, HEIC, TIFF) can be attached."
                : "That file could not be read."
            alert = .error("Could Not Attach Receipt", AppLanguage.localized(message))
        }
    }

    private func removeReceipt() {
        form.receiptData = nil
        form.receiptType = nil
        form.receiptFilename = nil
        form.receiptRevision += 1
    }

    // MARK: - What is still needed

    private var requirementsSection: some View {
        Section {
            FieldMessage(requirementsText, kind: .info)
        }
    }

    /// "Still needed: Description, Amount, Category". A problem list never holds
    /// both amount problems at once (the amount is either empty or not positive).
    private var requirementsText: Text {
        var names: [Text] = form.problems.map { problem in
            switch problem {
            case .descriptionMissing: return Text("Description")
            case .amountMissing, .amountNotPositive: return Text("Amount")
            case .rateMissing, .rateNotPositive: return Text("Exchange rate")
            case .kilometresNegative: return Text("Kilometres")
            case .categoryMissing: return Text("Category")
            }
        }
        let problems = Set(form.problems)
        for field in refusedFields {
            switch field {
            case .amount where problems.isDisjoint(with: [.amountMissing, .amountNotPositive]):
                names.append(Text("Amount"))
            case .rate where problems.isDisjoint(with: [.rateMissing, .rateNotPositive]):
                names.append(Text("Exchange rate"))
            case .kilometres where !problems.contains(.kilometresNegative):
                names.append(Text("Kilometres"))
            default:
                break
            }
        }
        if isEnteringCurrency { names.append(Text("Currency code")) }
        return names.enumerated().reduce(Text("Still needed:") + Text(verbatim: " ")) { text, element in
            text + Text(verbatim: element.offset == 0 ? "" : ", ") + element.element
        }
    }

    // MARK: - Suggestions

    /// Fills in a previously-used title and the classification that usually goes
    /// with it.
    ///
    /// The amount is deliberately left alone: it is the one field that normally
    /// differs between two entries sharing a title.
    private func apply(_ suggestion: TitleSuggestion) {
        form.details = suggestion.title
        guard let previous = TitleSuggestionStore.mostRecentTransaction(
            withTitle: suggestion.lookupTitle ?? suggestion.title, in: viewContext
        ) else { return }

        // Kind first: it decides which categories are offered.
        if let kind = previous.kind { form.kind = kind }
        if form.kind.usesCategory, let category = previous.category, !category.isEmpty {
            form.category = category
        }
        if let counterparty = previous.counterparty, !counterparty.isEmpty {
            form.counterparty = counterparty
        }
        if let code = previous.currencyCode, !code.isEmpty,
           code != TransactionFormValues.otherCurrencyTag {
            form.setCurrency(code)
            if code != "CHF", previous.originalAmount > 0 {
                // Carry the rate over as a starting point; the amount stays empty.
                form.rate = previous.amount / previous.originalAmount
            }
        }
    }

    // MARK: - Cancel and save

    private func requestCancel() {
        guard isDirty else { dismiss(); return }
        alert = .confirm(
            title: "Discard Changes?",
            message: Text("Your changes to this transaction have not been saved."),
            label: "Discard"
        ) { dismiss() }
    }

    /// The number fields shown whose text was refused: the form saves none
    /// of their text, so it does not save at all.
    private enum NumberField { case amount, rate, kilometres }

    private var refusedFields: [NumberField] {
        var fields: [NumberField] = []
        if amountRefusal != nil { fields.append(.amount) }
        if form.currency != "CHF", rateRefusal != nil { fields.append(.rate) }
        if form.isCarExpense, kilometreRefusal != nil { fields.append(.kilometres) }
        return fields
    }

    private var canSave: Bool {
        form.canSave && !isEnteringCurrency && refusedFields.isEmpty
    }

    private func requestSave() {
        guard canSave else { return }
        guard !touchedClosedYears.isEmpty else { save(); return }
        alert = .confirm(
            title: "Fiscal Year Closed",
            message: touchedClosedYears.count == 1
                ? Text("Fiscal year \(yearsText) is closed. Saving changes the closed books. The change is logged.")
                : Text("Fiscal years \(yearsText) are closed. Saving changes the closed books. The change is logged."),
            label: "Save Anyway",
            role: nil
        ) { save() }
    }

    private func save() {
        let item = transactionToEdit ?? TransactionItem(context: viewContext)
        // Backfill rather than only assigning on insert: rows saved by earlier
        // builds can have a nil id, and anything keyed on it then collides.
        if item.id == nil { item.id = UUID() }

        form.apply(to: item, keepStoredAmount: isEditing && form.moneyIsUnchanged(from: initial))

        if let message = viewContext.saveOrRollback() {
            alert = .error("Could Not Save", message)
            return
        }
        userSettings.addCurrency(form.currency)
        dismiss()
    }
}
