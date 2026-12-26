#if Settings && os(macOS)

import AppKit
import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// `windowDidLoad` derives the autosave name from the dynamic type, so giving
/// each scenario its own subclass gives it its own defaults slot. That keeps
/// these tests off the shared `SettingsWindowController` slot — which a host
/// app's real window uses — and out of each other's way.
private final class StoredFrameProbeWindowController: SettingsWindowController {}

private final class FirstLaunchProbeWindowController: SettingsWindowController {}

private final class VanishedScreenProbeWindowController: SettingsWindowController {}

private final class ToolbarAutosaveNameProbeWindowController: SettingsWindowController {}

private final class ToolbarTopLeftProbeWindowController: SettingsWindowController {}

private final class ToolbarOnScreenProbeWindowController: SettingsWindowController {}

@MainActor
@Suite("Settings window frame restoration")
struct SettingsWindowFrameRestorationTests {
    // MARK: - Helpers

    private static func autosaveName(for controllerType: SettingsWindowController.Type) -> String {
        String(describing: controllerType)
    }

    private static func defaultsKey(for autosaveName: String) -> String {
        "NSWindow Frame " + autosaveName
    }

    /// Writes a frame into the defaults slot the controller will read, using a
    /// window built exactly like the controller's own so the stored geometry
    /// round-trips without a style-mask conversion shifting it.
    private static func storeFrame(_ frame: NSRect, under autosaveName: String) {
        let seedWindow = SettingsWindow(
            contentRect: frame,
            styleMask: [.titled, .miniaturizable, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        seedWindow.setFrame(frame, display: false)
        seedWindow.saveFrame(usingName: autosaveName)
    }

    /// A subclass does not inherit the `@SettingsPageBuilder` attribute on the
    /// initializer's parameter, so these tests hand the page list over directly.
    private static func probePages() -> [SettingsPage] {
        [
            SettingsPage("General", id: "general", plainSymbol: "gearshape") {
                Text("General")
            },
        ]
    }

    /// Loads the window the way AppKit does on first display, which is what
    /// runs `windowDidLoad`.
    private static func loadedWindow(of controller: SettingsWindowController) -> NSWindow? {
        controller.window
    }

    // MARK: - Tests

    @Test("a stored frame survives the window load")
    func storedFrameSurvivesWindowLoad() throws {
        let autosaveName = Self.autosaveName(for: StoredFrameProbeWindowController.self)
        let defaultsKey = Self.defaultsKey(for: autosaveName)
        UserDefaults.standard.removeObject(forKey: defaultsKey)
        defer { UserDefaults.standard.removeObject(forKey: defaultsKey) }

        let storedFrame = NSRect(x: 120, y: 180, width: 640, height: 480)
        Self.storeFrame(storedFrame, under: autosaveName)

        let controller = StoredFrameProbeWindowController(pages: Self.probePages)

        let window = try #require(Self.loadedWindow(of: controller))
        #expect(window.frame.origin == storedFrame.origin)
    }

    @Test("a first launch centres the window")
    func firstLaunchCentresWindow() throws {
        let autosaveName = Self.autosaveName(for: FirstLaunchProbeWindowController.self)
        let defaultsKey = Self.defaultsKey(for: autosaveName)
        UserDefaults.standard.removeObject(forKey: defaultsKey)
        defer { UserDefaults.standard.removeObject(forKey: defaultsKey) }

        let controller = FirstLaunchProbeWindowController(pages: Self.probePages)

        let window = try #require(Self.loadedWindow(of: controller))
        let visibleFrame = try #require(window.screen ?? NSScreen.main).visibleFrame
        // `center()` places the window slightly above the vertical midpoint, so
        // only the horizontal axis is a stable assertion.
        #expect(abs(window.frame.midX - visibleFrame.midX) < 1)
    }

    @Test("a frame stored on a vanished screen falls back to centring")
    func vanishedScreenFrameFallsBackToCentring() throws {
        let autosaveName = Self.autosaveName(for: VanishedScreenProbeWindowController.self)
        let defaultsKey = Self.defaultsKey(for: autosaveName)
        UserDefaults.standard.removeObject(forKey: defaultsKey)
        defer { UserDefaults.standard.removeObject(forKey: defaultsKey) }

        Self.storeFrame(NSRect(x: 99_999, y: 99_999, width: 640, height: 480), under: autosaveName)

        let controller = VanishedScreenProbeWindowController(pages: Self.probePages)

        let window = try #require(Self.loadedWindow(of: controller))
        let isOnSomeScreen = NSScreen.screens.contains { $0.frame.intersects(window.frame) }
        #expect(isOnSomeScreen)
    }

    // MARK: - Toolbar style

    private static let toolbarConfiguration = SettingsConfiguration(style: .toolbar)

    /// On glass the window's content runs under the title bar, so its content size is its whole
    /// size; restoring has to come out the same.
    static let toolbarBackgrounds: [SettingsConfiguration.Background] = [.standard, .glass]

    @Test("the toolbar style keeps its frame under a name of its own")
    func toolbarStyleUsesItsOwnAutosaveName() throws {
        let typeName = Self.autosaveName(for: ToolbarAutosaveNameProbeWindowController.self)
        let sidebarDefaultsKey = Self.defaultsKey(for: typeName)
        let toolbarDefaultsKey = Self.defaultsKey(for: "\(typeName).toolbar")
        UserDefaults.standard.removeObject(forKey: toolbarDefaultsKey)
        defer {
            UserDefaults.standard.removeObject(forKey: sidebarDefaultsKey)
            UserDefaults.standard.removeObject(forKey: toolbarDefaultsKey)
        }

        // A sidebar-style frame, wider than any toolbar page, must not reach the toolbar window.
        let sidebarFrame = NSRect(x: 140, y: 160, width: 715, height: 640)
        Self.storeFrame(sidebarFrame, under: typeName)

        let controller = ToolbarAutosaveNameProbeWindowController(configuration: Self.toolbarConfiguration, pages: Self.probePages)

        let window = try #require(Self.loadedWindow(of: controller))
        #expect(window.frameAutosaveName == "\(typeName).toolbar")
        #expect(window.frame.width < sidebarFrame.width)
        #expect(window.frame.origin != sidebarFrame.origin)
    }

    @Test("the toolbar style restores where the window was, not how tall it was", arguments: toolbarBackgrounds)
    func toolbarStyleRestoresOnlyTheTopLeft(background: SettingsConfiguration.Background) throws {
        let typeName = Self.autosaveName(for: ToolbarTopLeftProbeWindowController.self)
        let toolbarAutosaveName = "\(typeName).toolbar"
        let toolbarDefaultsKey = Self.defaultsKey(for: toolbarAutosaveName)
        UserDefaults.standard.removeObject(forKey: toolbarDefaultsKey)
        defer { UserDefaults.standard.removeObject(forKey: toolbarDefaultsKey) }

        // Saved while a much taller page was showing.
        let storedFrame = NSRect(x: 150, y: 120, width: 530, height: 760)
        Self.storeFrame(storedFrame, under: toolbarAutosaveName)

        let controller = ToolbarTopLeftProbeWindowController(
            configuration: SettingsConfiguration(style: .toolbar, background: background),
            pages: Self.probePages
        )

        let window = try #require(Self.loadedWindow(of: controller))
        #expect(window.frame.minX == storedFrame.minX)
        #expect(window.frame.maxY == storedFrame.maxY)
        #expect(window.frame.height < storedFrame.height, "the one-line page should set a short window, got \(window.frame.height) pt")
    }

    @Test("a restored toolbar window taller than the stored one stays on the screen", arguments: toolbarBackgrounds)
    func toolbarStyleRestoredWindowStaysOnScreen(background: SettingsConfiguration.Background) throws {
        let typeName = Self.autosaveName(for: ToolbarOnScreenProbeWindowController.self)
        let toolbarAutosaveName = "\(typeName).toolbar"
        let toolbarDefaultsKey = Self.defaultsKey(for: toolbarAutosaveName)
        UserDefaults.standard.removeObject(forKey: toolbarDefaultsKey)
        defer { UserDefaults.standard.removeObject(forKey: toolbarDefaultsKey) }

        // Saved low on the screen while a very short page was showing.
        let visibleFrame = try #require(NSScreen.main).visibleFrame
        let storedFrame = NSRect(x: visibleFrame.minX + 100, y: visibleFrame.minY + 10, width: 530, height: 60)
        Self.storeFrame(storedFrame, under: toolbarAutosaveName)

        let tallPages = {
            [
                SettingsPage("General", id: "general", plainSymbol: "gearshape") {
                    SettingsForm {
                        Section {
                            ForEach(0 ..< 8, id: \.self) { index in
                                Toggle("Option \(index)", isOn: .constant(true))
                            }
                        }
                    }
                },
            ]
        }
        let controller = ToolbarOnScreenProbeWindowController(
            configuration: SettingsConfiguration(style: .toolbar, background: background),
            pages: tallPages
        )

        let window = try #require(Self.loadedWindow(of: controller))
        #expect(window.frame.height > storedFrame.height)
        #expect(window.frame.minX == storedFrame.minX)
        #expect(window.frame.minY >= visibleFrame.minY, "bottom edge \(window.frame.minY) is below the visible frame's \(visibleFrame.minY)")
    }
}

#endif
