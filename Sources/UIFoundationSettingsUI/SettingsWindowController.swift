#if Settings && os(macOS)

import AppKit
import SwiftUI
import UIFoundationAppKit

/// The settings window itself. Its own type so hosts can recognise it.
@available(macOS 14.0, *)
public final class SettingsWindow: NSWindow {}

/// A ready-made settings window: sidebar of pages, grouped forms, fixed width — or, with
/// ``SettingsConfiguration/Style/toolbar``, the pages as toolbar tabs and a window that takes
/// each page's height.
///
/// ```swift
/// let controller = SettingsWindowController {
///     SettingsPage("General", symbol: "gearshape") { GeneralPage() }
///     SettingsPage("Updates", symbol: "arrow.down.circle") { UpdatesPage() }
/// }
/// controller.showWindow(nil)
/// ```
///
/// Pages reach the settings through ``AppSettings``, which finds them on the
/// model type — this controller neither takes nor forwards a store.
///
/// Hosts that want a single shared settings window should hold one of these
/// themselves; the controller intentionally has no singleton of its own.
/// SwiftUI apps, and AppKit apps using the macOS 26 scene bridge, can use
/// ``SettingsScene`` instead.
///
/// Use ``navigator`` to open the window on a particular page, or to drive the
/// back / forward navigation from the host's own menu:
///
/// ```swift
/// controller.navigator.navigate(to: "updates")
/// controller.showWindow(nil)
/// ```
@available(macOS 14.0, *)
open class SettingsWindowController: XiblessWindowController<SettingsWindow> {
    /// The window and sidebar values this controller was created with, and the ``background`` it
    /// has now.
    public private(set) var configuration: SettingsConfiguration

    /// What the window is drawn on. Set it to redraw the window, open or not — with the colour of
    /// a theme the user has just picked, say:
    ///
    /// ```swift
    /// settingsWindowController.background = .tinted(theme.backgroundColor)
    /// ```
    ///
    /// The page on screen keeps its state, and the window its place and size.
    public var background: SettingsConfiguration.Background {
        get { configuration.background }
        set {
            guard newValue != configuration.background else { return }
            configuration.background = newValue
            guard isWindowLoaded else { return }
            updateWindowBackground()
        }
    }

    /// The window's own colour, kept while a tint takes its place.
    private var untintedWindowColor: NSColor?

    /// Which page is on screen, and the history behind the back / forward
    /// buttons. Safe to read and write before the window has ever been shown.
    public let navigator: SettingsNavigator

    private let pages: [SettingsPage]

    /// - Parameters:
    ///   - configuration: Window and sidebar customization. Defaults reproduce
    ///     the standard UIFoundation settings window.
    ///   - navigator: Drives the selection and history. Defaults to a fresh one
    ///     starting on the first page; either way it is published as
    ///     ``navigator``.
    ///   - pages: Sidebar entries, in order. The first is selected initially.
    public init(
        configuration: SettingsConfiguration = .init(),
        navigator: SettingsNavigator? = nil,
        @SettingsPageBuilder pages: () -> [SettingsPage]
    ) {
        let resolvedPages = pages()
        self.pages = resolvedPages
        self.configuration = configuration
        self.navigator = navigator ?? SettingsNavigator(initialPageID: resolvedPages.first?.id)

        super.init(
            windowGenerator: SettingsWindow(
                contentRect: NSRect(
                    x: 0,
                    y: 0,
                    width: configuration.style == .toolbar ? configuration.pageWidth : configuration.contentWidth,
                    height: configuration.minimumContentHeight
                ),
                styleMask: Self.styleMask(for: configuration),
                backing: .buffered,
                defer: false
            )
        )
    }

    /// The sidebar style is resizable and runs the sidebar under the title bar. The toolbar
    /// style is neither: each page sets the window's height, and the content starts below the
    /// toolbar, as a preference window's does — except on glass, where the content has to reach
    /// under the toolbar for the title bar to be part of the same sheet, as it is on macOS 27;
    /// macOS 26 draws it as a solid band all the same. The page still starts below it, and the
    /// window is as tall either way, to the next whole point. A tint does not need that: it is the
    /// window's own colour, which a transparent title bar shows on every system.
    static func styleMask(for configuration: SettingsConfiguration) -> NSWindow.StyleMask {
        switch configuration.style.kind {
        case .sidebar:
            [.titled, .miniaturizable, .closable, .resizable, .fullSizeContentView]
        case .toolbar where configuration.background.material != nil:
            [.titled, .miniaturizable, .closable, .fullSizeContentView]
        case .toolbar:
            [.titled, .miniaturizable, .closable]
        }
    }

    override open func windowDidLoad() {
        super.windowDidLoad()

        contentWindow.title = configuration.title
        // A settings window has no business going full screen.
        contentWindow.collectionBehavior.insert(.fullScreenNone)

        switch configuration.style.kind {
        case .sidebar:
            installSidebarContent()
        case .toolbar:
            installToolbarContent()
        }

        restoreFrameOrCenter()
    }

    private func installSidebarContent() {
        applyWindowBackground()
        let hostingController = NSHostingController(rootView: sidebarContent)
        hostingController.view.frame = NSRect(origin: .zero, size: contentWindow.frame.size)
        contentViewController = hostingController
    }

    private var sidebarContent: SettingsWindowContent {
        SettingsWindowContent(configuration: configuration, navigator: navigator, pages: pages)
    }

