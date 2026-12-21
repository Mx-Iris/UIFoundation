#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Foundation
import Testing
import UIFoundation

@Suite("StatefulOutlineViewAutosave", .serialized)
@MainActor
struct StatefulOutlineViewAutosaveTests {
    @Test("an expand-all burst coalesces into a single persist walk")
    func expandAllBurstCoalescesIntoOneWalk() async throws {
        let parentCount = 60
        let dataSource = OutlineTreeDataSource(parentCount: parentCount)
        let outlineView = makeOutlineView(dataSource: dataSource)

        let autosaveName = "StatefulOutlineViewAutosaveTests-\(UUID().uuidString)"
        let userDefaultsKey = "NSOutlineView Items \(autosaveName)"
        defer { UserDefaults.standard.removeObject(forKey: userDefaultsKey) }

        outlineView.persistentObjectForExpansion = { item in
            (item as? OutlineTreeItem)?.identifier
        }
        outlineView.expansionAutosaveName = autosaveName
        outlineView.reloadData()

        outlineView.expandItem(nil, expandChildren: true)
        #expect(outlineView.numberOfRows == parentCount * 2)
        #expect(outlineView.expansionAutosavePersistCount == 0)

        let flushed = try await pollUntil(timeout: .seconds(5)) {
            outlineView.expansionAutosavePersistCount > 0
        }
        #expect(flushed, "coalesced persist never ran")

        try await Task.sleep(for: .milliseconds(200))
        #expect(outlineView.expansionAutosavePersistCount <= 2)

        let persistedIdentifiers = UserDefaults.standard.array(forKey: userDefaultsKey) as? [String] ?? []
        #expect(Set(persistedIdentifiers) == Set(dataSource.parents.map(\.identifier)))
    }

    @Test("a collapse after the flush persists the removal")
    func collapsePersistsRemoval() async throws {
        let parentCount = 8
        let dataSource = OutlineTreeDataSource(parentCount: parentCount)
        let outlineView = makeOutlineView(dataSource: dataSource)

        let autosaveName = "StatefulOutlineViewAutosaveTests-\(UUID().uuidString)"
        let userDefaultsKey = "NSOutlineView Items \(autosaveName)"
        defer { UserDefaults.standard.removeObject(forKey: userDefaultsKey) }

        outlineView.persistentObjectForExpansion = { item in
            (item as? OutlineTreeItem)?.identifier
        }
        outlineView.expansionAutosaveName = autosaveName
        outlineView.reloadData()

        outlineView.expandItem(nil, expandChildren: true)
        let allPersisted = try await pollUntil(timeout: .seconds(5)) {
            let persisted = UserDefaults.standard.array(forKey: userDefaultsKey) as? [String] ?? []
            return Set(persisted) == Set(dataSource.parents.map(\.identifier))
        }
        #expect(allPersisted, "initial expand-all never persisted")

        let collapsedParent = dataSource.parents[0]
        outlineView.collapseItem(collapsedParent)
        let removalPersisted = try await pollUntil(timeout: .seconds(5)) {
            let persisted = UserDefaults.standard.array(forKey: userDefaultsKey) as? [String] ?? []
            return !persisted.isEmpty && !persisted.contains(collapsedParent.identifier)
        }
        #expect(removalPersisted, "collapse never persisted the removal")
    }

    @Test("a tree replacement via reloadData between expand and flush does not wipe persisted state")
    func treeReplacedByReloadDataBeforeFlushKeepsPersistedState() async throws {
        let parentCount = 8
        let dataSource = OutlineTreeDataSource(parentCount: parentCount)
        let outlineView = makeOutlineView(dataSource: dataSource)
        let autosaveName = "StatefulOutlineViewAutosaveTests-\(UUID().uuidString)"
        let userDefaultsKey = "NSOutlineView Items \(autosaveName)"
        defer { UserDefaults.standard.removeObject(forKey: userDefaultsKey) }

        outlineView.persistentObjectForExpansion = { item in
            (item as? OutlineTreeItem)?.identifier
        }
        outlineView.expansionAutosaveName = autosaveName
        outlineView.reloadData()

        outlineView.expandItem(nil, expandChildren: true)
        let savedIdentifiers = Set(dataSource.parents.map(\.identifier))
        let persisted = try await pollUntil(timeout: .seconds(5)) {
            Set(UserDefaults.standard.array(forKey: userDefaultsKey) as? [String] ?? []) == savedIdentifiers
        }
        #expect(persisted, "initial expand-all never persisted")

        let walksBeforeReplacement = outlineView.expansionAutosavePersistCount

        outlineView.collapseItem(dataSource.parents[0])
        dataSource.replaceTree(parentCount: parentCount, generation: 1)
        outlineView.reloadData()

        try await Task.sleep(for: .milliseconds(300))

        let survivingIdentifiers = Set(UserDefaults.standard.array(forKey: userDefaultsKey) as? [String] ?? [])
        #expect(survivingIdentifiers == savedIdentifiers)
        #expect(outlineView.expansionAutosavePersistCount == walksBeforeReplacement)
    }

