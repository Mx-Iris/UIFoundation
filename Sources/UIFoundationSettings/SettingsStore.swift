#if Settings

import Foundation
import Observation
import OSToolbox

/// Holds an observable settings object and persists it.
///
/// The store observes every property touched by
/// ``SettingsModel/accessPersistedValues()`` and writes the model back to
/// ``SettingsStorage`` a short while after one changes, coalescing bursts into
/// a single write. Hosts never call save after ordinary edits.
///
/// ```swift
/// @Observable
/// @SettingsModel        // writes accessPersistedValues() for you
/// final class Settings: PersistentSettings {
///     var general = General()
///     var appearance = Appearance()
///
///     @MainActor
///     static let store = SettingsStore(
///         defaultValue: Settings(),
///         storage: FileSystemSettingsStorage(applicationDirectoryName: "MyApp")
///     )
/// }
/// ```
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
@MainActor
@Observable
public final class SettingsStore<Value: SettingsModel> {
    /// What a ``load()`` attempt did, so hosts can log it. Ignorable.
    public enum LoadOutcome {
        /// Stored settings were decoded and adopted.
        case loaded
        /// Nothing stored yet; the default value is still in effect.
        case noStoredData
        /// Something was stored but could not be read or decoded; the default
        /// value is still in effect and the stored data is left untouched.
        /// Saving is suspended so nothing is written over that data — the same
        /// suspension that reading back an external change, or the read
        /// before a save, imposes when it finds bytes this build cannot
        /// decode. It lasts until ``resumeSaving()``, a later ``load()`` that
        /// succeeds or finds nothing stored, or a read-back that finds a
        /// decodable payload or the data deleted.
        case failed(any Error)
    }

    /// Why ``save()`` wrote nothing.
    public enum SaveError: Error {
        /// The last ``load()`` failed, or storage was found holding bytes
        /// this build cannot decode — read back after an external change, or
        /// in the read before this save. Writing would replace that data, and
        /// with it a later build's chance to recover the settings. Call
        /// ``resumeSaving()`` to replace it anyway.
        case storedDataNotLoaded
    }

    /// Whether writes are held back because the last ``load()`` failed, or
    /// storage was later found holding bytes this build cannot decode.
    ///
    /// While this is `true`, edits stay in memory: no auto-save runs and
    /// ``save()`` throws ``SaveError/storedDataNotLoaded``. A later ``load()``
    /// that succeeds, or that finds nothing stored, clears it; so do a
    /// decodable payload read back from storage, a read-back that finds the
    /// data deleted — an auto-save then writes the value in memory — and
    /// ``resumeSaving()``.
    @ObservationIgnored
    public private(set) var isSavingSuspended = false

    /// The current settings object.
    ///
    /// Replacing it updates observers and moves persistence observation to the
    /// replacement. Mutating one of its `@Observable` properties preserves
    /// property-level observation granularity.
    public var value: Value

    @ObservationIgnored
    private let storage: any SettingsStorage

    @ObservationIgnored
    private let autoSaveDelay: Duration

    @ObservationIgnored
    private var autoSaveTask: Task<Void, Never>?

    /// Identifies the currently armed one-shot Observation registration. A
    /// newer registration makes callbacks from a replaced model harmless.
    @ObservationIgnored
    private var observationGeneration = 0

    /// Whether the first arming has checked the property table, so later
    /// re-arms — after a load, after an explicit save — stay quiet.
    @ObservationIgnored
    private var hasCheckedReferenceTypeBranches = false

    /// Every branch name reported as a reference type, one entry per report;
    /// tests read it instead of the log. Appended to rather than assigned, so
    /// a second report shows up as a duplicate.
    @ObservationIgnored
    private(set) var reportedReferenceTypeBranchNames: [String] = []

    /// The bytes last read from or written to storage — `nil` before the
    /// first load and when nothing is stored. A reported change that reads
    /// back these same bytes is this store's own write, or no change at all.
    ///
    /// Bytes read back but not decodable are recorded too, so restoring the
    /// file to what was there before still reads as a change and resumes
    /// saving.
    @ObservationIgnored
    private var lastPersistedData: Data?

