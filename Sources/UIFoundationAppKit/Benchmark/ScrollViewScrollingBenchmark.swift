#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import QuartzCore

/// Drives an `NSScrollView` on its display's `CADisplayLink` and measures frame intervals and
/// main-thread busy durations across each frame.
///
/// Assumes a flipped document view (such as `NSTableView` or `NSOutlineView`).
@MainActor
public final class ScrollViewScrollingBenchmark: NSObject {
    public enum Motion: Equatable, Sendable {
        /// Scrolls back and forth across the full scrollable range at constant speed, calling
        /// `displayIfNeeded()` synchronously on each frame to isolate scroll work duration.
        case steady(pointsPerSecond: Double, startFraction: Double)

        /// Delivers synthetic line-based scroll-wheel events to `scrollWheel(with:)`, reversing
        /// direction when ten consecutive notches stop moving the list.
        case wheelTicks(linesPerTick: Int, framesBetweenTicks: Int)

        /// Records frame pacing without driving scroll motion itself.
        case none
    }

    public struct Pass: Equatable, Sendable {
        public var name: String
        public var motion: Motion
        public var duration: TimeInterval

        public init(name: String, motion: Motion, duration: TimeInterval) {
            self.name = name
            self.motion = motion
            self.duration = duration
        }
    }

    public struct PassResult: Equatable, Sendable {
        public let pass: Pass

        /// Frame summary using steady-scroll work durations (empty work durations for other
        /// motions).
        public let summary: FrameTimingSummary

        /// Frame summary using total main-thread awake duration between display-link callbacks.
        public let mainThreadSummary: FrameTimingSummary

        /// Cumulative absolute vertical scroll distance over the pass.
        public let scrolledDistance: CGFloat
    }

    private struct RunningPass {
        let identifier: Int
        let pass: Pass
        let continuation: CheckedContinuation<PassResult, Never>
        var displayLink: CADisplayLink?
        var startTargetTimestamp: CFTimeInterval?
        var previousTimestamp: CFTimeInterval?
        var frameIntervals: [TimeInterval] = []
        var workDurations: [TimeInterval] = []
        var mainThreadBusyDurations: [TimeInterval] = []
        var nominalFrameDuration: TimeInterval = 0
        var previousOriginY: CGFloat
        var scrolledDistance: CGFloat = 0
        var framesUntilNextWheelTick = 0
        var wheelTicksSinceDirectionCheck = 0
        var wheelDirection = -1
        var originYAtWheelDirectionCheck: CGFloat?
    }

    private static let stuckWheelDistance: CGFloat = 50
    private static let wheelTicksPerDirectionCheck = 10

    private let scrollView: NSScrollView
    private var runningPass: RunningPass?
    private var lastRunIdentifier = 0
    private var mainThreadObserver: CFRunLoopObserver?
    private var mainThreadBusySince: CFTimeInterval?
    private var mainThreadBusyDurationSinceLastFrame: CFTimeInterval = 0

    public init(scrollView: NSScrollView) {
        self.scrollView = scrollView
        super.init()
    }

    /// Runs a single benchmark pass until `pass.duration` elapses or the scroll view leaves its
    /// window. Only one pass may run at a time.
    public func run(_ pass: Pass) async -> PassResult {
        await withCheckedContinuation { (continuation: CheckedContinuation<PassResult, Never>) in
            MainActor.assumeIsolated {
                begin(pass, continuation: continuation)
            }
        }
    }

    private func begin(_ pass: Pass, continuation: CheckedContinuation<PassResult, Never>) {
        precondition(runningPass == nil, "A ScrollViewScrollingBenchmark runs one pass at a time.")
        lastRunIdentifier += 1
        let runIdentifier = lastRunIdentifier
        let clipView = scrollView.contentView

        if case .steady(_, let startFraction) = pass.motion, let range = scrollableRange() {
            scroll(clipView, toOriginY: Self.originY(travelled: (range.upperBound - range.lowerBound) * startFraction, in: range))
        }

        runningPass = RunningPass(
            identifier: runIdentifier,
            pass: pass,
            continuation: continuation,
            previousOriginY: clipView.bounds.origin.y
        )
        startObservingMainThread()

        let displayLink = scrollView.displayLink(target: self, selector: #selector(step(_:)))
        if let maximumFramesPerSecond = scrollView.window?.screen?.maximumFramesPerSecond {
            let framesPerSecond = Float(maximumFramesPerSecond)
            displayLink.preferredFrameRateRange = CAFrameRateRange(
                minimum: framesPerSecond,
                maximum: framesPerSecond,
                preferred: framesPerSecond
            )
        }
        displayLink.add(to: .main, forMode: .common)
        runningPass?.displayLink = displayLink

        // Display links stop firing once the view leaves the screen; ensure the continuation still
        // resumes.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(pass.duration + 3))
            guard let self, runningPass?.identifier == runIdentifier else { return }
            finish()
        }
    }

