#if Settings

import Foundation
import Observation
import OSToolbox
import Testing

@testable import UIFoundationSettings

/// A model that lists its property table by hand, the way a model without the
/// `@SettingsModel` macro would.
@Observable
private final class HandBuiltTableSettings: SettingsModel {
    struct General: Codable, Equatable {
        var depth = 3
        var isEnabled = false
    }

    /// Declared out of alphabetical order, so only `.sortedKeys` makes the
    /// encoded key order alphabetical.
    struct Appearance: Codable, Equatable {
        var zoom = 1
        var accent = "blue"
    }

    var general = General()
    var appearance = Appearance()
    var counters: [String: Int] = [:]
    var title = "untitled"

    init() {}

    @MainActor
    func accessPersistedValues() {
        _ = general
        _ = appearance
        _ = counters
        _ = title
    }

    @MainActor
    static var persistedProperties: [PersistedProperty<HandBuiltTableSettings>] {
        [
            PersistedProperty(\.general, name: "general"),
            PersistedProperty(\.appearance, name: "appearance"),
            PersistedProperty(\.counters, name: "counters"),
            PersistedProperty(\.title, name: "title"),
        ]
    }

    private enum CodingKeys: String, CodingKey {
        case general
        case appearance
        case counters
        case title
    }

    required init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        general = try container.decode(General.self, forKey: .general)
        appearance = try container.decode(Appearance.self, forKey: .appearance)
        counters = try container.decode([String: Int].self, forKey: .counters)
        title = try container.decode(String.self, forKey: .title)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(general, forKey: .general)
        try container.encode(appearance, forKey: .appearance)
        try container.encode(counters, forKey: .counters)
        try container.encode(title, forKey: .title)
    }
}

/// A model that only writes the observation list and relies on the protocol's
/// default, empty table.
@Observable
private final class ModelWithoutTable: SettingsModel {
    var title = "untitled"

    init() {}

    @MainActor
    func accessPersistedValues() {
        _ = title
    }

    private enum CodingKeys: String, CodingKey {
        case title
    }

    required init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(title, forKey: .title)
    }
}

private final class PropertyChangeRecorder: Sendable {
    private let recordedChangeCount = Mutex(0)

    var changeCount: Int {
        recordedChangeCount.withLock { $0 }
    }

    func recordChange() {
        recordedChangeCount.withLock { $0 += 1 }
    }
}

@MainActor
@Suite("PersistedProperty")
struct PersistedPropertyTests {
    @Test("a hand-built table reads each property and nothing else")
    func handBuiltTableReadsEachProperty() throws {
        guard #available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *) else { return }
        let table = HandBuiltTableSettings.persistedProperties
        #expect(table.map(\.name) == ["general", "appearance", "counters", "title"])

        let mutations: [String: (HandBuiltTableSettings) -> Void] = [
            "general": { $0.general.depth += 1 },
            "appearance": { $0.appearance.zoom += 1 },
            "counters": { $0.counters["opened", default: 0] += 1 },
            "title": { $0.title += "!" },
        ]

        for property in table {
            let mutateOwnProperty = try #require(mutations[property.name])
            let model = HandBuiltTableSettings()

            // Another property's change must not reach this entry's reader.
            for (otherName, mutateOtherProperty) in mutations where otherName != property.name {
                let changeRecorder = PropertyChangeRecorder()
                withObservationTracking {
                    property.accessValue(model)
                } onChange: {
                    changeRecorder.recordChange()
                }
                mutateOtherProperty(model)
                #expect(changeRecorder.changeCount == 0, "\(property.name) observed a change to \(otherName)")
            }

            let changeRecorder = PropertyChangeRecorder()
            withObservationTracking {
                property.accessValue(model)
            } onChange: {
                changeRecorder.recordChange()
            }
            mutateOwnProperty(model)
            #expect(changeRecorder.changeCount == 1, "\(property.name) did not observe its own change")
        }
    }

