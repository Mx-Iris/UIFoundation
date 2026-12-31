#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Foundation
import Testing
import UIFoundation

@Suite("StatefulOutlineViewCellReuse", .serialized)
@MainActor
struct StatefulOutlineViewCellReuseTests {
    @Test("a reload hands the cells on screen to the reloaded rows")
    func reloadDataHandsTheCellsOnScreenToTheReloadedRows() throws {
        let fixture = Fixture(items: Fixture.makeItems(count: 200, prefix: "First"))
        defer { fixture.tearDown() }
        let cellsBeforeReload = Set(fixture.cellViewsOnScreen().map(ObjectIdentifier.init))
        try #require(cellsBeforeReload.count > 10)

        fixture.creationCounter.reset()
        fixture.replaceItems(with: Fixture.makeItems(count: 200, prefix: "Second"))

        #expect(fixture.creationCounter.createdCellCount == 0, "the reload made \(fixture.creationCounter.createdCellCount) new cells")
        let cellsAfterReload = Set(fixture.cellViewsOnScreen().map(ObjectIdentifier.init))
        #expect(cellsAfterReload.isSubset(of: cellsBeforeReload))
    }

    @Test("two reloads before the next layout still hand the cells on screen to the rows")
    func twoReloadsBeforeTheNextLayoutStillHandTheCellsBack() throws {
        let fixture = Fixture(items: Fixture.makeItems(count: 200, prefix: "First"))
        defer { fixture.tearDown() }
        try #require(fixture.cellViewsOnScreen().count > 10)

        fixture.creationCounter.reset()
        fixture.replaceItemsWithoutLayout(with: Fixture.makeItems(count: 200, prefix: "Second"))
        fixture.replaceItemsWithoutLayout(with: Fixture.makeItems(count: 200, prefix: "Third"))
        fixture.layoutAndDisplay()

        #expect(fixture.creationCounter.createdCellCount == 0, "the reloads made \(fixture.creationCounter.createdCellCount) new cells")
    }

    @Test("a reused cell shows the row it was handed to")
    func aReusedCellShowsTheRowItWasHandedTo() {
        let fixture = Fixture(items: Fixture.makeItems(count: 200, prefix: "First"))
        defer { fixture.tearDown() }

        fixture.replaceItems(with: Fixture.makeItems(count: 200, prefix: "Second"))

        let mismatches = fixture.visibleRows().compactMap { row -> String? in
            guard let item = fixture.outlineView.item(atRow: row) as? Item,
                  let cellView = fixture.outlineView.view(atColumn: 0, row: row, makeIfNecessary: false) as? TitleCellView
            else { return "row \(row) has no cell" }
            return cellView.titleLabel.stringValue == item.title ? nil : "row \(row) shows \(cellView.titleLabel.stringValue), not \(item.title)"
        }
        #expect(mismatches.isEmpty, "\(mismatches.prefix(3))")
    }

    @Test("a reused cell is prepared for reuse before it is handed out")
    func aReusedCellIsPreparedForReuseFirst() {
        let fixture = Fixture(items: Fixture.makeItems(count: 200, prefix: "First"))
        defer { fixture.tearDown() }
        let cellsBeforeReload = fixture.cellViewsOnScreen()
        let preparationCountsBeforeReload = cellsBeforeReload.map(\.preparationForReuseCount)

        fixture.replaceItems(with: Fixture.makeItems(count: 200, prefix: "Second"))

        let cellsOnScreenAfterReload = Set(fixture.cellViewsOnScreen().map(ObjectIdentifier.init))
        let unpreparedReusedCells = zip(cellsBeforeReload, preparationCountsBeforeReload).filter { cellView, countBeforeReload in
            cellsOnScreenAfterReload.contains(ObjectIdentifier(cellView)) && cellView.preparationForReuseCount == countBeforeReload
        }
        #expect(unpreparedReusedCells.isEmpty, "\(unpreparedReusedCells.count) reused cells were not prepared for reuse")
    }

