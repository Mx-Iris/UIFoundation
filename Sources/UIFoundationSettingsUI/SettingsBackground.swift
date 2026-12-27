#if Settings && os(macOS)

import AppKit
import SwiftUI

/// The frosted sheet under a glass settings window: what is behind the window, blurred.
///
/// An `NSVisualEffectView` that blends behind the window, and nothing about the window itself —
/// it stays opaque with the background colour it had. Two alternatives were tried and measured on
/// macOS 27.2: an `NSGlassEffectView` the size of a window blurs so little that a wallpaper's
/// pattern shows through the text, and `containerBackground(_:for: .window)` lets nothing through
/// in a window this library creates.
@available(macOS 14.0, *)
struct SettingsBackgroundMaterial: NSViewRepresentable {
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        Self.makeEffectView(material: material)
    }

    func updateNSView(_ effectView: NSVisualEffectView, context: Context) {
        effectView.material = material
    }

    /// Shared with ``SettingsTabViewController``, which hosts the view without SwiftUI.
    ///
    /// `.active` keeps the glass in a window that is not key, as the system's sidebar keeps its
    /// own; following the window would turn the page opaque beside a sidebar that is not.
    @MainActor
    static func makeEffectView(material: NSVisualEffectView.Material) -> NSVisualEffectView {
        let effectView = NSVisualEffectView()
        effectView.material = material
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        return effectView
    }
}

@available(macOS 14.0, *)
extension View {
    /// Puts the glass or the tint of `background` under this view, title bar included. The
    /// standard background adds nothing.
    ///
    /// Only the vertical safe area is ignored: that is where the title bar is. To the sides an
    /// embedded root view can have the host's own sidebar, which neither must run under.
    /// Ignoring it works for a view that touches the title bar and for no other, which is why a
    /// toolbar-style page fills its window on glass — see ``SettingsToolbarPageHeightLayout``.
    ///
    /// The choice is made inside `background`, not around this view: that way the content is the
    /// same view on every background and keeps its state when the background changes.
    func settingsBackground(_ background: SettingsConfiguration.Background) -> some View {
        self.background {
            Group {
                if let material = background.material {
                    SettingsBackgroundMaterial(material: material)
                } else if let tint = background.tint {
                    tint.color
                }
            }
            .ignoresSafeArea(edges: .vertical)
            .accessibilityHidden(true)
        }
    }

    /// Puts the tint's sidebar colour, a little lighter than the page's, under the sidebar column.
    ///
    /// The page's colour under the whole root view would not show there in any case: the system
    /// draws the sidebar's glass over it, and the desktop through that. Taking the list's own
    /// background away leaves the glass, and `containerBackground(_:for: .window)` does not cover it
    /// either (all measured on macOS 27.2). On glass there is nothing to add — the sidebar is glass
    /// already.
    func settingsSidebarBackground(_ background: SettingsConfiguration.Background) -> some View {
        self.background {
            if let tint = background.tint {
                tint.sidebarColor
                    .ignoresSafeArea(edges: .vertical)
                    .accessibilityHidden(true)
            }
        }
    }

    /// Colours the title bar and toolbar of a toolbar-style ``SettingsScene``'s window with the tint
    /// of its background; without it they are a band of the system's colour — grey on macOS 26, a
    /// shade lighter than the tint on macOS 27.
    ///
    /// Not for the sidebar style, whose title bar has two colours; see
    /// ``settingsTitleBarTint(_:)``. Not for an embedded ``SettingsRootView`` either, where this
    /// would colour the host's toolbar. In a ``SettingsWindowController``'s window it has no effect.
    ///
    /// Set on a view behind the content, from where it reaches the window all the same, so that the
    /// content keeps its state when a tint comes or goes.
    func settingsSceneToolbarTint(for configuration: SettingsConfiguration) -> some View {
        self.background {
            if let tint = configuration.background.tint, configuration.style == .toolbar {
                Color.clear
                    .toolbarBackground(tint.color, for: .windowToolbar)
                    .toolbarBackground(.visible, for: .windowToolbar)
                    .accessibilityHidden(true)
            }
        }
    }

    /// The same for the detail column of the sidebar style: a strip of the tint over the content
    /// where the title bar is, which the window makes transparent. The strip hides what scrolls up
    /// there; a transparent title bar alone lets it run through the title.
    ///
    /// Over the detail column only. Above the sidebar the title bar shows the sidebar's own colour,
    /// so the two columns stay apart up to the top edge of the window. `nil` adds nothing.
    func settingsTitleBarTint(_ tint: SettingsTint?) -> some View {
        overlay(alignment: .top) {
            if let tint {
                Color.clear
                    .frame(height: 0)
                    .background(tint.color, ignoresSafeAreaEdges: .top)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    /// Takes the opaque fill off the forms and lists in this view, so the glass or the tint shows
    /// between their cards. The standard background changes nothing around an embedded ``SettingsRootView``
    /// — not even to `.automatic`, which would override a value the host set there.
    ///
    /// **Where this goes decides what it reaches**, all measured on macOS 27.2:
    ///
    /// - Around a `NavigationSplitView`, not inside its detail column: a page a
    ///   `NavigationStack` pushes there takes its environment from outside the split view, and
    ///   turns opaque otherwise.
    /// - On each page of a `TabView`, not around it: in a `Settings` scene the tabs do not get
    ///   the value from outside.
    ///
    /// - Parameter ownsWindow: Whether the content is all there is in the window, a window
    ///   controller's or a scene's. There is no host's value to override then, and the content can
    ///   stay the same view on every background: it keeps its state when the background changes,
    ///   and a toolbar-style window its height (rebuilt, its page made it 24 pt taller for a moment).
    @ViewBuilder
    func settingsPageBackgroundRemoved(
        for background: SettingsConfiguration.Background,
        ownsWindow: Bool
    ) -> some View {
        if ownsWindow {
            scrollContentBackground(background.isStandard ? .automatic : .hidden)
        } else if background.isStandard {
            self
        } else {
            scrollContentBackground(.hidden)
        }
    }

    /// Draws a sidebar row's untinted icon in one neutral colour on glass and on a tint, where the
    /// accent colour can be too close to what is behind it; `nil` leaves the sidebar's own tint,
    /// the accent colour. A symbol with a tint keeps it, and so does a badge its
    /// fill; the glyph on the badge has no colour of its own and turns neutral too.
    ///
    /// For each row: on the `List` it has no effect (measured on macOS 27.2).
    func settingsSidebarIconTint(for background: SettingsConfiguration.Background) -> some View {
        listItemTint(background.isStandard ? nil : .monochrome)
    }
}

@available(macOS 14.0, *)
extension SettingsConfiguration {
    /// Whether a window of this library's has to have a transparent title bar for it to show the
    /// tint.
    ///
    /// Not in the sidebar style on macOS 26: the bar has the page's colour there already, and a
    /// coloured one cuts the top edge off the raised sidebar panel.
    var needsTransparentTitleBar: Bool {
        guard background.tint != nil else { return false }
        if style == .toolbar {
            return true
        }
        if #available(macOS 27.0, *) {
            return true
        }
        return false
    }
}

#endif
