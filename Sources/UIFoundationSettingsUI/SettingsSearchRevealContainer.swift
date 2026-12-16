#if Settings && (os(macOS) || os(iOS) || os(visionOS))

import SwiftUI

/// Asks the page `pageID` to scroll to the target of `itemID` and highlight it.
///
/// `sequence` tells two requests for the same item apart, so selecting another result and then
/// this one again reveals it again.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
struct SettingsSearchRevealRequest: Hashable {
    let pageID: SettingsPage.ID
    let itemID: SettingsSearchItem.ID
    let sequence: Int
}

/// Wraps a page's content so a search result can scroll to one of its controls and highlight it.
///
/// The page stays opaque: a `ScrollViewReader` finds the view that
/// `settingsSearchTarget(_:)` marked, at any depth, by its ``SettingsSearchTargetIdentifier``. An
/// identifier nobody marked scrolls nothing.
///
/// On a request for this page it yields the main actor once, so the page's update lands first,
/// scrolls the target to the centre — animated unless Reduce Motion is on — highlights it, and
/// reports the request through `onReveal`. The highlight ends after ``highlightDuration`` on the
/// environment's ``SwiftUICore/EnvironmentValues/settingsSearchHighlightClock``. Ending it runs in
/// a task of its own, keyed by the highlighted request: when `onReveal` clears the request, the
/// reveal task is cancelled but the highlight keeps its full duration.
///
/// The highlight belongs to the page it was revealed on. In the macOS sidebar the container stays
/// where it is when the navigator moves, so its state outlives a page change, and an item
/// identifier is unique only within its page: the container publishes the highlighted item only
/// while that page is the one it shows.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
struct SettingsSearchRevealContainer: View {
    static let highlightDuration: Duration = .seconds(2)

    let pageID: SettingsPage.ID
    let content: AnyView
    let request: SettingsSearchRevealRequest?
    let onReveal: (SettingsSearchRevealRequest) -> Void

    @State private var highlightedRequest: SettingsSearchRevealRequest?
    @Environment(\.settingsSearchHighlightClock) private var clock
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        ScrollViewReader { proxy in
            content
                .environment(\.settingsSearchHighlightedItemID, highlightedItemID)
                .task(id: request) { await reveal(using: proxy) }
                .task(id: highlightedRequest) { await endHighlightAfterDuration() }
        }
    }

    /// Decided in the same pass that shows a page, so another page never sees the item for a frame.
    private var highlightedItemID: SettingsSearchItem.ID? {
        guard let highlightedRequest, highlightedRequest.pageID == pageID else { return nil }
        return highlightedRequest.itemID
    }

    private func reveal(using proxy: ScrollViewProxy) async {
        guard let request, request.pageID == pageID else { return }
        await Task.yield()
        guard !Task.isCancelled else { return }

        let target = SettingsSearchTargetIdentifier(itemID: request.itemID)
        if reducesMotion {
            proxy.scrollTo(target, anchor: .center)
        } else {
            withAnimation {
                proxy.scrollTo(target, anchor: .center)
            }
        }
        highlightedRequest = request
        onReveal(request)
    }

    private func endHighlightAfterDuration() async {
        guard highlightedRequest != nil else { return }
        do {
            try await clock.sleep(for: Self.highlightDuration)
        } catch {
            return
        }
        highlightedRequest = nil
    }
}

#endif
