#if Settings && os(macOS)

import AppKit
import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// Its own type so its frame autosave entry stays apart from every other test's.
private final class ToolbarWindowProbeController: SettingsWindowController {}

/// The toolbar style of `SettingsWindowController`: AppKit's `NSTabViewController` tabs, kept in
/// step with the navigator. Tabs are selected through `selectedTabViewItemIndex`, never by
/// clicking — a posted click ends a `swift test` runner on macOS 27.2.
@MainActor
@Suite("Settings toolbar window")
struct SettingsToolbarWindowTests {
    private static let pageIdentifiers = ["general", "appearance", "updates"]

    private static func formPage(_ title: String, id: String, rows: Int) -> SettingsPage {
        SettingsPage(title, id: id, plainSymbol: "gearshape") {
            SettingsForm {
                Section {
                    ForEach(0 ..< rows, id: \.self) { index in
                        Toggle("\(title) \(index)", isOn: .constant(index.isMultiple(of: 2)))
                    }
                }
            }
        }
    }

    private static func probePages() -> [SettingsPage] {
        [
            formPage("General", id: "general", rows: 2),
            formPage("Appearance", id: "appearance", rows: 10),
            formPage("Updates", id: "updates", rows: 1),
        ]
    }

    private static func removeStoredFrames() {
        let typeName = String(describing: ToolbarWindowProbeController.self)
        for autosaveName in [typeName, "\(typeName).toolbar"] {
            UserDefaults.standard.removeObject(forKey: "NSWindow Frame \(autosaveName)")
        }
    }

    /// Opens a toolbar-style window and waits for its toolbar to fill in.
    private static func showToolbarWindow(
        background: SettingsConfiguration.Background = .standard,
        navigator: SettingsNavigator? = nil
    ) async throws -> (controller: SettingsWindowController, window: NSWindow, tabViewController: SettingsTabViewController) {
        removeStoredFrames()
        let controller = ToolbarWindowProbeController(
            configuration: SettingsConfiguration(style: .toolbar, background: background),
            navigator: navigator,
            pages: { probePages() }
        )
        let window = try #require(controller.window)
        let tabViewController = try #require(controller.contentViewController as? SettingsTabViewController)
        // The test hook for time: with no transition, a tab switch resizes the window at once
        // instead of animating it, so nothing has to be waited out.
        tabViewController.transitionOptions = []
        controller.showWindow(nil)
        await waitUntil { window.toolbar?.items.count == pageIdentifiers.count }
        return (controller, window, tabViewController)
    }

    private static func closeWindow(of controller: SettingsWindowController) {
        controller.close()
        removeStoredFrames()
    }

    /// Lets queued main-actor work run until `condition` holds. Yields rather than sleeps: what
    /// a test waits for here is the navigator observation's hop back to the main actor, and
    /// real-time waits in window tests make the system end the runner more often.
    private static func waitUntil(_ condition: () -> Bool) async {
        for _ in 0 ..< 100 {
            if condition() { return }
            await Task.yield()
        }
    }

    /// The window's frame once a page change has been applied. With transitions off (see
    /// `showToolbarWindow`), the resize happens as the tab switches — right after the
    /// navigator's observation hops to the main actor.
    private static func settledFrame(of window: NSWindow, awayFrom previousFrame: NSRect) async -> NSRect {
        await waitUntil { window.frame.height != previousFrame.height }
        return window.frame
    }

