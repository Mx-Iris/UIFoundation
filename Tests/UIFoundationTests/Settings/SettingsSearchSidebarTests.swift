#if Settings && os(macOS)

import AppKit
import Observation
import OSToolbox
import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// The sidebar style's search: the field, the results that replace the page list, and what
/// opening a result does to the navigator and the detail pane.
///
/// Every window is a real `SettingsRootView` in an `NSHostingController`. Nothing is clicked or
/// typed: the tests write the search session's query and selection, which is what the search
/// field and the results list write.
@MainActor
@Suite("Settings search sidebar")
struct SettingsSearchSidebarTests {
    // MARK: - The field

    @Test("the search field sits in the sidebar, and the toolbar keeps the items it had")
    func searchFieldSitsInTheSidebarNotTheToolbar() async throws {
        let fixture = await SidebarFixture.make(searchFieldVisibility: .visible)
        defer { fixture.close() }
        let fixtureWithoutField = await SidebarFixture.make(searchFieldVisibility: .hidden)
        defer { fixtureWithoutField.close() }

        await fixture.yield(until: { !fixture.searchFields().isEmpty })

        let searchFields = fixture.searchFields()
        #expect(searchFields.count == 1, "expected one search field, found \(searchFields.count)")
        #expect(fixtureWithoutField.searchFields().isEmpty, "a window with the field hidden has one anyway")

        let sidebarWidth = try #require(fixture.sidebarWidth(), "the sidebar column was never found")
        #expect(sidebarWidth == SidebarFixture.sidebarWidth, "the search field cost the sidebar its width: \(sidebarWidth)")
        for searchField in searchFields {
            let frameInWindow = searchField.convert(searchField.bounds, to: nil)
            #expect(
                frameInWindow.minX >= 0 && frameInWindow.maxX <= sidebarWidth,
                "the search field at \(frameInWindow) is outside the \(sidebarWidth) pt sidebar"
            )
        }

