#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// A one-point separator line built on `NSBox` (`.separator`) with an explicit intrinsic size
/// along its axis.
///
/// A plain separator `NSBox` infers its orientation from its bounds during its first layout pass
/// (`NSBoxSeparatorVisualProvider`). When laid out at zero width before a split view assigns its
/// pane width, AppKit classifies it as vertical (intrinsic width 1 at hugging priority 750) and
/// never invalidates that intrinsic size later, permanently locking the split view divider.
/// Reporting `NSView.noIntrinsicMetric` along the spanning axis prevents that lock.
public final class Divider: Box {
    /// The axis along which the separator spans.
    public let orientation: NSUserInterfaceLayoutOrientation

    public init(orientation: NSUserInterfaceLayoutOrientation = .horizontal) {
        self.orientation = orientation
        super.init(frame: .zero)
        boxType = .separator
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var intrinsicContentSize: NSSize {
        switch orientation {
        case .horizontal:
            return NSSize(width: NSView.noIntrinsicMetric, height: 1)
        case .vertical:
            return NSSize(width: 1, height: NSView.noIntrinsicMetric)
        @unknown default:
            return super.intrinsicContentSize
        }
    }
}

#endif
