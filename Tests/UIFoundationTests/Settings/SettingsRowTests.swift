#if Settings && os(macOS)

import AppKit
import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// `SettingsRow`'s shapes, by the room each takes. How they look takes a screenshot.
@MainActor
@Suite("SettingsRow")
struct SettingsRowTests {
    /// The height of `row` at the width a settings page gives it.
    private static func height<Row: View>(of row: Row) -> CGFloat {
        let hostingView = NSHostingView(rootView: row.frame(width: 480).fixedSize(horizontal: false, vertical: true))
        return hostingView.fittingSize.height
    }

    @Test("a subtitle, or details in its place, make the row taller")
    func linesUnderTheTitleMakeTheRowTaller() {
        let titleHeight = Self.height(of: SettingsRow("Installed"))
        let subtitleHeight = Self.height(of: SettingsRow("Installed", subtitle: "Bundled with the app."))
        let detailsHeight = Self.height(of: SettingsRow("Installed") {
            Text("1.0.1")
        } details: {
            Text("Bundled with the app.")
            Text("Up to date.")
        })

        #expect(titleHeight > 0)
        #expect(subtitleHeight > titleHeight)
        #expect(detailsHeight > subtitleHeight)
    }

    @Test("an icon makes a row with a title alone as tall as the icon")
    func iconSetsTheHeightOfAShortRow() {
        let icon = SettingsPage.Icon.symbol("server.rack", tint: .purple)

        #expect(Self.height(of: SettingsRow("Server")) < 32)
        #expect(Self.height(of: SettingsRow("Server", icon: icon)) == 32)
    }

    @Test("a long subtitle wraps instead of pushing the controls out of the row")
    func longSubtitlesWrap() {
        let longSubtitle = String(repeating: "Access the server from your other devices. ", count: 6)
        let row = SettingsRow("Sign In", subtitle: longSubtitle) { Button("Sign In") {} }

        #expect(Self.height(of: row) > 2 * Self.height(of: SettingsRow("Sign In", subtitle: "Short") { Button("Sign In") {} }))
    }
}

#endif
