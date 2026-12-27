#if Settings && os(macOS)

import SwiftUI

/// The settings window's content: a sidebar of pages beside the selected page, or — with
/// ``SettingsConfiguration/Style/toolbar`` — the pages as tabs.
///
/// The toolbar style is a `TabView`. Inside a ``SettingsScene`` SwiftUI turns it into the
/// classic toolbar tabs; embedded anywhere else it is the system's `NSTabView`, tabs on top.
///
/// Usually reached through ``SettingsWindowController`` or ``SettingsScene``;
/// use this directly only when embedding the settings UI somewhere other than
/// its own presentation.
///
/// ```swift
/// SettingsRootView {
///     SettingsPage("General", symbol: "gearshape") { GeneralPage() }
///     SettingsPage("Updates", symbol: "arrow.down.circle") { UpdatesPage() }
/// }
/// ```
///
/// Which page is on screen lives in a ``SettingsNavigator``, which also backs
/// the back / forward buttons. Pass one in to drive the view from code; leave
/// it out and the view keeps its own.
///
/// The three regions are separate `View` types rather than computed properties
/// on this one, so that each invalidates on its own. Everything this body reads
/// is either stored on the view or a reference — no observed property of the
/// navigator is touched here, so navigating does not re-run the root at all: it
/// re-runs the sidebar (selection moved), the detail pane (different page), and
/// the toolbar controls (availability flipped), each on its own account.
///
/// In the sidebar style the page list can carry a search field — see
/// ``SettingsConfiguration/searchFieldVisibility``. Its query and results live in an internal
/// session the view keeps for itself; only the sidebar's search view reads the query, so typing
/// re-runs that view alone.
@available(macOS 14.0, *)
public struct SettingsRootView: View {
    private let pages: [SettingsPage]

    /// Precomputed in `init` rather than derived in `body`: `.onChange` needs an
    /// `Equatable` witness for the page list, and mapping the array on every
    /// body evaluation allocates once per pass for a value that only changes
    /// when the view is rebuilt with different pages.
    private let pageIdentifiers: [SettingsPage.ID]

    private let style: SettingsConfiguration.Style
    private let background: SettingsConfiguration.Background
    private let pageWidth: CGFloat
    private let sidebarWidth: CGFloat
    private let sidebarIconSize: CGFloat
    private let showsNavigationControls: Bool

    /// Built in `init`, like ``pageIdentifiers``: it folds every title and declaration once per
    /// page list rather than once per keystroke.
    private let searchIndex: SettingsSearchIndex
    private let showsSearchField: Bool

    /// See ``SwiftUI/View/settingsPageBackgroundRemoved(for:ownsWindow:)``.
    private let ownsWindow: Bool

    /// See ``SwiftUI/View/settingsTitleBarTint(_:)``. Only in this library's own window, which has
    /// the transparent title bar that goes with it.
    private let titleBarTint: SettingsTint?

    private let providedNavigator: SettingsNavigator?
    private let providedSearchSession: SettingsSearchSession?

    /// Used when the caller does not supply a navigator. `@State` so it
    /// survives the view value being rebuilt — a plain `let` would hand out a
    /// fresh navigator, and an empty history, on every re-render.
    @State private var ownNavigator: SettingsNavigator

    /// The search's query, selection and reveal request, kept like ``ownNavigator``. Tests pass
    /// their own through the internal initializer to drive it without typing.
    @State private var ownSearchSession = SettingsSearchSession()

    /// - Parameters:
    ///   - configuration: Window and sidebar customization. Embedded, this view
    ///     uses the style, the background, the sidebar and navigation-control values,
    ///     and — in the toolbar style — `contentWidth` and `sidebarWidth` for the page
    ///     width; the title and the window size belong to the window. A glass
    ///     background shows what is behind the window; glass and a tint both reach past this
    ///     view only into a safe area above and below it.
    ///   - navigator: Drives the selection and history. Defaults to one of the
    ///     view's own, starting on the first page.
    ///   - pages: Sidebar entries, in order.
    @MainActor
    public init(
        configuration: SettingsConfiguration = .init(),
        navigator: SettingsNavigator? = nil,
        @SettingsPageBuilder pages: () -> [SettingsPage]
    ) {
        self.init(configuration: configuration, navigator: navigator, searchSession: nil, pages: pages)
    }

