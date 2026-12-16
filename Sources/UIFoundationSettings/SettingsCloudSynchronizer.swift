#if Settings

import Foundation

/// Keeps a store's synchronized branches and a cloud key-value store in step:
/// one key per branch marked ``CloudSynchronized()``, holding the branch's
/// sorted-keys encoding.
///
/// Owned by a ``SettingsStore`` whose ``SettingsCloudSynchronization`` is
/// enabled and whose model has at least one synchronized branch. The store
/// starts it once the local file is the settled starting point — after a load
/// that read the file or found none, with saving not suspended — and tells it
/// whenever its branches settle: a write to storage, or a merged external
/// change. A branch is uploaded only once settled, so a value that never
/// reached the local file never reaches other devices.
///
/// What a branch "is" here is the store's ``SettingsStore/persistedBaseline``
/// entry for it — what storage holds — not the value in memory, which may
/// carry an edit not yet written.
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

    let keyValueStore: any CloudKeyValueStore

    /// The model's branches marked for synchronization, in table order.
    let synchronizedBranches: [SynchronizedBranch]

    /// Whether ``start(store:)`` has run. Nothing is read or written before.
    private(set) var isStarted = false

    /// Set by ``start(store:)``. Weak: the store owns this synchronizer.
    private weak var store: SettingsStore<Value>?

    /// Per branch name, the encoding last uploaded, or found already in the
    /// cloud store. A settled branch whose encoding equals its entry is not
    /// uploaded again.
    private(set) var lastSynchronizedEncodings: [String: Data] = [:]

    /// Iterates the cloud store's external change stream; started by
    /// ``start(store:)``.
    private var externalChangeTask: Task<Void, Never>?

    /// Stops the process when a key is longer than ``maximumKeyLength``: the
    /// system would throw on it at the first read or write, and a key is fixed
    /// by the source — the prefix and the branch name — so it is a
    /// programmer's error, best caught at construction.
    ///
    /// - Parameters:
    ///   - keyPrefix: Resolved already; put before each branch's name.
    ///   - properties: The model's whole property table; only the entries
    ///     marked synchronized are kept.
    init(keyValueStore: any CloudKeyValueStore, keyPrefix: String, properties: [PersistedProperty<Value>]) {
        self.keyValueStore = keyValueStore
        synchronizedBranches = properties
            .filter(\.isCloudSynchronized)
            .map { SynchronizedBranch(property: $0, key: keyPrefix + $0.name) }
        for branch in synchronizedBranches where !Self.isWithinKeyLengthLimit(branch.key) {
            preconditionFailure("iCloud key '\(branch.key)' for settings branch '\(branch.property.name)' of \(String(describing: Value.self)) is \(branch.key.utf16.count) UTF-16 code units long; the limit is \(Self.maximumKeyLength). Pass a shorter keyPrefix or rename the branch.")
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
    func branchesDidSettle() {
        guard isStarted, let store else { return }
        for branch in synchronizedBranches {
            // A branch that failed to encode has no entry; nothing to send.
            guard let settledEncoding = store.persistedBaseline[branch.property.name],
                  settledEncoding != lastSynchronizedEncodings[branch.property.name]
            else { continue }
            upload(settledEncoding, for: branch)
        }
    }

    /// Asks the cloud store to push pending writes now; for the flush at
    /// termination. Does nothing before ``start(store:)``.
    func synchronizeIfStarted() {
        guard isStarted else { return }
        keyValueStore.synchronize()
    }

    /// Brings every synchronized branch and its key level: a key the cloud
    /// store does not have gets the local value; a key holding the local
    /// value is only noted.
    private func reconcileEveryBranch() {
        guard let store else { return }
        for branch in synchronizedBranches {
            guard let settledEncoding = store.persistedBaseline[branch.property.name] else { continue }
            switch keyValueStore.data(forKey: branch.key) {
            case nil:
                upload(settledEncoding, for: branch)
            case settledEncoding?:
                lastSynchronizedEncodings[branch.property.name] = settledEncoding
            case let cloudEncoding?:
                cloudValueDiffers(cloudEncoding, for: branch)
            }
        }
    }

    /// The cloud store holds a value for `branch` that differs from the
    /// local one.
    ///
    /// Adopting it — the cloud value wins at a reconcile — is the next
    /// step's work; until then the branch is left alone on both sides and
    /// nothing is recorded, so the local value is not taken for synchronized.
    private func cloudValueDiffers(_ cloudEncoding: Data, for branch: SynchronizedBranch) {}

    /// A change reported by the cloud store: another device's write, the
    /// first download, an account change, a quota violation.
    ///
    /// Downloading and merging is the next step's work; this is where it
    /// plugs in.
    private func handleExternalChange(_ change: CloudKeyValueStoreChange) {}

    private func upload(_ encoding: Data, for branch: SynchronizedBranch) {
        keyValueStore.set(encoding, forKey: branch.key)
        lastSynchronizedEncodings[branch.property.name] = encoding
    }
}

#endif
