#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundation

@Suite("StatefulOutlineView expandItems")
@MainActor
struct StatefulOutlineViewExpandItemsTests {
    @Test("nested items open together, one row update per level, regardless of input order")
    func expandItemsExpandsNestedItemsInOneRowUpdatePerLevel() {
        let tree = ExpansionTree()
        let outlineView = makeOutlineView(showing: tree)

        let rowUpdatesBefore = outlineView.rowUpdateCount
        outlineView.expandItems([tree.nestedBundles, tree.current, tree.resources, tree.versions, tree.framework])

        #expect(outlineView.rowUpdateCount - rowUpdatesBefore == 4)
        #expect(outlineView.isItemExpanded(tree.framework))
        #expect(outlineView.isItemExpanded(tree.versions))
        #expect(outlineView.isItemExpanded(tree.resources))
        #expect(outlineView.isItemExpanded(tree.current))
        #expect(outlineView.isItemExpanded(tree.nestedBundles))
        #expect(outlineView.isItemExpanded(tree.nestedBundle) == false)
        #expect(visibleIdentifiers(in: outlineView) == [
            "framework", "versions", "current", "binary", "nestedBundles", "nestedBundle", "resources", "resourceBinary",
        ])
        withExtendedLifetime(tree) {}
    }

    @Test("siblings on the same level open in a single row update")
    func expandItemsExpandsSiblingsInOneRowUpdate() {
        let tree = ExpansionTree()
        let outlineView = makeOutlineView(showing: tree)
        let rowUpdatesBefore = outlineView.rowUpdateCount

        outlineView.expandItems([tree.framework, tree.versions, tree.resources])

        #expect(outlineView.isItemExpanded(tree.versions))
        #expect(outlineView.isItemExpanded(tree.resources))
        #expect(outlineView.rowUpdateCount - rowUpdatesBefore == 2)
        withExtendedLifetime(tree) {}
    }

    @Test("an item beneath a collapsed unrequested ancestor or outside the tree is skipped")
    func expandItemsSkipsItemsNotInTheTree() {
        let tree = ExpansionTree()
        let outlineView = makeOutlineView(showing: tree)
        let strangerItem = ExpansionTreeItem("stranger", children: [ExpansionTreeItem("strangerChild")])

        outlineView.expandItems([tree.framework, tree.current, strangerItem])

        #expect(outlineView.isItemExpanded(tree.framework))
        #expect(outlineView.isItemExpanded(tree.versions) == false)
        #expect(visibleIdentifiers(in: outlineView) == ["framework", "versions", "resources"])
        withExtendedLifetime(tree) {}
    }

    private func makeOutlineView(showing tree: ExpansionTree) -> RowUpdateCountingOutlineView {
        let outlineView = RowUpdateCountingOutlineView()
        let column = NSTableColumn(identifier: .init("primary"))
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.dataSource = tree.dataSource
        outlineView.reloadData()
        return outlineView
    }

    private func visibleIdentifiers(in outlineView: NSOutlineView) -> [String] {
        (0 ..< outlineView.numberOfRows).compactMap { (outlineView.item(atRow: $0) as? ExpansionTreeItem)?.identifier }
    }
}

private final class RowUpdateCountingOutlineView: StatefulOutlineView {
    private(set) var rowUpdateCount = 0

    override func beginUpdates() {
        rowUpdateCount += 1
        super.beginUpdates()
    }
}

private final class ExpansionTree {
    let nestedBundle = ExpansionTreeItem("nestedBundle", children: [ExpansionTreeItem("nestedBinary")])
    let nestedBundles: ExpansionTreeItem
    let current: ExpansionTreeItem
    let versions: ExpansionTreeItem
    let resources = ExpansionTreeItem("resources", children: [ExpansionTreeItem("resourceBinary")])
    let framework: ExpansionTreeItem
    let dataSource: ExpansionTreeDataSource

    init() {
        nestedBundles = ExpansionTreeItem("nestedBundles", children: [nestedBundle])
        current = ExpansionTreeItem("current", children: [ExpansionTreeItem("binary"), nestedBundles])
        versions = ExpansionTreeItem("versions", children: [current])
        framework = ExpansionTreeItem("framework", children: [versions, resources])
        dataSource = ExpansionTreeDataSource(roots: [framework])
    }
}

private final class ExpansionTreeItem: NSObject {
    let identifier: String
    let children: [ExpansionTreeItem]

    init(_ identifier: String, children: [ExpansionTreeItem] = []) {
        self.identifier = identifier
        self.children = children
    }
}

private final class ExpansionTreeDataSource: NSObject, NSOutlineViewDataSource {
    private let roots: [ExpansionTreeItem]

    init(roots: [ExpansionTreeItem]) {
        self.roots = roots
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let treeItem = item as? ExpansionTreeItem else { return roots.count }
        return treeItem.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let treeItem = item as? ExpansionTreeItem else { return roots[index] }
        return treeItem.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let treeItem = item as? ExpansionTreeItem else { return false }
        return !treeItem.children.isEmpty
    }
}

#endif
