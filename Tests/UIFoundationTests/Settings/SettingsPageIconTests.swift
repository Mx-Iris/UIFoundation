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
/// `Label` itself — the accent colour, white in a selected row, a grey in a
/// window that is not active, or the colour `listItemTint(_:)` sets — so a
/// `.plainSymbol` without a tint must leave its glyph unstyled. The tests run
/// in a window behind the others, where the sidebar draws its icons grey, so
/// rather than look for a particular colour they compare the row with one whose
/// icon is the same glyph with no style at all.
@MainActor
@Suite("SettingsPageIcon in the sidebar", .serialized)
struct SettingsPageIconSidebarTintTests {
    private struct RenderedRow {
        /// How many pixels of each colour, quantised, the row has.
        var colourCounts: [String: Int] = [:]

        func count(where isMatch: (_ red: Int, _ green: Int, _ blue: Int) -> Bool) -> Int {
            colourCounts.reduce(0) { total, entry in
                let components = entry.key.split(separator: ",").compactMap { Int($0) }
                return isMatch(components[0], components[1], components[2]) ? total + entry.value : total
            }
        }

        var redPixelCount: Int {
            // Red well above the other two: the badge's gradient lightens its red.
            count { red, green, blue in red > 50 && red > green + 30 && red > blue + 30 }
        }

        var greenPixelCount: Int {
            count { red, green, blue in green > 50 && green > red + 30 && green > blue + 30 }
        }
    }

    private static func renderedRow<Icon: View>(@ViewBuilder icon: () -> Icon) async throws -> RenderedRow {
        let sidebar = List {
            Label {
                Text(verbatim: "General")
            } icon: {
                icon()
            }
        }
        .listStyle(.sidebar)
        .listItemTint(.fixed(Color(red: 0, green: 1, blue: 0)))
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

    /// The glyph `SettingsPageIcon` draws for a plain symbol, with no style.
    private static func unstyledGlyph() -> some View {
        Image(systemName: "square.fill")
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: 20, height: 20)
    }

    @Test("a plain symbol without a tint is drawn as the sidebar draws an unstyled icon")
    func plainSymbolWithoutTintTakesTheSidebarTint() async throws {
        let iconRow = try await Self.renderedRow { SettingsPageIcon(.plainSymbol("square.fill"), size: 20) }
        let unstyledRow = try await Self.renderedRow { Self.unstyledGlyph() }
        #expect(iconRow.colourCounts == unstyledRow.colourCounts, "the glyph should carry no colour of its own")
    }

    @Test("a plain symbol with a tint keeps its colour")
    func plainSymbolWithTintKeepsItsColour() async throws {
        let row = try await Self.renderedRow {
            SettingsPageIcon(.plainSymbol("square.fill", tint: Color(red: 1, green: 0, blue: 0)), size: 20)
        }
        #expect(row.redPixelCount > 50, "the glyph should be drawn in its own red tint")
        #expect(row.greenPixelCount == 0, "the list's tint should not reach a glyph with a tint of its own")
    }

    @Test("a badge icon ignores the sidebar's tint")
    func badgeIconsAreUnchanged() async throws {
        let row = try await Self.renderedRow {
            SettingsPageIcon(.symbol("square.fill", tint: Color(red: 1, green: 0, blue: 0)), size: 20)
        }
        #expect(
            row.redPixelCount > 50,
            "the badge should be filled with its red tint; colours: \(row.colourCounts.sorted { $0.value > $1.value }.prefix(8))"
        )
        #expect(row.greenPixelCount == 0, "the list's tint should not reach a badge")
    }
}

#endif
