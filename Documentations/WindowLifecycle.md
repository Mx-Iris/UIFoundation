# WindowLifecycleController —— 没有窗口时该显示什么

`UIFoundationAppKit` 里的一个控制器，管三个时机：用户再次打开正在运行的 App、App 启动、最后一份文档关闭。已经有
[主窗口](Glossary.md#主窗口primary-window)就带回来，没有就问 delegate 显示什么。

状态栏 App 尤其需要它：关掉设置窗口后没有 Dock 图标，状态栏图标再被用户隐藏，剩下的路只有「再打开一次 App」，
而 AppKit 默认什么都不做。

决策记录见[提案](Evolutions/draft-window-lifecycle-controller.md)。

## 用法

App 自己持有控制器，并把 `NSApplicationDelegate` 的两个方法转给它：

```swift
private let windowLifecycleController = WindowLifecycleController()

func applicationWillFinishLaunching(_ notification: Notification) {
    windowLifecycleController.delegate = self
}

func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    windowLifecycleController.handleReopen()
}

func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
    windowLifecycleController.shouldOpenUntitledDocument()
}
```

### 状态栏 App

`Info.plist` 里设 `LSUIElement`，启动时打开 Dock 图标的跟随，delegate 总是回答设置窗口：

```swift
func applicationWillFinishLaunching(_ notification: Notification) {
    windowLifecycleController.delegate = self
    windowLifecycleController.automaticallyUpdatesActivationPolicy = true
}

func windowLifecycleController(
    _ controller: WindowLifecycleController,
    presentationFor reason: WindowLifecycleController.PresentationReason
) -> WindowLifecycleController.Presentation {
    .window(settingsWindowController)
}
```

窗口由别的机制打开时（SwiftUI 的 `openSettings()`、路由），用 `.custom { … }`。

### 有欢迎窗口的文档 App

```swift
func windowLifecycleController(
    _ controller: WindowLifecycleController,
    presentationFor reason: WindowLifecycleController.PresentationReason
) -> WindowLifecycleController.Presentation {
    switch reason {
    case .launch, .reopen:
        guard settings.isLoaded else { return .later }
        return settings.showsWelcomeWindow ? .welcomeWindow(welcomePanelController) : .untitledDocument
    case .lastDocumentClosed:
        return .nothing
    }
}
```

回答了 `.later` 的，准备好之后调 `resumePendingPresentation()`，控制器会再问一次；那时已经有主窗口开着就不问。
App 正被隐藏时等到取消隐藏再问。

### 要打开的文件没打开成

用户拿一个打不开的文件启动 App 时，AppKit 只管打开文件，不会来问要不要新建；打开失败、用户按掉警告之后，也没有人再来问，
App 就一个窗口都没有。这时调 `presentIfNeeded()`：有主窗口开着就什么都不做，没有就照样先找已有的，再问 delegate。

文档 App 在自己的文档控制器里调，AppKit 报告的打开失败都经过这里：

```swift
final class DocumentController: NSDocumentController {
    var didPresentError: @MainActor () -> Void = {}

    override func presentError(_ error: any Error) -> Bool {
        let hasRecovered = super.presentError(error)
        didPresentError()
        return hasRecovered
    }
}

func applicationWillFinishLaunching(_ notification: Notification) {
    windowLifecycleController.delegate = self
    // 最先建的那个文档控制器就是 `NSDocumentController.shared`。建晚了，上面的覆写不会被调用。
    let documentController = DocumentController()
    documentController.didPresentError = { [windowLifecycleController] in windowLifecycleController.presentIfNeeded() }
}
```

App 有好几处能打开文件的，放在文档控制器这一处最省事。

自己打开文件或 URL 的 App，等这一批全部有了结果再调一次：

```swift
func application(_ application: NSApplication, open urls: [URL]) {
    Task {
        await workspaceController.open(urls)
        windowLifecycleController.presentIfNeeded()
    }
}
```

- **原因是 `.launch` 或 `.reopen`**：用户启动 App 之后还没有下文的，是 `.launch`；其余是 `.reopen`。所以关掉了「启动时显示
  欢迎窗口」的 App，被打不开的文件启动后照样没有窗口，和平常启动一样。
- **它不会当场显示**：过一轮运行循环再看。警告还开着就等它关掉，App 正被隐藏就等到取消隐藏，连着调几次只问一次。
- **还有文件在读时先别调**：它的窗口还没出来，欢迎窗口会闪一下。
- **不要每次启动都调**：以登录项启动时也会弹出窗口来。
- **`.custom { … }` 里异步打开的东西失败时不要调**：又会问一次、又打开一次、又失败，警告没完没了。照上面的示例写在
  `presentError(_:)` 里的，这种文档要绕开：打开它之前记下来，报它的错时不调。当场就失败的不用管，控制器认得出来。

## 要注意

- **控制器和 App 一起创建，不要写成 `lazy`**。它从创建起才跟踪窗口；用户双击文件启动时，AppKit 不问要不要新建，
  `lazy` 的控制器这时还不存在，之后关掉这份文档就不会问 `.lastDocumentClosed`。
- **用户启动 App、AppKit 来问之后，第一个主窗口会到最前面**，没有 Dock 图标的状态栏 App 也一样，晚一点才显示的
  窗口也算。这类 App 即使是用 `open -g` 在后台打开的，窗口也会到最前面：系统不告诉它是怎么被打开的。普通 App 会照
  `-g` 留在后面。
- **AppKit 不来问的启动不归控制器管**：双击文件启动（文件没打开成的见上一节），或者 App 在
  `applicationWillFinishLaunching(_:)` 里已经显示了窗口。状态栏 App 这时要窗口到最前面，得自己调
  `activate(ignoringOtherApps: true)`；更省事的是等 AppKit 来问时再显示。
- **启动时没有东西可显示，或者不想抢前台，就回答 `.nothing`**，之后自己显示的窗口由系统决定到不到最前面。回答了
  `.custom` 却一直没有显示主窗口，或者回答了 `.later` 却没有再问，App 会一直记着还没到过最前面，很久以后显示的那个
  窗口也会抢到前面。
- **要让窗口留在后面，先调 `NSApp.setActivationPolicy(.regular)`，再显示它**。只回答 `.nothing` 还不够：控制器给已经上屏的
  窗口加 Dock 图标时会请求一次激活，鼠标指针正好在这个窗口上，系统就会放行。图标已经在了，就不再请求。
- **以登录项启动时不会问 `.launch`**，窗口不会弹出来：AppKit 这时不请求新建文档。不需要自己判断是不是登录时启动。
- **状态栏 App 的窗口要设 `isRestorable = false`**，否则启动时偶尔不问 `.launch`、窗口不出现：上次开着窗口被强行结束，
  AppKit 这次就有状态要恢复，App 又不在前台，它便不再请求新建。再次打开不受影响。
- **接收拖放的欢迎窗口，接到文件时先 `NSApp.activate()` 再打开。** 从访达拖过来，App 不会因此到最前面，打开的文档窗口
  成不了 main，欢迎窗口就不会让开。
- **最后一份文档关闭时别的 App 在最前面，窗口就在后面出现**，不抢前台：用户可能正在那个 App 里做事。
- **SwiftUI 生命周期的 App 启动时不会问**：SwiftUI 自己回答 `applicationShouldOpenUntitledFile(_:)`，不转给
  `@NSApplicationDelegateAdaptor` 的对象。启动时显不显示窗口用 `defaultLaunchBehavior(_:)`。`handleReopen()` 照常可用；
  `presentIfNeeded()` 不靠 AppKit 来问，应该也能用，没有在真的 App 上试过。
- **关掉最后一个窗口就退出的 App，`.lastDocumentClosed` 要回答 `.nothing`**，否则退出前会闪出一个窗口。
- **有模态窗口时，再次打开不会问任何人**：AppKit 在问 App 之前就返回了。
- **不要与 AppKitPlus 的 `NSDocumentController.launchOptions` 同时用**：它接管新建无标题文档的请求，
  回答 `.untitledDocument` 时出来的会是它的欢迎窗口。
- **启动与再次打开时，`.custom` 里没显示出主窗口，Dock 图标会留着**，直到下一次有窗口变化。没有东西可显示时回答
  `.nothing`。最后一份文档关闭时不会：再过一轮还没有主窗口，图标就去掉。

## 已知的限制

- **用 `open -g` 在后台启动的文档 App 可能没有窗口。** AppKit 认为上次有状态要恢复，就不来问，哪怕最后什么都没恢复出来，
  比如那份文件已经删了。把自己的窗口设成 `isRestorable = false` 在这里没有用。点一下 Dock 图标就会问 `.reopen`。
- **被 URL 启动、处理成功但没有窗口的 App，启动会一直算「还没有下文」。** 控制器不知道 URL 处理成功了。几小时后另一个 URL
  没有结果，App 调 `presentIfNeeded()`，原因还是 `.launch`；状态栏 App 又从来没到过最前面的，会强行到前面。
- **以登录项启动只用模拟的启动事件测过**，没有真的注销再登录。

## 实现要点（不要去掉）

- **`handleReopen()` 自己激活 App。** 回调返回 `false` 之后 AppKit 什么都不做，包括不激活。
- **状态栏 App 启动时用 `activate(ignoringOtherApps: true)`，其余时候用 `activate()`。** 系统会把刚启动的普通 App
  带到最前面，对没有 Dock 图标的 App 不带。这时它自己调 `activate()`，窗口服务（WindowServer）会拒绝：前台的 App
  没有让出，用户也没有刚在这个 App 里做什么。晚一点再调、等 Dock 图标出现了再调都一样，所以不是时机问题。
  其余时候不强行激活，`open -g` 打开的普通 App 才能留在后面。
- **窗口出现时再请求一次。** 没有窗口时的请求只是被记下来，窗口上屏时由 AppKit 重发；这之间用户敲过键盘或点过鼠标，
  重发的就会被拒。
- **Dock 图标出现时 App 已经在最前面，菜单栏要另外接管。** 系统只在最前面的 App 换人时决定菜单栏归谁，并且跳过没有
  Dock 图标的 App。状态栏 App 被再次打开时先到最前面、后有图标，菜单栏就留在前一个 App 那里；再激活自己没有用，它本来
  就在最前面。所以窗口上屏后核对一次，菜单栏不归自己就先激活 Dock、紧接着激活自己。借 Dock 是因为它没有窗口会跟着
  出来。每次出现图标最多做一次，App 不在最前面、或者菜单栏已经归自己时不做。
- **不看 `hasVisibleWindows`。** 它把设置窗口也算进去；文档都关了、设置窗口还开着时，按它判断就什么都不会发生。
- **记下要显示的窗口，再显示它。** 窗口显示时同步成为主窗口（main），晚一步，欢迎窗口会把自己当成别的窗口关掉。
- **欢迎窗口等文档窗口成为 main 才关**，不在文档刚加入时关：那时文档窗口还没上屏，关掉唯一的窗口会让设了
  「关掉最后一个窗口就退出」的 App 直接退出。
- **关窗后的判断都推迟一轮。** `willClose` 发出时窗口仍然可见，文档与窗口的关联解没解开也不一定。
- **推迟的那一轮只在默认运行循环模式里执行。** App 可以在 `applicationShouldTerminate(_:)` 里关掉文档、回答
  `.terminateLater`，AppKit 随后在模态面板模式里等答复。换成 `DispatchQueue.main.async`，退出途中就会弹出欢迎窗口。
- **`shouldOpenUntitledDocument()` 也先找已有的主窗口。** AppKit 找不到窗口才来问，可它不把 `NSPanel` 和
  移出屏幕的窗口算在内。这时 App 已经取消隐藏，所以判断时不再看 `isHidden`。
- **`presentIfNeeded()` 也推迟到默认模式里做**，理由相同：警告开着时运行循环在模态面板模式里，退出途中也是。
- **以登录项启动的 App 不算「用户启动」**：启动完成时看一眼启动事件。不看的话，几小时后第一次调 `presentIfNeeded()` 会
  报 `.launch`，状态栏 App 还会强行抢到前面。
- **delegate 的回答自己失败时，不接受由此引起的补问。** 新建文档或 `.custom` 里打开东西失败，警告也经过 App 的文档控制器，
  它会照样调 `presentIfNeeded()`；再问一次又是同样的动作，又失败，用户就再也关不完警告。启动时由 AppKit 代为新建的例外：
  失败后会再问一次 `.reopen`，警告最多出现两次。
- **「成为活跃」的通知要核对。** 启动途中用代码去掉 Dock 图标的 App，系统把它带到前面又收回，它晚一步才收到通知，那时前台
  已经是别人。照通知当真，窗口就会留在后面。
- **最后一份文档关闭的答复不抵消补问。** App 关掉一份文档去开另一份、另一份打不开时，两件事排在同一轮，关闭那次常答「不显示」。
  所以答完 `.lastDocumentClosed` 又没有出现主窗口时，可能紧接着再问一次 `.reopen`。
- **去掉 Dock 图标之前重新清点**，免得登录窗口换成设置窗口时图标消失又出现。App 被隐藏期间不清点：
  所有窗口这时都不可见，分不清是隐藏还是关闭；取消隐藏后补做一次。
- **启动与再次打开共用一个回调**：隐藏着又没有窗口的 App 被再次打开时，AppKit 也会问要不要新建。靠当前的
  Apple event 分清是哪一种。

## 亲眼看效果

示例程序可以扮成另外两种 App。它把发生的事按顺序记在自己的偏好设置里。换一种之前要先退出它：
`open` 不会把参数传给已经在运行的 App。

```bash
open <示例程序> --args -windowLifecycle menuBar -hidesStatusItem YES -closeWindowAfter 2
open <示例程序>      # 2 秒之后再打开一次，窗口回来
killall UIFoundationExample-macOS
open <示例程序> --args -windowLifecycle document -openDocumentAfter 2 -closeDocumentAfter 4
defaults read com.JH.UIFoundationExample-macOS WindowLifecycleEvents
killall UIFoundationExample-macOS
open -a <示例程序> <任意一个文本文件> --args -windowLifecycle document -dismissAlertAfter 1
defaults read com.JH.UIFoundationExample-macOS WindowLifecycleEvents      # error dismissed，接着 asked: launch
```
