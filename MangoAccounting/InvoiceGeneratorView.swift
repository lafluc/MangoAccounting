// InvoiceGeneratorView.swift
//
// The invoice form. Three uses: composing a new invoice (the New Invoice tab,
// autosaved while it is written), editing an archived invoice, and starting a
// new invoice from a copy of an archived one (both in a sheet from the
// archive). The business details come from Settings and are only shown here;
// an archived invoice keeps the details it was issued with.

import SwiftUI
#if os(macOS)
import PDFKit
#endif

struct InvoiceGeneratorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var tabManager: TabSelectionManager
    /// False while this tab is kept alive behind another one.
    @Environment(\.isActiveTab) private var isActiveTab
    @Environment(\.managedObjectContext) private var viewContext
    @StateObject private var settings = UserSettings()

    /// The archived invoice being edited, or `nil` when composing a new one.
    var editingDocument: SavedDocument?
    /// Starting values: the source of the invoice being edited, or of the
    /// invoice being copied.
    var initialDraft: InvoiceDraft?

    @State private var draft = InvoiceDraft(client: SwissAddress())
    /// The new invoice as the form started it (compose mode), to tell what
    /// the user has changed; see `InvoiceDraft.hasSameEntries(as:)`.
    @State private var baseline: InvoiceDraft?
    @State private var hasLoaded = false
    @State private var registry = InvoiceNumberRegistry()
    @State private var clients: [ClientDirectory.Entry] = []
    @State private var preview: InvoicePreview?
    @State private var previewAlert: AlertRequest?
    @State private var alert: AlertRequest?
    @State private var showsSavedToast = false
    /// Where the form's rows and the action bar lie across the window, so the
    /// bar can line its contents up with the rows. Measured from a row in
    /// each section, as rows scrolled out of view are not laid out.
    @State private var rowSpan: ClosedRange<CGFloat>?
    @State private var barSpan: ClosedRange<CGFloat>?
    @FocusState private var clientNameFocused: Bool
    /// The year before the invoice's against the thresholds, for the warning
    /// beside the "not subject to VAT" note.
    @State private var previousYearStanding: ThresholdYearStanding?
    /// Counts the requests for `previousYearStanding`, so a slower earlier
    /// one cannot replace a later one.
    @State private var standingRequest = 0
    /// Text that a line's quantity or unit price field refused, by line
    /// (`SwissNumberField`).
    @State private var lineRefusals: [UUID: InvoiceLineRefusals] = [:]
    /// Text that the payment term field refused.
    @State private var paymentTermRefusal: NumberFieldRefusal?

    private enum Mode { case compose, edit, duplicate }

    private var mode: Mode {
        if editingDocument != nil { return .edit }
        return initialDraft == nil ? .compose : .duplicate
    }

    /// Where the business details come from: an archived invoice keeps those
    /// it was saved with, a new invoice (or a copy) takes them from Settings.
    private var issuerSource: IssuerDetailsSource {
        mode == .edit ? .savedInvoice : .settings
    }

    /// Nothing entered beyond what the new invoice started with.
    private var isPristine: Bool {
        guard let baseline else { return true }
        return draft.hasSameEntries(as: baseline)
    }

    var body: some View {
        let check = InvoiceFormCheck(draft: draft, registry: registry, ownNumber: editingDocument?.number,
                                     previousYear: previousYearStanding)
        Form {
            if mode == .edit {
                Section {
                    FieldMessage("Saving replaces the archived PDF of this invoice. The previous version is kept in the change log.",
                                 kind: .info)
                }
            }
            clientSection(check)
            detailsSection(check)
            lineItemsSection(check)
            textsSection(check)
            issuerSection(check)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: 920)
        .frame(maxWidth: .infinity)
        .background(AppTheme.background)
        .safeAreaInset(edge: .bottom, spacing: 0) { actionBar(check) }
        .overlay(alignment: .bottom) {
            if showsSavedToast {
                ToastView(title: "Invoice Saved")
                    .padding(.bottom, 64)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationTitle(Text(mode == .edit ? "Edit Invoice" : "New Invoice"))
        .toolbar {
            // Nothing while the New Invoice tab is kept alive behind another one.
            if isActiveTab, mode != .compose {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .sheet(item: $preview) { preview in
            InvoicePreviewSheet(
                preview: preview,
                saveTitle: mode == .edit ? "Save Changes" : "Save",
                alert: $previewAlert,
                onSave: { requestSave(preview) },
                onClose: { self.preview = nil }
            )
        }
        .appAlert($alert)
        .task { loadOnce() }
        .onAppear { handlePendingCommand() }
        .onChange(of: tabManager.pendingCommand) { _, _ in handlePendingCommand() }
        .onChange(of: tabManager.selectedTab) { _, tab in
            guard mode == .compose, tab == .newInvoice else { return }
            refreshFromArchive()
        }
        .onChange(of: draft) { _, current in autosave(current) }
        .onChange(of: FiscalCalendar.year(of: draft.invoiceDate)) { _, _ in loadThresholdStanding() }
        .onReceive(
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)
        ) { _ in refreshFromSettings() }
    }

    // MARK: - Client

    private func clientSection(_ check: InvoiceFormCheck) -> some View {
        Section {
            TextField(SwissAddress.Field.name.label, text: $draft.client.name, prompt: Text("Required"))
                .focused($clientNameFocused)
                .reportsHorizontalSpan(to: $rowSpan)
                .accessibilityIdentifier("invoice-client-name")
            TextField(SwissAddress.Field.street.label, text: $draft.client.street, prompt: Text("Optional"))
                .accessibilityIdentifier("invoice-client-street")
            TextField(SwissAddress.Field.buildingNumber.label, text: $draft.client.buildingNumber,
                      prompt: Text("Optional"))
                .accessibilityIdentifier("invoice-client-building-number")
            TextField(SwissAddress.Field.postalCode.label, text: $draft.client.postalCode,
                      prompt: Text("Recommended"))
                .accessibilityIdentifier("invoice-client-postal-code")
            TextField(SwissAddress.Field.town.label, text: $draft.client.town, prompt: Text("Recommended"))
                .accessibilityIdentifier("invoice-client-town")
            TextField(SwissAddress.Field.countryCode.label, text: countryCode, prompt: Text(verbatim: "CH"))
                .help(Text("Two-letter country code, e.g. CH or LI"))
                .accessibilityIdentifier("invoice-client-country")

            if check.blockers.contains(.clientNameMissing) {
                FieldMessage("Enter the client's name.", kind: .info)
            }
            ForEach(check.warnings, id: \.self) { warning in
                switch warning {
                case .clientAddressIncomplete(let missing, let unusable):
                    FieldMessage(Self.debtorMessage(missing: missing, unusable: unusable), kind: .warning)
                case .textCut(.recipient):
                    FieldMessage("The client's name or address is too long for the envelope window and would be cut off on the PDF.",
                                 kind: .warning)
                default:
                    EmptyView()
                }
            }
            if !draft.legacyClientAddressPartsDropped.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    FieldMessage(
                        Text("Not taken over from the old address:") + Text(verbatim: " ")
                            + Text(verbatim: draft.legacyClientAddressPartsDropped.joined(separator: ", ")),
                        kind: .warning
                    )
                    Spacer()
                    Button("Confirm Address") { draft.confirmClientAddress() }
                        .help(Text("Keep the address as it is shown above"))
                }
            }
        } header: {
            HStack {
                Text("Client information")
                Spacer()
                previousClientsMenu
            }
        }
        .autocorrectionDisabled()
    }

    private var previousClientsMenu: some View {
        Menu {
            ForEach(clients) { client in
                Button {
                    apply(client)
                } label: {
                    Text(verbatim: [client.address.name, client.address.postalLine]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                }
            }
        } label: {
            Label("Previous Clients", systemImage: "person.crop.circle")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(clients.isEmpty)
        .help(Text("Fill in a client from an earlier invoice"))
    }

    private func apply(_ client: ClientDirectory.Entry) {
        draft.client = client.address
        draft.confirmClientAddress()
        changeLanguage(to: client.language)
    }

    /// The country code in capitals as it is typed, as the QR-bill needs it.
    private var countryCode: Binding<String> {
        Binding {
            draft.client.countryCode
        } set: {
            draft.client.countryCode = $0.uppercased()
        }
    }

    /// Why "Payable by" stays blank on the QR-bill, naming the fields.
    private static func debtorMessage(missing: [SwissAddress.Field], unusable: [SwissAddress.Field]) -> Text {
        var text = Text("The QR-bill leaves \u{201C}Payable by\u{201D} blank for the client to fill in.")
        if !missing.isEmpty {
            text = text + Text(verbatim: " ") + Text("Missing:") + Text(verbatim: " ") + QRBillError.list(missing)
        }
        if !unusable.isEmpty {
            text = text + Text(verbatim: missing.isEmpty ? " " : ". ")
                + Text("Not usable on the QR-bill:") + Text(verbatim: " ") + QRBillError.list(unusable)
        }
        return text
    }

    /// The warning beside the "not subject to VAT" note: last year's VAT
    /// turnover reached CHF 100'000. In the year the business started, the
    /// booked figure and the one converted to a full year, which reached it,
    /// as the dashboard and the report show them.
    static func vatThresholdText(year: Int, vatRevenue: Double, converted: Double?) -> Text {
        let yearText = FiscalCalendar.yearText(year)
        let nextYearText = FiscalCalendar.yearText(year + 1)
        guard let converted else {
            return Text("The VAT turnover of \(yearText) reached CHF 100’000 (\(SwissFormat.chf(vatRevenue))): the business is liable for VAT from 1 January \(nextYearText) (Art. 14 Abs. 3 MWSTG). Check with your tax adviser before stating that it is not subject to VAT.")
        }
        return Text("The VAT turnover of \(yearText) was \(SwissFormat.chf(vatRevenue)). Converted to a full year, it is \(SwissFormat.chf(converted)) (Art. 9 Abs. 3 MWSTV) and reached CHF 100’000: the business is liable for VAT from 1 January \(nextYearText) (Art. 14 Abs. 3 MWSTG). Check with your tax adviser before stating that it is not subject to VAT.")
    }

    // MARK: - Invoice details

    private enum ServiceDateKind: Hashable { case invoiceDate, otherDate, period }

    private var serviceDateKind: Binding<ServiceDateKind> {
        Binding {
            guard draft.servicePeriodStart != nil else { return .invoiceDate }
            return draft.servicePeriodEnd == nil ? .otherDate : .period
        } set: { kind in
            switch kind {
            case .invoiceDate:
                draft.servicePeriodStart = nil
                draft.servicePeriodEnd = nil
            case .otherDate:
                draft.servicePeriodStart = draft.servicePeriodStart ?? draft.invoiceDate
                draft.servicePeriodEnd = nil
            case .period:
                let start = draft.servicePeriodStart ?? draft.invoiceDate
                draft.servicePeriodStart = start
                draft.servicePeriodEnd = draft.servicePeriodEnd ?? start
            }
        }
    }

    private var invoiceDate: Binding<Date> {
        Binding {
            draft.invoiceDate
        } set: {
            draft.invoiceDate = $0
            draft.updateDueDate()
        }
    }

    private var paymentTermDays: Binding<Int> {
        Binding {
            draft.paymentTermDays
        } set: {
            draft.paymentTermDays = SettingsValidation.clampedPaymentTerm($0)
            draft.updateDueDate()
        }
    }

    private func dateBinding(_ keyPath: WritableKeyPath<InvoiceDraft, Date?>) -> Binding<Date> {
        Binding {
            draft[keyPath: keyPath] ?? draft.invoiceDate
        } set: {
            draft[keyPath: keyPath] = $0
        }
    }

    private func detailsSection(_ check: InvoiceFormCheck) -> some View {
        Section("Invoice details") {
            LabeledContent("Invoice number") {
                HStack(spacing: 8) {
                    TextField("Invoice number", text: $draft.number, prompt: Text(verbatim: InvoiceNumbering.dayStem(for: .now)))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                    Button {
                        let number = suggestedNumber()
                        draft.number = number
                        // A suggested number counts as untouched again.
                        if mode == .compose { baseline?.number = number }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help(Text("Suggest the next free number"))
                    .accessibilityLabel(Text("Suggest the next free number"))
                }
            }
            .reportsHorizontalSpan(to: $rowSpan)
            numberMessages(check)

            LabeledContent("Invoice date") { swissDatePicker("Invoice date", selection: invoiceDate) }

            Picker("Service provided", selection: serviceDateKind) {
                Text("On the invoice date").tag(ServiceDateKind.invoiceDate)
                Text("On a specific date").tag(ServiceDateKind.otherDate)
                Text("Over a period").tag(ServiceDateKind.period)
            }
            switch serviceDateKind.wrappedValue {
            case .invoiceDate:
                EmptyView()
            case .otherDate:
                LabeledContent("Service date") {
                    swissDatePicker("Service date", selection: dateBinding(\.servicePeriodStart))
                }
            case .period:
                LabeledContent("Service period") {
                    HStack(spacing: 6) {
                        swissDatePicker("Period start", selection: dateBinding(\.servicePeriodStart))
                        Text(verbatim: "–").foregroundStyle(.secondary)
                        swissDatePicker("Period end", selection: dateBinding(\.servicePeriodEnd))
                    }
                }
                if check.blockers.contains(.servicePeriodReversed) {
                    FieldMessage("The service period ends before it starts.", kind: .error)
                }
            }

            LabeledContent("Payment term") {
                PaymentTermField(days: paymentTermDays, refusal: $paymentTermRefusal)
            }
            NumberFieldMessage(refusal: paymentTermRefusal)
            LabeledContent("Due date") {
                Text(verbatim: SwissFormat.date(draft.dueDate)).monospacedDigit()
            }

            Picker(selection: Binding(get: { draft.language }, set: { changeLanguage(to: $0) })) {
                ForEach(InvoiceL10n.Language.allCases) { language in
                    Text(verbatim: language.nativeName).tag(language.rawValue)
                }
            } label: {
                HStack(spacing: 4) {
                    Text("Invoice language")
                    InfoHint(
                        title: "Invoice language",
                        message: "The PDF and its QR-bill are written in this language, whatever language the app is set to."
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func numberMessages(_ check: InvoiceFormCheck) -> some View {
        if check.blockers.contains(.numberMissing) {
            FieldMessage("Enter an invoice number.", kind: .info)
        }
        // The payment reference is made from the number, so these are fixed here.
        ForEach(check.qrProblems.filter(\.concernsInvoiceNumber), id: \.self) { problem in
            FieldMessage(problem.message(for: issuerSource), kind: .error)
        }
        ForEach(check.warnings, id: \.self) { warning in
            switch warning {
            case .numberInArchive:
                FieldMessage("An invoice with this number is already in the archive. Saving asks before replacing it.",
                             kind: .warning)
            case .numberIssuedBefore:
                FieldMessage("This number was already used for an invoice, which may have been deleted since. Use a new number so your records stay unambiguous.",
                             kind: .warning)
            case .referenceSharedWith(let numbers):
                FieldMessage(
                    Text("Its payment reference would be the same as for invoice \(numbers.prefix(3).joined(separator: ", ")), so payments could not be told apart. Choose a different number."),
                    kind: .warning
                )
            case .textCut(.title):
                FieldMessage("The invoice number is too long for the title of the PDF and would be cut off.",
                             kind: .warning)
            default:
                EmptyView()
            }
        }
    }

    /// A date picker in Swiss time and Swiss date format; its label is shown
    /// by the surrounding row.
    private func swissDatePicker(_ label: LocalizedStringKey, selection: Binding<Date>) -> some View {
        DatePicker(label, selection: selection, displayedComponents: .date)
            .labelsHidden()
            .swissDateFormatting()
            .fixedSize()
    }

    // MARK: - Line items

    private var vatRates: [Double] {
        let rates = VATRates.rates(on: draft.invoiceDate)
        return [rates.normal, rates.reduced, rates.accommodation, 0]
    }

    private func lineItemsSection(_ check: InvoiceFormCheck) -> some View {
        let invoice = draft.finalized
        return Section("Line items") {
            ForEach($draft.lineItems) { $item in
                let index = draft.lineItems.firstIndex { $0.id == item.id } ?? 0
                InvoiceLineItemRow(
                    item: $item,
                    refusals: lineRefusalsBinding(item.id),
                    position: index + 1,
                    showsVAT: draft.vatRegistered,
                    vatRates: vatRates,
                    canMoveUp: index > 0,
                    canMoveDown: index < draft.lineItems.count - 1,
                    action: { lineAction($0, on: item.id) }
                )
                .reportsHorizontalSpan(to: $rowSpan)
            }
            HStack {
                Button {
                    addLine()
                } label: {
                    Label("Add Item", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                Spacer()
            }

            lineMessages(check)

            if draft.vatRegistered {
                LabeledContent("Subtotal") { AmountText(invoice.subtotal) }
                ForEach(invoice.vatBreakdown, id: \.self) { line in
                    LabeledContent {
                        AmountText(line.vat)
                    } label: {
                        Text("VAT \(SwissFormat.percent(line.rate)) on \(SwissFormat.amount(line.base))")
                    }
                }
            }
            LabeledContent {
                AmountText(invoice.total).fontWeight(.semibold)
            } label: {
                Text("Total").fontWeight(.semibold)
            }
            .reportsHorizontalSpan(to: $rowSpan)
        }
    }

    @ViewBuilder
    private func lineMessages(_ check: InvoiceFormCheck) -> some View {
        ForEach(check.blockers, id: \.self) { blocker in
            switch blocker {
            case .noLineItems:
                FieldMessage("Add at least one line item.", kind: .info)
            case .lineWithoutDescription(let position):
                FieldMessage(Text("Line \(position) has no description."), kind: .error)
            case .totalNotPositive:
                FieldMessage("The total must be more than CHF 0.00.", kind: .info)
            case .totalTooLarge:
                FieldMessage("The total cannot exceed CHF 999’999’999.99.", kind: .error)
            default:
                EmptyView()
            }
        }
        ForEach(check.warnings, id: \.self) { warning in
            switch warning {
            case .textCut(.unit(let position)):
                FieldMessage(Text("Line \(position): the unit is too long for its column and would be cut off on the PDF."),
                             kind: .warning)
            case .textCut(.description(let position)):
                FieldMessage(
                    Text("Line \(position): the description is longer than \(InvoiceTextFit.descriptionLineLimit) lines and would be cut off on the PDF."),
                    kind: .warning
                )
            default:
                EmptyView()
            }
        }
    }

    private func addLine() {
        var line = InvoiceLineItem(quantity: 1, unitPrice: 0)
        if draft.vatRegistered { line.vatRate = VATRates.rate(.normal, on: draft.invoiceDate) }
        draft.lineItems.append(line)
    }

    private func lineRefusalsBinding(_ id: UUID) -> Binding<InvoiceLineRefusals> {
        Binding(
            get: { lineRefusals[id] ?? InvoiceLineRefusals() },
            set: { lineRefusals[id] = $0.isEmpty ? nil : $0 }
        )
    }

    /// Whether a number field of the form holds text it refused: a line's
    /// quantity or unit price, or the payment term. The invoice would not
    /// hold what the form shows.
    private var hasRefusedNumber: Bool {
        paymentTermRefusal != nil || draft.lineItems.contains { lineRefusals[$0.id] != nil }
    }

    /// Runs a line's action once the field being edited has committed:
    /// otherwise its text would reach the line after the lines moved (into
    /// another line, or a removed one), and a duplicate would copy the line
    /// as it was before the edit.
    private func lineAction(_ action: InvoiceLineItemRow.Action, on id: UUID) {
        PendingEdits.commit {
            guard let index = draft.lineItems.firstIndex(where: { $0.id == id }) else { return }
            switch action {
            case .moveUp where index > 0:
                draft.lineItems.swapAt(index, index - 1)
            case .moveDown where index < draft.lineItems.count - 1:
                draft.lineItems.swapAt(index, index + 1)
            case .duplicate:
                var copy = draft.lineItems[index]
                copy.id = UUID()
                draft.lineItems.insert(copy, at: index + 1)
            case .remove:
                draft.lineItems.remove(at: index)
            default:
                break
            }
        }
    }

    // MARK: - Texts

    private func textsSection(_ check: InvoiceFormCheck) -> some View {
        let l10n = InvoiceL10n(code: draft.language)
        let limit = InvoiceTextFit.paragraphLineLimit
        return Section("Texts") {
            multilineField("Introduction", text: $draft.introText)
            if check.warnings.contains(.textCut(.introduction)) {
                FieldMessage(Text("The introduction is longer than \(limit) lines and would be cut off on the PDF."),
                             kind: .warning)
            }
            multilineField("Closing message", text: $draft.customMessage)
            if check.warnings.contains(.textCut(.closing)) {
                FieldMessage(Text("The closing message is longer than \(limit) lines and would be cut off on the PDF."),
                             kind: .warning)
            }
            if !draft.vatRegistered {
                Toggle("Not subject to VAT according to Art. 10 Abs. 2 MWSTG", isOn: $draft.isVATExempt)
                ForEach(check.warnings, id: \.self) { warning in
                    switch warning {
                    case .vatThresholdReached(let year, let vatRevenue, let converted):
                        FieldMessage(Self.vatThresholdText(year: year, vatRevenue: vatRevenue, converted: converted),
                                     kind: .warning)
                            .accessibilityIdentifier("invoice-vat-threshold-warning")
                    default:
                        EmptyView()
                    }
                }
            }
            HStack {
                Spacer()
                Button("Use Default Texts") {
                    draft.introText = l10n.defaultIntroduction
                    draft.customMessage = l10n.defaultClosing
                }
                .disabled(draft.introText == l10n.defaultIntroduction && draft.customMessage == l10n.defaultClosing)
                .help(Text("Replace both texts with the standard wording in the invoice language"))
            }
            .reportsHorizontalSpan(to: $rowSpan)
        }
    }

    private func multilineField(_ label: LocalizedStringKey, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
            TextField(label, text: text, axis: .vertical)
                .labelsHidden()
                .lineLimit(2...8)
                .textFieldStyle(.roundedBorder)
        }
    }

    // MARK: - Issuer

    private func issuerSection(_ check: InvoiceFormCheck) -> some View {
        let issuer = draft.issuer
        let iban = IBANTools.normalize(issuer.iban)
        return Section("Your information") {
            KeyValueRow("Name") {
                Text(verbatim: issuer.displayName.isEmpty ? "—" : issuer.displayName)
            }
            .reportsHorizontalSpan(to: $rowSpan)
            KeyValueRow("Address") {
                Text(verbatim: issuer.address.addressLines.isEmpty ? "—" : issuer.address.addressLines.joined(separator: ", "))
            }
            KeyValueRow("IBAN") {
                Text(verbatim: iban.isEmpty ? "—" : IBANTools.formatted(iban)).monospacedDigit()
            }
            KeyValueRow("Payment reference") { referenceText }
            KeyValueRow("VAT") { vatText }

            FieldMessage("On the QR-bill, \u{201C}Payable to\u{201D} shows this name. It must match the holder of the account, as your bank has it.",
                         kind: .info)
            let problems = check.qrProblems.filter { !$0.concernsInvoiceNumber }
            ForEach(problems, id: \.self) { problem in
                FieldMessage(problem.message(for: issuerSource), kind: .error)
            }
            if check.warnings.contains(.textCut(.letterhead)) {
                switch issuerSource {
                case .settings:
                    FieldMessage("Your name or a contact line is too long for the letterhead and would be cut off on the PDF. Shorten it in Settings.",
                                 kind: .warning)
                case .savedInvoice:
                    FieldMessage("The name or a contact line of this invoice is too long for the letterhead and would be cut off on the PDF.",
                                 kind: .warning)
                }
            }
            if check.warnings.contains(.vatNumberMissing) {
                switch issuerSource {
                case .settings:
                    FieldMessage("You are VAT-registered, but Settings has no valid VAT number. Art. 26 MWSTG requires it on the invoice.",
                                 kind: .warning)
                case .savedInvoice:
                    FieldMessage("This invoice was saved as VAT-registered without a valid VAT number. Art. 26 MWSTG requires it on the invoice.",
                                 kind: .warning)
                }
            }

            switch mode {
            case .edit:
                if !problems.isEmpty || check.warnings.contains(.vatNumberMissing)
                    || check.warnings.contains(.textCut(.letterhead)) {
                    FieldMessage("This invoice keeps the business details it was saved with. \u{201C}Use Current Settings\u{201D} replaces them with those in Settings.",
                                 kind: .info)
                }
                HStack {
                    Spacer()
                    Button("Use Current Settings") { draft.applyCurrentSettings(settings) }
                        .help(Text("Replace the business details this invoice was issued with by those in Settings"))
                }
            case .compose:
                HStack {
                    Spacer()
                    Button("Edit in Settings…") { tabManager.selectedTab = .settings }
                        .help(Text("Business details, IBAN and VAT are set in Settings"))
                }
            case .duplicate:
                EmptyView()
            }
        }
    }

    private var referenceText: Text {
        let iban = IBANTools.normalize(draft.issuer.iban)
        let mode = QRReferenceMode(rawValue: draft.referenceMode) ?? .none
        let result = SwissQRBuilder.reference(
            forInvoiceNumber: draft.number, iban: iban, mode: mode, prefix: draft.issuer.qrrPrefix
        )
        switch result {
        case .success(.qr(let reference)):
            return Text(verbatim: QRReferenceTools.formattedQRR(reference))
        case .success(.creditor(let reference)):
            return Text(verbatim: QRReferenceTools.formattedSCOR(reference))
        case .success(.noReference):
            return Text("None (invoice number in the message)")
        case .failure:
            return Text(verbatim: "—")
        }
    }

    private var vatText: Text {
        guard draft.vatRegistered else { return Text("Not registered") }
        let number = draft.issuer.vatNumber.isEmpty ? draft.issuer.uid : draft.issuer.vatNumber
        let printed = UIDTools.vatFormatted(number, language: draft.language)
        return printed.map { Text(verbatim: $0) } ?? Text("Registered")
    }

    // MARK: - Action bar

    private func actionBar(_ check: InvoiceFormCheck) -> some View {
        let canGenerate = check.canGenerate && !hasRefusedNumber
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Total").foregroundStyle(.secondary)
                    AmountText(draft.finalized.total).font(.title3.weight(.semibold))
                }
                if canGenerate {
                    Label("Ready for the PDF", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(AppTheme.positive)
                } else {
                    Text("Complete the points marked above to create the PDF.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if mode == .compose, !isPristine {
                Button("Start Over") { confirmStartOver() }
                    .help(Text("Discard this invoice and start a new one"))
            }
            Button {
                // Commits a quantity or price still being typed before the
                // invoice is read.
                PendingEdits.commit { if !hasRefusedNumber { generate() } }
            } label: {
                Label("Generate & Preview PDF", systemImage: "doc.richtext")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canGenerate)
            .help(canGenerate ? Text("Create the PDF with its QR-bill (⌘↩)") : Text("Complete the points marked above first"))
        }
        // Lined up with the rows of the form: the total under their labels,
        // the button's edge under their values.
        .padding(.leading, barInsets.leading)
        .padding(.trailing, barInsets.trailing)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .reportsHorizontalSpan(to: $barSpan)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    /// The bar's insets that put its contents under the rows of the form,
    /// from where both were last laid out. Before that, or if the two do not
    /// line up, 20 pt on either side.
    private var barInsets: (leading: CGFloat, trailing: CGFloat) {
        let fallback: (leading: CGFloat, trailing: CGFloat) = (20, 20)
        guard let rowSpan, let barSpan,
              rowSpan.lowerBound >= barSpan.lowerBound, rowSpan.upperBound <= barSpan.upperBound,
              rowSpan.upperBound - rowSpan.lowerBound > 200
        else { return fallback }
        return (rowSpan.lowerBound - barSpan.lowerBound, barSpan.upperBound - rowSpan.upperBound)
    }

    // MARK: - Loading and refreshing

    private func loadOnce() {
        guard !hasLoaded else { return }
        registry = InvoiceNumberRegistry.load(from: .shared)
        loadClients()
        defer { loadThresholdStanding() }

        switch mode {
        case .compose:
            // Only an invoice with entries of its own is autosaved, so a
            // saved one is always the user's work in progress.
            let fresh = newDraft()
            baseline = fresh
            if var saved = InvoiceFormAutosave.load() {
                saved.applyCurrentSettings(settings)
                if saved.number.isEmpty || isIssued(saved.number) { saved.number = fresh.number }
                draft = saved
            } else {
                draft = fresh
            }
        case .edit:
            if let initialDraft { draft = initialDraft }
        case .duplicate:
            var copy = initialDraft ?? newDraft()
            copy.number = suggestedNumber()
            copy.invoiceDate = .now
            copy.servicePeriodStart = nil
            copy.servicePeriodEnd = nil
            copy.language = InvoiceL10n(code: copy.language).language.rawValue
            copy.applyCurrentSettings(settings)
            copy.updateDueDate()
            draft = copy
        }
        hasLoaded = true
    }

    private func newDraft() -> InvoiceDraft {
        var new = InvoiceDraft.newInvoice(number: suggestedNumber(), invoiceDate: .now, settings: settings)
        let l10n = InvoiceL10n(code: new.language)
        new.language = l10n.language.rawValue
        new.introText = l10n.defaultIntroduction
        new.customMessage = l10n.defaultClosing
        new.applyCurrentSettings(settings)
        return new
    }

    private func suggestedNumber() -> String {
        InvoiceNumbering.suggestedNumber(on: .now, issued: registry.issued + registry.archived)
    }

    private func isIssued(_ number: String) -> Bool {
        let key = number.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return (registry.issued + registry.archived).contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == key
        }
    }

    /// Re-reads the archive when the tab is shown again: numbers issued and
    /// clients added elsewhere in the meantime. A number or invoice date the
    /// user has not changed becomes the next free number and today's date.
    private func refreshFromArchive() {
        registry = InvoiceNumberRegistry.load(from: .shared)
        loadClients()
        loadThresholdStanding()
        guard hasLoaded, mode == .compose, var start = baseline else { return }
        var updated = draft
        updated.refreshUntouchedFields(baseline: &start, suggestedNumber: suggestedNumber(), now: .now)
        baseline = start
        if updated != draft { draft = updated }
    }

    /// The standing of the year before the invoice's, as the dashboard and
    /// the annual report compute it, read off the main thread. Only the
    /// latest request is shown; until it arrives, the form's check ignores a
    /// standing of another year. None without a store (a preview).
    private func loadThresholdStanding() {
        guard let coordinator = viewContext.persistentStoreCoordinator else { return }
        standingRequest += 1
        let request = standingRequest
        let year = FiscalCalendar.year(of: draft.invoiceDate) - 1
        let marks = CategoryManager.shared.marks
        let businessStart = BusinessStart.load()
        Task {
            let standing = await ThresholdYearStanding.loadInBackground(
                year: year, coordinator: coordinator, documentStore: .shared, balanceStore: BalanceSheetStore(),
                marks: marks, businessStart: businessStart
            )
            guard request == standingRequest else { return }
            previousYearStanding = standing
        }
    }

    /// The clients of earlier invoices, read off the main thread: reading
    /// every invoice's source can take a moment in a large archive.
    private func loadClients() {
        Task {
            clients = await ClientDirectory.loadInBackground()
        }
    }

    /// A new invoice (or a copy) follows the settings while it is written; an
    /// archived invoice keeps what it was issued with.
    private func refreshFromSettings() {
        guard hasLoaded, mode != .edit else { return }
        var updated = draft
        updated.applyCurrentSettings(settings)
        if updated != draft { draft = updated }
    }

    private func handlePendingCommand() {
        guard mode == .compose, tabManager.consume(.newInvoice) else { return }
        refreshFromArchive()
        // After the tab became enabled: a hidden tab cannot take the focus.
        DispatchQueue.main.async { clientNameFocused = true }
    }

    private func autosave(_ current: InvoiceDraft) {
        guard hasLoaded, mode == .compose, let baseline else { return }
        if current.hasSameEntries(as: baseline) {
            InvoiceFormAutosave.clear()
        } else {
            InvoiceFormAutosave.save(current)
        }
    }

    /// Switches the invoice language; texts still at the old language's
    /// standard wording are replaced by the new language's.
    private func changeLanguage(to code: String) {
        let old = InvoiceL10n(code: draft.language)
        let new = InvoiceL10n(code: code)
        draft.language = new.language.rawValue
        if draft.introText == old.defaultIntroduction { draft.introText = new.defaultIntroduction }
        if draft.customMessage == old.defaultClosing { draft.customMessage = new.defaultClosing }
    }

    private func confirmStartOver() {
        alert = .confirm(
            title: "Start a New Invoice?",
            message: Text("The invoice in progress will be discarded."),
            label: "Discard"
        ) {
            startNewInvoice()
        }
    }

    private func startNewInvoice() {
        InvoiceFormAutosave.clear()
        registry = InvoiceNumberRegistry.load(from: .shared)
        loadClients()
        let fresh = newDraft()
        baseline = fresh
        draft = fresh
    }

    // MARK: - Generating and saving

    @MainActor
    private func generate() {
        let invoice = draft.finalized
        switch InvoicePDFRenderer.render(invoice) {
        case .success(let data):
            preview = InvoicePreview(draft: invoice, data: data)
        case .failure(.qrBill(let problem)):
            alert = AlertRequest(title: "Invoice", message: problem.message(for: issuerSource), confirm: nil)
        case .failure:
            alert = .error("Invoice", AppLanguage.localized("The PDF could not be created. Please try again."))
        }
    }

    /// Saves the previewed invoice, asking first when it would replace a
    /// different archived invoice with the same number, or change the
    /// receivables of a closed fiscal year. The years are those the save
    /// logs: from the invoice as stored, the invoice it overwrites, or for a
    /// new invoice from nothing.
    private func requestSave(_ preview: InvoicePreview) {
        let existing: [SavedDocument]
        let closedYears: [Int]
        do {
            existing = try DocumentStore.shared.documents().filter { $0.type == .invoice }
            closedYears = try DocumentStore.shared
                .receivableYearsChanged(saving: preview.draft, replacing: editingDocument)
                .filter { FiscalYearLock.shared.isClosed($0) }
        } catch {
            previewAlert = .error("Could Not Save", error.localizedDescription)
            return
        }
        let closedText = closedYears.isEmpty ? nil : ReceivableImpact.closedYearsSentence(.openInvoicesChange, years: closedYears)
        let number = preview.draft.number
        let replacesAnother = existing.contains { $0.number == number } && editingDocument?.number != number
        if replacesAnother {
            var message = Text("An invoice with the number \u{201C}\(number)\u{201D} is already in the archive. Overwriting replaces its PDF; the previous version is kept in the change log. Issued invoices must be kept for 10 years (Art. 958f OR).")
            if let closedText { message = message + Text(verbatim: "\n\n" + closedText) }
            previewAlert = .confirm(title: "Invoice Number Exists", message: message, label: "Overwrite") {
                write(preview)
            }
        } else if let closedText {
            previewAlert = .confirm(
                title: "Fiscal Year Closed", message: Text(verbatim: closedText), label: "Save Anyway", role: nil
            ) {
                write(preview)
            }
        } else {
            write(preview)
        }
    }

    private func write(_ preview: InvoicePreview) {
        do {
            try DocumentStore.shared.save(invoice: preview.draft, pdf: preview.data, replacing: editingDocument)
        } catch {
            previewAlert = .error("Could Not Save", error.localizedDescription)
            return
        }
        self.preview = nil

        guard mode == .compose else {
            dismiss()
            return
        }
        startNewInvoice()
        withAnimation { showsSavedToast = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { showsSavedToast = false }
        }
    }
}

private extension View {
    /// Reports where this view lies across the window whenever that changes.
    func reportsHorizontalSpan(to span: Binding<ClosedRange<CGFloat>?>) -> some View {
        onGeometryChange(for: ClosedRange<CGFloat>.self) { proxy in
            let frame = proxy.frame(in: .global)
            return frame.minX...frame.maxX
        } action: { newSpan in
            span.wrappedValue = newSpan
        }
    }
}

// MARK: - Line item rows

/// Text that the quantity or the unit price field of a line refused.
struct InvoiceLineRefusals: Equatable {
    var quantity: NumberFieldRefusal?
    var unitPrice: NumberFieldRefusal?

    var isEmpty: Bool { quantity == nil && unitPrice == nil }
}

/// One line item on two lines: the description, then quantity, unit, unit
/// price, VAT rate (when registered) and the resulting amount, read as
/// "2 h × 120.00 = 240.00". Two lines, because the form's sections are too
/// narrow for a description column beside five numeric ones.
struct InvoiceLineItemRow: View {
    enum Action { case moveUp, moveDown, duplicate, remove }

    @Binding var item: InvoiceLineItem
    @Binding var refusals: InvoiceLineRefusals
    let position: Int
    let showsVAT: Bool
    let vatRates: [Double]
    let canMoveUp: Bool
    let canMoveDown: Bool
    let action: (Action) -> Void

    /// Room for the position number; the second line starts here too.
    private static let indent: CGFloat = 28

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "\(position)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: Self.indent - 8, alignment: .trailing)
                TextField("Description", text: $item.description, prompt: Text("Description"), axis: .vertical)
                    .lineLimit(1...4)
                actions
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Color.clear.frame(width: Self.indent - 6, height: 1)
                SwissNumberField("Quantity", value: $item.quantity,
                                 format: .swissNumber(fractionDigits: 0...3),
                                 prompt: Text("Quantity"), refusal: $refusals.quantity)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .help(Text("Quantity"))
                TextField("Unit", text: $item.unit, prompt: Text("Unit"))
                    .frame(width: 72)
                    .help(Text("Unit, for example h, Stk. or Pauschal"))
                Text(verbatim: "×").foregroundStyle(.secondary)
                SwissNumberField("Unit price", value: $item.unitPrice,
                                 format: .swissAmount(fractionDigits: 2...4),
                                 prompt: Text("Unit price"), refusal: $refusals.unitPrice)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 110)
                    .help(Text("Price per unit in CHF"))
                if showsVAT {
                    Text("VAT").foregroundStyle(.secondary).padding(.leading, 6)
                    Picker("VAT rate", selection: $item.vatRate) {
                        ForEach(rateOptions, id: \.self) { rate in
                            Text(verbatim: SwissFormat.percent(rate)).tag(Optional(rate))
                        }
                    }
                    .fixedSize()
                    .help(Text("VAT rate"))
                }
                Spacer(minLength: 12)
                Text(verbatim: "=").foregroundStyle(.secondary)
                AmountText(item.amount, showsCurrency: false)
            }
            ForEach([refusals.quantity, refusals.unitPrice].compactMap { $0 }.filter(\.isShown), id: \.self) { refusal in
                NumberFieldMessage(refusal: refusal)
                    .padding(.leading, Self.indent)
            }
        }
        .textFieldStyle(.roundedBorder)
        .labelsHidden()
        .padding(.vertical, 2)
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Menu {
                Button("Move Up") { action(.moveUp) }.disabled(!canMoveUp)
                Button("Move Down") { action(.moveDown) }.disabled(!canMoveDown)
                Button("Duplicate Line") { action(.duplicate) }
            } label: {
                // A titled label: macOS names a menu after its label and
                // ignores .accessibilityLabel, so an image alone reads "More".
                Label {
                    Text("Move or duplicate this line")
                } icon: {
                    Image(systemName: "ellipsis.circle")
                }
                .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(Text("Move or duplicate this line"))
            .accessibilityLabel(Text("Move or duplicate this line"))

            Button(role: .destructive) {
                action(.remove)
            } label: {
                Image(systemName: "minus.circle.fill")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(AppTheme.negative)
            .help(Text("Remove this line"))
            .accessibilityLabel(Text("Remove this line"))
        }
    }

    /// The rates in force, plus the line's own rate if it is an older one.
    private var rateOptions: [Double] {
        guard let own = item.vatRate, !vatRates.contains(own) else { return vatRates }
        return vatRates + [own]
    }
}

// MARK: - Messages

/// Whose business details the form checks: those in Settings (a new invoice
/// or a copy), or those an archived invoice was saved with (an edit).
enum IssuerDetailsSource: Hashable {
    case settings
    case savedInvoice
}

extension QRBillError {

    /// Caused by the invoice number, from which the payment reference is
    /// made; shown under the number.
    var concernsInvoiceNumber: Bool {
        switch self {
        case .invoiceNumberWithoutDigits, .invoiceNumberWithoutReferenceCharacters, .referenceTooLong:
            return true
        default:
            return false
        }
    }

    /// What the form shows, naming where to fix it: Settings, or the business
    /// details saved with the invoice being edited.
    func message(for source: IssuerDetailsSource) -> Text {
        let saved = source == .savedInvoice
        switch self {
        case .missingIBAN:
            return saved
                ? Text("The business details saved with this invoice have no IBAN.")
                : Text("Add your IBAN in Settings.")
        case .invalidIBAN:
            return saved
                ? Text("The IBAN saved with this invoice is not valid.")
                : Text("The IBAN in Settings is not valid. Check it for typing errors.")
        case .ibanNotSwiss:
            return Text("A QR-bill needs a Swiss or Liechtenstein account (an IBAN starting with CH or LI).")
        case .creditorAddressIncomplete(let fields):
            let lead = saved
                ? Text("The business address saved with this invoice is missing:")
                : Text("Your business address in Settings is missing:")
            return lead + Text(verbatim: " ") + Self.list(fields)
        case .creditorFieldsTooLong(let fields):
            return Text("Too long for the QR-bill:") + Text(verbatim: " ") + Self.list(fields)
        case .invoiceNumberWithoutDigits:
            return Text("With a QR-IBAN the payment reference is made from the digits of the invoice number, and this number has none.")
        case .invoiceNumberWithoutReferenceCharacters:
            return Text("The creditor reference is made from the letters and digits of the invoice number, and this number has none.")
        case .invalidReferencePrefix:
            return saved
                ? Text("The QR reference prefix saved with this invoice may only contain digits.")
                : Text("The QR reference prefix in Settings may only contain digits.")
        case .referenceTooLong:
            return Text("The invoice number is too long for a payment reference: a QR reference holds 26 digits including the prefix, a creditor reference 21 letters and digits.")
        case .invalidReference:
            return Text("The payment reference fails its check digit.")
        case .qrIBANRequiresQRReference:
            return Text("A QR-IBAN needs a QR reference.")
        case .qrReferenceRequiresQRIBAN:
            return Text("A QR reference needs a QR-IBAN.")
        case .amountOutOfRange:
            return Text("The total must be between CHF 0.01 and CHF 999’999’999.99.")
        case .unsupportedCurrency:
            return Text("A QR-bill can only be paid in CHF or EUR.")
        case .payloadTooLong(let bytes):
            return Text("The QR-bill data is too long (\(bytes) of 997 characters). Shorten the addresses.")
        }
    }

    /// "Postal Code, Town", each field's label localised.
    static func list(_ fields: [SwissAddress.Field]) -> Text {
        fields.enumerated().reduce(Text(verbatim: "")) { text, element in
            text + Text(verbatim: element.offset == 0 ? "" : ", ") + Text(element.element.label)
        }
    }
}

// MARK: - Preview

/// A rendered invoice waiting to be saved.
struct InvoicePreview: Identifiable {
    let id = UUID()
    /// The invoice exactly as rendered (finalized).
    let draft: InvoiceDraft
    let data: Data
}

struct InvoicePreviewSheet: View {
    let preview: InvoicePreview
    let saveTitle: LocalizedStringKey
    @Binding var alert: AlertRequest?
    let onSave: () -> Void
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            InvoicePDFDocumentView(data: preview.data)
                .navigationTitle(Text("Preview: \(preview.draft.number)"))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", action: onClose)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(saveTitle, action: onSave)
                            .keyboardShortcut("s", modifiers: .command)
                            .help(Text("Save the invoice to the archive (⌘S)"))
                    }
                }
        }
        .frame(minWidth: 700, idealWidth: 820, maxWidth: .infinity,
               minHeight: 800, idealHeight: 960, maxHeight: .infinity)
        .appAlert($alert)
    }
}

#if os(macOS)
/// A PDF filling its space, scaled to the width, in continuous pages. Like
/// `PDFKitView` it loads the document again only when the data changes, so the
/// scroll position survives an alert or a resize.
struct InvoicePDFDocumentView: NSViewRepresentable {
    let data: Data

    final class Coordinator {
        var cache = PDFDocumentCache()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .underPageBackgroundColor
        load(into: view, context: context)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        load(into: view, context: context)
    }

    private func load(into view: PDFView, context: Context) {
        let document = context.coordinator.cache.document(for: data)
        if view.document !== document { view.document = document }
    }
}
#else
typealias InvoicePDFDocumentView = PDFKitView
#endif
