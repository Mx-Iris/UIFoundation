# 0056 - 设置窗口的玻璃样式

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-26
- **最后更新**: 2026-12-26
- **所属愿景**: 无
- **关联提案**: [0007](0007-settings-scene.md)（`SettingsScene`）、[0008](0008-top-level-settings-configuration.md)（`SettingsConfiguration`）、[0047](0047-settings-toolbar-style.md)（工具栏标签样式）、[0053](0053-sidebar-plain-symbol-tint.md)（侧栏单色图标的着色）
- **实现分支 / PR**: `feature/settings-glass-background`
- **配套文档**: 使用指南 [`SettingsWindow.md`](../SettingsWindow.md) 的「Glass background」一节
- **网页版**: 同目录同名的 `.html`

## 摘要

设置窗口多一种玻璃外观：整个窗口是一块毛玻璃，桌面与后面的窗口模糊地透出来，设置项的卡片浮在上面，侧栏与内容只隔一条细线。宿主只改 `SettingsConfiguration` 的 `background` 一个属性，页面代码不用改。提供通透与沉稳两档，侧栏、工具栏标签两种样式和三个入口都支持。默认外观不变。

## 动机

- **现在只有不透明的底色。** 详情区的底色由分组 `Form` 自己画，窗口也有系统的窗口底色，宿主没有任何参数能让它透出背后的内容（`SettingsConfiguration` 的八个属性里没有一个管底色，`Sources/UIFoundationSettingsUI/SettingsConfiguration.swift:12`）。
- **宿主自己加很容易只做对一半。** 在页面上写 `.scrollContentBackground(.hidden)` 后，页内跳转出来的子页面会变回不透明；工具栏样式的标题栏仍是一条实心的色带（见前期调研）。这些都要改到库内部的视图层级才能解决。
- **已有同类 App 在用这种外观。** 用户给出两个第三方 App 的设置窗口截图作参照：整窗半透明、侧栏贴边、卡片只有很淡的填充。

## 前期调研

### 现状代码

- 侧栏样式的内容是 `NavigationSplitView`（`SettingsRootView.swift:121`），窗口带 `.fullSizeContentView`（`SettingsWindowController.swift:84`）。
- 工具栏样式有两套实现：窗口控制器用 `SettingsTabViewController : NSTabViewController`，窗口不带 `.fullSizeContentView`；scene 与嵌入用 `TabView`（`SettingsRootView.swift:172`）。两套共用 `SettingsToolbarPage` 包装每一页。
- 侧栏的行在两处：`SettingsSidebarPageList` 与 `SettingsSearchResultsList`。
- 下游 XCOrganizer、LocalizationStudio、ReverseEngineeringToolbox、RuntimeViewer、LyricsX 的设置页几乎都写 `SettingsForm`，也有直接写 `Form` 的（RuntimeViewer 的 `ThemeSettingsView.swift`）。

### 系统提供的能力

- `NSGlassEffectView`（macOS 26 起）是 Liquid Glass 控件，`style` 有 `.regular`、`.clear` 两种。
- `NSVisualEffectView` 的 `.behindWindow` 混合方式（macOS 10.10 起）模糊窗口背后的内容，`.hudWindow`、`.underWindowBackground` 两种材质 macOS 10.14 起可用。
- SwiftUI 的 `containerBackground(_:for: .window)` 要 macOS 15，`scrollContentBackground(_:)` 要 macOS 13，`listItemTint(_:)` 要 macOS 11。

### 验证过什么

环境是 macOS 27.2.1（26B131）、Xcode 27.2，另在 macOS 26.6.2 虚拟机上复验。代码在 `/tmp/spikes/settings-glass/`，没有用到项目代码，所以没有建分支。截图用 ScreenCaptureKit 截整块区域并排除其他 App：按窗口截的图里，窗口背后的模糊是一块死灰，不能用来判断。

- **小实验：整窗用哪种底材**
  - 做法：同一个设置界面换八种底材，各截深浅外观。
  - 结论：`NSGlassEffectView.regular` 铺满整窗时模糊半径小，壁纸的条纹清晰可见，文字难认；`.clear` 更不能用。`NSVisualEffectView` 的 `.hudWindow` 与参照截图几乎一致，`.underWindowBackground` 更均匀、文字更清楚。SwiftUI 的 `containerBackground(.thinMaterial, for: .window)` 在自建窗口里完全不透。
  - 证据：`batch.sh dark.list`、`light.list` → `out/sheet-dark.png`、`out/sheet-light.png`，其中 `d-thin`、`d-ultrathin` 是实心的。
