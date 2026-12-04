#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import FrameworkToolbox
import UIFoundationTypealias
import AssociatedObject

extension FrameworkToolbox where Base: NSView {
    public func scrollPageDown() {
        base.scroll(base.visibleRect.box.moved(dy: base.visibleRect.height).origin)
    }

    public func scrollPageUp() {
        base.scroll(base.visibleRect.box.moved(dy: -base.visibleRect.height).origin)
    }

    public func scrollToBeginningOfDocument() {
        base.scroll(CGPoint(x: base.visibleRect.origin.x, y: base.frame.minY))
    }

    public func scrollToEndOfDocument() {
        base.scroll(CGPoint(x: base.visibleRect.origin.x, y: base.frame.maxY))
    }

    private class GestureRecognizerHandler<GestureRecognizer: NSGestureRecognizer>: NSObject {
        var action: (GestureRecognizer) -> Void

        init(action: @escaping (GestureRecognizer) -> Void) {
            self.action = action
        }

        @objc func handleGestureRecognizerAction(_ sender: NSGestureRecognizer) {
            action(sender as! GestureRecognizer)
        }
    }


    /// Adds a gesture recognizer that calls `action` when it fires, and
    /// returns it.
    ///
    /// The recognizer owns the action: remove it with
    /// `removeGestureRecognizer(_:)` and the action is released along with
    /// what it captured. While it is attached the view keeps it alive, so an
    /// action that captures the view strongly — or an object that owns the
    /// view — keeps the view alive too; reach the view through the
    /// recognizer's `view` instead.
    @discardableResult
    public mutating func addGestureRecognizer<Configuration: GestureRecognizerConfiguration>(for configuration: Configuration, action: @escaping (Configuration.GestureRecognizer) -> Void) -> Configuration.GestureRecognizer {
        let gestureRecognizer = configuration.makeGestureRecognizer()
        let actionHandler = GestureRecognizerHandler<Configuration.GestureRecognizer>(action: action)
        gestureRecognizer.target = actionHandler
        gestureRecognizer.action = #selector(GestureRecognizerHandler.handleGestureRecognizerAction(_:))
        // The target is weak, so something has to own the handler. The view
        // used to, in a list nothing ever emptied; the recognizer does now, so
        // removing it releases the handler.
        gestureRecognizer.boxActionHandler = actionHandler
        base.addGestureRecognizer(gestureRecognizer)
        return gestureRecognizer
    }
    
    public func addSubview(_ subview: NSUIView, fill: Bool) {
        base.addSubview(subview)
        if fill {
            subview.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                subview.topAnchor.constraint(equalTo: base.topAnchor),
                subview.leadingAnchor.constraint(equalTo: base.leadingAnchor),
                subview.trailingAnchor.constraint(equalTo: base.trailingAnchor),
                subview.bottomAnchor.constraint(equalTo: base.bottomAnchor),
            ])
        }
    }
}

private extension NSGestureRecognizer {
    /// The handler `box.addGestureRecognizer(for:action:)` made this
    /// recognizer's target; `nil` for any other recognizer.
    @AssociatedObject(.retain(.nonatomic))
    var boxActionHandler: NSObject? = nil
}

extension NSView {

    /// Backing store for the cross-platform `box.maskingView`, which AppKit has no
    /// native equivalent of. See `NSUIView+Geometry.swift`.
    @AssociatedObject(.retain(.nonatomic))
    internal var boxMaskingView: NSView? = nil
}

// enum GestureRecognizerConfiguration {
//
//    case click(mask: ButtonMask, numberOfClicks: Int, numberOfTouches: Int?)
//    case press(mask: ButtonMask, minimumPressDuration: TimeInterval, allowableMovement: CGFloat, numberOfTouchesRequired: Int?)
//    case pan(mask: ButtonMask, numberOfTouchesRequired: Int?)
//
//
// }

public protocol GestureRecognizerConfiguration<GestureRecognizer> {
    associatedtype GestureRecognizer: NSGestureRecognizer
    func makeGestureRecognizer() -> GestureRecognizer
}

public struct GestureRecognizerButtonMask: OptionSet {
    public let rawValue: Int
    public init(rawValue: Int) {
        self.rawValue = rawValue
    }
    public static let primary = Self(rawValue: 1 << 0)
    public static let secondary = Self(rawValue: 1 << 1)
}

public struct ClickGestureRecognizerConfiguration: GestureRecognizerConfiguration {
    public var buttonMask: GestureRecognizerButtonMask
    public var numberOfClicks: Int
    public var numberOfTouchesRequired: Int

    public init(buttonMask: GestureRecognizerButtonMask = .primary, numberOfClicks: Int = 1, numberOfTouchesRequired: Int = 1) {
        self.buttonMask = buttonMask
        self.numberOfClicks = numberOfClicks
        self.numberOfTouchesRequired = numberOfTouchesRequired
    }
    
    public func makeGestureRecognizer() -> NSClickGestureRecognizer {
        let gesture = NSClickGestureRecognizer()
        gesture.buttonMask = buttonMask.rawValue
        gesture.numberOfClicksRequired = numberOfClicks
        gesture.numberOfTouchesRequired = numberOfTouchesRequired
        return gesture
    }
}

//public struct Press {}
//
//public struct Pan {}

#endif
