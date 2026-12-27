# 0057 - 设置窗口的着色底色与置顶页面

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-27
- **最后更新**: 2026-12-28
- **所属愿景**: 无
- **关联提案**: [0056](0056-settings-glass-background.md)（玻璃底色）、[0047](0047-settings-toolbar-style.md)（工具栏标签样式）、[0043](0043-settings-ui-on-ios.md)（iOS 列表）、[0053](0053-sidebar-plain-symbol-tint.md)（侧栏单色图标的着色）
- **实现分支 / PR**: `feature/settings-tinted-background-and-account-page`
- **配套文档**: 使用指南 [`SettingsWindow.md`](../SettingsWindow.md) 的「Tinted background」「Prominent pages and setting rows」两节
- **网页版**: 同目录同名的 `.html`

## 摘要

设置窗口多三样东西，都照用户给的第三方 App 截图做：

- **着色底色**：窗口用宿主给的颜色，卡片浮在上面，侧栏由库推算成略浅的一种；窗口开着时可以换。
- **置顶页面**：侧栏最上面一个大一号的入口，圆图标、标题，下面一行会更新的状态，像系统设置里的 Apple 账户。
- **设置行**：页面里「图标 + 标题 + 说明 + 右侧控件」的一行，拼账户式页面用。

## 动机

- **窗口的颜色跟不上 App 的主题。** 有主题的 App（终端、编辑器）主窗口用主题色，设置窗口只能是系统底色或毛玻璃（`SettingsConfiguration.Background` 只有 `.standard`、`.glass`、`.thickGlass`，`SettingsConfiguration.swift:52`）。
- **宿主自己加颜色盖不住侧栏。** 在根视图下面铺一层颜色，侧栏仍透出壁纸（见前期调研），要改到库内部的侧栏那一列。
- **侧栏每一页长得一样。** `SettingsSidebarPageList` 只有一种行，「服务器正在运行」「已登录某账户」这类状态没有地方放。
- **页面里没有带图标和说明的行。** `SettingsForm` 之外库不提供页面内容，每个宿主都要自己排图标、两行文字和按钮。

## 前期调研

### 现状代码

- 底色是否为系统底色，各处都用 `background.material != nil` 判断：`SettingsBackground.swift` 三处、`SettingsTabViewController.swift:102`、`SettingsToolbarPage.swift:80`、`SettingsWindowController.swift:91`。着色没有材质，要换成别的判断。
- 窗口控制器的 `configuration` 是 `let`，底色在创建时读一次；scene 与嵌入的 `SettingsRootView` 每次更新都用传入的值。
- 初始页面是声明的第一页（`SettingsWindowController.swift:71`、`SettingsRootView.swift` 的 `init`）。
- 下游 RuntimeViewer、XCOrganizer、LocalizationStudio、ReverseEngineeringToolbox、LookInside、LyricsX 都经 `SettingsConfiguration` 与 `SettingsPage` 接入。

### 验证过什么

环境是 macOS 27.2.1 与 macOS 26.6.2 虚拟机，程序在 `/tmp/spikes/settings-tint/`，用的是本库源文件的副本，没有建分支。截图办法同 0056。

- **小实验：怎么让侧栏也是同一种颜色**
  - 做法：根视图下面铺颜色，侧栏那一列分别不处理、去掉列表底色、再铺一次颜色、用 `containerBackground(for: .window)`。
  - 结论：只有在侧栏那一列里再铺一次颜色有效，整窗同色，侧栏与页面隔一条细线；其余三种都透出壁纸，因为系统的侧栏玻璃画在根视图的颜色上面。macOS 26 上侧栏仍是浮起的圆角块，颜色相同，只剩描边。
  - 证据：`out/sheet.png` 的 `none`、`hidden`、`fill`、`container`；`out26/sheet.png` 的 `dark-sidebar`、`light-sidebar`。
