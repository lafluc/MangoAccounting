//
//  QRBillViewTests.swift
//  MangoAccountingTests
//
//  The printed QR-bill: the QR code read back by a decoder must give exactly
//  the payload; the slip must measure 210 × 105 mm; the information sections
//  follow the rules of IG 3.5.4 and 3.6.2; the headings are those of IG
//  Annex C.
//

import CoreImage
import SwiftUI
import Testing
@testable import MangoAccounting

/// Rendering and decoding helpers shared by the invoice rendering tests.
@MainActor
enum QRTestSupport {

    static func render<V: View>(_ view: V, scale: CGFloat) -> CGImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        return renderer.cgImage
    }

    /// The QR codes Core Image finds in `image`, with their bounds in pixels.
    static func decode(_ image: CGImage) -> [(text: String, bounds: CGRect)] {
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        let features = detector?.features(in: CIImage(cgImage: image)) ?? []
        return features.compactMap { feature in
            guard let code = feature as? CIQRCodeFeature, let text = code.messageString else { return nil }
            return (text, code.bounds)
        }
    }

    /// RGBA of the pixel at (`x`, `y`), counted from the top left.
    static func pixel(_ image: CGImage, x: Int, y: Int) -> (red: UInt8, green: UInt8, blue: UInt8) {
        var data = [UInt8](repeating: 0, count: 4)
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        }
        return (data[0], data[1], data[2])
    }
}

@Suite("QR-bill slip")
@MainActor
struct QRBillViewTests {

    enum ReferenceKind: CaseIterable, Sendable { case none, creditor, qr }

    static func payload(_ kind: ReferenceKind, withDebtor: Bool) throws -> QRBillPayload {
        let (iban, reference): (String, SwissQRBuilder.Reference) = switch kind {
        case .none: (SwissQRBuilderTests.iban, .noReference)
        case .creditor: (SwissQRBuilderTests.iban, .creditor("RF18539007547034"))
        case .qr: (SwissQRBuilderTests.qrIBAN, .qr("210000000003139471430009017"))
        }
        return try SwissQRBuilder.payload(
            iban: iban, creditor: SwissQRBuilderTests.creditor, amount: 1949.75,
            debtor: withDebtor ? SwissQRBuilderTests.debtor : nil,
            reference: reference, message: "Rechnung RE-2026-015"
        ).get()
    }

    @Test("the printed QR code decodes to exactly the payload", arguments: ReferenceKind.allCases, [true, false])
    func printedCodeDecodesToPayload(kind: ReferenceKind, withDebtor: Bool) throws {
        let payload = try Self.payload(kind, withDebtor: withDebtor)
        let image = try #require(QRTestSupport.render(QRBillView(payload: payload, l10n: InvoiceL10n(.de)), scale: 4))
        let codes = QRTestSupport.decode(image)
        #expect(codes.map(\.text) == [payload.text])

        // The code is 46 × 46 mm (IG 6.4); the decoder's bounds are in pixels at scale 4.
        let side = try #require(codes.first).bounds.width / 4
        #expect(abs(side - 46 * pointsPerMillimetre) < 2, "the QR code is \(side / pointsPerMillimetre) mm wide")
    }

    @Test("the slip measures exactly 210 × 105 mm")
    func slipSize() throws {
        let renderer = ImageRenderer(content: QRBillView(payload: try Self.payload(.qr, withDebtor: true),
                                                         l10n: InvoiceL10n(.de)))
        var size = CGSize.zero
        renderer.render { measured, _ in size = measured }
        #expect(abs(size.width - 595.28) < 0.01)
        #expect(abs(size.height - 297.64) < 0.01)
        #expect(abs(QRBillView.receiptWidth + QRBillView.paymentPartWidth - size.width) < 0.001)
    }

