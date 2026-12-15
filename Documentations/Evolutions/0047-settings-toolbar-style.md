# 0047 - SettingsUI 工具栏标签样式：经典 macOS 设置窗口

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-14
- **最后更新**: 2026-12-15
- **所属愿景**: 无
- **关联提案**: [0002](0002-reusable-settings-window.md)（可复用设置窗口）、[0003](0003-settings-navigation-history.md)（`SettingsNavigator`）、[0007](0007-settings-scene.md)（`SettingsScene`）、[0008](0008-top-level-settings-configuration.md)（`SettingsConfiguration`）
- **实现分支 / PR**: `feature/settings-toolbar-style`
- **配套文档**: 使用指南 [`SettingsWindow.md`](../SettingsWindow.md) 的「Toolbar style」一节
- **网页版**: 同目录同名的 `.html`

## 摘要

设置窗口加第二种样式：经典 macOS 设置窗口——页面是窗口工具栏里的一排标签，点一个换一页，窗口高度跟着这一页的内容伸缩，像 Safari、Mail 那样。现有的侧栏样式保留，仍是默认。宿主只改 `SettingsConfiguration` 的 `style` 一个属性就能切换，`SettingsWindowController`、`SettingsScene`、`SettingsRootView` 三个入口都认它；页面代码不用改。

## 动机

- **现状只有侧栏一种呈现。** `SettingsRootView.body` 固定是 `NavigationSplitView`（`Sources/UIFoundationSettingsUI/SettingsRootView.swift:73`），窗口宽度锁在 `contentWidth`、只能纵向拉伸（`SettingsWindowController.swift:64-76`、`:91-92`）。
- **页数少的 App 用侧栏显得空。** 三到六页的设置，185 pt 的侧栏只占上面几行。Safari、Mail、Finder 和多数第三方 Mac App 的设置窗口仍是工具栏标签样式。
- **宿主想要这种外观只能从头写。** 那样就用不上 `SettingsNavigator`（打开到指定页、记历史）、`SettingsPage` 与 `@SettingsPageBuilder`，也没有设置窗口自带的位置记忆。
- **接入方都经同一个入口。** 下游 LookInside、XCOrganizer、ReverseEngineeringToolbox 都经 `SettingsWindowController` 加 `SettingsConfiguration` 接入（本地检出中检索 `SettingsConfiguration(` 得到）。换外观若要改页面或改接入代码，就不是「改一个属性」。

用户要求在保留侧栏实现的前提下加入这种样式，并且只改一个属性就能切换。

## 前期调研

### 现状代码

- `SettingsConfiguration`（`SettingsConfiguration.swift:11`）有六个属性：`title`、`contentWidth`（715）、`minimumContentHeight`（400）、`sidebarWidth`（185）、`sidebarIconSize`（20）、`showsNavigationControls`。三个入口在构造时把它存成 `let`。
- `SettingsWindowController.windowDidLoad`（`SettingsWindowController.swift:79`）把 `NSHostingController(rootView: SettingsRootView …)` 设为 `contentViewController`，外面包两层 `.frame(minWidth:maxWidth:)` 和 `.frame(minHeight:)`。styleMask 含 `.resizable`、`.fullSizeContentView`。`restoreFrameOrCenter()`（`:110`）以 `String(describing: Self.self)` 为名保存与恢复整个 frame。
- `SettingsScene.body`（`SettingsScene.swift:54`）写的是 `SwiftUI.Settings { SettingsRootView … .settingsSceneWindowChrome() }.windowToolbarStyle(.unified)`。`settingsSceneWindowChrome()`（`SettingsWindowSupport.swift:33`）在窗口挂上后强制 `toolbarStyle = .unified`：原生 `Settings` scene 会把它改成 `.preference`。
- 侧栏的选中项由 `SettingsNavigator.currentPageID` 派生（`SettingsNavigator.swift:97`）。`List` 写回的 `nil` 会被忽略。
- 页面都是 `SettingsForm`，即 `Form` 加 `.formStyle(.grouped)`。在侧栏样式下，页面宽约 530 pt（715 − 185），高度随窗口，内容超出时在页内滚动。

### SwiftUI 怎么选 `TabView` 样式

出处：macOS 27.2 SwiftUI 的导出接口 `/Volumes/DyldSharedCaches/macOS/27.2/SwiftUI/Readable/SwiftUI.swiftinterface`，看的是 `DefaultTabViewStyle` 解析出的 body 类型。

- 处在 `SettingsStyleContext`（`Settings` scene）时，选私有的 `SettingsTabViewStyle`。它把各个 `tabItem` 放进一个 `ToolbarItemGroup`，变成工具栏项，并用 `TitleModifier` 把当前标签写成窗口标题。这就是经典设置窗口。
- 处在 `WindowRootContext`，且工具栏控制导航时（macOS 15 起），选 `WindowToolbarTabViewStyle`：工具栏里放一个 tabs 样式的 `Picker`。
- 其余情况选 `SystemTabViewStyle`，也就是 `NSTabView`。
- 这些样式都不公开，`SettingsTabViewStyle` 只能由 `Settings` scene 选出。

### AppKit 的先例

`NSTabViewController.TabStyle.toolbar`（`AppKit.framework/Headers/NSTabViewController.h`）会把每个 tab 做成窗口工具栏里的可选项，并成为工具栏的 delegate。工具栏项的 identifier、label、image、toolTip 都取自对应的 `NSTabViewItem`。`canPropagateSelectedChildViewControllerTitle` 默认 `YES`，窗口标题跟随当前子控制器。

### 验证过什么

实验环境是 macOS 27.2.1（26B131）。代码在 `/tmp/spikes/settings-toolbar/`，没有用到项目代码，所以没有建分支。每条证据的命令都是 `SettingsToolbarSpike <参数>`。

- **小实验：分组 `Form` 能否报出内容高度**
  - 做法：用 `NSHostingController` 托管 2 行和 10 行的分组 `Form`，宽 530，`sizingOptions = .preferredContentSize`。
  - 结论：不加任何修饰就能。`preferredContentSize` 与 `fittingSize` 就是内容高度。`sizeThatFits` 收到无限高的提议时会照单返回，因为 `Form` 本身是弹性的。
  - 证据：`form-height` → `rows=2 variant=plain … preferred=(530.0, 231.0)`，`rows=10 variant=plain … preferred=(530.0, 527.0)`。
