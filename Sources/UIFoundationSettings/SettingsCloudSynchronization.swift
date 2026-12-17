#if Settings

import Foundation

/// Through what a ``SettingsStore`` would synchronize the branches marked
/// ``CloudSynchronized()`` between a person's devices — once the person turns
/// synchronization on.
///
/// Whether it is on is not up to the app: the person decides, on each device,
/// with `SettingsCloudSynchronizationToggle`, and the store remembers the
/// choice for that device. Off until then.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
public struct SettingsCloudSynchronization {
    /// Makes the store synchronization goes through; `nil` when
    /// synchronization is not offered. Called only once the person turns it
    /// on, so an app where nobody does never touches iCloud key-value storage.
    let makeCloudKeyValueStore: (@MainActor () -> any CloudKeyValueStore)?

    /// Put before each branch's name to form its key; `nil` means
    /// ``defaultKeyPrefix(for:)``. Always `nil` when synchronization is not
    /// offered.
    let keyPrefix: String?

    /// This device's on/off choice; `nil` keeps it in `UserDefaults.standard`
    /// under a key derived from the resolved prefix
    /// (``SettingsCloudSynchronizationChoice/userDefaults(_:keyPrefix:)``).
    let choice: SettingsCloudSynchronizationChoice?

    init(
        makeCloudKeyValueStore: @escaping @MainActor () -> any CloudKeyValueStore,
        keyPrefix: String?,
        choice: SettingsCloudSynchronizationChoice?
    ) {
        self.makeCloudKeyValueStore = makeCloudKeyValueStore
        self.keyPrefix = keyPrefix
        self.choice = choice
    }

    /// Synchronizes through `cloudKeyValueStore`, with the choice held in
    /// memory and turned on unless `isEnabled` says otherwise. For tests; the
    /// public entry point is ``keyValueStore(_:keyPrefix:)``.
    init(cloudKeyValueStore: any CloudKeyValueStore, keyPrefix: String?, isEnabled: Bool = true) {
        self.init(
            makeCloudKeyValueStore: { cloudKeyValueStore },
            keyPrefix: keyPrefix,
            choice: .inMemory(isEnabled: isEnabled)
        )
    }

    private init() {
        makeCloudKeyValueStore = nil
        keyPrefix = nil
        choice = nil
    }

    /// Synchronization is not offered: the toggle shows dimmed and off.
    /// For tests and previews, which have no entitlement for the real store.
    ///
    /// Computed rather than stored, as ``keyValueStore(_:keyPrefix:)`` is: the
    /// value can hold closures over non-`Sendable` state.
    public static var disabled: SettingsCloudSynchronization {
        SettingsCloudSynchronization()
    }

    /// Offered through iCloud key-value storage, one key per synchronized
    /// branch, off until the person turns it on with
    /// `SettingsCloudSynchronizationToggle`. The default.
    ///
    /// Needs the `com.apple.developer.ubiquity-kvstore-identifier` entitlement;
    /// a Developer ID app needs a provisioning profile that carries it.
    ///
    /// - Parameters:
    ///   - keyValueStore: `nil` uses `NSUbiquitousKeyValueStore.default`, read
    ///     only once synchronization is turned on.
    ///   - keyPrefix: Put before each branch's name to form its key. `nil`
    ///     uses the model's type name and a period, as in `Settings.appearance`.
    public static func keyValueStore(
        _ keyValueStore: NSUbiquitousKeyValueStore? = nil,
        keyPrefix: String? = nil
    ) -> SettingsCloudSynchronization {
        SettingsCloudSynchronization(
            makeCloudKeyValueStore: { keyValueStore ?? .default },
            keyPrefix: keyPrefix,
            choice: nil
        )
    }

    /// The prefix used when none is given: the model's type name and a period.
    static func defaultKeyPrefix<Model: SettingsModel>(for modelType: Model.Type) -> String {
        String(describing: modelType) + "."
    }
}

#endif