    @Test("the slip is black on white even in dark mode")
    func staysLight() throws {
        let view = QRBillView(payload: try Self.payload(.none, withDebtor: false), l10n: InvoiceL10n(.de))
            .environment(\.colorScheme, .dark)
        let image = try #require(QRTestSupport.render(view, scale: 1))
        let background = QRTestSupport.pixel(image, x: 300, y: 280)
        #expect(background.red > 250 && background.green > 250 && background.blue > 250)
    }
}

@Suite("QR code matrix")
struct QRCodeMatrixTests {

    /// A finder pattern: dark ring, light ring, dark 3 × 3 centre.
    private func hasFinder(_ matrix: QRCodeMatrix, row: Int, column: Int) -> Bool {
        let ring = (0..<7).allSatisfy {
            matrix[row, column + $0] && matrix[row + 6, column + $0] && matrix[row + $0, column] && matrix[row + $0, column + 6]
        }
        return ring && !matrix[row + 1, column + 1] && matrix[row + 2, column + 2] && matrix[row + 3, column + 3]
    }

    @Test("Core Image's code is read back upright and unmirrored")
    func orientation() throws {
        let matrix = try #require(QRCodeMatrix(text: "SPC\n0200\n1"))
        let size = matrix.size
        #expect((size - 17) % 4 == 0, "a QR code has 17 + 4 × version modules per side")
        #expect(hasFinder(matrix, row: 0, column: 0))
        #expect(hasFinder(matrix, row: 0, column: size - 7))
        #expect(hasFinder(matrix, row: size - 7, column: 0))
        #expect(!hasFinder(matrix, row: size - 7, column: size - 7), "a flipped code has a finder here")
    }

    @Test("the smallest version is chosen, and 997 characters still fit version 25")
    func versions() throws {
        #expect(try #require(QRCodeMatrix(text: "x")).size == 21)
        let largest = try #require(QRCodeMatrix(text: String(repeating: "x", count: SwissQRBuilder.maximumPayloadBytes)))
        #expect(largest.size == 117, "version 25 has 117 modules (IG 6.2)")
    }

    @Test("the modules fill the given square as one path")
    func pathFillsRect() throws {
        let matrix = try #require(QRCodeMatrix(text: "x"))
        let rect = CGRect(x: 10, y: 20, width: 130.39, height: 130.39)
        let bounds = matrix.path(in: rect).boundingRect
        #expect(abs(bounds.minX - rect.minX) < 0.001 && abs(bounds.minY - rect.minY) < 0.001)
        #expect(abs(bounds.width - rect.width) < 0.001 && abs(bounds.height - rect.height) < 0.001)
    }

    @Test("a matrix needs size × size modules")
    func rejectsWrongCount() {
        #expect(QRCodeMatrix(size: 2, modules: [true, false, true]) == nil)
        #expect(QRCodeMatrix(size: 0, modules: []) == nil)
    }
}

@Suite("QR-bill information sections")
struct QRBillTextTests {

    private let l10n = InvoiceL10n(.en)

    private func payload(reference: SwissQRBuilder.Reference = .noReference, debtor: SwissAddress? = nil,
                         creditor: SwissAddress = SwissQRBuilderTests.creditor, message: String = "") throws -> QRBillPayload {
        let iban: String
        if case .qr = reference { iban = SwissQRBuilderTests.qrIBAN } else { iban = SwissQRBuilderTests.iban }
        return try SwissQRBuilder.payload(iban: iban, creditor: creditor, amount: 10, debtor: debtor,
                                          reference: reference, message: message).get()
    }

    private func height(_ lines: [QRBillLine], _ style: QRBillStyle) -> CGFloat {
        lines.reduce(0) { $0 + $1.height(in: style) }
    }