        let toolbarItemIdentifiers = fixture.toolbarItemIdentifiers()
        #expect(!toolbarItemIdentifiers.isEmpty, "no toolbar items at all — the window has not the shape the test assumes")
        #expect(
            toolbarItemIdentifiers == fixtureWithoutField.toolbarItemIdentifiers(),
            "the search field changed the toolbar: \(toolbarItemIdentifiers) against \(fixtureWithoutField.toolbarItemIdentifiers())"
        )
    }

    @Test("a non-empty query lists the results in place of the pages")
    func nonEmptyQueryShowsResultsInsteadOfPages() async throws {
        let fixture = await SidebarFixture.make()
        defer { fixture.close() }
        let expectedResults = SettingsSearchIndex(pages: fixture.pages).results(for: "font")
        try #require(expectedResults.count == 3 && fixture.pages.count == 4, "the fixture no longer tells results from pages")

        #expect(fixture.sidebarRowCount() == fixture.pages.count, "before searching the sidebar lists \(String(describing: fixture.sidebarRowCount())) rows")

        fixture.session.query = "font"
        await fixture.yield(until: { fixture.sidebarRowCount() == expectedResults.count })

        #expect(
            fixture.sidebarRowCount() == expectedResults.count,
            "the sidebar lists \(String(describing: fixture.sidebarRowCount())) rows for \(expectedResults.count) results"
        )
    }

    // MARK: - Opening a result

    @Test("opening an item on another page records one visit")
    func openingAResultOnAnotherPageRecordsOneVisit() async throws {
        let fixture = await SidebarFixture.make(initialPageID: "general")
        defer { fixture.close() }

        try await fixture.select(SidebarFixture.fontSizeResultID, forQuery: "font size")
        await fixture.yield(until: { fixture.navigator.currentPageID == "editor" })
        await fixture.yield(times: 20)

        #expect(fixture.navigator.currentPageID == "editor")
        #expect(fixture.navigator.visitedPageIDs == ["general", "editor"], "history is \(fixture.navigator.visitedPageIDs)")
        #expect(fixture.navigator.currentHistoryIndex == 1)
    }

    @Test("opening an item on the page already on screen adds no visit but reveals the item")
    func openingAResultOnTheCurrentPageAddsNoVisitButReveals() async throws {
        let fixture = await SidebarFixture.make(initialPageID: "editor")
        defer { fixture.close() }
        await fixture.yield(until: { fixture.formScrollView() != nil })
        #expect(!fixture.isFontSizeTargetVisible(), "the target is visible before the reveal: \(String(describing: fixture.recorder.fontSizeFrameInWindow))")

        try await fixture.select(SidebarFixture.fontSizeResultID, forQuery: "font size")
        await fixture.yield(until: { fixture.isFontSizeTargetVisible() && fixture.session.revealRequest == nil })

        #expect(fixture.navigator.visitedPageIDs == ["editor"], "history is \(fixture.navigator.visitedPageIDs)")
        #expect(
            fixture.isFontSizeTargetVisible(),
            "target frame \(String(describing: fixture.recorder.fontSizeFrameInWindow)); documentVisibleRect \(String(describing: fixture.formScrollView()?.documentVisibleRect))"
        )
        #expect(fixture.recorder.fontSizeHighlightCount == 1, "highlighted \(fixture.recorder.fontSizeHighlightCount) times")
        #expect(fixture.session.revealRequest == nil, "the request outlived its reveal")
    }

    @Test("opening a page result opens the page and asks for no reveal")
    func openingAPageResultMakesNoRevealRequest() async throws {
        let fixture = await SidebarFixture.make(initialPageID: "general")
        defer { fixture.close() }

        let fontsPageResultID = SettingsSearchResult.ID(pageID: "fonts", itemID: nil)
        try await fixture.select(fontsPageResultID, forQuery: "fonts")
        #expect(fixture.session.revealRequest == nil, "a page result made a reveal request")
        await fixture.yield(until: { fixture.navigator.currentPageID == "fonts" })

        #expect(fixture.navigator.visitedPageIDs == ["general", "fonts"], "history is \(fixture.navigator.visitedPageIDs)")
        #expect(fixture.session.revealRequest == nil)
    }

    @Test("Return opens the first result every time, also when it is selected already")
    func submittingTwiceOpensTheFirstResultTwice() async throws {
        let fixture = await SidebarFixture.make(initialPageID: "general")
        defer { fixture.close() }
        let searchIndex = SettingsSearchIndex(pages: fixture.pages)
        let expectedResults = searchIndex.results(for: "font")
        try #require(expectedResults.first?.id == SidebarFixture.fontSizeResultID, "\"font\" no longer finds Font Size first")

        fixture.session.query = "font"
        await fixture.yield(until: { fixture.sidebarRowCount() == expectedResults.count })
        try #require(fixture.sidebarRowCount() == expectedResults.count, "the results never replaced the pages")

        // Return, ⌘[, Return: what the search field's submit action and the back button do.
        fixture.session.openFirstResult(in: searchIndex, with: fixture.navigator)
        await fixture.yield(until: { fixture.navigator.currentPageID == "editor" && fixture.session.revealRequest == nil })
        try #require(fixture.navigator.currentPageID == "editor", "the first Return opened nothing")

        #expect(fixture.navigator.goBack() == "general")
        await fixture.yield(until: { fixture.window.title.contains("General") })

        fixture.session.openFirstResult(in: searchIndex, with: fixture.navigator)
        await fixture.yield(until: {
            fixture.navigator.currentPageID == "editor" && fixture.recorder.fontSizeHighlightCount == 2
        })

        #expect(
            fixture.navigator.currentPageID == "editor",
            "the second Return left the window on \(String(describing: fixture.navigator.currentPageID))"
        )
        #expect(fixture.navigator.visitedPageIDs == ["general", "editor"], "history is \(fixture.navigator.visitedPageIDs)")
        #expect(fixture.recorder.fontSizeHighlightCount == 2, "highlighted \(fixture.recorder.fontSizeHighlightCount) times")
    }

    @Test("changing the query clears the result selection")
    func changingTheQueryClearsTheResultSelection() async throws {
        let fixture = await SidebarFixture.make(initialPageID: "general")
        defer { fixture.close() }

        let fontSmoothingResultID = SettingsSearchResult.ID(pageID: "appearance", itemID: "appearance.fontSmoothing")
        try await fixture.select(fontSmoothingResultID, forQuery: "font")
        await fixture.yield(until: { fixture.navigator.currentPageID == "appearance" })
        #expect(fixture.session.selectedResultID == fontSmoothingResultID)

        fixture.session.query = "font s"
        #expect(fixture.session.selectedResultID == nil, "the selection survived the query change")
        await fixture.yield(times: 20)

        #expect(fixture.session.selectedResultID == nil, "the selection came back after the query change")
        #expect(fixture.sidebarSelectedRow() == -1, "the results list still selects row \(String(describing: fixture.sidebarSelectedRow()))")
        #expect(fixture.navigator.visitedPageIDs == ["general", "appearance"], "history is \(fixture.navigator.visitedPageIDs)")
    }

    @Test("clearing the query brings back the page list, selecting the page opened")
    func clearingTheQueryRestoresThePageListAndSelection() async throws {
        let fixture = await SidebarFixture.make(initialPageID: "general")
        defer { fixture.close() }

        try await fixture.select(SidebarFixture.fontSizeResultID, forQuery: "font size")
        await fixture.yield(until: { fixture.navigator.currentPageID == "editor" })

        fixture.session.query = ""
        await fixture.yield(until: {
            fixture.sidebarRowCount() == fixture.pages.count && fixture.sidebarSelectedRow() == 1
        })

        #expect(fixture.sidebarRowCount() == fixture.pages.count, "the sidebar lists \(String(describing: fixture.sidebarRowCount())) rows")
        #expect(fixture.sidebarSelectedRow() == 1, "the page list selects row \(String(describing: fixture.sidebarSelectedRow())), not Editor")
        #expect(fixture.navigator.currentPageID == "editor")
        #expect(fixture.navigator.visitedPageIDs == ["general", "editor"], "history is \(fixture.navigator.visitedPageIDs)")
    }

    // MARK: - Revealing

    @Test("an item on another page is revealed right after its page opens")
    func revealRunsRightAfterNavigatingToAnotherPage() async throws {
        let fixture = await SidebarFixture.make(initialPageID: "general")
        defer { fixture.close() }

        try await fixture.select(SidebarFixture.fontSizeResultID, forQuery: "font size")
        await fixture.yield(until: { fixture.isFontSizeTargetVisible() && fixture.session.revealRequest == nil })

        #expect(fixture.navigator.currentPageID == "editor")
        #expect(
            fixture.isFontSizeTargetVisible(),
            "target frame \(String(describing: fixture.recorder.fontSizeFrameInWindow)); documentVisibleRect \(String(describing: fixture.formScrollView()?.documentVisibleRect))"
        )
        #expect(fixture.recorder.fontSizeHighlightCount == 1, "highlighted \(fixture.recorder.fontSizeHighlightCount) times")
        #expect(fixture.session.revealRequest == nil, "the request outlived its reveal")
    }

    @Test("going back and forward after a reveal does not reveal again")
    func goingBackAfterARevealDoesNotRevealAgain() async throws {
        let fixture = await SidebarFixture.make(initialPageID: "general")
        defer { fixture.close() }

        try await fixture.select(SidebarFixture.fontSizeResultID, forQuery: "font size")
        await fixture.yield(until: { fixture.isFontSizeTargetVisible() && fixture.session.revealRequest == nil })
        try #require(fixture.isFontSizeTargetVisible(), "the first reveal never happened")
        try #require(fixture.recorder.fontSizeHighlightCount == 1)

        #expect(fixture.navigator.goBack() == "general")
        await fixture.yield(until: { fixture.window.title.contains("General") })
        fixture.recorder.fontSizeFrameInWindow = nil

        #expect(fixture.navigator.goForward() == "editor")
        await fixture.yield(until: { fixture.window.title.contains("Editor") && fixture.formScrollView() != nil })
        await fixture.yield(times: 40)

        #expect(!fixture.isFontSizeTargetVisible(), "the item was revealed again: \(String(describing: fixture.recorder.fontSizeFrameInWindow))")
        #expect(fixture.recorder.fontSizeHighlightCount == 1, "highlighted \(fixture.recorder.fontSizeHighlightCount) times")
        #expect(fixture.session.revealRequest == nil)
    }

    // MARK: - Every host

    // The fixture above hosts the root view in an `NSHostingController` of its own. These two
    // build the window the way a host does, with the default configuration, so the field has to
    // come from the declarations alone. `SettingsSceneTests.sidebarSceneShowsTheSearchField`
    // covers the third entry point, in a process of its own.

    @Test("the settings window controller shows the search field in its sidebar")
    func windowControllerShowsTheSearchField() async throws {
        let controller = SettingsWindowController {
            SettingsSearchFieldInspector.searchablePages()
        }
        let window = try #require(controller.window, "the controller loaded no window")
        window.orderBack(nil)
        defer { controller.close() }

        await SettingsSearchFieldInspector.yield(in: window, until: {
            !SettingsSearchFieldInspector.searchFields(in: window).isEmpty
        })

        let failures = SettingsSearchFieldInspector.sidebarSearchFieldFailures(in: window)
        #expect(failures.isEmpty, "\(failures)")
    }

    @Test("a root view embedded in a host's own view, with no SwiftUI toolbar, shows the search field")
    func embeddedRootViewShowsTheSearchField() async throws {
        let hostingView = NSHostingView(rootView: SettingsRootView {
            SettingsSearchFieldInspector.searchablePages()
        })
        // Nothing of the root view reaches the window's toolbar: the field has to stand on its own.
        hostingView.sceneBridgingOptions = []
        hostingView.translatesAutoresizingMaskIntoConstraints = false

        let hostContentView = NSView(frame: NSRect(x: 0, y: 0, width: 715, height: 400))
        hostContentView.addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: hostContentView.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: hostContentView.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: hostContentView.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: hostContentView.bottomAnchor),
        ])

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 715, height: 400),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hostContentView
        window.orderBack(nil)
        defer {
            window.orderOut(nil)
            window.close()
        }

        await SettingsSearchFieldInspector.yield(in: window, until: {
            !SettingsSearchFieldInspector.searchFields(in: window).isEmpty
        })

        #expect(window.toolbar == nil, "the host's window has a toolbar after all: \(String(describing: window.toolbar?.items.map(\.itemIdentifier.rawValue)))")
        let failures = SettingsSearchFieldInspector.sidebarSearchFieldFailures(in: window)
        #expect(failures.isEmpty, "\(failures)")
    }
}