    @Test("the comparison encoding sorts keys, so equal values encode to equal bytes")
    func encodedValueIsStableAcrossKeyOrder() throws {
        guard #available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *) else { return }
        let table = HandBuiltTableSettings.persistedProperties
        let appearanceProperty = try #require(table.first { $0.name == "appearance" })
        let countersProperty = try #require(table.first { $0.name == "counters" })

        let model = HandBuiltTableSettings()
        let appearanceData = try appearanceProperty.encodedValue(model)
        #expect(String(decoding: appearanceData, as: UTF8.self) == #"{"accent":"blue","zoom":1}"#)

        let letterNames = ["kilo", "alpha", "juliett", "echo", "bravo", "india", "charlie", "hotel", "delta", "golf", "foxtrot"]
        let forwardModel = HandBuiltTableSettings()
        for (index, name) in letterNames.enumerated() {
            forwardModel.counters[name] = index
        }
        let reversedModel = HandBuiltTableSettings()
        for (index, name) in letterNames.enumerated().reversed() {
            reversedModel.counters[name] = index
        }

        let forwardData = try countersProperty.encodedValue(forwardModel)
        let reversedData = try countersProperty.encodedValue(reversedModel)
        #expect(forwardData == reversedData)

        let expectedJSON = "{" + letterNames.enumerated()
            .sorted { $0.element < $1.element }
            .map { #""\#($0.element)":\#($0.offset)"# }
            .joined(separator: ",") + "}"
        #expect(String(decoding: forwardData, as: UTF8.self) == expectedJSON)
    }

    @Test("copying one branch moves it between instances and leaves the others alone")
    func copyValueMovesOneBranchBetweenInstances() throws {
        guard #available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *) else { return }
        let generalProperty = try #require(HandBuiltTableSettings.persistedProperties.first { $0.name == "general" })

        let source = HandBuiltTableSettings()
        source.general = .init(depth: 9, isEnabled: true)
        source.title = "source"
        let destination = HandBuiltTableSettings()
        destination.title = "destination"

        generalProperty.copyValue(source, destination)

        #expect(destination.general == HandBuiltTableSettings.General(depth: 9, isEnabled: true))
        #expect(destination.title == "destination")
        #expect(destination.appearance == HandBuiltTableSettings.Appearance())
        #expect(source.general == HandBuiltTableSettings.General(depth: 9, isEnabled: true))
    }

    @Test("decoding writes a branch back into the model, and bad data changes nothing")
    func decodeValueWritesBackIntoTheModel() throws {
        guard #available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *) else { return }
        let generalProperty = try #require(HandBuiltTableSettings.persistedProperties.first { $0.name == "general" })

        let source = HandBuiltTableSettings()
        source.general = .init(depth: 12, isEnabled: true)
        let encodedGeneral = try generalProperty.encodedValue(source)

        let destination = HandBuiltTableSettings()
        destination.title = "kept"
        try generalProperty.decodeValue(encodedGeneral, destination)

        #expect(destination.general == HandBuiltTableSettings.General(depth: 12, isEnabled: true))
        #expect(destination.title == "kept")

        #expect(throws: (any Error).self) {
            try generalProperty.decodeValue(Data(#"{"depth":"not a number"}"#.utf8), destination)
        }
        #expect(destination.general == HandBuiltTableSettings.General(depth: 12, isEnabled: true))
    }

    @Test("the decode-only check tells decodable data from undecodable without touching any model")
    func canDecodeChecksWithoutAssigning() throws {
        guard #available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *) else { return }
        let generalProperty = try #require(HandBuiltTableSettings.persistedProperties.first { $0.name == "general" })

        let source = HandBuiltTableSettings()
        source.general = .init(depth: 12, isEnabled: true)
        let encodedGeneral = try generalProperty.encodedValue(source)

        #expect(generalProperty.canDecode(encodedGeneral))
        #expect(!generalProperty.canDecode(Data(#"{"depth":"not a number"}"#.utf8)))
        #expect(!generalProperty.canDecode(Data("not JSON".utf8)))
    }

    @Test("a hand-built entry is synchronized only when it says so")
    func handBuiltEntryCanBeSynchronized() throws {
        guard #available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *) else { return }
        let synchronizedEntry = PersistedProperty<HandBuiltTableSettings>(
            \.appearance,
            name: "appearance",
            isCloudSynchronized: true
        )
        let defaultedEntry = PersistedProperty<HandBuiltTableSettings>(\.appearance, name: "appearance")
        let declinedEntry = PersistedProperty<HandBuiltTableSettings>(
            \.appearance,
            name: "appearance",
            isCloudSynchronized: false
        )

        #expect(synchronizedEntry.isCloudSynchronized)
        #expect(!defaultedEntry.isCloudSynchronized)
        #expect(!declinedEntry.isCloudSynchronized)
        #expect(HandBuiltTableSettings.persistedProperties.allSatisfy { !$0.isCloudSynchronized })

        // The mark changes nothing else about the entry.
        let model = HandBuiltTableSettings()
        model.appearance.zoom = 4
        #expect(synchronizedEntry.name == defaultedEntry.name)
        #expect(try synchronizedEntry.encodedValue(model) == defaultedEntry.encodedValue(model))
    }

    @Test("a model that writes no table reports an empty one")
    func modelWithoutTableReportsAnEmptyTable() {
        guard #available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *) else { return }
        #expect(ModelWithoutTable.persistedProperties.isEmpty)
    }
}

#endif
