#if Settings && (os(macOS) || os(iOS) || os(visionOS))

import Foundation

/// One setting on a settings page that search can find.
///
/// Declared beside the page, because a page that is not on screen is never rendered:
///
/// ```swift
/// SettingsPage("Editor", id: "editor", symbol: "text.alignleft") { EditorPage() }
///     .searchItems {
///         SettingsSearchItem("Font Size", id: "editor.fontSize", keywords: ["zoom"])
///     }
/// ```
///
/// Inside the page, mark the control with `settingsSearchTarget(_:)` and the same
/// identifier; selecting the result then scrolls to it and highlights it.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
public struct SettingsSearchItem: Identifiable, Hashable, Sendable {
    /// Names the control that `settingsSearchTarget(_:)` marks. Unique within its page. Never
    /// derived from the title: the title is localized, the identifier must not be.
    public let id: String
    /// Shown in the results and matched against the query. Pass a localized string.
    public let title: String
    /// Further words that find this item. Pass localized strings.
    public let keywords: [String]

    public init(_ title: String, id: String, keywords: [String] = []) {
        self.id = id
        self.title = title
        self.keywords = keywords
    }
}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
extension SettingsSearchItem {
    /// The item for ``SettingsCloudSynchronizationToggle``, which marks itself as its target.
    /// Add it to the page that shows the toggle:
    ///
    /// ```swift
    /// SettingsPage("General", id: "general", symbol: "gearshape") { GeneralPage() }
    ///     .searchItems {
    ///         SettingsSearchItem.cloudSynchronization
    ///     }
    /// ```
    public static var cloudSynchronization: SettingsSearchItem {
        SettingsSearchItem(
            String(localized: "Sync with iCloud", bundle: #bundle, comment: "Title of the settings toggle that turns iCloud synchronization on."),
            id: "UIFoundationSettings.cloudSynchronization",
            keywords: [
                String(localized: "synchronization", bundle: #bundle, comment: "Search keyword that finds the iCloud synchronization toggle in settings."),
                String(localized: "devices", bundle: #bundle, comment: "Search keyword that finds the iCloud synchronization toggle in settings."),
            ]
        )
    }
}

/// Builds a page's searchable items.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
@resultBuilder
public enum SettingsSearchItemBuilder {
    public static func buildBlock(_ components: [SettingsSearchItem]...) -> [SettingsSearchItem] {
        components.flatMap(\.self)
    }

    public static func buildExpression(_ expression: SettingsSearchItem) -> [SettingsSearchItem] {
        [expression]
    }

    public static func buildExpression(_ expression: [SettingsSearchItem]) -> [SettingsSearchItem] {
        expression
    }

    public static func buildOptional(_ component: [SettingsSearchItem]?) -> [SettingsSearchItem] {
        component ?? []
    }

    public static func buildEither(first component: [SettingsSearchItem]) -> [SettingsSearchItem] {
        component
    }

    public static func buildEither(second component: [SettingsSearchItem]) -> [SettingsSearchItem] {
        component
    }

    public static func buildArray(_ components: [[SettingsSearchItem]]) -> [SettingsSearchItem] {
        components.flatMap(\.self)
    }

    public static func buildLimitedAvailability(_ component: [SettingsSearchItem]) -> [SettingsSearchItem] {
        component
    }
}

#endif