    @Test("the receipt never shows the additional information, the payment part does")
    func additionalInformation() throws {
        let bill = try payload(message: "Rechnung RE-2026-015")
        let receipt = QRBillText.informationLines(payload: bill, l10n: l10n, style: .receipt)
        let paymentPart = QRBillText.informationLines(payload: bill, l10n: l10n, style: .paymentPart)
        #expect(!receipt.contains(.heading(l10n.additionalInformation)))
        #expect(paymentPart.contains(.heading(l10n.additionalInformation)))
        #expect(paymentPart.contains(.value("Rechnung RE-2026-015")))
    }

    @Test("headings appear only for values the code contains, in the prescribed order")
    func headingsAndOrder() throws {
        let plain = QRBillText.informationLines(payload: try payload(), l10n: l10n, style: .paymentPart)
        #expect(!plain.contains(.heading(l10n.reference)))
        #expect(!plain.contains(.heading(l10n.additionalInformation)))

        let full = QRBillText.informationLines(
            payload: try payload(reference: .qr("210000000003139471430009017"), debtor: SwissQRBuilderTests.debtor,
                                 message: "Order"),
            l10n: l10n, style: .paymentPart
        )
        let headings = full.compactMap { line -> String? in
            if case .heading(let text) = line { return text }
            return nil
        }
        #expect(headings == [l10n.accountPayableTo, l10n.reference, l10n.additionalInformation, l10n.payableBy])
        #expect(full.prefix(6) == [.heading(l10n.accountPayableTo), .value("CH44 3199 9123 0008 8901 2"),
                                   .value("Max Muster & Söhne"), .value("Musterstrasse 123"), .value("8000 Seldwyla"), .gap])
    }

    @Test("without a debtor the heading changes and a field is left to fill in")
    func debtorField() throws {
        for style in QRBillStyle.allCases {
            let lines = QRBillText.informationLines(payload: try payload(), l10n: l10n, style: style)
            #expect(Array(lines.suffix(2)) == [.heading(l10n.payableByNameAddress), .debtorField])
            #expect(!lines.contains(.heading(l10n.payableBy)))
        }
    }

    @Test("a crowded receipt leaves out the creditor's street first (IG 3.6.2)")
    func crowdedReceipt() throws {
        var creditor = SwissQRBuilderTests.creditor
        creditor.name = "Max Muster & Söhne Kunstschmiede und Metallbau GmbH"
        let bill = try payload(reference: .qr("210000000003139471430009017"), creditor: creditor)

        let receipt = QRBillText.informationLines(payload: bill, l10n: l10n, style: .receipt)
        #expect(!receipt.contains(.value("Musterstrasse 123")))
        #expect(receipt.contains(.value("8000 Seldwyla")))
        #expect(height(receipt, .receipt) <= QRBillStyle.receipt.informationFrame.height)

        let paymentPart = QRBillText.informationLines(payload: bill, l10n: l10n, style: .paymentPart)
        #expect(paymentPart.contains(.value("Musterstrasse 123")), "the payment part has room for it")
    }

    @Test("the longest values the code allows still fit both sections", arguments: QRBillStyle.allCases)
    func longestValuesFit(style: QRBillStyle) throws {
        let longest = SwissAddress(name: String(repeating: "Wolfeschlegelsteinhausen ", count: 3).prefix(70).description,
                                   street: String(repeating: "Bergstrasse ", count: 6).prefix(70).description,
                                   buildingNumber: "1234567890123456", postalCode: "1234567890123456",
                                   town: String(repeating: "Rapperswil-Jona ", count: 3).prefix(35).description)
        let bill = try payload(reference: .qr("210000000003139471430009017"), debtor: longest, creditor: longest,
                               message: String(repeating: "Rechnung RE-2026-015 vom 20.11.2026 ", count: 4))
        let lines = QRBillText.informationLines(payload: bill, l10n: l10n, style: style)
        #expect(height(lines, style) <= style.informationFrame.height)
        for case .value(let text) in lines {
            #expect(QRBillText.width(of: text, size: style.valueSize) <= style.informationFrame.width)
        }
    }

    @Test("text wraps at spaces, breaks words wider than a line and marks a cut with an ellipsis")
    func wrapping() {
        let size: CGFloat = 10
        let width = QRBillText.width(of: "alpha beta", size: size) + 4
        #expect(QRBillText.wrap("alpha beta gamma", size: size, width: width, maxLines: 3) == ["alpha beta", "gamma"])

        let cut = QRBillText.wrap("alpha beta gamma delta", size: size, width: width, maxLines: 1)
        #expect(cut.count == 1)
        #expect(cut[0].hasSuffix("…"))
        #expect(QRBillText.width(of: cut[0], size: size) <= width)

        let long = QRBillText.wrap(String(repeating: "x", count: 60), size: size, width: 60, maxLines: 10)
        #expect(long.count > 1)
        #expect(long.joined() == String(repeating: "x", count: 60))
        #expect(QRBillText.wrap("", size: size, width: 60, maxLines: 2).isEmpty)
    }
}

