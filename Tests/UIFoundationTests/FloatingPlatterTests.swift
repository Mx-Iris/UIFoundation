#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundation

/// Notes what the mouse buttons do that reaches it.
private final class ClickRecordingView: NSView {
    private(set) var eventTypes: [NSEvent.EventType] = []
    override func mouseDown(with event: NSEvent) { eventTypes.append(event.type) }
    override func mouseDragged(with event: NSEvent) { eventTypes.append(event.type) }
    override func mouseUp(with event: NSEvent) { eventTypes.append(event.type) }
    override func rightMouseDown(with event: NSEvent) { eventTypes.append(event.type) }
    override func rightMouseDragged(with event: NSEvent) { eventTypes.append(event.type) }
    override func rightMouseUp(with event: NSEvent) { eventTypes.append(event.type) }
    override func otherMouseDown(with event: NSEvent) { eventTypes.append(event.type) }
    override func otherMouseDragged(with event: NSEvent) { eventTypes.append(event.type) }
    override func otherMouseUp(with event: NSEvent) { eventTypes.append(event.type) }
}

/// Notes when its menu is about to be shown. The menu stays empty, so that none is.
private final class MenuDelegate: NSObject, NSMenuDelegate {
    private(set) var updateCount = 0
    func menuNeedsUpdate(_ menu: NSMenu) { updateCount += 1 }
}

/// Content of a size of its own with a button at its leading end, so there is a place beside it.
private final class ControlsView: NSView {
    let button = NSButton(title: "Fit", target: nil, action: nil)

    init(size: NSSize) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size.width),
            heightAnchor.constraint(equalToConstant: size.height),
            button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

