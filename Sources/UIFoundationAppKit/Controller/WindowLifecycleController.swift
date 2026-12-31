#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// Decides what an app shows when it has no window: when the user opens it again, when it launches,
/// and when its last document closes.
///
/// Without it, a menu bar app whose window is closed cannot be reached once its status item is
/// hidden, since opening the app again does nothing. Make one controller along with the app delegate,
/// not lazily, since it follows the windows from then on, and forward two methods to it:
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
/// In an app with the SwiftUI life cycle ``shouldOpenUntitledDocument()`` is of no use: SwiftUI answers
/// `applicationShouldOpenUntitledFile(_:)` by itself and does not pass it to the app's delegate.
@MainActor
public final class WindowLifecycleController: NSObject {
    /// Why the controller asks for something to show.
    public enum PresentationReason: Hashable, Sendable {
        /// The user launched the app, and no document was opened with it or restored.
        ///
        /// AppKit does not ask when it launches the app to open a file, not even if the file cannot be opened:
        /// call ``WindowLifecycleController/presentIfNeeded()`` then.
        ///
        /// The first primary window from then on comes to the front in a menu bar app too, which the
        /// system leaves behind the active app. It does so even when the app was opened in the background
        /// (`open -g`): nothing tells that app so.
        ///
        /// AppKit does not ask when the app is launched at login, so neither does the controller.
        case launch
        /// The user opened the running app again: from the Finder, Spotlight, the Dock or `open`.
        ///
        /// Also when they opened something with it that showed no window, and the app called
        /// ``WindowLifecycleController/presentIfNeeded()``.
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

        /// Shows the window of `windowController`, which is kept for as long as the window is open.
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

