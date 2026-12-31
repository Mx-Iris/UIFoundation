#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
#if AppleInternal
import ObjectiveC.runtime
#endif

/// An ``OutlineView`` subclass for sidebar and navigator trees with state preservation,
/// performance optimizations, and macOS AppKit workarounds built in.
///
/// Key behaviours:
/// - **Filter expansion & selection preservation**: call ``beginFiltering()`` before applying a
///   filter and ``endFiltering()`` when clearing it to expand all matches during filtering and
///   incrementally restore the previous expansion state and selected item (including its ancestor
///   chain) afterwards.
/// - **Selection preservation across reloads**: set ``preservesSelectedItemAcrossReloads`` to keep
///   the highlight on the same `Hashable` item when rows are inserted or removed above it.
/// - **Pinned-content-aware reveal**: ``selectRowBringingIntoView(_:)`` scrolls a row clear of
///   clip-view content insets and floating group headers, lays it out, and then selects it to
///   avoid an inactive-grey emphasis blink.
/// - **On-screen cell reuse across `reloadData()`**: on macOS 26 and later, retains visible cell
///   views by identifier across full reloads and hands them back from
///   `makeView(withIdentifier:owner:)` after `prepareForReuse()`; earlier systems reuse them
///   themselves.
/// - **Coalesced expansion autosave**: persists expanded items under AppKit's wire-compatible
///   `"NSOutlineView Items <name>"` `UserDefaults` key with one coalesced walk per expand/collapse
///   burst and a structural version guard against stale writes after tree replacement.
/// - **macOS 27 single-selection drag tracking**: overrides `mouseDown(with:)` to retain AppKit's
///   compatibility tracking loop (TN3212) so single-selection drags follow the pointer and clicks
///   acquire first responder.
/// - **Row height estimation guard (`AppleInternal` trait)**: disables AppKit's private row height
///   estimation (`_estimatesRowHeights = false`) after every `delegate` assignment to prevent
///   overlapping rows in source-list outlines with group rows and expandable items.
open class StatefulOutlineView: OutlineView {
    private var savedExpandedItems = Set<AnyHashable>()
    private var savedSelectedAncestors = Set<AnyHashable>()
    private var savedSelectedItem: AnyHashable?

    private enum FilteringState {
        case idle
        case filtering
        case pendingRestore
    }

    private var filteringState: FilteringState = .idle
    private var isReloadingData = false

    /// Keeps the selection on the same item across `reloadData()`.
    ///
    /// AppKit tracks selection by row index, so inserting rows above the selection shifts it onto
    /// a different item. Requires items whose `Equatable` / `Hashable` identity matches across
    /// reloads. The scroll position is left untouched.
    open var preservesSelectedItemAcrossReloads = false

    /// On-screen cell views detached at the start of `reloadData()`, keyed by identifier and
    /// returned by `makeView(withIdentifier:owner:)` before AppKit allocates replacements.
    private var cellViewsKeptAcrossReload: [NSUserInterfaceItemIdentifier: [NSView]] = [:]

    // MARK: - Expansion Autosave Configuration

    /// When non-nil, expand/collapse changes are persisted to `UserDefaults.standard` under the
    /// AppKit-compatible key `"NSOutlineView Items \(expansionAutosaveName)"`.
    open var expansionAutosaveName: String? {
        didSet {
            guard oldValue != expansionAutosaveName else { return }
            dataStructureVersion &+= 1
            updateExpansionAutosaveObservers()
        }
    }

    /// Converts an item into a stable persistent string key. Return `nil` to skip the item.
    open var persistentObjectForExpansion: ((Any) -> String?)?

    /// Resolves a persisted string key back into an item. Return `nil` if the item is not yet
    /// available.
    open var itemForExpansionPersistentObject: ((String) -> Any?)?

    private var expansionAutosaveObservers: [NSObjectProtocol] = []
    private var isApplyingExpansionAutosave = false
    private var isExpansionPersistScheduled = false

    /// Monotonic counter of structural item changes, sampled when a coalesced persist is scheduled
    /// so a flush never overwrites saved state with a freshly rebuilt collapsed tree.
    private var dataStructureVersion = 0
    private var scheduledExpansionPersistStructureVersion: Int?

    /// Number of coalesced persist walks performed. Exposed at `package` visibility for regression
    /// testing.
    package private(set) var expansionAutosavePersistCount = 0

