import AppKit
import UIFoundation

/// The example app as another kind of app, to see `WindowLifecycleController` at work: opening an app
/// again, a launch at login and the Dock icon only happen to a real one.
///
/// - `-windowLifecycle menuBar`: a menu bar app with a settings window. With `-closeWindowAfter
///   <seconds>` the window closes by itself, and with `-hidesStatusItem YES` the status item is
///   hidden, which leaves opening the app again as the only way back. With `-showWindowAfter <seconds>`
///   the window shows that long after it was asked for, and with `-staysOutOfDock YES` the app never
///   has a Dock icon.
/// - `-windowLifecycle document`: an app with a welcome window. With `-openDocumentAfter <seconds>` and
///   `-closeDocumentAfter <seconds>` a document opens and closes by itself. With `-quitAfter <seconds>`
///   the app quits, and takes a second to agree to it.
///
/// With `-answersAfter <seconds>` either puts the launch off, and shows its window that much later.
///
/// Opened with a file, which neither can read, it shows its window once the alert is dismissed, which
/// `-dismissAlertAfter <seconds>` does.
///
/// `open` hands arguments only to an app that is not running yet, so quit it before another mode.
/// What happens is listed, in order, under `WindowLifecycleEvents` in the app's defaults.
@MainActor
final class WindowLifecycleExample: NSObject {
    enum Mode: String {
        case menuBar
        case document
    }

    /// The mode the launch arguments ask for; `nil` when the app runs as the demo browser.
    static var requestedMode: Mode? {
        UserDefaults.standard.string(forKey: "windowLifecycle").flatMap(Mode.init(rawValue:))
    }

    private(set) lazy var controller = WindowLifecycleController(delegate: self)

    private let mode: Mode
    private lazy var settingsWindowController = makeWindowController(title: "Settings")
    private lazy var welcomeWindowController = makeWindowController(title: "Welcome")
    private var statusItem: NSStatusItem?
    private var documentController: WindowLifecycleDocumentController?
    private var hasPutLaunchOff = false

    init(mode: Mode) {
        self.mode = mode
        super.init()
        UserDefaults.standard.set([String](), forKey: Self.eventsKey)
        controller.automaticallyUpdatesActivationPolicy = mode == .menuBar && !UserDefaults.standard.bool(forKey: "staysOutOfDock")
        // The first one made is the shared one.
        documentController = WindowLifecycleDocumentController { [weak self] in
            self?.record("error dismissed")
            self?.controller.presentIfNeeded()
        }
    }