        /// Runs `present`, for a window the app shows some other way.
        ///
        /// The app has asked to be active by then, except after the last document closed: see
        /// ``PresentationReason/lastDocumentClosed``. As a menu bar app is launched, it becomes active
        /// only once the window shows.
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
    /// The controller of the window shown here, kept while the window is open because nobody else may
    /// keep it: a delegate can make the window controller it returns on the spot.
    ///
    /// One is enough: nothing is shown while a primary window is open, and this one is primary.
    private var presentedWindowController: NSWindowController?
    /// Whether that window closes once another primary one becomes main.
    private var closesPresentedWindowForAnother = false
    private var pendingReason: PresentationReason?
    /// Whether the pending request was resumed while the app was hidden.
    private var resumesWhenUnhidden = false
    /// Whether nothing has come of the launch so far: the user launched the app, the delegate has not said
    /// what to show for that, no primary window has shown, and the app was not opened again either.
    private var isLaunchUnsettled = true
    /// Whether the app is to show something if it turns out to have no window.
    private var needsPresentation = false
    /// Whether the app has been in front since it was launched. The moment does not count for which the system
    /// had one there that then gave its Dock icon up.
    private var hasBeenInFront = false
    /// Whether the user launched the app, it has no Dock icon of its own, and it has not been in front
    /// since: the system does not bring such an app forward, so it does so itself.
    private var isComingForward = false
    /// Whether the app was in front as it got its Dock icon, when the menu bar stays that of the app before.
    private var mayLackMenuBar = false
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
        notificationCenter.addObserver(self, selector: #selector(applicationDidFinishLaunching(_:)), name: NSApplication.didFinishLaunchingNotification, object: nil)
        notificationCenter.addObserver(self, selector: #selector(applicationDidBecomeActive(_:)), name: NSApplication.didBecomeActiveNotification, object: nil)
        notificationCenter.addObserver(self, selector: #selector(applicationDidUnhide(_:)), name: NSApplication.didUnhideNotification, object: nil)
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
        isLaunchUnsettled = false

        switch bringPrimaryWindowBack(for: .reopen, isApplicationHidden: environment.isApplicationHidden()) {
        case .leaveToAppKit:
            return true
        case .deminiaturize, .orderFront:
            break
        case .askDelegate:
            askDelegate(for: .reopen)
        }
        // AppKit does nothing more after `false`, not even activate the app.
        return false
    }

    /// Does what can be done without the delegate, and returns what was decided.
    private func bringPrimaryWindowBack(for reason: PresentationReason, isApplicationHidden: Bool) -> WindowLifecycleDecision {
        let windows = environment.windows()
        let decision = WindowLifecycleDecision.forReopening(
            isApplicationHidden: isApplicationHidden,
            windows: windows.map(state(of:))
        )
        switch decision {
        case .deminiaturize(let windowIndex):
            activate(for: reason)
            windows[windowIndex].deminiaturize(nil)
        case .orderFront(let windowIndex):
            activate(for: reason)
            windows[windowIndex].makeKeyAndOrderFront(nil)
        case .leaveToAppKit, .askDelegate:
            break
        }
        return decision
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
        if reason == .launch {
            // An app may also give its Dock icon up by itself before it finishes launching. The system has
            // brought that one to the front, and taken it back as the icon went, but the app does not know
            // yet: it still counts as active.
            isComingForward = environment.launchesWithoutDockIcon
                ? !environment.isApplicationActive()
                : environment.activationPolicy() != .regular
        }

        // AppKit asks when it finds no window, but it counts neither a panel nor one that was ordered out.
        // It has unhidden the app by now, and activated it unless the app is coming forward by itself.
        switch bringPrimaryWindowBack(for: reason, isApplicationHidden: false) {
        case .askDelegate:
            break
        case .leaveToAppKit:
            comeForwardWithWindow()
            return false
        case .deminiaturize, .orderFront:
            return false
        }

        let presentation = delegate.windowLifecycleController(self, presentationFor: reason)
        if case .untitledDocument = presentation.kind {
            clearPendingRequest()
            noteAnswer(presentation, for: reason)
            if isComingForward {
                activate(for: reason)
            }
            return true
        }
        present(presentation, for: reason)
        return false
    }

    /// Asks the delegate again about the request it answered with ``Presentation/later``.
    ///
    /// Does nothing when there is no such request, or when a primary window is open by now. In a hidden
    /// app, where an open window cannot be told from a closed one, it waits until the app is unhidden.
    public func resumePendingPresentation() {
        guard let reason = pendingReason else { return }
        guard !environment.isApplicationHidden() else {
            resumesWhenUnhidden = true
            return
        }
        clearPendingRequest()
        guard !hasOpenPrimaryWindow else { return }
        askDelegate(for: reason)
    }

    /// Brings a primary window back, or shows what the delegate says, if none is open on screen or in the Dock.
    ///
    /// For an app that was opened with something that came to nothing. AppKit asks for no window when it
    /// launches an app to open a file, and does not come back to it when the file cannot be opened: once the
    /// user has dismissed the alert, the app is left without a window. An app with documents hears of that in
    /// its document controller, the first one it makes, at the latest as it will finish launching:
    ///
    /// ```swift
    /// final class DocumentController: NSDocumentController {
    ///     var didPresentError: @MainActor () -> Void = {}
    ///
    ///     override func presentError(_ error: any Error) -> Bool {
    ///         let hasRecovered = super.presentError(error)
    ///         didPresentError()   // calls presentIfNeeded()
    ///         return hasRecovered
    ///     }
    /// }
    /// ```
    ///
    /// One that opens files or URLs by itself calls it once it is through with all of them. Not before: the
    /// window of a document that is still being read is not open yet, and what is shown here would come up
    /// only to make way for it. Not for what the delegate's own answer opens later on either, which would be asked
    /// for again: keep such a document from the call in the example above. And not at every launch, where it would
    /// show a window at login too.
    ///
    /// Nothing happens right away: the controller looks for a window after the current turn of the run loop,
    /// when an alert that is up has been dismissed, or a hidden app is unhidden. Calls until then count as one.
    ///
    /// The reason is ``PresentationReason/launch`` if the user launched the app and nothing has come of it so
    /// far, else ``PresentationReason/reopen``.
    public func presentIfNeeded() {
        guard !needsPresentation else { return }
        needsPresentation = true
        environment.performLater { [weak self] in
            self?.presentIfStillNeeded()
        }
    }

    private func presentIfStillNeeded() {
        // Hiding the app takes its windows off the screen, so it waits until they are back.
        guard needsPresentation, !environment.isApplicationHidden() else { return }
        needsPresentation = false
        guard delegate != nil, !isTerminating, !hasOpenPrimaryWindow else { return }

        let reason: PresentationReason = isLaunchUnsettled ? .launch : .reopen
        // The system leaves the app behind as it is launched, but after that the front is the user's to give.
        if isLaunchUnsettled, !hasBeenInFront,
           environment.launchesWithoutDockIcon || environment.activationPolicy() != .regular {
            isComingForward = true
        }
        if case .askDelegate = bringPrimaryWindowBack(for: reason, isApplicationHidden: false) {
            // A document that closed meanwhile is answered for as well.
            hadDocumentWindow = false
            askDelegate(for: reason)
        }
    }

    private func clearPendingRequest() {
        pendingReason = nil
        resumesWhenUnhidden = false
    }

    // MARK: - Showing

    private func askDelegate(for reason: PresentationReason) {
        guard let delegate else { return }
        present(delegate.windowLifecycleController(self, presentationFor: reason), for: reason)
    }

    private func present(_ presentation: Presentation, for reason: PresentationReason) {
        clearPendingRequest()
        noteAnswer(presentation, for: reason)
        switch presentation.kind {
        case .window(let windowController, let closesForAnotherWindow):
            // Before it shows: it becomes main right then, and must not be taken for another window.
            presentedWindowController = windowController
            closesPresentedWindowForAnother = closesForAnotherWindow
            activate(for: reason)
            windowController.showWindow(nil)
        case .untitledDocument:
            activate(for: reason)
            ignoringRequests(during: environment.openUntitledDocument)
        case .custom(let present):
            activate(for: reason)
            ignoringRequests(during: present)
        case .later:
            pendingReason = reason
        case .nothing:
            // What the app shows after this, it does not show because it was launched.
            isComingForward = false
        }
    }

    /// Does what the delegate answered. The app may say that this could not be opened, but asked again, it would only
    /// fail again. What was asked for before is still to be done.
    private func ignoringRequests(during present: @MainActor () -> Void) {
        let neededPresentation = needsPresentation
        present()
        needsPresentation = neededPresentation
    }

    private func noteAnswer(_ presentation: Presentation, for reason: PresentationReason) {
        let putsLaunchOff = if case .later = presentation.kind { reason == .launch } else { false }
        isLaunchUnsettled = isLaunchUnsettled && putsLaunchOff
        // The app asked for something to show when the user had just opened something with it. That a
        // document closed is another matter, often answered with nothing.
        if reason != .lastDocumentClosed {
            needsPresentation = false
        }
    }

    private func releasePresentedWindowIfClosed() {
        guard !environment.isApplicationHidden(),
              let window = presentedWindowController?.window,
              !window.isVisible, !window.isMiniaturized
        else { return }
        presentedWindowController = nil
        closesPresentedWindowForAnother = false
    }

    private func activate(for reason: PresentationReason) {
        // Before the window shows: one of an app without a Dock icon opens behind those of the active app.
        addDockIcon()
        // A document can close while the user is in another app, which is no reason to take them out of it.
        guard reason != .lastDocumentClosed else { return }
        // The system refuses an app that asks for itself while another is in front, unless the user just
        // did something in it. Being launched does not count, however late it asks, so an app that is
        // coming forward has to insist. Any other is left to the system, which has brought it forward
        // already, or knows that it was opened in the background.
        environment.activate(isComingForward)
    }

    /// Asks once more now that there is a window: without one the request was only noted, and is lost
    /// if the user typed or clicked before the window showed.
    private func comeForwardWithWindow() {
        guard isComingForward, !environment.isApplicationHidden(), hasOpenPrimaryWindow else { return }
        isComingForward = false
        environment.activate(true)
    }

    /// Takes the menu bar for an app that was in front before it had a Dock icon.
    ///
    /// The system settles whose menu bar shows as an app comes to the front, and passes over one without a
    /// Dock icon. The icon that comes after that changes nothing, and neither does asking to be active: the
    /// app is in front already. So the front has to change hands once, and not before a window is on the
    /// screen, without which the app would not get it back.
    private func takeMenuBarWithWindow() {
        guard mayLackMenuBar, hasVisiblePrimaryWindow else { return }
        environment.performLater { [weak self] in
            // Until there is such a window the menu bar is still to be taken.
            guard let self, mayLackMenuBar, !environment.isApplicationHidden(), hasVisiblePrimaryWindow else { return }
            mayLackMenuBar = false
            guard environment.isFrontmostApplication(), !environment.ownsMenuBar() else { return }
            environment.takeMenuBar()
        }
    }

    // MARK: - The Dock icon

    private func updateActivationPolicy() {
        guard automaticallyUpdatesActivationPolicy, !environment.isApplicationHidden() else { return }
        if hasOpenPrimaryWindow {
            if environment.activationPolicy() != .regular {
                addDockIcon()
                environment.activate(isComingForward)
            }
            takeMenuBarWithWindow()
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
        mayLackMenuBar = environment.isFrontmostApplication()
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
        noteWindows()
        updateActivationPolicy()
        comeForwardWithWindow()

        guard closesPresentedWindowForAnother,
              let presentedWindowController,
              let window = notification.object as? NSWindow,
              window !== presentedWindowController.window,
              isPrimaryWindow(window)
        else { return }
        closesPresentedWindowForAnother = false
        presentedWindowController.close()
    }

    @objc private func windowDidChangeOcclusionState(_ notification: Notification) {
        noteWindows()
        updateActivationPolicy()
        comeForwardWithWindow()
    }

    @objc private func applicationDidFinishLaunching(_ notification: Notification) {
        // AppKit does not ask then, and what the app shows later is not for the launch.
        if WindowLifecycleDecision.isLaunchingAtLogin(environment.currentAppleEvent()) {
            isLaunchUnsettled = false
        }
    }

    @objc private func applicationDidBecomeActive(_ notification: Notification) {
        // An app that gave its Dock icon up as it was launching hears only now of the moment the system had it
        // in front. By now another one is.
        guard environment.isFrontmostApplication() else { return }
        hasBeenInFront = true
        isComingForward = false
    }

    private func noteWindows() {
        hadDocumentWindow = hadDocumentWindow || hasDocumentWindow
        isLaunchUnsettled = isLaunchUnsettled && !hasOpenPrimaryWindow
    }

    @objc private func windowWillClose(_ notification: Notification) {
        noteWindows()
        // The window is still visible, and still belongs to its document or no longer does: AppKit
        // takes them apart in an order of its own. After this turn of the run loop it is settled.
        environment.performLater { [weak self] in
            guard let self else { return }
            releasePresentedWindowIfClosed()
            askAfterLastDocumentClosed()
            // Takes the icon away a turn later still: what the delegate just answered may show by then.
            updateActivationPolicy()
        }
    }

    private func askAfterLastDocumentClosed() {
        guard hadDocumentWindow, !hasDocumentWindow, !isTerminating, !environment.isApplicationHidden() else { return }
        hadDocumentWindow = false
        guard !hasOpenPrimaryWindow else { return }
        askDelegate(for: .lastDocumentClosed)
    }

    @objc private func applicationDidUnhide(_ notification: Notification) {
        // What was put off because the app was hidden, once its windows are back.
        environment.performLater { [weak self] in
            guard let self else { return }
            releasePresentedWindowIfClosed()
            presentIfStillNeeded()
            if resumesWhenUnhidden {
                resumePendingPresentation()
            }
            askAfterLastDocumentClosed()
            updateActivationPolicy()
        }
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

    private var hasVisiblePrimaryWindow: Bool {
        environment.windows().lazy.map(state(of:)).contains { $0.isPrimary && $0.isVisible }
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
        if let presentedWindowController, presentedWindowController.window === window { return true }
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
        var isApplicationActive: () -> Bool
        var currentAppleEvent: () -> NSAppleEventDescriptor?
        var declaresDocumentTypes: Bool
        /// Whether the app's `Info.plist` has it launched without a Dock icon, whatever it does after that.
        var launchesWithoutDockIcon: Bool
        /// Asks the system to bring the app to the front. It refuses more often with `false`, but may
        /// refuse either: for one, an app of which no window is on screen yet.
        var activate: (_ ignoringOtherApps: Bool) -> Void
        /// Whether the system has the app in front, which it may before the app hears of it.
        var isFrontmostApplication: () -> Bool
        /// Whether the menu bar on the screen is the app's.
        var ownsMenuBar: () -> Bool
        /// Has the front of the screen change hands and come back, the only thing that settles whose menu
        /// bar shows. Needs a window on the screen, or the app does not get the front back.
        var takeMenuBar: () -> Void
        var activationPolicy: () -> NSApplication.ActivationPolicy
        var setActivationPolicy: (NSApplication.ActivationPolicy) -> Void
        var openUntitledDocument: () -> Void
        /// Runs a block after the current turn of the run loop, in the default mode only.
        ///
        /// An app that closes its documents in `applicationShouldTerminate(_:)` and answers
        /// `.terminateLater` is waited for in the modal panel mode. A block that ran there would take the
        /// documents for ones the user closed, and ask what to show in an app that is quitting.
        var performLater: (@escaping @MainActor () -> Void) -> Void
        var notificationCenter: NotificationCenter

        static var application: Environment {
            Environment(
                windows: { NSApplication.shared.windows },
                isApplicationHidden: { NSApplication.shared.isHidden },
                isApplicationActive: { NSApplication.shared.isActive },
                currentAppleEvent: { NSAppleEventManager.shared().currentAppleEvent },
                declaresDocumentTypes: Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") != nil,
                launchesWithoutDockIcon: ["LSUIElement", "LSBackgroundOnly"].contains { key in
                    // A Boolean, or a string such as "1" in an older file.
                    switch Bundle.main.object(forInfoDictionaryKey: key) {
                    case let number as NSNumber: number.boolValue
                    case let string as NSString: string.boolValue
                    default: false
                    }
                },
                activate: { ignoringOtherApps in
                    if ignoringOtherApps {
                        NSApplication.shared.activate(ignoringOtherApps: true)
                    } else {
                        NSApplication.shared.activate()
                    }
                },
                isFrontmostApplication: { NSWorkspace.shared.frontmostApplication == .current },
                ownsMenuBar: { NSWorkspace.shared.menuBarOwningApplication == .current },
                takeMenuBar: {
                    // The Dock has no window that would come along, and never shows a menu bar.
                    NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.activate(options: [])
                    NSApplication.shared.activate(ignoringOtherApps: true)
                },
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
                performLater: { block in
                    RunLoop.main.perform(inModes: [.default]) {
                        MainActor.assumeIsolated(block)
                    }
                },
                notificationCenter: .default
            )
        }
    }
}

#endif
