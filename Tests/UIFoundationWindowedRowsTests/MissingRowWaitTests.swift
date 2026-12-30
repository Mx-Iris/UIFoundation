import Foundation
import Testing
@testable import UIFoundationWindowedRows

/// What `row(at:)` does about a missing row of a source that has been fast so
/// far: it waits for it, up to a limit, so that a table does not lay out
/// placeholders and then the rows.
@Suite("Waiting for missing rows", .serialized)
@MainActor
struct MissingRowWaitTests {
    /// Fetches in the background only, as slow as a test sets it.
    private final class PacedSource: @unchecked Sendable {
        private let lock = NSLock()
        private var storedDelay: TimeInterval = 0
        let recorder = FetchRecorder()

        var delay: TimeInterval {
            get { lock.withLock { storedDelay } }
            set { lock.withLock { storedDelay = newValue } }
        }

        func makeSource(rowCount: Int) -> WindowedRowSource<NumberedRow> {
            WindowedRowSource(totalCount: rowCount, fetch: { [self] range in
                recorder.record(range)
                let delay = delay
                if delay > 0 { Thread.sleep(forTimeInterval: delay) }
                return range.map { NumberedRow(index: $0) }
            })
        }
    }

    private static func policy(waitMillis: Int, maxResidentWindows: Int = 16) -> ViewportWindowingPolicy {
        ViewportWindowingPolicy(
            windowSize: 10, maxResidentWindows: maxResidentWindows, prefetchNeighbors: false, missingRowWaitMillis: waitMillis
        )
    }

    /// A cache whose first window has arrived, so that it knows how fast the
    /// source is.
    private func makeCache(
        of source: PacedSource, waitMillis: Int, maxResidentWindows: Int = 16
    ) async -> ViewportCache<NumberedRow> {
        let policy = Self.policy(waitMillis: waitMillis, maxResidentWindows: maxResidentWindows)
        let cache = ViewportCache(source: source.makeSource(rowCount: 1_000), policy: policy, placeholder: .placeholder)
        _ = cache.row(at: 0)
        #expect(await waitUntil { cache.isRowResident(at: 0) })
        return cache
    }

    // The limits here are far above what a fetch takes, for a busy machine.

    @Test("a missing row of a fast source is there at once, and was not fetched on the main thread")
    func aFastSourceHasItsRowsAtOnce() async {
        let source = PacedSource()
        let cache = await makeCache(of: source, waitMillis: 2_000)
        var loadedWindows: [(range: Range<Int>, isShown: Bool)] = []
        cache.onWindowLoaded = { [unowned cache] in loadedWindows.append(($0, cache.isLoadedWindowShown)) }

        #expect(cache.row(at: 505) == NumberedRow(index: 505))
        #expect(cache.row(at: 501) == NumberedRow(index: 501))
        #expect(loadedWindows.isEmpty, "a table that asks for a row is not told of others meanwhile")

        #expect(await waitUntil { !loadedWindows.isEmpty })
        #expect(loadedWindows.map(\.range) == [500 ..< 510])
        #expect(loadedWindows.map(\.isShown) == [true])
        #expect(source.recorder.ranges == [0 ..< 10, 500 ..< 510])
        #expect(source.recorder.mainThreadFetchCount == 0)
    }

