#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// Decides what an app shows when it has no window: when the user opens it again, when it launches,
/// and when its last document closes.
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
        /// The window of the last open document closed. What is shown then does not activate the app.
        ///
        /// Answer ``Presentation/nothing`` in an app that terminates after its last window closed.
        case lastDocumentClosed
    }

    /// What to show.
    @MainActor
    public struct Presentation {
        enum Kind {
            case window(NSWindowController, closesForAnotherWindow: Bool)
            case untitledDocument
            case custom(@MainActor () -> Void)
            case later
            case nothing
        }

        let kind: Kind

        /// Shows the window of `windowController`, which the controller keeps until it shows another.
        public static func window(_ windowController: NSWindowController) -> Presentation {
            Presentation(kind: .window(windowController, closesForAnotherWindow: false))
        }

        /// Shows the window of `windowController`, and closes it once another primary window becomes
        /// the main one.
        ///
        /// Not as soon as a document is added: its window is not on screen yet then, and closing the
        /// only window terminates an app that is set to do so after its last one closed.
        public static func welcomeWindow(_ windowController: NSWindowController) -> Presentation {
            Presentation(kind: .window(windowController, closesForAnotherWindow: true))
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

    /// Whether the app has a Dock icon and a menu bar only while it has a primary window, on screen or
    /// in the Dock. `false` by default, which leaves the activation policy alone.
    ///
    /// For a menu bar app. Set `LSUIElement` in its `Info.plist` too, or the Dock icon shows for a
    /// moment at every launch.
    ///
    /// Nothing changes while the app is hidden, nor when one primary window closes and another opens in
    /// the same turn of the run loop.
    public var automaticallyUpdatesActivationPolicy = false {
        didSet { updateActivationPolicy() }
    }

    private let environment: Environment
    /// Kept here because nobody else may: a delegate can make the window controller it returns on the spot.
    private var presentedWindowController: NSWindowController?
    private weak var presentedWindow: NSWindow?
    private var closesPresentedWindowForAnother = false
    private var pendingReason: PresentationReason?
    /// Whether a document had a window when the windows were last looked at.
    private var hadDocumentWindow = false
    private var isTerminating = false

    public convenience init(delegate: (any Delegate)? = nil) {
        self.init(delegate: delegate, environment: .application)
    }

    init(delegate: (any Delegate)?, environment: Environment) {
        self.delegate = delegate
        self.environment = environment
        super.init()

        let notificationCenter = environment.notificationCenter
        notificationCenter.addObserver(self, selector: #selector(windowDidBecomeMain(_:)), name: NSWindow.didBecomeMainNotification, object: nil)
        // The first notice of a window that shows without becoming main, and the only one of a window
        // that is ordered out.
        notificationCenter.addObserver(self, selector: #selector(windowDidChangeOcclusionState(_:)), name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        notificationCenter.addObserver(self, selector: #selector(windowWillClose(_:)), name: NSWindow.willCloseNotification, object: nil)
        notificationCenter.addObserver(self, selector: #selector(applicationWillTerminate(_:)), name: NSApplication.willTerminateNotification, object: nil)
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
            activate(for: .reopen)
            windows[windowIndex].deminiaturize(nil)
        case .orderFront(let windowIndex):
            activate(for: .reopen)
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
        case .window(let windowController, let closesForAnotherWindow):
            // Before it shows: it becomes main right then, and must not be taken for another window.
            presentedWindowController = windowController
            presentedWindow = windowController.window
            closesPresentedWindowForAnother = closesForAnotherWindow
            activate(for: reason)
            windowController.showWindow(nil)
        case .untitledDocument:
            activate(for: reason)
            environment.openUntitledDocument()
        case .custom(let present):
            activate(for: reason)
            present()
        case .later:
            pendingReason = reason
        case .nothing:
            break
        }
    }

    private func activate(for reason: PresentationReason) {
        // A document can close while the user is in another app, which is no reason to take them out of it.
        guard reason != .lastDocumentClosed else { return }
        // First, because a window of an app without a Dock icon opens behind the ones of the active app.
        addDockIcon()
        environment.activate()
    }

    // MARK: - The Dock icon

    private func updateActivationPolicy() {
        guard automaticallyUpdatesActivationPolicy, !environment.isApplicationHidden() else { return }
        if hasOpenPrimaryWindow {
            guard environment.activationPolicy() != .regular else { return }
            addDockIcon()
            environment.activate()
        } else {
            // Another window may be about to open, and the icon would go and come back.
            environment.performLater { [weak self] in
                self?.removeDockIconWithoutPrimaryWindow()
            }
        }
    }

    private func addDockIcon() {
        guard automaticallyUpdatesActivationPolicy, environment.activationPolicy() != .regular else { return }
        environment.setActivationPolicy(.regular)
    }

    private func removeDockIconWithoutPrimaryWindow() {
        guard automaticallyUpdatesActivationPolicy,
              !environment.isApplicationHidden(),
              !hasOpenPrimaryWindow,
              environment.activationPolicy() == .regular
        else { return }
        environment.setActivationPolicy(.accessory)
    }

    // MARK: - Following the windows

    @objc private func windowDidBecomeMain(_ notification: Notification) {
        noteDocumentWindows()
        updateActivationPolicy()

        guard closesPresentedWindowForAnother,
              let window = notification.object as? NSWindow,
              window !== presentedWindow,
              isPrimaryWindow(window)
        else { return }
        closesPresentedWindowForAnother = false
        presentedWindowController?.close()
    }

    @objc private func windowDidChangeOcclusionState(_ notification: Notification) {
        noteDocumentWindows()
        updateActivationPolicy()
    }

    private func noteDocumentWindows() {
        hadDocumentWindow = hadDocumentWindow || hasDocumentWindow
    }

    @objc private func windowWillClose(_ notification: Notification) {
        // The window is still visible, and still belongs to its document or no longer does: AppKit
        // takes them apart in an order of its own. After this turn of the run loop it is settled.
        environment.performLater { [weak self] in
            guard let self else { return }
            askAfterLastDocumentClosed()
            removeDockIconWithoutPrimaryWindow()
        }
    }

    private func askAfterLastDocumentClosed() {
        guard hadDocumentWindow, !hasDocumentWindow, !isTerminating else { return }
        hadDocumentWindow = false
        askDelegate(for: .lastDocumentClosed)
    }

    @objc private func applicationWillTerminate(_ notification: Notification) {
        isTerminating = true
    }

    // MARK: - Windows

    private var hasDocumentWindow: Bool {
        environment.windows().contains { $0.windowController?.document != nil }
    }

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
        var activationPolicy: () -> NSApplication.ActivationPolicy
        var setActivationPolicy: (NSApplication.ActivationPolicy) -> Void
        var openUntitledDocument: () -> Void
        /// Runs a block after the current turn of the run loop.
        var performLater: (@escaping @MainActor () -> Void) -> Void
        var notificationCenter: NotificationCenter

        static var application: Environment {
            Environment(
                windows: { NSApplication.shared.windows },
                isApplicationHidden: { NSApplication.shared.isHidden },
                currentAppleEvent: { NSAppleEventManager.shared().currentAppleEvent },
                declaresDocumentTypes: Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") != nil,
                activate: { NSApplication.shared.activate() },
                activationPolicy: { NSApplication.shared.activationPolicy() },
                setActivationPolicy: { NSApplication.shared.setActivationPolicy($0) },
                openUntitledDocument: {
                    do {
                        try NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
                    } catch let error as CocoaError where error.code == .userCancelled {
                        // The user changed their mind, or something else took over showing a window.
                    } catch {
                        NSDocumentController.shared.presentError(error)
                    }
                },
                performLater: { block in DispatchQueue.main.async { block() } },
                notificationCenter: .default
            )
        }
    }
}

#endif
