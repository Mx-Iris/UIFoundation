#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import FrameworkToolbox
import UIFoundationAppleInternalObjC

/// Coordinates a full-height navigator `NSScrollView` with top and bottom floating overlay bars on
/// macOS 26 and later, matching Xcode's `IDENavigatorArea` / `IDEExplorableNavigatorView` scroll
/// pocket layout.
///
/// Key responsibilities on macOS 26+:
/// - Adds the depth of ``topOverlayViews`` and ``bottomOverlayViews`` (minus any safe area already
///   inherited from outside) to `scrollView.additionalSafeAreaInsets`.
/// - Disables `scrollView.contentView.automaticallyAdjustsContentInsets` while keeping
///   `scrollView.automaticallyAdjustsContentInsets = true` so AppKit sizes the bottom scroll
///   pocket from `scrollView.contentInsets.bottom` and keeps scrollers clear of the bars.
/// - Sets `clipView.contentInsets` to `safeAreaInsets` plus ``topContentInsetBeyondSafeArea`` on
///   top, preserving the user's scroll distance across inset changes on flipped clip views.
/// - Registers top, inherited top, and bottom overlay views as scroll pocket containers, enables
///   always-shown pockets on both edges and ``FrameworkToolbox/scrollPocketSeparatorsStopAtScroller``,
///   and applies pocket style `2` on macOS 26 while leaving macOS 27+ at the default `0`.
///
/// Before macOS 26, this coordinator is a complete no-op so hosts keep their stacked layout.
@MainActor
public final class NavigatorScrollViewLayout: NSObject {
    /// Additional padding below the top safe area before the first row begins (matches Xcode's
    /// `safeAreaInsets.top + 8`).
    public static let topContentInsetBeyondSafeArea: CGFloat = 8

    public let scrollView: NSScrollView

    /// Overlay views owned by the page that float over the scroll view's top edge.
    public let topOverlayViews: [NSView]

    /// Overlay views owned by the page that float over the scroll view's bottom edge.
    public let bottomOverlayViews: [NSView]

    /// Overlay views outside the page that float over the scroll view's top edge (for example, a
    /// shared navigator tab bar). Registered as top pocket containers without adding safe area,
    /// since their depth already arrives via inherited safe area insets.
    public var inheritedTopOverlayViews: [NSView] = [] {
        didSet {
            updateTopPocketContainers()
        }
    }

    private var registeredTopPocketContainers: [NSView] = []
    private var registeredBottomPocketContainers: [NSView] = []
    private var safeAreaInsetsObservation: NSKeyValueObservation?
    private var isInvalidated = false
    /// Set while an inset change left the list at the end of the document instead of where it was scrolled.
    private var scrollPositionHeldAtEnd: ScrollPositionHeldAtEnd?

    public init(scrollView: NSScrollView, topOverlayViews: [NSView] = [], bottomOverlayViews: [NSView] = []) {
        self.scrollView = scrollView
        self.topOverlayViews = topOverlayViews
        self.bottomOverlayViews = bottomOverlayViews
        super.init()

        guard #available(macOS 26.0, *) else { return }

        scrollView.automaticallyAdjustsContentInsets = true
        scrollView.contentView.automaticallyAdjustsContentInsets = false
        scrollView.box.alwaysShownScrollPocketEdges = [.top, .bottom]
        scrollView.box.scrollPocketSeparatorsStopAtScroller = true
        for bottomOverlayView in bottomOverlayViews {
            scrollView.box.registerScrollPocketContainer(bottomOverlayView, on: .bottom)
        }
        registeredBottomPocketContainers = bottomOverlayViews
        updateTopPocketContainers()
        if #unavailable(macOS 27.0) {
            scrollView.box.setScrollPocketStyle(2, on: .top)
            scrollView.box.setScrollPocketStyle(2, on: .bottom)
        }

