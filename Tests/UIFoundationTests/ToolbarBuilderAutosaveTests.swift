#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundationToolbox
@testable import UIFoundationAppKit

/// Automatic identifiers come from a process-wide counter in creation order, so
/// the same toolbar can get different identifiers on the next launch — another
/// window opened first, a release that adds an item. A configuration autosaved
/// under them is then restored onto the wrong toolbar or the wrong items.
@Suite("NSToolbar builder autosaving")
@MainActor
struct ToolbarBuilderAutosaveTests {
    private static let explicitToolbarIdentifier = NSToolbar.Identifier("UIFoundationTests.ToolbarBuilderAutosave")

    @Test("a customizable toolbar whose items have automatic identifiers does not autosave")
    func automaticItemIdentifiersDoNotAutosave() {
        let toolbar = NSToolbar(Self.explicitToolbarIdentifier) {
            NSToolbar.Item(title: "Refresh")
            NSToolbar.Item(title: "Share")
        }

        #expect(toolbar.allowsUserCustomization)
        #expect(!toolbar.autosavesConfiguration)
    }

    @Test("a customizable toolbar with an automatic identifier does not autosave")
    func automaticToolbarIdentifierDoesNotAutosave() {
        let toolbar = NSToolbar {
            NSToolbar.Item(NSToolbarItem.Identifier("refresh"), title: "Refresh")
        }

        #expect(!toolbar.autosavesConfiguration)
    }

    @Test("a customizable toolbar named throughout autosaves")
    func explicitIdentifiersAutosave() {
        let toolbar = NSToolbar(Self.explicitToolbarIdentifier) {
            NSToolbar.Item(NSToolbarItem.Identifier("refresh"), title: "Refresh")
            NSToolbar.View(NSToolbarItem.Identifier("status"), view: NSView())
            NSToolbar.Item(NSToolbarItem.Identifier("share"), title: "Share")
        }

        #expect(toolbar.autosavesConfiguration)
    }

    @Test("a toolbar the user cannot customize does not autosave")
    func nonCustomizableToolbarDoesNotAutosave() {
        let toolbar = NSToolbar(Self.explicitToolbarIdentifier, allowsUserCustomization: false) {
            NSToolbar.Item(NSToolbarItem.Identifier("refresh"), title: "Refresh")
        }

        #expect(!toolbar.autosavesConfiguration)
    }

    @Test("a tracking separator with a generated identifier stops autosaving too")
    func automaticTrackingSeparatorDoesNotAutosave() {
        let toolbar = NSToolbar(Self.explicitToolbarIdentifier) {
            NSToolbar.Item(NSToolbarItem.Identifier("refresh"), title: "Refresh")
            NSToolbar.TrackingSeparator(splitView: NSSplitView(), dividerIndex: 0)
        }

        #expect(!toolbar.autosavesConfiguration)
    }

    @Test("an explicitly named separator keeps a toolbar autosaving")
    func explicitSeparatorKeepsAutosaving() {
        let toolbar = NSToolbar(Self.explicitToolbarIdentifier) {
            NSToolbar.Item(NSToolbarItem.Identifier("refresh"), title: "Refresh")
            NSToolbar.box.separator(NSToolbarItem.Identifier("separator"))
        }

        #expect(toolbar.autosavesConfiguration)
    }

    @Test("two separators get different identifiers")
    func separatorsHaveDistinctIdentifiers() {
        let firstSeparator = NSToolbar.box.separator()
        let secondSeparator = NSToolbar.box.separator()

        // A shared identifier appears twice in the default list, and both
        // lookups return the first item: one NSToolbarItem inserted twice.
        #expect(firstSeparator.identifier != secondSeparator.identifier)
    }
}

#endif
