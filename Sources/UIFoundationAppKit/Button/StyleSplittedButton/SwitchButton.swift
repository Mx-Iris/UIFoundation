#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

public typealias CheckboxButton = SwitchButton

open class SwitchButton: Button {
    @available(*, unavailable)
    open override func setButtonType(_ type: NSButton.ButtonType) {
        super.setButtonType(type)
    }

    @available(*, unavailable)
    open override var bezelStyle: NSButton.BezelStyle {
        set {
            super.bezelStyle = newValue
        }
        get {
            super.bezelStyle
        }
    }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        super.setButtonType(.switch)
    }

    /// Creates a switch (checkbox) button with a styled attributed title and configurable spacing
    /// between the indicator and title text.
    public convenience init(
        title: String,
        titleFont: NSFont? = nil,
        titleColor: NSColor? = nil,
        titleSpacing: CGFloat = 5.0
    ) {
        self.init(frame: .zero)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.firstLineHeadIndent = titleSpacing
        paragraphStyle.lineBreakMode = .byClipping
        self.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: titleFont ?? NSFont.systemFont(ofSize: 13),
                .foregroundColor: titleColor ?? NSColor.labelColor,
                .paragraphStyle: paragraphStyle,
            ]
        )
    }
}
#endif
