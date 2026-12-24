#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// A split view whose dividers can be given a thickness and a colour.
///
/// `NSSplitView` leaves both to a subclass to override; this one lets them be set. A thick, clear
/// divider makes a gap between two panes that can still be dragged:
///
/// ```swift
/// let splitView = SplitView()
/// splitView.isVertical = true   // side by side; a new split view has its panes one above the other
/// splitView.dividerThickness = 8
/// splitView.dividerColor = .clear
/// splitViewController.splitView = splitView
/// ```
///
/// AppKit takes a divider away with a collapsed pane only while it is at most 2 points thick, and
/// leaves the gap of a thicker one. In an `XiblessSplitViewController` a divider with a thickness of
/// its own goes with the pane however thick it is. With another delegate, return `true` from
/// `splitView(_:shouldHideDividerAt:)`.
///
/// A split view controller gives no subclass that overrides `dividerColor`, as this one does, the vibrant
/// divider it has beside a sidebar of its own (macOS 27.2).
open class SplitView: NSSplitView {
    private var customDividerThickness: CGFloat?
    private var customDividerColor: NSColor?

    /// Whether `dividerThickness` was set, rather than coming from the divider style.
    var hasCustomDividerThickness: Bool { customDividerThickness != nil }

    /// The thickness of the dividers. Until it is set, the one of `dividerStyle`.
    open override var dividerThickness: CGFloat {
        get { customDividerThickness ?? super.dividerThickness }
        set {
            let previousThickness = dividerThickness
            customDividerThickness = newValue
            guard newValue != previousThickness else { return }
            updateDividers()
        }
    }

    /// The colour of the dividers. Until it is set, the one of `dividerStyle`.
    open override var dividerColor: NSColor {
        get { customDividerColor ?? super.dividerColor }
        set {
            customDividerColor = newValue
            updateDividers()
        }
    }

    /// A split view asks for the thickness when it makes the constraints between its panes, and for the
    /// colour when it makes the views that show the dividers, and keeps both. Only another divider style
    /// makes it ask again (macOS 27.2), so it gets one for a moment.
    private func updateDividers() {
        let currentDividerStyle = dividerStyle
        dividerStyle = currentDividerStyle == .thin ? .paneSplitter : .thin
        dividerStyle = currentDividerStyle
    }
}

#endif
