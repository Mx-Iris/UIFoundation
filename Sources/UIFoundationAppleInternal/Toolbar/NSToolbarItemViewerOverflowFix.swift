#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import ObjectiveC.runtime
import OSToolbox

/// Patches `-[NSToolbarItemViewer participatesInOverflow]` on macOS versions earlier than 26 so
/// hidden toolbar items (`itemPosition == 3`) do not trigger or appear in the overflow chevron.
///
/// On macOS 26 and later AppKit performs this check itself, so ``install()`` is a no-op there.
public enum NSToolbarItemViewerOverflowFix {
    private static let hiddenItemPosition: Int = 3
    private static let installationLock = Mutex(false)

    /// Installs the swizzle at most once on systems older than macOS 26. Safe to call repeatedly.
    public static func install() {
        guard #unavailable(macOS 26.0) else { return }
        let shouldInstall = installationLock.withLock { isInstalled in
            guard !isInstalled else { return false }
            isInstalled = true
            return true
        }
        guard shouldInstall else { return }

        guard let viewerClass = NSClassFromString("NSToolbarItemViewer") else { return }
        let participatesSelector = NSSelectorFromString("participatesInOverflow")
        guard let participatesMethod = class_getInstanceMethod(viewerClass, participatesSelector) else { return }

        typealias ParticipatesIMP = @convention(c) (AnyObject, Selector) -> ObjCBool
        let originalIMP = method_getImplementation(participatesMethod)
        let originalParticipates = unsafeBitCast(originalIMP, to: ParticipatesIMP.self)

        let itemPositionSelector = NSSelectorFromString("itemPosition")
        typealias ItemPositionIMP = @convention(c) (AnyObject, Selector) -> Int

        let replacement: @convention(block) (AnyObject) -> ObjCBool = { receiver in
            if let itemPositionMethod = class_getInstanceMethod(type(of: receiver), itemPositionSelector) {
                let itemPosition = unsafeBitCast(method_getImplementation(itemPositionMethod), to: ItemPositionIMP.self)
                if itemPosition(receiver, itemPositionSelector) == hiddenItemPosition {
                    return ObjCBool(false)
                }
            }
            return originalParticipates(receiver, participatesSelector)
        }
        let replacementIMP = imp_implementationWithBlock(replacement)
        method_setImplementation(participatesMethod, replacementIMP)
    }
}

#endif
