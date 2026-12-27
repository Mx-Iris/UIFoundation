#if Settings && os(macOS)

import AppKit
import Observation
import SwiftUI

/// The content of a toolbar-style ``SettingsWindowController``: one tab per page, shown as the
/// window toolbar's selectable items.
///
/// `NSTabViewController` in its `.toolbar` style does most of the work, all of it measured on
/// macOS 27.2: it installs the toolbar, highlights the selected item, and resizes the window to
/// the selected child's `preferredContentSize` with the top edge held. The resizing needs each
/// page's hosting controller to publish its preferred content size, and a page to report a
/// definite height — ``SettingsToolbarPage``.
///
/// What this subclass adds is the pages, their monochrome icons, the window title, and keeping the
/// selection in step with ``SettingsNavigator``, which stays the single source of truth for the
/// page on screen. The title is set here because only `NSWindow(contentViewController:)` binds a
/// window's title to its content view controller; assigning `contentViewController` afterwards,
/// as a window controller does, leaves the title alone (measured: it stayed "Settings").
@available(macOS 14.0, *)
final class SettingsTabViewController: NSTabViewController {
    private let pages: [SettingsPage]
    private let navigator: SettingsNavigator

    private let pageWidth: CGFloat
    /// The sheet of glass below the tab view, on a glass background.
    private var backgroundEffectView: NSVisualEffectView?

    /// Set by the window controller, which has changed the window to match by then.
    var background: SettingsConfiguration.Background {
        didSet {
            guard isViewLoaded, background != oldValue else { return }
            updateBackgroundEffectView()
            for tabViewItem in tabViewItems {
                let hostingController = tabViewItem.viewController as? NSHostingController<SettingsToolbarPage>
                hostingController?.rootView.background = background
            }
        }
    }

    /// True while `viewDidLoad` adds the tab items. `NSTabView` selects the first item it is
    /// given and reports that through `tabView(_:didSelect:)`; passed on, it would record a
    /// visit to the first page even when the window opens on another one. Set and cleared within
    /// one synchronous call, so no later callback can see it — unlike a flag that waits for
    /// SwiftUI to write a selection back, which ``SettingsNavigator`` deliberately avoids.
    ///
    /// The items are added in `viewDidLoad`, not earlier, for the same reason: added before the
    /// view loads, they are handed to the tab view while it loads, which selects the first one
    /// again outside any such guard (measured: a window opened on "updates" recorded
    /// `["updates", "general", "updates"]`).
    private var isBuildingTabs = false

    init(pages: [SettingsPage], navigator: SettingsNavigator, configuration: SettingsConfiguration) {
        self.pages = pages
        self.navigator = navigator
        self.pageWidth = configuration.pageWidth
        self.background = configuration.background
        super.init(nibName: nil, bundle: nil)

        // Before anything loads the view: the style decides what view it builds.
        tabStyle = .toolbar

        // The same seeding `SettingsRootView` does when its page list arrives.
        let pageIdentifiers = pages.map(\.id)
        navigator.pruneHistory(keeping: Set(pageIdentifiers))
        if navigator.currentPageID == nil, let firstPageIdentifier = pageIdentifiers.first {
            navigator.navigate(to: firstPageIdentifier)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        updateBackgroundEffectView()

        let maximumHeight = SettingsToolbarPage.maximumHeight(on: nil)
        isBuildingTabs = true
        for page in pages {
            let hostingController = NSHostingController(
                rootView: SettingsToolbarPage(
                    page: page,
                    width: pageWidth,
                    maximumHeight: maximumHeight,
                    background: background,
                    ownsWindow: true
                )
            )
            hostingController.sizingOptions = [.preferredContentSize]
            hostingController.title = page.title

            let tabViewItem = NSTabViewItem(viewController: hostingController)
            // Becomes the toolbar item's identifier too, so the toolbar names its items by page.
            tabViewItem.identifier = page.id
            tabViewItem.label = page.title
            // A template image: the system draws it in the toolbar's colour and follows the
            // appearance, so it never has to be drawn again.
            tabViewItem.image = SettingsToolbarIcon.image(for: page.icon, title: page.title)
            addTabViewItem(tabViewItem)
        }
        applyNavigatorSelection()
        isBuildingTabs = false

        observeNavigator()
    }

    /// One sheet of glass below the tab view, not one per page: it stays where it is while the
    /// pages change over it. It reaches under the toolbar because the window's content does —
    /// see `SettingsWindowController.styleMask(for:)`. A tint needs no view here: it is the window's
    /// own background colour.
    private func updateBackgroundEffectView() {
        guard let material = background.material else {
            backgroundEffectView?.removeFromSuperview()
            backgroundEffectView = nil
            return
        }
        if let backgroundEffectView {
            backgroundEffectView.material = material
            return
        }
        let effectView = SettingsBackgroundMaterial.makeEffectView(material: material)
        effectView.frame = view.bounds
        effectView.autoresizingMask = [.width, .height]
        view.addSubview(effectView, positioned: .below, relativeTo: nil)
        backgroundEffectView = effectView
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        applySelectedPageTitle()
        // The tabs are the toolbar; there is nothing for the user to rearrange or restyle.
        guard let toolbar = view.window?.toolbar else { return }
        toolbar.allowsUserCustomization = false
        if #available(macOS 15.0, *) {
            toolbar.allowsDisplayModeCustomization = false
        }
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        applySelectedPageTitle()
        guard !isBuildingTabs, let pageIdentifier = tabViewItem?.identifier as? SettingsPage.ID else { return }
        // A no-op when the navigator already shows this page, which is how a selection the
        // navigator itself made comes back without recording anything.
        navigator.navigate(to: pageIdentifier)
    }

    // MARK: - Navigator

    private func observeNavigator() {
        withObservationTracking {
            _ = navigator.currentPageID
        } onChange: { [weak self] in
            // `onChange` runs as the value is about to change; read it once it has.
            Task { @MainActor [weak self] in
                guard let self else { return }
                applyNavigatorSelection()
                observeNavigator()
            }
        }
    }

    private func applyNavigatorSelection() {
        guard let currentPageIdentifier = navigator.currentPageID,
              let index = tabViewItems.firstIndex(where: { ($0.identifier as? SettingsPage.ID) == currentPageIdentifier }),
              index != selectedTabViewItemIndex
        else { return }
        selectedTabViewItemIndex = index
    }

    /// The window shows the selected page's title, as a preference window does.
    private func applySelectedPageTitle() {
        guard let window = view.window, tabViewItems.indices.contains(selectedTabViewItemIndex) else { return }
        window.title = tabViewItems[selectedTabViewItemIndex].label
    }
}

#endif