// MARK: - Inspecting a host's window

/// Finds the settings sidebar's search field in a window built by any entry point. Internal, not
/// private: `SettingsSceneTests` checks the scene's window with it.
@MainActor
enum SettingsSearchFieldInspector {
    /// Two pages, one declaring an item, so the default `.automatic` visibility shows the field.
    static func searchablePages() -> [SettingsPage] {
        [
            SettingsPage("General", id: "general", symbol: "gearshape") {
                Text("general")
            }
            .searchItems {
                SettingsSearchItem("Launch at Login", id: "general.launchAtLogin")
            },
            SettingsPage("Updates", id: "updates", symbol: "arrow.down.circle") {
                Text("updates")
            },
        ]
    }

    /// Visible search fields anywhere in the window, the titlebar and toolbar included.
    static func searchFields(in window: NSWindow) -> [NSSearchField] {
        guard let frameView = window.contentView?.superview else { return [] }
        var found: [NSSearchField] = []
        func walk(_ view: NSView) {
            if let searchField = view as? NSSearchField, !searchField.isHiddenOrHasHiddenAncestor {
                found.append(searchField)
            }
            view.subviews.forEach(walk)
        }
        walk(frameView)
        return found
    }

    /// The settings split view's sidebar column. The windows checked here hold one split view.
    static func sidebarColumnView(in window: NSWindow) -> NSView? {
        guard let contentView = window.contentView else { return nil }
        var found: NSSplitViewController?
        func walk(_ view: NSView) {
            if found != nil { return }
            if let splitView = view as? NSSplitView, let controller = splitView.delegate as? NSSplitViewController {
                found = controller
                return
            }
            view.subviews.forEach(walk)
        }
        walk(contentView)
        return found?.splitViewItems.first?.viewController.view
    }