- **小实验：`NSTabViewController(.toolbar)` 会不会按页调整窗口**
  - 做法：子控制器换两种，一种是固定尺寸的纯 AppKit 视图，一种是 `sizingOptions = .preferredContentSize` 的 `NSHostingController`。
  - 结论：纯 AppKit 视图时窗口不动。`NSHostingController` 时，窗口按子控制器的 `preferredContentSize` 调整，顶边不动，标题随页变化——这一点是因为实验用 `NSWindow(contentViewController:)` 建窗口，它会把窗口标题绑到控制器标题上；窗口控制器后设 `contentViewController` 时没有这层绑定（实现时实测标题停在 "Settings"）。`toolbarStyle` 停在 `.automatic`。`NSTabViewItem.identifier` 不设时，工具栏 identifier 是一串指针。
  - 证据：`tabvc appkit` → 三步的高度都是 `280.0`。`tabvc plain` → `initial … 530.0, 311.0) title=Short`、`select1 frame=(200.0, 293.0, 530.0, 607.0) title=Tall`、`select2 … 530.0, 380.0) title=Stack`，每一步的 `minY + height` 都是 900。
- **小实验：自建窗口里 SwiftUI `TabView` 是什么样**
  - 做法：`NSHostingController(rootView: TabView { … })` 设为窗口的 `contentViewController`。
  - 结论：得到的是 `NSTabView`，窗口没有工具栏。所以 `SettingsWindowController` 不能靠 `TabView` 得到经典样式。
  - 证据：`hosting-tabview` → `toolbar=nil … "AppKitPlatformViewHost<…AppKitTabView…>", "NSTabView", "NSTabViewButtons"`。
- **小实验：原生 `Settings` scene 里的 `TabView`**
  - 结论一：`toolbarStyle` 是 `.preference`（raw 值 2），窗口不可缩放，有 `.fullSizeContentView`，标题随页变化。
  - 结论二：页面是普通分组 `Form` 时，窗口不跟着页面变高，两页都是 450。页面加 `.fixedSize(horizontal: false, vertical: true)` 后，窗口才按页伸缩。
  - 证据：`settings-scene plain` → `initial … 530.0, 450.0)`、`tall … 530.0, 450.0)`。`settings-scene fixedOnly` → `initial … 311.0)`、`tall … 642.0)`、`stack … 380.0)`。
- **小实验：带上限的理想高度布局**
  - 做法：自定义 `Layout`，对任何尺寸提议都返回 `min(理想高度, 上限)`。
  - 结论：两套实现都按页伸缩。超过上限时停在上限：上限 400 时，Tall 页的窗口高 480，即 400 加 80 的标题栏和工具栏。
  - 证据：`settings-scene layout 400` → `tall … 530.0, 480.0)`。`tabvc layout 400` → `select1 … 530.0, 480.0)`。`tabvc layout 600` → `select1 … 530.0, 607.0)`。
- **小实验：页内 `NavigationStack` 跳到子页面之后**
  - AppKit 一侧：子 `NSHostingController` 不是窗口的 `contentViewController`。工具栏里没有返回项，整个窗口的辅助功能树里也找不到 Back 按钮。
  - SwiftUI 一侧：`Settings` scene 里出现了 `com.apple.SwiftUI.navigationStack.back` 工具栏项，但**工具栏的选中高亮错到下一个标签**：标题仍是 Stack，`selectedItemIdentifier` 却变成了 Tall 的。
  - 证据：`tabvc plain` → `step=pushed … items=["…[Short]", "…[Tall]", "…[Stack]"] buttons=["Short", "Tall", "Stack", "?", "?", "?"]`。`settings-scene plain` → `step=pushed … title=Stack … selected=<Tall 的 identifier> items=["com.apple.SwiftUI.navigationStack.back[]", …]`，`buttons=["Back", …]`。
- **还没查明原因的偏差**
  - 同一页在 `Settings` scene 里第二次显示时，比第一次高 7 pt（311 变成 318）。
  - 10 行的页面在 scene 里内容高 562，在 AppKit 那套实现里是 527。
  - 留到示例 App 里目测。
- **只在 macOS 27.2 上测过。** macOS 14、15 上 `Form` 的理想高度和 `NSTabViewController` 的调整行为都是推测，见后续项。

## 提议方案

**一个开关。** 新增 `SettingsConfiguration.style`，类型为 `SettingsConfiguration.Style`，取 `.sidebar`（默认，即现状）或 `.toolbar`。三个入口在构造时读一次，之后不变。

**页面在工具栏样式下的尺寸规则。** 两套实现共用一个内部包装视图 `SettingsToolbarPage`：

- 宽度是 `contentWidth − sidebarWidth`，默认 530，也就是侧栏样式下详情栏的宽度。页面在两种样式下宽度相同，不用改。
- 高度是页面的理想高度，上限为屏幕可见高度减去标题栏与工具栏的余量。由内部 `Layout` `SettingsToolbarPageHeightLayout` 实现：它对任何尺寸提议都报同一个高度，于是窗口的最小、最大、理想高度都是它。超过上限时，页面在窗口里滚动，`Form` 本来就能滚。
- `minimumContentHeight` 不参与，窗口不能手动缩放。
- 页面环境里的 `settingsStyle` 为 `.toolbar`；其余情况为默认值 `.sidebar`。页面可以读它来决定不同样式下的做法。

**两套实现。**

- **`SettingsWindowController`（自建窗口）：** `contentViewController` 换成内部类 `SettingsTabViewController : NSTabViewController`，`tabStyle = .toolbar`。
  - 每页一个 `NSHostingController`，`sizingOptions = .preferredContentSize`，`title` 为页面标题。
  - `NSTabViewItem` 的 `identifier` 设为 `page.id`，`label` 为页面标题，`image` 用工具栏图标。
  - 窗口 styleMask 去掉 `.resizable` 与 `.fullSizeContentView`，`toolbarStyle = .preference`。
  - 窗口随页调整高度由 `NSTabViewController` 完成，实验已证实。窗口标题由 `SettingsTabViewController` 在选中页变化时写给窗口：窗口控制器后设 `contentViewController`，不会像 `NSWindow(contentViewController:)` 那样绑定标题。
  - tab 在 `viewDidLoad` 里建，而不是在初始化时：初始化时加进去的 tab，会在视图加载时再被自动选中一次第 0 项，绕过下面说的抑制。
- **`SettingsScene` 与 `SettingsRootView`：** `SettingsRootView.body` 按样式分支。工具栏样式下是 `SettingsToolbarTabView`，即 `TabView(selection:)`，每页写 `.tabItem { Label(标题, 图标) }` 和 `.tag(page.id)`。
  - 在 `Settings` scene 里，SwiftUI 会自己选出经典样式。
  - scene 的 chrome 配置器按样式强制设定工具栏风格：工具栏样式用 `.preference`，侧栏样式用 `.unified`，不依赖 SwiftUI 在各系统版本上的默认值。
  - 侧栏专用的外层宽高约束只在侧栏样式下套上。
- **嵌入别处的 `SettingsRootView`** 用工具栏样式时，`TabView` 落到系统的 `NSTabView` 顶部标签，库不另做处理。

