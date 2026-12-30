#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import Testing
import AppKit
@testable import UIFoundationAppKit

@Suite("WindowLifecycleDecision")
struct WindowLifecycleDecisionTests {
    private typealias WindowState = WindowLifecycleDecision.WindowState

    private static func appleEvent(identifier: Int) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(identifier),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
    }

    // MARK: Reopening

    @Test("a hidden app is left to AppKit, whatever its windows look like")
    func hiddenApplication() {
        let closedWindow = WindowState(isPrimary: true)
        #expect(WindowLifecycleDecision.forReopening(isApplicationHidden: true, windows: []) == .leaveToAppKit)
        #expect(WindowLifecycleDecision.forReopening(isApplicationHidden: true, windows: [closedWindow]) == .leaveToAppKit)
    }

    @Test("a visible primary window leaves the reopen to AppKit")
    func visiblePrimaryWindow() {
        let windows = [
            WindowState(isPrimary: true, isMiniaturized: true),
            WindowState(isPrimary: true, isVisible: true),
        ]
        #expect(WindowLifecycleDecision.forReopening(isApplicationHidden: false, windows: windows) == .leaveToAppKit)
    }

    @Test("a visible window that is not primary does not count")
    func visibleAuxiliaryWindow() {
        let windows = [WindowState(isPrimary: false, isVisible: true)]
        #expect(WindowLifecycleDecision.forReopening(isApplicationHidden: false, windows: windows) == .askDelegate)
    }

    @Test("a miniaturized primary window comes back instead of a new one")
    func miniaturizedPrimaryWindow() {
        let windows = [
            WindowState(isPrimary: false, isMiniaturized: true),
            WindowState(isPrimary: true, isDocumentWindow: true),
            WindowState(isPrimary: true, isMiniaturized: true),
        ]
        #expect(WindowLifecycleDecision.forReopening(isApplicationHidden: false, windows: windows) == .deminiaturize(windowIndex: 2))
    }

    @Test("the window of an open document comes back when it was ordered out")
    func orderedOutDocumentWindow() {
        let windows = [
            WindowState(isPrimary: false, isVisible: true),
            WindowState(isPrimary: true, isDocumentWindow: true),
        ]
        #expect(WindowLifecycleDecision.forReopening(isApplicationHidden: false, windows: windows) == .orderFront(windowIndex: 1))
    }

    @Test("a closed window without a document stays closed, and the delegate is asked")
    func closedWindow() {
        #expect(WindowLifecycleDecision.forReopening(isApplicationHidden: false, windows: [WindowState(isPrimary: true)]) == .askDelegate)
        #expect(WindowLifecycleDecision.forReopening(isApplicationHidden: false, windows: []) == .askDelegate)
    }

    // MARK: The Apple event

    @Test("only the reopen event counts as reopening")
    func reopenEvent() {
        #expect(WindowLifecycleDecision.isReopening(Self.appleEvent(identifier: kAEReopenApplication)))
        #expect(!WindowLifecycleDecision.isReopening(Self.appleEvent(identifier: kAEOpenApplication)))
        #expect(!WindowLifecycleDecision.isReopening(nil))
    }
}

#endif
