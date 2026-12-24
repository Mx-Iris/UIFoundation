#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundation

@Suite("FlexibleColumnLayout", .serialized)
@MainActor
struct FlexibleColumnLayoutTests {
    enum TableKind: CaseIterable {
        case table, outline
    }

    private final class Rows: NSObject, NSTableViewDataSource, NSOutlineViewDataSource {
        let count = 3
        func numberOfRows(in tableView: NSTableView) -> Int { count }
        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { item == nil ? count : 0 }
        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { NSNumber(value: index) }
        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { false }
    }

    /// A table with the columns Name, Kind and Path, 100, 60 and 120 points wide, in a scroll view in a
    /// window.
    @MainActor
    private final class TableWindow: NSObject {
        let tableView: NSTableView
        let scrollView = NSScrollView()
        let window: NSWindow
        let rows = Rows()
        let nameColumn = TableWindow.column("Name", width: 100)
        let kindColumn = TableWindow.column("Kind", width: 60)
        let pathColumn = TableWindow.column("Path", width: 120)
        /// What the table's style leaves on either side of the columns, read before a layout touches them.
        private var margin: CGFloat = 0
        /// Every width the clip view had since `recordClipViewWidths()`.
        private(set) var clipViewWidths: [CGFloat] = []

        init(kind: TableKind, width: CGFloat = 600, style: NSTableView.Style = .inset, isInScrollView: Bool = true) {
            switch kind {
            case .table: tableView = NSTableView()
            case .outline: tableView = NSOutlineView()
            }
            tableView.style = style
            for column in [nameColumn, kindColumn, pathColumn] {
                tableView.addTableColumn(column)
            }
            if let outlineView = tableView as? NSOutlineView {
                outlineView.outlineTableColumn = nameColumn
                outlineView.dataSource = rows
            } else {
                tableView.dataSource = rows
            }
            scrollView.scrollerStyle = .overlay
            scrollView.hasVerticalScroller = true
            scrollView.hasHorizontalScroller = true
            scrollView.autohidesScrollers = true
            window = NSWindow(
                contentRect: NSRect(x: -6000, y: -6000, width: width, height: 300), styleMask: [.titled, .resizable], backing: .buffered, defer: false
            )
            super.init()
            window.isReleasedWhenClosed = false
            window.contentView = scrollView
            if isInScrollView { putTableInScrollView() }
            window.orderFrontRegardless()
            layout()
        }

        private static func column(_ title: String, width: CGFloat) -> NSTableColumn {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(title))
            column.title = title
            column.minWidth = 40
            column.maxWidth = 10_000
            column.width = width
            return column
        }

        func putTableInScrollView() {
            scrollView.documentView = tableView
            tableView.reloadData()
            layout()
            margin = tableView.rect(ofColumn: 0).minX
        }

        /// Makes the scroll bars ones that take room, and the rows as high as they can be without a
        /// vertical one: a horizontal one brings it.
        func makeRowsJustFitWithScrollBarsThatTakeRoom() throws {
            scrollView.scrollerStyle = .legacy
            let verticalScroller = try #require(scrollView.verticalScroller)
            var highestRow: CGFloat?
            for rowHeight in stride(from: CGFloat(40), to: 120, by: 1) {
                tableView.rowHeight = rowHeight
                scrollView.tile()
                layout()
                guard verticalScroller.isHidden else { break }
                highestRow = rowHeight
            }
            tableView.rowHeight = try #require(highestRow)
            scrollView.tile()
            layout()
            try #require(verticalScroller.isHidden)
        }

        func layout() {
            scrollView.layoutSubtreeIfNeeded()
        }

