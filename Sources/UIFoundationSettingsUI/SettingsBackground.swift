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
    /// Puts the glass of `background` under this view, title bar included. The standard
    /// background adds nothing.
    ///
    /// Only the vertical safe area is ignored: that is where the title bar is. To the sides an
    /// embedded root view can have the host's own sidebar, which the glass must not run under.
    /// Ignoring it works for a view that touches the title bar and for no other, which is why a
    /// toolbar-style page fills its window on glass — see ``SettingsToolbarPageHeightLayout``.
    @ViewBuilder
    func settingsBackground(_ background: SettingsConfiguration.Background) -> some View {
        if let material = background.material {
            self.background {
                SettingsBackgroundMaterial(material: material)
                    .ignoresSafeArea(edges: .vertical)
                    .accessibilityHidden(true)
            }
        } else {
            self
        }
    }

    /// Takes the opaque fill off the forms and lists in this view, so the glass shows between
    /// their cards. The standard background changes nothing — not even to `.automatic`, which
    /// would override a value the host set around an embedded ``SettingsRootView``.
    ///
    /// **Where this goes decides what it reaches**, all measured on macOS 27.2:
    ///
    /// - Around a `NavigationSplitView`, not inside its detail column: a page a
    ///   `NavigationStack` pushes there takes its environment from outside the split view, and
    ///   turns opaque otherwise.
    /// - On each page of a `TabView`, not around it: in a `Settings` scene the tabs do not get
    ///   the value from outside.
    @ViewBuilder
    func settingsPageBackgroundRemoved(for background: SettingsConfiguration.Background) -> some View {
        if background.material == nil {
            self
        } else {
            scrollContentBackground(.hidden)
        }
    }

    /// Draws a sidebar row's untinted icon in one neutral colour on glass; `nil` leaves the
    /// sidebar's own tint, the accent colour. A symbol with a tint keeps it, and so does a badge its
    /// fill; the glyph on the badge has no colour of its own and turns neutral too.
    ///
    /// For each row: on the `List` it has no effect (measured on macOS 27.2).
    func settingsSidebarIconTint(for background: SettingsConfiguration.Background) -> some View {
        listItemTint(background.material == nil ? nil : .monochrome)
    }
}

#endif