    /// - Parameters:
    ///   - searchSession: Drives the search. Defaults to one of the view's own.
    ///   - ownsWindow: Whether this view is all there is in the window, in one of this library's.
    @MainActor
    init(
        configuration: SettingsConfiguration,
        navigator: SettingsNavigator?,
        searchSession: SettingsSearchSession? = nil,
        ownsWindow: Bool = false,
        @SettingsPageBuilder pages: () -> [SettingsPage]
    ) {
        let resolvedPages = pages()
        self.pages = resolvedPages
        self.pageIdentifiers = resolvedPages.map(\.id)
        self.style = configuration.style
        self.background = configuration.background
        self.pageWidth = configuration.pageWidth
        self.sidebarWidth = configuration.sidebarWidth
        self.sidebarIconSize = configuration.sidebarIconSize
        self.showsNavigationControls = configuration.showsNavigationControls
        let searchIndex = SettingsSearchIndex(pages: resolvedPages)
        self.searchIndex = searchIndex
        self.showsSearchField = configuration.showsSearchField(
            hasDeclaredSearchEntries: searchIndex.hasDeclaredSearchEntries
        )
        self.ownsWindow = ownsWindow
        self.titleBarTint = ownsWindow && configuration.needsTransparentTitleBar ? configuration.background.tint : nil
        self.providedNavigator = navigator
        self.providedSearchSession = searchSession
        _ownNavigator = State(initialValue: SettingsNavigator(initialPageID: resolvedPages.first?.id))
    }

    private var navigator: SettingsNavigator { providedNavigator ?? ownNavigator }

    private var searchSession: SettingsSearchSession { providedSearchSession ?? ownSearchSession }

    public var body: some View {
        Group {
            switch style.kind {
            case .sidebar:
                NavigationSplitView {
                    SettingsSidebar(
                        pages: pages,
                        searchIndex: searchIndex,
                        navigator: navigator,
                        searchSession: searchSession,
                        showsSearchField: showsSearchField,
                        width: sidebarWidth,
                        iconSize: sidebarIconSize,
                        background: background
                    )
                } detail: {
                    SettingsDetailPane(
                        pages: pages,
                        navigator: navigator,
                        searchSession: searchSession,
                        showsNavigationControls: showsNavigationControls
                    )
                    .settingsTitleBarTint(titleBarTint)
                }
                .settingsWindowChrome()
                // Out here rather than in the detail pane, or the pages a page pushes turn
                // opaque — see the modifier.
                .settingsPageBackgroundRemoved(for: background, ownsWindow: ownsWindow)
            case .toolbar:
                SettingsToolbarTabView(
                    pages: pages,
                    navigator: navigator,
                    pageWidth: pageWidth,
                    background: background,
                    ownsWindow: ownsWindow
                )
            }
        }
        .settingsBackground(background)
        .onChange(of: pageIdentifiers, initial: true) { _, availablePageIDs in
            navigator.pruneHistory(keeping: Set(availablePageIDs))
            if navigator.currentPageID == nil, let firstPageID = availablePageIDs.first {
                navigator.navigate(to: firstPageID)
            }
        }
    }
}

/// The pages as a `TabView`, each tab sized by ``SettingsToolbarPage``.
///
/// The selection binds to the navigator the same way the sidebar's `List` does, so a tab click
/// records a visit and `navigate(to:)` switches the tab. The icons are monochrome template
/// images (``SettingsToolbarIcon``), which follow the appearance on their own.
@available(macOS 14.0, *)
private struct SettingsToolbarTabView: View {
    let pages: [SettingsPage]
    let navigator: SettingsNavigator
    let pageWidth: CGFloat
    let background: SettingsConfiguration.Background
    let ownsWindow: Bool

    var body: some View {
        @Bindable var boundNavigator = navigator
        let maximumHeight = SettingsToolbarPage.maximumHeight(on: nil)

        TabView(selection: $boundNavigator.currentPageID) {
            ForEach(pages) { page in
                SettingsToolbarPage(
                    page: page,
                    width: pageWidth,
                    maximumHeight: maximumHeight,
                    background: background,
                    ownsWindow: ownsWindow
                )
                    .tabItem {
                        Label {
                            Text(page.title)
                        } icon: {
                            Image(nsImage: SettingsToolbarIcon.image(for: page.icon, title: page.title))
                                .renderingMode(.template)
                        }
                    }
                    // The selection is optional, so the tags must be too.
                    .tag(Optional(page.id))
            }
        }
    }
}

/// The sidebar column: the page list, or — with the search field shown — the search view
/// around it.
@available(macOS 14.0, *)
private struct SettingsSidebar: View {
    let pages: [SettingsPage]
    let searchIndex: SettingsSearchIndex
    let navigator: SettingsNavigator
    let searchSession: SettingsSearchSession
    let showsSearchField: Bool
    let width: CGFloat
    let iconSize: CGFloat
    let background: SettingsConfiguration.Background

