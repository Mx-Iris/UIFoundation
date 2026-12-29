#if Settings && os(macOS)

import AppKit
import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// The icon draws an SF Symbol when the system has one of that name and falls
/// back to an asset image of the same name otherwise. The check is the one
/// part that differs per platform; the UIKit branch only builds, so it is
/// exercised here through the AppKit one.
@Suite("SettingsPageIcon")
struct SettingsPageIconTests {
    @Test("a name the system has as an SF Symbol is drawn as one")
    func knownSymbolIsSystemSymbol() {
        #expect(SettingsPageIcon.isSystemSymbol(named: "gearshape"))
    }

    @Test("an unknown name falls back to an asset image")
    func unknownNameIsNotSystemSymbol() {
        #expect(!SettingsPageIcon.isSystemSymbol(named: "uifoundation.settings.tests.no-such-symbol"))
    }
}

/// How the sidebar colours a page's icon. A sidebar list tints the icon of a
/// `Label` itself — the accent colour, white in a selected row, grey in a
/// window that is not active — so on macOS a `.plainSymbol` without a tint must
/// leave its glyph unstyled. The tests run in a window behind the others, where
/// the sidebar draws its icons grey whatever `listItemTint(_:)` says, so rather
/// than look for a particular colour they compare the row with one whose icon
/// is the same glyph with no style at all — in both appearances, since the
/// primary label colour an old-style glyph would take is white in one and
/// black in the other.
@MainActor
@Suite("SettingsPageIcon in the sidebar", .serialized)
struct SettingsPageIconSidebarTintTests {
    private struct RenderedRow {
        /// How many pixels of each colour, quantised, the row has.
        var colourCounts: [String: Int] = [:]

        /// Pixels whose red is well above their green and blue: a badge's
        /// gradient lightens its red, so a plain threshold would miss it.
        var redPixelCount: Int {
            colourCounts.reduce(0) { total, entry in
                let components = entry.key.split(separator: ",").compactMap { Int($0) }
                let isRed = components[0] > 50 && components[0] > components[1] + 30 && components[0] > components[2] + 30
                return isRed ? total + entry.value : total
            }
        }
    }

    static let appearances: [NSAppearance.Name] = [.darkAqua, .aqua]

