//
//  Read off macOS 27.2's AppKit and measured on macOS 27.2.1 (26B131).
//  Reverse-engineering notes: Researchs/AppKit-NSScrollView-ScrollPocket-Internals.md, section 6
//  Decision record: Documentations/Evolutions/0046-scroll-pocket-separators-stop-at-scroller.md
//

#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import AssociatedObject
import FrameworkToolbox
import UIFoundationAppleInternalObjC

extension FrameworkToolbox where Base: NSScrollView {
    /// Whether the hairline AppKit draws along the content-facing edge of the scroll view's scroll pockets stops at a
    /// legacy vertical scroller instead of running across it. `false` until set, which is AppKit's behaviour.
    ///
    /// With scroll bars shown always, the vertical scroller takes a column of its own beside the clip view, and a
    /// pocket whose edge comes down into that column — the top pocket under a floating group row, which AppKit
    /// registers as one of the pocket's containers — draws its separator across the scroller. Turned on, every
    /// separator that lies at least a point inside the scroller's ends stops where the scroller starts; one along an
    /// end of the scroller, the border of a bar, stays whole, and so does every separator beside an overlay scroller.
    /// The pocket's blur and tint still reach across the whole scroll view.
    ///
    /// Works by masking AppKit's own separator layer, and keeps the mask up to date as the scroll view, its scroller
    /// and its pockets change. Does nothing before macOS 27, or where AppKit's pocket has no such layer.
    @MainActor
    public var scrollPocketSeparatorsStopAtScroller: Bool {
        get {
            base.scrollPocketSeparatorClipping != nil
        }
        nonmutating set {
            if newValue {
                guard base.scrollPocketSeparatorClipping == nil else { return }
                let clipping = ScrollPocketSeparatorClipping(scrollView: base)
                base.scrollPocketSeparatorClipping = clipping
                clipping.update()
            } else {
                base.scrollPocketSeparatorClipping?.stop()
                base.scrollPocketSeparatorClipping = nil
            }
        }
    }
}

/// Keeps the separators of one scroll view's scroll pockets off its legacy vertical scroller, for
/// `NSScrollView.box.scrollPocketSeparatorsStopAtScroller`.
///
/// AppKit resets the separator layer's frame, colour, opacity and z position on every pocket update — on scrolling
/// too — but never touches its mask (macOS 27.2, `sub_18B463018`). So rather than fight over the frame, this hangs a
/// mask on the layer that shows only the part to keep, and recomputes it whenever the geometry it depends on changes:
/// the clip view's frame and bounds, the vertical scroller's frame, and each pocket's frame. The notifications arrive
/// in the same layout pass as AppKit's own changes, so the mask lands in the same Core Animation commit.
///
/// Those notifications alone miss a page that comes up with its clip view already inset: the clip view and the
/// scroller post their last changes while the scroll view is joining the window, before it has a layer; AppKit then
/// gives it one, makes the pocket in the first layout and the separator after that, and nothing told this object about
/// any of it until the first scroll (measured on macOS 27.2.1). It therefore also watches, through key-value
/// observing, the scroll view's `layer`, which it gets on joining a window; that layer's `sublayers`, which gain the
/// layer of every pocket AppKit adds; and each pocket's `v8` layer's `sublayers`, which gain the separator.
/// `addSublayer(_:)` and `insertSublayer(_:at:)` post the notifications for `sublayers`. A change of the scroll view's
/// layer or of its layer tree also asks for one more update on the next turn of the main queue, in case AppKit records
/// a new pocket only after adding its view.
@MainActor
final class ScrollPocketSeparatorClipping: NSObject {
    /// The name of the pocket's layer tree, a sublayer of the pocket view's layer (macOS 27.2).
    private static let pocketLayerTreeName = "v8"

    /// The name of the separator layer AppKit makes in the pocket's layer tree (macOS 27.2, `sub_18B463018`).
    private static let separatorLayerName = "Separator"

    /// How far inside the scroller's ends a separator has to lie to be cut: one along an end is the border of a bar.
    private static let minimumDistanceFromScrollerEnd: CGFloat = 1

