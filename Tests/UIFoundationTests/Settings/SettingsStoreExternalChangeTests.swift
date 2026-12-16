#if Settings

import Foundation
import OSToolbox
import Testing

@testable import UIFoundationSettings

/// A storage written before `makeExternalChangeStream()` existed: it
/// implements the four save / load requirements and nothing else, so it gets
/// the protocol's default stream.
private final class SaveAndLoadOnlyStorage: SettingsStorage {
    private let storedData = Mutex<Data?>(nil)

    func save(_ data: Data) async throws {
        storedData.withLock { $0 = data }
    }

    func load() async throws -> Data {
        guard let data = storedData.withLock({ $0 }) else {
            throw FileSystemSettingsStorage.LoadError.noStoredData
        }
        return data
    }

    func save(_ data: Data) throws {
        storedData.withLock { $0 = data }
    }

    func load() throws -> Data {
        guard let data = storedData.withLock({ $0 }) else {
            throw FileSystemSettingsStorage.LoadError.noStoredData
        }
        return data
    }
}

/// What iterating a stream produced before it finished, or before the time
/// limit ran out.
private struct StreamOutcome: Sendable {
    var elementCount: Int
    var didFinish: Bool
}

/// Iterates `stream` until it finishes or `timeLimit` passes, whichever comes
/// first — so a stream that never finishes fails the test instead of hanging
/// the run.
private func iterate(
    _ stream: AsyncStream<Void>,
    timeLimit: Duration = .seconds(5)
) async -> StreamOutcome {
    await withTaskGroup(of: StreamOutcome?.self) { group in
        group.addTask {
            var elementCount = 0
            for await _ in stream {
                elementCount += 1
            }
            return StreamOutcome(elementCount: elementCount, didFinish: true)
        }
        group.addTask {
            try? await Task.sleep(for: timeLimit)
            return nil
        }
        let firstOutcome = await group.next() ?? nil
        group.cancelAll()
        return firstOutcome ?? StreamOutcome(elementCount: 0, didFinish: false)
    }
}

/// A storage whose "disk" the test rewrites behind the store's back, and
/// whose external change stream the test drives by hand.
///
/// Writes made through `replaceStoredData(_:)` / `removeStoredData()` stand
/// for another process; only the store's own writes count as saves.
private final class ControllableStorage: SettingsStorage {
    private struct State {
        var storedData: Data?
        var saveCount = 0
        var streamCreationCount = 0
        var continuation: AsyncStream<Void>.Continuation?
        var streamTerminationCount = 0
    }

    private let state: Mutex<State>

    init(initialData: Data? = nil) {
        state = Mutex(State(storedData: initialData))
    }

    var saveCount: Int { state.withLock { $0.saveCount } }
    var streamCreationCount: Int { state.withLock { $0.streamCreationCount } }
    var streamTerminationCount: Int { state.withLock { $0.streamTerminationCount } }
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

    func makeExternalChangeStream() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { $0.streamTerminationCount += 1 }
        }
        state.withLock { state in
            state.streamCreationCount += 1
            state.continuation = continuation
        }
        return stream
    }

    /// Another process writing the file. Reports nothing by itself.
    func replaceStoredData(_ data: Data) {
        state.withLock { $0.storedData = data }
    }

    /// Another process deleting the file. Reports nothing by itself.
    func removeStoredData() {
        state.withLock { $0.storedData = nil }
    }

    /// Yields one element on the stream the store is listening to. Returns
    /// whether a stream existed to yield on.
    @discardableResult
    func reportExternalChange() -> Bool {
        guard let continuation = state.withLock({ $0.continuation }) else { return false }
        continuation.yield()
        return true
    }
}

/// A model without a property table: the store cannot tell its branches
/// apart, so an external change replaces it whole.
@Observable
private final class TableFreeSettings: SettingsModel {
    struct General: Codable, Sendable, Equatable {
        var depth = 3
        var isEnabled = false
    }

    var general = General()
    var title = "untitled"

    init(general: General = General(), title: String = "untitled") {
        self.general = general
        self.title = title
    }

