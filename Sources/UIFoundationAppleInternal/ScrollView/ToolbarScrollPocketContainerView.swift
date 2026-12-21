#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// Hosts content that extends beneath a window's toolbar and layers a single ``ScrollPocketView``
/// across the toolbar strip in front of all panes, with its capture view behind them.
///
/// When multiple scroll views sit side by side beneath a title bar, AppKit shares one backdrop
/// capture taken at the first scroll view's pocket, leaving subsequent panes flat beneath the
/// toolbar. Drawing one independent ``ScrollPocketView`` after the entire content hierarchy
/// captures every pane together in its own backdrop group.
///
/// Before macOS 26, no scroll pocket is created and the container simply pins ``contentView`` to
/// all four edges.
@MainActor
public final class ToolbarScrollPocketContainerView: NSView {
    public let contentView: NSView

    private let toolbarScrollPocketView: ScrollPocketView?

    public init(contentView: NSView) {
        self.contentView = contentView
        if #available(macOS 26.0, *) {
            toolbarScrollPocketView = ScrollPocketView(edge: .top)
        } else {
            toolbarScrollPocketView = nil
        }
        super.init(frame: .zero)

        if let captureView = toolbarScrollPocketView?.captureView {
            addSubview(captureView)
            pinToToolbarStrip(captureView)
        }

        contentView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.topAnchor.constraint(equalTo: topAnchor),
            contentView.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        if let toolbarScrollPocketView {
            addSubview(toolbarScrollPocketView)
            pinToToolbarStrip(toolbarScrollPocketView)
        }
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func pinToToolbarStrip(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor),
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor),
        ])
    }
}

#endif