    // MARK: - Filtering

    open func beginFiltering() {
        switch filteringState {
        case .idle:
            saveExpansionState()
            filteringState = .filtering
        case .pendingRestore:
            // A new filter began before the pending restore's reload ran: keep the original
            // pre-filter expansion set intact and discard the canceled selection restore.
            savedSelectedItem = nil
            savedSelectedAncestors.removeAll()
            filteringState = .filtering
        case .filtering:
            break
        }
    }

    open func endFiltering() {
        guard filteringState == .filtering else { return }

        // Save the selected item while everything is still expanded so `parent(forItem:)` can walk
        // the full ancestor chain.
        saveSelectedItemDuringFiltering()

        // Always transition to `.pendingRestore` even when `savedExpandedItems` and
        // `savedSelectedItem` are both empty, so rows expanded during filtering collapse back to
        // the pre-filter state.
        filteringState = .pendingRestore
        // Fallback in case the data driver does not trigger `reloadData()` on its own.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.filteringState == .pendingRestore else { return }
            self.reloadData()
        }
    }

    // MARK: - Expansion State

    private func saveExpansionState() {
        savedExpandedItems.removeAll()

        let totalRows = numberOfRows
        guard totalRows > 0 else { return }

        for rowIndex in 0 ..< totalRows {
            guard let item = item(atRow: rowIndex) else { continue }
            if isItemExpanded(item), let hashableItem = item as? AnyHashable {
                savedExpandedItems.insert(hashableItem)
            }
        }
    }

    /// Restores the expansion state captured in ``beginFiltering()`` incrementally, collapsing
    /// only topmost rows that were not previously expanded and leaving preserved branches open.
    private func restoreExpansionState() {
        let itemsToKeepExpanded = savedExpandedItems.union(savedSelectedAncestors)
        var topmostRowsToCollapse: [Any] = []
        var levelOfTheLastRowToCollapse: Int?
        for row in 0 ..< numberOfRows {
            let rowLevel = level(forRow: row)
            if let levelOfTheLastRowToCollapse, rowLevel > levelOfTheLastRowToCollapse {
                continue
            }
            levelOfTheLastRowToCollapse = nil
            guard let item = item(atRow: row), isItemExpanded(item) else { continue }
            if let hashableItem = item as? AnyHashable, itemsToKeepExpanded.contains(hashableItem) { continue }
            topmostRowsToCollapse.append(item)
            levelOfTheLastRowToCollapse = rowLevel
        }
        performInOneRowUpdate {
            for item in topmostRowsToCollapse {
                collapseItem(item, collapseChildren: true)
            }
        }
        expandLevelByLevel(itemsToKeepExpanded.filter { !isItemExpanded($0.base) })
        savedExpandedItems.removeAll()
        savedSelectedAncestors.removeAll()
    }

    // MARK: - Expanding Many Rows

    /// Runs `changes` — expansions and collapses — as one update of the row table. Do not unwrap
    /// the calls that go through it.
    ///
    /// Outside an update every `expandItem(_:)` rebuilds the rows below the item it expands, so
    /// expanding many rows one by one costs the rows times the expansions: 540 expansions in a
    /// 20,000-row list took 85 ms one at a time and 9.8 ms inside one update.
    private func performInOneRowUpdate(_ changes: () -> Void) {
        beginUpdates()
        changes()
        endUpdates()
    }

    /// Expands `items` in whatever order they are supplied, grouping expansions into one
    /// `beginUpdates()` / `endUpdates()` batch per tree level.
    ///
    /// Items beneath a collapsed ancestor not present in `items`, or items absent from the tree,
    /// are ignored.
    public func expandItems<Item: Hashable>(_ items: some Sequence<Item>) {
        expandLevelByLevel(Set(items.map { AnyHashable($0) }))
    }

    private func expandLevelByLevel(_ items: Set<AnyHashable>) {
        var itemsLeftToExpand = items
        while !itemsLeftToExpand.isEmpty {
            let itemsWithRows = (0 ..< numberOfRows)
                .compactMap { item(atRow: $0) as? AnyHashable }
                .filter { itemsLeftToExpand.contains($0) }
            guard !itemsWithRows.isEmpty else { break }
            performInOneRowUpdate {
                for item in itemsWithRows {
                    expandItem(item)
                }
            }
            itemsLeftToExpand.subtract(itemsWithRows)
        }
    }

    // MARK: - Selection State

    private func saveSelectedItemDuringFiltering() {
        savedSelectedAncestors.removeAll()
        guard selectedRow >= 0, let selected = item(atRow: selectedRow) else {
            savedSelectedItem = nil
            return
        }

        savedSelectedItem = selected as? AnyHashable

        var current: Any = selected
        while let parentItem = parent(forItem: current) {
            if let hashableParent = parentItem as? AnyHashable {
                savedSelectedAncestors.insert(hashableParent)
            }
            current = parentItem
        }
    }

    private func restoreSelectedItem() {
        guard let selectedItem = savedSelectedItem else { return }
        savedSelectedItem = nil

        let row = row(forItem: selectedItem)
        guard row >= 0 else { return }

        selectRowBringingIntoView(row)
    }

    // MARK: - Bringing a Row Into View

    /// Scrolls `row` clear of clip-view insets and any floating group header, forces layout so the
    /// row view exists before selection, and selects `row`.
    public func selectRowBringingIntoView(_ row: Int) {
        guard row >= 0, row < numberOfRows else { return }
        bringRowOutFromUnderPinnedContent(row)
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }

    private func bringRowOutFromUnderPinnedContent(_ row: Int) {
        guard let scrollView = enclosingScrollView else { return }
        let clipView = scrollView.contentView
        let contentInsets = clipView.contentInsets
        let rowRect = rect(ofRow: row)
        let coveredTopHeight = contentInsets.top + pinnedSectionHeaderHeight(over: row)
        let uncoveredMinY = clipView.bounds.minY + coveredTopHeight
        let uncoveredMaxY = clipView.bounds.maxY - contentInsets.bottom
        guard rowRect.minY < uncoveredMinY || rowRect.maxY > uncoveredMaxY else { return }

        let uncoveredHeight = clipView.bounds.height - coveredTopHeight - contentInsets.bottom
        var proposedBounds = clipView.bounds
        proposedBounds.origin.y = rowRect.midY - uncoveredHeight / 2 - coveredTopHeight
        let scrolledBounds = clipView.constrainBoundsRect(proposedBounds)
        clipView.scroll(to: scrolledBounds.origin)
        scrollView.reflectScrolledClipView(clipView)
        layoutSubtreeIfNeeded()
    }

    private func pinnedSectionHeaderHeight(over row: Int) -> CGFloat {
        guard floatsGroupRows, var topLevelItem = item(atRow: row) else { return 0 }
        while let parentItem = parent(forItem: topLevelItem) {
            topLevelItem = parentItem
        }
        let headerRow = self.row(forItem: topLevelItem)
        guard headerRow >= 0, headerRow != row, delegate?.outlineView?(self, isGroupItem: topLevelItem) == true else { return 0 }
        return rect(ofRow: headerRow).height
    }

    // MARK: - Row Height Estimation

    /// Disables AppKit's private row height estimation after every `delegate` change when the
    /// `AppleInternal` trait is enabled (`-[NSOutlineView setDelegate:]` re-enables estimation on
    /// every assignment, causing overlapping rows in source lists with group headers and
    /// expandable children).
    open override var delegate: (any NSOutlineViewDelegate)? {
        didSet {
            #if AppleInternal
            disableRowHeightEstimationIfSupported()
            #endif
        }
    }

    #if AppleInternal
    private static let setEstimatesRowHeightsSelector = NSSelectorFromString("_setEstimatesRowHeights:")

    private func disableRowHeightEstimationIfSupported() {
        guard let method = class_getInstanceMethod(type(of: self), Self.setEstimatesRowHeightsSelector) else { return }
        typealias SetEstimatesRowHeightsIMP = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
        let setEstimatesRowHeights = unsafeBitCast(method_getImplementation(method), to: SetEstimatesRowHeightsIMP.self)
        setEstimatesRowHeights(self, Self.setEstimatesRowHeightsSelector, ObjCBool(false))
    }
    #endif

    // MARK: - Mouse Tracking

    /// Overridden deliberately to keep AppKit on its mouse tracking loop instead of macOS 27's
    /// gesture recognizers (TN3212 fallback) so single-selection drag tracking continues to follow
    /// the pointer and mouse clicks acquire first responder. Do not remove.
    open override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
    }

    // MARK: - Keyboard

    /// Offered every key-down event before the outline processes it. Return `true` to consume the
    /// event and prevent default outline handling.
    open var keyDownHandler: ((NSEvent) -> Bool)?

    open override func keyDown(with event: NSEvent) {
        if keyDownHandler?(event) == true { return }
        super.keyDown(with: event)
    }

    // MARK: - Reload

    open override func reloadData() {
        guard !isReloadingData else { return }
        isReloadingData = true
        defer { isReloadingData = false }

        let selectedItemBeforeReload: AnyHashable? = if preservesSelectedItemAcrossReloads, filteringState == .idle, selectedRow >= 0 {
            item(atRow: selectedRow) as? AnyHashable
        } else {
            nil
        }

        // Not on earlier systems, where it leaves rows blank: see `keepCellViewsOnScreen()`.
        if #available(macOS 26, *) {
            keepCellViewsOnScreen()
        }
        dataStructureVersion &+= 1
        super.reloadData()

        switch filteringState {
        case .idle:
            break
        case .filtering:
            performInOneRowUpdate {
                expandItem(nil, expandChildren: true)
            }
        case .pendingRestore:
            restoreExpansionState()
            restoreSelectedItem()
            filteringState = .idle
        }

        if let selectedItemBeforeReload {
            let rowAfterReload = row(forItem: selectedItemBeforeReload)
            if rowAfterReload < 0 {
                deselectAll(nil)
            } else if rowAfterReload != selectedRow {
                selectRowIndexes(IndexSet(integer: rowAfterReload), byExtendingSelection: false)
            }
        }
    }

    // MARK: - Reusing the Cells on Screen

    /// Hands out a cell kept from the cells on screen when the last `reloadData()` started, ahead
    /// of AppKit's own reuse queue. Do not remove it, nor the call in `reloadData()` that keeps
    /// the cells.
    ///
    /// Since macOS 26 AppKit's `reloadData()` throws away the cells on screen and makes a new one
    /// for every row the next layout shows, whatever the number of rows in the list. In a sidebar
    /// reloading on every keystroke of its filter that was 37 new cells, each laid out four or five
    /// times: about 39 ms of a 48 to 74 ms keystroke. Handed back, the same cells are only rebound
    /// and laid out twice, and a reload takes about half as long.
    open override func makeView(withIdentifier identifier: NSUserInterfaceItemIdentifier, owner: Any?) -> NSView? {
        if let keptCellView = cellViewsKeptAcrossReload[identifier]?.popLast() {
            keptCellView.prepareForReuse()
            return keptCellView
        }
        return super.makeView(withIdentifier: identifier, owner: owner)
    }

    open override func viewWillDraw() {
        super.viewWillDraw()
        cellViewsKeptAcrossReload.removeAll()
    }

    /// Only for macOS 26 and later. Do not call it on an earlier system.
    ///
    /// A row view remembers the cell of each column, and goes on remembering one that was removed
    /// from it. Through macOS 15 a reload puts the old row views that have an identifier, as
    /// AppKit's own do, into its reuse queue with their cells. When such a row view is used again
    /// and gets another cell, AppKit removes the remembered one from its superview without checking
    /// whose it is by then: a cell handed to another row in between vanishes from that row, which
    /// stays blank until it is scrolled away and back. Since macOS 26 a reload empties the queue
    /// before the reloaded rows are made, so no old row view comes back.
    ///
    /// Nothing would be won by keeping them there in a way that leaves no row blank. The old row
    /// views bring their own cells along, and `makeView(withIdentifier:owner:)` hands those out: on
    /// macOS 15.5 a tree with three kinds of cell made one new cell in about seven keystrokes of its
    /// filter, and a keystroke took as long either way.
    @available(macOS 26, *)
    private func keepCellViewsOnScreen() {
        enumerateAvailableRowViews { rowView, _ in
            for columnIndex in 0 ..< rowView.numberOfColumns {
                guard let cellView = rowView.view(atColumn: columnIndex) as? NSView,
                      let identifier = cellView.identifier
                else { continue }
                cellView.removeFromSuperview()
                cellViewsKeptAcrossReload[identifier, default: []].append(cellView)
            }
        }
    }

    open override func insertItems(
        at indexes: IndexSet,
        inParent parent: Any?,
        withAnimation animationOptions: NSTableView.AnimationOptions = []
    ) {
        dataStructureVersion &+= 1
        super.insertItems(at: indexes, inParent: parent, withAnimation: animationOptions)
    }

    open override func removeItems(
        at indexes: IndexSet,
        inParent parent: Any?,
        withAnimation animationOptions: NSTableView.AnimationOptions = []
    ) {
        dataStructureVersion &+= 1
        super.removeItems(at: indexes, inParent: parent, withAnimation: animationOptions)
    }

    open override func moveItem(at fromIndex: Int, inParent oldParent: Any?, to toIndex: Int, inParent newParent: Any?) {
        dataStructureVersion &+= 1
        super.moveItem(at: fromIndex, inParent: oldParent, to: toIndex, inParent: newParent)
    }

    open override func reloadItem(_ item: Any?, reloadChildren: Bool) {
        if reloadChildren {
            dataStructureVersion &+= 1
        }
        super.reloadItem(item, reloadChildren: reloadChildren)
    }

    // MARK: - Expansion Autosave

    private var expansionAutosaveUserDefaultsKey: String? {
        expansionAutosaveName.map { "NSOutlineView Items \($0)" }
    }

    private func updateExpansionAutosaveObservers() {
        for token in expansionAutosaveObservers {
            NotificationCenter.default.removeObserver(token)
        }
        expansionAutosaveObservers.removeAll()

        guard expansionAutosaveName != nil else { return }

        let center = NotificationCenter.default
        let didExpand = center.addObserver(
            forName: NSOutlineView.itemDidExpandNotification,
            object: self,
            queue: .main
        ) { [weak self] _ in
            self?.scheduleExpansionPersist()
        }
        let didCollapse = center.addObserver(
            forName: NSOutlineView.itemDidCollapseNotification,
            object: self,
            queue: .main
        ) { [weak self] _ in
            self?.scheduleExpansionPersist()
        }
        expansionAutosaveObservers = [didExpand, didCollapse]
    }

    private func scheduleExpansionPersist() {
        guard !isApplyingExpansionAutosave,
              filteringState == .idle,
              expansionAutosaveUserDefaultsKey != nil,
              persistentObjectForExpansion != nil else { return }
        scheduledExpansionPersistStructureVersion = dataStructureVersion
        guard !isExpansionPersistScheduled else { return }
        isExpansionPersistScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isExpansionPersistScheduled = false
            defer { self.scheduledExpansionPersistStructureVersion = nil }
            self.persistExpansionStateIfNeeded()
        }
    }

    private func persistExpansionStateIfNeeded() {
        guard !isApplyingExpansionAutosave,
              filteringState == .idle,
              scheduledExpansionPersistStructureVersion == dataStructureVersion,
              let key = expansionAutosaveUserDefaultsKey,
              let persistentObjectForExpansion else { return }

        expansionAutosavePersistCount += 1
        var persistentObjects: [String] = []
        let totalRows = numberOfRows
        for rowIndex in 0 ..< totalRows {
            guard let item = item(atRow: rowIndex), isItemExpanded(item) else { continue }
            if let object = persistentObjectForExpansion(item) {
                persistentObjects.append(object)
            }
        }
        UserDefaults.standard.set(persistentObjects, forKey: key)
    }

    /// Reads persisted expansion keys from `UserDefaults.standard` and expands matching items
    /// level by level.
    open func restoreExpansionFromAutosave() {
        guard let key = expansionAutosaveUserDefaultsKey,
              let itemForExpansionPersistentObject,
              let persistentObjects = UserDefaults.standard.array(forKey: key) as? [String] else {
            return
        }

        isApplyingExpansionAutosave = true
        defer { isApplyingExpansionAutosave = false }

        var hashableItems = Set<AnyHashable>()
        var otherItems: [Any] = []
        for object in persistentObjects {
            guard let item = itemForExpansionPersistentObject(object) else { continue }
            if let hashableItem = item as? AnyHashable {
                hashableItems.insert(hashableItem)
            } else {
                otherItems.append(item)
            }
        }
        expandLevelByLevel(hashableItems)
        for item in otherItems {
            expandItem(item)
        }
    }

    deinit {
        for token in expansionAutosaveObservers {
            NotificationCenter.default.removeObserver(token)
        }
    }
}

#endif