    var body: some View {
        Group {
            if showsSearchField {
                SettingsSidebarSearchContent(
                    pages: pages,
                    searchIndex: searchIndex,
                    navigator: navigator,
                    searchSession: searchSession,
                    iconSize: iconSize,
                    background: background
                )
            } else {
                SettingsSidebarPageList(pages: pages, navigator: navigator, iconSize: iconSize, background: background)
            }
        }
        // The sidebar cannot be collapsed (see `settingsWindowChrome()`), so the
        // toggle would be inert — and an inert button is worse than no button.
        //
        // This has to *remove* the item rather than empty it out. Hiding the
        // item's `view` leaves the `NSToolbarItem` visible, and from macOS 26
        // every visible item gets an `NSToolbarPlatterView` of its own, so the
        // emptied-out toggle draws as a blank glass capsule beside the traffic
        // lights. Measured on macOS 27: the platter follows the item being
        // visible — neither `isBordered` (SwiftUI already leaves it `false`
        // here) nor the state of its view has any effect on it.
        //
        // Xcode's own settings window reaches the same place through
        // `NavigationSplitView(…).fixedSidebar(true)`, which is SwiftUI SPI and
        // absent from the public swiftinterface. This is its public counterpart,
        // and it is available from macOS 14 — the floor of this module.
        .toolbar(removing: .sidebarToggle)
        .settingsSidebarBackground(background)
        // **This pair's order is load-bearing.** `toolbar(removing:)` wraps the
        // list in a `ModifiedContent`, and with the width applied first the
        // column-width preference does not survive that wrapping: the sidebar
        // silently falls back to `NavigationSplitView`'s own minimum (measured:
        // 144pt against the 185 asked for), taking the detail pane's toolbar
        // items left with it. Applying the width last keeps it on the outside,
        // where the split view still reads it. The search field's `.searchable`
        // sits inside `SettingsSidebarSearchContent`, within both.
        .navigationSplitViewColumnWidth(width)
    }
}

/// The page list, the prominent pages in a group of their own at the top.
@available(macOS 14.0, *)
private struct SettingsSidebarPageList: View {
    let pages: [SettingsPage]
    let navigator: SettingsNavigator
    let iconSize: CGFloat
    let background: SettingsConfiguration.Background

    var body: some View {
        // A key-path binding into the navigator rather than a hand-written
        // `Binding(get:set:)`: no closure is allocated per body evaluation, and
        // the pair compares equal across updates.
        @Bindable var boundNavigator = navigator

        let prominentPages = pages.prominentPages

        // `List(_:selection:)` and `ForEach` tag each row with the element's `id` already,
        // so no explicit `.tag` is needed.
        if prominentPages.isEmpty {
            List(pages, selection: $boundNavigator.currentPageID) { page in
                row(for: page)
            }
        } else {
            List(selection: $boundNavigator.currentPageID) {
                Section {
                    ForEach(prominentPages) { page in
                        SettingsProminentPageLabel(page: page, iconSize: iconSize)
                            .settingsSidebarIconTint(for: background)
                    }
                }
                Section {
                    ForEach(pages.ordinaryPages) { page in
                        row(for: page)
                    }
                }
            }
        }
    }

    private func row(for page: SettingsPage) -> some View {
        Label {
            Text(page.title)
        } icon: {
            SettingsPageIcon(page.icon, size: iconSize)
        }
        .settingsSidebarIconTint(for: background)
    }
}

/// The search field above the page list, and the results that replace the list while the
/// query is not empty.
///
/// The only view that reads the query, so typing re-runs this one and nothing else.
@available(macOS 14.0, *)
private struct SettingsSidebarSearchContent: View {
    let pages: [SettingsPage]
    let searchIndex: SettingsSearchIndex
    let navigator: SettingsNavigator
    let searchSession: SettingsSearchSession
    let iconSize: CGFloat
    let background: SettingsConfiguration.Background

    var body: some View {
        @Bindable var boundSession = searchSession
        let query = searchSession.query

        Group {
            if query.allSatisfy(\.isWhitespace) {
                SettingsSidebarPageList(pages: pages, navigator: navigator, iconSize: iconSize, background: background)
            } else {
                let results = searchIndex.results(for: query)
                if results.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    SettingsSearchResultsList(
                        pages: pages,
                        results: results,
                        navigator: navigator,
                        searchSession: searchSession,
                        iconSize: iconSize,
                        background: background
                    )
                }
            }
        }
        // The system's own prompt ("Search") and its own localization.
        .searchable(text: $boundSession.query, placement: .sidebar)
        // Return opens the first result.
        .onSubmit(of: .search) {
            searchSession.openFirstResult(in: searchIndex, with: navigator)
        }
    }
}