    @Test("an incremental tree replacement between collapse and flush does not wipe persisted state")
    func treeReplacedIncrementallyBeforeFlushKeepsPersistedState() async throws {
        let parentCount = 8
        let dataSource = OutlineTreeDataSource(parentCount: parentCount)
        let outlineView = makeOutlineView(dataSource: dataSource)
        let autosaveName = "StatefulOutlineViewAutosaveTests-\(UUID().uuidString)"
        let userDefaultsKey = "NSOutlineView Items \(autosaveName)"
        defer { UserDefaults.standard.removeObject(forKey: userDefaultsKey) }

        outlineView.persistentObjectForExpansion = { item in
            (item as? OutlineTreeItem)?.identifier
        }
        outlineView.expansionAutosaveName = autosaveName
        outlineView.reloadData()

        outlineView.expandItem(nil, expandChildren: true)
        let savedIdentifiers = Set(dataSource.parents.map(\.identifier))
        let persisted = try await pollUntil(timeout: .seconds(5)) {
            Set(UserDefaults.standard.array(forKey: userDefaultsKey) as? [String] ?? []) == savedIdentifiers
        }
        #expect(persisted, "initial expand-all never persisted")

        let walksBeforeReplacement = outlineView.expansionAutosavePersistCount

        outlineView.collapseItem(dataSource.parents[0])
        let replacedRowCount = dataSource.parents.count
        dataSource.replaceTree(parentCount: parentCount, generation: 1)
        outlineView.beginUpdates()
        outlineView.removeItems(at: IndexSet(0 ..< replacedRowCount), inParent: nil, withAnimation: [])
        outlineView.insertItems(at: IndexSet(0 ..< parentCount), inParent: nil, withAnimation: [])
        outlineView.endUpdates()

        try await Task.sleep(for: .milliseconds(300))

        let survivingIdentifiers = Set(UserDefaults.standard.array(forKey: userDefaultsKey) as? [String] ?? [])
        #expect(survivingIdentifiers == savedIdentifiers)
        #expect(outlineView.expansionAutosavePersistCount == walksBeforeReplacement)
    }

    @Test("collapsing every row on an unchanged tree still persists the empty state")
    func collapsingEveryRowPersistsAnEmptyState() async throws {
        let parentCount = 8
        let dataSource = OutlineTreeDataSource(parentCount: parentCount)
        let outlineView = makeOutlineView(dataSource: dataSource)
        let autosaveName = "StatefulOutlineViewAutosaveTests-\(UUID().uuidString)"
        let userDefaultsKey = "NSOutlineView Items \(autosaveName)"
        defer { UserDefaults.standard.removeObject(forKey: userDefaultsKey) }

        outlineView.persistentObjectForExpansion = { item in
            (item as? OutlineTreeItem)?.identifier
        }
        outlineView.expansionAutosaveName = autosaveName
        outlineView.reloadData()

        outlineView.expandItem(nil, expandChildren: true)
        let savedIdentifiers = Set(dataSource.parents.map(\.identifier))
        let persisted = try await pollUntil(timeout: .seconds(5)) {
            Set(UserDefaults.standard.array(forKey: userDefaultsKey) as? [String] ?? []) == savedIdentifiers
        }
        #expect(persisted, "initial expand-all never persisted")

        for parent in dataSource.parents {
            outlineView.collapseItem(parent)
        }

        let emptied = try await pollUntil(timeout: .seconds(5)) {
            (UserDefaults.standard.array(forKey: userDefaultsKey) as? [String] ?? []).isEmpty
        }
        #expect(emptied, "collapsing every row never persisted the empty state")
    }

