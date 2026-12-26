#if Settings && os(macOS)

import AppKit
import SwiftUI

/// The window and sidebar values a host can customize when constructing settings UI.
///
/// The same value configures ``SettingsWindowController``, ``SettingsScene``, and an
/// independently hosted ``SettingsRootView``. Page navigation state remains in
/// ``SettingsNavigator`` rather than this value type.
@available(macOS 14.0, *)
public struct SettingsConfiguration {
    /// How the settings window lets the user move between pages.
    ///
    /// ```swift
    /// SettingsWindowController(configuration: SettingsConfiguration(style: .toolbar)) {
    ///     SettingsPage("General", symbol: "gearshape") { GeneralPage() }
    /// }
    /// ```
    public struct Style: Hashable, Sendable {
        /// A sidebar of pages beside the selected page, as in System Settings. The default.
        public static let sidebar = Style(kind: .sidebar)

        /// The pages as tabs in the window's toolbar, as in Safari and Mail.
        ///
        /// The window takes each page's height and cannot be resized by the user. A page gets
        /// the width the sidebar style gives its detail column, so the same pages fit both.
        public static let toolbar = Style(kind: .toolbar)

        enum Kind: Hashable, Sendable {
            case sidebar
            case toolbar
        }

        let kind: Kind
    }

    /// What the settings window is drawn on.
    ///
    /// ```swift
    /// SettingsWindowController(configuration: SettingsConfiguration(background: .glass)) {
    ///     SettingsPage("General", symbol: "gearshape") { GeneralPage() }
    /// }
    /// ```
    ///
    /// A page needs no change for either glass: its form keeps its cards and loses only the
    /// opaque fill around them. Anything a page fills itself stays as opaque as it was; a
    /// `TextEditor` outside a form is not such a thing, and loses its fill like a form does.
    public struct Background: Hashable, Sendable {
        /// The system's opaque window background. The default.
        public static let standard = Background(kind: .standard)

        /// One sheet of frosted glass under the whole window: the desktop and the windows behind
        /// show through, blurred.
        public static let glass = Background(kind: .glass)

        /// Like ``glass``, but less shows through, so text stays clearer over a busy desktop.
        public static let thickGlass = Background(kind: .thickGlass)

        enum Kind: Hashable, Sendable {
            case standard
            case glass
            case thickGlass
        }

        let kind: Kind

        /// The material behind the window's content, or `nil` for the opaque background.
        var material: NSVisualEffectView.Material? {
            switch kind {
            case .standard: nil
            case .glass: .hudWindow
            case .thickGlass: .underWindowBackground
            }
        }
    }

    /// Window title used by ``SettingsWindowController``. Localize this in the host application.
    /// SwiftUI owns the title of a native ``SettingsScene``. Either way the selected page's title
    /// replaces it once a page is on screen.
    public var title: String

    /// How the window lets the user move between pages. Read once, when the window, scene or
    /// root view is created.
    public var style: Style

    /// What the window is drawn on, in either style.
    ///
    /// A window controller reads it once, when created. A ``SettingsScene`` and an embedded
    /// ``SettingsRootView`` take the value they are given with every update; going from the
    /// standard background to a glass one, or back, rebuilds their content.
    public var background: Background

    /// Fixed width of the settings window's content in the ``Style/sidebar`` style.
    ///
    /// In the ``Style/toolbar`` style a page is `contentWidth - sidebarWidth` wide — the width of
    /// the sidebar style's detail column.
    public var contentWidth: CGFloat

    /// Floor for the settings window's resizable content height. Sidebar style only: in the
    /// toolbar style the window takes each page's own height.
    public var minimumContentHeight: CGFloat

    /// Width of the page list. In the toolbar style it still takes part in the page width.
    public var sidebarWidth: CGFloat

    /// Width and height of every icon in the page list. Sidebar style only.
    public var sidebarIconSize: CGFloat

    /// Whether the detail pane shows its back and forward controls. Sidebar style only.
    ///
    /// Hiding the controls leaves the navigator working; only the buttons disappear.
    public var showsNavigationControls: Bool

    /// Whether the page list has a search field. Sidebar style only; the toolbar style never
    /// shows one.
    ///
    /// `.automatic`, the default, shows it once any page declares search keywords or items
    /// (``SettingsPage/searchKeywords(_:)``, ``SettingsPage/searchItems(_:)``). `.visible` shows
    /// it for page titles alone; `.hidden` never shows it. Read once, when the window, scene or
    /// root view is created.
    public var searchFieldVisibility: Visibility

    public init(
        title: String = "Settings",
        style: Style = .sidebar,
        background: Background = .standard,
        contentWidth: CGFloat = 715,
        minimumContentHeight: CGFloat = 400,
        sidebarWidth: CGFloat = 185,
        sidebarIconSize: CGFloat = 20,
        showsNavigationControls: Bool = true,
        searchFieldVisibility: Visibility = .automatic
    ) {
        self.title = title
        self.style = style
        self.background = background
        self.contentWidth = contentWidth
        self.minimumContentHeight = minimumContentHeight
        self.sidebarWidth = sidebarWidth
        self.sidebarIconSize = sidebarIconSize
        self.showsNavigationControls = showsNavigationControls
        self.searchFieldVisibility = searchFieldVisibility
    }

    /// Sidebar style, and ``searchFieldVisibility`` is `.visible`, or `.automatic` with a page
    /// that declares search keywords or items.
    func showsSearchField(hasDeclaredSearchEntries: Bool) -> Bool {
        guard style == .sidebar else { return false }
        return SettingsSearchIndex.showsSearchField(
            visibility: searchFieldVisibility,
            hasDeclaredSearchEntries: hasDeclaredSearchEntries
        )
    }

    /// The width a page gets in either style: the sidebar style's detail column.
    var pageWidth: CGFloat {
        contentWidth - sidebarWidth
    }
}

#endif
