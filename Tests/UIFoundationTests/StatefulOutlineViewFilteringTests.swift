#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Foundation
import Testing
import UIFoundation

@Suite("StatefulOutlineViewFiltering", .serialized)
@MainActor
struct StatefulOutlineViewFilteringTests {
    @Test("a reload while filtering expands every row")
    func aReloadWhileFilteringExpandsEveryRow() {
        let fixture = Fixture()

        fixture.outlineView.beginFiltering()
        fixture.outlineView.reloadData()

        let collapsedNodes = fixture.allNodesWithChildren.filter { !fixture.outlineView.isItemExpanded($0) }
        #expect(collapsedNodes.isEmpty)
    }

    @Test("ending filtering restores the exact rows expanded before filtering")
    func endingFilteringRestoresTheRowsExpandedBeforeIt() {
        let fixture = Fixture()
        let nodesExpandedBeforeFiltering = [fixture.parents[1], fixture.parents[3], fixture.parents[8]]
        for node in nodesExpandedBeforeFiltering {
            fixture.outlineView.expandItem(node)
        }

        fixture.filterAndEndFiltering()

        let expandedNodes = fixture.allNodesWithChildren.filter { fixture.outlineView.isItemExpanded($0) }
        #expect(expandedNodes.map(\.title) == nodesExpandedBeforeFiltering.map(\.title))
    }

    @Test("ending filtering collapses all rows when nothing was expanded before filtering and nothing was selected")
    func endingFilteringCollapsesAllRowsWhenNothingWasExpandedBeforeFiltering() {
        let fixture = Fixture()
        #expect(fixture.allNodesWithChildren.allSatisfy { !fixture.outlineView.isItemExpanded($0) })

        fixture.filterAndEndFiltering()

        let expandedNodes = fixture.allNodesWithChildren.filter { fixture.outlineView.isItemExpanded($0) }
        #expect(expandedNodes.isEmpty, "\(expandedNodes.count) rows stayed expanded after filtering ended")
    }

    @Test("starting filtering again while pendingRestore cancels the restore and preserves the original expansion state")
    func beginFilteringDuringPendingRestorePreservesOriginalExpansion() throws {
        let fixture = Fixture()
        let originallyExpanded = fixture.parents[1]
        fixture.outlineView.expandItem(originallyExpanded)

        fixture.outlineView.beginFiltering()
        fixture.outlineView.reloadData()
        let selectedDuringFirstFilter = fixture.parents[4].children[0].children[1]
        let rowDuringFirstFilter = fixture.outlineView.row(forItem: selectedDuringFirstFilter)
        try #require(rowDuringFirstFilter >= 0)
        fixture.outlineView.selectRowIndexes(IndexSet(integer: rowDuringFirstFilter), byExtendingSelection: false)

        // End filtering (enters .pendingRestore), then immediately begin filtering again before
        // any reload arrives.
        fixture.outlineView.endFiltering()
        fixture.outlineView.beginFiltering()
        fixture.outlineView.reloadData()

        // Should still be expanded for the second filter pass rather than collapsed by a stale restore.
        let collapsedDuringSecondFilter = fixture.allNodesWithChildren.filter { !fixture.outlineView.isItemExpanded($0) }
        #expect(collapsedDuringSecondFilter.isEmpty)

        // Clear selection during the second filter and end filtering; only `originallyExpanded`
        // should remain open (the canceled first-filter selection's ancestors must not leak).
        fixture.outlineView.deselectAll(nil)
        fixture.outlineView.endFiltering()
        fixture.outlineView.reloadData()

        let expandedAfterSecondFilter = fixture.allNodesWithChildren.filter { fixture.outlineView.isItemExpanded($0) }
        #expect(expandedAfterSecondFilter.map(\.title) == [originallyExpanded.title])
    }

