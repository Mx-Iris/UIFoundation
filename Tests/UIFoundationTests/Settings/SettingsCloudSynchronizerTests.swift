#if Settings

import Foundation
import Observation
import OSToolbox
import Testing

@testable import UIFoundationSettings

/// A storage whose "disk" the test rewrites behind the store's back, and whose
/// external change stream the test drives by hand. Writes made through
/// `replaceStoredData(_:)` stand for another process.
private final class SynchronizerTestStorage: SettingsStorage {
    private struct State {
        var storedData: Data?
        var saveCount = 0
        var continuation: AsyncStream<Void>.Continuation?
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

    func makeExternalChangeStream() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        state.withLock { $0.continuation = continuation }
        return stream
    }

    /// Another process writing the file. Reports nothing by itself.
    func replaceStoredData(_ data: Data) {
        state.withLock { $0.storedData = data }
    }

    /// Yields one element on the stream the store is listening to.
    func reportExternalChange() {
        state.withLock { $0.continuation }?.yield()
    }
}

/// A model with two branches synchronized through iCloud and one kept on
/// this device.
@Observable
@SettingsModel
private final class SynchronizedSettings {
    struct Appearance: Codable, Equatable {
        var theme = "light"
        var fontSize = 13
    }

    struct General: Codable, Equatable {
        var opensAtLogin = false
    }

    struct WindowState: Codable, Equatable {
        var width = 800
    }

    @CloudSynchronized var appearance = Appearance()
    @CloudSynchronized var general = General()
    var windowState = WindowState()

    init(appearance: Appearance = Appearance(), general: General = General(), windowState: WindowState = WindowState()) {
        self.appearance = appearance
        self.general = general
        self.windowState = windowState
    }

    private enum CodingKeys: String, CodingKey {
        case appearance
        case general
        case windowState
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appearance = try container.decode(Appearance.self, forKey: .appearance)
        general = try container.decode(General.self, forKey: .general)
        windowState = try container.decode(WindowState.self, forKey: .windowState)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(appearance, forKey: .appearance)
        try container.encode(general, forKey: .general)
        try container.encode(windowState, forKey: .windowState)
    }
}

/// A model with a property table but no branch marked for synchronization.
@Observable
@SettingsModel
private final class UnsynchronizedSettings {
    var windowState = SynchronizedSettings.WindowState()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case windowState
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        windowState = try container.decode(SynchronizedSettings.WindowState.self, forKey: .windowState)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(windowState, forKey: .windowState)
    }
}

private let appearanceKey = "SynchronizedSettings.appearance"
private let generalKey = "SynchronizedSettings.general"

/// A branch's encoding as the synchronizer uploads it: sorted keys.
private func cloudEncoding(of branch: some Encodable) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(branch)
}

/// The file another process — or an earlier launch — would have written.
private func storedSettings(
    appearance: SynchronizedSettings.Appearance = SynchronizedSettings.Appearance(),
    general: SynchronizedSettings.General = SynchronizedSettings.General(),
    windowState: SynchronizedSettings.WindowState = SynchronizedSettings.WindowState()
) throws -> Data {
    try JSONEncoder().encode(SynchronizedSettings(appearance: appearance, general: general, windowState: windowState))
}

/// Bytes no build of `SynchronizedSettings` can decode.
private let undecodableData = Data("{\"written by\": \"a later build\"}".utf8)

/// Short, so tests that wait for a save do not drag.
private let shortAutoSaveDelay = Duration.milliseconds(40)

/// Long enough that an edit is never auto-saved while the test runs.
private let longAutoSaveDelay = Duration.seconds(30)

/// Polls instead of sleeping a fixed span: the store's work runs on the main
/// actor, which other suites keep busy in a full run.
@MainActor
private func waitUntil(
    timeLimit: Duration = .seconds(3),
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
    storage: SynchronizerTestStorage,
    keyValueStore: InMemoryCloudKeyValueStore,
    autoSaveDelay: Duration = longAutoSaveDelay
) -> SettingsStore<SynchronizedSettings> {
    SettingsStore(
        defaultValue: SynchronizedSettings(),
        storage: storage,
        autoSaveDelay: autoSaveDelay,
        cloudSynchronization: SettingsCloudSynchronization(cloudKeyValueStore: keyValueStore, keyPrefix: nil)
    )
}