    /// What is wrong with the window's search field: there should be exactly one, horizontally
    /// inside the sidebar column. Empty when nothing is.
    static func sidebarSearchFieldFailures(in window: NSWindow) -> [String] {
        let searchFields = searchFields(in: window)
        guard searchFields.count == 1, let searchField = searchFields.first else {
            return ["expected one search field, found \(searchFields.count)"]
        }
        guard let sidebarColumnView = sidebarColumnView(in: window) else {
            return ["the sidebar column was never found"]
        }
        let sidebarFrameInWindow = sidebarColumnView.convert(sidebarColumnView.bounds, to: nil)
        let searchFieldFrameInWindow = searchField.convert(searchField.bounds, to: nil)
        guard searchFieldFrameInWindow.minX >= sidebarFrameInWindow.minX,
              searchFieldFrameInWindow.maxX <= sidebarFrameInWindow.maxX
        else {
            return ["the search field at \(searchFieldFrameInWindow) is outside the sidebar at \(sidebarFrameInWindow)"]
        }
        return []
    }

    /// Yields rather than sleeps, laying the window out each turn as its display cycle would.
    static func yield(in window: NSWindow, until condition: () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            await Task.yield()
            window.contentView?.layoutSubtreeIfNeeded()
        }
    }
}

// MARK: - Fixture

