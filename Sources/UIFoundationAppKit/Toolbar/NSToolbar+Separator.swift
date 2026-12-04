#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import UIFoundationToolbox

extension FrameworkToolbox where Base: NSToolbar {
    /// A vertical line separator that can be inserted between toolbar items.
    ///
    /// - Parameter identifier: The separator's identifier. Pass one to keep a
    ///   customizable toolbar autosaving; `nil` generates one, distinct for
    ///   every separator.
    public static func separator(_ identifier: NSToolbarItem.Identifier? = nil) -> ToolbarItem {
        let margin: CGFloat = 4
        let lineWidth: CGFloat = 1
        let height: CGFloat = 16
        let containerWidth = margin * 2 + lineWidth

        let container = NSView(frame: NSRect(x: 0, y: 0, width: containerWidth, height: height))
        let line = NSBox(frame: NSRect(x: margin, y: 0, width: lineWidth, height: height))
        line.boxType = .separator
        line.fillColor = .separatorColor
        container.addSubview(line)

        // Every separator needs an identifier of its own: a shared one appears
        // twice in the toolbar's item list, and both lookups find the first
        // separator, so one NSToolbarItem would be inserted twice.
        return NSToolbar.View(identifier, view: container)
    }
}

#endif
