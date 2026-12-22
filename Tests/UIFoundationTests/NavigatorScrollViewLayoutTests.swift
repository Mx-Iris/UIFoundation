#if canImport(AppKit) && !targetEnvironment(macCatalyst) && AppleInternal

import AppKit
#if AppKitPlus && canImport(AppKitPlus)
import AppKitPlus
#endif
import Testing
import UIFoundation

@Suite("NavigatorScrollViewLayout", .serialized)
@MainActor
struct NavigatorScrollViewLayoutTests {
    @available(macOS 26.0, *)
    @Test("a bar floating over the bottom edge becomes bottom safe area and bottom content inset")
    func bottomOverlayBecomesBottomInset() {
        let fixture = Fixture(bottomOverlayHeight: 44)
        defer { fixture.tearDown() }

        #expect(fixture.scrollView.additionalSafeAreaInsets.bottom == CGFloat(44))
        #expect(fixture.scrollView.safeAreaInsets.bottom == CGFloat(44))
        #expect(fixture.clipView.contentInsets.bottom == CGFloat(44))
    }

    @available(macOS 26.0, *)
    @Test("the safe area from outside becomes the top content inset, with 8 points more")
    func outsideSafeAreaBecomesTopInset() {
        let fixture = Fixture(outsideTopInset: 80)
        defer { fixture.tearDown() }

        #expect(fixture.scrollView.additionalSafeAreaInsets.top == CGFloat(0))
        #expect(fixture.clipView.contentInsets.top == CGFloat(88))
        #expect(fixture.clipView.bounds.minY == CGFloat(-88))
    }

    @available(macOS 26.0, *)
    @Test("an overlay laid out below the outside safe area adds only its own height")
    func topOverlayBelowOutsideSafeAreaAddsItsHeight() {
        let fixture = Fixture(outsideTopInset: 80, topOverlayHeight: 72)
        defer { fixture.tearDown() }

        #expect(fixture.scrollView.additionalSafeAreaInsets.top == CGFloat(72))
        #expect(fixture.scrollView.safeAreaInsets.top == CGFloat(152))
        #expect(fixture.clipView.contentInsets.top == CGFloat(160))
    }

    @available(macOS 26.0, *)
    @Test("a change of the outside safe area reaches the content inset automatically")
    func outsideSafeAreaChangeIsFollowed() {
        let fixture = Fixture(outsideTopInset: 52, bottomOverlayHeight: 44)
        defer { fixture.tearDown() }

        fixture.containerView.additionalSafeAreaInsets.top = 80
        fixture.layoutAndDisplay()

        #expect(fixture.clipView.contentInsets.top == CGFloat(88))
        #expect(fixture.clipView.contentInsets.bottom == CGFloat(44))
    }

    @available(macOS 26.0, *)
    @Test("a change of the insets preserves the current scroll distance from the top")
    func insetChangeKeepsScrollPosition() {
        let fixture = Fixture(outsideTopInset: 52)
        defer { fixture.tearDown() }

        fixture.scroll(toDistanceFromTop: 100)
        fixture.containerView.additionalSafeAreaInsets.top = 80
        fixture.layoutAndDisplay()

        #expect(fixture.clipView.contentInsets.top == CGFloat(88))
        #expect(fixture.clipView.bounds.minY + fixture.clipView.contentInsets.top == CGFloat(100))
    }