@Suite("Invoice languages")
struct InvoiceL10nTests {

    /// IG v2.4 Annex C, table 23.
    @Test("the QR-bill headings are the official ones", arguments: [
        (InvoiceL10n.Language.de, ["Zahlteil", "Empfangsschein", "Konto / Zahlbar an", "Referenz",
                                   "Zusätzliche Informationen", "Zahlbar durch", "Zahlbar durch (Name/Adresse)",
                                   "Währung", "Betrag", "Annahmestelle", "Vor der Einzahlung abzutrennen"]),
        (.fr, ["Section paiement", "Récépissé", "Compte / Payable à", "Référence", "Informations supplémentaires",
               "Payable par", "Payable par (nom/adresse)", "Monnaie", "Montant", "Point de dépôt",
               "A détacher avant le versement"]),
        (.it, ["Sezione pagamento", "Ricevuta", "Conto / Pagabile a", "Riferimento", "Informazioni supplementari",
               "Pagabile da", "Pagabile da (nome/indirizzo)", "Valuta", "Importo", "Punto di accettazione",
               "Da staccare prima del versamento"]),
        (.en, ["Payment part", "Receipt", "Account / Payable to", "Reference", "Additional information",
               "Payable by", "Payable by (name/address)", "Currency", "Amount", "Acceptance point",
               "Separate before paying in"]),
    ])
    func officialHeadings(language: InvoiceL10n.Language, headings: [String]) {
        let l10n = InvoiceL10n(language)
        #expect([l10n.paymentPart, l10n.receipt, l10n.accountPayableTo, l10n.reference, l10n.additionalInformation,
                 l10n.payableBy, l10n.payableByNameAddress, l10n.currency, l10n.amount, l10n.acceptancePoint,
                 l10n.separateBeforePayingIn] == headings)
    }

    @Test("an unknown or missing language code falls back to German, like every 1.x invoice")
    func fallback() {
        #expect(InvoiceL10n(code: "frk").language == .de)
        #expect(InvoiceL10n(code: "").language == .de)
        #expect(InvoiceL10n(code: "it").language == .it)
    }

    @Test("payment terms read naturally for no, one and several days")
    func paymentTerms() {
        let due = FiscalCalendar.calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12))!
        let de = InvoiceL10n(.de)
        #expect(de.paymentTerms(days: 30, dueDate: due) == "Zahlbar innert 30 Tagen, bis zum 22.12.2026.")
        #expect(de.paymentTerms(days: 1, dueDate: due) == "Zahlbar innert 1 Tag, bis zum 22.12.2026.")
        #expect(de.paymentTerms(days: 0, dueDate: due) == "Zahlbar sofort.")
        #expect(InvoiceL10n(.en).termDays(30) == "30 days")
        #expect(InvoiceL10n(.fr).title(number: " RE-1 ") == "Facture RE-1")
        #expect(InvoiceL10n(.it).title(number: "") == "Fattura")
    }
}