    @MainActor
    func accessPersistedValues() {
        _ = general
        _ = title
    }

    private enum CodingKeys: String, CodingKey {
        case general
        case title
    }

    required init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        general = try container.decode(General.self, forKey: .general)
        title = try container.decode(String.self, forKey: .title)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(general, forKey: .general)
        try container.encode(title, forKey: .title)
    }
}

/// A model with a property table, generated by the macro.
@Observable
@SettingsModel
private final class TabledSettings {
    var general = TableFreeSettings.General()
    var title = "untitled"

    init() {}

    private enum CodingKeys: String, CodingKey {
        case general
        case title
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        general = try container.decode(TableFreeSettings.General.self, forKey: .general)
        title = try container.decode(String.self, forKey: .title)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(general, forKey: .general)
        try container.encode(title, forKey: .title)
    }
}

/// The payload another process would write.
private func encodedSettings(
    depth: Int = 3,
    isEnabled: Bool = false,
    title: String = "untitled"
) throws -> Data {
    try JSONEncoder().encode(TableFreeSettings(
        general: TableFreeSettings.General(depth: depth, isEnabled: isEnabled),
        title: title
    ))
}

/// Short, so tests that wait for a save do not drag.
private let shortAutoSaveDelay = Duration.milliseconds(40)

/// Long enough that an edit is still unsaved when the test reloads.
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

/// Waits out a short auto-save delay plus a margin, for assertions that
/// something did *not* happen.
@MainActor
private func waitPastShortAutoSave() async {
    try? await Task.sleep(for: shortAutoSaveDelay * 6)
}

@MainActor
@Suite("SettingsStore external changes")
struct SettingsStoreExternalChangeTests {
    @Test("a storage that cannot report external changes gets a stream that finishes at once")
    func defaultExternalChangeStreamFinishesImmediately() async {
        let storage: any SettingsStorage = SaveAndLoadOnlyStorage()

        let outcome = await iterate(storage.makeExternalChangeStream())

        #expect(outcome.didFinish)
        #expect(outcome.elementCount == 0)
    }

    /// The real check is that this target compiles: `FileSystemSettingsStorage`
    /// and the `RecordingStorage` doubles in the other Settings suites conform
    /// without a `makeExternalChangeStream()` of their own. The metatypes below
    /// pin the conformances in this file too.
    @Test("storages written before the new requirement still conform")
    func existingStoragesStillConform() {
        let conformingStorageTypes: [any SettingsStorage.Type] = [
            FileSystemSettingsStorage.self,
            SaveAndLoadOnlyStorage.self,
        ]

        #expect(conformingStorageTypes.count == 2)
    }

    // MARK: - Reading back external changes

