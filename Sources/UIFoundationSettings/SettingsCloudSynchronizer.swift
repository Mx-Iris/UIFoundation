#if Settings

import Foundation
import OSToolbox

/// Keeps a store's synchronized branches and a cloud key-value store in step:
/// one key per branch marked ``CloudSynchronized()``, holding the branch's
/// sorted-keys encoding.
///
/// Owned by a ``SettingsStore`` whose model has at least one synchronized
/// branch, while the person has synchronization turned on: the store makes
/// one when it is turned on and drops it when it is turned off. The store
/// starts it once the local file is the settled starting point — after a load
/// that read the file or found none, with saving not suspended — and tells it
/// whenever its branches settle: a write to storage, or a merged external
/// change. A later load that replaces the value with the file's reconciles
/// every branch again (``storeDidLoadStoredValue()``). A branch is uploaded only once settled, and only while the value
/// in memory is still the settled one, so a value that never reached the
/// local file never reaches other devices.
///
/// What a branch "is" here is the store's ``SettingsStore/persistedBaseline``
/// entry for it — what storage holds — not the value in memory, which may
/// carry an edit not yet written.
///
/// A key the cloud store lacks is filled at a reconcile only when that
/// baseline came from storage (``SettingsStore/persistedBaselineCameFromStorage``).
/// A device with no settings file, or one whose file could not be read,
/// holds nothing but defaults, and iCloud's first download may not have
/// arrived yet — uploading then would write the defaults over every other
/// device's values. Its branches go up as they are edited and written. Nor is
/// a key filled from storage while the branch's value in memory has moved
/// past it, unwritten: the branch's own write fills it.
///
/// Another device's value is adopted into the store's current value only
/// when the branch holds no edit made here and not yet written; otherwise the
/// local value is kept, and uploads once its save writes it — the later
/// write wins on the server. An adopted value is written to the file by the
/// store's ordinary auto-save, which it schedules like any edit; until that
/// write the branch "awaits" it, and the file's older value is not uploaded
/// in the meantime.
///
/// A cloud value this build cannot decode marks its branch unreadable, and
/// the branch is not uploaded while the mark stands. The next value for the
/// key that decodes lifts it, whether adopted or kept out by a local change.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
@MainActor
final class SettingsCloudSynchronizer<Value: SettingsModel> {
    /// One synchronized branch and the key it occupies.
    struct SynchronizedBranch {
        var property: PersistedProperty<Value>
        var key: String
    }

    /// The longest key `NSUbiquitousKeyValueStore` accepts, in UTF-16 code
    /// units; a longer one makes it throw.
    static var maximumKeyLength: Int { 128 }

    /// The largest value `NSUbiquitousKeyValueStore` takes for one key, in
    /// bytes: the documentation's "1 megabyte" is binary —
    /// `-[SYDRemotePreferencesSource maximumDataLengthPerKey]`, which
    /// `NSUbiquitousKeyValueStore` forwards to, returns `0x100000`.
    static var maximumValueLength: Int { 1_048_576 }

    let keyValueStore: any CloudKeyValueStore

    /// The model's branches marked for synchronization, in table order.
    let synchronizedBranches: [SynchronizedBranch]

    /// Whether ``start(store:)`` has run. Nothing is read or written before.
    private(set) var isStarted = false

    /// Set by ``start(store:)``. Weak: the store owns this synchronizer.
    private weak var store: SettingsStore<Value>?

    /// Per branch name, the encoding last uploaded, found already in the
    /// cloud store, adopted from it, or met there and kept out by a local
    /// edit. A settled branch whose encoding equals its entry is not uploaded
    /// again. A branch with defaults only that a reconcile did not upload
    /// records them too, so the first write uploads the branches it changed
    /// and leaves the untouched defaults off the server.
    private(set) var lastSynchronizedEncodings: [String: Data] = [:]

    /// Per branch name, the encoding of a value adopted from the cloud store
    /// that the local file does not hold yet. While the branch's value in
    /// memory is still this one it is no edit made here — another adoption
    /// may replace it — and its stale settled encoding is not uploaded.
    /// Cleared once a write settles the branch at it, or memory moves on.
    private var adoptedEncodingsAwaitingWrite: [String: Data] = [:]