- **小实验：要不要改窗口本身**
  - 做法：一版把窗口设成 `isOpaque = false` 并往窗口框架里插视图，一版只把 `.behindWindow` 视图当作根视图的背景。
  - 结论：两版画面相同，后一版窗口仍是 `isOpaque = true`，不必碰窗口。放进 `containerBackground(for: .window)` 则不显示。
  - 证据：`p-inline.txt` → `opaque=true`，`out/sheet-polish.png` 左上与右上。
- **小实验：侧栏样式下页面底色在哪一层去掉**
  - 做法：页面是 `NavigationStack`，分别在详情区内、分栏容器外设置，再跳到子页面截图。
  - 结论：设在详情区内时，根页面透、子页面不透；自定义环境值也传不到子页面。设在 `NavigationSplitView` 外面，根页面、子页面、普通 `Form` 都透，页内 `TextEditor` 自己的底色还在。
  - 证据：`t-plainform-push`、`u-settingsform-push` 不透；`v-hidden`、`v-hidden-push` 都透（`out/sheet-push.png`）。
- **小实验：工具栏样式**
  - 做法：窗口控制器一侧用带高度上限的页面布局，对比窗口带与不带 `.fullSizeContentView`；scene 一侧用 `NSHostingSceneRepresentation` 打开。
  - 结论一：不带 `.fullSizeContentView` 时标题栏是一条实心色带；带上后整窗都透，窗口高度一分不差。底材视图放在标签视图下面，切换标签后仍在。
  - 结论二：scene 里 `TabView` 会重置外层的 `scrollContentBackground`，必须设在每一页上。
  - 证据：`s-tabs` 与 `s-tabs-full` 的窗口都是 `530.0, 531.0`，内容区都是 `530.0, 443.0`；`x-switch.txt` → `subviews=["NSVisualEffectView …", "NSTabView …"]`；`x-scenetabs-outer` 不透。
- **小实验：侧栏图标的单色**
  - 结论：`.listItemTint(.monochrome)` 挂在 `List` 上不起作用，挂在每一行上才生效。
  - 证据：`p-hud-groups`（挂在列表上，仍是强调色）与 `q-hud`（挂在行上，单色）。
- **系统之间的差别**
  - macOS 27 的侧栏贴边、与内容隔一条细线，和参照截图一样；macOS 26 的侧栏是系统画的浮起圆角块。两者在玻璃底材上都正常（`out/sheet-vm.png`）。
  - 标题栏下沿有一条很淡的分界，是系统的滚动边缘效果；`scrollEdgeEffectStyle(.soft)` 与默认值看不出差别（`out/sheet-edge.png`）。
- **工具栏样式里选中标签的对比度**
  - 选中标签由系统画成强调色。强调色跟随壁纸时会取到与玻璃相近的颜色，深色外观下几乎看不清；换成蓝色就清楚（`out/sheet-accent.png`）。侧栏样式没有这个问题。
- **推测，没有验证**
  - macOS 14、15 上的样子。用到的接口都在 macOS 14 以内，但没有可用的机器。

## 提议方案

**一个开关，三个取值。** `SettingsConfiguration` 新增 `background`，与 `style` 互相独立：`style` 管怎么在页面间切换，`background` 管窗口的底色。窗口控制器在创建时读一次；scene 与嵌入的 `SettingsRootView` 每次更新都用传入的值。

- `.standard`：现状，默认值。
- `.glass`：通透的一档，壁纸的颜色和明暗透得多。
- `.thickGlass`：沉稳的一档，透得少，深浅外观下文字都更清楚。命名照 SwiftUI `Material` 的 `thick`。

**底材用系统毛玻璃，不用 Liquid Glass 控件。** `NSVisualEffectView` 以 `.behindWindow` 混合，`.glass` 取 `.hudWindow`，`.thickGlass` 取 `.underWindowBackground`。它是界面最底下的一层，窗口仍是普通的不透明窗口，不改 `isOpaque` 与 `backgroundColor`。工具栏按钮、侧栏、开关的玻璃照旧由系统画。底材在窗口失去焦点时保持透明，和系统侧栏的表现一致；打开「减弱透明度」时由系统画成不透明。

**去掉页面底色的位置按样式定。**

- 侧栏样式：设在 `NavigationSplitView` 外面，页内跳转出来的子页面才会一起透。
- 工具栏样式：设在每一页的 `SettingsToolbarPage` 上，因为 `TabView` 会重置外层的设置。

因此 `SettingsForm` 不用改，页面写的是 `SettingsForm`、`Form` 还是 `List` 都有效。