    @objc private func step(_ displayLink: CADisplayLink) {
        guard var runningPass else {
            displayLink.invalidate()
            return
        }
        guard scrollView.window != nil else {
            finish()
            return
        }

        let frameDuration = displayLink.targetTimestamp - displayLink.timestamp
        if frameDuration > 0 {
            runningPass.nominalFrameDuration = frameDuration
        }
        let mainThreadBusyDuration = takeMainThreadBusyDuration()
        if let previousTimestamp = runningPass.previousTimestamp {
            runningPass.frameIntervals.append(displayLink.timestamp - previousTimestamp)
            runningPass.mainThreadBusyDurations.append(mainThreadBusyDuration)
        }
        runningPass.previousTimestamp = displayLink.timestamp

        guard let startTargetTimestamp = runningPass.startTargetTimestamp else {
            runningPass.startTargetTimestamp = displayLink.targetTimestamp
            self.runningPass = runningPass
            return
        }

        let elapsedDuration = displayLink.targetTimestamp - startTargetTimestamp
        guard elapsedDuration < runningPass.pass.duration else {
            self.runningPass = runningPass
            finish()
            return
        }

        let clipView = scrollView.contentView
        switch runningPass.pass.motion {
        case .steady(let pointsPerSecond, let startFraction):
            if let range = scrollableRange() {
                let travelledDistance = (range.upperBound - range.lowerBound) * startFraction + pointsPerSecond * elapsedDuration
                let workStart = CACurrentMediaTime()
                scroll(clipView, toOriginY: Self.originY(travelled: travelledDistance, in: range))
                runningPass.workDurations.append(CACurrentMediaTime() - workStart)
            }
        case .wheelTicks(let linesPerTick, let framesBetweenTicks):
            postWheelTick(for: &runningPass, linesPerTick: linesPerTick, framesBetweenTicks: framesBetweenTicks)
        case .none:
            break
        }

        let originY = clipView.bounds.origin.y
        runningPass.scrolledDistance += abs(originY - runningPass.previousOriginY)
        runningPass.previousOriginY = originY
        self.runningPass = runningPass
    }

    private func finish() {
        guard let runningPass else { return }
        self.runningPass = nil
        runningPass.displayLink?.invalidate()
        stopObservingMainThread()
        let summary = FrameTimingSummary(
            frameIntervals: runningPass.frameIntervals,
            workDurations: runningPass.workDurations,
            nominalFrameDuration: runningPass.nominalFrameDuration
        )
        let mainThreadSummary = FrameTimingSummary(
            frameIntervals: runningPass.frameIntervals,
            workDurations: runningPass.mainThreadBusyDurations,
            nominalFrameDuration: runningPass.nominalFrameDuration
        )
        runningPass.continuation.resume(returning: PassResult(
            pass: runningPass.pass,
            summary: summary,
            mainThreadSummary: mainThreadSummary,
            scrolledDistance: runningPass.scrolledDistance
        ))
    }

    // MARK: - Steady

    private func scroll(_ clipView: NSClipView, toOriginY originY: CGFloat) {
        clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: originY))
        scrollView.reflectScrolledClipView(clipView)
        scrollView.window?.displayIfNeeded()
    }

    private func scrollableRange() -> ClosedRange<CGFloat>? {
        guard let documentView = scrollView.documentView else { return nil }
        let clipView = scrollView.contentView
        let lowestOriginY = -clipView.contentInsets.top
        let highestOriginY = documentView.frame.height - clipView.bounds.height + clipView.contentInsets.bottom
        guard highestOriginY > lowestOriginY else { return nil }
        return lowestOriginY ... highestOriginY
    }

    package static func originY(travelled distance: CGFloat, in range: ClosedRange<CGFloat>) -> CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return range.lowerBound }
        let period = span * 2
        var phase = distance.truncatingRemainder(dividingBy: period)
        if phase < 0 {
            phase += period
        }
        return range.lowerBound + (phase <= span ? phase : period - phase)
    }

    // MARK: - Wheel Ticks

    private func postWheelTick(for runningPass: inout RunningPass, linesPerTick: Int, framesBetweenTicks: Int) {
        guard runningPass.framesUntilNextWheelTick <= 0 else {
            runningPass.framesUntilNextWheelTick -= 1
            return
        }
        runningPass.framesUntilNextWheelTick = framesBetweenTicks - 1

        let originY = scrollView.contentView.bounds.origin.y
        if runningPass.wheelTicksSinceDirectionCheck >= Self.wheelTicksPerDirectionCheck {
            if let originYAtWheelDirectionCheck = runningPass.originYAtWheelDirectionCheck,
               abs(originY - originYAtWheelDirectionCheck) < Self.stuckWheelDistance {
                runningPass.wheelDirection = -runningPass.wheelDirection
            }
            runningPass.wheelTicksSinceDirectionCheck = 0
        }
        if runningPass.wheelTicksSinceDirectionCheck == 0 {
            runningPass.originYAtWheelDirectionCheck = originY
        }
        runningPass.wheelTicksSinceDirectionCheck += 1

        guard let event = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .line,
            wheelCount: 1,
            wheel1: Int32(linesPerTick * runningPass.wheelDirection),
            wheel2: 0,
            wheel3: 0
        ),
            let scrollEvent = NSEvent(cgEvent: event)
        else { return }
        scrollView.scrollWheel(with: scrollEvent)
    }

    // MARK: - Main Thread

    private func startObservingMainThread() {
        mainThreadBusySince = CACurrentMediaTime()
        mainThreadBusyDurationSinceLastFrame = 0
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, 0) { [weak self] _, activity in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = CACurrentMediaTime()
                if activity == .afterWaiting {
                    self.mainThreadBusySince = now
                } else if let mainThreadBusySince = self.mainThreadBusySince {
                    self.mainThreadBusyDurationSinceLastFrame += now - mainThreadBusySince
                    self.mainThreadBusySince = nil
                }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        mainThreadObserver = observer
    }

    private func stopObservingMainThread() {
        if let mainThreadObserver {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), mainThreadObserver, .commonModes)
            CFRunLoopObserverInvalidate(mainThreadObserver)
        }
        mainThreadObserver = nil
        mainThreadBusySince = nil
    }

    private func takeMainThreadBusyDuration() -> CFTimeInterval {
        let now = CACurrentMediaTime()
        var busyDuration = mainThreadBusyDurationSinceLastFrame
        if let mainThreadBusySince {
            busyDuration += now - mainThreadBusySince
            self.mainThreadBusySince = now
        }
        mainThreadBusyDurationSinceLastFrame = 0
        return busyDuration
    }
}

#endif
