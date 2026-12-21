#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// A ``PushButton`` subclass that replaces its title and image with a centered small spinning
/// `NSProgressIndicator` while ``isLoading`` is `true`.
///
/// While loading, `isEnabled` is set to `false` so AppKit suppresses clicks without requiring the
/// caller to gate the action separately.
open class LoadingButton: PushButton {
    private struct SavedContent {
        let attributedTitle: NSAttributedString
        let attributedAlternateTitle: NSAttributedString
        let image: NSImage?
        let alternateImage: NSImage?
        let isEnabled: Bool

        static let empty = SavedContent(
            attributedTitle: NSAttributedString(),
            attributedAlternateTitle: NSAttributedString(),
            image: nil,
            alternateImage: nil,
            isEnabled: true
        )
    }

    private let spinner = NSProgressIndicator()

    private var savedContent: SavedContent = .empty

    /// Whether the button is currently showing its loading spinner instead of its content.
    public var isLoading: Bool = false {
        didSet {
            guard isLoading != oldValue else { return }
            applyLoadingState(isLoading)
        }
    }

    open override func setup() {
        super.setup()

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true

        addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    private func captureCurrentContent() -> SavedContent {
        SavedContent(
            attributedTitle: attributedTitle,
            attributedAlternateTitle: attributedAlternateTitle,
            image: image,
            alternateImage: alternateImage,
            isEnabled: isEnabled
        )
    }

    private func applyContent(_ content: SavedContent) {
        attributedTitle = content.attributedTitle
        attributedAlternateTitle = content.attributedAlternateTitle
        image = content.image
        alternateImage = content.alternateImage
    }

    private func applyLoadingState(_ isLoading: Bool) {
        if isLoading {
            savedContent = captureCurrentContent()
            applyContent(.empty)
            isEnabled = false
            spinner.isHidden = false
            spinner.startAnimation(nil)
        } else {
            applyContent(savedContent)
            isEnabled = savedContent.isEnabled
            spinner.stopAnimation(nil)
            spinner.isHidden = true
        }
    }
}

#endif