@MainActor
@Suite("SettingsStore cloud synchronization")
struct SettingsCloudSynchronizerTests {
    // MARK: - Starting

    @Test(
        "synchronization starts after the first load that reads the file or finds none, once",
        arguments: [false, true]
    )
    func synchronizationStartsAfterASuccessfulLoad(fileExists: Bool) async throws {
        let storage = SynchronizerTestStorage(initialData: fileExists ? try storedSettings() : nil)
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)

        #expect(keyValueStore.streamCreationCount == 0, "synchronization started before the store loaded")
        #expect(keyValueStore.events.isEmpty)

        let outcome = await store.load()
        if fileExists {
            guard case .loaded = outcome else { Issue.record("expected .loaded, got \(outcome)"); return }
        } else {
            guard case .noStoredData = outcome else { Issue.record("expected .noStoredData, got \(outcome)"); return }
        }

        #expect(keyValueStore.streamCreationCount == 1, "the store does not listen for iCloud changes")
        #expect(keyValueStore.events.first == .synchronize, "the store did not synchronize before reconciling")
        #expect(Set(keyValueStore.writtenKeys) == [appearanceKey, generalKey])

        keyValueStore.removeRecordedEvents()
        await store.load()
        #expect(keyValueStore.streamCreationCount == 1, "a second load started synchronization again")
        #expect(keyValueStore.events.isEmpty)
    }

    @Test("the synchronous load starts synchronization too")
    func synchronousLoadStartsSynchronization() throws {
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: SynchronizerTestStorage(initialData: try storedSettings()), keyValueStore: keyValueStore)

        let loadWithoutSuspending: () -> SettingsStore<SynchronizedSettings>.LoadOutcome = store.load
        _ = loadWithoutSuspending()

        #expect(keyValueStore.streamCreationCount == 1)
        #expect(Set(keyValueStore.writtenKeys) == [appearanceKey, generalKey])
    }

    enum SavingResumption: CaseIterable, Sendable {
        case resumeSaving
        case laterSuccessfulLoad
        case readableFileReadBack
    }

    @Test(
        "a failed load leaves synchronization off until saving resumes",
        arguments: SavingResumption.allCases
    )
    func synchronizationWaitsWhileSavingIsSuspended(resumption: SavingResumption) async throws {
        let storage = SynchronizerTestStorage(initialData: undecodableData)
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)

        let outcome = await store.load()
        guard case .failed = outcome else { Issue.record("expected .failed, got \(outcome)"); return }
        #expect(store.isSavingSuspended)
        #expect(keyValueStore.streamCreationCount == 0, "synchronization started while saving is suspended")
        #expect(keyValueStore.events.isEmpty)

        let readableAppearance = SynchronizedSettings.Appearance(theme: "dark", fontSize: 15)
        switch resumption {
        case .resumeSaving:
            store.resumeSaving()
        case .laterSuccessfulLoad:
            storage.replaceStoredData(try storedSettings(appearance: readableAppearance))
            await store.load()
        case .readableFileReadBack:
            storage.replaceStoredData(try storedSettings(appearance: readableAppearance))
            storage.reportExternalChange()
            #expect(await waitUntil { !store.isSavingSuspended }, "the readable file was never read back")
        }

        #expect(!store.isSavingSuspended)
        #expect(keyValueStore.streamCreationCount == 1, "synchronization did not start once saving resumed")
        #expect(Set(keyValueStore.writtenKeys) == [appearanceKey, generalKey])
        if resumption != .resumeSaving {
            #expect(keyValueStore.values[appearanceKey] == (try cloudEncoding(of: readableAppearance)))
        }
    }

    // MARK: - Reconciling at start

    @Test("at start, a branch missing from iCloud uploads the local value and a matching one is left alone")
    func missingCloudKeyUploadsTheLocalValue() async throws {
        let localAppearance = SynchronizedSettings.Appearance(theme: "dark", fontSize: 15)
        let localGeneral = SynchronizedSettings.General(opensAtLogin: true)
        let storage = SynchronizerTestStorage(initialData: try storedSettings(appearance: localAppearance, general: localGeneral))
        let keyValueStore = InMemoryCloudKeyValueStore(values: [generalKey: try cloudEncoding(of: localGeneral)])
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)

        await store.load()

        #expect(keyValueStore.writtenKeys == [appearanceKey], "only the missing key should be written")
        let uploaded = try #require(keyValueStore.values[appearanceKey])
        #expect(uploaded == (try cloudEncoding(of: localAppearance)), "the upload is not the branch's sorted-keys encoding")
        #expect(try JSONDecoder().decode(SynchronizedSettings.Appearance.self, from: uploaded) == localAppearance)
    }

    @Test("at start, a branch whose iCloud value differs is never overwritten with the local one")
    func differingCloudValueIsNotOverwrittenAtStart() async throws {
        let cloudAppearance = try cloudEncoding(of: SynchronizedSettings.Appearance(theme: "from another device", fontSize: 20))
        let keyValueStore = InMemoryCloudKeyValueStore(values: [appearanceKey: cloudAppearance])
        let store = makeStore(storage: SynchronizerTestStorage(initialData: try storedSettings()), keyValueStore: keyValueStore)

        await store.load()

        #expect(!keyValueStore.writtenKeys.contains(appearanceKey))
        #expect(keyValueStore.values[appearanceKey] == cloudAppearance)
    }

    // MARK: - Uploading

    @Test("an auto-save uploads the synchronized branches that changed, and only those")
    func savedChangeUploadsOnlyChangedBranches() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore, autoSaveDelay: shortAutoSaveDelay)
        await store.load()
        keyValueStore.removeRecordedEvents()

        let editedAppearance = SynchronizedSettings.Appearance(theme: "dark", fontSize: 17)
        store.value.appearance = editedAppearance
        store.value.windowState.width = 1200
        #expect(keyValueStore.events.isEmpty, "an edit was uploaded before it was saved")

        #expect(await waitUntil { storage.saveCount == 1 }, "the edit was never auto-saved")
        #expect(keyValueStore.events == [.set(key: appearanceKey, data: try cloudEncoding(of: editedAppearance))])

        // Nothing changed since: saving again uploads nothing.
        keyValueStore.removeRecordedEvents()
        try await store.save()
        #expect(keyValueStore.events.isEmpty, "an unchanged branch was uploaded again")

        // The other branch alone.
        store.value.general.opensAtLogin = true
        try await store.save()
        #expect(keyValueStore.writtenKeys == [generalKey])
    }

    @Test("a branch not marked for synchronization never reaches iCloud")
    func unmarkedBranchIsNeverUploaded() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings(windowState: .init(width: 640)))
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore, autoSaveDelay: shortAutoSaveDelay)

        await store.load()
        store.value.windowState.width = 1024
        #expect(await waitUntil { storage.saveCount == 1 })
        store.value.windowState.width = 1280
        try await store.save()
        store.value.windowState.width = 1440
        let saveWithoutSuspending: () throws -> Void = store.save
        try saveWithoutSuspending()
        storage.replaceStoredData(try storedSettings(windowState: .init(width: 333)))
        storage.reportExternalChange()
        #expect(await waitUntil { store.value.windowState.width == 333 })

        #expect(!keyValueStore.values.keys.contains { $0.hasSuffix("windowState") })
        #expect(!keyValueStore.writtenKeys.contains { $0.hasSuffix("windowState") })
        #expect(Set(keyValueStore.writtenKeys) == [appearanceKey, generalKey], "only the start-up uploads were expected")
    }

    @Test("the synchronous save uploads first, then asks iCloud to synchronize")
    func terminationFlushSynchronizesAfterUploading() async throws {
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: SynchronizerTestStorage(initialData: try storedSettings()), keyValueStore: keyValueStore)
        await store.load()
        keyValueStore.removeRecordedEvents()

        let editedGeneral = SynchronizedSettings.General(opensAtLogin: true)
        store.value.general = editedGeneral
        let saveWithoutSuspending: () throws -> Void = store.save
        try saveWithoutSuspending()

        #expect(keyValueStore.events == [
            .set(key: generalKey, data: try cloudEncoding(of: editedGeneral)),
            .synchronize,
        ])
    }

    @Test("a synchronized branch another process wrote to the file is uploaded once read back")
    func branchAdoptedFromAnExternalFileChangeIsUploaded() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()
        keyValueStore.removeRecordedEvents()

        let externalAppearance = SynchronizedSettings.Appearance(theme: "written by another process", fontSize: 11)
        storage.replaceStoredData(try storedSettings(appearance: externalAppearance, windowState: .init(width: 500)))
        storage.reportExternalChange()

        #expect(await waitUntil { store.value.appearance == externalAppearance }, "the external change was never read back")
        #expect(keyValueStore.events == [.set(key: appearanceKey, data: try cloudEncoding(of: externalAppearance))])
        #expect(storage.saveCount == 0, "reading back an external change should not write the file")
    }

    @Test("saves before the first load upload nothing")
    func saveBeforeLoadUploadsNothing() throws {
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: SynchronizerTestStorage(), keyValueStore: keyValueStore)

        store.value.appearance.theme = "dark"
        let saveWithoutSuspending: () throws -> Void = store.save
        try saveWithoutSuspending()

        #expect(keyValueStore.events.isEmpty)
        #expect(keyValueStore.streamCreationCount == 0)
    }

    // MARK: - Checks at construction

    @Test("keys are measured in UTF-16 code units against a limit of 128")
    func keyLengthLimitCountsUTF16CodeUnits() {
        typealias Synchronizer = SettingsCloudSynchronizer<SynchronizedSettings>

        #expect(Synchronizer.maximumKeyLength == 128)
        #expect(Synchronizer.isWithinKeyLengthLimit(String(repeating: "k", count: 128)))
        #expect(!Synchronizer.isWithinKeyLengthLimit(String(repeating: "k", count: 129)))
        // Each of these takes two UTF-16 code units: 64 fit, 65 do not.
        #expect(Synchronizer.isWithinKeyLengthLimit(String(repeating: "😀", count: 64)))
        #expect(!Synchronizer.isWithinKeyLengthLimit(String(repeating: "😀", count: 65)))
    }

    @Test("a key that fits — prefix plus branch name at 128 — constructs")
    func keyAtTheLimitConstructs() {
        // "appearance" is the longer branch name: 118 + 10 = 128.
        let store = SettingsStore(
            defaultValue: SynchronizedSettings(),
            storage: SynchronizerTestStorage(),
            cloudSynchronization: SettingsCloudSynchronization(
                cloudKeyValueStore: InMemoryCloudKeyValueStore(),
                keyPrefix: String(repeating: "k", count: 118)
            )
        )
        #expect(store.value.appearance == SynchronizedSettings.Appearance())
    }

    @Test("a key longer than 128 UTF-16 code units stops the process at construction")
    func tooLongKeyStopsAtConstruction() async {
        await #expect(processExitsWith: .failure) {
            await MainActor.run {
                // 119 + "appearance" = 129.
                _ = SettingsStore(
                    defaultValue: SynchronizedSettings(),
                    storage: SynchronizerTestStorage(),
                    cloudSynchronization: SettingsCloudSynchronization(
                        cloudKeyValueStore: InMemoryCloudKeyValueStore(),
                        keyPrefix: String(repeating: "k", count: 119)
                    )
                )
            }
        }
    }

    @Test("synchronization turned on for a model with no synchronized branch is reported once, and does nothing")
    func enabledWithoutSynchronizedBranchesLogsOnce() async throws {
        let keyValueStore = InMemoryCloudKeyValueStore()
        let storage = SynchronizerTestStorage()
        let store = SettingsStore(
            defaultValue: UnsynchronizedSettings(),
            storage: storage,
            autoSaveDelay: longAutoSaveDelay,
            cloudSynchronization: SettingsCloudSynchronization(cloudKeyValueStore: keyValueStore, keyPrefix: nil)
        )
        #expect(store.reportedMissingSynchronizedBranchCount == 1)

        await store.load()
        store.value.windowState.width = 900
        try await store.save()
        await store.load()

        #expect(store.reportedMissingSynchronizedBranchCount == 1, "reported more than once")
        #expect(keyValueStore.streamCreationCount == 0)
        #expect(keyValueStore.events.isEmpty)

        // Neither a disabled store nor one with a synchronized branch reports.
        let disabledStore = SettingsStore(defaultValue: UnsynchronizedSettings(), storage: SynchronizerTestStorage())
        #expect(disabledStore.reportedMissingSynchronizedBranchCount == 0)
        let synchronizedStore = makeStore(storage: SynchronizerTestStorage(), keyValueStore: InMemoryCloudKeyValueStore())
        #expect(synchronizedStore.reportedMissingSynchronizedBranchCount == 0)
    }
}

#endif
