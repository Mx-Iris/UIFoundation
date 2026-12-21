import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Computes heights for views stacked vertically within a shared container height.
///
/// Every view receives at least its ``Demand/minimum`` and at most its ``Demand/preferred`` height,
/// and all views that cannot reach their preferred height end up at the same water-filling level.
/// Views whose preferred height fits take exactly that, and the remaining height is split evenly
/// among the rest. When even the minimums exceed the available height, every view receives its
/// minimum and the stack overflows for an enclosing scroll view to handle.
public enum StackedHeightSharing {
    /// The vertical space requested by a single view in the stack.
    public struct Demand: Equatable, Sendable {
        /// The smallest acceptable height for the view (fixed chrome plus minimum visible rows).
        public var minimum: CGFloat

        /// The full height the view wants. Values below ``minimum`` are treated as ``minimum``.
        public var preferred: CGFloat

        public init(minimum: CGFloat, preferred: CGFloat) {
            self.minimum = minimum
            self.preferred = preferred
        }
    }

    /// The minimum height required to stack `demands` with `spacing` between adjacent items.
    public static func minimumHeight(of demands: [Demand], spacing: CGFloat) -> CGFloat {
        demands.reduce(0) { $0 + $1.minimum } + totalSpacing(between: demands.count, spacing: spacing)
    }

    /// The height assigned to each entry in `demands` when stacked `spacing` apart within `height`.
    ///
    /// Heights are not rounded to whole points.
    public static func heights(for demands: [Demand], spacing: CGFloat, in height: CGFloat) -> [CGFloat] {
        let normalizedDemands = demands.map { Demand(minimum: $0.minimum, preferred: max($0.preferred, $0.minimum)) }
        let availableHeight = height - totalSpacing(between: normalizedDemands.count, spacing: spacing)

        func clampedHeight(of demand: Demand, atLevel level: CGFloat) -> CGFloat {
            min(max(level, demand.minimum), demand.preferred)
        }

        func totalHeight(atLevel level: CGFloat) -> CGFloat {
            normalizedDemands.reduce(0) { $0 + clampedHeight(of: $1, atLevel: level) }
        }

        // Total height increases piecewise-linearly between the demand endpoints.
        let breakpoints = Set(normalizedDemands.flatMap { [$0.minimum, $0.preferred] }).sorted()
        guard let lowestBreakpoint = breakpoints.first, let highestBreakpoint = breakpoints.last else { return [] }
        if totalHeight(atLevel: highestBreakpoint) <= availableHeight {
            return normalizedDemands.map(\.preferred)
        }
        if totalHeight(atLevel: lowestBreakpoint) >= availableHeight {
            return normalizedDemands.map(\.minimum)
        }
        var level = lowestBreakpoint
        for (lowerBreakpoint, upperBreakpoint) in zip(breakpoints, breakpoints.dropFirst()) {
            let lowerTotal = totalHeight(atLevel: lowerBreakpoint)
            let upperTotal = totalHeight(atLevel: upperBreakpoint)
            guard upperTotal >= availableHeight else { continue }
            // Multiply before dividing so whole-point inputs with a whole-point answer remain exact.
            level = lowerBreakpoint + (availableHeight - lowerTotal) * (upperBreakpoint - lowerBreakpoint) / (upperTotal - lowerTotal)
            break
        }
        return normalizedDemands.map { clampedHeight(of: $0, atLevel: level) }
    }

    private static func totalSpacing(between viewCount: Int, spacing: CGFloat) -> CGFloat {
        spacing * CGFloat(max(viewCount - 1, 0))
    }
}
