#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundation

@Suite("StatefulOutlineView bringing a row into view", .serialized)
@MainActor
struct StatefulOutlineViewRevealTests {
    @Test(
        "a row under the pinned section header or top content inset is brought out from under them",
        arguments: [CGFloat(4), CGFloat(-10)]
    )
    func rowUnderThePinnedHeaderIsBroughtOut(distanceBelowTheTopBar: CGFloat) {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        let row = fixture.row(ofItem: 20, inSection: 0)
        fixture.scroll(row: row, toDistanceBelowTheTopBar: distanceBelowTheTopBar)
        #expect(NSLocationInRange(row, fixture.outlineView.rows(in: fixture.outlineView.visibleRect)))

        fixture.outlineView.selectRowBringingIntoView(row)
        fixture.layoutAndDisplay()

        #expect(fixture.outlineView.selectedRow == row)
        #expect(fixture.isUncovered(row: row), "the row stayed covered: \(fixture.coverage(of: row))")
    }

    @Test("a row under the bottom content inset is brought out from under it")
    func rowUnderTheBottomBarIsBroughtOut() {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        let row = fixture.row(ofItem: 20, inSection: 0)
        let rowRect = fixture.outlineView.rect(ofRow: row)
        let clipView = fixture.scrollView.contentView
        fixture.scroll(toY: rowRect.maxY - 4 - (clipView.bounds.height - clipView.contentInsets.bottom))

        fixture.outlineView.selectRowBringingIntoView(row)
        fixture.layoutAndDisplay()

        #expect(fixture.isUncovered(row: row), "the row stayed under the bottom bar: \(fixture.coverage(of: row))")
    }

    @Test("the first item of the list is revealed below its floating section header")
    func firstRowIsRevealedBelowItsHeader() {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        let row = fixture.row(ofItem: 0, inSection: 0)
        fixture.scroll(toY: fixture.outlineView.rect(ofRow: fixture.row(ofItem: 30, inSection: 1)).minY)

        fixture.outlineView.selectRowBringingIntoView(row)
        fixture.layoutAndDisplay()

        #expect(fixture.isUncovered(row: row), "the row stayed covered: \(fixture.coverage(of: row))")
    }

    @Test("a row that is already uncovered is selected without scrolling")
    func uncoveredRowIsNotScrolled() {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        let row = fixture.row(ofItem: 20, inSection: 0)
        fixture.scroll(row: row, toDistanceBelowTheTopBar: 200)
        let boundsBefore = fixture.scrollView.contentView.bounds

        fixture.outlineView.selectRowBringingIntoView(row)
        fixture.layoutAndDisplay()

        #expect(fixture.outlineView.selectedRow == row)
        #expect(fixture.scrollView.contentView.bounds == boundsBefore)
    }
}

extension StatefulOutlineViewRevealTests {
    @MainActor
    final class Fixture {
        let window: NSWindow
        let scrollView = NSScrollView()
        let outlineView = StatefulOutlineView()
        private let source = SectionedSource(sectionCount: 2, itemCountPerSection: 40)

        init() {
            window = NSWindow(
                contentRect: NSRect(x: -6000, y: -6000, width: 300, height: 600),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            scrollView.frame = NSRect(x: 0, y: 0, width: 300, height: 600)
            window.contentView = scrollView

            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Column"))
            outlineView.addTableColumn(column)
            outlineView.outlineTableColumn = column
            outlineView.headerView = nil
            outlineView.rowHeight = SectionedSource.rowHeight
            outlineView.floatsGroupRows = true
            outlineView.dataSource = source
            outlineView.delegate = source
            scrollView.documentView = outlineView
            scrollView.hasVerticalScroller = true
            scrollView.automaticallyAdjustsContentInsets = false
            scrollView.contentView.automaticallyAdjustsContentInsets = false
            scrollView.contentView.contentInsets = NSEdgeInsets(top: 60, left: 0, bottom: 44, right: 0)

            window.orderFrontRegardless()
            layoutAndDisplay()
            outlineView.reloadData()
            outlineView.expandItem(nil, expandChildren: true)
            layoutAndDisplay()
        }

        func row(ofItem itemIndex: Int, inSection sectionIndex: Int) -> Int {
            outlineView.row(forItem: source.sections[sectionIndex].items[itemIndex])
        }

        func scroll(row: Int, toDistanceBelowTheTopBar distance: CGFloat) {
            let clipView = scrollView.contentView
            scroll(toY: outlineView.rect(ofRow: row).minY - distance - clipView.contentInsets.top)
        }

        func scroll(toY y: CGFloat) {
            let clipView = scrollView.contentView
            clipView.scroll(to: NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(clipView)
            layoutAndDisplay()
        }

        func isUncovered(row: Int) -> Bool {
            let coverage = coverage(of: row)
            return coverage.rowRect.minY >= coverage.uncoveredMinY && coverage.rowRect.maxY <= coverage.uncoveredMaxY
        }

        func coverage(of row: Int) -> (rowRect: NSRect, uncoveredMinY: CGFloat, uncoveredMaxY: CGFloat) {
            let clipView = scrollView.contentView
            let headerHeight = outlineView.parent(forItem: outlineView.item(atRow: row))
                .map { outlineView.rect(ofRow: outlineView.row(forItem: $0)).height } ?? 0
            return (
                outlineView.rect(ofRow: row),
                clipView.bounds.minY + clipView.contentInsets.top + headerHeight,
                clipView.bounds.maxY - clipView.contentInsets.bottom
            )
        }

        func layoutAndDisplay() {
            scrollView.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        func tearDown() {
            window.orderOut(nil)
        }
    }

    @MainActor
    private final class SectionedSource: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        static let rowHeight: CGFloat = 24

        final class Section: NSObject {
            let title: String
            let items: [Item]

            init(title: String, items: [Item]) {
                self.title = title
                self.items = items
            }
        }

        final class Item: NSObject {
            let title: String

            init(title: String) {
                self.title = title
            }
        }

        let sections: [Section]

        init(sectionCount: Int, itemCountPerSection: Int) {
            sections = (0 ..< sectionCount).map { sectionIndex in
                Section(
                    title: "Section \(sectionIndex)",
                    items: (0 ..< itemCountPerSection).map { Item(title: "Item \(sectionIndex).\($0)") }
                )
            }
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            guard let item else { return sections.count }
            return (item as? Section)?.items.count ?? 0
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            guard let section = item as? Section else { return sections[index] }
            return section.items[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            item is Section
        }

        func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
            item is Section
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            NSTextField(labelWithString: (item as? Section)?.title ?? (item as? Item)?.title ?? "")
        }
    }
}

#endif
