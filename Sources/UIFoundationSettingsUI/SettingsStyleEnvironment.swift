#if Settings && os(macOS)

import SwiftUI

@available(macOS 14.0, *)
extension EnvironmentValues {
    /// The style of the settings window around this view.
    ///
    /// ``SettingsConfiguration/Style/toolbar`` inside a page of a toolbar-style settings window,
    /// ``SettingsConfiguration/Style/sidebar`` everywhere else. A page that has to behave
    /// differently in the two — one that drills down through a `NavigationStack`, which the
    /// toolbar style cannot show a back button for — reads it:
    ///
    /// ```swift
    /// @Environment(\.settingsStyle) private var settingsStyle
    /// ```
    @Entry public var settingsStyle: SettingsConfiguration.Style = .sidebar
}

#endif
