#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundation

@Suite("Device glyph")
struct DeviceGlyphTests {
    @Test("the glyph is square regardless of the device symbol proportions")
    func glyphIsSquare() throws {
        for modelIdentifier in ["iPhone16,2", "iPad13,1", "Mac14,14"] {
            let glyph = try #require(image(forModelIdentifier: modelIdentifier))
            #expect(glyph.size.width == glyph.size.height, "\(modelIdentifier) came back \(glyph.size)")
        }
    }

    @Test("symbolImage preserves the natural symbol proportions while image squares it")
    func symbolImageKeepsItsProportions() throws {
        let symbol = try #require(DeviceGlyph.symbolImage(forModelIdentifier: "Mac14,14", operatingSystemVersion: "macOS 27.0.0", isSimulator: false))
        let glyph = try #require(image(forModelIdentifier: "Mac14,14", operatingSystemVersion: "macOS 27.0.0"))
        #expect(symbol.size.width > symbol.size.height)
        #expect(glyph.size.width == symbol.size.width)
        #expect(glyph.size.height == symbol.size.width)
    }

    @Test("a model recognised by macOS wins over the operating system platform")
    func declaredModelWinsOverPlatform() throws {
        let macStudio = try #require(image(forModelIdentifier: "Mac14,14", operatingSystemVersion: "iOS 26.5.0"))
        let iPhone = try #require(image(forModelIdentifier: unknownIOSModelIdentifier))
        #expect(pixels(of: macStudio) != pixels(of: iPhone))
        #expect(!hasLitScreen(macStudio))
    }

    @Test("a physical iPhone board identifier resolves without the operating system platform")
    func boardIdentifierResolvesWithoutThePlatform() {
        #expect(image(forModelIdentifier: "D74AP", operatingSystemVersion: "") != nil)
    }

    @Test("an unrecognised iOS model falls back to an iPhone glyph")
    func unrecognisedIOSModelFallsBackToAnIPhone() throws {
        let fallback = try #require(image(forModelIdentifier: unknownIOSModelIdentifier))
        let realIPhone = try #require(image(forModelIdentifier: "iPhone16,2"))
        #expect(pixels(of: fallback) == pixels(of: realIPhone))
    }

    @Test("an unrecognised macOS model returns nil")
    func unrecognisedMacModelReportsTheMiss() {
        #expect(image(forModelIdentifier: "VirtualMac2,1", operatingSystemVersion: "macOS 27.0.0") == nil)
    }

    @Test("an unrecognised model on an unmapped platform returns nil")
    func unrecognisedModelOnUnmappedPlatformReportsTheMiss() {
        #expect(image(forModelIdentifier: "Unknown", operatingSystemVersion: "Unknown 1.0.0") == nil)
        #expect(image(forModelIdentifier: "Unknown", operatingSystemVersion: "") == nil)
    }

    @Test("hardware gets a lit screen while a simulator is drawn in one colour")
    func simulatorIsDrawnInOneColour() throws {
        let hardware = try #require(image(forModelIdentifier: "iPhone16,2"))
        let simulator = try #require(image(forModelIdentifier: "iPhone16,2", isSimulator: true))
        #expect(hasLitScreen(hardware))
        #expect(!hasLitScreen(simulator))
    }

    @Test("the body is drawn in a neutral colour rather than tinted in both light and dark appearances")
    func bodyIsNeutral() throws {
        let lightAppearance = try #require(NSAppearance(named: .aqua))
        let darkAppearance = try #require(NSAppearance(named: .darkAqua))

        let lightGlyph = try #require(image(forModelIdentifier: "iPhone16,2", appearance: lightAppearance))
        #expect(hasNeutralBody(lightGlyph, appearance: lightAppearance), "expected a neutral body in light appearance")

        let darkGlyph = try #require(image(forModelIdentifier: "iPhone16,2", appearance: darkAppearance))
        #expect(hasNeutralBody(darkGlyph, appearance: darkAppearance), "every opaque pixel is tinted, so the first palette colour is a blue")
    }

