---
name: uifoundation-settings-layer
description: Wiring an app's settings layer on UIFoundation's PersistentSettings — the Settings root and its @SettingsModel macro, value-type branches, a SettingsAccess wrapper reached through swift-dependencies, @AppSettings in SwiftUI pages, the launch load and the termination flush, the first-run gate, and @CloudSynchronized branches the person syncs through iCloud with SettingsCloudSynchronizationToggle. Use when adding settings to a new app, when a stored setting silently fails to stick, and before touching an existing SettingsStore.
---

# The settings layer

Every app built on UIFoundation gets the same settings layer. Copy the shape below
rather than inventing one per app — two of the rules here are silent-failure rules,
and both have already cost a debugging session.

The types live in two products, `UIFoundationSettings` (the model: `PersistentSettings`,
`SettingsStore`, `SettingsStorage`) and `UIFoundationSettingsUI` (`@AppSettings` and the
settings window), both macOS 14+ and both behind the package's opt-in `Settings` trait.
For the window and scene themselves, read `Documentations/SettingsWindow.md` in the
UIFoundation repository.

## Canonical layout

Settings live in the module that holds the view models when there are only a handful
of branches, or in a module of their own (`<App>Settings`) once the settings UI grows
its own module. Either way the file split is the same:

| File | Holds |
|---|---|
| `Settings.swift` | `@Observable @SettingsModel final class Settings` and its `static let store` |
| `Settings+Types.swift` | One `struct` per branch, each with `static let default = Self()` |
| `SettingsAccess.swift` | `@MainActor @dynamicMemberLookup final class` wrapping the store |
| `InMemorySettingsStorage.swift` | A `SettingsStorage` that never touches the file system |
| `SettingsAccess+DependencyValues.swift` | `@DependencyEntry var settings` |

The root carries `@SettingsModel`, which generates `accessPersistedValues()` — the list
of persisted properties the store observes — from the class's stored `var`s, so a new
branch can never be left out of it:

```swift
@Observable
@SettingsModel
public final class Settings: PersistentSettings {
    public var general: General = .default
    public var display: Display = .default
    @PersistenceIgnored public var lastSelectedPage = ""   // edits never schedule a save

    @MainActor
    public static let store = SettingsStore(defaultValue: Settings(), storage: …)
    // Codable written by hand or with MetaCodable — the macro never touches coding.
}
```

- The class must be `final`; the macro rejects anything else, with a fix-it.
- Generated members take the class's access level, so a `public` root needs nothing more.
- `@PersistenceIgnored` only stops observation. The property is still encoded unless the
  coding leaves it out as well (`@IgnoreCoding` under MetaCodable, or drop the key).
- `@IgnoreCoding` / `@IgnoreEncoding` (MetaCodable) leave a property out of the macro's list
  too — no `@PersistenceIgnored` needed. A property a hand-written `Codable` leaves out must
  be marked `@PersistenceIgnored`: the macro cannot see the coding keys.
- A stored `var` inside `#if` is not persisted; the macro warns. Move it out or mark it
  `@PersistenceIgnored`.
- Without the macro, write `@MainActor func accessPersistedValues() { _ = general; … }`
  yourself, reading every encoded branch. It is still a requirement with no default, so a
  root with neither the macro nor the method does not compile.

`SettingsStorage` declares an async and a synchronous `save` / `load` pair; implementing
the synchronous pair is enough, because a synchronous method witnesses its async
counterpart. The in-memory storage has one rule of its own: with nothing stored, `load()`
throws `FileSystemSettingsStorage.LoadError.noStoredData`. The store reads exactly that
error as "nothing written yet" and keeps the defaults; anything else comes back from
`store.load()` as `.failed`. After `.failed` the store suspends saving
(`store.isSavingSuspended`) so the data it could not read survives for a build that can:
edits stay in memory, and `save()` throws `SettingsStore.SaveError.storedDataNotLoaded`
without writing — `try? store.save()` in a termination flush swallows that, which is
what you want. To give the data up instead, call `store.resumeSaving()`; the next save
replaces it.

