#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundationToolbox

/// A data source with a fixed number of rows.
private final class FixedRowCountDataSource: NSObject, NSTableViewDataSource {
    let rowCount: Int

    init(rowCount: Int) {
        self.rowCount = rowCount
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        rowCount
    }
}

@Suite("NSTableView.box row selection")
@MainActor
struct TableViewSelectionBoxTests {
    /// The table holds its data source weakly, so the data source is returned
    /// alongside it for the caller to keep alive.
    private func makeTable(rowCount: Int) -> (NSTableView, FixedRowCountDataSource) {
        let tableView = NSTableView()
        tableView.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("column")))
        let dataSource = FixedRowCountDataSource(rowCount: rowCount)
        tableView.dataSource = dataSource
        tableView.reloadData()
        return (tableView, dataSource)
    }

    @Test("selecting the previous row from the second row selects the first")
    func previousRowReachesTheFirstRow() {
        let (tableView, dataSource) = makeTable(rowCount: 3)
        tableView.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)

        tableView.box.selectPreviousRow()

        #expect(tableView.selectedRow == 0)
        withExtendedLifetime(dataSource) {}
    }

    @Test("selecting the previous row with nothing selected selects the last row, even the only one")
    func previousRowWithoutSelectionSelectsTheLastRow() {
        let (tableView, dataSource) = makeTable(rowCount: 1)

        tableView.box.selectPreviousRow()

        #expect(tableView.selectedRow == 0)
        withExtendedLifetime(dataSource) {}
    }

    @Test("selecting the previous row from the first row stays there")
    func previousRowStopsAtTheFirstRow() {
        let (tableView, dataSource) = makeTable(rowCount: 3)
        tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)

        tableView.box.selectPreviousRow()

        #expect(tableView.selectedRow == 0)
        withExtendedLifetime(dataSource) {}
    }

    @Test("selecting the next row from the last row stays there")
    func nextRowStopsAtTheLastRow() {
        let (tableView, dataSource) = makeTable(rowCount: 3)
        tableView.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)

        tableView.box.selectNextRow()

        #expect(tableView.selectedRow == 2)
        withExtendedLifetime(dataSource) {}
    }
}

#endif
