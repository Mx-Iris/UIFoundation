#if Settings && os(macOS)

import AppKit
import SwiftUI

/// Turns a page's ``SettingsPage/Icon`` into the image its toolbar tab shows.
///
/// A toolbar tab is a monochrome glyph: every image made here is a template image, which the
/// system draws in the toolbar's own colour and in the accent colour when its tab is selected.
/// The sidebar's colour — tinted badges, a page's tint, the colours of a picture — has no place
/// in a preference toolbar, so each icon shape is reduced to its glyph:
///
/// - `.symbol` and `.plainSymbol` become the bare SF Symbol, tint and badge dropped;
/// - `.text` becomes the text drawn as a glyph;
/// - `.image` becomes the picture's silhouette — its opaque pixels — so a picture meant for this
///   style should be a glyph on a transparent background;
/// - a symbol name the system lacks falls back to the asset of that name, as in the sidebar,
///   drawn as a template too.
///
/// Template images follow the appearance on their own, so nothing has to be redrawn when it
/// changes.
@available(macOS 14.0, *)
@MainActor
enum SettingsToolbarIcon {
    /// Edge length of an image that is not an SF Symbol: the frame a preference-style toolbar
    /// gives any bitmap, which it scales the image to fill (measured on macOS 27.2 with the
    /// macOS 27 SDK: 16, 20, 24 and 32-point bitmaps were all drawn 32 × 32).
    static let canvasSize: CGFloat = 32

    /// Edge length of the glyph inside that canvas: the extent an SF Symbol's glyph is drawn at
    /// in its own 24-point frame (measured: about 21 × 20.5 for `gearshape`), so text and
    /// pictures stand as large as the symbols beside them.
    static let glyphSize: CGFloat = 21

    static func image(for icon: SettingsPage.Icon, title: String) -> NSImage {
        let image: NSImage
        switch icon {
        case .symbol(let name, _),
             .plainSymbol(let name, _):
            image = symbolImage(named: name)
        case .text(let text, _):
            image = textImage(text)
        case .image(let picture):
            image = silhouetteImage(of: picture)
        }
        image.isTemplate = true
        image.accessibilityDescription = title
        return image
    }

    /// The bare SF Symbol, or — when the system lacks it — the asset of the same name fitted
    /// into the glyph square, or an empty canvas: a tab with no glyph rather than a crash.
    private static func symbolImage(named name: String) -> NSImage {
        if let symbolImage = NSImage(systemSymbolName: name, accessibilityDescription: nil) {
            return symbolImage
        }
        if let assetImage = NSImage(named: name) {
            return glyphCanvas { glyphRect in
                assetImage.draw(in: aspectFitRect(for: assetImage.size, in: glyphRect))
            }
        }
        return NSImage(size: NSSize(width: canvasSize, height: canvasSize))
    }

    /// Short text — an abbreviation or a single character — drawn as a glyph, shrunk to fit
    /// the glyph square's width when it is too long.
    private static func textImage(_ text: String) -> NSImage {
        glyphCanvas { glyphRect in
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: glyphSize * 0.8, weight: .semibold),
                .foregroundColor: NSColor.black,
            ]
            let attributedText = NSAttributedString(string: text, attributes: attributes)
            let textSize = attributedText.size()
            let scale = min(1, glyphRect.width / max(textSize.width, 1))
            let transform = NSAffineTransform()
            transform.translateX(
                by: glyphRect.midX - textSize.width * scale / 2,
                yBy: glyphRect.midY - textSize.height * scale / 2
            )
            transform.scale(by: scale)
            NSGraphicsContext.current?.saveGraphicsState()
            transform.concat()
            attributedText.draw(at: .zero)
            NSGraphicsContext.current?.restoreGraphicsState()
        }
    }

    /// The picture's opaque pixels, fitted into the glyph square.
    private static func silhouetteImage(of picture: Image) -> NSImage {
        let renderer = ImageRenderer(
            content: picture
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: glyphSize, height: glyphSize)
        )
        renderer.scale = 2
        guard let renderedPicture = renderer.nsImage else {
            return NSImage(size: NSSize(width: canvasSize, height: canvasSize))
        }
        return glyphCanvas { glyphRect in
            renderedPicture.draw(in: aspectFitRect(for: renderedPicture.size, in: glyphRect))
        }
    }

    /// A canvas-sized image whose content is drawn into the centred glyph square. Drawn on
    /// demand, so it stays sharp at every scale.
    private static func glyphCanvas(drawing drawGlyph: @escaping (NSRect) -> Void) -> NSImage {
        let glyphRect = NSRect(
            x: (canvasSize - glyphSize) / 2,
            y: (canvasSize - glyphSize) / 2,
            width: glyphSize,
            height: glyphSize
        )
        return NSImage(size: NSSize(width: canvasSize, height: canvasSize), flipped: false) { _ in
            drawGlyph(glyphRect)
            return true
        }
    }

    private static func aspectFitRect(for size: NSSize, in bounds: NSRect) -> NSRect {
        guard size.width > 0, size.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let fittedSize = NSSize(width: size.width * scale, height: size.height * scale)
        return NSRect(
            x: bounds.midX - fittedSize.width / 2,
            y: bounds.midY - fittedSize.height / 2,
            width: fittedSize.width,
            height: fittedSize.height
        )
    }
}

#endif
