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
        /// A reason none of the four constants has, or none at all
        /// (`rawValue` is then `nil`). Answered with a full reconcile, which
        /// is idempotent: a reason added in a later system most likely still
        /// means stored values changed, and ignoring it could miss them.
        case unrecognized(rawValue: Int?)

        init(rawReason: Int?) {
            guard let rawReason else {
                self = .unrecognized(rawValue: nil)
                return
            }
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
                self = .unrecognized(rawValue: rawReason)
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
    /// Never fails: a missing reason, or one none of the four constants has,
    /// reads as ``Reason/unrecognized(rawValue:)``. Missing changed keys read
    /// as none — a quota violation, for one, names no key.
    init(userInfo: [AnyHashable: Any]?) {
        let rawReason = userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
        let reason = Reason(rawReason: rawReason)
        if case .unrecognized = reason {
            #log(.info, "iCloud key-value store change with unrecognized reason \(String(describing: rawReason), privacy: .public); reconciling every branch")
        }
        self.reason = reason
        changedKeys = userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
    }

    /// The changes `object` reports through
    /// `NSUbiquitousKeyValueStore.didChangeExternallyNotification` on
    /// `notificationCenter`, from the moment this returns until the stream is
    /// dropped.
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
                continuation.yield(CloudKeyValueStoreChange(userInfo: notification.userInfo))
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
