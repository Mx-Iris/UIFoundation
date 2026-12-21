#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundation

@Suite("FloatingBarSafeAreaLayout", .serialized)
@MainActor
struct FloatingBarSafeAreaLayoutTests {
    @Test("propagates the floating sibling bar's height into coveredView.additionalSafeAreaInsets.top on first layout and height changes")
    func tracksBarHeightOnFirstLayoutAndResize() {
        let window = NSWindow(
            contentRect: NSRect(x: -6000, y: -6000, width: 300, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }

        let rootView = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        let coveredView = NSView()
        let barView = NSView()
        coveredView.translatesAutoresizingMaskIntoConstraints = false
        barView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(coveredView)
        rootView.addSubview(barView)

        let barHeightConstraint = barView.heightAnchor.constraint(equalToConstant: 36)
        NSLayoutConstraint.activate([
            coveredView.topAnchor.constraint(equalTo: rootView.topAnchor),
            coveredView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            coveredView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            coveredView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            barView.topAnchor.constraint(equalTo: rootView.safeAreaLayoutGuide.topAnchor),
            barView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            barView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            barHeightConstraint,
        ])

        let layout = FloatingBarSafeAreaLayout(barView: barView, coveredView: coveredView)
        window.contentView = rootView
        window.orderFrontRegardless()
        rootView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        #expect(coveredView.additionalSafeAreaInsets.top == CGFloat(36))

        barHeightConstraint.constant = 24
        rootView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        #expect(coveredView.additionalSafeAreaInsets.top == CGFloat(24))
        withExtendedLifetime(layout) {}
    }
}

#endif