@MainActor
private struct SidebarFixture {
    static let sidebarWidth: CGFloat = 185
    static let fontSizeResultID = SettingsSearchResult.ID(pageID: "editor", itemID: "editor.fontSize")

    let window: NSWindow
    let hostingView: NSView
    let navigator: SettingsNavigator
    let session: SettingsSearchSession
    let pages: [SettingsPage]
    let recorder: SidebarTestRecorder

    static func make(
        initialPageID: SettingsPage.ID = "general",
        searchFieldVisibility: Visibility = .automatic
    ) async -> SidebarFixture {
        let recorder = SidebarTestRecorder()
        let pages = makePages(recorder: recorder)
        let navigator = SettingsNavigator(initialPageID: initialPageID)
        let session = SettingsSearchSession()
        let rootView = SettingsRootView(
            configuration: SettingsConfiguration(sidebarWidth: sidebarWidth, searchFieldVisibility: searchFieldVisibility),
            navigator: navigator,
            searchSession: session,
            pages: { pages }
        )
        .environment(\.settingsSearchHighlightClock, ImmediateTestClock())
        // Scroll without animation: in a window nobody looks at, an animated scroll never moves
        // at all (measured on macOS 27.2 for SettingsSearchRevealTests).
        .environment(\._accessibilityReduceMotion, true)

        let hostingController = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: hostingController)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 715, height: 400))
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.orderBack(nil)
        hostingController.view.layoutSubtreeIfNeeded()

        let fixture = SidebarFixture(
            window: window,
            hostingView: hostingController.view,
            navigator: navigator,
            session: session,
            pages: pages,
            recorder: recorder
        )
        await fixture.yield(until: {
            fixture.sidebarRowCount() == pages.count && !fixture.toolbarItemIdentifiers().isEmpty
        })
        return fixture
    }

    private static func makePages(recorder: SidebarTestRecorder) -> [SettingsPage] {
        [
            SettingsPage("General", id: "general", symbol: "gearshape") {
                SidebarTestGeneralPage()
            }
            .searchItems {
                SettingsSearchItem("Launch at Login", id: "general.launchAtLogin")
            },
            SettingsPage("Editor", id: "editor", symbol: "text.alignleft") {
                SidebarTestEditorPage(recorder: recorder)
            }
            .searchItems {
                SettingsSearchItem("Font Size", id: "editor.fontSize", keywords: ["zoom"])
                SettingsSearchItem("Tab Width", id: "editor.tabWidth")
            },
            SettingsPage("Appearance", id: "appearance", symbol: "paintpalette") {
                Text("appearance")
            }
            .searchKeywords(["theme"])
            .searchItems {
                SettingsSearchItem("Font Smoothing", id: "appearance.fontSmoothing")
            },
            SettingsPage("Fonts", id: "fonts", symbol: "textformat") {
                Text("fonts")
            },
        ]
    }

    func close() {
        window.orderOut(nil)
        window.close()
    }

    /// Types `query` and selects `resultID` among its results, as the field and the list would.
    func select(_ resultID: SettingsSearchResult.ID, forQuery query: String) async throws {
        let expectedResults = SettingsSearchIndex(pages: pages).results(for: query)
        try #require(expectedResults.contains { $0.id == resultID }, "\"\(query)\" does not find \(resultID)")
        session.query = query
        await yield(until: { sidebarRowCount() == expectedResults.count })
        try #require(sidebarRowCount() == expectedResults.count, "the results never replaced the pages")
        session.selectedResultID = resultID
    }

    // Yield rather than sleep: real-time waits in window tests make the system end the runner
    // more often. Each turn also lays the window out, as its display cycle would: a scroll issued
    // without animation lands only on the next layout (measured on macOS 27.2).
    func yield(until condition: () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            await Task.yield()
            hostingView.layoutSubtreeIfNeeded()
        }
    }

    func yield(times count: Int) async {
        for _ in 0 ..< count {
            await Task.yield()
            hostingView.layoutSubtreeIfNeeded()
        }
    }

    // MARK: Reading the window

    private func splitViewController() -> NSSplitViewController? {
        var found: NSSplitViewController?
        func walk(_ view: NSView) {
            if found != nil { return }
            if let splitView = view as? NSSplitView, let controller = splitView.delegate as? NSSplitViewController {
                found = controller
                return
            }
            view.subviews.forEach(walk)
        }
        walk(hostingView)
        return found
    }

    private func sidebarColumnView() -> NSView? {
        splitViewController()?.splitViewItems.first?.viewController.view
    }

    private func detailColumnView() -> NSView? {
        guard let items = splitViewController()?.splitViewItems, items.count > 1 else { return nil }
        return items.last?.viewController.view
    }

    func sidebarWidth() -> CGFloat? {
        sidebarColumnView()?.frame.width
    }

    /// The table behind the sidebar's `List` — the page list or the results, whichever is shown.
    func sidebarTableView() -> NSTableView? {
        guard let sidebarColumnView = sidebarColumnView() else { return nil }
        return Self.firstDescendant(of: sidebarColumnView, ofType: NSTableView.self)
    }

    func sidebarRowCount() -> Int? {
        sidebarTableView()?.numberOfRows
    }

    func sidebarSelectedRow() -> Int? {
        sidebarTableView()?.selectedRow
    }

    /// Search fields anywhere in the window, the titlebar and toolbar included.
    func searchFields() -> [NSSearchField] {
        SettingsSearchFieldInspector.searchFields(in: window)
    }

    /// The toolbar's items, by kind. SwiftUI names the items it makes for a `ToolbarItem` with a
    /// fresh UUID per window (measured on macOS 27.2), so those compare as one placeholder; a
    /// search item is named for what it is.
    func toolbarItemIdentifiers() -> [String] {
        (window.toolbar?.items ?? []).map { item in
            if item is NSSearchToolbarItem {
                return "search: \(item.itemIdentifier.rawValue)"
            }
            if UUID(uuidString: item.itemIdentifier.rawValue) != nil {
                return "<per-window identifier>"
            }
            return item.itemIdentifier.rawValue
        }
    }

    /// The scroll view behind the Editor page's grouped form: the tallest document in the detail column.
    func formScrollView() -> NSScrollView? {
        guard let detailColumnView = detailColumnView() else { return nil }
        var scrollViews: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scrollView = view as? NSScrollView {
                scrollViews.append(scrollView)
            }
            view.subviews.forEach(walk)
        }
        walk(detailColumnView)
        return scrollViews
            .filter { ($0.documentView?.frame.height ?? 0) > 1000 }
            .max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }

    /// The Font Size row lies inside the window.
    func isFontSizeTargetVisible() -> Bool {
        guard let frameInWindow = recorder.fontSizeFrameInWindow, !frameInWindow.isEmpty else { return false }
        return frameInWindow.minY >= 0 && frameInWindow.maxY <= hostingView.bounds.height
    }

    private static func firstDescendant<Descendant: NSView>(of view: NSView, ofType descendantType: Descendant.Type) -> Descendant? {
        if let match = view as? Descendant { return match }
        for subview in view.subviews {
            if let match = firstDescendant(of: subview, ofType: descendantType) { return match }
        }
        return nil
    }
}

