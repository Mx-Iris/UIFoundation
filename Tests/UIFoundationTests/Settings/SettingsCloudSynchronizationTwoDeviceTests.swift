#if Settings

import Foundation
import Observation
import Testing

@testable import UIFoundationSettings

/// The iCloud key-value store as both devices see it: one set of values, and
/// one view per device.
///
/// A write through one device's view is announced to every other view as a
/// `serverChange` naming the key — what iCloud does when another device's
/// write arrives — and never to the writer's own view.
///
/// Not thread-safe: the stores and the test all use it from the main actor.
private final class SharedCloudKeyValueServer {
    /// What the server holds now.
    private(set) var values: [String: Data] = [:]

    private var devices: [DeviceCloudKeyValueStore] = []

    /// A new device's view of this server.
    func makeDevice() -> DeviceCloudKeyValueStore {
        let device = DeviceCloudKeyValueStore(server: self)
        devices.append(device)
        return device
    }

    fileprivate func data(forKey key: String) -> Data? {
        values[key]
    }

    fileprivate func set(_ data: Data?, forKey key: String, writtenBy writer: DeviceCloudKeyValueStore) {
        values[key] = data
        let change = CloudKeyValueStoreChange(reason: .serverChange, changedKeys: [key])
        for device in devices where device !== writer {
            device.post(change)
        }
    }
}

/// One device's `NSUbiquitousKeyValueStore`, backed by a shared server.
private final class DeviceCloudKeyValueStore: CloudKeyValueStore {
    private unowned let server: SharedCloudKeyValueServer

    private var continuations: [AsyncStream<CloudKeyValueStoreChange>.Continuation] = []

    fileprivate init(server: SharedCloudKeyValueServer) {
        self.server = server
    }

    fileprivate func post(_ change: CloudKeyValueStoreChange) {
        for continuation in continuations {
            continuation.yield(change)
        }
    }

    // MARK: - CloudKeyValueStore

    func data(forKey key: String) -> Data? {
        server.data(forKey: key)
    }

    func set(_ data: Data?, forKey key: String) {
        server.set(data, forKey: key, writtenBy: self)
    }

    @discardableResult
    func synchronize() -> Bool {
        true
    }

    func makeExternalChangeStream() -> AsyncStream<CloudKeyValueStoreChange> {
        let (stream, continuation) = AsyncStream.makeStream(of: CloudKeyValueStoreChange.self)
        continuations.append(continuation)
        return stream
    }
}

/// Two branches synchronized through iCloud and one kept on each device.
@Observable
@SettingsModel
private final class TwoDeviceSettings {
    struct Appearance: Codable, Equatable {
        var theme = "light"
        var fontSize = 13
    }

    struct General: Codable, Equatable {
        var opensAtLogin = false
    }

    struct WindowState: Codable, Equatable {
        var width = 800
    }

    @CloudSynchronized var appearance = Appearance()
    @CloudSynchronized var general = General()
    var windowState = WindowState()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case appearance
        case general
        case windowState
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appearance = try container.decode(Appearance.self, forKey: .appearance)
        general = try container.decode(General.self, forKey: .general)
        windowState = try container.decode(WindowState.self, forKey: .windowState)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(appearance, forKey: .appearance)
        try container.encode(general, forKey: .general)
        try container.encode(windowState, forKey: .windowState)
    }
}

/// Polls instead of sleeping a fixed span: the stores' work runs on the main
/// actor, which other suites keep busy in a full run.
@MainActor
private func waitUntil(
    timeLimit: Duration,
    _ condition: @MainActor () -> Bool
) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeLimit)
    while clock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// What the settings file holds, decoded; `nil` while it is missing or does
/// not decode.
private func storedSettings(at fileURL: URL) -> TwoDeviceSettings? {
    guard let data = try? Data(contentsOf: fileURL) else { return nil }
    return try? JSONDecoder().decode(TwoDeviceSettings.self, from: data)
}

