//
//  InvoiceSnapshotSupport.swift
//  MangoAccountingTests
//
//  The invoice entries of `ScreenSnapshotTests.screens`: every page of a
//  multi-page sample invoice, a VAT-registered invoice, the QR-bill slip with
//  and without debtor and amount, and the form editing an archived invoice.
//  The sample PDF itself is attached as well, so it can be opened in Preview.
//

import SwiftUI
import XCTest
@testable import MangoAccounting

@MainActor
enum InvoiceSnapshots {

    /// The language the snapshot run uses (see ScreenSnapshotTests).
    static var language: String {
        ProcessInfo.processInfo.environment["MANGO_SNAPSHOT_LANGUAGE"] ?? "en"
    }

    /// Invoice language for the samples: German unless the run is English.
    private static var invoiceLanguage: String { language == "en" ? "en" : "de" }

    static var screens: [ScreenSnapshotTests.Screen] {
        let pages = layout(of: multiPageInvoice()).pages.count
        var list = (1...max(1, pages)).map { page in
            ScreenSnapshotTests.Screen(name: "invoice-pdf-\(page)", isDocumentPage: true) { _ in
                if page == 1 { attachSamplePDF() }
                return pageView(page, of: multiPageInvoice())
            }
        }
        list += [
            ScreenSnapshotTests.Screen(name: "invoice-pdf-vat", isDocumentPage: true) { _ in
                pageView(1, of: vatInvoice())
            },
            ScreenSnapshotTests.Screen(name: "invoice-qr-slip", isDocumentPage: true) { _ in
                slip(for: multiPageInvoice())
            },
            ScreenSnapshotTests.Screen(name: "invoice-qr-slip-blank", isDocumentPage: true) { _ in
                blankSlip()
            },
            ScreenSnapshotTests.Screen(name: "invoice-form-edit", size: CGSize(width: 1000, height: 2000)) { _ in
                let invoice = vatInvoice()
                let document = SavedDocument(
                    number: invoice.number, fileName: DocumentStore.invoiceFileName(for: invoice.number),
                    date: invoice.invoiceDate, type: .invoice, clientName: invoice.client.name
                )
                return AnyView(NavigationStack {
                    InvoiceGeneratorView(editingDocument: document, initialDraft: invoice)
                })
            },
            // The size the archive opens its invoice sheet at.
            ScreenSnapshotTests.Screen(name: "invoice-form-copy", size: CGSize(width: 680, height: 1500)) { _ in
                AnyView(NavigationStack {
                    InvoiceGeneratorView(initialDraft: multiPageInvoice())
                })
            },
        ]
        return list
    }

    // MARK: - Samples

    private static let year = FiscalCalendar.year(of: Date())

