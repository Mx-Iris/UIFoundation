#if Settings && (os(macOS) || os(iOS) || os(visionOS))

import SwiftUI

/// A prominent page's row in the page list: the page's icon, round and larger than the others',
/// beside its title and subtitle.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
struct SettingsProminentPageLabel: View {
    /// How much larger the icon is than an ordinary page's.
    static let iconScale: CGFloat = 1.4

    let page: SettingsPage
    /// The size of the ordinary pages' icons.
    let iconSize: CGFloat

    var body: some View {
        // Not a `Label`: a sidebar gives a label's icon the width of the ordinary icons, and this one
        // would run into the title.
        HStack(spacing: 8) {
            SettingsPageIcon(page.icon, size: iconSize * Self.iconScale, badgeShape: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(page.title)
                    .fontWeight(.semibold)
                if let subtitle = page.prominence?.subtitle {
                    SettingsProminentPageSubtitle(content: subtitle)
                }
            }
            .lineLimit(1)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// The line under a prominent page's title.
///
/// A view of its own, so that a model it reads redraws the line and not the row around it.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
private struct SettingsProminentPageSubtitle: View {
    let content: @MainActor () -> AnyView

    var body: some View {
        content()
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }
}

#endif