    /// Each branch's sorted-keys encoding as of the last load, save or
    /// merged external change, keyed by ``PersistedProperty/name``. A
    /// branch whose current encoding differs was changed here and not yet
    /// written; a merge leaves such a branch's entry as it was, so it stays
    /// that way. Empty for a model without a property table.
    @ObservationIgnored
    private(set) var persistedBaseline: [String: Data] = [:]

    /// Counts merges that wrote an external value into memory. The
    /// asynchronous ``save()`` compares it across its write: a merge made
    /// while the write was in flight left memory ahead of what the write put
    /// in storage.
    @ObservationIgnored
    private var memoryChangingMergeCount = 0

    /// Iterates the storage's external change stream; started by the first
    /// load, cancelled when the store goes away.
    @ObservationIgnored
    private var externalChangeTask: Task<Void, Never>?

    /// Whether the storage's change stream is still open. A storage that
    /// cannot report changes ends it at once, which sets this back to
    /// `false`. While it is `true`, both ``save()`` overloads read storage
    /// before writing.
    @ObservationIgnored
    private(set) var storageReportsExternalChanges = false

    /// - Parameters:
    ///   - defaultValue: Used until ``load()`` replaces it, and kept as-is if
    ///     there is nothing stored.
    ///   - storage: Where to persist.
    ///   - autoSaveDelay: How long to wait after the last change before
    ///     writing. Changes inside one delay window collapse into one write.
    public init(
        defaultValue: Value,
        storage: any SettingsStorage,
        autoSaveDelay: Duration = .seconds(1)
    ) {
        value = defaultValue
        self.storage = storage
        self.autoSaveDelay = autoSaveDelay
        armPersistenceObservation()
    }

    deinit {
        // The task holds the store weakly but waits on the stream for good;
        // cancelling it ends the iteration, which ends the stream and with it
        // the storage's watching.
        externalChangeTask?.cancel()
    }

    /// Reads stored settings and adopts them, keeping the default value if
    /// there is nothing to read.
    ///
    /// Call once at launch. Run any data migration *after* this returns — the
    /// replacement model is already being observed, so a migration edit takes
    /// the normal auto-save path.
    ///
    /// After the first call, whatever its outcome, the store listens for
    /// changes the storage reports (see
    /// ``SettingsStorage/makeExternalChangeStream()``) and reads them back.
    @discardableResult
    public func load() async -> LoadOutcome {
        defer { startListeningForExternalChangesIfNeeded() }
        let data: Data
        do {
            data = try await storage.load()
        } catch {
            return recordOutcome(recordFailedRead(error))
        }
        return recordOutcome(adopt(data))
    }

    /// Synchronous counterpart of ``load()`` — the same read, finished before
    /// the call returns. The compiler picks this overload in synchronous
    /// contexts.
    ///
    /// For a host that must have the stored settings in place before it
    /// returns from a launch callback. On iOS the first scene connects right
    /// after `application(_:didFinishLaunchingWithOptions:)` returns, and a
    /// task started there to call the asynchronous ``load()`` may not have run
    /// by then, so the scene would read the default value.
    @discardableResult
    public func load() -> LoadOutcome {
        defer { startListeningForExternalChangesIfNeeded() }
        let data: Data
        do {
            data = try storage.load()
        } catch {
            return recordOutcome(recordFailedRead(error))
        }
        return recordOutcome(adopt(data))
    }

    /// Lets saving replace stored data this build could not decode — found by
    /// the last ``load()``, by reading back an external change, or by the
    /// read before a save.
    ///
    /// For a host that has decided to give that data up — after telling the
    /// user, or after copying it aside. The next auto-save or ``save()``
    /// writes the current value over it. Not needed when the data goes away
    /// by itself: a read-back that finds a decodable payload, or finds the
    /// data deleted, resumes saving on its own. Does nothing when saving is
    /// not suspended.
    public func resumeSaving() {
        isSavingSuspended = false
    }

