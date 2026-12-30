#if Settings && (os(macOS) || os(iOS) || os(visionOS))

import SwiftUI

/// One entry in the settings window's sidebar, paired with the view it shows.
///
/// ```swift
/// SettingsPage("General", symbol: "gearshape") { GeneralPage() }
/// SettingsPage("Theme", symbol: "paintpalette", tint: .purple) { ThemePage() }
/// ```
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
public struct SettingsPage: Identifiable {
    /// What the sidebar draws next to a page title.
    ///
    /// The first three shapes draw a rounded, tinted badge in the System
    /// Settings manner, with a white glyph; ``plainSymbol(_:tint:)`` draws the
    /// glyph on its own.
    ///
    /// - Note: New cases may be added; do not exhaustively switch over this
    ///   from outside the module.
    public enum Icon {
        /// An SF Symbol on a tinted badge, falling back to an asset of the same
        /// name when the symbol does not exist on the running system.
        case symbol(String, tint: Color?)
        /// Short text on a tinted badge — an abbreviation or a single glyph.
        case text(String, tint: Color?)
        /// A ready-made image, drawn edge to edge over a material backing.
        case image(Image)
        /// A bare SF Symbol: no badge, no shadow, so the sidebar reads as a
        /// plain icon list rather than a grid of coloured tiles. On macOS,
        /// with no `tint` the glyph takes the sidebar's own colour, as a
        /// sidebar `Label`'s icon does: the accent colour, white in a selected
        /// row (and, as Apple documents it, whatever `listItemTint(_:)` sets),
        /// or one neutral colour when the settings window is drawn on glass;
        /// on other platforms it is the primary label colour. A `tint` colours
        /// it in every row.
        ///
        /// Note this is not the same as passing `.clear` to ``symbol(_:tint:)``:
        /// that clears the badge but keeps its shadow, which then falls on the
        /// glyph itself.
        case plainSymbol(String, tint: Color? = nil)
    }

    /// Identifies the page for selection. Defaults to the title, so pass an
    /// explicit one whenever the title is localized — otherwise the selection
    /// breaks the moment the app runs in another language.
    public let id: String
    public let title: String
    public let icon: Icon

    /// Words besides the title that find this page, in the order they were declared.
    private(set) var declaredSearchKeywords: [String] = []
    /// Settings on this page that search can find, in the order they were declared.
    private(set) var declaredSearchItems: [SettingsSearchItem] = []

    /// What ``prominent(subtitle:)`` was given.
    struct Prominence {
        /// `nil` draws no line under the title. Built where the line is drawn, so that whatever it
        /// reads from an observable model redraws that line.
        let subtitle: (@MainActor () -> AnyView)?
    }

    /// `nil` for an ordinary page.
    private(set) var prominence: Prominence?

    private let contentBuilder: @MainActor () -> AnyView

    public init<Content: View>(
        _ title: String,
        id: String? = nil,
        symbol: String,
        tint: Color? = nil,
        @ViewBuilder content: @MainActor @escaping () -> Content
    ) {
        self.init(title, id: id, icon: .symbol(symbol, tint: tint), content: content)
    }

    /// A page whose sidebar entry is a bare glyph rather than a tinted badge,
    /// on macOS in the sidebar's own colour unless a `tint` is given; see
    /// ``Icon/plainSymbol(_:tint:)``.
    public init<Content: View>(
        _ title: String,
        id: String? = nil,
        plainSymbol: String,
        tint: Color? = nil,
        @ViewBuilder content: @MainActor @escaping () -> Content
    ) {
        self.init(title, id: id, icon: .plainSymbol(plainSymbol, tint: tint), content: content)
    }

    public init<Content: View>(
        _ title: String,
        id: String? = nil,
        icon: Icon,
        @ViewBuilder content: @MainActor @escaping () -> Content
    ) {
        self.id = id ?? title
        self.title = title
        self.icon = icon
        self.contentBuilder = { AnyView(content()) }
    }

    @MainActor
    var content: AnyView { contentBuilder() }
}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
extension SettingsPage {
    /// Words besides the title that find this page. Calling it again adds to the earlier words.
    public func searchKeywords(_ keywords: [String]) -> SettingsPage {
        var page = self
        page.declaredSearchKeywords.append(contentsOf: keywords)
        return page
    }

    /// Settings on this page that search can find, in the order results list them. Calling it
    /// again adds to the earlier items.
    public func searchItems(@SettingsSearchItemBuilder _ items: () -> [SettingsSearchItem]) -> SettingsPage {
        var page = self
        page.declaredSearchItems.append(contentsOf: items())
        return page
    }
}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
extension SettingsPage {
    /// Lists this page above the others, in a group of its own, with a larger, round icon and a
    /// line of text under its title — the place of the Apple Account in System Settings.
    ///
    /// ```swift
    /// SettingsPage("Account", id: "account", icon: .image(Image("Portrait"))) { AccountPage() }
    ///     .prominent(subtitle: "name@example.com")
    /// ```
    ///
    /// Only where and how the page is listed changes. The window still opens on the first page in
    /// the order they are declared: declare this one first to open on it, later to open on another.
    /// Search finds it like any page. As a tab of the ``SettingsConfiguration/Style/toolbar`` style
    /// it is like the others, where it was declared and without the subtitle.
    public func prominent(subtitle: String? = nil) -> SettingsPage {
        var page = self
        page.prominence = Prominence(subtitle: subtitle.map { subtitle in { AnyView(Text(subtitle)) } })
        return page
    }

    /// Like ``prominent(subtitle:)-(String?)``, with a view under the title.
    ///
    /// What the view reads from an observable model keeps the line up to date:
    ///
    /// ```swift
    /// SettingsPage("Server", id: "server", symbol: "server.rack") { ServerPage() }
    ///     .prominent { Text(server.isRunning ? "Running" : "Stopped") }
    /// ```
    public func prominent<Subtitle: View>(
        @ViewBuilder subtitle: @MainActor @escaping () -> Subtitle
    ) -> SettingsPage {
        var page = self
        page.prominence = Prominence(subtitle: { AnyView(subtitle()) })
        return page
    }
}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
extension [SettingsPage] {
    /// The pages listed at the top, in the order they were declared.
    var prominentPages: [SettingsPage] {
        filter { $0.prominence != nil }
    }

    /// The pages listed below them, in the order they were declared.
    var ordinaryPages: [SettingsPage] {
        filter { $0.prominence == nil }
    }
}

/// Builds the settings window's page list.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
@resultBuilder
public enum SettingsPageBuilder {
    public static func buildBlock(_ components: [SettingsPage]...) -> [SettingsPage] {
        components.flatMap(\.self)
    }

    public static func buildExpression(_ expression: SettingsPage) -> [SettingsPage] {
        [expression]
    }

    public static func buildExpression(_ expression: [SettingsPage]) -> [SettingsPage] {
        expression
    }

    public static func buildOptional(_ component: [SettingsPage]?) -> [SettingsPage] {
        component ?? []
    }

    public static func buildEither(first component: [SettingsPage]) -> [SettingsPage] {
        component
    }

    public static func buildEither(second component: [SettingsPage]) -> [SettingsPage] {
        component
    }

    public static func buildArray(_ components: [[SettingsPage]]) -> [SettingsPage] {
        components.flatMap(\.self)
    }
}

#endif