The settings file may be rewritten while the app runs — by an extension or helper
sharing it through an App Group, another instance, or a person editing it.
`FileSystemSettingsStorage` watches it, and from the first `load()` on the store reads it
back and merges branch by branch: a branch changed here and not yet saved keeps the
local value, every other branch takes the file's. Every save reads the file first, so a
change is merged rather than overwritten. Three consequences for the model:

- The merge needs the property table `@SettingsModel` generates. A root without it adopts
  an external change whole, losing every unsaved local edit — usually up to one auto-save
  delay's worth, but all of them while saving is suspended, and the last ones silently when
  the termination flush's read-before-write adopts the file.
- Granularity is the top-level branch: two processes editing the same branch — even
  different fields of it — end with the local copy winning. Give each writer its own branch.
- A `@PersistenceIgnored` property that is still encoded is never merged; one more reason
  to leave it out of the coding.

A custom `SettingsStorage` can report outside changes through
`makeExternalChangeStream()`, an `AsyncStream<Void>` that yields when the payload may have
changed; the store then reads back through the synchronous `load()` and ignores bytes it
already knows, so spurious elements are harmless. The default implementation reports
nothing — the store then never reloads, and reads before saving at most once, in a save
right after the first `load()` before the store has seen the stream finish (harmless) —
which is right for the in-memory test double below; it needs no code for it.

The store calls its storage from more than one thread, so the data sits in a `Mutex`:
FrameworkToolbox's, from its `OSToolbox` module. UIFoundation already depends on
FrameworkToolbox, so linking the `OSToolbox` product adds no package, and unlike the
standard library's `Mutex` it does not need macOS 15. `SettingsStorage` refines
`Sendable`, and with the `Mutex` the class passes that check without `@unchecked`.

```swift
import OSToolbox

final class InMemorySettingsStorage: SettingsStorage {
    private let storedData = Mutex<Data?>(nil)

    func save(_ data: Data) throws {
        storedData.withLock { $0 = data }
    }

    func load() throws -> Data {
        guard let data = storedData.withLock({ $0 }) else {
            throw FileSystemSettingsStorage.LoadError.noStoredData
        }
        return data
    }

    /// What the last save wrote, for tests asserting that persistence happened.
    func decodedSettings() throws -> Settings? {
        guard let data = storedData.withLock({ $0 }) else { return nil }
        return try JSONDecoder().decode(Settings.self, from: data)
    }
}
```

## Synchronizing across devices

A branch can follow the person between devices — two Macs, or an app's Mac and iOS
builds — through iCloud key-value storage. **Whether it does is the person's decision, not
the app's**: mark the branch `@CloudSynchronized`, and put `SettingsCloudSynchronizationToggle`
on a settings page. Synchronization stays off until the person turns the toggle on, per device;
no app code can turn it on or off (`store.isCloudSynchronizationEnabled` is readable, not
settable, outside the package).

```swift
@Observable
@SettingsModel
public final class Settings: PersistentSettings {
    @CloudSynchronized public var general: General = .default
    @CloudSynchronized public var display: Display = .default
    public var windowState: WindowState = .default          // this device only

    @MainActor
    public static let store = SettingsStore(
        defaultValue: Settings(),
        storage: FileSystemSettingsStorage(applicationDirectoryName: "MyApp")
    )
}

// On a settings page:
Section("iCloud") {
    SettingsCloudSynchronizationToggle(for: Settings.self)
}
// And, to make it searchable, on that page's SettingsPage:
//     .searchItems { SettingsSearchItem.cloudSynchronization }
```

- **Don't build your own iCloud switch** or a `Bool` setting for it: the toggle is the only
  way in, it remembers the choice per device in `UserDefaults.standard`, starts and stops
  synchronization while the app runs, and its text and look take no options. It is dimmed
  only when the store cannot synchronize (`cloudSynchronization: .disabled`, or no branch
  marked), never for a signed-out device — turning it on there is harmless.
- **Turning it on replaces this device's marked branches with what iCloud already holds**,
  including after it was off for a while: edits made while off are replaced. The toggle's
  description says so; don't promise users otherwise.

