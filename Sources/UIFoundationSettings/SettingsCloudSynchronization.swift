#if Settings

import Foundation

/// Whether, and through what, a ``SettingsStore`` synchronizes the branches
/// marked ``CloudSynchronized()`` between a person's devices.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
public struct SettingsCloudSynchronization {
    /// The store synchronized through; `nil` when synchronization is off.
    let cloudKeyValueStore: (any CloudKeyValueStore)?

    /// Put before each branch's name to form its key; `nil` means
    /// ``defaultKeyPrefix(for:)``. Always `nil` when synchronization is off.
    let keyPrefix: String?

    /// Synchronizes through `cloudKeyValueStore`. Tests pass an in-memory
    /// store here; the public entry point is ``keyValueStore(_:keyPrefix:)``.
    init(cloudKeyValueStore: any CloudKeyValueStore, keyPrefix: String?) {
        self.cloudKeyValueStore = cloudKeyValueStore
        self.keyPrefix = keyPrefix
    }

    private init() {
        cloudKeyValueStore = nil
        keyPrefix = nil
    }

    /// Nothing leaves this device. The default.
    ///
    /// Computed rather than stored: the value can hold an
    /// `NSUbiquitousKeyValueStore`, so a stored static would be shared
    /// non-`Sendable` state.
    public static var disabled: SettingsCloudSynchronization {
        SettingsCloudSynchronization()
    }

    /// One key per synchronized branch in iCloud key-value storage.
    ///
    /// Needs the `com.apple.developer.ubiquity-kvstore-identifier` entitlement;
    /// a Developer ID app needs a provisioning profile that carries it.
    ///
    /// - Parameters:
    ///   - keyValueStore: Defaults to the app's only store.
    ///   - keyPrefix: Put before each branch's name to form its key. `nil`
    ///     uses the model's type name and a period, as in `Settings.appearance`.
    @MainActor
    public static func keyValueStore(
        _ keyValueStore: NSUbiquitousKeyValueStore = .default,
        keyPrefix: String? = nil
    ) -> SettingsCloudSynchronization {
        SettingsCloudSynchronization(cloudKeyValueStore: keyValueStore, keyPrefix: keyPrefix)
    }

    /// The prefix used when none is given: the model's type name and a period.
    static func defaultKeyPrefix<Model: SettingsModel>(for modelType: Model.Type) -> String {
        String(describing: modelType) + "."
    }
}

#endif
