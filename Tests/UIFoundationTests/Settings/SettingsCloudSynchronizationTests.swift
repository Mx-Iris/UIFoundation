#if Settings

import Foundation
import Observation
import Testing

@testable import UIFoundationSettings

/// The smallest model a store accepts; only its type name matters here.
@Observable
private final class CloudPrefixSettings: SettingsModel {
    var general = 0

    init() {}

    @MainActor
    func accessPersistedValues() {
        _ = general
    }
}

/// Stands in for `NSUbiquitousKeyValueStore`, which a test process has no
/// entitlement to read or write.
private final class RecordingCloudKeyValueStore: CloudKeyValueStore {
    var values: [String: Data] = [:]

    func data(forKey key: String) -> Data? {
        values[key]
    }

    func set(_ data: Data?, forKey key: String) {
        values[key] = data
    }

    func synchronize() -> Bool {
        true
    }

    func makeExternalChangeStream() -> AsyncStream<CloudKeyValueStoreChange> {
        AsyncStream { $0.finish() }
    }
}

/// Compiles only for a type that conforms.
private func conformsToCloudKeyValueStore<Store: CloudKeyValueStore>(_ storeType: Store.Type) -> Bool {
    true
}

@MainActor
struct SettingsCloudSynchronizationTests {
    // MARK: - Configuration

    @Test
    func disabledOffersNothing() {
        let synchronization = SettingsCloudSynchronization.disabled

        #expect(synchronization.makeCloudKeyValueStore == nil)
        #expect(synchronization.keyPrefix == nil)
        #expect(synchronization.choice == nil)
    }

    @Test
    func keyValueStoreOffersAStoreAndLeavesTheChoiceToTheStore() {
        // The factory is not called: it would reach the real store.
        let synchronization = SettingsCloudSynchronization.keyValueStore(keyPrefix: "Custom.")

        #expect(synchronization.makeCloudKeyValueStore != nil)
        #expect(synchronization.keyPrefix == "Custom.")
        #expect(synchronization.choice == nil)
    }

    @Test
    func testConfigurationCarriesItsStorePrefixAndChoice() {
        let keyValueStore = RecordingCloudKeyValueStore()

        let withDefaultPrefix = SettingsCloudSynchronization(cloudKeyValueStore: keyValueStore, keyPrefix: nil)
        let withCustomPrefix = SettingsCloudSynchronization(cloudKeyValueStore: keyValueStore, keyPrefix: "Custom.", isEnabled: false)

        #expect(withDefaultPrefix.makeCloudKeyValueStore?() === keyValueStore)
        #expect(withDefaultPrefix.keyPrefix == nil)
        #expect(withDefaultPrefix.choice?.isEnabled() == true)
        #expect(withCustomPrefix.makeCloudKeyValueStore?() === keyValueStore)
        #expect(withCustomPrefix.keyPrefix == "Custom.")
        #expect(withCustomPrefix.choice?.isEnabled() == false)
    }

    @Test
    func defaultKeyPrefixIsTheModelTypeName() {
        #expect(SettingsCloudSynchronization.defaultKeyPrefix(for: CloudPrefixSettings.self) == "CloudPrefixSettings.")
    }

    // MARK: - NSUbiquitousKeyValueStore

    @Test
    func ubiquitousStoreConformsToCloudKeyValueStore() {
        #expect(conformsToCloudKeyValueStore(NSUbiquitousKeyValueStore.self))
    }

    @Test(arguments: [
        (NSUbiquitousKeyValueStoreServerChange, CloudKeyValueStoreChange.Reason.serverChange),
        (NSUbiquitousKeyValueStoreInitialSyncChange, .initialSyncChange),
        (NSUbiquitousKeyValueStoreQuotaViolationChange, .quotaViolation),
        (NSUbiquitousKeyValueStoreAccountChange, .accountChange),
    ])
    func changeReadsReasonAndKeysFromUserInfo(rawReason: Int, expectedReason: CloudKeyValueStoreChange.Reason) {
        let change = CloudKeyValueStoreChange(userInfo: [
            NSUbiquitousKeyValueStoreChangeReasonKey: NSNumber(value: rawReason),
            NSUbiquitousKeyValueStoreChangedKeysKey: ["Settings.appearance", "Settings.general"] as NSArray,
        ])

        #expect(change.reason == expectedReason)
        #expect(change.changedKeys == ["Settings.appearance", "Settings.general"])
    }

    @Test
    func changeWithoutChangedKeysHasNoKeys() {
        let change = CloudKeyValueStoreChange(userInfo: [
            NSUbiquitousKeyValueStoreChangeReasonKey: NSNumber(value: NSUbiquitousKeyValueStoreQuotaViolationChange),
        ])

        #expect(change.reason == .quotaViolation)
        #expect(change.changedKeys.isEmpty)
    }

    @Test
    func changeWithAnUnknownReasonIsDeliveredAsUnrecognized() {
        let change = CloudKeyValueStoreChange(userInfo: [
            NSUbiquitousKeyValueStoreChangeReasonKey: NSNumber(value: 99),
            NSUbiquitousKeyValueStoreChangedKeysKey: ["Settings.appearance"] as NSArray,
        ])

        #expect(change == CloudKeyValueStoreChange(reason: .unrecognized(rawValue: 99), changedKeys: ["Settings.appearance"]))
    }

    @Test
    func changeWithoutAReasonIsDeliveredAsUnrecognized() {
        #expect(CloudKeyValueStoreChange(userInfo: nil) == CloudKeyValueStoreChange(reason: .unrecognized(rawValue: nil), changedKeys: []))
        #expect(CloudKeyValueStoreChange(userInfo: [
            NSUbiquitousKeyValueStoreChangedKeysKey: ["Settings.appearance"] as NSArray,
        ]) == CloudKeyValueStoreChange(reason: .unrecognized(rawValue: nil), changedKeys: ["Settings.appearance"]))
    }

    @Test
    func externalChangeStreamRelaysEveryChangeTheObservedObjectPosts() async throws {
        let notificationCenter = NotificationCenter()
        let observedObject = NSObject()
        let otherObject = NSObject()
        let stream = CloudKeyValueStoreChange.externalChanges(postedBy: observedObject, to: notificationCenter)

        func post(from object: NSObject, rawReason: Int, changedKeys: [String]) {
            notificationCenter.post(
                name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                object: object,
                userInfo: [
                    NSUbiquitousKeyValueStoreChangeReasonKey: NSNumber(value: rawReason),
                    NSUbiquitousKeyValueStoreChangedKeysKey: changedKeys as NSArray,
                ]
            )
        }

        post(from: otherObject, rawReason: NSUbiquitousKeyValueStoreServerChange, changedKeys: ["Other.ignored"])
        post(from: observedObject, rawReason: 99, changedKeys: ["Settings.unknownReason"])
        post(from: observedObject, rawReason: NSUbiquitousKeyValueStoreServerChange, changedKeys: ["Settings.appearance"])
        post(from: observedObject, rawReason: NSUbiquitousKeyValueStoreAccountChange, changedKeys: [])

        var iterator = stream.makeAsyncIterator()
        let first = try #require(await iterator.next())
        let second = try #require(await iterator.next())
        let third = try #require(await iterator.next())

        #expect(first == CloudKeyValueStoreChange(reason: .unrecognized(rawValue: 99), changedKeys: ["Settings.unknownReason"]))
        #expect(second == CloudKeyValueStoreChange(reason: .serverChange, changedKeys: ["Settings.appearance"]))
        #expect(third == CloudKeyValueStoreChange(reason: .accountChange, changedKeys: []))
    }
}

#endif
