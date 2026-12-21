#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// Suppresses AppKit's system "AutoFill" submenu in both the Edit menu and contextual menus by
/// registering the undocumented `"NSAutoFillSystemInsertMenuEnabled"` default as `false`.
///
/// **Timing contract**: call ``install()`` at application entry before the first assignment to
/// `NSApplication.mainMenu` (and before `finishLaunching`). AppKit caches this boolean in a
/// process-wide static byte inside `_NSGetBoolAppConfig` when `_addTextInputMenuItems:` runs on
/// main-menu setup; calling ``install()`` from `applicationDidFinishLaunching(_:)` is too late and
/// silently has no effect.
///
/// Uses `UserDefaults.standard.register(defaults:)` so nothing is written to the user's persistent
/// preferences plist.
public enum SystemAutoFillMenuSuppression {
    private static let autoFillDefaultsKey = "NSAutoFillSystemInsertMenuEnabled"

    /// Registers the non-persistent default that disables AppKit's AutoFill menu insertion.
    public static func install() {
        UserDefaults.standard.register(defaults: [autoFillDefaultsKey: false])
    }
}

#endif
