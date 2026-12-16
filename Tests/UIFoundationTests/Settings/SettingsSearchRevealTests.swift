#if Settings && os(macOS)

import AppKit
import Observation
import OSToolbox
import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// `SettingsSearchRevealContainer` around an opaque page — a 48-row grouped `Form` in an
/// off-screen window, the shape the proposal's spike measured. Requests are written straight into
/// the harness; nothing is clicked.
@MainActor
@Suite("Settings search reveal")
struct SettingsSearchRevealTests {
    private static let pageID: SettingsPage.ID = "editor"
    private static let otherPageID: SettingsPage.ID = "general"
    private static let windowSize = CGSize(width: 530, height: 400)

    // MARK: - Tests

    @Test("revealing an item scrolls the form until its target is visible")
    func revealScrollsTheFormToTheTarget() async throws {
        let fixture = try await RevealFixture.make(frameRecorder: TargetFrameRecorder(trackedItemID: "row-5-6"))
        defer { fixture.close() }

        try await Self.expectRevealMakesTargetVisible(fixture: fixture, itemID: "row-5-6")
    }

    @Test("revealing an item reaches a target inside one of the page's child views")
    func revealReachesATargetInsideAChildView() async throws {
        let fixture = try await RevealFixture.make(frameRecorder: TargetFrameRecorder(trackedItemID: "nested-target"))
        defer { fixture.close() }

        try await Self.expectRevealMakesTargetVisible(fixture: fixture, itemID: "nested-target")
    }

    // A grouped `Form` finds an unrendered row's identity only through statically typed views.
    // The marker on the control inside a conditional branch is still part of the page's static
    // type — `_ConditionalContent` / `Optional` keep both branches' types — so these must scroll.

    @Test("revealing an item reaches a target marked inside an if-let branch")
    func revealReachesATargetInsideAnIfLetBranch() async throws {
        let fixture = try await RevealFixture.make(frameRecorder: TargetFrameRecorder(trackedItemID: "inside-if-let"))
        defer { fixture.close() }

        try await Self.expectRevealMakesTargetVisible(fixture: fixture, itemID: "inside-if-let")
    }

    @Test("revealing an item reaches a target marked inside the taken branch of an if-else")
    func revealReachesATargetInsideAnIfElseBranch() async throws {
        let fixture = try await RevealFixture.make(frameRecorder: TargetFrameRecorder(trackedItemID: "inside-if-else"))
        defer { fixture.close() }

        try await Self.expectRevealMakesTargetVisible(fixture: fixture, itemID: "inside-if-else")
    }

    @Test("revealing an item reaches a target marked inside a switch case")
    func revealReachesATargetInsideASwitchCase() async throws {
        let fixture = try await RevealFixture.make(frameRecorder: TargetFrameRecorder(trackedItemID: "inside-switch"))
        defer { fixture.close() }

        try await Self.expectRevealMakesTargetVisible(fixture: fixture, itemID: "inside-switch")
    }

