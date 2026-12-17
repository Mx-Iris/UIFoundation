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

/// What the storage's "disk" holds now, decoded.
private func storedValue(of storage: SynchronizerTestStorage) throws -> SynchronizedSettings {
    try JSONDecoder().decode(SynchronizedSettings.self, from: storage.load())
}

/// Bytes no build of `SynchronizedSettings` can decode.
private let undecodableData = Data("{\"written by\": \"a later build\"}".utf8)

/// Short, so tests that wait for a save do not drag.
private let shortAutoSaveDelay = Duration.milliseconds(40)

/// Long enough that an edit is never auto-saved while the test runs.
private let longAutoSaveDelay = Duration.seconds(30)

/// Polls instead of sleeping a fixed span: the store's work runs on the main
/// actor, which other suites keep busy in a full run.
///
/// Generous for the reason given at `SettingsStoreExternalChangeTests`'
/// `waitUntil`: the window suites keep the main thread rendering for most of a
/// full run, and three seconds ran out there. A wait that succeeds returns as
/// soon as its condition holds.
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
        // Without a file the branches hold only the defaults, which must not
        // be uploaded before iCloud's first download can arrive.
        #expect(Set(keyValueStore.writtenKeys) == (fileExists ? [appearanceKey, generalKey] : []))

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
        guard resumption == .resumeSaving else {
            #expect(Set(keyValueStore.writtenKeys) == [appearanceKey, generalKey])
            #expect(keyValueStore.values[appearanceKey] == (try cloudEncoding(of: readableAppearance)))
            return
        }
        // The defaults in memory never reached the local file, so they do not
        // reach iCloud either; the first write uploads what it changed.
        #expect(keyValueStore.writtenKeys.isEmpty, "defaults that never reached the local file were uploaded")
        keyValueStore.removeRecordedEvents()
        let editedAppearance = SynchronizedSettings.Appearance(theme: "edited after resuming", fontSize: 16)
        store.value.appearance = editedAppearance
        try await store.save()
        #expect(keyValueStore.events == [.set(key: appearanceKey, data: try cloudEncoding(of: editedAppearance))])
    }

    @Test("a device with no settings file uploads nothing at start, and its first saved edit uploads only the branch it changed")
    func newDeviceDoesNotUploadDefaultsAtStart() async throws {
        let storage = SynchronizerTestStorage()
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)

        let outcome = await store.load()
        guard case .noStoredData = outcome else { Issue.record("expected .noStoredData, got \(outcome)"); return }
        #expect(keyValueStore.streamCreationCount == 1, "synchronization did not start")
        #expect(keyValueStore.writtenKeys.isEmpty, "the defaults were uploaded before iCloud's first download could arrive")

        keyValueStore.removeRecordedEvents()
        let editedAppearance = SynchronizedSettings.Appearance(theme: "edited on the new device", fontSize: 16)
        store.value.appearance = editedAppearance
        try await store.save()
        #expect(
            keyValueStore.events == [.set(key: appearanceKey, data: try cloudEncoding(of: editedAppearance))],
            "the edited branch was not uploaded, or an untouched default was uploaded with it"
        )
    }

    @Test("a device with a settings file uploads at start each branch iCloud lacks, with the file's value")
    func deviceWithAStoredFileUploadsMissingKeysAtStart() async throws {
        let localAppearance = SynchronizedSettings.Appearance(theme: "customized", fontSize: 15)
        let localGeneral = SynchronizedSettings.General(opensAtLogin: true)
        let storage = SynchronizerTestStorage(initialData: try storedSettings(appearance: localAppearance, general: localGeneral))
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)

        await store.load()

        #expect(Set(keyValueStore.writtenKeys) == [appearanceKey, generalKey])
        #expect(keyValueStore.values[appearanceKey] == (try cloudEncoding(of: localAppearance)))
        #expect(keyValueStore.values[generalKey] == (try cloudEncoding(of: localGeneral)))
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

    @Test("at start, a branch whose iCloud value differs takes the iCloud value and writes it to the file, without uploading it back")
    func startReconcileAdoptsADifferingCloudValue() async throws {
        let cloudAppearance = SynchronizedSettings.Appearance(theme: "from another device", fontSize: 20)
        let cloudData = try cloudEncoding(of: cloudAppearance)
        let keyValueStore = InMemoryCloudKeyValueStore(values: [appearanceKey: cloudData])
        let storage = SynchronizerTestStorage(initialData: try storedSettings(windowState: .init(width: 640)))
        let store = makeStore(storage: storage, keyValueStore: keyValueStore, autoSaveDelay: shortAutoSaveDelay)

        await store.load()

        #expect(store.value.appearance == cloudAppearance, "the iCloud value was not adopted at start")
        #expect(store.value.windowState.width == 640)
        #expect(await waitUntil { storage.saveCount == 1 }, "the adopted value was never written to the file")
        #expect(try storedValue(of: storage).appearance == cloudAppearance)
        #expect(!keyValueStore.writtenKeys.contains(appearanceKey), "the local value was written over iCloud's")
        #expect(keyValueStore.values[appearanceKey] == cloudData)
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

    // MARK: - Downloading

    @Test("another device's change to a branch not changed here is adopted and written to the file")
    func serverChangeAdoptsACleanBranchAndSavesItLocally() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings(windowState: .init(width: 640)))
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore, autoSaveDelay: shortAutoSaveDelay)
        await store.load()

        let remoteAppearance = SynchronizedSettings.Appearance(theme: "from another device", fontSize: 21)
        keyValueStore.replaceValue(try cloudEncoding(of: remoteAppearance), forKey: appearanceKey)
        // A key of no synchronized branch is ignored, even one under the prefix.
        let unrelatedKey = "SynchronizedSettings.windowState"
        keyValueStore.replaceValue(try cloudEncoding(of: SynchronizedSettings.WindowState(width: 1)), forKey: unrelatedKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey, unrelatedKey]))

        #expect(await waitUntil { store.value.appearance == remoteAppearance }, "another device's change was never adopted")
        #expect(await waitUntil { storage.saveCount == 1 }, "the adopted value was never written to the file")
        let stored = try storedValue(of: storage)
        #expect(stored.appearance == remoteAppearance)
        #expect(stored.windowState.width == 640)
        #expect(store.value.windowState.width == 640, "a key of no synchronized branch was applied")
    }

    @Test("another device's change to a branch changed here and not yet written keeps the local value, which uploads once saved")
    func serverChangeKeepsADirtyBranch() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()

        let localAppearance = SynchronizedSettings.Appearance(theme: "edited here", fontSize: 14)
        store.value.appearance = localAppearance
        let remoteGeneral = SynchronizedSettings.General(opensAtLogin: true)
        keyValueStore.replaceValue(try cloudEncoding(of: SynchronizedSettings.Appearance(theme: "from another device", fontSize: 21)), forKey: appearanceKey)
        keyValueStore.replaceValue(try cloudEncoding(of: remoteGeneral), forKey: generalKey)
        keyValueStore.removeRecordedEvents()
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey, generalKey]))

        // The clean branch in the same change shows that the change was handled.
        #expect(await waitUntil { store.value.general == remoteGeneral }, "the change was never handled")
        #expect(store.value.appearance == localAppearance, "an unsaved local edit was replaced")

        try await store.save()
        #expect(keyValueStore.events == [.set(key: appearanceKey, data: try cloudEncoding(of: localAppearance))])
    }

    @Test("an adopted value is not uploaded back once written to the file")
    func adoptedValueIsNotUploadedBack() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore, autoSaveDelay: shortAutoSaveDelay)
        await store.load()
        keyValueStore.removeRecordedEvents()

        let remoteGeneral = SynchronizedSettings.General(opensAtLogin: true)
        keyValueStore.replaceValue(try cloudEncoding(of: remoteGeneral), forKey: generalKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [generalKey]))

        #expect(await waitUntil { storage.saveCount == 1 }, "the adopted value was never written to the file")
        #expect(try storedValue(of: storage).general == remoteGeneral)
        try await store.save()
        #expect(keyValueStore.events.isEmpty, "the downloaded value was uploaded back")
    }

    @Test("a second change from another device before the first is saved is adopted too")
    func secondServerChangeBeforeTheSaveIsAdopted() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()

        let firstAppearance = SynchronizedSettings.Appearance(theme: "first", fontSize: 15)
        keyValueStore.replaceValue(try cloudEncoding(of: firstAppearance), forKey: appearanceKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey]))
        #expect(await waitUntil { store.value.appearance == firstAppearance })

        // The first value is still unwritten: the store's auto-save delay is long.
        let secondAppearance = SynchronizedSettings.Appearance(theme: "second", fontSize: 16)
        keyValueStore.replaceValue(try cloudEncoding(of: secondAppearance), forKey: appearanceKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey]))
        #expect(await waitUntil { store.value.appearance == secondAppearance }, "a downloaded value awaiting its write was mistaken for a local edit")
    }

    @Test("a file change read back while an adopted value awaits its write does not upload the old value")
    func externalFileChangeWhileAnAdoptionAwaitsItsWriteUploadsNothingStale() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()

        let remoteAppearance = SynchronizedSettings.Appearance(theme: "from another device", fontSize: 21)
        let remoteData = try cloudEncoding(of: remoteAppearance)
        keyValueStore.replaceValue(remoteData, forKey: appearanceKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey]))
        #expect(await waitUntil { store.value.appearance == remoteAppearance })
        keyValueStore.removeRecordedEvents()

        // Another process changes only the unsynchronized branch.
        storage.replaceStoredData(try storedSettings(windowState: .init(width: 500)))
        storage.reportExternalChange()
        #expect(await waitUntil { store.value.windowState.width == 500 }, "the file change was never read back")

        #expect(store.value.appearance == remoteAppearance)
        #expect(!keyValueStore.writtenKeys.contains(appearanceKey), "the file's old value was uploaded over the one just downloaded")
        #expect(keyValueStore.values[appearanceKey] == remoteData)
    }

    @Test("a later load while an adopted value awaits its write does not upload the file's older value, and adopts the iCloud value again")
    func laterLoadAfterAnAdoptionDoesNotUploadTheFilesOlderValue() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()

        let remoteAppearance = SynchronizedSettings.Appearance(theme: "from another device", fontSize: 21)
        let remoteData = try cloudEncoding(of: remoteAppearance)
        keyValueStore.replaceValue(remoteData, forKey: appearanceKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey]))
        #expect(await waitUntil { store.value.appearance == remoteAppearance })
        // The store's auto-save delay is long, so the adoption is still unwritten.
        #expect(storage.saveCount == 0)
        keyValueStore.removeRecordedEvents()

        // The host loads again — say, to resume — and the file still holds
        // the value from before the adoption.
        await store.load()

        // The write the adoption scheduled; an auto-save takes the same path.
        try await store.save()

        #expect(!keyValueStore.writtenKeys.contains(appearanceKey), "the file's older value was uploaded over the other device's newer one")
        #expect(keyValueStore.values[appearanceKey] == remoteData)
        #expect(store.value.appearance == remoteAppearance, "the load dropped the other device's value and nothing adopted it again")
        #expect(try storedValue(of: storage).appearance == remoteAppearance)
    }

    @Test("the first download from iCloud reconciles every branch, named in the change or not")
    func initialSyncChangeReconcilesEveryBranch() async throws {
        let localGeneral = SynchronizedSettings.General(opensAtLogin: true)
        let storage = SynchronizerTestStorage(initialData: try storedSettings(general: localGeneral, windowState: .init(width: 640)))
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore, autoSaveDelay: shortAutoSaveDelay)
        await store.load()
        keyValueStore.removeRecordedEvents()

        // The download brings iCloud's own appearance, which the change does
        // not name, and drops the general written while it was in progress.
        let remoteAppearance = SynchronizedSettings.Appearance(theme: "downloaded", fontSize: 18)
        keyValueStore.replaceValue(try cloudEncoding(of: remoteAppearance), forKey: appearanceKey)
        keyValueStore.replaceValue(nil, forKey: generalKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .initialSyncChange, changedKeys: [generalKey]))

        #expect(await waitUntil { store.value.appearance == remoteAppearance }, "a branch the change did not name was not reconciled")
        #expect(keyValueStore.events == [.set(key: generalKey, data: try cloudEncoding(of: localGeneral))], "the write the download dropped was not made again, or something else was uploaded")
        #expect(await waitUntil { storage.saveCount == 1 })
        let stored = try storedValue(of: storage)
        #expect(stored.appearance == remoteAppearance)
        #expect(stored.general == localGeneral)
        #expect(stored.windowState.width == 640)
    }

    @Test("an account change reconciles every branch: adopts what iCloud has, uploads what it lacks")
    func accountChangeReconcilesAndUploadsMissingKeys() async throws {
        try await expectFullReconcile(after: .accountChange)
    }

    @Test(
        "a change for a reason not recognized, or for none, reconciles every branch as an account change does",
        arguments: [
            CloudKeyValueStoreChange.Reason.unrecognized(rawValue: 99),
            .unrecognized(rawValue: nil),
        ]
    )
    func unrecognizedReasonReconcilesEveryBranch(reason: CloudKeyValueStoreChange.Reason) async throws {
        try await expectFullReconcile(after: reason)
    }

    /// Replaces iCloud's content — its own appearance, no general — and
    /// posts a change for `reason` naming no key: the store must adopt the
    /// one and upload the other.
    private func expectFullReconcile(after reason: CloudKeyValueStoreChange.Reason) async throws {
        let localGeneral = SynchronizedSettings.General(opensAtLogin: true)
        let storage = SynchronizerTestStorage(initialData: try storedSettings(general: localGeneral))
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore, autoSaveDelay: shortAutoSaveDelay)
        await store.load()
        #expect(Set(keyValueStore.writtenKeys) == [appearanceKey, generalKey])

        // The new account's store: its own appearance, no general.
        let accountAppearance = SynchronizedSettings.Appearance(theme: "the other account's", fontSize: 12)
        keyValueStore.replaceValue(try cloudEncoding(of: accountAppearance), forKey: appearanceKey)
        keyValueStore.replaceValue(nil, forKey: generalKey)
        keyValueStore.removeRecordedEvents()
        // No changed keys: the reconcile covers every branch regardless.
        keyValueStore.post(CloudKeyValueStoreChange(reason: reason, changedKeys: []))

        #expect(await waitUntil { store.value.appearance == accountAppearance }, "iCloud's value was not adopted")
        #expect(keyValueStore.events == [.set(key: generalKey, data: try cloudEncoding(of: localGeneral))], "the key iCloud lacks was not uploaded, or something else was")
        #expect(await waitUntil { storage.saveCount == 1 })
        #expect(try storedValue(of: storage).appearance == accountAppearance)
        #expect(store.value.general == localGeneral)
    }

    @Test("a change from another device while saving is suspended waits, and is reconciled once saving resumes")
    func serverChangeWhileSavingIsSuspendedWaitsForResumption() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore, autoSaveDelay: shortAutoSaveDelay)
        await store.load()

        storage.replaceStoredData(undecodableData)
        storage.reportExternalChange()
        #expect(await waitUntil { store.isSavingSuspended }, "the undecodable file was never read back")

        let remoteAppearance = SynchronizedSettings.Appearance(theme: "from another device", fontSize: 21)
        keyValueStore.replaceValue(try cloudEncoding(of: remoteAppearance), forKey: appearanceKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey]))
        #expect(!(await waitUntil(timeLimit: .milliseconds(300)) { store.value.appearance == remoteAppearance }), "a value was adopted that could not be saved")
        #expect(storage.saveCount == 0)

        store.resumeSaving()

        #expect(store.value.appearance == remoteAppearance, "resuming saving did not reconcile the change it held back")
        #expect(await waitUntil { storage.saveCount == 1 })
        #expect(try storedValue(of: storage).appearance == remoteAppearance)
    }

    @Test("a local edit reverted after another device's change was kept over it is uploaded once saved")
    func revertedLocalEditAfterAKeptCloudChangeIsUploaded() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()

        store.value.appearance = SynchronizedSettings.Appearance(theme: "edited here", fontSize: 14)
        let remoteGeneral = SynchronizedSettings.General(opensAtLogin: true)
        keyValueStore.replaceValue(try cloudEncoding(of: SynchronizedSettings.Appearance(theme: "from another device", fontSize: 21)), forKey: appearanceKey)
        keyValueStore.replaceValue(try cloudEncoding(of: remoteGeneral), forKey: generalKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey, generalKey]))
        // The clean branch in the same change shows that the change was handled.
        #expect(await waitUntil { store.value.general == remoteGeneral }, "the change was never handled")

        // Back to what the file holds, before the edit was ever saved.
        let fileAppearance = SynchronizedSettings.Appearance()
        store.value.appearance = fileAppearance
        keyValueStore.removeRecordedEvents()
        try await store.save()

        #expect(
            keyValueStore.events == [.set(key: appearanceKey, data: try cloudEncoding(of: fileAppearance))],
            "the reverted value was not uploaded over the other device's, so the devices disagree for good"
        )
    }

    @Test("an edit made after an adoption keeps the file's older value off iCloud when another process's write is read back")
    func editAfterAnAdoptionDoesNotUploadTheFilesOlderValueOnAReload() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()

        let remoteAppearance = SynchronizedSettings.Appearance(theme: "from another device", fontSize: 21)
        let remoteData = try cloudEncoding(of: remoteAppearance)
        keyValueStore.replaceValue(remoteData, forKey: appearanceKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey]))
        #expect(await waitUntil { store.value.appearance == remoteAppearance })

        // Edited here before the adoption was written.
        let editedAppearance = SynchronizedSettings.Appearance(theme: "edited here", fontSize: 14)
        store.value.appearance = editedAppearance
        keyValueStore.removeRecordedEvents()

        // Another process changes only the unsynchronized branch.
        storage.replaceStoredData(try storedSettings(windowState: .init(width: 500)))
        storage.reportExternalChange()
        #expect(await waitUntil { store.value.windowState.width == 500 }, "the file change was never read back")

        #expect(store.value.appearance == editedAppearance)
        #expect(!keyValueStore.writtenKeys.contains(appearanceKey), "the file's older value was uploaded over the one just downloaded")
        #expect(keyValueStore.values[appearanceKey] == remoteData)

        // The edit uploads once its own write settles it.
        try await store.save()
        #expect(keyValueStore.values[appearanceKey] == (try cloudEncoding(of: editedAppearance)))
    }

    @Test("a reconcile that finds iCloud holding the local value lifts the unreadable mark")
    func reconcileWithAnEqualCloudValueClearsTheUnreadableMark() async throws {
        let localAppearance = SynchronizedSettings.Appearance(theme: "local", fontSize: 14)
        let storage = SynchronizerTestStorage(initialData: try storedSettings(appearance: localAppearance))
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()
        let synchronizer = try #require(store.cloudSynchronizer)

        keyValueStore.replaceValue(undecodableData, forKey: appearanceKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey]))
        #expect(await waitUntil { synchronizer.unreadableBranchNames == ["appearance"] }, "the undecodable value was never noticed")

        keyValueStore.replaceValue(try cloudEncoding(of: localAppearance), forKey: appearanceKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .accountChange, changedKeys: []))
        #expect(await waitUntil { synchronizer.unreadableBranchNames.isEmpty }, "iCloud holding the local value did not lift the mark")

        let editedAppearance = SynchronizedSettings.Appearance(theme: "edited afterwards", fontSize: 19)
        store.value.appearance = editedAppearance
        try await store.save()
        #expect(keyValueStore.values[appearanceKey] == (try cloudEncoding(of: editedAppearance)), "uploads did not resume once the mark was lifted")
    }

    @Test("a reconcile sees another device's revert while an adopted value awaits its write")
    func reconcileSeesARevertWhileAnAdoptionAwaitsItsWrite() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()

        let remoteAppearance = SynchronizedSettings.Appearance(theme: "from another device", fontSize: 21)
        keyValueStore.replaceValue(try cloudEncoding(of: remoteAppearance), forKey: appearanceKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey]))
        #expect(await waitUntil { store.value.appearance == remoteAppearance })

        // The other device goes back to the value this file still holds; the
        // reconcile that reads it names no key.
        let fileAppearance = SynchronizedSettings.Appearance()
        let fileAppearanceData = try cloudEncoding(of: fileAppearance)
        let remoteGeneral = SynchronizedSettings.General(opensAtLogin: true)
        keyValueStore.replaceValue(fileAppearanceData, forKey: appearanceKey)
        keyValueStore.replaceValue(try cloudEncoding(of: remoteGeneral), forKey: generalKey)
        keyValueStore.removeRecordedEvents()
        keyValueStore.post(CloudKeyValueStoreChange(reason: .accountChange, changedKeys: []))
        // The other branch shows that the reconcile ran.
        #expect(await waitUntil { store.value.general == remoteGeneral }, "the change was never handled")

        #expect(store.value.appearance == fileAppearance, "the revert was missed: memory still holds the adoption it undid")
        try await store.save()
        #expect(!keyValueStore.writtenKeys.contains(appearanceKey), "the undone adoption was uploaded over the revert")
        #expect(keyValueStore.values[appearanceKey] == fileAppearanceData)
    }

    @Test("a reconcile that finds a key missing while its branch holds an edit not yet written leaves the file's older value off iCloud; the edit uploads once saved")
    func reconcileDoesNotUploadAnOlderFileValueForAMissingKeyWhileAnEditIsUnwritten() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()

        // Edited here; the store's auto-save delay is long, so it stays unwritten.
        let editedAppearance = SynchronizedSettings.Appearance(theme: "edited here", fontSize: 14)
        store.value.appearance = editedAppearance

        // The new account's store lacks the edited branch's key.
        let remoteGeneral = SynchronizedSettings.General(opensAtLogin: true)
        keyValueStore.replaceValue(nil, forKey: appearanceKey)
        keyValueStore.replaceValue(try cloudEncoding(of: remoteGeneral), forKey: generalKey)
        keyValueStore.removeRecordedEvents()
        keyValueStore.post(CloudKeyValueStoreChange(reason: .accountChange, changedKeys: []))
        // The other branch shows that the reconcile ran.
        #expect(await waitUntil { store.value.general == remoteGeneral }, "the change was never handled")

        #expect(store.value.appearance == editedAppearance)
        #expect(!keyValueStore.writtenKeys.contains(appearanceKey), "the file's older value was uploaded while a newer edit was unwritten")

        try await store.save()
        #expect(
            keyValueStore.events == [.set(key: appearanceKey, data: try cloudEncoding(of: editedAppearance))],
            "the edit did not fill the missing key once written, or something else was uploaded"
        )
    }

    @Test("a reconcile that finds a key missing while an adopted value awaits its write leaves the pre-adoption value off iCloud; the adopted value fills the key once written")
    func reconcileDoesNotUploadThePreAdoptionValueForAMissingKeyWhileTheAdoptionIsUnwritten() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()

        let remoteAppearance = SynchronizedSettings.Appearance(theme: "from another device", fontSize: 21)
        keyValueStore.replaceValue(try cloudEncoding(of: remoteAppearance), forKey: appearanceKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey]))
        #expect(await waitUntil { store.value.appearance == remoteAppearance })

        // The adoption is still unwritten when the key disappears.
        let remoteGeneral = SynchronizedSettings.General(opensAtLogin: true)
        keyValueStore.replaceValue(nil, forKey: appearanceKey)
        keyValueStore.replaceValue(try cloudEncoding(of: remoteGeneral), forKey: generalKey)
        keyValueStore.removeRecordedEvents()
        keyValueStore.post(CloudKeyValueStoreChange(reason: .accountChange, changedKeys: []))
        #expect(await waitUntil { store.value.general == remoteGeneral }, "the change was never handled")

        #expect(store.value.appearance == remoteAppearance)
        #expect(!keyValueStore.writtenKeys.contains(appearanceKey), "the file's pre-adoption value was uploaded while the adoption was unwritten")

        try await store.save()
        #expect(
            keyValueStore.events == [.set(key: appearanceKey, data: try cloudEncoding(of: remoteAppearance))],
            "the adopted value did not fill the missing key once written, or something else was uploaded"
        )
    }

    // MARK: - Errors and limits

    /// How an undecodable iCloud value reaches the store: each of the three
    /// paths that read a key.
    enum UndecodableArrival: CaseIterable, Sendable {
        /// Already in iCloud when synchronization starts.
        case atStart
        /// Another device's write.
        case serverChange
        /// An account change, which reconciles every branch.
        case accountChange
    }

    @Test(
        "an iCloud value this build cannot decode is skipped, and the branch is not uploaded over it until a readable value arrives",
        arguments: UndecodableArrival.allCases
    )
    func undecodableCloudValueIsSkippedAndNeverOverwritten(arrival: UndecodableArrival) async throws {
        let localAppearance = SynchronizedSettings.Appearance(theme: "local", fontSize: 14)
        let storage = SynchronizerTestStorage(initialData: try storedSettings(appearance: localAppearance))
        let keyValueStore = InMemoryCloudKeyValueStore(values: arrival == .atStart ? [appearanceKey: undecodableData] : [:])
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()
        let synchronizer = try #require(store.cloudSynchronizer)

        switch arrival {
        case .atStart:
            break
        case .serverChange, .accountChange:
            keyValueStore.replaceValue(undecodableData, forKey: appearanceKey)
            let reason: CloudKeyValueStoreChange.Reason = arrival == .serverChange ? .serverChange : .accountChange
            keyValueStore.post(CloudKeyValueStoreChange(reason: reason, changedKeys: [appearanceKey]))
            #expect(await waitUntil { !synchronizer.unreadableBranchNames.isEmpty }, "the undecodable value was never noticed")
        }

        #expect(synchronizer.unreadableBranchNames == ["appearance"])
        #expect(store.value.appearance == localAppearance, "an undecodable value changed the local one")
        #expect(keyValueStore.values[appearanceKey] == undecodableData, "the local value was written over a value this build cannot read")
        #expect(keyValueStore.values[generalKey] != nil, "the readable branch should synchronize as usual")
        keyValueStore.removeRecordedEvents()

        // A local edit, saved either way, stays off iCloud for the rest of the run.
        store.value.appearance = SynchronizedSettings.Appearance(theme: "edited here", fontSize: 16)
        try await store.save()
        store.value.appearance.fontSize = 17
        let saveWithoutSuspending: () throws -> Void = store.save
        try saveWithoutSuspending()
        #expect(storage.saveCount == 2)
        #expect(!keyValueStore.writtenKeys.contains(appearanceKey), "the branch was uploaded over a value this build cannot read")
        #expect(keyValueStore.values[appearanceKey] == undecodableData)

        // A readable value for the key is adopted as usual, and lifts the mark.
        let readableAppearance = SynchronizedSettings.Appearance(theme: "readable again", fontSize: 18)
        keyValueStore.replaceValue(try cloudEncoding(of: readableAppearance), forKey: appearanceKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey]))
        #expect(await waitUntil { store.value.appearance == readableAppearance }, "a readable value after an unreadable one was not adopted")
        #expect(synchronizer.unreadableBranchNames.isEmpty, "a readable value did not lift the mark")

        let laterAppearance = SynchronizedSettings.Appearance(theme: "edited afterwards", fontSize: 19)
        store.value.appearance = laterAppearance
        try await store.save()
        #expect(keyValueStore.values[appearanceKey] == (try cloudEncoding(of: laterAppearance)), "uploads did not resume once the mark was lifted")
    }

    @Test("a branch changed here that meets an iCloud value this build cannot decode keeps its value, is saved, and is not uploaded over it")
    func dirtyBranchMeetingAnUndecodableCloudValueIsNotUploaded() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()
        let synchronizer = try #require(store.cloudSynchronizer)

        // Edited here and not yet written when the undecodable value arrives.
        let localAppearance = SynchronizedSettings.Appearance(theme: "edited here", fontSize: 16)
        store.value.appearance = localAppearance
        let remoteGeneral = SynchronizedSettings.General(opensAtLogin: true)
        keyValueStore.replaceValue(undecodableData, forKey: appearanceKey)
        keyValueStore.replaceValue(try cloudEncoding(of: remoteGeneral), forKey: generalKey)
        keyValueStore.removeRecordedEvents()
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey, generalKey]))

        // The clean branch in the same change shows that the change was handled.
        #expect(await waitUntil { store.value.general == remoteGeneral }, "the change was never handled")
        #expect(store.value.appearance == localAppearance, "an unsaved local edit was replaced")
        #expect(synchronizer.unreadableBranchNames == ["appearance"], "the undecodable value was not noticed on a branch changed here")

        try await store.save()
        #expect(try storedValue(of: storage).appearance == localAppearance, "the local edit did not reach the file")
        #expect(!keyValueStore.writtenKeys.contains(appearanceKey), "the local value was uploaded over a value this build cannot read")
        #expect(keyValueStore.values[appearanceKey] == undecodableData)

        // A readable value lifts the mark as on a clean branch.
        let readableAppearance = SynchronizedSettings.Appearance(theme: "readable again", fontSize: 18)
        keyValueStore.replaceValue(try cloudEncoding(of: readableAppearance), forKey: appearanceKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey]))
        #expect(await waitUntil { store.value.appearance == readableAppearance }, "a readable value after an unreadable one was not adopted")
        #expect(synchronizer.unreadableBranchNames.isEmpty, "a readable value did not lift the mark")
    }

    @Test("a branch changed here keeps no mark when the iCloud value it meets decodes")
    func dirtyBranchMeetingADecodableCloudValueIsNotMarked() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()
        let synchronizer = try #require(store.cloudSynchronizer)

        let localAppearance = SynchronizedSettings.Appearance(theme: "edited here", fontSize: 16)
        store.value.appearance = localAppearance
        let remoteGeneral = SynchronizedSettings.General(opensAtLogin: true)
        keyValueStore.replaceValue(try cloudEncoding(of: SynchronizedSettings.Appearance(theme: "elsewhere", fontSize: 30)), forKey: appearanceKey)
        keyValueStore.replaceValue(try cloudEncoding(of: remoteGeneral), forKey: generalKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey, generalKey]))

        #expect(await waitUntil { store.value.general == remoteGeneral }, "the change was never handled")
        #expect(store.value.appearance == localAppearance)
        #expect(synchronizer.unreadableBranchNames.isEmpty, "a decodable value marked the branch unreadable")
    }

    @Test("a decodable iCloud value lifts the unreadable mark even when a local change not yet written is kept over it, so that change uploads once saved")
    func decodableCloudValueClearsTheMarkEvenWhenTheLocalChangeIsKept() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()
        let synchronizer = try #require(store.cloudSynchronizer)

        keyValueStore.replaceValue(undecodableData, forKey: appearanceKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey]))
        #expect(await waitUntil { synchronizer.unreadableBranchNames == ["appearance"] }, "the undecodable value was never noticed")

        // Edited here; the store's auto-save delay is long, so it stays unwritten.
        let localAppearance = SynchronizedSettings.Appearance(theme: "edited here", fontSize: 16)
        store.value.appearance = localAppearance
        let remoteGeneral = SynchronizedSettings.General(opensAtLogin: true)
        keyValueStore.replaceValue(try cloudEncoding(of: SynchronizedSettings.Appearance(theme: "readable again", fontSize: 18)), forKey: appearanceKey)
        keyValueStore.replaceValue(try cloudEncoding(of: remoteGeneral), forKey: generalKey)
        keyValueStore.post(CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [appearanceKey, generalKey]))
        // The clean branch in the same change shows that the change was handled.
        #expect(await waitUntil { store.value.general == remoteGeneral }, "the change was never handled")

        #expect(store.value.appearance == localAppearance, "an unsaved local edit was replaced")
        #expect(synchronizer.unreadableBranchNames.isEmpty, "a decodable iCloud value left the mark on a branch changed here")

        try await store.save()
        #expect(
            keyValueStore.values[appearanceKey] == (try cloudEncoding(of: localAppearance)),
            "the local edit stayed off iCloud after the cloud value became readable again"
        )
    }

    @Test("a quota violation is reported, even while saving is suspended, and changes nothing")
    func quotaViolationIsLogged() async throws {
        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()
        let synchronizer = try #require(store.cloudSynchronizer)
        #expect(synchronizer.reportedQuotaViolationCount == 0)

        // A value that differs, so a quota violation mistaken for a download shows.
        keyValueStore.replaceValue(try cloudEncoding(of: SynchronizedSettings.Appearance(theme: "elsewhere", fontSize: 30)), forKey: appearanceKey)
        keyValueStore.removeRecordedEvents()
        keyValueStore.post(CloudKeyValueStoreChange(reason: .quotaViolation, changedKeys: [appearanceKey]))

        #expect(await waitUntil { synchronizer.reportedQuotaViolationCount == 1 }, "the quota violation was not reported")
        #expect(store.value.appearance == SynchronizedSettings.Appearance(), "a quota violation changed a value")
        #expect(keyValueStore.events.isEmpty, "a quota violation wrote or synchronized something")

        storage.replaceStoredData(undecodableData)
        storage.reportExternalChange()
        #expect(await waitUntil { store.isSavingSuspended }, "the undecodable file was never read back")
        keyValueStore.post(CloudKeyValueStoreChange(reason: .quotaViolation, changedKeys: []))
        #expect(await waitUntil { synchronizer.reportedQuotaViolationCount == 2 }, "a quota violation while saving is suspended was held back")
    }

    @Test("a branch whose encoding exceeds 1,048,576 bytes is not uploaded, and is reported once")
    func branchOverOneMegabyteIsNotUploaded() async throws {
        #expect(SettingsCloudSynchronizer<SynchronizedSettings>.maximumValueLength == 1_048_576)

        let storage = SynchronizerTestStorage(initialData: try storedSettings())
        let keyValueStore = InMemoryCloudKeyValueStore()
        let store = makeStore(storage: storage, keyValueStore: keyValueStore)
        await store.load()
        let synchronizer = try #require(store.cloudSynchronizer)
        keyValueStore.removeRecordedEvents()

        // Exactly at the limit uploads.
        let overhead = try cloudEncoding(of: SynchronizedSettings.Appearance(theme: "", fontSize: 13)).count
        let appearanceAtTheLimit = SynchronizedSettings.Appearance(theme: String(repeating: "a", count: 1_048_576 - overhead), fontSize: 13)
        let encodingAtTheLimit = try cloudEncoding(of: appearanceAtTheLimit)
        #expect(encodingAtTheLimit.count == 1_048_576)
        store.value.appearance = appearanceAtTheLimit
        try await store.save()
        #expect(keyValueStore.writtenKeys == [appearanceKey], "a value of exactly the limit should upload")
        #expect(synchronizer.reportedOversizedBranchNames.isEmpty)
        keyValueStore.removeRecordedEvents()

        // One byte over is skipped; the other branch in the same save is not.
        store.value.appearance.theme += "a"
        store.value.general.opensAtLogin = true
        try await store.save()
        #expect(keyValueStore.writtenKeys == [generalKey], "an oversized branch was uploaded, or the other branch was not")
        #expect(keyValueStore.values[appearanceKey] == encodingAtTheLimit)
        #expect(synchronizer.reportedOversizedBranchNames == ["appearance"])
        keyValueStore.removeRecordedEvents()

        // Still over: still skipped.
        store.value.appearance.theme += "b"
        try await store.save()
        #expect(keyValueStore.events.isEmpty)
        #expect(synchronizer.reportedOversizedBranchNames == ["appearance"])

        // Back under: uploads again.
        let smallAppearance = SynchronizedSettings.Appearance(theme: "small", fontSize: 13)
        store.value.appearance = smallAppearance
        try await store.save()
        #expect(keyValueStore.events == [.set(key: appearanceKey, data: try cloudEncoding(of: smallAppearance))])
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

    @Test("a toggle shown for a model with no synchronized branch is reported once, and nothing is synchronized")
    func offeredWithoutSynchronizedBranchesIsReportedOnceWhenTheToggleAppears() async throws {
        let keyValueStore = InMemoryCloudKeyValueStore()
        let storage = SynchronizerTestStorage()
        let store = SettingsStore(
            defaultValue: UnsynchronizedSettings(),
            storage: storage,
            autoSaveDelay: longAutoSaveDelay,
            cloudSynchronization: SettingsCloudSynchronization(cloudKeyValueStore: keyValueStore, keyPrefix: nil)
        )
        #expect(store.reportedMissingSynchronizedBranchCount == 0, "reported before any toggle appeared")

        store.reportUnavailableCloudSynchronizationIfNeeded()
        #expect(store.reportedMissingSynchronizedBranchCount == 1)

        await store.load()
        store.value.windowState.width = 900
        try await store.save()
        await store.load()
        store.reportUnavailableCloudSynchronizationIfNeeded()

        #expect(store.reportedMissingSynchronizedBranchCount == 1, "reported more than once")
        #expect(keyValueStore.streamCreationCount == 0)
        #expect(keyValueStore.events.isEmpty)

        // Neither a disabled store nor one with a synchronized branch reports.
        let disabledStore = SettingsStore(
            defaultValue: UnsynchronizedSettings(),
            storage: SynchronizerTestStorage(),
            cloudSynchronization: .disabled
        )
        disabledStore.reportUnavailableCloudSynchronizationIfNeeded()
        #expect(disabledStore.reportedMissingSynchronizedBranchCount == 0)
        let synchronizedStore = makeStore(storage: SynchronizerTestStorage(), keyValueStore: InMemoryCloudKeyValueStore())
        synchronizedStore.reportUnavailableCloudSynchronizationIfNeeded()
        #expect(synchronizedStore.reportedMissingSynchronizedBranchCount == 0)
    }
}

#endif
