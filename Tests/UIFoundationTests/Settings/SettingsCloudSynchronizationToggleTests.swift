#if Settings && os(macOS)

import AppKit
import Foundation
import Observation
import OSToolbox
import SwiftUI
import Testing

@testable import UIFoundationSettings
@testable import UIFoundationSettingsUI

/// A storage that keeps its "disk" in memory.
private final class ToggleTestStorage: SettingsStorage {
    private let storedData = Mutex<Data?>(nil)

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

private struct ToggleTestAppearance: Codable, Equatable {
    var theme = "light"
}

/// A model with a synchronized branch; its store offers synchronization
/// through an in-memory key-value store and starts off.
@Observable
@SettingsModel
private final class ToggleTestSettings: PersistentSettings {
    @CloudSynchronized var appearance = ToggleTestAppearance()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case appearance
    }

    init(from decoder: any Decoder) throws {
        appearance = try decoder.container(keyedBy: CodingKeys.self).decode(ToggleTestAppearance.self, forKey: .appearance)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(appearance, forKey: .appearance)
    }

    @MainActor
    static let store = SettingsStore(
        defaultValue: ToggleTestSettings(),
        storage: ToggleTestStorage(),
        cloudSynchronization: SettingsCloudSynchronization(cloudKeyValueStore: InMemoryCloudKeyValueStore(), keyPrefix: nil, isEnabled: false)
    )
}

/// A model whose store offers synchronization, but with no branch marked.
@Observable
@SettingsModel
private final class ToggleTestUnmarkedSettings: PersistentSettings {
    var appearance = ToggleTestAppearance()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case appearance
    }

    init(from decoder: any Decoder) throws {
        appearance = try decoder.container(keyedBy: CodingKeys.self).decode(ToggleTestAppearance.self, forKey: .appearance)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(appearance, forKey: .appearance)
    }

    @MainActor
    static let store = SettingsStore(
        defaultValue: ToggleTestUnmarkedSettings(),
        storage: ToggleTestStorage(),
        cloudSynchronization: SettingsCloudSynchronization(cloudKeyValueStore: InMemoryCloudKeyValueStore(), keyPrefix: nil, isEnabled: false)
    )
}

/// A model with a synchronized branch whose store is configured `.disabled`.
@Observable
@SettingsModel
private final class ToggleTestDisabledSettings: PersistentSettings {
    @CloudSynchronized var appearance = ToggleTestAppearance()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case appearance
    }

    init(from decoder: any Decoder) throws {
        appearance = try decoder.container(keyedBy: CodingKeys.self).decode(ToggleTestAppearance.self, forKey: .appearance)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(appearance, forKey: .appearance)
    }

    @MainActor
    static let store = SettingsStore(
        defaultValue: ToggleTestDisabledSettings(),
        storage: ToggleTestStorage(),
        cloudSynchronization: .disabled
    )
}

/// The toggle reads and writes nothing but the store of the model it names. The stores are
/// static, so the tests run one after another and put each store back as they found it.
@MainActor
@Suite("SettingsCloudSynchronizationToggle", .serialized)
struct SettingsCloudSynchronizationToggleTests {
    @Test("the toggle shows the store's choice for this device")
    func toggleReflectsStoreChoice() {
        let store = ToggleTestSettings.store
        let toggle = SettingsCloudSynchronizationToggle(for: ToggleTestSettings.self)
        defer { store.isCloudSynchronizationEnabled = false }

        #expect(!toggle.isOn.wrappedValue)
        store.isCloudSynchronizationEnabled = true
        #expect(toggle.isOn.wrappedValue)
    }

    @Test("switching the toggle turns synchronization on and off through the store")
    func toggleWritesChoiceThroughStore() {
        let store = ToggleTestSettings.store
        let toggle = SettingsCloudSynchronizationToggle(for: ToggleTestSettings.self)
        defer { store.isCloudSynchronizationEnabled = false }

        toggle.isOn.wrappedValue = true
        #expect(store.isCloudSynchronizationEnabled)
        #expect(store.cloudSynchronizer != nil)

        toggle.isOn.wrappedValue = false
        #expect(!store.isCloudSynchronizationEnabled)
        #expect(store.cloudSynchronizer == nil)
    }

    @Test("the toggle is dimmed exactly when the store cannot synchronize")
    func toggleIsDisabledWhenUnavailable() {
        #expect(!SettingsCloudSynchronizationToggle(for: ToggleTestSettings.self).isDisabled)
        #expect(SettingsCloudSynchronizationToggle(for: ToggleTestUnmarkedSettings.self).isDisabled)
        #expect(SettingsCloudSynchronizationToggle(for: ToggleTestDisabledSettings.self).isDisabled)
    }

    @Test("a toggle shown for a model that marks no branch reports it once, when it appears")
    func toggleReportsMissingMarkedBranchOnce() async {
        let store = ToggleTestUnmarkedSettings.store
        #expect(store.reportedMissingSynchronizedBranchCount == 0)

        let hostingView = NSHostingView(rootView: Form {
            SettingsCloudSynchronizationToggle(for: ToggleTestUnmarkedSettings.self)
        }.formStyle(.grouped))
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 480, height: 200),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hostingView
        window.orderBack(nil)
        defer {
            window.orderOut(nil)
            window.close()
        }
        // Yield rather than sleep, for the reason `SettingsSearchRevealTests` gives.
        for _ in 0 ..< 400 where store.reportedMissingSynchronizedBranchCount == 0 {
            await Task.yield()
            hostingView.layoutSubtreeIfNeeded()
        }
        #expect(store.reportedMissingSynchronizedBranchCount == 1, "the toggle's appearance was not reported")

        SettingsCloudSynchronizationToggle(for: ToggleTestUnmarkedSettings.self).handleAppear()
        #expect(store.reportedMissingSynchronizedBranchCount == 1, "reported more than once")

        SettingsCloudSynchronizationToggle(for: ToggleTestDisabledSettings.self).handleAppear()
        #expect(ToggleTestDisabledSettings.store.reportedMissingSynchronizedBranchCount == 0)
    }

    @Test("the toggle's search item is found by its title's words and its keywords")
    func cloudSynchronizationSearchItemIsFound() {
        let item = SettingsSearchItem.cloudSynchronization
        let index = SettingsSearchIndex(pages: [
            SettingsPage("General", id: "general", symbol: "gearshape") { Text("General") }
                .searchItems { item },
        ])

        #expect(item.id == "UIFoundationSettings.cloudSynchronization")
        #expect(item.title == "Sync with iCloud")
        for query in ["sync", "icloud", "synchronization", "devices"] {
            #expect(index.results(for: query).map(\.id.itemID).contains(item.id), "query \(query.debugDescription)")
        }
    }
}

#endif