    @Test("revealing an item marked on a conditional view's result does not reach it off screen")
    func revealDoesNotReachATargetMarkedOutsideAConditional() async throws {
        let frameRecorder = TargetFrameRecorder(trackedItemID: "outside-conditional")
        let fixture = try await RevealFixture.make(frameRecorder: frameRecorder)
        defer { fixture.close() }
        let visibleRectBefore = try fixture.formVisibleRect()

        let request = SettingsSearchRevealRequest(pageID: Self.pageID, itemID: "outside-conditional", sequence: 1)
        fixture.harness.request = request
        await fixture.yield(until: { fixture.harness.revealedRequests.contains(request) })
        await fixture.yield(times: 40)

        let visibleRectAfter = try fixture.formVisibleRect()
        #expect(fixture.harness.revealedRequests == [request])
        #expect(
            !fixture.isTargetVisible(frameRecorder.frameInWindow),
            "the target was reached: \(String(describing: frameRecorder.frameInWindow)); documentVisibleRect before \(visibleRectBefore), after \(visibleRectAfter)"
        )
    }

    @Test("revealing an item nobody marked leaves the form where it is")
    func revealOfAnUnmarkedItemLeavesTheFormWhereItIs() async throws {
        let fixture = try await RevealFixture.make()
        defer { fixture.close() }
        let visibleRectBefore = try fixture.formVisibleRect()

        let request = SettingsSearchRevealRequest(pageID: Self.pageID, itemID: "nobody-marked-this", sequence: 1)
        fixture.harness.request = request
        await fixture.yield(until: { fixture.harness.revealedRequests.contains(request) })
        await fixture.yield(times: 20)

        let visibleRectAfter = try fixture.formVisibleRect()
        #expect(fixture.harness.revealedRequests == [request])
        #expect(
            visibleRectAfter == visibleRectBefore,
            "documentVisibleRect moved from \(visibleRectBefore) to \(visibleRectAfter)"
        )
    }

    @Test("a request for another page is ignored")
    func revealIgnoresARequestForAnotherPage() async throws {
        let frameRecorder = TargetFrameRecorder(trackedItemID: "row-5-6")
        let fixture = try await RevealFixture.make(frameRecorder: frameRecorder)
        defer { fixture.close() }
        let visibleRectBefore = try fixture.formVisibleRect()

        fixture.harness.request = SettingsSearchRevealRequest(pageID: "general", itemID: "row-5-6", sequence: 1)
        await fixture.yield(times: 40)

        let visibleRectAfter = try fixture.formVisibleRect()
        #expect(fixture.harness.revealedRequests.isEmpty)
        #expect(
            visibleRectAfter == visibleRectBefore,
            "documentVisibleRect moved from \(visibleRectBefore) to \(visibleRectAfter)"
        )

        // The container was live all along: a request for its own page goes through.
        let ownRequest = SettingsSearchRevealRequest(pageID: Self.pageID, itemID: "row-5-6", sequence: 2)
        fixture.harness.request = ownRequest
        await fixture.yield(until: { fixture.harness.revealedRequests.contains(ownRequest) })
        #expect(fixture.harness.revealedRequests == [ownRequest])
    }

    @Test("only the requested target is highlighted")
    func onlyTheRequestedTargetIsHighlighted() async throws {
        let highlightRecorder = HighlightRecorder()
        let fixture = try await RevealFixture.make(
            highlightRecorder: highlightRecorder,
            clock: TestClock(mode: .suspendsUntilCancelled)
        )
        defer { fixture.close() }

        fixture.harness.request = SettingsSearchRevealRequest(pageID: Self.pageID, itemID: "probe-b", sequence: 1)
        await fixture.yield(until: { highlightRecorder.highlightedObservations(of: "probe-b") > 0 })

        #expect(highlightRecorder.highlightedObservations(of: "probe-b") > 0, "probe-b never saw itself highlighted")
        #expect(highlightRecorder.highlightedObservations(of: "probe-a") == 0, "probe-a saw itself highlighted")
        #expect(highlightRecorder.observedItemIDs.allSatisfy { $0 == nil || $0 == "probe-b" })
        #expect(highlightRecorder.observedItemIDs.last == "probe-b", "the highlight ended before its clock returned")
    }

    @Test("the highlight ends after its duration")
    func highlightEndsAfterItsDuration() async throws {
        let highlightRecorder = HighlightRecorder()
        let clock = TestClock(mode: .returnsAtOnce)
        let fixture = try await RevealFixture.make(
            highlightRecorder: highlightRecorder,
            clock: clock
        )
        defer { fixture.close() }

        fixture.harness.request = SettingsSearchRevealRequest(pageID: Self.pageID, itemID: "probe-b", sequence: 1)
        await fixture.yield(until: {
            highlightRecorder.highlightedObservations(of: "probe-b") > 0 && highlightRecorder.observedItemIDs.last == .some(nil)
        })

        #expect(highlightRecorder.highlightedObservations(of: "probe-b") > 0, "probe-b never saw itself highlighted")
        #expect(highlightRecorder.observedItemIDs.last == .some(nil), "the highlight never ended: \(highlightRecorder.observedItemIDs)")
        #expect(clock.requestedDurations == [SettingsSearchRevealContainer.highlightDuration])
        #expect(SettingsSearchRevealContainer.highlightDuration == .seconds(2))
    }

    @Test("another request for the same item reveals it again")
    func anotherRequestForTheSameItemRevealsAgain() async throws {
        let frameRecorder = TargetFrameRecorder(trackedItemID: "row-5-6")
        let highlightRecorder = HighlightRecorder()
        let fixture = try await RevealFixture.make(
            frameRecorder: frameRecorder,
            highlightRecorder: highlightRecorder,
            clock: TestClock(mode: .returnsAtOnce)
        )
        defer { fixture.close() }

        let firstRequest = SettingsSearchRevealRequest(pageID: Self.pageID, itemID: "row-5-6", sequence: 1)
        fixture.harness.request = firstRequest
        await fixture.yield(until: {
            fixture.harness.revealedRequests == [firstRequest] && highlightRecorder.observedItemIDs.last == .some(nil)
        })
        #expect(fixture.harness.revealedRequests == [firstRequest])

        // Back to the top, as if the user scrolled away after the first reveal.
        try fixture.scrollFormToTop()
        await fixture.yield(until: { (try? fixture.formVisibleRect().minY) == 0 })
        let visibleRectBefore = try fixture.formVisibleRect()

        let secondRequest = SettingsSearchRevealRequest(pageID: Self.pageID, itemID: "row-5-6", sequence: 2)
        fixture.harness.request = secondRequest
        await fixture.yield(until: {
            fixture.harness.revealedRequests.count == 2 && fixture.isTargetVisible(frameRecorder.frameInWindow)
        })

        let visibleRectAfter = try fixture.formVisibleRect()
        #expect(fixture.harness.revealedRequests == [firstRequest, secondRequest])
        #expect(
            fixture.isTargetVisible(frameRecorder.frameInWindow),
            "target frame \(String(describing: frameRecorder.frameInWindow)); documentVisibleRect before \(visibleRectBefore), after \(visibleRectAfter)"
        )
        #expect(highlightRecorder.highlightedObservations(of: "row-5-6") >= 2, "highlighted \(highlightRecorder.highlightedObservations(of: "row-5-6")) times")
    }

    @Test("a highlight stays on its page when another page marks the same item identifier")
    func highlightDoesNotFollowItsItemIdentifierToAnotherPage() async throws {
        let highlightRecorder = HighlightRecorder()
        let otherPageHighlightRecorder = HighlightRecorder()
        let fixture = try await RevealFixture.make(
            highlightRecorder: highlightRecorder,
            clock: TestClock(mode: .suspendsUntilCancelled),
            otherPages: [Self.otherPageID: AnyView(RevealTestOtherPage(highlightRecorder: otherPageHighlightRecorder))]
        )
        defer { fixture.close() }

        fixture.harness.request = SettingsSearchRevealRequest(pageID: Self.pageID, itemID: "probe-b", sequence: 1)
        await fixture.yield(until: { highlightRecorder.highlightedObservations(of: "probe-b") > 0 })
        try #require(highlightRecorder.highlightedObservations(of: "probe-b") > 0, "probe-b never saw itself highlighted on its own page")

        // Within the highlight — the clock never returns — open another page that marks the same
        // identifier, clearing the request as the session does once it is revealed.
        fixture.harness.request = nil
        fixture.harness.pageID = Self.otherPageID
        await fixture.yield(until: { !otherPageHighlightRecorder.observedItemIDs.isEmpty })
        await fixture.yield(times: 20)

        #expect(!otherPageHighlightRecorder.observedItemIDs.isEmpty, "the other page never appeared")
        #expect(
            otherPageHighlightRecorder.highlightedObservations(of: "probe-b") == 0,
            "the other page's probe-b saw itself highlighted: \(otherPageHighlightRecorder.observedItemIDs)"
        )
    }

    // MARK: - Shared checks

    private static func expectRevealMakesTargetVisible(
        fixture: RevealFixture,
        itemID: SettingsSearchItem.ID,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let frameRecorder = try #require(fixture.frameRecorder, sourceLocation: sourceLocation)
        let visibleRectBefore = try fixture.formVisibleRect()
        #expect(
            !fixture.isTargetVisible(frameRecorder.frameInWindow),
            "the target is visible before the reveal: \(String(describing: frameRecorder.frameInWindow)), documentVisibleRect \(visibleRectBefore)",
            sourceLocation: sourceLocation
        )

        let request = SettingsSearchRevealRequest(pageID: pageID, itemID: itemID, sequence: 1)
        fixture.harness.request = request
        await fixture.yield(until: {
            fixture.harness.revealedRequests.contains(request) && fixture.isTargetVisible(frameRecorder.frameInWindow)
        })

        let visibleRectAfter = try fixture.formVisibleRect()
        #expect(fixture.harness.revealedRequests == [request], sourceLocation: sourceLocation)
        #expect(
            fixture.isTargetVisible(frameRecorder.frameInWindow),
            "target frame \(String(describing: frameRecorder.frameInWindow)); documentVisibleRect before \(visibleRectBefore), after \(visibleRectAfter)",
            sourceLocation: sourceLocation
        )
        #expect(
            visibleRectAfter.minY > visibleRectBefore.minY,
            "documentVisibleRect before \(visibleRectBefore), after \(visibleRectAfter)",
            sourceLocation: sourceLocation
        )
    }
}