    private static func renderedRow<Icon: View>(
        appearance: NSAppearance.Name,
        background: SettingsConfiguration.Background = .standard,
        @ViewBuilder icon: () -> Icon
    ) async throws -> RenderedRow {
        let sidebar = List {
            Label {
                Text(verbatim: "General")
            } icon: {
                icon()
            }
            .settingsSidebarIconTint(for: background)
        }
        .listStyle(.sidebar)
        .frame(width: 240, height: 80)

        let hostingView = NSHostingView(rootView: sidebar)
        hostingView.frame = NSRect(x: 0, y: 0, width: 240, height: 80)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        // Closed explicitly below; without this the window releases itself on
        // close as well, and the test process crashes on the double release.
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hostingView
        window.orderBack(nil)
        defer { window.close() }
        // Yield rather than sleep, as the other window tests do: SwiftUI only
        // needs the main actor's queued work to run to lay the row out.
        for _ in 0 ..< 200 {
            hostingView.layoutSubtreeIfNeeded()
            await Task.yield()
        }

        let bitmap = try #require(hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds))
        hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)
        var row = RenderedRow()
        for column in 0 ..< bitmap.pixelsWide {
            for line in 0 ..< bitmap.pixelsHigh {
                guard let colour = bitmap.colorAt(x: column, y: line)?.usingColorSpace(.sRGB) else { continue }
                let key = [colour.redComponent, colour.greenComponent, colour.blueComponent]
                    .map { String(Int(($0 * 100).rounded())) }
                    .joined(separator: ",")
                row.colourCounts[key, default: 0] += 1
            }
        }
        return row
    }

    @Test("a plain symbol without a tint is drawn as the sidebar draws an unstyled icon", arguments: appearances)
    func plainSymbolWithoutTintTakesTheSidebarTint(appearance: NSAppearance.Name) async throws {
        let iconRow = try await Self.renderedRow(appearance: appearance) {
            SettingsPageIcon(.plainSymbol("square.fill"), size: 20)
        }
        let unstyledRow = try await Self.renderedRow(appearance: appearance) {
            Image(systemName: "square.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 20, height: 20)
        }
        let emptyRow = try await Self.renderedRow(appearance: appearance) {
            Color.clear.frame(width: 20, height: 20)
        }
        #expect(iconRow.colourCounts != emptyRow.colourCounts, "the row should show the glyph at all")
        #expect(iconRow.colourCounts == unstyledRow.colourCounts, "the glyph should carry no colour of its own")
    }

    @Test("a plain symbol with a tint keeps its colour", arguments: appearances)
    func plainSymbolWithTintKeepsItsColour(appearance: NSAppearance.Name) async throws {
        let row = try await Self.renderedRow(appearance: appearance) {
            SettingsPageIcon(.plainSymbol("square.fill", tint: Color(red: 1, green: 0, blue: 0)), size: 20)
        }
        #expect(row.redPixelCount > 50, "the glyph should be drawn in its own red tint")
    }

    @Test("on glass a tinted symbol keeps its colour and a badge its fill", arguments: appearances)
    func colouredIconsKeepTheirColourOnGlass(appearance: NSAppearance.Name) async throws {
        let red = Color(red: 1, green: 0, blue: 0)
        for icon in [SettingsPage.Icon.plainSymbol("square.fill", tint: red), .symbol("square.fill", tint: red)] {
            let row = try await Self.renderedRow(appearance: appearance, background: .glass) {
                SettingsPageIcon(icon, size: 20)
            }
            #expect(row.redPixelCount > 50, "\(icon) lost its red")
        }
    }

    @Test("a badge icon keeps its own fill", arguments: appearances)
    func badgeIconsAreUnchanged(appearance: NSAppearance.Name) async throws {
        let row = try await Self.renderedRow(appearance: appearance) {
            SettingsPageIcon(.symbol("square.fill", tint: Color(red: 1, green: 0, blue: 0)), size: 20)
        }
        #expect(row.redPixelCount > 50, "the badge should be filled with its red tint")
    }

    @Test("what stands on a badge is white in the sidebar", arguments: SettingsPageIconGlyphTests.Badge.allCases)
    func badgeGlyphsAreWhite(badge: SettingsPageIconGlyphTests.Badge) async throws {
        // Only where nothing else is white.
        let row = try await Self.renderedRow(appearance: .darkAqua) {
            SettingsPageIcon(badge.icon, size: 20)
        }
        #expect(row.colourCounts["100,100,100", default: 0] > 30, "the glyph took the sidebar's colour")
    }
}

/// A sidebar list draws the icon of a `Label` in the accent colour unless the icon says otherwise, and a
/// badge has a colour of its own already: as in System Settings, what stands on it is white.
@MainActor
@Suite("SettingsPageIcon on a badge")
struct SettingsPageIconGlyphTests {
    enum Badge: CaseIterable {
        case symbol, text

        /// With a glyph that covers the middle of the badge.
        var icon: SettingsPage.Icon {
            let blue = Color(red: 0, green: 0, blue: 1)
            return switch self {
            case .symbol: .symbol("square.fill", tint: blue)
            case .text: .text("█", tint: blue)
            }
        }
    }

    @Test("what stands on a badge is white whatever the colour around it", arguments: Badge.allCases, [ColorScheme.light, .dark])
    func glyphIsWhite(badge: Badge, colorScheme: ColorScheme) throws {
        let renderer = ImageRenderer(
            content: SettingsPageIcon(badge.icon, size: 40)
                .foregroundStyle(Color(red: 0, green: 1, blue: 0))
                .environment(\.colorScheme, colorScheme)
        )
        let image = try #require(renderer.cgImage)
        let bitmap = NSBitmapImageRep(cgImage: image)
        let colour = try #require(
            bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB)
        )
        let components = [colour.redComponent, colour.greenComponent, colour.blueComponent]
        #expect(components.allSatisfy { $0 > 0.98 }, "the middle of the badge is \(components)")
    }
}

#endif
