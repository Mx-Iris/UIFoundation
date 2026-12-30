#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// Decides what an app shows when it has no window: when the user opens it again, and when it
/// launches.
///
/// Without it, a menu bar app whose window is closed cannot be reached once its status item is
/// hidden, since opening the app again does nothing. Keep one controller for as long as the app runs,
/// and forward two methods of the app delegate to it:
///
/// ```swift
/// func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
///     windowLifecycleController.handleReopen()
/// }
///
/// func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
///     windowLifecycleController.shouldOpenUntitledDocument()
/// }
/// ```
///
/// The controller brings a *primary* window back where there is one: a window the Dock icon stands
/// for, on screen, in the Dock, or ordered out while its document is open. Where there is none it asks
/// its ``delegate`` what to show. A window it showed itself counts as primary.
///
/// In an app with the SwiftUI life cycle only ``handleReopen()`` is of use: SwiftUI answers
/// `applicationShouldOpenUntitledFile(_:)` by itself and does not pass it to the app's delegate.
@MainActor
public final class WindowLifecycleController: NSObject {
    /// Why the controller asks for something to show.
    public enum PresentationReason: Hashable, Sendable {
        /// The user launched the app, and no document was opened with it or restored.
        ///
        /// AppKit does not ask when the app is launched at login, so neither does the controller.
        case launch
        /// The user opened the running app again: from the Finder, Spotlight, the Dock or `open`.
        case reopen
    }

    /// What to show.
    @MainActor
    public struct Presentation {
        enum Kind {
            case window(NSWindowController)
            case untitledDocument
            case custom(@MainActor () -> Void)
            case later
            case nothing
        }

        let kind: Kind

        /// Shows the window of `windowController`, which the controller keeps until it shows another.
        public static func window(_ windowController: NSWindowController) -> Presentation {
            Presentation(kind: .window(windowController))
        }

        /// Opens an untitled document.
        public static var untitledDocument: Presentation { Presentation(kind: .untitledDocument) }

        /// Runs `present`, for a window the app shows some other way. The app is active by then.
        public static func custom(_ present: @escaping @MainActor () -> Void) -> Presentation {
            Presentation(kind: .custom(present))
        }

        /// Shows nothing for now: the controller asks again from
        /// ``WindowLifecycleController/resumePendingPresentation()``.
        ///
        /// For an app that has not read its settings yet, or has something else to show first.
        public static var later: Presentation { Presentation(kind: .later) }

        /// Shows nothing.
        public static var nothing: Presentation { Presentation(kind: .nothing) }
    }

    @MainActor
    public protocol Delegate: AnyObject {
        /// Asks what to show, now that there is no primary window to bring back.
        func windowLifecycleController(
            _ controller: WindowLifecycleController,
            presentationFor reason: PresentationReason
        ) -> Presentation

        /// Asks whether `window` is primary, one the Dock icon stands for.
        ///
        /// By default a document's window is. In an app that declares no document types in its
        /// `Info.plist`, so is every window with a title bar that is not a panel.
        func windowLifecycleController(
            _ controller: WindowLifecycleController,
            isPrimaryWindow window: NSWindow
        ) -> Bool
    }

    /// Without a delegate the controller leaves everything to AppKit.
    public weak var delegate: (any Delegate)?

    private let environment: Environment
    /// Kept here because nobody else may: a delegate can make the window controller it returns on the spot.
    private var presentedWindowController: NSWindowController?
    private weak var presentedWindow: NSWindow?
    private var pendingReason: PresentationReason?

    public convenience init(delegate: (any Delegate)? = nil) {
        self.init(delegate: delegate, environment: .application)
    }

    init(delegate: (any Delegate)?, environment: Environment) {
        self.delegate = delegate
        self.environment = environment
        super.init()
    }

    // MARK: - Requests from AppKit

    /// Brings a primary window back, or shows what the delegate says.
    ///
    /// Call it from `applicationShouldHandleReopen(_:hasVisibleWindows:)` and return its result.
    /// `hasVisibleWindows` is of no use here: it is true for any window, a settings window beside a
    /// closed document included.
    ///
    /// - Returns: Whether AppKit is to go on with what it does by default.
    public func handleReopen() -> Bool {
        guard delegate != nil else { return true }

        let windows = environment.windows()
        let decision = WindowLifecycleDecision.forReopening(
            isApplicationHidden: environment.isApplicationHidden(),
            windows: windows.map(state(of:))
        )
        switch decision {
        case .leaveToAppKit:
            return true
        case .deminiaturize(let windowIndex):
            environment.activate()
            windows[windowIndex].deminiaturize(nil)
        case .orderFront(let windowIndex):
            environment.activate()
            windows[windowIndex].makeKeyAndOrderFront(nil)
        case .askDelegate:
            askDelegate(for: .reopen)
        }
        // AppKit does nothing more after `false`, not even activate the app.
        return false
    }

