#if Settings

import Foundation
import OSToolbox

/// The part of `NSUbiquitousKeyValueStore` that cloud synchronization uses.
///
/// Internal so tests can put an in-memory store in its place: a test process
/// has no entitlement for the real one. The public configuration,
/// ``SettingsCloudSynchronization/keyValueStore(_:keyPrefix:)``, accepts only
/// `NSUbiquitousKeyValueStore`.
protocol CloudKeyValueStore: AnyObject {
    func data(forKey key: String) -> Data?

    /// Writes the value, or removes the key when `data` is `nil`.
    func set(_ data: Data?, forKey key: String)

    @discardableResult
    func synchronize() -> Bool

    /// Each element: why values changed outside this process, and which keys.
    func makeExternalChangeStream() -> AsyncStream<CloudKeyValueStoreChange>
}

/// One `didChangeExternallyNotification`, read out of its `userInfo`.
@Loggable(subsystem: "UIFoundationSettings", category: "CloudKeyValueStore")
struct CloudKeyValueStoreChange: Sendable, Equatable {
    enum Reason: Sendable, Equatable {
        /// Another device changed values.
        case serverChange
        /// The first download from iCloud after the store started.
        case initialSyncChange
        /// A write exceeded the quota and did not take effect.
        case quotaViolation
        /// The Apple account on the device changed; the store's content was
        /// replaced as a whole.
        case accountChange

        /// `nil` for a value none of the four constants has.
        init?(rawReason: Int) {
            switch rawReason {
            case NSUbiquitousKeyValueStoreServerChange:
                self = .serverChange
            case NSUbiquitousKeyValueStoreInitialSyncChange:
                self = .initialSyncChange
            case NSUbiquitousKeyValueStoreQuotaViolationChange:
                self = .quotaViolation
            case NSUbiquitousKeyValueStoreAccountChange:
                self = .accountChange
            default:
                return nil
            }
        }
    }

    var reason: Reason
    var changedKeys: [String]

    init(reason: Reason, changedKeys: [String]) {
        self.reason = reason
        self.changedKeys = changedKeys
    }

    /// Reads a `didChangeExternallyNotification`'s `userInfo`.
    ///
    /// `nil`, with a fault logged, when the reason is missing or is none of
    /// the four the SDK documents: what such a change means for the stored
    /// values is unknown, so acting on it could be wrong either way. Missing
    /// changed keys read as none — a quota violation, for one, names no key.
    init?(userInfo: [AnyHashable: Any]?) {
        guard let rawReason = userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int else {
            #log(.fault, "iCloud key-value store change without a reason; ignored")
            return nil
        }
        guard let reason = Reason(rawReason: rawReason) else {
            #log(.fault, "iCloud key-value store change with unknown reason \(rawReason, privacy: .public); ignored")
            return nil
        }
        self.reason = reason
        changedKeys = userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
    }

    /// The changes `object` reports through
    /// `NSUbiquitousKeyValueStore.didChangeExternallyNotification` on
    /// `notificationCenter`, from the moment this returns until the stream is
    /// dropped. Notifications whose `userInfo` cannot be read are skipped.
    ///
    /// The object is matched by identity rather than passed to
    /// `notifications(named:object:)`, which takes a `Sendable` object;
    /// `NSUbiquitousKeyValueStore` is not one.
    @available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
    static func externalChanges(
        postedBy object: AnyObject,
        to notificationCenter: NotificationCenter
    ) -> AsyncStream<CloudKeyValueStoreChange> {
        let objectIdentifier = ObjectIdentifier(object)
        // Registers at once, so nothing posted between here and the relay's
        // first iteration is lost.
        let notifications = notificationCenter.notifications(named: NSUbiquitousKeyValueStore.didChangeExternallyNotification)
        let (stream, continuation) = AsyncStream.makeStream(of: CloudKeyValueStoreChange.self)
        let relay = Task {
            for await notification in notifications {
                guard let sender = notification.object, ObjectIdentifier(sender as AnyObject) == objectIdentifier else {
                    continue
                }
                if let change = CloudKeyValueStoreChange(userInfo: notification.userInfo) {
                    continuation.yield(change)
                }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in
            relay.cancel()
        }
        return stream
    }
}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
extension NSUbiquitousKeyValueStore: CloudKeyValueStore {
    // `data(forKey:)`, `set(_:forKey:)` and `synchronize()` are the class's own.

    func makeExternalChangeStream() -> AsyncStream<CloudKeyValueStoreChange> {
        CloudKeyValueStoreChange.externalChanges(postedBy: self, to: .default)
    }
}

#endif