    /// Whether a change from the cloud store arrived while the store's saving
    /// was suspended. A value adopted then could not reach the local file, so
    /// the change waits, and ``savingDidResume()`` reconciles every branch.
    private var hasReconcileDeferredBySuspendedSaving = false

    /// Names of the branches whose iCloud value this build could not decode —
    /// most likely a later build's format. Such a branch is not uploaded:
    /// its local value, in this build's older format, would replace the
    /// newer one on every device. Lifted when the key next holds a value
    /// that decodes — whether adopted or kept out by a local change — or
    /// none at all; otherwise it lasts for the run, as the
    /// store's suspended saving does for a settings file it cannot read.
    private(set) var unreadableBranchNames: Set<String> = []

    /// Names of the branches an upload skipped for an encoding over
    /// ``maximumValueLength``; each is reported once a run. The size is
    /// checked at every upload, so a branch that shrinks uploads again.
    private(set) var reportedOversizedBranchNames: Set<String> = []

    /// How many quota violations the cloud store reported. Each is logged
    /// and nothing more: the write that broke the quota did not take, and
    /// which one it was is not reported.
    private(set) var reportedQuotaViolationCount = 0

    /// Iterates the cloud store's external change stream; started by
    /// ``start(store:)``.
    private var externalChangeTask: Task<Void, Never>?

    /// - Parameters:
    ///   - keyPrefix: Resolved already; put before each branch's name.
    ///   - properties: The model's whole property table; only the entries
    ///     marked synchronized are kept.
    init(keyValueStore: any CloudKeyValueStore, keyPrefix: String, properties: [PersistedProperty<Value>]) {
        self.keyValueStore = keyValueStore
        synchronizedBranches = Self.synchronizedBranches(keyPrefix: keyPrefix, properties: properties)
        Self.checkKeyLengths(of: synchronizedBranches)
    }

    /// Stops the process when a key is longer than ``maximumKeyLength``: the
    /// system would throw on it at the first read or write, and a key is fixed
    /// by the source — the prefix and the branch name — so it is a
    /// programmer's error, best caught at construction. The store calls it
    /// whenever synchronization is offered, on or off, so the error shows up
    /// in development even on a device where nobody turned it on.
    static func checkKeyLengths(keyPrefix: String, properties: [PersistedProperty<Value>]) {
        checkKeyLengths(of: synchronizedBranches(keyPrefix: keyPrefix, properties: properties))
    }

    private static func synchronizedBranches(keyPrefix: String, properties: [PersistedProperty<Value>]) -> [SynchronizedBranch] {
        properties
            .filter(\.isCloudSynchronized)
            .map { SynchronizedBranch(property: $0, key: keyPrefix + $0.name) }
    }

    private static func checkKeyLengths(of branches: [SynchronizedBranch]) {
        for branch in branches where !isWithinKeyLengthLimit(branch.key) {
            preconditionFailure("iCloud key '\(branch.key)' for settings branch '\(branch.property.name)' of \(String(describing: Value.self)) is \(branch.key.utf16.count) UTF-16 code units long; the limit is \(maximumKeyLength). Pass a shorter keyPrefix or rename the branch.")
        }
    }

    deinit {
        externalChangeTask?.cancel()
    }

    /// Whether `key` fits `NSUbiquitousKeyValueStore`'s limit.
    static func isWithinKeyLengthLimit(_ key: String) -> Bool {
        key.utf16.count <= maximumKeyLength
    }

    /// Starts listening for changes from other devices, asks the cloud store
    /// to synchronize, and reconciles every branch. Does nothing after the
    /// first call.
    ///
    /// The stream is requested before the synchronize, so a change it brings
    /// in is reported too.
    func start(store: SettingsStore<Value>) {
        guard !isStarted else { return }
        isStarted = true
        self.store = store
        let externalChanges = keyValueStore.makeExternalChangeStream()
        externalChangeTask = Task { [weak self] in
            for await change in externalChanges {
                guard let self else { return }
                self.handleExternalChange(change)
            }
        }
        keyValueStore.synchronize()
        reconcileEveryBranch()
    }