    /// Shows what the delegate says instead of the untitled document AppKit is about to open.
    ///
    /// Call it from `applicationShouldOpenUntitledFile(_:)` and return its result. AppKit sends that
    /// to every app, whether it has documents or not.
    ///
    /// - Returns: Whether AppKit is to open an untitled document.
    public func shouldOpenUntitledDocument() -> Bool {
        guard let delegate else { return true }

        // AppKit also asks when a hidden app without a window is opened again.
        let reason: PresentationReason = WindowLifecycleDecision.isReopening(environment.currentAppleEvent()) ? .reopen : .launch
        let presentation = delegate.windowLifecycleController(self, presentationFor: reason)
        if case .untitledDocument = presentation.kind {
            pendingReason = nil
            return true
        }
        present(presentation, for: reason)
        return false
    }

    /// Asks the delegate again about the request it answered with ``Presentation/later``.
    ///
    /// Does nothing when there is no such request, or when a primary window came up in the meantime.
    public func resumePendingPresentation() {
        guard let reason = pendingReason else { return }
        pendingReason = nil
        guard !hasOpenPrimaryWindow else { return }
        askDelegate(for: reason)
    }

    // MARK: - Showing

    private func askDelegate(for reason: PresentationReason) {
        guard let delegate else { return }
        present(delegate.windowLifecycleController(self, presentationFor: reason), for: reason)
    }

    private func present(_ presentation: Presentation, for reason: PresentationReason) {
        pendingReason = nil
        switch presentation.kind {
        case .window(let windowController):
            presentedWindowController = windowController
            environment.activate()
            windowController.showWindow(nil)
            presentedWindow = windowController.window
        case .untitledDocument:
            environment.activate()
            environment.openUntitledDocument()
        case .custom(let present):
            environment.activate()
            present()
        case .later:
            pendingReason = reason
        case .nothing:
            break
        }
    }

    // MARK: - Windows

    private var hasOpenPrimaryWindow: Bool {
        environment.windows().lazy.map(state(of:)).contains { $0.isPrimary && $0.isOpen }
    }

    private func state(of window: NSWindow) -> WindowLifecycleDecision.WindowState {
        WindowLifecycleDecision.WindowState(
            isPrimary: isPrimaryWindow(window),
            isDocumentWindow: window.windowController?.document != nil,
            isVisible: window.isVisible,
            isMiniaturized: window.isMiniaturized
        )
    }

    private func isPrimaryWindow(_ window: NSWindow) -> Bool {
        if window === presentedWindow { return true }
        return delegate?.windowLifecycleController(self, isPrimaryWindow: window) ?? isPrimaryWindowByDefault(window)
    }

    fileprivate func isPrimaryWindowByDefault(_ window: NSWindow) -> Bool {
        if window.windowController?.document != nil { return true }
        guard !environment.declaresDocumentTypes else { return false }
        return !(window is NSPanel) && window.styleMask.contains(.titled)
    }
}

extension WindowLifecycleController.Delegate {
    public func windowLifecycleController(
        _ controller: WindowLifecycleController,
        isPrimaryWindow window: NSWindow
    ) -> Bool {
        controller.isPrimaryWindowByDefault(window)
    }
}

extension WindowLifecycleController {
    /// The app as the controller sees and changes it, which a test replaces.
    @MainActor
    struct Environment {
        var windows: () -> [NSWindow]
        var isApplicationHidden: () -> Bool
        var currentAppleEvent: () -> NSAppleEventDescriptor?
        var declaresDocumentTypes: Bool
        var activate: () -> Void
        var openUntitledDocument: () -> Void

        static var application: Environment {
            Environment(
                windows: { NSApplication.shared.windows },
                isApplicationHidden: { NSApplication.shared.isHidden },
                currentAppleEvent: { NSAppleEventManager.shared().currentAppleEvent },
                declaresDocumentTypes: Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") != nil,
                activate: { NSApplication.shared.activate() },
                openUntitledDocument: {
                    do {
                        try NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
                    } catch let error as CocoaError where error.code == .userCancelled {
                        // The user changed their mind, or something else took over showing a window.
                    } catch {
                        NSDocumentController.shared.presentError(error)
                    }
                }
            )
        }
    }
}

#endif
