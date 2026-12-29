#if Settings && (os(macOS) || os(iOS) || os(visionOS))

#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI

/// The icon the settings sidebar draws next to a page title — a rounded tinted
/// badge, or a bare glyph for ``SettingsPage/Icon/plainSymbol(_:tint:)``.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
public struct SettingsPageIcon: View {
    /// The outline of a badge. A bare glyph has none.
    enum BadgeShape {
        /// The page list's.
        case roundedRectangle
        /// A prominent page's and a ``SettingsRow``'s.
        case circle
    }

    private let icon: SettingsPage.Icon
    private let size: CGFloat
    private let badgeShape: BadgeShape

    public init(_ icon: SettingsPage.Icon, size: CGFloat = 20) {
        self.init(icon, size: size, badgeShape: .roundedRectangle)
    }

    init(_ icon: SettingsPage.Icon, size: CGFloat, badgeShape: BadgeShape) {
        self.icon = icon
        self.size = size
        self.badgeShape = badgeShape
    }

    public var body: some View {
        switch icon {
        case .plainSymbol(let name, let tint):
            let glyph = Self.image(named: name)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
            if let tint {
                glyph.foregroundStyle(tint)
            } else {
                #if os(macOS)
                // No style of its own: the sidebar tints a `Label`'s icon —
                // the accent colour, or white in a selected row — as it does
                // for Xcode's and Finder's settings sidebars. On a glass
                // background the row asks it for a neutral one instead.
                glyph
                #else
                // The list that hosts the pages here is no sidebar, and how
                // it would tint an unstyled icon has not been checked.
                glyph.foregroundStyle(.primary)
                #endif
            }
        case .symbol,
             .text,
             .image:
            badge
        }
    }

    private var badge: some View {
        badgeOutline
            .fill(background)
            .overlay { badgeContent }
            .clipShape(badgeOutline)
            .shadow(color: .black.opacity(0.25), radius: size / 40, y: size / 40)
            .frame(width: size, height: size)
    }

    private var badgeOutline: AnyShape {
        switch badgeShape {
        case .roundedRectangle: AnyShape(RoundedRectangle(cornerRadius: size / 4, style: .continuous))
        case .circle: AnyShape(Circle())
        }
    }

    /// Room between a glyph and the badge's edge; a circle cuts into the corners a square leaves.
    private var glyphPadding: CGFloat {
        switch badgeShape {
        case .roundedRectangle: size / 8
        case .circle: size / 4.5
        }
    }

    /// White, as in System Settings. `.primary` would be the sidebar's own colour here, which
    /// tints the icon of a `Label`: the accent colour, on a badge of another one.
    @ViewBuilder
    private var badgeContent: some View {
        switch icon {
        case .symbol(let name, _):
            Self.image(named: name)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.white)
                .padding(glyphPadding)
        case .text(let text, _):
            Text(text)
                .font(.system(size: badgeShape == .circle ? size * 0.5 : size * 0.65))
                .foregroundStyle(.white)
        case .image(let image):
            image
                .resizable()
                .aspectRatio(contentMode: .fill)
        case .plainSymbol:
            // Handled above; never reached.
            EmptyView()
        }
    }

    private var background: AnyShapeStyle {
        switch icon {
        case .symbol(_, let tint),
             .text(_, let tint):
            AnyShapeStyle((tint ?? .accentColor).gradient)
        case .image:
            AnyShapeStyle(.regularMaterial)
        case .plainSymbol:
            AnyShapeStyle(.clear)
        }
    }

    /// Prefers the SF Symbol, falling back to an asset catalog image of the
    /// same name — so a host can ship its own glyph for a name the running
    /// system does not know.
    private static func image(named name: String) -> Image {
        if isSystemSymbol(named: name) {
            Image(systemName: name)
        } else {
            Image(name)
        }
    }

    /// Whether the running system has an SF Symbol of this name.
    static func isSystemSymbol(named name: String) -> Bool {
        #if os(macOS)
        NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        #else
        UIImage(systemName: name) != nil
        #endif
    }
}

#endif
