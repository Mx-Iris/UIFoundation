#if Settings && os(macOS)

import AppKit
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

    @Test("the search field's visibility reaches every entry point")
    func searchFieldVisibilityReachesEveryEntryPoint() {
        let configuration = SettingsConfiguration(searchFieldVisibility: .visible)
        let controller = SettingsWindowController(configuration: configuration) {
            SettingsPage("General", symbol: "gearshape") { Text("general") }
        }
        let settingsScene = SettingsScene(configuration: configuration) {
            SettingsPage("General", symbol: "gearshape") { Text("general") }
        }

        #expect(controller.configuration.searchFieldVisibility == .visible)
        #expect(settingsScene.configuration.searchFieldVisibility == .visible)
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

    @Test("the default background is the opaque one, and the three backgrounds differ")
    func defaultBackgroundIsStandard() {
        #expect(SettingsConfiguration().background == .standard)
        #expect(Set([SettingsConfiguration.Background.standard, .glass, .thickGlass]).count == 3)
    }

    @Test("only the glass backgrounds have a material, each its own")
    func onlyGlassBackgroundsHaveAMaterial() {
        #expect(SettingsConfiguration.Background.standard.material == nil)
        #expect(SettingsConfiguration.Background.glass.material == .hudWindow)
        #expect(SettingsConfiguration.Background.thickGlass.material == .underWindowBackground)
    }

    @Test("a tint is told apart by its colours, and is neither standard nor glass")
    func tintsAreToldApartByTheirColours() {
        let tint = SettingsConfiguration.Background.tinted(.indigo)

        #expect(tint == .tinted(.indigo))
        #expect(tint == .tinted(light: .indigo, dark: .indigo))
        #expect(tint != .tinted(.brown))
        #expect(tint != .tinted(light: .brown, dark: .indigo))
        #expect(tint != .standard)
        #expect(!tint.isStandard)
        #expect(tint.material == nil)
        #expect(SettingsConfiguration.Background.standard.isStandard)
        #expect(SettingsConfiguration.Background.standard.tint == nil)
        #expect(!SettingsConfiguration.Background.glass.isStandard)
        #expect(SettingsConfiguration.Background.glass.tint == nil)
    }

    @Test("a tint with two colours takes the one for the appearance it is drawn in", arguments: [
        (NSAppearance.Name.aqua, CGFloat(1)),
        (.darkAqua, CGFloat(0)),
        (.accessibilityHighContrastAqua, CGFloat(1)),
        (.accessibilityHighContrastDarkAqua, CGFloat(0)),
    ])
    func tintFollowsTheAppearance(appearanceName: NSAppearance.Name, expectedRed: CGFloat) throws {
        let background = SettingsConfiguration.Background.tinted(
            light: Color(.sRGB, red: 1, green: 0, blue: 0),
            dark: Color(.sRGB, red: 0, green: 0, blue: 1)
        )
        let tint = try #require(background.tint)
        let appearance = try #require(NSAppearance(named: appearanceName))

        var red: CGFloat?
        appearance.performAsCurrentDrawingAppearance {
            red = tint.nativeColor.usingColorSpace(.sRGB)?.redComponent
        }
        #expect(red == expectedRed)
    }

    @Test("the background survives the initializer and reaches every entry point")
    func backgroundRoundTripsThroughInitializer() {
        let configuration = SettingsConfiguration(style: .toolbar, background: .thickGlass)
        let controller = SettingsWindowController(configuration: configuration) {
            SettingsPage("General", symbol: "gearshape") { Text("general") }
        }
        let settingsScene = SettingsScene(configuration: configuration) {
            SettingsPage("General", symbol: "gearshape") { Text("general") }
        }

        #expect(configuration.style == .toolbar)
        #expect(controller.configuration.background == .thickGlass)
        #expect(settingsScene.configuration.background == .thickGlass)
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

    // MARK: - Search field

    @Test("the search field's visibility defaults to automatic")
    func defaultSearchFieldVisibilityIsAutomatic() {
        #expect(SettingsConfiguration().searchFieldVisibility == .automatic)
        #expect(SettingsConfiguration(searchFieldVisibility: .hidden).searchFieldVisibility == .hidden)
    }

    @Test("automatic shows the field only once a page declares search keywords or items")
    func automaticShowsTheFieldOnlyWithDeclarations() {
        let configuration = SettingsConfiguration(searchFieldVisibility: .automatic)

        #expect(configuration.showsSearchField(hasDeclaredSearchEntries: true))
        #expect(!configuration.showsSearchField(hasDeclaredSearchEntries: false))
    }

    @Test("visible shows the field for page titles alone")
    func visibleShowsTheFieldForPageTitlesAlone() {
        let configuration = SettingsConfiguration(searchFieldVisibility: .visible)

        #expect(configuration.showsSearchField(hasDeclaredSearchEntries: false))
        #expect(configuration.showsSearchField(hasDeclaredSearchEntries: true))
    }

    @Test("hidden never shows the field")
    func hiddenNeverShowsTheField() {
        let configuration = SettingsConfiguration(searchFieldVisibility: .hidden)

        #expect(!configuration.showsSearchField(hasDeclaredSearchEntries: false))
        #expect(!configuration.showsSearchField(hasDeclaredSearchEntries: true))
    }

    @Test("the toolbar style never shows the field")
    func toolbarStyleNeverShowsTheField() {
        for visibility in [Visibility.automatic, .visible, .hidden] {
            let configuration = SettingsConfiguration(style: .toolbar, searchFieldVisibility: visibility)
            #expect(!configuration.showsSearchField(hasDeclaredSearchEntries: true), "\(visibility) showed the field in the toolbar style")
            #expect(!configuration.showsSearchField(hasDeclaredSearchEntries: false), "\(visibility) showed the field in the toolbar style")
        }
    }
}

#endif