    @available(macOS 26.0, *)
    @Test("shrinking a top or bottom overlay while scrolled to the bottom clamps clipView bounds within document bounds")
    func shrinkingOverlayAtBottomClampsScrollOrigin() throws {
        let fixture = Fixture(outsideTopInset: 80, bottomOverlayHeight: 44)
        defer { fixture.tearDown() }

        let documentHeight = try #require(fixture.scrollView.documentView).frame.height
        let maxOriginBeforeShrink = documentHeight - fixture.clipView.bounds.height + fixture.clipView.contentInsets.bottom
        fixture.clipView.setBoundsOrigin(NSPoint(x: 0, y: maxOriginBeforeShrink))
        fixture.scrollView.reflectScrolledClipView(fixture.clipView)
        try #require(fixture.clipView.bounds.minY == maxOriginBeforeShrink)

        var maxObservedOriginAfterShrink: CGFloat = -.greatestFiniteMagnitude
        let observer = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: fixture.clipView,
            queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                maxObservedOriginAfterShrink = max(maxObservedOriginAfterShrink, fixture.clipView.bounds.minY)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        // Shrink bottom overlay from 44 -> 0 while pinned at the bottom.
        fixture.bottomOverlayHeightConstraint?.constant = 0
        fixture.containerView.layoutSubtreeIfNeeded()

        let expectedMaxAfterBottomShrink = documentHeight - fixture.clipView.bounds.height + fixture.clipView.contentInsets.bottom
        try #require(expectedMaxAfterBottomShrink < maxOriginBeforeShrink)
        let originAfterBottomShrink = fixture.clipView.bounds.minY
        #expect(originAfterBottomShrink <= expectedMaxAfterBottomShrink, "bottom shrink pushed origin to \(originAfterBottomShrink) > \(expectedMaxAfterBottomShrink)")
        #expect(maxObservedOriginAfterShrink <= expectedMaxAfterBottomShrink, "transiently pushed to \(maxObservedOriginAfterShrink) > \(expectedMaxAfterBottomShrink)")

        // Also shrink top safe area from 80 -> 40 while still at the bottom.
        maxObservedOriginAfterShrink = -.greatestFiniteMagnitude
        let topInsetBeforeShrink = fixture.clipView.contentInsets.top
        fixture.containerView.additionalSafeAreaInsets.top = 40
        fixture.containerView.layoutSubtreeIfNeeded()

        try #require(fixture.clipView.contentInsets.top < topInsetBeforeShrink)
        let expectedMaxAfterTopShrink = documentHeight - fixture.clipView.bounds.height + fixture.clipView.contentInsets.bottom
        let originAfterTopShrink = fixture.clipView.bounds.minY
        #expect(originAfterTopShrink <= expectedMaxAfterTopShrink, "top shrink pushed origin to \(originAfterTopShrink) > \(expectedMaxAfterTopShrink)")
        #expect(maxObservedOriginAfterShrink <= expectedMaxAfterTopShrink, "transiently pushed to \(maxObservedOriginAfterShrink) > \(expectedMaxAfterTopShrink)")
        #expect(originAfterTopShrink == expectedMaxAfterTopShrink)
    }

    /// What a tab view does to a page: it takes the page's view out of the window while another tab is up. Out there the
    /// safe area from outside is gone, which is no change of the bars.
    @available(macOS 26.0, *)
    @Test("a list scrolled to its end is still there after its view was out of the window")
    func leavingTheWindowKeepsTheScrollPosition() throws {
        let fixture = Fixture(bottomOverlayHeight: 44)
        defer { fixture.tearDown() }
        let hostView = fixture.moveContainerViewIntoHost(topInset: 80)
        try #require(fixture.clipView.contentInsets.top == CGFloat(88))
        try fixture.scrollToEnd()
        let originAtTheEnd = fixture.clipView.bounds.minY

        fixture.containerView.removeFromSuperview()
        fixture.layoutAndDisplay()
        fixture.addContainerView(to: hostView)
        fixture.layoutAndDisplay()

        #expect(fixture.clipView.bounds.minY == originAtTheEnd)
        #expect(fixture.clipView.contentInsets.top == CGFloat(88))
    }

    @available(macOS 26.0, *)
    @Test("a safe area that changed while the view was out of the window is followed once it is back")
    func safeAreaChangedOutOfTheWindowIsFollowedOnReturn() throws {
        let fixture = Fixture(bottomOverlayHeight: 44)
        defer { fixture.tearDown() }
        let hostView = fixture.moveContainerViewIntoHost(topInset: 80)
        try #require(fixture.clipView.contentInsets.top == CGFloat(88))

        fixture.containerView.removeFromSuperview()
        fixture.layoutAndDisplay()
        hostView.additionalSafeAreaInsets.top = 40
        fixture.addContainerView(to: hostView)
        fixture.layoutAndDisplay()

        #expect(fixture.clipView.contentInsets.top == CGFloat(48))
        #expect(fixture.clipView.contentInsets.bottom == CGFloat(44))
    }

    @available(macOS 26.0, *)
    @Test("a list scrolled to its end under a top overlay is still there after its view was out of the window")
    func leavingTheWindowKeepsTheScrollPositionUnderATopOverlay() throws {
        let fixture = Fixture(topOverlayHeight: 72, bottomOverlayHeight: 44)
        defer { fixture.tearDown() }
        let hostView = fixture.moveContainerViewIntoHost(topInset: 80)
        try #require(fixture.clipView.contentInsets.top == CGFloat(160))
        try fixture.scrollToEnd()
        let originAtTheEnd = fixture.clipView.bounds.minY

        fixture.containerView.removeFromSuperview()
        fixture.layoutAndDisplay()
        fixture.addContainerView(to: hostView)
        fixture.layoutAndDisplay()

        #expect(fixture.clipView.contentInsets.top == CGFloat(160))
        #expect(fixture.clipView.bounds.minY == originAtTheEnd)
    }

