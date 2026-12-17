#if Settings

import Foundation
import Observation
import OSToolbox
import Testing

@testable import UIFoundationSettings

/// A storage that keeps its "disk" in memory and counts writes.
private final class ChoiceTestStorage: SettingsStorage {
    private struct State {
        var storedData: Data?
        var saveCount = 0
    }

    private let state: Mutex<State>

    init(initialData: Data? = nil) {
        state = Mutex(State(storedData: initialData))
    }

    var saveCount: Int { state.withLock { $0.saveCount } }

    func save(_ data: Data) throws {
        state.withLock { state in
            state.saveCount += 1
            state.storedData = data
        }
    }

    func load() throws -> Data {
        guard let storedData = state.withLock({ $0.storedData }) else {
            throw FileSystemSettingsStorage.LoadError.noStoredData
        }
        return storedData
    }
}

/// A model with one branch synchronized through iCloud and one kept on this
/// device.
@Observable
@SettingsModel
private final class ChoiceTestSettings {
    struct Appearance: Codable, Equatable {
        var theme = "light"
    }

    struct WindowState: Codable, Equatable {
        var width = 800
    }

    @CloudSynchronized var appearance = Appearance()
    var windowState = WindowState()

    init(appearance: Appearance = Appearance(), windowState: WindowState = WindowState()) {
        self.appearance = appearance
        self.windowState = windowState
    }

    private enum CodingKeys: String, CodingKey {
        case appearance
        case windowState
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appearance = try container.decode(Appearance.self, forKey: .appearance)
        windowState = try container.decode(WindowState.self, forKey: .windowState)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(appearance, forKey: .appearance)
        try container.encode(windowState, forKey: .windowState)
    }
}

/// A model with a property table but no branch marked for synchronization.
@Observable
@SettingsModel
private final class ChoiceTestUnmarkedSettings {
    var windowState = ChoiceTestSettings.WindowState()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case windowState
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        windowState = try container.decode(ChoiceTestSettings.WindowState.self, forKey: .windowState)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(windowState, forKey: .windowState)
    }
}

/// Counts how many times a configuration made its key-value store.
private final class KeyValueStoreFactoryCounter {
    var madeCount = 0
}

/// Long enough that an edit is never auto-saved while the test runs.
private let longAutoSaveDelay = Duration.seconds(30)

/// The file an earlier launch would have written.
private func storedSettings(appearance: ChoiceTestSettings.Appearance = ChoiceTestSettings.Appearance()) throws -> Data {
    try JSONEncoder().encode(ChoiceTestSettings(appearance: appearance))
}

@MainActor
private func makeStore(
    keyValueStore: InMemoryCloudKeyValueStore,
    isEnabled: Bool,
    storage: ChoiceTestStorage = ChoiceTestStorage()
) -> SettingsStore<ChoiceTestSettings> {
    SettingsStore(
        defaultValue: ChoiceTestSettings(),
        storage: storage,
        autoSaveDelay: longAutoSaveDelay,
        cloudSynchronization: SettingsCloudSynchronization(cloudKeyValueStore: keyValueStore, keyPrefix: nil, isEnabled: isEnabled)
    )
}

@MainActor
@Suite("SettingsStore cloud synchronization choice")
struct SettingsCloudSynchronizationChoiceTests {
    // MARK: - Off until turned on

    @Test("a store whose choice is off reads and writes nothing in iCloud, through a load and a save")
    func storeWithMarkedBranchesStaysOffUntilEnabled() async throws {
        let keyValueStore = InMemoryCloudKeyValueStore()
        let storage = ChoiceTestStorage(initialData: try storedSettings())
        let store = makeStore(keyValueStore: keyValueStore, isEnabled: false, storage: storage)

        await store.load()
        store.value.appearance.theme = "dark"
        try await store.save()

        #expect(store.isCloudSynchronizationAvailable)
        #expect(!store.isCloudSynchronizationEnabled)
        #expect(store.cloudSynchronizer == nil)
        #expect(storage.saveCount == 1)
        #expect(keyValueStore.streamCreationCount == 0)
        #expect(keyValueStore.events.isEmpty)
    }

    @Test("the key-value store is not even made while synchronization is off")
    func defaultConfigurationDoesNotResolveKeyValueStoreUntilEnabled() async throws {
        let counter = KeyValueStoreFactoryCounter()
        let store = SettingsStore(
            defaultValue: ChoiceTestSettings(),
            storage: ChoiceTestStorage(),
            autoSaveDelay: longAutoSaveDelay,
            cloudSynchronization: SettingsCloudSynchronization(
                makeCloudKeyValueStore: {
                    counter.madeCount += 1
                    return InMemoryCloudKeyValueStore()
                },
                keyPrefix: nil,
                choice: .inMemory(isEnabled: false)
            )
        )

        await store.load()
        store.value.appearance.theme = "dark"
        try await store.save()

        #expect(counter.madeCount == 0)
    }

