//
//  PDFKitView.swift
//  MangoAccounting
//
//  Created by Luc Lafrenaye on 14.08.2025.
//

import SwiftUI
import PDFKit

#if os(iOS)
typealias PlatformViewRepresentable = UIViewRepresentable
#else
typealias PlatformViewRepresentable = NSViewRepresentable
#endif

/// Builds a `PDFDocument` from PDF data once and returns that same document
/// for as long as the data stays the same.
///
/// SwiftUI calls `updateNSView` on every update of the screen around the view
/// (a selection, a typed letter). Building a new document each time re-parses
/// the PDF and makes the viewer jump back to the top of the first page.
struct PDFDocumentCache {
    private var data: Data?
    private var document: PDFDocument?

    /// The document for `newData`: the one built before when the data is
    /// unchanged, else a new one. Nil when the data is not a readable PDF.
    mutating func document(for newData: Data) -> PDFDocument? {
        if let document, data == newData { return document }
        data = newData
        document = PDFDocument(data: newData)
        return document
    }
}

struct PDFKitView: PlatformViewRepresentable {
    let data: Data

    /// Keeps the cache between updates.
    final class Coordinator {
        var cache = PDFDocumentCache()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Shows the document of `data`; leaves the view alone when the data is unchanged.
    private func refresh(_ pdfView: PDFView, coordinator: Coordinator) {
        let document = coordinator.cache.document(for: data)
        if pdfView.document !== document { pdfView.document = document }
    }

    #if os(iOS)
    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        refresh(pdfView, coordinator: context.coordinator)
        return pdfView
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        refresh(uiView, coordinator: context.coordinator)
    }
    #else
    func makeNSView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        refresh(pdfView, coordinator: context.coordinator)
        return pdfView
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        refresh(nsView, coordinator: context.coordinator)
    }
    #endif
}
