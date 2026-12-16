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
@attached(member, names: named(accessPersistedValues), named(persistedProperties))
@attached(extension, conformances: SettingsModel)
public macro SettingsModel() = #externalMacro(module: "UIFoundationSettingsMacros", type: "SettingsModelMacro")

/// Leaves a stored property out of ``SettingsModel()``'s observation list and
/// property table: changing it does not schedule a save, and per-branch merging
/// and synchronization skip it. Does not affect encoding.
@attached(peer)
public macro PersistenceIgnored() = #externalMacro(module: "UIFoundationSettingsMacros", type: "PersistenceIgnoredMacro")

#endif
