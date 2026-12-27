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
    // wrong on standard output, one `FAILURE:` line each, then a `DONE` line, and exits
    // successfully either way: `#expect(processExitsWith:)` returns no result, and so no output,
    // for a child whose exit condition did not match. A crash fails the test through its exit
    // status; a child ended early with status 0 — as the system ends a test process handling
    // window events on macOS 27.2 — fails it through the missing `DONE`.

    /// Turns a child process's `FAILURE:` lines into issues here, and a missing `DONE` into one.
    private static func expectInOwnProcess(
        _ result: ExitTest.Result?,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard let result else { return }
        let output = String(decoding: result.standardOutputContent, as: UTF8.self)
        let lines = output.split(separator: "\n")
        for line in lines where line.hasPrefix("FAILURE:") {
            Issue.record(Comment(rawValue: String(line)), sourceLocation: sourceLocation)
        }
        if !lines.contains("DONE") {
            Issue.record("the child process ended before finishing its checks", sourceLocation: sourceLocation)
        }
    }

    /// Lets queued main-actor work run until `condition` holds. Yields rather than sleeps, per
    /// the project's rule against real-time waits in window tests.
    private static func waitUntil(_ condition: () -> Bool) async {
        for _ in 0 ..< 10_000 {
            if condition() { return }
            await Task.yield()
        }
    }

    /// Ends the child process after reporting `failures`, which the parent records.
    private nonisolated static func finishChildProcess(failures: [String]) -> Never {
        for failure in failures {
            print("FAILURE: \(failure)")
        }
        print("DONE")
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
        await waitUntil {
            presentedWindow = NSApplication.shared.windows.first {
                !existingWindowIdentifiers.contains(ObjectIdentifier($0))
            }
            return presentedWindow.map(isPresented) ?? false
        }
        // The chrome configurator restyles the window from a main-queue block queued when the
        // window attaches; let that queued work run before anything is checked, or a check could
        // see SwiftUI's own toolbar style and pass whatever the configurator then does.
        for _ in 0 ..< 200 {
            await Task.yield()
        }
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

    @available(macOS 26.0, *)
    private static func searchSidebarSceneFailures() async -> [String] {
        let settingsScene = SettingsScene {
            SettingsSearchFieldInspector.searchablePages()
        }
        guard let window = await presentSettingsScene(settingsScene, until: {
            $0.toolbarStyle == .unified && !SettingsSearchFieldInspector.searchFields(in: $0).isEmpty
        }) else {
            return ["the Settings scene did not present a window"]
        }
        defer { window.close() }

        return SettingsSearchFieldInspector.sidebarSearchFieldFailures(in: window)
    }

    @Test("the sidebar-style scene shows the search field in its sidebar")
    func sidebarSceneShowsTheSearchField() async {
        guard #available(macOS 26.0, *) else { return }

        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            await MainActor.run {} // Hop once so the child's main actor is running.
            let failures = await Self.searchSidebarSceneFailures()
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
        // Monochrome glyphs, as in the window controller's toolbar.
        for toolbarItem in window.toolbar?.items ?? [] where toolbarItem.image?.isTemplate != true {
            failures.append("toolbar item \(toolbarItem.label) image is \(String(describing: toolbarItem.image)), not a template")
        }
        if window.title != "General" {
            failures.append("window title is \(window.title)")
        }

        // Each page sizes the window, which keeps its top edge. Checked as soon as the height
        // moves: a taller page only ever grows the window, so no need to wait out an animation.
        let generalFrame = window.frame
        navigator.navigate(to: "appearance")
        await waitUntil { window.frame.height != generalFrame.height && window.title == "Appearance" }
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

    // MARK: - Glass

    /// What is wrong with the background of a scene, page by page. The standard background goes
    /// through the same checks: it is what shows that they can see a page's fill in a scene.
    @available(macOS 26.0, *)
    private static func backgroundSceneFailures(
        style: SettingsConfiguration.Style,
        background: SettingsConfiguration.Background
    ) async -> [String] {
        let navigator = SettingsNavigator()
        let settingsScene = SettingsScene(
            configuration: SettingsConfiguration(style: style, background: background),
            navigator: navigator
        ) {
            formPage("General", id: "general", rows: 2)
            formPage("Appearance", id: "appearance", rows: 10)
            // Not a whole number of points tall, which leaves room between the page and the
            // title bar in the toolbar style.
            SettingsPage("Fraction", id: "fraction", plainSymbol: "gearshape") {
                SettingsForm { Text("Row").frame(height: 40.25) }
            }
        }
        guard let window = await presentSettingsScene(settingsScene, until: {
            !SettingsBackgroundInspector.pageScrollViews(in: $0).isEmpty
        }) else {
            return ["the Settings scene did not present a window"]
        }
        defer { window.close() }

        var failures: [String] = []
        // The three pages differ in height, which tells them apart: SwiftUI may keep one scroll
        // view for two pages made of the same types.
        func pageHeights() -> [CGFloat] {
            SettingsBackgroundInspector.pageScrollViews(in: window).compactMap { $0.documentView?.frame.height }
        }
        var previousPageHeights: [CGFloat] = []
        for pageIdentifier in ["general", "appearance", "fraction"] {
            navigator.navigate(to: pageIdentifier)
            let expectedTitle = pageIdentifier.capitalized
            await SettingsBackgroundInspector.settle(window) {
                window.title == expectedTitle && !pageHeights().isEmpty && pageHeights() != previousPageHeights
            }
            // The title moves with the page; let the page itself lay out.
            await SettingsBackgroundInspector.settle(window)
            if window.title != expectedTitle {
                failures.append("\(pageIdentifier): the window still shows \(window.title)")
            }

            let sheets = SettingsBackgroundInspector.glassSheets(in: window)
            if sheets.map(\.material) != (background.material.map { [$0] } ?? []) {
                failures.append("\(pageIdentifier): \(sheets.count) sheets of glass under the whole window")
            }
            let pageScrollViews = SettingsBackgroundInspector.pageScrollViews(in: window)
            if pageScrollViews.isEmpty || pageHeights() == previousPageHeights {
                failures.append("\(pageIdentifier): the page is not on screen, or the one before it still is: \(pageHeights())")
            }
            for pageScrollView in pageScrollViews
                where SettingsBackgroundInspector.hasOpaqueFill(pageScrollView) != (background == .standard) {
                failures.append("\(pageIdentifier): the page \(background == .standard ? "has no fill" : "covers the glass")")
            }
            previousPageHeights = pageHeights()
        }
        return failures
    }

    @Test("a tinted sidebar-style scene has no glass, and no page covers the tint")
    func tintedSidebarScene() async {
        guard #available(macOS 26.0, *) else { return }

        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            await MainActor.run {} // Hop once so the child's main actor is running.
            let failures = await Self.backgroundSceneFailures(style: .sidebar, background: .tinted(.indigo))
            Self.finishChildProcess(failures: failures)
        }
        Self.expectInOwnProcess(result)
    }

    @Test("a tinted toolbar-style scene has no glass, and no page covers the tint")
    func tintedToolbarScene() async {
        guard #available(macOS 26.0, *) else { return }

        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            await MainActor.run {} // Hop once so the child's main actor is running.
            let failures = await Self.backgroundSceneFailures(style: .toolbar, background: .tinted(.indigo))
            Self.finishChildProcess(failures: failures)
        }
        Self.expectInOwnProcess(result)
    }

    @Test("a glass sidebar-style scene has one sheet of glass and no page covers it")
    func glassSidebarScene() async {
        guard #available(macOS 26.0, *) else { return }

        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            await MainActor.run {} // Hop once so the child's main actor is running.
            let failures = await Self.backgroundSceneFailures(style: .sidebar, background: .glass)
            Self.finishChildProcess(failures: failures)
        }
        Self.expectInOwnProcess(result)
    }

    @Test("a glass toolbar-style scene has one sheet of glass and no page covers it")
    func glassToolbarScene() async {
        guard #available(macOS 26.0, *) else { return }

        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            await MainActor.run {} // Hop once so the child's main actor is running.
            let failures = await Self.backgroundSceneFailures(style: .toolbar, background: .glass)
            Self.finishChildProcess(failures: failures)
        }
        Self.expectInOwnProcess(result)
    }

    @Test("a sidebar-style scene has no glass and pages with a fill by default")
    func standardSidebarScene() async {
        guard #available(macOS 26.0, *) else { return }

        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            await MainActor.run {} // Hop once so the child's main actor is running.
            let failures = await Self.backgroundSceneFailures(style: .sidebar, background: .standard)
            Self.finishChildProcess(failures: failures)
        }
        Self.expectInOwnProcess(result)
    }

    @Test("a toolbar-style scene has no glass and pages with a fill by default")
    func standardToolbarScene() async {
        guard #available(macOS 26.0, *) else { return }

        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            await MainActor.run {} // Hop once so the child's main actor is running.
            let failures = await Self.backgroundSceneFailures(style: .toolbar, background: .standard)
            Self.finishChildProcess(failures: failures)
        }
        Self.expectInOwnProcess(result)
    }
}

#endif