**导航。** `SettingsNavigator` 仍是当前页的唯一来源。

- AppKit 那套：`tabView(_:didSelect:)` 调用 `navigator.navigate(to:)`。另外用 Observation 跟踪 `navigator.currentPageID`，变了就设 `selectedTabViewItemIndex`；值相同时两边都什么也不做，所以不会来回触发。
  - 建立 tab 时，`NSTabViewController` 会自动选中第 0 项并回调 `didSelect`。这段同步过程中不写 navigator，否则从别的页打开窗口时会多记一次第一页的访问。
  - 这是同步回调里的一段临时抑制，不是 `SettingsNavigator` 文档里否掉的那种「选中项加标志位」写法：后者的问题出在 SwiftUI 写回的时机不确定，这里没有这个不确定。
- SwiftUI 那套：`TabView` 的 selection 绑到 `navigator.currentPageID`，和侧栏 `List` 的写法一样。
- 页面列表变化时修剪历史（`pruneHistory`）的逻辑，两种样式一样。
- 工具栏样式没有后退/前进按钮，也没有 ⌘[ ⌘] 快捷键，`showsNavigationControls` 不起作用。宿主照常可以调用 `navigate(to:)`、`goBack()`。

**窗口标题** 是当前页的标题：SwiftUI 那套由 `Settings` scene 自己完成，AppKit 那套由 `SettingsTabViewController` 设置。`configuration.title` 只在窗口加载前、或没有页面时显示。

**工具栏图标只用单色字形。** 工具栏项只接受图片，由内部的 `SettingsToolbarIcon` 把 `SettingsPage.Icon` 转成模板图（template image）：系统用工具栏的颜色画它，选中时画成强调色，随深浅外观自动变化，页面自己的颜色一概不进工具栏。

- `.symbol`、`.plainSymbol` 用裸的 SF Symbol，底色徽章和 tint 都去掉。
- `.text` 把文字画成字形。
- `.image` 取图片的剪影（不透明像素）。给工具栏样式用的图片应当是透明底上的字形。
- 名字不是系统符号时，和侧栏一样退回同名资源图，同样画成模板图；都没有时是空图。
- `.text`、`.image` 和资源图画在 32 pt 的画布上，字形占居中的 21 pt。实测 `.preference` 工具栏给任何位图 32×32 的框，并把 16～32 pt 的位图都拉伸填满；系统符号的框是 24×24，字形约 21 pt。这样画出来和符号一样大。
- `sidebarIconSize` 不起作用。

**窗口位置记忆。**

- 侧栏样式的保存名不变，仍是 `String(describing: Self.self)`，现有用户存下的位置继续有效。
- 工具栏样式用 `<类型名>.toolbar` 作保存名。恢复时只取保存下来的左上角，高度由当前页决定。
- 没有可恢复的位置时居中。

**页面状态。** 工具栏样式下，切走的页面会保留视图：`NSTabViewController` 留着子控制器，`TabView` 留着各个标签。侧栏样式切页会重建详情区。这是两种容器本身的行为，这次不统一。

### 非目标

- **运行中切换样式。** 配置在构造时确定，换样式要重建控制器或 scene。动态切换要拆装窗口工具栏和 styleMask，代价大，也没有需求。
- **工具栏样式下的页内跳转（`NavigationStack`）。** 实测 AppKit 那套没有返回按钮，SwiftUI 那套的选中高亮会错位。这次只在文档里写明，页面可以读 `settingsStyle`，改用 sheet。
- **工具栏样式下的后退/前进按钮。** 经典设置窗口没有这对按钮。
- **页面往工具栏里加自己的项。** 工具栏样式下，工具栏归标签使用。
- **新增宽度、图标尺寸之类的配置项。** 先用推导值和内部常量，有真实需求再加。
- **分段控件之类的其他样式。** 没有需求。
- **iOS、Mac Catalyst、visionOS。** 那里没有设置窗口，`SettingsConfiguration` 只在 macOS 上存在。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Sources/UIFoundationSettingsUI/SettingsConfiguration.swift` · `SettingsConfiguration` | 修改 | 加 `style` 属性与 `init` 参数、嵌套 `Style`、内部 `pageWidth` | 唯一的切换开关；两种样式共用的页宽 | 1 |
| `Sources/UIFoundationSettingsUI/SettingsStyleEnvironment.swift` · `EnvironmentValues.settingsStyle` | 新增 | `@Entry` 环境值，默认 `.sidebar` | 页面按样式分支的入口 | 1 |
| `Sources/UIFoundationSettingsUI/SettingsToolbarPage.swift` · `SettingsToolbarPageHeightLayout`、`SettingsToolbarPage` | 新增 | 带上限的理想高度布局；包装页面：宽度、布局、环境值、高度上限 | 两套实现共用的页面尺寸规则 | 2 |
| `Sources/UIFoundationSettingsUI/SettingsToolbarIcon.swift` · `SettingsToolbarIcon` | 新增 | `SettingsPage.Icon` 转单色模板图：裸符号、文字字形、图片剪影 | 工具栏项只接受图片，且只用单色字形 | 3 |
| `Sources/UIFoundationSettingsUI/SettingsTabViewController.swift` · `SettingsTabViewController` | 新增 | `NSTabViewController` 子类：在 `viewDidLoad` 里建 tab、与 navigator 双向同步、设置窗口标题、关掉工具栏自定义 | AppKit 那套实现的主体 | 4 |
| `Sources/UIFoundationSettingsUI/SettingsWindowController.swift` · `SettingsWindowController` | 修改 | `init` 按样式选 styleMask；`windowDidLoad` 按样式分支；`restoreFrameOrCenter()` 按样式取保存名，工具栏样式只恢复左上角 | AppKit 那套实现的入口 | 4、5 |
| `Sources/UIFoundationSettingsUI/SettingsRootView.swift` · `SettingsRootView`，新增私有 `SettingsToolbarTabView` | 修改 | body 按样式分支；工具栏分支是 `TabView`，图标为模板图 | SwiftUI 那套实现（scene 与嵌入） | 6 |
| `Sources/UIFoundationSettingsUI/SettingsScene.swift` · `SettingsScene` | 修改 | 外层宽高约束与 chrome 按样式套用 | 工具栏样式不能套侧栏的宽度与 `.unified` | 6 |
| `Sources/UIFoundationSettingsUI/SettingsWindowSupport.swift` · `settingsSceneWindowChrome()`、`SettingsSceneChromeConfigurator`，新增内部 `settingsContentFrame(_:)` | 修改 | 配置器接收目标工具栏风格；侧栏宽高约束收成一个按样式生效的修饰符，窗口控制器与 scene 共用 | 两种样式各自强制；去掉两处重复 | 4、6 |
| `Tests/UIFoundationTests/Settings/SettingsConfigurationTests.swift` | 修改 | 样式默认值、页宽推导、环境值默认值 | 步骤 1 的行为 | 1 |
| `Tests/UIFoundationTests/Settings/SettingsToolbarPageTests.swift` | 新增 | 高度、上限、宽度、环境值 | 步骤 2 的行为 | 2 |
| `Tests/UIFoundationTests/Settings/SettingsToolbarIconTests.swift` | 新增 | 各种图标的图片属性 | 步骤 3 的行为 | 3 |
| `Tests/UIFoundationTests/Settings/SettingsToolbarWindowTests.swift` | 新增 | AppKit 那套：工具栏项、同步、标题、高度 | 步骤 4 的行为 | 4 |
| `Tests/UIFoundationTests/Settings/SettingsWindowFrameRestorationTests.swift` | 修改 | 工具栏样式的保存名，以及只恢复左上角 | 步骤 5 的行为 | 5 |
| `Tests/UIFoundationTests/Settings/SettingsSceneTests.swift` | 修改 | 工具栏样式的 scene：`.preference`、工具栏项、按页伸缩；两个打开 scene 的测试改为各在子进程里跑 | 步骤 6 的行为 | 6 |
| `Tests/UIFoundationTests/Settings/SettingsToolbarRootViewTests.swift` | 新增 | 嵌入的 `SettingsRootView` 在工具栏样式下落到 `NSTabView` | 步骤 6 的行为 | 6 |
| `UIFoundationExample-macOS/UIFoundationExample-macOS/Demos/SettingsDemoViewController.swift` | 修改 | 宿主控件区加「侧栏 / 工具栏」切换，打开窗口时传入 | 演示与目测 AppKit 那套 | 7 |
| `UIFoundationExample-macOS/UIFoundationExample-macOS/Demos/SettingsSceneRepresentationDemoViewController.swift` · `SettingsSceneRepresentationExample` | 修改 | 读启动参数 `-SettingsSceneStyle toolbar` 选样式 | scene 在 App 启动时注册，只能这样提供目测入口 | 8 |
| `Documentations/SettingsWindow.md` | 修改 | 新增「Toolbar style」一节；开头摘要、§4 配置、§5 导航、§8 契约同步 | 组件指南与行为同批更新 | 9 |
| `Documentations/Evolutions/README.md` | 修改 | 登记本提案 | 索引 | 9 |
| `Documentations/README.md` | 修改 | 设置窗口那一行提到工具栏样式 | 索引与指南同步 | 9 |

## 架构图

改了什么：

```text
SettingsConfiguration
  title, contentWidth, minimumContentHeight, sidebarWidth, sidebarIconSize, showsNavigationControls
