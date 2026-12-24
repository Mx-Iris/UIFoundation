//
//  FlexibleColumnDemoViewController.swift
//  UIFoundationExample-macOS
//
//  A table one column of which takes the width the others leave, over a text
//  view: the gap between them is the divider of a SplitView, 8 points thick,
//  and goes away with the text view.
//

import AppKit
import UIFoundation

final class FlexibleColumnDemoViewController: XiblessSplitViewController {
    override func loadView() {
        let gapSplitView = SplitView()
        gapSplitView.isVertical = false
        gapSplitView.dividerThickness = 8
        gapSplitView.dividerColor = .clear
        splitView = gapSplitView
        super.loadView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let tableItem = NSSplitViewItem(viewController: FlexibleColumnTableViewController())
        tableItem.minimumThickness = 160
        addSplitViewItem(tableItem)
        let notesItem = NSSplitViewItem(viewController: FlexibleColumnNotesViewController())
        notesItem.minimumThickness = 80
        notesItem.canCollapse = true
        addSplitViewItem(notesItem)
    }

    @objc func toggleNotes(_ sender: Any?) {
        splitViewItems[1].animator().isCollapsed.toggle()
    }
}

private final class FlexibleColumnTableViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private static let rows = [
        ["main.swift", "Swift Source", "/Users/Shared/Sample/Sources/App/main.swift"],
        ["Package.swift", "Package Manifest", "/Users/Shared/Sample/Package.swift"],
        ["README.md", "Markdown", "/Users/Shared/Sample/README.md"],
        ["Icon.png", "Image", "/Users/Shared/Sample/Sources/App/Resources/Icon.png"],
    ]

    private let tableView = NSTableView()
    private lazy var columnLayout = FlexibleColumnLayout(tableView: tableView)

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 360))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        for (title, width) in [("Name", 140), ("Kind", 120), ("Path", 200)] as [(String, CGFloat)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(title))
            column.title = title
            column.width = width
            column.minWidth = 60
            tableView.addTableColumn(column)
        }
        tableView.style = .inset
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.dataSource = self
        tableView.delegate = self
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = tableView

        let columnButton = NSPopUpButton(title: "", target: self, action: #selector(changeFlexibleColumn(_:)))
        columnButton.addItems(withTitles: tableView.tableColumns.map(\.title) + ["None"])
        columnButton.selectItem(at: 2)
        // Up the responder chain to the split view controller.
        let notesButton = NSButton(title: "Show or Hide the Notes", target: nil, action: #selector(FlexibleColumnDemoViewController.toggleNotes(_:)))
        let controlsView = NSStackView(views: [NSTextField(labelWithString: "Flexible column:"), columnButton, notesButton])

        for subview in [controlsView, scrollView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            controlsView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            controlsView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            scrollView.topAnchor.constraint(equalTo: controlsView.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        columnLayout.setFlexibleColumn(tableView.tableColumns[2])
    }

    @objc private func changeFlexibleColumn(_ sender: NSPopUpButton) {
        let columns = tableView.tableColumns
        columnLayout.setFlexibleColumn(columns.indices.contains(sender.indexOfSelectedItem) ? columns[sender.indexOfSelectedItem] : nil)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { Self.rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn, let columnIndex = tableView.tableColumns.firstIndex(of: tableColumn) else { return nil }
        let label = NSTextField(labelWithString: Self.rows[row][columnIndex])
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
}

private final class FlexibleColumnNotesViewController: NSViewController {
    override func loadView() {
        let scrollView = NSTextView.scrollableTextView()
        (scrollView.documentView as? NSTextView)?.string = """
        Make the window wider and narrower: the column chosen above takes up the difference, the others keep their widths.
        Drag that column's edge, and it grows and shrinks from the width you gave it.
        The gap over this text is a divider: drag it.
        """
        view = scrollView
    }
}
