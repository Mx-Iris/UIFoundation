#if Settings && os(macOS)

import AppKit
import Observation
import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// Looks at a settings window's background from the outside, through the views and layers it ends
/// up with. How the glass looks takes a screenshot; whether it is there, where, and whether
/// anything opaque covers it can be read here.
@MainActor
enum SettingsBackgroundInspector {
    static func views<ViewType: NSView>(of type: ViewType.Type, in rootView: NSView) -> [ViewType] {
        var found: [ViewType] = []
        func visit(_ view: NSView) {
            if let matchingView = view as? ViewType {
                found.append(matchingView)
            }
            view.subviews.forEach(visit)
        }
        visit(rootView)
        return found
    }

    static func frameInWindow(of view: NSView) -> NSRect {
        view.convert(view.bounds, to: nil)
    }

    /// The effect views that blend behind the window and are as large as `region`, in window
    /// coordinates — the whole window by default. The system's sidebar has material of its own,
    /// as wide as the sidebar.
    static func glassSheets(in window: NSWindow, covering region: NSRect? = nil) -> [NSVisualEffectView] {
        guard let contentView = window.contentView else { return [] }
        let coveredRegion = region ?? NSRect(origin: .zero, size: window.frame.size)
        return views(of: NSVisualEffectView.self, in: contentView).filter {
            $0.blendingMode == .behindWindow && !$0.isHiddenOrHasHiddenAncestor && frameInWindow(of: $0) == coveredRegion
        }
    }

    /// The scroll views of the page on screen: wider than any sidebar, and holding more than a
    /// text editor or a list inside a form does.
    static func pageScrollViews(in window: NSWindow) -> [NSScrollView] {
        guard let contentView = window.contentView else { return [] }
        return views(of: NSScrollView.self, in: contentView).filter {
            !$0.isHiddenOrHasHiddenAncestor
                && $0.enclosingScrollView == nil
                && $0.bounds.width >= SettingsConfiguration().pageWidth
        }
    }

    /// Whether something as large as `scrollView` fills it with an opaque colour, which is how a
    /// grouped form draws its background. The cards are smaller, and translucent.
    static func hasOpaqueFill(_ scrollView: NSScrollView) -> Bool {
        guard let scrollViewLayer = scrollView.layer else { return false }
        func isFilled(_ layer: CALayer) -> Bool {
            let frame = layer.convert(layer.bounds, to: scrollViewLayer)
            guard frame.width >= scrollViewLayer.bounds.width, frame.height >= scrollViewLayer.bounds.height else {
                return false
            }
            if let backgroundColor = layer.backgroundColor, backgroundColor.alpha == 1, !layer.isHidden {
                return true
            }
            return (layer.sublayers ?? []).contains(where: isFilled)
        }
        return isFilled(scrollViewLayer)
    }

    /// Pixels of `view` whose components differ by more than a grey's would.
    static func colourfulPixelCount(in view: NSView) throws -> Int {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        var count = 0
        for column in 0 ..< bitmap.pixelsWide {
            for line in 0 ..< bitmap.pixelsHigh {
                guard let colour = bitmap.colorAt(x: column, y: line)?.usingColorSpace(.sRGB), colour.alphaComponent > 0.2 else { continue }
                let components = [colour.redComponent, colour.greenComponent, colour.blueComponent]
                if (components.max() ?? 0) - (components.min() ?? 0) > 0.15 {
                    count += 1
                }
            }
        }
        return count
    }

    /// Lets SwiftUI lay the window out until `condition` holds. Yields rather than sleeps, per the
    /// project's rule against real-time waits in window tests.
    static func settle(_ window: NSWindow, until condition: () -> Bool = { false }) async {
        for _ in 0 ..< 300 {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            if condition() { return }
            await Task.yield()
        }
    }
}

/// Draws as the key window does without being it, so the sidebar tints its icons: in any other
/// window it draws them grey, whatever their tint.
final class ActiveLookingTestWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

/// Its own type so its frame autosave entries stay apart from every other test's.
private final class BackgroundProbeWindowController: SettingsWindowController {}

/// Pushes a page from outside, the way a click on a row would.
@MainActor
@Observable
private final class PushedPageModel {
    var path: [String] = []
}

private struct PushingPage: View {
    @Bindable var model: PushedPageModel

    var body: some View {
        NavigationStack(path: $model.path) {
            SettingsForm {
                Toggle("On the page itself", isOn: .constant(true))
            }
            .navigationDestination(for: String.self) { title in
                SettingsForm {
                    Toggle("On the pushed page", isOn: .constant(true))
                }
                .navigationTitle(title)
            }
        }
    }
}

