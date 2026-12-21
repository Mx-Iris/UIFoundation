#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import Foundation

/// Summarizes frame pacing and main-thread work durations recorded during a scrolling benchmark.
///
/// An interval exceeding `1.5 * nominalFrameDuration` is counted as a hitch: it misses
/// `Int((interval / nominalFrameDuration).rounded()) - 1` frames, and its overrun past one frame
/// contributes to ``hitchTimeRatio`` (milliseconds of hitch per second of elapsed time).
public struct FrameTimingSummary: Equatable, Sendable {
    /// Total frames timed (`frameIntervals.count + 1`, or `0` when empty).
    public let frameCount: Int

    /// Expected duration of a single display refresh.
    public let nominalFrameDuration: TimeInterval

    /// Sum of all recorded frame intervals.
    public let elapsedDuration: TimeInterval

    /// Nearest-rank 50th percentile of recorded work durations, or `0` when empty.
    public let medianWorkDuration: TimeInterval

    /// Nearest-rank 95th percentile of recorded work durations, or `0` when empty.
    public let percentile95WorkDuration: TimeInterval

    /// Longest single recorded work duration, or `0` when empty.
    public let maximumWorkDuration: TimeInterval

    /// Count of work durations exceeding ``nominalFrameDuration``.
    public let framesOverBudget: Int

    /// Total frames missed across all hitch intervals.
    public let missedFrameCount: Int

    /// Milliseconds past frame budget per second of elapsed time.
    public let hitchTimeRatio: Double

    public init(frameIntervals: [TimeInterval], workDurations: [TimeInterval], nominalFrameDuration: TimeInterval) {
        self.nominalFrameDuration = nominalFrameDuration
        frameCount = frameIntervals.isEmpty ? 0 : frameIntervals.count + 1
        elapsedDuration = frameIntervals.reduce(0, +)

        let sortedWorkDurations = workDurations.sorted()
        medianWorkDuration = Self.percentile(0.5, ofSorted: sortedWorkDurations)
        percentile95WorkDuration = Self.percentile(0.95, ofSorted: sortedWorkDurations)
        maximumWorkDuration = sortedWorkDurations.last ?? 0
        framesOverBudget = nominalFrameDuration > 0 ? workDurations.count(where: { $0 > nominalFrameDuration }) : 0

        var missedFrameCount = 0
        var hitchDuration: TimeInterval = 0
        if nominalFrameDuration > 0 {
            for frameInterval in frameIntervals where frameInterval > nominalFrameDuration * 1.5 {
                missedFrameCount += Int((frameInterval / nominalFrameDuration).rounded()) - 1
                hitchDuration += frameInterval - nominalFrameDuration
            }
        }
        self.missedFrameCount = missedFrameCount
        hitchTimeRatio = elapsedDuration > 0 ? hitchDuration * 1000 / elapsedDuration : 0
    }

    private static func percentile(_ fraction: Double, ofSorted sortedValues: [TimeInterval]) -> TimeInterval {
        guard !sortedValues.isEmpty else { return 0 }
        let rank = Int((fraction * Double(sortedValues.count)).rounded(.up))
        return sortedValues[min(max(rank, 1), sortedValues.count) - 1]
    }
}

#endif
