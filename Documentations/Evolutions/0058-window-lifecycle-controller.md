# 0058 - WindowLifecycleController：没有窗口时该显示什么

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-30
- **最后更新**: 2027-01-01
- **所属愿景**: 无
- **关联提案**: 无
- **实现分支 / PR**: `feature/window-lifecycle-controller`，启动时到最前面的修复在 `feature/window-lifecycle-launch-activation`；随 0.58.0 发布
- **配套文档**: [`WindowLifecycle.md`](../WindowLifecycle.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

给 App 一个现成的控制器，管「现在没有窗口，该显示什么」：用户再次打开正在运行的 App、App 刚启动、最后一份文档关掉。
显示设置窗口、欢迎窗口还是新文档，由 App 在一个 delegate 方法里回答。状态栏 App 还可以让 Dock 图标随窗口出现和消失。
状态栏图标被隐藏之后，用户从访达、聚焦或启动台再打开一次 App，就能回到设置窗口。纯新增。

## 动机

- **状态栏 App 会把用户关在门外**。`LSUIElement` 为 1 的 App 关掉设置窗口后没有 Dock 图标；状态栏图标再被隐藏，就只剩「再打开一次 App」这条路，而 App 不处理这个事件时什么都不会发生。StarLight（`StarLight/App/AppDelegate.swift`）与另一个未公开的状态栏 App 都没有实现 `applicationShouldHandleReopen(_:hasVisibleWindows:)`。
- **AppKit 的默认处理对文档 App 也不够**。它数的是所有窗口：设置窗口还开着时，点 Dock 图标不会带回文档窗口，也不会新建（RuntimeViewer 的 `WindowLifecycleController` 就是为此写的）。
- **同一段逻辑到处各写一份**。处理再次打开的有 RuntimeViewer、LaunchpadAwakener、ReverseEngineeringToolbox、LocalizationStudio 与两个未公开的 App；让 Dock 图标随窗口出现的 `ApplicationActivationPolicyController` 有 6 份拷贝（5 个 App 加一个项目模板）。

## 前期调研

系统行为读自 macOS 27.2 的 AppKit 与 SwiftUI（dyld shared cache，UUID `b411828b445038e3973aafe7b7b5bef5`），地址都属于这一份。都是读代码得出；再次打开、启动（含以登录项启动）与退出经示例程序实测过，SwiftUI 的部分没有。

- **再次打开**（`-[NSApplication _handleAEReopen:]`，`0x18A551040`）
  - 有模态窗口时直接返回，不问 delegate。
  - 问 delegate 时传的 `hasVisibleWindows` 来自 `_appHasOpenNSWindow`。
  - delegate 返回 `false`：AppKit 什么都不做，**也不激活 App**。
  - delegate 返回 `true`：有窗口就恢复一个最小化的窗口并激活；没有窗口就走 `_doOpenUntitled`。
- **`hasVisibleWindows` 怎么算**（`_isWindowObjectInCache`，`0x18A4FA220`）：可见、最小化或随 App 隐藏的 `NSWindow` 都算；`NSPanel` 与标了 `_excludedFromVisibleWindowList` 的不算。`-[NSStatusBarWindow initForStatusItem:]` 给自己标了这一项，所以**状态栏图标的窗口不算**。它不区分文档窗口与设置窗口。
- **启动时要不要新建**（`-[NSApplication _handleAEOpenEvent:]`，`0x18A401DF8` 与它的 block `0x18A51B268`）
  - 启动事件带 `lgit`（`keyAELaunchedAsLogInItem`，以登录项启动）时，AppKit **不会**走 `_doOpenUntitled`。
  - 已经打开了文件、或已经有窗口时也不走。
  - 有窗口状态要恢复、App 又不在前台时也不走（`_reopenWindowsAsNecessaryIncludingRestorableState:withFullFidelity:completionHandler:`，`0x18A798EF4`，记下有启动任务，上面的 block 再看 `isActive`）。实测：示例以 `menuBar` 方式开着窗口被强行结束，下一次启动就不问，再下一次又问；窗口设 `isRestorable = false` 后连续 5 次都问。
- **`_doOpenUntitled`**（`0x18A56CC1C`）：依次问 `applicationShouldOpenUntitledFile(_:)`、`applicationOpenUntitledFile(_:)`，再交给 `NSDocumentController`。前两问不看 App 有没有文档类型。它只有两个调用者：启动与再次打开。
- **启动时谁把 App 带到最前面**（读自 macOS 27.3.1，另核对了 14.0、15.5、26.6、27.2；在 26.6.2 与 27.2 上实测）
  - 普通 App 由系统带：LaunchServices 把「启动后到前台」的请求交给新进程，注册时执行。类型是 `UIElement` 的 App 在这一步被跳过（HIServices 的 `_RegisterApplication`），没有公开的办法接回来。
  - App 自己调 `activate()`（协作式激活）由窗口服务（WindowServer）判定：前台 App 没有让出、请求也不是由用户操作引起的，就拒绝。改成 `.regular` 之后立刻调、下一轮再调、等 `NSRunningApplication` 也变成 `.regular` 再调，实测都被拒。所以不是时机问题。
  - `activate(ignoringOtherApps: true)` 走同一条路，只多一个「不顾别的 App」的标志，判定的最后一步看它，14.0 到 27.3.1 都一样。SDK 27.2 把它标成 `API_TO_BE_DEPRECATED`：以后会弃用，没有给出版本，现在不警告。
  - 轮到看这个标志之前还有几道门，带了它也会被拒：有 Dock 图标的 App 还没有可见的窗口；没有 Dock 图标的 App 启动不满 60 秒、又从没到过前面。
  - 没有可见窗口时被拒的请求会记下来，窗口上屏时 AppKit 重发一次。重发的请求不带这个标志，只带原来的时间，这之后用户又敲了键盘或点了鼠标就被拒。所以窗口晚一点才出现时，要在它出现时再请求一次。
  - 协作式激活也有意外放行的时候：鼠标指针正好在它的窗口上（15.5 实测，接入 LyricsX 时发现）。要让窗口留在后面，就不能在窗口出现之后再请求。
  - 已在运行的 App 被再次打开时，系统自己把它带到最前面，`activate()` 就够。
  - `open -g`（在后台打开）时，普通 App 调 `activate()` 仍留在后面，符合用户的意思；不顾别的 App 就会抢到前面。启动事件里看不出是不是 `-g`。
- **菜单栏归哪个 App**（读自 macOS 27.3.1；在 15.5 与 27.2 上实测）
  - 只在「最前面的 App 换人」时决定：`launchservicesd` 从最近到过前面的 App 里取第一个类型是 `Foreground` 的。`UIElement` 的 App 到了最前面也被跳过，菜单栏留给前一个。
  - App 已经在最前面时才改成 `.regular`，不会重算。`TransformProcessType` 本来会补一次「设为前台」，窗口服务见它已经是前台就直接返回；`activate()`、`activate(ignoringOtherApps: true)` 停在同一处。
  - 用 `Info.plist` 设了 `LSUIElement` 的 App 被再次打开，正是先到最前面、后有图标。没有设、用代码去掉图标的 App，系统会先把类型升回 `Foreground` 再带到最前面，所以没有这个问题。
  - 实测 30 多种写法：不让最前面换手的都不行，包括先停用再激活、隐藏再取消隐藏、切换菜单栏显隐、重设 `mainMenu`。同一轮里先激活 Dock 再激活自己可以，10 次都对；`.regular` → `.accessory` → `.regular` 再激活也可以，但中途前一个 App 会到最前面。
- **SwiftUI 生命周期的 App**：`SwiftUI.AppDelegate` 把 `applicationShouldHandleReopen` 转给 `@NSApplicationDelegateAdaptor` 的对象，没有时返回 `true`（`0x19B68F0C0`）；`applicationShouldOpenUntitledFile` 由它自己回答、不转发（`0x19B68F704`），随后 `applicationOpenUntitledFile` 调 `AppWindowsController.showInitialWindows()`。所以主场景是 `Window` 的 SwiftUI App 很可能本来就能恢复窗口（推测，没有实测）。
- **前人怎么做的**
  - RuntimeViewer `RuntimeViewerUsingAppKit/App/WindowLifecycleController.swift`：先看文档窗口，可见交给 AppKit，最小化就还原，移出屏幕就带回，都没有才显示欢迎窗口或新建文档。
  - RuntimeViewer `WelcomeController.swift`：设置还没读完时先记下请求，读完再决定；文档窗口**成为主窗口**时才关欢迎窗口，不在文档刚加入时关——那时文档窗口还没上屏，开着「关掉最后一个窗口就退出」会直接退出 App。
  - LaunchpadAwakener `ApplicationLaunch.swift`：从 `currentAppleEvent` 判断是不是登录时启动，已随 App 在用。
  - `ApplicationActivationPolicyController` 的注释：`willClose` 通知发出时，正在关的窗口仍然 `isVisible`，要按对象排除。
- **现有组件**：本库 `WelcomePanelController` 是 `NSWindowController`，`window` 标了 unavailable，但以 `NSWindowController` 类型访问仍然可用。AppKitPlus 的 `NSDocumentController.launchOptions` 自带欢迎窗口，会接管「新建无标题文档」的请求。

## 提议方案

- **App 转发两个回调**：`AppDelegate` 里把「再次打开」和「要不要新建无标题文档」各写一行转给控制器。不替换任何方法，不占用 `NSDocumentController` 的子类名额。
- **先找已有的主窗口，没有才问 delegate**。主窗口指这个 App 的 Dock 图标代表的那种窗口。按顺序：
  1. App 正被隐藏，或有主窗口可见：交给 AppKit，它会取消隐藏、带到前面。
  2. 有最小化的主窗口：还原它。
  3. 有移出屏幕、但文档还开着的文档窗口：带回来。
  4. 都没有：问 delegate。
- **哪些算主窗口**：默认规则是，App 在 `Info.plist` 里声明了文档类型时只算文档窗口；没有声明时算有标题栏、不是面板的窗口。delegate 可以改。控制器自己显示出来的窗口总是算。
- **delegate 的回答有六种**：显示一个窗口、显示欢迎窗口、新建文档、执行一段代码、以后再说、什么都不显示。
  - 欢迎窗口与普通窗口的差别只有一条：别的主窗口成为主窗口时，它自动关闭。
  - 「以后再说」给设置还没读完、或引导页还没看完的 App：控制器记下请求，App 准备好后让它再问一次；那时已经有主窗口开着就作罢，App 正被隐藏就等到取消隐藏。
- **三种时机**：启动、再次打开、最后一份文档关闭。以登录项启动时 AppKit 不发请求，所以 delegate 不会被问，App 安静地待在状态栏。
- **要打开的东西没打开成，App 说一声，控制器补问一次**（`presentIfNeeded()`）。AppKit 因打开文件而启动 App 时不问要不要新建，打开失败之后也不再问，App 就一个窗口都没有。
  - 有主窗口开着就什么都不做；没有就照再次打开的顺序，先找已有的，再问 delegate。
  - 原因只有两种：用户启动 App 之后还没有下文的，是 `.launch`；其余是 `.reopen`。登录时启动的不算用户启动。
  - 过一轮运行循环再做，只在默认模式里：警告还开着、App 正在等退出的答复时都不会冒出窗口，连着调几次只问一次。App 正被隐藏就等到取消隐藏。
- **启动与再次打开时，显示窗口会激活 App**，因为 delegate 返回 `false` 后 AppKit 不会激活。最后一份文档关闭时不激活：那时用户可能正在别的 App 里。
- **没有 Dock 图标的 App 启动时强行激活**（`activate(ignoringOtherApps: true)`），否则窗口会开在别的 App 后面。其余都用协作式激活，由系统决定。
  - 从 AppKit 问「要不要新建」、原因是启动那一刻起算，到 App 到过最前面，或 delegate 回答什么都不显示为止。这期间不管窗口从哪条路出来都算：delegate 给的、晚一点才显示的、App 自己先显示的、AppKit 新建的文档。
  - 登录时启动不问，所以不在此列。之后 App 自己显示窗口，用协作式激活，不抢前台。
  - 双击文件启动、App 在被问之前已经显示了窗口，AppKit 也不问，同样不在此列，写进指南由 App 自己处理。文件没打开成、App 调了 `presentIfNeeded()` 的除外。
  - 「没有 Dock 图标」看 `Info.plist`（`LSUIElement`、`LSBackgroundOnly`）或被问时的 activation policy，两者有一个就算：App 可能启动后自己加上了图标，也可能自己去掉了图标。
  - 被问时已经在最前面的不算，但只对 `Info.plist` 里就没有图标的 App 这样看。自己去掉图标的 App 刚被系统带到前面又收回，这时它的 `isActive` 还是 `true`，不能当真（实测）。
- **Dock 图标**：打开 `automaticallyUpdatesActivationPolicy` 后，有主窗口在屏幕上或最小化时是普通 App，一个都没有时变回状态栏 App。变回去推迟一轮并重新确认，免得登录窗口换成设置窗口时图标闪一下；App 被隐藏期间不变，取消隐藏后重新清点。
- **菜单栏跟着 Dock 图标走**：图标出现时 App 已经在最前面的，菜单栏还是前一个 App 的，再激活自己也没有用。等主窗口上屏后核对一次，不归自己就先激活 Dock、紧接着激活自己。

### 没问就定的假设

- 类名沿用 RuntimeViewer 的 `WindowLifecycleController`。
- 不加 trait，随 `UIFoundation` 直接可用：它没有资源、没有新依赖。
- Dock 图标默认不管，要显式打开。

### 非目标

- **改各个 App 的代码**：发版后分别接入，见后续项。
- **替换 `AppDelegate` 的回调实现自动接入**：两行转发换来行为可见，不值得动运行时。
- **关掉最后一个窗口是否退出**：一个返回值的事，各 App 自己写。
- **SwiftUI 生命周期的启动时机**：SwiftUI 自己回答，不转发；这类 App 用 `defaultLaunchBehavior(_:)`。再次打开照常可用。
- **检测状态栏图标是否被隐藏**：再次打开能进窗口之后不再需要。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Sources/UIFoundationAppKit/Controller/WindowLifecycleDecision.swift` · `WindowLifecycleDecision` | 新增 | 内部类型：由窗口清单与 App 状态算出该做什么 | 规则与 AppKit 分开，才测得全 | 1 |
| `Tests/UIFoundationTests/WindowLifecycleDecisionTests.swift` | 新增 | 每条规则一个测试 | 钉住规则 | 1 |
| `Sources/UIFoundationAppKit/Controller/WindowLifecycleController.swift` · `WindowLifecycleController`、`.Delegate`、`.PresentationReason`、`.Presentation` | 新增 | 公开接口；再次打开、启动、以后再说 | 本提案的主体 | 2 |
| 同上 | 修改 | 欢迎窗口自动关闭；最后一份文档关闭时询问 | 文档 App 需要 | 3 |
| 同上 | 修改 | `automaticallyUpdatesActivationPolicy` | 收掉 6 份拷贝 | 4 |
| 同上 | 修改 | 记住「用户启动了没有 Dock 图标的 App、还没到过最前面」，期间强行激活 | 系统不带这种 App 到前面 | 6 |
| 同上 | 修改 | 图标出现时已经在最前面的 App，窗口上屏后接管菜单栏 | 系统只在最前面换人时决定菜单栏归谁 | 7 |
| 同上 | 修改 | `presentIfNeeded()`；启动完成时看是不是登录时启动 | 文件没打开成的 App 没有窗口 | 8 |
| `UIFoundationExample-macOS/ComponentLayoutExample/Package.swift`、`Package.resolved` | 修改 | `swift-tree-sitter` 改为 `from: "0.10.0"` | 上游删了 `0.25.0` 标签，示例编不了 | 6 |
| `Tests/UIFoundationTests/WindowLifecycleControllerTests.swift` | 新增 | 控制器的行为，窗口清单、激活与 Dock 图标用替身 | 不启动 App 也能测 | 2–4、6–8 |
| `UIFoundationExample-macOS/…/WindowLifecycle/WindowLifecycleExample.swift` · `WindowLifecycleExample` | 新增 | 示例程序的两种启动方式：`-windowLifecycle menuBar`、`-windowLifecycle document`；`-showWindowAfter`、`-staysOutOfDock`；`document` 方式的文档控制器在警告按掉后补问 | 再次打开、启动时到不到最前面，只有真 App 才测得到 | 2、3、6、8 |
| `UIFoundationExample-macOS/…/AppDelegate.swift` | 修改 | 带该启动参数时交给 `WindowLifecycleExample`；平时不变 | 同上 | 2 |
| `Documentations/WindowLifecycle.md` | 新增 | 使用指南：两种 App 的接法、契约、与 AppKitPlus 欢迎窗口二选一 | 仓库规定每个组件一篇 | 5 |
| `Documentations/README.md`、`Documentations/Glossary.md`、`AGENTS.md` | 修改 | 索引一行、术语「主窗口」、组件清单一行 | 仓库规定 | 5 |
| `AgentPlugins/uifoundation/skills/uifoundation-widgets/SKILL.md`、三份 `plugin.json` | 修改 | 写进这个组件，升版本 | 改公开接口要同步 skill | 5 |

## 架构图

```text
UIFoundationAppKit
└── Controller/
    + WindowLifecycleController : NSObject
    │     + Delegate               the app answers: what to show, which windows count
    │     + PresentationReason     launch | reopen | lastDocumentClosed
    │     + Presentation           window | welcomeWindow | untitledDocument | custom | later | nothing
    │     └── asks ──▶ + WindowLifecycleDecision   (internal, no AppKit calls)
    └── observes ──▶ NSWindow notifications        (welcome window, documents, Dock icon)

App target
└── AppDelegate
    + applicationShouldHandleReopen      ──▶ handleReopen()
    + applicationShouldOpenUntitledFile  ──▶ shouldOpenUntitledDocument()
└── a document controller, or whatever opens files
    + nothing could be opened            ──▶ presentIfNeeded()
```

```text
  user opens the running app again
        |
  AppKit: -[NSApplication _handleAEReopen:]          (a modal window: stops here)
        |
  AppDelegate -> WindowLifecycleController.handleReopen()
        |-- app hidden, or a primary window visible --> true:  AppKit unhides / activates
        |-- a primary window miniaturized ------------> false: deminiaturize, activate
        |-- a document window ordered out ------------> false: order front, activate
        `-- none --> delegate: presentationFor .reopen
                        |-- window / welcomeWindow ---> show, activate
                        |-- untitledDocument ---------> open one, activate
                        |-- custom -------------------> run it, activate
                        |-- later --------------------> keep until resumePendingPresentation()
                        `-- nothing
```

## 界面原型图

无。控制器只决定何时显示 App 自己的窗口，不带界面；示例程序的两种启动方式各用一个只有一行文字的窗口。

## 详细设计

```swift
/// Decides what an app shows when it has no window: when the user opens it again, when it
/// launches, and when its last document closes.
@MainActor
public final class WindowLifecycleController: NSObject {
    /// Why the controller asks for something to show.
    public enum PresentationReason: Hashable, Sendable {
        /// The user launched the app and nothing else was opened. A launch at login never asks.
        case launch
        /// The user opened the running app again, from the Finder, Spotlight, the Dock or `open`.
        case reopen
        /// The window of the last open document closed.
        case lastDocumentClosed
    }

    /// What to show.
    @MainActor
    public struct Presentation {
        public static func window(_ windowController: NSWindowController) -> Presentation
        /// A window that closes by itself once another primary window becomes main.
        public static func welcomeWindow(_ windowController: NSWindowController) -> Presentation
        public static var untitledDocument: Presentation { get }
        /// Runs `present`, for a window the app shows some other way.
        public static func custom(_ present: @escaping @MainActor () -> Void) -> Presentation
        /// Not yet: the controller asks again from ``resumePendingPresentation()``.
        public static var later: Presentation { get }
        public static var nothing: Presentation { get }
    }

    @MainActor
    public protocol Delegate: AnyObject {
        func windowLifecycleController(
            _ controller: WindowLifecycleController,
            presentationFor reason: PresentationReason
        ) -> Presentation

        /// Whether `window` is one the Dock icon stands for. By default, a document's window in an
        /// app that declares document types, and any titled window that is no panel in another.
        func windowLifecycleController(
            _ controller: WindowLifecycleController,
            isPrimaryWindow window: NSWindow
        ) -> Bool
    }

    public weak var delegate: (any Delegate)?

    /// Whether the app has a Dock icon only while it has a primary window. `false` by default.
    public var automaticallyUpdatesActivationPolicy: Bool

    public init(delegate: (any Delegate)? = nil)

    /// Call from `applicationShouldHandleReopen(_:hasVisibleWindows:)` and return its result.
    public func handleReopen() -> Bool

    /// Call from `applicationShouldOpenUntitledFile(_:)` and return its result.
    public func shouldOpenUntitledDocument() -> Bool

    /// Asks the delegate again about a request it answered with ``Presentation/later``.
    /// Does nothing without one, or when a primary window is open by now.
    public func resumePendingPresentation()

    /// Brings a primary window back, or shows what the delegate says, if none is open.
    /// For an app that was opened with something that came to nothing.
    public func presentIfNeeded()
}
```

- **调用点：状态栏 App**

  ```swift
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
      windowLifecycleController.handleReopen()
  }

  func windowLifecycleController(
      _ controller: WindowLifecycleController,
      presentationFor reason: WindowLifecycleController.PresentationReason
  ) -> WindowLifecycleController.Presentation {
      .window(settingsWindowController)
  }
  ```

- **调用点：文档 App**

  ```swift
  switch reason {
  case .launch, .reopen:
      guard settings.isLoaded else { return .later }
      return settings.showsWelcomeWindow ? .welcomeWindow(welcomePanel) : .untitledDocument
  case .lastDocumentClosed:
      return .nothing
  }
  ```

- **调用点：要打开的东西没打开成**。三种 App 各写了一遍，再定的名字：

  ```swift
  // A document app: AppKit reports every file it could not open to the document controller.
  override func presentError(_ error: any Error) -> Bool {
      let hasRecovered = super.presentError(error)
      didPresentError()   // { windowLifecycleController.presentIfNeeded() }
      return hasRecovered
  }

  // An app that opens its files by itself: once all of them are done.
  await workspaceController.open(urls)
  windowLifecycleController.presentIfNeeded()

  // A menu bar app with a URL scheme: the URL asked for something that does not exist.
  guard let page = SettingsPage(url: url) else { return windowLifecycleController.presentIfNeeded() }
  ```

- **`presentIfNeeded()` 的名字**：与 AppKit 的 `layoutSubtreeIfNeeded()` 同一种说法，「需要」指没有主窗口开着；与 `resumePendingPresentation()` 同一个词根。
- **启动有没有下文**：AppKit 问过并得到答复（「以后再说」不算）、出现过主窗口、再次打开过，三样有一样就算有了下文，之后不再变回去。登录时启动从启动完成的通知里看启动事件（`keyAELaunchedAsLogInItem`）。
- **状态栏 App 补问时强行激活**，条件是启动还没有下文，并且从来没有到过最前面；用户按过警告的，App 已经在最前面，用协作式激活。用代码去掉 Dock 图标的 App 刚被系统带到前面又收回，那一次不算到过：App 收到「成为活跃」的通知时，系统已经把前台还给别人了，所以当时核对一次真正在最前面的是谁。
- **补问作废的条件**：delegate 就启动或再次打开答复过一次。最后一份文档关闭的答复不算，两件事常排在同一轮。控制器自己新建文档、或执行 `.custom` 时引起的补问也作废，否则一直失败时警告关不完。
- **`Presentation` 用 struct 加静态成员**：以后加种类不破坏使用方；使用方只构造、不需要穷举。`PresentationReason` 要让使用方 `switch`，所以是 enum，加一种就是破坏性改动。
- **启动与再次打开共用一个回调**：App 隐藏着、又没有窗口时，`handleReopen()` 返回 `true`，AppKit 随后问 `applicationShouldOpenUntitledFile`。`shouldOpenUntitledDocument()` 看 `NSAppleEventManager.shared().currentAppleEvent` 的事件号，是 `kAEReopenApplication` 就报 `.reopen`，否则报 `.launch`。
- **`.untitledDocument`**：`shouldOpenUntitledDocument()` 里返回 `true`，由 AppKit 新建；其余时机调 `NSDocumentController.shared.openUntitledDocumentAndDisplay(true)`，出错用 `presentError(_:)` 报告，用户取消除外。
- **先记下要显示的窗口，再显示它**：窗口显示时同步成为 main，晚一步，欢迎窗口会把自己当成别的窗口关掉。
- **Dock 图标**：观察 `didBecomeMain`、`didChangeOcclusionState`、`willClose` 三个窗口通知后重新清点；不成为 main 就显示的窗口、被移出屏幕的窗口，都只有第二个通知。变成 `.regular` 时一并激活，变回 `.accessory` 推迟一轮再确认，所以正在关的窗口不必另外排除。
- **最后一份文档关闭**：文档窗口的 `willClose` 之后推迟一轮；仍有文档窗口或别的主窗口开着、或已收到 `NSApplication.willTerminateNotification` 时不问；App 被隐藏时等到取消隐藏再判断。
- **「推迟一轮」只在默认运行循环模式里执行**：App 可以在 `applicationShouldTerminate(_:)` 里关掉文档、回答 `.terminateLater`，AppKit 随后在模态面板模式里等答复（`-[NSApplication _shouldTerminate]`，`0x18A60D9BC`）。用主队列推迟，退出途中就会弹出欢迎窗口。App 不自己关时，AppKit 等它同意退出才关文档，之后直接退出（实测）。
- **`shouldOpenUntitledDocument()` 也先找已有的主窗口**：AppKit 找不到窗口才来问，可它不把 `NSPanel` 和移出屏幕的窗口算在内。
- **测试入口**：窗口清单、`setActivationPolicy`、`activate`、当前 Apple event、「推迟一轮」与通知中心经内部构造器传入，公开构造器用真的。

## 影响

### 源码兼容性（source compatibility）

纯新增。RuntimeViewer 的 App target 里有同名类，自己模块里的会遮住本库的，编译不受影响。

### ABI 兼容性

不适用 —— 本库以 SPM 源码分发，使用方每次重新编译。

### 下游影响

不接入就没有变化。会接入的：StarLight、RuntimeViewer、LaunchpadAwakener、几个未公开的状态栏 App，以及两个项目模板。

### 文档与示例（条件项）

release note 写一句：新增 `WindowLifecycleController`，再次打开没有窗口的 App 时显示你指定的窗口。

## 落地步骤

验收命令里的 `$EXAMPLE` 是构建出的示例程序。它会开窗口，在没人用的机器上跑。它把发生的事按顺序记在自己的偏好设置里，用 `defaults read com.JH.UIFoundationExample-macOS WindowLifecycleEvents` 看，下面称「事件」。

1. **判断规则** —— `WindowLifecycleDecision` 与测试
   - 依赖：无
   - 行为：
     - 隐藏着的 App 交给 AppKit
     - 有可见的主窗口时交给 AppKit
     - 只有非主窗口可见时仍然询问 delegate
     - 最小化的主窗口被还原，不新开
     - 文档还开着、窗口移出屏幕时带回它
     - 当前事件是 reopen 时原因是再次打开，否则是启动
   - 验收：`swift test --filter WindowLifecycleDecisionTests` → 退出码 0，末尾有测试汇总行。只有单元测试
   - 证据：`swift test --filter WindowLifecycle` 退出码 0，两个套件共 49 条通过。
2. **再次打开与启动** —— 公开接口、`WindowLifecycleControllerTests`、示例的 `menuBar` 方式
   - 依赖：步骤 1
   - 行为：
     - 没有主窗口时再次打开会显示 delegate 给的窗口并激活
     - 回答以后再说时不显示，恢复后再问一次
     - 恢复之前已经有主窗口时不再询问
     - 回答什么都不显示时没有窗口出现
     - 没有 delegate 时交给 AppKit
   - 验收：`open $EXAMPLE --args -windowLifecycle menuBar -closeWindowAfter 2`，3 秒后再 `open $EXAMPLE` → 事件里依次有 `asked: launch`、`Settings main`、`Settings closed`、`asked: reopen`、`Settings main`
   - 证据：事件为 `asked: launch`、`Settings main`、`started`、`Settings main`、`Settings closed`、`asked: reopen`、`Settings main`。这一步只看了事件，没看窗口是不是在最前面，漏掉了步骤 6 修的问题。
3. **欢迎窗口与文档** —— 控制器的第二部分、示例的 `document` 方式
   - 依赖：步骤 2
   - 行为：
     - 文档窗口成为主窗口后欢迎窗口关闭
     - 文档刚加入、窗口还没上屏时欢迎窗口不关
     - 最后一份文档关闭时询问一次
     - 还有别的文档窗口或别的主窗口时不询问
     - 正在退出时不询问，App 要求稍后退出时也一样
     - 欢迎窗口显示时成为 main，不会把自己关掉
   - 验收：`open $EXAMPLE --args -windowLifecycle document -openDocumentAfter 2 -closeDocumentAfter 4` → 事件里依次有 `Welcome main`、`Document main` 与 `Welcome closed`（两者先后不限）、`Document closed`、`asked: lastDocumentClosed`；另跑一次，把 `-closeDocumentAfter 4` 换成 `-quitAfter 4` → 事件以 `terminating`、`Document closed` 收尾（示例在 `applicationShouldTerminate` 里关掉文档、一秒后才答复），没有 `asked: lastDocumentClosed`，进程已退出
   - 证据：事件为 `asked: launch`、`Welcome main`、`started`、`Welcome closed`、`Document main`、`Document closed`、`asked: lastDocumentClosed`。
     自己退出的一次以 `terminating`、`Document closed` 收尾，进程已退出；把「推迟一轮」换成 `DispatchQueue.main.async` 再跑，多出 `asked: lastDocumentClosed`、`Welcome main`。
4. **Dock 图标** —— `automaticallyUpdatesActivationPolicy`
   - 依赖：步骤 2
   - 行为：
     - 主窗口出现时变成普通 App 并激活
     - 最后一个主窗口关闭后变回状态栏 App
     - 一个主窗口关闭、另一个紧接着打开时不变
     - 最小化和隐藏时不变
     - 默认不改动
   - 验收：步骤 2 的命令，关窗后与再次打开后各跑一次 `lsappinfo info -only ApplicationType <App>` → 先是 `UIElement`，后是 `Foreground`
   - 证据：`lsappinfo` 依次为 `Foreground`（窗口开着）、`UIElement`（关窗后）、`Foreground`（再次打开后）。

C1. **检查点：状态栏图标隐藏时也能回到窗口** —— 依赖：步骤 2、4
   - 验收：步骤 2 的命令加 `-hidesStatusItem YES`，关窗后再 `open $EXAMPLE` → 事件里又有 `Settings main`、`ApplicationType` 为 `Foreground`；另以带 `lgit` 的启动事件打开（`NSWorkspace.OpenConfiguration.appleEvent`）→ 事件里只有 `started`
   - 证据：关窗后 `UIElement`，再 `open` 后 `Foreground`，事件末尾是 `asked: reopen`、`Settings main`。带 `lgit` 的启动事件打开两次，事件都只有 `started`、类型为 `UIElement`；随后再 `open`，出现 `asked: reopen`、`Settings main`。

5. **文档与 skill** —— 指南、索引、术语、`AGENTS.md`、插件 skill 与版本号
   - 依赖：步骤 1–4
   - 行为：无代码行为
   - 验收：指南里的两段接法原样编进示例程序能通过构建；索引与 `AGENTS.md` 各有一行
   - 证据：两段代码原样放进示例程序的一份拷贝，`swift-xcode-build build` 退出码 0；`Documentations/README.md` 与 `AGENTS.md` 各有一行。
6. **启动时到最前面** —— 状态栏 App 首次打开时，窗口在别的 App 后面
   - 依赖：步骤 2、4
   - 行为：
     - 没有 Dock 图标的 App 启动时强行激活，先答「以后再说」的、自己给自己加了图标的也一样
     - AppKit 来问之后，由 AppKit 新建文档、带回已有的主窗口、App 自己先显示窗口，都会到最前面
     - 窗口在请求之后才出现时再请求一次，只这一次；已经到过最前面就不再请求；`Info.plist` 里就没有图标的 App，来问之前到过的也算
     - 启动时什么都不显示、或登录时启动的，之后自己显示的窗口不抢前台
     - 有 Dock 图标的 App 启动时、任何 App 再次打开时，仍由系统决定
   - 验收：
     - 示例的 `menuBar` 方式从「终端」和访达打开几轮，每轮看最前面的 App 是谁 → 都是示例
     - `menuBar` 与 `document` 两种方式，各以普通、`open -g`、登录时启动、再次打开四种途径打开，修复前后对比 → 只有 `menuBar` 的前两种变了
   - 证据：见「实测结果」。
7. **菜单栏跟着 Dock 图标走** —— 状态栏 App 再次打开后，窗口在最前面，菜单栏还是前一个 App 的
   - 依赖：步骤 4
   - 行为：
     - 图标出现时已经在最前面的 App，主窗口上屏后菜单栏归它；窗口是 App 自己显示的也一样
     - 每次出现图标最多接管一次；菜单栏已经归自己、App 不在最前面、没有打开 `automaticallyUpdatesActivationPolicy` 时不做
     - 只剩最小化的窗口、或 App 正被隐藏时先等着：没有窗口在屏幕上，换手之后拿不回最前面
   - 验收：示例的 `menuBar` 方式关窗后再打开，看 `NSWorkspace.menuBarOwningApplication` 与菜单栏截图 → 都是示例；修复前是「终端」
   - 证据：见「实测结果」。

8. **要打开的东西没打开成也有窗口** —— `presentIfNeeded()`；接入 Machina 时发现
   - 依赖：步骤 2、6
   - 行为：
     - 用打不开的文件启动，警告按掉后问一次 `.launch`；登录时启动之后再这样，问的是 `.reopen`
     - 有主窗口开着时什么都不做；还开着文档、窗口移出屏幕的，带回那个窗口
     - 警告还开着、等退出答复时不出窗口；连着调几次只问一次；隐藏着就等到取消隐藏，结果与没隐藏时一样
     - 状态栏 App 从没到过最前面的强行激活，到过的不强行；没设 `LSUIElement`、用代码去掉图标的也一样
     - 关掉最后一份文档去开另一份、另一份打不开的，照样有窗口；新建文档一直失败的，警告不会没完没了
   - 验收：示例的 `document` 方式用打不开的文件启动、`open -g` 启动、登录时启动后再打开；Machina 自己接上再走一遍 → 警告按掉后欢迎窗口都出现，有好文件时不多出来
     - 用代码去掉 Dock 图标的 App 先答「以后再说」，之后再显示窗口的，也到最前面（步骤 6 漏掉的一种）
   - 证据：见「实测结果」。

## 实测结果

在 macOS 27.2、Xcode 27.2 上：

- `swift test`（步骤 1 到 5 完成时）：退出码 0，Swift Testing 525 条、XCTest 9 条全部通过，其中本组件 49 条。审查后补的测试在修复前的三个版本上分别失败 11、7、1 条。
- 打开全部 trait 的 `swift build`：退出码 0。
- 示例程序四种启动方式的结果见各步证据。
- 以登录项启动时不问 delegate：用带 `lgit` 的启动事件打开示例两次，都没有询问、没有窗口。

启动时到最前面（步骤 6），示例程序在 macOS 15.5 与 27.2 的虚拟机里。每轮都先确认「终端」在最前面，再从它打开：

| 打开方式 | 修复前 | 修复后 |
|---|---|---|
| 状态栏 App，窗口立刻出现 | 窗口出现，最前面仍是「终端」 | 示例在最前面 |
| 状态栏 App，窗口晚 1 秒出现，期间一直敲键盘 | 同上 | 示例在最前面 |
| 同上两种，但从不出现 Dock 图标 | 没有测 | 示例在最前面 |
| 同上，用代码去掉 Dock 图标、没有设 `LSUIElement` | 窗口出现，最前面仍是「终端」 | 示例在最前面 |
| 状态栏 App，`open -g` | 窗口出现，留在后面 | 示例在最前面 |
| 状态栏 App，登录时启动 | 没有窗口，没有 Dock 图标 | 同修复前 |
| 文档 App，普通打开、`open -g`、登录时启动 | 到最前面、留在后面、没有窗口 | 同修复前 |

- 修复后定稿的代码在两个系统上共跑 28 格、每格 3 轮，谁在最前面 84 轮都符合上表。其中 1 轮（27.2，从不出现 Dock 图标、晚 1 秒）取样时没有看到窗口，这一格在两个系统上各再跑 10 轮，20 次窗口都在、都在最前面。`open -g` 的状态栏 App 与再次打开只在 27.2 上用较早的一版跑过，两种构建各 1 次。26.6.2 上用较早的一版测过从终端与访达打开、启动途中敲键盘和移动鼠标，共 20 次，都在最前面。
- 只有「当场激活」、没有「窗口出现时再请求一次」的版本：窗口晚 1 秒且一直敲键盘时，27.2 上 4 次都留在后面。
- 单元测试钉住「什么时候强行激活」：在各自修复之前的提交上，新加的分别失败 2、5、1、1 条。系统放不放行只能用真的 App 看。
- 启动时由 AppKit 新建文档（`.untitledDocument`）只有单元测试，没有在真 App 上测。

菜单栏跟着 Dock 图标走（步骤 7），同两台虚拟机，关窗后从「终端」再次打开示例：

| | 修复前 | 修复后 |
|---|---|---|
| 菜单栏归谁 | 每次都是「终端」，窗口与图标都对 | 两个系统各 3 轮，都是示例 |

- 换手的写法是比出来的：试了 32 种，不让最前面真的换一次手的都不行。选定的「先激活 Dock、紧接着激活自己」两个系统各 10 次都成功。
- 单元测试：修复前的提交上 71 条里有 4 处失败；审查后又补的 4 条，在当时的代码上失败 3 条。

要打开的东西没打开成（步骤 8），macOS 27.3.1 上的示例程序，打开前访达在最前面，警告 1.2 秒后自动按掉：

| 情形 | 问了什么 | 欢迎窗口 | 最后谁在最前面 |
|---|---|---|---|
| 用打不开的文件启动 | `.launch` | 出现 | 示例 |
| 同上，用代码去掉 Dock 图标、没设 `LSUIElement` 的 App | `.launch` | 出现 | 示例 |
| 同上，`open -g` | `.launch` | 在后面出现 | 访达 |
| 登录时启动，之后用它打开 | `.reopen` | 出现 | 示例 |
| 欢迎窗口开着时用它打开 | 没有再问 | 还是那一个 | 示例 |
| 没有 Dock 图标的 App（`LSUIElement`），用它启动，普通打开与 `open -g` | `.launch` | 出现 | 示例 |

- 上表在最后的代码上又完整跑过一遍。
- Machina 自己接上走了七种：上表前两种、开着但没有窗口时打开、同时带一个好文件、只带好文件，以及别的 App 在前面时关掉一份与最后一份文档，都对。那一次用的是审查修复之前的一版；定稿后坏文件的几种又重跑了一遍，也都对。
- Machina 的欢迎窗口接到从访达拖来的文件时先 `NSApp.activate()`：用真鼠标拖过，App 到最前面，文档窗口成为 main，欢迎窗口关闭；不激活时欢迎窗口留着。
- 用代码去掉 Dock 图标的那种，第一次改完单元测试通过、真 App 上窗口仍留在访达后面：测试里把「成为活跃」放在了启动完成之前，真的顺序是反过来的。照真的顺序改了测试，再改判断。
- 用代码去掉 Dock 图标的 App 先答「以后再说」、1.5 秒后再显示窗口：修复前 3 次都留在访达后面，修复后 12 次都到最前面。每次都看得到系统先把它带到前面、又还给访达，窗口出来后才再到前面。
- 单元测试：本组件 98 条通过。五批修复各自之前的提交上，分别有 12、5、1、2、2 处失败。

最后定稿的代码（步骤 1 到 7）：

- 本组件 75 条测试全部通过。
- 开全部 trait 的整套测试 1,240 条，1,238 条通过，另有 3 处标为已知问题。失败的 2 条都与这次改动无关：
  - QuickActionBar 的 “Resuming a dismissal keeps the existing presentation alive” 在 `main` 上一样失败。
  - `AppSettingsTests` 的 “a projected-binding write is persisted” 是早就记过的偶发失败，这一套单独重跑 5 次都通过。
- 示例程序在没有包缓存、没有锁文件的机器上从零构建：退出码 0，依赖全部现取，`swift-tree-sitter` 为 0.10.0。

## 后续项

- **StarLight 与同样缺这段处理的状态栏 App 接入**：发版后先做，它们现在会把用户关在门外。
- **SwiftUI 生命周期的 App 先实测再定**：系统可能已经会恢复窗口。
- **RuntimeViewer 换用**：删掉自己的 `WindowLifecycleController` 与 `WelcomeWindowPolicy`，`WelcomeController` 只留内容与引导页的先后。
- **两个项目模板换用**：新 App 默认就带上。
- **回答里自己转运行循环时，补问的标志可能留在「已要求」**：要同时满足最后一份文档刚关、已有补问排着、`.custom` 里又同步转了默认模式的运行循环，之后的 `presentIfNeeded()` 会被当成重复而不做，直到 App 被再次打开。普通的警告框走模态模式，不会碰到。审查按代码推出来的，没有实跑。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-30 | Created as Draft | 状态栏 App 关窗又隐藏图标后无法再进入；用户要求照 RuntimeViewer 的做法封装，同时覆盖欢迎窗口与文档窗口，用 delegate 自定义 |
| 2026-12-30 | 放在 UIFoundation | 用户选定；使用方多数已依赖它，按既定分工控制器类归这里。否了 AppKitPlus：要写两套语言接口，且要先接入的 App 都没有依赖它 |
| 2026-12-30 | 可选工序：用了带验收，没用独立方案对比、做小实验 | 带验收由用户选定；另两道没有询问，轻量档默认不做 |
| 2026-12-30 | 启动时机不带「是否登录启动」 | 读 AppKit 代码发现登录启动时根本不发请求，delegate 不会被问到 |
| 2026-12-30 | Accepted，随即 In Progress | 用户批准，开始实现。提案随功能分支走，不先落 `main`：本地 `main` 上有还没推送的其他提交 |
| 2026-12-30 | 最后一份文档关闭时不激活 App | 文档可能在用户使用别的 App 时关闭，激活会把用户拉过来 |
| 2026-12-30 | 插件版本用 1.14.0 | 1.13.0 已被另一项还没提交的改动占用 |
| 2026-12-30 | 旁边还有主窗口时，关掉最后一份文档不问 | 这时并不是「没有窗口」，再弹欢迎窗口是多余的 |
| 2026-12-30 | 步骤 3 的退出验收改了预期顺序，示例改为自己先关文档 | 原以为 AppKit 先关文档再问能不能退，实测相反；示例自己关，才测得到退出途中不弹窗 |
| 2026-12-30 | 状态恢复挡住启动询问，只写进指南，不在控制器里补 | 把窗口设成不恢复即可避开，再次打开不受影响；补问要自己判断是不是以登录项启动，又会与系统恢复的窗口重复 |
| 2026-12-30 | 实现完成，待用户看过后收尾 | 三轮审查与各步验收做完；配套文档已写，术语「主窗口」已收录 |
| 2026-12-31 | 试示例时发现状态栏 App 首次打开到不了最前面，合并前先修 | 用户看过示例说明后选定。提案原本写着启动时会激活，验收只看了事件顺序 |
| 2026-12-31 | 只在用户启动没有 Dock 图标的 App 时强行激活，直到它到过最前面 | 系统只在这一种情况下既不带 App 到前面、又拒绝它自己的请求。用在别处会让 `open -g` 打开的普通 App 抢前台 |
| 2026-12-31 | 判据从「这次显示时还没有 Dock 图标」改成记住「这次启动还没到过最前面」 | 审查指出前者只盖住 delegate 当场给窗口这一条路，App 先加了图标、窗口晚出现、由 AppKit 新建文档时都会漏 |
| 2026-12-31 | 从状态栏图标或它的菜单、全局快捷键打开窗口，仍用协作式激活 | 实测系统都放行：那是用户刚在这个 App 里做的操作 |
| 2026-12-31 | 接受状态栏 App 用 `open -g` 打开时窗口也到最前面 | 启动事件里分不出是不是 `-g`；要显示窗口却让它藏在后面，用户会以为没有打开 |
| 2026-12-31 | 示例的 `swift-tree-sitter` 改为 `from: "0.10.0"` | 上游删掉了 `0.25.0` 标签。0.10.0 是后来发的，包含那个提交 |
| 2026-12-31 | 接入 LyricsX 时发现再次打开后菜单栏还是前一个 App 的，补为步骤 7 | 图标、窗口、最前面的 App 都对，只有菜单栏不对，前面的验收没有看它 |
| 2026-12-31 | 不为「显示窗口但留在后面」另加接口，写进指南 | App 先调 `setActivationPolicy(.regular)` 再显示窗口就够了，控制器见图标已经在，就不再请求激活。接入 LyricsX 时用真的助手程序验证过 |
| 2026-12-31 | 借 Dock 换手，不借前一个 App，也不来回切换自己的类型 | 三种都行。激活前一个 App 会把它的窗口提上来，来回切换类型时前一个 App 会短暂到最前面；Dock 没有窗口 |
| 2026-12-31 | 加 `presentIfNeeded()` | Machina 照指南接入后实测：用打不开的文件启动，警告按掉后一个窗口都没有。总协调按用户委托代定可以做；公开接口与发版等用户点头 |
| 2026-12-31 | 由 App 来说，控制器不自己判断 | AppKit 没有「文件没打开成」的通知。看启动事件再等一会儿，分不清失败与还在读；要可靠就得接管 `NSDocumentController`，违背「不占用子类名额」 |
| 2026-12-31 | 不给 `PresentationReason` 加新的一种 | 加了每个 App 都要多答一次，而答案与 `.launch`、`.reopen` 相同。这是最后一次能不破坏使用方地加，定为不需要 |
| 2026-12-31 | 不放宽 `resumePendingPresentation()` | App 读完设置就会无条件调它，放宽之后以登录项启动也会弹窗口 |
| 2026-12-31 | 补问推迟一轮，只在默认模式里做 | 审查指出警告还开着、等退出答复、连着调几次时都会在不该出现的时候出窗口，推迟一轮一并解决 |
| 2026-12-31 | 后台启动又有状态可恢复时没有窗口，只写进已知限制 | AppKit 不来问，设 `isRestorable = false` 在文档 App 上避不开；补问要分辨系统会不会恢复出窗口，点 Dock 图标就有 |
| 2026-12-31 | `Presentation` 不加查看内容的接口 | App 的测试没法断言自己答了什么，但它是 struct，以后要加不破坏使用方，不必赶在发版前 |
| 2026-12-31 | 「到过最前面」以系统说的为准，不看 App 自己收到的通知 | 用代码去掉 Dock 图标的 App 收到通知时前台已经不是它了，照通知记就不会再强行激活，窗口留在后面（示例程序实测） |
| 2026-12-31 | 三轮审查做完，第三轮的两条一般级都已修 | 一条是 `.custom` 里打开东西一直失败时警告关不完；另一条在步骤 6 里就有：「成为活跃」的通知没有核对就当真。没有再开第四轮 |
| 2026-12-31 | 只忽略「回答期间」来的请求，之前排好的补问照做 | 发版前请没参与过的人单独看第三轮的两条修复，查出它们带来的一条：最后一份文档关闭时答 `.custom` 而没有显示窗口，先前排好的补问被一起清掉，App 一个窗口都没有。`.untitledDocument` 早有同样的问题，一并改 |
| 2027-01-01 | Implemented | 用户批准，随 0.58.0 发布，LyricsX 同一天换上正式版本。使用指南是 [`WindowLifecycle.md`](../WindowLifecycle.md)；没有新术语 |
