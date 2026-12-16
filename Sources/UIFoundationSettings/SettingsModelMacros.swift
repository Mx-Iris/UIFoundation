#if Settings

/// Generates ``SettingsModel/accessPersistedValues()`` and
/// ``SettingsModel/persistedProperties`` from the class's stored `var`s, and
/// adds the `SettingsModel` conformance when the class does not declare it.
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
/// Encoding stays the class's own: write `Codable` by hand or with a coding macro.
/// A branch marked ``CloudSynchronized()`` is flagged as such in its table entry.
@attached(member, names: named(accessPersistedValues), named(persistedProperties))
@attached(extension, conformances: SettingsModel)
public macro SettingsModel() = #externalMacro(module: "UIFoundationSettingsMacros", type: "SettingsModelMacro")

/// Leaves a stored property out of ``SettingsModel()``'s observation list and
/// property table: changing it does not schedule a save, and per-branch merging
/// and synchronization skip it. Does not affect encoding.
///
/// MetaCodable's `@IgnoreCoding` and `@IgnoreEncoding` leave a property out the
/// same way, so a property carrying one needs no `@PersistenceIgnored`. A
/// property that a hand-written `Codable` leaves out must be marked with it:
/// the macro cannot see the coding keys.
@attached(peer)
public macro PersistenceIgnored() = #externalMacro(module: "UIFoundationSettingsMacros", type: "PersistenceIgnoredMacro")

/// Marks a branch of a settings model for synchronization through iCloud
/// key-value storage. Read by ``SettingsModel()``; expands to nothing.
///
/// A property that ``PersistenceIgnored()``, `@ObservationIgnored`, or
/// MetaCodable's `@IgnoreCoding` / `@IgnoreEncoding` leaves out of persistence
/// cannot be synchronized; ``SettingsModel()`` reports carrying both as an error.
@attached(peer)
public macro CloudSynchronized() = #externalMacro(module: "UIFoundationSettingsMacros", type: "CloudSynchronizedMacro")

#endif