    @Test("a reload leaves one cell on each row and none anywhere else", arguments: [200, 5])
    func aReloadLeavesOneCellPerRow(rowCountAfterReload: Int) {
        let fixture = Fixture(items: Fixture.makeItems(count: 200, prefix: "First"))
        defer { fixture.tearDown() }

        fixture.replaceItems(with: Fixture.makeItems(count: rowCountAfterReload, prefix: "Second"))

        let rowsWithoutOneCell = fixture.rowViewsOnScreen().filter { rowView in
            rowView.subviews.filter { $0 is LabelCellView }.count != 1
        }
        #expect(rowsWithoutOneCell.isEmpty, "\(rowsWithoutOneCell.count) rows have no cell or more than one")
        let cellViewsInTheOutline = fixture.allCellViewsInTheOutline()
        #expect(
            cellViewsInTheOutline.count == fixture.visibleRows().count,
            "\(cellViewsInTheOutline.count) cells in the outline for \(fixture.visibleRows().count) rows on screen"
        )
    }

    @Test("reloads that reuse row views leave every row its own cell", arguments: [false, true])
    func reloadsThatReuseRowViewsLeaveEveryRowItsOwnCell(usesRowViewsOfTheirOwn: Bool) {
        let fixture = Fixture(items: Fixture.makeItems(count: 200, prefix: "First"), usesRowViewsOfTheirOwn: usesRowViewsOfTheirOwn)
        defer { fixture.tearDown() }

        var problems: [String] = []
        for (reloadIndex, rowCount) in [200, 120, 200, 7, 200].enumerated() {
            fixture.replaceItems(with: Fixture.makeItems(count: rowCount, prefix: "Reload \(reloadIndex)"))
            for row in fixture.visibleRows() {
                guard let item = fixture.outlineView.item(atRow: row) as? Item,
                      let rowView = fixture.outlineView.rowView(atRow: row, makeIfNecessary: false)
                else {
                    problems.append("reload \(reloadIndex): row \(row) has no row view")
                    continue
                }
                let cellViews = rowView.subviews.compactMap { $0 as? LabelCellView }
                if cellViews.count != 1 || cellViews.first?.titleLabel.stringValue != item.title {
                    problems.append("reload \(reloadIndex): row \(row) shows \(cellViews.map(\.titleLabel.stringValue)), not [\(item.title)]")
                }
            }
            let cellViewsInTheOutline = fixture.allCellViewsInTheOutline().count
            if cellViewsInTheOutline != fixture.visibleRows().count {
                problems.append("reload \(reloadIndex): \(cellViewsInTheOutline) cells in the outline for \(fixture.visibleRows().count) rows")
            }
        }

        #expect(problems.isEmpty, "\(problems.count) problems: \(problems.prefix(3))")
    }

    /// The rows this guards went blank on macOS 15 and earlier only; on macOS 26 and later it passes
    /// with or without the fix. After touching the reuse, run it on macOS 15.
    @Test("filtering a tree on every keystroke leaves every row its own cell", arguments: FilteringStyle.allCases, [false, true])
    func filteringATreeOnEveryKeystrokeLeavesEveryRowItsOwnCell(style: FilteringStyle, usesRowViewsOfTheirOwn: Bool) {
        let fixture = Fixture(items: Fixture.makeTree { _ in true }, usesRowViewsOfTheirOwn: usesRowViewsOfTheirOwn)
        defer { fixture.tearDown() }

        var problems: [String] = []
        for query in ["7", "", "1", "12", "2", "image 0", "", "directory 1"] {
            fixture.filterTree(by: query, style: style)
            problems += fixture.rowsWithoutTheirOwnCell().map { "filtered by \"\(query)\": \($0)" }
        }

        #expect(problems.isEmpty, "\(problems.count) problems: \(problems.prefix(3))")
    }

    @Test("reloads that come before the next layout leave every row of a tree its own cell", arguments: FilteringStyle.allCases)
    func reloadsBeforeTheNextLayoutLeaveEveryRowOfATreeItsOwnCell(style: FilteringStyle) {
        let fixture = Fixture(items: Fixture.makeTree { _ in true })
        defer { fixture.tearDown() }

        var problems: [String] = []
        for queries in [["1", "12", "2"], ["", "7"], ["image 0", "image", ""]] {
            for query in queries {
                fixture.filterTreeWithoutLayout(by: query, style: style)
            }
            fixture.layoutAndDisplay()
            problems += fixture.rowsWithoutTheirOwnCell().map { "filtered by \(queries): \($0)" }
        }

        #expect(problems.isEmpty, "\(problems.count) problems: \(problems.prefix(3))")
    }

    @Test("a cell is never handed out under another identifier")
    func aCellIsNeverHandedOutUnderAnotherIdentifier() {
        let fixture = Fixture(items: Fixture.makeItems(count: 200, prefix: "First", subtitledEvery: 3))
        defer { fixture.tearDown() }

        fixture.replaceItems(with: Fixture.makeItems(count: 200, prefix: "Second", subtitledEvery: 2))

        let rowsWithTheWrongCell = fixture.visibleRows().filter { row in
            guard let item = fixture.outlineView.item(atRow: row) as? Item else { return true }
            let cellView = fixture.outlineView.view(atColumn: 0, row: row, makeIfNecessary: false)
            return item.isSubtitled ? !(cellView is SubtitleCellView) : !(cellView is TitleCellView)
        }
        #expect(rowsWithTheWrongCell.isEmpty, "rows \(rowsWithTheWrongCell.prefix(5)) got a cell of the other kind")
    }

    @Test("scrolling still reuses the cells that scroll off")
    func scrollingStillReusesCellsAsBefore() {
        let fixture = Fixture(items: Fixture.makeItems(count: 200, prefix: "First"))
        defer { fixture.tearDown() }
        let visibleRowCount = fixture.visibleRows().count

        fixture.creationCounter.reset()
        fixture.scroll(toOriginY: fixture.scrollView.contentView.bounds.height * 3)

        #expect(fixture.creationCounter.createdCellCount < visibleRowCount / 2)
    }
}