    /// Suspends saving after a failed load, so the defaults never land on
    /// top of data this build could not read; any other outcome resumes it.
    private func recordOutcome(_ outcome: LoadOutcome) -> LoadOutcome {
        if case .failed = outcome {
            autoSaveTask?.cancel()
            autoSaveTask = nil
            isSavingSuspended = true
        } else {
            isSavingSuspended = false
        }
        return outcome
    }

    /// Nothing stored is not a failure: the default value simply stays.
    private static func outcome(ofFailedLoad error: any Error) -> LoadOutcome {
        if case FileSystemSettingsStorage.LoadError.noStoredData = error {
            return .noStoredData
        }
        return .failed(error)
    }

    /// Records a load that read nothing. The value in effect — the default,
    /// or whatever was loaded before — becomes the baseline, so an external
    /// change arriving later finds no branch changed here.
    private func recordFailedRead(_ error: any Error) -> LoadOutcome {
        recordPersisted(nil, branches: encodedBranches())
        return Self.outcome(ofFailedLoad: error)
    }

    /// Decodes a stored payload and makes it the current value.
    private func adopt(_ data: Data) -> LoadOutcome {
        do {
            replaceValue(with: try JSONDecoder().decode(Value.self, from: data))
            recordPersisted(data, branches: encodedBranches())
            return .loaded
        } catch {
            // The bytes stay on record even though they could not be read; see
            // `lastPersistedData`.
            recordPersisted(data, branches: encodedBranches())
            return .failed(error)
        }
    }

    /// Makes `newValue` the current value without that replacement
    /// scheduling a save.
    private func replaceValue(with newValue: Value) {
        value = newValue
        // Re-arm synchronously before returning. The callback registered on
        // the old object is deferred to the main actor and will discard
        // itself after seeing the newer generation.
        armPersistenceObservation()
    }

    // MARK: - External changes

    /// Starts iterating the storage's external change stream, once per store.
    private func startListeningForExternalChangesIfNeeded() {
        guard externalChangeTask == nil else { return }
        let externalChanges = storage.makeExternalChangeStream()
        storageReportsExternalChanges = true
        externalChangeTask = Task { [weak self] in
            for await _ in externalChanges {
                guard let self else { return }
                self.reloadAfterExternalChange()
            }
            // A storage that cannot report changes ends the stream at once.
            self?.storageReportsExternalChanges = false
        }
    }

    /// Reads the storage back after it reported a change and merges what it
    /// finds into the current value (see ``merge(_:)``), unless it is what
    /// this store last read or wrote. When a branch changed here was kept,
    /// an auto-save writes the merged value back.
    ///
    /// Nothing stored, or a read that fails, leaves the value alone: the
    /// next save writes it again. Bytes that do not decode suspend saving,
    /// as a failed ``load()`` does, so nothing is written over them; a later
    /// readable change resumes it, and so does finding nothing stored, after
    /// which an auto-save writes the value in memory.
    func reloadAfterExternalChange() {
        switch readBackAndMerge() {
        case .merged(keptLocalBranch: true), .storageEmptiedWhileSuspended:
            // Storage now lacks the branches kept here — or everything, once
            // the unreadable data is gone; writing the value brings it level.
            scheduleAutoSave()
        case .merged(keptLocalBranch: false), .unchanged, .undecodable:
            // With no branch kept, storage already holds the merged value,
            // and writing would only echo it back to whoever changed it.
            break
        }
    }

    /// What ``readBackAndMerge()`` found in storage.
    private enum ReadBackOutcome {
        /// Nothing to merge: nothing stored while saving was not suspended, a
        /// read that failed, or the bytes this store last read or wrote.
        case unchanged
        /// Nothing stored while saving was suspended. The unreadable data is
        /// gone, so there is nothing left to protect: saving is resumed, and
        /// the value in memory has yet to be written.
        case storageEmptiedWhileSuspended
        /// Bytes this build cannot decode. Saving is now suspended.
        case undecodable
        /// A changed payload, merged into the current value.
        case merged(keptLocalBranch: Bool)
    }

