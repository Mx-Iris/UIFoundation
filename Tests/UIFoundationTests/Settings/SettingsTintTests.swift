#if Settings && os(macOS)

import AppKit
import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// The sidebar's colour in a tinted window, which the library makes from the page's.
@Suite("Settings tint")
struct SettingsTintTests {
    /// A colour by its three levels out of 255, as a screenshot shows them.
    struct Levels: Equatable, Sendable, CustomTestStringConvertible {
        let red: Int
        let green: Int
        let blue: Int

        init(_ red: Int, _ green: Int, _ blue: Int) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        init(_ color: NSColor) {
            let components = color.usingColorSpace(.sRGB) ?? .magenta
            self.init(
                Int((components.redComponent * 255).rounded()),
                Int((components.greenComponent * 255).rounded()),
                Int((components.blueComponent * 255).rounded())
            )
        }

        var color: Color {
            Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
        }

        var testDescription: String { "\(red), \(green), \(blue)" }
    }

    private static func resolved(_ color: NSColor, in appearanceName: NSAppearance.Name = .darkAqua) -> NSColor {
        var resolvedColor = color
        NSAppearance(named: appearanceName)?.performAsCurrentDrawingAppearance {
            resolvedColor = color.usingColorSpace(.extendedSRGB) ?? color
        }
        return resolvedColor
    }

    private static func sidebarLevels(forPage page: Levels) -> Levels {
        let tint = SettingsTint(light: page.color, dark: page.color)
        return Levels(resolved(tint.nativeSidebarColor))
    }

    /// The pair measured in the app the feature is modelled on.
    @Test("the sidebar is lighter than the page by the step it was modelled on")
    func sidebarMatchesTheModel() {
        #expect(Self.sidebarLevels(forPage: Levels(10, 12, 15)) == Levels(12, 14, 18))
    }

    @Test("the sidebar is a little lighter than the page, whatever the colour", arguments: [
        Levels(0, 0, 0), Levels(26, 15, 51), Levels(8, 36, 26), Levels(40, 90, 160),
        Levels(128, 128, 128), Levels(200, 40, 40), Levels(236, 236, 238), Levels(250, 242, 224),
    ])
    func sidebarIsALittleLighter(page: Levels) {
        let sidebar = Self.sidebarLevels(forPage: page)
        for (sidebarLevel, pageLevel) in [(sidebar.red, page.red), (sidebar.green, page.green), (sidebar.blue, page.blue)] {
            #expect((2 ... 6).contains(sidebarLevel - pageLevel), "the sidebar is \(sidebar)")
        }
    }

    @Test("a white page has a white sidebar")
    func whiteStaysWhite() {
        #expect(Self.sidebarLevels(forPage: Levels(255, 255, 255)) == Levels(255, 255, 255))
    }

    @Test("the sidebar is made from the page's colour for the appearance it is drawn in")
    func sidebarFollowsTheAppearance() {
        let tint = SettingsTint(light: Levels(250, 242, 224).color, dark: Levels(10, 12, 15).color)

        #expect(Levels(Self.resolved(tint.nativeSidebarColor, in: .darkAqua)) == Levels(12, 14, 18))
        #expect(Levels(Self.resolved(tint.nativeSidebarColor, in: .aqua)).red > 250)
    }

    @Test("a colour that follows the appearance by itself keeps doing so in the sidebar")
    func sidebarFollowsADynamicColor() {
        let dynamicColor = Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? Levels(10, 12, 15).color : Levels(250, 242, 224).color)
        })
        let tint = SettingsTint(light: dynamicColor, dark: dynamicColor)

        #expect(Levels(Self.resolved(tint.nativeSidebarColor, in: .darkAqua)) == Levels(12, 14, 18))
        #expect(Levels(Self.resolved(tint.nativeSidebarColor, in: .aqua)).red > 250)
    }

    @Test("a translucent page colour gives a sidebar as translucent")
    func opacityIsKept() {
        let translucentColor = Color(.sRGB, red: 0.1, green: 0.1, blue: 0.2, opacity: 0.5)
        let tint = SettingsTint(light: translucentColor, dark: translucentColor)

        #expect(abs(Self.resolved(tint.nativeSidebarColor).alphaComponent - 0.5) < 0.001)
    }
}

#endif
