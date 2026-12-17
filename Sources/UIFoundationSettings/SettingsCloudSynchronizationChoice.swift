#if Settings

import Foundation

/// Whether the person turned iCloud synchronization on, on this device.
///
/// Kept per device and never synchronized: each device decides for itself.
/// ``SettingsStore`` reads it once at construction and writes it whenever
/// ``SettingsStore/isCloudSynchronizationEnabled`` changes.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
struct SettingsCloudSynchronizationChoice {
    let isEnabled: @MainActor () -> Bool
    let setEnabled: @MainActor (Bool) -> Void

    /// The choice kept in `defaults` under ``userDefaultsKey(keyPrefix:)``;
    /// off until something writes it.
    static func userDefaults(_ defaults: UserDefaults, keyPrefix: String) -> SettingsCloudSynchronizationChoice {
        let key = userDefaultsKey(keyPrefix: keyPrefix)
        return SettingsCloudSynchronizationChoice(
            isEnabled: { defaults.bool(forKey: key) },
            setEnabled: { defaults.set($0, forKey: key) }
        )
    }

    /// Derived from the resolved iCloud key prefix, so two models of one app
    /// keep separate choices: `Settings.` gives
    /// `UIFoundationSettings.CloudSynchronization.Settings.isEnabled`.
    static func userDefaultsKey(keyPrefix: String) -> String {
        "UIFoundationSettings.CloudSynchronization." + keyPrefix + "isEnabled"
    }

    /// A choice held in memory and forgotten with the process; for tests.
    static func inMemory(isEnabled: Bool) -> SettingsCloudSynchronizationChoice {
        let storage = InMemoryStorage(isEnabled: isEnabled)
        return SettingsCloudSynchronizationChoice(
            isEnabled: { storage.isEnabled },
            setEnabled: { storage.isEnabled = $0 }
        )
    }

    private final class InMemoryStorage {
        var isEnabled: Bool

        init(isEnabled: Bool) {
            self.isEnabled = isEnabled
        }
    }
}

#endif