    /// Reads storage synchronously and merges what changed there since this
    /// store last read or wrote it — the shared half of
    /// ``reloadAfterExternalChange()`` and the read before a save.
    ///
    /// Nothing stored, or a read that fails, changes nothing — except that
    /// finding nothing stored while saving is suspended resumes it, as a
    /// ``load()`` that finds nothing does. Bytes that do not decode are
    /// recorded and suspend saving, as a failed ``load()`` does. A payload
    /// that decodes is merged (see ``merge(_:)``), becomes the baseline, and
    /// resumes saving.
    private func readBackAndMerge() -> ReadBackOutcome {
        let data: Data
        do {
            data = try storage.load()
        } catch FileSystemSettingsStorage.LoadError.noStoredData {
            guard isSavingSuspended else {
                #log(.info, "Settings for \(String(describing: Value.self), privacy: .public) are not in storage; keeping the current value, the next save writes it again")
                return .unchanged
            }
            #log(.info, "The undecodable settings for \(String(describing: Value.self), privacy: .public) were removed from storage; saving resumes and writes the current value")
            // The baseline stays: edits made while suspended still count as
            // changed here, should an external write arrive before the save.
            lastPersistedData = nil
            _ = recordOutcome(.noStoredData)
            return .storageEmptiedWhileSuspended
        } catch {
            #log(.error, "Could not read back settings for \(String(describing: Value.self), privacy: .public): \(String(describing: error), privacy: .public)")
            return .unchanged
        }
        guard data != lastPersistedData else { return .unchanged }

        let incoming: Value
        do {
            incoming = try JSONDecoder().decode(Value.self, from: data)
        } catch {
            #log(.error, "Settings for \(String(describing: Value.self), privacy: .public) were changed externally into something this build cannot decode; saving is suspended so they are not overwritten: \(String(describing: error), privacy: .public)")
            lastPersistedData = data
            _ = recordOutcome(.failed(error))
            return .undecodable
        }
        let mergeResult = merge(incoming)
        recordPersisted(data, branches: mergeResult.baseline)
        _ = recordOutcome(.loaded)
        return .merged(keptLocalBranch: mergeResult.keptLocalBranch)
    }

    /// Reads storage before a save, when it can report external changes, so
    /// a write made there whose report has not been handled yet is merged in
    /// instead of overwritten. A storage that cannot report changes is not
    /// read: the save costs what it always did.
    ///
    /// Synchronous in both ``save()`` overloads — the payload is small, and
    /// the synchronous overload must not suspend anyway.
    ///
    /// Throws ``SaveError/storedDataNotLoaded`` when storage holds bytes this
    /// build cannot decode: saving is suspended then, as after a failed
    /// ``load()``, and nothing is written over them. Nothing stored, or a
    /// read that fails, lets the save go ahead. Both callers return early
    /// while saving is suspended, so this read never finds storage emptied
    /// under a suspension; only a reload does.
    private func readStorageBeforeSaving() throws {
        guard storageReportsExternalChanges else { return }
        if case .undecodable = readBackAndMerge() {
            throw SaveError.storedDataNotLoaded
        }
    }

    /// What ``merge(_:)`` left behind.
    private struct MergeResult {
        /// The branch encodings storage holds after the change: the external
        /// value's for adopted branches, the old baseline's for kept ones.
        var baseline: [String: Data]
        /// Whether a branch changed here was kept over the external value.
        var keptLocalBranch: Bool
    }

