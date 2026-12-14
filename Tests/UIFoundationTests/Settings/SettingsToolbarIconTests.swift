#if Settings && os(macOS)

import AppKit
import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// Toolbar tabs show monochrome glyphs: every icon shape comes out as a template image.
@MainActor
@Suite("Settings toolbar icon")
struct SettingsToolbarIconTests {
    private static let canvas = CGSize(width: SettingsToolbarIcon.canvasSize, height: SettingsToolbarIcon.canvasSize)

    /// Registers an image under `name`, which is how an asset catalog image is found too.
    private static func registerAsset(named name: String) {
        guard NSImage(named: name) == nil else { return }
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.systemGreen.setFill()
            rect.fill()
            return true
        }
        image.setName(name)
    }

    /// The opacity of `image`'s pixel at (`x`, `y`) once drawn into a canvas-sized bitmap, with
    /// the origin at the bottom left.
    private static func alpha(of image: NSImage, x: Int, y: Int) throws -> CGFloat {
        let side = Int(SettingsToolbarIcon.canvasSize)
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: side,
            pixelsHigh: side,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        // NSBitmapImageRep counts rows from the top.
        return try #require(bitmap.colorAt(x: x, y: side - 1 - y)).alphaComponent
    }

    @Test(
        "every icon shape becomes a template image, whatever its tint",
        arguments: [
            SettingsPage.Icon.symbol("gearshape", tint: .blue),
            SettingsPage.Icon.plainSymbol("gearshape"),
            SettingsPage.Icon.plainSymbol("gearshape", tint: .red),
            SettingsPage.Icon.text("β", tint: .orange),
            SettingsPage.Icon.image(Image(systemName: "star.fill")),
        ]
    )
    func everyIconShapeIsATemplate(icon: SettingsPage.Icon) {
        let image = SettingsToolbarIcon.image(for: icon, title: "Page")

        #expect(image.isTemplate)
        #expect(image.size.width > 0)
        #expect(image.accessibilityDescription == "Page")
    }

    @Test("a symbol badge drops its badge and shows the bare symbol")
    func symbolBadgeBecomesTheBareSymbol() throws {
        let bareSymbol = try #require(NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil))

        let image = SettingsToolbarIcon.image(for: .symbol("gearshape", tint: .blue), title: "General")

        #expect(image.size == bareSymbol.size)
    }

    @Test("text and pictures are drawn on the canvas a toolbar gives a bitmap", arguments: [
        SettingsPage.Icon.text("β", tint: nil),
        SettingsPage.Icon.image(Image(systemName: "circle.fill")),
    ])
    func textAndPicturesUseTheBitmapCanvas(icon: SettingsPage.Icon) throws {
        let image = SettingsToolbarIcon.image(for: icon, title: "Page")

        #expect(image.size == Self.canvas)
        // Drawn inside the centred glyph square: something at the centre, nothing in the margin.
        #expect(try Self.alpha(of: image, x: 16, y: 16) > 0.5)
        #expect(try Self.alpha(of: image, x: 1, y: 1) == 0)
    }

    @Test("a picture becomes its silhouette: opaque pixels only")
    func pictureBecomesItsSilhouette() throws {
        let image = SettingsToolbarIcon.image(for: .image(Image(systemName: "circle.fill")), title: "Page")

        // The circle's centre is opaque; the glyph square's corner, outside the circle, is not.
        let glyphCornerOffset = Int((SettingsToolbarIcon.canvasSize - SettingsToolbarIcon.glyphSize) / 2) + 1
        #expect(try Self.alpha(of: image, x: 16, y: 16) > 0.5)
        #expect(try Self.alpha(of: image, x: glyphCornerOffset, y: glyphCornerOffset) < 0.5)
    }

    @Test("an asset standing in for a symbol is drawn as a template glyph")
    func colouredAssetFallbackBecomesATemplate() throws {
        Self.registerAsset(named: "uifoundation.test.colouredAsset")

        let image = SettingsToolbarIcon.image(for: .plainSymbol("uifoundation.test.colouredAsset", tint: .red), title: "Asset")

        #expect(image.isTemplate)
        #expect(image.size == Self.canvas)
        #expect(try Self.alpha(of: image, x: 16, y: 16) > 0.5)
    }

    @Test("a symbol name with neither a symbol nor an asset falls back to an empty canvas")
    func unknownPlainSymbolFallsBackToAnEmptyCanvas() {
        let image = SettingsToolbarIcon.image(
            for: .plainSymbol("uifoundation.no.such.symbol"),
            title: "Missing"
        )

        #expect(image.size == Self.canvas)
        #expect(image.isTemplate)
    }
}

#endif
