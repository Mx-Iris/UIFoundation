# UIFoundation

> **This framework is currently under development, and the stability of any API is not guaranteed.**

A Swift package providing foundational UI components and utilities on top of AppKit/UIKit. Primarily targets macOS (AppKit) with cross-platform support for iOS, tvOS, visionOS, and Mac Catalyst.

## Requirements

- Swift 6.2+ (language mode: Swift 5)
- macOS 14+ / iOS 13+ / Mac Catalyst 13+ / tvOS 13+ / visionOS 1+

## Installation

### Swift Package Manager

```swift
dependencies: [
    .package(url: "https://github.com/Mx-Iris/UIFoundation", from: "0.1.0")
]
```

### Products

| Product | Description |
|---------|-------------|
| **UIFoundation** | Umbrella library re-exporting all public sub-modules |
| **UIFoundationToolbox** | Standalone extensions and utilities (usable independently) |
| **UIFoundationAppleInternal** | Private API wrappers (**App Store rejection risk**) |

### Using with AppKitPlus

If your app links [AppKitPlus](https://github.com/AppKitSupportProgram/AppKitPlus-Release), **enable the `AppKitPlus` trait**:

```swift
.package(
    url: "https://github.com/Mx-Iris/UIFoundation",
    branch: "main",
    traits: ["AppKitPlus"]
)
```

Both packages extend the same AppKit types, and with the trait on UIFoundation steps aside wherever AppKitPlus already provides a member — `NSEdgeInsets`'s `Equatable` conformance, for one. With AppKitPlus linked but the trait off, each package ships its own copy and code that imports both fails to compile with an ambiguous `==`. The trait also makes `LayerBackedView` and `LayerBackedViewController` build on AppKitPlus's layer-backed base classes, and `LayerBackedView`'s corner radius, background colour, border and shadow then come from AppKitPlus's `NSLayerBackedView` rather than from this package's renderer — same names, see [LayerBackground.md](Documentations/LayerBackground.md#11-with-the-appkitplus-trait). The trait requires AppKitPlus 0.24.0 or later.

## Usage

### Xibless Base Classes

All views and controllers are created purely in code — no Xib or Storyboard required. Override `setup()` for initialization:

```swift
class MyView: XiblessView {
    let titleLabel = NSTextField(labelWithString: "")

    override func setup() {
        addSubview(titleLabel)
    }
}
```

Typed view controllers with generic `contentView`:

```swift
class MyViewController: XiblessViewController<MyView> {
    override func viewDidLoad() {
        super.viewDidLoad()
        contentView.titleLabel.stringValue = "Hello"
    }
}
```

`LayerBackedView` provides built-in support for corner radius, border, shadow, and background color — all with automatic redraw on property change:

```swift
class CardView: LayerBackedView {
    override func setup() {
        cornerRadius = 12
        backgroundColor = .white
        shadowRadius = 4
        shadowOpacity = 0.15
        borderWidth = 1
        borderColor = .separatorColor
    }
}
```

### `.box` Namespace Extensions

All extensions on framework types use the `.box` namespace (via [FrameworkToolbox](https://github.com/Mx-Iris/FrameworkToolbox)) to avoid naming collisions:

```swift
let cell = tableView.box.makeView(ofClass: MyCell.self)
tableView.box.scrollRowToVisible(row, animated: true, scrollPosition: .centeredVertically)

if tableView.box.hasValidClickedRow { /* ... */ }

let labels = view.box.subviews(type: NSTextField.self, depth: .max)
view.box.sendToFront()

// Content starts at the top left even when the document view is not flipped (a stack view):
// the scroll view comes with a FlippedClipView.
let scrollView = NSScrollView.box.makeFlipped()
```

### Closure-Based Target-Action

Convert target-action to closures on `NSControl`, `NSMenuItem`, `NSGestureRecognizer`, `NSToolbarItem`, `NSColorPanel`:

```swift
button.box.actionBlock = { sender in
    print("Clicked: \(sender)")
}

let click = NSClickGestureRecognizer { recognizer in
    print("Clicked at \(recognizer.location)")
}

menuItem.box.action { item in
    print("Selected: \(item.title)")
}
```

### Typed Notification Messages

The typed notification messages Apple declares for AppKit (macOS 27) and UIKit (iOS 26), backported to every OS this package supports: 137 AppKit and 71 UIKit messages, each in its type's `Backport` namespace, built on FrameworkToolbox's `NotificationCenter.Backport`:

```swift
import UIFoundation
import FoundationToolbox

let token = NotificationCenter.default.addObserver(of: window, for: .didBecomeKey) { message in
    print(message.window.title)   // message: NSWindow.Backport.DidBecomeKeyMessage
}
```

Each message reads and writes its notification exactly as Apple's does — the conversions were taken from Apple's binaries and are tested against Apple's own messages. When the deployment target reaches macOS 27 / iOS 26, delete `Backport.` and the code uses Apple's API.

See [`Documentations/NotificationMessages.md`](Documentations/NotificationMessages.md) for the full list and the contracts — `NSWorkspace` messages arrive only on `NSWorkspace.shared.notificationCenter`, and a notification missing a required value never reaches the observer.

### Async Document

`AsyncDocument` is an `NSDocument` whose reading and writing are `async` and run off the main thread. A subclass splits each into a quick synchronous step on the main actor and an `async` step that touches the disk:

```swift
final class NoteDocument: AsyncDocument<String> {
    var text = ""

    override class var autosavesInPlace: Bool { true }

    override func snapshot(ofType typeName: String, for saveOperation: SaveOperationType) throws -> String {
        text
    }

    nonisolated override func write(_ snapshot: String, to url: URL, context: WriteContext) async throws {
        try Data(snapshot.utf8).write(to: url)
    }

    nonisolated override func readSnapshot(from url: URL, ofType typeName: String) async throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    override func apply(_ snapshot: String, ofType typeName: String) throws {
        text = snapshot
    }
}
```

An edit made while a save is being written stays out of that save, an error from any step reaches NSDocument, and documents open on a background thread. `NSDocument.box` adds `async` versions of the operations that report back through a delegate and a selector:

```swift
if await document.box.canClose() {
    document.close()
}
```

See [`Documentations/AsyncDocument.md`](Documentations/AsyncDocument.md) for the contracts — `write` and `readSnapshot` must never hop to the main actor, and a document that does not autosave in place saves synchronously.

### `@ViewInvalidating` Property Wrapper

Auto-triggers view invalidation when property values change:

```swift
class BadgeView: LayerBackedView {
    @ViewInvalidating(.display)
    var badgeColor: NSColor = .systemRed

    @ViewInvalidating(.display, .layout)
    var badgeSize: CGFloat = 8
}
```

### Declarative View Hierarchy

Build view hierarchies declaratively with `@ViewHierarchyBuilder`:

```swift
view.hierarchy {
    ViewItem(headerView) {
        titleLabel
        subtitleLabel
    }
    ViewItem(contentView) {
        ControllerItem(childViewController)
    }
}
```

### SwiftUI-Style Stack Views

`HStackView` and `VStackView` with result builder syntax, `Spacer()`, and layout modifiers:

```swift
let toolbar = HStackView(spacing: 8) {
    iconView.size(width: 24, height: 24)
    titleLabel
    MaxSpacer()
    closeButton.size(30)
}

let sidebar = VStackView(spacing: 12) {
    headerView
    Spacer(spacing: 4)
    listView
}
```

### Constraint DSL

Create and activate constraints with typed access to the view's anchors:

```swift
label.makeConstraints { make in
    make.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16)
    make.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16)
    make.centerYAnchor.constraint(equalTo: view.centerYAnchor)
}
```

### Quick Action Bar

Enable the `QuickActionBar` trait to present a Spotlight-style search panel:

```swift
.package(
    url: "https://github.com/Mx-Iris/UIFoundation",
    from: "0.13.0",
    traits: ["QuickActionBar"]
)
```

```swift
let actionBar = QuickActionBar(configuration: .init(
    placeholderText: "Search",
    width: 640,
    cornerRadius: 12
))
actionBar.contentSource = self
actionBar.present(parentWindow: window)

actionBar.cancel()

if actionBar.resumePresentation() {
    // An in-progress dismissal was reversed without recreating the panel.
}
```

The bar's look and behaviour live in `configuration` — placeholder, search image, width, results height, corner radius, keyboard shortcuts and the click count that activates a row — and each `present` uses a copy of it, so a change made while the bar is open applies the next time. The corner radius defaults to 28 points on macOS 26 and later, half of the collapsed bar's height. The older `present(parentWindow:placeholderText:…)` still works, deprecated.

`resumePresentation()` returns `true` only while the existing panel is dismissing. Its fade and transform animations continue from their current presentation values, allowing repeated shortcut presses to reverse the transition smoothly.

Escape works the way it does in Spotlight: with text in the search field it clears the query and searches again for the empty term — which collapses the results, unless your content source returns some for an empty term — and only on an empty field does it close the bar. `quickActionBarDidCancel(_:)` is called for the close, not for the clear. The results expand and collapse along Spotlight's own spring, `Spring(duration: 0.3, bounce: 0.2)`.

On macOS 26 and later the bar can show round browse buttons beside the search field, like Spotlight's Applications, Files, Actions and Clipboard. There are none by default:

```swift
actionBar.browseItems = [
    QuickActionBar.BrowseItem(
        title: "Applications",
        image: NSImage(systemSymbolName: "appstore", accessibilityDescription: nil)!
    ) { actionBar in
        actionBar.cancel()
        showApplications()
    },
]
```

They bud out of the search field shortly after the bar appears and draw back into it when a query brings up results, with Spotlight's own springs and its merging glass. A click calls the item's `action` and leaves the bar open.

### Tab Bar

Enable the `TabBar` trait for a multi-tab control styled after the macOS 26 window tab bar:

```swift
.package(
    url: "https://github.com/Mx-Iris/UIFoundation",
    from: "0.13.0",
    traits: ["TabBar"]
)
```

```swift
let tabBar = TabBar()
tabBar.dataSource = self
tabBar.delegate = self
tabBar.reloadTabs()
```

`SystemStyle` — the default — replicates the macOS 26 window tab bar: a Liquid-Glass pill per tab, hairline separators, and overflow that folds into compressed piles at both ends rather than shrinking past 120 pt. Its geometry and animation are matched against a live `NSTabBar`.

See [`Documentations/TabBar.md`](Documentations/TabBar.md) for the full guide — the data source and delegate, how items are matched across a reload, which side owns the selection, and the stacking and scrolling models.

### System HUD

Enable the `SystemHUD` trait for the volume-HUD-shaped floating panel — a vibrancy backdrop with an optional glyph above a single line of text:

```swift
.package(
    url: "https://github.com/Mx-Iris/UIFoundation",
    from: "0.13.0",
    traits: ["SystemHUD"]
)
```

```swift
SystemHUD.default.configuration.image = NSImage(named: "Build")
SystemHUD.default.configuration.title = "Build Succeeded"
SystemHUD.default.show(delay: 1.0)
```

The panel sizes itself to its content — never below `minimumSize`, never wider than the screen, truncating an over-long title instead — and re-centres on the active screen every time it is shown. It ignores mouse events and shows over full-screen windows, so it is safe to raise from anywhere. Showing again during the fade-out stops that fade and restores full opacity.

See [`Documentations/SystemHUD.md`](Documentations/SystemHUD.md) for the full guide.

### Navigation

Enable the `Navigation` trait for a `UINavigationController`-shaped container: a view controller stack, a push / pop parallax transition, and a two-finger swipe back.

```swift
.package(
    url: "https://github.com/Mx-Iris/UIFoundation",
    from: "0.13.0",
    traits: ["Navigation"]
)
```

```swift
let navigationController = NavigationController(rootViewController: LibraryViewController())
window.contentViewController = navigationController

navigationController.pushViewController(AlbumViewController(album: album), animated: true)
navigationController.popToRootViewController(animated: true)
```

AppKit ships no navigation container, so the container itself is ported from the one the macOS App Store built for itself rather than from UIKit — the App Store's version is a real stack, is AppKit-native throughout (`NSAnimationContext`, `NSView.frame`, `NSEvent` swipe tracking), and uses no private API.

Two looks ship, both measured from the originals. `.uiKit` — the default — reproduces `UINavigationController`'s push: 0.35 s ease-in-ease-out, the outgoing page counter-sliding 30 % of the width under a 10 % black dim, with a 9 pt shadow trailing the arriving page's edge. `.appStore` reproduces the App Store's, which is flatter on purpose: `cubic-bezier(0.1878, 0.0023, 0.5399, 0.9629)`, 25.27 % counter-slide, 22 % dim, no shadow.

```swift
navigationController.configuration = .appStore          // or adjust one knob at a time
navigationController.configuration.parallaxFactor = 0.4
```

`transitionDelegate` replaces the animation outright.

There is no navigation bar: titles and back buttons stay the host's, driven off `NavigationControllerDelegate`. Pages are positioned by frame inside the container, so lay a page out with constraints internally and never pin it to anything outside.

See [`Documentations/Navigation.md`](Documentations/Navigation.md) for the full guide — the contracts a host has to keep, the configuration surface, and how to write a custom transition.

### Welcome Panel

Enable the `WelcomePanel` trait for the Xcode-style welcome window — app icon, name and version above a short action list on the left, a recent-project list on the right:

```swift
.package(
    url: "https://github.com/Mx-Iris/UIFoundation",
    from: "0.13.0",
    traits: ["WelcomePanel"]
)
```

```swift
var configuration = WelcomePanelController.Configuration(style: .xcode15)
configuration.primaryAction = .init(
    image: NSImage(systemSymbolName: "plus.square", accessibilityDescription: nil),
    title: "Create New File…",
    action: { _ in NSDocumentController.shared.newDocument(nil) }
)

let panel = WelcomePanelController(configuration: configuration)
panel.dataSource = self
panel.delegate = self
panel.showWindow(nil)
```

Three styles imitate three Xcode generations: `.xcode14` is a titled window with a "show this window on launch" checkbox and two-line action rows; `.xcode15` is borderless and rounded over a vibrancy backdrop with title-only pills; `.xcode26` is a measured replica of Xcode 26's own welcome window — a 20 pt radius, `.fullScreenUI` material behind both panes, a 36 pt bold title, capsule action rows, and the blue icon glow Xcode draws in dark mode.

The project list is pulled, not pushed — the data source is re-asked when it is assigned, on every `showWindow(_:)`, and whenever the window becomes visible again. Return `true` from `welcomePanelUsesRecentDocumentURLs(_:)` to take the list straight from `NSDocumentController` instead of supplying one.

See [`Documentations/WelcomePanel.md`](Documentations/WelcomePanel.md) for the full guide — the seven host contracts and the style table — and [`Researchs/Xcode26-WelcomeWindow-Internals.md`](Researchs/Xcode26-WelcomeWindow-Internals.md) for how the Xcode 26 style was measured.

### Cross-Platform Typealias

`UIFoundationTypealias` provides `NSUI`-prefixed aliases (`NSUIView`, `NSUIColor`, `NSUIFont`, etc.) enabling cross-platform code without `#if canImport` branching:

```swift
class MyView: NSUIView {
    var textColor: NSUIColor = .labelColor
    var font: NSUIFont = .systemFont(ofSize: 14)
}
```

## Agent Plugin

The `uifoundation` plugin teaches coding agents to work with this library. Its
`uifoundation-widgets` skill covers what UIFoundation already provides before an agent
hand-rolls AppKit code — the scrollable view factories, `.box` cell reuse, the stack views,
the toolbar and menu result builders — and the traps in `Label`, `ScrollView` and the
builders. Its `uifoundation-settings-layer` skill covers wiring an app's settings on
`PersistentSettings`, including the two mistakes that silently stop settings from
persisting. It is skills only — add the package itself separately (see
[Installation](#installation)).

**Claude Code** — inside a session:

```
/plugin marketplace add Mx-Iris/UIFoundation
/plugin install uifoundation@uifoundation
```

**Codex**:

```bash
codex plugin marketplace add Mx-Iris/UIFoundation
codex plugin add uifoundation@uifoundation
```

**Antigravity**:

```bash
agy plugin install https://github.com/Mx-Iris/UIFoundation/tree/main/AgentPlugins/uifoundation
```

An installed plugin only picks up a new release when its `version` changes. To pull one in:
`claude plugin marketplace update uifoundation` then
`claude plugin update uifoundation@uifoundation` for Claude Code,
`codex plugin marketplace upgrade uifoundation` for Codex, or re-run the `agy plugin install`
command above for Antigravity.

## Dependencies

- [FrameworkToolbox](https://github.com/Mx-Iris/FrameworkToolbox) — Provides the `.box` namespace pattern and `NotificationCenter.Backport`, which the typed notification messages build on
- [AssociatedObject](https://github.com/p-x9/AssociatedObject) — `@AssociatedObject` macro for runtime-associated properties
- [AppKitPlus](https://github.com/AppKitSupportProgram/AppKitPlus-Release) — only with the `AppKitPlus` trait (see [Using with AppKitPlus](#using-with-appkitplus))

## License

UIFoundation is available under the MIT license. See the [LICENSE](LICENSE) file for more information.