// MARK: - Fixture

/// What the test writes and what the container reports back.
@MainActor
@Observable
private final class RevealHarness {
    /// The page on screen. Changing it keeps the container where it is, as the sidebar's detail
    /// pane does when the navigator moves.
    var pageID: SettingsPage.ID = "editor"
    var request: SettingsSearchRevealRequest?
    var revealedRequests: [SettingsSearchRevealRequest] = []
}

@MainActor
private struct RevealFixture {
    let harness: RevealHarness
    let window: NSWindow
    let hostingView: NSView
    let frameRecorder: TargetFrameRecorder?

    static func make(
        frameRecorder: TargetFrameRecorder? = nil,
        highlightRecorder: HighlightRecorder? = nil,
        clock: TestClock = TestClock(mode: .suspendsUntilCancelled),
        otherPages: [SettingsPage.ID: AnyView] = [:]
    ) async throws -> RevealFixture {
        let harness = RevealHarness()
        var pages = otherPages
        pages[harness.pageID] = AnyView(RevealTestPage(frameRecorder: frameRecorder, highlightRecorder: highlightRecorder))
        let hostView = RevealHostView(harness: harness, pages: pages, clock: clock)
        let hostingView = NSHostingView(rootView: hostView)
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 530, height: 400),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hostingView
        window.orderBack(nil)
        hostingView.layoutSubtreeIfNeeded()

