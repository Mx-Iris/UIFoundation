#if canImport(AppKit) && !targetEnvironment(macCatalyst) && AppKitPlus && canImport(AppKitPlus)

import AppKit
import AppKitPlus

/// A generic `NSFilterControlBarItem` whose pull-down menu lists every case of `Choice` with
/// single-choice toggle semantics: choosing a case activates it, and choosing the active case
/// clears the selection back to `nil`.
///
/// Displays `image` while ``selectedChoice`` is `nil` and `alternateImage` while a choice is
/// active.
public final class ChoiceFilterControlBarItem<Choice: CaseIterable & CustomStringConvertible & Equatable>: NSFilterControlBarItem {
    /// The active choice, or `nil` when unfiltered. Setting this property updates menu checkmarks
    /// and the item image without invoking ``selectionChanged``.
    public var selectedChoice: Choice? {
        didSet {
            updateSelectionAppearance()
        }
    }

    /// Invoked with the updated ``selectedChoice`` when the user selects an item from the menu.
    public var selectionChanged: ((Choice?) -> Void)?

    private let unselectedImage: NSImage?

    private let selectedImage: NSImage?

    public init(image: NSImage?, alternateImage: NSImage?) {
        self.unselectedImage = image
        self.selectedImage = alternateImage
        super.init(image: image, menu: NSMenu())
        // Item 0 is reserved as the pull-down button's hidden face; listed choices start at item 1.
        menu?.addItem(NSMenuItem(title: "", action: nil, keyEquivalent: ""))
        for (index, choice) in Choice.allCases.enumerated() {
            let menuItem = NSMenuItem(title: choice.description, action: #selector(menuItemChosen(_:)), keyEquivalent: "")
            menuItem.target = self
            menuItem.tag = index
            menu?.addItem(menuItem)
        }
        updateSelectionAppearance()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func menuItemChosen(_ sender: NSMenuItem) {
        let allChoices = Array(Choice.allCases)
        guard allChoices.indices.contains(sender.tag) else { return }
        let choice = allChoices[sender.tag]
        selectedChoice = selectedChoice == choice ? nil : choice
        selectionChanged?(selectedChoice)
    }

    private func updateSelectionAppearance() {
        for (menuItem, choice) in zip(menu?.items.dropFirst() ?? [], Choice.allCases) {
            menuItem.state = choice == selectedChoice ? .on : .off
        }
        image = selectedChoice == nil ? unselectedImage : selectedImage
    }
}

#endif