/// The results, best first. Selecting one opens it through the session.
@available(macOS 14.0, *)
private struct SettingsSearchResultsList: View {
    let pages: [SettingsPage]
    let results: [SettingsSearchResult]
    let navigator: SettingsNavigator
    let searchSession: SettingsSearchSession
    let iconSize: CGFloat
    let background: SettingsConfiguration.Background

    var body: some View {
        @Bindable var boundSession = searchSession

        List(results, selection: $boundSession.selectedResultID) { result in
            SettingsSearchResultLabel(
                result: result,
                pageIcon: pages.first { $0.id == result.id.pageID }?.icon,
                iconSize: iconSize
            )
            .settingsSidebarIconTint(for: background)
        }
        .onChange(of: searchSession.selectedResultID) { _, selectedResultID in
            guard let selectedResultID else { return }
            searchSession.open(selectedResultID, with: navigator)
        }
    }
}

/// The selected page, plus the toolbar it carries.
@available(macOS 14.0, *)
private struct SettingsDetailPane: View {
    let pages: [SettingsPage]
    let navigator: SettingsNavigator
    let searchSession: SettingsSearchSession
    let showsNavigationControls: Bool

    var body: some View {
        // The `Group` is load-bearing: it lets `.toolbar` apply whether or not
        // a page resolved. This is not the single-child case — the content is a
        // conditional, not one concrete view.
        Group {
            if let selectedPage {
                // Reading the reveal request here re-runs the pane when a search result asks
                // for one — only when the user picks a result, so the cost is acceptable.
                SettingsSearchRevealContainer(
                    pageID: selectedPage.id,
                    content: selectedPage.content,
                    request: searchSession.revealRequest,
                    onReveal: { searchSession.markRevealed($0) }
                )
                .navigationTitle(selectedPage.title)
            }
        }
        .toolbar {
            if showsNavigationControls {
                ToolbarItem(placement: .navigation) {
                    // A child view, so that reading `canGoBack` / `canGoForward`
                    // happens in *its* body. Reading them here would make the
                    // whole detail pane — the settings page itself — re-run
                    // every time a button's availability flipped.
                    SettingsNavigationControls(navigator: navigator)
                }
            }
        }
    }

    private var selectedPage: SettingsPage? {
        pages.first { $0.id == navigator.currentPageID } ?? pages.first
    }
}

/// The back / forward pair, in the leading slot of the detail pane — the same
/// place Xcode and System Settings put theirs.
///
/// **One toolbar item holding a `ControlGroup` in the `.navigation` style**,
/// which is exactly what Xcode's settings window does. Verified against a
/// view-hierarchy capture of Xcode's own window: both produce
///
/// ```
/// NSToolbarItemViewer
///  < ToolbarItemHostingView<_ViewList_View>
///   < AppKitPlatformViewHost<PlatformViewRepresentableAdaptor<AppKitSegmentedControlAdaptor>>
///    < SwiftUISegmentedControl
/// ```
///
/// with the same `segmentCount` (2), `trackingMode` (`.momentary`),
/// `segmentStyle` (`.separated`), `controlSize` (`.extraLarge`) and fitting size
/// (73 × 36).
///
/// Two things this rules out, both measured: two adjacent `ToolbarItem`s are two
/// toolbar items drawing as two separate controls, and a `ControlGroup` *without*
/// `.navigation` resolves to a native item with no hosting view at all. Only this
/// spelling lands on the segmented control.
@available(macOS 14.0, *)
private struct SettingsNavigationControls: View {
    let navigator: SettingsNavigator

    var body: some View {
        ControlGroup {
            Button {
                navigator.goBack()
            } label: {
                // `bundle: #bundle` is required inside a package: without it the
                // lookup goes to `Bundle.main`, misses, and silently renders the
                // key.
                Label {
                    Text("Back", bundle: #bundle, comment: "Settings window toolbar button that returns to the previously visited page.")
                } icon: {
                    Image(systemName: "chevron.backward")
                }
            }
            .disabled(!navigator.canGoBack)
            .keyboardShortcut("[", modifiers: .command)

            Button {
                navigator.goForward()
            } label: {
                Label {
                    Text("Forward", bundle: #bundle, comment: "Settings window toolbar button that returns to the page visited before going back.")
                } icon: {
                    Image(systemName: "chevron.forward")
                }
            }
            .disabled(!navigator.canGoForward)
            .keyboardShortcut("]", modifiers: .command)
        }
        .controlGroupStyle(.navigation)
    }
}

#endif