    @Test("the store starts listening after its first load, once, and reloads on each report")
    func listeningStartsAfterTheFirstLoad() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(title: "stored"))
        let store = SettingsStore(defaultValue: TableFreeSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)

        // No load yet: no baseline to compare with, so nothing to listen to.
        #expect(storage.streamCreationCount == 0)
        #expect(!storage.reportExternalChange())

        await store.load()
        #expect(storage.streamCreationCount == 1)
        await store.load()
        #expect(storage.streamCreationCount == 1, "a second load started a second listener")

        storage.replaceStoredData(try encodedSettings(depth: 9, title: "external"))
        storage.reportExternalChange()

        #expect(await waitUntil { store.value.title == "external" }, "the reported change was never read back")
        #expect(store.value.general.depth == 9)

        // The synchronous load starts listening too.
        let synchronousStorage = ControllableStorage(initialData: try encodedSettings())
        let synchronousStore = SettingsStore(defaultValue: TableFreeSettings(), storage: synchronousStorage)
        let loadWithoutSuspending: () -> SettingsStore<TableFreeSettings>.LoadOutcome = synchronousStore.load
        _ = loadWithoutSuspending()
        #expect(synchronousStorage.streamCreationCount == 1)
    }

    @Test("releasing the store ends its listening, so the storage stops watching")
    func releasingTheStoreEndsTheStream() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings())
        var store: SettingsStore<TableFreeSettings>? = SettingsStore(defaultValue: TableFreeSettings(), storage: storage)
        await store?.load()
        #expect(storage.streamTerminationCount == 0)

        store = nil

        #expect(await waitUntil { storage.streamTerminationCount == 1 }, "the stream outlived the store")
    }

    @Test("the store's own write, reported back, is not read in again")
    func ownWriteIsIgnored() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings())
        let store = SettingsStore(defaultValue: TableFreeSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)
        await store.load()

        store.value.title = "local"
        #expect(await waitUntil { storage.saveCount == 1 }, "the edit was never saved")
        let modelBeforeReload = store.value

        // The storage reports the store's own write, as the file monitor does.
        store.reloadAfterExternalChange()

        #expect(store.value === modelBeforeReload, "the store's own write was adopted as an external change")
        #expect(store.value.title == "local")
    }

    @Test("a report whose content matches the last read changes nothing")
    func unchangedContentIsIgnored() async throws {
        let storedData = try encodedSettings(title: "stored")
        let storage = ControllableStorage(initialData: storedData)
        let store = SettingsStore(defaultValue: TableFreeSettings(), storage: storage, autoSaveDelay: longAutoSaveDelay)
        await store.load()
        let modelBeforeReload = store.value

        store.value.title = "unsaved local edit"
        // Someone rewrites the same bytes — a touch, or a save of the same value.
        storage.replaceStoredData(storedData)
        store.reloadAfterExternalChange()

        #expect(store.value === modelBeforeReload)
        #expect(store.value.title == "unsaved local edit", "unchanged content replaced the unsaved edit")
    }

    @Test("a deleted file is ignored; the next save writes it again")
    func missingFileIsIgnored() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(title: "stored"))
        let store = SettingsStore(defaultValue: TableFreeSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)
        await store.load()
        let modelBeforeReload = store.value

        storage.removeStoredData()
        store.reloadAfterExternalChange()

        #expect(store.value === modelBeforeReload)
        #expect(store.value.title == "stored")
        #expect(!store.isSavingSuspended)

        store.value.title = "after deletion"
        #expect(await waitUntil { storage.saveCount == 1 }, "the edit after the deletion was never saved")
        let persisted = try storage.storedData.map { try JSONDecoder().decode(TableFreeSettings.self, from: $0) }
        #expect(persisted?.title == "after deletion")
    }

    @Test("an external change that cannot be decoded suspends saving and leaves the value alone")
    func undecodableChangeSuspendsSaving() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(title: "stored"))
        let store = SettingsStore(defaultValue: TableFreeSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)
        await store.load()
        let modelBeforeReload = store.value
        let undecodableData = Data("not json".utf8)

        storage.replaceStoredData(undecodableData)
        store.reloadAfterExternalChange()

        #expect(store.isSavingSuspended)
        #expect(store.value === modelBeforeReload)
        #expect(store.value.title == "stored")

        store.value.title = "edited over unreadable data"
        await waitPastShortAutoSave()
        #expect(storage.saveCount == 0, "an edit wrote over data this build could not read")
        #expect(storage.storedData == undecodableData)
    }

    @Test("a later decodable change resumes saving, even one that restores the bytes last read")
    func laterGoodChangeResumesSaving() async throws {
        let storedData = try encodedSettings(title: "stored")
        let storage = ControllableStorage(initialData: storedData)
        let store = SettingsStore(defaultValue: TableFreeSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)
        await store.load()

        storage.replaceStoredData(Data("not json".utf8))
        store.reloadAfterExternalChange()
        #expect(store.isSavingSuspended)

        // The person editing the file undoes the broken edit: the bytes are
        // the ones the store read at launch.
        storage.replaceStoredData(storedData)
        store.reloadAfterExternalChange()
        #expect(!store.isSavingSuspended, "restoring the readable file did not resume saving")

        storage.replaceStoredData(try encodedSettings(depth: 4, title: "fixed"))
        store.reloadAfterExternalChange()
        #expect(!store.isSavingSuspended)
        #expect(store.value.title == "fixed")

        store.value.general.isEnabled = true
        #expect(await waitUntil { storage.saveCount == 1 }, "saving never resumed")
        let persisted = try storage.storedData.map { try JSONDecoder().decode(TableFreeSettings.self, from: $0) }
        #expect(persisted?.title == "fixed")
        #expect(persisted?.general.isEnabled == true)
    }

    @Test("a model without a property table takes the external value whole")
    func modelWithoutTableAdoptsTheWholeValue() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(title: "stored"))
        let store = SettingsStore(defaultValue: TableFreeSettings(), storage: storage, autoSaveDelay: longAutoSaveDelay)
        await store.load()
        let modelBeforeReload = store.value

        // An unsaved local edit is lost: without a table there are no
        // branches to keep it in.
        store.value.general.isEnabled = true
        storage.replaceStoredData(try encodedSettings(depth: 9, title: "external"))
        storage.reportExternalChange()

        #expect(await waitUntil { store.value.title == "external" }, "the external value was never adopted")
        #expect(store.value !== modelBeforeReload)
        #expect(store.value.general == TableFreeSettings.General(depth: 9, isEnabled: false))
    }

    @Test("adopting an external value writes nothing back, and drops a pending save")
    func adoptingDoesNotWriteBack() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(title: "stored"))
        let store = SettingsStore(defaultValue: TableFreeSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)
        await store.load()

        storage.replaceStoredData(try encodedSettings(title: "external"))
        store.reloadAfterExternalChange()
        #expect(store.value.title == "external")

        // A save from the old model's observation would land here.
        await waitPastShortAutoSave()
        #expect(storage.saveCount == 0, "adopting the external value wrote it back")

        // An edit whose save is pending when the external value arrives: the
        // edit is gone with the old model, so its save would only echo the
        // external value back.
        let slowStorage = ControllableStorage(initialData: try encodedSettings(title: "stored"))
        let slowDelay = Duration.milliseconds(200)
        let slowStore = SettingsStore(defaultValue: TableFreeSettings(), storage: slowStorage, autoSaveDelay: slowDelay)
        await slowStore.load()
        slowStore.value.title = "pending"
        // Let Observation's deferred callback schedule the save.
        try? await Task.sleep(for: .milliseconds(50))

        slowStorage.replaceStoredData(try encodedSettings(title: "external"))
        slowStore.reloadAfterExternalChange()

        try? await Task.sleep(for: slowDelay * 3)
        #expect(slowStorage.saveCount == 0, "the save pending before the adoption wrote the external value back")
        #expect(slowStore.value.title == "external")
    }

    @Test("the baseline holds each branch's encoding as last read or written")
    func baselineRecordsEachBranch() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(depth: 5, title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)
        let sortedKeysEncoder = JSONEncoder()
        sortedKeysEncoder.outputFormatting = [.sortedKeys]

        await store.load()
        #expect(store.persistedBaseline == [
            "general": try sortedKeysEncoder.encode(TableFreeSettings.General(depth: 5, isEnabled: false)),
            "title": try sortedKeysEncoder.encode("stored"),
        ])

        store.value.title = "saved"
        #expect(await waitUntil { storage.saveCount == 1 }, "the edit was never saved")
        #expect(store.persistedBaseline["title"] == (try sortedKeysEncoder.encode("saved")))

        storage.replaceStoredData(try encodedSettings(depth: 8, title: "external"))
        store.reloadAfterExternalChange()
        #expect(store.persistedBaseline["general"] == (try sortedKeysEncoder.encode(TableFreeSettings.General(depth: 8, isEnabled: false))))
        #expect(store.persistedBaseline["title"] == (try sortedKeysEncoder.encode("external")))

        // A model without a table has no branches to record.
        let tableFreeStore = SettingsStore(defaultValue: TableFreeSettings(), storage: ControllableStorage(initialData: try encodedSettings()))
        await tableFreeStore.load()
        #expect(tableFreeStore.persistedBaseline.isEmpty)
    }
}

#endif
