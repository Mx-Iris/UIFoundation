import AppKit
import UIFoundation

/// The example app as another kind of app, to see `WindowLifecycleController` at work: opening an app
/// again, a launch at login and the Dock icon only happen to a real one.
///
/// Launch it with `-windowLifecycle menuBar`: a menu bar app with a settings window. With
/// `-closeWindowAfter <seconds>` the window closes by itself, and with `-hidesStatusItem YES` the
/// status item is hidden, which leaves opening the app again as the only way back.
///
/// What happens is listed, in order, under `WindowLifecycleEvents` in the app's defaults.
@MainActor
final class WindowLifecycleExample: NSObject {
    enum Mode: String {
        case menuBar
    }

    /// The mode the launch arguments ask for; `nil` when the app runs as the demo browser.
    static var requestedMode: Mode? {
        UserDefaults.standard.string(forKey: "windowLifecycle").flatMap(Mode.init(rawValue:))
    }

    private(set) lazy var controller = WindowLifecycleController(delegate: self)

    private let mode: Mode
    private lazy var settingsWindowController = makeWindowController(title: "Settings")
    private var statusItem: NSStatusItem?

    init(mode: Mode) {
        self.mode = mode
        super.init()
        UserDefaults.standard.set([String](), forKey: Self.eventsKey)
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
                self?.record("closed")
            }
        }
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
        return NSWindowController(window: window)
    }

    // MARK: Events

    private static let eventsKey = "WindowLifecycleEvents"

    private func record(_ event: String) {
        let events = UserDefaults.standard.stringArray(forKey: Self.eventsKey) ?? []
        UserDefaults.standard.set(events + [event], forKey: Self.eventsKey)
    }

    private func perform(afterSecondsUnder defaultsKey: String, _ action: @escaping @MainActor () -> Void) {
        let seconds = UserDefaults.standard.double(forKey: defaultsKey)
        guard seconds > 0 else { return }
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            action()
        }
    }
}

extension WindowLifecycleExample: WindowLifecycleController.Delegate {
    func windowLifecycleController(
        _ controller: WindowLifecycleController,
        presentationFor reason: WindowLifecycleController.PresentationReason
    ) -> WindowLifecycleController.Presentation {
        record("\(reason)")
        switch mode {
        case .menuBar:
            return .window(settingsWindowController)
        }
    }
}
