#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import UIFoundationAppleInternalObjC

/// An `NSView` subclass that identifies itself as a bar to AppKit's macOS 26+ scroll pockets by
/// answering `_scrollPocketElementStyle` with `NSView.barScrollPocketElementStyle` (matching
/// Xcode's `NSViewWithScrollPocketElementStyleBar`).
open class ScrollPocketBarView: NSView {
    @available(macOS 26.0, *)
    open override var _scrollPocketElementStyle: Int {
        NSView.barScrollPocketElementStyle
    }
}

#endif
