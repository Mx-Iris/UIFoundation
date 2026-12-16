#if Settings

import Foundation
import Observation

/// An observable reference model whose changes a ``SettingsStore`` can persist.
///
/// Observation is access-driven: there is no wildcard operation for observing
/// every property on an object. ``accessPersistedValues()`` reads each property
/// encoded to storage; the store calls it inside `withObservationTracking` and
/// automatically re-arms after every mutation. ``persistedProperties`` lists
/// the same properties as a table, for features that work branch by branch.
///
/// Attach the ``SettingsModel()`` macro to generate both:
///
/// ```swift
/// @Observable
/// @SettingsModel
/// final class Settings: PersistentSettings {
///     var general = General()
///     var appearance = Appearance()
///     @PersistenceIgnored var lastOpenedPage = ""
///
///     @MainActor
///     static let store = SettingsStore(defaultValue: Settings(), storage: …)
/// }
/// ```
///
/// Without the macro, write ``accessPersistedValues()`` by hand; the table
/// defaults to empty:
///
/// ```swift
/// @Observable
/// final class Settings: SettingsModel {
///     var general = General()
///     var appearance = Appearance()
///
///     func accessPersistedValues() {
///         _ = general
///         _ = appearance
///     }
/// }
/// ```
///
/// - Important: A hand-written list must stay in sync with the model's encoded
///   properties. A property omitted from the method still encodes during
///   another save, but a change to that property alone cannot trigger
///   auto-save.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
public protocol SettingsModel: AnyObject, Codable, Observable {
    @MainActor
    func accessPersistedValues()

    /// One entry per persisted top-level property, in declaration order.
    ///
    /// Empty means the model provides no per-branch information; features that
    /// need it fall back as their documentation describes.
    @MainActor
    static var persistedProperties: [PersistedProperty<Self>] { get }
}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
extension SettingsModel {
    /// No per-branch information. Features that need it fall back as their
    /// documentation describes.
    @MainActor
    public static var persistedProperties: [PersistedProperty<Self>] { [] }
}

/// A ``SettingsModel`` that publishes the single store used by its application.
///
/// The static store lets ``AppSettings`` and non-SwiftUI code reach the same
/// model without an environment object or dependency container.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
public protocol PersistentSettings: SettingsModel {
    @MainActor
    static var store: SettingsStore<Self> { get }
}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
extension PersistentSettings {
    /// The current settings object — shorthand for `store.value`.
    ///
    /// Read or mutate it from the main actor:
    ///
    /// ```swift
    /// if Settings.current.updates.automaticallyChecks { … }
    /// Settings.current.theme.fontSize += 1
    /// ```
    @MainActor
    public static var current: Self {
        get { store.value }
        set { store.value = newValue }
    }
}

#endif
