import AppKit
import UIFoundation

@MainActor
@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let shared = AppDelegate()
    private let windowController = DemoBrowserWindowController()
    private var settingsSceneRepresentationExample: (any SettingsSceneRepresentationPresenting)?

    static func main() {
        let app = autoreleasepool {
            let app = NSApplication.shared
            app.delegate = AppDelegate.shared
            app.setActivationPolicy(.regular)
            app.mainMenu = MainMenu.standard { builder in
                builder.item(for: .Application.settings)?.action = #selector(AppDelegate.openSettings(_:))
            }
            return app
        }
        app.run()
    }
    
    func applicationWillFinishLaunching(_ notification: Notification) {
        if #available(macOS 26.0, *) {
            let settingsSceneRepresentationExample = SettingsSceneRepresentationExample()
            settingsSceneRepresentationExample.register(with: NSApplication.shared)
            self.settingsSceneRepresentationExample = settingsSceneRepresentationExample
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        CustomToolTipManager.install()

        // For screenshots in either: `-appearance light` or `-appearance dark`.
        switch UserDefaults.standard.string(forKey: "appearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }

        // A demo asked for by name (`-demo <title>`) is for a screenshot: behind the other windows and
        // without taking the focus.
        if UserDefaults.standard.string(forKey: "demo") != nil {
            windowController.window?.orderBack(nil)
            return
        }

        windowController.showWindow(nil)

        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    @objc func openSettings(_ sender: Any?) {
        openSettingsSceneRepresentationExample(page: .registration)
    }

    @discardableResult
    func openSettingsSceneRepresentationExample(page: SettingsSceneRepresentationExamplePage) -> Bool {
        guard let settingsSceneRepresentationExample else { return false }
        settingsSceneRepresentationExample.open(page: page)
        return true
    }
}
