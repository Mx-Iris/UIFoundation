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

    /// Each branch's sorted-keys encoding as of the last save, merged
    /// external change, or load that decoded something — or the first load,
    /// whatever it found — keyed by ``PersistedProperty/name``. A branch
    /// whose current encoding differs was changed here and not yet written;
    /// a merge leaves such a branch's entry as it was, so it stays that way.
    /// Empty for a model without a property table.
    @ObservationIgnored
    private(set) var persistedBaseline: [String: Data] = [:]

    /// The whole value's sorted-keys encoding as of the same moments as
    /// ``persistedBaseline``, except a merge that left a change made here
    /// unwritten — `nil` before the first load and when encoding failed. A
    /// current encoding that differs means memory holds a change made here
    /// and not yet written, listed in the property table or not. Kept for a
    /// model without a table too.
    @ObservationIgnored
    private(set) var persistedValueEncoding: Data?

    /// Whether a load, save or merge has recorded a baseline yet. Before
    /// one has, ``persistedBaseline`` and ``persistedValueEncoding`` are
    /// empty, not a record of anything stored.
    @ObservationIgnored
    private var hasRecordedPersistedState = false

    /// Whether ``persistedBaseline`` was taken from what storage really holds:
    /// a load that decoded the stored data, a successful write, or a merged
    /// read-back. `false` before any of them, and after a first load that
    /// found nothing stored or could not read it — there the baseline is only
    /// the default value in memory — until the first write.
    ///
    /// Cloud synchronization reads it before uploading a branch the cloud
    /// store lacks: defaults that never came from storage must not go up
    /// while iCloud's first download may still be on its way.
    @ObservationIgnored
    private(set) var persistedBaselineCameFromStorage = false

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

    /// Whether the first load has asked the storage for its change stream.
    /// Set before that load reads, so a second load running meanwhile does not
    /// ask again.
    @ObservationIgnored
    private var hasMadeExternalChangeStream = false

    /// Whether the storage's change stream is still open. A storage that
    /// cannot report changes ends it at once, which sets this back to
    /// `false`. While it is `true`, both ``save()`` overloads read storage
    /// before writing.
    @ObservationIgnored
    private(set) var storageReportsExternalChanges = false

    /// Whether a ``load()`` has recorded its outcome. Cloud synchronization
    /// starts only after one has: until then the local file is not the
    /// starting point yet.
    @ObservationIgnored
    private var hasRecordedLoadOutcome = false

    /// What the store needs to make a synchronizer whenever the person turns
    /// synchronization on.
    private struct CloudSynchronizationOffer {
        let makeCloudKeyValueStore: @MainActor () -> any CloudKeyValueStore
        /// Resolved: the configuration's, or the model's type name.
        let keyPrefix: String
        let choice: SettingsCloudSynchronizationChoice
    }

    /// `nil` when synchronization is not offered: the configuration is
    /// ``SettingsCloudSynchronization/disabled``, or the model marks no branch.
    private let cloudSynchronizationOffer: CloudSynchronizationOffer?

    /// Whether the configuration offers a store but the model marks no
    /// branch — a mistake the toggle reports when it appears.
    private let offersCloudSynchronizationWithoutSynchronizedBranch: Bool

    /// Backs ``isCloudSynchronizationEnabled``; observed, so a view reading
    /// that property updates when it changes.
    @ObservationIgnored
    private var isCloudSynchronizationOn: Bool

    /// Synchronizes the branches marked ``CloudSynchronized()``; `nil` while
    /// synchronization is off or not offered.
    @ObservationIgnored
    private(set) var cloudSynchronizer: SettingsCloudSynchronizer<Value>?

    /// How many times this store reported that synchronization is offered but
    /// the model has no synchronized branch; tests read it instead of the log.
    /// A count rather than a flag, so a test sees a second report should the
    /// once-per-store guard in ``reportUnavailableCloudSynchronizationIfNeeded()``
    /// ever stop holding.
    @ObservationIgnored
    private(set) var reportedMissingSynchronizedBranchCount = 0

    /// Whether this store can synchronize at all: its configuration offers a
    /// key-value store — anything but ``SettingsCloudSynchronization/disabled``
    /// — and the model marks at least one branch ``CloudSynchronized()``.
    public var isCloudSynchronizationAvailable: Bool {
        cloudSynchronizationOffer != nil
    }

    /// Whether the person turned iCloud synchronization on for this device.
    ///
    /// Remembered per device across launches, and always `false` while
    /// synchronization is unavailable (``isCloudSynchronizationAvailable``
    /// is `false`). Only
    /// `SettingsCloudSynchronizationToggle` changes it: whether settings
    /// leave the device is the person's decision, not the app's.
    ///
    /// Turning it on makes a synchronizer and starts it — at once after a
    /// load, or once the first load has run and saving is not suspended.
    /// Starting reconciles every synchronized branch, so values already in
    /// iCloud replace this device's, except a branch edited here and not yet
    /// written. Turning it off asks the key-value store once to push what it
    /// was handed, stops listening, and drops the synchronizer; the local file
    /// and iCloud keep their values. Setting it while unavailable, or to the
    /// value it has, does nothing.
    public package(set) var isCloudSynchronizationEnabled: Bool {
        get { isCloudSynchronizationOn }
        set { setCloudSynchronizationEnabled(newValue) }
    }

    /// - Parameters:
    ///   - defaultValue: Used until ``load()`` replaces it, and kept as-is if
    ///     there is nothing stored.
    ///   - storage: Where to persist.
    ///   - autoSaveDelay: How long to wait after the last change before
    ///     writing. Changes inside one delay window collapse into one write.
    ///   - cloudSynchronization: Through what the branches marked
    ///     ``CloudSynchronized()`` are synchronized between devices once the
    ///     person turns it on with `SettingsCloudSynchronizationToggle`; off
    ///     until then. While on, it starts after the first ``load()`` that
    ///     reads the stored settings or finds none, and not while saving is
    ///     suspended. A key longer than 128 UTF-16 code units — prefix and
    ///     branch name — stops the process here, on or off.
    public init(
        defaultValue: Value,
        storage: any SettingsStorage,
        autoSaveDelay: Duration = .seconds(1),
        cloudSynchronization: SettingsCloudSynchronization = .keyValueStore()
    ) {
        value = defaultValue
        self.storage = storage
        self.autoSaveDelay = autoSaveDelay
        let properties = Value.persistedProperties
        let hasSynchronizedBranch = properties.contains(where: \.isCloudSynchronized)
        if let makeCloudKeyValueStore = cloudSynchronization.makeCloudKeyValueStore, hasSynchronizedBranch {
            let keyPrefix = cloudSynchronization.keyPrefix ?? SettingsCloudSynchronization.defaultKeyPrefix(for: Value.self)
            SettingsCloudSynchronizer<Value>.checkKeyLengths(keyPrefix: keyPrefix, properties: properties)
            let offer = CloudSynchronizationOffer(
                makeCloudKeyValueStore: makeCloudKeyValueStore,
                keyPrefix: keyPrefix,
                choice: cloudSynchronization.choice ?? .userDefaults(.standard, keyPrefix: keyPrefix)
            )
            cloudSynchronizationOffer = offer
            isCloudSynchronizationOn = offer.choice.isEnabled()
        } else {
            cloudSynchronizationOffer = nil
            isCloudSynchronizationOn = false
        }
        offersCloudSynchronizationWithoutSynchronizedBranch = cloudSynchronization.makeCloudKeyValueStore != nil && !hasSynchronizedBranch
        if isCloudSynchronizationOn, let cloudSynchronizationOffer {
            cloudSynchronizer = makeCloudSynchronizer(from: cloudSynchronizationOffer)
        }
        armPersistenceObservation()
    }

    /// Logs, once per store, that synchronization is offered but the model
    /// marks no branch — or has no property table — so the toggle can never
    /// turn anything on. `SettingsCloudSynchronizationToggle` calls it when it
    /// appears: an app that never shows the toggle does not want
    /// synchronization, and the default configuration offers it to every store.
    package func reportUnavailableCloudSynchronizationIfNeeded() {
        guard offersCloudSynchronizationWithoutSynchronizedBranch, reportedMissingSynchronizedBranchCount == 0 else { return }
        reportedMissingSynchronizedBranchCount += 1
        #log(.fault, "The iCloud synchronization toggle is shown for \(String(describing: Value.self), privacy: .public), but no branch is marked @CloudSynchronized — or the model has no property table — so it can never turn anything on.")
    }

    private func setCloudSynchronizationEnabled(_ isEnabled: Bool) {
        guard let cloudSynchronizationOffer, isEnabled != isCloudSynchronizationOn else { return }
        isCloudSynchronizationOn = isEnabled
        cloudSynchronizationOffer.choice.setEnabled(isEnabled)
        if isEnabled {
            cloudSynchronizer = makeCloudSynchronizer(from: cloudSynchronizationOffer)
            startCloudSynchronizationIfReady()
        } else {
            cloudSynchronizer?.stop()
            cloudSynchronizer = nil
        }
    }

    private func makeCloudSynchronizer(from offer: CloudSynchronizationOffer) -> SettingsCloudSynchronizer<Value> {
        SettingsCloudSynchronizer(
            keyValueStore: offer.makeCloudKeyValueStore(),
            keyPrefix: offer.keyPrefix,
            properties: Value.persistedProperties
        )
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
    /// The first call asks for the stream before it reads, so a write landing
    /// during the read is reported too; reports are handled only after the
    /// call returns.
    ///
    /// A later call that decodes the stored settings while cloud
    /// synchronization runs reconciles every synchronized branch with iCloud
    /// again, as the first one did: a value adopted from another device and
    /// not yet written is taken from iCloud anew rather than lost to the
    /// file's older one.
    @discardableResult
    public func load() async -> LoadOutcome {
        let externalChanges = makeExternalChangeStreamOnFirstLoad()
        defer { startListening(to: externalChanges) }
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
        let externalChanges = makeExternalChangeStreamOnFirstLoad()
        defer { startListening(to: externalChanges) }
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
    ///
    /// Starts cloud synchronization if a failed load held it back, and
    /// reconciles a cloud change that arrived while saving was suspended.
    public func resumeSaving() {
        isSavingSuspended = false
        startCloudSynchronizationIfReady()
    }

    /// Suspends saving after a failed load, so the defaults never land on
    /// top of data this build could not read; any other outcome resumes it,
    /// and starts cloud synchronization if it has not started.
    ///
    /// Called for a load's outcome and for a read-back's, which only runs
    /// after a load.
    private func recordOutcome(_ outcome: LoadOutcome) -> LoadOutcome {
        hasRecordedLoadOutcome = true
        if case .failed = outcome {
            autoSaveTask?.cancel()
            autoSaveTask = nil
            isSavingSuspended = true
        } else {
            isSavingSuspended = false
            startCloudSynchronizationIfReady()
        }
        return outcome
    }

    /// Starts cloud synchronization once a load has run and saving is not
    /// suspended: a value adopted from the cloud has to be writable to the
    /// local file. Once started, tells it saving is possible, so it can
    /// reconcile a cloud change it held back while saving was suspended.
    /// Does nothing when synchronization is off.
    private func startCloudSynchronizationIfReady() {
        guard hasRecordedLoadOutcome, !isSavingSuspended, let cloudSynchronizer else { return }
        if cloudSynchronizer.isStarted {
            cloudSynchronizer.savingDidResume()
        } else {
            cloudSynchronizer.start(store: self)
        }
    }

    /// Nothing stored is not a failure: the default value simply stays.
    private static func outcome(ofFailedLoad error: any Error) -> LoadOutcome {
        if case FileSystemSettingsStorage.LoadError.noStoredData = error {
            return .noStoredData
        }
        return .failed(error)
    }

    /// Records a load that read nothing.
    private func recordFailedRead(_ error: any Error) -> LoadOutcome {
        recordLoadThatDecodedNothing(nil)
        return Self.outcome(ofFailedLoad: error)
    }

    /// Decodes a stored payload and makes it the current value.
    ///
    /// With cloud synchronization already started, the synchronizer is told:
    /// the value it adopted from iCloud and was waiting to see written may
    /// just have been replaced by the file's older one. It reconciles every
    /// branch — at once, or once saving resumes, which the outcome this load
    /// records does when saving was suspended.
    private func adopt(_ data: Data) -> LoadOutcome {
        do {
            replaceValue(with: try JSONDecoder().decode(Value.self, from: data))
            recordPersisted(data, encodings: currentEncodings(), cameFromStorage: true)
            cloudSynchronizer?.storeDidLoadStoredValue()
            return .loaded
        } catch {
            // The bytes stay on record even though they could not be read; see
            // `lastPersistedData`.
            recordLoadThatDecodedNothing(data)
            return .failed(error)
        }
    }

    /// Records a load that left the value as it was — nothing stored, a read
    /// that failed, or bytes that do not decode — with `data` as what
    /// storage holds.
    ///
    /// Only when nothing has been recorded yet does the value in effect, the
    /// default, become the baseline: an empty baseline would make every branch
    /// look changed here, and the first merge would write the defaults over a
    /// readable file. A later such load keeps the baseline it found. The
    /// value in memory may hold an edit not yet written, and recording it as
    /// stored would let the next external change replace it and drop its save.
    private func recordLoadThatDecodedNothing(_ data: Data?) {
        if hasRecordedPersistedState {
            lastPersistedData = data
        } else {
            recordPersisted(data, encodings: currentEncodings(), cameFromStorage: false)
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

    /// Asks the storage for its change stream on the first load, before that
    /// load reads: a write landing between the read and the start of watching
    /// would otherwise never be reported. The stream buffers what it reports
    /// until ``startListening(to:)`` iterates it. `nil` on later loads.
    private func makeExternalChangeStreamOnFirstLoad() -> AsyncStream<Void>? {
        guard !hasMadeExternalChangeStream else { return nil }
        hasMadeExternalChangeStream = true
        return storage.makeExternalChangeStream()
    }

    /// Starts iterating the stream the first load asked for, once that load
    /// has recorded its outcome. Does nothing on later loads.
    private func startListening(to externalChanges: AsyncStream<Void>?) {
        guard let externalChanges else { return }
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
    /// this store last read or wrote. When the merge leaves a change made here
    /// unwritten, an auto-save writes the merged value back.
    ///
    /// Nothing stored, or a read that fails, leaves the value alone: the
    /// next save writes it again. Bytes that do not decode suspend saving,
    /// as a failed ``load()`` does, so nothing is written over them; a later
    /// readable change resumes it, and so does finding nothing stored, after
    /// which an auto-save writes the value in memory.
    func reloadAfterExternalChange() {
        switch readBackAndMerge() {
        case .merged(leavesUnwrittenChange: true), .storageEmptiedWhileSuspended:
            // Storage now lacks a change made here — or everything, once the
            // unreadable data is gone; writing the value brings it level.
            scheduleAutoSave()
        case .merged(leavesUnwrittenChange: false), .unchanged, .undecodable:
            // Storage already holds everything changed here, and writing
            // would only echo it back to whoever changed it.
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
        case merged(leavesUnwrittenChange: Bool)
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
    ///
    /// The bytes last read or written are skipped only while saving is not
    /// suspended. While it is, they may be this store's own asynchronous
    /// write, landed over the undecodable bytes that suspended it, and then
    /// storage is readable again.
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
        let isLastPersistedData = data == lastPersistedData
        guard !isLastPersistedData || isSavingSuspended else { return .unchanged }

        let incoming: Value
        do {
            incoming = try JSONDecoder().decode(Value.self, from: data)
        } catch {
            // Bytes already on record were reported when first read.
            if !isLastPersistedData {
                #log(.error, "Settings for \(String(describing: Value.self), privacy: .public) were changed externally into something this build cannot decode; saving is suspended so they are not overwritten: \(String(describing: error), privacy: .public)")
            }
            lastPersistedData = data
            _ = recordOutcome(.failed(error))
            return .undecodable
        }
        let mergeResult = merge(incoming)
        recordPersisted(data, encodings: mergeResult.baseline, cameFromStorage: true)
        _ = recordOutcome(.loaded)
        // The branches taken from storage have settled; the ones kept here
        // settle when their save writes them.
        cloudSynchronizer?.branchesDidSettle()
        return .merged(leavesUnwrittenChange: mergeResult.leavesUnwrittenChange)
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
        /// The encodings to record as storage's: per branch, the external
        /// value's for adopted branches and the old baseline's for kept ones;
        /// for the whole value, the merged value's — or the old baseline's
        /// when a change made here is left unwritten, so it still counts as
        /// one at the next merge.
        var baseline: Encodings
        /// Whether memory now holds a change made here that storage lacks.
        var leavesUnwrittenChange: Bool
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
    /// local edit goes with it.
    ///
    /// Whether anything is left to write is decided on the whole value, not
    /// on the kept branches alone, because a hand-written table may leave out
    /// a property that is observed and encoded: a change was made here since
    /// the last load or save (the whole encoding differs from
    /// ``persistedValueEncoding``) and the merged value still differs from
    /// the external one. A value that merely differs — one the table leaves
    /// out, never changed here — is not written: two processes would
    /// otherwise write their own values back at each other for ever. With
    /// nothing left to write, a pending save is dropped; it would only echo
    /// the external value back.
    ///
    /// Either way the writes schedule nothing: observation is re-armed right
    /// after them, which makes the callbacks they caused stale. The caller
    /// schedules a save when one is needed.
    private func merge(_ incoming: Value) -> MergeResult {
        let encodingBeforeMerge = Self.comparisonEncoding(of: value)
        let isChangedHere = encodingBeforeMerge == nil || encodingBeforeMerge != persistedValueEncoding

        let properties = Value.persistedProperties
        var branchBaseline: [String: Data] = [:]
        var keptLocalBranch = false
        if properties.isEmpty {
            replaceValue(with: incoming)
            memoryChangingMergeCount += 1
        } else {
            branchBaseline = persistedBaseline
            var changedMemory = false
            for property in properties {
                let localEncoding = try? property.encodedValue(value)
                let incomingEncoding = try? property.encodedValue(incoming)
                let isBranchChangedHere = localEncoding == nil || localEncoding != persistedBaseline[property.name]
                if isBranchChangedHere, localEncoding == nil || localEncoding != incomingEncoding {
                    keptLocalBranch = true
                    continue
                }
                if localEncoding != incomingEncoding {
                    property.copyValue(incoming, value)
                    changedMemory = true
                }
                branchBaseline[property.name] = incomingEncoding
            }
            if changedMemory {
                memoryChangingMergeCount += 1
            }
        }

        // Encoding that fails on either side counts as different: better one
        // write too many than an edit left only in memory.
        let mergedEncoding = Self.comparisonEncoding(of: value)
        let incomingEncoding = Self.comparisonEncoding(of: incoming)
        let differsFromStorage = mergedEncoding == nil || incomingEncoding == nil || mergedEncoding != incomingEncoding
        let leavesUnwrittenChange = keptLocalBranch || (isChangedHere && differsFromStorage)
        if !leavesUnwrittenChange {
            autoSaveTask?.cancel()
            autoSaveTask = nil
        }
        if !properties.isEmpty {
            // `replaceValue(with:)` has re-armed already.
            armPersistenceObservation()
        }
        return MergeResult(
            baseline: Encodings(
                branches: branchBaseline,
                value: leavesUnwrittenChange ? persistedValueEncoding : mergedEncoding
            ),
            leavesUnwrittenChange: leavesUnwrittenChange
        )
    }

    /// The encodings that tell a change made here from what storage holds.
    private struct Encodings {
        /// Each branch's sorted-keys encoding, keyed by name; empty for a
        /// model without a table.
        var branches: [String: Data]
        /// The whole value's sorted-keys encoding; `nil` when it failed.
        var value: Data?
    }

    /// The current value's encodings, taken now.
    private func currentEncodings() -> Encodings {
        Encodings(branches: encodedBranches(), value: Self.comparisonEncoding(of: value))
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

    /// The model's sorted-keys encoding through its own `Codable`, for
    /// comparing two values only; never written to storage. `nil` when
    /// encoding throws.
    private static func comparisonEncoding(of model: Value) -> Data? {
        try? settingsValueComparisonEncoder.encode(model)
    }

    /// Records what storage now holds: its bytes, and the encodings taken
    /// when those bytes were produced.
    ///
    /// - Parameter cameFromStorage: Whether `encodings` describe what storage
    ///   holds, rather than the default value standing in for it; see
    ///   ``persistedBaselineCameFromStorage``.
    private func recordPersisted(_ data: Data?, encodings: Encodings, cameFromStorage: Bool) {
        hasRecordedPersistedState = true
        persistedBaselineCameFromStorage = cameFromStorage
        lastPersistedData = data
        persistedBaseline = encodings.branches
        persistedValueEncoding = encodings.value
    }

    /// Writes immediately instead of waiting out the auto-save delay, and
    /// cancels the pending write. Use when the app is about to terminate.
    ///
    /// When the storage reports external changes, storage is read first and
    /// anything changed there is merged in before the write, so a change
    /// whose report has not arrived yet is not overwritten.
    ///
    /// With cloud synchronization started, the synchronized branches this
    /// write changed are uploaded once it succeeds; auto-saves take this path.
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
        let encodings = currentEncodings()
        let mergeCountBeforeWrite = memoryChangingMergeCount
        // The storage's asynchronous write may leave the main actor, and an
        // external change can be read back and merged before it returns.
        try await storage.save(data)
        // Storage holds what this write put there, so that is what is
        // recorded, merge or no merge.
        recordPersisted(data, encodings: encodings, cameFromStorage: true)
        cloudSynchronizer?.branchesDidSettle()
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
    /// With cloud synchronization started, uploads the branches the write
    /// settled and then asks iCloud to synchronize, so the change has its
    /// best chance of leaving before the process ends.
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
        let encodings = currentEncodings()
        try storage.save(data)
        recordPersisted(data, encodings: encodings, cameFromStorage: true)
        cloudSynchronizer?.branchesDidSettle()
        cloudSynchronizer?.synchronizeIfStarted()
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

/// Shared by every store's whole-value comparison. Sorted keys make equal
/// values encode to equal bytes, whatever order a dictionary or a
/// hand-written `encode(to:)` produces its keys in.
@MainActor
private let settingsValueComparisonEncoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return encoder
}()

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
