#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// Propagates the height of a bar floating over the top edge of a sibling view into that view's
/// `additionalSafeAreaInsets.top` within the same layout pass.
///
/// Observing `NSView.frameDidChangeNotification` on a sibling bar runs inside the superview's
/// `layout()` immediately after `barView.frame` is assigned and before AppKit lays out
/// `coveredView`'s subtree, avoiding the one-pass lag that occurs when updating safe area from an
/// owning view controller's `viewDidLayout()`.
@MainActor
public final class FloatingBarSafeAreaLayout: NSObject {
    /// The bar floating over the top edge of ``coveredView``.
    public let barView: NSView

    /// The sibling view beneath the bar whose top safe area grows by the bar's height.
    public let coveredView: NSView

    public init(barView: NSView, coveredView: NSView) {
        self.barView = barView
        self.coveredView = coveredView
        super.init()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(barViewFrameDidChange(_:)),
            name: NSView.frameDidChangeNotification,
            object: barView
        )
        update()
    }

    @objc private func barViewFrameDidChange(_ notification: Notification) {
        update()
    }

    private func update() {
        let barHeight = barView.frame.height
        guard coveredView.additionalSafeAreaInsets.top != barHeight else { return }
        coveredView.additionalSafeAreaInsets.top = barHeight
    }
}

#endif
