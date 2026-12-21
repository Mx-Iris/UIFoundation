#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// A compact badge-styled tag button suitable for the trailing end of a list row.
///
/// When ``isClickable`` is `false`, `hitTest(_:)` returns `nil` so clicks pass directly to the
/// enclosing row rather than being intercepted by the control (required under the macOS 27 SDK's
/// gesture-recognizer routing). `refusesFirstResponder` is enabled so clicking a tag never steals
/// keyboard focus from a surrounding list or outline view.
public final class TagButton: BadgeButton {
    /// Whether clicking the tag invokes its action. When `false`, hit-testing passes through to
    /// the view behind it and the accessibility role switches to `.staticText`.
    public var isClickable = true {
        didSet {
            setAccessibilityRole(isClickable ? .button : .staticText)
        }
    }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        refusesFirstResponder = true
        controlSize = .small
        font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        isClickable ? super.hitTest(point) : nil
    }
}

#endif
