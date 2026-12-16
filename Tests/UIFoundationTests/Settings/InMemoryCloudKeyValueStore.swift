#if Settings

import Foundation

@testable import UIFoundationSettings

/// Stands in for `NSUbiquitousKeyValueStore`, which a test process has no
/// entitlement to read or write.
///
/// Keeps its values in a dictionary, records every `set(_:forKey:)` and
/// `synchronize()` in order, and lets the test post an external change by
/// hand — another device's write, an account change — on the stream the
/// store under test listens to.
///
/// Not thread-safe: the synchronizer and the tests both use it from the main
/// actor.
final class InMemoryCloudKeyValueStore: CloudKeyValueStore {
    /// One call the synchronizer made, in the order it made them.
    enum Event: Equatable {
        case set(key: String, data: Data?)
        case synchronize
    }

    /// What the store holds now.
    private(set) var values: [String: Data]

    /// Every `set(_:forKey:)` and `synchronize()` since the last
    /// ``removeRecordedEvents()``.
    private(set) var events: [Event] = []

    /// How many times ``makeExternalChangeStream()`` was called.
    private(set) var streamCreationCount = 0

    private var continuations: [AsyncStream<CloudKeyValueStoreChange>.Continuation] = []

    init(values: [String: Data] = [:]) {
        self.values = values
    }

    /// The keys written with `set(_:forKey:)`, in order, repeats included.
    var writtenKeys: [String] {
        events.compactMap { event in
            guard case let .set(key, _) = event else { return nil }
            return key
        }
    }

    /// Forgets the recorded events, so a test can look at what one step did.
    func removeRecordedEvents() {
        events.removeAll()
    }

    /// Another device's value arriving, without a notification: the test posts
    /// one with ``post(_:)`` when it wants the store to notice.
    func replaceValue(_ data: Data?, forKey key: String) {
        values[key] = data
    }

    /// Delivers `change` to every stream handed out so far.
    func post(_ change: CloudKeyValueStoreChange) {
        for continuation in continuations {
            continuation.yield(change)
        }
    }

    // MARK: - CloudKeyValueStore

    func data(forKey key: String) -> Data? {
        values[key]
    }

    func set(_ data: Data?, forKey key: String) {
        values[key] = data
        events.append(.set(key: key, data: data))
    }

    @discardableResult
    func synchronize() -> Bool {
        events.append(.synchronize)
        return true
    }

    func makeExternalChangeStream() -> AsyncStream<CloudKeyValueStoreChange> {
        streamCreationCount += 1
        let (stream, continuation) = AsyncStream.makeStream(of: CloudKeyValueStoreChange.self)
        continuations.append(continuation)
        return stream
    }
}

#endif
