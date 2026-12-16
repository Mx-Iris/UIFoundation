#if Settings && (os(macOS) || os(iOS) || os(visionOS))

import SwiftUI

/// What a list of settings pages shows for the current search query.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
enum SettingsSearchListContent: Equatable {
    /// The query is empty or only whitespace: the page list, as without search.
    case pages
    /// The results, best first, in place of the pages.
    case results([SettingsSearchResult])
    /// The query found nothing.
    case noResults
}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
extension SettingsSearchIndex {
    /// Whether a page list with this index shows a search field: `.visible` always, `.hidden`
    /// never, `.automatic` once a page declares search keywords or items.
    ///
    /// The one rule for both hosts — the macOS sidebar applies it through
    /// `SettingsConfiguration`, the list host on iOS, Mac Catalyst and visionOS directly.
    static func showsSearchField(visibility: Visibility, hasDeclaredSearchEntries: Bool) -> Bool {
        switch visibility {
        case .automatic:
            return hasDeclaredSearchEntries
        case .visible:
            return true
        case .hidden:
            return false
        }
    }

    /// Whether a page list built from this index shows a search field.
    func showsSearchField(visibility: Visibility) -> Bool {
        Self.showsSearchField(visibility: visibility, hasDeclaredSearchEntries: hasDeclaredSearchEntries)
    }

    /// What the list shows for `query`.
    func listContent(for query: String) -> SettingsSearchListContent {
        if query.allSatisfy(\.isWhitespace) {
            return .pages
        }
        let results = results(for: query)
        return results.isEmpty ? .noResults : .results(results)
    }
}

/// Where the list host navigates for an item result: the item's page, revealing the item.
///
/// A page result needs none — it pushes the page's identifier, as the page's own row does.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
struct SettingsSearchDestination: Hashable {
    let pageID: SettingsPage.ID
    let itemID: SettingsSearchItem.ID

    /// The destination of an item result; `nil` for a page result.
    init?(resultID: SettingsSearchResult.ID) {
        guard let itemID = resultID.itemID else { return nil }
        self.pageID = resultID.pageID
        self.itemID = itemID
    }

    /// The request the pushed page reveals when it appears.
    ///
    /// Every push builds a new page with state of its own, so the sequence never has to tell
    /// two requests apart.
    var revealRequest: SettingsSearchRevealRequest {
        SettingsSearchRevealRequest(pageID: pageID, itemID: itemID, sequence: 0)
    }
}

#endif
