//
//  PlatformUI.swift
//  MangoAccounting
//
//  Created by Luc Lafrenaye on 14.08.2025.
//

import SwiftUI
import CoreGraphics
import CoreImage

#if os(iOS)
import UIKit
public typealias XImage = UIImage
#else
import AppKit
public typealias XImage = NSImage
#endif

// MARK: - Cross-platform QR image from CIImage
func cgImage(from ciImage: CIImage) -> CGImage? {
    let ctx = CIContext()
    return ctx.createCGImage(ciImage, from: ciImage.extent)
}

func platformImage(from cg: CGImage) -> XImage {
    #if os(iOS)
    return UIImage(cgImage: cg)
    #else
    return NSImage(cgImage: cg, size: .zero)
    #endif
}

extension Image {
    init(xImage: XImage) {
        #if os(iOS)
        self.init(uiImage: xImage)
        #else
        self.init(nsImage: xImage)
        #endif
    }
}