/// `SettingsConfiguration.background` in the sidebar style: the window controller's window, and a
/// root view embedded in a window of the host's.
@MainActor
@Suite("Settings background", .serialized)
struct SettingsBackgroundTests {
    static let glassBackgrounds: [SettingsConfiguration.Background] = [.glass, .thickGlass]
    static let allBackgrounds: [SettingsConfiguration.Background] = [.standard, .glass, .thickGlass]

    // MARK: - Helpers

    private static func removeStoredFrames() {
        let typeName = String(describing: BackgroundProbeWindowController.self)
        for autosaveName in [typeName, "\(typeName).toolbar"] {
            UserDefaults.standard.removeObject(forKey: "NSWindow Frame \(autosaveName)")
        }
    }

    /// Opens a settings window behind the others and waits for its page.
    private static func openWindow(
        style: SettingsConfiguration.Style = .sidebar,
        background: SettingsConfiguration.Background,
        navigator: SettingsNavigator? = nil,
        @SettingsPageBuilder pages: () -> [SettingsPage]
    ) async throws -> (controller: SettingsWindowController, window: NSWindow) {
        removeStoredFrames()
        let controller = BackgroundProbeWindowController(
            configuration: SettingsConfiguration(style: style, background: background),
            navigator: navigator,
            pages: pages
        )
        let window = try #require(controller.window)
        (controller.contentViewController as? SettingsTabViewController)?.transitionOptions = []
        window.orderBack(nil)
        await SettingsBackgroundInspector.settle(window) {
            !SettingsBackgroundInspector.pageScrollViews(in: window).isEmpty
        }
        return (controller, window)
    }

    private static func close(_ controller: SettingsWindowController) {
        controller.close()
        removeStoredFrames()
    }

    @SettingsPageBuilder
    private static func formPages() -> [SettingsPage] {
        SettingsPage("General", id: "general", plainSymbol: "gearshape") {
            SettingsForm { Toggle("Toggle", isOn: .constant(true)) }
        }
        SettingsPage("Plain Form", id: "plain", plainSymbol: "paintbrush") {
            Form { Toggle("Toggle", isOn: .constant(true)) }
                .formStyle(.grouped)
        }
    }

    // MARK: - The sheet of glass

    @Test("the standard background puts no glass under the window")
    func standardBackgroundHasNoGlass() async throws {
        let (controller, window) = try await Self.openWindow(background: .standard, pages: Self.formPages)
        defer { Self.close(controller) }

        #expect(SettingsBackgroundInspector.glassSheets(in: window).isEmpty)
    }

    @Test("a glass background is one sheet under the whole window, title bar included", arguments: glassBackgrounds)
    func glassBackgroundIsOneSheetUnderTheWholeWindow(background: SettingsConfiguration.Background) async throws {
        let (controller, window) = try await Self.openWindow(background: background, pages: Self.formPages)
        defer { Self.close(controller) }

        let sheets = SettingsBackgroundInspector.glassSheets(in: window)
        #expect(sheets.count == 1)
        #expect(sheets.first?.material == background.material)
        #expect(sheets.first?.state == .active)
        // The window itself is left alone.
        #expect(window.isOpaque)
    }