    @Test("nobody waits for the first window: how long it takes is not known")
    func theFirstWindowIsNotWaitedFor() async {
        let source = PacedSource()
        source.delay = 0.2
        let cache = ViewportCache(source: source.makeSource(rowCount: 1_000), policy: Self.policy(waitMillis: 2_000), placeholder: .placeholder)
        let duration = ContinuousClock().measure { #expect(cache.row(at: 0) == .placeholder) }
        #expect(duration < .milliseconds(150))
    }

    @Test("a window slower than those before it costs the limit once, and arrives as any other")
    func aSuddenlySlowWindowCostsTheLimit() async {
        let source = PacedSource()
        let cache = await makeCache(of: source, waitMillis: 50)
        var loadedWindows: [(range: Range<Int>, isShown: Bool)] = []
        cache.onWindowLoaded = { [unowned cache] in loadedWindows.append(($0, cache.isLoadedWindowShown)) }

        source.delay = 1
        let duration = ContinuousClock().measure { #expect(cache.row(at: 505) == .placeholder) }
        #expect(duration < .milliseconds(700))
        // The other cells of the row, and the next rows, do not wait again.
        let laterDuration = ContinuousClock().measure {
            for index in 500 ..< 510 { #expect(cache.row(at: index) == .placeholder) }
        }
        #expect(laterDuration < .milliseconds(40))

        #expect(await waitUntil { !loadedWindows.isEmpty })
        #expect(loadedWindows.map(\.isShown) == [false], "the table shows placeholders and has to be told")
        #expect(cache.row(at: 505) == NumberedRow(index: 505))

        // It is known to be slow now.
        let nextDuration = ContinuousClock().measure { #expect(cache.row(at: 705) == .placeholder) }
        #expect(nextDuration < .milliseconds(40))
    }

    @Test("rows in many windows wait no longer together than the limit, in one turn")
    func theLimitIsForATurn() async {
        let source = PacedSource()
        source.delay = 0.06
        let cache = await makeCache(of: source, waitMillis: 100)
        // Each window takes 60 ms or more: after one of them less is left.
        let rows = (1 ... 8).map { cache.row(at: $0 * 100) }
        #expect(rows.filter { $0 != .placeholder }.count <= 1)

        #expect(await waitUntil { (1 ... 8).allSatisfy { cache.isRowResident(at: $0 * 100) } })
        source.delay = 0
        _ = cache.row(at: 950)
        #expect(await waitUntil { cache.isRowResident(at: 950) })
        #expect(cache.row(at: 975) == NumberedRow(index: 975), "a later turn waits again")
    }

    /// As while a search is active, with the matches in view far apart.
    @Test("a window that has made room for others does not come back when its fetch ends")
    func aWindowPushedOutIsNotInsertedAgain() async {
        let source = PacedSource()
        let cache = await makeCache(of: source, waitMillis: 2_000, maxResidentWindows: 2)
        var loadedRanges: [Range<Int>] = []
        cache.onWindowLoaded = { loadedRanges.append($0) }

        #expect([100, 200, 300].map { cache.row(at: $0).index } == [100, 200, 300])
        #expect(await waitUntil { loadedRanges.count == 3 })
        #expect([100, 200, 300].map { cache.isRowResident(at: $0) } == [false, true, true])
        // The first window of all, and the one with row 100.
        #expect(cache.diagnosticInfo.evictionCount == 2)
    }

    @Test("with a limit of 0 a missing row is always a placeholder")
    func zeroNeverWaits() async {
        let source = PacedSource()
        let cache = await makeCache(of: source, waitMillis: 0)
        #expect(cache.row(at: 505) == .placeholder)
    }

    @Test("the controller asks for a reload only of rows the table has as placeholders")
    func onlyPlaceholdersAreReloaded() async {
        let source = PacedSource()
        let controller = WindowedRowsController(
            policy: Self.policy(waitMillis: 2_000), placeholder: NumberedRow.placeholder
        ) { source, keyword in
            .keywordMatching(source: source, keyword: keyword) { row, matcher in matcher.matches(row.text) }
        }
        var loadedRanges: [Range<Int>] = []
        var reloadedRows: [IndexSet] = []
        controller.onEvent = { event in
            switch event {
            case .windowDidLoad(let range): loadedRanges.append(range)
            case .reloadRows(let rows): reloadedRows.append(rows)
            default: break
            }
        }
        controller.setSource(source.makeSource(rowCount: 1_000))
        #expect(await waitUntil { controller.isRowLoaded(atDisplayedRow: 0) })
        loadedRanges = []
        reloadedRows = []

        #expect(controller.row(atDisplayedRow: 505) == NumberedRow(index: 505))
        #expect(await waitUntil { loadedRanges == [500 ..< 510] })
        #expect(reloadedRows.isEmpty)
    }
}
