// QRBillView.swift
//
// The QR-bill slip at the foot of an invoice: receipt (62 mm) and payment part
// (148 mm), 210 × 105 mm together.
//
// Intended to follow the SIX Swiss Implementation Guidelines for the QR-bill
// v2.4 (chapter 3 "Layout rules", chapter 6 for the code itself) and the SIX
// Style Guide QR-bill v1.1 (valid from 1 January 2026), which gives what the
// guidelines leave open: the section grid (page 6), the blank fields (pages 7
// and 23) and the type sizes with their line spacing (page 15). Helvetica in
// black, no italics. Every printed value comes from the same `QRBillPayload`
// as the QR code, so the two cannot disagree.

import CoreText
import SwiftUI

/// Points per millimetre: PDF units are 1/72 inch.
let pointsPerMillimetre: CGFloat = 72 / 25.4

private func mm(_ millimetres: CGFloat) -> CGFloat { millimetres * pointsPerMillimetre }

// MARK: - Geometry and type

/// Sizes of the receipt and the payment part, in points.
enum QRBillStyle: CaseIterable {
    case receipt, paymentPart

    /// Headings 6 pt (receipt) or 8 pt (payment part), bold (IG 3.4).
    var headingSize: CGFloat { self == .receipt ? 6 : 8 }
    /// Values 8 pt or 10 pt (IG 3.4).
    var valueSize: CGFloat { self == .receipt ? 8 : 10 }
    /// Line spacing of the information section: 9 pt or 11 pt, with a blank
    /// line between blocks (style guide p. 15).
    var linePitch: CGFloat { self == .receipt ? 9 : 11 }
    /// Line spacing of the amount line: 11 pt or 13 pt (style guide p. 15).
    var amountPitch: CGFloat { self == .receipt ? 11 : 13 }

    /// Left edge of the part on the slip.
    var partOrigin: CGFloat { self == .receipt ? 0 : QRBillView.receiptWidth }

    /// Information section: below the title on the receipt, beside the QR
    /// code on the payment part (style guide p. 6).
    var informationFrame: CGRect {
        switch self {
        case .receipt: return CGRect(x: mm(5), y: mm(12), width: mm(52), height: mm(56))
        case .paymentPart: return CGRect(x: mm(56), y: mm(5), width: mm(87), height: mm(85))
        }
    }

    /// Amount section, 68 mm from the top in both parts; 52 mm wide on the
    /// receipt, 51 mm (under the QR code up to the information section) on the
    /// payment part.
    var amountFrame: CGRect {
        switch self {
        case .receipt: return CGRect(x: mm(5), y: mm(68), width: mm(52), height: mm(14))
        case .paymentPart: return CGRect(x: mm(5), y: mm(68), width: mm(51), height: mm(22))
        }
    }

    /// The field for a handwritten debtor: 52 × 20 mm or 65 × 25 mm (IG 3.5.4,
    /// 3.6.2).
    var debtorFieldSize: CGSize {
        self == .receipt ? CGSize(width: mm(52), height: mm(20)) : CGSize(width: mm(65), height: mm(25))
    }

    /// Space between the heading "Payable by (name/address)" and its field.
    var debtorFieldGap: CGFloat { 4 }

    /// The field for a handwritten amount: 30 × 10 mm or 40 × 15 mm (IG 3.5.3,
    /// 3.6.3), right-aligned in the amount section. On the receipt its top is
    /// level with the headings, on the payment part with the currency value
    /// (style guide pp. 7 and 23).
    var amountFieldFrame: CGRect {
        let section = amountFrame
        switch self {
        case .receipt:
            let size = CGSize(width: mm(30), height: mm(10))
            return CGRect(x: section.width - size.width, y: linePitch - headingSize,
                          width: size.width, height: size.height)
        case .paymentPart:
            let size = CGSize(width: mm(40), height: mm(15))
            return CGRect(x: section.width - size.width, y: linePitch + amountPitch - valueSize,
                          width: size.width, height: size.height)
        }
    }

    /// Where "Amount" and the amount start in the amount section: 22 mm in
    /// from the currency (style guide p. 15); when the amount is written by
    /// hand and its field takes the space, 13 mm on the receipt and 15 mm on
    /// the payment part (style guide p. 23), clear of the longest currency
    /// heading ("Currency").
    func amountColumn(hasAmount: Bool) -> CGFloat {
        if hasAmount { return mm(22) }
        return self == .receipt ? mm(13) : mm(15)
    }
}

