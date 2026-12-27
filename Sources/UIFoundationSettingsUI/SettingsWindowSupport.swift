#if Settings && os(macOS)

import AppKit
import SwiftUI

@available(macOS 14.0, *)
extension View {
    /// Makes a `NavigationSplitView` behave like a settings pane: its sidebar
    /// cannot be collapsed.
    ///
    /// The toolbar toggle that would collapse it is removed separately, in
    /// ``SettingsRootView``, through SwiftUI's own `toolbar(removing:)` — see
    /// the comment there for why it cannot be done from here.
    ///
    /// Scoped to *this* split view. A host that embeds the settings UI inside
    /// its own split view keeps its own sidebar collapsible — see
    /// ``NSView/settingsSplitViewControllers()``.
    func settingsWindowChrome() -> some View {
        background(
            SettingsChromeConfigurator()
                .accessibilityHidden(true),
        )
    }

    /// The sidebar style's fixed content width and minimum height.
    ///
    /// The toolbar style gets neither: there each page sets its own width and height through
    /// ``SettingsToolbarPage``, and a frame outside would override them.
    @ViewBuilder
    func settingsContentFrame(_ configuration: SettingsConfiguration) -> some View {
        switch configuration.style.kind {
        case .sidebar:
            frame(minWidth: configuration.contentWidth, maxWidth: configuration.contentWidth)
                .frame(minHeight: configuration.minimumContentHeight)
        case .toolbar:
            self
        }
    }

    /// Puts the native `Settings` scene's window in the toolbar style its
    /// settings style calls for.
    ///
    /// The sidebar style asks for `.unified`, which keeps the scene on the same
    /// inline title-and-toolbar row as ``SettingsWindowController``:
    /// `SwiftUI.Settings` applies AppKit's `.preference` toolbar style after
    /// evaluating `Scene.windowToolbarStyle(_:)`, so the backing window is
    /// reconciled after attachment for the `.unified` request to stick. The
    /// toolbar style asks for `.preference`, the classic settings toolbar;
    /// setting it here rather than trusting SwiftUI's own choice keeps the
    /// result the same on every system version.
    ///
    /// This modifier is intentionally used only by ``SettingsScene``; an
    /// independently embedded ``SettingsRootView`` must not restyle its host.
    ///
    /// - Parameter hasTransparentTitleBar: For a tinted window; see
    ///   ``SwiftUI/View/settingsTitleBarTint(_:)``.
    func settingsSceneWindowChrome(toolbarStyle: NSWindow.ToolbarStyle, hasTransparentTitleBar: Bool) -> some View {
        background(
            SettingsSceneChromeConfigurator(
                toolbarStyle: toolbarStyle,
                hasTransparentTitleBar: hasTransparentTitleBar
            )
            .accessibilityHidden(true),
        )
    }
}

@available(macOS 14.0, *)
private struct SettingsSceneChromeConfigurator: NSViewRepresentable {
    let toolbarStyle: NSWindow.ToolbarStyle
    let hasTransparentTitleBar: Bool

    func makeNSView(context: Context) -> NSView {
        ConfiguratorView(toolbarStyle: toolbarStyle, hasTransparentTitleBar: hasTransparentTitleBar)
    }

    func updateNSView(_ nativeView: NSView, context: Context) {
        guard let configuratorView = nativeView as? ConfiguratorView else { return }
        configuratorView.hasTransparentTitleBar = hasTransparentTitleBar
        configuratorView.scheduleConfiguration()
    }

    private final class ConfiguratorView: NSView {
        private let toolbarStyle: NSWindow.ToolbarStyle
        var hasTransparentTitleBar: Bool
        /// So that a title bar this view never touched is left alone.
        private var madeTitleBarTransparent = false

        init(toolbarStyle: NSWindow.ToolbarStyle, hasTransparentTitleBar: Bool) {
            self.toolbarStyle = toolbarStyle
            self.hasTransparentTitleBar = hasTransparentTitleBar
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleConfiguration()
        }