// MARK: - Pages

private struct SidebarTestGeneralPage: View {
    var body: some View {
        Form {
            Toggle("Launch at Login", isOn: .constant(false))
                .settingsSearchTarget("general.launchAtLogin")
        }
        .formStyle(.grouped)
    }
}

/// A long grouped form with Font Size near its end, out of sight until revealed.
///
/// Every target hangs off a statically typed view: a grouped `Form` finds the `.id` of a row it
/// has not rendered only through those (see `SettingsSearchRevealTests`).
private struct SidebarTestEditorPage: View {
    let recorder: SidebarTestRecorder

    var body: some View {
        Form {
            Section("Basics") {
                Toggle("Tab Width", isOn: .constant(false))
                    .settingsSearchTarget("editor.tabWidth")
            }
            ForEach(0 ..< 6) { sectionIndex in
                Section("Section \(sectionIndex)") {
                    ForEach(0 ..< 8) { rowIndex in
                        Toggle("Row \(sectionIndex)-\(rowIndex)", isOn: .constant(false))
                    }
                }
            }
            Section("Text") {
                Toggle("Font Size", isOn: .constant(false))
                    .modifier(FontSizeRecordingModifier(recorder: recorder))
                    .settingsSearchTarget("editor.fontSize")
            }
        }
        .formStyle(.grouped)
    }
}

