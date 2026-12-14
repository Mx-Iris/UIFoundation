#if Settings && os(macOS)

import AppKit
import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

@MainActor
@Suite("Settings toolbar icon")
struct SettingsToolbarIconTests {
    private static let badgeSize = CGSize(width: SettingsToolbarIcon.badgeSize, height: SettingsToolbarIcon.badgeSize)

    @Test("an untinted plain symbol is a template the toolbar tints")
    func untintedPlainSymbolIsATemplate() {
        let image = SettingsToolbarIcon.image(for: .plainSymbol("gearshape"), title: "General", colorScheme: .light)

        #expect(image.isTemplate)
        #expect(image.size.width > 0)
        #expect(image.accessibilityDescription == "General")
    }

    @Test("a tinted plain symbol keeps its own colour")
    func tintedPlainSymbolIsNotATemplate() {
        let image = SettingsToolbarIcon.image(for: .plainSymbol("gearshape", tint: .red), title: "General", colorScheme: .light)

        #expect(!image.isTemplate)
    }

    @Test("a plain symbol the system lacks falls back to an empty badge-sized image")
    func unknownPlainSymbolFallsBackToAnEmptyImage() {
        let image = SettingsToolbarIcon.image(
            for: .plainSymbol("uifoundation.no.such.symbol"),
            title: "Missing",
            colorScheme: .light
        )

        #expect(image.size == Self.badgeSize)
    }

    @Test(
        "every badge shape renders at the badge size",
        arguments: [
            SettingsPage.Icon.symbol("gearshape", tint: .blue),
            SettingsPage.Icon.text("β", tint: .orange),
            SettingsPage.Icon.image(Image(systemName: "star.fill")),
        ]
    )
    func badgeShapesRenderAtTheBadgeSize(icon: SettingsPage.Icon) {
        let image = SettingsToolbarIcon.image(for: icon, title: "Badge", colorScheme: .light)

        #expect(image.size == Self.badgeSize)
        #expect(!image.isTemplate)
        #expect(image.accessibilityDescription == "Badge")
    }

    @Test("a symbol badge is drawn differently for light and dark")
    func symbolBadgeDiffersBetweenLightAndDark() throws {
        let icon = SettingsPage.Icon.symbol("gearshape", tint: .gray)
        let lightImage = SettingsToolbarIcon.image(for: icon, title: "General", colorScheme: .light)
        let darkImage = SettingsToolbarIcon.image(for: icon, title: "General", colorScheme: .dark)

        let lightData = try #require(lightImage.tiffRepresentation)
        let darkData = try #require(darkImage.tiffRepresentation)
        #expect(lightData != darkData)
    }
}

#endif
