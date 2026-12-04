#if FilterUI && canImport(Carbon)

import AppKit
import AssociatedObject
import Carbon
import UIFoundationAppKit
import UIFoundationAppleInternalObjC
private import UIFoundationCarbonInternal

// TODO: support filtering with custom fonts (e.g. monospaced)
// TODO: add customizable inset for filter field

/// A filtering menu.
///
/// If there is only one filter result when the enter key is pressed, that item will be selected and the menu will close.
@objcMembers open class FilteringMenu: NSMenu, NSMenuDelegate, NSSearchFieldDelegate, FilteringMenuFilterViewDelegate {
    static let filterFieldItemTag = 1000

    open private(set) var wrappedDelegate: NSMenuDelegate? // TODO: make private and only expose through `delegate`

    open var initiallyShowsFilterField = false
    var carbonMenu: Unmanaged<Menu>?

    private var delegateRespondsToMenuHasKeyEquivalentForEventTargetAction = false
    private var delegateRespondsToMenuUpdateItemAtIndexShouldCancel = false
    private var delegateRespondsToConfinementRectForMenuOnScreen = false
    private var delegateRespondsToMenuWillHighlightItem = false
    private var delegateRespondsToMenuWillOpen = false
    private var delegateRespondsToMenuDidClose = false
    private var delegateRespondsToNumberOfItemsInMenu = false
    private var delegateRespondsToMenuNeedsUpdate = false

    /// Set while a call is being forwarded to ``wrappedDelegate``. A delegate
    /// that forwards back to this menu re-enters here, and forwarding again
    /// would recurse until the stack overflows.
    private var isForwardingToWrappedDelegate = false

