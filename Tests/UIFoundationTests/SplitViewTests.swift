#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundation

@Suite("SplitView", .serialized)
@MainActor
struct SplitViewTests {
    /// Two panes one above the other in a window, the lower of which collapses.
    @MainActor
    private final class TwoPanes {
        let splitViewController = XiblessSplitViewController()
        let window: NSWindow
        var upperView: NSView { splitViewController.splitViewItems[0].viewController.view }
        var lowerView: NSView { splitViewController.splitViewItems[1].viewController.view }

        init(splitView: NSSplitView) {
            splitView.isVertical = false
            splitViewController.splitView = splitView
            for _ in 0 ..< 2 {
                let paneViewController = NSViewController()
                paneViewController.view = NSView()
                let item = NSSplitViewItem(viewController: paneViewController)
                item.minimumThickness = 50
                item.canCollapse = true
                splitViewController.addSplitViewItem(item)
            }
            window = NSWindow(
                contentRect: NSRect(x: -6000, y: -6000, width: 300, height: 400), styleMask: [.titled], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentViewController = splitViewController
            window.setContentSize(NSSize(width: 300, height: 400))
            window.orderFrontRegardless()
            layout()
        }

        func layout() {
            splitViewController.view.layoutSubtreeIfNeeded()
        }

        /// The space between the two panes.
        var gap: CGFloat {
            let upperFrame = upperView.convert(upperView.bounds, to: nil)
            let lowerFrame = lowerView.convert(lowerView.bounds, to: nil)
            return upperFrame.minY - lowerFrame.maxY
        }
    }

    @Test("looks like NSSplitView until something is set", arguments: [NSSplitView.DividerStyle.thin, .thick, .paneSplitter])
    func followsTheDividerStyle(dividerStyle: NSSplitView.DividerStyle) {
        let splitView = SplitView()
        let systemSplitView = NSSplitView()
        splitView.dividerStyle = dividerStyle
        systemSplitView.dividerStyle = dividerStyle
        #expect(splitView.dividerThickness == systemSplitView.dividerThickness)
        #expect(splitView.dividerColor == systemSplitView.dividerColor)
    }

    @Test("leaves a gap as wide as the thickness between its panes")
    func dividerThicknessIsTheGap() {
        let splitView = SplitView()
        splitView.dividerThickness = 8
        let panes = TwoPanes(splitView: splitView)
        defer { panes.window.close() }
        #expect(panes.gap == CGFloat(8))
        #expect(splitView.dividerStyle == NSSplitView().dividerStyle)
    }

    @Test("takes another thickness while it is shown")
    func dividerThicknessChangesWhileShown() {
        let splitView = SplitView()
        splitView.dividerStyle = .thin
        let panes = TwoPanes(splitView: splitView)
        defer { panes.window.close() }
        #expect(panes.gap == CGFloat(1))
        splitView.dividerThickness = 12
        panes.layout()
        #expect(panes.gap == CGFloat(12))
        #expect(splitView.dividerStyle == .thin)
    }

    @Test("has the divider colour it was given")
    func dividerColor() {
        let splitView = SplitView()
        splitView.dividerColor = .systemRed
        #expect(splitView.dividerColor == .systemRed)
    }

    @Test("a divider with a thickness of its own goes with a collapsed pane", arguments: [1, 8, 20] as [CGFloat])
    func thickDividerGoesWithACollapsedPane(dividerThickness: CGFloat) {
        let splitView = SplitView()
        splitView.dividerThickness = dividerThickness
        let panes = TwoPanes(splitView: splitView)
        defer { panes.window.close() }
        panes.splitViewController.splitViewItems[1].isCollapsed = true
        panes.layout()
        #expect(panes.upperView.frame.height == splitView.bounds.height)

        panes.splitViewController.splitViewItems[1].isCollapsed = false
        panes.layout()
        #expect(panes.gap == dividerThickness)
    }

    @Test("the controller answers for other split views as NSSplitViewController does", arguments: [NSSplitView.DividerStyle.thin, .thick])
    func otherSplitViewsAreLeftAlone(dividerStyle: NSSplitView.DividerStyle) {
        for splitView in [NSSplitView(), SplitView()] {
            splitView.dividerStyle = dividerStyle
            let panes = TwoPanes(splitView: splitView)
            defer { panes.window.close() }
            let systemController = NSSplitViewController()
            let systemSplitView = NSSplitView()
            systemSplitView.dividerStyle = dividerStyle
            systemController.splitView = systemSplitView
            for _ in 0 ..< 2 {
                let paneViewController = NSViewController()
                paneViewController.view = NSView()
                systemController.addSplitViewItem(NSSplitViewItem(viewController: paneViewController))
            }
            _ = systemController.view
            #expect(
                panes.splitViewController.splitView(splitView, shouldHideDividerAt: 0)
                    == systemController.splitView(systemSplitView, shouldHideDividerAt: 0)
            )
        }
    }
}

#endif
