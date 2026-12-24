#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import UIFoundationToolbox

/// Holds floating platters over a canvas, which gets every click, drag and scroll that is not on one of
/// them.
///
/// Put it over the canvas, beside it in the same superview, and place each platter with constraints to
/// this view, or by its frame:
///
/// ```swift
/// let controls = FloatingPlatterContainerView()
/// controls.addPlatterView(zoomPlatter)
/// zoomPlatter.translatesAutoresizingMaskIntoConstraints = false
/// NSLayoutConstraint.activate([
///     zoomPlatter.centerXAnchor.constraint(equalTo: controls.centerXAnchor),
///     zoomPlatter.bottomAnchor.constraint(equalTo: controls.bottomAnchor, constant: -12),
/// ])
/// ```
///
/// Subclass it to place the platters by a rule of your own, in `layout()`: give each its `fittingSize`.
/// Their frames are in the coordinates of this view, and flipped if the subclass is.
///
/// From macOS 26 on the glass of all its platters is drawn in one go.
open class FloatingPlatterContainerView: XiblessView {
    /// The view the platters are in: what the glass container shows, or a plain view before macOS 26.
    private let platterSuperview = PlatterSuperview()

    /// An `NSGlassEffectContainerView`; `nil` before macOS 26.
    private var glassContainerView: NSView?

    /// The platters, the one in front last.
    public var platterViews: [FloatingPlatterView] {
        platterSuperview.subviews.compactMap { $0 as? FloatingPlatterView }
    }

    /// How near two platters have to be to melt into one, from macOS 26 on. 0 by default: they never do.
    public var meltingDistance: CGFloat = 0 {
        didSet {
            if #available(macOS 26.0, *) {
                (glassContainerView as? NSGlassEffectContainerView)?.spacing = meltingDistance
            }
        }
    }

    /// Here and not in the initializer, so that a subclass finds it done in its own `setup()`.
    open override func setup() {
        super.setup()
        platterSuperview.containerView = self
        if #available(macOS 26.0, *) {
            let glassContainerView = NSGlassEffectContainerView()
            glassContainerView.spacing = meltingDistance
            glassContainerView.contentView = platterSuperview
            box.addSubview(glassContainerView, fill: true)
            self.glassContainerView = glassContainerView
        } else {
            box.addSubview(platterSuperview, fill: true)
        }
    }

    /// Puts `platterView` in front of the others.
    public func addPlatterView(_ platterView: FloatingPlatterView) {
        platterSuperview.addSubview(platterView)
    }

    /// Takes `platterView` out, if it is one of the platters.
    public func removePlatterView(_ platterView: FloatingPlatterView) {
        guard platterView.superview === platterSuperview else { return }
        platterView.removeFromSuperview()
    }

    /// Only the platters take the mouse. An event goes to the view it hits and up from there, so one this
    /// view kept would never reach the canvas, which is beside it and not above it.
    open override func hitTest(_ point: NSPoint) -> NSView? {
        let locationInView = superview.map { convert(point, from: $0) } ?? point
        let isOnPlatter = platterViews.contains { platterView in
            !platterView.isHidden && convert(platterView.bounds, from: platterView).contains(locationInView)
        }
        return isOnPlatter ? super.hitTest(point) : nil
    }
}

/// Counts from the same edge as the container, so that a platter's frame means what it says there.
private final class PlatterSuperview: NSView {
    weak var containerView: FloatingPlatterContainerView?

    override var isFlipped: Bool { containerView?.isFlipped ?? false }
}

#endif
