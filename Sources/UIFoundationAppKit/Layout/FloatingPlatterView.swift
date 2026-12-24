#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import UIFoundationToolbox

/// A plate that controls or text float on over a canvas, as the controls of a map do: Liquid Glass from
/// macOS 26 on, a translucent material before.
///
/// ```swift
/// let zoomPlatter = FloatingPlatterView(cornerStyle: .capsule, contentView: zoomControls)
/// ```
///
/// The plate is as large as its content, which reaches its edges; leave a margin inside the content.
/// Give it a place with constraints or by setting its frame. Of several plates over one canvas, put each
/// in a ``FloatingPlatterContainerView``.
///
/// The plate keeps every click on it, also one between two controls, which would otherwise go on to the
/// views the plate is in. Only an app linked against the macOS 26 SDK or later gets the glass.
public final class FloatingPlatterView: XiblessView {
    /// How round the corners of a plate are.
    public struct CornerStyle: Hashable, Sendable {
        fileprivate enum Shape: Hashable, Sendable {
            case fixed(CGFloat)
            case capsule
        }

        fileprivate let shape: Shape

        /// Corners of one radius, whatever the size of the plate.
        public static func fixed(_ radius: CGFloat) -> CornerStyle { CornerStyle(shape: .fixed(radius)) }

        /// Half circles at both ends, whatever the height of the plate.
        public static let capsule = CornerStyle(shape: .capsule)

        func cornerRadius(forHeight height: CGFloat) -> CGFloat {
            switch shape {
            case .fixed(let radius): radius
            case .capsule: height / 2
            }
        }
    }

    /// How round the corners are.
    public let cornerStyle: CornerStyle

    /// What the plate holds, from edge to edge.
    public var contentView: NSView? {
        didSet {
            guard contentView !== oldValue else { return }
            showContentView(replacing: oldValue)
        }
    }

    /// Whether the glass answers the pointer, from macOS 27 on. `false` by default.
    ///
    /// For a plate that holds controls.
    public var isInteractive = false {
        didSet {
            // Declared in the SDK of Xcode 27.
            #if compiler(>=6.4)
            if #available(macOS 27.0, *) {
                (plateView as? NSGlassEffectView)?.effectIsInteractive = isInteractive
            }
            #endif
        }
    }

    /// The glass, or the material before macOS 26.
    private let plateView: NSView

    /// Makes a plate.
    ///
    /// - Parameters:
    ///   - cornerStyle: How round its corners are.
    ///   - contentView: What it holds, from edge to edge.
    ///   - fallbackMaterial: What it is made of before macOS 26.
    public init(
        cornerStyle: CornerStyle = .fixed(8),
        contentView: NSView? = nil,
        fallbackMaterial: NSVisualEffectView.Material = .hudWindow
    ) {
        self.cornerStyle = cornerStyle
        self.contentView = contentView
        if #available(macOS 26.0, *) {
            plateView = NSGlassEffectView()
        } else {
            let materialView = NSVisualEffectView()
            materialView.material = fallbackMaterial
            materialView.blendingMode = .withinWindow
            materialView.state = .active
            materialView.wantsLayer = true
            materialView.layer?.cornerCurve = .continuous
            materialView.layer?.masksToBounds = true
            plateView = materialView
        }
        super.init(frame: .zero)
        box.addSubview(plateView, fill: true)
        showContentView(replacing: nil)
        roundCorners()
    }

    private func showContentView(replacing previousContentView: NSView?) {
        if let contentView, translatesAutoresizingMaskIntoConstraints {
            // First, so that the content's constraints have room from the start.
            setFrameSize(contentView.fittingSize)
        }
        if #available(macOS 26.0, *), let glassView = plateView as? NSGlassEffectView {
            // Only the content view is certain to be in the glass rather than under it. The glass pins it
            // to its edges.
            glassView.contentView = contentView
        } else {
            previousContentView?.removeFromSuperview()
            if let contentView {
                plateView.box.addSubview(contentView, fill: true)
            }
        }
    }

    public override func layout() {
        super.layout()
        roundCorners()
    }

    private func roundCorners() {
        let cornerRadius = cornerStyle.cornerRadius(forHeight: bounds.height)
        if #available(macOS 26.0, *), let glassView = plateView as? NSGlassEffectView {
            guard glassView.cornerRadius != cornerRadius else { return }
            glassView.cornerRadius = cornerRadius
        } else {
            plateView.layer?.cornerRadius = cornerRadius
        }
    }

    /// A click that no control on the plate took ends here.
    public override func mouseDown(with event: NSEvent) {}

    /// Nor does it drag a window that is movable by its background.
    public override var mouseDownCanMoveWindow: Bool { false }
}

#endif
