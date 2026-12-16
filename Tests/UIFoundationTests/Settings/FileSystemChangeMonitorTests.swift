#if Settings

import Foundation
import OSToolbox
import Testing

@testable import UIFoundationSettings

/// A real directory under the temporary directory. Each test removes it with
/// `defer { temporaryDirectory.remove() }` — a struct with an explicit call
/// rather than a class with a `deinit`, which ARC may run right after the
/// last use, while the test is still waiting for a report.
///
/// Its name is a fresh UUID, which is also how the descriptor check tells this
/// test's descriptors apart from those of tests running in parallel.
private struct TemporarySettingsDirectory {
    let uniqueName = UUID().uuidString
    let directoryURL: URL
    let fileURL: URL

    init(createDirectory: Bool = true) throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileSystemChangeMonitorTests-\(uniqueName)")
        directoryURL = rootURL.appendingPathComponent("Settings")
        fileURL = directoryURL.appendingPathComponent("Settings.json")
        if createDirectory {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: directoryURL.deletingLastPathComponent())
    }

    func writeAtomically(_ text: String) throws {
        try Data(text.utf8).write(to: fileURL, options: [.atomic])
    }

    /// Truncates and rewrites the existing file, keeping its inode — what an
    /// editor that saves in place does. The directory reports nothing for it.
    func writeInPlace(_ text: String) throws {
        let fileHandle = try FileHandle(forWritingTo: fileURL)
        defer { try? fileHandle.close() }
        try fileHandle.truncate(atOffset: 0)
        try fileHandle.write(contentsOf: Data(text.utf8))
    }

    func deleteFile() throws {
        try FileManager.default.removeItem(at: fileURL)
    }

    /// How many descriptors this process holds open on anything inside this
    /// directory, the directory itself included.
    ///
    /// Matches on the unique name rather than counting every descriptor, so
    /// descriptors opened by tests running in parallel do not disturb it.
    func openDescriptorCount() -> Int {
        let descriptorNames = (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd")) ?? []
        return descriptorNames.compactMap(Int32.init).filter { descriptor in
            var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard fcntl(descriptor, F_GETPATH, &pathBuffer) != -1 else { return false }
            return String(cString: pathBuffer).contains(uniqueName)
        }.count
    }
}

/// Counts how many times a monitor or a stream reported a change.
private final class ChangeCounter: Sendable {
    private let count = Mutex(0)

    var value: Int { count.withLock { $0 } }

    func increment() {
        count.withLock { $0 += 1 }
    }
}

/// Polls `condition` every 10 ms until it holds or `timeLimit` passes.
/// Returns whether it held.
private func waitUntil(
    timeLimit: Duration = .seconds(3),
    _ condition: () -> Bool
) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeLimit)
    while clock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// Iterates a storage's external change stream in a task, counting elements.
/// Cancel the returned task to end the stream.
private func startCounting(
    _ stream: AsyncStream<Void>,
    into counter: ChangeCounter
) -> Task<Void, Never> {
    Task {
        for await _ in stream {
            counter.increment()
        }
    }
}

/// Runs `/bin/sh` in another process to replace the settings file atomically:
/// write a temporary file next to it, then `mv` it over the original. The
/// paths and the contents go through the environment, never into the script.
private func replaceFromAnotherProcess(
    directoryURL: URL,
    contents: String
) async throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = [
        "-c",
        #"printf '%s' "$SETTINGS_CONTENTS" > "$SETTINGS_DIRECTORY/tmp" && mv "$SETTINGS_DIRECTORY/tmp" "$SETTINGS_DIRECTORY/Settings.json""#,
    ]
    process.environment = [
        "SETTINGS_DIRECTORY": directoryURL.path,
        "SETTINGS_CONTENTS": contents,
    ]
    return try await withCheckedThrowingContinuation { continuation in
        process.terminationHandler = { finishedProcess in
            continuation.resume(returning: finishedProcess.terminationStatus)
        }
        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            continuation.resume(throwing: error)
        }
    }
}