**工具栏样式的窗口让内容铺到标题栏下面。** 窗口控制器在玻璃底色时给窗口加 `.fullSizeContentView`，底材放在标签视图下面；窗口按页伸缩的规则与位置记忆不变。scene 的窗口本来就有这个标志。macOS 27 上标题栏与页面连成一片；macOS 26 上系统仍把标题栏画成实心色带，保留它，因为标题栏一透明，滚动的长页面就会和标题、标签叠在一起。

**玻璃底色的工具栏页面高度取整，并填满窗口的余量。** 内容铺到工具栏下面之后，页面必须正好接上标题栏：页面高度带小数时，macOS 26 会无休止地调整窗口、重新布局，窗口一打开就卡死；macOS 27 上页面会居中在余量里、碰不到标题栏，标题栏随即变成实心。所以页面高度向上取整，并接受最多 16 点的余量（scene 的窗口偶尔会比页面高 8 点）。`.standard` 不变。

**窗口控制器在显示前先布局一次。** 否则玻璃底色的工具栏窗口打开时高 8 点，约 80 毫秒后才缩回去。

**侧栏图标在玻璃上用单色。** 没指定颜色的 `.plainSymbol` 图标在玻璃底色时画成单色，和参照截图一致；指定了 `tint` 的不变；带底色方块的，方块底色不变，里面没有自己颜色的符号也跟着变成中性色。`.standard` 时仍按 0053 用强调色。

**选中行跟随系统。** 侧栏有焦点时是强调色，没有焦点时是灰色，库不干预。

**嵌入别处的 `SettingsRootView`** 同样支持：底材只铺满它自己的范围，不伸到旁边宿主自己的侧栏下面，在宿主窗口里透出的也是窗口背后的内容。

**不在表单里的 `TextEditor` 会失去底色**：去底色作用在页面最外层的滚动视图上，有表单时是表单，没有时就是编辑框自己。页面写 `.scrollContentBackground(.visible)` 可以要回来，指南里写明。

### 非目标