enum QRBillFont {
    static func helvetica(_ size: CGFloat, bold: Bool = false) -> Font {
        .custom(bold ? "Helvetica-Bold" : "Helvetica", fixedSize: size)
    }

    /// "Zahlteil", "Empfangsschein": 11 pt bold.
    static let titleSize: CGFloat = 11
    static let title = helvetica(titleSize, bold: true)
}

// MARK: - Text of the information sections

/// One line of an information section, on the section's line grid.
enum QRBillLine: Hashable {
    case heading(String)
    case value(String)
    /// The blank line between two blocks.
    case gap
    /// The corner-marked field for a handwritten name and address.
    case debtorField

    func height(in style: QRBillStyle) -> CGFloat {
        switch self {
        case .heading, .value, .gap: return style.linePitch
        case .debtorField: return style.debtorFieldGap + style.debtorFieldSize.height
        }
    }
}

enum QRBillText {

    /// The creditor's or debtor's name may take two lines (IG 3.5.4).
    static let nameLineLimit = 2
    /// "Additional information" holds at most 140 characters (IG 3.5.4).
    static let messageLineLimit = 4

    /// The lines of an information section, in the order IG 3.5.4 (payment
    /// part) and 3.6.2 (receipt) prescribe: account and creditor, reference
    /// (only if there is one), additional information (payment part only, if
    /// any), and the debtor or a field for it.
    ///
    /// Lines that do not fit the section are given up in the order the
    /// guidelines allow for the receipt: first the street of the creditor,
    /// then that of the debtor (IG 3.6.2), then a second name line; on the
    /// payment part only the message is shortened. A shortened text ends in
    /// an ellipsis (IG 3.5.4).
    static func informationLines(payload: QRBillPayload, l10n: InvoiceL10n, style: QRBillStyle) -> [QRBillLine] {
        let capacity = style.informationFrame.height + 0.01
        var nameLimit = nameLineLimit
        var messageLimit = messageLineLimit
        var creditorStreet = true
        var debtorStreet = true

        func build() -> [QRBillLine] {
            lines(payload: payload, l10n: l10n, style: style, nameLimit: nameLimit,
                  messageLimit: messageLimit, creditorStreet: creditorStreet, debtorStreet: debtorStreet)
        }
        func fits(_ lines: [QRBillLine]) -> Bool {
            lines.reduce(0) { $0 + $1.height(in: style) } <= capacity
        }

        var result = build()
        if fits(result) { return result }
        if style == .paymentPart {
            while messageLimit > 1 {
                messageLimit -= 1
                result = build()
                if fits(result) { return result }
            }
            nameLimit = 1
            return build()
        }
        creditorStreet = false
        result = build()
        if fits(result) { return result }
        debtorStreet = false
        result = build()
        if fits(result) { return result }
        nameLimit = 1
        return build()
    }

    private static func lines(
        payload: QRBillPayload, l10n: InvoiceL10n, style: QRBillStyle,
        nameLimit: Int, messageLimit: Int, creditorStreet: Bool, debtorStreet: Bool
    ) -> [QRBillLine] {
        let width = style.informationFrame.width
        func values(_ text: String, limit: Int) -> [QRBillLine] {
            wrap(text, size: style.valueSize, width: width, maxLines: limit).map(QRBillLine.value)
        }
        func address(_ address: SwissAddress, includesStreet: Bool) -> [QRBillLine] {
            var lines = values(address.name, limit: nameLimit)
            if includesStreet, !address.streetLine.isEmpty { lines += values(address.streetLine, limit: 1) }
            if !address.postalLine.isEmpty { lines += values(address.postalLine, limit: 1) }
            return lines
        }

        var lines: [QRBillLine] = [.heading(l10n.accountPayableTo), .value(payload.formattedIBAN)]
        lines += address(payload.creditor, includesStreet: creditorStreet)

        if let reference = payload.formattedReference {
            lines += [.gap, .heading(l10n.reference), .value(reference)]
        }
        // The receipt never shows the additional information (IG 3.6).
        if style == .paymentPart, !payload.message.isEmpty {
            lines += [.gap, .heading(l10n.additionalInformation)]
            lines += values(payload.message, limit: messageLimit)
        }
        if let debtor = payload.debtor {
            lines += [.gap, .heading(l10n.payableBy)]
            lines += address(debtor, includesStreet: debtorStreet)
        } else {
            lines += [.gap, .heading(l10n.payableByNameAddress), .debtorField]
        }
        return lines
    }

    // MARK: Measuring

    /// Room left at the end of every line, so a rounding difference between
    /// this measurement and the drawing can never push a line past its section.
    private static let safetyMargin: CGFloat = 2

