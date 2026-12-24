//
//  FloatingPlatterDemoViewController.swift
//  UIFoundationExample-macOS
//
//  Two capsules of controls over a canvas. The canvas is dragged and scrolled
//  everywhere but on the capsules, the space between them included, and says
//  how many clicks reached it: one on a capsule never does.
//

import AppKit
import UIFoundation

final class FloatingPlatterDemoViewController: NSViewController {
    private let canvasView = CanvasView()
    private let controlsView = FloatingPlatterContainerView()

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 560))
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let shapeControl = NSSegmentedControl(
            labels: ["Tiles", "Dots"], trackingMode: .selectOne, target: self, action: #selector(changeShape(_:))
        )
        shapeControl.selectedSegment = 0
        let shapePlatterView = makePlatterView(holding: [shapeControl])

        let zoomButtons = [("minus.magnifyingglass", "Zoom Out", -1), ("1.magnifyingglass", "Actual Size", 0), ("plus.magnifyingglass", "Zoom In", 1)]
            .map { symbolName, title, tag in
                let button = NSButton(
                    image: NSImage(systemSymbolName: symbolName, accessibilityDescription: title)!, target: self, action: #selector(zoom(_:))
                )
                button.isBordered = false
                button.toolTip = title
                button.tag = tag
                return button
            }
        let zoomPlatterView = makePlatterView(holding: zoomButtons)

        for subview in [canvasView, controlsView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        controlsView.addPlatterView(shapePlatterView)
        controlsView.addPlatterView(zoomPlatterView)

        NSLayoutConstraint.activate([
            canvasView.topAnchor.constraint(equalTo: view.topAnchor),
            canvasView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            canvasView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            canvasView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            controlsView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            controlsView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            controlsView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            controlsView.heightAnchor.constraint(equalToConstant: 64),

            shapePlatterView.leadingAnchor.constraint(equalTo: controlsView.leadingAnchor, constant: 16),
            shapePlatterView.bottomAnchor.constraint(equalTo: controlsView.bottomAnchor, constant: -16),
            zoomPlatterView.centerXAnchor.constraint(equalTo: controlsView.centerXAnchor),
            zoomPlatterView.bottomAnchor.constraint(equalTo: controlsView.bottomAnchor, constant: -16),
        ])
    }

    private func makePlatterView(holding controls: [NSView]) -> FloatingPlatterView {
        let stackView = NSStackView(views: controls)
        stackView.spacing = 14
        stackView.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
        stackView.heightAnchor.constraint(equalToConstant: 38).isActive = true
        let platterView = FloatingPlatterView(cornerStyle: .capsule, contentView: stackView)
        platterView.isInteractive = true
        platterView.translatesAutoresizingMaskIntoConstraints = false
        return platterView
    }

    @objc private func changeShape(_ sender: NSSegmentedControl) {
        canvasView.showsDots = sender.selectedSegment == 1
    }

    @objc private func zoom(_ sender: NSButton) {
        canvasView.scale = sender.tag == 0 ? 1 : min(max(canvasView.scale * (sender.tag > 0 ? 1.25 : 0.8), 0.4), 3)
    }
}

/// Coloured tiles that can be dragged and scrolled in every direction.
private final class CanvasView: NSView {
    var showsDots = false { didSet { needsDisplay = true } }
    var scale: CGFloat = 1 { didSet { needsDisplay = true } }

    private var offset = NSPoint.zero { didSet { needsDisplay = true } }
    private var clickCount = 0 { didSet { needsDisplay = true } }
    private var hasDragged = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        // Not all of `dirtyRect`, which can reach past the bounds of a view that does not clip.
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        let colors: [NSColor] = [.systemBlue, .systemPurple, .systemPink, .systemOrange, .systemGreen, .systemTeal]
        let pitch = 90 * scale
        let firstColumn = Int((-offset.x / pitch).rounded(.down)), firstRow = Int((-offset.y / pitch).rounded(.down))
        for row in firstRow ... firstRow + Int(bounds.height / pitch) + 1 {
            for column in firstColumn ... firstColumn + Int(bounds.width / pitch) + 1 {
                let tileRect = NSRect(
                    x: offset.x + CGFloat(column) * pitch, y: offset.y + CGFloat(row) * pitch, width: pitch, height: pitch
                ).insetBy(dx: 6 * scale, dy: 6 * scale)
                let colorIndex = ((column + row * 2) % colors.count + colors.count) % colors.count
                colors[colorIndex].withAlphaComponent(0.75).setFill()
                let cornerRadius = showsDots ? tileRect.width / 2 : 10 * scale
                NSBezierPath(roundedRect: tileRect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            }
        }
        let status = "Clicks on the canvas: \(clickCount). Drag or scroll it, between the capsules too."
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor, .backgroundColor: NSColor.textBackgroundColor,
        ]
        status.draw(at: NSPoint(x: 16, y: safeAreaInsets.top + 14), withAttributes: attributes)
    }

    override func mouseDown(with event: NSEvent) { hasDragged = false }

    override func mouseDragged(with event: NSEvent) {
        hasDragged = true
        offset.x += event.deltaX
        offset.y += event.deltaY
    }

    override func mouseUp(with event: NSEvent) {
        if !hasDragged { clickCount += 1 }
    }

    override func scrollWheel(with event: NSEvent) {
        offset.x += event.scrollingDeltaX
        offset.y += event.scrollingDeltaY
    }
}