- **侧栏分组标题**：与底色无关，还牵涉搜索结果、工具栏样式和 iOS 列表怎么显示，另写一份提案。
- **带描边方框的图标**（第一张参照截图的样式）：那是一种新的图标形状，没有宿主需要。
- **整窗用 `NSGlassEffectView`**：实验里文字难认；它适合浮在内容上的小块控件。
- **宿主自选任意材质或自定义底图**：两档够用，开放材质就要替每一种保证可读性。
- **窗口控制器运行中切换底色**：与 `style` 一样在创建时读一次，宿主重建窗口即可。
- **去掉标题栏下的淡分界、改工具栏选中标签的颜色**：都由系统画，没有公开接口能只改这一点。
- **iOS、Mac Catalyst、visionOS**：那里没有 `SettingsConfiguration`，也没有「窗口背后」。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Sources/UIFoundationSettingsUI/SettingsConfiguration.swift` · `SettingsConfiguration`，新增嵌套 `Background` | 修改 | 加 `background` 属性与 `init` 参数、三个静态取值、内部 `material` | 唯一的开关 | 1 |
| `Sources/UIFoundationSettingsUI/SettingsBackground.swift` · `SettingsBackgroundMaterial` 与三个内部修饰符 | 新增 | 底材视图；铺底材、去页面底色、图标单色 | 两种样式与三个入口共用 | 2 |
| `Sources/UIFoundationSettingsUI/SettingsRootView.swift` · `SettingsRootView`、`SettingsSidebarPageList`、`SettingsSearchResultsList`、`SettingsToolbarTabView` | 修改 | 侧栏分支在分栏容器外去底色；最外层铺底材；侧栏的行按底色着色 | 侧栏样式，以及 scene 与嵌入的入口 | 2、3 |
| `Sources/UIFoundationSettingsUI/SettingsToolbarPage.swift` · `SettingsToolbarPage`、`SettingsToolbarPageHeightLayout` | 修改 | 接收 `background`，在页面上去底色；布局加 `fillsWindow`：高度取整、填满窗口余量 | `TabView` 会重置外层设置；页面要正好接上标题栏 | 3 |
| `Sources/UIFoundationSettingsUI/SettingsTabViewController.swift` · `SettingsTabViewController` | 修改 | 玻璃底色时在标签视图下面放底材 | 窗口控制器那套工具栏样式 | 3 |
| `Sources/UIFoundationSettingsUI/SettingsWindowController.swift` · `styleMask(for:)` | 修改 | 参数改为整个配置；玻璃加工具栏时带 `.fullSizeContentView`，显示前先布局一次 | 标题栏与页面连成一片；打开时高度不跳 | 3 |
| `Tests/UIFoundationTests/Settings/SettingsConfigurationTests.swift` | 修改 | 默认值、三个取值与材质的对应 | 步骤 1 的行为 | 1 |
| `Tests/UIFoundationTests/Settings/SettingsBackgroundTests.swift` | 新增 | 两种样式、窗口控制器与嵌入：底材的有无、材质、范围；页面底色 | 步骤 2、3 的行为 | 2、3 |
| `Tests/UIFoundationTests/Settings/SettingsPageIconTests.swift` | 修改 | 带颜色的图标在玻璃上不变 | 步骤 2 的行为 | 2 |
| `Tests/UIFoundationTests/Settings/SettingsWindowChromeTests.swift`、`SettingsNavigationControlsTests.swift` | 修改 | 侧栏宽度、禁止折叠、工具栏项在玻璃底色下也跑一遍 | 步骤 2 的行为 | 2 |
| `Tests/UIFoundationTests/Settings/SettingsToolbarPageTests.swift` | 修改 | 玻璃底色的页面高度取整、填满余量 | 步骤 3 的行为 | 3 |
| `Tests/UIFoundationTests/Settings/SettingsWindowFrameRestorationTests.swift` | 修改 | 位置恢复在玻璃底色下也跑一遍 | 步骤 3 的行为 | 3 |
| `Tests/UIFoundationTests/Settings/SettingsToolbarWindowTests.swift` | 修改 | 玻璃底色下窗口高度、打开时的高度、标题与切换标签不变 | 步骤 3 的行为 | 3 |
| `Tests/UIFoundationTests/Settings/SettingsSceneTests.swift` | 修改 | 玻璃底色的 scene：底材铺满窗口 | 步骤 3 的行为 | 3 |
| `Tests/UIFoundationTests/MainMenuTests.swift` | 修改 | 重建 Windows 菜单的测试不再受别的套件开着的窗口影响 | 新的窗口测试让它更容易失败 | 3 |
| `UIFoundationExample-macOS/UIFoundationExample-macOS/Demos/SettingsDemoViewController.swift` | 修改 | 样式控件旁加「Standard / Glass / Thick Glass」 | 演示 | 4 |
| `UIFoundationExample-macOS/UIFoundationExample-macOS/Demos/SettingsSceneRepresentationDemoViewController.swift` · `SettingsSceneRepresentationExample` | 修改 | 读启动参数 `-SettingsSceneBackground glass` 或 `thickGlass` | scene 在启动时注册，只能这样选 | 4 |
| `Documentations/SettingsWindow.md` | 修改 | 新增「Glass background」一节；§4 的配置示例；写明去底色的两个位置不能挪；§8 的测试说明 | 指南与行为同批 | 5 |
| `Documentations/README.md` | 修改 | 设置窗口那一条提到玻璃底色 | 索引 | 5 |
| `Documentations/Evolutions/README.md` | 修改 | 登记本提案 | 索引 | 5 |

## 架构图

改了什么：

```text
SettingsConfiguration
  title, style, contentWidth, minimumContentHeight, sidebarWidth, sidebarIconSize, ...
+ background: Background                 .standard (default) | .glass | .thickGlass
+   Background.material (internal)       nil | .hudWindow | .underWindowBackground

+ SettingsBackground.swift (internal)
+   SettingsBackgroundMaterial           NSViewRepresentable -> NSVisualEffectView, .behindWindow, .active
+   View.settingsBackground(_:)          material behind the view, top and bottom safe area ignored
+   View.settingsPageBackgroundRemoved(for:)   scrollContentBackground(.hidden)
+   View.settingsSidebarIconTint(for:)         listItemTint(.monochrome), per row

SettingsRootView.body
~ + settingsBackground                   outermost: window controller (sidebar), scene, embedded
    .sidebar
~     + settingsPageBackgroundRemoved    OUTSIDE NavigationSplitView, or pushed pages stay opaque
      NavigationSplitView
        SettingsSidebar
~         SettingsSidebarPageList        rows + settingsSidebarIconTint
~         SettingsSearchResultsList      rows + settingsSidebarIconTint
        SettingsDetailPane               (unchanged)
    .toolbar
~     SettingsToolbarTabView
~       SettingsToolbarPage              + settingsPageBackgroundRemoved, on each page
~         SettingsToolbarPageHeightLayout  + fillsWindow on glass: whole points, takes up to 16 pt left over

SettingsWindowController
~ styleMask(for: configuration)          .toolbar + glass -> + .fullSizeContentView
~ installToolbarContent()                glass -> + layoutIfNeeded() before the window shows
    .toolbar -> SettingsTabViewController : NSTabViewController
