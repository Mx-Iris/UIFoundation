#if Settings && os(macOS)

import Observation

/// What the sidebar's search shares with the detail pane: the query, the result the user
/// picked, and the item the detail pane is asked to reveal.
///
/// Held by ``SettingsRootView`` for the life of the window; hosts never see it. The sidebar's
/// search view is the only one that reads ``query``, so typing re-runs that view alone, and the
/// detail pane is the only one that reads ``revealRequest``.
///
/// The page on screen stays the navigator's: opening a result goes through
/// ``SettingsNavigator/navigate(to:)``, so back and forward see it like any other visit.
@available(macOS 14.0, *)
@MainActor
@Observable
final class SettingsSearchSession {
    /// What the search field holds. Changing it drops the result selection: the selected
    /// result may not be among the new results, and a stale selection would read as chosen.
    var query = "" {
        didSet {
            if query != oldValue {
                selectedResultID = nil
            }
        }
    }

    /// The result selected in the sidebar. The results list opens a result when this changes to
    /// it; writing the same value again opens nothing, as `List` never writes back an
    /// unchanged selection.
    var selectedResultID: SettingsSearchResult.ID?

    /// The item the detail pane should scroll to and highlight, until it reports it revealed.
    private(set) var revealRequest: SettingsSearchRevealRequest?

    /// Numbers the requests, so opening the same item again after another is a new request.
    @ObservationIgnored private var lastRevealSequence = 0

    /// Navigates through the navigator, so history records the visit, then asks the detail
    /// pane to reveal the item. A page result only navigates. A result on the page already on
    /// screen records no visit — the navigator ignores a move to where it is — but is revealed.
    func open(_ resultID: SettingsSearchResult.ID, with navigator: SettingsNavigator) {
        navigator.navigate(to: resultID.pageID)
        guard let itemID = resultID.itemID else {
            revealRequest = nil
            return
        }
        lastRevealSequence += 1
        revealRequest = SettingsSearchRevealRequest(
            pageID: resultID.pageID,
            itemID: itemID,
            sequence: lastRevealSequence
        )
    }

    /// What Return in the search field does: opens the first result for ``query``.
    func openFirstResult(in searchIndex: SettingsSearchIndex, with navigator: SettingsNavigator) {
        guard let firstResult = searchIndex.results(for: query).first else { return }
        selectedResultID = firstResult.id
    }

    /// Clears the request once revealed, so coming back to the page through history does not
    /// reveal it again. Ignores a request that has already been replaced.
    func markRevealed(_ request: SettingsSearchRevealRequest) {
        guard revealRequest == request else { return }
        revealRequest = nil
    }
}

#endif
