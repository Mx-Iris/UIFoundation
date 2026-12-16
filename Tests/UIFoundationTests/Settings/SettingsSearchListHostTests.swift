#if Settings && os(macOS)

import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// The platform-independent decisions behind the list host's search — `SettingsNavigationStack`
/// on iOS, Mac Catalyst and visionOS: whether the field shows, what the list shows for a query,
/// and where a result navigates. The test target does not link `UIFoundationSettingsUI` on those
/// platforms, so the decisions are checked here and the views are covered by cross-compiling.
@Suite("Settings search in the list host")
struct SettingsSearchListHostTests {

    private func page(_ title: String, id: String) -> SettingsPage {
        SettingsPage(title, id: id, symbol: "gearshape") { Text(title) }
    }

    private var undeclaredIndex: SettingsSearchIndex {
        SettingsSearchIndex(pages: [
            page("General", id: "general"),
            page("Editor", id: "editor"),
        ])
    }

    private var declaredIndex: SettingsSearchIndex {
        SettingsSearchIndex(pages: [
            page("General", id: "general"),
            page("Editor", id: "editor").searchItems {
                SettingsSearchItem("Font Size", id: "editor.fontSize", keywords: ["zoom"])
                SettingsSearchItem("Tab Width", id: "editor.tabWidth")
            },
            page("Fonts", id: "fonts"),
        ])
    }

    @Test("the search field shows per its visibility, as in the macOS sidebar")
    func navigationStackShowsTheSearchFieldPerVisibility() {
        #expect(declaredIndex.showsSearchField(visibility: .automatic))
        #expect(!undeclaredIndex.showsSearchField(visibility: .automatic))
        #expect(declaredIndex.showsSearchField(visibility: .visible))
        #expect(undeclaredIndex.showsSearchField(visibility: .visible))
        #expect(!declaredIndex.showsSearchField(visibility: .hidden))
        #expect(!undeclaredIndex.showsSearchField(visibility: .hidden))
    }

    @Test("the macOS configuration and the list host apply one rule")
    func macOSConfigurationAgreesWithTheListHost() {
        for visibility in [Visibility.automatic, .visible, .hidden] {
            for index in [declaredIndex, undeclaredIndex] {
                let configuration = SettingsConfiguration(searchFieldVisibility: visibility)
                #expect(
                    configuration.showsSearchField(hasDeclaredSearchEntries: index.hasDeclaredSearchEntries)
                        == index.showsSearchField(visibility: visibility),
                    "visibility \(visibility), declarations \(index.hasDeclaredSearchEntries)"
                )
            }
        }
    }

    @Test("a non-empty query lists results instead of pages")
    func nonEmptyQueryListsResultsInsteadOfPages() {
        let index = declaredIndex

        for query in ["", " ", "\n\t ", "\u{3000}"] {
            #expect(index.listContent(for: query) == .pages, "query \(query.debugDescription)")
        }

        let fontResults = index.results(for: "font")
        #expect(fontResults.count == 2)
        #expect(index.listContent(for: "font") == .results(fontResults))
        #expect(index.listContent(for: " font ") == .results(fontResults))

        #expect(index.listContent(for: "zzz") == .noResults)
    }

    @Test("an item result pushes its page and reveals the item")
    func itemResultPushesThePageAndRevealsTheItem() throws {
        let result = try #require(declaredIndex.results(for: "zoom").first)
        #expect(result.id == SettingsSearchResult.ID(pageID: "editor", itemID: "editor.fontSize"))

        let destination = try #require(SettingsSearchDestination(resultID: result.id))
        #expect(destination.pageID == "editor")
        #expect(destination.itemID == "editor.fontSize")

        let request = destination.revealRequest
        #expect(request.pageID == "editor")
        #expect(request.itemID == "editor.fontSize")
    }

    @Test("a page result pushes the page only")
    func pageResultPushesThePageOnly() throws {
        let result = try #require(declaredIndex.results(for: "fonts").first)
        #expect(result.id == SettingsSearchResult.ID(pageID: "fonts", itemID: nil))

        #expect(SettingsSearchDestination(resultID: result.id) == nil)
    }
}

#endif
