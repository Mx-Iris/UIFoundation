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
/// final class Settings: PersistentSettings {
///     var general = General()
///     var appearance = Appearance()
///
///     func accessPersistedValues() {
///         _ = general
///         _ = appearance
///     }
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
        /// Saving stays suspended until ``resumeSaving()`` or a later
        /// successful ``load()``, so nothing is written over that data.
        case failed(any Error)
    }

    /// Why ``save()`` wrote nothing.
    public enum SaveError: Error {
        /// The last ``load()`` failed, so the stored data is something this
        /// build could not read. Writing would replace it — and with it a
        /// later build's chance to recover the settings. Call
        /// ``resumeSaving()`` to replace it anyway.
        case storedDataNotLoaded
    }

    /// Whether writes are held back because the last ``load()`` failed.
    ///
    /// While this is `true`, edits stay in memory: no auto-save runs and
    /// ``save()`` throws ``SaveError/storedDataNotLoaded``. A later ``load()``
    /// that succeeds, or that finds nothing stored, clears it; so does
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

    /// Reads stored settings and adopts them, keeping the default value if
    /// there is nothing to read.
    ///
    /// Call once at launch. Run any data migration *after* this returns — the
    /// replacement model is already being observed, so a migration edit takes
    /// the normal auto-save path.
    @discardableResult
    public func load() async -> LoadOutcome {
        let data: Data
        do {
            data = try await storage.load()
        } catch {
            return recordOutcome(Self.outcome(ofFailedLoad: error))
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
        let data: Data
        do {
            data = try storage.load()
        } catch {
            return recordOutcome(Self.outcome(ofFailedLoad: error))
        }
        return recordOutcome(adopt(data))
    }

    /// Lets saving replace stored data that the last ``load()`` could not
    /// read.
    ///
    /// For a host that has decided to give that data up — after telling the
    /// user, or after copying it aside. The next auto-save or ``save()``
    /// writes the current value over it. Does nothing when saving is not
    /// suspended.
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

    /// Decodes a stored payload and makes it the current value.
    private func adopt(_ data: Data) -> LoadOutcome {
        do {
            value = try JSONDecoder().decode(Value.self, from: data)
            // Re-arm synchronously before returning. The callback registered on
            // the old object is deferred to the main actor and will discard
            // itself after seeing the newer generation.
            armPersistenceObservation()
            return .loaded
        } catch {
            return .failed(error)
        }
    }

    /// Writes immediately instead of waiting out the auto-save delay, and
    /// cancels the pending write. Use when the app is about to terminate.
    ///
    /// Throws ``SaveError/storedDataNotLoaded`` and writes nothing while
    /// ``isSavingSuspended`` is `true`.
    public func save() async throws {
        prepareForExplicitSave()
        guard !isSavingSuspended else { throw SaveError.storedDataNotLoaded }
        try await storage.save(JSONEncoder().encode(value))
    }

    /// Synchronous counterpart of ``save()`` — the same immediate write,
    /// finished before the call returns. The compiler picks this overload in
    /// synchronous contexts.
    ///
    /// The motivating call site is `applicationShouldTerminate(_:)`: flush
    /// here and reply `.terminateNow`. See ``SettingsStorage`` for why
    /// deferring the write behind `.terminateLater` deadlocks instead.
    ///
    /// Throws ``SaveError/storedDataNotLoaded`` and writes nothing while
    /// ``isSavingSuspended`` is `true`.
    public func save() throws {
        prepareForExplicitSave()
        guard !isSavingSuspended else { throw SaveError.storedDataNotLoaded }
        try storage.save(JSONEncoder().encode(value))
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
        // guard !hasCheckedReferenceTypeBranches else { return }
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