        let fixture = RevealFixture(harness: harness, window: window, hostingView: hostingView, frameRecorder: frameRecorder)
        await fixture.yield(until: {
            guard let scrollView = fixture.formScrollView(), let documentView = scrollView.documentView else { return false }
            return documentView.frame.height > 1000
        })
        _ = try #require(fixture.formScrollView(), "no scroll view behind the grouped form")
        return fixture
    }

    func close() {
        window.orderOut(nil)
        window.close()
    }

    // Yield rather than sleep: real-time waits in window tests make the system end the runner
    // more often, and SwiftUI only needs the main actor's queued work to run. Each turn also lays
    // the window out, as its display cycle would: a scroll issued without animation lands only on
    // the next layout, which yielding alone never brings about (measured on macOS 27.2).
    func yield(until condition: () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            await Task.yield()
            hostingView.layoutSubtreeIfNeeded()
        }
    }

    func yield(times count: Int) async {
        for _ in 0 ..< count {
            await Task.yield()
            hostingView.layoutSubtreeIfNeeded()
        }
    }

    /// The scroll view with the tallest document: the grouped form's `HostingScrollView`.
    func formScrollView() -> NSScrollView? {
        var scrollViews: [NSScrollView] = []
        func visit(_ view: NSView) {
            if let scrollView = view as? NSScrollView {
                scrollViews.append(scrollView)
            }
            view.subviews.forEach(visit)
        }
        visit(hostingView)
        return scrollViews.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }

    func formVisibleRect() throws -> CGRect {
        let scrollView = try #require(formScrollView(), "no scroll view behind the grouped form")
        return scrollView.documentVisibleRect
    }

    func scrollFormToTop() throws {
        let scrollView = try #require(formScrollView(), "no scroll view behind the grouped form")
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// The target's frame lies inside the window, which is all the form shows.
    func isTargetVisible(_ frameInWindow: CGRect?) -> Bool {
        guard let frameInWindow, !frameInWindow.isEmpty else { return false }
        return frameInWindow.minY >= 0 && frameInWindow.maxY <= hostingView.bounds.height
    }
}