    @available(macOS 26.0, *)
    @Test("a list scrolled to its end is not past it when the safe area shrank while its view was out of the window")
    func safeAreaShrunkOutOfTheWindowDoesNotLeaveTheListPastItsEnd() throws {
        let fixture = Fixture(bottomOverlayHeight: 44)
        defer { fixture.tearDown() }
        let hostView = fixture.moveContainerViewIntoHost(topInset: 80)
        try fixture.scrollToEnd()
        let originAtTheEnd = fixture.clipView.bounds.minY

        fixture.containerView.removeFromSuperview()
        fixture.layoutAndDisplay()
        hostView.additionalSafeAreaInsets.top = 40
        fixture.addContainerView(to: hostView)
        fixture.layoutAndDisplay()

        #expect(fixture.clipView.contentInsets.top == CGFloat(48))
        #expect(fixture.clipView.bounds.minY == originAtTheEnd)
    }

    @available(macOS 26.0, *)
    @Test("a list scrolled after shrinking insets held it at its end keeps the new position when they grow back")
    func scrollingAfterBeingHeldAtTheEndIsKept() throws {
        let fixture = Fixture(outsideTopInset: 80, bottomOverlayHeight: 44)
        defer { fixture.tearDown() }
        try fixture.scrollToEnd()
        let originAtTheEnd = fixture.clipView.bounds.minY
        fixture.containerView.additionalSafeAreaInsets.top = 40
        fixture.layoutAndDisplay()
        try #require(fixture.clipView.bounds.minY == originAtTheEnd)

        fixture.scroll(toDistanceFromTop: 100)
        fixture.containerView.additionalSafeAreaInsets.top = 80
        fixture.layoutAndDisplay()

        #expect(fixture.clipView.contentInsets.top == CGFloat(88))
        #expect(fixture.clipView.bounds.minY + fixture.clipView.contentInsets.top == CGFloat(100))
    }

    @available(macOS 26.0, *)
    @Test("explicit invalidate() is idempotent, unregisters top and bottom containers, and stops further layout updates")
    func explicitInvalidateUnregistersContainersAndStopsUpdates() {
        let fixture = Fixture(outsideTopInset: 52, topOverlayHeight: 28, bottomOverlayHeight: 44, inheritedTopOverlayHeight: 24)
        defer { fixture.tearDown() }

        fixture.scrollView.box.alwaysShownScrollPocketEdges = []
        fixture.layoutAndDisplay()
        #expect(fixture.scrollView.box.scrollPocket(on: .bottom)?.frame.height == CGFloat(44))

        fixture.layout.invalidate()
        fixture.layout.invalidate()

        // Both registered pocket containers should be detached once additionalSafeAreaInsets are cleared.
        fixture.scrollView.additionalSafeAreaInsets = .init(top: 0, left: 0, bottom: 0, right: 0)
        fixture.layoutAndDisplay()
        #expect((fixture.scrollView.box.scrollPocket(on: .bottom)?.frame.height ?? 0) == CGFloat(0))

        // Subsequent mutations and explicit update() calls must remain no-ops.
        let insetsBeforeMutations = fixture.clipView.contentInsets
        fixture.bottomOverlayHeightConstraint?.constant = 80
        fixture.containerView.additionalSafeAreaInsets.top = 120
        fixture.layout.inheritedTopOverlayViews = []
        fixture.layout.update()
        fixture.layoutAndDisplay()

        #expect(fixture.scrollView.additionalSafeAreaInsets.bottom == CGFloat(0))
        #expect(fixture.clipView.contentInsets.top == insetsBeforeMutations.top)
        #expect(fixture.clipView.contentInsets.bottom == insetsBeforeMutations.bottom)
    }

    @available(macOS 26.0, *)
    @Test("an overlay whose height changes updates safe area and content inset")
    func overlayFrameChangeIsFollowed() {
        let fixture = Fixture(bottomOverlayHeight: 44)
        defer { fixture.tearDown() }

        fixture.bottomOverlayHeightConstraint?.constant = 56
        fixture.layoutAndDisplay()

        #expect(fixture.scrollView.additionalSafeAreaInsets.bottom == CGFloat(56))
        #expect(fixture.clipView.contentInsets.bottom == CGFloat(56))
    }