    @Test("ending filtering restores nested expanded rows")
    func endingFilteringRestoresNestedExpandedRows() {
        let fixture = Fixture()
        let parent = fixture.parents[2]
        let nestedNode = parent.children[0]
        fixture.outlineView.expandItem(parent)
        fixture.outlineView.expandItem(nestedNode)

        fixture.filterAndEndFiltering()

        #expect(fixture.outlineView.isItemExpanded(nestedNode))
    }

    @Test("ending filtering collapses rows under a row collapsed during filtering that comes back expanded")
    func endingFilteringCollapsesRowsUnderCollapsedExpandedRow() {
        let fixture = Fixture()
        let parent = fixture.parents[6]
        let nestedNode = parent.children[0]
        fixture.outlineView.expandItem(parent)
        fixture.outlineView.beginFiltering()
        fixture.outlineView.reloadData()
        fixture.outlineView.collapseItem(parent)

        fixture.outlineView.endFiltering()
        fixture.outlineView.reloadData()

        #expect(fixture.outlineView.isItemExpanded(parent))
        #expect(!fixture.outlineView.isItemExpanded(nestedNode))
    }

    @Test("ending filtering leaves collapsed rows under a row collapsed during filtering that stays collapsed")
    func endingFilteringCollapsesRowsUnderCollapsedRow() {
        let fixture = Fixture()
        let parent = fixture.parents[7]
        let nestedNode = parent.children[0]
        fixture.outlineView.beginFiltering()
        fixture.outlineView.reloadData()
        fixture.outlineView.collapseItem(parent)

        fixture.outlineView.endFiltering()
        fixture.outlineView.reloadData()
        fixture.outlineView.expandItem(parent)

        #expect(!fixture.outlineView.isItemExpanded(nestedNode))
    }

    @Test("ending filtering restores the selected item and its ancestor chain")
    func endingFilteringRestoresTheSelection() throws {
        let fixture = Fixture()
        fixture.outlineView.beginFiltering()
        fixture.outlineView.reloadData()
        let selectedNode = fixture.parents[4].children[0].children[1]
        let rowWhileFiltering = fixture.outlineView.row(forItem: selectedNode)
        try #require(rowWhileFiltering >= 0)
        fixture.outlineView.selectRowIndexes(IndexSet(integer: rowWhileFiltering), byExtendingSelection: false)

        fixture.outlineView.endFiltering()
        fixture.outlineView.reloadData()

        let selectedItem = fixture.outlineView.item(atRow: fixture.outlineView.selectedRow) as? Node
        #expect(selectedItem === selectedNode)
    }

    @Test("restoring expansion from autosave expands nested rows regardless of persisted order", arguments: [false, true])
    func restoringFromAutosaveExpandsNestedItems(isNestedRowPersistedFirst: Bool) {
        let fixture = Fixture()
        let autosaveName = "StatefulOutlineViewFilteringTests-\(UUID().uuidString)"
        let userDefaultsKey = "NSOutlineView Items \(autosaveName)"
        defer { UserDefaults.standard.removeObject(forKey: userDefaultsKey) }
        let parent = fixture.parents[5]
        let nestedNode = parent.children[0]
        let persistedTitles = isNestedRowPersistedFirst ? [nestedNode.title, parent.title] : [parent.title, nestedNode.title]
        UserDefaults.standard.set(persistedTitles, forKey: userDefaultsKey)
        let nodesByTitle = Dictionary(uniqueKeysWithValues: fixture.allNodes.map { ($0.title, $0) })
        fixture.outlineView.persistentObjectForExpansion = { ($0 as? Node)?.title }
        fixture.outlineView.itemForExpansionPersistentObject = { nodesByTitle[$0] }
        fixture.outlineView.expansionAutosaveName = autosaveName

        fixture.outlineView.restoreExpansionFromAutosave()

        #expect(fixture.outlineView.isItemExpanded(parent))
        #expect(fixture.outlineView.isItemExpanded(nestedNode))
    }