    /// Uploads each synchronized branch whose settled encoding differs from
    /// what was last uploaded or found in the cloud store. Does nothing
    /// before ``start(store:)``: starting reconciles everything anyway.
    ///
    /// A branch whose value in memory differs from the settled one is
    /// skipped — an adopted cloud value the write has not caught up with, or
    /// an edit made here and not yet written. What settled is older than
    /// either, and uploading it would undo the other device's change, or
    /// send a value this device has already moved past. The branch's own
    /// write settles it later.
    func branchesDidSettle() {
        guard isStarted, let store else { return }
        for branch in synchronizedBranches {
            let name = branch.property.name
            // A branch that failed to encode has no entry; nothing to send.
            let settledEncoding = store.persistedBaseline[name]
            let memoryEncoding = try? branch.property.encodedValue(store.value)
            if let adoptedEncoding = adoptedEncodingsAwaitingWrite[name],
               settledEncoding == adoptedEncoding || memoryEncoding != adoptedEncoding {
                // Written, or replaced in memory: no longer awaiting.
                adoptedEncodingsAwaitingWrite[name] = nil
            }
            guard let settledEncoding,
                  memoryEncoding == settledEncoding,
                  settledEncoding != lastSynchronizedEncodings[name]
            else { continue }
            upload(settledEncoding, for: branch)
        }
    }

    /// Reconciles every branch if a change from the cloud store was held back
    /// while saving was suspended. The store calls it whenever saving is
    /// possible again; otherwise it does nothing.
    func savingDidResume() {
        guard isStarted, hasReconcileDeferredBySuspendedSaving else { return }
        hasReconcileDeferredBySuspendedSaving = false
        reconcileEveryBranch()
    }

    /// Called when a ``SettingsStore/load()`` after the start decoded the
    /// stored settings and replaced the value in memory with them. Does
    /// nothing before ``start(store:)``: starting reconciles everything
    /// anyway.
    ///
    /// An adopted value awaiting its write that memory no longer holds is
    /// not awaited any more — the load replaced it with the file's older
    /// value, and the write that settles at that value must not take it for
    /// a value this device chose and upload it over the other device's. A
    /// full reconcile then brings each branch level again: the cloud's value
    /// is adopted anew, or the local one uploaded, by the usual rules.
    ///
    /// While saving is suspended the reconcile waits for
    /// ``savingDidResume()``, as a change from the cloud store does.
    func storeDidLoadStoredValue() {
        guard isStarted, let store else { return }
        for branch in synchronizedBranches {
            let name = branch.property.name
            guard let adoptedEncoding = adoptedEncodingsAwaitingWrite[name] else { continue }
            if (try? branch.property.encodedValue(store.value)) != adoptedEncoding {
                adoptedEncodingsAwaitingWrite[name] = nil
            }
        }
        guard !store.isSavingSuspended else {
            hasReconcileDeferredBySuspendedSaving = true
            return
        }
        reconcileEveryBranch()
    }

    /// Asks the cloud store to push pending writes now; for the flush at
    /// termination. Does nothing before ``start(store:)``.
    func synchronizeIfStarted() {
        guard isStarted else { return }
        keyValueStore.synchronize()
    }

    /// Ends this synchronizer's part, for the person turning synchronization
    /// off: asks the cloud store once to push what it was handed, stops
    /// listening for changes, and from then on neither reads nor writes a
    /// branch — each path that does needs the store it lets go of here. The store drops
    /// it right after; turning synchronization back on makes a new one, which
    /// reconciles every branch from scratch. Before ``start(store:)`` there is
    /// nothing to push, and nothing is.
    func stop() {
        externalChangeTask?.cancel()
        externalChangeTask = nil
        if isStarted, store != nil {
            keyValueStore.synchronize()
        }
        store = nil
    }