    @available(macOS 26.0, *)
    @Test("clip view stops auto-adjusting while scroll view keeps auto-adjusting and shows both pockets")
    func clipViewAndPocketSettings() {
        let fixture = Fixture(bottomOverlayHeight: 44)
        defer { fixture.tearDown() }

        #expect(fixture.clipView.automaticallyAdjustsContentInsets == false)
        #expect(fixture.scrollView.automaticallyAdjustsContentInsets == true)
        #expect(fixture.scrollView.box.alwaysShownScrollPocketEdges == [.top, .bottom])
    }

    @available(macOS 26.0, *)
    @Test("re-enables scrollView.automaticallyAdjustsContentInsets when previously disabled and unregisters containers on deinit")
    func enablesScrollViewAutoInsetsAndUnregistersContainersOnDeinit() {
        let window = NSWindow(
            contentRect: NSRect(x: -6000, y: -6000, width: 300, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }

        let containerView = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 600))
        let scrollView = NSScrollView()
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.documentView = FlippedDocumentView(frame: NSRect(x: 0, y: 0, width: 300, height: 3000))
        let bottomOverlayView = NSView()
        for view in [scrollView, bottomOverlayView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            containerView.addSubview(view)
        }
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: containerView.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            bottomOverlayView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            bottomOverlayView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            bottomOverlayView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            bottomOverlayView.heightAnchor.constraint(equalToConstant: 44),
        ])
        window.contentView = containerView
        window.orderFrontRegardless()

        var layout: NavigatorScrollViewLayout? = NavigatorScrollViewLayout(
            scrollView: scrollView,
            bottomOverlayViews: [bottomOverlayView]
        )
        containerView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        #expect(scrollView.automaticallyAdjustsContentInsets == true)
        scrollView.box.alwaysShownScrollPocketEdges = []
        containerView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        #expect(scrollView.box.scrollPocket(on: .bottom)?.frame.height == CGFloat(44))

        layout = nil
        scrollView.additionalSafeAreaInsets = .init(top: 0, left: 0, bottom: 0, right: 0)
        containerView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        #expect((scrollView.box.scrollPocket(on: .bottom)?.frame.height ?? 0) == CGFloat(0))
        _ = layout
    }

    @available(macOS 26.0, *)
    @Test("without a bottom bar the bottom pocket disappears once alwaysShownScrollPocketEdges is cleared")
    func bottomPocketNeedsAlwaysShownEdgeWithoutBar() {
        let fixture = Fixture()
        defer { fixture.tearDown() }

        fixture.scrollView.box.alwaysShownScrollPocketEdges = []
        fixture.layoutAndDisplay()

        #expect((fixture.scrollView.box.scrollPocket(on: .bottom)?.frame.height ?? 0) == CGFloat(0))
    }

    @available(macOS 26.0, *)
    @Test("the bottom overlay is registered as a bottom scroll pocket container")
    func bottomOverlayIsRegisteredWithBottomPocket() {
        let fixture = Fixture(bottomOverlayHeight: 44)
        defer { fixture.tearDown() }

        fixture.scrollView.box.alwaysShownScrollPocketEdges = []
        fixture.layoutAndDisplay()

        #expect(fixture.scrollView.box.scrollPocket(on: .bottom)?.frame.height == CGFloat(44))
    }

    @available(macOS 26.0, *)
    @Test("an inherited top bar registers without adding safe area, deduplicates, and unregisters cleanly")
    func inheritedTopOverlayIsRegisteredAndUnregistered() {
        let fixture = Fixture(inheritedTopOverlayHeight: 28)
        defer { fixture.tearDown() }

        #expect((fixture.scrollView.box.scrollPocket(on: .top)?.frame.height ?? 0) == CGFloat(0))

        fixture.layout.inheritedTopOverlayViews = [fixture.inheritedTopOverlayView]
        fixture.layoutAndDisplay()

        #expect(fixture.scrollView.additionalSafeAreaInsets.top == CGFloat(0))
        #expect(fixture.scrollView.box.scrollPocket(on: .top)?.frame.height == CGFloat(28))

        fixture.layout.inheritedTopOverlayViews = [fixture.inheritedTopOverlayView, fixture.inheritedTopOverlayView]
        fixture.layoutAndDisplay()
        #expect(fixture.scrollView.box.scrollPocket(on: .top)?.frame.height == CGFloat(28))

        fixture.layout.inheritedTopOverlayViews = []
        fixture.layoutAndDisplay()

        #expect((fixture.scrollView.box.scrollPocket(on: .top)?.frame.height ?? 0) == CGFloat(0))
    }

    @available(macOS 26.0, *)
    @Test("bar views answer NSView.barScrollPocketElementStyle")
    func barsAnswerTheBarElementStyle() {
        #expect(ScrollPocketBarView()._scrollPocketElementStyle == NSView.barScrollPocketElementStyle)
        #if AppKitPlus && canImport(AppKitPlus)
        #expect(ScrollPocketFilterControlBar()._scrollPocketElementStyle == NSView.barScrollPocketElementStyle)
        #endif
    }

    @available(macOS 26.0, *)
    @Test("scrollPocketSeparatorsStopAtScroller is enabled")
    func separatorsStopAtTheScroller() {
        let fixture = Fixture(bottomOverlayHeight: 44)
        defer { fixture.tearDown() }

        #expect(fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller)
    }

    @available(macOS 26.0, *)
    @Test("pocket styles match Xcode: 2 on macOS 26 and default 0 on macOS 27+")
    func pocketStylesFollowXcode() {
        let fixture = Fixture(bottomOverlayHeight: 44)
        defer { fixture.tearDown() }

        let expectedStyle: Int
        if #available(macOS 27.0, *) {
            expectedStyle = 0
        } else {
            expectedStyle = 2
        }
        #expect(fixture.scrollView.box.scrollPocketStyle(on: .top) == expectedStyle)
        #expect(fixture.scrollView.box.scrollPocketStyle(on: .bottom) == expectedStyle)
    }

    @available(macOS 26.0, *)
    @Test("FloatingBarSafeAreaLayout and NavigatorScrollViewLayout compose end-to-end on first layout and resize")
    func composesWithFloatingBarSafeAreaLayout() {
        let window = NSWindow(
            contentRect: NSRect(x: -6000, y: -6000, width: 300, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }

        let rootView = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 600))
        rootView.additionalSafeAreaInsets = NSEdgeInsets(top: 52, left: 0, bottom: 0, right: 0)
        let coveredView = NSView()
        let barView = ScrollPocketBarView()
        let scrollView = NSScrollView()
        scrollView.documentView = FlippedDocumentView(frame: NSRect(x: 0, y: 0, width: 300, height: 3000))
        scrollView.hasVerticalScroller = true

        for view in [coveredView, barView, scrollView] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        rootView.addSubview(coveredView)
        rootView.addSubview(barView)
        coveredView.addSubview(scrollView)

        let barHeightConstraint = barView.heightAnchor.constraint(equalToConstant: 28)
        NSLayoutConstraint.activate([
            coveredView.topAnchor.constraint(equalTo: rootView.topAnchor),
            coveredView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            coveredView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            coveredView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            barView.topAnchor.constraint(equalTo: rootView.safeAreaLayoutGuide.topAnchor),
            barView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            barView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            barHeightConstraint,
            scrollView.topAnchor.constraint(equalTo: coveredView.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: coveredView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: coveredView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: coveredView.trailingAnchor),
        ])

        let floatingBarLayout = FloatingBarSafeAreaLayout(barView: barView, coveredView: coveredView)
        let navigatorLayout = NavigatorScrollViewLayout(scrollView: scrollView)
        navigatorLayout.inheritedTopOverlayViews = [barView]

        window.contentView = rootView
        window.orderFrontRegardless()
        rootView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        #expect(coveredView.additionalSafeAreaInsets.top == CGFloat(28))
        #expect(scrollView.safeAreaInsets.top == CGFloat(80))
        #expect(scrollView.contentView.contentInsets.top == CGFloat(80) + NavigatorScrollViewLayout.topContentInsetBeyondSafeArea)

        barHeightConstraint.constant = 20
        rootView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        #expect(coveredView.additionalSafeAreaInsets.top == CGFloat(20))
        #expect(scrollView.contentView.contentInsets.top == CGFloat(72) + NavigatorScrollViewLayout.topContentInsetBeyondSafeArea)
        withExtendedLifetime((floatingBarLayout, navigatorLayout)) {}
    }
}

