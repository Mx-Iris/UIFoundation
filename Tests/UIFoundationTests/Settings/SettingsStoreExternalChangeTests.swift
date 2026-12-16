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

/// Counts reads, and reports no external changes: it keeps the protocol's
/// default stream, which finishes at once.
private final class LoadCountingStorage: SettingsStorage {
    private struct State {
        var storedData: Data?
        var loadCount = 0
        var saveCount = 0
    }

    private let state: Mutex<State>

    init(initialData: Data? = nil) {
        state = Mutex(State(storedData: initialData))
    }

    var loadCount: Int { state.withLock { $0.loadCount } }
    var saveCount: Int { state.withLock { $0.saveCount } }

    func save(_ data: Data) throws {
        state.withLock { state in
            state.saveCount += 1
            state.storedData = data
        }
    }

    func load() throws -> Data {
        let storedData = state.withLock { state in
            state.loadCount += 1
            return state.storedData
        }
        guard let storedData else {
            throw FileSystemSettingsStorage.LoadError.noStoredData
        }
        return storedData
    }

    /// Another process writing the file.
    func replaceStoredData(_ data: Data) {
        state.withLock { $0.storedData = data }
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
        var loadCount = 0
        var streamCreationCount = 0
        var continuation: AsyncStream<Void>.Continuation?
        var streamTerminationCount = 0
        var loadFailure: (any Error)?
    }

    private let state: Mutex<State>

    init(initialData: Data? = nil) {
        state = Mutex(State(storedData: initialData))
    }

    var saveCount: Int { state.withLock { $0.saveCount } }
    var loadCount: Int { state.withLock { $0.loadCount } }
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
        let (storedData, loadFailure) = state.withLock { state in
            state.loadCount += 1
            return (state.storedData, state.loadFailure)
        }
        if let loadFailure {
            throw loadFailure
        }
        guard let storedData else {
            throw FileSystemSettingsStorage.LoadError.noStoredData
        }
        return storedData
    }

    /// Makes every later read throw `error` — a file that cannot be opened,
    /// say — until `nil` is passed.
    func failLoads(with error: (any Error)?) {
        state.withLock { $0.loadFailure = error }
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

    /// Finishes the stream the store is listening to, as a storage that
    /// loses the ability to watch would.
    func finishExternalChangeStream() {
        state.withLock { $0.continuation }?.finish()
    }
}

/// A read error other than `noStoredData`.
private struct UnreadableStorageError: Error {}

/// A storage whose asynchronous write, once armed, waits until the test
/// releases it — so the test can act while the store's write is in flight.
///
/// The held write lands when it is released, so a "disk" change made in
/// between stands for another process writing just before this one.
private final class GatedSaveStorage: SettingsStorage {
    private struct State {
        var storedData: Data?
        var saveCount = 0
        var holdsNextAsynchronousSave = false
        var heldSaveRelease: CheckedContinuation<Void, Never>?
        var continuation: AsyncStream<Void>.Continuation?
    }

    private let state: Mutex<State>

    init(initialData: Data? = nil) {
        state = Mutex(State(storedData: initialData))
    }

    var saveCount: Int { state.withLock { $0.saveCount } }
    var storedData: Data? { state.withLock { $0.storedData } }
    var isHoldingSave: Bool { state.withLock { $0.heldSaveRelease != nil } }

    /// Makes the next asynchronous write wait for `releaseHeldSave()`.
    func holdNextAsynchronousSave() {
        state.withLock { $0.holdsNextAsynchronousSave = true }
    }

    func releaseHeldSave() {
        let release = state.withLock { state in
            let release = state.heldSaveRelease
            state.heldSaveRelease = nil
            return release
        }
        release?.resume()
    }

    func save(_ data: Data) async throws {
        let holdsThisSave = state.withLock { state in
            let holdsThisSave = state.holdsNextAsynchronousSave
            state.holdsNextAsynchronousSave = false
            return holdsThisSave
        }
        if holdsThisSave {
            await withCheckedContinuation { release in
                state.withLock { $0.heldSaveRelease = release }
            }
        }
        write(data)
    }

