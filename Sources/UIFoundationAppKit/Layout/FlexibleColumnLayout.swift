#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// Gives one column of a table, the flexible one, the width the others leave, now and whenever the
/// table's scroll view gets another width. The other columns keep theirs.
///
/// ```swift
/// columnLayout = FlexibleColumnLayout(tableView: tableView)
/// columnLayout.setFlexibleColumn(nameColumn)
/// ```
///
/// Keep the layout for as long as the table is to follow it, and call ``update()`` after columns were
/// added, removed, shown or hidden, and after the table was put in a scroll view or in another one: a
/// table tells nobody of either.
///
/// A flexible column the user made wider or narrower grows and shrinks from the width they gave it, and
/// no longer makes room for columns that appear. Where even its `minWidth` does not fit, the table
/// scrolls sideways.
///
/// From here on the widths of the columns are this object's and the user's alone. AppKit resizes columns
/// by itself in three places, and none of them can be told from the user, so the layout turns them off:
/// the table's `columnAutoresizingStyle`, `.autoresizingMask` in the `resizingMask` of its columns, and
/// `autoresizesOutlineColumn` of an outline view. Do not turn them on again.
@MainActor
public final class FlexibleColumnLayout: NSObject {
    private struct Flexible {
        let column: NSTableColumn
        var defaultWidth: CGFloat
        /// The width the column got here last. Any other width is the user's.
        var fittedWidth: CGFloat
        /// The room for columns when it got that width; `nil` before the first time.
        var fittedRoom: CGFloat?
        /// The width the user gave it, and the room for columns then.
        var userChoice: (width: CGFloat, room: CGFloat)?
    }

    /// The table whose columns this lays out.
    public private(set) weak var tableView: NSTableView?

    /// The column that takes the width the others leave.
    public var flexibleColumn: NSTableColumn? { flexible?.column }

    private var flexible: Flexible?
    private weak var observedClipView: NSClipView?
    private var isFitting = false
    private var needsToFitAgain = false

    /// Makes a layout for `tableView`, which leaves every width as it is until there is a flexible column.
    public init(tableView: NSTableView) {
        self.tableView = tableView
        super.init()
        turnOffAutomaticColumnWidths()
    }

    /// Makes `column` the flexible one, and fits it.
    ///
    /// The one before it goes back to its default width, unless the user gave it another.
    ///
    /// - Parameters:
    ///   - column: A column of the table, or `nil` for none.
    ///   - defaultWidth: The width `column` goes back to once another column is the flexible one. `nil`,
    ///     the default, stands for the width it has now. A column that has another width by now has it
    ///     from the user, and is treated so.
    public func setFlexibleColumn(_ column: NSTableColumn?, defaultWidth: CGFloat? = nil) {
        if flexible?.column !== column {
            if let previous = flexible, previous.userChoice == nil, previous.column.width == previous.fittedWidth {
                previous.column.width = previous.defaultWidth
            }
            flexible = column.map { Flexible(column: $0, defaultWidth: defaultWidth ?? $0.width, fittedWidth: defaultWidth ?? $0.width) }
        } else if let defaultWidth {
            flexible?.defaultWidth = defaultWidth
        }
        update()
    }

    /// Fits the flexible column to the columns and the scroll view the table has now.
    public func update() {
        turnOffAutomaticColumnWidths()
        observeClipView()
        fit()
    }

    private func turnOffAutomaticColumnWidths() {
        guard let tableView else { return }
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        (tableView as? NSOutlineView)?.autoresizesOutlineColumn = false
        // In an inset table AppKit narrows such columns once whatever the style says (macOS 27.2).
        for column in tableView.tableColumns where column.resizingMask.contains(.autoresizingMask) {
            column.resizingMask.remove(.autoresizingMask)
        }
    }

    /// The clip view's frame changes with the scroll view's and also when a scroll bar that takes room of
    /// its own comes and goes. Looked for again in every update, as the table may be in another scroll view.
    private func observeClipView() {
        let clipView = tableView?.enclosingScrollView?.contentView
        guard clipView !== observedClipView else { return }
        if let observedClipView {
            NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: observedClipView)
        }
        observedClipView = clipView
        guard let clipView else { return }
        clipView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(clipViewFrameDidChange(_:)),
            name: NSView.frameDidChangeNotification,
            object: clipView
        )
    }

    /// A column the user drags wider can bring a horizontal scroll bar, which takes height only. The
    /// columns are left alone then: the one under the pointer would move.
    @objc private func clipViewFrameDidChange(_ notification: Notification) {
        guard measureColumns()?.room != flexible?.fittedRoom else { return }
        fit()
    }

    /// A new width can make a scroll bar come or go, which changes the room again, in the middle of this.
    /// Fitting again settles it; the limit is for a scroll bar that would come and go for ever.
    private func fit() {
        guard !isFitting else {
            needsToFitAgain = true
            return
        }
        isFitting = true
        defer { isFitting = false }
        var remainingAttempts = 3
        repeat {
            needsToFitAgain = false
            fitOnce()
            remainingAttempts -= 1
        } while needsToFitAgain && remainingAttempts > 0
    }

    private func fitOnce() {
        // A hidden column takes no width, and one taken out of the table is none of its business.
        guard var flexible, flexible.column.tableView === tableView, !flexible.column.isHidden,
              let (room, occupiedWidth) = measureColumns() else { return }
        let column = flexible.column
        if column.width != flexible.fittedWidth {
            flexible.userChoice = (column.width, flexible.fittedRoom ?? room)
        }
        let width: CGFloat = if let userChoice = flexible.userChoice {
            userChoice.width + room - userChoice.room
        } else {
            (column.width + room - occupiedWidth).rounded(.down)
        }
        let fittedWidth = max(column.minWidth, width)
        if column.width != fittedWidth {
            column.width = fittedWidth
        }
        // As the column took it, which may have a maximum width.
        flexible.fittedWidth = column.width
        flexible.fittedRoom = room
        self.flexible = flexible
    }

    /// The width there is for the visible columns, and the width they take, the space between them
    /// included. `nil` before the table has a size.
    private func measureColumns() -> (room: CGFloat, occupiedWidth: CGFloat)? {
        guard let tableView, let clipView = tableView.enclosingScrollView?.contentView,
              let firstColumnIndex = tableView.tableColumns.firstIndex(where: { !$0.isHidden }),
              let lastColumnIndex = tableView.tableColumns.lastIndex(where: { !$0.isHidden }) else { return nil }
        let columnsRect = tableView.rect(ofColumn: firstColumnIndex).union(tableView.rect(ofColumn: lastColumnIndex))
        // The table's style leaves the same margin on both sides, and what the columns do not fill is at the
        // end, on the left or on the right. Not told from the table's direction: the columns stay where they
        // are until it is laid out, and stick out of its frame after they grew.
        let margin = [columnsRect.minX, tableView.bounds.maxX - columnsRect.maxX].filter { $0 >= 0 }.min() ?? 0
        let room = clipView.bounds.width - clipView.contentInsets.left - clipView.contentInsets.right - 2 * margin
        guard room > 0 else { return nil }
        return (room, columnsRect.width)
    }
}

#endif