- **Mark** preferences the person expects to carry over: appearance, behaviour, defaults.
  **Never mark** what describes this device — window frames, split-view positions, sidebar
  widths, recent file paths, anything tied to a screen, a local path or hardware. Granularity
  is the top-level branch, so a device-local field inside a marked branch travels with it:
  give such fields a branch of their own.
- `@CloudSynchronized` on a property that `@PersistenceIgnored`, `@ObservationIgnored` or
  MetaCodable's `@IgnoreCoding` / `@IgnoreEncoding` leaves out is a compile error. A root
  without `@SettingsModel` passes `isCloudSynchronized: true` to `PersistedProperty` in a
  hand-written `persistedProperties`; with no table at all nothing synchronizes, and the toggle
  logs one fault saying so when it appears.
- **Entitlement:** `com.apple.developer.ubiquity-kvstore-identifier` (iCloud capability,
  key-value storage). Developer ID apps need a provisioning profile that carries it; a free
  developer account cannot have it. **Without it nothing fails visibly** — no error, and the
  store reports nothing; values just never leave the device. The system may log a line in
  Console: search for `'com.apple.developer.ubiquity-kvstore-identifier' entitlement needed
  to use cloud preferences`. When synchronization "does nothing", look for that line and
  check the signed app's entitlements (`codesign -d --entitlements - <App>.app`) first.
- The local file stays the source at launch; once turned on, synchronization starts after
  the first `load()` that reads it or finds none. Each start, iCloud's existing value wins
  over this device's for every marked branch. Keys are `<ModelTypeName>.<branchName>`, so
  renaming the root type or a marked branch abandons the old key, and renaming the root type
  also turns the toggle off on every device (`keyPrefix:` keeps both across a type rename).
- `cloudSynchronization:` only says *through what*: its default `.keyValueStore()` offers iCloud
  key-value storage and touches it only once the person turns the toggle on. Pass `.disabled`
  in tests and previews (a test process has no entitlement); with the default, a store whose
  model marks branches is still off unless the device's choice says on.

Contracts, conflict rules and limits (per-key 1 MB, quota, values a newer build wrote):
the *iCloud synchronization* section of `Documentations/SettingsWindow.md`.

## Rule 1 — branches are structs, never `@Observable` classes

This is the one that bites. `SettingsStore` arms exactly one observation:

```swift
withObservationTracking {
    value.accessPersistedValues()   // generated by @SettingsModel: `_ = general`, `_ = display`, …
} onChange: { /* debounce, then write the whole model */ }
```

`_ = general` registers the pair `(Settings, \.general)`. With a **struct** branch,
`settings.general.hasCompletedSetup = true` is a write to that very property, so the
change fires. Make the branch an `@Observable` class and the same line mutates a
*different* object's registrar while the root's `general` reference stays put —
nothing fires, the debounced write never gets scheduled, and every setting in the app
silently stops persisting.

```swift
// WRONG — auto-save never runs again
@Observable public final class General { public var hasCompletedSetup = false }

// RIGHT
@Codable @MemberInit public struct General: Sendable {
    @Default(false) public var hasCompletedSetup: Bool
    public static let `default` = Self()
}
```

The pull toward the class version is real: `@Observable` only applies to classes, and
putting it on each branch buys leaf-level observation granularity (a view reading
`showsBranchBadges` is not disturbed by a write to `showsPlatformBadges`). It is not
worth it. Branch-level granularity is what UIFoundation's own `@AppSettings` documents,
settings change at human speed, and the price is that nothing persists at all.

The store helps here: the first time it starts observing a root that has
`persistedProperties` — every `@SettingsModel` root does — it logs a fault once per branch
typed as a class (`Settings branch 'general' of Settings is a reference type: …`). Look
for it in Console when settings fail to stick. It does not catch a class inside an array
or an optional, and a hand-written root without a property table is not checked.