    func save(_ data: Data) throws {
        write(data)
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

    /// Named apart from `save(_:)`: inside the asynchronous overload a call to
    /// `save(_:)` would pick that overload again.
    private func write(_ data: Data) {
        state.withLock { state in
            state.saveCount += 1
            state.storedData = data
        }
    }
}

/// A storage that another process writes while the store's first read is under
/// way: the first `load()` returns the bytes stored until then, puts
/// `dataWrittenDuringFirstLoad` in their place, and reports that on the change
/// stream — but only if the stream already exists, as a file monitor created
/// after the write would never see it.
private final class WriteDuringFirstLoadStorage: SettingsStorage {
    private struct State {
        var storedData: Data?
        var dataWrittenDuringFirstLoad: Data?
        var continuation: AsyncStream<Void>.Continuation?
    }

    private let state: Mutex<State>

    init(initialData: Data, dataWrittenDuringFirstLoad: Data) {
        state = Mutex(State(storedData: initialData, dataWrittenDuringFirstLoad: dataWrittenDuringFirstLoad))
    }

    func save(_ data: Data) throws {
        state.withLock { $0.storedData = data }
    }

    func load() throws -> Data {
        let (readData, continuationToReport) = state.withLock { (state: inout State) -> (Data?, AsyncStream<Void>.Continuation?) in
            let readData = state.storedData
            guard let writtenData = state.dataWrittenDuringFirstLoad else { return (readData, nil) }
            state.dataWrittenDuringFirstLoad = nil
            state.storedData = writtenData
            return (readData, state.continuation)
        }
        continuationToReport?.yield()
        guard let readData else {
            throw FileSystemSettingsStorage.LoadError.noStoredData
        }
        return readData
    }

    func makeExternalChangeStream() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        state.withLock { $0.continuation = continuation }
        return stream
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

/// A hand-written model whose property table lists `general` only, while
/// `accessPersistedValues()` observes `title` too and the coding writes it.
@Observable
private final class PartiallyTabledSettings: SettingsModel {
    var general = TableFreeSettings.General()
    var title = "untitled"

    init() {}

    @MainActor
    func accessPersistedValues() {
        _ = general
        _ = title
    }

    @MainActor
    static var persistedProperties: [PersistedProperty<PartiallyTabledSettings>] {
        [PersistedProperty(\.general, name: "general")]
    }

    private enum CodingKeys: String, CodingKey {
        case general
        case title
    }

