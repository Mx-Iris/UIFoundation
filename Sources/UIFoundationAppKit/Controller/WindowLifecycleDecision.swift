#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// What ``WindowLifecycleController`` does about the app's windows when the user opens the app again.
///
/// Worked out from the state of the windows alone, so that a test can go through every case.
enum WindowLifecycleDecision: Equatable {
    /// AppKit does the right thing by itself: it unhides the app, or activates it.
    case leaveToAppKit
    case deminiaturize(windowIndex: Int)
    case orderFront(windowIndex: Int)
    /// There is no window to bring back.
    case askDelegate

    struct WindowState: Equatable {
        /// Whether the window is one the Dock icon stands for.
        var isPrimary: Bool
        /// Whether the window belongs to a document that is still open.
        var isDocumentWindow = false
        var isVisible = false
        var isMiniaturized = false

        /// Whether the user has the window, on screen or in the Dock.
        var isOpen: Bool { isVisible || isMiniaturized }
    }

    /// - Parameter windows: Every window of the app, in the order the indices of the decision refer to.
    static func forReopening(isApplicationHidden: Bool, windows: [WindowState]) -> WindowLifecycleDecision {
        // Hiding the app orders all of its windows out, so none of them can be told from a closed one.
        guard !isApplicationHidden else { return .leaveToAppKit }

        if windows.contains(where: { $0.isPrimary && $0.isVisible }) {
            return .leaveToAppKit
        }
        if let windowIndex = windows.firstIndex(where: { $0.isPrimary && $0.isMiniaturized }) {
            return .deminiaturize(windowIndex: windowIndex)
        }
        // Only a document tells a window that was ordered out from one that was closed.
        if let windowIndex = windows.firstIndex(where: { $0.isPrimary && $0.isDocumentWindow }) {
            return .orderFront(windowIndex: windowIndex)
        }
        return .askDelegate
    }

    /// Whether `appleEvent` is the one that opens an app that already runs.
    static func isReopening(_ appleEvent: NSAppleEventDescriptor?) -> Bool {
        guard let appleEvent else { return false }
        return appleEvent.eventClass == AEEventClass(kCoreEventClass)
            && appleEvent.eventID == AEEventID(kAEReopenApplication)
    }

    /// Whether `appleEvent` is the one that launches an app as a login item.
    static func isLaunchingAtLogin(_ appleEvent: NSAppleEventDescriptor?) -> Bool {
        guard let appleEvent else { return false }
        return appleEvent.eventClass == AEEventClass(kCoreEventClass)
            && appleEvent.eventID == AEEventID(kAEOpenApplication)
            && appleEvent.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }
}

#endif
