#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundationToolbox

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

    @Test("EventMonitor can install local monitors and invalidate repeatedly without crashing")
    @MainActor
    func eventMonitorInvalidateIsIdempotent() {
        let monitor = EventMonitor()
        monitor.addLocalMonitorForEvents(matching: .keyDown) { event in event }
        monitor.invalidate()
        monitor.invalidate()
    }
}

#endif
