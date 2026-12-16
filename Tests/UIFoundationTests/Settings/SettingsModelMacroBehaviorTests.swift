#if Settings

import Foundation
import Observation
import OSToolbox
import Testing

@testable import UIFoundationSettings

// End-to-end behavior of `@SettingsModel`: a model whose observation list and
// property table the macro generates, wired to a real `SettingsStore`.

/// Records every write so tests can count them, and plays back the last one.
private final class RecordingStorage: SettingsStorage {
    private struct State {
        var recordedSaveCount = 0
        var storedData: Data?
    }

    private let state = Mutex(State())

    var saveCount: Int {
        state.withLock { $0.recordedSaveCount }
    }

    func save(_ data: Data) throws {
        state.withLock { state in
            state.recordedSaveCount += 1
            state.storedData = data
        }
    }

    func load() throws -> Data {
        guard let storedData = state.withLock({ $0.storedData }) else {
            throw FileSystemSettingsStorage.LoadError.noStoredData
        }
        return storedData
    }

    func decodedValue<Value: Decodable>(as type: Value.Type) throws -> Value? {
        guard let storedData = state.withLock({ $0.storedData }) else { return nil }
        return try JSONDecoder().decode(Value.self, from: storedData)
    }
}

private final class ObservationChangeRecorder: Sendable {
    private let recordedChangeCount = Mutex(0)

    var changeCount: Int {
        recordedChangeCount.withLock { $0 }
    }

    func recordChange() {
        recordedChangeCount.withLock { $0 += 1 }
    }
}

/// Long enough for the debounce to elapse, short enough not to drag the suite.
private let autoSaveDelay = Duration.milliseconds(40)

