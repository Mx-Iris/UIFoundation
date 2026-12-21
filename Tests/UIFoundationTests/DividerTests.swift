#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundation

@Suite("Divider", .serialized)
@MainActor
struct DividerTests {
    @Test("default horizontal divider and vertical divider report intrinsic sizes on their thickness axis only")
    func intrinsicContentSizeMatchesOrientation() {
        let horizontal = Divider()
        #expect(horizontal.orientation == .horizontal)
        #expect(horizontal.intrinsicContentSize == NSSize(width: NSView.noIntrinsicMetric, height: 1))

        let vertical = Divider(orientation: .vertical)
        #expect(vertical.orientation == .vertical)
        #expect(vertical.intrinsicContentSize == NSSize(width: 1, height: NSView.noIntrinsicMetric))
    }

    @Test("a horizontal Divider first sized while its pane has no width leaves the split divider free")
    func horizontalDividerLeavesSplitDividerFree() {
        let fixture = Fixture(separator: Divider())
        defer { fixture.tearDown() }

        let sidebarWidth = fixture.sidebarWidth
        #expect(sidebarWidth > 0)
        fixture.moveDivider(toSidebarWidth: sidebarWidth + Fixture.dividerOffset)

        #expect(
            fixture.sidebarWidth == sidebarWidth + Fixture.dividerOffset,
            "The panes are \(fixture.splitView.arrangedSubviews.map(\.frame.width)) wide; the sidebar was \(sidebarWidth)."
        )
    }

    @Test("a plain separator NSBox first sized while its pane has no width locks the split divider until invalidated")
    func plainSeparatorBoxLocksDivider() {
        let separator = NSBox()
        separator.boxType = .separator
        let fixture = Fixture(separator: separator)
        defer { fixture.tearDown() }

        let sidebarWidth = fixture.sidebarWidth
        fixture.moveDivider(toSidebarWidth: sidebarWidth + Fixture.dividerOffset)
        #expect(fixture.sidebarWidth == sidebarWidth)

        separator.invalidateIntrinsicContentSize()
        fixture.layoutAndDisplay()
        fixture.moveDivider(toSidebarWidth: sidebarWidth + Fixture.dividerOffset)
        #expect(fixture.sidebarWidth == sidebarWidth + Fixture.dividerOffset)
    }
}

extension DividerTests {
    @MainActor
    final class Fixture {
        static let dividerOffset: CGFloat = 100

        let window: NSWindow
        let splitViewController = NSSplitViewController()
        let sidebarViewController = NSViewController()
        let contentViewController = NSViewController()
        let pageView = NSView()

        var splitView: NSSplitView { splitViewController.splitView }
        var sidebarWidth: CGFloat { splitView.arrangedSubviews[0].frame.width }

        init(separator: NSView) {
            sidebarViewController.view = NSView()
            contentViewController.view = NSView()

            let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarViewController)
            sidebarItem.minimumThickness = 200
            sidebarItem.holdingPriority = NSLayoutConstraint.Priority(261)
            let contentItem = NSSplitViewItem(viewController: contentViewController)
            contentItem.minimumThickness = 300
            contentItem.holdingPriority = NSLayoutConstraint.Priority(250)
            splitViewController.splitViewItems = [sidebarItem, contentItem]

            window = NSWindow(
                contentRect: NSRect(x: -6000, y: -6000, width: 1000, height: 600),
                styleMask: [.titled, .resizable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            splitViewController.view.frame = NSRect(x: 0, y: 0, width: 1000, height: 600)
            window.contentViewController = splitViewController
            window.orderFrontRegardless()
            layoutAndDisplay()

            separator.translatesAutoresizingMaskIntoConstraints = false
            pageView.translatesAutoresizingMaskIntoConstraints = false
            pageView.addSubview(separator)
            NSLayoutConstraint.activate([
                separator.leadingAnchor.constraint(equalTo: pageView.leadingAnchor),
                separator.trailingAnchor.constraint(equalTo: pageView.trailingAnchor),
                separator.bottomAnchor.constraint(equalTo: pageView.bottomAnchor, constant: -44),
                separator.heightAnchor.constraint(equalToConstant: 1),
            ])

            sidebarViewController.view.addSubview(pageView)
            NSLayoutConstraint.activate([
                pageView.leadingAnchor.constraint(equalTo: sidebarViewController.view.leadingAnchor),
                pageView.topAnchor.constraint(equalTo: sidebarViewController.view.topAnchor),
                pageView.bottomAnchor.constraint(equalTo: sidebarViewController.view.bottomAnchor),
            ])

            let zeroWidthConstraint = pageView.widthAnchor.constraint(equalToConstant: 0)
            zeroWidthConstraint.isActive = true
            layoutAndDisplay()

            zeroWidthConstraint.isActive = false
            pageView.trailingAnchor.constraint(equalTo: sidebarViewController.view.trailingAnchor).isActive = true
            layoutAndDisplay()
        }

        func moveDivider(toSidebarWidth sidebarWidth: CGFloat) {
            splitView.setPosition(sidebarWidth, ofDividerAt: 0)
            layoutAndDisplay()
        }

        func layoutAndDisplay() {
            splitViewController.view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        func tearDown() {
            window.orderOut(nil)
        }
    }
}

#endif