+ style: Style                                   .sidebar (default) | .toolbar
+ pageWidth (internal) = contentWidth - sidebarWidth

+ EnvironmentValues.settingsStyle                .sidebar unless inside a toolbar-style page

SettingsWindowController : XiblessWindowController<SettingsWindow>
~ init                                           styleMask per style
~ windowDidLoad
    .sidebar  -> contentViewController = NSHostingController(SettingsRootView)        (unchanged)
+   .toolbar  -> contentViewController = SettingsTabViewController : NSTabViewController
+                  tabStyle .toolbar, window.toolbarStyle .preference
+                  NSTabViewItem(identifier: page.id, label: page.title, image: SettingsToolbarIcon)
+                    NSHostingController(SettingsToolbarPage(page))   sizingOptions .preferredContentSize
~ restoreFrameOrCenter                           autosave name per style; toolbar restores top-left only

SettingsScene
  SwiftUI.Settings
    SettingsRootView
~     .settingsSceneWindowChrome(toolbarStyle: .unified | .preference)
~     .settingsContentFrame(configuration)      sidebar width/height only for .sidebar

SettingsRootView.body
    .sidebar  -> NavigationSplitView { SettingsSidebar } detail: { SettingsDetailPane }    (unchanged)
+   .toolbar  -> SettingsToolbarTabView
+                  TabView(selection: navigator.currentPageID)
+                    SettingsToolbarPage(page).tabItem { Label(title, SettingsToolbarIcon) }.tag(page.id)

+ SettingsToolbarPage : View                     shared by both implementations
+   SettingsToolbarPageHeightLayout(maximumHeight)   min(ideal height, maximumHeight) for every proposal
+     page.content
+   .frame(width: configuration.pageWidth)
+   .environment(\.settingsStyle, .toolbar)

+ SettingsToolbarIcon                            SettingsPage.Icon -> template NSImage
+   .symbol / .plainSymbol  -> bare SF Symbol (badge and tint dropped)
+   .text / .image / asset  -> glyph or silhouette in a 21 pt square on a 32 pt canvas
```

AppKit 那套实现里，选中页的数据流：

```text
user clicks a toolbar tab
  NSToolbar -> NSTabViewController selects the item
    SettingsTabViewController.tabView(_:didSelect:)
      navigator.navigate(to: item.identifier)          skipped while the tabs are being built
        SettingsNavigator.currentPageID ----observation----+
host: navigator.navigate(to:) / goBack() -------------------+
                                                            v
    SettingsTabViewController.applyNavigatorSelection()
      selectedTabViewItemIndex = index(of: currentPageID)  no-op when already selected
        NSTabViewController transition
          window frame height <- child.preferredContentSize   (top edge fixed)
          window.title        <- child.title
```

## 界面原型图

工具栏样式的窗口，两套实现外观相同：

```text
┌─ ~ SettingsWindow : NSWindow   toolbarStyle .preference · not resizable ────┐
│ ● ● ●                          General                  <- current page title│
│   + [gear General] [palette Appearance] [lines Editor] [arrow Updates]      │
│     + NSToolbar items: one per SettingsPage · selectable · label page.title │
├──────────────────────────────────────────────────────────────────────────────┤
│ + SettingsToolbarPage            width = contentWidth − sidebarWidth (530)   │
│   ┌ SettingsForm (Form, .grouped) — the host's page, unchanged ───────────┐ │
│   │ Section …                                                              │ │
│   └────────────────────────────────────────────────────────────────────────┘ │
│   height = min(page ideal height, screen visible height − chrome)           │
└──────────────────────────────────────────────────────────────────────────────┘
```

切换页面时窗口宽度不变，顶边不动，底边移到新页的高度。页面高于上限时，窗口停在上限高度，页面在窗口里滚动。嵌入别处的 `SettingsRootView` 没有窗口工具栏，标签改为系统 `NSTabView` 的顶部分段按钮，页面尺寸规则不变。

层级（AppKit 那套，`SettingsWindowController`）：

```text
  SettingsWindowController : XiblessWindowController<SettingsWindow>