/// Polls instead of sleeping a fixed span: the auto-save task is main-actor
/// isolated, and the main actor is busy with other suites in a full run.
@MainActor
private func waitUntil(
    attempts: Int = 300,
    _ condition: @MainActor () async -> Bool
) async -> Bool {
    for _ in 0 ..< attempts {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

/// Waits out the debounce plus a margin, for assertions that something did
/// *not* happen — where there is no state change to poll for.
@MainActor
private func waitPastAutoSave() async {
    try? await Task.sleep(for: autoSaveDelay * 6)
}

private struct MacroBehaviorGeneral: Codable, Equatable {
    var depth = 3
    var isEnabled = false
}

/// The shape both macro-backed models share, so one scenario can drive either.
private protocol MacroBehaviorSettings: SettingsModel {
    init()
    var general: MacroBehaviorGeneral { get set }
    var title: String { get set }
    var volume: Int { get set }
    var volumeDidSetCount: Int { get }
    var lastOpenedPage: String { get set }
}

/// The names the macro must persist, in declaration order.
private let expectedPersistedPropertyNames = ["general", "title", "volume"]

/// `@SettingsModel` inside `@Observable`, the order the documentation shows.
///
/// Declares no `SettingsModel` conformance, so the macro's extension adds it.
@Observable
@SettingsModel
private final class MacroAfterObservableSettings {
    var general = MacroBehaviorGeneral()
    var title = "untitled"
    var volume = 5 {
        didSet { volumeDidSetCount += 1 }
    }

    @PersistenceIgnored var lastOpenedPage = ""
    @ObservationIgnored var volumeDidSetCount = 0
    static var instanceCount = 0
    var titleLength: Int { title.count }

    init() {}

    private enum CodingKeys: String, CodingKey {
        case general
        case title
        case volume
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        general = try container.decode(MacroBehaviorGeneral.self, forKey: .general)
        title = try container.decode(String.self, forKey: .title)
        volume = try container.decode(Int.self, forKey: .volume)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(general, forKey: .general)
        try container.encode(title, forKey: .title)
        try container.encode(volume, forKey: .volume)
    }
}

extension MacroAfterObservableSettings: MacroBehaviorSettings {}

/// `@SettingsModel` outside `@Observable`; otherwise identical.
@SettingsModel
@Observable
private final class MacroBeforeObservableSettings {
    var general = MacroBehaviorGeneral()
    var title = "untitled"
    var volume = 5 {
        didSet { volumeDidSetCount += 1 }
    }

    @PersistenceIgnored var lastOpenedPage = ""
    @ObservationIgnored var volumeDidSetCount = 0
    static var instanceCount = 0
    var titleLength: Int { title.count }

    init() {}

    private enum CodingKeys: String, CodingKey {
        case general
        case title
        case volume
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        general = try container.decode(MacroBehaviorGeneral.self, forKey: .general)
        title = try container.decode(String.self, forKey: .title)
        volume = try container.decode(Int.self, forKey: .volume)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(general, forKey: .general)
        try container.encode(title, forKey: .title)
        try container.encode(volume, forKey: .volume)
    }
}

extension MacroBeforeObservableSettings: MacroBehaviorSettings {}

/// A compiled model with one branch marked for synchronization, so the marker's
/// declaration and the generated table type-check against the real library.
@Observable
@SettingsModel
private final class CloudSynchronizedMacroSettings {
    @CloudSynchronized var general = MacroBehaviorGeneral()
    var title = "untitled"

    init() {}

    private enum CodingKeys: String, CodingKey {
        case general
        case title
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        general = try container.decode(MacroBehaviorGeneral.self, forKey: .general)
        title = try container.decode(String.self, forKey: .title)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(general, forKey: .general)
        try container.encode(title, forKey: .title)
    }
}

/// One edit to one persisted branch, and how to recognise it in what was saved.
private struct BranchEdit<Settings: MacroBehaviorSettings> {
    let propertyName: String
    let apply: (Settings) -> Void
    let isPersisted: (Settings) -> Bool

    static var everyPersistedBranch: [BranchEdit] {
        [
            BranchEdit(propertyName: "general", apply: { $0.general.depth = 7 }, isPersisted: { $0.general.depth == 7 }),
            BranchEdit(propertyName: "title", apply: { $0.title = "renamed" }, isPersisted: { $0.title == "renamed" }),
            BranchEdit(propertyName: "volume", apply: { $0.volume = 9 }, isPersisted: { $0.volume == 9 }),
        ]
    }
}

/// What one model type did across the shared scenario, compared between the
/// two macro orders.
private struct ScenarioOutcome: Equatable {
    var persistedPropertyNames: [String] = []
    var savesAfterIgnoredEdit = 0
    var savedEveryBranchEdit: [String: Bool] = [:]
    var volumeDidSetCount = 0
}

@MainActor
@Suite("SettingsModel macro behavior")
struct SettingsModelMacroBehaviorTests {
    @Test("an edit to every persisted branch schedules a save")
    func editToEveryPersistedBranchSchedulesASave() async throws {
        guard #available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *) else { return }
        let edits = BranchEdit<MacroAfterObservableSettings>.everyPersistedBranch
        // A branch added to the model without an edit here fails this first.
        #expect(edits.map(\.propertyName) == expectedPersistedPropertyNames)

        for edit in edits {
            let storage = RecordingStorage()
            let store = SettingsStore(
                defaultValue: MacroAfterObservableSettings(),
                storage: storage,
                autoSaveDelay: autoSaveDelay
            )

            edit.apply(store.value)

            #expect(await waitUntil { storage.saveCount == 1 }, "the edit to '\(edit.propertyName)' was never persisted")
            let persisted = try storage.decodedValue(as: MacroAfterObservableSettings.self)
            #expect(persisted.map(edit.isPersisted) == true, "the saved '\(edit.propertyName)' is not the edited value")
        }
    }

    @Test("an edit to a @PersistenceIgnored property does not save")
    func editToAnIgnoredPropertyDoesNotSave() async throws {
        guard #available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *) else { return }
        let storage = RecordingStorage()
        let store = SettingsStore(
            defaultValue: MacroAfterObservableSettings(),
            storage: storage,
            autoSaveDelay: autoSaveDelay
        )

        store.value.lastOpenedPage = "appearance"
        await waitPastAutoSave()
        #expect(storage.saveCount == 0, "an ignored property scheduled a save")

        // The store is still listening: a persisted edit afterwards saves, so
        // the zero above is not a store that observes nothing at all.
        store.value.title = "renamed"
        #expect(await waitUntil { storage.saveCount == 1 }, "the persisted edit after the ignored one was never saved")
    }

    @Test("a branch with didSet still saves and still runs its observer")
    func branchWithDidSetStillSaves() async throws {
        guard #available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *) else { return }
        let storage = RecordingStorage()
        let store = SettingsStore(
            defaultValue: MacroAfterObservableSettings(),
            storage: storage,
            autoSaveDelay: autoSaveDelay
        )

        store.value.volume = 9

        #expect(store.value.volumeDidSetCount == 1)
        #expect(await waitUntil { storage.saveCount == 1 }, "the edit to the didSet branch was never persisted")
        let persisted = try storage.decodedValue(as: MacroAfterObservableSettings.self)
        #expect(persisted?.volume == 9)
    }

    @Test("@SettingsModel behaves the same on either side of @Observable")
    func macroBeforeAndAfterObservableBehaveTheSame() async throws {
        guard #available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *) else { return }
        let afterObservable = try await runScenario(MacroAfterObservableSettings.self)
        let beforeObservable = try await runScenario(MacroBeforeObservableSettings.self)

        let expected = ScenarioOutcome(
            persistedPropertyNames: expectedPersistedPropertyNames,
            savesAfterIgnoredEdit: 0,
            savedEveryBranchEdit: ["general": true, "title": true, "volume": true],
            volumeDidSetCount: 1
        )
        #expect(afterObservable == expected)
        #expect(beforeObservable == expected)
    }

    @Test("the property table lists exactly the properties the store observes")
    func tableMatchesTheObservedProperties() {
        guard #available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *) else { return }
        let table = MacroAfterObservableSettings.persistedProperties
        #expect(table.map(\.name) == expectedPersistedPropertyNames)

        // Every table entry is observed: writing it through the table's own
        // key path is seen by tracking on `accessPersistedValues()`.
        let differingSource = MacroAfterObservableSettings()
        BranchEdit<MacroAfterObservableSettings>.everyPersistedBranch.forEach { $0.apply(differingSource) }
        for entry in table {
            let model = MacroAfterObservableSettings()
            let changeRecorder = ObservationChangeRecorder()
            withObservationTracking {
                model.accessPersistedValues()
            } onChange: {
                changeRecorder.recordChange()
            }

            entry.copyValue(differingSource, model)

            #expect(changeRecorder.changeCount == 1, "writing '\(entry.name)' was not observed")
        }

        // And nothing outside the table is: an ignored write goes unseen.
        let model = MacroAfterObservableSettings()
        let changeRecorder = ObservationChangeRecorder()
        withObservationTracking {
            model.accessPersistedValues()
        } onChange: {
            changeRecorder.recordChange()
        }
        model.lastOpenedPage = "appearance"
        #expect(changeRecorder.changeCount == 0, "a property outside the table was observed")
    }

    @Test("@CloudSynchronized marks its branch in the compiled table, and only that one")
    func compiledTableCarriesTheSynchronizationMark() {
        guard #available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *) else { return }
        let table = CloudSynchronizedMacroSettings.persistedProperties
        #expect(table.map(\.name) == ["general", "title"])
        #expect(table.map(\.isCloudSynchronized) == [true, false])
        #expect(MacroAfterObservableSettings.persistedProperties.allSatisfy { !$0.isCloudSynchronized })
    }

    /// Drives one model type through an ignored edit, then one store per
    /// persisted branch.
    private func runScenario<Settings: MacroBehaviorSettings>(
        _ settingsType: Settings.Type
    ) async throws -> ScenarioOutcome {
        var outcome = ScenarioOutcome()
        outcome.persistedPropertyNames = Settings.persistedProperties.map(\.name)

        let ignoredEditStorage = RecordingStorage()
        let ignoredEditStore = SettingsStore(defaultValue: Settings(), storage: ignoredEditStorage, autoSaveDelay: autoSaveDelay)
        ignoredEditStore.value.lastOpenedPage = "appearance"
        await waitPastAutoSave()
        outcome.savesAfterIgnoredEdit = ignoredEditStorage.saveCount

        for edit in BranchEdit<Settings>.everyPersistedBranch {
            let storage = RecordingStorage()
            let store = SettingsStore(defaultValue: Settings(), storage: storage, autoSaveDelay: autoSaveDelay)
            edit.apply(store.value)
            let saved = await waitUntil { storage.saveCount == 1 }
            let persisted = try storage.decodedValue(as: Settings.self)
            outcome.savedEveryBranchEdit[edit.propertyName] = saved && persisted.map(edit.isPersisted) == true
            if edit.propertyName == "volume" {
                outcome.volumeDidSetCount = store.value.volumeDidSetCount
            }
        }
        return outcome
    }
}

#endif