    // TODO: fix weird `menuNeedsUpdate` “unrecognized selector sent to instance” bug
    //
    // The getter reports the menu itself, which is how AppKit's delegate calls
    // reach the filtering. So a save-and-restore of `delegate`, or a delegate
    // proxy that captures the delegate it replaces, hands the menu itself to
    // the setter; wrapping itself would send every call round in a circle, so
    // that assignment keeps the delegate already wrapped.
    public override var delegate: NSMenuDelegate? {
        get { super.delegate }
        set {
            guard newValue !== self else { return }
            wrappedDelegate = newValue
            delegateRespondsToMenuHasKeyEquivalentForEventTargetAction = newValue?.responds(to: #selector(NSMenuDelegate.menuHasKeyEquivalent(_:for:target:action:))) ?? false
            delegateRespondsToMenuUpdateItemAtIndexShouldCancel = newValue?.responds(to: #selector(NSMenuDelegate.menu(_:update:at:shouldCancel:))) ?? false
            delegateRespondsToConfinementRectForMenuOnScreen = newValue?.responds(to: #selector(NSMenuDelegate.confinementRect(for:on:))) ?? false
            delegateRespondsToMenuWillHighlightItem = newValue?.responds(to: #selector(NSMenuDelegate.menu(_:willHighlight:))) ?? false
            delegateRespondsToMenuWillOpen = newValue?.responds(to: #selector(NSMenuDelegate.menuWillOpen(_:))) ?? false
            delegateRespondsToMenuDidClose = newValue?.responds(to: #selector(NSMenuDelegate.menuDidClose(_:))) ?? false
            delegateRespondsToNumberOfItemsInMenu = newValue?.responds(to: #selector(NSMenuDelegate.numberOfItems(in:))) ?? false
            delegateRespondsToMenuNeedsUpdate = newValue?.responds(to: #selector(NSMenuDelegate.menuNeedsUpdate(_:))) ?? false
        }
    }

    public static var invertedControlAndSpaceCharacterSet = {
        var set = NSMutableCharacterSet.controlCharacters
        set.insert(charactersIn: " ")
        return set.inverted
    }()

    open var singleVisibleMenuItem: NSMenuItem? {
        let visibleItems = items.filter { $0.tag != Self.filterFieldItemTag && !$0.isHidden }
        return visibleItems.count == 1 ? visibleItems.first! : nil
    }

    /// Initializes and returns a filtering menu.
    ///
    /// FilteringMenu needs `-[NSMenu highlightItem:]` and `-[NSMenu _handleCarbonEvents:count:handler:]` in order to work.
    /// If `NSMenu` doesn’t repsond to these private selectors the menu will fall back to the standard type-select behavior.
    public override init(title: String) {
        super.init(title: title)
        super.delegate = self

        guard responds(to: #selector(highlight(_:))) else { return }
        guard responds(to: #selector(_handleCarbonEvents(_:count:handler:))) else { return }

        let eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassMenu), eventKind: UInt32(kEventMenuOpening)),
            EventTypeSpec(eventClass: OSType(kEventClassMenu), eventKind: UInt32(kEventMenuClosed)),
        ]

        _handleCarbonEvents(eventTypes, count: 2) { menu, handler, event in
            guard let menu = menu as? Self else { return noErr }

            if GetEventClass(event) == kEventClassMenu {
                if GetEventKind(event) == kEventMenuOpening {
                    GetEventParameter(
                        event,
                        EventParamName(kEventParamDirectObject),
                        EventParamType(typeMenuRef),
                        nil,
                        MemoryLayout.size(ofValue: menu.carbonMenu),
                        nil,
                        &menu.carbonMenu
                    )
                } else if GetEventKind(event) == kEventMenuClosed {
                    menu.carbonMenu = nil
                }
            }

            return noErr
        }
    }

    @available(*, unavailable)
    public required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    open func makeFilterFieldItem() -> NSMenuItem {
        let view = FilteringMenuFilterView()
        view.delegate = self
        view.filterField.delegate = self

        let item = NSMenuItem()
        item.tag = Self.filterFieldItemTag
        item.view = view
        view.menuItem = item
        return item
    }

    /// The menu typing goes to: follows the highlighted item's submenu down
    /// from `menu` for as long as that submenu is open.
    ///
    /// The two closures stand in for AppKit and Carbon — the highlighted
    /// item's submenu, and whether a submenu is being tracked — so the walk
    /// can be tested without a menu on screen.
    static func deepestOpenMenu(
        startingAt menu: NSMenu,
        highlightedSubmenu: (NSMenu) -> NSMenu?,
        isOpen: (NSMenu) -> Bool
    ) -> NSMenu {
        // Stop at the first submenu that is not open. The walk used to loop
        // until the highlighted item had no submenu at all, so a closed one
        // below an open one spun the main thread forever as the user typed.
        var targetMenu = menu
        while let submenu = highlightedSubmenu(targetMenu), submenu !== menu, isOpen(submenu) {
            targetMenu = submenu
        }
        return targetMenu
    }

    open func setUpFilterField(in menu: NSMenu, with string: String) {
        let targetMenu = Self.deepestOpenMenu(
            startingAt: menu,
            highlightedSubmenu: { $0.highlightedItem?.submenu },
            isOpen: { submenu in
                guard let carbonMenu = (submenu as? Self)?.carbonMenu?.takeUnretainedValue() else { return false }
                var data = MenuTrackingData()
                return GetMenuTrackingData(carbonMenu, &data) == noErr
            }
        )

        var filterFieldItem = targetMenu.item(withTag: Self.filterFieldItemTag)
        if filterFieldItem == nil {
            filterFieldItem = (targetMenu as! Self).makeFilterFieldItem()
            if let view = filterFieldItem!.view as? FilteringMenuFilterView {
                view.setFrameSize(NSMakeSize(max(size.width, 182), view.frame.height))
                view.initialStringValue = string
                filterFieldItem!.title = string
                targetMenu.insertItem(filterFieldItem!, at: 0)
                highlightFilterFieldItem(in: targetMenu)
                performFiltering(with: string, in: targetMenu)
            }
        }

        if isFilterFieldScrolledOutOfView(in: targetMenu) {
            highlightFilterFieldItem(in: targetMenu)
            performFiltering(with: string, in: targetMenu)
        }
    }

    open func highlightFilterFieldItem(in menu: NSMenu) {
        menu.highlight(menu.item(withTag: Self.filterFieldItemTag))
    }

    open func isFilterFieldScrolledOutOfView(in menu: NSMenu) -> Bool {
        guard let menu = menu as? FilteringMenu, let menu = menu.carbonMenu?.takeUnretainedValue() else { return false }

        var data = MenuTrackingData()
        guard GetMenuTrackingData(menu, &data) == noErr else { return false }
        return data.virtualMenuTop < data.itemRect.top
    }

    open func performFiltering(with string: String, in menu: NSMenu) {
        guard let menu = menu as? FilteringMenu else { return }

        // Only an open menu has a Carbon menu, and only a fetched content view
        // may be used: the storage is uninitialised until the call fills it.
        let contentView: Unmanaged<HIView>? = menu.carbonMenu.flatMap { carbonMenu in
            let contentViewStorage = UnsafeMutablePointer<Unmanaged<HIView>>.allocate(capacity: 1)
            defer { contentViewStorage.deallocate() }
            let status = HIMenuGetContentView(carbonMenu.takeUnretainedValue(), ThemeMenuType(kThemeMenuItemHierarchical), contentViewStorage)
            return status == noErr ? contentViewStorage.pointee : nil
        }
        if let contentView {
            HIViewSetDrawingEnabled(contentView.takeUnretainedValue(), false)
        }

        let items = menu.items.filter { $0.tag != Self.filterFieldItemTag }

        for item in items {
            item.isHidden = !string.isEmpty

            if let attributedTitle = item.filteringMenuOriginalAttributedTitle as? NSAttributedString {
                item.attributedTitle = attributedTitle
                item.filteringMenuOriginalAttributedTitle = nil
            } else if item.filteringMenuOriginalAttributedTitle is NSNull {
                item.attributedTitle = nil
                item.filteringMenuOriginalAttributedTitle = nil
            }
        }

        for (item, result) in items.fuzzyMatch(string) {
            item.isHidden = false

            // TODO: consider turning secondaryLabelColor into tertiaryLabelColor for existing attributed titles while filtering

            let attributedTitle = NSMutableAttributedString(string: item.title, attributes: [
                .foregroundColor: NSColor.secondaryLabelColor, // .withAlphaComponent(0.9)
            ])

            for range in result.parts {
                attributedTitle.addAttributes(
                    [.foregroundColor: NSColor.textColor, .font: NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)],
                    range: range
                )
            }

            item.filteringMenuOriginalAttributedTitle = item.attributedTitle ?? NSNull()
            item.attributedTitle = attributedTitle
        }

        if let contentView {
            HIViewSetDrawingEnabled(contentView.takeUnretainedValue(), true)
            HIViewSetNeedsDisplay(contentView.takeUnretainedValue(), true)
        }
    }

    open func filterFieldShouldTakeFocus(_ filterField: FilterSearchField) -> Bool {
        let firstResponder = filterField.window?.firstResponder
        let textView = firstResponder as? NSTextView
        if firstResponder == filterField || (textView?.isFieldEditor == true && textView?.delegate as? Self? == self) {
            return false
        } else {
            filterField.window?.makeFirstResponder(filterField)
            return true
        }

//    let textView = filterField.window?.firstResponder as? NSTextView
//    if textView?.isFieldEditor == false || textView?.delegate as? FilteringMenu != self {
//      filterField.window?.makeFirstResponder(filterField)
//    }
//    return true
    }

    // MARK: - Menu Delegate

    /// Calls the wrapped delegate, unless this call is already inside one —
    /// then the delegate has forwarded back here, and `nil` ends the circle.
    private func forwardToWrappedDelegate<Result>(_ call: (NSMenuDelegate) -> Result?) -> Result? {
        guard !isForwardingToWrappedDelegate, let wrappedDelegate else { return nil }
        isForwardingToWrappedDelegate = true
        defer { isForwardingToWrappedDelegate = false }
        return call(wrappedDelegate)
    }

    open func menuNeedsUpdate(_ menu: NSMenu) {
        _ = forwardToWrappedDelegate { $0.menuNeedsUpdate?(menu) }
    }

    open func numberOfItems(in menu: NSMenu) -> Int {
        return forwardToWrappedDelegate { $0.numberOfItems?(in: menu) } ?? 0
    }

    open func menu(_ menu: NSMenu, update item: NSMenuItem, at index: Int, shouldCancel: Bool) -> Bool {
        return forwardToWrappedDelegate { $0.menu?(menu, update: item, at: index, shouldCancel: shouldCancel) } ?? false
    }

    open func menuHasKeyEquivalent(_ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>, action: UnsafeMutablePointer<Selector?>) -> Bool {
        return forwardToWrappedDelegate { $0.menuHasKeyEquivalent?(menu, for: event, target: target, action: action) } ?? false
    }

    open func menuWillOpen(_ menu: NSMenu) {
        _ = forwardToWrappedDelegate { $0.menuWillOpen?(menu) }

        let filterFieldItem = menu.item(withTag: Self.filterFieldItemTag)
        if initiallyShowsFilterField {
            if filterFieldItem == nil {
                setUpFilterField(in: menu, with: "")
            }
        } else if let filterFieldItem {
            menu.removeItem(filterFieldItem)
        }

        performFiltering(with: "", in: menu)

        if menu.supermenu == nil || !(menu.supermenu is Self) {
            let eventTypes = [
                EventTypeSpec(eventClass: OSType(kEventClassMenu), eventKind: UInt32(kEventMenuMatchKey)),
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventRawKeyDown)),
            ]

            menu._handleCarbonEvents(eventTypes, count: 2) { [self] menu, handler, event in
                if GetEventClass(event) == kEventClassMenu, GetEventKind(event) == kEventMenuMatchKey {
                    var textEvent: EventRef!
                    GetEventParameter(event, EventParamName(kEventParamEventRef), typeEventRef, nil, MemoryLayout.size(ofValue: textEvent), nil, &textEvent)

                    // A key event without text (or a failed lookup) leaves the
                    // size unset; allocating from it would trap.
                    var actualSize: size_t = 0
                    guard textEvent != nil,
                          GetEventParameter(textEvent, EventParamName(kEventParamKeyUnicodes), typeUnicodeText, nil, 0, &actualSize, nil) == noErr,
                          actualSize > 0
                    else { return OSStatus(eventNotHandledErr) }
                    let text = UnsafeMutablePointer<UniChar>.allocate(capacity: actualSize)
                    GetEventParameter(textEvent, EventParamName(kEventParamKeyUnicodes), typeUnicodeText, nil, actualSize, nil, text)

                    var modifiers: UInt32 = 0
                    GetEventParameter(textEvent, EventParamName(kEventParamKeyModifiers), typeUInt32, nil, 4, nil, &modifiers)
                    let commandKeyDown = modifiers & UInt32(cmdKey) == UInt32(cmdKey)

                    let string = NSString(characters: text, length: actualSize >> 1) as String
                    text.deallocate()

                    if string.rangeOfCharacter(from: Self.invertedControlAndSpaceCharacterSet) != nil {
                        if !commandKeyDown {
                            setUpFilterField(in: menu, with: string)
                            return OSStatus(menuItemNotFoundErr)
                        }
                    }
                }

                return OSStatus(eventNotHandledErr)
            }
        }
    }

    open func menuDidClose(_ menu: NSMenu) {
        if !initiallyShowsFilterField {
            item(withTag: Self.filterFieldItemTag)?.view = nil
        }

        _ = forwardToWrappedDelegate { $0.menuDidClose?(menu) }
    }

    open func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        _ = forwardToWrappedDelegate { $0.menu?(menu, willHighlight: item) }
    }

    open func confinementRect(for menu: NSMenu, on screen: NSScreen?) -> NSRect {
        return forwardToWrappedDelegate { $0.confinementRect?(for: menu, on: screen) } ?? .zero
    }

    // MARK: - Control Text Editing Delegate

    open func controlTextDidChange(_ notification: Notification) {
        guard
            let field = notification.object as? FilterSearchField,
            let view = field.superview as? FilteringMenuFilterView,
            let menu = view.menuItem.menu
        else { return }

        performFiltering(with: field.stringValue, in: menu)
    }

    open func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            control.nextResponder?.keyDown(with: NSApp.currentEvent!)
            return true

        case #selector(NSResponder.moveLeft(_:)):
            if textView.string.count == 0 {
                control.nextResponder?.keyDown(with: NSApp.currentEvent!)
                return true
            } else {
                return false
            }

        case #selector(NSResponder.insertNewline(_:)):
            if let item = singleVisibleMenuItem {
                highlight(item)
                control.nextResponder?.keyDown(with: NSApp.currentEvent!)
                return true
            } else {
                return false
            }

        default:
            return false
        }
    }

    // MARK: - Filter View Delegate

    func filterView(_ filterView: FilteringMenuFilterView, makeFilterFieldKey filterField: FilterSearchField) {
        guard let window = filterView.window else { fatalError() }

        if !window.isKeyWindow {
            window.makeKey()
            window.acceptsMouseMovedEvents = true
        }

        if filterFieldShouldTakeFocus(filterField) {
            highlightFilterFieldItem(in: filterView.menuItem.menu!)
            // window.makeFirstResponder(nil)
            window.makeFirstResponder(filterField)
        }

        performFiltering(with: filterField.stringValue, in: filterView.menuItem.menu!)
    }
}

private extension NSMenuItem {
    /// The `attributedTitle` an item had before filtering highlighted it — `NSNull` when it had none,
    /// `nil` when nothing is saved. `NSObject?` rather than `Any?`, which the macro cannot read back as `nil`.
    @AssociatedObject(.retain(.atomic))
    var filteringMenuOriginalAttributedTitle: NSObject?
}

#endif
