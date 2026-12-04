#if FilterUI && os(macOS)

import AppKit
import Testing
@testable import UIFoundationAppKit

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

@Suite("FilteringMenu_WithoutPrivateAPIUsage")
@MainActor
struct FilteringMenuWithoutPrivateAPIUsageTests {
    @Test("assigning back the delegate the menu reports keeps the delegate it wraps")
    func reassigningTheReportedDelegateKeepsTheWrappedOne() throws {
        let menu = FilteringMenu_WithoutPrivateAPIUsage(title: "")
        let recorder = RecordingMenuDelegate()
        menu.delegate = recorder

        menu.delegate = menu.delegate

        try #require(menu.wrappedDelegate === recorder, "the menu now wraps itself, and every delegate call recurses")
        menu.menuNeedsUpdate(menu)
        #expect(recorder.needsUpdateCount == 1)
    }

    @Test("a delegate proxy that forwards back to the menu does not recurse")
    func forwardingProxyDoesNotRecurse() {
        let menu = FilteringMenu_WithoutPrivateAPIUsage(title: "")
        let proxy = ForwardingMenuDelegate()
        proxy.forwardTarget = menu.delegate
        menu.delegate = proxy

        menu.menuNeedsUpdate(menu)

        #expect(proxy.forwardCount == 1)
    }
}

#endif
