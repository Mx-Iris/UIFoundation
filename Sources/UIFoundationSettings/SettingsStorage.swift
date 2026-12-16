#if Settings

import Foundation

/// Where a ``SettingsStore`` reads and writes its encoded payload.
///
/// The store only ever hands over `Data`; encoding is the store's business.
/// Implement this to persist somewhere other than the file system (a shared
/// container, the keychain, a test double).
///
/// Each operation is an async/sync overload pair, and the compiler picks by
/// calling context. Implement just the synchronous pair when the storage
/// never suspends — a synchronous method witnesses its async counterpart
/// too. The synchronous pair exists because flushing inside
/// `applicationShouldTerminate(_:)` must not suspend: replying
/// `.terminateLater` after an async write deadlocks whenever `terminate(_:)`
/// was itself invoked from a main-queue block, because AppKit waits for the
/// reply in a nested run loop that cannot re-enter the main queue's drain.
///
/// ``makeExternalChangeStream()`` lets the storage tell the store that
/// someone else changed the payload, so the store can read it back and merge
/// it instead of overwriting it on the next save. It has a default
/// implementation that reports nothing, so a storage that cannot tell needs
/// no code for it.
public protocol SettingsStorage: Sendable {
    func save(_ data: Data) async throws
    func load() async throws -> Data
    func save(_ data: Data) throws
    func load() throws -> Data

    /// Yields whenever the stored payload may have been changed by someone other
    /// than the store using this storage — another process, another device, a
    /// person editing the file. The store reloads and merges after each element.
    ///
    /// Return a stream that finishes at once when the storage cannot tell; that
    /// is what the default implementation does.
    func makeExternalChangeStream() -> AsyncStream<Void>
}

extension SettingsStorage {
    public func makeExternalChangeStream() -> AsyncStream<Void> {
        AsyncStream { continuation in continuation.finish() }
    }
}

/// Stores settings as a single JSON file under a per-application directory.
///
/// The default location is
/// `<Application Support>/<applicationDirectoryName>/Settings.json`, where
/// Application Support is `~/Library/Application Support` on macOS and the
/// app container's `Library/Application Support` on the other platforms.
/// Writes are atomic. The enclosing directory is created on first save, or
/// earlier, when a store asks for the file's change stream — at its first
/// load, before that load reads.
///
/// The file is watched for changes made by anyone else — see
/// ``makeExternalChangeStream()`` — so several processes can share it: each
/// store merges the others' writes instead of overwriting them.
public struct FileSystemSettingsStorage: SettingsStorage {
    public enum LoadError: Error {
        /// Nothing has been written yet. Not a failure — the store keeps its
        /// default value when it sees this.
        case noStoredData
    }

    private let fileURL: URL

    /// - Parameters:
    ///   - applicationDirectoryName: Folder to create inside the search path
    ///     directory. Pass a name that distinguishes debug builds if you do not
    ///     want them sharing the release build's settings.
    ///   - fileName: Name of the JSON file itself.
    ///   - searchPathDirectory: Defaults to Application Support.
    public init(
        applicationDirectoryName: String,
        fileName: String = "Settings.json",
        searchPathDirectory: FileManager.SearchPathDirectory = .applicationSupportDirectory
    ) {
        // The user domain has the directories this initializer is meant to be
        // used with on every Apple platform: under the home folder on macOS,
        // inside the app container elsewhere.
        let baseDirectory = FileManager.default
            .urls(for: searchPathDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(applicationDirectoryName)
        self.fileURL = baseDirectory.appendingPathComponent(fileName)
    }

    /// Writes to an explicit location. Useful for tests, and for hosts that
    /// keep settings inside a group container shared with an extension or a
    /// helper; each process's store merges the others' writes.
    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func save(_ data: Data) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: [.atomic])
    }

    public func load() throws -> Data {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw LoadError.noStoredData
        }
        return try Data(contentsOf: fileURL)
    }

    /// Yields shortly after the file is written, replaced, deleted or
    /// re-created — by another process, by a person editing it, and by this
    /// storage's own saves too, which the store tells apart by content.
    ///
    /// A burst of changes (one atomic write is two or three file-system
    /// events) yields once, after 100 ms without further events. The
    /// directory is created if it does not exist yet, so that it can be
    /// watched. Watching stops, and its descriptors are closed, when the
    /// stream ends.
    ///
    /// Elements are buffered newest-only: a consumer still handling one
    /// change needs to hear about the ones that came meanwhile only once.
    public func makeExternalChangeStream() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let monitor = FileSystemChangeMonitor(fileURL: fileURL) { continuation.yield() }
            continuation.onTermination = { _ in monitor.cancel() }
        }
    }
}

#endif
