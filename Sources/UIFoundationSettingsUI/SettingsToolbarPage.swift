#if Settings && os(macOS)

import AppKit
import SwiftUI

/// Reports its page's ideal height, capped, whatever size it is offered.
///
/// This is what makes a toolbar-style settings window take each page's height. A grouped
/// `Form` is flexible: offered more height it takes it, so neither a native `Settings` scene
/// nor an `NSHostingController` sizing its window would ever shrink to it (measured: a scene
/// window stayed 450 pt tall for a 231 pt and a 527 pt page alike). Answering every proposal
/// with the same height makes that height the content's minimum, ideal and maximum at once.
///
/// The cap keeps a long page from pushing the window off the screen. Past it the page is
/// placed at the capped height and scrolls, which a `Form` does on its own.
///
/// `slack` is the one exception to answering every proposal alike: a proposal at most that much
/// taller than the page is taken as it is. A window is a whole number of points tall and a page
/// need not be, and a `Settings` scene's window now and then stays 8 pt taller than its page
/// (measured on macOS 27.2). Either way the page was centred in what was left and no longer
/// touched the title bar — unnoticeable on an opaque window, but on glass the title bar turned
/// opaque. Finding a window's size is not affected: it is asked for with no height, none at all
/// and an endless one.
@available(macOS 14.0, *)
struct SettingsToolbarPageHeightLayout: Layout {
    let maximumHeight: CGFloat
    var slack: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let page = subviews.first else { return .zero }
        let idealSize = page.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let pageHeight = min(idealSize.height, maximumHeight)
        if let proposedHeight = proposal.height, proposedHeight > pageHeight, proposedHeight <= pageHeight + slack {
            return CGSize(width: idealSize.width, height: proposedHeight)
        }
        return CGSize(width: idealSize.width, height: pageHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// One page of a toolbar-style settings window, sized by the rules both toolbar
/// implementations share: the sidebar style's detail-column width, the page's own height up to
/// what the screen allows, and `EnvironmentValues.settingsStyle` set to
/// ``SettingsConfiguration/Style/toolbar``. On a glass background the page also loses its own
/// opaque fill, here rather than around the tabs: a `TabView` does not pass that on.
@available(macOS 14.0, *)
struct SettingsToolbarPage: View {
    /// Room left on the screen for the title bar and the toolbar above the page, which together
    /// measured 80 pt on macOS 27.2.
    static let windowChromeAllowance: CGFloat = 100

    /// The room a page on glass takes up beyond its own height: more than a window was ever seen
    /// to leave, and less than anyone would take for a page that should have stayed shorter.
    static let glassSlack: CGFloat = 16

    /// The cap used when there is no screen to measure.
    static let fallbackMaximumHeight: CGFloat = 600

    let page: SettingsPage
    let width: CGFloat
    let maximumHeight: CGFloat
    var background: SettingsConfiguration.Background = .standard

    var body: some View {
        SettingsToolbarPageHeightLayout(
            maximumHeight: maximumHeight,
            slack: background.material == nil ? 0 : Self.glassSlack
        ) {
            page.content
        }
        .frame(width: width)
        .environment(\.settingsStyle, .toolbar)
        .settingsPageBackgroundRemoved(for: background)
    }

    /// The tallest a page may make the window on `screen`, or on the main screen when `nil`.
    @MainActor
    static func maximumHeight(on screen: NSScreen?) -> CGFloat {
        guard let screen = screen ?? NSScreen.main else { return fallbackMaximumHeight }
        return screen.visibleFrame.height - windowChromeAllowance
    }
}

#endif