extension NavigatorScrollViewLayoutTests {
    @MainActor
    final class Fixture {
        let window: NSWindow
        let containerView = NSView()
        let scrollView = NSScrollView()
        let topOverlayView = NSView()
        let bottomOverlayView = NSView()
        let inheritedTopOverlayView = NSView()
        private(set) var bottomOverlayHeightConstraint: NSLayoutConstraint?
        private(set) var layout: NavigatorScrollViewLayout!

        var clipView: NSClipView { scrollView.contentView }

        init(
            outsideTopInset: CGFloat = 0,
            topOverlayHeight: CGFloat? = nil,
            bottomOverlayHeight: CGFloat? = nil,
            inheritedTopOverlayHeight: CGFloat = 0
        ) {
            window = NSWindow(
                contentRect: NSRect(x: -6000, y: -6000, width: 300, height: 600),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = containerView
            containerView.additionalSafeAreaInsets = NSEdgeInsets(top: outsideTopInset, left: 0, bottom: 0, right: 0)

            scrollView.documentView = FlippedDocumentView(frame: NSRect(x: 0, y: 0, width: 300, height: 3000))
            scrollView.hasVerticalScroller = true

            for view in [scrollView, topOverlayView, bottomOverlayView, inheritedTopOverlayView] {
                view.translatesAutoresizingMaskIntoConstraints = false
                containerView.addSubview(view)
            }

            let bottomHeight = bottomOverlayView.heightAnchor.constraint(equalToConstant: bottomOverlayHeight ?? 0)
            bottomOverlayHeightConstraint = bottomHeight
            NSLayoutConstraint.activate([
                scrollView.topAnchor.constraint(equalTo: containerView.topAnchor),
                scrollView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
                scrollView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),

                topOverlayView.topAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.topAnchor),
                topOverlayView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
                topOverlayView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
                topOverlayView.heightAnchor.constraint(equalToConstant: topOverlayHeight ?? 0),

                bottomOverlayView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
                bottomOverlayView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
                bottomOverlayView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
                bottomHeight,

                inheritedTopOverlayView.topAnchor.constraint(equalTo: containerView.topAnchor),
                inheritedTopOverlayView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
                inheritedTopOverlayView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
                inheritedTopOverlayView.heightAnchor.constraint(equalToConstant: inheritedTopOverlayHeight),
            ])