    /// Brings an externally changed value into the current one.
    ///
    /// With a property table, branch by branch: a branch changed here and
    /// not yet written — its encoding differs from the baseline, or cannot be
    /// produced — keeps the local value; every other branch takes the
    /// external value, written into the current object through its key path
    /// only when the two differ, so the object stays and only the branches
    /// that really changed notify their observers. A branch changed here
    /// that already equals the external value counts as written.
    ///
    /// Without a table the branches cannot be told apart, so the external
    /// value is taken whole: the local value is replaced, and an unsaved
    /// local edit goes with it. The pending save of such an edit is dropped
    /// too — it would only write the external value straight back.
    ///
    /// Either way the writes schedule nothing: observation is re-armed right
    /// after them, which makes the callbacks they caused stale. The caller
    /// schedules a save when one is needed.
    private func merge(_ incoming: Value) -> MergeResult {
        let properties = Value.persistedProperties
        guard !properties.isEmpty else {
            autoSaveTask?.cancel()
            autoSaveTask = nil
            replaceValue(with: incoming)
            memoryChangingMergeCount += 1
            return MergeResult(baseline: [:], keptLocalBranch: false)
        }

        var baseline = persistedBaseline
        var keptLocalBranch = false
        var changedMemory = false
        for property in properties {
            let localEncoding = try? property.encodedValue(value)
            let incomingEncoding = try? property.encodedValue(incoming)
            let isChangedHere = localEncoding == nil || localEncoding != persistedBaseline[property.name]
            if isChangedHere, localEncoding == nil || localEncoding != incomingEncoding {
                keptLocalBranch = true
                continue
            }
            if localEncoding != incomingEncoding {
                property.copyValue(incoming, value)
                changedMemory = true
            }
            baseline[property.name] = incomingEncoding
        }
        if changedMemory {
            memoryChangingMergeCount += 1
        }
        // Without a branch kept here, a save still pending would write storage's
        // own content back to it.
        if !keptLocalBranch {
            autoSaveTask?.cancel()
            autoSaveTask = nil
        }
        armPersistenceObservation()
        return MergeResult(baseline: baseline, keptLocalBranch: keptLocalBranch)
    }

    /// Each branch's sorted-keys encoding, keyed by name. A branch that fails
    /// to encode is left out, so it never matches the current encoding.
    private func encodedBranches() -> [String: Data] {
        var encodings: [String: Data] = [:]
        for property in Value.persistedProperties {
            encodings[property.name] = try? property.encodedValue(value)
        }
        return encodings
    }

    /// Records what storage now holds: its bytes, and the branches' encodings
    /// taken when those bytes were produced.
    private func recordPersisted(_ data: Data?, branches: [String: Data]) {
        lastPersistedData = data
        persistedBaseline = branches
    }

    /// Writes immediately instead of waiting out the auto-save delay, and
    /// cancels the pending write. Use when the app is about to terminate.
    ///
    /// When the storage reports external changes, storage is read first and
    /// anything changed there is merged in before the write, so a change
    /// whose report has not arrived yet is not overwritten.
    ///
    /// Throws ``SaveError/storedDataNotLoaded`` and writes nothing while
    /// ``isSavingSuspended`` is `true`, or when that read finds bytes this
    /// build cannot decode.
    public func save() async throws {
        prepareForExplicitSave()
        guard !isSavingSuspended else { throw SaveError.storedDataNotLoaded }
        try readStorageBeforeSaving()
        let data = try JSONEncoder().encode(value)
        // Taken before the write suspends, so an edit made meanwhile still
        // counts as unsaved.
        let branches = encodedBranches()
        let mergeCountBeforeWrite = memoryChangingMergeCount
        // The storage's asynchronous write may leave the main actor, and an
        // external change can be read back and merged before it returns.
        try await storage.save(data)
        // Storage holds what this write put there, so that is what is
        // recorded, merge or no merge.
        recordPersisted(data, branches: branches)
        // A merge made meanwhile left memory ahead of storage, and this write
        // may have replaced the external value it merged. The branches it
        // took now differ from the baseline just recorded; write them back.
        if memoryChangingMergeCount != mergeCountBeforeWrite {
            scheduleAutoSave()
        }
    }

