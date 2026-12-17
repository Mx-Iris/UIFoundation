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

    var storedData: Data? { state.withLock { $0.storedData } }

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

/// Counts Observation change callbacks, which arrive on a `@Sendable` closure.
private final class ObservationChangeCounter: Sendable {
    let count = Mutex(0)
}

/// Long enough that an edit is never auto-saved while the test runs.
private let longAutoSaveDelay = Duration.seconds(30)

/// Short, so tests that wait for a save do not drag.
private let shortAutoSaveDelay = Duration.milliseconds(40)

private let appearanceKey = "ChoiceTestSettings.appearance"

/// Bytes no build of `ChoiceTestSettings` can decode.
private let undecodableData = Data("{\"written by\": \"a later build\"}".utf8)

/// The file an earlier launch would have written.
private func storedSettings(appearance: ChoiceTestSettings.Appearance = ChoiceTestSettings.Appearance()) throws -> Data {
    try JSONEncoder().encode(ChoiceTestSettings(appearance: appearance))
}

/// The appearance the storage's "disk" holds now.
private func storedAppearance(of storage: ChoiceTestStorage) -> ChoiceTestSettings.Appearance? {
    guard let storedData = storage.storedData else { return nil }
    return try? JSONDecoder().decode(ChoiceTestSettings.self, from: storedData).appearance
}

/// A branch's encoding as the synchronizer uploads it: sorted keys.
private func cloudEncoding(of branch: some Encodable) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(branch)
}

/// Polls instead of sleeping a fixed span; generous for the reason
/// `SettingsCloudSynchronizerTests`' `waitUntil` gives.
@MainActor
private func waitUntil(
    timeLimit: Duration = .seconds(10),
    _ condition: @MainActor () -> Bool
) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeLimit)
    while clock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