        func scheduleConfiguration() {
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                window?.toolbarStyle = toolbarStyle
                if hasTransparentTitleBar != madeTitleBarTransparent {
                    window?.titlebarAppearsTransparent = hasTransparentTitleBar
                    madeTitleBarTransparent = hasTransparentTitleBar
                }
            }
        }
    }
}

/// Applies the settings-pane chrome from inside the view hierarchy, retrying a
/// few turns while there is nothing to configure yet.
///
/// A hand-rolled stand-in for reaching AppKit through an introspection package.
@available(macOS 14.0, *)
private struct SettingsChromeConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        ConfiguratorView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? ConfiguratorView)?.scheduleConfiguration()
    }

    private final class ConfiguratorView: NSView {
        /// Measured: SwiftUI's `NSSplitView` already exists by the time this
        /// view reaches the window, and the first main-queue turn after that
        /// finds it. The retries cover the delegate not being wired yet, and
        /// cost nothing when the first attempt succeeds.
        private static let maximumAttempts = 8

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleConfiguration()
        }

        func scheduleConfiguration(remainingAttempts: Int = maximumAttempts) {
            guard window != nil, remainingAttempts > 0 else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                guard self.applyChrome() else {
                    self.scheduleConfiguration(remainingAttempts: remainingAttempts - 1)
                    return
                }
            }
        }

        /// - Returns: Whether a split view controller was found to configure.
        private func applyChrome() -> Bool {
            let controllers = settingsSplitViewControllers()
            guard !controllers.isEmpty else { return false }

            for controller in controllers {
                for splitViewItem in controller.splitViewItems {
                    splitViewItem.canCollapse = false
                }
            }
            return true
        }
    }
}

@available(macOS 14.0, *)
extension NSView {
    /// The split view controllers belonging to the SwiftUI content this view is
    /// part of — and **only** those.
    ///
    /// Getting the scope right matters more than it looks. Two facts about
    /// where SwiftUI puts a `.background()` view, both measured:
    ///
    /// - It is **not** inside the `NavigationSplitView`'s own `NSSplitView`.
    ///   Its ancestor chain runs `AppKitPlatformViewHost` → `NSHostingView` →
    ///   whatever the host wrapped the hosting view in. So walking *up* to the
    ///   nearest `NSSplitView` finds the **host's** split view, never ours.
    /// - Searching the whole window downward finds both: ours *and* the host's.
    ///   Configuring everything it finds would lock the host's sidebar open —
    ///   which is exactly what happens when the settings UI is embedded in an
    ///   app that has a sidebar of its own.
    ///
    /// So: walk outward one ancestor at a time and search each one's subtree,
    /// stopping at the first level that yields a split view — while excluding
    /// any split view that is an ancestor of this view, since containing *us*
    /// is what makes a split view the host's rather than ours.
    fileprivate func settingsSplitViewControllers() -> [NSSplitViewController] {
        var ancestorChain: [NSView] = []
        var ancestorSplitViewIdentifiers: Set<ObjectIdentifier> = []

        var ancestor = superview
        while let currentAncestor = ancestor {
            ancestorChain.append(currentAncestor)
            if currentAncestor is NSSplitView {
                ancestorSplitViewIdentifiers.insert(ObjectIdentifier(currentAncestor))
            }
            ancestor = currentAncestor.superview
        }

        for container in ancestorChain {
            var found: [NSSplitViewController] = []

            func search(_ view: NSView) {
                if let splitView = view as? NSSplitView,
                   !ancestorSplitViewIdentifiers.contains(ObjectIdentifier(splitView)),
                   let controller = splitView.delegate as? NSSplitViewController,
                   !found.contains(where: { $0 === controller }) {
                    found.append(controller)
                }
                view.subviews.forEach(search)
            }
            search(container)

            if !found.isEmpty {
                return found
            }
        }

        return []
    }
}

#endif
