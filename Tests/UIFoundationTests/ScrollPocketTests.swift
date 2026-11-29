#if AppleInternal && os(macOS)

import AppKit
import Testing
import FrameworkToolbox
@testable import UIFoundationAppleInternal

/// Covers the scroll pocket wrappers on `NSScrollView.box` and `NSView.box.titlebarBackdropGroupName`, and the AppKit
/// behaviour their documentation states: when the bottom pocket exists, what each pocket's height follows, and which
/// backdrop group the pockets under the title bar blur in. Measured on macOS 27.2.
///
/// `Fixture` is a scroll view filling a window's content view outside every display, with a flipped document much
/// taller than it, and a plain view along each edge standing in for a bar; `TitlebarFixture` is two such scroll
/// views side by side under a toolbar. Reverse-engineering notes: `Researchs/AppKit-NSScrollView-ScrollPocket-Internals.md`.
@Suite("NSScrollView scroll pockets", .serialized)
@MainActor
struct ScrollPocketTests {
    @available(macOS 26.0, *)
    @Test("There is no bottom pocket until a container is registered on the edge or the edge is always shown")
    func noBottomPocketByDefault() {
        let fixture = Fixture(scrollViewContentInsets: NSEdgeInsets(top: 0, left: 0, bottom: 44, right: 0))
        defer { fixture.tearDown() }

        #expect(fixture.scrollView.box.scrollPocket(on: .bottom) == nil)
    }

    @available(macOS 26.0, *)
    @Test("A container registered on the bottom edge makes a bottom pocket that reaches its far side")
    func registeredContainerMakesBottomPocket() {
        let fixture = Fixture(bottomBarHeight: 20)
        defer { fixture.tearDown() }

        fixture.scrollView.box.registerScrollPocketContainer(fixture.bottomBar, on: .bottom)
        fixture.layOut()

        #expect(fixture.scrollView.box.scrollPocket(on: .bottom)?.frame.height == 20)
    }

    @available(macOS 26.0, *)
    @Test("A registered container is united with the bottom content inset")
    func registeredContainerIsUnitedWithContentInset() {
        let fixture = Fixture(scrollViewContentInsets: NSEdgeInsets(top: 0, left: 0, bottom: 44, right: 0), bottomBarHeight: 20)
        defer { fixture.tearDown() }

        fixture.scrollView.box.registerScrollPocketContainer(fixture.bottomBar, on: .bottom)
        fixture.layOut()

        #expect(fixture.scrollView.box.scrollPocket(on: .bottom)?.frame.height == 44)
    }

    @available(macOS 26.0, *)
    @Test("Unregistering the container takes its height back out of the bottom pocket")
    func unregisteringContainer() {
        let fixture = Fixture(bottomBarHeight: 20)
        defer { fixture.tearDown() }

        fixture.scrollView.box.registerScrollPocketContainer(fixture.bottomBar, on: .bottom)
        fixture.layOut()
        fixture.scrollView.box.unregisterScrollPocketContainer(fixture.bottomBar, on: .bottom)
        fixture.layOut()

        #expect((fixture.scrollView.box.scrollPocket(on: .bottom)?.frame.height ?? 0) == 0)
    }

    @available(macOS 26.0, *)
    @Test("An always shown bottom edge gets a pocket as tall as the scroll view's own bottom content inset")
    func alwaysShownBottomPocketFollowsScrollViewInset() {
        let fixture = Fixture(scrollViewContentInsets: NSEdgeInsets(top: 0, left: 0, bottom: 44, right: 0))
        defer { fixture.tearDown() }

        fixture.scrollView.box.alwaysShownScrollPocketEdges = .bottom
        fixture.layOut()

        #expect(fixture.scrollView.box.alwaysShownScrollPocketEdges == .bottom)
        // One bit per edge, the top's first.
        #expect(fixture.scrollView.alwaysShownPocketEdges == 0b10)
        #expect(fixture.scrollView.box.scrollPocket(on: .bottom)?.frame.height == 44)
    }

    @available(macOS 26.0, *)
    @Test("The clip view's bottom content inset alone leaves the always shown bottom pocket no height")
    func clipViewInsetDoesNotSizeBottomPocket() {
        let fixture = Fixture(clipViewContentInsets: NSEdgeInsets(top: 0, left: 0, bottom: 44, right: 0))
        defer { fixture.tearDown() }

        fixture.scrollView.box.alwaysShownScrollPocketEdges = .bottom
        fixture.layOut()

        #expect(fixture.scrollView.box.scrollPocket(on: .bottom)?.frame.height == 0)
    }

    @available(macOS 26.0, *)
    @Test("A bar that becomes safe area gets both pockets, with the scroll view's automatic insets on")
    func safeAreaSizesBothPockets() {
        let fixture = Fixture(additionalSafeAreaInsets: NSEdgeInsets(top: 80, left: 0, bottom: 44, right: 0))
        defer { fixture.tearDown() }

        fixture.scrollView.box.alwaysShownScrollPocketEdges = [.top, .bottom]
        fixture.layOut()

        #expect(fixture.scrollView.box.scrollPocket(on: .top)?.frame.height == 80)
        #expect(fixture.scrollView.box.scrollPocket(on: .bottom)?.frame.height == 44)
    }