    /// Call it when the app has finished launching.
    func start() {
        record("started")
        switch mode {
        case .menuBar:
            let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            statusItem.button?.image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: "Window Lifecycle")
            statusItem.isVisible = !UserDefaults.standard.bool(forKey: "hidesStatusItem")
            self.statusItem = statusItem

            perform(afterSecondsUnder: "closeWindowAfter") { [weak self] in
                self?.settingsWindowController.close()
            }
        case .document:
            let document = WindowLifecycleDocument()
            perform(afterSecondsUnder: "openDocumentAfter") { [weak self] in
                guard let self else { return }
                NSDocumentController.shared.addDocument(document)
                document.addWindowController(makeWindowController(title: "Document"))
                document.showWindows()
            }
            perform(afterSecondsUnder: "closeDocumentAfter") {
                document.close()
            }
        }
        perform(afterSecondsUnder: "quitAfter") {
            NSApplication.shared.terminate(nil)
        }
    }

    /// Closes the documents and puts the end off for a second, as an app does that has something to
    /// finish. The last document that closes this way is none to ask about.
    func shouldTerminate(_ application: NSApplication) -> NSApplication.TerminateReply {
        record("terminating")
        NSDocumentController.shared.documents.forEach { $0.close() }
        Task {
            try? await Task.sleep(for: .seconds(1))
            application.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // MARK: Windows

    private func makeWindowController(title: String) -> NSWindowController {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 160),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: true
        )
        window.title = title
        window.isReleasedWhenClosed = false
        // A state to restore, left by an app that was killed, keeps AppKit from asking a menu bar app
        // what to open at its next launch.
        window.isRestorable = false
        let label = NSTextField(labelWithString: "The \(title) window")
        label.translatesAutoresizingMaskIntoConstraints = false
        if let contentView = window.contentView {
            contentView.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
                label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            ])
        }
        window.center()
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidBecomeMain(_:)), name: NSWindow.didBecomeMainNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose(_:)), name: NSWindow.willCloseNotification, object: window)
        return NSWindowController(window: window)
    }

    @objc private func windowDidBecomeMain(_ notification: Notification) {
        record("\(windowTitle(in: notification)) main")
    }

    @objc private func windowWillClose(_ notification: Notification) {
        record("\(windowTitle(in: notification)) closed")
    }

    private func windowTitle(in notification: Notification) -> String {
        (notification.object as? NSWindow)?.title ?? ""
    }

    // MARK: Events

    private static let eventsKey = "WindowLifecycleEvents"

    private func record(_ event: String) {
        let events = UserDefaults.standard.stringArray(forKey: Self.eventsKey) ?? []
        UserDefaults.standard.set(events + [event], forKey: Self.eventsKey)
    }

    /// From a timer, as a click comes from the run loop, and not from a task: `terminate(_:)` called in a
    /// job of the main queue keeps that queue, and with it the app's reply, waiting for itself.
    private func perform(afterSecondsUnder defaultsKey: String, _ action: @escaping @MainActor () -> Void) {
        let seconds = UserDefaults.standard.double(forKey: defaultsKey)
        guard seconds > 0 else { return }
        Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
            MainActor.assumeIsolated(action)
        }
    }
}

extension WindowLifecycleExample: WindowLifecycleController.Delegate {
    func windowLifecycleController(
        _ controller: WindowLifecycleController,
        presentationFor reason: WindowLifecycleController.PresentationReason
    ) -> WindowLifecycleController.Presentation {
        record("asked: \(reason)")
        if reason == .launch, !hasPutLaunchOff, UserDefaults.standard.double(forKey: "answersAfter") > 0 {
            hasPutLaunchOff = true
            perform(afterSecondsUnder: "answersAfter") { [weak self] in
                self?.controller.resumePendingPresentation()
            }
            return .later
        }
        switch mode {
        case .menuBar:
            guard UserDefaults.standard.double(forKey: "showWindowAfter") > 0 else { return .window(settingsWindowController) }
            return .custom { [weak self] in
                self?.perform(afterSecondsUnder: "showWindowAfter") {
                    self?.settingsWindowController.showWindow(nil)
                }
            }
        case .document:
            return .welcomeWindow(welcomeWindowController)
        }
    }
}

/// Says when the user has dismissed the alert about files that could not be opened: AppKit does not ask what
/// to show instead.
private final class WindowLifecycleDocumentController: NSDocumentController {
    private let didPresentError: @MainActor () -> Void

    init(didPresentError: @escaping @MainActor () -> Void) {
        self.didPresentError = didPresentError
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func presentError(_ error: any Error) -> Bool {
        let seconds = UserDefaults.standard.double(forKey: "dismissAlertAfter")
        if seconds > 0 {
            let timer = Timer(timeInterval: seconds, repeats: false) { _ in
                MainActor.assumeIsolated { NSApplication.shared.modalWindow?.defaultButtonCell?.performClick(nil) }
            }
            RunLoop.main.add(timer, forMode: .modalPanel)
        }
        let hasRecovered = super.presentError(error)
        didPresentError()
        return hasRecovered
    }
}

/// A document with nothing in it, never saved.
private final class WindowLifecycleDocument: NSDocument {
    override var displayName: String! {
        get { "Document" }
        set {}
    }
}
