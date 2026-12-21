#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// A vertical line-number gutter rendered as an `NSRulerView` for a TextKit 2 `NSTextView`.
///
/// Line numbers align to each paragraph by enumerating visible `NSTextLayoutFragment`s on the
/// client text view's `NSTextLayoutManager`. Soft-wrapped paragraphs span multiple
/// `NSTextLineFragment`s but display a single number on their first line fragment.
///
/// Scroll and reflow invalidation are tracked synchronously via clip-view bounds and text-view
/// frame notifications. Call ``reload()`` after replacing the text view's content or font size.
public final class LineNumberRulerView: NSRulerView {
    private let horizontalPadding: CGFloat = 5
    private let minimumThickness: CGFloat = 32

    /// Background color of the gutter.
    public var gutterBackgroundColor: NSColor = .textBackgroundColor {
        didSet {
            guard gutterBackgroundColor != oldValue else { return }
            needsDisplay = true
        }
    }

    /// Foreground color used to draw line numbers.
    public var lineNumberColor: NSColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua ? NSColor(white: 0.6, alpha: 1) : NSColor(white: 0.46, alpha: 1)
    } {
        didSet {
            guard lineNumberColor != oldValue else { return }
            needsDisplay = true
        }
    }

    private var lineStartOffsets: [Int] = [0]

    private var textView: NSTextView? { clientView as? NSTextView }

    private var notificationObservers: [NSObjectProtocol] = []

    // MARK: - Init

    public override init(scrollView: NSScrollView?, orientation: NSRulerView.Orientation) {
        super.init(scrollView: scrollView, orientation: orientation)
        clipsToBounds = true
        reservedThicknessForMarkers = 0
        reservedThicknessForAccessoryView = 0
        ruleThickness = minimumThickness
    }

    @available(*, unavailable)
    public required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        removeNotificationObservers()
    }

    // MARK: - Client View

    public override var clientView: NSView? {
        didSet {
            guard clientView !== oldValue else { return }
            setupNotificationObservers()
            reload()
        }
    }

    // MARK: - Content

    /// Rebuilds the cached line-start offsets, updates the gutter width if needed, and schedules
    /// a redraw.
    public func reload() {
        rebuildLineStartOffsets()
        updateThickness()
        needsDisplay = true
    }

    private func rebuildLineStartOffsets() {
        guard let string = textView?.textStorage?.string, !string.isEmpty else {
            lineStartOffsets = [0]
            return
        }
        let text = string as NSString
        let length = text.length
        var offsets: [Int] = [0]
        var searchStart = 0
        while searchStart < length {
            let newlineRange = text.range(of: "\n", options: [], range: NSRange(location: searchStart, length: length - searchStart))
            guard newlineRange.location != NSNotFound else { break }
            let nextLineStart = newlineRange.location + newlineRange.length
            offsets.append(nextLineStart)
            searchStart = nextLineStart
        }
        lineStartOffsets = offsets
    }

    private func updateThickness() {
        let lineCount = max(lineStartOffsets.count, 1)
        let widestNumber = String(repeating: "9", count: String(lineCount).count) as NSString
        let textWidth = widestNumber.size(withAttributes: [.font: lineNumberFont]).width
        let newThickness = max(minimumThickness, ceil(textWidth) + horizontalPadding * 2)
        if abs(newThickness - ruleThickness) > 0.5 {
            ruleThickness = newThickness
        }
    }

    private var lineNumberFont: NSFont {
        let defaultSize = NSFont.systemFontSize
        guard let textStorage = textView?.textStorage,
              textStorage.length > 0,
              let font = textStorage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        else {
            return .monospacedSystemFont(ofSize: defaultSize, weight: .regular)
        }
        return .monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
    }

    private func lineNumber(for offset: Int) -> Int {
        var low = 0
        var high = lineStartOffsets.count - 1
        var result = 0
        while low <= high {
            let middle = (low + high) / 2
            if lineStartOffsets[middle] <= offset {
                result = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return result + 1
    }

    // MARK: - Drawing

    public override func drawHashMarksAndLabels(in rect: NSRect) {
        gutterBackgroundColor.setFill()
        bounds.fill()

        drawLineNumbers()
    }

    private func drawLineNumbers() {
        guard let textView,
              let textLayoutManager = textView.textLayoutManager,
              let textContentManager = textLayoutManager.textContentManager
        else { return }

        let font = lineNumberFont
        let numberAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: lineNumberColor,
        ]

        let relativePoint = convert(NSPoint.zero, from: textView)
        let containerOrigin = textView.textContainerOrigin

        let visibleRect = textView.visibleRect
        let visibleMinYInContainer = visibleRect.minY - containerOrigin.y
        let visibleMaxYInContainer = visibleRect.maxY - containerOrigin.y

        let documentStart = textLayoutManager.documentRange.location
        let startLocation = textLayoutManager
            .textLayoutFragment(for: CGPoint(x: 0, y: max(visibleMinYInContainer, 0)))?
            .rangeInElement.location ?? documentStart

        var currentLineNumber: Int?

        textLayoutManager.enumerateTextLayoutFragments(from: startLocation, options: [.ensuresLayout, .ensuresExtraLineFragment]) { [weak self] fragment in
            guard let self else { return false }
            let fragmentFrame = fragment.layoutFragmentFrame
            guard fragmentFrame.minY <= visibleMaxYInContainer else { return false }

            let lineNumber: Int
            if let currentLineNumber {
                lineNumber = currentLineNumber
            } else {
                let offset = textContentManager.offset(from: documentStart, to: fragment.rangeInElement.location)
                lineNumber = self.lineNumber(for: offset)
            }
            currentLineNumber = lineNumber + 1

            let lineHeight = fragment.textLineFragments.first?.typographicBounds.height ?? fragmentFrame.height
            let numberString = NSAttributedString(string: "\(lineNumber)", attributes: numberAttributes)
            let numberSize = numberString.size()
            let drawX = ruleThickness - numberSize.width - horizontalPadding
            let drawY = (relativePoint.y + containerOrigin.y + fragmentFrame.minY + (lineHeight - numberSize.height) / 2).rounded()
            numberString.draw(at: NSPoint(x: drawX, y: drawY))
            return true
        }
    }

    // MARK: - Notification Observers

    private func setupNotificationObservers() {
        removeNotificationObservers()

        if let contentView = scrollView?.contentView {
            contentView.postsBoundsChangedNotifications = true
            let observer = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: contentView,
                queue: nil
            ) { [weak self] _ in
                self?.needsDisplay = true
            }
            notificationObservers.append(observer)
        }

        if let textView {
            textView.postsFrameChangedNotifications = true
            let observer = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: textView,
                queue: nil
            ) { [weak self] _ in
                self?.needsDisplay = true
            }
            notificationObservers.append(observer)
        }
    }

    private func removeNotificationObservers() {
        notificationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        notificationObservers.removeAll()
    }
}

#endif