    @available(macOS 26.0, *)
    @Test("The top pocket follows the top safe area inset, not the top content inset")
    func topPocketFollowsSafeAreaNotContentInset() {
        let fixture = Fixture(scrollViewContentInsets: NSEdgeInsets(top: 80, left: 0, bottom: 0, right: 0))
        defer { fixture.tearDown() }

        fixture.scrollView.box.alwaysShownScrollPocketEdges = .top
        fixture.layOut()

        #expect((fixture.scrollView.box.scrollPocket(on: .top)?.frame.height ?? 0) == 0)
    }

    @available(macOS 26.0, *)
    @Test("Both pocket styles start at 0 and read back what is set")
    func pocketStyles() {
        let fixture = Fixture()
        defer { fixture.tearDown() }

        #expect(fixture.scrollView.box.scrollPocketStyle(on: .top) == 0)
        #expect(fixture.scrollView.box.scrollPocketStyle(on: .bottom) == 0)

        fixture.scrollView.box.setScrollPocketStyle(2, on: .top)

        #expect(fixture.scrollView.box.scrollPocketStyle(on: .top) == 2)
        #expect(fixture.scrollView.box.scrollPocketStyle(on: .bottom) == 0)
    }

    /// The values `_scrollPocketElementStyle`'s documentation lists. They are AppKit's private numbering, so a
    /// failure here means a new OS changed them: re-read them and update the header, not this test alone.
    @available(macOS 26.0, *)
    @Test("AppKit's own views answer the element styles the header lists")
    func elementStyles() throws {
        let accessoryWrapperClass = try #require(
            NSClassFromString("_NSSplitViewItemAccessoryViewWrapper") as? NSView.Type,
            "AppKit renamed the split view item accessory wrapper"
        )

