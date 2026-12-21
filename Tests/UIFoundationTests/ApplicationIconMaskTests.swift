#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundationToolbox

@Suite("Application icon mask")
struct ApplicationIconMaskTests {
    @Test("a square icon comes back with its corners cut and its middle and edge midpoints intact")
    func cutsTheCornersAndKeepsTheMiddle() throws {
        let masked = opaqueImage(width: 120, height: 120).box.applyingApplicationIconMask()
        let alpha = try alphaChannel(of: masked)

        #expect(alpha.value(x: 0, y: 0) == 0)
        #expect(alpha.value(x: alpha.width - 1, y: 0) == 0)
        #expect(alpha.value(x: 0, y: alpha.height - 1) == 0)
        #expect(alpha.value(x: alpha.width - 1, y: alpha.height - 1) == 0)

        #expect(alpha.value(x: alpha.width / 2, y: alpha.height / 2) == 255)
        #expect(alpha.value(x: alpha.width / 2, y: 0) == 255)
        #expect(alpha.value(x: 0, y: alpha.height / 2) == 255)
    }

    @Test("the mask removes a meaningful amount rather than silently doing nothing")
    func removesAMeaningfulAmount() throws {
        let alpha = try alphaChannel(of: opaqueImage(width: 120, height: 120).box.applyingApplicationIconMask())
        let transparent = alpha.values.count { $0 == 0 }
        let opaque = alpha.values.count { $0 == 255 }

        #expect(transparent > 0)
        #expect(Double(transparent) / Double(alpha.values.count) > 0.01)
        #expect(Double(opaque) / Double(alpha.values.count) > 0.85)
    }

    @Test("a non-square image is returned untouched")
    func nonSquareImageIsUntouched() throws {
        let original = opaqueImage(width: 120, height: 60)
        let result = original.box.applyingApplicationIconMask()
        let alpha = try alphaChannel(of: result)
        #expect(alpha.values.allSatisfy { $0 == 255 })
    }

    @Test("the point size survives the mask")
    func pointSizeIsPreserved() {
        let original = opaqueImage(width: 120, height: 120)
        original.size = NSSize(width: 60, height: 60)
        let masked = original.box.applyingApplicationIconMask()
        #expect(masked.size == NSSize(width: 60, height: 60))
    }
}

private func opaqueImage(width: Int, height: Int) -> NSImage {
    let image = NSImage(size: NSSize(width: width, height: height))
    image.lockFocus()
    NSColor.red.setFill()
    NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()
    image.unlockFocus()
    return image
}

private struct AlphaChannel {
    let width: Int
    let height: Int
    let values: [UInt8]

    func value(x: Int, y: Int) -> UInt8 {
        values[y * width + x]
    }
}

private func alphaChannel(of image: NSImage) throws -> AlphaChannel {
    let cgImage = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let width = cgImage.width
    let height = cgImage.height
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let context = try #require(
        CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    )
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
    return AlphaChannel(
        width: width,
        height: height,
        values: stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
    )
}

#endif