    required init(from decoder: any Decoder) throws {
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

/// A branch whose encoding the test can make fail.
private struct FragileBranch: Codable, Equatable {
    struct RefusedToEncode: Error {}

    var label = "default"
    /// Not stored. While `true`, encoding throws.
    var refusesToEncode = false

    init(label: String = "default") {
        self.label = label
    }

    private enum CodingKeys: String, CodingKey {
        case label
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        label = try container.decode(String.self, forKey: .label)
    }

    func encode(to encoder: any Encoder) throws {
        if refusesToEncode { throw RefusedToEncode() }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(label, forKey: .label)
    }
}

/// A model with a property table and a branch whose encoding can fail.
@Observable
@SettingsModel
private final class FragileSettings {
    var fragile = FragileBranch()
    var title = "untitled"

    init(fragile: FragileBranch = FragileBranch(), title: String = "untitled") {
        self.fragile = fragile
        self.title = title
    }

    private enum CodingKeys: String, CodingKey {
        case fragile
        case title
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fragile = try container.decode(FragileBranch.self, forKey: .fragile)
        title = try container.decode(String.self, forKey: .title)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(fragile, forKey: .fragile)
        try container.encode(title, forKey: .title)
    }
}

/// Counts Observation callbacks for one observed branch.
private final class BranchChangeRecorder: Sendable {
    private let recordedChangeCount = Mutex(0)

    var changeCount: Int {
        recordedChangeCount.withLock { $0 }
    }

    func recordChange() {
        recordedChangeCount.withLock { $0 += 1 }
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
///
/// The limit is generous because that business is real work, not spinning: in a
/// full `--traits Settings` run the window suites (the settings search sidebar
/// and reveal suites among them) render SwiftUI windows on the main thread for
/// most of the run — 130–170 ms of main-thread CPU per page switch, measured on
/// macOS 27.2 — and every hop of a save waits behind it. Three seconds ran out
/// there although each test passes on its own. A wait that succeeds returns as
/// soon as its condition holds, so the limit only costs time when a test fails.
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

    @Test("a write landing while the first load reads storage is still reported and read back")
    func writeDuringTheFirstLoadIsReadBack() async throws {
        let storage = WriteDuringFirstLoadStorage(
            initialData: try encodedSettings(title: "stored"),
            dataWrittenDuringFirstLoad: try encodedSettings(depth: 9, title: "written during load")
        )
        let store = SettingsStore(defaultValue: TableFreeSettings(), storage: storage, autoSaveDelay: longAutoSaveDelay)

        await store.load()

        // Nothing is reloaded before the load returns.
        #expect(store.value.title == "stored")
        #expect(await waitUntil { store.value.title == "written during load" }, "the write made during the load was never read back")
        #expect(store.value.general.depth == 9)

        // The synchronous load watches before reading too.
        let synchronousStorage = WriteDuringFirstLoadStorage(
            initialData: try encodedSettings(title: "stored"),
            dataWrittenDuringFirstLoad: try encodedSettings(depth: 9, title: "written during load")
        )
        let synchronousStore = SettingsStore(defaultValue: TableFreeSettings(), storage: synchronousStorage, autoSaveDelay: longAutoSaveDelay)
        let loadWithoutSuspending: () -> SettingsStore<TableFreeSettings>.LoadOutcome = synchronousStore.load
        _ = loadWithoutSuspending()

        #expect(synchronousStore.value.title == "stored")
        #expect(await waitUntil { synchronousStore.value.title == "written during load" }, "the write made during the synchronous load was never read back")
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

    @Test("a file deleted while saving is suspended resumes saving and writes the value in memory")
    func deletedFileWhileSuspendedResumesSaving() async throws {
        let storage = ControllableStorage(initialData: Data("not json".utf8))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)
        let outcome = await store.load()
        guard case .failed = outcome else {
            Issue.record("undecodable bytes did not fail the load: \(outcome)")
            return
        }
        #expect(store.isSavingSuspended)

        store.value.title = "edited while suspended"
        await waitPastShortAutoSave()
        #expect(storage.saveCount == 0, "an edit wrote over data this build could not read")

        // Nothing left to protect: whoever owned the unreadable data removed it.
        storage.removeStoredData()
        storage.reportExternalChange()

        #expect(await waitUntil { storage.saveCount == 1 }, "the edit made while suspended never reached storage")
        #expect(!store.isSavingSuspended)
        let persisted = try storage.storedData.map { try JSONDecoder().decode(TabledSettings.self, from: $0) }
        #expect(persisted?.title == "edited while suspended")

        // Saving stays resumed: a later edit is written too.
        store.value.general.isEnabled = true
        #expect(await waitUntil { storage.saveCount == 2 }, "a later edit was never saved")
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

    @Test(
        "a later load that decodes nothing keeps unsaved edits counted as changed here",
        arguments: [true, false]
    )
    func laterFailedLoadKeepsUnsavedEdits(laterLoadFindsUndecodableBytes: Bool) async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(depth: 5, title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)
        await store.load()

        // An edit not yet saved, then a second load that decodes nothing —
        // all synchronous, so no auto-save runs in between.
        store.value.title = "local"
        if laterLoadFindsUndecodableBytes {
            storage.replaceStoredData(Data("not json".utf8))
        } else {
            storage.removeStoredData()
        }
        let loadWithoutSuspending: () -> SettingsStore<TabledSettings>.LoadOutcome = store.load
        let outcome = loadWithoutSuspending()
        switch (outcome, laterLoadFindsUndecodableBytes) {
        case (.failed, true), (.noStoredData, false):
            break
        default:
            Issue.record("unexpected outcome of the later load: \(outcome)")
        }
        #expect(store.isSavingSuspended == laterLoadFindsUndecodableBytes)
        #expect(store.value.title == "local")

        // Another process writes a readable file that changes another branch
        // and still holds the title as last loaded.
        storage.replaceStoredData(try encodedSettings(depth: 8, title: "stored"))
        store.reloadAfterExternalChange()

        #expect(store.value.title == "local", "the later load recorded the unsaved edit as already stored, and the merge replaced it")
        #expect(store.value.general.depth == 8)
        #expect(!store.isSavingSuspended)
        #expect(await waitUntil { storage.saveCount >= 1 }, "the unsaved edit was never written")
        let persisted = try storage.storedData.map { try JSONDecoder().decode(TabledSettings.self, from: $0) }
        #expect(persisted?.title == "local", "the unsaved edit never reached storage")
        #expect(persisted?.general.depth == 8)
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

    // MARK: - Merging branch by branch

    @Test("a branch not changed here takes the external value, and nothing is written back")
    func cleanBranchTakesTheIncomingValue() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(depth: 5, title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)
        await store.load()

        storage.replaceStoredData(try encodedSettings(depth: 8, isEnabled: true, title: "external"))
        store.reloadAfterExternalChange()

        #expect(store.value.general == TableFreeSettings.General(depth: 8, isEnabled: true))
        #expect(store.value.title == "external")

        // The merge's own writes into the model must not schedule a save, and
        // with nothing kept local there is nothing to write.
        await waitPastShortAutoSave()
        #expect(storage.saveCount == 0, "merging an external change wrote it back")
    }

    @Test("a branch changed here and not yet written keeps the local value")
    func dirtyBranchKeepsTheLocalValue() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(depth: 5, title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: longAutoSaveDelay)
        await store.load()
        let sortedKeysEncoder = JSONEncoder()
        sortedKeysEncoder.outputFormatting = [.sortedKeys]

        store.value.title = "local"
        storage.replaceStoredData(try encodedSettings(depth: 8, title: "external"))
        store.reloadAfterExternalChange()

        #expect(store.value.title == "local", "the unsaved local edit was overwritten")
        #expect(store.value.general.depth == 8, "the branch not changed here missed the external value")
        // The kept branch's baseline stays where it was, so it still counts as
        // changed here; the adopted branch's moves to the external value.
        #expect(store.persistedBaseline["title"] == (try sortedKeysEncoder.encode("stored")))
        #expect(store.persistedBaseline["general"] == (try sortedKeysEncoder.encode(TableFreeSettings.General(depth: 8, isEnabled: false))))
    }

    @Test("keeping a local branch schedules a save that writes the merged value")
    func keptLocalBranchSchedulesASave() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(depth: 5, title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)
        await store.load()

        // All synchronous: the edit's deferred Observation callback has not
        // run when the merge re-arms, so only the merge can schedule the save.
        store.value.title = "local"
        storage.replaceStoredData(try encodedSettings(depth: 8, title: "external"))
        store.reloadAfterExternalChange()

        #expect(await waitUntil { storage.saveCount == 1 }, "the merged value was never written")
        let persisted = try storage.storedData.map { try JSONDecoder().decode(TabledSettings.self, from: $0) }
        #expect(persisted?.title == "local")
        #expect(persisted?.general.depth == 8)

        await waitPastShortAutoSave()
        #expect(storage.saveCount == 1, "the merge saved more than once")
    }

    @Test("merging writes into the current object instead of replacing it")
    func mergeKeepsTheSameModelInstance() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: longAutoSaveDelay)
        await store.load()
        let modelBeforeMerge = store.value