    /// Typographic width of `text` in Helvetica.
    static func width(of text: String, size: CGFloat, bold: Bool = false) -> CGFloat {
        let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
        let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    /// `text` broken into at most `maxLines` lines no wider than `width`:
    /// at spaces where possible, inside a word that is wider than a line. When
    /// the text needs more lines, the last one ends in "…".
    static func wrap(_ text: String, size: CGFloat, width: CGFloat, maxLines: Int, bold: Bool = false) -> [String] {
        let room = width - safetyMargin
        let words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard !words.isEmpty, maxLines > 0 else { return [] }

        var lines: [String] = []
        var current = ""
        for word in words {
            let candidate = current.isEmpty ? word : current + " " + word
            if self.width(of: candidate, size: size, bold: bold) <= room {
                current = candidate
                continue
            }
            if !current.isEmpty { lines.append(current) }
            current = word
            // A word wider than a line is broken where it reaches the edge.
            while self.width(of: current, size: size, bold: bold) > room, current.count > 1 {
                var head = current
                while self.width(of: head, size: size, bold: bold) > room, head.count > 1 { head.removeLast() }
                lines.append(head)
                current = String(current.dropFirst(head.count))
            }
        }
        if !current.isEmpty { lines.append(current) }

        guard lines.count > maxLines else { return lines }
        var kept = Array(lines.prefix(maxLines))
        var last = kept[maxLines - 1]
        while !last.isEmpty, self.width(of: last + "…", size: size, bold: bold) > room {
            last.removeLast()
        }
        kept[maxLines - 1] = last.trimmingCharacters(in: .whitespaces) + "…"
        return kept
    }
}

// MARK: - Slip

struct QRBillView: View {
    let payload: QRBillPayload
    let l10n: InvoiceL10n
    /// The modules of the payload's QR code; nil only if Core Image fails.
    let matrix: QRCodeMatrix?

    /// 210 × 105 mm.
    static let size = CGSize(width: mm(210), height: mm(105))
    static let receiptWidth = mm(62)
    static let paymentPartWidth = mm(148)

    init(payload: QRBillPayload, l10n: InvoiceL10n, matrix: QRCodeMatrix? = nil) {
        self.payload = payload
        self.l10n = l10n
        self.matrix = matrix ?? QRCodeMatrix(text: payload.text)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.white
            part(.receipt, title: l10n.receipt)
            part(.paymentPart, title: l10n.paymentPart)
            SwissQRCode(matrix: matrix)
                .offset(x: Self.receiptWidth + mm(5), y: mm(17))
            Text(verbatim: l10n.acceptancePoint)
                .font(QRBillFont.helvetica(6, bold: true))
                .lineLimit(1)
                .fixedSize()
                .frame(width: mm(52), height: 8, alignment: .bottomTrailing)
                .offset(x: mm(5), y: mm(82))
            QRBillSeparationLines()
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .foregroundStyle(Color.black)
        .environment(\.colorScheme, .light)
    }

    /// Title, information section and amount section of one part.
    private func part(_ style: QRBillStyle, title: String) -> some View {
        ZStack(alignment: .topLeading) {
            Text(verbatim: title)
                .font(QRBillFont.title)
                .lineLimit(1)
                .fixedSize()
                .offset(x: style.partOrigin + mm(5), y: mm(5))
            QRBillInformation(lines: QRBillText.informationLines(payload: payload, l10n: l10n, style: style),
                              style: style)
                .offset(x: style.partOrigin + style.informationFrame.minX, y: style.informationFrame.minY)
            QRBillAmount(payload: payload, l10n: l10n, style: style)
                .offset(x: style.partOrigin + style.amountFrame.minX, y: style.amountFrame.minY)
        }
    }
}

/// An information section: each line in a box of the line pitch, its text
/// standing on the bottom of the box.
struct QRBillInformation: View {
    let lines: [QRBillLine]
    let style: QRBillStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                switch line {
                case .heading(let text):
                    row(text, size: style.headingSize, bold: true)
                case .value(let text):
                    row(text, size: style.valueSize, bold: false)
                case .gap:
                    Color.clear.frame(height: style.linePitch)
                case .debtorField:
                    QRBillCornerMarks()
                        .stroke(Color.black, lineWidth: 0.75)
                        .frame(width: style.debtorFieldSize.width, height: style.debtorFieldSize.height)
                        .padding(.top, style.debtorFieldGap)
                }
            }
        }
        .frame(width: style.informationFrame.width, alignment: .topLeading)
    }

    private func row(_ text: String, size: CGFloat, bold: Bool) -> some View {
        Text(verbatim: text)
            .font(QRBillFont.helvetica(size, bold: bold))
            .lineLimit(1)
            .fixedSize()
            .frame(width: style.informationFrame.width, height: style.linePitch, alignment: .bottomLeading)
    }
}

