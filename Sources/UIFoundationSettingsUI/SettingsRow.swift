#if Settings && (os(macOS) || os(iOS) || os(visionOS))

import SwiftUI

/// A row of a settings page: a title with a line of text beneath it, an icon in front, and controls
/// at the end. What an account or a server page is made of.
///
/// ```swift
/// SettingsForm {
///     Section {
///         SettingsRow("Server", subtitle: "Running for 4 days", icon: .symbol("server.rack", tint: .purple)) {
///             Button("Stop…", role: .destructive) { server.stop() }
///         }
///     }
///     Section("Version") {
///         SettingsRow("Installed") {
///             Text("1.0.1")
///         } details: {
///             Text("Bundled with the app.")
///             Link("What’s New", destination: releaseNotesURL)
///                 .foregroundStyle(.tint)
///         }
///     }
/// }
/// ```
///
/// The first trailing closure is always the controls. With an icon the title is semibold, as the
/// heading of its card; without one it is like any other row's.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
public struct SettingsRow<Accessory: View, Details: View>: View {
    private let title: String
    private let icon: SettingsPage.Icon?
    private let accessory: Accessory
    private let details: Details

    /// - Parameters:
    ///   - title: Localize this in the host application.
    ///   - icon: Drawn round, whatever its shape in the page list.
    ///   - accessory: The controls or the value at the end of the row.
    ///   - details: The lines under the title, small and secondary. A link among them is
    ///     secondary too, unless given `foregroundStyle(.tint)`.
    public init(
        _ title: String,
        icon: SettingsPage.Icon? = nil,
        @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder details: () -> Details
    ) {
        self.title = title
        self.icon = icon
        self.accessory = accessory()
        self.details = details()
    }

    public var body: some View {
        LabeledContent {
            accessory
        } label: {
            HStack(spacing: 10) {
                if let icon {
                    SettingsPageIcon(icon, size: 32, badgeShape: .circle)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .fontWeight(icon == nil ? nil : .semibold)
                    details
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .labeledContentStyle(SettingsRowLabeledContentStyle())
    }
}

/// Centres the controls beside the lines of text; a form's own style puts them on the first one.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
private struct SettingsRowLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
            configuration.content
                .foregroundStyle(.secondary)
        }
    }
}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
extension SettingsRow where Details == Text? {
    /// A row with at most one line of text under its title.
    public init(
        _ title: String,
        subtitle: String? = nil,
        icon: SettingsPage.Icon? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.init(title, icon: icon, accessory: accessory, details: { subtitle.map { Text($0) } })
    }
}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
extension SettingsRow where Accessory == EmptyView, Details == Text? {
    /// A row with nothing at its end.
    public init(_ title: String, subtitle: String? = nil, icon: SettingsPage.Icon? = nil) {
        self.init(title, subtitle: subtitle, icon: icon, accessory: { EmptyView() })
    }
}

#endif