        storage.replaceStoredData(try encodedSettings(depth: 8, title: "external"))
        store.reloadAfterExternalChange()

        #expect(store.value === modelBeforeMerge, "the merge replaced the model object")
        #expect(modelBeforeMerge.title == "external")
        #expect(modelBeforeMerge.general.depth == 8)

        // The merged object is still observed: an edit after the merge saves.
        let savingStorage = ControllableStorage(initialData: try encodedSettings(title: "stored"))
        let savingStore = SettingsStore(defaultValue: TabledSettings(), storage: savingStorage, autoSaveDelay: shortAutoSaveDelay)
        await savingStore.load()
        savingStorage.replaceStoredData(try encodedSettings(title: "external"))
        savingStore.reloadAfterExternalChange()
        savingStore.value.general.isEnabled = true
        #expect(await waitUntil { savingStorage.saveCount == 1 }, "an edit after the merge was never saved")
    }

    @Test("merging notifies observers of the branches that changed and no others")
    func mergeNotifiesOnlyChangedBranches() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(depth: 3, title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: longAutoSaveDelay)
        await store.load()
        let generalRecorder = BranchChangeRecorder()
        let titleRecorder = BranchChangeRecorder()
        withObservationTracking {
            _ = store.value.general
        } onChange: {
            generalRecorder.recordChange()
        }
        withObservationTracking {
            _ = store.value.title
        } onChange: {
            titleRecorder.recordChange()
        }