    @Test("the toolbar items are the pages, in order")
    func toolbarItemsAreThePagesInOrder() async throws {
        let (controller, window, _) = try await Self.showToolbarWindow()
        defer { Self.closeWindow(of: controller) }

        let toolbarItems = try #require(window.toolbar?.items)
        #expect(toolbarItems.map(\.itemIdentifier.rawValue) == Self.pageIdentifiers)
        #expect(toolbarItems.map(\.label) == ["General", "Appearance", "Updates"])
        #expect(toolbarItems.allSatisfy { $0.image != nil })
        #expect(window.toolbar?.allowsUserCustomization == false)
        if #available(macOS 15.0, *) {
            // On by default; the tabs are the toolbar, so its display mode is not the user's to change.
            #expect(window.toolbar?.allowsDisplayModeCustomization == false)
        }
    }

    @Test("the toolbar is in the preference style and the window cannot be resized")
    func toolbarStyleIsPreferenceAndWindowIsNotResizable() async throws {
        let (controller, window, _) = try await Self.showToolbarWindow()
        defer { Self.closeWindow(of: controller) }

        #expect(window.toolbarStyle == .preference)
        #expect(!window.styleMask.contains(.resizable))
        #expect(!window.styleMask.contains(.fullSizeContentView))
        #expect(window.contentLayoutRect.width == SettingsConfiguration().pageWidth)
    }

    @Test("neither a sidebar toggle nor back and forward controls reach the toolbar")
    func noSidebarToggleOrNavigationControls() async throws {
        let (controller, window, _) = try await Self.showToolbarWindow()
        defer { Self.closeWindow(of: controller) }

        let identifiers = (window.toolbar?.items ?? []).map(\.itemIdentifier.rawValue)
        #expect(Set(identifiers) == Set(Self.pageIdentifiers), "unexpected toolbar items: \(identifiers)")
    }

    @Test("the window opens on the navigator's page without recording a visit to the first one")
    func opensOnTheNavigatorPageWithoutRecordingTheFirstPage() async throws {
        let navigator = SettingsNavigator(initialPageID: "updates")
        let (controller, window, tabViewController) = try await Self.showToolbarWindow(navigator: navigator)
        defer { Self.closeWindow(of: controller) }

        #expect(tabViewController.selectedTabViewItemIndex == 2)
        #expect(window.toolbar?.selectedItemIdentifier?.rawValue == "updates")
        #expect(window.title == "Updates")
        #expect(navigator.visitedPageIDs == ["updates"])
        #expect(!navigator.canGoBack)
    }

    @Test("a navigator change selects the tab and retitles the window", arguments: [SettingsConfiguration.Background.standard, .glass])
    func navigatorChangeSelectsTheTabAndRetitlesTheWindow(background: SettingsConfiguration.Background) async throws {
        let navigator = SettingsNavigator()
        let (controller, window, tabViewController) = try await Self.showToolbarWindow(background: background, navigator: navigator)
        defer { Self.closeWindow(of: controller) }
        #expect(navigator.currentPageID == "general")

        navigator.navigate(to: "appearance")
        await Self.waitUntil { tabViewController.selectedTabViewItemIndex == 1 }

        #expect(tabViewController.selectedTabViewItemIndex == 1)
        #expect(window.toolbar?.selectedItemIdentifier?.rawValue == "appearance")
        #expect(window.title == "Appearance")

        navigator.goBack()
        await Self.waitUntil { tabViewController.selectedTabViewItemIndex == 0 }
        #expect(window.toolbar?.selectedItemIdentifier?.rawValue == "general")
        #expect(navigator.visitedPageIDs == ["general", "appearance"])
    }

    @Test("selecting a tab records a visit")
    func selectingATabRecordsAVisit() async throws {
        let navigator = SettingsNavigator()
        let (controller, _, tabViewController) = try await Self.showToolbarWindow(navigator: navigator)
        defer { Self.closeWindow(of: controller) }

        tabViewController.selectedTabViewItemIndex = 2

        #expect(navigator.currentPageID == "updates")
        #expect(navigator.visitedPageIDs == ["general", "updates"])
        #expect(navigator.canGoBack)
    }

    /// On glass it once opened 8 pt too tall and shrank a moment later, in front of the user.
    @Test("the window opens at the selected page's height", arguments: [SettingsConfiguration.Background.standard, .glass])
    func windowOpensAtTheSelectedPageHeight(background: SettingsConfiguration.Background) async throws {
        let (controller, window, _) = try await Self.showToolbarWindow(background: background)
        defer { Self.closeWindow(of: controller) }

        let generalPage = try #require(Self.probePages().first)
        let measuringController = NSHostingController(
            rootView: SettingsToolbarPage(
                page: generalPage,
                width: SettingsConfiguration().pageWidth,
                maximumHeight: SettingsToolbarPage.maximumHeight(on: nil)
            )
        )
        measuringController.view.layoutSubtreeIfNeeded()
        let expectedHeight = measuringController.view.fittingSize.height

        // The part of the window below the toolbar, which on glass is not the content's height.
        let contentHeight = window.contentLayoutRect.height
        #expect(contentHeight == expectedHeight, "window content \(contentHeight) pt, page \(expectedHeight) pt")
    }

    @Test("glass changes no page's window height", arguments: [SettingsConfiguration.Background.glass, .thickGlass])
    func glassChangesNoPageHeight(background: SettingsConfiguration.Background) async throws {
        /// The window's height on every page, with the navigator walking through them.
        func windowHeights(background: SettingsConfiguration.Background) async throws -> [CGFloat] {
            let navigator = SettingsNavigator()
            let (controller, window, tabViewController) = try await Self.showToolbarWindow(background: background, navigator: navigator)
            defer { Self.closeWindow(of: controller) }
            var heights = [window.frame.height]
            for (index, pageIdentifier) in Self.pageIdentifiers.enumerated().dropFirst() {
                let previousFrame = window.frame
                navigator.navigate(to: pageIdentifier)
                await Self.waitUntil { tabViewController.selectedTabViewItemIndex == index }
                heights.append(await Self.settledFrame(of: window, awayFrom: previousFrame).height)
            }
            return heights
        }

        let standardHeights = try await windowHeights(background: .standard)
        let glassHeights = try await windowHeights(background: background)
        #expect(Set(standardHeights).count == Self.pageIdentifiers.count, "the pages no longer differ in height: \(standardHeights)")
        #expect(glassHeights == standardHeights)
    }

    @Test("every toolbar icon is a monochrome template, badges and tints included")
    func toolbarIconsAreMonochromeTemplates() async throws {
        Self.removeStoredFrames()
        let controller = ToolbarWindowProbeController(
            configuration: SettingsConfiguration(style: .toolbar),
            pages: {
                [
                    SettingsPage("General", id: "general", symbol: "gearshape", tint: .blue) { Text("general") },
                    SettingsPage("Theme", id: "theme", plainSymbol: "paintpalette", tint: .purple) { Text("theme") },
                    SettingsPage("Beta", id: "beta", icon: .text("β", tint: .orange)) { Text("beta") },
                    SettingsPage("About", id: "about", icon: .image(Image(systemName: "info.circle.fill"))) { Text("about") },
                ]
            }
        )
        defer { Self.closeWindow(of: controller) }
        let window = try #require(controller.window)
        controller.showWindow(nil)
        await Self.waitUntil { window.toolbar?.items.count == 4 }

        // What the user sees is the toolbar item's image, not the tab view item's: check that.
        let toolbarItems = try #require(window.toolbar?.items)
        #expect(toolbarItems.count == 4)
        for toolbarItem in toolbarItems {
            #expect(toolbarItem.image?.isTemplate == true, "\(toolbarItem.itemIdentifier.rawValue) is not a template image")
        }
    }

    @Test("the window takes each page's height and keeps its top edge", arguments: [SettingsConfiguration.Background.standard, .glass])
    func windowTakesEachPageHeightWithItsTopEdgeFixed(background: SettingsConfiguration.Background) async throws {
        let navigator = SettingsNavigator()
        let (controller, window, _) = try await Self.showToolbarWindow(background: background, navigator: navigator)
        defer { Self.closeWindow(of: controller) }

        let generalFrame = window.frame

        navigator.navigate(to: "appearance")
        let appearanceFrame = await Self.settledFrame(of: window, awayFrom: generalFrame)
        #expect(appearanceFrame.height > generalFrame.height, "general \(generalFrame.height) pt, appearance \(appearanceFrame.height) pt")
        #expect(appearanceFrame.maxY == generalFrame.maxY)
        #expect(appearanceFrame.width == generalFrame.width)

        navigator.navigate(to: "updates")
        let updatesFrame = await Self.settledFrame(of: window, awayFrom: appearanceFrame)
        #expect(updatesFrame.height < generalFrame.height, "general \(generalFrame.height) pt, updates \(updatesFrame.height) pt")
        #expect(updatesFrame.maxY == generalFrame.maxY)
    }
}

#endif