private struct RevealHostView: View {
    let harness: RevealHarness
    let pages: [SettingsPage.ID: AnyView]
    let clock: TestClock

    var body: some View {
        SettingsSearchRevealContainer(
            pageID: harness.pageID,
            content: pages[harness.pageID] ?? AnyView(EmptyView()),
            request: harness.request,
            onReveal: { harness.revealedRequests.append($0) }
        )
        .environment(\.settingsSearchHighlightClock, clock)
        // Scroll without animation: in an off-screen window an animated scroll never moves at
        // all, not even after real time has passed (measured on macOS 27.2).
        .environment(\._accessibilityReduceMotion, true)
        .frame(width: 530, height: 400)
    }
}

// MARK: - The page

/// Stands in for a host's settings page; the container knows nothing about its content.
private struct RevealTestPage: View {
    let frameRecorder: TargetFrameRecorder?
    let highlightRecorder: HighlightRecorder?

    // Drive the conditional rows below; each takes the branch holding its target.
    let workspaceName: String? = "Workspace"
    let showsBranchTarget = true
    let branch = RevealTestBranch.second

    var body: some View {
        Form {
            Section("Probes") {
                HighlightProbe(itemID: "probe-a", recorder: highlightRecorder)
                    .settingsSearchTarget("probe-a")
                HighlightProbe(itemID: "probe-b", recorder: highlightRecorder)
                    .settingsSearchTarget("probe-b")
            }
            ForEach(0 ..< 6) { sectionIndex in
                Section("Section \(sectionIndex)") {
                    ForEach(0 ..< 8) { rowIndex in
                        let itemID = "row-\(sectionIndex)-\(rowIndex)"
                        Toggle("Row \(sectionIndex)-\(rowIndex)", isOn: .constant(false))
                            .recording(of: itemID, frameInto: frameRecorder, highlightInto: highlightRecorder)
                            .settingsSearchTarget(itemID)
                    }
                    if sectionIndex == 4 {
                        RevealTestChildRows(frameRecorder: frameRecorder)
                    }
                }
            }
            // Conditional rows, below all the others so each starts off screen.
            if let workspaceName {
                Section(workspaceName) {
                    Toggle("Index This Workspace", isOn: .constant(true))
                        .recording(of: "inside-if-let", frameInto: frameRecorder)
                        .settingsSearchTarget("inside-if-let")
                }
            }
            Section("If / else") {
                if showsBranchTarget {
                    Toggle("Taken branch", isOn: .constant(true))
                        .recording(of: "inside-if-else", frameInto: frameRecorder)
                        .settingsSearchTarget("inside-if-else")
                } else {
                    Text("Branch not taken")
                }
            }
            Section("Switch") {
                switch branch {
                case .first:
                    Text("First case")
                case .second:
                    Toggle("Second case", isOn: .constant(true))
                        .recording(of: "inside-switch", frameInto: frameRecorder)
                        .settingsSearchTarget("inside-switch")
                }
            }
            Section("Marked outside a conditional") {
                // The marker sits on the conditional view, not on the control: the documented failure.
                optionalWorkspaceToggle()
                    .settingsSearchTarget("outside-conditional")
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func optionalWorkspaceToggle() -> some View {
        if let workspaceName {
            Toggle("Index \(workspaceName)", isOn: .constant(true))
                .recording(of: "outside-conditional", frameInto: frameRecorder)
        }
    }
}

private enum RevealTestBranch {
    case first
    case second
}

/// Another page, marking an item identifier the first page marks too — identifiers are unique only
/// within a page.
private struct RevealTestOtherPage: View {
    let highlightRecorder: HighlightRecorder

    var body: some View {
        Form {
            HighlightProbe(itemID: "probe-b", recorder: highlightRecorder)
                .settingsSearchTarget("probe-b")
        }
        .formStyle(.grouped)
    }
}

/// A child view of the page, so the target sits one view deeper than the rows.
private struct RevealTestChildRows: View {
    let frameRecorder: TargetFrameRecorder?

    var body: some View {
        Toggle("Nested target", isOn: .constant(true))
            .recording(of: "nested-target", frameInto: frameRecorder)
            .settingsSearchTarget("nested-target")
    }
}

/// Records the target's frame in the window whenever it changes.
@MainActor
private final class TargetFrameRecorder {
    let trackedItemID: SettingsSearchItem.ID
    var frameInWindow: CGRect?

    init(trackedItemID: SettingsSearchItem.ID) {
        self.trackedItemID = trackedItemID
    }
}

/// Records every value of the highlight environment a probe saw, in order.
@MainActor
private final class HighlightRecorder {
    private(set) var observations: [(observerID: SettingsSearchItem.ID, highlightedItemID: SettingsSearchItem.ID?)] = []

    var observedItemIDs: [SettingsSearchItem.ID?] { observations.map(\.highlightedItemID) }

    func record(observerID: SettingsSearchItem.ID, highlightedItemID: SettingsSearchItem.ID?) {
        if let last = observations.last(where: { $0.observerID == observerID }), last.highlightedItemID == highlightedItemID {
            return
        }
        observations.append((observerID, highlightedItemID))
    }

    /// How many times the probe for `itemID` saw itself become highlighted.
    func highlightedObservations(of itemID: SettingsSearchItem.ID) -> Int {
        observations.filter { $0.observerID == itemID && $0.highlightedItemID == itemID }.count
    }
}

/// Reads the highlight the container puts into the page's environment.
private struct HighlightProbe: View {
    let itemID: SettingsSearchItem.ID
    let recorder: HighlightRecorder?

    var body: some View {
        Text(itemID).recording(of: itemID, highlightInto: recorder)
    }
}

/// Records a row's frame and the highlight it sees.
///
/// Always applied, never through `if` / `else` or `AnyView`: a grouped `Form` finds the `.id` of
/// a row it has not rendered only through statically typed views, so an identity put on a
/// conditional or type-erased view cannot be scrolled to (measured on macOS 27.2, with a plain
/// `.id` as much as with `settingsSearchTarget`). Inside a branch, on the control, it can.
private struct RecordingModifier: ViewModifier {
    let itemID: SettingsSearchItem.ID
    let frameRecorder: TargetFrameRecorder?
    let highlightRecorder: HighlightRecorder?

    @Environment(\.settingsSearchHighlightedItemID) private var highlightedItemID

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }, action: { frame in
                if let frameRecorder, frameRecorder.trackedItemID == itemID {
                    frameRecorder.frameInWindow = frame
                }
            })
            .onChange(of: highlightedItemID, initial: true) { _, newValue in
                highlightRecorder?.record(observerID: itemID, highlightedItemID: newValue)
            }
    }
}