        /// Notes the widths of the clip view from now on, to tell that a scroll bar came and went.
        func recordClipViewWidths() {
            clipViewWidths = []
            scrollView.contentView.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(clipViewFrameDidChange(_:)), name: NSView.frameDidChangeNotification, object: scrollView.contentView
            )
        }

        @objc private func clipViewFrameDidChange(_ notification: Notification) {
            clipViewWidths.append(scrollView.contentView.frame.width)
        }

        func setWidth(_ width: CGFloat) {
            window.setContentSize(NSSize(width: width, height: 300))
            layout()
        }

        /// For a failure to say what went wrong.
        var geometry: String {
            let columnRects = tableView.tableColumns.indices.map { NSStringFromRect(tableView.rect(ofColumn: $0)) }
            return "table \(tableView.frame), clip view \(scrollView.contentView.bounds), columns \(columnRects), unused \(unusedWidth)"
        }

        /// How far the columns end before the far edge of what is in view, less the margin that the table's
        /// style leaves on both sides.
        var unusedWidth: CGFloat {
            let shownColumns = tableView.tableColumns.indices.filter { !tableView.tableColumns[$0].isHidden }
            let columnRects = shownColumns.map { tableView.rect(ofColumn: $0) }
            let columnsRect = columnRects.dropFirst().reduce(columnRects[0]) { $0.union($1) }
            return scrollView.contentView.bounds.width - columnsRect.width - 2 * margin
        }
    }

    @Test("the flexible column takes what the others leave", arguments: TableKind.allCases, [NSTableView.Style.inset, .plain, .fullWidth])
    func takesTheSpareWidth(kind: TableKind, style: NSTableView.Style) {
        let content = TableWindow(kind: kind, style: style)
        defer { content.window.close() }
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        columnLayout.setFlexibleColumn(content.nameColumn)
        #expect(columnLayout.flexibleColumn === content.nameColumn)
        #expect((CGFloat(0) ..< 1).contains(content.unusedWidth))
        // As much room on the right as on the left, whatever the style leaves.
        let columnsRect = content.tableView.rect(ofColumn: 0).union(content.tableView.rect(ofColumn: 2))
        #expect(abs(columnsRect.minX - (content.scrollView.contentView.bounds.width - columnsRect.maxX)) <= CGFloat(1), "\(content.geometry)")
        #expect(content.kindColumn.width == CGFloat(60))
        #expect(content.pathColumn.width == CGFloat(120))
    }

    @Test("it follows the width of the scroll view, both ways", arguments: TableKind.allCases)
    func followsTheScrollView(kind: TableKind) {
        let content = TableWindow(kind: kind)
        defer { content.window.close() }
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        columnLayout.setFlexibleColumn(content.kindColumn)
        for width in [900, 420, 700] as [CGFloat] {
            content.setWidth(width)
            #expect((CGFloat(0) ..< 1).contains(content.unusedWidth), "\(width)")
            #expect(content.nameColumn.width == CGFloat(100))
            #expect(content.pathColumn.width == CGFloat(120))
        }
    }

    @Test("a width the user gave it is what it grows and shrinks from", arguments: TableKind.allCases)
    func keepsTheUsersWidth(kind: TableKind) {
        let content = TableWindow(kind: kind)
        defer { content.window.close() }
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        columnLayout.setFlexibleColumn(content.nameColumn)
        content.nameColumn.width = 150
        content.layout()
        #expect(content.nameColumn.width == CGFloat(150))
        content.setWidth(700)
        #expect(content.nameColumn.width == CGFloat(250))
        content.setWidth(600)
        #expect(content.nameColumn.width == CGFloat(150))
    }

    @Test("a column that is no longer the flexible one gets its default width back", arguments: TableKind.allCases)
    func givesTheDefaultWidthBack(kind: TableKind) {
        let content = TableWindow(kind: kind)
        defer { content.window.close() }
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        columnLayout.setFlexibleColumn(content.nameColumn)
        #expect(content.nameColumn.width > CGFloat(100))
        content.pathColumn.width = 90
        columnLayout.setFlexibleColumn(content.pathColumn, defaultWidth: 90)
        #expect(content.nameColumn.width == CGFloat(100))
        #expect((CGFloat(0) ..< 1).contains(content.unusedWidth))
        columnLayout.setFlexibleColumn(nil)
        #expect(content.pathColumn.width == CGFloat(90))
        #expect(columnLayout.flexibleColumn == nil)
    }

    @Test("but keeps the one the user gave it", arguments: TableKind.allCases)
    func leavesTheUsersWidthToAFormerFlexibleColumn(kind: TableKind) {
        let content = TableWindow(kind: kind)
        defer { content.window.close() }
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        columnLayout.setFlexibleColumn(content.nameColumn)
        content.nameColumn.width = 180
        columnLayout.setFlexibleColumn(content.pathColumn)
        #expect(content.nameColumn.width == CGFloat(180))
    }

    @Test("a width other than its default is the user's from the start, and stays when it is flexible no more", arguments: TableKind.allCases)
    func keepsTheWidthTheUserGaveItBefore(kind: TableKind) {
        let content = TableWindow(kind: kind)
        defer { content.window.close() }
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        content.pathColumn.width = 180
        columnLayout.setFlexibleColumn(content.pathColumn, defaultWidth: 120)
        #expect(content.pathColumn.width == CGFloat(180))
        content.setWidth(700)
        #expect(content.pathColumn.width == CGFloat(280))
        columnLayout.setFlexibleColumn(content.nameColumn)
        #expect(content.pathColumn.width == CGFloat(280))
        // And again when it comes back.
        columnLayout.setFlexibleColumn(content.pathColumn, defaultWidth: 120)
        #expect(content.pathColumn.width == CGFloat(280))
    }

    @Test("an update shares the width out again after columns were hidden, shown and added", arguments: TableKind.allCases)
    func updatesForOtherColumns(kind: TableKind) {
        let content = TableWindow(kind: kind)
        defer { content.window.close() }
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        columnLayout.setFlexibleColumn(content.nameColumn)
        for isHidden in [true, false] {
            content.pathColumn.isHidden = isHidden
            columnLayout.update()
            #expect((CGFloat(0) ..< 1).contains(content.unusedWidth), "\(isHidden)")
        }
        let sizeColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Size"))
        sizeColumn.width = 70
        content.tableView.addTableColumn(sizeColumn)
        columnLayout.update()
        #expect((CGFloat(0) ..< 1).contains(content.unusedWidth))
        #expect(sizeColumn.width == CGFloat(70))
        #expect(!sizeColumn.resizingMask.contains(.autoresizingMask))
    }

    @Test("a flexible column that is hidden or taken out is left alone", arguments: TableKind.allCases)
    func leavesAHiddenFlexibleColumnAlone(kind: TableKind) {
        let content = TableWindow(kind: kind)
        defer { content.window.close() }
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        columnLayout.setFlexibleColumn(content.pathColumn)
        let fittedWidth = content.pathColumn.width
        content.pathColumn.isHidden = true
        columnLayout.update()
        columnLayout.update()
        #expect(content.pathColumn.width == fittedWidth)
        content.pathColumn.isHidden = false
        columnLayout.update()
        #expect((CGFloat(0) ..< 1).contains(content.unusedWidth))

        content.tableView.removeTableColumn(content.pathColumn)
        columnLayout.update()
        #expect(content.nameColumn.width == CGFloat(100))
        #expect(content.kindColumn.width == CGFloat(60))
    }

    @Test("where its minimum width does not fit, the others keep theirs and the table scrolls sideways", arguments: TableKind.allCases)
    func scrollsWhereTheColumnsDoNotFit(kind: TableKind) {
        let content = TableWindow(kind: kind, width: 200)
        defer { content.window.close() }
        content.nameColumn.minWidth = 80
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        columnLayout.setFlexibleColumn(content.nameColumn)
        content.layout()
        #expect(content.nameColumn.width == CGFloat(80))
        #expect(content.kindColumn.width == CGFloat(60))
        #expect(content.pathColumn.width == CGFloat(120))
        #expect(content.tableView.frame.width > content.scrollView.contentView.bounds.width)
    }

    @Test("it makes room for a scroll bar that takes some", arguments: TableKind.allCases)
    func makesRoomForAScrollBar(kind: TableKind) {
        let content = TableWindow(kind: kind)
        defer { content.window.close() }
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        columnLayout.setFlexibleColumn(content.nameColumn)
        let widthWithoutScrollBar = content.nameColumn.width
        content.scrollView.autohidesScrollers = false
        content.scrollView.scrollerStyle = .legacy
        content.scrollView.tile()
        content.layout()
        #expect(content.nameColumn.width < widthWithoutScrollBar)
        #expect((CGFloat(0) ..< 1).contains(content.unusedWidth))
    }

    @Test("an update right after another column got a little wider does not mistake where the columns are", arguments: TableKind.allCases, [
        NSUserInterfaceLayoutDirection.leftToRight, .rightToLeft,
    ])
    func updatesBeforeTheTableIsLaidOut(kind: TableKind, direction: NSUserInterfaceLayoutDirection) {
        let content = TableWindow(kind: kind)
        defer { content.window.close() }
        content.tableView.userInterfaceLayoutDirection = direction
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        columnLayout.setFlexibleColumn(content.nameColumn)
        content.layout()
        for _ in 0 ..< 3 {
            content.kindColumn.width += 6
            columnLayout.update()
            #expect((CGFloat(0) ..< 1).contains(content.unusedWidth), "\(content.geometry)")
        }
        content.layout()
        #expect(content.tableView.frame.width <= content.scrollView.contentView.bounds.width, "\(content.geometry)")
    }

    @Test("scroll bars that come and go while it fits leave no gap", arguments: TableKind.allCases)
    func settlesAfterScrollBarsWent(kind: TableKind) throws {
        let content = TableWindow(kind: kind)
        defer { content.window.close() }
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        columnLayout.setFlexibleColumn(content.nameColumn)
        try content.makeRowsJustFitWithScrollBarsThatTakeRoom()
        #expect((CGFloat(0) ..< 1).contains(content.unusedWidth), "\(content.geometry)")
        // Wider than there is room for: the horizontal scroll bar comes, and with it the vertical one.
        let clipViewWidth = content.scrollView.contentView.frame.width
        content.recordClipViewWidths()
        content.kindColumn.width += 60
        content.scrollView.tile()
        content.layout()
        #expect(content.clipViewWidths.contains { $0 < clipViewWidth }, "no scroll bar came: \(content.clipViewWidths)")
        #expect((CGFloat(0) ..< 1).contains(content.unusedWidth), "\(content.geometry)")
        #expect(content.kindColumn.width == CGFloat(120))
    }

    @Test("a default width that brings scroll bars is given back whole", arguments: TableKind.allCases)
    func givesAWideDefaultWidthBack(kind: TableKind) throws {
        let content = TableWindow(kind: kind)
        defer { content.window.close() }
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        content.nameColumn.width = 520
        columnLayout.setFlexibleColumn(content.nameColumn, defaultWidth: 520)
        try content.makeRowsJustFitWithScrollBarsThatTakeRoom()
        #expect(content.nameColumn.width < CGFloat(520))
        let clipViewWidth = content.scrollView.contentView.frame.width
        content.recordClipViewWidths()
        columnLayout.setFlexibleColumn(content.pathColumn)
        #expect(content.nameColumn.width == CGFloat(520))
        content.layout()
        #expect(content.nameColumn.width == CGFloat(520))
        #expect(content.clipViewWidths.contains { $0 < clipViewWidth }, "no scroll bar came: \(content.clipViewWidths)")
    }

    @Test("the table may get its scroll view later", arguments: TableKind.allCases)
    func findsAScrollViewThatComesLater(kind: TableKind) {
        let content = TableWindow(kind: kind, isInScrollView: false)
        defer { content.window.close() }
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        columnLayout.setFlexibleColumn(content.nameColumn)
        #expect(content.nameColumn.width == CGFloat(100))
        content.putTableInScrollView()
        content.layout()
        columnLayout.update()
        #expect((CGFloat(0) ..< 1).contains(content.unusedWidth))
        content.setWidth(800)
        #expect((CGFloat(0) ..< 1).contains(content.unusedWidth))
    }

    @Test("AppKit no longer resizes the columns by itself", arguments: TableKind.allCases)
    func turnsOffAutomaticWidths(kind: TableKind) {
        let content = TableWindow(kind: kind)
        defer { content.window.close() }
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        #expect(content.tableView.columnAutoresizingStyle == .noColumnAutoresizing)
        #expect(content.tableView.tableColumns.allSatisfy { !$0.resizingMask.contains(.autoresizingMask) && $0.resizingMask.contains(.userResizingMask) })
        if let outlineView = content.tableView as? NSOutlineView {
            #expect(!outlineView.autoresizesOutlineColumn)
        }
        // Without a flexible column nothing moves.
        content.setWidth(900)
        #expect(content.tableView.tableColumns.map(\.width) == [100, 60, 120] as [CGFloat])
        #expect(columnLayout.flexibleColumn == nil)
    }

    @Test("it holds from right to left as well", arguments: TableKind.allCases)
    func fitsFromRightToLeft(kind: TableKind) {
        let content = TableWindow(kind: kind)
        defer { content.window.close() }
        content.tableView.userInterfaceLayoutDirection = .rightToLeft
        let columnLayout = FlexibleColumnLayout(tableView: content.tableView)
        columnLayout.setFlexibleColumn(content.nameColumn)
        #expect((CGFloat(0) ..< 1).contains(content.unusedWidth), "\(content.geometry)")
        content.setWidth(750)
        #expect((CGFloat(0) ..< 1).contains(content.unusedWidth), "\(content.geometry)")
        content.setWidth(500)
        #expect((CGFloat(0) ..< 1).contains(content.unusedWidth), "\(content.geometry)")
    }

    @Test("the layout does not keep the table")
    func doesNotKeepTheTable() {
        let columnLayout = autoreleasepool {
            let tableView = NSTableView()
            let columnLayout = FlexibleColumnLayout(tableView: tableView)
            #expect(columnLayout.tableView === tableView)
            return columnLayout
        }
        #expect(columnLayout.tableView == nil)
        columnLayout.update()
    }
}

#endif
