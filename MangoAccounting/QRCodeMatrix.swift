// QRCodeMatrix.swift
//
// The modules of a QR code, so it can be drawn as vector rectangles: crisp in
// a PDF at any zoom, where a scaled bitmap blurs or shows uneven modules.
//
// Core Image's QR generator does the encoding (it chooses the smallest version
// for the data); its output — one pixel per module plus a one-module border —
// is read back into a matrix of booleans.

import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

struct QRCodeMatrix: Hashable {

    /// Modules per side, without the quiet zone.
    let size: Int
    /// Row-major, top row first; true for a dark module.
    private let modules: [Bool]

    init?(size: Int, modules: [Bool]) {
        guard size > 0, modules.count == size * size else { return nil }
        self.size = size
        self.modules = modules
    }

    /// Encodes `text` as UTF-8. Correction level "M" is what the Swiss QR Code
    /// requires (SIX IG 6.1). Nil if the generator produces nothing usable.
    init?(text: String, correctionLevel: String = "M") {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = correctionLevel
        guard let image = filter.outputImage,
              let cgImage = Self.context.createCGImage(image, from: image.extent.integral)
        else { return nil }

        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let bitmap = CGContext(
                data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            bitmap.interpolationQuality = .none
            // A bitmap context stores the top row first.
            bitmap.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        // The symbol is the bounding box of the dark pixels: the three finder
        // patterns reach its top, left, right and bottom edges.
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where pixels[y * width + x] < 128 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        let side = maxX - minX + 1
        guard maxX >= 0, side == maxY - minY + 1 else { return nil }

        var modules: [Bool] = []
        modules.reserveCapacity(side * side)
        for y in minY...maxY {
            for x in minX...maxX {
                modules.append(pixels[y * width + x] < 128)
            }
        }
        self.init(size: side, modules: modules)
    }

    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    subscript(row: Int, column: Int) -> Bool {
        modules[row * size + column]
    }

    /// The dark modules as one path filling `rect`. Adjacent dark modules in a
    /// row form one rectangle, so no hairline seams appear between them.
    func path(in rect: CGRect) -> Path {
        let module = min(rect.width, rect.height) / CGFloat(size)
        var path = Path()
        for row in 0..<size {
            var column = 0
            while column < size {
                guard self[row, column] else { column += 1; continue }
                let start = column
                while column < size && self[row, column] { column += 1 }
                path.addRect(CGRect(
                    x: rect.minX + CGFloat(start) * module,
                    y: rect.minY + CGFloat(row) * module,
                    width: CGFloat(column - start) * module,
                    height: module
                ))
            }
        }
        return path
    }
}

/// A QR code drawn as filled vector rectangles.
struct QRCodeShape: Shape {
    let matrix: QRCodeMatrix

    func path(in rect: CGRect) -> Path {
        matrix.path(in: rect)
    }
}