        safeAreaInsetsObservation = scrollView.observe(\.safeAreaInsets) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.update()
            }
        }
        for view in [scrollView] + topOverlayViews + bottomOverlayViews {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(viewFrameDidChange(_:)),
                name: NSView.frameDidChangeNotification,
                object: view
            )
        }

        update()
    }

    /// Recomputes additional safe area insets and clip-view content insets from the current frames
    /// and inherited safe area. No-op before macOS 26 or after ``invalidate()``.
    public func update() {
        guard !isInvalidated, #available(macOS 26.0, *) else { return }
        updateAdditionalSafeAreaInsets()
        updateContentInsets()
    }

    /// Unregisters all scroll pocket containers and stops observing safe area and frame changes.
    /// Safe to call more than once.
    public func invalidate() {
        guard !isInvalidated else { return }
        isInvalidated = true
        safeAreaInsetsObservation?.invalidate()
        safeAreaInsetsObservation = nil
        NotificationCenter.default.removeObserver(self)
        guard #available(macOS 26.0, *) else { return }
        for view in registeredTopPocketContainers {
            scrollView.box.unregisterScrollPocketContainer(view, on: .top)
        }
        registeredTopPocketContainers.removeAll()
        for view in registeredBottomPocketContainers {
            scrollView.box.unregisterScrollPocketContainer(view, on: .bottom)
        }
        registeredBottomPocketContainers.removeAll()
    }

    deinit {
        safeAreaInsetsObservation?.invalidate()
        NotificationCenter.default.removeObserver(self)
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                invalidate()
            }
        }
    }

    @objc private func viewFrameDidChange(_ notification: Notification) {
        update()
    }

    private func updateTopPocketContainers() {
        guard !isInvalidated, #available(macOS 26.0, *) else { return }
        var topPocketContainers: [NSView] = []
        for view in topOverlayViews + inheritedTopOverlayViews where !topPocketContainers.contains(where: { $0 === view }) {
            topPocketContainers.append(view)
        }
        for view in registeredTopPocketContainers where !topPocketContainers.contains(where: { $0 === view }) {
            scrollView.box.unregisterScrollPocketContainer(view, on: .top)
        }
        for view in topPocketContainers where !registeredTopPocketContainers.contains(where: { $0 === view }) {
            scrollView.box.registerScrollPocketContainer(view, on: .top)
        }
        registeredTopPocketContainers = topPocketContainers
    }

    private func updateAdditionalSafeAreaInsets() {
        let additionalSafeAreaInsets = scrollView.additionalSafeAreaInsets
        let safeAreaInsets = scrollView.safeAreaInsets
        let inheritedTopInset = safeAreaInsets.top - additionalSafeAreaInsets.top
        let inheritedBottomInset = safeAreaInsets.bottom - additionalSafeAreaInsets.bottom
        let topInset = max(0, depth(coveredBy: topOverlayViews, from: .top) - inheritedTopInset)
        let bottomInset = max(0, depth(coveredBy: bottomOverlayViews, from: .bottom) - inheritedBottomInset)
        guard topInset != additionalSafeAreaInsets.top || bottomInset != additionalSafeAreaInsets.bottom else { return }
        scrollView.additionalSafeAreaInsets = NSEdgeInsets(
            top: topInset,
            left: additionalSafeAreaInsets.left,
            bottom: bottomInset,
            right: additionalSafeAreaInsets.right
        )
    }

    private func updateContentInsets() {
        let clipView = scrollView.contentView
        let safeAreaInsets = scrollView.safeAreaInsets
        let contentInsets = NSEdgeInsets(
            top: safeAreaInsets.top + Self.topContentInsetBeyondSafeArea,
            left: 0,
            bottom: safeAreaInsets.bottom,
            right: 0
        )
        let previousContentInsets = clipView.contentInsets
        guard !NSEdgeInsetsEqual(previousContentInsets, contentInsets) else { return }
        // A list the last change held at the document's end, and nobody scrolled since, goes by where it
        // was before that. A tab view takes an unselected tab's page out of the window, which takes the
        // safe area from outside away and brings it back later: measured from where the list is held, a
        // list scrolled to its end would come back short of it by the bars' height.
        let scrolledDistance = if let scrollPositionHeldAtEnd, scrollPositionHeldAtEnd.origin == clipView.bounds.minY {
            scrollPositionHeldAtEnd.scrolledDistance
        } else {
            clipView.bounds.minY + previousContentInsets.top
        }
        scrollPositionHeldAtEnd = nil
        clipView.contentInsets = contentInsets
        guard clipView.isFlipped else { return }
        var targetBounds = clipView.bounds
        targetBounds.origin.y = scrolledDistance - contentInsets.top
        let constrainedOrigin = clipView.constrainBoundsRect(targetBounds).origin
        clipView.scroll(to: constrainedOrigin)
        scrollView.reflectScrolledClipView(clipView)
        if constrainedOrigin.y < targetBounds.minY {
            scrollPositionHeldAtEnd = ScrollPositionHeldAtEnd(scrolledDistance: scrolledDistance, origin: clipView.bounds.minY)
        }
    }

    private struct ScrollPositionHeldAtEnd {
        /// How far the list was scrolled from its top before the change.
        let scrolledDistance: CGFloat
        /// Where the change left the clip view's bounds.
        let origin: CGFloat
    }

    private enum Edge {
        case top
        case bottom
    }

    private func depth(coveredBy overlayViews: [NSView], from edge: Edge) -> CGFloat {
        let bounds = scrollView.bounds
        let edgeIsAtMinimumY = (edge == .top) == scrollView.isFlipped
        return overlayViews.reduce(0) { deepestDepth, overlayView in
            let overlayFrame = scrollView.convert(overlayView.bounds, from: overlayView)
            let depth = edgeIsAtMinimumY ? overlayFrame.maxY - bounds.minY : bounds.maxY - overlayFrame.minY
            return max(deepestDepth, depth)
        }
    }
}

#endif
