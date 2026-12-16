# 已裁决的代码审查发现

代码审查（包括 agent 做完功能后的自审）里判为误报或不修的发现记在这里，每条写明结论、理由和什么时候该重审。
每次审查先对照这份清单：已裁决、理由仍然成立的直接跳过；新证据推翻了理由，就在这里改结论，重新裁决。

| 日期 | 发现 | 结论 | 理由 | 何时重审 |
|------|------|------|------|----------|
| 2026-11-15 | 示例 App 的 `NSApp.activate(ignoringOtherApps: true)`（`AppDelegate.swift`）在部署目标提到 14 之后会多一条废弃警告，而且不再强制把 App 带到前台 | 误报 | SDK 把它标成 `API_TO_BE_DEPRECATED`，任何部署目标下都不警告，示例 App 构建实测 0 条；它在 macOS 14 以上怎么激活，取决于运行的系统，与部署目标无关，提下限前后一样 | SDK 把它改成真正的 `API_DEPRECATED` 时 |
| 2026-11-15 | 下限提到 14 之后，`if #available(macOS 14.0, *)` 的 else 支路成了死代码，还调着要废弃的 `activate(ignoringOtherApps:)`（QuickActionBar、SpotlightPanel、QuickActionBar 的临时窗口） | 不修（这次） | 属于提案 `raise-deployment-target-to-macos-14` 有意不清理的恒真可用性判断：没有行为影响，编译器也不警告。清理是独立的技术债，已记为那份提案的后续项 | 做那次清理时 |
| 2026-11-15 | `MainMenu.md` 与菜单工厂里「macOS 13 之前叫 Preferences…」的退路走不到了 | 不修（这次） | 同上。指南描述的是旧系统上的行为，没有说错，随那次清理一起改 | 同上 |
| 2026-11-15 | PlaybackSlider 为 macOS 12、13 留的计时器帧路径，只剩测试开关 `animationFramesUseTimer` 走得到 | 不修（这次） | 同上。这条路径还被测试拿来替代离屏窗口里不触发的 display link，删不删要在清理时和测试一起定 | 同上 |
| 2026-12-04 | `WindowedRowsController` 的 `deinit` 用 `MainActor.assumeIsolated`（`ViewportScrollCoordinator.tearDown` 同理），最后一个引用在后台线程释放时会 trap | 不修 | 所有回调闭包都是 `[weak self]`，只有 `Task.detached` 在后台构造内层闭包的一瞬间临时持有强引用；要触发，主线程得恰好在那一刻放掉最后一个引用，窗口极窄。体检 [`CodebaseAudit20261204`](Reviews/CodebaseAudits/CodebaseAudit20261204.md) 复核判为 PLAUSIBLE | 出现相关崩溃报告时 |
| 2026-12-04 | `NSImage(builtInImageNamed:)` 对 `NSImage(named:)` 强制解包，枚举里有 `mobileMe`、`bonjour` 这类旧图名 | 不修 | SDK 27.2 的 `NSImage.h` 里，枚举用到的名字（含 `Bonjour`、`FolderBurnable`、`IChatTheaterTemplate`、`MobileMe`）都只标 `API_AVAILABLE`，没有一个被废弃；被废弃的 `DotMac` 不在枚举里 | SDK 把其中任一名字标为废弃或移除时 |
| 2026-11-15 | 对 AppKitPlus 的约束仍是 `from: "0.6.0"`，提下限之后 0.6.0–0.23.0 还解析得到 | 误报 | 提下限不要求收窄版本范围：本库的下限 14 高于这些版本要求的 12，照常能用。swiftlang/swift#94329 只在使用方部署目标低于 13.3 时出现，AppKitPlus 那边实测：部署目标 15.0 的使用方用 0.23.0 全部正常。0.6.0 这个下限的理由见 [`AppKitPlus.md`](AppKitPlus.md#61-why-the-floor-is-0240) 第 6.1 节。**2026-11-26 补注**：就这条发现而言结论不变（部署目标 14 不要求收窄范围），但下限已因另一个原因提到 0.24.0——0.24.0 给 `NSLayerBackedView` 加了外观成员，`LayerBackedView` 在 trait 下要用它们（提案 [`0044`](Evolutions/0044-appkitplus-owns-layer-backed-view-appearance.md)），0.6.0–0.23.0 从此不在范围内 | 要提 AppKitPlus 的版本下限时 |
| 2026-12-14 | 工具栏样式的 `SettingsWindowController` 首次打开时可能停在 `minimumContentHeight`（400）而不是当前页的高度（分支 `feature/settings-toolbar-style` 自审第 1 轮） | 误报 | 新测试 `windowOpensAtTheSelectedPageHeight` 实测窗口内容高度等于该页的理想高度，`NSTabViewController` 在窗口加载时就按子控制器的 `preferredContentSize` 调好了窗口 | 改动窗口加载顺序或 `restoreFrameOrCenter()` 时 |
| 2026-12-14 | 工具栏徽章靠对 `NSView.effectiveAppearance` 做 KVO 来重画，头文件没说这个属性支持 KVO（同上，第 1 轮） | 不再适用 | 新测试 `badgesFollowTheAppearance` 把窗口外观从 aqua 换成 darkAqua 后图标重画；去掉观察时该测试失败，证明它确实依赖并验证了 KVO 回调；**同日补注**：工具栏图标改为单色模板图后，不再有按外观或强调色画成的位图，这条不再适用 | —— |
| 2026-12-14 | 工具栏页面的高度上限取 `NSScreen.main`，不是设置窗口所在的屏幕；AppKit 那套只在 `viewDidLoad` 时算一次（同上，第 1 轮） | 不修 | 只有页面高过主屏可见高度、而窗口又在更矮的副屏上时才会超出屏幕，设置页很少接近整屏高；跟随窗口所在屏幕要在换屏时重建各页的宿主视图，代价与收益不成比例。已记为提案后续项 | 有宿主报告设置窗口超出屏幕时 |
| 2026-12-14 | 工具栏样式恢复左上角后不约束屏幕，当前页较高时窗口底边可能伸出屏幕（分支 `feature/settings-toolbar-style` 自审第 2 轮） | 误报 | 新测试 `toolbarStyleRestoredWindowStaysOnScreen` 把一个 60 pt 高的帧存在可见区域底部，再用高得多的页面打开：窗口左边不变，底边仍在可见区域内 | 改动 `restoreFrameOrCenter()` 时 |
| 2026-12-14 | AppKit 那套里 navigator 指向一个没有 tab 的页时，窗口停在旧页（同上，第 2 轮） | 不修 | 窗口控制器的页面在构造时就定了，导航到不存在的页是宿主的错误；侧栏样式此时显示第一页，同样不改 navigator，两种样式都只是兜底显示。用户点别的 tab 即恢复 | 宿主需要在窗口开着时增删页面时 |
| 2026-12-14 | 不带 tint 的 `.symbol` / `.text` 徽章按强调色画成位图，用户改系统强调色后工具栏徽章不跟着变（同上，第 2 轮） | 不再适用 | 只在设置窗口开着时改强调色才看得到，下次外观变化或重开窗口就恢复；两套实现都要加一条按通知重画的路径，收益很小。已记为提案后续项；**同日补注**：工具栏图标改为单色模板图后，不再有按外观或强调色画成的位图，这条不再适用 | —— |
| 2026-12-14 | `pageWidth = contentWidth - sidebarWidth` 没有下限，`sidebarWidth` 大于 `contentWidth` 时工具栏页面宽度为负（同上，第 2 轮） | 不修 | 这样的配置在侧栏样式下同样是坏的（侧栏比整个窗口还宽）；按文档两者本来就是窗口宽与侧栏宽，不另加校验 | 有宿主需要独立设置工具栏页宽时 |
| 2026-12-14 | `badgesFollowTheAppearance` 只看 `NSTabViewItem.image`，没看工具栏上已建好的 `NSToolbarItem.image`，AppKit 未必把新图片转给工具栏项（分支 `feature/settings-toolbar-style` 自审第 3 轮） | 不再适用 | 测试改为断言 `window.toolbar.items.first.image` 换外观后改变，并与 tab 的图片一致，通过：`NSTabViewController` 会把 tab 的图片转给工具栏项；**同日补注**：工具栏图标改为单色模板图后，不再有按外观或强调色画成的位图，这条不再适用 | —— |
| 2026-12-16 | `@SettingsModel` 只看类自己的访问修饰符：写在 `public extension Outer { … }` 里、因此隐式 `public` 的嵌套类，生成的成员不带 `public`，会报「must be declared public」（分支 `feature/settings-model-macro` 自审第 1 轮） | 不修 | 设置模型都是顶层类，没有一个下游这样写；真遇到时编译器的报错直接指向生成的成员，给类本身写上 `public` 即可 | 有宿主把设置模型嵌在 `public extension` 里时 |
| 2026-12-16 | `UIFoundationSettings` 对宏 target 与 `OSToolbox` 的依赖没有按 `Settings` trait 加条件，依赖了这个 product 却没开 trait 的宿主也要编 swift-syntax（同上，第 1 轮） | 不修 | 这个 product 不开 trait 时整个模块是空的，没有宿主会这样依赖它；现有的 `UIFoundationSettingsUI` 对 `UIFoundationAppKit` 的依赖同样不按 trait 加条件 | 有宿主需要只依赖 product、不开 trait 时 |