/// "Currency" and "Amount" with their values, or the field for an amount
/// written by hand.
struct QRBillAmount: View {
    let payload: QRBillPayload
    let l10n: InvoiceL10n
    let style: QRBillStyle

    var body: some View {
        let column = style.amountColumn(hasAmount: payload.formattedAmount != nil)
        ZStack(alignment: .topLeading) {
            line(l10n.currency, size: style.headingSize, bold: true, pitch: style.linePitch)
            line(l10n.amount, size: style.headingSize, bold: true, pitch: style.linePitch)
                .offset(x: column)
            line(payload.currency, size: style.valueSize, bold: false, pitch: style.amountPitch)
                .offset(y: style.linePitch)
            if let amount = payload.formattedAmount {
                line(amount, size: style.valueSize, bold: false, pitch: style.amountPitch)
                    .offset(x: column, y: style.linePitch)
            } else {
                let field = style.amountFieldFrame
                QRBillCornerMarks()
                    .stroke(Color.black, lineWidth: 0.75)
                    .frame(width: field.width, height: field.height)
                    .offset(x: field.minX, y: field.minY)
            }
        }
        .frame(width: style.amountFrame.width, height: style.amountFrame.height, alignment: .topLeading)
    }

    private func line(_ text: String, size: CGFloat, bold: Bool, pitch: CGFloat) -> some View {
        Text(verbatim: text)
            .font(QRBillFont.helvetica(size, bold: bold))
            .lineLimit(1)
            .fixedSize()
            .frame(height: pitch, alignment: .bottomLeading)
    }
}

// MARK: - Graphics

/// The Swiss QR Code, 46 × 46 mm without its quiet zone (IG 6.4), with the
/// Swiss cross in its centre (IG 6.4.2).
struct SwissQRCode: View {
    let matrix: QRCodeMatrix?

    static let side = mm(46)

    var body: some View {
        ZStack {
            if let matrix {
                QRCodeShape(matrix: matrix).fill(Color.black)
                SwissCross()
            }
        }
        .frame(width: Self.side, height: Self.side)
    }
}

/// The recognition symbol, 7 × 7 mm: a white square holding a black 6 mm
/// square with a white cross (arms 1.17 mm wide, 3.9 mm across).
struct SwissCross: View {
    var body: some View {
        ZStack {
            Rectangle().fill(Color.white).frame(width: mm(7), height: mm(7))
            Rectangle().fill(Color.black).frame(width: mm(6), height: mm(6))
            Rectangle().fill(Color.white).frame(width: mm(1.17), height: mm(3.9))
            Rectangle().fill(Color.white).frame(width: mm(3.9), height: mm(1.17))
        }
    }
}

/// The corners of a field to be filled in by hand: 3 mm arms (style guide p. 7).
struct QRBillCornerMarks: Shape {
    var arm: CGFloat = mm(3)

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + arm))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + arm, y: rect.minY))

        path.move(to: CGPoint(x: rect.maxX - arm, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + arm))

        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - arm))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - arm, y: rect.maxY))

        path.move(to: CGPoint(x: rect.minX + arm, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - arm))
        return path
    }
}

/// The lines along the top of the slip and between receipt and payment part,
/// each with a scissors symbol, as a QR-bill sent as a PDF needs them (IG 3.7).
struct QRBillSeparationLines: View {
    private static let symbolSize: CGFloat = 10

    var body: some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: .zero)
                path.addLine(to: CGPoint(x: QRBillView.size.width, y: 0))
                path.move(to: CGPoint(x: QRBillView.receiptWidth, y: 0))
                path.addLine(to: CGPoint(x: QRBillView.receiptWidth, y: QRBillView.size.height))
            }
            .stroke(Color.black, style: StrokeStyle(lineWidth: 0.5, dash: [3, 2]))

            scissors
                .offset(x: mm(5), y: -Self.symbolSize / 2)
            scissors
                .rotationEffect(.degrees(90))
                .offset(x: QRBillView.receiptWidth - Self.symbolSize / 2, y: mm(8))
        }
        .frame(width: QRBillView.size.width, height: QRBillView.size.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private var scissors: some View {
        Image(systemName: "scissors")
            .font(.system(size: 8))
            .frame(width: Self.symbolSize, height: Self.symbolSize)
            .background(Color.white)
    }
}
