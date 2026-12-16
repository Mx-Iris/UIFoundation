#if Settings && (os(macOS) || os(iOS) || os(visionOS))

import SwiftUI

/// One row of search results: the icon of the page the result opens, the result's title, and —
/// for an item — the page it sits on, small and secondary beneath.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
struct SettingsSearchResultLabel: View {
    let result: SettingsSearchResult
    /// The icon of the page the result opens; `nil` draws no icon.
    let pageIcon: SettingsPage.Icon?
    let iconSize: CGFloat

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(result.title)
                if result.id.itemID != nil {
                    Text(result.pageTitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            if let pageIcon {
                SettingsPageIcon(pageIcon, size: iconSize)
            }
        }
    }
}

#endif