~   SettingsWindow : NSWindow                 styleMask titled, closable, miniaturizable
+     NSToolbar                               delegate: SettingsTabViewController
+       NSToolbarItem × pages                 identifier page.id · label page.title · image SettingsToolbarIcon
+   SettingsTabViewController : NSTabViewController     contentViewController · tabStyle .toolbar
+     NSHostingController<SettingsToolbarPage> × pages  sizingOptions .preferredContentSize · title page.title
+       SettingsToolbarPage                   environment settingsStyle = .toolbar
+         SettingsToolbarPageHeightLayout
            page.content                      the host's SettingsForm
```

层级（SwiftUI 那套，`SettingsScene`）：

```text
  SettingsScene
    SwiftUI.Settings                           window toolbarStyle .preference (forced by the chrome configurator)
~     SettingsRootView                         navigator: SettingsNavigator
+       SettingsToolbarTabView                 icons as template images
+         TabView(selection: navigator.currentPageID)   SwiftUI resolves its settings tab style here
+           SettingsToolbarPage × pages        .tabItem { Label(page.title, icon) } · .tag(page.id)
              page.content
```

## 详细设计

公开 API：

```swift
@available(macOS 14.0, *)
public struct SettingsConfiguration {
    /// How the settings window lets the user move between pages.
    public struct Style: Hashable, Sendable {
        /// A sidebar of pages beside the selected page, as in System Settings. The default.
        public static let sidebar = Style(kind: .sidebar)

        /// The pages as tabs in the window's toolbar, as in Safari and Mail. The window
        /// takes each page's height and cannot be resized by the user.
        public static let toolbar = Style(kind: .toolbar)

        enum Kind: Hashable, Sendable {
            case sidebar
            case toolbar
        }

        let kind: Kind
    }

    public var title: String

    /// How the window lets the user move between pages. Read once, when the window,
    /// scene or root view is created.
    public var style: Style

    public var contentWidth: CGFloat
    public var minimumContentHeight: CGFloat
    public var sidebarWidth: CGFloat
    public var sidebarIconSize: CGFloat
    public var showsNavigationControls: Bool

    public init(
        title: String = "Settings",
        style: Style = .sidebar,
        contentWidth: CGFloat = 715,
        minimumContentHeight: CGFloat = 400,
        sidebarWidth: CGFloat = 185,
        sidebarIconSize: CGFloat = 20,
        showsNavigationControls: Bool = true
    )

    /// The width a page gets in either style: the sidebar style's detail column.
    var pageWidth: CGFloat { contentWidth - sidebarWidth }
}

@available(macOS 14.0, *)
extension EnvironmentValues {
    /// The style of the settings window around this view. `.sidebar` outside a
    /// toolbar-style settings page.
    @Entry public var settingsStyle: SettingsConfiguration.Style = .sidebar
}
```

各属性的文档注释同步写明它在哪种样式下生效：`minimumContentHeight`、`sidebarIconSize`、`showsNavigationControls` 只用于侧栏样式；`contentWidth` 在侧栏样式下是窗口内容宽度，在工具栏样式下与 `sidebarWidth` 一起决定页宽。

页面尺寸（内部）：

```swift
@available(macOS 14.0, *)
struct SettingsToolbarPageHeightLayout: Layout {
    let maximumHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let page = subviews.first else { return .zero }
        let idealSize = page.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: idealSize.width, height: min(idealSize.height, maximumHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

@available(macOS 14.0, *)
struct SettingsToolbarPage: View {
    /// Room left on the screen for the title bar and the toolbar (measured 80 pt on macOS 27.2).
    static let windowChromeAllowance: CGFloat = 100

    let page: SettingsPage
    let width: CGFloat
    let maximumHeight: CGFloat

    var body: some View {
        SettingsToolbarPageHeightLayout(maximumHeight: maximumHeight) {
            page.content
        }
        .frame(width: width)
        .environment(\.settingsStyle, .toolbar)
    }

    @MainActor
    static func maximumHeight(on screen: NSScreen?) -> CGFloat {
        (screen ?? NSScreen.main).map { $0.visibleFrame.height - windowChromeAllowance } ?? 600
    }
}
```

图标（内部）：

```swift
@available(macOS 14.0, *)
@MainActor
enum SettingsToolbarIcon {
    /// The frame a preference-style toolbar gives any bitmap, which it scales the image to fill.
    static let canvasSize: CGFloat = 32

    /// The extent an SF Symbol's glyph is drawn at in its own 24-point frame.
    static let glyphSize: CGFloat = 21

    /// Always a template image, with `accessibilityDescription` set to `title`.
    static func image(for icon: SettingsPage.Icon, title: String) -> NSImage
}
```

- `.symbol(name, _)`、`.plainSymbol(name, _)`：`NSImage(systemSymbolName: name, accessibilityDescription: nil)`；查不到时把 `NSImage(named: name)` 按比例画进字形方框；都没有时是空画布。
- `.text(text, _)`：`NSAttributedString` 用 `glyphSize × 0.8` 的 semibold 系统字体画在字形方框中央，太宽时按比例缩小。
- `.image(picture)`：`ImageRenderer` 把 `picture.resizable().aspectRatio(contentMode: .fit).frame(width: glyphSize, height: glyphSize)` 画成位图（`scale` 2），再画进字形方框；设为模板图后只剩不透明像素的剪影。
- 画布图片用 `NSImage(size:flipped:drawingHandler:)`，按需绘制，任何缩放下都清晰。

AppKit 那套实现（内部）：

```swift
@available(macOS 14.0, *)
final class SettingsTabViewController: NSTabViewController {
    init(pages: [SettingsPage], navigator: SettingsNavigator, configuration: SettingsConfiguration)

    /// True while `viewDidLoad` adds the tab items: NSTabView selects the first one on its own
    /// and reports it through `tabView(_:didSelect:)`, which must not reach the navigator.
    /// Only ever set and cleared within one synchronous call.
    private var isBuildingTabs = false

    // init: tabStyle = .toolbar before anything loads the view; prune the navigator's history
    // and seed it like SettingsRootView does.

    override func viewDidLoad()
    // add one NSTabViewItem per page under isBuildingTabs; select the navigator's page;
    // observe navigator.currentPageID and view.effectiveAppearance.

    // tabView(_:didSelect:) and viewWillAppear also write the selected page's label to the
    // window title — only NSWindow(contentViewController:) binds it.

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?)
    // super first (required), then navigator.navigate(to:) unless isBuildingTabs.

    override func viewWillAppear()
    // toolbar.allowsUserCustomization = false; on macOS 15+ allowsDisplayModeCustomization = false.

    private func observeNavigator()
    // withObservationTracking { _ = navigator.currentPageID } onChange: { Task { @MainActor in apply; re-arm } }

    private func applyNavigatorSelection()
    private func refreshToolbarIcons()       // re-render on an effectiveAppearance change
}
```

`SettingsWindowController` 的改动：

```swift
open class SettingsWindowController: XiblessWindowController<SettingsWindow> {
    // init: styleMask is [.titled, .closable, .miniaturizable] for .toolbar,
    // and the existing [.titled, .miniaturizable, .closable, .resizable, .fullSizeContentView] for .sidebar.

