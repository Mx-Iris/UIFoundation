import CoreGraphics
import Testing
import UIFoundation

@Suite("Stacked height sharing")
struct StackedHeightSharingTests {
    private typealias Demand = StackedHeightSharing.Demand

    @Test("views that all fit take their preferred heights")
    func everythingFits() {
        let heights = StackedHeightSharing.heights(
            for: [Demand(minimum: 40, preferred: 100), Demand(minimum: 30, preferred: 60)],
            spacing: 16,
            in: 600
        )
        #expect(heights == [100, 60])
    }

    @Test("a single overflowing view takes the remaining height")
    func oneListTakesTheRest() {
        let heights = StackedHeightSharing.heights(
            for: [Demand(minimum: 60, preferred: 120), Demand(minimum: 100, preferred: 3000)],
            spacing: 16,
            in: 600
        )
        #expect(heights == [120, 464])
    }

    @Test("multiple overflowing views split the remaining height evenly")
    func longListsSplitEvenly() {
        let demands = [
            Demand(minimum: 60, preferred: 120),
            Demand(minimum: 100, preferred: 3000),
            Demand(minimum: 100, preferred: 2000),
        ]
        #expect(StackedHeightSharing.heights(for: demands, spacing: 16, in: 632) == [120, 240, 240])
    }

    @Test("a fixed view keeps its height while overflowing views share the rest")
    func fixedViewKeepsItsHeight() {
        let demands = [
            Demand(minimum: 200, preferred: 200),
            Demand(minimum: 100, preferred: 3000),
            Demand(minimum: 60, preferred: 1000),
        ]
        #expect(StackedHeightSharing.heights(for: demands, spacing: 0, in: 500) == [200, 150, 150])
    }

    @Test("a view whose minimum exceeds the even share keeps its minimum")
    func minimumAboveAnEvenShare() {
        let demands = [
            Demand(minimum: 0, preferred: 40),
            Demand(minimum: 70, preferred: 200),
            Demand(minimum: 0, preferred: 200),
        ]
        #expect(StackedHeightSharing.heights(for: demands, spacing: 0, in: 100) == [15, 70, 15])
    }

    @Test("when shorter than the sum of minimums every view receives its minimum")
    func tooShortForTheMinimums() {
        let demands = [Demand(minimum: 100, preferred: 300), Demand(minimum: 100, preferred: 300)]
        #expect(StackedHeightSharing.heights(for: demands, spacing: 16, in: 150) == [100, 100])
        #expect(StackedHeightSharing.minimumHeight(of: demands, spacing: 16) == 216)
    }

    @Test("a preferred height below minimum is treated as minimum")
    func preferredUnderTheMinimum() {
        #expect(StackedHeightSharing.heights(for: [Demand(minimum: 80, preferred: 20)], spacing: 16, in: 600) == [80])
    }

    @Test("empty input produces empty heights and zero minimum height")
    func nothingToStack() {
        #expect(StackedHeightSharing.heights(for: [], spacing: 16, in: 600).isEmpty)
        #expect(StackedHeightSharing.minimumHeight(of: [], spacing: 16) == 0)
    }
}
