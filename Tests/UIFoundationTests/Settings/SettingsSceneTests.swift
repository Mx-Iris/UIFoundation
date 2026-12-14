#if Settings && os(macOS)

import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

@MainActor
@Suite("Settings scene")
struct SettingsSceneTests {
    @Test("defaults select the first page and retain configuration")
    func defaultsSelectFirstPageAndRetainConfiguration() {
        let configuration = SettingsConfiguration(
            sidebarIconSize: 15,
            showsNavigationControls: false
        )
        let settingsScene = SettingsScene(configuration: configuration) {
            SettingsPage("General", id: "general", symbol: "gearshape") { Text("general") }
            SettingsPage("Updates", id: "updates", symbol: "arrow.down.circle") { Text("updates") }
        }

        #expect(settingsScene.configuration.sidebarIconSize == 15)
        #expect(!settingsScene.configuration.showsNavigationControls)
        #expect(settingsScene.navigator.currentPageID == "general")
    }

    @Test("a provided navigator remains the scene's single navigation state")
    func providedNavigatorRemainsSingleNavigationState() {
        let navigator = SettingsNavigator(initialPageID: "updates")
        let settingsScene = SettingsScene(navigator: navigator) {
            SettingsPage("General", id: "general", symbol: "gearshape") { Text("general") }
            SettingsPage("Updates", id: "updates", symbol: "arrow.down.circle") { Text("updates") }
        }

        #expect(settingsScene.navigator === navigator)
        #expect(settingsScene.navigator.currentPageID == "updates")
    }

    @Test("macOS 26 AppKit can host the public scene directly")
    func macOS26AppKitCanHostPublicSceneDirectly() {
        guard #available(macOS 26.0, *) else { return }

        let settingsScene = SettingsScene {
            SettingsPage("General", id: "general", symbol: "gearshape") { Text("general") }
        }
        let representation = NSHostingSceneRepresentation {
            settingsScene
        }

        _ = representation.environment.openSettings
    }

    // MARK: - Presenting the scene

    // A scene representation added to the application cannot be removed, and with two Settings
    // scenes registered `openSettings()` opens the first one's window — so a test that presents
    // a scene runs in a process of its own, through an exit test. The child reports what went
    // wrong on standard output, one `FAILURE:` line each, and exits successfully either way:
    // `#expect(processExitsWith:)` returns no result, and so no output, for a child whose exit
    // condition did not match. A crash in the child still fails the test.

    /// Turns a child process's `FAILURE:` lines into issues here.
    private static func expectInOwnProcess(
        _ result: ExitTest.Result?,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard let result else { return }
        let output = String(decoding: result.standardOutputContent, as: UTF8.self)
        for line in output.split(separator: "\n") where line.hasPrefix("FAILURE:") {
            Issue.record(Comment(rawValue: String(line)), sourceLocation: sourceLocation)
        }
    }

    /// Ends the child process after reporting `failures`, which the parent records.
    private nonisolated static func finishChildProcess(failures: [String]) -> Never {
        for failure in failures {
            print("FAILURE: \(failure)")
        }
        fflush(stdout)
        exit(EXIT_SUCCESS)
    }

    /// Registers `settingsScene`, opens it and waits for a window that satisfies `isPresented`.
    @available(macOS 26.0, *)
    private static func presentSettingsScene(
        _ settingsScene: SettingsScene,
        until isPresented: (NSWindow) -> Bool
    ) async -> NSWindow? {
        let existingWindowIdentifiers = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        let representation = NSHostingSceneRepresentation {
            settingsScene
        }
        NSApplication.shared.addSceneRepresentation(representation)
        representation.environment.openSettings()

        var presentedWindow: NSWindow?
        for _ in 0 ..< 50 {
            presentedWindow = NSApplication.shared.windows.first {
                !existingWindowIdentifiers.contains(ObjectIdentifier($0))
            }
            if let presentedWindow, isPresented(presentedWindow) { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        try? await Task.sleep(for: .milliseconds(200))
        return presentedWindow
    }

    @available(macOS 26.0, *)
    private static func sidebarSceneFailures() async -> [String] {
        let settingsScene = SettingsScene {
            SettingsPage("General", id: "general", symbol: "gearshape") { Text("general") }
            SettingsPage("Updates", id: "updates", symbol: "arrow.down.circle") { Text("updates") }
        }
        guard let window = await presentSettingsScene(settingsScene, until: { $0.toolbarStyle == .unified }) else {
            return ["the Settings scene did not present a window"]
        }
        defer { window.close() }

        var failures: [String] = []
        if window.toolbarStyle != .unified {
            failures.append("expected an inline title and toolbar, got raw style \(window.toolbarStyle.rawValue)")
        }
        return failures
    }

    @Test("the native settings scene keeps the title and toolbar inline")
    func nativeSettingsSceneUsesUnifiedToolbarStyle() async {
        guard #available(macOS 26.0, *) else { return }

        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            await MainActor.run {} // Hop once so the child's main actor is running.
            let failures = await Self.sidebarSceneFailures()
            Self.finishChildProcess(failures: failures)
        }
        Self.expectInOwnProcess(result)
    }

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

    @available(macOS 26.0, *)
    private static func toolbarSceneFailures() async -> [String] {
        let navigator = SettingsNavigator()
        let settingsScene = SettingsScene(configuration: SettingsConfiguration(style: .toolbar), navigator: navigator) {
            formPage("General", id: "general", rows: 2)
            formPage("Appearance", id: "appearance", rows: 10)
        }
        guard let window = await presentSettingsScene(settingsScene, until: {
            $0.toolbarStyle == .preference && $0.toolbar?.items.count == 2
        }) else {
            return ["the Settings scene did not present a window"]
        }
        defer { window.close() }

        var failures: [String] = []

        // The preference toolbar style, and a window the user cannot resize.
        if window.toolbarStyle != .preference {
            failures.append("expected the preference toolbar style, got raw style \(window.toolbarStyle.rawValue)")
        }
        if window.styleMask.contains(.resizable) {
            failures.append("the window is resizable")
        }

        // One toolbar tab per page, and the selected page's title on the window.
        let labels = (window.toolbar?.items ?? []).map(\.label)
        if labels != ["General", "Appearance"] {
            failures.append("toolbar items are \(labels)")
        }
        if window.title != "General" {
            failures.append("window title is \(window.title)")
        }

        // Each page sizes the window, which keeps its top edge.
        let generalFrame = window.frame
        navigator.navigate(to: "appearance")
        for _ in 0 ..< 50 where window.frame.height == generalFrame.height {
            try? await Task.sleep(for: .milliseconds(20))
        }
        try? await Task.sleep(for: .milliseconds(300))
        if !(window.frame.height > generalFrame.height) {
            failures.append("general \(generalFrame.height) pt, appearance \(window.frame.height) pt")
        }
        if window.frame.maxY != generalFrame.maxY {
            failures.append("top edge moved from \(generalFrame.maxY) to \(window.frame.maxY)")
        }
        if window.title != "Appearance" {
            failures.append("window title after navigating is \(window.title)")
        }
        return failures
    }

    @Test("the toolbar-style scene shows its pages as preference toolbar tabs that size the window")
    func toolbarSceneShowsPreferenceTabsThatSizeTheWindow() async {
        guard #available(macOS 26.0, *) else { return }

        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            await MainActor.run {} // Hop once so the child's main actor is running.
            let failures = await Self.toolbarSceneFailures()
            Self.finishChildProcess(failures: failures)
        }
        Self.expectInOwnProcess(result)
    }
}

#endif