    override open func windowDidLoad()
    // .sidebar: the existing NSHostingController path, framed by settingsContentFrame(_:).
    // .toolbar: contentViewController = SettingsTabViewController(...); toolbarStyle = .preference.
    // Then restoreFrameOrCenter().

    /// `String(describing: Self.self)` for the sidebar style, as before; `"\(that).toolbar"` for the
    /// toolbar style, so the two never restore each other's size.
    private var frameAutosaveName: String

    private func restoreFrameOrCenter()
    // toolbar: remember the content size the selected page gave the window, call
    // setFrameUsingName(_:), then put that content size back and keep only the restored top-left.
}
```

SwiftUI 那套实现：

```swift
SwiftUI.Settings {
    SettingsRootView(configuration: configuration, navigator: navigator, pages: { pages })
        .settingsSceneWindowChrome(toolbarStyle: configuration.style == .toolbar ? .preference : .unified)
        .settingsContentFrame(configuration)
}
.windowToolbarStyle(.unified)   // unchanged; the configurator decides what sticks
```

`SettingsRootView` 的工具栏分支：

```swift
private struct SettingsToolbarTabView: View {
    let pages: [SettingsPage]
    let navigator: SettingsNavigator
    let pageWidth: CGFloat

    var body: some View {
        @Bindable var boundNavigator = navigator
        let maximumHeight = SettingsToolbarPage.maximumHeight(on: nil)
        TabView(selection: $boundNavigator.currentPageID) {
            ForEach(pages) { page in
                SettingsToolbarPage(page: page, width: pageWidth, maximumHeight: maximumHeight)
                    .tabItem {
                        Label {
                            Text(page.title)
                        } icon: {
                            Image(nsImage: SettingsToolbarIcon.image(for: page.icon, title: page.title))
                                .renderingMode(.template)
                        }
                    }
                    .tag(Optional(page.id))
            }
        }
    }
}
```

## 影响

### 源码兼容性（source compatibility）

纯新增。`SettingsConfiguration.init` 在 `title:` 之后多了一个带默认值的 `style:` 参数，现有按标签的调用都照常编译。`Style` 用 struct 加静态成员，以后加样式时不会破坏外部代码，因为外部本来就不能对它穷举 `switch`。

### 下游影响

- **本仓库：** 只改 `UIFoundationSettingsUI` 和示例 App 的两个 demo，`UIFoundationSettings` 不变。
- **LookInside、XCOrganizer、ReverseEngineeringToolbox：** 本地检出里经 `SettingsWindowController` 和 `SettingsConfiguration` 接入。默认仍是 `.sidebar`，行为不变；想换样式各改一处。
- **RuntimeViewer：** 按使用指南的说法用侧栏样式加 `sidebarIconSize: 15`，同样不受影响。
- **MachOKitUI、PrivateSymbols：** 本地检出里没有 import `UIFoundationSettingsUI`。

### 文档与示例（条件项）

release note 写一句：设置窗口新增工具栏标签样式，`SettingsConfiguration(style: .toolbar)`。

## 落地步骤

测试命令统一为 `queued-build swift test --traits Settings --scratch-path /Volumes/DerivedData/Agents.noindex/claude/SwiftPM/UIFoundation-SettingsToolbarStyle --filter <套件>`。「通过」指原始退出码为 0，输出以 `Test run with … tests` 汇总行结尾，且没有失败。

1. **配置开关与环境值**（已完成） —— 改动地图第 1、2、10 行
   - 依赖：无
   - 行为：`defaultStyleIsSidebar`、`styleRoundTripsThroughInitializer`、`pageWidthIsTheSidebarDetailWidth`、`settingsStyleEnvironmentDefaultsToSidebar`
   - 验收：`--filter SettingsConfigurationTests` 通过
   - 证据：`--filter SettingsConfigurationTests` → 退出码 0，`Test run with 6 tests in 1 suite passed`。
2. **页面尺寸包装**（已完成） —— 第 3、11 行
   - 依赖：1
   - 行为：`shortPageReportsItsContentHeight`、`tallerPageReportsATallerHeight`、`heightStopsAtTheMaximum`、`widthIsTheConfiguredPageWidth`、`pageSeesToolbarStyleInItsEnvironment`、`maximumHeightLeavesRoomForWindowChrome`
   - 验收：`--filter SettingsToolbarPageTests` 通过，失败信息里带两页的实测高度
   - 证据：`--filter SettingsToolbarPageTests` → 退出码 0，`Test run with 6 tests in 1 suite passed`。
3. **工具栏图标**（已完成） —— 第 4、12 行
   - 依赖：无
   - 行为：`everyIconShapeIsATemplate`、`symbolBadgeBecomesTheBareSymbol`、`textAndPicturesUseTheBitmapCanvas`、`pictureBecomesItsSilhouette`、`colouredAssetFallbackBecomesATemplate`、`unknownPlainSymbolFallsBackToAnEmptyCanvas`
   - 验收：`--filter SettingsToolbarIconTests` 通过
   - 证据：`--filter SettingsToolbarIconTests` → 退出码 0，`Test run with 6 tests in 1 suite passed`（两个参数化测试分别覆盖 5 种和 2 种图标）。临时把图标改成非模板图时，窗口测试报每个工具栏项 `is not a template image`，scene 测试报 `not a template`。
4. **AppKit 那套：工具栏标签窗口**（已完成） —— 第 5、6、9（`settingsContentFrame`）、13 行
   - 依赖：2、3
   - 行为：`toolbarItemsAreThePagesInOrder`、`toolbarStyleIsPreferenceAndWindowIsNotResizable`、`noSidebarToggleOrNavigationControls`、`opensOnTheNavigatorPageWithoutRecordingTheFirstPage`、`navigatorChangeSelectsTheTabAndRetitlesTheWindow`、`selectingATabRecordsAVisit`、`windowOpensAtTheSelectedPageHeight`、`toolbarIconsAreMonochromeTemplates`、`windowTakesEachPageHeightWithItsTopEdgeFixed`
   - 验收：`--filter SettingsToolbarWindowTests` 通过；`SettingsWindowChromeTests`、`SettingsNavigationControlsTests` 仍然通过。选 tab 一律用 `selectedTabViewItemIndex` 发起，不模拟点击。
   - 证据：`--filter "SettingsToolbarWindowTests|SettingsWindowChromeTests|SettingsNavigationControlsTests"` → 退出码 0，`Test run with 21 tests in 3 suites passed`。测试里把 `transitionOptions` 设为空、只用 `Task.yield()` 等待，不用真实时间。
5. **窗口位置记忆按样式分开**（已完成） —— 第 6、14 行
   - 依赖：4
   - 行为：`toolbarStyleUsesItsOwnAutosaveName`、`toolbarStyleRestoresOnlyTheTopLeft`、`toolbarStyleRestoredWindowStaysOnScreen`；现有三个侧栏测试不变
   - 验收：`--filter SettingsWindowFrameRestorationTests` 通过
   - 证据：改实现前前两条新测试失败（保存名仍是类型名，`minX` 为 1030 而非 150）；改后 `--filter SettingsWindowFrameRestorationTests` → 退出码 0，`Test run with 6 tests in 1 suite passed`。
6. **SwiftUI 那套：scene 与嵌入**（已完成） —— 第 7、8、9、15、16 行
   - 依赖：2、3
   - 行为：`toolbarSceneShowsPreferenceTabsThatSizeTheWindow`（一个测试里检查 preference 风格、工具栏项即页面且图标是模板图、按页伸缩三件事）、`embeddedToolbarRootViewFallsBackToASystemTabView`；现有的 `nativeSettingsSceneUsesUnifiedToolbarStyle` 仍然通过。两个打开 scene 的测试各在一个子进程里跑（退出测试），子进程结尾打印 `DONE`，父进程没收到就判失败；子进程里只用 `Task.yield()` 等待
   - 验收：`--filter SettingsSceneTests` 与 `--filter SettingsToolbarRootViewTests` 通过（scene 测试需要 macOS 26 及以上，本机 27.2）
   - 证据：`--filter SettingsSceneTests` 连跑三次 → 退出码 0，`Test run with 5 tests in 1 suite passed`。临时改坏时两个方向都失败：工具栏样式改成 `.unified` 报 `FAILURE: expected the preference toolbar style, got raw style 3`，侧栏样式改成 `.preference` 报 `got raw style 2`；子进程不打印 `DONE` 时报 `the child process ended before finishing its checks`。
7. **示例 App：窗口控制器的样式切换**（已完成） —— 第 17 行
   - 依赖：4
   - 行为：Settings Window demo 的宿主控件里选「Toolbar」再打开，得到工具栏样式窗口；选「Sidebar」得到原样；窗口开着时切换会关掉并按新样式重开
   - 验收：从名为 `UIFoundation` 的临时副本构建示例 App（按项目说明 rsync 出 worktree），`swift-xcode-build build … CODE_SIGNING_ALLOWED=NO` 退出码 0
   - 证据：rsync 到 `…/Builds/SettingsToolbarStyle/UIFoundation` 后 `swift-xcode-build build --project UIFoundationExample-macOS/… --scheme UIFoundationExample-macOS` → 退出码 0，`BUILD SUCCEEDED`；4 个警告都是原有的资源目录重复。

C1. **检查点：AppKit 那套能用** —— 依赖：4、5、7
   - 验收：要你看——打开 Settings Window demo，选 Toolbar：标签图标与文字、切页时高度动画与顶边、窗口标题、深浅色下的图标、开了工作区页面后的溢出菜单、关掉再开时的位置
   - 证据：自动部分已由步骤 4、5 的测试覆盖（工具栏项、风格、标题、按页伸缩、位置记忆）。要你看：上面列的外观项——要点击才能打开窗口，不在授权范围内。

8. **示例 App：scene 的样式入口**（已完成） —— 第 18 行
   - 依赖：6
   - 行为：以 `-SettingsSceneStyle toolbar` 启动时，注册的 `SettingsScene` 用工具栏样式；不带参数时不变
   - 验收：示例 App 构建退出码 0
   - 证据：重新 rsync 后构建示例 App → 退出码 0，`BUILD SUCCEEDED`，警告仍是原有的 4 个。

C2. **检查点：全量** —— 依赖：1 到 8
   - 验收：全 trait 构建（`swift build --traits AppKitPlus,AppleInternal,FilterUI,IDEIcons,Navigation,NSAttributedStringBuilder,QuickActionBar,Settings,SpotlightPanel,StatusItemController,SystemHUD,TabBar,WelcomePanel`）退出码 0；`--filter Settings` 的全部设置测试通过；要你看——以 `-SettingsSceneStyle toolbar` 启动示例，打开 scene 版设置窗口，与 C1 的窗口对比外观和高度
   - 证据：全 trait 构建 → 退出码 0，`Build complete!`，设置模块无新增警告；`--filter Settings` → 退出码 0，`Test run with 97 tests in 14 suites passed`（自审修复后的数字）；示例 App 构建退出码 0。要你看：scene 版窗口与 C1 窗口的外观、高度对比——要打开设置窗口才能看到，不在授权范围内。

9. **文档**（已完成） —— 第 19、20 行
   - 依赖：C2
   - 行为：`SettingsWindow.md` 新增「Toolbar style」一节，写明两套实现、页面尺寸规则、图标、标题、位置记忆、不支持页内跳转的原因与替代做法；开头摘要、§4、§5、§8 同步；索引改为落地编号
   - 验收：`rg -n "style: .toolbar|settingsStyle" Documentations/SettingsWindow.md` 有结果；文中的相对链接逐个能打开
   - 证据：`rg` 命中第 126、379、385、448、472 行；新链接 `#toolbar-style`、`#8-contracts-and-limits`、`Evolutions/0047-settings-toolbar-style.md` 都有对应目标。文档索引里设置窗口那一行同步提到工具栏样式；插件 skill `uifoundation-settings-layer` 只把窗口内容指向本指南，不用改。

## 实测结果

均在 macOS 27.2.1（26B131）、Xcode 27.2 SDK 上实测。

| 验证 | 命令 | 结果 |
|---|---|---|
| 全 trait 整套测试（分四段，见项目记忆；在 MacBook Pro 上跑） | `swift test --traits <全部 13 个>` 依次 `--filter QuickActionBarPresentationTests`、`--filter PlaybackSlider`、`--filter SettingsNavigationControlsTests`、`--skip` 前三者 | 改为单色图标后重跑，每段都有汇总行：23、41、7、609 个测试；WindowedRows 55 个。唯一的失败是 `QuickActionBarPresentationTests.swift:35`，在 `main` 的导出副本上同样失败，属原有问题 |
| 设置相关测试 | `swift test --traits Settings --filter Settings` | 96 个测试、14 个套件全部通过（改为单色图标后） |
| 全 trait 构建 | `swift build --traits <全部 13 个>` | 退出码 0，设置模块无新增警告 |
| 示例 App | rsync 到名为 `UIFoundation` 的目录后 `swift-xcode-build build` | `BUILD SUCCEEDED`，4 个警告均为原有的资源目录重复 |

实测数字：

| 量 | 值 |
|---|---|
| 2 行分组 `Form` 的理想高度（宽 530） | 231 pt |
| 10 行分组 `Form` 的理想高度 | AppKit 那套 527 pt，`Settings` scene 里 562 pt |
| 标题栏加 `.preference` 工具栏的高度 | 80 pt |
| `.preference` 工具栏给图片的框 | 位图 32 × 32（16～32 pt 的位图都被拉伸填满），系统符号 24 × 24 |
| `gearshape` 符号字形的实际绘制范围 | 约 21 × 20.5 pt |

没做的验证：

- **外观目测**（C1、C2 的「要你看」）：agent 没做，要点击才能打开设置窗口，交互操作不在授权范围内。用户在示例 App 里看过工具栏样式，按反馈改成单色图标后批准收尾。
- **macOS 14、15 上的行为**：本机只有 27.2，见后续项。
- **scene 里同一页第二次显示高 7 pt 的偏差**：原因没查，留给目测判断是否可见。

## 后续项

- **工具栏样式下支持页内跳转。** 需要 SwiftUI 修好选中高亮错位，或者让 AppKit 那套实现把子控制器的工具栏桥接出来；先看用户有没有需要。
- **在 macOS 14、15 上复测页面高度与窗口调整。** 本机只有 27.2，那两个版本的行为这次是推测。
- **页面高度上限跟随窗口所在的屏幕。** 现在取主屏；要跟随窗口，换屏时得重建各页的宿主视图。只在长页面遇到更矮的副屏时才有影响。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-14 | Created as Draft | 用户要求在保留侧栏样式的前提下，加入经典的工具栏标签样式，并且只改一个属性就能切换。 |
| 2026-12-14 | 窗口高度按页自适应 | 用户在「每页自适应高度」和「固定尺寸、页内滚动」之间选了前者，这是经典设置窗口的行为。 |
| 2026-12-14 | 可选工序 | 用了带验收、做小实验，没用独立方案对比。 |
| 2026-12-14 | 自建窗口用 `NSTabViewController`，scene 用 SwiftUI `TabView` | 实验证实经典标签样式在 SwiftUI 里只由 `Settings` scene 选出，自建窗口里的 `TabView` 是 `NSTabView`；`NSTabViewController` 已实测会按页调整窗口、传递标题。 |
| 2026-12-14 | 否：用 SwiftUI 工具栏按钮模拟标签 | 不是原生的可选工具栏项，macOS 26 起每个项各带一块玻璃底板，外观不对。 |
| 2026-12-14 | 否：自建窗口里用单个 `NSHostingController` 加自建 `NSToolbar` | `NSTabViewController` 已经提供按页调整窗口与标题传递，自建要重写这些。 |
| 2026-12-14 | 页面高度用带上限的理想高度布局 | `Settings` scene 里普通 `Form` 不会让窗口变高；这个布局两套实现都实测可用，且超过上限时还能滚动。 |
| 2026-12-14 | 页宽取 `contentWidth − sidebarWidth`，不新增属性 | 页面在两种样式下宽度一致，不用改页面。 |
| 2026-12-14 | 带底色的图标原样画进工具栏 | 宿主选的图标风格在两种样式下保持一致；代价是选中时不变色。 |
| 2026-12-14 | `Style` 用 struct 加静态成员 | 以后加样式不破坏外部代码。 |
| 2026-12-14 | 页内跳转列为非目标 | 实测 AppKit 那套没有返回按钮，SwiftUI 那套选中高亮会错位，这次只写进文档。 |
| 2026-12-14 | 用户批准，开始实现 | 状态改为 Accepted；实现照提案跑验收、在当前会话里做（没用每步 subagent）。 |
| 2026-12-14 | AppKit 那套的 tab 改在 `viewDidLoad` 里建 | 初始化时加入的 tab 会在视图加载时被再选中一次第 0 项，从别的页打开时历史多出一条（实测 `["updates", "general", "updates"]`）。 |
| 2026-12-14 | AppKit 那套的窗口标题由 `SettingsTabViewController` 设置 | 只有 `NSWindow(contentViewController:)` 绑定标题，窗口控制器后设内容控制器时标题停在 "Settings"。 |
| 2026-12-14 | 徽章尺寸定为 32 pt | 实测 `.preference` 工具栏给位图 32×32 的框、给符号 24×24；按 32 pt 画才不会被缩放。 |
| 2026-12-14 | 资源图回退按侧栏规则画 | 自审发现原实现把资源图一律设成模板、tint 又对位图不起作用，和侧栏的 `Image(name)` 不一致；补了两个复现测试后修正。 |
| 2026-12-14 | 窗口测试不再用真实时间等待 | 按项目测试规则改为 `Task.yield()`，并在测试里把 `transitionOptions` 设为空，让切页时窗口同步调整；打开 scene 的测试在子进程里跑，不受影响。 |
| 2026-12-14 | 打开 scene 的测试各在子进程里跑 | scene 注册后无法注销，同一进程注册两个 Settings scene 时 `openSettings()` 打开先注册的那个，后注册的测试必然失败；用退出测试隔离，原有的侧栏 scene 测试一并改写。 |
| 2026-12-14 | 子进程测试加完成标记、不用真实时间等待 | 自审指出子进程被系统以退出码 0 提前结束时测试会静默通过；改为结尾打印 `DONE`、父进程缺它即失败，等待改为 `Task.yield()`，找到窗口后先让主队列排着的配置器跑完再检查。 |
| 2026-12-14 | 外观测试改看工具栏项的图片 | 自审指出只看 tab 的图片证明不了工具栏上显示的是什么；改后照样通过，说明 `NSTabViewController` 会把图片转给工具栏项。同时补上关闭显示模式自定义的断言。 |
| 2026-12-14 | 实现完成，待用户看过后收尾 | 九个步骤与两个检查点的自动部分都已验证；三轮独立审查结束。文档判断：使用指南已更新，文档索引已同步，插件 skill 不涉及窗口 API，无新术语。 |
| 2026-12-14 | 工具栏图标改为只用单色字形 | 用户看过示例后要求工具栏样式不用彩色图标。推翻「带底色的图标原样画进工具栏」「徽章画成 32 pt」「资源图按侧栏规则保留颜色」三条：所有形状都画成模板图，徽章与 tint 去掉，`.image` 取剪影；按外观重画的逻辑随之删除。 |
| 2026-12-15 | Implemented | 合进 `main`，编号 0047。文档判断：使用指南 `SettingsWindow.md` 已有「Toolbar style」一节，不另写实现说明；插件 skill 不描述窗口 API，不用改、不升版本；没有新术语。 |
