#if Settings && os(macOS)

import AppKit
import Observation
import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// `SettingsPage.prominent(subtitle:)`: where the page is listed, what stays as it was, and that
/// its subtitle follows the model it reads. How the row looks takes a screenshot.
@MainActor
@Suite("Prominent settings pages", .serialized)
struct SettingsProminentPageTests {
    @Observable
    final class ServerModel {
        var status = "Running"
    }

    /// The statuses the subtitle was built with, in order.
    private final class SubtitleRecorder {
        var statuses: [String] = []
    }

    private final class ProminentProbeWindowController: SettingsWindowController {}

    private static func page(_ title: String) -> SettingsPage {
        SettingsPage(title, id: title.lowercased(), symbol: "gearshape") {
            SettingsForm { Text(title) }
        }
    }

    private static func open(
        style: SettingsConfiguration.Style = .sidebar,
        @SettingsPageBuilder pages: () -> [SettingsPage]
    ) async throws -> (controller: SettingsWindowController, window: NSWindow) {
        let controller = ProminentProbeWindowController(configuration: SettingsConfiguration(style: style), pages: pages)
        let window = try #require(controller.window)
        window.orderBack(nil)
        await SettingsBackgroundInspector.settle(window) {
            !SettingsBackgroundInspector.pageScrollViews(in: window).isEmpty
        }
        return (controller, window)
    }

    private static func close(_ controller: SettingsWindowController) {
        controller.close()
        let typeName = String(describing: ProminentProbeWindowController.self)
        for autosaveName in [typeName, "\(typeName).toolbar"] {
            UserDefaults.standard.removeObject(forKey: "NSWindow Frame \(autosaveName)")
        }
    }

    // MARK: - Order

    @Test("prominent pages are listed first, each group in the order it was declared")
    func prominentPagesAreListedFirst() {
        let pages = [
            Self.page("General"),
            Self.page("Account").prominent(subtitle: "name@example.com"),
            Self.page("Updates"),
            Self.page("Server").prominent(),
        ]

        #expect(pages.prominentPages.map(\.id) == ["account", "server"])
        #expect(pages.ordinaryPages.map(\.id) == ["general", "updates"])
    }

    @Test("a page is ordinary unless it is made prominent, with or without a subtitle")
    func pagesAreOrdinaryByDefault() {
        #expect(Self.page("General").prominence == nil)
        #expect(Self.page("General").prominent().prominence != nil)
        #expect(Self.page("General").prominent().prominence?.subtitle == nil)
        #expect(Self.page("General").prominent(subtitle: "Signed in").prominence?.subtitle != nil)
        #expect(Self.page("General").prominent { Text("Signed in") }.prominence?.subtitle != nil)
    }

    @Test("a prominent page keeps its search declarations, and search finds it")
    func prominentPagesAreFoundBySearch() {
        let pages = [
            Self.page("General"),
            Self.page("Server").searchKeywords(["tailscale"]).prominent(subtitle: "Running"),
        ]
        let index = SettingsSearchIndex(pages: pages)

        #expect(index.results(for: "tailscale").map(\.id.pageID) == ["server"])
        #expect(index.results(for: "server").map(\.id.pageID) == ["server"])
    }

    // MARK: - In the window

    @Test("the window opens on the first declared page, prominent or not")
    func windowOpensOnTheFirstDeclaredPage() async throws {
        let (controller, window) = try await Self.open {
            Self.page("General")
            Self.page("Server").prominent(subtitle: "Running")
        }
        defer { Self.close(controller) }
        await SettingsBackgroundInspector.settle(window) { window.title == "General" }

        #expect(controller.navigator.currentPageID == "general")
        #expect(window.title == "General")
    }

    @Test("a prominent page opens and is recorded like any other")
    func prominentPagesAreVisitedLikeAnyOther() async throws {
        let (controller, window) = try await Self.open {
            Self.page("General")
            Self.page("Server").prominent(subtitle: "Running")
        }
        defer { Self.close(controller) }

        controller.navigator.navigate(to: "server")
        await SettingsBackgroundInspector.settle(window) { window.title == "Server" }
        #expect(window.title == "Server")
        #expect(controller.navigator.visitedPageIDs == ["general", "server"])

        controller.navigator.goBack()
        await SettingsBackgroundInspector.settle(window) { window.title == "General" }
        #expect(window.title == "General")
    }

    @Test("the subtitle follows the model it reads")
    func subtitleFollowsTheModel() async throws {
        let model = ServerModel()
        let recorder = SubtitleRecorder()
        let (controller, window) = try await Self.open {
            Self.page("Server").prominent {
                let status = model.status
                let _ = recorder.statuses.append(status)
                Text(status)
            }
            Self.page("General")
        }
        defer { Self.close(controller) }
        await SettingsBackgroundInspector.settle(window) { !recorder.statuses.isEmpty }
        #expect(recorder.statuses.last == "Running")

        model.status = "Stopped"
        await SettingsBackgroundInspector.settle(window) { recorder.statuses.last == "Stopped" }
        #expect(recorder.statuses.last == "Stopped", "built with \(recorder.statuses)")
    }

    @Test("the toolbar style keeps the declared order")
    func toolbarStyleKeepsTheDeclaredOrder() async throws {
        let (controller, _) = try await Self.open(style: .toolbar) {
            Self.page("General")
            Self.page("Server").prominent(subtitle: "Running")
            Self.page("Updates")
        }
        defer { Self.close(controller) }

        let tabViewController = try #require(controller.contentViewController as? SettingsTabViewController)
        #expect(tabViewController.tabViewItems.map(\.label) == ["General", "Server", "Updates"])
    }
}

#endif
