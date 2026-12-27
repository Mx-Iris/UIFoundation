#if Settings && os(macOS)

import AppKit
import SwiftUI

/// The colours of a ``SettingsConfiguration/Background/tinted(_:)`` window: the page's, one for each
/// appearance, and the sidebar's, made from it.
@available(macOS 14.0, *)
struct SettingsTint: Hashable, Sendable {
    let light: Color
    let dark: Color

    /// The page's colour, for the window itself. Follows the appearance on its own when the two
    /// colours differ.
    var nativeColor: NSColor {
        let lightColor = NSColor(light)
        guard light != dark else { return lightColor }
        let darkColor = NSColor(dark)
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor
        }
    }

    /// The page's colour, for SwiftUI's part of the window.
    var color: Color {
        light == dark ? light : Color(nsColor: nativeColor)
    }

    /// The sidebar's colour: the page's, a small step lighter.
    var sidebarColor: Color {
        Color(nsColor: nativeSidebarColor)
    }

    /// Made anew for each appearance, since the page's colour can be one that follows it — an asset,
    /// or a dynamic `NSColor` — even when it is the same for both.
    var nativeSidebarColor: NSColor {
        let pageColor = nativeColor
        return NSColor(name: nil) { appearance in
            var sidebarColor = pageColor
            appearance.performAsCurrentDrawingAppearance {
                sidebarColor = Self.lightened(pageColor)
            }
            return sidebarColor
        }
    }

    /// `color` raised by a step that looks the same size on any colour, dark or light.
    ///
    /// The step is taken on the cube root of the linear components, which is close to how the eye
    /// judges lightness; adding a constant to the components themselves, or mixing in some white,
    /// would be plain to see on a dark colour and nothing on a light one. Its size is that of a
    /// third-party app's settings window the feature is modelled on, measured from a screenshot: a
    /// page of 10, 12, 15 beside a sidebar of 12, 14, 18.
    ///
    /// Next to black the cube root hardly moves the result, so every component goes up by two levels
    /// of 255 at least. White has nowhere to go and stays: page and sidebar are the same there, with
    /// the system's hairline between them.
    static func lightened(_ color: NSColor) -> NSColor {
        guard let components = color.usingColorSpace(.extendedSRGB) else { return color }

        func lightened(_ component: CGFloat) -> CGFloat {
            // Beyond the ordinary range already: a colour of a wide gamut display.
            guard component < 1 else { return component }
            let raised = encoded(pow(cbrt(linear(component)) + lightnessStep, 3))
            return min(max(raised, component + minimumComponentStep), 1)
        }

        return NSColor(
            colorSpace: .extendedSRGB,
            components: [
                lightened(components.redComponent),
                lightened(components.greenComponent),
                lightened(components.blueComponent),
                components.alphaComponent,
            ],
            count: 4
        )
    }

    private static let lightnessStep: CGFloat = 0.0116
    private static let minimumComponentStep: CGFloat = 2 / 255

    /// The sRGB transfer function, carried on below zero for colours outside the sRGB gamut.
    private static func linear(_ component: CGFloat) -> CGFloat {
        let magnitude = abs(component)
        let linearMagnitude = magnitude <= 0.04045 ? magnitude / 12.92 : pow((magnitude + 0.055) / 1.055, 2.4)
        return component < 0 ? -linearMagnitude : linearMagnitude
    }

    private static func encoded(_ component: CGFloat) -> CGFloat {
        let magnitude = abs(component)
        let encodedMagnitude = magnitude <= 0.0031308 ? magnitude * 12.92 : 1.055 * pow(magnitude, 1 / 2.4) - 0.055
        return component < 0 ? -encodedMagnitude : encodedMagnitude
    }
}

#endif
