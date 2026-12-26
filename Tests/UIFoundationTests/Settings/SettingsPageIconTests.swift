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

        /// Pixels whose components differ by more than a grey's would, antialiasing included.
        var colourfulPixelCount: Int {
            colourCounts.reduce(0) { total, entry in
                let components = entry.key.split(separator: ",").compactMap { Int($0) }
                let spread = (components.max() ?? 0) - (components.min() ?? 0)
                return spread > 15 ? total + entry.value : total
            }
        }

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

    /// Draws as the key window does without being it, so the sidebar tints its icons.
    private final class ActiveLookingWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
    }

    private static func renderedRow<Icon: View>(
        appearance: NSAppearance.Name,
        background: SettingsConfiguration.Background = .standard,
        inActiveLookingWindow looksActive: Bool = false,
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
        let windowClass = looksActive ? ActiveLookingWindow.self : NSWindow.self
        let window = windowClass.init(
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

    /// The sidebar's tint only shows in a window that looks active, so these rows are drawn in one.
    @Test("on glass a plain symbol without a tint is drawn in one neutral colour", arguments: appearances)
    func plainSymbolWithoutTintIsNeutralOnGlass(appearance: NSAppearance.Name) async throws {
        func colourfulPixelCount(background: SettingsConfiguration.Background) async throws -> Int {
            try await Self.renderedRow(appearance: appearance, background: background, inActiveLookingWindow: true) {
                SettingsPageIcon(.plainSymbol("square.fill"), size: 20)
            }.colourfulPixelCount
        }

        let standardCount = try await colourfulPixelCount(background: .standard)
        try #require(standardCount > 50, "the sidebar drew no accent colour to begin with, so there is nothing to compare")
        #expect(try await colourfulPixelCount(background: .glass) == 0)
        #expect(try await colourfulPixelCount(background: .thickGlass) == 0)
    }

    @Test("on glass a tinted symbol and a badge keep their colour", arguments: appearances)
    func colouredIconsKeepTheirColourOnGlass(appearance: NSAppearance.Name) async throws {
        let red = Color(red: 1, green: 0, blue: 0)
        for icon in [SettingsPage.Icon.plainSymbol("square.fill", tint: red), .symbol("square.fill", tint: red)] {
            let row = try await Self.renderedRow(appearance: appearance, background: .glass, inActiveLookingWindow: true) {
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
}

#endif