/// What the Font Size row reported: its frame in the window, and how often it saw itself highlighted.
@MainActor
private final class SidebarTestRecorder {
    var fontSizeFrameInWindow: CGRect?
    private(set) var fontSizeHighlightCount = 0

    func recordHighlight(_ highlightedItemID: SettingsSearchItem.ID?) {
        if highlightedItemID == "editor.fontSize" {
            fontSizeHighlightCount += 1
        }
    }
}

private struct FontSizeRecordingModifier: ViewModifier {
    let recorder: SidebarTestRecorder

    @Environment(\.settingsSearchHighlightedItemID) private var highlightedItemID

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }, action: { frame in
                recorder.fontSizeFrameInWindow = frame
            })
            .onChange(of: highlightedItemID, initial: true) { _, newValue in
                recorder.recordHighlight(newValue)
            }
    }
}

// MARK: - Clock

/// Ends the highlight at once, without real time passing.
private struct ImmediateTestClock: Clock {
    struct Instant: InstantProtocol {
        var offset: Duration

        func advanced(by duration: Duration) -> Instant {
            Instant(offset: offset + duration)
        }

        func duration(to other: Instant) -> Duration {
            other.offset - offset
        }

        static func < (left: Instant, right: Instant) -> Bool {
            left.offset < right.offset
        }
    }

    var now: Instant { Instant(offset: .zero) }
    var minimumResolution: Duration { .zero }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        try Task.checkCancellation()
    }
}

#endif
