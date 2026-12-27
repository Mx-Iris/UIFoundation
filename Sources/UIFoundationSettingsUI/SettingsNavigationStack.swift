#if Settings && (os(iOS) || os(visionOS))

import SwiftUI

/// The settings pages as iOS presents them: a list of the pages, each row
/// pushing its content, with a Done button on the list.
///
/// The counterpart of the macOS settings window's sidebar. A UIKit app
/// presents it through ``SettingsViewController``; a SwiftUI app can put it
/// in a sheet directly:
///
/// ```swift
/// .sheet(isPresented: $showsSettings) {
///     SettingsNavigationStack {
///         SettingsPage("Theme", plainSymbol: "paintpalette") { ThemeSettingsView() }
///     }
/// }
/// ```
///
/// The list can carry a search field in the navigation bar — see the
/// `searchFieldVisibility` parameter. While its query is not empty the list
/// shows the results instead of the pages. A page result pushes the page; an
/// item result pushes the item's page, scrolled to the control marked with
/// ``SwiftUI/View/settingsSearchTarget(_:)`` and highlighting it. Going back
/// returns to the results.
@available(iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
public struct SettingsNavigationStack: View {
    /// The size the list draws each page's icon at — the size of the icons in
    /// the system Settings app's list.
    static let rowIconSize: CGFloat = 29

    private let title: String
    private let pages: [SettingsPage]
    private let onDone: (() -> Void)?
    private let searchIndex: SettingsSearchIndex
    private let showsSearchField: Bool

    @Environment(\.dismiss) private var dismiss

    /// - Parameters:
    ///   - title: The list's navigation title. Localize this in the host
    ///     application.
    ///   - onDone: What the Done button does. When `nil`, it dismisses the
    ///     presentation the stack is in.
    ///   - searchFieldVisibility: Whether the list has a search field.
    ///     `.automatic`, the default, shows it once any page declares search
    ///     keywords or items (``SettingsPage/searchKeywords(_:)``,
    ///     ``SettingsPage/searchItems(_:)``). `.visible` shows it for page
    ///     titles alone; `.hidden` never shows it.
    ///   - pages: The list's rows, in order.
    public init(
        title: String = "Settings",
        onDone: (() -> Void)? = nil,
        searchFieldVisibility: Visibility = .automatic,
        @SettingsPageBuilder pages: () -> [SettingsPage]
    ) {
        self.init(title: title, onDone: onDone, searchFieldVisibility: searchFieldVisibility, pages: pages())
    }

    init(
        title: String,
        onDone: (() -> Void)?,
        searchFieldVisibility: Visibility,
        pages: [SettingsPage]
    ) {
        self.title = title
        self.onDone = onDone
        self.pages = pages
        let searchIndex = SettingsSearchIndex(pages: pages)
        self.searchIndex = searchIndex
        self.showsSearchField = searchIndex.showsSearchField(visibility: searchFieldVisibility)
    }

    public var body: some View {
        NavigationStack {
            SettingsNavigationStackList(
                pages: pages,
                searchIndex: searchIndex,
                showsSearchField: showsSearchField
            )
            .navigationTitle(title)
            .navigationDestination(for: SettingsPage.ID.self) { pageID in
                if let page = pages.first(where: { $0.id == pageID }) {
                    page.content
                        .navigationTitle(page.title)
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
            .navigationDestination(for: SettingsSearchDestination.self) { destination in
                if let page = pages.first(where: { $0.id == destination.pageID }) {
                    SettingsSearchRevealedPage(page: page, request: destination.revealRequest)
                        .navigationTitle(page.title)
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        if let onDone {
                            onDone()
                        } else {
                            dismiss()
                        }
                    } label: {
                        // `bundle: #bundle`: without it the lookup goes to
                        // `Bundle.main` and silently renders the key.
                        Text("Done", bundle: #bundle, comment: "Button that closes the settings presented on iOS.")
                    }
                }
            }
        }
    }
}

/// The stack's root: the page list, or — while the search query is not
/// empty — the results.
///
/// Owns the query, so typing re-runs this view and not the stack around it
/// or the pages pushed onto it. It stays alive while a page is pushed, which
/// is why going back finds the results still there.
@available(iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
private struct SettingsNavigationStackList: View {
    let pages: [SettingsPage]
    let searchIndex: SettingsSearchIndex
    let showsSearchField: Bool

    @State private var searchQuery = ""

    var body: some View {
        Group {
            switch searchIndex.listContent(for: searchQuery) {
            case .pages:
                pageList
            case .results(let results):
                List(results) { result in
                    resultRow(result)
                }
            case .noResults:
                ContentUnavailableView.search(text: searchQuery)
            }
        }
        .modifier(SettingsNavigationStackSearchable(isEnabled: showsSearchField, query: $searchQuery))
    }

    /// The prominent pages, when there are any, in a group of their own at the top.
    @ViewBuilder
    private var pageList: some View {
        let prominentPages = pages.prominentPages
        if prominentPages.isEmpty {
            List(pages) { page in
                pageRow(for: page)
            }
        } else {
            List {
                Section {
                    ForEach(prominentPages) { page in
                        NavigationLink(value: page.id) {
                            SettingsProminentPageLabel(page: page, iconSize: SettingsNavigationStack.rowIconSize)
                        }
                    }
                }
                Section {
                    ForEach(pages.ordinaryPages) { page in
                        pageRow(for: page)
                    }
                }
            }
        }
    }

    private func pageRow(for page: SettingsPage) -> some View {
        NavigationLink(value: page.id) {
            Label {
                Text(page.title)
            } icon: {
                SettingsPageIcon(page.icon, size: SettingsNavigationStack.rowIconSize)
            }
        }
    }

    /// A page result pushes the page's identifier, as the page's own row
    /// does; an item result pushes a ``SettingsSearchDestination``.
    @ViewBuilder
    private func resultRow(_ result: SettingsSearchResult) -> some View {
        let label = SettingsSearchResultLabel(
            result: result,
            pageIcon: pages.first { $0.id == result.id.pageID }?.icon,
            iconSize: SettingsNavigationStack.rowIconSize
        )
        if let destination = SettingsSearchDestination(resultID: result.id) {
            NavigationLink(value: destination) { label }
        } else {
            NavigationLink(value: result.id.pageID) { label }
        }
    }
}

/// Adds the search field — at its default place, the navigation bar's search
/// bar — only when it is shown at all.
@available(iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
private struct SettingsNavigationStackSearchable: ViewModifier {
    let isEnabled: Bool
    @Binding var query: String

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            // The system's own prompt ("Search") and its own localization.
            content.searchable(text: $query)
        } else {
            content
        }
    }
}

/// An item result's page: scrolls to the item and highlights it once, when
/// the push shows it.
///
/// The request lives in the page's own state and is cleared once revealed,
/// so coming back to the page from deeper in the stack does not reveal it
/// again. The highlight keeps its full duration regardless — the reveal
/// container ends it in a task of its own.
@available(iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
private struct SettingsSearchRevealedPage: View {
    let page: SettingsPage

    @State private var pendingRequest: SettingsSearchRevealRequest?

    init(page: SettingsPage, request: SettingsSearchRevealRequest) {
        self.page = page
        self._pendingRequest = State(initialValue: request)
    }

    var body: some View {
        SettingsSearchRevealContainer(
            pageID: page.id,
            content: page.content,
            request: pendingRequest,
            onReveal: { revealedRequest in
                if pendingRequest == revealedRequest {
                    pendingRequest = nil
                }
            }
        )
    }
}

#endif