@Suite("FileSystemChangeMonitor")
struct FileSystemChangeMonitorTests {
    @Test("an atomic replacement of the file is reported")
    func atomicReplacementIsReported() async throws {
        let temporaryDirectory = try TemporarySettingsDirectory()
        defer { temporaryDirectory.remove() }
        try temporaryDirectory.writeAtomically(#"{"version":1}"#)
        let counter = ChangeCounter()
        let iteration = startCounting(
            FileSystemSettingsStorage(fileURL: temporaryDirectory.fileURL).makeExternalChangeStream(),
            into: counter
        )
        defer { iteration.cancel() }

        try temporaryDirectory.writeAtomically(#"{"version":2}"#)

        #expect(await waitUntil { counter.value >= 1 })
    }

    @Test("an in-place write, which the directory does not report, is reported")
    func inPlaceWriteIsReported() async throws {
        let temporaryDirectory = try TemporarySettingsDirectory()
        defer { temporaryDirectory.remove() }
        try temporaryDirectory.writeAtomically(#"{"version":1}"#)
        let counter = ChangeCounter()
        let iteration = startCounting(
            FileSystemSettingsStorage(fileURL: temporaryDirectory.fileURL).makeExternalChangeStream(),
            into: counter
        )
        defer { iteration.cancel() }

        try temporaryDirectory.writeInPlace(#"{"version":2}"#)

        #expect(await waitUntil { counter.value >= 1 })
    }

    /// An atomic replacement swaps the file's inode, so the descriptor the
    /// monitor watched now belongs to a deleted file. Only a monitor that
    /// re-armed on the new file sees the in-place write that follows.
    @Test("an in-place write after an atomic replacement is still reported")
    func inPlaceWriteAfterAtomicReplacementIsReported() async throws {
        let temporaryDirectory = try TemporarySettingsDirectory()
        defer { temporaryDirectory.remove() }
        try temporaryDirectory.writeAtomically(#"{"version":1}"#)
        let counter = ChangeCounter()
        let iteration = startCounting(
            FileSystemSettingsStorage(fileURL: temporaryDirectory.fileURL).makeExternalChangeStream(),
            into: counter
        )
        defer { iteration.cancel() }
        try temporaryDirectory.writeAtomically(#"{"version":2}"#)
        try #require(await waitUntil { counter.value >= 1 })
        let countAfterReplacement = counter.value

        try temporaryDirectory.writeInPlace(#"{"version":3}"#)

        #expect(await waitUntil { counter.value > countAfterReplacement })
    }

    /// Recreating the file is followed by an in-place write, which only the
    /// re-armed file descriptor can report.
    @Test("deleting the file, then creating it again, are both reported, and the new file is watched")
    func deletionThenRecreationIsReported() async throws {
        let temporaryDirectory = try TemporarySettingsDirectory()
        defer { temporaryDirectory.remove() }
        try temporaryDirectory.writeAtomically(#"{"version":1}"#)
        let counter = ChangeCounter()
        let iteration = startCounting(
            FileSystemSettingsStorage(fileURL: temporaryDirectory.fileURL).makeExternalChangeStream(),
            into: counter
        )
        defer { iteration.cancel() }

        try temporaryDirectory.deleteFile()
        let deletionReported = await waitUntil { counter.value >= 1 }
        let countAfterDeletion = counter.value
        try temporaryDirectory.writeAtomically(#"{"version":2}"#)
        let recreationReported = await waitUntil { counter.value > countAfterDeletion }
        let countAfterRecreation = counter.value
        try temporaryDirectory.writeInPlace(#"{"version":3}"#)
        let writeToRecreatedFileReported = await waitUntil { counter.value > countAfterRecreation }

        #expect(deletionReported)
        #expect(recreationReported)
        #expect(writeToRecreatedFileReported)
    }

    @Test("a stream on a file in a missing directory creates the directory and reports the first save")
    func missingDirectoryIsCreatedAndWatched() async throws {
        let temporaryDirectory = try TemporarySettingsDirectory(createDirectory: false)
        defer { temporaryDirectory.remove() }
        let storage = FileSystemSettingsStorage(fileURL: temporaryDirectory.fileURL)
        let counter = ChangeCounter()
        let iteration = startCounting(storage.makeExternalChangeStream(), into: counter)
        defer { iteration.cancel() }

        #expect(FileManager.default.fileExists(atPath: temporaryDirectory.directoryURL.path))
        try storage.save(Data(#"{"version":1}"#.utf8))

        #expect(await waitUntil { counter.value >= 1 })
    }

    /// Five atomic writes 20 ms apart: every gap is shorter than the 100 ms
    /// quiet period, so one report is expected. Each write produces a
    /// directory event and a file `delete`, so without the quiet period there
    /// would be at least five. The bound is 2 rather than 1 because a loaded
    /// machine can stretch one gap past 100 ms and split the burst once.
    ///
    /// Counted on the monitor itself: the stream's `bufferingNewest(1)` would
    /// drop elements for a slow consumer and hide extra reports.
    @Test("a burst of writes closer together than the quiet period is reported once")
    func burstOfWritesYieldsOnce() async throws {
        let temporaryDirectory = try TemporarySettingsDirectory()
        defer { temporaryDirectory.remove() }
        try temporaryDirectory.writeAtomically(#"{"version":0}"#)
        let counter = ChangeCounter()
        let monitor = FileSystemChangeMonitor(fileURL: temporaryDirectory.fileURL) { counter.increment() }
        defer { monitor.cancel() }

        for version in 1 ... 5 {
            try temporaryDirectory.writeAtomically(#"{"version":\#(version)}"#)
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(await waitUntil { counter.value >= 1 })
        try await Task.sleep(for: .milliseconds(400))

        #expect(counter.value <= 2, "a burst of five writes was reported \(counter.value) times")
    }

    @Test("a write made by another process is reported")
    func writeFromAnotherProcessIsReported() async throws {
        let temporaryDirectory = try TemporarySettingsDirectory()
        defer { temporaryDirectory.remove() }
        try temporaryDirectory.writeAtomically(#"{"version":1}"#)
        let counter = ChangeCounter()
        let iteration = startCounting(
            FileSystemSettingsStorage(fileURL: temporaryDirectory.fileURL).makeExternalChangeStream(),
            into: counter
        )
        defer { iteration.cancel() }

        let exitStatus = try await replaceFromAnotherProcess(
            directoryURL: temporaryDirectory.directoryURL,
            contents: #"{"version":2}"#
        )
        try #require(exitStatus == 0)

        #expect(await waitUntil { counter.value >= 1 })
        #expect(try String(contentsOf: temporaryDirectory.fileURL, encoding: .utf8) == #"{"version":2}"#)
    }

    @Test("cancelling the monitor stops reporting and closes its descriptors")
    func cancellingStopsReportingAndClosesDescriptors() async throws {
        let temporaryDirectory = try TemporarySettingsDirectory()
        defer { temporaryDirectory.remove() }
        try temporaryDirectory.writeAtomically(#"{"version":1}"#)
        let counter = ChangeCounter()
        let monitor = FileSystemChangeMonitor(fileURL: temporaryDirectory.fileURL) { counter.increment() }
        // The directory and the file.
        try #require(temporaryDirectory.openDescriptorCount() == 2)

        monitor.cancel()
        let descriptorsClosed = await waitUntil { temporaryDirectory.openDescriptorCount() == 0 }
        try temporaryDirectory.writeAtomically(#"{"version":2}"#)
        try temporaryDirectory.writeInPlace(#"{"version":3}"#)
        try await Task.sleep(for: .milliseconds(400))

        #expect(descriptorsClosed)
        #expect(counter.value == 0)
    }

    @Test("ending the stream cancels its monitor and closes the descriptors")
    func endingTheStreamClosesDescriptors() async throws {
        let temporaryDirectory = try TemporarySettingsDirectory()
        defer { temporaryDirectory.remove() }
        try temporaryDirectory.writeAtomically(#"{"version":1}"#)
        let counter = ChangeCounter()
        let iteration = startCounting(
            FileSystemSettingsStorage(fileURL: temporaryDirectory.fileURL).makeExternalChangeStream(),
            into: counter
        )
        try #require(temporaryDirectory.openDescriptorCount() == 2)

        iteration.cancel()

        #expect(await waitUntil { temporaryDirectory.openDescriptorCount() == 0 })
    }
}

#endif
