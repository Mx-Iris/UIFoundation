#if Settings && os(macOS)

import AppKit
import SwiftUI

/// Turns a page's ``SettingsPage/Icon`` into the image its toolbar tab shows.
///
/// A toolbar item takes an image and nothing else, so the badge shapes the sidebar draws as
/// SwiftUI views are rendered into bitmaps here. A bitmap does not follow the appearance, so
/// callers ask again with the new colour scheme when it changes; a template symbol needs no
/// such care, and is the only shape the system tints when its tab is selected.
@available(macOS 14.0, *)
@MainActor
enum SettingsToolbarIcon {
    /// Edge length of a rendered badge, in points: the frame a preference-style toolbar gives a
    /// bitmap image (measured on macOS 27.2 with the macOS 27 SDK; a symbol image gets 24 × 24).
    /// A smaller bitmap is placed in the same 32-point frame, so drawing at this size is what
    /// keeps the badge from being scaled.
    static let badgeSize: CGFloat = 32

    /// Pixels per point of a rendered badge. Two covers every Mac display.
    static let renderScale: CGFloat = 2

    static func image(for icon: SettingsPage.Icon, title: String, colorScheme: ColorScheme) -> NSImage {
        let image: NSImage
        switch icon {
        case .plainSymbol(let name, let tint):
            image = symbolImage(named: name, tint: tint)
        case .symbol,
             .text,
             .image:
            image = renderedBadge(icon, colorScheme: colorScheme)
        }
        image.accessibilityDescription = title
        return image
    }

    /// A bare glyph: a template image the toolbar tints, or one coloured with the page's tint.
    ///
    /// Falls back to an asset of the same name, as the sidebar does, and draws it the way the
    /// sidebar's `Image(name)` does: in its own colours, or — when it is a template — in the tint.
    /// With neither a symbol nor an asset, an empty image of the badge size: a tab with no glyph
    /// rather than a crash.
    private static func symbolImage(named name: String, tint: Color?) -> NSImage {
        if let symbolImage = NSImage(systemSymbolName: name, accessibilityDescription: nil) {
            guard let tint else {
                symbolImage.isTemplate = true
                return symbolImage
            }
            let paletteConfiguration = NSImage.SymbolConfiguration(paletteColors: [NSColor(tint)])
            let tintedImage = symbolImage.withSymbolConfiguration(paletteConfiguration) ?? symbolImage
            // A template image is drawn in the toolbar's colour whatever its palette says.
            tintedImage.isTemplate = false
            return tintedImage
        }

        // `NSImage(named:)` hands out a shared, cached instance; copy it before changing it.
        if let assetImage = NSImage(named: name)?.copy() as? NSImage {
            guard let tint, assetImage.isTemplate else { return assetImage }
            return tintedCopy(of: assetImage, color: NSColor(tint))
        }

        return NSImage(size: NSSize(width: badgeSize, height: badgeSize))
    }

    /// A template image filled with `color`. A symbol palette does nothing for a bitmap asset, so
    /// the tint is painted over the image's own shape instead.
    private static func tintedCopy(of templateImage: NSImage, color: NSColor) -> NSImage {
        let tintedImage = NSImage(size: templateImage.size, flipped: false) { rect in
            templateImage.draw(in: rect)
            color.setFill()
            rect.fill(using: .sourceAtop)
            return true
        }
        tintedImage.isTemplate = false
        return tintedImage
    }

    /// The sidebar's badge — tinted square, text or picture — drawn into a bitmap for one
    /// colour scheme.
    ///
    /// `ImageRenderer` cannot draw a material: the `.image` badge's `.regularMaterial` backing
    /// comes out as a flat, opaque fill (measured: light grey in the light scheme). The picture
    /// covers the badge, so only its transparent corners show it.
    private static func renderedBadge(_ icon: SettingsPage.Icon, colorScheme: ColorScheme) -> NSImage {
        let renderer = ImageRenderer(
            content: SettingsPageIcon(icon, size: badgeSize)
                .environment(\.colorScheme, colorScheme)
        )
        renderer.scale = renderScale
        let image = renderer.nsImage ?? NSImage(size: NSSize(width: badgeSize, height: badgeSize))
        image.isTemplate = false
        return image
    }
}

#endif