    @Test("changing expansionAutosaveName before a queued flush does not write the old tree's state under the new key")
    func changingAutosaveNameBeforeFlushDoesNotOverwriteNewKey() async throws {
        let dataSource = OutlineTreeDataSource(parentCount: 4)
        let outlineView = makeOutlineView(dataSource: dataSource)
        let firstName = "StatefulOutlineViewAutosaveTests-First-\(UUID().uuidString)"
        let secondName = "StatefulOutlineViewAutosaveTests-Second-\(UUID().uuidString)"
        let firstKey = "NSOutlineView Items \(firstName)"
        let secondKey = "NSOutlineView Items \(secondName)"
        defer {
            UserDefaults.standard.removeObject(forKey: firstKey)
            UserDefaults.standard.removeObject(forKey: secondKey)
        }

        let sentinel = ["unrelated-second-tree-item"]
        UserDefaults.standard.set(sentinel, forKey: secondKey)

        outlineView.persistentObjectForExpansion = { item in
            (item as? OutlineTreeItem)?.identifier
        }
        outlineView.expansionAutosaveName = firstName
        outlineView.reloadData()

        // Expand under firstName (queues a coalesced persist), then switch autosaveName on the
        // same runloop turn before the queued flush runs.
        outlineView.expandItem(dataSource.parents[0])
        outlineView.expansionAutosaveName = secondName

        try await Task.sleep(for: .milliseconds(250))

        #expect(UserDefaults.standard.array(forKey: secondKey) as? [String] == sentinel)
        #expect(outlineView.expansionAutosavePersistCount == 0)
    }

    @Test("an expand after a same-turn structure or autosaveName change still persists under the new version")
    func expandAfterSameTurnStructureChangeStillPersists() async throws {
        let dataSource = OutlineTreeDataSource(parentCount: 4)
        let outlineView = makeOutlineView(dataSource: dataSource)
        let firstName = "StatefulOutlineViewAutosaveTests-SameTurnA-\(UUID().uuidString)"
        let secondName = "StatefulOutlineViewAutosaveTests-SameTurnB-\(UUID().uuidString)"
        let firstKey = "NSOutlineView Items \(firstName)"
        let secondKey = "NSOutlineView Items \(secondName)"
        defer {
            UserDefaults.standard.removeObject(forKey: firstKey)
            UserDefaults.standard.removeObject(forKey: secondKey)
        }

        outlineView.persistentObjectForExpansion = { item in
            (item as? OutlineTreeItem)?.identifier
        }
        outlineView.expansionAutosaveName = firstName
        outlineView.reloadData()

        // Same runloop turn: expand under firstName (queues async flush at version V), switch to
        // a new tree and secondName (bumps version to V+2), then expand a row in the new tree.
        outlineView.expandItem(dataSource.parents[0])
        dataSource.replaceTree(parentCount: 4, generation: 1)
        outlineView.expansionAutosaveName = secondName
        outlineView.reloadData()
        outlineView.expandItem(dataSource.parents[1])

        let persistedSecond = try await pollUntil(timeout: .seconds(5)) {
            let persisted = UserDefaults.standard.array(forKey: secondKey) as? [String] ?? []
            return persisted == [dataSource.parents[1].identifier]
        }
        #expect(persistedSecond, "expand after same-turn structure/name change was silently dropped")
        #expect(UserDefaults.standard.array(forKey: firstKey) == nil)
    }

    private func makeOutlineView(dataSource: OutlineTreeDataSource) -> StatefulOutlineView {
        let outlineView = StatefulOutlineView()
        let column = NSTableColumn(identifier: .init("primary"))
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.dataSource = dataSource
        return outlineView
    }

    private func pollUntil(
        timeout: Duration,
        _ condition: () async throws -> Bool
    ) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if try await condition() {
                return true
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        return false
    }
}

private final class OutlineTreeItem: NSObject {
    let identifier: String
    let children: [OutlineTreeItem]

    init(identifier: String, children: [OutlineTreeItem] = []) {
        self.identifier = identifier
        self.children = children
    }
}

private final class OutlineTreeDataSource: NSObject, NSOutlineViewDataSource {
    private(set) var parents: [OutlineTreeItem]

    init(parentCount: Int, generation: Int = 0) {
        self.parents = Self.makeParents(parentCount: parentCount, generation: generation)
    }

    func replaceTree(parentCount: Int, generation: Int) {
        parents = Self.makeParents(parentCount: parentCount, generation: generation)
    }

    private static func makeParents(parentCount: Int, generation: Int) -> [OutlineTreeItem] {
        (0 ..< parentCount).map { parentIndex in
            OutlineTreeItem(
                identifier: "generation\(generation)-parent-\(parentIndex)",
                children: [OutlineTreeItem(identifier: "generation\(generation)-child-\(parentIndex)")]
            )
        }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let treeItem = item as? OutlineTreeItem else { return parents.count }
        return treeItem.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let treeItem = item as? OutlineTreeItem else { return parents[index] }
        return treeItem.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let treeItem = item as? OutlineTreeItem else { return false }
        return !treeItem.children.isEmpty
    }
}

#endif