        // Only the title differs from what is in memory.
        storage.replaceStoredData(try encodedSettings(depth: 3, title: "external"))
        store.reloadAfterExternalChange()

        #expect(store.value.title == "external")
        #expect(titleRecorder.changeCount == 1, "the changed branch's observers were not told")
        #expect(generalRecorder.changeCount == 0, "an unchanged branch's observers were told")
    }

    @Test("a branch that fails to encode counts as changed here and keeps the local value")
    func branchThatFailsToEncodeCountsAsDirty() async throws {
        let storedData = try JSONEncoder().encode(FragileSettings(fragile: FragileBranch(label: "stored"), title: "stored"))
        let storage = ControllableStorage(initialData: storedData)
        let store = SettingsStore(defaultValue: FragileSettings(), storage: storage, autoSaveDelay: longAutoSaveDelay)
        await store.load()

        // Same label as stored, but the branch no longer encodes: the store
        // cannot tell it from the baseline, so it must assume it changed.
        store.value.fragile.refusesToEncode = true
        storage.replaceStoredData(try JSONEncoder().encode(FragileSettings(fragile: FragileBranch(label: "external"), title: "external")))
        store.reloadAfterExternalChange()

        #expect(store.value.fragile.label == "stored", "a branch that could not be compared was overwritten")
        #expect(store.value.fragile.refusesToEncode)
        #expect(store.value.title == "external")
    }