- **小实验：窗口控制器的工具栏样式**
  - 做法：一版照玻璃的做法让内容铺到标题栏下面，一版只设 `window.backgroundColor` 与 `titlebarAppearsTransparent`。
  - 结论：后一版两个系统上标题栏都与页面同色；内容不在标题栏下面，长页面滚动时不会与标签叠字。前一版在 macOS 26 上标题栏是一条灰带。
  - 证据：`tabs-full`、`tabs-window`、`tabs-window-long` 两个系统各一张。
- **小实验：scene 的标题栏**
  - 做法：在页面上加 `toolbarBackground(_:for: .windowToolbar)`。
  - 结论：两个系统上标题栏都变成同一种颜色，长页面滚动时内容从标题栏下面消失、不叠字；不加时 macOS 26 是灰带，macOS 27 是略浅的一条。
  - 证据：`out/sheet5.png` 六张。
- **小实验：侧栏样式的窗口控制器，macOS 27 的标题栏**
  - 做法：量标题栏与页面的像素；再试透明标题栏、`toolbarBackground`、透明标题栏加一条同色的不透明条。
  - 结论：不处理时标题栏比页面略浅（深色例子里 33,23,60 对 24,16,49）；`toolbarBackground` 在这种窗口里不起作用；只设透明标题栏，滚动的内容会和标题叠字；加上同色条后完全同色，滚上去的内容被挡住。
  - 证据：`c-plain`、`c-clear`、`c-clear-scroll`、`c-plain-scroll`（`out/c.png`、`out/d.png`）。
- **参照截图里两列的颜色**
  - 做法：在两张截图上取像素。
  - 结论：页面 10,12,15，侧栏 12,14,18，侧栏略浅；标题栏在侧栏那一段是侧栏色，在页面那一段是页面色，中间隔一条细线。把线性分量的立方根加 0.0116 正好得到这一对；同一个步长在浅色上也抬高约 4 级，看起来一样大。
  - 证据：两张截图各取 8 处以上，结果相同；`s-rex` 等九张截图里两列的颜色与此一致（`out/s.png`）。
- **推测，没有验证**：macOS 14、15 上的样子（没有机器；用到的接口都在 macOS 14 以内）；iOS、visionOS 上置顶页面与设置行的样子（没有启动模拟器）。

## 提议方案

### 着色底色

- `SettingsConfiguration.Background` 加 `.tinted(_:)`，另有 `.tinted(light:dark:)` 给深浅外观各一种颜色。
- 颜色应当不透明；半透明的会叠在窗口自己的底色上，宿主自负可读性。
- **不改外观。** 文字颜色仍跟随系统的深浅外观。深色主题配浅色外观会看不清字，宿主给 `light:dark:` 两种颜色，或自己设 `window.appearance`。
- **宿主给的是页面的颜色，侧栏的由库推算**：把感知亮度抬高固定的一小步，深色与浅色上看起来一样大；近黑的颜色至少亮 2 级；白色不能再亮，两列同色，只剩细线。深浅外观、随外观变化的颜色都各自推算。
- 根视图下面铺页面色，侧栏那一列再铺侧栏色，标题栏按入口处理：
  - 侧栏样式（窗口控制器与 scene）：标题栏透明，在内容那一列的标题栏位置盖一条页面色的不透明条，挡住滚上去的内容；侧栏那一段露出侧栏色。
  - 工具栏样式：窗口控制器把窗口底色设为该颜色、标题栏透明，内容仍从工具栏下面开始；scene 用 `toolbarBackground` 给标题栏上色。
  - 侧栏样式在 macOS 26 上不处理标题栏：本来就同色，加了反而切掉侧栏圆角块的顶边。
  - 嵌入的 `SettingsRootView`：绝不给宿主窗口的底色与工具栏上色。
- 页面自己的底色、无色图标用中性色，都沿用玻璃底色的规则。
- **窗口开着时能换。** `SettingsWindowController` 加可读写的 `background`，任意两种底色之间都能换，窗口的位置与大小不变，页面不重建、`@State` 保留。scene 也一样，0056 里「切换会重建内容」的限制随之取消；只有嵌入的 `SettingsRootView` 在系统底色与其他底色之间切换时仍会重建，因为不能覆盖宿主在外面设的值。