    /// A mask hung on one separator layer. A layer can be the mask of one layer only, so a pocket AppKit makes anew
    /// gets a new one.
    private struct HungMask {
        weak var separatorLayer: CALayer?
        let maskLayer: CALayer
    }

    private weak var scrollView: NSScrollView?
    private var observedClipView: NSClipView?
    private var observedScroller: NSScroller?
    private var observedPockets: [NSScrollView.ScrollPocketEdge: NSView] = [:]
    private var hungMasks: [NSScrollView.ScrollPocketEdge: HungMask] = [:]

    /// The scroll view's own layer, which it gets on joining a window, and the observation of it.
    private var scrollViewLayerAssignmentObservation: NSKeyValueObservation?
    /// The scroll view's layer, whose sublayers gain each pocket's layer, and the observation of them.
    private weak var observedScrollViewLayer: CALayer?
    private var scrollViewLayerObservation: NSKeyValueObservation?
    /// Each pocket's `v8` layer, whose sublayers gain the separator, and the observations of them.
    private var observedPocketLayerTrees: [NSScrollView.ScrollPocketEdge: CALayer] = [:]
    private var pocketLayerTreeObservations: [NSScrollView.ScrollPocketEdge: NSKeyValueObservation] = [:]

    private var isUpdating = false
    private var isDeferredUpdateScheduled = false

    init(scrollView: NSScrollView) {
        self.scrollView = scrollView
        super.init()
        scrollViewLayerAssignmentObservation = scrollView.observe(\.layer) { [weak self] _, _ in
            self?.layerTreeDidChange(asksForDeferredUpdate: true)
        }
    }

    /// The separator layer AppKit made in `pocket`, or `nil` when it has made none yet or its layer tree is not the
    /// one read off macOS 27.2.
    static func separatorLayer(in pocket: NSView) -> CALayer? {
        pocketLayerTree(in: pocket)?.sublayers?.first { $0.name == separatorLayerName }
    }

    /// The root of the layer tree the pocket draws through, a sublayer of the pocket view's layer.
    private static func pocketLayerTree(in pocket: NSView) -> CALayer? {
        pocket.layer?.sublayers?.first { $0.name == pocketLayerTreeName }
    }

    /// The mask this object hung on the separator of the pocket on `edge`, while it is hung there.
    func maskLayer(on edge: NSScrollView.ScrollPocketEdge) -> CALayer? {
        guard let hungMask = hungMasks[edge], let separatorLayer = hungMask.separatorLayer,
              separatorLayer.mask === hungMask.maskLayer else { return nil }
        return hungMask.maskLayer
    }

    /// Brings the observed views and every separator's mask up to date with the scroll view.
    func update() {
        // A mask or an observation set up here can make a layer tree post again while this runs.
        guard let scrollView, !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        observeCurrentViews(of: scrollView)
        for edge in NSScrollView.ScrollPocketEdge.allCases {
            updateSeparator(on: edge, of: scrollView)
        }
    }

    /// Takes every mask this object hung back off its separator and stops observing.
    func stop() {
        NotificationCenter.default.removeObserver(self)
        observedClipView = nil
        observedScroller = nil
        observedPockets = [:]
        scrollViewLayerAssignmentObservation?.invalidate()
        scrollViewLayerAssignmentObservation = nil
        scrollViewLayerObservation?.invalidate()
        scrollViewLayerObservation = nil
        observedScrollViewLayer = nil
        pocketLayerTreeObservations.values.forEach { $0.invalidate() }
        pocketLayerTreeObservations = [:]
        observedPocketLayerTrees = [:]
        scrollView = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for hungMask in hungMasks.values where hungMask.separatorLayer?.mask === hungMask.maskLayer {
            hungMask.separatorLayer?.mask = nil
        }
        CATransaction.commit()
        hungMasks = [:]
    }

    @objc private func geometryDidChange(_ notification: Notification) {
        update()
    }