    /// Brings every synchronized branch and its key level. A key the cloud
    /// store holds goes through ``adoptCloudValue(_:for:)``, as a download
    /// does: equal to the value in memory it is only noted, otherwise it is
    /// adopted unless the branch holds an edit made here and not yet written.
    ///
    /// A key the cloud store lacks gets the settled local value — but only
    /// when the store's baseline came from storage. Otherwise the branch holds
    /// defaults no file ever held, and the key may only look missing because
    /// iCloud's first download is still on its way: those defaults are
    /// recorded as exchanged instead, so the branch goes up once an edit to it
    /// is written, and an untouched one never does.
    ///
    /// Even from storage, the settled value fills a missing key only while
    /// the value in memory is still that one, as in ``branchesDidSettle()``:
    /// an edit not yet written, or an adopted value the write has not caught
    /// up with, is newer than the file. Such a branch is recorded as having
    /// exchanged nothing, so its own write uploads whatever memory then holds.
    private func reconcileEveryBranch() {
        guard let store else { return }
        for branch in synchronizedBranches {
            let name = branch.property.name
            if let cloudEncoding = keyValueStore.data(forKey: branch.key) {
                adoptCloudValue(cloudEncoding, for: branch)
                continue
            }
            // Nothing there for an upload to replace.
            unreadableBranchNames.remove(name)
            guard let settledEncoding = store.persistedBaseline[name] else { continue }
            guard store.persistedBaselineCameFromStorage else {
                lastSynchronizedEncodings[name] = settledEncoding
                continue
            }
            let memoryEncoding = try? branch.property.encodedValue(store.value)
            if memoryEncoding == settledEncoding {
                upload(settledEncoding, for: branch)
            } else {
                lastSynchronizedEncodings[name] = nil
            }
        }
    }

    /// A change reported by the cloud store: another device's write, the
    /// first download, an account change, a quota violation.
    ///
    /// Another device's write names its keys, and each one of a synchronized
    /// branch is adopted or kept. The first download reconciles every branch:
    /// a write made while it was in progress did not take — the system
    /// reports it by naming the key in this change — so a key it left
    /// missing is uploaded again and every value it brought is adopted,
    /// named or not. An account change replaced the whole store, and a
    /// reason this build does not know may mean anything, so both reconcile
    /// every branch too — which is safe to repeat. A quota violation changes
    /// no value.
    ///
    /// While the store's saving is suspended nothing is adopted: the local
    /// file could not take it. The change waits for ``savingDidResume()``.
    private func handleExternalChange(_ change: CloudKeyValueStoreChange) {
        guard let store else { return }
        if case .quotaViolation = change.reason {
            reportedQuotaViolationCount += 1
            #log(.fault, "iCloud key-value storage for \(String(describing: Value.self), privacy: .public) is over its quota (1,024 keys, 1 MB in all); the write that exceeded it did not take")
            return
        }
        guard !store.isSavingSuspended else {
            hasReconcileDeferredBySuspendedSaving = true
            return
        }
        switch change.reason {
        case .serverChange:
            for key in change.changedKeys {
                // A removed key, or one of no synchronized branch, leaves
                // the local value alone.
                guard let branch = synchronizedBranches.first(where: { $0.key == key }),
                      let cloudEncoding = keyValueStore.data(forKey: key)
                else { continue }
                adoptCloudValue(cloudEncoding, for: branch)
            }
        case .initialSyncChange, .accountChange, .unrecognized:
            reconcileEveryBranch()
        case .quotaViolation:
            break
        }
    }

