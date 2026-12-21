#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundation

@Suite("LineNumberRulerView", .serialized)
@MainActor
struct LineNumberRulerViewTests {
    @Test("starts at minimum thickness, widens for large line counts on reload, and renders TextKit 2 paragraphs")
    func widensForLargeLineCountsAndDraws() {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        scrollView.documentView = textView
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        let rulerView = LineNumberRulerView(scrollView: scrollView, orientation: .verticalRuler)
        scrollView.verticalRulerView = rulerView
        rulerView.clientView = textView

        #expect(rulerView.ruleThickness == CGFloat(32))

        let window = NSWindow(
            contentRect: NSRect(x: -6000, y: -6000, width: 320, height: 240),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }
        window.contentView = scrollView
        window.orderFrontRegardless()

        textView.string = (1 ... 12_000).map { "Line \($0)" }.joined(separator: "\n")
        rulerView.gutterBackgroundColor = .controlBackgroundColor
        rulerView.reload()

        #expect(rulerView.ruleThickness > CGFloat(32))

        scrollView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }
}

#endif
