#if Settings && os(macOS)

import AppKit
import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// `SettingsRootView` in the toolbar style, embedded rather than in a `Settings` scene. SwiftUI's
/// toolbar tabs exist only in that scene; embedded, the `TabView` is the system's `NSTabView`.
@MainActor
@Suite("Settings toolbar root view")
struct SettingsToolbarRootViewTests {
    private static func views<ViewType: NSView>(of type: ViewType.Type, in rootView: NSView) -> [ViewType] {
        var found: [ViewType] = []
        func visit(_ view: NSView) {
            if let matchingView = view as? ViewType {
                found.append(matchingView)
            }
            view.subviews.forEach(visit)
        }
        visit(rootView)
        return found
    }

    @Test("an embedded toolbar-style root view falls back to a system tab view")
    func embeddedToolbarRootViewFallsBackToASystemTabView() async throws {
        let navigator = SettingsNavigator()
        let recorder = SettingsStyleRecorder()
        let rootView = SettingsRootView(configuration: SettingsConfiguration(style: .toolbar), navigator: navigator) {
            SettingsPage("General", id: "general", plainSymbol: "gearshape") {
                SettingsStyleRecordingView(recorder: recorder)
            }
            SettingsPage("Advanced", id: "advanced", plainSymbol: "slider.horizontal.3") {
                Text("advanced")
            }
        }
        let hostingController = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: hostingController)
        window.orderBack(nil)
        defer { window.close() }
        hostingController.view.layoutSubtreeIfNeeded()
        // Yield rather than sleep: real-time waits in window tests make the system end the runner
        // more often, and SwiftUI only needs the main actor's queued work to run.
        for _ in 0 ..< 100 where Self.views(of: NSTabView.self, in: hostingController.view).isEmpty {
            await Task.yield()
        }

        let tabViews = Self.views(of: NSTabView.self, in: hostingController.view)
        let tabView = try #require(tabViews.first, "no NSTabView in the embedded toolbar-style root view")
        #expect(tabView.numberOfTabViewItems == 2)
        #expect(Self.views(of: NSSplitView.self, in: hostingController.view).isEmpty)
        #expect(recorder.recordedStyles.contains(.toolbar))
        #expect(!recorder.recordedStyles.contains(.sidebar))
        #expect(navigator.currentPageID == "general")
    }
}

#endif
