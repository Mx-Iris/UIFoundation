#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import UIFoundationToolbox

/// Renders an Xcode 27-style device SF Symbol glyph: neutral body with a lit two-tone gradient
/// screen for physical devices, and a single-tone hierarchical glyph for simulators.
///
/// The symbol name resolves through `NSWorkspace.shared.box.deviceSymbolName(forModelIdentifier:)`,
/// falling back to `iphone.gen3` for unrecognised iOS models (such as virtual machines).
///
/// Rebuilt on each call rather than cached because `NSColor.blended(withFraction:of:)` resolves
/// dynamic system colors against the current appearance.
public enum DeviceGlyph {
    /// Returns a square, appearance-adaptive device glyph image, or `nil` when neither the model
    /// nor the operating system version resolves to a known device family.
    ///
    /// - Parameters:
    ///   - modelIdentifier: The hardware model identifier or board identifier (for example,
    ///     `"iPhone16,2"`, `"D74AP"`, `"Mac14,14"`).
    ///   - operatingSystemVersion: The operating system version string leading with the platform
    ///     name (for example, `"iOS 26.5.0"`, `"macOS 27.0.0"`).
    ///   - isSimulator: When `true`, renders in a single hierarchical tone with no lit screen.
    public static func image(
        forModelIdentifier modelIdentifier: String,
        operatingSystemVersion: String,
        isSimulator: Bool
    ) -> NSImage? {
        symbolImage(
            forModelIdentifier: modelIdentifier,
            operatingSystemVersion: operatingSystemVersion,
            isSimulator: isSimulator
        ).map(squared)
    }

    /// Returns the raw SF Symbol image at its natural proportions for controls that size symbols
    /// themselves.
    ///
    /// Callers that adjust the symbol size afterwards should layer it with
    /// `symbolConfiguration.applying(_:)` rather than `withSymbolConfiguration(_:)`, which
    /// replaces the palette configuration.
    public static func symbolImage(
        forModelIdentifier modelIdentifier: String,
        operatingSystemVersion: String,
        isSimulator: Bool
    ) -> NSImage? {
        guard let symbolName = NSWorkspace.shared.box.deviceSymbolName(forModelIdentifier: modelIdentifier)
            ?? platformSymbolName(forOperatingSystemVersion: operatingSystemVersion)
        else { return nil }

        return NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(isSimulator ? simulatorConfiguration() : physicalConfiguration())
    }

    /// Maps an unrecognised model on iOS (such as a virtual machine) to the generic iPhone glyph.
    /// Other platforms either resolve through CoreTypes or use the caller's desktop fallback.
    private static func platformSymbolName(forOperatingSystemVersion operatingSystemVersion: String) -> String? {
        String(operatingSystemVersion.prefix { $0 != " " }) == iOSPlatformName ? iOSFallbackSymbolName : nil
    }

    /// Centers the symbol in a square drawing-handler image so square image boxes do not stretch
    /// non-square symbols while preserving dynamic appearance resolution for `labelColor`.
    private static func squared(_ symbolImage: NSImage) -> NSImage {
        let side = max(symbolImage.size.width, symbolImage.size.height)
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { bounds in
            let scale = min(bounds.width / symbolImage.size.width, bounds.height / symbolImage.size.height)
            let fittedSize = NSSize(width: symbolImage.size.width * scale, height: symbolImage.size.height * scale)
            symbolImage.draw(
                in: NSRect(
                    x: bounds.midX - fittedSize.width / 2,
                    y: bounds.midY - fittedSize.height / 2,
                    width: fittedSize.width,
                    height: fittedSize.height
                )
            )
            return true
        }
    }

    /// Three-color palette matching Xcode 27's `RunDestinationIconProvider`: neutral `labelColor`
    /// body plus two screen tones (`systemCyan` and `systemBlue`, each blended 13% toward white).
    private static func physicalConfiguration() -> NSImage.SymbolConfiguration {
        let screenColors = [NSColor.systemCyan, NSColor.systemBlue].map {
            $0.blended(withFraction: screenWhiteFraction, of: .white) ?? $0
        }
        return gradientApplied(to: NSImage.SymbolConfiguration(paletteColors: [.labelColor] + screenColors))
    }

    /// Single-tone hierarchical configuration matching Xcode 27's simulator destination glyphs.
    private static func simulatorConfiguration() -> NSImage.SymbolConfiguration {
        gradientApplied(to: NSImage.SymbolConfiguration(hierarchicalColor: .labelColor))
    }

    private static func gradientApplied(to configuration: NSImage.SymbolConfiguration) -> NSImage.SymbolConfiguration {
        guard #available(macOS 26.0, *) else { return configuration }
        return configuration.applying(NSImage.SymbolConfiguration(colorRenderingMode: .gradient))
    }

    private static let screenWhiteFraction: CGFloat = 0.13
    private static let iOSPlatformName = "iOS"
    private static let iOSFallbackSymbolName = "iphone.gen3"
}

#endif
