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
}

#endif
