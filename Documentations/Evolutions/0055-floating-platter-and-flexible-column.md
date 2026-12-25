# 0055 - 浮动玻璃胶囊、富余列宽与可设粗细的分栏条

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-24
- **最后更新**: 2026-12-25
- **所属愿景**: 无
- **关联提案**: [`0054`](0054-reusable-appkit-widgets-and-scroll-pocket-layout.md)（上一批从应用里上移的通用控件）；AppKitPlus 的 `draft-unavailable-content-safe-area`、MachOKitUI 的 `draft-adopt-library-components`（同一次盘点的另外两份）
- **实现分支 / PR**: `feature/floating-platter-and-flexible-column`
- **配套文档**: [`FloatingPlatter.md`](../FloatingPlatter.md)、[`FlexibleColumnLayout.md`](../FlexibleColumnLayout.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

把几个应用各自手写的三样 AppKit 组件收进本库：浮在画布上的玻璃胶囊（含装几个胶囊、空白处放行点击的容器）、
把表格富余宽度交给指定一列的列宽布局、能直接设粗细和颜色的分栏视图。macOS 26 起胶囊是系统玻璃，更早的系统是半透明材质。
纯新增，已有接口与行为不变。

## 动机

同样的代码在几个应用里各有一份，而且每份都漏了别人踩过的坑：

- **浮动胶囊有四份**：RuntimeViewer 的 `FloatingPlatterView`（两处在用）、MachOKitUI 的 `MachOGlassPlatterView`、LookInside 的 `FloatingGlassBackgroundView`，以及本库 `QuickActionBar` 内部专用的那份。前三份的内容、圆角、旧系统的材质各写各的；只有 MachOKitUI 那份处理了「胶囊之间的空白要让画布收到点击和滚动」。
- **把富余宽度给一列**：MachOKitUI 写了 137 行才写对（用户拖过的宽度要保留、滚动条出现会改变可用宽度、AppKit 自己的三处自动调宽要关掉）。Machina、swift-disassembler、RunningApplicationKit 都用 `sizeLastColumnToFit()`，只能给最后一列，窗口变宽后也不会再调。
- **分栏条的粗细和颜色**：`NSSplitView` 只能靠子类改。MachOKitUI 与 LookInside 各写了一个子类。条加粗到 2 点以上时，收起一格之后 AppKit 仍留着那道空隙，这一条只有 MachOKitUI 补了。

## 前期调研

- **现状代码**
  - RuntimeViewer `next`：`RuntimeViewerPackages/Sources/RuntimeViewerUI/AppKit/FloatingPlatterView.swift`，`init(cornerRadius: CGFloat = 8)` 加 `contentView`；26 前用 `.hudWindow` 材质。用在词云的状态条与内容区的搜索结果，单独一块、由 Auto Layout 摆放，不需要容器。
  - MachOKitUI：`AppKitMachOGlassPlatterView.swift`（40 行）、`AppKitMachODependencyGraphControlsView.swift`（115 行，其中约一半是它自己的排布规则）、`AppKitMachOFlexibleColumnLayout.swift`（137 行）、`AppKitMachOHexCardView.swift:128`（分栏视图与控制器）。都有测试。
  - LookInside `main`：`LookInside/Dashboard/FloatingInspectorPanel.swift` 的 `FloatingGlassBackgroundView`（`.popover` 材质、只作背景、不接点击）；`LookInside/Base/SplitView.swift`（条粗 0，另有首次布局回调）。
- **系统接口**（macOS 27.2 SDK）
  - `NSGlassEffectView`：`contentView`、`cornerRadius`、`tintColor`、`style`，macOS 27 起有 `effectIsInteractive`。没有胶囊形状，圆角要自己按高度算。只有 `contentView` 里的内容保证画在玻璃里，由玻璃钉在四边。
  - `NSGlassEffectContainerView`：把几块玻璃一次画完；`spacing` 大于 0 时，离得近的会融在一起。
  - `NSSplitView.dividerThickness`、`dividerColor` 是只读属性，头文件写明「可以覆写来改变粗细」。Swift 允许子类把只读属性覆写成可读写。
- **AppKit 的三处自动调宽**（MachOKitUI 实测，macOS 27.2）：表格的 `columnAutoresizingStyle`、列的 `.autoresizingMask`（inset 样式的表格不论哪种方式都会收窄一次这样的列）、大纲视图的 `autoresizesOutlineColumn`。有一处开着，它改的宽度就会被当成用户拖的。
- **收起时的分栏条**：AppKit 只在条不超过 2 点时随收起的一格藏起它（MachOKitUI 实测，macOS 27.2）；更粗的要在 `splitView(_:shouldHideDividerAt:)` 里返回 `true`。
- **胶囊外的点击**：事件发给命中的视图，再沿父视图往上走，不会转给旁边的视图。容器盖在画布上面、与画布是兄弟，所以空白处必须让命中测试返回 `nil`；胶囊自己则要吃掉落在控件之间的点击，不然会漏给后面。
- **命名**：三个新名字在本库、AppKitPlus 与各下游里都不撞；RuntimeViewer 与 LookInside 的同名类在自己的模块里，会遮住本库的，不会编不过。

## 提议方案

- **`FloatingPlatterView`**：一块浮在内容上的板。macOS 26 起是玻璃，更早是材质。圆角有两种：固定值，或胶囊（随高度变，两端总是半圆）。大小由内容决定。落在板上的点击不会漏到后面。
- **`FloatingPlatterContainerView`**：盖在画布上，里面放几块板。板以外的地方，点击和滚动都归画布；几块玻璃一次画完，默认互不相融。板摆在哪由使用方用约束或 `frame` 决定，也可以继承它、在 `layout()` 里摆。
- **`FlexibleColumnLayout`**：给一张表指定一列，窗口、滚动条或列变化时，富余的宽度都归它，其余列不动。用户拖过这一列之后，从用户给的宽度起增减。装不下最小宽度时表格横向滚动。它自己关掉 AppKit 的三处自动调宽，使用方不用记。
- **`SplitView`**：`dividerThickness`、`dividerColor` 直接赋值。配本库的 `XiblessSplitViewController` 时，设过粗细的条随收起的一格一起消失。

### 非目标

- **胶囊的排布规则**（并排放不下就上下叠）：只有 MachOKitUI 的依赖图在用，留在那里。
- **`QuickActionBar` 内部的玻璃不换**：它的玻璃要逐帧变形、分出按钮，与静态的板不是一回事。
- **「挂分栏附件」的小工具与占位灰条**：目前只有 MachOKitUI 在用，等第二个使用方出现再定形状。
- **改 RuntimeViewer、LookInside、Machina 的代码**：发版后由各自决定何时换用。MachOKitUI 由同一次盘点的后续步骤换。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Sources/UIFoundationAppKit/Base/SplitView.swift` · `SplitView` | 新增 | 可设粗细与颜色的 `NSSplitView` | 免去每个应用各写子类 | 1 |
| `Sources/UIFoundationAppKit/Controller/XiblessSplitViewController.swift` | 修改 | 覆写 `splitView(_:shouldHideDividerAt:)`，只对设过粗细的 `SplitView` 返回 `true` | 粗条在收起后不留空隙 | 1 |
| `Sources/UIFoundationAppKit/Layout/FlexibleColumnLayout.swift` · `FlexibleColumnLayout` | 新增 | 从 MachOKitUI 移来，改为自己关掉自动调宽、不要求先放进滚动视图 | 137 行、坑多，只该写一次 | 2 |
| `Sources/UIFoundationAppKit/Layout/FloatingPlatterView.swift` · `FloatingPlatterView`、`FloatingPlatterView.CornerStyle` | 新增 | 一块板：玻璃或材质、固定圆角或胶囊 | 合并四处重复 | 3 |
| `Sources/UIFoundationAppKit/Layout/FloatingPlatterContainerView.swift` · `FloatingPlatterContainerView` | 新增 | 装几块板，空白处放行 | 只有一处写对过 | 4 |
| `Tests/UIFoundationTests/` · `SplitViewTests`、`FlexibleColumnLayoutTests`、`FloatingPlatterViewTests`、`FloatingPlatterContainerViewTests` | 新增 | 每条行为一个测试 | 钉住行为 | 1–4 |
| `UIFoundationExample-macOS/…/Demos/FloatingPlatterDemoViewController.swift`、`FlexibleColumnDemoViewController.swift`，`Catalog/DemoCatalog.swift`，`AppDelegate.swift` 与 `Browser/` 的两个控制器（启动参数 `-demo`） | 新增 / 修改 | 两页示例：一块能拖动的画布上浮着两块板；一张能换富余列、下面带粗分栏条的表 | 玻璃只有真窗口里才看得见 | 5 |
| `Documentations/FloatingPlatter.md`、`FlexibleColumnLayout.md`、`Documentations/README.md`、`AGENTS.md` | 新增 / 修改 | 两份使用指南与索引各一行 | 仓库规定 | 1–5 |
| `AgentPlugins/uifoundation/skills/uifoundation-widgets/SKILL.md`、三份 `plugin.json` | 修改 | 写进这三样组件，版本升到 1.12.0 | 改公开接口要同步 skill | 5 |

## 架构图

```text
UIFoundationAppKit
├── Base/
│   └── + SplitView : NSSplitView              dividerThickness, dividerColor settable
├── Controller/
│   └── ~ XiblessSplitViewController           hides a thick divider with a collapsed pane
└── Layout/
      FloatingBarSafeAreaLayout                (unchanged)
    + FlexibleColumnLayout ───observes───▶ NSTableView, its clip view
    + FloatingPlatterContainerView : XiblessView
    │     └── macOS 26+: NSGlassEffectContainerView, before: NSView
    │           └── FloatingPlatterView *
    + FloatingPlatterView : XiblessView
          └── macOS 26+: NSGlassEffectView, before: NSVisualEffectView
                └── contentView
```

```text
  click at a point over the canvas
        |
  FloatingPlatterContainerView.hitTest(_:)
        |-- on a platter ---------> the control under it, or the platter, which keeps it
        `-- anywhere else --> nil -> the canvas behind gets the click, the drag, the scroll
```

## 界面原型图

两页示例程序；组件本身没有固定布局。

```text
┌─ Floating Platter demo ─────────────────┐  ┌─ Flexible Column demo ──────────────────┐
│ + CanvasView : NSView  (drag to pan)    │  │ + NSPopUpButton  (which column flexes)  │
│                                         │  │ ┌ NSScrollView ───────────────────────┐ │
│                                         │  │ │ NSTableView   Name | Kind | Path    │ │
│ ┌ + FloatingPlatterContainerView ─────┐ │  │ └─────────────────────────────────────┘ │
│ │ (Tiles|Dots)       (-) (Fit) (+)    │ │  │   8 pt clear divider of + SplitView     │
│ └─────────────────────────────────────┘ │  │ ┌ NSTextView ─────────────────────────┐ │
└─────────────────────────────────────────┘  └─────────────────────────────────────────┘
```

```text
+ FloatingPlatterDemoViewController : NSViewController
+   CanvasView : NSView                         drag to pan, counts the clicks, shows both
+   FloatingPlatterContainerView
+     FloatingPlatterView (capsule)             NSSegmentedControl   action: changeShape(_:)
+     FloatingPlatterView (capsule)             three NSButtons      action: zoom(_:)
+ FlexibleColumnDemoViewController : XiblessSplitViewController
+   SplitView                                   dividerThickness 8, dividerColor clear
+     FlexibleColumnTableViewController : NSViewController
+       NSPopUpButton                           action: changeFlexibleColumn(_:)
+       NSTableView                             dataSource, delegate: FlexibleColumnTableViewController
+     FlexibleColumnNotesViewController : NSViewController
+       NSTextView                              collapsible
```

## 详细设计

```swift
/// A split view whose dividers can be given a thickness and a colour.
open class SplitView: NSSplitView {
    /// Until it is set, the thickness of the divider style.
    open override var dividerThickness: CGFloat { get set }
    /// Until it is set, the colour of the divider style.
    open override var dividerColor: NSColor { get set }
}

/// Gives one column of a table the width the others leave.
@MainActor
public final class FlexibleColumnLayout: NSObject {
    /// Turns off the ways AppKit resizes the table's columns by itself.
    public init(tableView: NSTableView)

    public private(set) weak var tableView: NSTableView?
    public var flexibleColumn: NSTableColumn? { get }

    /// Makes `column` the flexible one. The one before it goes back to its default width,
    /// unless the user gave it another.
    ///
    /// - Parameter defaultWidth: The width of `column` when it is not the flexible one;
    ///   `nil` for the width it has now. Has it another by now, that is the user's, and stays.
    public func setFlexibleColumn(_ column: NSTableColumn?, defaultWidth: CGFloat? = nil)

    /// Fits the flexible column again, after columns were added, removed, shown or hidden, or
    /// after the table was put in a scroll view or in another one.
    public func update()
}

/// A plate that controls or text float on over a canvas, as the controls of a map do.
public final class FloatingPlatterView: XiblessView {
    public struct CornerStyle: Hashable, Sendable {
        public static func fixed(_ radius: CGFloat) -> CornerStyle
        /// Half circles at both ends, whatever the height.
        public static let capsule: CornerStyle
    }

    /// - Parameter fallbackMaterial: What the plate is made of before macOS 26.
    public init(
        cornerStyle: CornerStyle = .fixed(8),
        contentView: NSView? = nil,
        fallbackMaterial: NSVisualEffectView.Material = .hudWindow
    )

    public let cornerStyle: CornerStyle
    public var contentView: NSView?
    /// Whether the glass answers the pointer, from macOS 27 on. `false` by default.
    public var isInteractive: Bool
}

/// Holds platters over a canvas, which gets every click and scroll that is not on one of them.
open class FloatingPlatterContainerView: XiblessView {
    public private(set) var platterViews: [FloatingPlatterView]
    public func addPlatterView(_ platterView: FloatingPlatterView)
    public func removePlatterView(_ platterView: FloatingPlatterView)

    /// How near two platters melt into one, from macOS 26 on. 0, never, by default.
    public var meltingDistance: CGFloat
}
```

- **调用点**

  ```swift
  let zoomPlatter = FloatingPlatterView(cornerStyle: .capsule, contentView: zoomControls)
  let controls = FloatingPlatterContainerView()
  controls.addPlatterView(zoomPlatter)

  let columnLayout = FlexibleColumnLayout(tableView: tableView)
  columnLayout.setFlexibleColumn(nameColumn)

  let splitView = SplitView()
  splitView.dividerThickness = 8
  splitViewController.splitView = splitView
  ```

- **胶囊的圆角**在 `layout()` 里按高度的一半设，高度变了就跟着变。
- **富余宽度的算法**照 MachOKitUI 现有的：可用宽度取裁剪视图的宽度减去内缩与样式留的两侧边距；宽度与上次算出的不同，就当作用户拖过，记下那时的宽度与可用宽度，之后按差值增减；调整途中滚动条出现或消失会再算，最多三次。
- **滚动视图晚到**：建对象时表格还不在滚动视图里，就在下一次 `setFlexibleColumn` 或 `update()` 时再找。不像 `WindowedTableViewDataSource` 那样悄悄不起作用。
- **先例**：`FlexibleColumnLayout` 与本库的 `FloatingBarSafeAreaLayout` 同形（建好、由使用方持有）；`addPlatterView` 照 `NSStackView.addArrangedSubview`；`CornerStyle.capsule` 照 `UIButton.Configuration.CornerStyle`。

## 影响

### 源码兼容性（source compatibility）

纯新增。`XiblessSplitViewController` 多了一个 `open override`，子类自己覆写了同一个方法的不受影响；用普通 `NSSplitView` 的行为不变。

### 下游影响

- **MachOKitUI**：发版后换用，删掉约 230 行。它现在锁在 0.46.0，要一并升到新版本。
- **RuntimeViewer**：可以删掉自己的 `FloatingPlatterView`，两处改成 `cornerStyle: .fixed(…)`。
- **LookInside**：`FloatingGlassBackgroundView` 与 `SplitView` 可以换用；它的 `SplitView` 另有首次布局回调，要自己留着。
- **Machina、swift-disassembler、RunningApplicationKit**：`sizeLastColumnToFit()` 可以换成 `FlexibleColumnLayout`，不换也照旧。

## 落地步骤

1. **`SplitView` 与收起时的分栏条**（已完成） —— 改动地图第 1、2 行
   - 依赖：无
   - 行为：没设过时粗细与颜色同 `dividerStyle`；设了粗细，两格之间空出那么宽；设了颜色就用那个颜色；显示着的时候改粗细与颜色，立即生效；收起一格后粗条不留空隙，收起中间一格时只留一条；普通 `NSSplitView` 与以前相同
   - 验收：`swift test --filter SplitViewTests` → 全部通过；把 `shouldHideDividerAt` 的覆写去掉再跑，「收起后不留空隙」一条变红
   - 证据：`swift test --filter SplitViewTests` 退出码 0；去掉 `shouldHideDividerAt` 的覆写再跑，「收起后不留空隙」的 8、20 点两组变红。显示中换颜色一条在旧代码上变红。
2. **`FlexibleColumnLayout`**（已完成） —— 改动地图第 3 行
   - 依赖：无
   - 行为：指定的列占满其余列剩下的宽度；窗口变宽变窄都跟着；用户拖过后从拖到的宽度起增减；换一列时原来那列回到默认宽度；成为富余列之前就被用户拖过的宽度保留；隐藏或显示列之后 `update()` 重新分配；装不下最小宽度时其余列不变、表格横向滚动；占位的滚动条出现时重新分配；建好之后才放进滚动视图也生效；三处自动调宽都被关掉；藏起或移走的富余列不动；从右到左的界面里同样成立
   - 验收：`swift test --filter FlexibleColumnLayoutTests` → 全部通过，`NSTableView` 与 `NSOutlineView` 各跑一遍
   - 证据：`swift test --filter FlexibleColumnLayoutTests` 退出码 0，每条在 `NSTableView` 与 `NSOutlineView` 上各跑一遍；滚动条两条另断言滚动条确实出现过。
3. **`FloatingPlatterView`**（已完成） —— 改动地图第 4 行
   - 依赖：无
   - 行为：板和内容一样大；换内容时旧内容被移走；固定圆角不随高度变；胶囊的圆角总是高度的一半；macOS 26 起内容在玻璃的 `contentView` 里；点在控件之间的空白处，三个鼠标键从按下到松开都不传给后面的视图；内容换到另一块板上后，原来那块不再动它；板有自己的菜单时，右键与 Control 点按弹出它
   - 验收：`swift test --filter FloatingPlatterViewTests` → 全部通过
   - 证据：`swift test --filter FloatingPlatterViewTests` 退出码 0；拖动与松开漏到画布、内容换板后被摘掉、Control 点按不弹菜单三条在旧代码上变红。
4. **`FloatingPlatterContainerView`**（已完成） —— 改动地图第 5 行
   - 依赖：步骤 3
   - 行为：板上的点命中板里的控件；板以外的点命中后面的画布；藏起来的板不挡点击；移走的板不再占位；两块挨着的板默认不相融；子类可以在 `layout()` 里自己摆板；也可以在 `setup()` 里加板；子类翻转坐标系时板的 `frame` 跟着翻转
   - 验收：`swift test --filter FloatingPlatterContainerViewTests` → 全部通过
   - 证据：`swift test --filter FloatingPlatterContainerViewTests` 退出码 0；在子类的 `setup()` 里加板一条，在旧代码上抛 `NSGenericException`。
5. **示例、指南与 skill**（已完成） —— 改动地图第 7–9 行
   - 依赖：步骤 1–4
   - 行为：示例程序多出两页，指南与索引写到这三样组件
   - 验收：编译示例程序 → 退出码 0；后台打开「Floating Platter」一页截图，亮、暗外观各一张 → 两块胶囊是玻璃，后面的画布透得出来；`git grep -c '"version": "1.12.0"' -- AgentPlugins` → 三份都是。要你看：在画布上拖动、点胶囊之间的空白，画布都有反应
   - 证据：示例程序编译退出码 0；「Floating Platter」页的深色截图：两块胶囊是玻璃，后面的彩色方块透得出来；三份 `plugin.json` 都是 1.12.0。浅色一张因本机锁屏没截到。要你看：浅色外观（启动参数 `-demo "Floating Platter" -appearance light`），在画布上拖动，点两块胶囊之间的空白。

C1. **检查点：接口够不够用**（已完成） —— 依赖：步骤 1–4
   - 验收：在 MachOKitUI 的临时分支上用本地依赖换掉它自己的三份实现，跑全部界面测试 → 失败的只有它 `main` 上本来就有的三条。这个分支只用来验证，不合并
   - 证据：MachOKitUI 的临时分支删掉自己的三份实现（少约 280 行），338 条界面测试只有它 `main` 上本来就失败的 3 条失败。最终代码上再跑时测试机的显示器已休眠，多出几条时有时无的画面测试失败，其中反复失败的两条在 `main` 的代码上同样失败。

## 实测结果

- 默认特性：402 + 55 + 17 = 474 条测试全过。
- 打开全部可选特性：能编过，这三样组件的 40 条测试单独跑全过；整包跑不完，见后续项。
- 自审三轮，每轮换新的审查者：第二轮查出子类在 `setup()` 里加板会崩，已改并留了测试；误报与不修的记在 `CodeReviewDecisions.md`。
- 没在真窗口里试的：点击与拖动画布、macOS 14 与 15 上的材质外观（只有 macOS 27.2 的机器）。

## 后续项

- 上游删掉了 `tree-sitter/swift-tree-sitter` 的 0.25.0 标签，示例程序的 `ComponentLayoutExample/Package.swift` 在全新检出里解析不了；这次在一份副本里改用提交号编译，仓库里没动。
- 打开全部可选特性跑测试时，主测试包会提前退出：退出码是 0，却没有「Test run with」那一行总结，后面的测试没有跑。`main` 上一样，多半是某条测试另开了事件循环。
- 「挂分栏附件」的小工具与占位灰条，等第二个使用方出现再定形状。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-24 | Created as Draft | 起因是盘点 MachOKitUI 的 macOS 界面：手写的几样组件在别的应用里也各有一份 |
| 2026-12-24 | 抽三样 | 用户选定先抽重复最多、最难写对的三样；只有一个使用方的两样（分栏附件工具、占位灰条）不抽 |
| 2026-12-24 | 可选工序 | 用了带验收；没用独立方案对比、做小实验 |
| 2026-12-24 | 圆角写成 `CornerStyle`，不用 `cornerRadius` 参数 | 胶囊的圆角随高度变，一个数表达不了 |
| 2026-12-24 | 三处自动调宽由 `FlexibleColumnLayout` 自己关 | 原来靠注释提醒使用方，漏一处就会把 AppKit 改的宽度当成用户拖的 |
| 2026-12-24 | 分栏视图把两个只读属性覆写成可写 | 调用点与系统的名字一致，不用另记一套 |
| 2026-12-24 | 用户批准，开始实现 | 在当前会话里逐步实现，不另开 agent |
| 2026-12-24 | 容器改成 `open` | 在 MachOKitUI 上换用时发现：它的两块板并排放不下就上下叠，要继承容器、在 `layout()` 里摆 |
| 2026-12-24 | 富余列的边距不看书写方向 | 测试发现刚切换方向时列还在原处，按方向取会取错边；改取两侧里较小的非负值 |
| 2026-12-24 | 示例程序加启动参数 `-demo <页名>` | 不点击就能打开某一页截图，排在别的窗口后面、不抢焦点 |
| 2026-12-24 | 富余列默认宽度与现在不同就当作用户拖过 | 从 MachOKitUI 移来时丢过这条行为，审查指出后恢复 |
| 2026-12-24 | 板上的手势识别器不拦 | AppKit 会问每一层父视图的识别器，板拦不住；写进注释与指南，建议把板放在画布旁边 |
| 2026-12-24 | 实现完成，待用户看过后收尾 | 配了两份使用指南；没有新术语 |
| 2026-12-25 | Implemented | 用户看过示例程序后批准；编号 `0055`，随 0.57.0 发布 |
