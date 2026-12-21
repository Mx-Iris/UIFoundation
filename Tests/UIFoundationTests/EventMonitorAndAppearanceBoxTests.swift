#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundation

@Suite("EventMonitor and NSAppearance vibrancy helpers")
struct EventMonitorAndAppearanceBoxTests {
    @Test("nonVibrantVariant converts vibrant appearances and leaves non-vibrant ones unchanged")
    func nonVibrantVariant() {
        #expect(NSAppearance.box.vibrantLight.box.nonVibrantVariant.name == .aqua)
        #expect(NSAppearance.box.vibrantDark.box.nonVibrantVariant.name == .darkAqua)
        #expect(NSAppearance.box.aqua.box.nonVibrantVariant === NSAppearance.box.aqua || NSAppearance.box.aqua.box.nonVibrantVariant.name == .aqua)
        #expect(NSAppearance.box.darkAqua.box.nonVibrantVariant.name == .darkAqua)
    }

    @Test("vibrantVariant converts non-vibrant appearances and leaves vibrant ones unchanged")
    func vibrantVariant() {
        #expect(NSAppearance.box.aqua.box.vibrantVariant.name == .vibrantLight)
        #expect(NSAppearance.box.darkAqua.box.vibrantVariant.name == .vibrantDark)
        #expect(NSAppearance.box.vibrantLight.box.vibrantVariant.name == .vibrantLight)
        #expect(NSAppearance.box.vibrantDark.box.vibrantVariant.name == .vibrantDark)
    }

    @Test("EventMonitor.invalidate() removes every active local and global monitor exactly once")
    func eventMonitorInvalidateRemovesActiveMonitorsOnce() {
        var removedTokens: [String] = []
        let monitor = EventMonitor(
            installGlobalMonitor: { _, _ in "global-token" },
            installLocalMonitor: { _, _ in "local-token" },
            removeMonitor: { token in
                if let tokenString = token as? String {
                    removedTokens.append(tokenString)
                }
            }
        )

        monitor.addLocalMonitorForEvents(matching: .keyDown) { event in event }
        monitor.addGlobalMonitorForEvents(matching: .leftMouseDown) { _ in }
        #expect(monitor.activeMonitorCount == 2)
        #expect(removedTokens.isEmpty)

        monitor.invalidate()
        #expect(monitor.activeMonitorCount == 0)
        #expect(removedTokens == ["local-token", "global-token"])

        monitor.invalidate()
        #expect(monitor.activeMonitorCount == 0)
        #expect(removedTokens == ["local-token", "global-token"])
    }

    @Test("EventMonitor deinit removes every active local and global monitor when not invalidated")
    func eventMonitorDeinitRemovesActiveMonitors() {
        var removedTokens: [String] = []
        do {
            let monitor = EventMonitor(
                installGlobalMonitor: { _, _ in "global-deinit-token" },
                installLocalMonitor: { _, _ in "local-deinit-token" },
                removeMonitor: { token in
                    if let tokenString = token as? String {
                        removedTokens.append(tokenString)
                    }
                }
            )
            monitor.addLocalMonitorForEvents(matching: .keyDown) { event in event }
            monitor.addGlobalMonitorForEvents(matching: .flagsChanged) { _ in }
            #expect(monitor.activeMonitorCount == 2)
            #expect(removedTokens.isEmpty)
        }
        #expect(removedTokens == ["local-deinit-token", "global-deinit-token"])
    }

    @Test("EventMonitor default initializer installs and removes a real local NSEvent monitor")
    @MainActor
    func eventMonitorDefaultInitializerInstallsAndInvalidatesLocalMonitor() {
        let monitor = EventMonitor()
        monitor.addLocalMonitorForEvents(matching: .keyDown) { event in event }
        #expect(monitor.activeMonitorCount == 1)

        monitor.invalidate()
        #expect(monitor.activeMonitorCount == 0)

        monitor.invalidate()
        #expect(monitor.activeMonitorCount == 0)
    }
}

#endif
