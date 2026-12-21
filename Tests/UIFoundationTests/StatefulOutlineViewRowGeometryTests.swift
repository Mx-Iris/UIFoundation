#if canImport(AppKit) && !targetEnvironment(macCatalyst) && AppleInternal

import AppKit
import Foundation
import Testing
import UIFoundation

@Suite("StatefulOutlineViewRowGeometry", .serialized)
@MainActor
struct StatefulOutlineViewRowGeometryTests {
    @Test("setting or reassigning delegate keeps row height estimation turned off")
    func reassigningDelegateKeepsEstimationOff() {
        let fixture = Fixture()
        defer { fixture.tearDown() }

        #expect(fixture.outlineView.box.estimatesRowHeights == false)

        let replacementDelegate = SecondaryDelegate(source: fixture.dataSource)
        fixture.outlineView.delegate = replacementDelegate
        #expect(fixture.outlineView.box.estimatesRowHeights == false)
        withExtendedLifetime(replacementDelegate) {}
    }

    @Test("a reload far down a sectioned source-list outline draws no row over another")
    func reloadFarDownDrawsNoRowOverAnother() {
        let fixture = Fixture()
        defer { fixture.tearDown() }

        var overlaps: [String] = []
        for originY in stride(from: CGFloat(17000), through: 27000, by: 500) {
            fixture.scroll(toOriginY: originY)
            fixture.reloadData()
            fixture.scroll(toOriginY: originY + 100)
            overlaps += fixture.overlappingRowViewPairs().map { pair in "reload at y \(Int(originY)): \(pair)" }
        }

        #expect(overlaps.isEmpty, "\(overlaps.count) pairs of rows drawn over each other: \(overlaps.prefix(3))")
    }

    @Test(
        "expanding a nested node after jumping far down draws no row over another",
        arguments: [CGFloat(26500), CGFloat(27000), CGFloat(27500), CGFloat(28000)]
    )
    func expansionAfterJumpFarDownDrawsNoRowOverAnother(originY: CGFloat) throws {
        let fixture = Fixture()
        defer { fixture.tearDown() }

        fixture.scroll(toOriginY: originY)
        let node = try #require(fixture.visibleNodeWithNestedTypes())
        let rowCountBeforeExpanding = fixture.outlineView.numberOfRows
        fixture.outlineView.expandItem(node)
        fixture.layoutAndDisplay()
        try #require(fixture.outlineView.numberOfRows == rowCountBeforeExpanding + node.children.count)
        fixture.scroll(toOriginY: originY - 100)

        let overlaps = fixture.overlappingRowViewPairs()
        #expect(overlaps.isEmpty, "\(overlaps.count) pairs of rows drawn over each other after expanding \(node.title): \(overlaps.prefix(3))")
    }
}

extension StatefulOutlineViewRowGeometryTests {
    @MainActor
    final class Fixture {
        let window: NSWindow
        let scrollView: NSScrollView
        let outlineView: StatefulOutlineView
        let dataSource: DataSource

        init() {
            let (scrollView, outlineView): (NSScrollView, StatefulOutlineView) = StatefulOutlineView.scrollableSingleColumnOutlineView()
            self.scrollView = scrollView
            self.outlineView = outlineView
            outlineView.style = .sourceList
            outlineView.rowHeight = 24
            scrollView.frame = NSRect(x: 0, y: 0, width: 300, height: 680)

            window = NSWindow(
                contentRect: NSRect(x: -6000, y: -6000, width: 300, height: 680),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = scrollView
            window.orderFrontRegardless()

            dataSource = DataSource(sections: Self.makeSections())
            outlineView.dataSource = dataSource
            outlineView.delegate = dataSource
            outlineView.reloadData()
            for section in dataSource.sections {
                outlineView.expandItem(section)
            }
            layoutAndDisplay()
        }

        func tearDown() {
            window.orderOut(nil)
        }

        func reloadData() {
            outlineView.reloadData()
            layoutAndDisplay()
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

        func visibleNodeWithNestedTypes() -> Node? {
            let visibleRows = outlineView.rows(in: outlineView.visibleRect)
            return (visibleRows.location + 5 ..< visibleRows.location + visibleRows.length).lazy
                .compactMap { row in self.outlineView.item(atRow: row) as? Node }
                .first { node in !node.children.isEmpty }
        }

        func overlappingRowViewPairs() -> [String] {
            let rowViews = outlineView.subviews
                .compactMap { $0 as? NSTableRowView }
                .filter { rowView in !rowView.isHidden && rowView.alphaValue > 0.01 && !rowView.isFloating }
            var pairs: [String] = []
            for firstIndex in rowViews.indices {
                for secondIndex in rowViews.indices where secondIndex > firstIndex {
                    let overlap = rowViews[firstIndex].frame.intersection(rowViews[secondIndex].frame)
                    if overlap.height > 1, overlap.width > 1 {
                        pairs.append("\(title(of: rowViews[firstIndex])) / \(title(of: rowViews[secondIndex]))")
                    }
                }
            }
            return pairs
        }

        private func title(of rowView: NSTableRowView) -> String {
            let cellView = rowView.subviews.lazy.compactMap { $0 as? TitleCellView }.first
            return cellView?.titleLabel.stringValue ?? "<no cell>"
        }

        private static func makeSections() -> [Section] {
            let sectionSizes = [700, 250, 45, 60, 25, 70, 3, 12, 18]
            return sectionSizes.enumerated().map { sectionIndex, nodeCount in
                Section(
                    title: "Section \(sectionIndex)",
                    nodes: (0 ..< nodeCount).map { nodeIndex in
                        let hasNestedTypes = sectionIndex >= 2 && nodeIndex % 10 == 0
                        let nestedTypes = hasNestedTypes
                            ? (0 ..< 4).map { nestedIndex in Node(title: "Nested \(sectionIndex).\(nodeIndex).\(nestedIndex)") }
                            : []
                        return Node(title: "Type \(sectionIndex).\(nodeIndex)", children: nestedTypes)
                    }
                )
            }
        }
    }

    final class Section: NSObject {
        let title: String
        let nodes: [Node]

        init(title: String, nodes: [Node]) {
            self.title = title
            self.nodes = nodes
        }
    }

    final class Node: NSObject {
        let title: String
        let children: [Node]

        init(title: String, children: [Node] = []) {
            self.title = title
            self.children = children
        }
    }

    final class DataSource: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        let sections: [Section]

        init(sections: [Section]) {
            self.sections = sections
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            if let section = item as? Section {
                return section.nodes.count
            }
            if let node = item as? Node {
                return node.children.count
            }
            return sections.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            if let section = item as? Section {
                return section.nodes[index]
            }
            if let node = item as? Node {
                return node.children[index]
            }
            return sections[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            if item is Section {
                return true
            }
            if let node = item as? Node {
                return !node.children.isEmpty
            }
            return false
        }

        func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
            item is Section
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            let cellView = outlineView.box.makeView(ofClass: TitleCellView.self)
            cellView.titleLabel.stringValue = (item as? Section)?.title ?? (item as? Node)?.title ?? ""
            return cellView
        }
    }

    final class SecondaryDelegate: NSObject, NSOutlineViewDelegate {
        private let source: DataSource

        init(source: DataSource) {
            self.source = source
        }

        func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
            source.outlineView(outlineView, isGroupItem: item)
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            source.outlineView(outlineView, viewFor: tableColumn, item: item)
        }
    }

    final class TitleCellView: NSTableCellView {
        let titleLabel = NSTextField(labelWithString: "")

        init() {
            super.init(frame: .zero)
            addSubview(titleLabel)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }
}

#endif
