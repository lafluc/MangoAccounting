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
    private let startsWithDisposal: Bool
    private static let disposalAnchor = "disposal"

    @State private var draft: AssetDraft
    @State private var isCustomCurrency = false
    @State private var customCurrencyCode = ""
    /// The currency to return to when "Other…" is cancelled.
    @State private var previousCurrency = "CHF"
    @State private var alert: AlertRequest?
    /// Text that a number field refused (`SwissNumberField`).
    @State private var priceRefusal: NumberFieldRefusal?
    @State private var exchangeRateRefusal: NumberFieldRefusal?
    @State private var rateRefusal: NumberFieldRefusal?
    @State private var proceedsRefusal: NumberFieldRefusal?

    /// `startsWithDisposal` opens a saved asset with the disposal section
    /// already set to "Sold", for the list's "Mark as Disposed".
    init(assetToEdit: AssetItem? = nil, startsWithDisposal: Bool = false) {
        self.assetToEdit = assetToEdit
        self.startsWithDisposal = startsWithDisposal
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

    /// Years before this one that an edit changes but that are not closed: a
    /// return for them may already be filed.
    private var openPastYears: [Int] {
        AssetChangeImpact.openPastYears(
            old: original, new: current, currentYear: currentYear, isClosed: yearLock.isClosed)
    }

    private var openPastYearsText: String { openPastYears.map(FiscalCalendar.yearText).joined(separator: ", ") }

    private var ruleChangeBlocked: Bool { draft.ruleChanged && !closedYearsAffected.isEmpty }
    private var canSave: Bool { draft.canSave && !ruleChangeBlocked && !hasRefusedNumber }

    /// Whether a number field shown has text it refused: the editor saves
    /// none of that text, so it does not save at all.
    private var hasRefusedNumber: Bool {
        priceRefusal != nil || rateRefusal != nil
            || (draft.isForeignCurrency && !draft.currencyIsUnset && exchangeRateRefusal != nil)
            || (draft.disposalKind != nil && proceedsRefusal != nil)
    }

    private var closedYearsText: String {
        closedYearsAffected.map(FiscalCalendar.yearText).joined(separator: ", ")
    }

    // MARK: Body

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                historySection
                detailsSection
                purchaseSection
                depreciationSection
                previewSection
                if assetToEdit != nil { disposalSection.id(Self.disposalAnchor) }
                if assetToEdit != nil { deleteSection }
            }
            .formStyle(.grouped)
            .onAppear {
                // "Mark as Disposed" opens the editor at the disposal fields.
                guard startsWithDisposal else { return }
                DispatchQueue.main.async { proxy.scrollTo(Self.disposalAnchor, anchor: .top) }
            }
        }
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
                // Commits a price still being typed before the form is read.
                Button(assetToEdit == nil ? "Save Asset" : "Update Asset") { PendingEdits.commit { requestSave() } }
                    .disabled(!canSave)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .appAlert($alert)
    }

    // MARK: Sections

    private var detailsSection: some View {
        Section("Asset details") {
            TextField("Name", text: $draft.name, prompt: Text("Asset name (e.g., RED Komodo)"))
            fieldIssues(.nameMissing)
            TextField("Notes", text: $draft.notes, prompt: Text("Serial number, supplier, …"), axis: .vertical)
                .lineLimit(1...4)
        }
    }

    private var purchaseSection: some View {
        Section {
            // The locale is set on the picker only, so the label keeps the app language.
            LabeledContent("Purchase date") {
                DatePicker("Purchase date", selection: $draft.purchaseDate, displayedComponents: .date)
                    .labelsHidden()
                    .swissDateFormatting()
            }
            currencyRow
            LabeledContent("Purchase price") {
                HStack(spacing: 6) {
                    SwissNumberField("Purchase price", value: $draft.originalPrice, format: .swissAmount(fractionDigits: 0...2),
                                     prompt: Text(verbatim: "0.00"), refusal: $priceRefusal)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 140)
                    Text(verbatim: draft.currencyIsUnset ? "" : draft.currency).foregroundStyle(.secondary)
                }
            }
            NumberFieldMessage(refusal: priceRefusal)
            fieldIssues(.priceMissing)
            if draft.isForeignCurrency && !draft.currencyIsUnset {
                LabeledContent("Rate (1 \(draft.currency) = ? CHF)") {
                    SwissNumberField("Rate", value: $draft.exchangeRate, format: .swissNumber(fractionDigits: 0...6),
                                     prompt: Text("e.g. 0.93"), refusal: $exchangeRateRefusal)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 140)
                }
                NumberFieldMessage(refusal: exchangeRateRefusal)
                fieldIssues(.exchangeRateMissing, .exchangeRateInvalid)
                if let chf = draft.priceCHF {
                    KeyValueRow("Total in CHF") { AmountText(chf) }
                }
            }
            if draft.isVehicle && draft.privateUseFlatRate {
                if userSettings.vatRegistered {
                    FieldMessage("You recover the VAT, so the price excluding VAT is the cost. Enter the price excluding VAT: it is also the base of the private share.", kind: .info)
                } else {
                    FieldMessage("Without input-tax deduction the price including VAT is the cost that is depreciated, so enter what you paid, including VAT. The private share is taken from the price excluding VAT: see “Price includes VAT” under Depreciation settings.", kind: .info)
                }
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
                    TextField("Code", text: $customCurrencyCode, prompt: Text(verbatim: "GBP"))
                        .labelsHidden()
                        .frame(width: 70)
                        .onSubmit { confirmCustomCurrency() }
                    Button("OK") { confirmCustomCurrency() }
                        .disabled(Self.normalizedCurrencyCode(customCurrencyCode) == nil)
                    Button("Cancel") {
                        draft.setCurrency(previousCurrency)
                        isCustomCurrency = false
                    }
                }
            }
            fieldIssues(.currencyMissing)
        } else {
            Picker("Currency", selection: currencyBinding) {
                ForEach(currencyOptions, id: \.self) { code in
                    Text(verbatim: code).tag(code)
                }
                Text("Other…").tag("OTHER")
            }
            .onChange(of: draft.currency) { old, new in
                if new == "OTHER" {
                    previousCurrency = old
                    isCustomCurrency = true
                    customCurrencyCode = ""
                }
            }
        }
    }

    /// The used currencies, plus the asset's own when it is not among them
    /// (for example after restoring a backup on another Mac).
    private var currencyOptions: [String] {
        var options = userSettings.usedCurrencies
        if !draft.currencyIsUnset, !options.contains(draft.currency) { options.append(draft.currency) }
        return options
    }

    /// A three-letter currency code in capitals, or nil.
    static func normalizedCurrencyCode(_ text: String) -> String? {
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count == 3, code.allSatisfy({ $0.isASCII && $0.isLetter }), code != "OTHER" else { return nil }
        return code
    }

    private func confirmCustomCurrency() {
        guard let code = Self.normalizedCurrencyCode(customCurrencyCode) else { return }
        userSettings.addCurrency(code)
        draft.setCurrency(code)
        isCustomCurrency = false
    }

    private var depreciationSection: some View {
        Section {
            Picker("Asset class (ESTV)", selection: classBinding) {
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
                    FieldMessage("Class inferred from the rate — please confirm. It is stored once you confirm it.", kind: .warning)
                    Spacer()
                    Button("Confirm Class") { draft.classNeedsConfirmation = false }
                        .controlSize(.small)
                        .help("Keep the class shown here")
                }
            }

            Toggle("Linear depreciation", isOn: linearBinding)
            Text(methodExplanation).font(.caption).foregroundStyle(.secondary)

            LabeledContent("Yearly rate (%)") {
                SwissNumberField("Yearly rate (%)", value: $draft.rate,
                                 format: .swissNumber(fractionDigits: 0...3), prompt: Text("e.g. 40"), refusal: $rateRefusal)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 100)
            }
            NumberFieldMessage(refusal: rateRefusal)
            fieldIssues(.rateMissing, .rateTooHigh)
            if draft.exceedsNormalRate {
                FieldMessage("This rate is above the ESTV standard rate for the class. A higher rate is deductible only if a higher loss in value is shown; otherwise the tax office may add the excess back (Art. 28 DBG).", kind: .warning)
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
            Text("Depreciation settings")
        }
    }

    /// The rate and minimum are the ESTV's for the vehicle's latest month of
    /// business use; months before an earlier change of rate are listed with
    /// their own rate below the monthly share.
    @ViewBuilder
    private var vehicleRows: some View {
        let entry = draft.vehiclePrivateShareEntry()
        Toggle("Private use: flat rate \(entry.rateText)/month (min. \(entry.minimumText))", isOn: privateUseBinding)
        Text("For a business vehicle also used privately, the tax office accepts \(entry.rateText) of the purchase price (excluding VAT) per month, at least \(entry.minimumText), as the private share of the vehicle costs. It is shown as a reduction of vehicle costs and as a private withdrawal.")
            .font(.caption).foregroundStyle(.secondary)
        if draft.privateUseFlatRate {
            Toggle("Price includes VAT", isOn: priceIncludesVATBinding)
                .help("Take the VAT out of the purchase price for the private share only; depreciation keeps the price as entered")
            Text(priceIncludesVATExplanation)
                .font(.caption).foregroundStyle(.secondary)
            if let base = draft.vehiclePrivateShareBase {
                KeyValueRow("Base of the private share (excl. VAT)") { AmountText(base) }
                    .help("\(entry.rateText) of this amount per month, at least \(entry.minimumText)")
                if let monthly = draft.monthlyVehiclePrivateShare {
                    KeyValueRow("Private share per month") { AmountText(monthly) }
                }
                ForEach(draft.vehiclePrivateSharePeriods().dropLast().reversed()) { period in
                    Text("Until \(monthText(period.last)): \(SwissFormat.chf(Money.roundToCents(period.entry.monthlyShare(base: base)))) per month (\(period.entry.rateText), at least \(period.entry.minimumText))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// "December 2021" in the app's language.
    private func monthText(_ month: VehiclePrivateShareRates.Month) -> String {
        let formatter = DateFormatter()
        formatter.locale = SwissFormat.uiLocale
        formatter.timeZone = FiscalCalendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return formatter.string(from: month.firstDay)
    }

    /// What to set "Price includes VAT" to, for the price the purchase
    /// section asks for: without VAT when VAT-registered, the price paid when
    /// not.
    private var priceIncludesVATExplanation: LocalizedStringKey {
        let rate = SwissFormat.percent(draft.vatRateOnPurchaseDate)
        return userSettings.vatRegistered
            ? "Leave this off: you recover the input tax, so the price above excludes VAT. Switch it on only for a price that includes VAT you did not recover; the share is then taken from the price less \(rate) VAT."
            : "Switch this on when the price above includes VAT, as a garage's price does: the share is then taken from the price less \(rate) VAT, the normal rate on the purchase date. A vehicle bought from a private seller carries no VAT, so leave it off."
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
        return current.schedule(years: AssetPreview.years(
            purchaseYear: year, currentYear: currentYear, disposalYear: current.disposalYear))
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
                LabeledContent("Disposal date") {
                    DatePicker("Disposal date", selection: $draft.disposalDate, displayedComponents: .date)
                        .labelsHidden()
                        .swissDateFormatting()
                }
                fieldIssues(.disposalBeforePurchase)
                LabeledContent(proceedsLabel(kind)) {
                    HStack(spacing: 6) {
                        SwissNumberField(proceedsLabel(kind), value: $draft.disposalProceeds,
                                         format: .swissAmount(fractionDigits: 0...2), prompt: Text(verbatim: "0.00"),
                                         refusal: $proceedsRefusal)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 140)
                        Text(verbatim: "CHF").foregroundStyle(.secondary)
                    }
                }
                NumberFieldMessage(refusal: proceedsRefusal)
                fieldIssues(.proceedsMissing)
                if let bookValue = current.bookValueAtDisposal() {
                    KeyValueRow("Book value at disposal") { AmountText(bookValue) }
                    let result = Money.roundToCents((draft.disposalProceeds ?? 0) - bookValue)
                    // The label says gain or loss, so the amount is its size, not a sign.
                    KeyValueRow(result < 0 ? "Loss on disposal" : "Gain on disposal") {
                        AmountText(abs(result), style: result < 0 ? .expense : .plain)
                    }
                }
                if kind == .privateWithdrawal {
                    FieldMessage("A transfer into private use is recorded at market value and counts as a private withdrawal.", kind: .info)
                }
                if assetToEdit?.disposalDate != nil {
                    Button("Undo Disposal") { draft.setDisposal(nil) }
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

    /// Warnings about what saving does to years that are already over.
    @ViewBuilder
    private var historySection: some View {
        let closed = closedYearsAffected
        let past = openPastYears
        if !draft.ruleChanged && (!closed.isEmpty || !past.isEmpty) {
            Section {
                if !closed.isEmpty {
                    FieldMessage("Saving changes the figures of the closed fiscal year(s) \(closedYearsText). You will be asked to confirm.", kind: .warning)
                }
                if !past.isEmpty {
                    FieldMessage("Saving changes the figures of \(openPastYearsText), which may already be filed. You will be asked to confirm.", kind: .warning)
                }
            }
        }
    }

    /// The blocking problems of the draft that belong to one field, shown
    /// directly under it.
    @ViewBuilder
    private func fieldIssues(_ kinds: AssetFormIssue...) -> some View {
        ForEach(draft.issues.filter(kinds.contains), id: \.self) { issue in
            FieldMessage(issue.message, kind: issue.isMissingInput ? .info : .error)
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

    private var currencyBinding: Binding<String> {
        Binding(get: { draft.currency }, set: { draft.setCurrency($0) })
    }

    private var privateUseBinding: Binding<Bool> {
        Binding(get: { draft.privateUseFlatRate },
                set: { draft.setPrivateUse($0, vatRegistered: userSettings.vatRegistered) })
    }

    private var priceIncludesVATBinding: Binding<Bool> {
        Binding(get: { draft.purchasePriceIncludesVAT }, set: { draft.setPriceIncludesVAT($0) })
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

    /// "Office Furniture — Mobiliar · 25 % / linear 12.5 %": the class in the app
    /// language, its ESTV German category (once, if the two are the same) and
    /// the Normalsätze.
    static func menuTitle(for assetClass: AssetClass, language: String) -> String {
        let name = AppLanguage.localized(assetClass.rawValue, language: language)
        guard assetClass != .custom else { return name }
        let linear = AppLanguage.localized("linear", language: language)
        let category = assetClass.estvCategoryGerman
        let label = category == name ? name : "\(name) — \(category)"
        return "\(label) · \(SwissFormat.percent(assetClass.normalDegressiveRate)) / \(linear) \(SwissFormat.percent(assetClass.normalLinearRate))"
    }

    // MARK: Actions

    private func requestSave() {
        guard canSave else { return }
        if !closedYearsAffected.isEmpty {
            alert = .confirm(
                title: "Change a Closed Year?",
                message: Text("This changes the figures of the closed fiscal year(s) \(closedYearsText). The change is recorded in the change log."),
                label: "Save Anyway",
                role: nil
            ) { save() }
        } else if !openPastYears.isEmpty {
            alert = .confirm(
                title: "Change Past Years?",
                message: Text("This changes the figures of \(openPastYearsText), which may already be filed. The change is recorded in the change log. Close filed years in the Annual Report to protect them."),
                label: "Save Anyway",
                role: nil
            ) { save() }
        } else {
            save()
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