+                 NSVisualEffectView     below the tab view
~                 SettingsToolbarPage    + settingsPageBackgroundRemoved
```

玻璃底色下一个窗口从后到前的层次：

```text
desktop and other windows
  NSVisualEffectView (.behindWindow)      blurs what is behind the window
    sidebar: system glass                 drawn by NavigationSplitView, unchanged
    page: Form without its background
      section cards                       the system's translucent fill, unchanged
        controls, text
    title bar and toolbar                 system glass controls, unchanged
```

## 界面原型图

侧栏样式（macOS 27；macOS 26 的侧栏是浮起的圆角块）：

```text
┌─ SettingsWindow : NSWindow ────────────────────────────────────────────────┐
│ ~ whole window: SettingsBackgroundMaterial (NSVisualEffectView)            │
│ ● ● ●                 │ [< | >]  General            <- current page title  │
│ [search field]        │                                                    │
│ ~ (gear) General      │ Section title                                      │
│   (brush) Appearance  │ ┌ card : Form section ───────────────────────────┐ │
│   (text) Editor       │ │ One-click open                          [ on ] │ │
│   (arrow) Updates     │ │ Default zoom                           Auto ^v │ │
│                       │ └────────────────────────────────────────────────┘ │
│   ~ untinted icons    │ ~ no page background between the cards             │
│     are monochrome    │                                                    │
└───────────────────────┴────────────────────────────────────────────────────┘
```

工具栏样式：

```text
┌─ ~ SettingsWindow : NSWindow      + .fullSizeContentView ────────────────────┐
│ + whole window, title bar included: NSVisualEffectView                       │
│ ● ● ●                          General                                       │
│        [gear General] [brush Appearance] [text Editor] [arrow Updates]       │
│ ┌ ~ SettingsToolbarPage ────────────────────────────────────────────────┐    │
│ │ the host's page; ~ its scroll background removed                       │    │
│ └────────────────────────────────────────────────────────────────────────┘    │
└──────────────────────────────────────────────────────────────────────────────┘
```

层级：

```text
  SettingsWindowController : XiblessWindowController<SettingsWindow>
    SettingsWindow : NSWindow
      NSHostingController                         sidebar style
~       SettingsRootView : View
+         SettingsBackgroundMaterial -> NSVisualEffectView
          NavigationSplitView
            SettingsSidebar
              List                                selection: SettingsNavigator.currentPageID
~               Label + SettingsPageIcon          listItemTint(.monochrome) on glass
            SettingsDetailPane
              page content : Form
~     SettingsTabViewController : NSTabViewController      toolbar style
+       NSVisualEffectView
        NSTabView
          NSHostingController × pages
~           SettingsToolbarPage : View
```

## 详细设计

公开接口只有配置里的这些：

```swift
extension SettingsConfiguration {
    /// What the settings window is drawn on.
    ///
    /// ```swift
    /// SettingsWindowController(configuration: SettingsConfiguration(background: .glass)) {
    ///     SettingsPage("General", symbol: "gearshape") { GeneralPage() }
    /// }
    /// ```
    public struct Background: Hashable, Sendable {
        /// The system's opaque window background. The default.
        public static let standard = Background(kind: .standard)

        /// One sheet of frosted glass under the whole window: the desktop and the windows behind
        /// show through, blurred.
        public static let glass = Background(kind: .glass)

        /// Like ``glass``, but less shows through, so text stays clearer over a busy desktop.
        public static let thickGlass = Background(kind: .thickGlass)

        enum Kind: Hashable, Sendable {
            case standard
            case glass
            case thickGlass
        }

        let kind: Kind

        /// The material behind the window's content, or `nil` for the opaque background.
        var material: NSVisualEffectView.Material? {
            switch kind {
            case .standard: nil
            case .glass: .hudWindow
            case .thickGlass: .underWindowBackground
            }
        }
    }
}

public struct SettingsConfiguration {
    /// What the window is drawn on, in either style.
    public var background: Background

    public init(
        title: String = "Settings",
        style: Style = .sidebar,
        background: Background = .standard,
        contentWidth: CGFloat = 715,
        minimumContentHeight: CGFloat = 400,
        sidebarWidth: CGFloat = 185,
        sidebarIconSize: CGFloat = 20,
        showsNavigationControls: Bool = true,
        searchFieldVisibility: Visibility = .automatic
    )
}
```

用静态成员的 struct 而不是 enum，与 `Style` 一致，以后加一档不会破坏宿主的 `switch`。

内部的底材与修饰符：

```swift
@available(macOS 14.0, *)
struct SettingsBackgroundMaterial: NSViewRepresentable {
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        Self.makeEffectView(material: material)
    }

    func updateNSView(_ effectView: NSVisualEffectView, context: Context) {
        effectView.material = material
    }

    /// Shared with `SettingsTabViewController`, which hosts it directly.
    @MainActor
    static func makeEffectView(material: NSVisualEffectView.Material) -> NSVisualEffectView {
        let effectView = NSVisualEffectView()
        effectView.material = material
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        return effectView
    }
}

