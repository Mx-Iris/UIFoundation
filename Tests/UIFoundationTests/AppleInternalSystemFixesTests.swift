#if canImport(AppKit) && !targetEnvironment(macCatalyst) && AppleInternal

import AppKit
import Testing
import UIFoundation

@Suite("AppleInternal system fixes and vibrancy filter")
struct AppleInternalSystemFixesTests {
    @Test("NSAppearance.box.vibrancyCompositingFilter maps dark to plusL and light to plusD")
    func vibrancyCompositingFilterMatchesAppearancePolarity() {
        #expect(NSAppearance.box.darkAqua.box.vibrancyCompositingFilter == "plusL")
        #expect(NSAppearance.box.vibrantDark.box.vibrancyCompositingFilter == "plusL")
        #expect(NSAppearance.box.aqua.box.vibrancyCompositingFilter == "plusD")
        #expect(NSAppearance.box.vibrantLight.box.vibrancyCompositingFilter == "plusD")
    }

    @Test("SystemAutoFillMenuSuppression registers false in the registration domain without persisting")
    func autoFillSuppressionRegistersInRegistrationDomain() {
        let defaults = UserDefaults.standard
        let key = "NSAutoFillSystemInsertMenuEnabled"
        let persistedBefore = defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?[key]

        SystemAutoFillMenuSuppression.install()

        #expect(defaults.volatileDomain(forName: UserDefaults.registrationDomain)[key] as? Bool == false)
        let persistedAfter = defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?[key]
        #expect((persistedBefore == nil) == (persistedAfter == nil))
    }

    @Test("NSToolbarItemViewerOverflowFix.install is idempotent and safe to invoke repeatedly")
    func toolbarOverflowFixInstallIsIdempotent() {
        NSToolbarItemViewerOverflowFix.install()
        NSToolbarItemViewerOverflowFix.install()
    }
}

#endif