    /// SwiftUI's own toolbar tabs exist only inside a `Settings` scene — a `TabView` in this
    /// window comes out as an `NSTabView` — so this window gets AppKit's.
    private func installToolbarContent() {
        contentWindow.toolbarStyle = .preference
        applyWindowBackground()
        contentViewController = SettingsTabViewController(
            pages: pages,
            navigator: navigator,
            configuration: configuration
        )
        if contentWindow.styleMask.contains(.fullSizeContentView) {
            // With its content under the toolbar the window is first sized from an estimate of the
            // toolbar's height and corrected a layout pass later: it came on screen 8 pt too tall
            // and shrank after some 80 ms (measured on macOS 27.2). One pass now, and it opens at
            // the page's height, as the standard background's window does. Before the frame is
            // restored, which goes by the height the window has then.
            contentWindow.layoutIfNeeded()
        }
    }

    /// The part of the background that belongs to the window: whether the content runs under the
    /// title bar, and a tint. `background` can have changed since the window was made, so the first
    /// is checked here too.
    ///
    /// A tint is the window's own colour, under a transparent title bar. In the toolbar style that
    /// is all of it, rather than a view below the tabs as the glass is: on macOS 26 the title bar
    /// would stay a grey band above that. Nothing scrolls under the title bar there, since the
    /// content starts below it; in the sidebar style it does, and the content covers that place with
    /// a strip of the tint — see ``SwiftUI/View/settingsTitleBarTint(for:)``.
    private func applyWindowBackground() {
        let runsUnderTitleBar = Self.styleMask(for: configuration).contains(.fullSizeContentView)
        if contentWindow.styleMask.contains(.fullSizeContentView) != runsUnderTitleBar {
            contentWindow.styleMask.formSymmetricDifference(.fullSizeContentView)
        }

        if let tint = configuration.background.tint {
            if untintedWindowColor == nil {
                untintedWindowColor = contentWindow.backgroundColor
            }
            contentWindow.backgroundColor = tint.nativeColor
            contentWindow.titlebarAppearsTransparent = configuration.tintsTitleBar
        } else if let untintedWindowColor {
            contentWindow.backgroundColor = untintedWindowColor
            contentWindow.titlebarAppearsTransparent = false
            self.untintedWindowColor = nil
        }
    }

    /// Redraws a window that is loaded, in the frame it has.
    private func updateWindowBackground() {
        let frame = contentWindow.frame
        applyWindowBackground()
        switch configuration.style.kind {
        case .sidebar:
            (contentViewController as? NSHostingController<SettingsWindowContent>)?.rootView = sidebarContent
        case .toolbar:
            (contentViewController as? SettingsTabViewController)?.background = configuration.background
            // A page is as tall on every background, and so is the window. The layout that follows
            // a change of the style mask says otherwise for a moment: it goes by an estimate of the
            // toolbar's height, and made the window 11 pt shorter on macOS 26.6.
            contentWindow.layoutIfNeeded()
            contentWindow.setFrame(frame, display: true)
        }
    }

    /// Places the window where the user last left it, falling back to the
    /// centre of the screen.
    ///
    /// Registering the autosave name is itself what applies a stored frame, so
    /// centring afterwards would throw away the position the user chose.
    /// `setFrameUsingName(_:)` is the only one of the two that reports whether
    /// there was anything to restore, so it decides whether to centre: it
    /// returns `false` on a first launch, and also when AppKit rejects a stored
    /// frame because the screen it was saved on is gone.
    ///
    /// The toolbar style takes only the top-left corner from a stored frame. Its height belongs
    /// to whichever page was showing when the frame was saved; the page on screen now has
    /// already sized the window and keeps that size.
    private func restoreFrameOrCenter() {
        let frameAutosaveName = self.frameAutosaveName
        switch configuration.style.kind {
        case .sidebar:
            if !contentWindow.setFrameUsingName(frameAutosaveName) {
                contentWindow.center()
            }
        case .toolbar:
            let pageContentSize = contentWindow.contentRect(forFrameRect: contentWindow.frame).size
            if contentWindow.setFrameUsingName(frameAutosaveName) {
                let restoredTopLeft = NSPoint(x: contentWindow.frame.minX, y: contentWindow.frame.maxY)
                contentWindow.setContentSize(pageContentSize)
                contentWindow.setFrameTopLeftPoint(restoredTopLeft)
            } else {
                contentWindow.center()
            }
        }
        contentWindow.setFrameAutosaveName(frameAutosaveName)
    }

    /// Where the window's frame is stored: under the controller's dynamic type name, so a
    /// subclass gets a slot of its own. The toolbar style appends `.toolbar`, so switching a
    /// host between the styles never restores one style's size into the other's window.
    private var frameAutosaveName: String {
        let typeName = String(describing: Self.self)
        switch configuration.style.kind {
        case .sidebar:
            return typeName
        case .toolbar:
            return "\(typeName).toolbar"
        }
    }
}

/// The sidebar style's window content. A type of its own, so that the controller can give its
/// hosting controller another configuration.
@available(macOS 14.0, *)
private struct SettingsWindowContent: View {
    let configuration: SettingsConfiguration
    let navigator: SettingsNavigator
    let pages: [SettingsPage]

    var body: some View {
        SettingsRootView(configuration: configuration, navigator: navigator, ownsWindow: true, pages: { pages })
            .settingsContentFrame(configuration)
            .settingsTitleBarTint(for: configuration)
    }
}

#endif
