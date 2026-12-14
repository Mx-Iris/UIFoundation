#if Settings && os(macOS)

import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

@MainActor
@Suite("Settings configuration")
struct SettingsConfigurationTests {
    @Test("defaults preserve the existing settings window")
    func defaultsPreserveExistingWindow() {
        let configuration = SettingsConfiguration()

        #expect(configuration.title == "Settings")
        #expect(configuration.contentWidth == 715)
        #expect(configuration.minimumContentHeight == 400)
        #expect(configuration.sidebarWidth == 185)
        #expect(configuration.sidebarIconSize == 20)
        #expect(configuration.showsNavigationControls)
    }

    @Test("one configuration value configures both public entry points")
    func customizedValueConfiguresBothEntryPoints() {
        let configuration = SettingsConfiguration(
            title: "Workbench Settings",
            contentWidth: 760,
            minimumContentHeight: 460,
            sidebarWidth: 210,
            sidebarIconSize: 15,
            showsNavigationControls: false
        )

        let rootView = SettingsRootView(configuration: configuration) {
            SettingsPage("General", symbol: "gearshape") { Text("general") }
        }
        let controller = SettingsWindowController(configuration: configuration) {
            SettingsPage("General", symbol: "gearshape") { Text("general") }
        }

        _ = rootView
        #expect(controller.configuration.title == "Workbench Settings")
        #expect(controller.configuration.contentWidth == 760)
        #expect(controller.configuration.minimumContentHeight == 460)
        #expect(controller.configuration.sidebarWidth == 210)
        #expect(controller.configuration.sidebarIconSize == 15)
        #expect(!controller.configuration.showsNavigationControls)
    }

    @Test("the default style is the sidebar")
    func defaultStyleIsSidebar() {
        #expect(SettingsConfiguration().style == .sidebar)
        #expect(SettingsConfiguration.Style.sidebar != SettingsConfiguration.Style.toolbar)
    }

    @Test("the style survives the initializer and reaches every entry point")
    func styleRoundTripsThroughInitializer() {
        let configuration = SettingsConfiguration(title: "Workbench Settings", style: .toolbar)
        let controller = SettingsWindowController(configuration: configuration) {
            SettingsPage("General", symbol: "gearshape") { Text("general") }
        }
        let settingsScene = SettingsScene(configuration: configuration) {
            SettingsPage("General", symbol: "gearshape") { Text("general") }
        }

        #expect(configuration.style == .toolbar)
        #expect(controller.configuration.style == .toolbar)
        #expect(settingsScene.configuration.style == .toolbar)
    }

    @Test("a toolbar page is as wide as the sidebar style's detail column")
    func pageWidthIsTheSidebarDetailWidth() {
        #expect(SettingsConfiguration().pageWidth == 530)
        #expect(SettingsConfiguration(contentWidth: 760, sidebarWidth: 210).pageWidth == 550)
    }

    @Test("the settings style environment value defaults to the sidebar")
    func settingsStyleEnvironmentDefaultsToSidebar() {
        #expect(EnvironmentValues().settingsStyle == .sidebar)
    }
}

#endif
