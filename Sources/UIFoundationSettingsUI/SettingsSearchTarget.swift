#if Settings && (os(macOS) || os(iOS) || os(visionOS))

import SwiftUI

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
extension View {
    /// Marks this view as the place a search result for `itemID` scrolls to and highlights.
    ///
    /// Pass the identifier of a ``SettingsSearchItem`` declared on the same page:
    ///
    /// ```swift
    /// Stepper("Font Size", value: $editor.fontSize, in: 9 ... 24)
    ///     .settingsSearchTarget("editor.fontSize")
    /// ```
    ///
    /// Gives the view an identity of its own for scrolling, so put it on a view whose
    /// identity does not change — the control itself, not a container rebuilt with its data.
    /// An item declared on the page but marked nowhere still opens the page when selected; it
    /// just is not scrolled to or highlighted.
    ///
    /// Apply it to a statically typed view. On a view wrapped in `AnyView`, an `if` / `else`, or
    /// the result of a `@ViewBuilder` function that returns a conditional view, a grouped `Form`
    /// cannot scroll to the row while it is off screen, and nothing reports it — SwiftUI's rule,
    /// a plain `.id` included. When the control is conditional, mark it inside the branch.
    public func settingsSearchTarget(_ itemID: SettingsSearchItem.ID) -> some View {
        modifier(SettingsSearchTargetModifier(itemID: itemID))
    }
}

/// The scroll identity `settingsSearchTarget(_:)` gives its view.
///
/// Only this module creates one, so it never equals an `.id` the host put on its own views.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
struct SettingsSearchTargetIdentifier: Hashable {
    let itemID: SettingsSearchItem.ID
}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
struct SettingsSearchTargetModifier: ViewModifier {
    let itemID: SettingsSearchItem.ID

    @Environment(\.settingsSearchHighlightedItemID) private var highlightedItemID

    func body(content: Content) -> some View {
        content
            .overlay { SettingsSearchHighlight(isVisible: highlightedItemID == itemID) }
            .id(SettingsSearchTargetIdentifier(itemID: itemID))
    }
}

/// An accent-coloured rounded outline around the target; fades in and out.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
struct SettingsSearchHighlight: View {
    static let cornerRadius: CGFloat = 6
    static let lineWidth: CGFloat = 2
    /// How far the outline stands off the target, so it does not sit on the control's own edge.
    static let outset: CGFloat = 4
    static let fadeDuration: Double = 0.25

    let isVisible: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
            .strokeBorder(Color.accentColor, lineWidth: Self.lineWidth)
            .padding(-Self.outset)
            .opacity(isVisible ? 1 : 0)
            .animation(.easeInOut(duration: Self.fadeDuration), value: isVisible)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
extension EnvironmentValues {
    /// The search item whose target is highlighted right now, set by the reveal container.
    @Entry var settingsSearchHighlightedItemID: SettingsSearchItem.ID? = nil

    /// Times the highlight. Tests put a clock here that returns at once.
    @Entry var settingsSearchHighlightClock: any Clock<Duration> = ContinuousClock()
}

#endif