    @Test("an embedded root view keeps the glass to its own bounds")
    func embeddedRootViewKeepsTheGlassToItsBounds() async throws {
        let hostingView = NSHostingView(
            rootView: SettingsRootView(configuration: SettingsConfiguration(background: .glass), pages: Self.formPages)
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let hostView = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        hostingView.frame = NSRect(x: 100, y: 50, width: 715, height: 480)
        hostView.addSubview(hostingView)
        window.contentView = hostView
        window.orderBack(nil)
        defer { window.close() }

        let panelFrame = SettingsBackgroundInspector.frameInWindow(of: hostingView)
        await SettingsBackgroundInspector.settle(window) {
            !SettingsBackgroundInspector.glassSheets(in: window, covering: panelFrame).isEmpty
        }

        #expect(SettingsBackgroundInspector.glassSheets(in: window, covering: panelFrame).count == 1)
        #expect(SettingsBackgroundInspector.glassSheets(in: window).isEmpty)
    }

    /// A host that puts the panel beside something of its own — in the detail column of a split
    /// view, say — hands it a safe area with that part cut off.
    @Test("an embedded root view's glass does not reach under what lies beside it")
    func embeddedGlassStaysOutOfTheHorizontalSafeArea() async throws {
        let hostingView = NSHostingView(
            rootView: SettingsRootView(configuration: SettingsConfiguration(background: .glass), pages: Self.formPages)
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 915, height: 480),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hostingView
        hostingView.additionalSafeAreaInsets = NSEdgeInsets(top: 0, left: 200, bottom: 0, right: 0)
        window.orderBack(nil)
        defer { window.close() }
        await SettingsBackgroundInspector.settle(window)

        let sheets = SettingsBackgroundInspector.views(of: NSVisualEffectView.self, in: hostingView)
            .filter { $0.blendingMode == .behindWindow && $0.material == .hudWindow }
        let sheet = try #require(sheets.first, "no glass in the embedded panel")
        let sheetFrame = SettingsBackgroundInspector.frameInWindow(of: sheet)
        #expect(sheetFrame.minX == 200, "the glass spans \(sheetFrame)")
        #expect(sheetFrame.maxX == 915, "the glass spans \(sheetFrame)")
    }

    // MARK: - The sidebar's icons

    /// The unselected rows of a real settings sidebar, in a window that looks active: how many of
    /// their pixels have a colour. The titles have none, so what is left is the icons'.
    private static func sidebarColourCount(
        background: SettingsConfiguration.Background,
        query: String? = nil
    ) async throws -> Int {
        let session = SettingsSearchSession()
        let rootView = SettingsRootView(
            configuration: SettingsConfiguration(background: background, searchFieldVisibility: .visible),
            navigator: nil,
            searchSession: session
        ) {
            SettingsPage("First", id: "first", plainSymbol: "square.fill") { Text("first") }
            SettingsPage("Second", id: "second", plainSymbol: "square.fill") { Text("second") }
            SettingsPage("Second to Last", id: "third", plainSymbol: "square.fill") { Text("third") }
        }
        let hostingController = NSHostingController(rootView: rootView)
        let window = ActiveLookingTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 715, height: 400),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = hostingController
        window.orderBack(nil)
        defer { window.close() }

        func sidebarTable() -> NSTableView? {
            SettingsBackgroundInspector.views(of: NSTableView.self, in: hostingController.view).first { !$0.isHiddenOrHasHiddenAncestor }
        }
        await SettingsBackgroundInspector.settle(window) { sidebarTable()?.numberOfRows == 3 }
        if let query {
            session.query = query
            await SettingsBackgroundInspector.settle(window) { sidebarTable()?.numberOfRows == 2 }
        }
        // The rows are there; let them draw.
        await SettingsBackgroundInspector.settle(window)

        let table = try #require(sidebarTable(), "no sidebar list")
        try #require(table.numberOfRows == (query == nil ? 3 : 2), "the sidebar has \(table.numberOfRows) rows")
        return try (0 ..< table.numberOfRows).filter { !table.isRowSelected($0) }.reduce(0) { count, row in
            let rowView = try #require(table.rowView(atRow: row, makeIfNecessary: true))
            return try count + SettingsBackgroundInspector.colourfulPixelCount(in: rowView)
        }
    }

    @Test("untinted sidebar icons are neutral on glass, in the page list and in the search results", arguments: [nil, "second"])
    func untintedSidebarIconsAreNeutralOnGlass(query: String?) async throws {
        let standardCount = try await Self.sidebarColourCount(background: .standard, query: query)
        try #require(standardCount > 50, "the sidebar drew no accent colour to begin with, so there is nothing to compare")
        #expect(try await Self.sidebarColourCount(background: .glass, query: query) == 0)
        #expect(try await Self.sidebarColourCount(background: .thickGlass, query: query) == 0)
    }

    // MARK: - The pages

    @Test("a page has a fill of its own on the standard background only", arguments: allBackgrounds, ["general", "plain"])
    func pagesLoseTheirFillOnGlass(background: SettingsConfiguration.Background, pageIdentifier: String) async throws {
        let navigator = SettingsNavigator(initialPageID: pageIdentifier)
        let (controller, window) = try await Self.openWindow(background: background, navigator: navigator, pages: Self.formPages)
        defer { Self.close(controller) }

        let pageScrollView = try #require(SettingsBackgroundInspector.pageScrollViews(in: window).first)
        #expect(SettingsBackgroundInspector.hasOpaqueFill(pageScrollView) == (background == .standard))
    }