@MainActor
private func makeWindow(contentView: NSView) -> NSWindow {
    let window = NSWindow(
        contentRect: NSRect(x: -6000, y: -6000, width: 500, height: 300), styleMask: [.titled], backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = contentView
    window.orderFrontRegardless()
    contentView.layoutSubtreeIfNeeded()
    return window
}

@MainActor
private func descendants(of view: NSView) -> [NSView] {
    view.subviews.flatMap { [$0] + descendants(of: $0) }
}

@Suite("FloatingPlatterView", .serialized)
@MainActor
struct FloatingPlatterViewTests {
    /// The radius of the glass, or before macOS 26 of the material.
    private func cornerRadius(of platterView: FloatingPlatterView) throws -> CGFloat {
        if #available(macOS 26.0, *) {
            return try #require(descendants(of: platterView).compactMap { $0 as? NSGlassEffectView }.first).cornerRadius
        }
        return try #require(descendants(of: platterView).compactMap { $0 as? NSVisualEffectView }.first?.layer).cornerRadius
    }

    @Test("is as large as its content")
    func hasTheSizeOfItsContent() {
        let platterView = FloatingPlatterView(contentView: ControlsView(size: NSSize(width: 180, height: 36)))
        #expect(platterView.frame.size == NSSize(width: 180, height: 36))

        let rootView = NSView()
        platterView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(platterView)
        NSLayoutConstraint.activate([
            platterView.centerXAnchor.constraint(equalTo: rootView.centerXAnchor),
            platterView.centerYAnchor.constraint(equalTo: rootView.centerYAnchor),
        ])
        let window = makeWindow(contentView: rootView)
        defer { window.close() }
        #expect(platterView.frame.size == NSSize(width: 180, height: 36))
    }

    @Test("shows the content it is given last, in the glass")
    func exchangesItsContent() throws {
        let firstContentView = ControlsView(size: NSSize(width: 100, height: 30))
        let secondContentView = ControlsView(size: NSSize(width: 140, height: 40))
        let platterView = FloatingPlatterView(contentView: firstContentView)
        #expect(firstContentView.isDescendant(of: platterView))
        platterView.contentView = secondContentView
        #expect(!firstContentView.isDescendant(of: platterView))
        #expect(secondContentView.isDescendant(of: platterView))
        #expect(platterView.frame.size == NSSize(width: 140, height: 40))
        if #available(macOS 26.0, *) {
            let glassView = try #require(descendants(of: platterView).compactMap { $0 as? NSGlassEffectView }.first)
            #expect(secondContentView.isDescendant(of: try #require(glassView.contentView)))
        }
        platterView.contentView = nil
        #expect(!secondContentView.isDescendant(of: platterView))
    }

    @Test("a fixed radius stays, a capsule's is half the height", arguments: [24, 36, 60] as [CGFloat])
    func roundsItsCorners(height: CGFloat) throws {
        for (cornerStyle, expectedRadius) in [(.fixed(8), CGFloat(8)), (.capsule, height / 2)] as [(FloatingPlatterView.CornerStyle, CGFloat)] {
            let platterView = FloatingPlatterView(cornerStyle: cornerStyle)
            platterView.frame = NSRect(x: 0, y: 0, width: 200, height: height)
            platterView.layoutSubtreeIfNeeded()
            #expect(try cornerRadius(of: platterView) == expectedRadius)
        }
    }

    @Test("a capsule is one before it is laid out")
    func isACapsuleFromTheStart() throws {
        let platterView = FloatingPlatterView(cornerStyle: .capsule, contentView: ControlsView(size: NSSize(width: 100, height: 30)))
        #expect(try cornerRadius(of: platterView) == CGFloat(15))
    }

    @Test("content that has moved to another plate stays there")
    func leavesContentThatMovedOnAlone() {
        let contentView = ControlsView(size: NSSize(width: 100, height: 30))
        let firstPlatterView = FloatingPlatterView(contentView: contentView)
        let secondPlatterView = FloatingPlatterView()
        secondPlatterView.contentView = contentView
        #expect(firstPlatterView.contentView == nil)
        firstPlatterView.contentView = nil
        #expect(contentView.isDescendant(of: secondPlatterView))
        #expect(secondPlatterView.contentView === contentView)
        // And back.
        firstPlatterView.contentView = contentView
        #expect(contentView.isDescendant(of: firstPlatterView))
        #expect(firstPlatterView.contentView === contentView)
        #expect(secondPlatterView.contentView == nil)
        #expect(firstPlatterView.frame.size == NSSize(width: 100, height: 30))
        // And there and back without a word to either in between.
        secondPlatterView.contentView = contentView
        firstPlatterView.contentView = contentView
        #expect(contentView.isDescendant(of: firstPlatterView))
    }

    @Test("a click beside its controls ends on the plate, from the press to the release", arguments: [
        [.leftMouseDown, .leftMouseDragged, .leftMouseUp], [.rightMouseDown, .rightMouseDragged, .rightMouseUp],
        [.otherMouseDown, .otherMouseDragged, .otherMouseUp],
    ] as [[NSEvent.EventType]])
    func keepsTheClicksOnIt(eventTypes: [NSEvent.EventType]) throws {
        let canvasView = ClickRecordingView()
        let platterView = FloatingPlatterView(contentView: ControlsView(size: NSSize(width: 200, height: 40)))
        platterView.setFrameOrigin(NSPoint(x: 50, y: 50))
        canvasView.addSubview(platterView)
        let window = makeWindow(contentView: canvasView)
        defer { window.close() }
        let location = NSPoint(x: 240, y: 70)
        let hitView = try #require(canvasView.hitTest(location))
        #expect(hitView.isDescendant(of: platterView))
        for eventType in eventTypes {
            let event = try #require(NSEvent.mouseEvent(
                with: eventType, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            // As the window hands it on, without going through the event loop.
            switch eventType {
            case .leftMouseDown: hitView.mouseDown(with: event)
            case .leftMouseDragged: hitView.mouseDragged(with: event)
            case .leftMouseUp: hitView.mouseUp(with: event)
            case .rightMouseDown: hitView.rightMouseDown(with: event)
            case .rightMouseDragged: hitView.rightMouseDragged(with: event)
            case .rightMouseUp: hitView.rightMouseUp(with: event)
            case .otherMouseDown: hitView.otherMouseDown(with: event)
            case .otherMouseDragged: hitView.otherMouseDragged(with: event)
            default: hitView.otherMouseUp(with: event)
            }
        }
        #expect(canvasView.eventTypes == [])
        #expect(!platterView.mouseDownCanMoveWindow)
    }

    @Test("a right click and a Control-click beside its controls ask for a menu of its own", arguments: [true, false])
    func showsItsMenu(isRightClick: Bool) throws {
        let canvasView = ClickRecordingView()
        let platterView = FloatingPlatterView(contentView: ControlsView(size: NSSize(width: 200, height: 40)))
        let menuDelegate = MenuDelegate()
        let menu = NSMenu()
        menu.delegate = menuDelegate
        platterView.menu = menu
        canvasView.addSubview(platterView)
        let window = makeWindow(contentView: canvasView)
        defer { window.close() }
        let location = NSPoint(x: 190, y: 20)
        let hitView = try #require(canvasView.hitTest(location))
        let event = try #require(NSEvent.mouseEvent(
            with: isRightClick ? .rightMouseDown : .leftMouseDown, location: location, modifierFlags: isRightClick ? [] : .control,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        if isRightClick {
            hitView.rightMouseDown(with: event)
        } else {
            hitView.mouseDown(with: event)
        }
        #expect(menuDelegate.updateCount > 0)
        #expect(canvasView.eventTypes == [])
    }

    @Test("the glass answers the pointer only when told to")
    func isInteractive() throws {
        let platterView = FloatingPlatterView()
        #expect(!platterView.isInteractive)
        platterView.isInteractive = true
        #if compiler(>=6.4)
        if #available(macOS 27.0, *) {
            let glassView = try #require(descendants(of: platterView).compactMap { $0 as? NSGlassEffectView }.first)
            #expect(glassView.effectIsInteractive)
        }
        #endif
    }
}