    private static func date(_ month: Int, _ day: Int) -> Date {
        FiscalCalendar.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 10)) ?? Date()
    }

    static let issuer = InvoiceIssuer(
        name: "Luc Muster", firmName: "Mango Studio",
        address: SwissAddress(name: "Mango Studio", street: "Musterweg", buildingNumber: "2",
                              postalCode: "8000", town: "Zürich"),
        uid: "CHE-123.456.788",
        // The QR-IBAN of the SIX examples.
        iban: "CH4431999123000889012",
        email: "hello@example.ch", phone: "+41 44 000 00 00", website: "example.ch"
    )

    static let client = SwissAddress(name: "Bäckerei Muster AG", street: "Bahnhofstrasse",
                                     buildingNumber: "12a", postalCode: "8001", town: "Zürich")

    /// About forty lines, some of them long enough to wrap, so the invoice
    /// runs over several pages.
    static func multiPageInvoice() -> InvoiceDraft {
        let l10n = InvoiceL10n(code: invoiceLanguage)
        var lines: [InvoiceLineItem] = [
            InvoiceLineItem(description: "Concept and art direction for the spring campaign, including two rounds of revisions and the final presentation to the management",
                            quantity: 1, unit: "Pauschal", unitPrice: 4_200),
            InvoiceLineItem(description: "Photography, studio day", quantity: 1.5, unit: "Tag", unitPrice: 1_400),
        ]
        for week in 1...36 {
            lines.append(InvoiceLineItem(
                description: week % 7 == 0
                    ? "Retouching and colour grading of the week's selection, delivered as print-ready TIFF and web JPEG files"
                    : "Website maintenance, week \(week)",
                quantity: Double(week % 4) + 0.5, unit: "h", unitPrice: 120
            ))
        }
        lines.append(InvoiceLineItem(description: "Early-payment discount", amount: -250))
        return InvoiceDraft(
            number: "RE-\(year)-015",
            invoiceDate: date(11, 20),
            language: invoiceLanguage,
            client: client,
            servicePeriodStart: date(10, 1),
            servicePeriodEnd: date(10, 31),
            introText: l10n.defaultIntroduction,
            customMessage: l10n.defaultClosing,
            isVATExempt: true,
            lineItems: lines,
            issuer: issuer
        )
    }

    /// A VAT-registered issuer with a creditor reference, in French.
    static func vatInvoice() -> InvoiceDraft {
        var vatIssuer = issuer
        vatIssuer.iban = "CH5800791123000889012"
        vatIssuer.vatRegistered = true
        vatIssuer.vatNumber = "CHE-123.456.788"
        let l10n = InvoiceL10n(code: "fr")
        let rates = VATRates.rates(on: date(11, 20))
        return InvoiceDraft(
            number: "RE-\(year)-016",
            invoiceDate: date(11, 20),
            language: "fr",
            client: SwissAddress(name: "Boulangerie Exemple SA", street: "Rue du Marché", buildingNumber: "4",
                                 postalCode: "1204", town: "Genève"),
            servicePeriodStart: date(11, 3),
            introText: l10n.defaultIntroduction,
            customMessage: l10n.defaultClosing,
            vatRegistered: true,
            referenceMode: QRReferenceMode.scor.rawValue,
            lineItems: [
                InvoiceLineItem(description: "Conception graphique de l'affiche", quantity: 1, unit: "forfait",
                                unitPrice: 1_800, vatRate: rates.normal),
                InvoiceLineItem(description: "Impression, 200 exemplaires", quantity: 200, unit: "pce",
                                unitPrice: 2.35, vatRate: rates.normal),
                InvoiceLineItem(description: "Livres de référence", quantity: 2, unit: "pce",
                                unitPrice: 48, vatRate: rates.reduced),
            ],
            issuer: vatIssuer
        )
    }

    // MARK: - Rendering

    static func layout(of draft: InvoiceDraft) -> InvoiceLayout {
        guard case .success(let layout) = InvoiceLayout.make(for: draft) else {
            fatalError("the sample invoice \(draft.number) has no QR-bill")
        }
        return layout
    }

    private static func pageView(_ number: Int, of draft: InvoiceDraft) -> AnyView {
        let layout = layout(of: draft)
        guard number <= layout.pages.count else {
            XCTFail("the sample invoice has \(layout.pages.count) pages, not \(number)")
            return AnyView(Color.white.frame(width: 10, height: 10))
        }
        return AnyView(InvoiceView(layout: layout, page: layout.pages[number - 1]))
    }

    private static func slip(for draft: InvoiceDraft) -> AnyView {
        let layout = layout(of: draft)
        return AnyView(QRBillView(payload: layout.payload, l10n: layout.content.l10n, matrix: layout.matrix))
    }

    /// No debtor and no amount: both fields carry corner marks.
    private static func blankSlip() -> AnyView {
        let result = SwissQRBuilder.payload(
            iban: "CH5204835012345671000",
            creditor: SwissAddress(name: "Muster Stiftung", street: "Postfach", postalCode: "3001", town: "Bern"),
            amount: nil,
            debtor: nil,
            reference: .noReference,
            message: ""
        )
        guard case .success(let payload) = result else {
            XCTFail("the blank sample has no payload")
            return AnyView(Color.white.frame(width: 10, height: 10))
        }
        return AnyView(QRBillView(payload: payload, l10n: InvoiceL10n(code: invoiceLanguage)))
    }

    private static var didAttachPDF = false

    /// Attaches the sample invoice as a PDF file, once per run.
    private static func attachSamplePDF() {
        guard !didAttachPDF else { return }
        didAttachPDF = true
        switch InvoicePDFRenderer.render(layout(of: multiPageInvoice())) {
        case .success(let data):
            XCTContext.runActivity(named: "invoice-sample-pdf") { activity in
                let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "com.adobe.pdf")
                attachment.name = "invoice-sample.pdf"
                attachment.lifetime = .keepAlways
                activity.add(attachment)
            }
        case .failure(let error):
            XCTFail("the sample invoice could not be rendered: \(error)")
        }
    }
}