**Symptom to recognise:** settings appear to work all session and reset on the next
launch, and the stored file's modification time only ever advances when the app is
quit normally. The termination flush writes what memory holds whether or not an edit
scheduled a save, so it masks the bug for anyone who always quits with ⌘Q — and never
for anyone who stops the app from Xcode, which sends `SIGKILL` and skips
`applicationShouldTerminate(_:)` entirely. Its exceptions: it throws
`storedDataNotLoaded` and writes nothing while saving is suspended (the launch load
failed — see above) or when the file holds bytes this build cannot decode, whether an
earlier read-back or the flush's own read before the write finds them; and for a root
without a property table that read may adopt a changed file whole, dropping memory's
edits before the write.

**Pin it with a test** against a real store, not against a bare model. A round-trip
`Codable` test passes either way and proves nothing:

```swift
@Test func aNestedWriteReachesStorage() async throws {
    let storage = InMemorySettingsStorage()
    let store = SettingsStore(defaultValue: Settings(), storage: storage, autoSaveDelay: .milliseconds(40))
    store.value.general.hasCompletedSetup = true
    // poll rather than sleep once — the auto-save task is main-actor isolated;
    // pollUntil(timeout:_:) is a small helper of the test target's own
    #expect(await pollUntil(timeout: .seconds(1)) { (try? storage.decodedSettings())?.general.hasCompletedSetup == true })
}
```

`Settings+Types.swift` uses MetaCodable (`@Codable` / `@MemberInit` / `@Default`) so a
branch declares its default once and tolerates a key that an older stored file has
never heard of. Hand-written `init(from:)` with `decodeIfPresent` for every key does
the same job; it just has to be kept in sync by hand in four places per field, and a
missed one is a setting that silently resets.

## Rule 2 — no static convenience accessors; reach settings through the dependency

The tempting shorthand is a static per branch:

```swift
// WRONG — untestable, and parallel tests fight over one object
extension Settings {
    public static var general: General { current.general }
}
```

Anything reading `Settings.general` is welded to the process-wide store, which is
backed by the developer's real settings file. Tests that touch it either scribble on
that file or race each other. `PersistentSettings`'s own static `current` (shorthand for
`store.value`) is the same shortcut, so code under test does not read it either.
Injecting the model through every view-model initialiser works but spreads a
`settings:` parameter through the whole tree.

Wrap the store instead, and publish the wrapper as a dependency:

```swift
@MainActor
@dynamicMemberLookup
public final class SettingsAccess {
    private let store: SettingsStore<Settings>
    fileprivate static let shared = SettingsAccess(store: Settings.store)

    init(store: SettingsStore<Settings>) { self.store = store }

    public var current: Settings {
        get { store.value }
        set { store.value = newValue }
    }

    public subscript<Value>(dynamicMember keyPath: ReferenceWritableKeyPath<Settings, Value>) -> Value {
        get { current[keyPath: keyPath] }
        set { current[keyPath: keyPath] = newValue }
    }

    /// Reads stored settings into the model. Call once at launch, before anything
    /// reads a value — otherwise which service happens to touch settings first
    /// decides whether the app shows the user's values or the defaults, and the
    /// first edit writes those defaults over the stored file.
    public func load() async { … }

    /// Writes immediately and cancels the pending debounced write.
    public func flushSynchronously() { try? store.save() }

    /// An instance that persists nowhere. Backs the preview value, and tests use it.
    static var preview: SettingsAccess {
        SettingsAccess(store: SettingsStore(defaultValue: Settings(), storage: InMemorySettingsStorage(), cloudSynchronization: .disabled))
    }
}

extension DependencyValues {
    @DependencyEntry(
        liveValue: MainActor.assumeIsolated { SettingsAccess.shared },
        previewValue: MainActor.assumeIsolated { SettingsAccess.preview },
    )
    public var settings: SettingsAccess
}
```

Call sites keep reading `settings.general.hasCompletedSetup` — the dynamic member
subscript forwards through to the store's current object, so observation keeps the
model's own top-level granularity.

`static let store` itself stays. `PersistentSettings` requires it and `@AppSettings`
resolves the model through `Root.store`; it is only the per-branch convenience
accessors that go.

