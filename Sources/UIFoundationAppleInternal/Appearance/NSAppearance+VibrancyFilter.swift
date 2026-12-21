#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import FrameworkToolbox

extension FrameworkToolbox where Base: NSAppearance {
    /// The private Core Animation compositing filter name (`"plusL"` in dark appearance, `"plusD"`
    /// in light appearance) that blends vibrant system colours with content behind a layer.
    public var vibrancyCompositingFilter: String {
        base.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? "plusL" : "plusD"
    }
}

#endif
