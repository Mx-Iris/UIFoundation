#if Settings && os(macOS)

import AppKit
import SwiftUI

/// The colour of a ``SettingsConfiguration/Background/tinted(_:)`` window, one for each appearance.
@available(macOS 14.0, *)
struct SettingsTint: Hashable, Sendable {
    let light: Color
    let dark: Color

    /// For the window itself. Follows the appearance on its own when the two colours differ.
    var nativeColor: NSColor {
        let lightColor = NSColor(light)
        guard light != dark else { return lightColor }
        let darkColor = NSColor(dark)
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor
        }
    }

    /// For SwiftUI's part of the window.
    var color: Color {
        light == dark ? light : Color(nsColor: nativeColor)
    }
}

#endif