@MainActor
private func makeStore(
    keyValueStore: InMemoryCloudKeyValueStore,
    isEnabled: Bool,
    storage: ChoiceTestStorage = ChoiceTestStorage(),
    autoSaveDelay: Duration = longAutoSaveDelay
) -> SettingsStore<ChoiceTestSettings> {
    SettingsStore(
        defaultValue: ChoiceTestSettings(),
        storage: storage,
        autoSaveDelay: autoSaveDelay,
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

    // MARK: - Turning on at runtime

    @Test("turned on after the load, synchronization adopts the value already in iCloud and writes it to the file")
    func enablingAtRuntimeAdoptsCloudValues() async throws {
        let cloudAppearance = ChoiceTestSettings.Appearance(theme: "dark")
        let keyValueStore = InMemoryCloudKeyValueStore(values: [appearanceKey: try cloudEncoding(of: cloudAppearance)])
        let storage = ChoiceTestStorage(initialData: try storedSettings())
        let store = makeStore(keyValueStore: keyValueStore, isEnabled: false, storage: storage, autoSaveDelay: shortAutoSaveDelay)
        await store.load()
        #expect(store.value.appearance.theme == "light")

        store.isCloudSynchronizationEnabled = true

        #expect(store.isCloudSynchronizationEnabled)
        #expect(store.value.appearance == cloudAppearance)
        #expect(keyValueStore.liveStreamCount == 1)
        #expect(await waitUntil { storedAppearance(of: storage) == cloudAppearance }, "the adopted value never reached the file")
        #expect(!keyValueStore.writtenKeys.contains(appearanceKey), "the adopted value was uploaded back")
    }

    @Test("turned on after the load, synchronization uploads a branch iCloud lacks when the local value came from the file")
    func enablingAtRuntimeUploadsBranchesTheCloudLacks() async throws {
        let localAppearance = ChoiceTestSettings.Appearance(theme: "dark")
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(
            keyValueStore: keyValueStore,
            isEnabled: false,
            storage: ChoiceTestStorage(initialData: try storedSettings(appearance: localAppearance))
        )
        await store.load()

        store.isCloudSynchronizationEnabled = true

        let expectedEncoding = try cloudEncoding(of: localAppearance)
        #expect(keyValueStore.values[appearanceKey] == expectedEncoding)
    }

    @Test("turned on before the first load, synchronization starts with the load")
    func enablingBeforeLoadStartsAfterLoad() async {
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(keyValueStore: keyValueStore, isEnabled: false)

        store.isCloudSynchronizationEnabled = true
        #expect(keyValueStore.streamCreationCount == 0, "synchronization started before the store loaded")

        await store.load()
        #expect(keyValueStore.streamCreationCount == 1)
    }

    @Test("turned on while saving is suspended, synchronization waits for saving to resume")
    func enablingWhileSavingSuspendedWaitsForResume() async {
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(keyValueStore: keyValueStore, isEnabled: false, storage: ChoiceTestStorage(initialData: undecodableData))
        await store.load()
        #expect(store.isSavingSuspended)

        store.isCloudSynchronizationEnabled = true
        #expect(keyValueStore.streamCreationCount == 0, "synchronization started while saving was suspended")

        store.resumeSaving()
        #expect(keyValueStore.streamCreationCount == 1)
    }

    @Test("setting the flag while synchronization is unavailable changes nothing and records no choice")
    func settingEnabledWhileUnavailableDoesNothing() async throws {
        let disabledStore = SettingsStore(defaultValue: ChoiceTestSettings(), storage: ChoiceTestStorage(), cloudSynchronization: .disabled)
        disabledStore.isCloudSynchronizationEnabled = true
        #expect(!disabledStore.isCloudSynchronizationEnabled)

        let suiteName = "UIFoundationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let keyValueStore = InMemoryCloudKeyValueStore()
        let unmarkedStore = SettingsStore(
            defaultValue: ChoiceTestUnmarkedSettings(),
            storage: ChoiceTestStorage(),
            cloudSynchronization: SettingsCloudSynchronization(
                makeCloudKeyValueStore: { keyValueStore },
                keyPrefix: nil,
                choice: .userDefaults(defaults, keyPrefix: "ChoiceTestUnmarkedSettings.")
            )
        )
        await unmarkedStore.load()
        unmarkedStore.isCloudSynchronizationEnabled = true

        #expect(!unmarkedStore.isCloudSynchronizationEnabled)
        #expect(defaults.object(forKey: "UIFoundationSettings.CloudSynchronization.ChoiceTestUnmarkedSettings.isEnabled") == nil)
        #expect(keyValueStore.streamCreationCount == 0)
    }

    @Test("turning synchronization on or off is observable, so the toggle redraws")
    func enabledFlagIsObservable() {
        let store = makeStore(keyValueStore: InMemoryCloudKeyValueStore(), isEnabled: false)
        let changeCounter = ObservationChangeCounter()

        withObservationTracking {
            _ = store.isCloudSynchronizationEnabled
        } onChange: {
            changeCounter.count.withLock { $0 += 1 }
        }
        store.isCloudSynchronizationEnabled = true
        #expect(changeCounter.count.withLock { $0 } == 1)

        withObservationTracking {
            _ = store.isCloudSynchronizationEnabled
        } onChange: {
            changeCounter.count.withLock { $0 += 1 }
        }
        store.isCloudSynchronizationEnabled = false
        #expect(changeCounter.count.withLock { $0 } == 2)
    }

    @Test("the choice the setter writes is what the next store of the same model reads")
    func choiceWrittenByTheSetterIsReadByTheNextStore() throws {
        let suiteName = "UIFoundationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        func makeStoreOnTheSuite() -> SettingsStore<ChoiceTestSettings> {
            SettingsStore(
                defaultValue: ChoiceTestSettings(),
                storage: ChoiceTestStorage(),
                cloudSynchronization: SettingsCloudSynchronization(
                    makeCloudKeyValueStore: { InMemoryCloudKeyValueStore() },
                    keyPrefix: nil,
                    choice: .userDefaults(defaults, keyPrefix: "ChoiceTestSettings.")
                )
            )
        }

        let firstStore = makeStoreOnTheSuite()
        #expect(!firstStore.isCloudSynchronizationEnabled)
        firstStore.isCloudSynchronizationEnabled = true

        let secondStore = makeStoreOnTheSuite()
        #expect(secondStore.isCloudSynchronizationEnabled)
        secondStore.isCloudSynchronizationEnabled = false

        #expect(!makeStoreOnTheSuite().isCloudSynchronizationEnabled)
    }

    // MARK: - Turning off at runtime

    @Test("turned off, synchronization stops listening, so no other device's change is adopted")
    func disablingStopsAdoptingRemoteChanges() async throws {
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(keyValueStore: keyValueStore, isEnabled: true, storage: ChoiceTestStorage(initialData: try storedSettings()))
        // Keeps listening on the same key-value store: once it has adopted the change, the
        // change has been delivered to every listener there was.
        let listeningStore = makeStore(keyValueStore: keyValueStore, isEnabled: true, storage: ChoiceTestStorage(initialData: try storedSettings()))
        await store.load()
        await listeningStore.load()
        #expect(keyValueStore.liveStreamCount == 2)

        store.isCloudSynchronizationEnabled = false

        #expect(!store.isCloudSynchronizationEnabled)
        #expect(store.cloudSynchronizer == nil)
        #expect(await waitUntil { keyValueStore.liveStreamCount == 1 }, "the synchronizer kept listening after it was turned off")
        keyValueStore.replaceValue(try cloudEncoding(of: ChoiceTestSettings.Appearance(theme: "dark")), forKey: appearanceKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey]))
        #expect(await waitUntil { listeningStore.value.appearance.theme == "dark" }, "the change never reached the store still listening")
        #expect(store.value.appearance.theme == "light")
    }

    @Test("turned off, synchronization uploads no edit made and written here")
    func disablingStopsUploadingLocalEdits() async throws {
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(keyValueStore: keyValueStore, isEnabled: true, storage: ChoiceTestStorage(initialData: try storedSettings()))
        await store.load()
        store.isCloudSynchronizationEnabled = false
        keyValueStore.removeRecordedEvents()

        store.value.appearance.theme = "dark"
        try await store.save()

        #expect(keyValueStore.events.isEmpty)
    }

    @Test("turning synchronization off asks the key-value store to push once, and writes nothing")
    func disablingSynchronizesOnce() async throws {
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(keyValueStore: keyValueStore, isEnabled: true, storage: ChoiceTestStorage(initialData: try storedSettings()))
        await store.load()
        keyValueStore.removeRecordedEvents()

        store.isCloudSynchronizationEnabled = false

        #expect(keyValueStore.events == [.synchronize])
    }

    @Test("turned back on, synchronization replaces an edit made while it was off with the value in iCloud")
    func reenablingReplacesEditsMadeWhileOffWithCloudValues() async throws {
        let keyValueStore = InMemoryCloudKeyValueStore()
        let storage = ChoiceTestStorage(initialData: try storedSettings())
        let store = makeStore(keyValueStore: keyValueStore, isEnabled: true, storage: storage, autoSaveDelay: shortAutoSaveDelay)
        await store.load()
        let uploadedEncoding = try cloudEncoding(of: ChoiceTestSettings.Appearance())
        #expect(keyValueStore.values[appearanceKey] == uploadedEncoding, "the file's value never reached iCloud")

        store.isCloudSynchronizationEnabled = false
        store.value.appearance.theme = "sepia"
        try await store.save()
        store.isCloudSynchronizationEnabled = true

        #expect(store.value.appearance.theme == "light")
        #expect(keyValueStore.values[appearanceKey] == uploadedEncoding, "the edit made while off was uploaded")
        #expect(await waitUntil { storedAppearance(of: storage)?.theme == "light" }, "iCloud's value never reached the file")
    }

    @Test("turning synchronization off and on repeatedly leaves exactly one listener")
    func togglingRepeatedlyLeavesOneListener() async throws {
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(keyValueStore: keyValueStore, isEnabled: true, storage: ChoiceTestStorage(initialData: try storedSettings()))
        await store.load()

        for isEnabled in [false, true, false, true] {
            store.isCloudSynchronizationEnabled = isEnabled
        }

        #expect(keyValueStore.streamCreationCount == 3)
        #expect(await waitUntil { keyValueStore.liveStreamCount == 1 }, "a listener from an earlier synchronizer is still there")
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
