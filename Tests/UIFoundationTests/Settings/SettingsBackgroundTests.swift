#if Settings && os(macOS)

import AppKit
import Observation
import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// Looks at a settings window's background from the outside, through the views it ends up with.
/// How the glass looks takes a screenshot; whether it is there, where, and whether a page covers
/// it can be read here.
///
/// The sidebar's icons cannot: they are neutral on glass and accent-coloured otherwise only once
/// the window server composites them. Rendered in this process they are grey on both, and their
/// layers are the same (measured on macOS 27.2).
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

    /// The effect views that blend behind the window and cover `region`, in window coordinates —
    /// the whole window by default, title bar included. The system's sidebar has material of its
    /// own, as wide as the sidebar.
    static func glassSheets(in window: NSWindow, covering region: NSRect? = nil) -> [NSVisualEffectView] {
        guard let contentView = window.contentView else { return [] }
        let coveredRegion = region ?? NSRect(origin: .zero, size: window.frame.size)
        return views(of: NSVisualEffectView.self, in: contentView).filter {
            let frame = frameInWindow(of: $0)
            return $0.blendingMode == .behindWindow && !$0.isHiddenOrHasHiddenAncestor && frame.contains(coveredRegion)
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

    /// Whether the page fills itself with an opaque colour, as a grouped form does unless told not
    /// to: SwiftUI turns its scroll view's own background on for that. The cards are translucent.
    static func hasOpaqueFill(_ scrollView: NSScrollView) -> Bool {
        scrollView.drawsBackground && scrollView.backgroundColor.alphaComponent == 1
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

    @Test("an embedded root view keeps the glass to its own bounds", arguments: [SettingsConfiguration.Style.sidebar, .toolbar])
    func embeddedRootViewKeepsTheGlassToItsBounds(style: SettingsConfiguration.Style) async throws {
        let hostingView = NSHostingView(
            rootView: SettingsRootView(configuration: SettingsConfiguration(style: style, background: .glass), pages: Self.formPages)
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

        let sheets = SettingsBackgroundInspector.glassSheets(in: window, covering: panelFrame)
        #expect(sheets.map(SettingsBackgroundInspector.frameInWindow) == [panelFrame])
        let pageScrollView = try #require(SettingsBackgroundInspector.pageScrollViews(in: window).first)
        #expect(!SettingsBackgroundInspector.hasOpaqueFill(pageScrollView))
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

    /// The window is a whole number of points tall and the page need not be; what is left between
    /// them must not show the window's own background along its edge.
    @Test("the glass covers a toolbar window whose page is not a whole number of points tall", arguments: [40, 40.25, 40.5, 40.75])
    func glassCoversAToolbarWindowWithAFractionalPage(rowHeight: CGFloat) async throws {
        let (controller, window) = try await Self.openWindow(style: .toolbar, background: .glass) {
            SettingsPage("General", id: "general", plainSymbol: "gearshape") {
                SettingsForm { Text("Row").frame(height: rowHeight) }
            }
        }
        defer { Self.close(controller) }

        let sheets = SettingsBackgroundInspector.glassSheets(in: window)
        #expect(sheets.count == 1, "the window is \(window.frame.size)")
    }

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

    // MARK: - Tint

    static let tintColor = Color(.sRGB, red: 0.1, green: 0.06, blue: 0.2)
    static let otherTintColor = Color(.sRGB, red: 0.03, green: 0.14, blue: 0.1)

    private static func isPainted(_ window: NSWindow, in color: Color) -> Bool {
        window.backgroundColor.usingColorSpace(.sRGB) == NSColor(color).usingColorSpace(.sRGB)
    }

    @Test("a tint paints the window and takes the fill off its pages", arguments: [SettingsConfiguration.Style.sidebar, .toolbar])
    func tintPaintsTheWindow(style: SettingsConfiguration.Style) async throws {
        let (controller, window) = try await Self.openWindow(style: style, background: .tinted(Self.tintColor), pages: Self.formPages)
        defer { Self.close(controller) }

        #expect(Self.isPainted(window, in: Self.tintColor))
        #expect(SettingsBackgroundInspector.glassSheets(in: window).isEmpty)
        let pageScrollView = try #require(SettingsBackgroundInspector.pageScrollViews(in: window).first)
        #expect(!SettingsBackgroundInspector.hasOpaqueFill(pageScrollView))
    }

    /// The content starts below the title bar, so nothing can scroll under a transparent one.
    @Test("a tinted toolbar window has a transparent title bar and keeps its content below it")
    func tintedToolbarWindowKeepsItsContentBelowTheTitleBar() async throws {
        let (controller, window) = try await Self.openWindow(style: .toolbar, background: .tinted(Self.tintColor), pages: Self.formPages)
        defer { Self.close(controller) }

        #expect(window.titlebarAppearsTransparent)
        #expect(!window.styleMask.contains(.fullSizeContentView))
    }

    @Test("a pushed page has no fill of its own on a tint")
    func pushedPagesLoseTheirFillOnATint() async throws {
        let model = PushedPageModel()
        let (controller, window) = try await Self.openWindow(background: .tinted(Self.tintColor)) {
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
        #expect(!SettingsBackgroundInspector.hasOpaqueFill(pushedScrollView))
    }

    @Test("an embedded root view leaves the host's window alone", arguments: [SettingsConfiguration.Style.sidebar, .toolbar])
    func embeddedTintLeavesTheHostWindowAlone(style: SettingsConfiguration.Style) async throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 715, height: 480),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let hostColor = window.backgroundColor
        window.contentView = NSHostingView(
            rootView: SettingsRootView(
                configuration: SettingsConfiguration(style: style, background: .tinted(Self.tintColor)),
                pages: Self.formPages
            )
        )
        window.orderBack(nil)
        defer { window.close() }
        await SettingsBackgroundInspector.settle(window) {
            !SettingsBackgroundInspector.pageScrollViews(in: window).isEmpty
        }

        #expect(window.backgroundColor == hostColor)
        #expect(!window.titlebarAppearsTransparent)
        let pageScrollView = try #require(SettingsBackgroundInspector.pageScrollViews(in: window).first)
        #expect(!SettingsBackgroundInspector.hasOpaqueFill(pageScrollView))
    }

    // MARK: - Changing the background of a window

    /// Every background there is to go to and from.
    static let changeableBackgrounds: [SettingsConfiguration.Background] = [
        .standard, .glass, .tinted(tintColor), .tinted(otherTintColor),
    ]

    @Test("a background set before the window is opened is the one it opens with", arguments: [SettingsConfiguration.Style.sidebar, .toolbar])
    func backgroundSetBeforeOpeningTheWindow(style: SettingsConfiguration.Style) async throws {
        Self.removeStoredFrames()
        let controller = BackgroundProbeWindowController(
            configuration: SettingsConfiguration(style: style, background: .glass),
            pages: Self.formPages
        )
        controller.background = .tinted(Self.tintColor)
        #expect(!controller.isWindowLoaded, "setting the background loaded the window")
        defer { Self.close(controller) }

        let window = try #require(controller.window)
        window.orderBack(nil)
        await SettingsBackgroundInspector.settle(window) {
            !SettingsBackgroundInspector.pageScrollViews(in: window).isEmpty
        }

        #expect(controller.configuration.background == .tinted(Self.tintColor))
        #expect(Self.isPainted(window, in: Self.tintColor))
        #expect(SettingsBackgroundInspector.glassSheets(in: window).isEmpty)
        #expect(window.styleMask.contains(.fullSizeContentView) == (style == .sidebar))
    }

    /// Counts how often a page came on screen: a page that is rebuilt does so again.
    private final class AppearanceCounter {
        var count = 0
    }

    @Test(
        "an open window changes to any other background in place",
        arguments: [SettingsConfiguration.Style.sidebar, .toolbar], changeableBackgrounds
    )
    func openWindowChangesItsBackgroundInPlace(
        style: SettingsConfiguration.Style,
        firstBackground: SettingsConfiguration.Background
    ) async throws {
        let counter = AppearanceCounter()
        let (controller, window) = try await Self.openWindow(style: style, background: firstBackground) {
            SettingsPage("General", id: "general", plainSymbol: "gearshape") {
                SettingsForm { Toggle("Toggle", isOn: .constant(true)) }
                    .onAppear { counter.count += 1 }
            }
        }
        defer { Self.close(controller) }
        await SettingsBackgroundInspector.settle(window) { counter.count > 0 }
        await SettingsBackgroundInspector.settle(window)
        try #require(counter.count == 1)
        let originalFrame = window.frame

        for background in Self.changeableBackgrounds + [firstBackground] {
            controller.background = background
            #expect(window.frame == originalFrame, "\(background): the window moved or changed size at once")
            func hasExpectedPages() -> Bool {
                let pageScrollViews = SettingsBackgroundInspector.pageScrollViews(in: window)
                return !pageScrollViews.isEmpty
                    && pageScrollViews.allSatisfy { SettingsBackgroundInspector.hasOpaqueFill($0) == background.isStandard }
            }
            func hasExpectedGlass() -> Bool {
                SettingsBackgroundInspector.glassSheets(in: window).map(\.material) == (background.material.map { [$0] } ?? [])
            }
            await SettingsBackgroundInspector.settle(window) { hasExpectedPages() && hasExpectedGlass() }

            #expect(controller.background == background)
            #expect(hasExpectedPages(), "\(background): a page has the wrong fill")
            #expect(hasExpectedGlass(), "\(background): the glass is wrong")
            if let tint = background.tint {
                #expect(Self.isPainted(window, in: tint.light), "\(background): the window has another colour")
            } else {
                #expect(window.backgroundColor == .windowBackgroundColor, "\(background): a tint stayed behind")
                #expect(!window.titlebarAppearsTransparent, "\(background): the title bar stayed transparent")
            }
            #expect(
                window.styleMask.contains(.fullSizeContentView) == (style == .sidebar || background.material != nil),
                "\(background): the content is on the wrong side of the title bar"
            )
            #expect(window.frame == originalFrame, "\(background): the window moved or changed size")
        }
        #expect(counter.count == 1, "the page was rebuilt")
    }

    // MARK: - The standard background

    @Test("a toolbar window's pages keep their fill on the standard background")
    func toolbarPagesKeepTheirFillOnTheStandardBackground() async throws {
        let (controller, window) = try await Self.openWindow(style: .toolbar, background: .standard, pages: Self.formPages)
        defer { Self.close(controller) }

        let pageScrollView = try #require(SettingsBackgroundInspector.pageScrollViews(in: window).first)
        #expect(SettingsBackgroundInspector.hasOpaqueFill(pageScrollView))
    }
}

#endif
