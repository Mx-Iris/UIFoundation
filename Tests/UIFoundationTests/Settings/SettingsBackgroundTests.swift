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

    @Test("a text editor in a page keeps its fill on glass")
    func textEditorsKeepTheirFillOnGlass() async throws {
        let (controller, window) = try await Self.openWindow(background: .glass) {
            SettingsPage("General", id: "general", plainSymbol: "gearshape") {
                SettingsForm {
                    TextEditor(text: .constant("Notes")).frame(height: 80)
                }
            }
        }
        defer { Self.close(controller) }
        let contentView = try #require(window.contentView)
        await SettingsBackgroundInspector.settle(window) {
            !SettingsBackgroundInspector.views(of: NSTextView.self, in: contentView).isEmpty
        }

        let textView = try #require(SettingsBackgroundInspector.views(of: NSTextView.self, in: contentView).first)
        #expect(textView.drawsBackground || textView.enclosingScrollView?.drawsBackground == true)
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
            await SettingsBackgroundInspector.settle(window) {
                !SettingsBackgroundInspector.glassSheets(in: window).isEmpty
            }

            let sheets = SettingsBackgroundInspector.glassSheets(in: window)
            #expect(sheets.count == 1, "page \(pageIndex)")
            #expect(tabViewController.view.subviews.first === sheets.first, "page \(pageIndex): something lies below the glass")
            for pageScrollView in SettingsBackgroundInspector.pageScrollViews(in: window) {
                #expect(!SettingsBackgroundInspector.hasOpaqueFill(pageScrollView), "page \(pageIndex) covers the glass")
            }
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
