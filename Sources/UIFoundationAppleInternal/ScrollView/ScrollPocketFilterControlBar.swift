#if canImport(AppKit) && !targetEnvironment(macCatalyst) && AppKitPlus && canImport(AppKitPlus)

import AppKit
import AppKitPlus
import UIFoundationAppleInternalObjC

/// An `NSFilterControlBar` subclass that identifies itself as a bar to AppKit's macOS 26+ scroll
/// pockets by answering `_scrollPocketElementStyle` with `NSView.barScrollPocketElementStyle`
/// (matching Xcode's `DVTFilterExpressionControlBar`).
open class ScrollPocketFilterControlBar: NSFilterControlBar {
    @available(macOS 26.0, *)
    open override var _scrollPocketElementStyle: Int {
        NSView.barScrollPocketElementStyle
    }
}

#endif
