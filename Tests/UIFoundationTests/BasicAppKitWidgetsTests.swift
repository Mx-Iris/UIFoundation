#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundation

@Suite("LoadingButton, TagButton, SwitchButton, and NavigationListTableView", .serialized)
@MainActor
struct BasicAppKitWidgetsTests {
    @Test("LoadingButton hides title and image while loading and restores them afterwards")
    func loadingButtonTogglesContentAndEnabledState() {
        let button = LoadingButton()
        let icon = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        button.title = "Reload"
        button.image = icon

        button.isLoading = true
        #expect(button.isEnabled == false)
        #expect(button.attributedTitle.string.isEmpty)
        #expect(button.image == nil)

        button.isLoading = false
        #expect(button.isEnabled == true)
        #expect(button.attributedTitle.string == "Reload")
        #expect(button.image === icon)
    }

    @Test("LoadingButton restores a disabled button's isEnabled == false after loading finishes")
    func loadingButtonRestoresDisabledStateAfterLoading() {
        let button = LoadingButton()
        button.title = "Apply"
        button.isEnabled = false

        button.isLoading = true
        #expect(button.isEnabled == false)

        button.isLoading = false
        #expect(button.isEnabled == false)
        #expect(button.attributedTitle.string == "Apply")
    }

    @Test("CheckboxButton convenience initializer applies title, font, color, and spacing")
    func checkboxButtonTitleInitializer() throws {
        let font = NSFont.systemFont(ofSize: 15, weight: .medium)
        let checkbox = CheckboxButton(title: "Enable Option", titleFont: font, titleColor: .secondaryLabelColor, titleSpacing: 8)
        #expect(checkbox.attributedTitle.string == "Enable Option")

        let attributes = checkbox.attributedTitle.attributes(at: 0, effectiveRange: nil)
        #expect(attributes[.font] as? NSFont == font)
        #expect(attributes[.foregroundColor] as? NSColor == .secondaryLabelColor)
        let paragraphStyle = try #require(attributes[.paragraphStyle] as? NSParagraphStyle)
        #expect(paragraphStyle.firstLineHeadIndent == CGFloat(8))
        #expect(paragraphStyle.lineBreakMode == .byClipping)
    }

    @Test("scrollableNavigationListTableView keeps selectionHighlightStyle .none after setting style .inset")
    func scrollableNavigationListTableViewConfiguration() {
        let (scrollView, tableView) = SelfSizingTableView.scrollableNavigationListTableView(minimumHeight: 64)
        #expect(scrollView.documentView === tableView)
        #expect(scrollView.hidesVisualEffectView == true)
        #expect(scrollView.minimumContentSize.height == CGFloat(64))
        #expect(tableView.refusesFirstResponder == true)
        #expect(tableView.style == .inset)
        #expect(tableView.selectionHighlightStyle == .none)
        #expect(tableView.headerView == nil)
    }

    @Test("clickable TagButton receives window hit-tests while non-clickable TagButton passes through to its row")
    func tagButtonHitTesting() throws {
        let clickableFixture = TagHitTestFixture(isTagClickable: true)
        defer { clickableFixture.tearDown() }
        let clickableTag = try #require(clickableFixture.tagButton)
        try #require(!clickableTag.frame.isEmpty)
        let clickableHit = clickableFixture.hitView(atCenterOf: clickableTag)
        #expect(clickableHit.map { $0 === clickableTag || $0.isDescendant(of: clickableTag) } == true)
        #expect(clickableTag.accessibilityRole() == .button)

        let displayOnlyFixture = TagHitTestFixture(isTagClickable: false)
        defer { displayOnlyFixture.tearDown() }
        let displayOnlyTag = try #require(displayOnlyFixture.tagButton)
        try #require(!displayOnlyTag.frame.isEmpty)
        let displayOnlyHit = try #require(displayOnlyFixture.hitView(atCenterOf: displayOnlyTag))
        #expect(displayOnlyHit !== displayOnlyTag && !displayOnlyHit.isDescendant(of: displayOnlyTag))
        #expect(displayOnlyHit.isDescendant(of: displayOnlyFixture.outlineView))
        #expect(displayOnlyTag.accessibilityRole() == .staticText)
    }
}

@MainActor
private final class TagHitTestFixture: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let window: NSWindow
    let outlineView: OutlineView
    private let rowItem = NSObject()
    private let isTagClickable: Bool

    init(isTagClickable: Bool) {
        self.isTagClickable = isTagClickable
        let (scrollView, outlineView): (NSScrollView, OutlineView) = OutlineView.scrollableSingleColumnOutlineView()
        self.outlineView = outlineView
        outlineView.style = .sourceList
        outlineView.rowHeight = 24
        scrollView.frame = NSRect(x: 0, y: 0, width: 260, height: 200)

        window = NSWindow(
            contentRect: NSRect(x: -6000, y: -6000, width: 260, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = scrollView
        window.orderFrontRegardless()

        super.init()
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.reloadData()
        scrollView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }

    var tagButton: TagButton? {
        (outlineView.view(atColumn: 0, row: 0, makeIfNecessary: false) as? TaggedCellView)?.tagButton
    }

    func hitView(atCenterOf view: NSView) -> NSView? {
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        return window.contentView?.superview?.hitTest(point)
    }

    func tearDown() {
        window.orderOut(nil)
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        item == nil ? 1 : 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        rowItem
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        false
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let cellView = outlineView.box.makeView(ofClass: TaggedCellView.self)
        cellView.titleLabel.stringValue = "SwiftUI.EnabledKey"
        cellView.tagButton.title = "Private"
        cellView.tagButton.isClickable = isTagClickable
        return cellView
    }
}

private final class TaggedCellView: TableCellView {
    let titleLabel = Label()
    let tagButton = TagButton()

    override func setup() {
        super.setup()
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stackView = NSStackView(views: [titleLabel, tagButton])
        stackView.orientation = .horizontal
        stackView.spacing = 6
        stackView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stackView)
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: topAnchor),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
        ])
    }
}

#endif