    @Test("a choice that is on starts synchronization after the first load, not before")
    func enabledChoiceStartsSynchronizationAfterLoad() async {
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(keyValueStore: keyValueStore, isEnabled: true)

        #expect(store.isCloudSynchronizationEnabled)
        #expect(keyValueStore.streamCreationCount == 0, "synchronization started before the store loaded")

        await store.load()

        #expect(keyValueStore.streamCreationCount == 1)
        #expect(keyValueStore.events.contains(.synchronize))
    }

    // MARK: - Where the choice lives

    @Test("the UserDefaults key is derived from the resolved key prefix")
    func userDefaultsKeyIsDerivedFromThePrefix() {
        #expect(SettingsCloudSynchronizationChoice.userDefaultsKey(keyPrefix: "Settings.") == "UIFoundationSettings.CloudSynchronization.Settings.isEnabled")
    }

    @Test("a UserDefaults choice is off until written, and reads back what was written")
    func userDefaultsChoiceIsOffUntilWritten() throws {
        let suiteName = "UIFoundationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let choice = SettingsCloudSynchronizationChoice.userDefaults(defaults, keyPrefix: "Settings.")

        #expect(!choice.isEnabled())
        choice.setEnabled(true)
        #expect(choice.isEnabled())
        #expect(defaults.bool(forKey: "UIFoundationSettings.CloudSynchronization.Settings.isEnabled"))
        choice.setEnabled(false)
        #expect(!choice.isEnabled())
    }

    @Test("without an injected choice, a store reads UserDefaults.standard under its prefix's key")
    func storeReadsStandardDefaultsUnderItsPrefix() {
        // A prefix of its own, so no other test or run shares the key.
        let keyPrefix = "UIFoundationTests.\(UUID().uuidString)."
        let key = SettingsCloudSynchronizationChoice.userDefaultsKey(keyPrefix: keyPrefix)
        defer { UserDefaults.standard.removeObject(forKey: key) }

        func makeStoreWithoutInjectedChoice() -> SettingsStore<ChoiceTestSettings> {
            SettingsStore(
                defaultValue: ChoiceTestSettings(),
                storage: ChoiceTestStorage(),
                cloudSynchronization: SettingsCloudSynchronization(
                    makeCloudKeyValueStore: { InMemoryCloudKeyValueStore() },
                    keyPrefix: keyPrefix,
                    choice: nil
                )
            )
        }

        #expect(!makeStoreWithoutInjectedChoice().isCloudSynchronizationEnabled)
        UserDefaults.standard.set(true, forKey: key)
        #expect(makeStoreWithoutInjectedChoice().isCloudSynchronizationEnabled)
    }

    // MARK: - Availability

    @Test("the default configuration offers iCloud key-value storage to a model with a marked branch")
    func defaultConfigurationIsAvailable() {
        let store = SettingsStore(defaultValue: ChoiceTestSettings(), storage: ChoiceTestStorage())

        #expect(store.isCloudSynchronizationAvailable)
    }

    @Test(".disabled is unavailable and stays off")
    func disabledConfigurationIsUnavailableAndStaysOff() async {
        let store = SettingsStore(defaultValue: ChoiceTestSettings(), storage: ChoiceTestStorage(), cloudSynchronization: .disabled)

        await store.load()

        #expect(!store.isCloudSynchronizationAvailable)
        #expect(!store.isCloudSynchronizationEnabled)
        #expect(store.cloudSynchronizer == nil)
    }

    @Test("a model with no marked branch is unavailable and off, whatever the choice says")
    func modelWithoutMarkedBranchIsUnavailable() async {
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = SettingsStore(
            defaultValue: ChoiceTestUnmarkedSettings(),
            storage: ChoiceTestStorage(),
            cloudSynchronization: SettingsCloudSynchronization(cloudKeyValueStore: keyValueStore, keyPrefix: nil, isEnabled: true)
        )

        await store.load()

        #expect(!store.isCloudSynchronizationAvailable)
        #expect(!store.isCloudSynchronizationEnabled)
        #expect(keyValueStore.streamCreationCount == 0)
        #expect(keyValueStore.events.isEmpty)
    }

    @Test("the default configuration logs nothing for a model with no marked branch")
    func defaultConfigurationDoesNotReportAnUnmarkedModel() {
        let store = SettingsStore(defaultValue: ChoiceTestUnmarkedSettings(), storage: ChoiceTestStorage())

        #expect(store.reportedMissingSynchronizedBranchCount == 0)
    }

    @Test("a key longer than 128 UTF-16 code units stops the process even while synchronization is off")
    func overlongKeyStopsTheProcessEvenWhileOff() async {
        await #expect(processExitsWith: .failure) {
            await MainActor.run {
                // 119 + "appearance" = 129.
                _ = SettingsStore(
                    defaultValue: ChoiceTestSettings(),
                    storage: ChoiceTestStorage(),
                    cloudSynchronization: SettingsCloudSynchronization(
                        cloudKeyValueStore: InMemoryCloudKeyValueStore(),
                        keyPrefix: String(repeating: "k", count: 119),
                        isEnabled: false
                    )
                )
            }
        }
    }
}

#endif