    /// Writes the cloud store's value for `branch` into the store's current
    /// value, unless the branch holds an edit made here and not yet written —
    /// that one is kept and uploads once saved.
    ///
    /// The write is observed as any edit is, so the store's auto-save puts it
    /// in the local file. What is recorded as exchanged is the adopted value
    /// encoded the way this build encodes it, which is what that write
    /// settles at: it is not uploaded back, even when the other device's
    /// bytes differ — say, a build that lacks a field — which would
    /// otherwise have two builds rewriting each other's value for ever.
    ///
    /// A value that does not decode is skipped, and marks the branch
    /// unreadable: it is not uploaded until a value that decodes arrives.
    /// The mark exists only so that this build's older format is not
    /// written over a value it cannot read, so any value that decodes lifts
    /// it — adopted, equal to the local one, or kept out by a local change.
    /// A branch changed here keeps its value either way, but the cloud's is
    /// still test-decoded: otherwise the local edit, once saved, would upload
    /// this build's older format over a later build's value. A decodable one
    /// is recorded as exchanged: the edit uploads once written, and should it
    /// be undone first, the settled value then differs from what the cloud
    /// holds and still goes up.
    private func adoptCloudValue(_ cloudEncoding: Data, for branch: SynchronizedBranch) {
        guard let store else { return }
        let name = branch.property.name
        let localEncoding = try? branch.property.encodedValue(store.value)
        if let localEncoding, localEncoding == cloudEncoding {
            unreadableBranchNames.remove(name)
            lastSynchronizedEncodings[name] = cloudEncoding
            return
        }
        let isChangedHere = localEncoding == nil
            || (localEncoding != store.persistedBaseline[name] && localEncoding != adoptedEncodingsAwaitingWrite[name])
        guard !isChangedHere else {
            if branch.property.canDecode(cloudEncoding) {
                unreadableBranchNames.remove(name)
                lastSynchronizedEncodings[name] = cloudEncoding
            } else {
                markUnreadable(branch, reason: "the data is not a value of the branch's type")
            }
            return
        }
        do {
            try branch.property.decodeValue(cloudEncoding, store.value)
        } catch {
            markUnreadable(branch, reason: String(describing: error))
            return
        }
        unreadableBranchNames.remove(name)
        let adoptedEncoding = (try? branch.property.encodedValue(store.value)) ?? cloudEncoding
        lastSynchronizedEncodings[name] = adoptedEncoding
        if adoptedEncoding == store.persistedBaseline[name] {
            adoptedEncodingsAwaitingWrite[name] = nil
        } else {
            adoptedEncodingsAwaitingWrite[name] = adoptedEncoding
        }
    }

    /// Notes that `branch`'s cloud value does not decode, so it is not
    /// uploaded over.
    private func markUnreadable(_ branch: SynchronizedBranch, reason: String) {
        let name = branch.property.name
        unreadableBranchNames.insert(name)
        #log(.error, "The iCloud value of settings branch '\(name, privacy: .public)' of \(String(describing: Value.self), privacy: .public) does not decode — probably a later version's format; keeping the local value and not uploading the branch for the rest of this run: \(reason, privacy: .public)")
    }

    /// Writes `encoding` to `branch`'s key — unless the branch's cloud value
    /// is one this build cannot read, or `encoding` is too large for a key.
    private func upload(_ encoding: Data, for branch: SynchronizedBranch) {
        let name = branch.property.name
        guard !unreadableBranchNames.contains(name) else { return }
        guard encoding.count <= Self.maximumValueLength else {
            if reportedOversizedBranchNames.insert(name).inserted {
                #log(.fault, "Settings branch '\(name, privacy: .public)' of \(String(describing: Value.self), privacy: .public) encodes to \(encoding.count, privacy: .public) bytes, over iCloud key-value storage's \(Self.maximumValueLength, privacy: .public) per key; it is not synchronized while it stays that large")
            }
            return
        }
        keyValueStore.set(encoding, forKey: branch.key)
        lastSynchronizedEncodings[branch.property.name] = encoding
    }
}

/// Carries the synchronizer's logger. On a protocol rather than on
/// ``SettingsCloudSynchronizer`` for the reason ``SettingsStoreLogging``
/// gives: the macro's members are available from macOS 11, more than the
/// class.
@Loggable(subsystem: "UIFoundationSettings", category: "SettingsCloudSynchronizer")
protocol SettingsCloudSynchronizerLogging {}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
extension SettingsCloudSynchronizer: SettingsCloudSynchronizerLogging {}

#endif
