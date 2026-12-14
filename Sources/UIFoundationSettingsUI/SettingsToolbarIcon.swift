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
    /// Edge length of a rendered badge, in points. The toolbar draws the image at this size.
    static let badgeSize: CGFloat = 24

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
    /// Falls back to an asset of the same name, as the sidebar does, and to an empty image of
    /// the badge size when there is neither — a tab with no glyph rather than a crash.
    private static func symbolImage(named name: String, tint: Color?) -> NSImage {
        // `NSImage(named:)` hands out a shared, cached instance; copy it before changing it.
        let baseImage = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            ?? (NSImage(named: name)?.copy() as? NSImage)
            ?? NSImage(size: NSSize(width: badgeSize, height: badgeSize))

        guard let tint else {
            baseImage.isTemplate = true
            return baseImage
        }

        let paletteConfiguration = NSImage.SymbolConfiguration(paletteColors: [NSColor(tint)])
        let tintedImage = baseImage.withSymbolConfiguration(paletteConfiguration) ?? baseImage
        // A template image is drawn in the toolbar's colour whatever its palette says.
        tintedImage.isTemplate = false
        return tintedImage
    }

    /// The sidebar's badge — tinted square, text or picture — drawn into a bitmap for one
    /// colour scheme.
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