### 置顶页面

- `SettingsPage` 加 `prominent(subtitle:)`。带这个标记的页面排在侧栏最上面，自成一组，与下面的页面隔开；几个都带的按声明顺序排。
- 一行是圆形图标（边长是 `sidebarIconSize` 的 1.4 倍，默认 28 点）、半粗标题、下面一行小号次要色文字。
- 说明文字可以是固定字符串，也可以是一段视图；视图读到的 `@Observable` 模型变了，只重画这一行。
- **只改位置和样子，不改初始页面**：窗口仍从声明的第一页打开。想让它先出现就写在第一个，想从「通用」打开就写在后面。
- 搜索时与其他页面一样出现在结果里。工具栏样式没有地方放大图标和说明，它就是一个普通标签，位置按声明顺序。
- iOS、Mac Catalyst、visionOS 的列表同样把它放在最上面的单独一组。

### 设置行

- 新增 `SettingsRow`：标题必填，说明、图标可省，右侧控件用尾随闭包写。说明需要放链接或多行时，用 `details:` 闭包代替字符串。
- 右侧控件竖直居中；说明里的链接默认也是次要色，要强调色就写 `.foregroundStyle(.tint)`。
- 有图标时标题半粗，没有时常规，与截图一致。图标是 32 点的圆形，取值与页面图标同一个类型 `SettingsPage.Icon`。
- 放在任何 `Form` 的 `Section` 里都能用，与页面是不是置顶无关；三个平台都有。

### 没有询问就采用的假设

- 接口叫 `prominent` 而不叫 `account`：截图里它是「Server」，角色是「突出的一页」，不限于账户；Apple 也用 prominence 这个词（`headerProminence`、`badgeProminence`）。
- 着色底色上的无色图标用中性色，不用强调色：强调色可能与底色相近而看不见。

### 非目标

