#if Settings && os(macOS)

import Observation

@available(macOS 14.0, *)
@MainActor
@Observable
final class SettingsSearchSession {
    var query = ""
    var selectedResultID: SettingsSearchResult.ID?
    private(set) var revealRequest: SettingsSearchRevealRequest?

    func open(_ resultID: SettingsSearchResult.ID, with navigator: SettingsNavigator) {}

    func markRevealed(_ request: SettingsSearchRevealRequest) {}
}

#endif