    /// The scroll view got a layer, or a layer tree gained or lost a layer: a pocket, or a pocket's separator.
    /// Key-value notifications arrive on the thread that made the change, which for AppKit's views is the main thread.
    private nonisolated func layerTreeDidChange(asksForDeferredUpdate: Bool) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.update()
            }
            return
        }
        MainActor.assumeIsolated {
            update()
            if asksForDeferredUpdate {
                scheduleDeferredUpdate()
            }
        }
    }

    private func scheduleDeferredUpdate() {
        guard !isDeferredUpdateScheduled else { return }
        isDeferredUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            isDeferredUpdateScheduled = false
            update()
        }
    }

    // MARK: Observing

    private func observeCurrentViews(of scrollView: NSScrollView) {
        let clipView = scrollView.contentView
        if observedClipView !== clipView {
            if let observedClipView {
                stopObserving(observedClipView, for: NSView.frameDidChangeNotification)
                stopObserving(observedClipView, for: NSView.boundsDidChangeNotification)
            }
            clipView.postsFrameChangedNotifications = true
            clipView.postsBoundsChangedNotifications = true
            startObserving(clipView, for: NSView.frameDidChangeNotification)
            startObserving(clipView, for: NSView.boundsDidChangeNotification)
            observedClipView = clipView
        }

        let scroller = scrollView.verticalScroller
        if observedScroller !== scroller {
            if let observedScroller {
                stopObserving(observedScroller, for: NSView.frameDidChangeNotification)
            }
            if let scroller {
                scroller.postsFrameChangedNotifications = true
                startObserving(scroller, for: NSView.frameDidChangeNotification)
            }
            observedScroller = scroller
        }

        let scrollViewLayer = scrollView.layer
        if observedScrollViewLayer !== scrollViewLayer {
            scrollViewLayerObservation?.invalidate()
            scrollViewLayerObservation = scrollViewLayer?.observe(\.sublayers) { [weak self] _, _ in
                self?.layerTreeDidChange(asksForDeferredUpdate: true)
            }
            observedScrollViewLayer = scrollViewLayer
        }

        for edge in NSScrollView.ScrollPocketEdge.allCases {
            let pocket = scrollView.box.scrollPocket(on: edge)
            if observedPockets[edge] !== pocket {
                if let observedPocket = observedPockets[edge] {
                    stopObserving(observedPocket, for: NSView.frameDidChangeNotification)
                }
                if let pocket {
                    pocket.postsFrameChangedNotifications = true
                    startObserving(pocket, for: NSView.frameDidChangeNotification)
                }
                observedPockets[edge] = pocket
            }

            let pocketLayerTree = pocket.flatMap(Self.pocketLayerTree(in:))
            if observedPocketLayerTrees[edge] !== pocketLayerTree {
                pocketLayerTreeObservations[edge]?.invalidate()
                pocketLayerTreeObservations[edge] = pocketLayerTree?.observe(\.sublayers) { [weak self] _, _ in
                    self?.layerTreeDidChange(asksForDeferredUpdate: false)
                }
                observedPocketLayerTrees[edge] = pocketLayerTree
            }
        }
    }

    private func startObserving(_ view: NSView, for name: Notification.Name) {
        NotificationCenter.default.addObserver(self, selector: #selector(geometryDidChange(_:)), name: name, object: view)
    }

    private func stopObserving(_ view: NSView, for name: Notification.Name) {
        NotificationCenter.default.removeObserver(self, name: name, object: view)
    }

    // MARK: Masking

    private func updateSeparator(on edge: NSScrollView.ScrollPocketEdge, of scrollView: NSScrollView) {
        guard let pocket = scrollView.box.scrollPocket(on: edge),
              let separatorLayer = Self.separatorLayer(in: pocket) else {
            hungMasks[edge] = nil
            return
        }
        let previousMask = hungMasks[edge].flatMap { $0.separatorLayer === separatorLayer ? $0.maskLayer : nil }
        // A mask someone else hung is theirs to manage.
        guard separatorLayer.mask == nil || separatorLayer.mask === previousMask else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        guard let keptRange = keptHorizontalRange(ofSeparatorOn: edge, in: pocket, of: scrollView),
              let pocketLayer = pocket.layer else {
            if let previousMask, separatorLayer.mask === previousMask {
                separatorLayer.mask = nil
            }
            return
        }
        let maskLayer = previousMask ?? Self.makeMaskLayer()
        let keptMinimumX = pocketLayer.convert(CGPoint(x: keptRange.lowerBound, y: 0), to: separatorLayer).x
        let keptMaximumX = pocketLayer.convert(CGPoint(x: keptRange.upperBound, y: 0), to: separatorLayer).x
        // A point taller than the hairline on each side, so that rounding never trims it.
        let maskFrame = CGRect(
            x: min(keptMinimumX, keptMaximumX),
            y: separatorLayer.bounds.minY - 1,
            width: abs(keptMaximumX - keptMinimumX),
            height: separatorLayer.bounds.height + 2
        )
        // Recomputed on every scroll step; most of the time nothing moved.
        if maskLayer.frame != maskFrame {
            maskLayer.frame = maskFrame
        }
        if separatorLayer.mask !== maskLayer {
            separatorLayer.mask = maskLayer
        }
        hungMasks[edge] = HungMask(separatorLayer: separatorLayer, maskLayer: maskLayer)
    }

    /// The part of the separator of the pocket on `edge` to keep, in the pocket's coordinates, or `nil` to keep it
    /// whole: when the vertical scroller is not a legacy one shown beside the content, when the separator does not lie
    /// at least `minimumDistanceFromScrollerEnd` inside the scroller's ends, or when the two do not overlap.
    private func keptHorizontalRange(
        ofSeparatorOn edge: NSScrollView.ScrollPocketEdge,
        in pocket: NSView,
        of scrollView: NSScrollView
    ) -> Range<CGFloat>? {
        guard scrollView.hasVerticalScroller, scrollView.scrollerStyle == .legacy,
              let scroller = scrollView.verticalScroller, !scroller.isHidden else { return nil }

        let scrollerFrame = scrollView.convert(scroller.bounds, from: scroller)
        let pocketFrame = scrollView.convert(pocket.bounds, from: pocket)
        // The pocket's content-facing edge: the one farther from the scroll view's edge the pocket lies along.
        let pocketReachesDownward = (edge == .top) == scrollView.isFlipped
        let separatorY = pocketReachesDownward ? pocketFrame.maxY : pocketFrame.minY
        guard separatorY >= scrollerFrame.minY + Self.minimumDistanceFromScrollerEnd,
              separatorY <= scrollerFrame.maxY - Self.minimumDistanceFromScrollerEnd else { return nil }

        return Self.keptHorizontalRange(ofPocketBounds: pocket.bounds, besideScrollerAt: pocket.convert(scroller.bounds, from: scroller))
    }

    /// The part of a pocket's width that lies clear of a scroller at one of its ends, or `nil` when the two do not
    /// overlap. The scroller sits on the right, unless AppKit lays scroll views out right to left — a process-wide
    /// choice (`NSScrollViewShouldFlipScrollerForRTL`, the application's layout direction by default), not a view's —
    /// and then on the left.
    static func keptHorizontalRange(ofPocketBounds pocketBounds: CGRect, besideScrollerAt scrollerFrame: CGRect) -> Range<CGFloat>? {
        guard scrollerFrame.maxX > pocketBounds.minX, scrollerFrame.minX < pocketBounds.maxX else { return nil }
        if scrollerFrame.midX >= pocketBounds.midX {
            return pocketBounds.minX ..< max(pocketBounds.minX, scrollerFrame.minX)
        } else {
            return min(pocketBounds.maxX, scrollerFrame.maxX) ..< pocketBounds.maxX
        }
    }

    private static func makeMaskLayer() -> CALayer {
        let maskLayer = CALayer()
        maskLayer.backgroundColor = CGColor(gray: 0, alpha: 1)
        return maskLayer
    }
}

private extension NSScrollView {
    /// The object keeping this scroll view's pocket separators off its scroller, while
    /// `box.scrollPocketSeparatorsStopAtScroller` is on.
    @AssociatedObject(.retain(.nonatomic))
    var scrollPocketSeparatorClipping: ScrollPocketSeparatorClipping?
}

#endif