extension StatefulOutlineViewCellReuseTests {
    enum FilteringStyle: CaseIterable {
        /// `beginFiltering()` / `endFiltering()`, the outline expanding what matches.
        case ofTheOutline
        /// `reloadData()`, the host then expanding one item after another.
        case ofTheHost
    }

    @MainActor
    final class Fixture {
        let window: NSWindow
        let scrollView: NSScrollView
        let outlineView: StatefulOutlineView
        let creationCounter = CreationCounter()
        private let dataSource: DataSource

        init(items: [Item], usesRowViewsOfTheirOwn: Bool = false) {
            let (scrollView, outlineView): (NSScrollView, StatefulOutlineView) = StatefulOutlineView.scrollableSingleColumnOutlineView()
            self.scrollView = scrollView
            self.outlineView = outlineView
            outlineView.rowHeight = 24
            scrollView.frame = NSRect(x: 0, y: 0, width: 300, height: 480)

            window = NSWindow(
                contentRect: NSRect(x: -6000, y: -6000, width: 300, height: 480),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = scrollView
            window.orderFrontRegardless()

            dataSource = DataSource(items: items, creationCounter: creationCounter, usesRowViewsOfTheirOwn: usesRowViewsOfTheirOwn)
            outlineView.dataSource = dataSource
            outlineView.delegate = dataSource
            outlineView.reloadData()
            layoutAndDisplay()
        }

        func tearDown() {
            window.orderOut(nil)
        }

        func replaceItems(with items: [Item]) {
            replaceItemsWithoutLayout(with: items)
            layoutAndDisplay()
        }

        func replaceItemsWithoutLayout(with items: [Item]) {
            dataSource.items = items
            outlineView.reloadData()
        }

        func filterTree(by query: String, style: FilteringStyle) {
            filterTreeWithoutLayout(by: query, style: style)
            layoutAndDisplay()
        }

        func filterTreeWithoutLayout(by query: String, style: FilteringStyle) {
            let items = Self.makeTree { query.isEmpty || $0.contains(query) }
            switch style {
            case .ofTheOutline:
                if query.isEmpty {
                    outlineView.endFiltering()
                } else {
                    outlineView.beginFiltering()
                }
                replaceItemsWithoutLayout(with: items)
            case .ofTheHost:
                replaceItemsWithoutLayout(with: items)
                expandOneAfterAnother(items)
            }
        }

        private func expandOneAfterAnother(_ items: [Item]) {
            for item in items where !item.children.isEmpty {
                outlineView.expandItem(item)
                expandOneAfterAnother(item.children)
            }
        }

        /// Says for every row on screen what keeps it from showing its item: no row view, no cell, a
        /// cell that is in no row or in another one, a cell two rows share, or another item's title.
        func rowsWithoutTheirOwnCell() -> [String] {
            var problems: [String] = []
            var rowsOfCells: [ObjectIdentifier: Int] = [:]
            if visibleRows().isEmpty {
                problems.append("no row is on screen")
            }
            for row in visibleRows() {
                guard let item = outlineView.item(atRow: row) as? Item,
                      let rowView = outlineView.rowView(atRow: row, makeIfNecessary: false)
                else {
                    problems.append("row \(row) has no item or no row view")
                    continue
                }
                guard let cellView = rowView.view(atColumn: 0) as? LabelCellView else {
                    problems.append("row \(row) has no cell")
                    continue
                }
                if let otherRow = rowsOfCells.updateValue(row, forKey: ObjectIdentifier(cellView)) {
                    problems.append("rows \(otherRow) and \(row) share a cell")
                }
                if cellView.superview !== rowView {
                    problems.append("the cell of row \(row) is \(cellView.superview == nil ? "in no row" : "in another row")")
                }
                if cellView.titleLabel.stringValue != item.title {
                    problems.append("row \(row) shows \(cellView.titleLabel.stringValue), not \(item.title)")
                }
            }
            return problems
        }

        func scroll(toOriginY originY: CGFloat) {
            let clipView = scrollView.contentView
            clipView.scroll(to: NSPoint(x: 0, y: originY))
            scrollView.reflectScrolledClipView(clipView)
            layoutAndDisplay()
        }

        func layoutAndDisplay() {
            outlineView.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        func visibleRows() -> Range<Int> {
            let rows = outlineView.rows(in: outlineView.visibleRect)
            return rows.location ..< rows.location + rows.length
        }

        func rowViewsOnScreen() -> [NSTableRowView] {
            visibleRows().compactMap { outlineView.rowView(atRow: $0, makeIfNecessary: false) }
        }

        func cellViewsOnScreen() -> [TitleCellView] {
            visibleRows().compactMap { outlineView.view(atColumn: 0, row: $0, makeIfNecessary: false) as? TitleCellView }
        }

        func allCellViewsInTheOutline() -> [NSView] {
            var cellViews: [NSView] = []
            var viewsToVisit: [NSView] = outlineView.subviews
            while let view = viewsToVisit.popLast() {
                if view is LabelCellView {
                    cellViews.append(view)
                } else {
                    viewsToVisit.append(contentsOf: view.subviews)
                }
            }
            return cellViews
        }

        static func makeItems(count: Int, prefix: String, subtitledEvery subtitleInterval: Int? = nil) -> [Item] {
            (0 ..< count).map { index in
                Item(title: "\(prefix) \(index)", isSubtitled: subtitleInterval.map { index % $0 == 0 } ?? false)
            }
        }

        /// Three folders of twelve directories of thirty images: the images whose titles match, and
        /// the directories and folders leading to them. Images have a kind of cell of their own.
        static func makeTree(titlesMatch: (String) -> Bool) -> [Item] {
            (0 ..< 3).compactMap { folderIndex in
                let directories = (0 ..< 12).compactMap { directoryIndex -> Item? in
                    let images = (0 ..< 30).compactMap { imageIndex -> Item? in
                        let title = "image \(folderIndex) \(directoryIndex) \(imageIndex)"
                        return titlesMatch(title) ? Item(title: title, isSubtitled: true) : nil
                    }
                    let title = "directory \(folderIndex) \(directoryIndex)"
                    return titlesMatch(title) || !images.isEmpty ? Item(title: title, children: images) : nil
                }
                let title = "folder \(folderIndex)"
                return titlesMatch(title) || !directories.isEmpty ? Item(title: title, children: directories) : nil
            }
        }
    }

    /// Equal by title, as the nodes of a tree rebuilt on every keystroke are.
    final class Item: NSObject {
        let title: String
        let isSubtitled: Bool
        let children: [Item]

        init(title: String, isSubtitled: Bool = false, children: [Item] = []) {
            self.title = title
            self.isSubtitled = isSubtitled
            self.children = children
        }

        override var hash: Int { title.hash }

        override func isEqual(_ object: Any?) -> Bool {
            (object as? Item)?.title == title
        }
    }

    final class CreationCounter {
        private(set) var createdCellCount = 0

        func countCreation() {
            createdCellCount += 1
        }

        func reset() {
            createdCellCount = 0
        }
    }

    final class DataSource: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        var items: [Item]
        private let creationCounter: CreationCounter
        private let usesRowViewsOfTheirOwn: Bool

        init(items: [Item], creationCounter: CreationCounter, usesRowViewsOfTheirOwn: Bool) {
            self.items = items
            self.creationCounter = creationCounter
            self.usesRowViewsOfTheirOwn = usesRowViewsOfTheirOwn
        }

        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            usesRowViewsOfTheirOwn ? outlineView.box.makeView(ofClass: RowView.self) : nil
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            (item as? Item)?.children.count ?? items.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            (item as? Item)?.children[index] ?? items[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            (item as? Item)?.children.isEmpty == false
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let item = item as? Item else { return nil }
            let creationCounter = creationCounter
            if item.isSubtitled {
                let cellView = outlineView.box.makeView(ofClass: SubtitleCellView.self, viewBuilder: {
                    creationCounter.countCreation()
                    return SubtitleCellView()
                })
                cellView.titleLabel.stringValue = item.title
                return cellView
            }
            let cellView = outlineView.box.makeView(ofClass: TitleCellView.self, viewBuilder: {
                creationCounter.countCreation()
                return TitleCellView()
            })
            cellView.titleLabel.stringValue = item.title
            return cellView
        }
    }

    class LabelCellView: NSTableCellView {
        let titleLabel = NSTextField(labelWithString: "")
        private(set) var preparationForReuseCount = 0

        init() {
            super.init(frame: .zero)
            addSubview(titleLabel)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            preparationForReuseCount += 1
        }
    }

    final class RowView: NSTableRowView {}
    final class TitleCellView: LabelCellView {}
    final class SubtitleCellView: LabelCellView {}
}

#endif
