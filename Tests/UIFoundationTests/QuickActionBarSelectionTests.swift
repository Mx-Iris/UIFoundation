#if QuickActionBar && os(macOS)

import AppKit
import Testing
@testable import UIFoundationAppKit

@Suite("QuickActionBar selection")
@MainActor
struct QuickActionBarSelectionTests {
    @Test("selecting the first result tells the content source, like any other row")
    func selectingTheFirstResultIsReported() throws {
        guard NSScreen.main != nil else { return }

        _ = NSApplication.shared
        let contentSource = SelectionRecordingContentSource.make()
        let actionBar = QuickActionBar(configuration: .init(width: 480, resultsHeight: 240))
        actionBar.contentSource = contentSource
        actionBar.present()
        defer { actionBar.cancel() }

        // Pushing results selects the first row, as the bar does for a search.
        actionBar.provideResultIdentifiers(["alpha", "beta"])
        let window = try #require(actionBar.quickActionBarWindow)
        let resultsTable = try #require(Self.firstDescendant(ofType: NSTableView.self, in: window.results))
        try #require(resultsTable.selectedRow == 0)

        // `didSelectItem` is documented as "called when an item is selected";
        // the results view skipped row 0, so the first result never was.
        #expect(contentSource.selectedItems.contains(AnyHashable("alpha")), "\(contentSource.selectedItems)")

        resultsTable.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        let lastSelectedItem: AnyHashable? = contentSource.selectedItems.last
        #expect(lastSelectedItem == AnyHashable("beta"))
    }

    private static func firstDescendant<View: NSView>(ofType type: View.Type, in view: NSView) -> View? {
        if let match = view as? View { return match }
        for subview in view.subviews {
            if let match = firstDescendant(ofType: type, in: subview) { return match }
        }
        return nil
    }
}

/// Supplies a plain row for every item and records the items the bar reports
/// selected.
///
/// Every instance is kept alive for the rest of the run. The bar holds its
/// content source weakly and its results view traps if the content source is
/// gone when results arrive.
private final class SelectionRecordingContentSource: NSObject, QuickActionBarContentSource {
    @MainActor private static var everyInstance: [SelectionRecordingContentSource] = []

    @MainActor static func make() -> SelectionRecordingContentSource {
        let contentSource = SelectionRecordingContentSource()
        everyInstance.append(contentSource)
        return contentSource
    }

    private(set) var selectedItems: [AnyHashable] = []

    func quickActionBar(_ quickActionBar: QuickActionBar, itemsForSearchTermTask task: QuickActionBar.SearchTask) {
        task.complete(with: [])
    }

    func quickActionBar(_ quickActionBar: QuickActionBar, viewForItem item: AnyHashable, searchTerm: String) -> NSView? {
        NSTextField(labelWithString: "\(item)")
    }

    func quickActionBar(_ quickActionBar: QuickActionBar, didSelectItem item: AnyHashable) {
        selectedItems.append(item)
    }

    func quickActionBar(_ quickActionBar: QuickActionBar, didActivateItem item: AnyHashable) {}
}

#endif