        #expect(NSView()._scrollPocketElementStyle == -1)
        #expect(NSStackView()._scrollPocketElementStyle == -1)
        #expect(NSControl()._scrollPocketElementStyle == 0)
        #expect(NSGlassEffectView()._scrollPocketElementStyle == 1)
        #expect(accessoryWrapperClass.init(frame: .zero)._scrollPocketElementStyle == NSView.barScrollPocketElementStyle)
        #expect(NSButton()._scrollPocketElementStyle == 3)
        #expect(NSTextField()._scrollPocketElementStyle == 3)
        #expect(NSSegmentedControl()._scrollPocketElementStyle == 3)
    }

    // MARK: Backdrop groups under the title bar

    /// What `titlebarBackdropGroupName` exists for. A failure here means AppKit stopped sharing the group, and the
    /// guide's account of the flat title bar needs checking again.
    @available(macOS 26.0, *)
    @Test("Scroll views side by side under the title bar blur in one backdrop group by default")
    func panesShareTheTitlebarGroupByDefault() throws {
        let fixture = TitlebarFixture()
        defer { fixture.tearDown() }

        let leadingGroupName = try #require(fixture.contentBlurGroupName(of: fixture.leadingScrollView))
        let trailingGroupName = try #require(fixture.contentBlurGroupName(of: fixture.trailingScrollView))
        #expect(leadingGroupName == trailingGroupName)
    }

    @available(macOS 26.0, *)
    @Test("A group named on a view around a scroll view is the one its title bar pocket blurs in")
    func namedGroupSeparatesThePanes() {
        let fixture = TitlebarFixture(namesGroups: true)
        defer { fixture.tearDown() }

        #expect(fixture.contentBlurGroupName(of: fixture.leadingScrollView) == "LeadingPane")
        #expect(fixture.contentBlurGroupName(of: fixture.trailingScrollView) == "TrailingPane")
    }

    @available(macOS 26.0, *)
    @Test("A pocket made after the group is named, for a scroll view swapped in, takes the name")
    func pocketMadeLaterTakesTheName() {
        let fixture = TitlebarFixture(namesGroups: true)
        defer { fixture.tearDown() }

        let replacement = fixture.replaceTrailingScrollView()

        #expect(fixture.contentBlurGroupName(of: replacement) == "TrailingPane")
    }

    @available(macOS 26.0, *)
    @Test("Naming a group on a hierarchy already on screen moves the pockets inside into it")
    func namingOnScreenMovesThePockets() {
        let fixture = TitlebarFixture()
        defer { fixture.tearDown() }

        fixture.trailingPane.box.titlebarBackdropGroupName = "TrailingPane"
        fixture.layOut()

        #expect(fixture.contentBlurGroupName(of: fixture.trailingScrollView) == "TrailingPane")
        #expect(fixture.contentBlurGroupName(of: fixture.leadingScrollView) != "TrailingPane")
    }

    // MARK: Stand-alone pockets

    @available(macOS 26.0, *)
    @Test("A scroll pocket view is a hard pocket filling it, with no separator and a capture view of its own")
    func scrollPocketViewDefaults() throws {
        let fixture = TitlebarFixture(frontPocket: true)
        defer { fixture.tearDown() }
        let frontPocket = try #require(fixture.frontPocket)
        let pocket = try #require(frontPocket.subviews.first as? NSScrollPocket)

        #expect(frontPocket.style == ScrollPocketView.hardStyle)
        #expect(frontPocket.allowsSeparator == false)
        #expect(pocket.edge == NSScrollView.ScrollPocketEdge.top.rawValue)
        #expect(pocket.frame == frontPocket.bounds)
        #expect(frontPocket.captureView === pocket.captureView)
        // The hard recipe's content blur, on macOS 27.2.
        #expect(fixture.backdropLayers(of: frontPocket).contains { $0.name == "HardPocketContentBlur" && !$0.isHidden })
    }

    @available(macOS 26.0, *)
    @Test("A scroll pocket view laid over scroll views side by side blurs them in a group of its own")
    func scrollPocketViewBlursInItsOwnGroup() throws {
        let fixture = TitlebarFixture(frontPocket: true)
        defer { fixture.tearDown() }
        let frontPocket = try #require(fixture.frontPocket)

        frontPocket.backdropGroupName = "Front"
        fixture.layOut()

        #expect(frontPocket.backdropGroupName == "Front")
        let contentBlur = try #require(fixture.backdropLayers(of: frontPocket).first { $0.name?.contains("ContentBlur") == true && !$0.isHidden })
        #expect(contentBlur.groupName == "Front")
        #expect(contentBlur.groupName != fixture.contentBlurGroupName(of: fixture.leadingScrollView))
    }

    @available(macOS 26.0, *)
    @Test("A scroll pocket view takes no clicks, and refuses the styles AppKit traps on")
    func scrollPocketViewTakesNoClicksAndRefusesTrappingStyles() throws {
        let frontPocket = ScrollPocketView(edge: .top)
        frontPocket.frame = NSRect(x: 0, y: 0, width: 200, height: 50)

        #expect(frontPocket.hitTest(NSPoint(x: 100, y: 25)) == nil)

        frontPocket.style = 3
        #expect(frontPocket.style == ScrollPocketView.hardStyle)
        frontPocket.style = 0
        #expect(frontPocket.style == 0)
    }

    @available(macOS 26.0, *)
    @Test("A scroll pocket view leaves alone the members macOS 26's pocket lacks")
    func scrollPocketViewOnMacOS26Pocket() throws {
        let macOS26Pocket = MacOS26ScrollPocket()
        let frontPocket = ScrollPocketView(edge: .top, pocketClass: macOS26Pocket.pocketClass)
        let pocket = try #require(frontPocket.subviews.first as? NSScrollPocket)

        frontPocket.allowsSeparator = true
        frontPocket.backdropGroupName = "Front"

        #expect(object_getClass(pocket) === macOS26Pocket.pocketClass)
        #expect(macOS26Pocket.log.messages.isEmpty, "Sent what macOS 26's pocket raises on: \(macOS26Pocket.log.messages)")
        #expect(frontPocket.allowsSeparator == false)
        #expect(frontPocket.backdropGroupName == nil)
        #expect(frontPocket.style == ScrollPocketView.hardStyle)
        #expect(pocket.edge == NSScrollView.ScrollPocketEdge.top.rawValue)
        #expect(frontPocket.captureView === pocket.captureView)
    }

    @available(macOS 26.0, *)
    @Test("A view names no group until one is set, and nil goes back to none")
    func titlebarBackdropGroupNameReadsBack() {
        let view = NSView()

        #expect(view.box.titlebarBackdropGroupName == nil)

        view.box.titlebarBackdropGroupName = "Pane"
        #expect(view.box.titlebarBackdropGroupName == "Pane")

        view.box.titlebarBackdropGroupName = nil
        #expect(view.box.titlebarBackdropGroupName == nil)
    }

    // MARK: Separators across a legacy scroller

    // What AppKit does, which `scrollPocketSeparatorsStopAtScroller` works around. A failure in this group means AppKit
    // changed how it lays out a pocket or its separator: re-read section 6 of the report before touching the wrapper.

    @available(macOS 27.0, *)
    @Test("Under a top safe area the top pocket spans the whole scroll view, a legacy scroller's column included")
    func topPocketSpansTheWholeScrollViewUnderATopSafeArea() throws {
        let fixture = FloatingGroupRowFixture()
        defer { fixture.tearDown() }

        let topPocket = try #require(fixture.scrollView.box.scrollPocket(on: .top))
        #expect(topPocket.frame.width == fixture.scrollView.bounds.width)
        #expect(fixture.scrollView.contentView.frame.width < fixture.scrollView.bounds.width)
    }

    @available(macOS 27.0, *)
    @Test("A floating group row stretches the top pocket down to its bottom edge")
    func floatingGroupRowExtendsTheTopPocketToItsBottom() throws {
        let fixture = FloatingGroupRowFixture()
        defer { fixture.tearDown() }

        let floatingRow = try #require(fixture.floatingGroupRow())
        let topPocket = try #require(fixture.scrollView.box.scrollPocket(on: .top))
        let floatingRowFrame = fixture.scrollView.convert(floatingRow.bounds, from: floatingRow)
        #expect(topPocket.frame.maxY == floatingRowFrame.maxY)
        #expect(topPocket.frame.maxY > fixture.scrollView.safeAreaInsets.top)
    }

    @available(macOS 27.0, *)
    @Test("By default the top pocket's separator runs across a legacy scroller")
    func separatorRunsAcrossALegacyScrollerByDefault() throws {
        let fixture = FloatingGroupRowFixture()
        defer { fixture.tearDown() }

        let separatorLayer = try #require(fixture.topSeparatorLayer(), "AppKit no longer names the separator layer as on macOS 27.2")
        let separatorFrame = fixture.frameInScrollView(of: separatorLayer)
        let scrollerFrame = try #require(fixture.scrollerFrame())
        #expect(separatorFrame.width == fixture.scrollView.bounds.width)
        #expect(separatorFrame.maxX >= scrollerFrame.maxX)
        #expect(separatorFrame.minY > scrollerFrame.minY && separatorFrame.maxY < scrollerFrame.maxY)
        #expect(separatorLayer.mask == nil)
    }

    @available(macOS 27.0, *)
    @Test("AppKit keeps the separator layer and leaves a mask hung on it alone")
    func appKitLeavesTheSeparatorMaskAlone() throws {
        let fixture = FloatingGroupRowFixture()
        defer { fixture.tearDown() }
        let separatorLayer = try #require(fixture.topSeparatorLayer())
        let maskLayer = CALayer()
        separatorLayer.mask = maskLayer

        fixture.scroll(toDocumentY: 900)
        fixture.scroll(toDocumentY: 400)
        fixture.window.setContentSize(NSSize(width: 260, height: 600))
        fixture.window.appearance = NSAppearance(named: .aqua)
        fixture.layOut()

        #expect(fixture.topSeparatorLayer() === separatorLayer)
        #expect(separatorLayer.mask === maskLayer)
    }

    // MARK: Separators stopping at the scroller

    @available(macOS 27.0, *)
    @Test("Separators run across the scroller until the switch is turned on")
    func separatorsRunAcrossTheScrollerUntilTurnedOn() {
        let fixture = FloatingGroupRowFixture()
        defer { fixture.tearDown() }

        #expect(fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller == false)
        #expect(fixture.topSeparatorLayer()?.mask == nil)
    }

    @available(macOS 27.0, *)
    @Test("Under a floating group row the separator stops where the scroller starts")
    func separatorUnderAFloatingGroupRowStopsAtTheScroller() throws {
        let fixture = FloatingGroupRowFixture()
        defer { fixture.tearDown() }

        fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller = true
        fixture.layOut()

        #expect(fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller)
        let shownRange = try #require(fixture.shownRangeOfTopSeparator())
        let scrollerFrame = try #require(fixture.scrollerFrame())
        #expect(shownRange.lowerBound == 0)
        #expect(shownRange.upperBound == scrollerFrame.minX)
        #expect(shownRange.upperBound == fixture.scrollView.contentView.frame.maxX)
    }

    @available(macOS 27.0, *)
    @Test("A separator along the scroller's end, a bar's border, stays whole")
    func separatorAlongTheScrollersEndStaysWhole() throws {
        let fixture = FloatingGroupRowFixture(floatsGroupRows: false)
        defer { fixture.tearDown() }

        fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller = true
        fixture.layOut()

        let topPocket = try #require(fixture.scrollView.box.scrollPocket(on: .top))
        let scrollerFrame = try #require(fixture.scrollerFrame())
        #expect(topPocket.frame.maxY == scrollerFrame.minY)
        #expect(fixture.topSeparatorLayer()?.mask == nil)
    }

    @available(macOS 27.0, *)
    @Test("A separator beside an overlay scroller stays whole")
    func separatorBesideAnOverlayScrollerStaysWhole() {
        let fixture = FloatingGroupRowFixture(scrollerStyle: .overlay)
        defer { fixture.tearDown() }

        fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller = true
        fixture.layOut()

        #expect(fixture.topSeparatorLayer()?.mask == nil)
    }

    @available(macOS 27.0, *)
    @Test("A legacy scroller hidden because the content fits leaves the separator whole")
    func hiddenScrollerLeavesTheSeparatorWhole() {
        let fixture = FloatingGroupRowFixture(rowsPerSection: 3, autohidesScrollers: true)
        defer { fixture.tearDown() }

        fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller = true
        fixture.layOut()

        #expect(fixture.scrollView.verticalScroller?.isHidden == true)
        #expect(fixture.topSeparatorLayer()?.mask == nil)
    }

    @available(macOS 27.0, *)
    @Test("The kept part follows the scroll view's width")
    func maskFollowsTheScrollViewsWidth() throws {
        let fixture = FloatingGroupRowFixture()
        defer { fixture.tearDown() }
        fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller = true

        fixture.window.setContentSize(NSSize(width: 240, height: 600))
        fixture.layOut()
        #expect(fixture.shownRangeOfTopSeparator()?.upperBound == fixture.scrollView.contentView.frame.maxX)

        fixture.window.setContentSize(NSSize(width: 420, height: 600))
        fixture.layOut()
        #expect(fixture.shownRangeOfTopSeparator()?.upperBound == fixture.scrollView.contentView.frame.maxX)
        #expect(fixture.scrollView.contentView.frame.maxX > 400)
    }

    @available(macOS 27.0, *)
    @Test("Switching to an overlay scroller takes the mask off, and back to a legacy one hangs it again")
    func maskFollowsTheScrollerStyle() throws {
        let fixture = FloatingGroupRowFixture()
        defer { fixture.tearDown() }
        fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller = true

        fixture.scrollView.scrollerStyle = .overlay
        fixture.layOut()
        #expect(fixture.topSeparatorLayer()?.mask == nil)

        fixture.scrollView.scrollerStyle = .legacy
        fixture.layOut()
        let shownRange = try #require(fixture.shownRangeOfTopSeparator())
        #expect(shownRange.upperBound == fixture.scrollView.contentView.frame.maxX)
    }

    /// The way a navigator page comes up: the switch on and the clip view's insets set while the page builds its
    /// view, before it is in a window, and the list's rows arriving once it is on screen. AppKit makes the pocket in
    /// the first layout and its separator soon after, and the floating group row then stretches the pocket — none of
    /// it moving the clip view or the scroller. Until 0.53.1 the separator stayed unmasked until the first scroll.
    @available(macOS 27.0, *)
    @Test("A page that comes up with its rows arriving later gets its separator masked without any scrolling", arguments: [false, true])
    func separatorIsMaskedBeforeAnyScrolling(alwaysShowsPocketEdges: Bool) throws {
        let fixture = FloatingGroupRowFixture(
            turnsSwitchOnBeforeLayout: true,
            loadsRowsAfterShowing: true,
            initialDocumentY: nil,
            setsContentInsetsBeforeShowing: true,
            alwaysShowsPocketEdges: alwaysShowsPocketEdges
        )
        defer { fixture.tearDown() }

        let separatorLayer = try #require(fixture.topSeparatorLayer())
        let scrollerFrame = try #require(fixture.scrollerFrame())
        #expect(fixture.frameInScrollView(of: separatorLayer).minY > scrollerFrame.minY)
        #expect(separatorLayer.mask != nil)
        #expect(fixture.shownRangeOfTopSeparator()?.upperBound == scrollerFrame.minX)
    }

    /// Which side the scroller sits on is AppKit's choice for the whole process (`NSScrollViewShouldFlipScrollerForRTL`,
    /// the application's layout direction by default), so a test process always has it on the right; the left is
    /// checked on the computation itself.
    @Test("The part kept is the one clear of the scroller, on whichever end the scroller sits")
    func keptRangeFollowsTheScrollersSide() {
        let pocketBounds = CGRect(x: 0, y: 0, width: 372, height: 55)

        let besideRightScroller = ScrollPocketSeparatorClipping.keptHorizontalRange(
            ofPocketBounds: pocketBounds,
            besideScrollerAt: CGRect(x: 355, y: 28, width: 17, height: 600)
        )
        let besideLeftScroller = ScrollPocketSeparatorClipping.keptHorizontalRange(
            ofPocketBounds: pocketBounds,
            besideScrollerAt: CGRect(x: 0, y: 28, width: 17, height: 600)
        )
        let besideScrollerOutside = ScrollPocketSeparatorClipping.keptHorizontalRange(
            ofPocketBounds: pocketBounds,
            besideScrollerAt: CGRect(x: 372, y: 28, width: 17, height: 600)
        )

        #expect(besideRightScroller == 0 ..< 355)
        #expect(besideLeftScroller == 17 ..< 372)
        #expect(besideScrollerOutside == nil)
    }

    @available(macOS 27.0, *)
    @Test("Turning the switch off takes the masks off and keeps them off")
    func turningItOffRemovesTheMasks() {
        let fixture = FloatingGroupRowFixture()
        defer { fixture.tearDown() }
        fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller = true
        fixture.layOut()

        fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller = false
        fixture.scroll(toDocumentY: 900)
        fixture.window.setContentSize(NSSize(width: 260, height: 600))
        fixture.layOut()

        #expect(fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller == false)
        #expect(fixture.topSeparatorLayer()?.mask == nil)
    }

    @available(macOS 27.0, *)
    @Test("Turning the switch on twice installs one clipping")
    func settingItTwiceInstallsOnce() throws {
        let fixture = FloatingGroupRowFixture()
        defer { fixture.tearDown() }

        fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller = true
        let maskLayer = try #require(fixture.topSeparatorLayer()?.mask)
        fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller = true
        fixture.scroll(toDocumentY: 900)

        #expect(fixture.topSeparatorLayer()?.mask === maskLayer)
    }

    @available(macOS 27.0, *)
    @Test("A mask someone else hung on the separator is left alone")
    func aMaskOfSomeoneElseIsLeftAlone() throws {
        let fixture = FloatingGroupRowFixture()
        defer { fixture.tearDown() }
        let separatorLayer = try #require(fixture.topSeparatorLayer())
        let foreignMask = CALayer()
        separatorLayer.mask = foreignMask

        fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller = true
        fixture.scroll(toDocumentY: 900)
        fixture.scrollView.box.scrollPocketSeparatorsStopAtScroller = false

        #expect(separatorLayer.mask === foreignMask)
    }
}