    @Test("a branch changed the same way on both sides is not written again")
    func branchChangedTheSameWayIsNotSavedAgain() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)
        await store.load()

        store.value.title = "agreed"
        storage.replaceStoredData(try encodedSettings(title: "agreed"))
        store.reloadAfterExternalChange()

        #expect(store.value.title == "agreed")
        await waitPastShortAutoSave()
        #expect(storage.saveCount == 0, "a branch already equal to storage was written again")
    }

    @Test("an edit to a property the table leaves out is still written after a merge")
    func editOutsideTheTableSurvivesAMerge() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(depth: 5, title: "stored"))
        let autoSaveDelay = Duration.milliseconds(200)
        let store = SettingsStore(defaultValue: PartiallyTabledSettings(), storage: storage, autoSaveDelay: autoSaveDelay)
        await store.load()

        // `title` is observed and encoded but not in the table.
        store.value.title = "local"
        // Let Observation's deferred callback schedule the save.
        try? await Task.sleep(for: .milliseconds(50))

        // Another process changes a branch the table lists.
        storage.replaceStoredData(try encodedSettings(depth: 8, title: "stored"))
        store.reloadAfterExternalChange()
        #expect(store.value.general.depth == 8, "the listed branch missed the external value")
        #expect(store.value.title == "local")

        #expect(await waitUntil { storage.saveCount == 1 }, "the edit outside the table never reached storage")
        let persisted = try storage.storedData.map { try JSONDecoder().decode(PartiallyTabledSettings.self, from: $0) }
        #expect(persisted?.title == "local", "the edit outside the table was lost")
        #expect(persisted?.general.depth == 8, "the save overwrote the merged branch")

        try? await Task.sleep(for: autoSaveDelay * 3)
        #expect(storage.saveCount == 1, "the merge saved more than once")
    }

    @Test("a value outside the table that differs from storage but was not changed here is not written back")
    func unchangedValueOutsideTheTableIsNotWrittenBack() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(depth: 5, title: "stored"))
        let store = SettingsStore(defaultValue: PartiallyTabledSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)
        await store.load()

        // Another process changes both properties; `title` is not in the table,
        // so it is not adopted. Writing it back would make the two processes
        // answer each other's writes for ever.
        storage.replaceStoredData(try encodedSettings(depth: 8, title: "external"))
        store.reloadAfterExternalChange()
        #expect(store.value.general.depth == 8)
        #expect(store.value.title == "stored")
        await waitPastShortAutoSave()
        #expect(storage.saveCount == 0, "a value not changed here was written over the other process's")

        // The next external change still finds nothing changed here.
        storage.replaceStoredData(try encodedSettings(depth: 9, title: "external"))
        store.reloadAfterExternalChange()
        #expect(store.value.general.depth == 9)
        await waitPastShortAutoSave()
        #expect(storage.saveCount == 0, "a second external change was written back")
    }
    // MARK: - Reading before saving

    @Test("a save merges an external write whose report has not been handled yet")
    func saveMergesAnExternalWriteItHasNotSeenYet() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(depth: 5, title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: longAutoSaveDelay)
        await store.load()
        let modelBeforeSave = store.value

        // Another process writes; its report is still on the way.
        store.value.title = "local"
        storage.replaceStoredData(try encodedSettings(depth: 8, title: "external"))
        try await store.save()

        #expect(storage.saveCount == 1)
        let persisted = try storage.storedData.map { try JSONDecoder().decode(TabledSettings.self, from: $0) }
        #expect(persisted?.title == "local", "the save lost the local edit")
        #expect(persisted?.general.depth == 8, "the save overwrote the external write it had not seen")
        #expect(store.value === modelBeforeSave, "reading before the save replaced the model object")
        #expect(store.value.general.depth == 8, "the external branch never reached memory")

        // The report arriving afterwards reads back the store's own write.
        storage.reportExternalChange()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(storage.saveCount == 1, "the late report caused another write")
        #expect(store.value.title == "local")
    }

    @Test("the synchronous save reads storage first too")
    func synchronousSaveAlsoReadsFirst() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(depth: 5, title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: longAutoSaveDelay)
        await store.load()

        store.value.title = "local"
        storage.replaceStoredData(try encodedSettings(depth: 8, title: "external"))
        let saveWithoutSuspending: () throws -> Void = store.save
        try saveWithoutSuspending()

        #expect(storage.saveCount == 1)
        let persisted = try storage.storedData.map { try JSONDecoder().decode(TabledSettings.self, from: $0) }
        #expect(persisted?.title == "local", "the synchronous save lost the local edit")
        #expect(persisted?.general.depth == 8, "the synchronous save overwrote the external write")
        #expect(store.value.general.depth == 8)
    }

    @Test("a save that reads back bytes it cannot decode writes nothing and suspends saving")
    func saveOverUndecodableExternalWriteSuspendsSaving() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)
        await store.load()
        let undecodableData = Data("not json".utf8)

        store.value.title = "local"
        storage.replaceStoredData(undecodableData)

        await #expect(throws: SettingsStore<TabledSettings>.SaveError.self) {
            try await store.save()
        }
        #expect(store.isSavingSuspended)
        #expect(storage.saveCount == 0, "the save wrote over data this build could not read")
        #expect(storage.storedData == undecodableData)
        #expect(store.value.title == "local", "the local edit was dropped")

        // The synchronous save refuses the same way, and so does auto-save.
        let saveWithoutSuspending: () throws -> Void = store.save
        #expect(throws: SettingsStore<TabledSettings>.SaveError.self) {
            try saveWithoutSuspending()
        }
        store.value.title = "edited again"
        await waitPastShortAutoSave()
        #expect(storage.saveCount == 0)
        #expect(storage.storedData == undecodableData)
    }

    @Test("an external change merged while an asynchronous write is in flight is written back afterwards")
    func mergeDuringAsynchronousWriteIsWrittenBack() async throws {
        let storage = GatedSaveStorage(initialData: try encodedSettings(depth: 5, title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)
        await store.load()

        store.value.title = "local"
        #expect(await waitUntil { storage.saveCount == 1 }, "the local edit was never saved")

        // An explicit save with nothing unsaved — a termination flush, say —
        // whose write is held in flight.
        storage.holdNextAsynchronousSave()
        let explicitSave = Task { try await store.save() }
        #expect(await waitUntil { storage.isHoldingSave }, "the save never reached storage")

        // Meanwhile another process, starting from the file this store wrote,
        // changes another branch, and its report is handled. No branch here is
        // unsaved, so the merge itself schedules nothing.
        storage.replaceStoredData(try encodedSettings(depth: 8, title: "local"))
        store.reloadAfterExternalChange()
        #expect(store.value.general.depth == 8, "the external change was not merged")

        // The held write lands over the external one.
        storage.releaseHeldSave()
        try await explicitSave.value
        #expect(storage.saveCount == 2)

        #expect(await waitUntil { storage.saveCount == 3 }, "the merged value was never written back")
        let persisted = try storage.storedData.map { try JSONDecoder().decode(TabledSettings.self, from: $0) }
        #expect(persisted?.title == "local", "the local edit was lost")
        #expect(persisted?.general.depth == 8, "the in-flight write left the external change overwritten")

        await waitPastShortAutoSave()
        #expect(storage.saveCount == 3, "the merged value was written more than once")
    }

    @Test("an in-flight write landing over undecodable bytes resumes saving once it is read back")
    func ownWriteOverUndecodableBytesResumesSaving() async throws {
        let storage = GatedSaveStorage(initialData: try encodedSettings(title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: shortAutoSaveDelay)
        await store.load()

        store.value.title = "local"
        storage.holdNextAsynchronousSave()
        let explicitSave = Task { try await store.save() }
        #expect(await waitUntil { storage.isHoldingSave }, "the save never reached storage")

        // Meanwhile another process writes bytes this build cannot decode, and
        // its report is handled: saving is suspended.
        storage.replaceStoredData(Data("not json".utf8))
        store.reloadAfterExternalChange()
        #expect(store.isSavingSuspended)

        // The held write lands over them, so storage holds readable data again.
        storage.releaseHeldSave()
        try await explicitSave.value
        #expect(storage.saveCount == 1)

        // The storage reports that write.
        storage.reportExternalChange()
        #expect(await waitUntil { !store.isSavingSuspended }, "readable data read back while suspended did not resume saving")
        #expect(store.value.title == "local")

        store.value.general.isEnabled = true
        #expect(await waitUntil { storage.saveCount == 2 }, "a later edit was never saved")
    }

    @Test("a storage that cannot report external changes is not read before saving")
    func storageWithoutChangeReportingSkipsTheRead() async throws {
        let storage = LoadCountingStorage(initialData: try encodedSettings(title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: longAutoSaveDelay)
        await store.load()
        #expect(storage.loadCount == 1)
        // The default stream finishes at once; the store notices on its next
        // main-actor turn.
        #expect(await waitUntil { !store.storageReportsExternalChanges }, "the store never saw the stream finish")

        store.value.title = "local"
        storage.replaceStoredData(try encodedSettings(depth: 8, title: "external"))
        try await store.save()
        let saveWithoutSuspending: () throws -> Void = store.save
        try saveWithoutSuspending()

        #expect(storage.loadCount == 1, "a storage that cannot report changes was read before saving")
        #expect(storage.saveCount == 2)
        // Without the read the save overwrites, as it always has.
        let persisted = try JSONDecoder().decode(TabledSettings.self, from: try storage.load())
        #expect(persisted.general.depth == 3)

        // Control: a storage that does report changes is read once per save,
        // so the counter above would have seen a read.
        let reportingStorage = ControllableStorage(initialData: try encodedSettings(title: "stored"))
        let reportingStore = SettingsStore(defaultValue: TabledSettings(), storage: reportingStorage, autoSaveDelay: longAutoSaveDelay)
        await reportingStore.load()
        #expect(reportingStorage.loadCount == 1)
        try await reportingStore.save()
        let reportingSaveWithoutSuspending: () throws -> Void = reportingStore.save
        try reportingSaveWithoutSuspending()
        #expect(reportingStorage.loadCount == 3, "a storage that reports changes was not read before each save")
    }

    @Test("a stream that finishes after the first load stops the read before saving")
    func streamThatEndsStopsTheReadBeforeSaving() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(depth: 5, title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: longAutoSaveDelay)
        await store.load()
        #expect(store.storageReportsExternalChanges)

        // Control: while the stream is open, a save reads first.
        try await store.save()
        #expect(storage.loadCount == 2, "a save did not read storage while it reported changes")

        storage.finishExternalChangeStream()
        #expect(await waitUntil { !store.storageReportsExternalChanges }, "the store never saw the stream finish")

        store.value.title = "local"
        storage.replaceStoredData(try encodedSettings(depth: 8, title: "external"))
        try await store.save()
        let saveWithoutSuspending: () throws -> Void = store.save
        try saveWithoutSuspending()

        #expect(storage.loadCount == 2, "a save read storage after the stream finished")
        #expect(storage.saveCount == 3)
        // Without the read the save overwrites, as it did before watching.
        let persisted = try storage.storedData.map { try JSONDecoder().decode(TabledSettings.self, from: $0) }
        #expect(persisted?.title == "local")
        #expect(persisted?.general.depth == 5)
    }

    @Test("a read error other than nothing stored is ignored, and the save still writes")
    func otherReadErrorsAreIgnoredAndSaveStillWrites() async throws {
        let storage = ControllableStorage(initialData: try encodedSettings(depth: 5, title: "stored"))
        let store = SettingsStore(defaultValue: TabledSettings(), storage: storage, autoSaveDelay: longAutoSaveDelay)
        await store.load()
        let modelBeforeReload = store.value

        store.value.title = "local"
        storage.failLoads(with: UnreadableStorageError())

        // A report whose read-back fails leaves everything as it was.
        store.reloadAfterExternalChange()
        #expect(storage.loadCount == 2)
        #expect(!store.isSavingSuspended, "a failed read-back suspended saving")
        #expect(store.value === modelBeforeReload)
        #expect(store.value.title == "local")

        // Both saves read first, fail to, and write anyway.
        try await store.save()
        #expect(storage.loadCount == 3)
        #expect(storage.saveCount == 1, "a failed read before the save stopped the write")
        store.value.title = "local again"
        let saveWithoutSuspending: () throws -> Void = store.save
        try saveWithoutSuspending()
        #expect(storage.loadCount == 4)
        #expect(storage.saveCount == 2, "a failed read before the synchronous save stopped the write")
        #expect(!store.isSavingSuspended)

        storage.failLoads(with: nil)
        let persisted = try JSONDecoder().decode(TabledSettings.self, from: try storage.load())
        #expect(persisted.title == "local again")
        #expect(persisted.general.depth == 5)
    }
}

#endif
