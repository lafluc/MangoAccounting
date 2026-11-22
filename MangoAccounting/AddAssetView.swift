import SwiftUI

/// The asset editor: details, purchase, depreciation, a live depreciation
/// preview and, for a saved asset, its disposal.
///
/// The form edits an `AssetDraft` and writes it to the stored asset only on
/// save. Nothing recomputes the rate or the CHF price while the form opens, so
/// an untouched edit re-saves the stored figures.
struct AddAssetView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    @StateObject private var userSettings = UserSettings()
    @ObservedObject private var yearLock = FiscalYearLock.shared

    var assetToEdit: AssetItem?

    @State private var draft: AssetDraft
    @State private var isCustomCurrency = false
    @State private var customCurrencyCode = ""
    @State private var alert: AlertRequest?

    /// `startsWithDisposal` opens a saved asset with the disposal section
    /// already set to "Sold", for the list's "Mark as Disposed".
    init(assetToEdit: AssetItem? = nil, startsWithDisposal: Bool = false) {
        self.assetToEdit = assetToEdit
        var initial = assetToEdit.map(AssetDraft.init(asset:)) ?? AssetDraft()
        if startsWithDisposal, initial.disposalKind == nil { initial.setDisposal(.sale) }
        _draft = State(initialValue: initial)
    }

    // MARK: Derived

    private var currentYear: Int { FiscalCalendar.year(of: .now) }
    private var language: String { locale.language.languageCode?.identifier ?? "en" }

    private var original: DepreciableAsset? { assetToEdit?.depreciable() }
    private var current: DepreciableAsset { draft.depreciable(id: original?.id ?? "draft") }

    /// Closed fiscal years whose schedule figures this edit would change.
    private var closedYearsAffected: [Int] {
        let last = max(currentYear, yearLock.closedYears.last ?? 0)
        return AssetChangeImpact.affectedYears(old: original, new: current, through: last)
            .filter(yearLock.isClosed)
    }

    private var ruleChangeBlocked: Bool { draft.ruleChanged && !closedYearsAffected.isEmpty }
    private var canSave: Bool { draft.canSave && !ruleChangeBlocked }

    private var closedYearsText: String {
        closedYearsAffected.map(FiscalCalendar.yearText).joined(separator: ", ")
    }

    // MARK: Body

    var body: some View {
        Form {
            detailsSection
            purchaseSection
            depreciationSection
            previewSection
            if assetToEdit != nil { disposalSection }
            messagesSection
            if assetToEdit != nil { deleteSection }
        }
        .formStyle(.grouped)
        .environment(\.timeZone, FiscalCalendar.timeZone)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.background)
        .navigationTitle(assetToEdit == nil ? "New Asset" : "Edit Asset")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(assetToEdit == nil ? "Save Asset" : "Update Asset") { requestSave() }
                    .disabled(!canSave)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .appAlert($alert)
    }

    // MARK: Sections

    private var detailsSection: some View {
        Section("Asset Details") {
            TextField("Name", text: $draft.name, prompt: Text("Asset Name (e.g., RED Komodo)"))
            TextField("Notes", text: $draft.notes, prompt: Text("Serial number, supplier, …"), axis: .vertical)
                .lineLimit(1...4)
        }
    }

    private var purchaseSection: some View {
        Section {
            DatePicker("Purchase Date", selection: $draft.purchaseDate, displayedComponents: .date)
            currencyRow
            LabeledContent("Purchase Price") {
                HStack(spacing: 6) {
                    TextField("Purchase Price", value: $draft.originalPrice, format: .number,
                              prompt: Text(verbatim: "0.00"))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 140)
                    Text(verbatim: draft.currency).foregroundStyle(.secondary)
                }
            }
            if draft.isForeignCurrency {
                LabeledContent("Rate (1 \(draft.currency) = ? CHF)") {
                    TextField("Rate", value: $draft.exchangeRate, format: .number)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 140)
                }
                if let chf = draft.priceCHF {
                    KeyValueRow("Total in CHF") { AmountText(chf) }
                }
            }
            if draft.isVehicle && draft.privateUseFlatRate {
                FieldMessage("For the private share the ESTV base is the purchase price excluding VAT. Enter the price excluding VAT.", kind: .info)
            }
            FieldMessage("Don't also book the purchase as an expense — it is deducted through depreciation.", kind: .info)
        } header: {
            Text("Purchase")
        }
    }

    @ViewBuilder
    private var currencyRow: some View {
        if isCustomCurrency {
            LabeledContent("Currency") {
                HStack {
                    TextField("Code", text: $customCurrencyCode)
                        .labelsHidden()
                        .frame(width: 70)
                    Button("OK") {
                        let code = customCurrencyCode
                            .trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                        guard !code.isEmpty else { return }
                        userSettings.addCurrency(code)
                        draft.currency = code
                        isCustomCurrency = false
                    }
                }
            }
        } else {
            Picker("Currency", selection: $draft.currency) {
                ForEach(userSettings.usedCurrencies, id: \.self) { code in
                    Text(verbatim: code).tag(code)
                }
                Text("Other...").tag("OTHER")
            }
            .onChange(of: draft.currency) {
                if draft.currency == "OTHER" {
                    isCustomCurrency = true
                    customCurrencyCode = ""
                }
            }
        }
    }

    private var depreciationSection: some View {
        Section {
            Picker("Asset Class (ESTV)", selection: classBinding) {
                ForEach(AssetClass.allCases) { assetClass in
                    Text(verbatim: Self.menuTitle(for: assetClass, language: language)).tag(assetClass)
                }
            }
            if draft.assetClass != .custom {
                Text(verbatim: draft.assetClass.estvCategoryGerman)
                    .font(.caption).foregroundStyle(.secondary)
            }
            if draft.classNeedsConfirmation {
                HStack(alignment: .firstTextBaseline) {
                    FieldMessage("Class inferred from the rate — please confirm. It is stored when you save.", kind: .warning)
                    Spacer()
                    Button("Confirm Class") { draft.classNeedsConfirmation = false }
                        .controlSize(.small)
                        .help("Keep the class shown here")
                }
            }

            Toggle("Linear Depreciation", isOn: linearBinding)
            Text(methodExplanation).font(.caption).foregroundStyle(.secondary)

            LabeledContent("Yearly Rate (%)") {
                TextField("Yearly Rate (%)", value: $draft.rate,
                          format: .number.precision(.fractionLength(0...3)), prompt: Text("e.g. 40"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 100)
            }
            if draft.exceedsNormalRate {
                FieldMessage("This rate is above the ESTV standard rate for the class. The tax office may add the excess back.", kind: .warning)
            }

            Picker("First-year rule", selection: $draft.rule) {
                ForEach(FirstYearDepreciationRule.allCases) { rule in
                    Text(rule.label).tag(rule)
                }
            }
            if draft.ruleChanged {
                FieldMessage("Changing the rule changes the figures of past years for this asset.", kind: .warning)
                if ruleChangeBlocked {
                    FieldMessage("Fiscal year(s) \(closedYearsText) are closed. Reopen them before changing the rule.")
                }
            }

            if draft.isVehicle { vehicleRows }
        } header: {
            Text("Depreciation Settings")
        }
    }

    @ViewBuilder
    private var vehicleRows: some View {
        Toggle("Private use: flat rate 0.9 %/month (min. CHF 150)", isOn: $draft.privateUseFlatRate)
        Text("For a business vehicle also used privately, the tax office accepts 0.9 % of the purchase price (excluding VAT) per month, at least CHF 150, as the private share of the vehicle costs. It is shown as a reduction of vehicle costs and as a private withdrawal.")
            .font(.caption).foregroundStyle(.secondary)
        if draft.privateUseFlatRate, let monthly = draft.monthlyVehiclePrivateShare {
            KeyValueRow("Private share per month") { AmountText(monthly) }
        }
    }

    private var previewSection: some View {
        Section {
            let rows = previewRows
            if rows.isEmpty {
                Text("Enter a purchase price and a rate to see the depreciation.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                AssetPreviewTable(rows: rows)
            }
        } header: {
            Text("Depreciation preview (CHF)")
        }
    }

    private var previewRows: [AssetScheduleRow] {
        guard let year = current.purchaseYear else { return [] }
        return current.schedule(years: AssetPreview.years(purchaseYear: year, currentYear: currentYear))
    }

    private var disposalSection: some View {
        Section {
            Picker("Status", selection: disposalBinding) {
                Text("In use").tag(AssetDisposalKind?.none)
                ForEach(AssetDisposalKind.allCases) { kind in
                    Text(kind.label).tag(AssetDisposalKind?.some(kind))
                }
            }
            if let kind = draft.disposalKind {
                DatePicker("Disposal date", selection: $draft.disposalDate, displayedComponents: .date)
                LabeledContent(proceedsLabel(kind)) {
                    HStack(spacing: 6) {
                        TextField(proceedsLabel(kind), value: $draft.disposalProceeds, format: .number,
                                  prompt: Text(verbatim: "0.00"))
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 140)
                        Text(verbatim: "CHF").foregroundStyle(.secondary)
                    }
                }
                if let bookValue = current.bookValueAtDisposal() {
                    KeyValueRow("Book value at disposal") { AmountText(bookValue) }
                    let result = Money.roundToCents((draft.disposalProceeds ?? 0) - bookValue)
                    KeyValueRow(result < 0 ? "Loss on disposal" : "Gain on disposal") {
                        AmountText(result, style: .signed)
                    }
                }
                if kind == .privateWithdrawal {
                    FieldMessage("A transfer into private use is booked at market value and counts as a private withdrawal.", kind: .info)
                }
                if assetToEdit?.disposalDate != nil {
                    Button("Undo disposal") { draft.setDisposal(nil) }
                        .help("Return the asset to use; it is depreciated again")
                }
            }
        } header: {
            Text("Disposal")
        } footer: {
            if draft.disposalKind == nil {
                Text("Mark the asset as sold, scrapped or taken into private use. It then leaves the balance sheet and the depreciation table.")
            }
        }
    }

    @ViewBuilder
    private var messagesSection: some View {
        let issues = draft.issues
        let closed = closedYearsAffected
        if !issues.isEmpty || (!closed.isEmpty && !draft.ruleChanged) {
            Section {
                ForEach(issues, id: \.self) { issue in
                    FieldMessage(issue.message, kind: issue.isMissingInput ? .info : .error)
                }
                if !closed.isEmpty && !draft.ruleChanged {
                    FieldMessage("Saving changes the figures of the closed fiscal year(s) \(closedYearsText). You will be asked to confirm.", kind: .warning)
                }
            }
        }
    }

    private var deleteSection: some View {
        Section {
            Button("Delete Asset", role: .destructive) {
                guard let asset = assetToEdit else { return }
                alert = .deleteAsset(asset, isClosed: yearLock.isClosed) { deleteAsset() }
            }
        }
    }

    // MARK: Bindings and text

    private var classBinding: Binding<AssetClass> {
        Binding(get: { draft.assetClass }, set: { draft.selectClass($0) })
    }

    private var linearBinding: Binding<Bool> {
        Binding(get: { draft.isLinear }, set: { draft.setLinear($0) })
    }

    private var disposalBinding: Binding<AssetDisposalKind?> {
        Binding(get: { draft.disposalKind }, set: { draft.setDisposal($0) })
    }

    private func proceedsLabel(_ kind: AssetDisposalKind) -> LocalizedStringKey {
        switch kind {
        case .sale: return "Sale price"
        case .scrapped: return "Proceeds (optional)"
        case .privateWithdrawal: return "Market value"
        }
    }

    private var methodExplanation: LocalizedStringKey {
        let rate = SwissFormat.percent(draft.rate ?? 0)
        return draft.isLinear
            ? "Linear: \(rate) of the purchase price every year."
            : "Declining balance: \(rate) of the remaining book value every year."
    }

    /// "Office Furniture · 25 % / linear 12.5 %", in the app language.
    static func menuTitle(for assetClass: AssetClass, language: String) -> String {
        let name = AppLanguage.localized(assetClass.rawValue, language: language)
        guard assetClass != .custom else { return name }
        let linear = AppLanguage.localized("linear", language: language)
        return "\(name) · \(SwissFormat.percent(assetClass.normalDegressiveRate)) / \(linear) \(SwissFormat.percent(assetClass.normalLinearRate))"
    }

    // MARK: Actions

    private func requestSave() {
        guard canSave else { return }
        if closedYearsAffected.isEmpty {
            save()
        } else {
            alert = .confirm(
                title: "Change a Closed Year?",
                message: Text("This changes the figures of the closed fiscal year(s) \(closedYearsText). The change is recorded in the change log."),
                label: "Save Anyway",
                role: nil
            ) { save() }
        }
    }

    private func save() {
        let asset = assetToEdit ?? AssetItem(context: viewContext)
        draft.apply(to: asset)
        if let message = viewContext.saveOrRollback() {
            alert = .error("Could Not Save", message)
            return
        }
        userSettings.addCurrency(draft.currency)
        dismiss()
    }

    private func deleteAsset() {
        guard let asset = assetToEdit else { return }
        viewContext.delete(asset)
        if let message = viewContext.saveOrRollback() {
            // Without the rollback in saveOrRollback the asset would vanish from
            // the UI but survive on disk, reappearing on the next launch.
            alert = .error("Could Not Save", message)
            return
        }
        dismiss()
    }
}

/// The years of an asset's depreciation: opening book value, additions and
/// disposals where there are any, the year's depreciation and the closing book
/// value.
private struct AssetPreviewTable: View {
    let rows: [AssetScheduleRow]

    private var showsAddition: Bool { rows.contains { $0.addition != 0 } }
    private var showsDisposal: Bool { rows.contains { $0.disposal != 0 } }

    var body: some View {
        Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                Text("Year").gridColumnAlignment(.leading)
                Text("Opening")
                if showsAddition { Text("Addition") }
                if showsDisposal { Text("Disposal") }
                Text("Depreciation")
                Text("Closing")
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            Divider()
            ForEach(rows) { row in
                GridRow {
                    Text(verbatim: FiscalCalendar.yearText(row.year)).gridColumnAlignment(.leading)
                    AmountText(row.opening, showsCurrency: false)
                    if showsAddition { AmountText(row.addition, showsCurrency: false) }
                    if showsDisposal { AmountText(row.disposal, showsCurrency: false) }
                    AmountText(row.depreciation, showsCurrency: false)
                    AmountText(row.closing, showsCurrency: false)
                }
                .font(.callout)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