@available(macOS 14.0, *)
extension View {
    @ViewBuilder
    func settingsBackground(_ background: SettingsConfiguration.Background) -> some View {
        if let material = background.material {
            self.background {
                SettingsBackgroundMaterial(material: material)
                    .ignoresSafeArea(edges: .vertical)
                    .accessibilityHidden(true)
            }
        } else {
            self
        }
    }

    @ViewBuilder
    func settingsPageBackgroundRemoved(for background: SettingsConfiguration.Background) -> some View {
        if background.material == nil {
            self
        } else {
            scrollContentBackground(.hidden)
        }
    }

    func settingsSidebarIconTint(for background: SettingsConfiguration.Background) -> some View {
        listItemTint(background.material == nil ? nil : .monochrome)
    }
}
```

工具栏页面的高度规则（`SettingsToolbarPageHeightLayout.sizeThatFits`）：

```swift
let pageHeight = min(idealSize.height, maximumHeight)
guard fillsWindow else { return CGSize(width: idealSize.width, height: pageHeight) }

let wholeHeight = pageHeight.rounded(.up)
if let proposedHeight = proposal.height,
   proposedHeight > wholeHeight, proposedHeight <= wholeHeight + Self.windowLeftover {
    return CGSize(width: idealSize.width, height: proposedHeight)
}
return CGSize(width: idealSize.width, height: wholeHeight)
```

- **`.standard` 走原样返回的分支**，不写 `scrollContentBackground(.automatic)`：嵌入的宿主可能在外面设过这个值，写了会盖掉它。
- **`listItemTint(nil)`** 表示沿用继承来的着色，所以 `.standard` 时行为不变。
- **`if` 分支只在标准底色与玻璃之间切换时换边**：scene 与嵌入的 `SettingsRootView` 传入的值变了才会发生，那时内容重建、页面的 `@State` 从头开始，指南里写明。
- **`SettingsTabViewController`** 在 `viewDidLoad` 把底材加到 `view` 里、标签视图下面，随 `view` 的大小伸缩。
- **`restoreFrameOrCenter()` 不改**：带 `.fullSizeContentView` 时内容尺寸等于窗口尺寸，取尺寸与设尺寸用的是同一套换算。

## 影响

### 源码兼容性（source compatibility）

纯新增。`init` 中间多一个带默认值的参数，按标签调用的现有代码照常编译。

### 下游影响

本仓库内只动 `UIFoundationSettingsUI` 与示例 App。

下游不改代码就没有变化：RuntimeViewer、XCOrganizer、LocalizationStudio、ReverseEngineeringToolbox、LookInside、LyricsX 都经 `SettingsConfiguration` 接入，默认值仍是不透明底色。想用玻璃的宿主加一个参数；页面里自己画了不透明底色的，那一块照样不透。

### 文档与示例

- 发 `0.58.0`，发布说明写一句：设置窗口可用 `SettingsConfiguration(background: .glass)` 换成毛玻璃底色。
- 随库插件的两个 skill 不讲设置窗口的配置（检索 `SettingsConfiguration` 没有结果），不用改，插件版本不动。

## 落地步骤

验收程序在 `/tmp/spikes/settings-glass/real/`：把本分支 `Sources/UIFoundationSettingsUI` 的源文件和一个主程序直接编成一个可执行文件（去掉两个依赖设置存储的文件与日志宏），把真实的 `SettingsWindowController`、`SettingsScene`、嵌入的 `SettingsRootView` 开在最底层，再用实验里的截图工具截图。对着 `main` 的源文件另编一份作基线。不进仓库。

1. **配置多一个 `background`** —— 改动地图里 `SettingsConfiguration.swift`、`SettingsConfigurationTests.swift`
   - 依赖：无
   - 行为：
     - 不写 `background` 时是 `.standard`
     - 三个取值互不相等
     - `.standard` 没有材质，`.glass` 对应 `.hudWindow`，`.thickGlass` 对应 `.underWindowBackground`
   - 验收：只有单元测试：`SettingsConfigurationTests` → 退出码 0，末尾有汇总行
   - 证据：MacBook 上 `swift test --traits Settings --filter Settings` → `SEGMENT settings exit 0`，`Test run with 291 tests in 28 suites passed`，含 `SettingsConfigurationTests`

2. **侧栏样式的玻璃底色** —— `SettingsBackground.swift`、`SettingsRootView.swift` 的侧栏部分、`SettingsBackgroundTests.swift`
   - 依赖：步骤 1
   - 行为：
     - `.standard` 的窗口里没有铺满窗口的底材
     - `.glass` 的窗口有且只有一层铺满窗口的底材，标题栏后面也有
     - `.thickGlass` 用另一种材质
     - 写 `SettingsForm` 与写 `Form` 的页面都没有自己的底色
     - 页内跳转出来的子页面也没有底色
     - 页面里的 `TextEditor` 保留自己的底色
     - 没指定颜色的 `.plainSymbol` 图标在玻璃上是单色，在 `.standard` 上不变（颜色由系统合成时才上，进程内渲染一律是灰的，只能截图看）
     - 指定了 `tint` 的图标与方块图标的底色在玻璃上不变
     - 搜索结果列表的图标与页面列表一致
     - 侧栏宽度、禁止折叠与后退 / 前进按钮不受影响
   - 验收：验收程序截 `.glass`、`.thickGlass` 的深浅外观、滚动到一半、跳到子页面、搜索中 → 与 `玻璃样式对比.png` 的观感一致；`.standard` 与改动前逐像素相同
   - 证据：同一次运行里 `SettingsBackgroundTests`、`SettingsWindowChromeTests` 全过。截图 `a2-*`（八张）：两档深浅外观、滚动、子页面、搜索、普通 `Form` 都透，无色图标在页面列表与搜索结果里都是单色
   - 证据：`.standard` 与 `main` 比对：详情区与工具栏逐像素相同；系统侧栏玻璃自己会在两种状态间波动，`main` 与 `main` 之间也一样，同状态的两张差 0

3. **工具栏样式的玻璃底色** —— `SettingsToolbarPage.swift`、`SettingsTabViewController.swift`、`SettingsWindowController.swift`、`SettingsRootView.swift` 的 `SettingsToolbarTabView`，以及三个测试文件
   - 依赖：步骤 2
   - 行为：
     - 玻璃底色的窗口控制器窗口带 `.fullSizeContentView`，`.standard` 不带
     - 底材铺满整个窗口，切换标签后仍在标签视图下面
     - 每一页的窗口高度与 `.standard` 相同，窗口一出现就是这个高度
     - 页面高度是整数点，并填满窗口的余量；窗口在 macOS 26 上能打开
     - 窗口标题、与 navigator 的同步、位置恢复与 `.standard` 相同
     - scene 的窗口同样被底材铺满，每一页都没有自己的底色
   - 验收：验收程序截窗口控制器与 scene，各切换一次标签 → macOS 27 上标题栏与页面连成一片，没有实心色带；打印的窗口高度与 `.standard` 相等
   - 证据：`a3-*` 与 `vm-tabs*`：窗口高度两种底色都是 715 与 510；macOS 27 上标题栏与页面连成一片，窗口控制器与 scene 相同
   - 证据：修复前 macOS 26 上窗口控制器打开即卡死（采样停在 `_changeWindowFrameFromConstraintsIfNecessary`），取整后行高 40、40.25、40.5、40.75 四种页面在窗口控制器与 scene 里都能打开

C1. **检查点：两种样式、三个入口都能用** —— 依赖：步骤 2、3
   - 验收：在 macOS 27 与 macOS 26 虚拟机上，用验收程序各截一遍 `.glass` 的侧栏窗口、工具栏窗口、scene、嵌入面板 → 都透出背后内容、文字可读；完整测试按既有的分段方式跑完，每段都有汇总行
   - 证据：macOS 27.2.1 与 26.6.2 各截侧栏窗口、工具栏窗口、scene 两种样式、嵌入面板，都透、文字可读；「减弱透明度」在 26.6.2 上变成不透明
   - 证据：全 trait 分四段跑完，每段有汇总行，结果见「实测结果」

4. **示例 App** —— 两个 demo 文件
   - 依赖：步骤 3
   - 行为：
     - 切换底色时，已经打开的设置窗口关掉并以新底色重开
     - 启动参数 `-SettingsSceneBackground glass` 让 scene 用玻璃底色，不传时是 `.standard`
   - 验收：从名为 `UIFoundation` 的副本目录构建示例 App → 退出码 0。要你看：在示例 App 里切换三种底色、点选侧栏、打开「减弱透明度」
   - 证据：`xcodebuild … build` → `** BUILD SUCCEEDED **`，退出码 0（依赖的处理见「实测结果」）。要你看：在示例 App 里切换三种底色、点选侧栏、滚动工具栏样式的长页面

5. **文档** —— `SettingsWindow.md`、`Documentations/README.md`、`Evolutions/README.md`
   - 依赖：步骤 4
   - 行为：
     - 指南写明三个取值、各系统版本上的样子、三个入口的差别
     - 指南写明工具栏样式里暗色强调色的选中标签可能看不清
     - 指南写明去底色的两个位置为什么不能挪
   - 验收：指南里的示例代码逐段放进验收程序编译 → 退出码 0
   - 证据：指南的配置示例、`.glass` 示例与 `TextEditor` 写法放进真实源文件一起类型检查，0 个错误

## 实测结果

最终代码在 MacBook Pro（macOS 27.2.1、Xcode 27.2）上的验证：

| 跑了什么 | 结果 |
|---|---|
| `Settings` trait，设置相关的 28 个套件 | 291 个测试全过 |
| 全 trait，四段合计 | 除下面一条外全过；最大的一段 983 个测试、121 个套件 |
| `QuickActionBarPresentationTests` 第 35 行 | 失败，同一台机器上的 `main` 也失败在同一行，与本提案无关 |
| 示例 App | 编译成功。上游 `swift-tree-sitter` 删掉了 0.25 版的标签，任何分支都解析不了依赖，所以在临时副本里把它钉在原来 0.25.0 的提交上再编，仓库里没有改 |

默认外观与 `main` 比对：窗口控制器的工具栏样式、scene 的工具栏样式逐像素相同；侧栏样式的差异只在系统侧栏玻璃的范围内，`main` 自己两次截图也有同样的波动。

与预期不符的三处，都在验收里才发现，已改进正文：工具栏页面高度带小数时 macOS 26 卡死、macOS 27 标题栏变实心；玻璃窗口打开时先高 8 点再缩回；macOS 26 的工具栏样式标题栏始终是实心的。

没做的验证：macOS 14、15 上没有看过；工具栏样式长页面只看过静止的滚动位置，没有看过滚动过程。

## 后续项

- **标准底色下方块图标里的符号被侧栏染成强调色**：`main` 上就有，与玻璃无关，验收截图时看到，没有顺手改。
- **侧栏分组标题**：用户已定另写一份提案，排在本提案之后。
- **macOS 14、15 的实际观感**：没有可用的机器，等有宿主在这两个系统上启用时再看。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-26 | Created as Draft | 用户给出两个第三方 App 的设置窗口截图，要求设置窗口增加同类的玻璃样式 |
| 2026-12-26 | 可选工序 | 用了带验收、做小实验，没用独立方案对比 |
| 2026-12-26 | 底材用系统毛玻璃 | 否了整窗 `NSGlassEffectView`：壁纸纹理太清楚，文字难认；否了 SwiftUI `containerBackground`：要 macOS 15，在自建窗口里不透 |
| 2026-12-26 | 通透与沉稳两档都提供 | 用户看过截图后定；通透一档命名为 `.glass`，沉稳一档为 `.thickGlass` |
| 2026-12-26 | 侧栏分组另起提案 | 用户定；分组与底色无关 |
| 2026-12-26 | 底色与 `style` 分成两个属性 | 否了把玻璃做成第三种 `style`：那样工具栏样式就用不上玻璃 |
| 2026-12-26 | 玻璃上的无色图标用单色 | 与参照截图一致；`.standard` 仍按 0053 用强调色 |
| 2026-12-26 | Accepted | 用户批准，开始实现；五步都在当前会话里做，照提案跑验收 |
| 2026-12-26 | 工具栏页面在玻璃上取整并填满余量 | 高度带小数时 macOS 26 打开窗口即卡死，macOS 27 标题栏变实心；否了让底材超出内容铺满窗口：标题栏自己仍画实心底 |
| 2026-12-26 | macOS 26 的工具栏样式保留实心标题栏 | 否了 `titlebarAppearsTransparent`：滚动的内容会和标题、标签叠在一起 |
| 2026-12-26 | 嵌入面板的底材只向上下伸出 | 审查发现它会伸到宿主自己的侧栏下面，实测成立 |
| 2026-12-26 | 侧栏图标的单色只靠截图验收 | 颜色由系统合成时才上，测试进程里渲染不出来，图层也看不出差别 |
| 2026-12-26 | `MainMenuTests` 随这次一起改 | 它断言 Windows 菜单只有一项，而 AppKit 会列出当时开着的窗口；新增的窗口测试让它更常撞上，改成主动开一个窗口、只核对分隔线以上 |
| 2026-12-26 | 实现完成 | 自审三轮，验收与测试见「实测结果」；待用户看过后收尾 |
| 2026-12-26 | Implemented | 用户看过后收尾，合进 `main`，编号 0056。使用指南已同批更新；原因与坑都写在指南里，不另写实现说明；没有新术语；插件 skill 不讲设置窗口的配置，不用改 |