- **侧栏分组**（截图里页面之间的间隔）：0056 已定另写提案。
- **按颜色自动切换深浅外观**：窗口外观由宿主管，自动改会和宿主的设置打架。
- **让宿主自己指定侧栏色**：库推算的够用，等有宿主需要再加。
- **给卡片、控件单独配色**：卡片是系统的半透明填充，叠在颜色上已经协调。
- **没有提供单独的「账户页」模板**：截图右侧就是 `SettingsForm` 加四个设置行，再封一层没有新能力。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Sources/UIFoundationSettingsUI/SettingsConfiguration.swift` · `SettingsConfiguration.Background` | 修改 | 加 `.tinted(_:)`、`.tinted(light:dark:)`，内部 `isStandard`、`tint` | 开关 | 1 |
| `Sources/UIFoundationSettingsUI/SettingsTint.swift` · `SettingsTint` | 新增 | 深浅两种颜色与随外观变化的 `NSColor` / `Color`；由页面色推算侧栏色 | 窗口底色与 SwiftUI 共用一份；侧栏略浅 | 1 |
| `Sources/UIFoundationSettingsUI/SettingsBackground.swift` · 内部修饰符 | 修改 | 铺颜色；侧栏列再铺一层；判断改用 `isStandard`；标题栏上色 | 标题栏、侧栏、页面都由库上色 | 1 |
| `Sources/UIFoundationSettingsUI/SettingsRootView.swift` · `SettingsRootView`、`SettingsSidebar`、`SettingsSidebarPageList` | 修改 | 侧栏列铺颜色；内部的 `ownsWindow`；置顶页面自成一组 | 同上；换底色不重建页面；置顶入口 | 1、2、3 |
| `Sources/UIFoundationSettingsUI/SettingsToolbarPage.swift` | 修改 | 判断改用 `isStandard`；`ownsWindow` | 着色也填满窗口；换底色不重建页面 | 1、2 |
| `Sources/UIFoundationSettingsUI/SettingsWindowController.swift` · `SettingsWindowController`，新增内部的 `SettingsWindowContent` | 修改 | `configuration` 改为 `private(set) var`；加 `background`；着色时设窗口底色与透明标题栏 | 标题栏同色；运行中可换 | 1、2 |
| `Sources/UIFoundationSettingsUI/SettingsTabViewController.swift` | 修改 | 底色可更新 | 运行中可换 | 2 |
| `Sources/UIFoundationSettingsUI/SettingsScene.swift` | 修改 | 工具栏样式的标题栏上色 | scene 同色 | 1 |
| `Sources/UIFoundationSettingsUI/SettingsWindowSupport.swift` · `settingsSceneWindowChrome` | 修改 | 侧栏样式着色时标题栏透明 | scene 的两列各自到顶 | 1 |
| `Sources/UIFoundationSettingsUI/SettingsPage.swift` · `SettingsPage` | 修改 | 加 `prominent(subtitle:)` 两种写法；内部把页面分成两组 | 置顶入口 | 3 |
| `Sources/UIFoundationSettingsUI/SettingsProminentPageLabel.swift` | 新增 | 置顶入口那一行 | macOS 与 iOS 共用 | 3 |
| `Sources/UIFoundationSettingsUI/SettingsPageIcon.swift` · `SettingsPageIcon` | 修改 | 内部可选圆形 | 置顶入口与设置行 | 3 |
| `Sources/UIFoundationSettingsUI/SettingsNavigationStack.swift` | 修改 | 置顶页面自成一组 | iOS 等平台 | 3 |
| `Sources/UIFoundationSettingsUI/SettingsRow.swift` · `SettingsRow` | 新增 | 设置行 | 页面内容 | 4 |
| `Tests/UIFoundationTests/Settings/SettingsConfigurationTests.swift`、`SettingsBackgroundTests.swift`、`SettingsSceneTests.swift` | 修改 | 着色底色的取值、铺满范围、运行中切换 | 步骤 1、2 的行为 | 1、2 |
| `Tests/UIFoundationTests/Settings/SettingsTintTests.swift` | 新增 | 侧栏色的推算 | 步骤 1 的行为 | 1 |
| `Tests/UIFoundationTests/Settings/SettingsProminentPageTests.swift`、`SettingsRowTests.swift` | 新增 | 置顶页面与设置行 | 步骤 3、4 的行为 | 3、4 |
| `UIFoundationExample-macOS/UIFoundationExample-macOS/Demos/SettingsDemoViewController.swift` | 修改 | 底色控件加「Tinted」，配六个预设颜色与一个取色器，拖动时窗口实时变；加一个置顶的 Server 页 | 演示 | 5 |
| `UIFoundationExample-macOS/UIFoundationExample-macOS/Demos/SettingsSceneRepresentationDemoViewController.swift` | 修改 | 启动参数 `-SettingsSceneBackground tinted` | 演示 | 5 |
| `Documentations/SettingsWindow.md`、`Documentations/README.md`、`Documentations/Evolutions/README.md` | 修改 | 两节新内容、配置示例、索引 | 指南与行为同批 | 5 |

## 架构图

改了什么：

```text
SettingsConfiguration.Background
  .standard | .glass | .thickGlass
+ .tinted(Color) | .tinted(light:dark:)      -> SettingsTint -> dynamic NSColor

SettingsRootView                             + ownsWindow: in this library's own window
~ settingsBackground                         glass sheet, or + the tint colour
~ settingsPageBackgroundRemoved              own window: one view for every background, never rebuilt
  NavigationSplitView
    SettingsSidebar
+     settingsSidebarBackground              SettingsTint.sidebarColor, over the system's sidebar glass
~     SettingsSidebarPageList
+       Section: prominent pages             SettingsProminentPageLabel
        Section: the other pages             Label + SettingsPageIcon (unchanged)
    SettingsDetailPane
+     settingsTitleBarTint                   a strip of the page's colour behind the title bar

SettingsScene
~ settingsSceneWindowChrome                  sidebar style + tint: transparent title bar
+ settingsSceneToolbarTint                   toolbar style: toolbarBackground(tint, for: .windowToolbar)

