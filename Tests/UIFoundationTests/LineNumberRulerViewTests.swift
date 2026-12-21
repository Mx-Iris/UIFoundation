#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import QuartzCore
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

    @Test("attaching scrollView after setting clientView still invalidates the ruler on scroll")
    func scrollViewAssignedAfterClientViewTriggersRedrawOnScroll() throws {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        textView.minSize = NSSize(width: 0, height: 120)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.string = (1 ... 100).map { "Line \($0)" }.joined(separator: "\n")
        scrollView.documentView = textView
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        // Assign `clientView` before the ruler has a `scrollView`.
        let rulerView = LineNumberRulerView(scrollView: nil, orientation: .verticalRuler)
        rulerView.clientView = textView
        scrollView.verticalRulerView = rulerView

        let window = NSWindow(
            contentRect: NSRect(x: -6000, y: -6000, width: 320, height: 120),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }
        window.contentView = scrollView
        window.orderFrontRegardless()
        textView.sizeToFit()
        scrollView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()

        try #require(textView.frame.height > scrollView.contentView.bounds.height)
        try #require(rulerView.scrollView === scrollView)
        try #require(scrollView.contentView.postsBoundsChangedNotifications == true)

        func rulerHasPendingDisplay() -> Bool {
            rulerView.needsDisplay
                || rulerView.layer?.needsDisplay() == true
                || rulerView.subviews.contains { $0.layer?.needsDisplay() == true }
        }

        try #require(rulerHasPendingDisplay() == false)

        // Scroll the clip view directly without calling `reflectScrolledClipView(_:)` so only the
        // ruler's `boundsDidChangeNotification` observer can mark the ruler for redraw.
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 200))
        try #require(scrollView.contentView.bounds.origin.y > CGFloat(0))
        #expect(rulerHasPendingDisplay() == true)
    }

    @Test("resolves 1-based paragraph line numbers across soft-wrapped lines, scrolling, and mixed paragraph separators")
    func resolvesParagraphLineNumbersAcrossWrappingScrollingAndSeparators() throws {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 220, height: 320))
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 220, height: 320))
        textView.minSize = NSSize(width: 0, height: 320)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        scrollView.documentView = textView
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        let rulerView = LineNumberRulerView(scrollView: scrollView, orientation: .verticalRuler)
        scrollView.verticalRulerView = rulerView
        rulerView.clientView = textView

        let window = NSWindow(
            contentRect: NSRect(x: -6000, y: -6000, width: 220, height: 320),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }
        window.contentView = scrollView
        window.orderFrontRegardless()

        // Paragraph 1 wraps across multiple visual lines, followed by CRLF, CR, U+2029, and LF paragraphs.
        let longFirstParagraph = String(repeating: "word ", count: 12)
        textView.string = "\(longFirstParagraph)\r\nSecond\rThird\u{2029}Fourth\n" + (5 ... 80).map { "Line \($0)" }.joined(separator: "\n")
        textView.sizeToFit()
        rulerView.reload()
        scrollView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let topEntries = rulerView.visibleLineEntries()
        #expect(topEntries.first?.lineNumber == 1)
        // Soft-wrapped paragraph 1 must emit a single line number before paragraph 2 starts.
        #expect(topEntries.prefix(4).map(\.lineNumber) == [1, 2, 3, 4])
        try #require(topEntries.count >= 4)
        let firstParagraphSpan = topEntries[1].y - topEntries[0].y
        let singleLineSpan = topEntries[2].y - topEntries[1].y
        #expect(firstParagraphSpan > singleLineSpan)

        // Scroll partway down and verify resolved line numbers remain strictly consecutive and > 4.
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 260))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        scrollView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let scrolledEntries = rulerView.visibleLineEntries()
        let firstScrolledLine = try #require(scrolledEntries.first?.lineNumber)
        #expect(firstScrolledLine > 4)
        #expect(scrolledEntries.map(\.lineNumber) == Array(firstScrolledLine ..< (firstScrolledLine + scrolledEntries.count)))
    }

    @Test("empty text view falls back to textView.font when sizing the line-number gutter")
    func emptyTextViewUsesTextViewFontForGutterThickness() {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        textView.font = .monospacedSystemFont(ofSize: 48, weight: .regular)
        textView.string = ""
        scrollView.documentView = textView
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        let rulerView = LineNumberRulerView(scrollView: scrollView, orientation: .verticalRuler)
        scrollView.verticalRulerView = rulerView
        rulerView.clientView = textView

        #expect(rulerView.lineNumberFont.pointSize == CGFloat(48))
        #expect(rulerView.ruleThickness > CGFloat(32))
    }
}

#endif