**Deliberately no `testValue`.** Resolving `\.settings` in a test target then fails
loudly, and each test injects its own instance:

```swift
withDependencies { $0.settings = SettingsAccess.preview } operation: { … }
```

A `testValue` would make a forgotten injection pass quietly while several parallel
tests share one cached instance — which is exactly the interference this layer exists
to prevent. Isolation is worth the explicit line.

## SwiftUI pages

Collapse the model parameter once, next to the pages:

```swift
typealias AppSettings<Value> = UIFoundationSettingsUI.AppSettings<MyAppSettings.Settings, Value>
// then: @AppSettings(\.general) private var general
```

The alias also sidesteps `SwiftUI.Settings`, the scene type, which otherwise makes a
bare `Settings` ambiguous in any file that imports both. Where a settings type has to
be spelled out in a signature, qualify it with its module.

## Launch and termination

```swift
func applicationDidFinishLaunching(_ notification: Notification) {
    Task { await settings.load() /* then build the first window */ }
}

func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    settings.flushSynchronously()
    return .terminateNow
}
```

The flush is synchronous on purpose. Auto-save debounces by a second and every edit
restarts that timer, so a change made just before quitting is otherwise lost; and
deferring the write behind `.terminateLater` deadlocks whenever `terminate(_:)` was
itself invoked from a main-queue block, because AppKit waits for the reply in a
nested run loop that cannot drain the main queue.

## The first-run gate

A first-run setup window gated on a stored `hasCompletedSetup` flag has three failure
modes worth designing out up front:

- **Derive the gate from state that is already durable.** "Has the user configured a
  scan root / account / library yet?" is answered by the database or the file system,
  which persisted the moment the user acted. A separate boolean can disagree with it.
- **Flush at the milestone.** Finishing onboarding is exactly the moment not to wait
  out a one-second debounce.
- **Give the window a way out** (`.closable`, or a Skip button). A setup window with
  `styleMask: [.titled]` and one button is a dead end whenever the gate misjudges.

During development the app is normally launched from Xcode and stopped from Xcode,
which never runs `applicationShouldTerminate(_:)`. Anything that only reaches disk at
termination is, for the developer, never persisted at all.

## Checklist for a new app

1. Depend on `UIFoundationSettings` (and `UIFoundationSettingsUI` for the pages) with the
   package's `Settings` trait on — `.package(url: "https://github.com/Mx-Iris/UIFoundation", …, traits: ["Settings"])`.
   Without the trait both modules compile empty and every settings type is missing.
2. `Settings` root: `@Observable @SettingsModel final class`, one `var` per branch,
   `static let store` with `FileSystemSettingsStorage(applicationDirectoryName:)` — give
   debug builds their own directory name so they do not share the release build's file.
3. Let `@SettingsModel` generate `accessPersistedValues()`; no stored branch inside `#if`,
   and anything marked `@PersistenceIgnored` left out of the coding too. Only without the
   macro, write `accessPersistedValues()` by hand, reading every encoded branch, and keep
   it in sync with the encoded properties: a branch missing from it still encodes on
   someone else's save, but a change to it alone never triggers one.
4. Branches as structs with `static let default`.
5. `SettingsAccess` + `InMemorySettingsStorage` + the `\.settings` dependency entry.
6. `load()` at launch, `flushSynchronously()` at termination.
7. The `AppSettings` type alias next to the SwiftUI pages.
8. The nested-write persistence test from Rule 1.

## Reference implementation

RuntimeViewer ([MxIris-Reverse-Engineering/RuntimeViewer](https://github.com/MxIris-Reverse-Engineering/RuntimeViewer)),
on its `next` branch until 3.0 ships: `RuntimeViewerPackages/Sources/RuntimeViewerSettings`
holds the full shape, including a one-shot legacy migration run from `load()` (it keeps
`SettingsAccess` and the dependency entry inside `Settings.swift`), and
`RuntimeViewerPackages/Tests/RuntimeViewerApplicationTests/Support/ViewModelTestEnvironment.swift`
shows how view models under test receive an isolated `SettingsAccess`.