SettingsWindowController
+ background { get set }                     repaints an open window
~ tint                                       window.backgroundColor, titlebarAppearsTransparent

+ SettingsRow                                LabeledContent: icon, title, details | accessory
```

运行中换底色：

```text
host: controller.background = .tinted(theme.color)
  updateWindowBackground()
    applyWindowBackground()        window: styleMask, backgroundColor, titlebarAppearsTransparent
    sidebar style  -> NSHostingController.rootView replaced -> SwiftUI updates in place
    toolbar style  -> SettingsTabViewController.background
                        NSVisualEffectView added / removed
                        each page's hosting controller rootView.background
```

## 界面原型图

```text
┌─ SettingsWindow : NSWindow ────────────────────────────────────────────────┐
│ ~ the host's colour; + the sidebar a little lighter, up to the top edge    │
│ ● ● ●                  │ [< | >]  Server                                    │
│ [search field]         │ ┌ Form section ──────────────────────────────────┐ │
│ + ┌──────────────────┐ │ │ + SettingsRow                                  │ │
│   │ (O) Server       │ │ │ (O) Rex Server                [Stop Server…]   │ │
│   │     Running      │ │ │     Running for 4d 3h                          │ │
│   └──────────────────┘ │ └────────────────────────────────────────────────┘ │
│                        │ Pair from Another Device                          │
│   [#] General          │ ┌────────────────────────────────────────────────┐ │
│   [#] Appearance       │ │ + SettingsRow, no icon                         │ │
│   [#] Updates          │ │ Set Up Required               [Set Up…]        │ │
│                        │ │ Sign in to get a remote address.               │ │
│                        │ └────────────────────────────────────────────────┘ │
└────────────────────────┴───────────────────────────────────────────────────┘
```

```text
  SettingsWindowController : XiblessWindowController<SettingsWindow>
    NSHostingController
~     SettingsRootView : View
        NavigationSplitView
~         SettingsSidebar
            List                              selection: SettingsNavigator.currentPageID
+             Section
+               SettingsProminentPageLabel    subtitle: the host's view, observed on its own
              Section
                Label + SettingsPageIcon
          SettingsDetailPane
            host page : SettingsForm
+             SettingsRow : View              accessory: the host's controls
```

## 详细设计

```swift
extension SettingsConfiguration.Background {
    /// One opaque colour under the whole window, sidebar and title bar included.
    public static func tinted(_ color: Color) -> Self
    /// A colour for each appearance.
    public static func tinted(light: Color, dark: Color) -> Self
}

extension SettingsWindowController {
    /// What the window is drawn on. Set it to repaint an open window.
    public var background: SettingsConfiguration.Background { get set }
}

extension SettingsPage {
    /// Lists this page above the others, with a larger, round icon and a line of text under its title.
    public func prominent(subtitle: String? = nil) -> SettingsPage
    public func prominent<Subtitle: View>(
        @ViewBuilder subtitle: @MainActor @escaping () -> Subtitle
    ) -> SettingsPage
}

/// A row of a settings page: a title with a line beneath it, an icon in front, controls at the end.
public struct SettingsRow<Accessory: View, Details: View>: View {
    public init(
        _ title: String,
        icon: SettingsPage.Icon? = nil,
        @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder details: () -> Details
    )
}

extension SettingsRow where Details == Text? {
    public init(
        _ title: String,
        subtitle: String? = nil,
        icon: SettingsPage.Icon? = nil,
        @ViewBuilder accessory: () -> Accessory
    )
}

extension SettingsRow where Accessory == EmptyView, Details == Text? {
    public init(_ title: String, subtitle: String? = nil, icon: SettingsPage.Icon? = nil)
}
```

- **`Background` 仍是 `Hashable`、`Sendable`**，内部的 `Kind` 多一个带 `SettingsTint` 的取值；`Color` 两者都满足。
- **`SettingsTint.nsColor`** 两种颜色相同时直接转换，不同时用 `NSColor(name:dynamicProvider:)`，外观变化时系统自己重取。
- **`SettingsTint.nativeSidebarColor`** 每次按当前外观重新推算：取页面色的扩展 sRGB 分量，在线性分量的立方根上加 0.0116，至少加 2/255，最多到 1，不透明度不变。
- **第一个尾随闭包总是右侧控件**，两种 `init` 一致，`details:` 带标签。

## 影响

### 源码兼容性（source compatibility）

纯新增。`SettingsWindowController.configuration` 从 `let` 变成只读的 `var`，读它的代码照常编译。

### 下游影响

本仓库内只动 `UIFoundationSettingsUI` 与示例 App。RuntimeViewer、XCOrganizer、LocalizationStudio、ReverseEngineeringToolbox、LookInside、LyricsX 不改代码就没有变化。

### 文档与示例

- 与 0056 一起进 `0.58.0`，发布说明三句：`.tinted` 底色、`prominent` 页面、`SettingsRow`。
- 随库插件的两个 skill 不讲设置窗口的界面，不用改，插件版本不动。

## 落地步骤

1. **着色底色** —— 改动地图里步骤 1 的各行
   - 行为：
     - `.tinted(_:)` 与 `.standard` 及另一种颜色都不相等；相同颜色相等
     - 深浅两种颜色各在自己的外观下取到
     - 侧栏比页面略浅：10,12,15 得到 12,14,18；从黑到浅米色都亮 2 到 6 级；白色不变
     - 侧栏色随外观变化，包括宿主给的颜色自己会随外观变化时
     - 着色窗口里没有铺满窗口的毛玻璃
     - 页面与跳转出来的子页面没有自己的底色
     - 窗口底色就是该颜色；工具栏样式标题栏透明、不带 `.fullSizeContentView`
     - 嵌入的根视图不改宿主窗口的底色与标题栏
2. **运行中换底色** —— 步骤 2 的各行
   - 行为：
     - 窗口打开前设的 `background` 在打开时生效
     - 两种样式在任意两种底色之间切换，底材、窗口底色、标题栏、页面底色都对
     - 切换时页面不重建，窗口的位置与大小不变
3. **置顶页面** —— 步骤 3 的各行
   - 行为：
     - 置顶页面排在其他页面前面，各自保持声明顺序
     - 没有置顶页面时列表与现在相同
     - 初始页面仍是声明的第一页
     - 选中置顶页面与选中普通页面一样记进历史
     - 说明文字读的模型变了，那一行跟着变
     - 搜索能找到置顶页面
     - 工具栏样式里标签顺序不变
4. **设置行** —— 步骤 4 的各行
   - 行为：
     - 只有标题、带说明、带图标、带右侧控件、带自定义说明，都能放进表单并有内容高度
     - 带图标的行比不带的高
5. **示例与文档** —— 步骤 5 的各行

## 实测结果

| 跑了什么 | 结果 |
|---|---|
| MacBook Pro（macOS 27.2.1），全部 trait 一起编译 | 通过，含 `AppKitPlus` |
| 同上，设置相关的 34 个套件，分 11 组各自跑 | 340 个测试全过 |
| 同上，其余套件分 4 段 | 除 `QuickActionBarPresentationTests` 第 35 行外全过，那一行 `main` 上也失败 |
| 示例 App（MacBook Pro） | 编译成功。上游 `swift-tree-sitter` 没有 0.25 版的标签，在临时副本里钉到原来 0.25.0 的提交上再编，仓库里没有改 |
| macOS 26.6.2 虚拟机，`Settings` trait，设置相关的 33 个套件加宏的 1 个 | 351 个测试，除下面两行外全过；新增与改过的测试都在内 |
| `SettingsToolbarWindowTests` 的 5 处失败 | `main` 在同一台虚拟机上失败在同样的行、同样的数字，与本提案无关 |
| `SettingsBackgroundTests` 第 237 行（嵌入面板的玻璃范围） | 同上，`main` 也失败 |
| iOS 17、Mac Catalyst 17、visionOS 1 的类型检查 | 都通过 |
| 默认外观与 `main` 逐像素比对（macOS 27.2.1） | 工具栏样式、scene、玻璃的差异为 0；侧栏样式在系统侧栏玻璃处于同一状态时差异为 0 |

截图验收在 macOS 27.2.1 与 26.6.2 上各做了一遍：三个入口、两种样式、深浅外观、滚动、运行中换底色。侧栏变浅之后只在 macOS 27.2.1 上重做过：黑、近黑、深紫、浅米色四种颜色，两列与各自上方的标题栏同色。

- 窗口控制器与 scene 在任意两种底色之间切换，页面都只出现过一次，窗口位置与大小不变。
- 与预期不符、已改进正文的：换到或换出系统底色时页面会重建，窗口先高 24 点再缩回；换到玻璃时 macOS 26 上窗口瞬间矮 11 点；macOS 27 侧栏样式的标题栏比页面略浅。

没做的验证：

- 侧栏变浅的这一版没有在 macOS 26 上看过、测过：虚拟机当时连不上。表里 26.6.2 的结果是之前整窗一种颜色的那一版。
- macOS 14、15 没有看过；iOS、Mac Catalyst、visionOS 只确认能编译，没有看过界面。

## 后续项

- **在 macOS 26 上看一遍侧栏变浅的这一版**：收尾时虚拟机连不上；那边标题栏的做法没有变，只有侧栏那一列的颜色变了。
- **macOS 26 上原有的 6 处测试失败**（上表两行）：`main` 上就有，不在这条分支上修。
- **侧栏分组**：截图里也有，0056 已定另写提案。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-27 | Created as Draft | 用户给出第三方 App 的设置窗口截图，要求加着色样式与类似账户的入口 |
| 2026-12-27 | 方案由用户在对话里确认 | 用户选定：由库提供行组件；写完提案直接实现，不推送 |
| 2026-12-27 | 可选工序 | 只做了小实验（侧栏与标题栏能否同色）；其余没用 |
| 2026-12-27 | 不逆向参照的 App | 用户定，只照截图做 |
| 2026-12-27 | 工具栏样式用窗口底色加透明标题栏 | 否了照玻璃让内容铺到标题栏下面：macOS 26 上标题栏是灰带 |
| 2026-12-27 | 换底色不重建页面 | 原先切换系统底色时页面重建，窗口先高 24 点再缩回；而「开关主题」正是在设置窗口里做的，所以在库自己的窗口里改成始终同一个视图 |
| 2026-12-27 | 侧栏样式的标题栏加同色条 | 否了只设透明标题栏：滚动的内容会和标题叠字 |
| 2026-12-27 | `AGENTS.md` 不加条目 | 没有会静默出错、又影响其他组件的规则，原因与坑都在指南里 |
| 2026-12-27 | 提案由实现者自审 | 用户没有要求派 subagent，按流程降级 |
| 2026-12-27 | 开始实现 | — |
| 2026-12-27 | 实现完成 | 待用户看过后收尾 |
| 2026-12-27 | 推送功能分支 | 用户同意，为了在 MacBook 上跑 macOS 27 的测试；`main` 未动 |
| 2026-12-28 | 侧栏由库推算成略浅的一种 | 用户看过后定：参照的 App 两列颜色不同，一般侧栏更浅，且应由库处理；否了整窗一种颜色 |
| 2026-12-28 | 在感知亮度上加固定步长 | 否了混入固定比例的白色：深色上明显，浅色上看不出 |
| 2026-12-28 | 标题栏的同色条只盖内容列 | 盖满整宽会把侧栏上方也变成页面色；scene 的侧栏样式随之不用 `toolbarBackground`，它整条只能一种颜色 |
| 2026-12-28 | 示例加预设颜色与取色器 | 用户要求 |
| 2026-12-28 | Implemented | 用户看过后收尾，合进 `main`，编号 0057。使用指南已同批更新，原因与坑都写在指南里，不另写实现说明；没有新术语；插件 skill 不讲设置窗口的界面，不用改 |