/// End-to-end: two stores, each with its own settings file, synchronizing
/// through one key-value store that relays each one's writes to the other.
@MainActor
@Suite("SettingsStore cloud synchronization between two devices")
struct SettingsCloudSynchronizationTwoDeviceTests {
    @Test("two devices converge through one key-value store, and an unmarked branch stays on each device")
    func twoDevicesConvergeThroughOneKeyValueStore() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("SettingsCloudSynchronizationTwoDeviceTests-\(UUID().uuidString)")
        let deviceAFileURL = rootURL.appendingPathComponent("DeviceA").appendingPathComponent("Settings.json")
        let deviceBFileURL = rootURL.appendingPathComponent("DeviceB").appendingPathComponent("Settings.json")
        try FileManager.default.createDirectory(at: deviceAFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: deviceBFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let server = SharedCloudKeyValueServer()
        let deviceAStore = SettingsStore(
            defaultValue: TwoDeviceSettings(),
            storage: FileSystemSettingsStorage(fileURL: deviceAFileURL),
            autoSaveDelay: .milliseconds(40),
            cloudSynchronization: SettingsCloudSynchronization(cloudKeyValueStore: server.makeDevice(), keyPrefix: nil)
        )
        let deviceBStore = SettingsStore(
            defaultValue: TwoDeviceSettings(),
            storage: FileSystemSettingsStorage(fileURL: deviceBFileURL),
            autoSaveDelay: .milliseconds(40),
            cloudSynchronization: SettingsCloudSynchronization(cloudKeyValueStore: server.makeDevice(), keyPrefix: nil)
        )
        await deviceAStore.load()
        await deviceBStore.load()

        let editedAppearance = TwoDeviceSettings.Appearance(theme: "dark", fontSize: 17)
        let editedGeneral = TwoDeviceSettings.General(opensAtLogin: true)
        let deviceAWindowState = TwoDeviceSettings.WindowState(width: 1000)
        let deviceBWindowState = TwoDeviceSettings.WindowState(width: 1200)
        deviceAStore.value.appearance = editedAppearance
        deviceAStore.value.windowState = deviceAWindowState
        deviceBStore.value.general = editedGeneral
        deviceBStore.value.windowState = deviceBWindowState

        func holdsBothEdits(_ settings: TwoDeviceSettings?) -> Bool {
            guard let settings else { return false }
            return settings.appearance == editedAppearance && settings.general == editedGeneral
        }
        let converged = await waitUntil(timeLimit: .seconds(10)) {
            holdsBothEdits(deviceAStore.value)
                && holdsBothEdits(deviceBStore.value)
                && holdsBothEdits(storedSettings(at: deviceAFileURL))
                && holdsBothEdits(storedSettings(at: deviceBFileURL))
        }
        #expect(converged, "both stores, in memory and on disk, should hold A's appearance and B's general")
        #expect(deviceAStore.value.appearance == editedAppearance)
        #expect(deviceAStore.value.general == editedGeneral)
        #expect(deviceBStore.value.appearance == editedAppearance)
        #expect(deviceBStore.value.general == editedGeneral)

        let deviceAStored = try #require(storedSettings(at: deviceAFileURL), "device A's file is missing or does not decode")
        let deviceBStored = try #require(storedSettings(at: deviceBFileURL), "device B's file is missing or does not decode")
        #expect(deviceAStored.appearance == editedAppearance)
        #expect(deviceAStored.general == editedGeneral)
        #expect(deviceBStored.appearance == editedAppearance)
        #expect(deviceBStored.general == editedGeneral)

        // The unmarked branch is never synchronized: each device keeps its own.
        #expect(deviceAStore.value.windowState == deviceAWindowState)
        #expect(deviceBStore.value.windowState == deviceBWindowState)
        #expect(deviceAStored.windowState == deviceAWindowState)
        #expect(deviceBStored.windowState == deviceBWindowState)
    }
}

#endif
