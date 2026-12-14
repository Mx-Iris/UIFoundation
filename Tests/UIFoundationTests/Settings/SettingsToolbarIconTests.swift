#if Settings && os(macOS)

import AppKit
import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

@MainActor
@Suite("Settings toolbar icon")
struct SettingsToolbarIconTests {
    private static let badgeSize = CGSize(width: SettingsToolbarIcon.badgeSize, height: SettingsToolbarIcon.badgeSize)

    @Test("an untinted plain symbol is a template the toolbar tints")
    func untintedPlainSymbolIsATemplate() {
        let image = SettingsToolbarIcon.image(for: .plainSymbol("gearshape"), title: "General", colorScheme: .light)

        #expect(image.isTemplate)
        #expect(image.size.width > 0)
        #expect(image.accessibilityDescription == "General")
    }

    @Test("a tinted plain symbol keeps its own colour")
    func tintedPlainSymbolIsNotATemplate() {
        let image = SettingsToolbarIcon.image(for: .plainSymbol("gearshape", tint: .red), title: "General", colorScheme: .light)

        #expect(!image.isTemplate)
    }

    @Test("a plain symbol the system lacks falls back to an empty badge-sized image")
    func unknownPlainSymbolFallsBackToAnEmptyImage() {
        let image = SettingsToolbarIcon.image(
            for: .plainSymbol("uifoundation.no.such.symbol"),
            title: "Missing",
            colorScheme: .light
        )

        #expect(image.size == Self.badgeSize)
    }

    /// Registers an image under `name`, which is how an asset catalog image is found too.
    private static func registerAsset(named name: String, isTemplate: Bool) {
        guard NSImage(named: name) == nil else { return }
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            (isTemplate ? NSColor.black : NSColor.systemGreen).setFill()
            rect.fill()
            return true
        }
        image.isTemplate = isTemplate
        image.setName(name)
    }

    /// The colour at the middle of `image`, drawn into a bitmap.
    private static func centreColour(of image: NSImage) throws -> NSColor {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 16,
            pixelsHigh: 16,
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
        image.draw(in: NSRect(x: 0, y: 0, width: 16, height: 16))
        NSGraphicsContext.restoreGraphicsState()
        return try #require(bitmap.colorAt(x: 8, y: 8)?.usingColorSpace(.deviceRGB))
    }

    @Test("an asset standing in for a symbol keeps its own colours, as in the sidebar")
    func colouredAssetFallbackIsNotMadeATemplate() {
        Self.registerAsset(named: "uifoundation.test.colouredAsset", isTemplate: false)

        let image = SettingsToolbarIcon.image(for: .plainSymbol("uifoundation.test.colouredAsset"), title: "Asset", colorScheme: .light)

        #expect(!image.isTemplate)
    }

    @Test("a template asset standing in for a symbol takes the page's tint")
    func tintedTemplateAssetTakesTheTint() throws {
        Self.registerAsset(named: "uifoundation.test.templateAsset", isTemplate: true)

        let untintedImage = SettingsToolbarIcon.image(for: .plainSymbol("uifoundation.test.templateAsset"), title: "Asset", colorScheme: .light)
        let tintedImage = SettingsToolbarIcon.image(for: .plainSymbol("uifoundation.test.templateAsset", tint: .red), title: "Asset", colorScheme: .light)

        #expect(untintedImage.isTemplate)
        #expect(!tintedImage.isTemplate)
        let centre = try Self.centreColour(of: tintedImage)
        #expect(centre.redComponent > 0.8 && centre.greenComponent < 0.3, "centre colour \(centre)")
    }

    @Test(
        "every badge shape renders at the badge size",
        arguments: [
            SettingsPage.Icon.symbol("gearshape", tint: .blue),
            SettingsPage.Icon.text("β", tint: .orange),
            SettingsPage.Icon.image(Image(systemName: "star.fill")),
        ]
    )
    func badgeShapesRenderAtTheBadgeSize(icon: SettingsPage.Icon) {
        let image = SettingsToolbarIcon.image(for: icon, title: "Badge", colorScheme: .light)

        #expect(image.size == Self.badgeSize)
        #expect(!image.isTemplate)
        #expect(image.accessibilityDescription == "Badge")
    }

    @Test("a symbol badge is drawn differently for light and dark")
    func symbolBadgeDiffersBetweenLightAndDark() throws {
        let icon = SettingsPage.Icon.symbol("gearshape", tint: .gray)
        let lightImage = SettingsToolbarIcon.image(for: icon, title: "General", colorScheme: .light)
        let darkImage = SettingsToolbarIcon.image(for: icon, title: "General", colorScheme: .dark)

        let lightData = try #require(lightImage.tiffRepresentation)
        let darkData = try #require(darkImage.tiffRepresentation)
        #expect(lightData != darkData)
    }
}

#endif