    @Test("preservesSelectedItemAcrossReloads tracks the same item when rows are inserted above it and clears selection if removed")
    func preservesSelectedItemAcrossReloads() throws {
        let fixture = Fixture()
        fixture.outlineView.preservesSelectedItemAcrossReloads = true
        let targetNode = fixture.parents[3]
        fixture.outlineView.selectRowIndexes(IndexSet(integer: 3), byExtendingSelection: false)
        // Materialize the outline's row cache before mutating the data source, matching a displayed
        // outline where the user selected a visible row.
        try #require((fixture.outlineView.item(atRow: 3) as? Node) === targetNode)

        fixture.prependParent(Node(title: "Inserted Above", children: []))
        fixture.outlineView.reloadData()

        #expect(fixture.outlineView.selectedRow == 4)
        #expect((fixture.outlineView.item(atRow: fixture.outlineView.selectedRow) as? Node) === targetNode)

        fixture.removeParent(targetNode)
        fixture.outlineView.reloadData()
        #expect(fixture.outlineView.selectedRow == -1)
    }

    @Test("keyDownHandler receives key presses before outline handling")
    func keyDownHandlerInterceptsEvents() throws {
        let outlineView = StatefulOutlineView()
        var offeredKeyCodes: [UInt16] = []
        outlineView.keyDownHandler = { event in
            offeredKeyCodes.append(event.keyCode)
            return event.box.isReturnKeyPress
        }

        let returnEvent = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: 36
        ))
        outlineView.keyDown(with: returnEvent)

        #expect(offeredKeyCodes == [36])
    }
}

extension StatefulOutlineViewFilteringTests {
    @MainActor
    final class Fixture {
        let outlineView: StatefulOutlineView
        private(set) var parents: [Node]
        private let dataSource: DataSource

        init() {
            parents = (0 ..< 20).map { parentIndex in
                Node(
                    title: "Parent \(parentIndex)",
                    children: (0 ..< 3).map { childIndex in
                        Node(
                            title: "Child \(parentIndex).\(childIndex)",
                            children: childIndex == 0
                                ? (0 ..< 2).map { Node(title: "Grandchild \(parentIndex).\(childIndex).\($0)", children: []) }
                                : []
                        )
                    }
                )
            }
            outlineView = StatefulOutlineView()
            let column = NSTableColumn(identifier: .init("primary"))
            outlineView.addTableColumn(column)
            outlineView.outlineTableColumn = column
            dataSource = DataSource(parents: parents)
            outlineView.dataSource = dataSource
            outlineView.reloadData()
        }

        func prependParent(_ node: Node) {
            parents.insert(node, at: 0)
            dataSource.parents = parents
        }

        func removeParent(_ node: Node) {
            parents.removeAll { $0 === node }
            dataSource.parents = parents
        }

        var allNodes: [Node] {
            var nodes: [Node] = []
            var nodesToVisit = Array(parents.reversed())
            while let node = nodesToVisit.popLast() {
                nodes.append(node)
                nodesToVisit.append(contentsOf: node.children.reversed())
            }
            return nodes
        }

        var allNodesWithChildren: [Node] {
            allNodes.filter { !$0.children.isEmpty }
        }

        func filterAndEndFiltering() {
            outlineView.beginFiltering()
            outlineView.reloadData()
            outlineView.endFiltering()
            outlineView.reloadData()
        }
    }

    final class Node: NSObject {
        let title: String
        let children: [Node]

        init(title: String, children: [Node]) {
            self.title = title
            self.children = children
        }
    }

    final class DataSource: NSObject, NSOutlineViewDataSource {
        var parents: [Node]

        init(parents: [Node]) {
            self.parents = parents
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            (item as? Node)?.children.count ?? parents.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            (item as? Node)?.children[index] ?? parents[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            !((item as? Node)?.children.isEmpty ?? true)
        }
    }
}

#endif