    @Test("a pushed page has a fill of its own on the standard background only", arguments: allBackgrounds)
    func pushedPagesLoseTheirFillOnGlass(background: SettingsConfiguration.Background) async throws {
        let model = PushedPageModel()
        let (controller, window) = try await Self.openWindow(background: background) {
            SettingsPage("General", id: "general", plainSymbol: "gearshape") { PushingPage(model: model) }
        }
        defer { Self.close(controller) }
        let rootScrollView = try #require(SettingsBackgroundInspector.pageScrollViews(in: window).first)

        model.path = ["Pushed"]
        await SettingsBackgroundInspector.settle(window) {
            window.title == "Pushed" && SettingsBackgroundInspector.pageScrollViews(in: window).contains { $0 !== rootScrollView }
        }

        let pushedScrollView = try #require(
            SettingsBackgroundInspector.pageScrollViews(in: window).last { $0 !== rootScrollView },
            "the pushed page never appeared"
        )
        #expect(SettingsBackgroundInspector.hasOpaqueFill(pushedScrollView) == (background == .standard))
    }

    /// Whether the text editor of a glass window whose only page is `content` fills itself.
    private static func textEditorHasFill<Content: View>(@ViewBuilder in content: @escaping () -> Content) async throws -> Bool {
        let (controller, window) = try await openWindow(background: .glass) {
            SettingsPage("General", id: "general", plainSymbol: "gearshape", content: content)
        }
        defer { close(controller) }
        let contentView = try #require(window.contentView)
        await SettingsBackgroundInspector.settle(window) {
            !SettingsBackgroundInspector.views(of: NSTextView.self, in: contentView).isEmpty
        }
        let textView = try #require(SettingsBackgroundInspector.views(of: NSTextView.self, in: contentView).first)
        return textView.drawsBackground || textView.enclosingScrollView?.drawsBackground == true
    }

    @Test("a text editor in a form keeps its fill on glass")
    func textEditorsInFormsKeepTheirFillOnGlass() async throws {
        let hasFill = try await Self.textEditorHasFill {
            SettingsForm { TextEditor(text: .constant("Notes")).frame(height: 80) }
        }
        #expect(hasFill)
    }

    /// `scrollContentBackground` reaches the outermost scrolling view of a page. That is the form
    /// where there is one, and the editor itself where there is none.
    @Test("a text editor outside a form loses its fill on glass, and the page can give it back")
    func textEditorsOutsideFormsLoseTheirFillOnGlass() async throws {
        let hasFillByItself = try await Self.textEditorHasFill {
            VStack { TextEditor(text: .constant("Notes")) }
        }
        #expect(!hasFillByItself)

        let hasFillWhenAskedFor = try await Self.textEditorHasFill {
            VStack { TextEditor(text: .constant("Notes")).scrollContentBackground(.visible) }
        }
        #expect(hasFillWhenAskedFor)
    }

    // MARK: - The toolbar style

    @Test("only a glass toolbar window runs its content under the title bar", arguments: allBackgrounds)
    func onlyGlassToolbarWindowsRunContentUnderTheTitleBar(background: SettingsConfiguration.Background) async throws {
        let (controller, window) = try await Self.openWindow(style: .toolbar, background: background, pages: Self.formPages)
        defer { Self.close(controller) }

        #expect(window.styleMask.contains(.fullSizeContentView) == (background != .standard))
        #expect(!window.styleMask.contains(.resizable))
        #expect(SettingsBackgroundInspector.glassSheets(in: window).count == (background == .standard ? 0 : 1))
    }

    @Test("the glass stays under the pages of a toolbar window as they change", arguments: glassBackgrounds)
    func glassStaysUnderTheTabs(background: SettingsConfiguration.Background) async throws {
        let (controller, window) = try await Self.openWindow(style: .toolbar, background: background, pages: Self.formPages)
        defer { Self.close(controller) }
        let tabViewController = try #require(controller.contentViewController as? SettingsTabViewController)

        for pageIndex in [0, 1, 0] {
            tabViewController.selectedTabViewItemIndex = pageIndex
            /// The scroll view of the selected tab's page, not of one on its way out.
            func selectedPageScrollView() -> NSScrollView? {
                guard let pageView = tabViewController.tabViewItems[pageIndex].viewController?.view else { return nil }
                return SettingsBackgroundInspector.pageScrollViews(in: window).first { $0.isDescendant(of: pageView) }
            }
            await SettingsBackgroundInspector.settle(window) { selectedPageScrollView() != nil }

            let sheets = SettingsBackgroundInspector.glassSheets(in: window)
            #expect(sheets.count == 1, "page \(pageIndex)")
            #expect(tabViewController.view.subviews.first === sheets.first, "page \(pageIndex): something lies below the glass")
            let pageScrollView = try #require(selectedPageScrollView(), "page \(pageIndex) never appeared")
            #expect(!SettingsBackgroundInspector.hasOpaqueFill(pageScrollView), "page \(pageIndex) covers the glass")
        }
    }

    @Test("a toolbar window's pages keep their fill on the standard background")
    func toolbarPagesKeepTheirFillOnTheStandardBackground() async throws {
        let (controller, window) = try await Self.openWindow(style: .toolbar, background: .standard, pages: Self.formPages)
        defer { Self.close(controller) }

        let pageScrollView = try #require(SettingsBackgroundInspector.pageScrollViews(in: window).first)
        #expect(SettingsBackgroundInspector.hasOpaqueFill(pageScrollView))
    }
}

#endif