            layout = NavigatorScrollViewLayout(
                scrollView: scrollView,
                topOverlayViews: topOverlayHeight == nil ? [] : [topOverlayView],
                bottomOverlayViews: bottomOverlayHeight == nil ? [] : [bottomOverlayView]
            )

            window.orderFrontRegardless()
            layoutAndDisplay()
        }

        func scroll(toDistanceFromTop distance: CGFloat) {
            clipView.scroll(to: NSPoint(x: 0, y: distance - clipView.contentInsets.top))
            scrollView.reflectScrolledClipView(clipView)
            layoutAndDisplay()
        }

        func scrollToEnd() throws {
            let documentHeight = try #require(scrollView.documentView).frame.height
            let originAtTheEnd = documentHeight - clipView.bounds.height + clipView.contentInsets.bottom
            scroll(toDistanceFromTop: originAtTheEnd + clipView.contentInsets.top)
            try #require(clipView.bounds.minY == originAtTheEnd)
        }

        /// Puts the container into a view that stays in the window and has the safe area, as a tab view's page is.
        func moveContainerViewIntoHost(topInset: CGFloat) -> NSView {
            let hostView = NSView()
            window.contentView = hostView
            hostView.additionalSafeAreaInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
            addContainerView(to: hostView)
            layoutAndDisplay()
            return hostView
        }

        func addContainerView(to hostView: NSView) {
            containerView.translatesAutoresizingMaskIntoConstraints = false
            hostView.addSubview(containerView)
            NSLayoutConstraint.activate([
                containerView.topAnchor.constraint(equalTo: hostView.topAnchor),
                containerView.bottomAnchor.constraint(equalTo: hostView.bottomAnchor),
                containerView.leadingAnchor.constraint(equalTo: hostView.leadingAnchor),
                containerView.trailingAnchor.constraint(equalTo: hostView.trailingAnchor),
            ])
        }

        func layoutAndDisplay() {
            window.contentView?.layoutSubtreeIfNeeded()
            containerView.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        func tearDown() {
            window.orderOut(nil)
        }
    }

    private final class FlippedDocumentView: NSView {
        override var isFlipped: Bool { true }
    }
}

#endif