extension View {
    fileprivate func recording(
        of itemID: SettingsSearchItem.ID,
        frameInto frameRecorder: TargetFrameRecorder? = nil,
        highlightInto highlightRecorder: HighlightRecorder? = nil
    ) -> some View {
        modifier(RecordingModifier(itemID: itemID, frameRecorder: frameRecorder, highlightRecorder: highlightRecorder))
    }
}

// MARK: - Clock

/// Times the highlight without real time passing: either returns at once, recording what it was
/// asked to wait for, or waits until its task is cancelled, so the highlight stays on.
private final class TestClock: Clock, Sendable {
    enum Mode {
        case returnsAtOnce
        case suspendsUntilCancelled
    }

    struct Instant: InstantProtocol {
        var offset: Duration

        func advanced(by duration: Duration) -> Instant {
            Instant(offset: offset + duration)
        }

        func duration(to other: Instant) -> Duration {
            other.offset - offset
        }

        static func < (left: Instant, right: Instant) -> Bool {
            left.offset < right.offset
        }
    }

    let mode: Mode
    private let recordedDurations = Mutex<[Duration]>([])

    init(mode: Mode) {
        self.mode = mode
    }

    var now: Instant { Instant(offset: .zero) }
    var minimumResolution: Duration { .zero }

    var requestedDurations: [Duration] { recordedDurations.withLock { $0 } }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        recordedDurations.withLock { $0.append(now.duration(to: deadline)) }
        switch mode {
        case .returnsAtOnce:
            try Task.checkCancellation()
        case .suspendsUntilCancelled:
            // Cancelled when the highlight's task goes away; the test never waits on it.
            try await Task.sleep(for: .seconds(3600))
        }
    }
}

#endif
