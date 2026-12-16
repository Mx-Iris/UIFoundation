#if Settings

import Foundation
import OSToolbox

/// Watches one file for changes made by anyone — other processes, a person
/// editing it, and this process too — and calls `onChange` once things have
/// been quiet for ``quietPeriod``.
///
/// Two event sources, because neither sees everything (measured on
/// macOS 27.2):
///
/// - One on the parent directory, for `.write`. It reports an atomic
///   replacement, a deletion and a re-creation at once, but not a write made
///   in place into the existing file.
/// - One on the file's own descriptor, for `.write .extend .delete .rename`.
///   It reports in-place writes; after an atomic replacement it reports
///   `delete` and is left watching a file that no longer has a name.
///
/// So the file source is re-armed — closed and opened again on whatever file
/// now has the name — on every directory event and whenever it reports
/// `.delete` or `.rename`. While the file does not exist only the directory
/// is watched, until a directory event finds the file again.
///
/// One atomic write produces two or three events, so each event restarts the
/// quiet period and only the last one calls `onChange`.
///
/// `NSFilePresenter` is deliberately not used: for uncoordinated writes it
/// reports about a second late, never reports an uncoordinated deletion, and
/// reports nothing at all after the file is deleted and re-created.
@Loggable(subsystem: "UIFoundationSettings", category: "FileSystemChangeMonitor")
final class FileSystemChangeMonitor: Sendable {
    /// How long events must stop before `onChange` is called.
    static let quietPeriod: DispatchTimeInterval = .milliseconds(100)

    private struct State {
        var directorySource: (any DispatchSourceFileSystemObject)?
        var fileSource: (any DispatchSourceFileSystemObject)?
        var pendingNotification: DispatchWorkItem?
        var isCancelled = false
    }

    private let fileURL: URL
    private let onChange: @Sendable () -> Void
    /// Serial. Both sources deliver here, and every re-arm runs here, so only
    /// ``cancel()`` can race with them.
    private let queue = DispatchQueue(label: "UIFoundationSettings.FileSystemChangeMonitor")
    private let state = Mutex(State())

    /// Starts watching at once: a change made after this returns is reported.
    ///
    /// Creates the file's directory when it does not exist — saving would
    /// create it anyway, and a directory that does not exist cannot be watched.
    init(fileURL: URL, onChange: @escaping @Sendable () -> Void) {
        self.fileURL = fileURL
        self.onChange = onChange
        queue.sync {
            armDirectorySource()
            rearmFileSource()
        }
    }

    deinit {
        cancel()
    }

    /// Stops reporting and closes both descriptors. Calling it again does
    /// nothing.
    ///
    /// The descriptors are closed by the sources' cancel handlers, on the
    /// monitor's queue, shortly after this returns.
    func cancel() {
        let (sources, pendingNotification) = state.withLockUnchecked { state in
            let sources = [state.directorySource, state.fileSource].compactMap { $0 }
            let pendingNotification = state.pendingNotification
            state = State(isCancelled: true)
            return (sources, pendingNotification)
        }
        pendingNotification?.cancel()
        for source in sources {
            source.cancel()
        }
    }

    // MARK: - Event sources (all on `queue`)

    private func armDirectorySource() {
        let directoryURL = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        } catch {
            #log(.error, "Could not create \(directoryURL.path, privacy: .public) to watch it: \(String(describing: error), privacy: .public)")
            return
        }
        guard let source = makeSource(watching: directoryURL, eventMask: .write, handler: { [weak self] _ in
            self?.handleDirectoryEvent()
        }) else {
            #log(.error, "Could not open \(directoryURL.path, privacy: .public) to watch it; external changes to the settings file will not be reported")
            return
        }
        let sourceToCancel = state.withLockUnchecked { state -> (any DispatchSourceFileSystemObject)? in
            guard !state.isCancelled else { return source }
            state.directorySource = source
            return nil
        }
        sourceToCancel?.cancel()
    }

    /// Replaces the file source with one on whatever file has the name now,
    /// or with none when no file has it.
    private func rearmFileSource() {
        let newSource = makeSource(watching: fileURL, eventMask: [.write, .extend, .delete, .rename], handler: { [weak self] event in
            self?.handleFileEvent(event)
        })
        let sourceToCancel = state.withLockUnchecked { state -> (any DispatchSourceFileSystemObject)? in
            guard !state.isCancelled else { return newSource }
            let oldSource = state.fileSource
            state.fileSource = newSource
            return oldSource
        }
        sourceToCancel?.cancel()
    }

    /// Opens `url` for event notification only and returns a resumed source
    /// on it, or `nil` when it cannot be opened (it does not exist).
    ///
    /// The source is resumed before it is handed out: cancelling a source that
    /// was never activated never runs its cancel handler, which is what closes
    /// the descriptor.
    private func makeSource(
        watching url: URL,
        eventMask: DispatchSource.FileSystemEvent,
        handler: @escaping @Sendable (DispatchSource.FileSystemEvent) -> Void
    ) -> (any DispatchSourceFileSystemObject)? {
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            path.map { open($0, O_EVTONLY) } ?? -1
        }
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: eventMask,
            queue: queue
        )
        // Dispatch releases both handlers once the source is cancelled, which
        // breaks the cycle through `source` captured here.
        source.setEventHandler { handler(source.data) }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    private func handleDirectoryEvent() {
        // An atomic replacement, a deletion or a re-creation: the file
        // descriptor no longer names the file, if it ever did.
        rearmFileSource()
        scheduleNotification()
    }

    private func handleFileEvent(_ event: DispatchSource.FileSystemEvent) {
        if event.contains(.delete) || event.contains(.rename) {
            rearmFileSource()
        }
        scheduleNotification()
    }

    // MARK: - Quiet period (all on `queue`)

    private func scheduleNotification() {
        let notification = DispatchWorkItem { [weak self] in
            self?.deliverNotification()
        }
        let replacedNotification = state.withLockUnchecked { state -> DispatchWorkItem?? in
            guard !state.isCancelled else { return nil }
            let replacedNotification = state.pendingNotification
            state.pendingNotification = notification
            return .some(replacedNotification)
        }
        guard let replacedNotification else { return }
        replacedNotification?.cancel()
        queue.asyncAfter(deadline: .now() + Self.quietPeriod, execute: notification)
    }

    private func deliverNotification() {
        let shouldNotify = state.withLockUnchecked { state in
            guard !state.isCancelled else { return false }
            state.pendingNotification = nil
            return true
        }
        // Outside the lock: `onChange` is the caller's code.
        if shouldNotify {
            onChange()
        }
    }
}

#endif