    @Test("the screen is shaded with a gradient on macOS 26+")
    func screenIsShaded() throws {
        guard #available(macOS 26.0, *) else { return }
        let glyph = try #require(image(forModelIdentifier: "iPhone16,2"))
        let upper = try #require(screenSample(of: glyph, atFractionDown: 0.32))
        let lower = try #require(screenSample(of: glyph, atFractionDown: 0.70))
        #expect(upper != lower, "the screen is one flat colour: \(upper)")
    }
}

private let unknownIOSModelIdentifier = "VirtualiPhone1,1"

private func image(
    forModelIdentifier modelIdentifier: String,
    operatingSystemVersion: String = "iOS 26.5.0",
    isSimulator: Bool = false,
    appearance: NSAppearance? = NSAppearance(named: .darkAqua)
) -> NSImage? {
    var result: NSImage?
    if let appearance {
        appearance.performAsCurrentDrawingAppearance {
            result = DeviceGlyph.image(
                forModelIdentifier: modelIdentifier,
                operatingSystemVersion: operatingSystemVersion,
                isSimulator: isSimulator
            )
        }
    } else {
        result = DeviceGlyph.image(
            forModelIdentifier: modelIdentifier,
            operatingSystemVersion: operatingSystemVersion,
            isSimulator: isSimulator
        )
    }
    return result
}

private func hasLitScreen(_ image: NSImage) -> Bool {
    let samples = pixels(of: image, side: 48)
    return stride(from: 0, to: samples.count, by: 4).contains { offset in
        isLitScreen(samples[offset ..< offset + 4])
    }
}

private func screenSample(of image: NSImage, atFractionDown fractionDown: Double, side: Int = 64) -> [UInt8]? {
    let samples = pixels(of: image, side: side)
    let offset = (Int(Double(side) * fractionDown) * side + side / 2) * 4
    let pixel = Array(samples[offset ..< offset + 4])
    return isLitScreen(pixel) ? pixel : nil
}

private func hasNeutralBody(_ image: NSImage, side: Int = 64, appearance: NSAppearance? = NSAppearance(named: .darkAqua)) -> Bool {
    let samples = pixels(of: image, side: side, appearance: appearance)
    let expectsDarkBody = appearance?.bestMatch(from: [.aqua, .darkAqua]) == .aqua
    return stride(from: 0, to: samples.count, by: 4).contains { offset in
        let red = Int(samples[offset])
        let green = Int(samples[offset + 1])
        let blue = Int(samples[offset + 2])
        let alpha = Int(samples[offset + 3])
        guard alpha > 200 && abs(red - green) <= 8 && abs(green - blue) <= 8 else { return false }
        return expectsDarkBody ? red < 100 : red > 150
    }
}

private func isLitScreen(_ pixel: some Collection<UInt8>) -> Bool {
    let channels = Array(pixel)
    let red = Int(channels[0])
    let green = Int(channels[1])
    let blue = Int(channels[2])
    let alpha = Int(channels[3])
    return alpha > 200 && blue > 150 && blue > red + 60 && blue > green + 40
}

private func pixels(of image: NSImage, side: Int = 48, appearance: NSAppearance? = NSAppearance(named: .darkAqua)) -> [UInt8] {
    var buffer = [UInt8](repeating: 0, count: side * side * 4)
    guard let context = CGContext(
        data: &buffer,
        width: side,
        height: side,
        bitsPerComponent: 8,
        bytesPerRow: side * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return buffer }
    let graphicsContext = NSGraphicsContext(cgContext: context, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphicsContext
    if let appearance {
        appearance.performAsCurrentDrawingAppearance {
            image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        }
    } else {
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
    }
    NSGraphicsContext.restoreGraphicsState()
    return buffer
}

#endif
