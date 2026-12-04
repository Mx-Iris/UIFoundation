#if AppleInternal && FilterUI && os(macOS)

import AppKit
import Testing
@testable import UIFoundationAppleInternal

/// Records the delegate calls the menu forwards.
private final class RecordingMenuDelegate: NSObject, NSMenuDelegate {
    var needsUpdateCount = 0

    func menuNeedsUpdate(_ menu: NSMenu) {
        needsUpdateCount += 1
    }
}

/// Forwards to whatever the menu reported as its delegate when it was
/// installed, as a delegate proxy (RxCocoa's, for one) does. The cap stands in
/// for the stack overflow a real proxy would run into.
private final class ForwardingMenuDelegate: NSObject, NSMenuDelegate {
    weak var forwardTarget: NSMenuDelegate?
    var forwardCount = 0

    func menuNeedsUpdate(_ menu: NSMenu) {
        forwardCount += 1
        guard forwardCount < 50 else { return }
        forwardTarget?.menuNeedsUpdate?(menu)
    }
}

@Suite("FilteringMenu")
@MainActor
struct FilteringMenuTests {
    // MARK: - Delegate wrapping

    @Test("assigning back the delegate the menu reports keeps the delegate it wraps")
    func reassigningTheReportedDelegateKeepsTheWrappedOne() throws {
        let menu = FilteringMenu(title: "")
        let recorder = RecordingMenuDelegate()
        menu.delegate = recorder

        // The getter reports the menu itself — AppKit reaches the filtering
        // through it — so a save-and-restore assigns the menu to itself.
        menu.delegate = menu.delegate

        try #require(menu.wrappedDelegate === recorder, "the menu now wraps itself, and every delegate call recurses")
        menu.menuNeedsUpdate(menu)
        #expect(recorder.needsUpdateCount == 1)
    }

    @Test("a delegate proxy that forwards back to the menu does not recurse")
    func forwardingProxyDoesNotRecurse() {
        let menu = FilteringMenu(title: "")
        let proxy = ForwardingMenuDelegate()
        proxy.forwardTarget = menu.delegate
        menu.delegate = proxy

        menu.menuNeedsUpdate(menu)

        #expect(proxy.forwardCount == 1)
    }

    // MARK: - Finding the menu typing goes to

    @Test("typing goes to the deepest open submenu, and the walk stops at a closed one")
    func deepestOpenMenuStopsAtAClosedSubmenu() {
        let rootMenu = NSMenu()
        let openSubmenu = NSMenu()
        let closedSubmenu = NSMenu()
        var highlightedSubmenuQueryCount = 0

        let targetMenu = FilteringMenu.deepestOpenMenu(
            startingAt: rootMenu,
            highlightedSubmenu: { menu in
                highlightedSubmenuQueryCount += 1
                // Ends the loop the walk used to spin in forever.
                if highlightedSubmenuQueryCount > 1_000 { return nil }
                if menu === rootMenu { return openSubmenu }
                if menu === openSubmenu { return closedSubmenu }
                return nil
            },
            isOpen: { $0 === openSubmenu }
        )

        #expect(targetMenu === openSubmenu)
        #expect(highlightedSubmenuQueryCount < 10, "the walk spun \(highlightedSubmenuQueryCount) times on a closed submenu")
    }

    @Test("without an open submenu, typing goes to the menu itself")
    func deepestOpenMenuWithoutOpenSubmenu() {
        let rootMenu = NSMenu()
        let closedSubmenu = NSMenu()

        let targetMenu = FilteringMenu.deepestOpenMenu(
            startingAt: rootMenu,
            highlightedSubmenu: { $0 === rootMenu ? closedSubmenu : nil },
            isOpen: { _ in false }
        )

        #expect(targetMenu === rootMenu)
    }

    // MARK: - Filtering

    /// Before the menu has opened there is no Carbon menu, and filtering used
    /// to read the content view it never fetched. That read is undefined
    /// behaviour, so this cannot be made to fail reliably; it pins that
    /// filtering works without one.
    @Test("filtering works before the menu has a Carbon menu")
    func filteringWithoutCarbonMenu() {
        let menu = FilteringMenu(title: "")
        let alphaItem = menu.addItem(withTitle: "Alpha", action: nil, keyEquivalent: "")
        let betaItem = menu.addItem(withTitle: "Beta", action: nil, keyEquivalent: "")
        #expect(menu.carbonMenu == nil)

        menu.performFiltering(with: "alp", in: menu)

        #expect(!alphaItem.isHidden)
        #expect(betaItem.isHidden)
    }
}

#endif
