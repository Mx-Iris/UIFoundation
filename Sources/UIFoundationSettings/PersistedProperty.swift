#if Settings

import Foundation

/// One top-level stored property of a settings model that persistence tracks.
///
/// A model's ``SettingsModel/persistedProperties`` lists one entry per
/// property. The ``SettingsModel()`` macro generates the list; a model without
/// the macro can build it by hand:
///
/// ```swift
/// @MainActor
/// static var persistedProperties: [PersistedProperty<Settings>] {
///     [
///         PersistedProperty(\.general, name: "general"),
///         PersistedProperty(\.appearance, name: "appearance", isCloudSynchronized: true),
///     ]
/// }
/// ```
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
public struct PersistedProperty<Model: SettingsModel> {
    /// The property's name in source. Stable identifier for per-branch features.
    public let name: String

    /// Whether the store synchronizes this branch through iCloud when the
    /// store's ``SettingsCloudSynchronization`` is enabled.
    public let isCloudSynchronized: Bool

    /// Whether the property holds a class instance, whose in-place mutation
    /// observation cannot see.
    let valueIsReferenceType: Bool

    /// Reads the property, registering it with any active observation tracking.
    let accessValue: @MainActor (Model) -> Void

    /// Encodes the property's current value with sorted keys. Only for
    /// comparing two values; never written to storage.
    let encodedValue: @MainActor (Model) throws -> Data

    /// Assigns the source's value to the destination.
    let copyValue: @MainActor (_ source: Model, _ destination: Model) -> Void

    /// Decodes a value and assigns it to the model. The model is untouched
    /// when decoding throws.
    let decodeValue: @MainActor (Data, Model) throws -> Void

    /// Whether the data decodes as the property's value. Assigns nothing.
    let canDecode: @MainActor (Data) -> Bool

    /// - Parameters:
    ///   - keyPath: The property.
    ///   - name: The property's name in source, without backticks.
    ///   - isCloudSynchronized: Whether the property is synchronized through
    ///     iCloud, as ``CloudSynchronized()`` marks it on a macro-backed model.
    public init<Value: Codable>(
        _ keyPath: ReferenceWritableKeyPath<Model, Value>,
        name: String,
        isCloudSynchronized: Bool = false
    ) {
        self.name = name
        self.isCloudSynchronized = isCloudSynchronized
        valueIsReferenceType = Value.self is AnyClass
        accessValue = { model in
            _ = model[keyPath: keyPath]
        }
        encodedValue = { model in
            try persistedPropertyComparisonEncoder.encode(model[keyPath: keyPath])
        }
        copyValue = { source, destination in
            destination[keyPath: keyPath] = source[keyPath: keyPath]
        }
        decodeValue = { data, model in
            model[keyPath: keyPath] = try JSONDecoder().decode(Value.self, from: data)
        }
        canDecode = { data in
            (try? JSONDecoder().decode(Value.self, from: data)) != nil
        }
    }
}

/// Shared by every entry's `encodedValue`. Sorted keys make
/// equal values encode to equal bytes, whatever order a dictionary or a
/// hand-written `encode(to:)` produces its keys in.
@MainActor
private let persistedPropertyComparisonEncoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return encoder
}()

#endif