@Suite("FloatingPlatterContainerView", .serialized)
@MainActor
struct FloatingPlatterContainerViewTests {
    /// A canvas with a container over the bottom of it, which holds two platters side by side.
    @MainActor
    private final class Canvas {
        let rootView = NSView()
        let canvasView = NSView()
        let containerView = FloatingPlatterContainerView()
        let leadingContentView = ControlsView(size: NSSize(width: 120, height: 36))
        let trailingContentView = ControlsView(size: NSSize(width: 160, height: 36))
        let leadingPlatterView: FloatingPlatterView
        let trailingPlatterView: FloatingPlatterView
        let window: NSWindow

        init() {
            leadingPlatterView = FloatingPlatterView(cornerStyle: .capsule, contentView: leadingContentView)
            trailingPlatterView = FloatingPlatterView(cornerStyle: .capsule, contentView: trailingContentView)
            for view in [canvasView, containerView, leadingPlatterView, trailingPlatterView] {
                view.translatesAutoresizingMaskIntoConstraints = false
            }
            rootView.addSubview(canvasView)
            rootView.addSubview(containerView)
            containerView.addPlatterView(leadingPlatterView)
            containerView.addPlatterView(trailingPlatterView)
            NSLayoutConstraint.activate([
                canvasView.topAnchor.constraint(equalTo: rootView.topAnchor),
                canvasView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
                canvasView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
                canvasView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
                containerView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
                containerView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
                containerView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
                containerView.heightAnchor.constraint(equalToConstant: 60),
                leadingPlatterView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 12),
                leadingPlatterView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: -12),
                trailingPlatterView.leadingAnchor.constraint(equalTo: leadingPlatterView.trailingAnchor, constant: 20),
                trailingPlatterView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: -12),
            ])
            window = makeWindow(contentView: rootView)
        }

        func hitView(at point: NSPoint) -> NSView? { rootView.hitTest(point) }

        func frame(of view: NSView) -> NSRect { rootView.convert(view.bounds, from: view) }
    }

    @Test("its platters are where the constraints put them")
    func placesItsPlatters() {
        let canvas = Canvas()
        defer { canvas.window.close() }
        #expect(canvas.containerView.platterViews == [canvas.leadingPlatterView, canvas.trailingPlatterView])
        #expect(canvas.frame(of: canvas.leadingPlatterView) == NSRect(x: 12, y: 12, width: 120, height: 36))
        #expect(canvas.frame(of: canvas.trailingPlatterView) == NSRect(x: 152, y: 12, width: 160, height: 36))
    }

    @Test("a point on a platter hits what is there, any other the canvas")
    func letsTheCanvasHaveTheRest() throws {
        let canvas = Canvas()
        defer { canvas.window.close() }
        for contentView in [canvas.leadingContentView, canvas.trailingContentView] {
            let buttonFrame = canvas.frame(of: contentView.button)
            let hitView = try #require(canvas.hitView(at: NSPoint(x: buttonFrame.midX, y: buttonFrame.midY)))
            #expect(hitView === contentView.button || hitView.isDescendant(of: contentView.button))
        }
        let platterFrame = canvas.frame(of: canvas.leadingPlatterView)
        let besideTheButton = try #require(canvas.hitView(at: NSPoint(x: platterFrame.maxX - 20, y: platterFrame.midY)))
        #expect(besideTheButton.isDescendant(of: canvas.leadingPlatterView))
        for point in [
            NSPoint(x: platterFrame.maxX + 10, y: platterFrame.midY), NSPoint(x: platterFrame.midX, y: platterFrame.minY - 5),
            NSPoint(x: platterFrame.midX, y: platterFrame.maxY + 5), NSPoint(x: 450, y: 30),
        ] {
            #expect(canvas.hitView(at: point) === canvas.canvasView, "\(point)")
        }
    }

    @Test("a platter that is hidden or taken out does not cover the canvas")
    func hiddenPlattersCoverNothing() {
        let canvas = Canvas()
        defer { canvas.window.close() }
        let platterFrame = canvas.frame(of: canvas.trailingPlatterView)
        let center = NSPoint(x: platterFrame.midX, y: platterFrame.midY)
        #expect(canvas.hitView(at: center) !== canvas.canvasView)
        canvas.trailingPlatterView.isHidden = true
        #expect(canvas.hitView(at: center) === canvas.canvasView)
        canvas.trailingPlatterView.isHidden = false
        canvas.containerView.removePlatterView(canvas.trailingPlatterView)
        #expect(canvas.hitView(at: center) === canvas.canvasView)
        #expect(canvas.containerView.platterViews == [canvas.leadingPlatterView])
        // One that is not in it stays where it is.
        let otherContainerView = FloatingPlatterContainerView()
        otherContainerView.removePlatterView(canvas.leadingPlatterView)
        #expect(canvas.containerView.platterViews == [canvas.leadingPlatterView])
    }

    /// Puts its platters at its two ends, by frame.
    private final class EndsContainerView: FloatingPlatterContainerView {
        override func layout() {
            super.layout()
            guard let first = platterViews.first, let last = platterViews.last else { return }
            first.frame = NSRect(origin: NSPoint(x: 10, y: 10), size: first.fittingSize)
            let size = last.fittingSize
            last.frame = NSRect(origin: NSPoint(x: bounds.maxX - 10 - size.width, y: 10), size: size)
        }
    }

    @Test("a subclass may place the platters itself, in its layout")
    func aSubclassPlacesItsPlatters() throws {
        let rootView = NSView()
        let containerView = EndsContainerView()
        let contentViews = [ControlsView(size: NSSize(width: 120, height: 36)), ControlsView(size: NSSize(width: 160, height: 36))]
        let platterViews = contentViews.map { FloatingPlatterView(cornerStyle: .capsule, contentView: $0) }
        platterViews.forEach(containerView.addPlatterView(_:))
        containerView.frame = NSRect(x: 0, y: 20, width: 500, height: 56)
        rootView.addSubview(containerView)
        let window = makeWindow(contentView: rootView)
        defer { window.close() }
        for width in [500, 360] as [CGFloat] {
            containerView.setFrameSize(NSSize(width: width, height: 56))
            containerView.needsLayout = true
            rootView.layoutSubtreeIfNeeded()
            let frames = platterViews.map { rootView.convert($0.bounds, from: $0) }
            #expect(frames == [NSRect(x: 10, y: 30, width: 120, height: 36), NSRect(x: width - 170, y: 30, width: 160, height: 36)])
            for (contentView, frame) in zip(contentViews, frames) {
                #expect(rootView.convert(contentView.bounds, from: contentView) == frame)
                let hitView = try #require(rootView.hitTest(NSPoint(x: frame.maxX - 20, y: frame.midY)))
                #expect(hitView.isDescendant(of: containerView))
            }
            #expect(rootView.hitTest(NSPoint(x: frames[0].maxX + 5, y: frames[0].midY)) === rootView)
        }
    }

    /// Sets itself up where the views of this library do.
    private final class SelfMadeContainerView: FloatingPlatterContainerView {
        let platterView = FloatingPlatterView(contentView: ControlsView(size: NSSize(width: 120, height: 36)))

        override func setup() {
            super.setup()
            platterView.translatesAutoresizingMaskIntoConstraints = false
            addPlatterView(platterView)
            NSLayoutConstraint.activate([
                platterView.centerXAnchor.constraint(equalTo: centerXAnchor),
                platterView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            ])
        }
    }

    @Test("a subclass may put platters in it in its setup")
    func aSubclassPlacesItsPlattersInItsSetup() {
        let rootView = NSView()
        let containerView = SelfMadeContainerView(frame: NSRect(x: 0, y: 0, width: 500, height: 60))
        rootView.addSubview(containerView)
        let window = makeWindow(contentView: rootView)
        defer { window.close() }
        #expect(containerView.platterViews == [containerView.platterView])
        #expect(rootView.convert(containerView.platterView.bounds, from: containerView.platterView) == NSRect(x: 190, y: 12, width: 120, height: 36))
    }

    /// Counts from the top.
    private final class FlippedContainerView: FloatingPlatterContainerView {
        override var isFlipped: Bool { true }
    }

    @Test("a frame is in the coordinates of the container, flipped or not")
    func framesAreInItsCoordinates() {
        for (containerView, expectedMinY) in [(FloatingPlatterContainerView(), CGFloat(12)), (FlippedContainerView(), 300 - 12 - 36)] {
            let rootView = NSView()
            let platterView = FloatingPlatterView(contentView: ControlsView(size: NSSize(width: 120, height: 36)))
            containerView.frame = NSRect(x: 0, y: 0, width: 500, height: 300)
            containerView.addPlatterView(platterView)
            platterView.setFrameOrigin(NSPoint(x: 20, y: 12))
            rootView.addSubview(containerView)
            let window = makeWindow(contentView: rootView)
            defer { window.close() }
            #expect(rootView.convert(platterView.bounds, from: platterView) == NSRect(x: 20, y: expectedMinY, width: 120, height: 36))
            #expect(rootView.hitTest(NSPoint(x: 130, y: expectedMinY + 18))?.isDescendant(of: platterView) == true)
        }
    }

    @Test("two platters melt into one only when told how near")
    @available(macOS 26.0, *)
    func meltingDistance() throws {
        let canvas = Canvas()
        defer { canvas.window.close() }
        let glassContainerView = try #require(descendants(of: canvas.containerView).compactMap { $0 as? NSGlassEffectContainerView }.first)
        #expect(canvas.containerView.meltingDistance == 0)
        #expect(glassContainerView.spacing == 0)
        canvas.containerView.meltingDistance = 24
        #expect(glassContainerView.spacing == CGFloat(24))
    }
}

#endif
