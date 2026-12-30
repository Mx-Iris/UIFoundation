# Settings Window and Scene

> A System Settings-shaped presentation for SwiftUI and AppKit apps: a sidebar of pages — or, with
> one configuration value, the classic toolbar tabs of a Safari-style settings window — grouped
> forms, and a settings model that persists itself. The host writes an `@Observable` reference model
> and a list of pages; saving, debouncing, loading and change notification come with the box.
> A search field finds pages, and the settings a page declares, then opens the page, scrolls to the
> setting and briefly outlines it ([§ Search](#search)). One more configuration value draws the
> window on frosted glass ([§ Glass background](#glass-background)) or in a colour of the app's
> ([§ Tinted background](#tinted-background)), and a page can take the place the Apple Account has in
> System Settings ([§ Prominent pages](#prominent-pages-and-setting-rows)).
>
> Ships behind the opt-in SPM trait `Settings`, in two modules — `UIFoundationSettings` (the model
> layer) and `UIFoundationSettingsUI` (the presentation layer). The model layer builds on every
> platform Observation does — macOS 14, iOS 17, Mac Catalyst 17, tvOS 17, watchOS 10, visionOS 1 —
> and its sources are wrapped in `#if Settings`. In the presentation layer, what a page is written
> with — `AppSettings`, `SettingsForm`, `SettingsRow`, `SettingsPage`, `SettingsPageIcon` — builds on macOS 14, iOS 17,
> Mac Catalyst 17 and visionOS 1, so one SwiftUI page serves both; the hosts differ: the window on
> macOS, `SettingsViewController` / `SettingsNavigationStack` on iOS, Mac Catalyst and visionOS
> ([§ On iOS](#on-ios-mac-catalyst-and-visionos)). tvOS and watchOS get the store only.
>
> Extracted from RuntimeViewer's `RuntimeViewerSettings` / `RuntimeViewerSettingsUI`; the decision
> record is [Evolution 0002](Evolutions/0002-reusable-settings-window.md).

---

## Contents

- [1. Getting started](#1-getting-started)
- [2. The settings model](#2-the-settings-model)
- [3. Reading and writing settings](#3-reading-and-writing-settings)
- [4. Choosing a presentation](#4-choosing-a-presentation)
  - [Toolbar style](#toolbar-style)
  - [Glass background](#glass-background)
  - [Tinted background](#tinted-background)
  - [Prominent pages and setting rows](#prominent-pages-and-setting-rows)
- [5. Page navigation](#5-page-navigation)
  - [Search](#search)
- [6. Persistence](#6-persistence)
  - [External changes](#external-changes)
  - [iCloud synchronization](#icloud-synchronization)
- [7. What redraws, and when](#7-what-redraws-and-when)
- [8. Contracts and limits](#8-contracts-and-limits)

---

## 1. Getting started

```swift
.package(url: "…/UIFoundation", traits: ["Settings"])   // SPM dependency
swift build --traits Settings                           // CLI
```

```swift
import UIFoundationSettings      // model layer
import UIFoundationSettingsUI    // window layer
import Observation

@Observable
@SettingsModel
final class Settings: PersistentSettings {
    var general = General()
    var appearance = Appearance()

    struct General: Codable, Sendable {
        var confirmsBeforeQuitting = true
        var recentDocumentCount = 10
    }

    struct Appearance: Codable, Sendable {
        var usesLargeText = false
    }

    init() {}

    private enum CodingKeys: String, CodingKey {
        case general
        case appearance
    }

    required init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        general = try container.decodeIfPresent(General.self, forKey: .general) ?? General()
        appearance = try container.decodeIfPresent(Appearance.self, forKey: .appearance) ?? Appearance()
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(general, forKey: .general)
        try container.encode(appearance, forKey: .appearance)
    }

    @MainActor
    static let store = SettingsStore(
        defaultValue: Settings(),
        storage: FileSystemSettingsStorage(applicationDirectoryName: "MyApp")
    )
}

// Collapses the model parameter, so call sites read `@Setting(\.general)`.
typealias Setting<Value> = AppSettings<Settings, Value>
```

```swift
// At launch:
await Settings.store.load()

// Wherever the window is opened from:
let settingsWindowController = SettingsWindowController {
    SettingsPage("General", symbol: "gearshape") { GeneralPage() }
    SettingsPage("Appearance", symbol: "paintpalette", tint: .purple) { AppearancePage() }
}
settingsWindowController.showWindow(nil)
```

A full worked example lives in the demo browser — `UIFoundationExample-macOS`, the **Settings
Window** entry (`Demos/SettingsDemoViewController.swift`): an eight-page settings panel for an
imaginary workbench app in its own window, with a page list that changes with the settings
themselves, a prominent Server page made of `SettingsRow`s, and a row of host-side controls that drive
the window's navigation and background from outside it.

**Scoped to its own split view.** Embedding the panel inside an app that has its own sidebar leaves
that sidebar exactly as the host configured it — see [§8](#sidebar-collapsing).

Two modules rather than one because reading settings and *showing* the settings window are separate
jobs: services, coordinators and view models all read settings, while exactly one place opens the
window. A module that only reads settings depends on `UIFoundationSettings` and never pulls in
`NavigationSplitView` or a window controller.

| Module | Contains |
|---|---|
| `UIFoundationSettings` | `SettingsStorage` / `FileSystemSettingsStorage`, `SettingsModel`, `SettingsStore`, `PersistentSettings`, the `@SettingsModel` / `@PersistenceIgnored` / `@CloudSynchronized` macros, `PersistedProperty`, and `SettingsCloudSynchronization`. Imports neither AppKit nor SwiftUI. |
| `UIFoundationSettingsUI` | `SettingsWindowController` / `SettingsWindow`, `SettingsScene`, `SettingsRootView`, `SettingsConfiguration` (with its `Style`), `SettingsPage` + `@SettingsPageBuilder`, `SettingsForm`, `SettingsRow`, `SettingsPageIcon`, `SettingsNavigator`, the `AppSettings` property wrapper, the `settingsStyle` environment value, `SettingsCloudSynchronizationToggle`, and search: `SettingsSearchItem` + `@SettingsSearchItemBuilder` and the `settingsSearchTarget(_:)` modifier. |

Neither module joins the `UIFoundation` umbrella. That kept their macOS 14 floor off every consumer
while the package deployed lower; the package floor is macOS 14 too now, and whether to fold them in
has not been decided. Neither brings a dependency-injection framework or an introspection package.
`UIFoundationSettings` does build a macro plugin, `UIFoundationSettingsMacros`, for
[`@SettingsModel`](#2-the-settings-model), so a host that uses only the model layer now compiles
swift-syntax as well — at the same version range as FrameworkToolbox's macros, so the graph keeps one
swift-syntax — and it links FrameworkToolbox's `OSToolbox` for its logging. Being a macro source,
the package also has to be trusted once in Xcode (the "Trust & Enable" prompt on the first build),
and an unattended `xcodebuild` needs `-skipMacroValidation`, as with any package that ships macros.

`UIFoundationSettingsUI` ships its own `Resources/Localizable.xcstrings`, because it has
user-facing text of its own (the back / forward buttons) and `#bundle` only resolves for a target
that has a bundle. When editing that module, give every string literal `bundle: #bundle`: a literal
without it searches the *app's* string catalog instead, and silently renders the key.

---

## 2. The settings model

Conform an `@Observable` class to `PersistentSettings`, which supplies a static `store`, and attach
`@SettingsModel`. The store has to notice in-place mutations — `settings.general.name = "…"` —
without a `didSet` on every property, and Observation has no "any property changed" subscription.
So the model exposes `accessPersistedValues()`, which reads every persisted property, and the store
calls it inside Observation tracking. `@SettingsModel` writes that method from the class's stored
`var`s, which is what keeps a newly added property from being left out of it.

```swift
@Observable
@SettingsModel
final class Settings: PersistentSettings {
    var general = General()          // added in 1.0
    var indexing = Indexing()        // added in 1.4 — old files decode fine
    @PersistenceIgnored var lastOpenedPage = ""

    // Codable: decode missing keys to General() / Indexing(); leave lastOpenedPage out.
    …
}

// @SettingsModel adds, following the class's access level:
//     @MainActor func accessPersistedValues() { _ = general; _ = indexing }
//     @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
//         [UIFoundationSettings.PersistedProperty(\Settings.general, name: "general"), …]
//     }
```

What the macro generates:

- **`accessPersistedValues()`**, one plain `_ = property` read per persisted property — the same
  method you would write by hand.
- **`persistedProperties`**, a table with one `PersistedProperty` per persisted property, in
  declaration order. The store uses it for the reference-type check in [§8](#8-contracts-and-limits)
  and to merge [external changes](#external-changes) branch by branch.
- **Both members take the class's access level**: `public` for a `public` or `open` class, `package`
  for a `package` one, none otherwise — a `public` protocol's requirement needs a `public` witness.
- **The `SettingsModel` conformance, only when the class does not declare one.** A class written
  `: PersistentSettings` already has it (that protocol refines `SettingsModel`), and the macro adds
  nothing; otherwise it adds `extension Settings: SettingsModel`, copying the class's `@available`.
- Its order relative to `@Observable` does not matter.

**Which properties are persisted.** Every instance stored `var` declared directly in the class body,
observers (`willSet` / `didSet`) included, and each name of `var a = 1, b = 2` separately. Left out:
`let`s, `static` / `class` properties, computed properties, properties marked `@ObservationIgnored`
(Observation cannot see them anyway), properties marked `@PersistenceIgnored`, and properties
marked with MetaCodable's `@IgnoreCoding` or `@IgnoreEncoding` (matched by name, also
module-qualified), which never reach the file; `@IgnoreDecoding` still encodes, so it does not count.
The macro cannot see what a hand-written `Codable` leaves out: mark such a property
`@PersistenceIgnored`.

**`@PersistenceIgnored` changes observation, not encoding.** A marked property's changes never
schedule a save, and per-branch features skip it — but the macro never touches `Codable`, so the
property is still written to the file unless the coding leaves it out too: omit it from the coding
keys, or mark it with the coding macro's own exclusion (MetaCodable's `@IgnoreCoding`). Ignored for
persistence yet still encoded, it is saved only when some other change triggers a save.

The macro reports, at compile time:

| Case | Severity |
|---|---|
| Attached to anything but a class | error |
| The class is not `final` — `persistedProperties` is typed `[PersistedProperty<Self>]`, which only a final class can satisfy with its own name | error, with a fix-it inserting `final` |
| No stored `var` to persist | warning |
| A stored `var` inside an `#if` block, nested ones included — the macro does not follow `#if`, so the property is not persisted | warning per property, unless it carries one of the exclusions above; move it out of the `#if` or mark it |
| `@CloudSynchronized` on a property one of the exclusions above leaves out — something not persisted cannot be synchronized ([iCloud synchronization](#icloud-synchronization)) | error |

**Without the macro**, write `accessPersistedValues()` yourself, reading every encoded property, and
keep it beside the coding keys — the rule in [§8](#8-contracts-and-limits) is then yours to keep.
`persistedProperties` defaults to an empty table, which means only "this model provides no
per-branch information": saving works the same, the reference-type check finds nothing to check,
and an external change to the file replaces the whole value instead of merging into it
([§8](#8-contracts-and-limits)). `PersistedProperty`'s
initializer is public, so a hand-written model can also return a table of its own:

```swift
@Observable
final class Settings: PersistentSettings {
    var general = General()
    var indexing = Indexing()

    func accessPersistedValues() {
        _ = general
        _ = indexing
    }

    // Optional; without it the table is empty.
    @MainActor
    static var persistedProperties: [PersistedProperty<Settings>] {
        [PersistedProperty(\.general, name: "general"), PersistedProperty(\.indexing, name: "indexing")]
    }
    …
}
```

List every encoded property in a hand-written table. An [external change](#external-changes) is
adopted only into the branches the table lists: a property it leaves out keeps the local value, so
the other process's change to it is overwritten by the next save. An edit made here to such a
property is still saved: a merge after a change made here schedules an auto-save whenever the
merged value differs from the file's.

**Coding stays the host's.** Use defaults while decoding missing keys so a stored file that predates
a new setting remains valid. Plain compiler-synthesized `Codable` is not suitable for an
`@Observable` class: `@Observable` turns the properties into computed accessors backed by underscored
storage and adds an observation registrar. Write `Codable` explicitly, as in [§1](#1-getting-started),
or use a coding macro that understands Observation; `@SettingsModel` sits beside either.

Encoding is not an observation shortcut either: a probe that wrapped `JSONEncoder.encode(settings)`
in `withObservationTracking` received no property changes, which is why the model names its
persisted properties in `accessPersistedValues()` instead. The model change that introduced this
shape is [Evolution 0005](Evolutions/0005-observable-settings-model.md); the macro's is the
[settings model macro proposal](Evolutions/0048-settings-model-macro.md).

---

## 3. Reading and writing settings

**Inside SwiftUI**, use `AppSettings`. It ships in `UIFoundationSettingsUI` rather than in the model
layer, because it is a SwiftUI type and the model layer imports no SwiftUI — a file that writes
`@Setting` needs both imports. It takes a key path of any depth, so a page can bind a whole section
or a single leaf:

```swift
struct GeneralPage: View {
    @Setting(\.general)
    private var general

    @Setting(\.appearance.usesLargeText)
    private var usesLargeText

    var body: some View {
        SettingsForm {
            Section {
                Toggle("Confirm Before Quitting", isOn: $general.confirmsBeforeQuitting)
                Toggle("Use Large Text", isOn: $usesLargeText)
            }
        }
    }
}
```

**Everywhere else**, use `current`:

```swift
if Settings.current.general.confirmsBeforeQuitting { … }
Settings.current.appearance.usesLargeText = true
```

Both reach the same observable object; there is no environment to inject and no container to
register. **The store is reached through the type, not through the environment**: `AppSettings`
reads `Root.store`, so the same door works outside SwiftUI — which an `@Environment`-injected store
could not offer, and which matters because most settings reads in a real app happen in services,
not views. One store per model type (see [§8](#8-contracts-and-limits)) is the deliberate
consequence.

**Observing changes** outside SwiftUI works through the Observation framework as usual — the read
has to happen *inside* the tracking closure:

```swift
withObservationTracking {
    _ = Settings.current.updates       // must be read in here
} onChange: {
    Task { @MainActor in reapply(); rearm() }
}
```

---

## 4. Choosing a presentation

The same pages have three presentation entry points:

- `SettingsWindowController` gives an AppKit host direct ownership of an `NSWindowController` on
  macOS 14 and later.
- `SettingsScene` is a native SwiftUI `Settings` scene. A SwiftUI app places it in `App.body`; a
  macOS 26 AppKit app can register it through `NSHostingSceneRepresentation`.
- `SettingsRootView` is the content alone, for embedding inside another view or window.

Both full presentations come from [Evolution 0007](Evolutions/0007-settings-scene.md); they
share one initializer shape, one public configuration and one public navigator.

`SettingsConfiguration` is the single place for window and sidebar customization
([Evolution 0008](Evolutions/0008-top-level-settings-configuration.md)): window title, style,
background and size, sidebar width and icon size, navigation-control visibility, and search-field visibility.
The same value can be passed to all three entry points:

```swift
let configuration = SettingsConfiguration(
    title: "Settings",
    style: .sidebar,                 // or .toolbar — see "Toolbar style" below
    background: .standard,           // or .glass, .thickGlass, .tinted(…) — see the two sections below
    contentWidth: 715,
    minimumContentHeight: 400,
    sidebarWidth: 185,
    sidebarIconSize: 20,
    showsNavigationControls: true,
    searchFieldVisibility: .automatic   // .visible / .hidden — see "Search" in §5
)

SettingsWindowController(configuration: configuration) {
    SettingsPage("General", symbol: "gearshape") { GeneralPage() }
    if isDeveloperBuild {
        SettingsPage("Debug", symbol: "ladybug", tint: .red) { DebugPage() }
    }
}
```

Those are all of the host-customizable window values; `minimumContentHeight`, `sidebarIconSize`,
`showsNavigationControls` and `searchFieldVisibility` apply to the sidebar style only
([§ Search](#search)). `navigator` remains a separate initializer
argument because it is live selection and history state, not appearance, and the page builder stays
separate because pages are content. `sidebarIconSize` applies uniformly to every page icon; the
default is 20 pt. RuntimeViewer passes `sidebarIconSize: 15` to keep its pre-migration glyph size;
that is a host choice, and the library default stays 20.

### Native SwiftUI Settings scene

Use `SettingsScene` directly from a SwiftUI app. It reuses the same `SettingsConfiguration`, navigator, and
page builder as the window controller:

```swift
@main
struct WorkbenchApplication: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }

        SettingsScene(
            configuration: SettingsConfiguration(sidebarIconSize: 15)
        ) {
            SettingsPage("General", id: "general", plainSymbol: "gearshape") {
                GeneralSettingsView()
            }
            SettingsPage("Updates", id: "updates", plainSymbol: "arrow.down.circle") {
                UpdateSettingsView()
            }
        }
    }
}
```

SwiftUI owns the native Settings scene's window title and Settings menu item, so
`SettingsConfiguration.title` applies only to `SettingsWindowController`. Content width, minimum height,
sidebar values, and navigation-control visibility apply to both presentation paths. `SettingsScene`
keeps the selected page title and the back / forward control in one inline titlebar row, matching
`SettingsWindowController`. The scene requests `.windowToolbarStyle(.unified)` and reconciles the
backing `NSWindow` after attachment because native `SwiftUI.Settings` otherwise replaces that request
with AppKit's `.preference` style on macOS 26, putting the title above a second toolbar row. That
second, AppKit-side step is load-bearing, and it stays scoped to `SettingsScene`: an embedded
`SettingsRootView` must never restyle its host's window.

### Hosting the scene from AppKit on macOS 26

macOS 26 adds `NSHostingSceneRepresentation`, which lets an AppKit-lifecycle app register a SwiftUI
scene. Keep both the scene and its representation as application-lifetime state, register the
representation from `applicationWillFinishLaunching(_:)`, and open it through the representation's
environment:

```swift
@available(macOS 26.0, *)
@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    private let settingsScene: SettingsScene
    private let settingsSceneRepresentation: NSHostingSceneRepresentation<SettingsScene>

    override init() {
        let settingsScene = SettingsScene {
            SettingsPage("General", id: "general", plainSymbol: "gearshape") {
                GeneralSettingsView()
            }
        }
        self.settingsScene = settingsScene
        self.settingsSceneRepresentation = NSHostingSceneRepresentation {
            settingsScene
        }
        super.init()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApplication.shared.addSceneRepresentation(settingsSceneRepresentation)
    }

    @IBAction
    func showSettings(_ sender: Any?) {
        settingsSceneRepresentation.environment.openSettings()
    }
}
```

An AppKit app that still supports macOS 14–25 can keep `SettingsWindowController` as its fallback
and use this bridge only inside a macOS 26 availability branch. UIFoundation intentionally does not
hide registration in a convenience method: registration timing belongs to the application
lifecycle, and `NSHostingSceneRepresentation` is already the system's typed bridge.

A runnable version lives in the macOS example app: `AppDelegate` owns and registers
`SettingsSceneRepresentationExample`, while `SettingsSceneRepresentationDemoViewController` opens
its Registration and Activation pages through `representation.environment.openSettings()`.

The builder supports `if` / `if-else` / `for`, so pages can be conditional.

Each page's `id` defaults to its title. **Pass an explicit `id` whenever the title is localized** —
otherwise the selected page identity changes with the app's language.

`SettingsPage.Icon` has four shapes. Three draw the System Settings badge — `.symbol(_:tint:)`,
`.text("β", tint:)`, `.image(someImage)` — and `.plainSymbol(_:tint:)` draws the glyph on its own,
for a sidebar meant to read as an icon list rather than a grid of coloured tiles. The symbol or text on
a badge is white in every row, as in System Settings, and the `tint` fills the badge:

```swift
SettingsPage("General", id: "general", plainSymbol: "gearshape") { GeneralPage() }
```

On macOS, a `.plainSymbol` glyph without a `tint` takes the sidebar's own colour, as the icon of a
sidebar `Label` does: the app's accent colour, white in a selected row — the look of Xcode's and Finder's
settings sidebars. Apple documents `listItemTint(_:)` as changing that colour; measured on macOS 27.2, it does so
on a row and has no effect on the list, and an inactive window draws the glyph grey either way. Pass a `tint` to colour
it the same in every row, selected or not. In the toolbar style the glyph is a template image the toolbar tints either way.
On a [glass background](#glass-background) an untinted glyph is drawn in one neutral colour instead of the accent colour.
On iOS, Mac Catalyst and visionOS an untinted glyph stays in the primary label colour.

`.plainSymbol` is not the same as `.symbol(name, tint: .clear)`: clearing the tint removes the badge
but keeps its shadow, which then lands on the glyph itself, and the glyph stays white.

A symbol name that the running system does not know falls back to an asset catalog image of the same
name, so a host can ship a glyph for a symbol introduced in a newer OS.

The library ships **no singleton**. Hold the controller yourself if the app should reuse one window.

### Toolbar style

`SettingsConfiguration(style: .toolbar)` turns the window into the classic macOS settings window:
the pages are tabs in the window's toolbar, the window takes each page's height, and the user
cannot resize it. All three entry points honour it, and the pages need no change
([Evolution 0047](Evolutions/0047-settings-toolbar-style.md)):

```swift
SettingsWindowController(configuration: SettingsConfiguration(title: "Settings", style: .toolbar)) {
    SettingsPage("General", id: "general", plainSymbol: "gearshape") { GeneralPage() }
    SettingsPage("Updates", id: "updates", plainSymbol: "arrow.down.circle") { UpdatesPage() }
}
```

**A page is sized by rules both styles share.** Its width is `contentWidth - sidebarWidth` (530 pt
by default) — exactly the width the sidebar style's detail column gives it, so a page laid out for
one style fits the other. Its height is its own ideal height, capped at the screen's visible height
minus room for the title bar and toolbar; past the cap the page scrolls inside the window, which a
`Form` does on its own. `minimumContentHeight` takes no part.

That height comes from an internal `Layout` that answers every size proposal with the page's capped
ideal height. **It is load-bearing.** A grouped `Form` is flexible — offered more height it takes
it — so without the layout a `Settings` scene never resizes for it (measured on macOS 27.2: the
window stayed 450 pt tall for a 231 pt and a 527 pt page alike). With the layout the height becomes
the content's minimum, ideal and maximum at once. On glass the height is also a whole number of
points, and a page takes up the few points its window leaves over
([§ Glass background](#glass-background)).

**Two implementations, because SwiftUI keeps its toolbar tabs to itself.** SwiftUI resolves a
`TabView` to its private settings tab style only inside a `Settings` scene; in a window of your own
the same `TabView` comes out as an `NSTabView` with tabs on top, and no public API changes that. So:

| Entry point | Toolbar style built from |
|---|---|
| `SettingsScene` | SwiftUI's `TabView`, which the `Settings` scene renders as toolbar tabs. The scene's chrome configurator sets the window's toolbar style to `.preference` (`.unified` for the sidebar style) rather than trusting SwiftUI's default per system version. |
| `SettingsWindowController` | AppKit's `NSTabViewController` with `tabStyle = .toolbar`, one `NSHostingController` per page with `sizingOptions = .preferredContentSize`. `NSTabViewController` resizes the window to the selected page's preferred size and holds the top edge. |
| `SettingsRootView`, embedded | The same `TabView`, which outside a `Settings` scene is the system's `NSTabView`. Nothing is done about that: an embedded panel has no window toolbar to put tabs in. |

Things that differ from the sidebar style:

- **No back / forward controls**, and no ⌘[ / ⌘]. `showsNavigationControls` does nothing. The
  navigator is still the single source of the selected page: `navigate(to:)` switches tabs, a tab
  click records a visit, and `goBack()` / `goForward()` still work from the host's own controls.
- **The window's title is the selected page's title.** In the scene SwiftUI sets it; in the window
  controller `SettingsTabViewController` does, because only `NSWindow(contentViewController:)` binds a
  window's title to its content view controller — the window controller assigns
  `contentViewController` later, and the title would stay "Settings" (measured).
- **Icons are monochrome glyphs.** A toolbar tab shows a template image, which the system draws in
  the toolbar's colour and in the accent colour when the tab is selected — no colour of the page's
  own reaches the toolbar. `.symbol` and `.plainSymbol` show the bare SF Symbol, badge and tint
  dropped; `.text` is drawn as a glyph; `.image` becomes the picture's silhouette, its opaque pixels,
  so a picture meant for this style should be a glyph on a transparent background. A symbol name the
  system lacks falls back to the asset of that name, drawn as a template too. Text and pictures are
  drawn on a 32 pt canvas — the frame a preference toolbar gives any bitmap, which it scales the image
  to fill (measured: 16 to 32 pt bitmaps all drawn 32 × 32) — with the glyph in its centred 21 pt, the
  size an SF Symbol's glyph is drawn at in its own 24 pt frame. Template images follow the appearance
  on their own. `sidebarIconSize` does nothing.
- **Pages stay alive between tab switches** (`NSTabViewController` keeps its children, `TabView`
  its tabs), where the sidebar style rebuilds the detail pane on every switch.
- **The window's position is stored under `<type name>.toolbar`**, apart from the sidebar style's,
  and only its top-left corner is restored: the stored height belonged to whichever page was showing
  then. See [§8](#8-contracts-and-limits).
- **Many pages overflow.** A toolbar holds as many tabs as fit its width; the rest go to the
  toolbar's overflow menu, where the sidebar would simply scroll.
- **No search field**, whatever `searchFieldVisibility` says: the toolbar belongs to the tabs, and
  there is no sidebar to list results in ([§ Search](#search)).

**Not supported in the toolbar style: drilling down inside a page.** Measured on macOS 27.2: in the
window controller a page's `NavigationStack` gets no back button at all — the page's hosting
controller is not the window's content view controller, so SwiftUI has no toolbar to put it in; in
the scene the back button appears beside the tabs, but pushing makes the toolbar highlight the *next*
tab while the title still names the current one. For the same reason, toolbar items a page adds
itself go nowhere. A page that needs either reads the style and presents differently — a sheet
instead of a push:

```swift
@Environment(\.settingsStyle) private var settingsStyle    // .toolbar inside a toolbar-style page
```

**`NSTabViewController` traps, both measured.** Tabs added before its view loads are handed to the
tab view as it loads, which selects the first one again and reports it — a window opened on
"updates" recorded the history `updates → general → updates`. The tabs are therefore added in
`viewDidLoad`, and that first selection is kept from the navigator inside the same synchronous call.
And the tab style is set in the initializer, before anything loads the view, because it decides
which view gets built.

### Glass background

`SettingsConfiguration(background: .glass)` draws the window on one sheet of frosted glass: the
desktop and the windows behind show through, blurred, and the cards of the forms float on it. Both
styles and all three entry points honour it, and the pages need no change
([Evolution 0056](Evolutions/0056-settings-glass-background.md)):

```swift
SettingsWindowController(configuration: SettingsConfiguration(title: "Settings", background: .glass)) {
    SettingsPage("General", id: "general", plainSymbol: "gearshape") { GeneralPage() }
    SettingsPage("Updates", id: "updates", plainSymbol: "arrow.down.circle") { UpdatesPage() }
}
```

| Value | The window is drawn on |
|---|---|
| `.standard` (default) | The system's opaque window background. |
| `.glass` | Glass that lets the colours and the light of the desktop through. Secondary text loses some contrast over a busy desktop, most of all in the light appearance. |
| `.thickGlass` | Glass that lets less through, so text stays clearer. |

The background can change while the window is open. Set `SettingsWindowController.background`; a
`SettingsScene` in an `App.body` and an embedded `SettingsRootView` follow the value they are given.
The pages keep their state and the window its size. Only an embedded root view is different: going
from the standard background to another one, or back, rebuilds its content, and a page's `@State`
starts over.

**The glass is a system blur material, not a Liquid Glass view.** It is an `NSVisualEffectView` that
blends behind the window — `.hudWindow` for `.glass`, `.underWindowBackground` for `.thickGlass` —
and it works from macOS 14. An `NSGlassEffectView` the size of a window was tried: it blurs so
little that the pattern of a wallpaper shows through the text. The window itself stays opaque and
keeps its background colour; nothing about it is changed. The glass stays in a window that is not
key, as the system's own sidebar does.

What else looks different on glass:

- **The sidebar keeps the system's own material.** On macOS 27 it is flush with the window, a
  hairline away from the page; on macOS 26 the system draws it as a raised, rounded panel.
- **Untinted icons are one neutral colour.** A `.plainSymbol` without a `tint` takes the accent
  colour on the standard background and a neutral one on glass. A tinted symbol keeps its colour and
  a badge its fill and its white glyph. The selected
  row follows the system either way: the accent colour while the sidebar has
  the focus, grey otherwise.
- **A toolbar-style window runs its content under the title bar** (`.fullSizeContentView`), so that on
  macOS 27 the title bar and the page are one sheet. The pages still start below the toolbar and the
  window is as tall as on the standard background, rounded up to a whole point. **On macOS 26 the
  system keeps drawing the title bar as a solid band** above the glass. `titlebarAppearsTransparent`
  removes it and was turned down: a page long enough to scroll then runs through the title and the
  tabs, on both systems.
- **A page loses its opaque fill, and nothing else.** `SettingsForm`, a bare `Form` and a `List` all
  do, the pages a page pushes included. The cards, and a `TextEditor` inside a form, keep theirs; so
  does anything the page fills itself, which then covers the glass. A `TextEditor` that is not in a
  form is what loses its fill on a page without one: give it back with
  `.scrollContentBackground(.visible)` on the editor.
- **An embedded `SettingsRootView`** has the glass under itself, never under a host's sidebar beside
  it, and shows what is behind the window, not what is behind the panel in the host's window. Above
  and below it the glass runs on into the safe area: under the host's title bar, or under a bar the
  host adds with `safeAreaInset`, which needs a background of its own.
- **Sheets and popovers** opened from a page keep the look they have on the standard background.

**In the toolbar style the selected tab can be hard to read.** The system draws it in the accent
colour. With a dark accent colour — one that follows the wallpaper, say — on glass in the dark
appearance, the selected tab's icon and label all but disappear (measured on macOS 27.2; the default
blue is fine). No public API changes only that colour, so a host whose users will meet it is better
off with the sidebar style or the standard background. The sidebar style does not have the problem.

**Where the page's fill is removed must not move.** It is `scrollContentBackground(.hidden)`, and
putting it in the obvious place fails without a word, on part of the pages only (measured on macOS
27.2):

- In the sidebar style it is **around the `NavigationSplitView`**. Inside the detail column it
  reaches the page but not the pages that page pushes: a `NavigationStack` in there gives them the
  environment from outside the split view, custom values included, and they turn opaque.
- In the toolbar style it is **on each page**. Around the `TabView` it never reaches the tabs of a
  `Settings` scene.
- For `.standard` an embedded root view gets neither, not even as `.automatic`: that would override a
  value a host set around it. In this library's own windows it is `.automatic`, so that the page is
  the same view on every background and is not rebuilt when the background changes.

**A toolbar-style page on glass must be a whole number of points tall and fill its window.** A form's
ideal height can have a fraction. With the content under the toolbar, macOS 26.6 then resizes the
window and lays it out again without end — the app hangs as the window opens — and on macOS 27.2 the
page is centred in what is left over, no longer touches the title bar, and the title bar turns
opaque. `SettingsToolbarPageHeightLayout` rounds the height up and takes up to 16 pt left over,
because a `Settings` scene's window now and then stays 8 pt taller than its page.

**A glass toolbar window is laid out once before it shows.** `SettingsWindowController` calls
`layoutIfNeeded()` right after installing the tabs. Without it the window is sized from an estimate
of the toolbar's height: it opened 8 pt too tall and shrank some 80 ms later (measured on macOS
27.2). The call comes before the stored frame is restored, because restoring keeps the height the
window has at that moment.

With Reduce Transparency on, the system draws the glass as an opaque background (seen on macOS
26.6). Not verified: how it looks on macOS 14 and 15, where every API used exists.

A screenshot of one window cannot show any of this: a capture of the window alone draws what is
behind the material as flat grey. Capture a region of the screen instead.

### Tinted background

`SettingsConfiguration(background: .tinted(theme.backgroundColor))` draws the window in the app's own
colour, title bar included, for an app whose other windows have the colour of a theme
([Evolution 0057](Evolutions/0057-settings-tinted-background-and-prominent-page.md)). Cards keep
the system's translucent fill and float on it; the sidebar is a hairline away from the page on macOS
27, an outlined panel on macOS 26.

The colour is the page's. **The library makes the sidebar's from it, a small step lighter** — 12, 14,
18 beside a page of 10, 12, 15 — and the step looks the same size on a dark and on a light colour. On a
white page the sidebar is white too, and only the hairline is left.

```swift
SettingsConfiguration(background: .tinted(theme.backgroundColor))

// A colour for each appearance
SettingsConfiguration(background: .tinted(light: theme.lightBackground, dark: theme.darkBackground))

// The user picked another theme while the window is open
settingsWindowController.background = .tinted(newTheme.backgroundColor)
```

- **The colour does not change the appearance.** Text and controls keep following the light or dark
  appearance of the window, so a dark theme's colour in the light appearance gives dark text on a dark
  window. Give a colour for each, or set the window's `appearance` along with the theme.
- **The colour should be opaque.** A translucent one is drawn over what is there: over the page's in the
  sidebar, which then differs from the page by more than the small step.
- **Pages behave as on glass**: they lose the opaque fill around their cards and nothing else, a
  `TextEditor` outside a form included, and icons without a tint of their own are one neutral colour.
- **An embedded `SettingsRootView`** colours itself and leaves the host's window and toolbar alone.
- **`SettingsWindowController` sets its window's `backgroundColor`**, and makes the title bar
  transparent where that is needed for it to have the colour. A subclass that sets either itself
  loses one of the two.

**The tint is drawn twice, and the title bar three ways.** Each looks like one too many (all measured
on macOS 27.2 and 26.6):

- *Under the root view and again, lighter, under the sidebar column.* The system draws the sidebar's
  glass over the first, and the desktop shows through it. Hiding the list's own background does not help, nor
  does `containerBackground(_:for: .window)`.
- *A toolbar-style window controller* paints the window and starts its content below the title bar, not
  under it as on glass: on macOS 26 the title bar would stay a grey band otherwise, and a long page
  would run through the tabs.
- *The sidebar style* on macOS 27, window controller and scene alike, has a transparent title bar
  **and** a strip of the page's colour over the detail column behind it. Without the first the title
  bar is a shade lighter than the page; without the second the page scrolls through the title. The
  strip covers the detail column only, so that above the sidebar the title bar has the sidebar's
  colour.
- *A toolbar-style scene* uses `toolbarBackground(_:for: .windowToolbar)`, which has no effect in a
  window controller's window and only one colour for the whole width. It hangs on a clear view behind the content; around the content it would
  rebuild the pages whenever a tint came or went.
- On macOS 26 the sidebar style gets none of the three: its title bar has the page's colour already,
  and a coloured one cuts off the top edge of the sidebar's panel.

Not verified: how it looks on macOS 14 and 15, where every API used exists.

### Prominent pages and setting rows

`prominent(subtitle:)` lists a page at the top of the sidebar, in a group of its own, with a larger,
round icon and a line of text under the title — an account, a server, a licence:

```swift
SettingsPage("Server", id: "server", symbol: "server.rack", tint: .indigo) { ServerPage() }
    .prominent { Text(server.isRunning ? "Running" : "Stopped") }

SettingsPage("Account", id: "account", icon: .image(Image("Portrait"))) { AccountPage() }
    .prominent(subtitle: "name@example.com")
```

- **The closure's text stays up to date by itself.** What it reads from an `@Observable` model redraws
  that line and nothing else. The string is fixed when the page list is built.
- **Only the listing changes.** The window still opens on the first page *declared*: declare the
  prominent page first to open on it, later to open on another. History and search treat it like any
  page.
- **The icon is 1.4 times `sidebarIconSize`** — 28 pt beside the default 20. A badge is a circle; a
  `plainSymbol` without a tint takes the label's colour, not the accent colour the sidebar gives the
  ordinary pages'.
- **In the toolbar style it is an ordinary tab**, where it was declared, without the subtitle.
- On iOS, Mac Catalyst and visionOS the list puts it in a section of its own at the top. Compiled
  for the three, not looked at.

`SettingsRow` is the row such a page is made of, and works in any `Form`: a title, a line under it, an
icon in front, controls at the end.

```swift
SettingsForm {
    Section {
        SettingsRow("Server", subtitle: "Running for 4 days", icon: .symbol("server.rack", tint: .indigo)) {
            Button("Stop…", role: .destructive) { server.stop() }
        }
    }
    Section("Version") {
        SettingsRow("Installed") {
            Text("1.0.1")
        } details: {
            Text("Bundled with the app.")
            Link("What’s New", destination: releaseNotesURL)
                .foregroundStyle(.tint)
        }
    }
}
```

The first trailing closure is always the controls; `details:` takes the place of the subtitle when one
line of text is not enough. Details are small and secondary, a link among them included unless it is
given `.foregroundStyle(.tint)`. With an icon, 32 pt and round, the title is semibold.

### On iOS, Mac Catalyst and visionOS

There is no settings window there: the pages are a list, each row pushing its page, as in the system
Settings app ([Evolution 0043](Evolutions/0043-settings-ui-on-ios.md)).

- `SettingsViewController` is the UIKit host, shaped like `SettingsWindowController`: subclass it,
  give the pages in `super.init(title:pages:)`, present an instance. Its Done button dismisses it.
- `SettingsNavigationStack` is the same list as a SwiftUI view, for a SwiftUI app's sheet. Its Done
  button calls `onDone`, or dismisses the presentation when that is `nil`.
- The pages are the macOS ones: `SettingsPage`, `SettingsForm`, `SettingsRow` and `@AppSettings` work unchanged. A
  page that reaches for AppKit itself (a colour conversion through `NSColor`, an `NSViewRepresentable`)
  needs a UIKit branch of its own.
- Rows draw `SettingsPageIcon` at 29 points. A `plainSymbol` icon is a monochrome glyph there; use
  `.symbol(_, tint:)` for the system Settings app's tinted squares.
- The list can carry a search field: both hosts take `searchFieldVisibility:`, and the pages declare
  their searchable settings as on macOS ([Search on iOS, Mac Catalyst and visionOS](#search-on-ios-mac-catalyst-and-visionos)).
- `SettingsConfiguration` (with its toolbar style and the `settingsStyle` environment value),
  `SettingsNavigator`, `SettingsScene` and `SettingsRootView` describe the window and stay
  macOS-only; `NavigationStack` keeps the history on iOS.
- Nothing saves for you when the app leaves the foreground: see *Leaving the foreground* in
  [§ 6](#6-persistence).

---

## 5. Page navigation

In the sidebar style the window carries a back / forward control at the leading edge of the detail
pane, in the same place Xcode and System Settings put theirs, bound to ⌘[ and ⌘]. It walks the history
of visited pages. The toolbar style has no such control; the navigator works the same either way
([§ Toolbar style](#toolbar-style)).

It is the same control Xcode's settings window uses, produced the same way — one toolbar item holding
a `ControlGroup` in the `.navigation` style:

```swift
ToolbarItem(placement: .navigation) {
    ControlGroup {
        Button(action: goBack) { Label("Back", systemImage: "chevron.backward") }
        Button(action: goForward) { Label("Forward", systemImage: "chevron.forward") }
    }
    .controlGroupStyle(.navigation)
}
```

That spelling is load-bearing: SwiftUI turns it into a momentary, `.separated` `NSSegmentedControl`,
which is where the joined capsule with a divider comes from. A `ControlGroup` *without*
`.navigation` resolves to a native toolbar item with no such control, and two adjacent `ToolbarItem`s
— or a `ToolbarItemGroup`, which still yields two `NSToolbarItem`s — draw as two separate buttons.
It was checked against a view-hierarchy capture of Xcode's own settings window: the same class chain
down to `SwiftUISegmentedControl`, the same `segmentCount` 2 / `.momentary` / `.separated` /
`.extraLarge`, and the same 73 × 36 fitting size. `SettingsNavigationControlsTests` asserts the
first three.

Behind them is `SettingsNavigator` ([Evolution 0003](Evolutions/0003-settings-navigation-history.md)),
which is also **the single source of truth for which page is on screen** — so the same object opens
the window on a chosen page. Being the host's handle for driving the window from code is why it
exists at all: the selection used to be a `private @State`.

### Programmatic navigation examples

Choose a page before opening an AppKit-owned settings window:

```swift
settingsWindowController.navigator.navigate(to: "updates")
settingsWindowController.showWindow(nil)
```

It is created for you and published as `SettingsWindowController.navigator` or
`SettingsScene.navigator`. Pass your own to `SettingsWindowController(navigator:)`,
`SettingsScene(navigator:)`, or `SettingsRootView(navigator:)` when it should outlive the
presentation — worth doing if a controller or scene is rebuilt on each open, since a fresh navigator
means a fresh, empty history each time.

Choose the initial page and preserve navigation history while presentations are rebuilt:

```swift
let navigator = SettingsNavigator(initialPageID: "general")

let settingsWindowController = SettingsWindowController(navigator: navigator) {
    SettingsPage("General", id: "general", symbol: "gearshape") {
        GeneralSettingsView()
    }
    SettingsPage("Editor", id: "editor", symbol: "text.alignleft") {
        EditorSettingsView()
    }
}

navigator.navigate(to: "editor")
settingsWindowController.showWindow(nil)
```

Drive an already-visible window from a menu command, button, or deep link:

```swift
@MainActor
func openAdvancedSettings() {
    settingsNavigator.navigate(to: "advanced")
    settingsWindowController.showWindow(nil)
}
```

Dynamic page identifiers work the same way, provided the current page builder actually emitted that
page:

```swift
settingsNavigator.navigate(to: "workspace.\(workspace.id)")
```

| Member | Does |
|---|---|
| `navigate(to:)` | Open a page and record the visit. |
| `currentPageID` | The page on screen, exposed read-only to hosts. |
| `visitedPageIDs` / `currentHistoryIndex` | The history and the position in it. |
| `canGoBack` / `canGoForward` | What the buttons key their enabled state off. |
| `goBack()` / `goForward()` | Move; return the page moved to, or `nil` at either end. |
| `clearHistory()` | Forget everything but the page on screen. |
| `pruneHistory(keeping:)` | Drop entries for pages that no longer exist. `SettingsRootView` calls this whenever its page list changes; hosts rarely need to. |

Behaviour, matching Xcode and System Settings:

- Picking a page in the sidebar records a visit; picking the one already on screen does not.
- Calling `navigate(to:)` records a visit; calling it for the current page does nothing.
- Going back and then picking a new page drops what was ahead, as a browser does.
- Back and forward move the sidebar's highlight and add nothing to the history.
- `currentPageID` is read-only to hosts. Internally, a transient `nil` selection written by SwiftUI's
  `List` is ignored so clicking empty sidebar space does not blank the detail pane. Do not make the
  public setter writable again: programmatic changes go through `navigate(to:)`, which records the
  visit and truncates forward history.
- The history caps at `SettingsNavigator.maximumHistoryLength` (100) entries, dropping the oldest.

`SettingsConfiguration(showsNavigationControls: false)` hides the control. **The navigator keeps working** —
hiding the chevrons is a chrome decision, not a way to turn navigation off. An embedded panel is in
the same position for a different reason (see [§8](#sidebar-collapsing)): drive `navigator` from the
host's own controls.

**The sidebar's selection is derived from the navigator, not stored beside it.** Do not reintroduce
the usual "selection plus an `isNavigatingThroughHistory` flag" arrangement: that flag's reset
depends on when SwiftUI writes the selection back, and nothing guarantees when — reset it early and a
visit goes unrecorded, reset it late and the user's next click is taken for a programmatic one.

### Sub-pages

In the sidebar style, drill-down needs nothing from this library: put a `NavigationStack` in a page's own content and
SwiftUI installs its own back button in the toolbar (measured: the `navigationStack.back` toolbar
item).

```swift
SettingsPage("General", id: "general", symbol: "gearshape") {
    NavigationStack {
        SettingsForm {
            NavigationLink("Storage…", value: StorageRoute.storage)
        }
        .navigationDestination(for: StorageRoute.self) { _ in StoragePage() }
    }
}
```

That back button is SwiftUI's and is **separate** from `SettingsNavigator` — the navigator tracks
pages, not positions within a page. One pair of chevrons doing both, the way System Settings does it,
would mean hoisting every page's stack path into the root view; see
[Evolution 0003](Evolutions/0003-settings-navigation-history.md#替代方案考量) for why that was left
out.

### Search

In the sidebar style the page list can carry a search field at its top, as System Settings does
([settings search proposal](Evolutions/0051-settings-search.md)). Typing replaces the page list
with results — pages, and settings declared on pages — and selecting one opens its page, scrolls to
the setting and briefly outlines it. Page titles are searchable with nothing declared; a setting
becomes searchable by being declared beside its page and marked inside it:

```swift
SettingsPage("Editor", id: "editor", symbol: "text.alignleft") {
    EditorPage()
}
.searchKeywords(["typing", "code"])          // words besides the title that find the page
.searchItems {
    SettingsSearchItem("Font Size", id: "editor.fontSize", keywords: ["text size", "zoom"])
    SettingsSearchItem("Tab Width", id: "editor.tabWidth")
}

struct EditorPage: View {
    @Setting(\.editor) private var editor

    var body: some View {
        SettingsForm {
            Section("Text") {
                Stepper("Font Size", value: $editor.fontSize, in: 9 ... 24)
                    .settingsSearchTarget("editor.fontSize")
                Stepper("Tab Width", value: $editor.tabWidth, in: 2 ... 8)
                    .settingsSearchTarget("editor.tabWidth")
            }
        }
    }
}
```

The demo's Workbench settings declare items on most pages (`workbenchSettingsPages` in
`Demos/SettingsDemoViewController.swift`).

#### Declaring and marking

- **Items are declared beside the page, not collected from it.** A page that is not on screen is
  never rendered, so search cannot find settings in its views. `searchItems { }` lists
  `SettingsSearchItem`s — a title, an identifier, optional keywords — and its builder takes `if`,
  `for` and `if #available`. `searchKeywords(_:)` adds words that find the page itself (synonyms,
  old names). Both return a new page and add to what earlier calls declared; the page initializers
  are unchanged.
- **An item's identifier is explicit, and unique within its page.** It ties the declaration to the
  marker inside the page, so it is never derived from the title, which gets localized. The same
  identifier may appear on different pages — the demo's workspace pages all use
  `workspace.isIndexed`. A page that repeats one keeps the first item with it and drops the rest,
  logging a fault for each page and repeated identifier (subsystem `UIFoundationSettingsUI`,
  category `SettingsSearchIndex`: `Settings page '…' declares the search item identifier '…' more
  than once`); nothing traps. The fault is logged whenever the index is built — each time the
  settings view is created — not once per run.
- **`.settingsSearchTarget(_:)` marks the control**, given the item's identifier. It gives the view
  a scroll identity of a type private to the library, so it never equals an `.id` of yours, and lays
  an outline over it that stays transparent until the item is revealed. Put it on a view whose
  identity does not change — the control itself, not a container rebuilt with its data.
- **An item declared but marked nowhere still opens its page** when selected; it is just not
  scrolled to or highlighted. Nothing reports the missing marker, so try each item once in the
  running app.
- **Strings are used as passed.** Titles and keywords are matched and shown exactly as the host gives
  them, so pass localized ones. The library adds no strings: the field's prompt and the "no results"
  screen are the system's own, localized by the system.

**Mark a statically typed view.** Measured on macOS 27.2: in a grouped `Form`, scrolling finds a row
that has not been rendered yet only when the view carrying the identity is part of the page's static
type. Apply the marker to a view wrapped in `AnyView`, to an `if` / `else`, or to the result of a
`@ViewBuilder` function that returns a conditional view, and the rows off screen cannot be scrolled
to — silently. A plain `.id` behaves the same, so this is SwiftUI's rule, not the library's. Apply
the marker directly to the control, or inside a custom `View` or `ViewModifier` of static type; when
the control sits in a conditional branch — `if let`, `if` / `else`, `switch` — mark the control
inside the branch:

```swift
if let workspaceIndex {
    Section {
        Toggle("Index This Workspace", isOn: $workspaces[workspaceIndex].isIndexed)
            .settingsSearchTarget("workspace.isIndexed")      // found when off screen
    }
}

// Not found once the row is off screen: the marker sits on a conditional view.
indexToggle().settingsSearchTarget("workspace.isIndexed")

@ViewBuilder
func indexToggle() -> some View {
    if let workspaceIndex {
        Toggle("Index This Workspace", isOn: $workspaces[workspaceIndex].isIndexed)
    }
}
```

The page as a whole may be anything — the library itself hands it around as an `AnyView`; what
matters is the static type between the page's body and the marked view.

#### Matching

- Query and candidate text are folded for case, diacritics and full-width forms, twice — with the
  current locale's rules and with none — and a candidate matches if either folding does, at the
  better tier. Under a Turkish locale `I` folds to a dotless `ı`, so with the locale's folding
  alone an English title such as "Indexing" would no longer match "index". The query splits at
  whitespace; an empty or whitespace-only query shows the page list.
- Every word of the query has to match the same candidate.
- A page is matched on its title and keywords; an item on its own title and keywords — **never on
  its page's title**, or searching a page's name would list every item on it. An item meant to be
  found by a name its page carries puts the name in its own title: the demo's workspace items are
  titled "Index *name*" and "*name* Notes", so "Client" finds them as well as the page.
- Six tiers, best first: the title is the query; the title begins with the query; every query word
  begins a word of the title; every query word is inside the title; every query word begins a word
  of the title or of a keyword; every query word is inside the title or a keyword. Words split at
  every character that is neither a letter nor a number, so Chinese or Japanese text without spaces
  is one word and matches through the prefix and substring tiers.
- Within a tier, declaration order: pages in page-list order, each page before its own items, items
  in the order they were declared.

There is no fuzzy matching, spelling correction, pinyin or abbreviation matching, and no matching
against a setting's current value.

#### The search field

`SettingsConfiguration.searchFieldVisibility`, a SwiftUI `Visibility`, decides whether the field
exists:

| Value | Search field |
|---|---|
| `.automatic` (default) | Shown once any page declares search keywords or items. A host that declares nothing looks exactly as before. |
| `.visible` | Always — for page titles alone too. |
| `.hidden` | Never. |

It is read once, when the window, scene or root view is created. All three entry points honour it in
the sidebar style, an embedded `SettingsRootView` included. **The toolbar style never shows a search
field**, whatever the value: the toolbar belongs to the tabs, and there is no sidebar to list results
in.

#### Selecting a result

- The field sits at the top of the sidebar (`.searchable(placement: .sidebar)`), not in the window's
  toolbar, and the sidebar keeps its configured width. While the query is not empty the sidebar lists
  the results: each row shows the icon of the page it opens and its title, and an item's row adds a
  smaller, secondary line naming its page. With no results the sidebar shows
  `ContentUnavailableView.search`.
- Selecting a result navigates through the navigator: `navigate(to:)` records the visit, so back and
  forward see it like any other. A result on the page already on screen records no visit. An item
  result then reveals the item; a page result only opens the page.
- Return in the field opens the first result, every time — also when it is selected already, as
  after Return, back, Return.
- Changing the query clears the result selection. Clearing the query brings the page list back, with
  the page just opened selected.
- Clicking the selected result again does nothing — `List` does not write back an unchanged
  selection; select another and come back, or press Return when it is the first, to reveal it
  again.
- Going back or forward to a page after a reveal does not reveal it again.
- The query is stored nowhere: it lives in the root view's state, as long as that view does.

**Revealing.** The detail pane wraps the page in a `ScrollViewReader`. On a reveal it yields the main
actor once, so a page just opened lays out first, then scrolls the target to the centre — animated,
unless Reduce Motion is on. The target then gets an accent-coloured rounded outline (6 pt corner
radius, 2 pt line, 4 pt outside the control), which fades in over 0.25 s, is cleared 2 s later and
fades out over 0.25 s. Reduce Motion drops only the scroll animation; the outline's fade, an opacity
change, stays. The outline takes no clicks and is hidden from accessibility; VoiceOver focus does not
move to the target.

**A control on a sub-page cannot be revealed.** The path of a `NavigationStack` inside a page
([Sub-pages](#sub-pages)) belongs to the page, out of the library's reach. Point the item at the row
that leads there.

#### Search on iOS, Mac Catalyst and visionOS

The list hosts take the same value, under the same rule:

```swift
SettingsNavigationStack(title: "Settings", searchFieldVisibility: .automatic) { … }
SettingsViewController(title: "Settings", searchFieldVisibility: .automatic) { … }    // super.init in a subclass
```

- The field is the navigation bar's search bar. While the query is not empty the list shows the
  results, in the same rows as on macOS; with none, `ContentUnavailableView.search`.
- A page result pushes the page. An item result pushes the item's page, scrolled to the marked
  control and highlighted, once per push: coming back to it from deeper in the stack does not reveal
  it again.
- Going back returns to the results, as `NavigationStack` and `.searchable` do on their own. There is
  no navigator, so no history to record.
- **Not verified on a device or a simulator.** The hosts are cross-compiled for all three platforms
  and their list logic is tested on macOS, but neither the look nor the scrolling has been seen. The
  open question is whether a grouped `Form` there, a UIKit list that creates rows on demand, lets an
  off-screen row be scrolled to.

#### Known limits

- **macOS 14 and 15 are not re-tested.** The scrolling and the sidebar field were verified on
  macOS 27.2 and 26.6.2 only.
- A control that already carries an `.id` of the host's: which identity scrolling finds has not been
  tested.
- **The default, animated scroll has no automated check and has not been checked by eye yet.**
  Every reveal test turns Reduce Motion on, because in a window off screen an animated `scrollTo`
  never moves, and the end-to-end sidebar test lays the window out after each yield. Whether one
  yield after navigating is enough in a real window, without that layout pass, is unmeasured.
- No ⌘F to focus the field — `searchFocused(_:)` needs macOS 15. No recent searches, and no public
  way for the host to open the window revealing an item.

Tests: `SettingsSearchDeclarationTests`, `SettingsSearchIndexTests`, `SettingsSearchRevealTests`
(a 48-row grouped `Form` in a window off screen, failing with `documentVisibleRect` before and after;
`revealReachesATargetInsideAnIfLetBranch`, `…InsideAnIfElseBranch` and `…InsideASwitchCase` back
the marker-inside-the-branch rule above, and `revealDoesNotReachATargetMarkedOutsideAConditional`
keeps the failure it warns about reproduced),
`SettingsSearchSidebarTests` (the window controller and an embedded root view), `SettingsSearchListHostTests`
(the list hosts' logic, run on macOS because the test target links the presentation layer only
there), and `sidebarSceneShowsTheSearchField` in `SettingsSceneTests`. They time the highlight
through an internal environment clock, `settingsSearchHighlightClock`, set to one that returns at
once.

---

## 6. Persistence

`SettingsStore` owns the current object, observes the properties named by
`accessPersistedValues()`, and writes it back a short while after one changes. A burst of edits is
coalesced into one write; hosts never call save after ordinary edits.

| Concern | Behaviour |
|---|---|
| Where | `FileSystemSettingsStorage(applicationDirectoryName:)` → `<Application Support>/<name>/Settings.json`: `~/Library/Application Support` on macOS, the app container's `Library/Application Support` on the other platforms. `init(fileURL:)` writes anywhere else — a group container shared through an App Group with an extension or a helper, for one; every process sharing the file merges the others' writes ([External changes](#external-changes)). Conform `SettingsStorage` to persist somewhere other than a file. |
| When | `autoSaveDelay` after the last change (default 1 s). `save()` writes immediately and cancels the pending write. |
| Terminating | The synchronous `save()` overload — the same immediate write, finished before the call returns; the compiler picks it in synchronous contexts. Call it from `applicationShouldTerminate(_:)` and reply `.terminateNow`. Do **not** reply `.terminateLater` and `await save()` from a task: when `terminate(_:)` was itself invoked from a main-queue block, AppKit's nested wait-for-reply run loop cannot drain the main queue, the task never runs, and the app can only be force-quit. (`SettingsStorage` requirements come as the same async/sync overload pairs; a synchronous implementation witnesses both.) |
| Leaving the foreground (iOS and the other non-macOS platforms) | There is no `applicationShouldTerminate(_:)`, and a suspended app can be killed without another callback. Call the synchronous `save()` on `UIApplication.didEnterBackgroundNotification` and `willTerminateNotification` — the app-level notifications, not a scene's `sceneDidEnterBackground(_:)`, which fires while other scenes may still be in front. |
| Loading | `await store.load()` once at launch. It replaces the object **without** triggering a save, then moves both business and persistence observation to the replacement before returning. A host that must have the stored settings in place before a launch callback returns calls the synchronous `load()` overload instead — the same read, finished before the call returns. On iOS that is `application(_:didFinishLaunchingWithOptions:)`: the first scene connects right after it returns, possibly before a task started there has run, and would read the default value. |
| Missing file | Not an error: `load()` returns `.noStoredData` and the default value stays in effect. |
| Corrupt file | `load()` returns `.failed(error)`, keeps the defaults, and **leaves the stored bytes alone** so a later build can still recover them — typically a newer build's format met by an older build after a downgrade. To keep that promise, saving is then suspended (`isSavingSuspended`): edits stay in memory, auto-save writes nothing, and `save()` — the termination flush included — throws `SaveError.storedDataNotLoaded` without writing. A later `load()` that succeeds or finds nothing stored resumes saving, and so does reading back the file after a change, once it holds a readable payload or has been deleted ([External changes](#external-changes)); a host that decides to give the data up calls `resumeSaving()`, and the next save replaces it. Before 2026-12, the next auto-save or termination flush wrote the defaults over the file. |
| External changes | After the first `load()`, whatever it returned, the store reads the file back whenever someone else rewrites it — another process, an extension or helper, another instance of the app, a person in a text editor — and merges it **branch by branch**: a branch changed here and not yet written keeps the local value, every other branch takes the file's. Before every write it reads the file once more, so a change it has not heard about yet is merged rather than overwritten. Details and edge cases in [External changes](#external-changes). Before 2026-12, the file was read only at launch and the next save overwrote whatever someone else had written. |

`load()`'s result is `@discardableResult`; take it when you want to log which of the three happened.

**Migrations need no API.** Run them after `load()` returns — mutating the value there takes the
normal path, so the migrated result saves itself:

```swift
await Settings.store.load()
migrateLegacyFontSizeIfNeeded()   // writes through Settings.current
```

### External changes

**What is watched.** `FileSystemSettingsStorage` watches the settings file's directory and the file
itself, so an atomic replacement, a write in place, a deletion and a re-creation are all reported —
whether the writer is another process, an editor, or this store. One write produces several
file-system events; the storage reports once, after 100 ms without another.

**When the store starts listening.** From its first `load()`, whatever that returned, and only
once. The load asks the storage for its change stream before reading the file, so a write landing
between the read and the start of watching is still reported; the store handles reports only after
the load returns, so nothing is reloaded in the middle of it. A store that has never loaded neither
listens nor reads before saving: without a load it has nothing on disk to compare with.

**What the store compares against.** It keeps the exact bytes it last read or wrote, and each
branch's encoding as of that moment. A `load()` that decodes nothing — no file, a failed read,
bytes it cannot decode — leaves the value alone and so leaves the encodings alone too; it records
only what the file held. The exception is a store's first load, which has no encodings yet and
takes the default value's: with none, every branch would look changed here, and the first merge
would write the defaults over a readable file. A later load therefore never turns an edit not yet
written into one that looks stored, which the next merge would replace and whose save it would
drop. On a report it reads the file synchronously, then:

| The file now holds | The store |
|---|---|
| The bytes it last read or wrote | Does nothing. This is how its own writes, which come back as reports too, are told apart — by content, not by timing. |
| Nothing (deleted) | Keeps the value in memory; the next save writes the file again. If saving was suspended over bytes it could not decode, there is nothing left to protect: it resumes saving and schedules an auto-save, so edits held in memory meanwhile reach the new file. Other read errors are logged and ignored, suspended or not. |
| Bytes this build cannot decode | Suspends saving, as a corrupt file at launch does ([table above](#6-persistence)); the value in memory is unchanged. A later readable change, the file's deletion, a successful `load()` or `resumeSaving()` resumes it. |
| A readable payload that differs | Merges it, makes it the new baseline, and resumes saving if it was suspended. |

**How it merges.** With a property table — `@SettingsModel` writes one
([§2](#2-the-settings-model)) — branch by branch, comparing each branch's encoding:

- A branch whose encoding differs from the baseline was changed here and not yet written. It keeps
  the local value — unless the local value already equals the file's, in which case it counts as
  written and needs no save. A branch that fails to encode counts as changed here.
- Every other branch takes the file's value, written into the current object through its key path,
  and only when the two differ. The object stays the same, so references to it stay valid, and only
  the branches that really changed notify their observers.
- These writes do not schedule a save. Whether one is needed is decided on the whole value, both
  sides encoded with sorted keys: if something was changed here since the last load or save and
  the merged value still differs from the file's, the store schedules one, so the file converges on
  the merged value. That covers a kept branch and an edit to a property the table leaves out alike.
  Otherwise it writes nothing and drops a pending auto-save, which would only echo the other
  process's write back to it. A value that differs from the file's but was not changed here — a
  property the table leaves out, say — is not written back: two processes would answer each other's
  writes for ever.

Without a table the branches cannot be told apart, and the file's value is taken whole, as `load()`
does: `value` is replaced and a pending auto-save dropped. See [§8](#8-contracts-and-limits) for
what that costs.

**Before every write.** Auto-save, `save()` and the synchronous `save()` used for the termination
flush all read the file first, and merge it as above if it changed. This covers a write whose report
the store has not handled yet. If the file holds bytes this build cannot decode, saving is suspended
and `save()` throws `SaveError.storedDataNotLoaded` without writing. A missing file or another read
error lets the save go ahead. While saving is suspended, `save()` throws before this read, so only a
report finds a deleted file and resumes saving; a termination flush between the deletion and its
report (100 ms) still throws. A few milliseconds between the read and the write remain unguarded;
closing them would need a lock across processes, and `NSFileCoordinator` helps only when every
writer coordinates, which a person editing the file never does.

**While an asynchronous write is in flight.** `await save()` — auto-save included — can leave the
main actor while the storage writes, and a report handled meanwhile is merged into memory. The write
then lands over the change just merged, so the store records what it wrote and, if that merge
changed anything in memory, schedules an auto-save that writes the merged value back. The
synchronous `save()` never suspends, so no report is handled during it.

**The watch creates the directory.** A directory that does not exist cannot be watched, so the first
`load()` creates `<Application Support>/<name>/` (or the directory of `init(fileURL:)`'s URL) even
when nothing is ever saved. Saving would have created it anyway; a host that relied on its absence
to mean "never launched" cannot any more.

**Custom storage.** `SettingsStorage` has a requirement for this, `makeExternalChangeStream()`,
returning an `AsyncStream<Void>` that yields whenever the payload may have been changed by someone
else. Its default implementation returns a stream that finishes at once, which means "cannot tell":
the store then never reloads, and stops reading before saving once it has seen the stream finish —
on its next main-actor turn after the first `load()`. A save in the same turn as a synchronous
`load()` still reads the file once, which is harmless; after that the store behaves exactly as
before. A storage
that can tell — a shared container, a synced store — yields an element per change. Spurious elements
are harmless, its own writes included: the store reads back through the synchronous `load()` and
ignores bytes it already knows. Stop watching in the stream's `onTermination`; the store ends the
stream when it is released. If the stream finishes later, the store stops reading before saving.

### iCloud synchronization

A store can keep chosen branches in step across a person's devices — two Macs, or the Mac and iOS
builds of one app — through iCloud key-value storage (`NSUbiquitousKeyValueStore`). Each marked
branch occupies one key; an edit saved here is uploaded, and another device's edit is merged in and
written to the local file. The local file stays what the app reads at launch, so the app works
offline exactly as before. The decision records are the
[settings iCloud synchronization proposal](Evolutions/0050-settings-icloud-sync.md) and the
[proposal that hands the switch to the person](Evolutions/0052-settings-icloud-sync-toggle.md).

**Whether it is on is the person's decision, not the app's.** The app does two things: marks the
branches with `@CloudSynchronized`, and puts `SettingsCloudSynchronizationToggle` on a settings page.
Synchronization stays off until the person turns that toggle on, on each device; nothing else turns
it on.

```swift
@Observable
@Codable                    // MetaCodable here; any coding works, as in §2
@SettingsModel
final class Settings: PersistentSettings {
    @CloudSynchronized @Default(Appearance.default) var appearance: Appearance = .default
    @CloudSynchronized @Default(General.default) var general: General = .default
    @Default(WindowState.default) var windowState: WindowState = .default      // this Mac only

    @MainActor
    static let store = SettingsStore(
        defaultValue: Settings(),
        storage: FileSystemSettingsStorage(applicationDirectoryName: "MyApp")
    )
}

struct GeneralPage: View {
    var body: some View {
        SettingsForm {
            // … the page's own sections …
            Section("iCloud") {
                SettingsCloudSynchronizationToggle(for: Settings.self)
            }
        }
    }
}

// Optional: make the toggle searchable.
SettingsPage("General", id: "general", symbol: "gearshape") { GeneralPage() }
    .searchItems {
        SettingsSearchItem.cloudSynchronization
    }
```

- `@CloudSynchronized` expands to nothing; `@SettingsModel` reads it and flags the branch's entry in
  the property table. A hand-written table passes the flag itself:
  `PersistedProperty(\.appearance, name: "appearance", isCloudSynchronized: true)`.
- `cloudSynchronization:` says only *through what* the store would synchronize. It defaults to
  `.keyValueStore()`: iCloud key-value storage, `NSUbiquitousKeyValueStore.default`, read only once
  the person turns synchronization on — an app where nobody does never touches it — and the prefix
  described under *Keys* below. `.keyValueStore(_:keyPrefix:)` takes another store or prefix.
  `.disabled` offers nothing; use it in tests and previews, which have no entitlement for the real
  store.
- `store.isCloudSynchronizationAvailable` is `true` when the configuration offers a store and the
  model marks at least one branch; `store.isCloudSynchronizationEnabled` is the person's choice on
  this device, always `false` while unavailable. Code outside the package can read both and set
  neither (`public package(set)`).

**The toggle.** One `Toggle` row: the title "Sync with iCloud", a line of description, the switch.
Its text, look and behaviour take no options. The description says that turning it on replaces the
settings with the ones in iCloud (*First reconcile* below).

- It is dimmed and off while the store is unavailable: `.disabled`, or no branch marked. The latter
  is a mistake — the app shows the toggle but it can never turn anything on — so when the toggle
  appears it logs one fault per store (`The iCloud synchronization toggle is shown for …, but no
  branch is marked @CloudSynchronized`). The store itself no longer reports it: the default
  configuration offers synchronization to every store, wanted or not.
- It is not dimmed on a device signed out of iCloud. Nothing public tells whether key-value storage
  can sync: `FileManager.ubiquityIdentityToken` is `nil` whenever iCloud Drive is off, even though
  key-value storage still syncs, and `CKContainer.accountStatus` needs a CloudKit container. Turning
  it on while signed out is harmless — the system keeps the values on the device and forwards them
  once someone signs in.
- It marks itself as the target of `SettingsSearchItem.cloudSynchronization` (title "Sync with
  iCloud", keywords "synchronization" and "devices"). Search finds it only on a page that declares
  that item.
- The strings are English only, like the rest of the module's catalog.

**Where the choice lives.** In `UserDefaults.standard`, under
`UIFoundationSettings.CloudSynchronization.<keyPrefix>isEnabled` — for the default prefix,
`UIFoundationSettings.CloudSynchronization.Settings.isEnabled`. It is read once when the store is
created and written whenever the toggle changes it. It is never synchronized: each device decides
for itself.

**Turning it on while the app runs** makes a synchronizer and starts it at once when the store has
loaded and saving is not suspended, or later at the moment described under *When it starts*.
Starting is a first reconcile: values already in iCloud replace this device's.

**Turning it off** asks the key-value store once to push what it was already handed, stops
listening for other devices' changes, and drops the synchronizer. The local file and iCloud keep
their values; from then on nothing is uploaded and nothing is merged in. **Turning it back on is a
first reconcile again**, so a marked branch edited and written while synchronization was off is
replaced by the value in iCloud — what the toggle's description warns of.

**Which branches to mark.** Preferences the person would expect to follow them: appearance,
behaviour, defaults for new documents. Leave unmarked whatever describes *this* device — window
frames and split-view positions, a sidebar width, recently opened file paths, anything tied to a
screen size, a local path or hardware. Synchronized to a device with another screen, those do harm.
The granularity is the top-level branch, so keep device-local fields out of a synchronized branch:
give them a branch of their own.

**The macro rejects a marked property it does not persist.** `@CloudSynchronized` together with
`@PersistenceIgnored`, `@ObservationIgnored`, or MetaCodable's `@IgnoreCoding` / `@IgnoreEncoding`
is a compile-time error naming both attributes — something not persisted cannot be synchronized.
The check also covers properties inside `#if`, which the macro does not persist either (it warns).

**The entitlement.** The app needs `com.apple.developer.ubiquity-kvstore-identifier` (Xcode's
iCloud capability, *Key-value storage*). It works for App Store and for Developer ID
distribution — a Developer ID app needs a provisioning profile that carries the entitlement — but
not with a free Apple Developer account. **Without the entitlement nothing the app can see fails:**
no call throws, no callback reports it, and the store logs nothing; the values simply never leave
the device, and no change from another device ever arrives. The system itself may log a line in
Console — search for `'com.apple.developer.ubiquity-kvstore-identifier' entitlement needed to use
cloud preferences`, a string the system's own frameworks carry — and that line is the clue when
synchronization never happens. The same holds on a device signed out of
iCloud, where the system keeps the values locally and reconciles them once someone signs in. If
synchronization seems to do nothing, check the signed app's entitlements first
(`codesign -d --entitlements - <App>.app`).

**Keys.** A branch's key is the prefix followed by the branch's property name. The default prefix
is the model's type name and a period, so `appearance` of `Settings` is `Settings.appearance`, and
models with different type names never share a key. The name is the bare type name — no module, no
enclosing type — so two models called `Settings` in different modules, or two nested types of the
same name, do share keys; pass a `keyPrefix:` to one of them to keep them apart. **Renaming the model type, or a marked branch, abandons
the old key**: the first reconcile finds the new key empty and uploads the local value under it, and
the old key's value is never read again — the same as the window's autosave name
([§8](#8-contracts-and-limits)). Renaming the model type also forgets the person's on/off choice on every
device, which is kept under a key derived from the same prefix (*Where the choice lives* above):
synchronization quietly turns off after the update. Pass `keyPrefix:` to keep both the keys and the
choice stable across a rename of the model type. A key may
be at most 128 UTF-16 code units, prefix included; the store checks every key in its initializer and
stops the process on a longer one (`preconditionFailure`), because the system throws an exception
on such a key at the first read or write.

**When it starts.** With synchronization turned on, after the first `load()` that returns `.loaded` or `.noStoredData` — not after
`.failed`, and not while saving is suspended: a value adopted from iCloud has to be writable to the
local file. A store that started suspended starts as soon as saving resumes, through a later
`load()`, a read-back that finds a readable file or none, or `resumeSaving()`. Starting registers
for the system's change notification, calls `synchronize()`, and reconciles every marked branch
(*First reconcile* below). Once started, a later `load()` that decodes the file replaces the value
in memory with the file's, so it reconciles every marked branch again: a value adopted from iCloud
and not yet written is adopted anew, instead of the file's older value being written and uploaded
over it. A later `load()` that finds no file, or fails, changes nothing here.

**What is uploaded.** A branch's value *as written to the local file*, not the value in memory. A
branch is uploaded when it settles — a successful auto-save or `save()`, or a merge of an
[external change](#external-changes) read back from the file — its encoding differs from the one
last uploaded or downloaded, and the value in memory is still the one that settled. So an edit is
uploaded after its auto-save, an edit made during an asynchronous write waits for the next one, and
a branch that another process changed in the shared file is uploaded once merged here. A branch
whose memory has moved past the file — an edit not yet written, or a value adopted from iCloud
and not yet written — is not uploaded when some other write or merge settles the file: the file's
older value would undo it on every device. Its own write uploads it. Saves before the first `load()` upload nothing; the first
reconcile covers them. The synchronous `save()` used for the termination flush uploads and then
calls `synchronize()` once more, for the best chance that the change leaves before the process
ends.

**First reconcile — iCloud wins.** On start, when iCloud's first download for this device arrives,
and again when the Apple account changes, each marked branch is compared with its key: the same
value as in memory, and nothing happens; a different one, and the iCloud value is adopted, unless
the branch holds a local edit not yet written (next paragraph). So the first time synchronization is
turned on on a device that already has customized settings, the values already in iCloud replace
those branches; the first device to synchronize sets the starting point for the rest.

**A key iCloud lacks is filled only from a real file.** The first download from iCloud arrives some
time after `synchronize()` — on a new device or a fresh account, a key may look missing only because
its value has not come down yet. So a reconcile uploads the local value for a missing key only when
the store's starting point came from storage: a `load()` that decoded the file, a successful write,
or a merged read-back. A store whose first `load()` found no file, or failed and was resumed with
`resumeSaving()`, holds nothing but defaults and uploads nothing at start; each branch goes up once
an edit to it is written, and a branch never edited never goes up. Once the file has been written,
a later reconcile (an account change) fills missing keys again — except for a branch whose value in
memory has moved past the file, an edit or an adopted iCloud value not yet written: the file's older
value would undo it, so that branch fills its key with its own write instead.

**The first download.** When the system reports the initial download
(`NSUbiquitousKeyValueStoreInitialSyncChange`), every marked branch is reconciled, not only the keys
the change names: a write made while the download was in progress does not take — the system names
that key in the change — so a key left missing is uploaded again, and every value the download
brought is adopted.

**Changes from other devices, and conflicts.** When the system reports a change from another
device, each changed key of a marked branch is handled on the main actor:

- A branch changed here and not yet written to the local file keeps the local value. Its save
  uploads it, and on the server the later write wins — there is no merge inside a branch.
- Otherwise the iCloud value is written into the current object through its key path, notifying
  that branch's observers. The write schedules the ordinary auto-save, so the adopted value reaches
  the local file; it is not uploaded back, and until it is written the file's older value is not
  uploaded either.
- A value equal to the local one is only noted, and lifts an unreadable mark (table below). A
  removed key leaves the local value alone.
- When a branch keeps its unwritten local edit over iCloud's value, iCloud's value is still noted
  as the last one exchanged: should the edit be undone before it is written, the branch now differs
  from iCloud and its next write uploads it, instead of the two devices disagreeing for good. If
  iCloud's value decodes, it also lifts an unreadable mark (table below), so the edit can upload.
- While saving is suspended ([§6](#6-persistence)), changes from iCloud are held back; once saving
  resumes, every marked branch is reconciled.

**Limits and failures.** None of these throws or reaches the host; each is logged under the
`UIFoundationSettings` subsystem.

| Case | What happens |
|---|---|
| A branch encodes to more than 1,048,576 bytes (the per-key limit; exactly the limit is fine) | Not uploaded while it stays that large; one fault per branch per run. It still saves to the local file. |
| The account's quota is exceeded (1,024 keys, about 1 MB for all values together) | The system drops the write and reports it; the store logs a fault and does nothing else. |
| The iCloud value does not decode — most likely a later build's format | The key is skipped and the local value kept. For the rest of the run the branch is not uploaded either, so this build's older format never replaces the newer one on every device — the same principle as suspended saving for an unreadable file. The mark only guards a value this build cannot read, so it lifts as soon as iCloud holds one it can: a later iCloud value that decodes — adopted, equal to the local one, or kept out by a local edit not yet written — or a reconcile that finds the key gone. |
| The system reports a change reason this build does not know, or none | Treated as an account change: every marked branch is reconciled, which is safe to repeat. |

---

## 7. What redraws, and when

Redraws come from Observation, not from this library: SwiftUI evaluates `body` inside an
observation-tracking scope, so reading the reached `@Observable` property registers the dependency.
Consequently:

- `AppSettings` **does not conform to `DynamicProperty`**, on purpose. Measured three ways — a
  conforming wrapper, a non-conforming one, and a view reading the model directly — all redraw
  identically. The conformance would only suggest it is load-bearing when it is not.
- A view that reads settings outside the settings window updates too, with no wiring. The demo's
  live mirror panel is exactly this.

**Invalidation follows the observed model property.** The store's `value` property is read as well,
so replacing the whole settings object updates every reader. Ordinary edits mutate that object in
place and only notify readers of the property that changed:

| Panel | Edit to `appearance` | Edit to `general` |
|---|---|---|
| reads `\.general` | untouched | re-evaluates |
| reads `\.appearance` | re-evaluates | untouched |
| reads no settings | untouched | untouched |

The granularity is one top-level stored property when sections are value types. Reading
`settings.theme.fontSize` observes `theme`, so another field inside `theme` also invalidates that
reader; changing `transformer` does not. That section-level granularity is enough to keep
RuntimeViewer's Transformer, Theme and MCP listeners independent of one another. Make a section its own `@Observable` reference model only
when leaf-level granularity is worth the added identity and coding complexity. The **Settings
Window** demo shows the normal section-level behaviour with counters.

**Typing in the search field re-runs the sidebar's search view alone.** The query lives in an
internal `@Observable` session held by the root view, and only the sidebar's search view reads it —
not the root view, not the detail pane, not the page on screen. The index is built once per page
list, when the root view is created, so a keystroke folds the query and nothing else. The detail
pane reads the session's reveal request, so it re-runs once more when a selected result asks it to
reveal an item — only when the user picks a result. In the list hosts on iOS, Mac Catalyst and
visionOS the list's root view owns the query, so typing re-runs neither the stack around it nor the
pages pushed onto it ([§ Search](#search)).

---

## 8. Contracts and limits

**Every encoded property must be read by `accessPersistedValues()`.** Observation has no wildcard
"any property changed" subscription. An omitted property still appears whenever another edit causes
a save, but changing only the omitted property cannot schedule that save. With `@SettingsModel` the
method is generated from the stored `var`s and there is nothing to keep in step — except a stored
`var` inside an `#if`, which the macro warns about and does not persist, and a `@PersistenceIgnored`
property, which is left out on purpose and should be left out of the coding too
([§2](#2-the-settings-model)). Without the macro, keep the method beside the coding keys and update
both together.

**Branches are value types.** Observation registers the model's own property, so an edit inside a
struct branch is a write to that property and schedules a save. A branch that holds a class instance
— an `@Observable` section model, say — changes *another* object when edited in place; the model's
property keeps the same reference, and nothing is saved until the branch is replaced as a whole or
something else changes. The first time a store starts observing, it checks the model's
`persistedProperties` and logs a fault once for each branch typed as a class (`Settings branch
'<name>' of <Model> is a reference type: …`); it does not trap, because replacing such a branch
still saves. The check sees only a branch whose own type is a class — not a class inside an array or
an optional — and needs a table, so a hand-written model with the default empty table is not checked.

**The model must be an observable reference type.** `SettingsModel` enforces `AnyObject`, `Codable`,
and `Observable`; use the `@Observable` macro so ordinary stored properties participate in access
tracking. Perform settings access on the main actor, as `SettingsStore`, `AppSettings`, and
`PersistentSettings.current` do.

**macOS 14+.** `@Observable` sets the floor, which is the package's floor too now. Every symbol here
still carries `@available(macOS 14, *)` from when the package deployed lower; the annotations are
redundant, and a host needs no `if #available` to reach them.

**Do not name the host's model `AppSettings`.** That name belongs to the property wrapper this module
exports. Naming the model `Settings` (and aliasing the wrapper) avoids the collision.

**One store per model type.** The store is reached through the type, so a model type has exactly one
store per process. For settings that is the point; a second, independent set of settings means a
second model type. Two stores in one process sharing one file are not supported either; two
*processes* sharing it are ([External changes](#external-changes)).

**External changes merge one top-level branch at a time.** There is no merge inside a branch: when
this process and another both changed `general` — different fields of it or the same one — the
local `general` wins whole, and the other process's edit to it is overwritten by the next save.
Split settings that different processes write into different branches.

**Without a property table, an external change replaces the whole value.** A model with neither
`@SettingsModel` nor a hand-written `persistedProperties` cannot be merged branch by branch, so the
file's value is adopted whole, and every local edit not yet written is lost. Usually that is at most
one `autoSaveDelay`'s worth, 1 s by default, but two cases lose more:

- While saving is suspended over bytes this build cannot decode, edits accumulate in memory unwritten,
  however long that lasts; a readable payload read back then replaces all of them at once.
- Every save reads the file before writing, the synchronous `save()` of a termination flush included.
  If another process wrote it and the report has not been handled, that read adopts the file whole,
  drops the user's last edits, and writes the adopted value back. `save()` returns normally, so the
  host never hears of it, and at termination nothing later can recover them.

Attach `@SettingsModel` to any model whose file another process writes.

**iCloud synchronization works one top-level branch at a time, too, and only for marked branches.**
Two devices editing the same synchronized branch end with the later write winning whole on the
server; an unmarked branch never leaves the device. Splitting device-local fields from shared ones
therefore means separate branches ([iCloud synchronization](#icloud-synchronization)).

**Synchronization is off until the person turns it on.** Only `SettingsCloudSynchronizationToggle`
changes it; the choice is kept per device in `UserDefaults.standard`, and turning it back on after a
while off replaces the marked branches edited in the meantime with the values in iCloud.

**Synchronization fails silently without its entitlement.** With the toggle turned on in an app
lacking `com.apple.developer.ubiquity-kvstore-identifier`, nothing raises an error and the store
reports nothing; nothing ever leaves the device. The system may log a line in
Console containing `'com.apple.developer.ubiquity-kvstore-identifier' entitlement needed to use cloud
preferences` — search for it when synchronization never happens. Keys are names too: renaming the model type moves every
branch to a new key, and turns synchronization off on every device that had it on, unless
`keyPrefix:` holds the old prefix; renaming a marked branch always abandons its old key.

**A `@PersistenceIgnored` property that is still encoded is never merged.** It is not in the
property table, so an external change to it is not adopted, and the next save writes the local value
over it. Leave such a property out of the coding as well ([§2](#2-the-settings-model)).

**A search target must sit on a statically typed view.** Applied to an `AnyView`, an `if` / `else`
or a `@ViewBuilder` function returning a conditional view, `.settingsSearchTarget(_:)` cannot be
scrolled to while its row is off screen in a grouped `Form`, and nothing says so. Mark the control
itself, inside the branch when it is conditional ([§ Search](#search)). Search reaches only what is
declared and marked: an item's identifier must be unique within its page (a repeat is dropped, with
a fault), an item marked nowhere only opens its page, and a control on a page's sub-page cannot be
revealed. The toolbar style has no search field.

**The window is macOS-only; the rest is not.** The model layer builds wherever Observation does
(iOS 17, Mac Catalyst 17, tvOS 17, watchOS 10, visionOS 1), and the page building blocks build on
iOS, Mac Catalyst and visionOS, where `SettingsViewController` / `SettingsNavigationStack` host them.
The window, the scene, `SettingsConfiguration` and `SettingsNavigator` stay macOS-only. See
[On iOS, Mac Catalyst and visionOS](#on-ios-mac-catalyst-and-visionos).

**The window's frame is autosaved under the controller's type name.** `SettingsWindowController`
restores where the user last left the window and only centres it when there is nothing to restore —
a first launch, or a stored frame AppKit rejects because the screen it was saved on is gone. The
autosave name is `String(describing: Self.self)`, taken from the *dynamic* type, so a host that
subclasses the controller gets its own slot. Renaming that subclass silently abandons the stored
frame and the window centres once more; rename deliberately.

The toolbar style stores its frame under `String(describing: Self.self) + ".toolbar"`, so switching
a host between the styles never restores a 715 pt sidebar window's size into a toolbar window, and
restores only the stored frame's top-left corner: the selected page has already sized the window,
and the stored height belonged to whatever page was showing when it was saved.

Note the ordering this depends on: registering the autosave name is itself what applies a stored
frame, and only `setFrameUsingName(_:)` reports whether there was one. Centring after registering
the name would discard the restored position on every launch.

### Sidebar collapsing

The sidebar cannot be collapsed, and the toolbar toggle that would collapse it is removed. The two
halves are applied in different layers and for different reasons.

`canCollapse = false` goes on SwiftUI's own split view controller, which is reachable **only as the
`NSSplitView`'s delegate** — it is not a child of the hosting controller. It sticks: verified on
macOS 26 across a run-loop pass, a SwiftUI update and a window resize; walking the hosting
controller's `children` finds nothing. No swizzling is involved, and none should be added: upstream
RuntimeViewer swizzled `NSSplitViewItem.canCollapse`'s getter process-wide, which was never
necessary and was not ported.

**The chrome is scoped to the settings UI's own split view**, which matters as soon as the panel is
embedded: a host with its own sidebar keeps it collapsible. Getting that scope right is fiddlier than
it looks, because SwiftUI puts a `.background()` view *outside* the `NavigationSplitView`'s own
`NSSplitView` — so looking upward finds the **host's** split view, and searching the window downward
finds both. The implementation walks outward one ancestor at a time, searches each subtree, stops at
the first level that yields a split view, and excludes any split view that is an ancestor of itself
(containing the settings UI is what makes a split view the host's rather than ours).

**The toggle is removed at the SwiftUI layer, with `toolbar(removing: .sidebarToggle)` on the
sidebar's content — not hidden from AppKit afterwards.** The distinction only became visible on
macOS 26, and it is the whole point of this paragraph. Reaching into `window.toolbar`, finding the
item whose identifier is `com.apple.SwiftUI.navigationSplitView.toggleSidebar` and setting
`item.view?.isHidden = true` leaves the `NSToolbarItem` itself visible — and from macOS 26 every
visible item gets an `NSToolbarPlatterView` of its own, so the emptied-out toggle draws as a blank
glass capsule beside the traffic lights. Measured on macOS 27: the platter follows the item being
visible. Neither `isBordered` (SwiftUI already leaves it `false` here) nor the state of the item's
view has any effect on it; `NSToolbarItem.isHidden = true` does work, but it is macOS 15+ while this
module's floor is 14.

Xcode's own settings window arrives at the same place through
`NavigationSplitView(…).fixedSidebar(true)` — SwiftUI SPI, absent from the public swiftinterface.
`toolbar(removing:)` is its public counterpart.

**The order of that modifier against `navigationSplitViewColumnWidth(_:)` is load-bearing**, and
getting it wrong fails silently. `toolbar(removing:)` wraps the list in a `ModifiedContent`, and with
the width applied first the column-width preference does not survive the wrapping: the sidebar falls
back to `NavigationSplitView`'s own minimum (measured: 144pt against the 185 asked for) and the
detail pane's toolbar items slide left with it. Nothing throws and nothing logs. Apply the width
last, so it sits outside. The search field's `.searchable` sits inside both, on the sidebar's
content, and the sidebar keeps its width with it (`SettingsSearchSidebarTests`).

An **embedded** panel is the one case where the AppKit half has nothing to find: not being the
window's `contentViewController`, SwiftUI owns no toolbar there and `window.toolbar` is `nil`. That
is also why an embedded panel shows no back / forward buttons even with `showsNavigationControls` on
— `navigator` still works, so drive it from the host's own controls.

`SettingsWindowChromeTests` guards all of it: the collapsing behaviour, that the toggle is gone from
the toolbar rather than emptied out, that no item is being suppressed through its view, and that the
configured sidebar width survives. `SettingsNavigationControlsTests` guards that the navigation
control reaches the toolbar at all, and that it is still the control Xcode uses.

The toolbar style has suites of its own: `SettingsToolbarPageTests` (page width, capped height,
environment), `SettingsToolbarIconTests`, `SettingsToolbarWindowTests` (the window controller's tabs,
navigator sync, title, height), `SettingsToolbarRootViewTests` (the embedded fallback), and one test
in `SettingsSceneTests` for the scene. **A test that presents a `Settings` scene runs in a process of
its own**, through an exit test: a scene representation, once added, cannot be removed, and with two
Settings scenes registered `openSettings()` opens the first one's window — the second test to
register would always fail. The child prints `FAILURE:` lines, then `DONE`, and exits successfully;
the parent turns those lines into issues — `#expect(processExitsWith:)` returns no output when the
exit condition fails — and records one more when `DONE` is missing, so a child the system ends early
with status 0 fails instead of passing silently. The child waits by yielding, not sleeping, and lets
the main queue drain once the window is found: the chrome configurator restyles the window from a
queued block, and a check made before it runs would pass whatever the configurator does.

`SettingsBackgroundTests` guards the [glass background](#glass-background): one sheet under the
whole window, title bar included, under the tabs of a toolbar window as they change, and no page —
a pushed one or a bare `Form` included — filling itself in front of it. The scene has a test per style
in `SettingsSceneTests`, with a page of a fractional height, and the toolbar window's heights, titles
and restored position run on glass too. The neutral icons have no test: only the window server gives
the sidebar's icons their colour, and rendered in the test process they are grey on every
background. Check them on a screenshot.

`SettingsToolbarWindowTests` keeps real time out of its waits with a test hook: it sets the tab view
controller's `transitionOptions` to `[]`, so a tab switch resizes the window at once instead of
animating it, and only yields for the navigator observation's hop to the main actor.

All these suites assert on `NSToolbarItem` state rather than on rendering, because a command-line run
cannot render the macOS 26 look: a `swift build` / `swift test` binary carries the *deployment
target* as its `LC_BUILD_VERSION` `sdk` field (measured: `sdk 15.0` against the example app's
`27.0`), AppKit gates the Liquid Glass look on that field, and so toolbar platters do not exist in
the test process. To check the chrome visually, run the example app, or
`vtool -set-build-version macos <minos> 27.0 -replace` the binary into a hand-built `.app`, re-sign
it ad hoc, and copy the SwiftPM resource bundles into `Contents/Resources/`.
