// ReceiptFile.swift

import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// A receipt (Beleg) as stored on a transaction: the file's bytes, whether it is
/// an image or a PDF, and its file name.
struct ReceiptFile: Equatable {

    /// Value stored in `TransactionItem.billType`.
    enum Kind: String { case image, pdf }

    enum ImportError: Error, Equatable {
        case unreadable
        case unsupportedType
    }

    let data: Data
    let kind: Kind
    let filename: String

    /// Content types the editor accepts from Finder, drag and drop, and Photos.
    static let importableTypes: [UTType] = [.pdf, .image]

    /// Validates `data` as a receipt called `filename`.
    ///
    /// The type is decided by the bytes first (a PDF starts with "%PDF"), then by
    /// the extension, and the content must actually open as a PDF or an image —
    /// a renamed text file is refused instead of stored as an unreadable receipt.
    static func make(data: Data, filename: String) -> Result<ReceiptFile, ImportError> {
        guard !data.isEmpty else { return .failure(.unreadable) }

        let isPDF = data.starts(with: Array("%PDF".utf8))
            || UTType(filenameExtension: (filename as NSString).pathExtension)?.conforms(to: .pdf) == true
        if isPDF {
            guard PDFDocument(data: data) != nil else { return .failure(.unreadable) }
            return .success(ReceiptFile(data: data, kind: .pdf, filename: filename))
        }

        let extensionType = UTType(filenameExtension: (filename as NSString).pathExtension)
        if XImage(data: data) != nil, extensionType?.conforms(to: .image) ?? true {
            return .success(ReceiptFile(data: data, kind: .image, filename: filename))
        }
        return .failure(extensionType?.conforms(to: .image) == true ? .unreadable : .unsupportedType)
    }

    /// Reads and validates a file the user picked or dropped.
    static func load(from url: URL) -> Result<ReceiptFile, ImportError> {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return .failure(.unreadable) }
        return make(data: data, filename: url.lastPathComponent)
    }

    /// The content type to export the receipt as.
    var contentType: UTType {
        switch kind {
        case .pdf: return .pdf
        case .image:
            return UTType(filenameExtension: (filename as NSString).pathExtension) ?? .image
        }
    }
}

extension TransactionItem {

    /// The stored receipt, if there is one.
    var receipt: ReceiptFile? {
        guard let data = billImage, !data.isEmpty else { return nil }
        // Rows saved before `billType` existed hold only an image.
        let kind = billType.flatMap(ReceiptFile.Kind.init(rawValue:)) ?? .image
        let fallbackName = kind == .pdf ? "Receipt.pdf" : "Receipt.jpg"
        return ReceiptFile(data: data, kind: kind, filename: billFilename ?? fallbackName)
    }

    var hasReceipt: Bool {
        if let data = billImage { return !data.isEmpty }
        return false
    }

    /// Whether the entry is backed by a voucher: a receipt, or the archived
    /// invoice it settles (the invoice is that entry's voucher).
    var hasVoucher: Bool {
        hasReceipt || !(linkedInvoiceNumber ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    }
}

/// Wrapper so SwiftUI's `fileExporter` can write a receipt to a chosen location.
struct ReceiptDocument: FileDocument {
    static var readableContentTypes: [UTType] { ReceiptFile.importableTypes }

    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// A receipt shown inline: the image scaled to fit, or the PDF's pages.
struct ReceiptPreview: View {
    let file: ReceiptFile
    /// Height of the PDF viewer and the largest height of an image. `nil` is
    /// the large preview of the detail pane: an image fits the width of its
    /// card with no height cap, and a PDF is at least `largePDFHeight` high.
    var maxHeight: CGFloat? = 200

    /// Height of a PDF in the large preview, as in version 1.2.
    static let largePDFHeight: CGFloat = 500

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(verbatim: file.filename).lineLimit(1).truncationMode(.middle)
            } icon: {
                Image(systemName: file.kind == .pdf ? "doc.richtext" : "photo")
            }
            .font(.callout)
            .foregroundStyle(AppTheme.textSecondary)

            switch file.kind {
            case .pdf:
                PDFKitView(data: file.data)
                    .frame(minHeight: maxHeight ?? Self.largePDFHeight,
                           idealHeight: maxHeight ?? Self.largePDFHeight,
                           maxHeight: maxHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(AppTheme.separator))
            case .image:
                if let image = XImage(data: file.data) {
                    Image(xImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: maxHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    Label("The image could not be shown.", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
