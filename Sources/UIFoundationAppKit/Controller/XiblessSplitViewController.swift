#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

open class XiblessSplitViewController: NSSplitViewController {
    public init() {
        super.init(nibName: nil, bundle: nil)
    }

    public override init(nibName nibNameOrNil: NSNib.Name?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nil, bundle: nil)
    }
    
    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Lets a divider go with a collapsed pane however thick it is, where a ``SplitView`` was given its
    /// thickness. AppKit does so up to 2 points and leaves the gap of a thicker one (macOS 27.2).
    open override func splitView(_ splitView: NSSplitView, shouldHideDividerAt dividerIndex: Int) -> Bool {
        if (splitView as? SplitView)?.hasCustomDividerThickness == true { return true }
        return super.splitView(splitView, shouldHideDividerAt: dividerIndex)
    }
}

#endif