// MARK: - Fixture

/// AppKit's pocket as macOS 26.0 to 26.7 have it: without `allowsSeparator` and `backdropGroupName`, both new in
/// macOS 27 (read off each version's AppKit). The class is made with the Objective-C runtime, as KVO makes its
/// subclasses, because AppKit writes the pocket in Swift and a Swift subclass of it crashes in AppKit's initializer. It
/// answers `responds(to:)` and `instancesRespond(to:)` as macOS 26's AppKit does, and logs each message to the missing
/// members — which raises `unrecognized selector` there — instead of passing it on.
@available(macOS 26.0, *)
struct MacOS26ScrollPocket {
    final class MessageLog {
        fileprivate(set) var messages: [String] = []
    }

    private static let selectorNamesMacOS26Lacks: Set<String> = [
        "allowsSeparator", "setAllowsSeparator:", "backdropGroupName", "setBackdropGroupName:",
    ]

    let pocketClass: NSScrollPocket.Type
    /// The messages to the missing members its pockets were sent, in order.
    let log = MessageLog()

    init() {
        let className = "UIFoundationTestsMacOS26ScrollPocket" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let subclass: AnyClass = objc_allocateClassPair(NSScrollPocket.self, className, 0)!
        let respondsLikeMacOS26: @convention(block) (AnyObject, Selector) -> Bool = { _, selector in
            !Self.selectorNamesMacOS26Lacks.contains(NSStringFromSelector(selector))
                && class_respondsToSelector(NSScrollPocket.self, selector)
        }
        class_addMethod(subclass, #selector(NSObject.responds(to:)), imp_implementationWithBlock(respondsLikeMacOS26), "B@::")
        class_addMethod(object_getClass(subclass)!, #selector(NSObject.instancesRespond(to:)), imp_implementationWithBlock(respondsLikeMacOS26), "B#::")

        let log = log
        let allowsSeparatorGetter: @convention(block) (AnyObject) -> Bool = { _ in
            log.messages.append("allowsSeparator")
            return false
        }
        let allowsSeparatorSetter: @convention(block) (AnyObject, Bool) -> Void = { _, _ in
            log.messages.append("setAllowsSeparator:")
        }
        let backdropGroupNameGetter: @convention(block) (AnyObject) -> NSString? = { _ in
            log.messages.append("backdropGroupName")
            return nil
        }
        let backdropGroupNameSetter: @convention(block) (AnyObject, NSString?) -> Void = { _, _ in
            log.messages.append("setBackdropGroupName:")
        }
        class_addMethod(subclass, NSSelectorFromString("allowsSeparator"), imp_implementationWithBlock(allowsSeparatorGetter), "B@:")
        class_addMethod(subclass, NSSelectorFromString("setAllowsSeparator:"), imp_implementationWithBlock(allowsSeparatorSetter), "v@:B")
        class_addMethod(subclass, NSSelectorFromString("backdropGroupName"), imp_implementationWithBlock(backdropGroupNameGetter), "@@:")
        class_addMethod(subclass, NSSelectorFromString("setBackdropGroupName:"), imp_implementationWithBlock(backdropGroupNameSetter), "v@:@")
        objc_registerClassPair(subclass)
        pocketClass = subclass as! NSScrollPocket.Type
    }
}

extension ScrollPocketTests {
    @MainActor
    final class Fixture {
        let window: NSWindow
        let scrollView: NSScrollView
        let topBar: NSView
        let bottomBar: NSView

        init(
            scrollViewContentInsets: NSEdgeInsets? = nil,
            clipViewContentInsets: NSEdgeInsets? = nil,
            additionalSafeAreaInsets: NSEdgeInsets? = nil,
            topBarHeight: CGFloat = 30,
            bottomBarHeight: CGFloat = 20
        ) {
            let bounds = NSRect(x: 0, y: 0, width: 300, height: 600)
            window = NSWindow(
                contentRect: bounds.offsetBy(dx: -6000, dy: -6000),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            let containerView = NSView(frame: bounds)
            window.contentView = containerView

            scrollView = NSScrollView(frame: bounds)
            scrollView.autoresizingMask = [.width, .height]
            scrollView.documentView = FlippedDocumentView(frame: NSRect(x: 0, y: 0, width: 300, height: 3000))
            scrollView.hasVerticalScroller = true
            // The window's content view is not flipped: its top edge is its maximum Y.
            topBar = NSView(frame: NSRect(x: 0, y: bounds.maxY - topBarHeight, width: bounds.width, height: topBarHeight))
            bottomBar = NSView(frame: NSRect(x: 0, y: 0, width: bounds.width, height: bottomBarHeight))
            containerView.addSubview(scrollView)
            containerView.addSubview(topBar)
            containerView.addSubview(bottomBar)

            if let scrollViewContentInsets {
                scrollView.automaticallyAdjustsContentInsets = false
                scrollView.contentInsets = scrollViewContentInsets
            }
            if let clipViewContentInsets {
                scrollView.contentView.automaticallyAdjustsContentInsets = false
                scrollView.contentView.contentInsets = clipViewContentInsets
            }
            if let additionalSafeAreaInsets {
                scrollView.additionalSafeAreaInsets = additionalSafeAreaInsets
            }

            window.orderFrontRegardless()
            layOut()
        }

        /// What the window does at the end of a run loop turn.
        func layOut() {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        func tearDown() {
            window.orderOut(nil)
        }
    }

    private final class FlippedDocumentView: NSView {
        override var isFlipped: Bool { true }
    }

    /// Two panes side by side filling a window whose toolbar overlaps its content, each a plain view holding a
    /// scroll view that fills it — the shape of an editor split in two. Both scroll views reach the title bar,
    /// so AppKit registers the title bar with each one's top pocket. With `frontPocket`, a `ScrollPocketView` lies
    /// over both along the toolbar's strip, its capture view at the back, as Xcode lays one over its editor area.
    @MainActor
    final class TitlebarFixture {
        let window: NSWindow
        let leadingPane: NSView
        let trailingPane: NSView
        private(set) var leadingScrollView: NSScrollView
        private(set) var trailingScrollView: NSScrollView
        private(set) var frontPocket: ScrollPocketView?

        init(namesGroups: Bool = false, frontPocket hasFrontPocket: Bool = false) {
            let bounds = NSRect(x: 0, y: 0, width: 800, height: 500)
            window = NSWindow(
                contentRect: bounds.offsetBy(dx: -6000, dy: -6000),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.toolbar = NSToolbar(identifier: "ScrollPocketTests.TitlebarFixture")
            window.toolbarStyle = .unified
            let containerView = NSView(frame: bounds)
            window.contentView = containerView

            leadingPane = NSView(frame: NSRect(x: 0, y: 0, width: bounds.width / 2, height: bounds.height))
            leadingPane.autoresizingMask = [.width, .height, .maxXMargin]
            trailingPane = NSView(frame: NSRect(x: bounds.width / 2, y: 0, width: bounds.width / 2, height: bounds.height))
            trailingPane.autoresizingMask = [.width, .height, .minXMargin]
            containerView.addSubview(leadingPane)
            containerView.addSubview(trailingPane)
            if namesGroups {
                leadingPane.box.titlebarBackdropGroupName = "LeadingPane"
                trailingPane.box.titlebarBackdropGroupName = "TrailingPane"
            }
            leadingScrollView = Self.makeScrollView(filling: leadingPane)
            trailingScrollView = Self.makeScrollView(filling: trailingPane)

            window.orderFrontRegardless()
            layOut()

            if hasFrontPocket {
                let toolbarDepth = containerView.safeAreaInsets.top
                let strip = NSRect(x: 0, y: bounds.maxY - toolbarDepth, width: bounds.width, height: toolbarDepth)
                let frontPocket = ScrollPocketView(edge: .top)
                frontPocket.frame = strip
                frontPocket.autoresizingMask = [.width, .minYMargin]
                if let captureView = frontPocket.captureView {
                    captureView.frame = strip
                    captureView.autoresizingMask = [.width, .minYMargin]
                    containerView.addSubview(captureView, positioned: .below, relativeTo: nil)
                }
                containerView.addSubview(frontPocket)
                self.frontPocket = frontPocket
                layOut()
            }
        }

        /// Puts a new scroll view in the trailing pane in place of the one there, as an editor pane swaps the
        /// content of its active tab.
        func replaceTrailingScrollView() -> NSScrollView {
            trailingScrollView.removeFromSuperview()
            trailingScrollView = Self.makeScrollView(filling: trailingPane)
            layOut()
            return trailingScrollView
        }

        /// The group the top pocket of `scrollView` blurs what scrolls under the title bar in: that of its backdrop
        /// layer blurring the content, `ThinFilmContentBlurFill` on macOS 27.2.
        func contentBlurGroupName(of scrollView: NSScrollView) -> String? {
            guard let pocketLayer = scrollView.box.scrollPocket(on: .top)?.layer else { return nil }
            return Self.backdropLayers(in: pocketLayer)
                .first { $0.name?.contains("ContentBlur") == true && !$0.isHidden }?
                .groupName
        }

        /// What the window does at the end of a run loop turn, and then the Core Animation commit in which AppKit
        /// builds the pockets' layers.
        func layOut() {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }

        func tearDown() {
            window.orderOut(nil)
        }

        private static func makeScrollView(filling pane: NSView) -> NSScrollView {
            let scrollView = NSScrollView(frame: pane.bounds)
            scrollView.autoresizingMask = [.width, .height]
            scrollView.documentView = FlippedDocumentView(frame: NSRect(x: 0, y: 0, width: pane.bounds.width, height: 3000))
            scrollView.hasVerticalScroller = true
            pane.addSubview(scrollView)
            return scrollView
        }

        func backdropLayers(of view: NSView) -> [CABackdropLayer] {
            view.layer.map { Self.backdropLayers(in: $0) } ?? []
        }

        private static func backdropLayers(in layer: CALayer) -> [CABackdropLayer] {
            ((layer as? CABackdropLayer).map { [$0] } ?? []) + (layer.sublayers ?? []).flatMap { backdropLayers(in: $0) }
        }
    }

    /// A source list outline in a scroll view filling a window outside every display, under a top safe area as deep as
    /// a bar floating over the list — how Xcode's navigators and RuntimeViewer's sidebar are laid out — scrolled into
    /// its first section, so that the section's header floats under the bar. The vertical scroller is a legacy one
    /// unless asked otherwise: what scroll bars shown always give.
    @MainActor
    final class FloatingGroupRowFixture {
        static let topBarDepth: CGFloat = 28
        /// How far below the safe area the first row starts, as RuntimeViewer's navigator lists have it.
        static let topContentInsetBeyondSafeArea: CGFloat = 8

        let window: NSWindow
        let scrollView: NSScrollView
        let outlineView: NSOutlineView
        private let dataSource: SectionedOutlineDataSource

        init(
            floatsGroupRows: Bool = true,
            scrollerStyle: NSScroller.Style = .legacy,
            rowsPerSection: Int = 60,
            autohidesScrollers: Bool = false,
            turnsSwitchOnBeforeLayout: Bool = false,
            loadsRowsAfterShowing: Bool = false,
            initialDocumentY: CGFloat? = 400,
            setsContentInsetsBeforeShowing: Bool = false,
            alwaysShowsPocketEdges: Bool = false
        ) {
            let bounds = NSRect(x: 0, y: 0, width: 300, height: 600)
            window = NSWindow(
                contentRect: bounds.offsetBy(dx: -6000, dy: -6000),
                styleMask: [.titled, .resizable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            let containerView = NSView(frame: bounds)
            window.contentView = containerView

            outlineView = NSOutlineView()
            outlineView.headerView = nil
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Column"))
            outlineView.addTableColumn(column)
            outlineView.outlineTableColumn = column
            outlineView.style = .sourceList
            outlineView.floatsGroupRows = floatsGroupRows
            dataSource = SectionedOutlineDataSource(rowsPerSection: rowsPerSection)
            outlineView.dataSource = dataSource
            outlineView.delegate = dataSource

            scrollView = NSScrollView(frame: bounds)
            scrollView.autoresizingMask = [.width, .height]
            scrollView.documentView = outlineView
            scrollView.hasVerticalScroller = true
            scrollView.autohidesScrollers = autohidesScrollers
            scrollView.scrollerStyle = scrollerStyle
            scrollView.additionalSafeAreaInsets = NSEdgeInsets(top: Self.topBarDepth, left: 0, bottom: 0, right: 0)
            scrollView.contentView.automaticallyAdjustsContentInsets = false
            if alwaysShowsPocketEdges {
                scrollView.box.alwaysShownScrollPocketEdges = [.top, .bottom]
            }
            if setsContentInsetsBeforeShowing {
                scrollView.contentView.contentInsets = NSEdgeInsets(top: Self.topBarDepth + Self.topContentInsetBeyondSafeArea, left: 0, bottom: 0, right: 0)
            }
            // As a navigator page does: it turns the switch on while it builds its view, before the view is in a window.
            if turnsSwitchOnBeforeLayout {
                scrollView.box.scrollPocketSeparatorsStopAtScroller = true
            }
            containerView.addSubview(scrollView)

            if !loadsRowsAfterShowing {
                loadRows()
            }

            window.orderFrontRegardless()
            layOut()
            if !setsContentInsetsBeforeShowing {
                scrollView.contentView.contentInsets = NSEdgeInsets(
                    top: scrollView.safeAreaInsets.top + Self.topContentInsetBeyondSafeArea,
                    left: 0,
                    bottom: 0,
                    right: 0
                )
            }
            // A navigator page's list arrives after its window is on screen.
            if loadsRowsAfterShowing {
                loadRows()
                layOut()
            }
            if let initialDocumentY {
                scroll(toDocumentY: initialDocumentY)
            }
        }

        func loadRows() {
            outlineView.reloadData()
            for section in dataSource.sections {
                outlineView.expandItem(section)
            }
        }

        /// Scrolls so that `documentY` of the outline is at the top of the content area, then lays out.
        func scroll(toDocumentY documentY: CGFloat) {
            let clipView = scrollView.contentView
            clipView.scroll(to: NSPoint(x: clipView.bounds.minX, y: documentY - clipView.contentInsets.top))
            scrollView.reflectScrolledClipView(clipView)
            layOut()
        }

        /// What the window does at the end of a run loop turn, and then the Core Animation commit in which AppKit
        /// updates the pockets' layers.
        func layOut() {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }

        func tearDown() {
            window.orderOut(nil)
        }

        /// The group row floating over the list: the table moves its row view out into a container in the scroll view.
        func floatingGroupRow() -> NSTableRowView? {
            scrollView.subviews.lazy.flatMap(\.subviews).compactMap { $0 as? NSTableRowView }.first
        }

        /// The top pocket's separator, found by the names AppKit 27.2 gives its layers (report, section 6) — on its own,
        /// not through the wrapper, so that these tests notice a rename even when the wrapper does not.
        func topSeparatorLayer() -> CALayer? {
            let pocketLayerTree = scrollView.box.scrollPocket(on: .top)?.layer?.sublayers?.first { $0.name == "v8" }
            return pocketLayerTree?.sublayers?.first { $0.name == "Separator" }
        }

        func frameInScrollView(of layer: CALayer) -> CGRect {
            guard let scrollViewLayer = scrollView.layer else { return .null }
            return layer.convert(layer.bounds, to: scrollViewLayer)
        }

        /// The vertical scroller's frame, while it is shown.
        func scrollerFrame() -> CGRect? {
            guard let scroller = scrollView.verticalScroller, !scroller.isHidden else { return nil }
            return scroller.frame
        }

        /// The horizontal extent of the top separator its mask lets show, in the scroll view's coordinates: all of it
        /// when it has no mask.
        func shownRangeOfTopSeparator() -> ClosedRange<CGFloat>? {
            guard let separatorLayer = topSeparatorLayer(), let scrollViewLayer = scrollView.layer else { return nil }
            let separatorFrame = separatorLayer.convert(separatorLayer.bounds, to: scrollViewLayer)
            guard let maskLayer = separatorLayer.mask else { return separatorFrame.minX ... separatorFrame.maxX }
            let shownFrame = separatorFrame.intersection(separatorLayer.convert(maskLayer.frame, to: scrollViewLayer))
            return shownFrame.isNull ? nil : shownFrame.minX ... shownFrame.maxX
        }
    }

    /// Three sections of plain rows, each section a group item.
    final class SectionedOutlineDataSource: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        final class Item {
            let title: String
            let children: [Item]

            init(title: String, children: [Item] = []) {
                self.title = title
                self.children = children
            }
        }

        let sections: [Item]

        init(rowsPerSection: Int) {
            sections = (0 ..< 3).map { sectionIndex in
                Item(
                    title: "Section \(sectionIndex)",
                    children: (0 ..< rowsPerSection).map { rowIndex in Item(title: "Row \(sectionIndex).\(rowIndex)") }
                )
            }
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            (item as? Item)?.children.count ?? sections.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            (item as? Item)?.children[index] ?? sections[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            (item as? Item)?.children.isEmpty == false
        }

        func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
            guard let item = item as? Item else { return false }
            return sections.contains { $0 === item }
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            (item as? Item).map { NSTextField(labelWithString: $0.title) }
        }
    }
}

#endif