    /// Synchronous counterpart of ``save()`` — the same immediate write,
    /// finished before the call returns. The compiler picks this overload in
    /// synchronous contexts.
    ///
    /// The motivating call site is `applicationShouldTerminate(_:)`: flush
    /// here and reply `.terminateNow`. See ``SettingsStorage`` for why
    /// deferring the write behind `.terminateLater` deadlocks instead.
    ///
    /// Reads storage first, as the asynchronous overload does.
    ///
    /// Throws ``SaveError/storedDataNotLoaded`` and writes nothing while
    /// ``isSavingSuspended`` is `true`, or when that read finds bytes this
    /// build cannot decode.
    public func save() throws {
        prepareForExplicitSave()
        guard !isSavingSuspended else { throw SaveError.storedDataNotLoaded }
        try readStorageBeforeSaving()
        let data = try JSONEncoder().encode(value)
        // No suspension point from here to the record, so no reload can merge
        // anything in between; the asynchronous overload has to check.
        let branches = encodedBranches()
        try storage.save(data)
        recordPersisted(data, branches: branches)
    }

    /// A property mutation may have fired Observation's callback but not yet
    /// run its deferred main-actor work. Advancing the generation makes that
    /// stale callback a no-op, so it cannot schedule a duplicate save after
    /// an explicit one.
    private func prepareForExplicitSave() {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        armPersistenceObservation()
    }

    private func armPersistenceObservation() {
        reportReferenceTypeBranchesIfNeeded()
        observationGeneration += 1
        let armedGeneration = observationGeneration

        withObservationTracking {
            // Reading `value` observes whole-object replacement. The model hook
            // then reads each persisted @Observable property so in-place edits
            // are observed without collapsing business listeners onto one root
            // value.
            value.accessPersistedValues()
        } onChange: { [weak self] in
            // Observation calls onChange from willSet. Hop to the main actor so
            // the mutation commits before saving and before the one-shot
            // registration is installed again.
            Task { @MainActor [weak self] in
                guard let self, self.observationGeneration == armedGeneration else { return }
                self.scheduleAutoSave()
                self.armPersistenceObservation()
            }
        }
    }

    /// The names of the model's branches that hold a class instance.
    ///
    /// Observation sees such a branch only when it is replaced: editing the
    /// instance in place schedules no save. A class wrapped in an optional or
    /// an array is not counted — following it would make the rule complicated
    /// and noisy. Empty for a model without a property table.
    static func referenceTypeBranchNames() -> [String] {
        Value.persistedProperties
            .filter(\.valueIsReferenceType)
            .map(\.name)
    }

    /// Reports reference-type branches once per store, on its first arming.
    ///
    /// A fault rather than a trap: replacing such a branch as a whole still
    /// saves, and a host may rely on exactly that.
    private func reportReferenceTypeBranchesIfNeeded() {
        guard !hasCheckedReferenceTypeBranches else { return }
        hasCheckedReferenceTypeBranches = true
        for branchName in Self.referenceTypeBranchNames() {
            reportedReferenceTypeBranchNames.append(branchName)
            #log(.fault, "Settings branch '\(branchName, privacy: .public)' of \(String(describing: Value.self), privacy: .public) is a reference type: editing it in place does not schedule a save; replace the whole value instead.")
        }
    }

    private func scheduleAutoSave() {
        autoSaveTask?.cancel()
        autoSaveTask = Task { [autoSaveDelay] in
            try? await Task.sleep(for: autoSaveDelay)
            guard !Task.isCancelled else { return }
            try? await save()
        }
    }
}

/// Carries the store's logger.
///
/// `@Loggable` sits here rather than on ``SettingsStore`` because its members
/// are marked available from macOS 11, and on a class marked available from
/// macOS 14 that is an error ("cannot be more available than enclosing
/// scope"). On a protocol the members are default implementations with no
/// enclosing availability to exceed.
@Loggable(subsystem: "UIFoundationSettings", category: "SettingsStore")
protocol SettingsStoreLogging {}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
extension SettingsStore: SettingsStoreLogging {}

#endif
