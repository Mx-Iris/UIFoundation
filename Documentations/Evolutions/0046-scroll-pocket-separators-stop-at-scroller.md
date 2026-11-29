# 0046 - 滚动边缘的分隔线不再横穿常显的滚动条

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-11-29
- **最后更新**: 2026-11-29
- **所属愿景**: 无
- **关联提案**: [0029 - NSScrollView 的滚动边缘（scroll pocket）](0029-scroll-view-scroll-pockets.md)、[0038 - 并排滚动视图的滚动边缘](0038-scroll-pockets-across-scroll-views.md)
- **实现分支 / PR**: `feature/scroll-pocket-separators-stop-at-scroller`
- **配套文档**: 使用指南 [`ScrollPockets.md`](../ScrollPockets.md)「滚动条常显时，别让分隔线横穿滚动条」一节与契约 8；逆向依据 [`Researchs/AppKit-NSScrollView-ScrollPocket-Internals.md`](../../Researchs/AppKit-NSScrollView-ScrollPocket-Internals.md) 第 6 节
- **网页版**: 同目录同名的 `.html`

## 摘要

macOS 27 上，滚动视图的滚动边缘（`NSScrollPocket`）在朝向内容的那条边上画一条 0.5 点的分隔线（AppKit 内部的
`Separator` 图层），线宽等于整个滚动视图。滚动条设成「始终显示」时，竖滚动条在 clip view 旁边另占一列；只要滚动
边缘向下延伸到这一列的中段——最常见的是浮动的分组标题被 AppKit 登记成顶部滚动边缘的容器——这条线就从滚动条的
滑轨上横穿过去。本提案给 `UIFoundationAppleInternal` 的 `NSScrollView.box` 加一个布尔属性
`scrollPocketSeparatorsStopAtScroller`：打开后，凡是落在竖滚动条中段的分隔线都在滚动条前截止，模糊与着色照旧铺满；
做法是给 AppKit 的 `Separator` 图层挂一个只露出 clip view 那一段的 mask，并在几何变化时跟着更新。默认关闭，纯新增。
下游 RuntimeViewer 在 `NavigatorScrollViewLayout` 里打开它，修掉侧栏浮动标题下那条线伸进滚动条的问题。

## 动机

**现象**（RuntimeViewer，2026-11-28 用户报告）：系统设置里滚动条为「始终显示」时，侧栏列表滚动到分组标题
（如 `Objective-C Class`）浮在顶部，标题下方那条细线一直延伸进右侧滚动条那一列，横穿滑轨。用户确认在 RuntimeViewer
提案 0052（导航栏浮在全高列表上）之前，这条线停在滚动条左边。

**证据**：

- 用户导出的视图层级（`RuntimeViewer-Debug[75123].viewhierarchy`，macOS 27.2.1）：侧栏滚动视图宽 371.5，clip view 宽
  354.5，竖滚动条 `NSScroller` 位于 x = 354.5、宽 17；浮动的分组标题行（`NSTableRowView`）宽 354.5，没有越界；顶部
  `NSScrollPocket` 宽 371.5、高 107，正好到浮动标题行的底边。没有任何 `NSBannerView`（source list 的分组行不插它）。
- 探针（见「前期调研」）在 MacBook（macOS 27.2.1）上重现：线就是顶部滚动边缘里的 `Separator` 图层，宽 372，横穿
  x = 355 起的滚动条。

**为什么需要私有接口**：AppKit 没有任何公开或私有的开关能改这条线的宽度或滚动边缘的宽度（见调研第 3、4 条），只能
在 AppKit 画好之后从外面限制它露出的部分。

## 前期调研

以下除特别注明外，均在 macOS 27.2 AppKit（归档 cache，IDA 库
`/Volumes/DyldSharedCaches/macOS/27.2/AppKit+UIKitCore+UIKitMacHelper+UpdateCycle.i64`）上读出，行为在 MacBook
（macOS 27.2.1）上用探针实测。探针文件与原始输出：`/Volumes/RE/.AgentScratch/claude/PocketSeparatorProbe-20261129/`
（`ScrollPocketSeparatorProbeTests.swift`、`output.txt`、`output-with-stacked.txt`、`output-mask.txt`），未提交进任何仓库。

1. **浮动分组行由 AppKit 自己登记成顶部滚动边缘的容器。** `-[NSTableRowData _setFloatingRowAtIndex:forType:]`
   （`0x18AEB9F18`）用 `-[NSTableView rowViewAtRow:makeIfNecessary:]` 取得同一个行视图，
   `__50-[NSTableRowData _updateFloatingGroupRowView:row:]_block_invoke`（`0x18A52B9A0`）把它
   `addFloatingSubview:forAxis:` 进滚动视图，并 `registerPocketContainer:onEdge:0`。所以只要分组行浮动，顶部滚动边缘
   就向下延伸到它的底边，与调用方是否用过本库的 pocket 接口无关。

2. **顶部滚动边缘以整条顶部安全区为底子。** `-[NSScrollView _updateTopPocketGeometry]`（`0x18AE6D014`）从滚动视图的
   `bounds` 起算，按安全区截出顶部一条，再并上 header clip view 与每个登记的顶部容器；宽度因此总是整个 `bounds`。
   `-[NSScrollView layout]`（`0x18A483570`）→ `_updatePockets`（`0x18AE6CBD8`）每次布局都重算，没有开关。

3. **分隔线的来历。** 顶部与底部滚动边缘的 `v8` 图层下各有一个名为 `Separator` 的 `CALayer`，由
   `sub_18B463018` 在第一次需要显示时创建（`name = "Separator"`，delegate 是一个共用对象）；此后每次滚动边缘更新
   （`sub_18B466DD4`，调用方包括 `NSScrollPocket.layout()` 与另外十一处）都重设它的 `backgroundColor`、`frame`、
   `zPosition`（1）与 `opacity`，**从不设 `mask`**。frame 由 `sub_18B462AEC` 算：沿朝向内容的那条边、宽度等于 `v8`
   图层的 `bounds`、厚度 `round(scale × 2/3) / scale`（2 倍屏 0.5 点）。颜色深色白 7%、浅色黑 10%（实测）。
   `-[NSScrollPocket allowsSeparator]`（本库头文件已声明）只能整条关掉，不能改宽度。

4. **0052 之前为什么没有。** 探针六种配置（MacBook，滚动条强制常显）：

   | 配置 | 顶部滚动边缘 | `Separator` |
   |---|---|---|
   | 列表夹在两条栏之间，无安全区、无任何 pocket 调用（0052 之前） | 355 × 19（只有浮动行） | 宽 355，停在滚动条左边 |
   | 列表伸到栏下，栏高作为安全区，只用公开接口（0052 第一期） | 372 × 55 | 宽 372，横穿滚动条 |
   | 再加两条边常显 | 372 × 55 | 宽 372 |
   | 再把两条栏当普通视图登记成容器 | 372 × 55 | 宽 372 |
   | 再让两条栏回答 bar 样式 | 372 × 55 | 宽 372 |
   | 原样的 RuntimeViewer `NavigatorScrollViewLayout` | 372 × 55 | 宽 372 |

   结论：线变宽来自第 2 条——列表一有顶部安全区，滚动边缘的底子就横跨整个滚动视图；私有调用（常显、登记、bar
   样式）都不改变结果。

5. **mask 经得住 AppKit 的更新**（`output-mask.txt`）。给 `Separator` 挂一个只露出 clip view 宽度的 mask 后，依次
   继续滚动、滚回顶部、再浮起、窗口变窄（300）与变宽（420）、切浅色与深色外观、切浮动与常显滚动条、隐藏再显示
   滚动视图、窗口移出再放回：`Separator` 始终是同一个图层，mask 始终在；只有 clip view 宽度变化（改窗口大小、切
   滚动条样式）后 mask 的宽度要跟着更新。每次滚动边缘 frame 变化的通知发出时，`Separator` 都已存在。

6. **被证伪的假设**：最初以为线由分组行的 `NSBannerView`（其 `_NSBannerDecorationView` 也画上下分隔线）画；inset
   与 plain 样式表格的浮动分组行确实会插它（`-[NSTableRowView _needsGroupBackgroundView]`，`0x18A4861FC`），但 source
   list 行不插，用户的视图层级里也没有它。其次以为是 RuntimeViewer 接入私有 pocket 接口引起的，见第 4 条，也不是。

7. **macOS 26**：滚动边缘没有 `v8` 图层树，分隔线由 `NSHardPocketView` 的 `_edgesWithSeparators` 控制（
   `sub_18B473E5C`），本提案不覆盖，也没有实测 26 上是否有同样的现象（手头没有 26 的机器）。

## 提议方案

在 `NSScrollView.box` 上加一个布尔属性：

```swift
scrollView.box.scrollPocketSeparatorsStopAtScroller = true
```

打开后，滚动视图的每条滚动边缘（顶部、底部）只要满足以下全部条件，其分隔线就截掉压在竖滚动条上的那一段：

- 竖滚动条可见，且是常显样式（`scrollerStyle == .legacy`，在 clip view 旁边另占一列）；
- 分隔线落在滚动条**中段**：离滚动条两端都至少 1 点。分隔线贴着滚动条一端时（列表没有浮动标题，顶部滚动边缘
  只有栏那么高，线就是栏的下沿），保持整条——那是栏的边框，滚动条那一列上方本来就是栏。

浮动样式的滚动条压在内容上、内容本来就延伸到它底下，线保持整条。

实现上不跟 AppKit 争 `Separator` 的 frame：挂一个只露出要保留那一段的 `CALayer` mask（AppKit 从不碰它），并在 clip
view、竖滚动条、各条滚动边缘的 frame 变化以及 clip view 滚动时重算 mask；不需要截断时把 mask 摘掉。找不到
`Separator` 图层（macOS 26，或将来 AppKit 改了图层名）时什么都不做。关掉属性时摘掉所有 mask、撤销观察。

### 非目标

- 不改滚动边缘本身的宽度：模糊与着色照旧铺满整个滚动视图（用户选了只收短分隔线，收窄整个滚动边缘见替代方案）。
- 不处理 macOS 26：那里的分隔线是另一套实现，未实测。
- 不处理浮动样式的滚动条，也不处理横滚动条（它与分隔线平行，不会被横穿）。
- 不处理不属于滚动视图的独立 `ScrollPocketView`：它默认就不画分隔线。
- 不修改 `NSBannerView` 那条线（inset / plain 表格的浮动分组行）：本提案只管滚动边缘的分隔线。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Researchs/AppKit-NSScrollView-ScrollPocket-Internals.md` | 修改 | 新增第 6 节「The separator」（调研第 1–5 条的地址、几何、实测表）；原第 6 节「Open questions」顺延为第 7 节 | 逆向依据进 `Researchs/` | 1 |
| `Tests/UIFoundationTests/ScrollPocketTests.swift` · `ScrollPocketTests` | 修改 | 新增钉住 AppKit 行为的测试：顶部安全区下的滚动边缘横跨整个滚动视图、浮动分组行把它延伸到行底、`Separator` 横穿常显滚动条；fixture 增加带浮动分组行的 source list outline 与常显滚动条 | AppKit 改了做法时这些先变红 | 1 |
| `Sources/UIFoundationAppleInternal/ScrollView/ScrollPocketSeparatorClipping.swift` · `FrameworkToolbox<NSScrollView>` | 新增 | `scrollPocketSeparatorsStopAtScroller`，与它用的私有关联属性 `NSScrollView.scrollPocketSeparatorClipping` 放在同一个文件 | 对外 API；关联属性是文件私有的 | 2 |
| `Sources/UIFoundationAppleInternal/ScrollView/ScrollPocketSeparatorClipping.swift` · `ScrollPocketSeparatorClipping` | 新增 | `@MainActor final class`：挂在滚动视图上（`@AssociatedObject`），观察几何变化，按边计算并挂上 / 摘下 mask | 把观察与计算收在一处，属性只负责开关 | 2 |
| `Tests/UIFoundationTests/ScrollPocketTests.swift` · `ScrollPocketTests` | 修改 | 新增行为测试（见落地步骤 2） | 先红后绿 | 2 |
| `Documentations/ScrollPockets.md` | 修改 | 「用法」加一节「分隔线停在滚动条前」；「必须遵守的契约」加一条；「坑」加一条（图层名是私有的、26 不生效） | 指南与行为同批 | 3 |
| `Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 登记本提案（draft → 落地编号） | 索引 | 0 / 4 |
| `Documentations/Evolutions/0046-scroll-pocket-separators-stop-at-scroller.html` | 新增 | 网页版 | 提案规范 | 0 |

`AGENTS.md` 的组件索引已有「Scroll pockets」一行指向 `ScrollPockets.md`，不用改；`AgentPlugins/uifoundation/skills/`
两个 skill 都不涉及 scroll pocket，不用改、不用抬插件版本。

## 架构图

改了什么：

```text
UIFoundationAppleInternal/ScrollView/
├── NSScrollView+ScrollPocket.swift               (kept)
│     scrollPocket(on:) used to find each pocket
└── + ScrollPocketSeparatorClipping.swift
      + FrameworkToolbox<NSScrollView>.scrollPocketSeparatorsStopAtScroller: Bool ──installs / removes──┐
      + private NSScrollView.scrollPocketSeparatorClipping (@AssociatedObject)                          │
      + @MainActor final class ScrollPocketSeparatorClipping  <─────────────────────────────────────────┘
          weak scrollView: NSScrollView
          observes: clipView frame + bounds, verticalScroller frame,
                    each NSScrollPocket's frame
          update() ─┬─ scrollPocket(on: .top / .bottom)
                    ├─ pocket.layer › "v8" › "Separator"   (AppKit, private names)
                    └─ separator.mask = maskLayer | nil
```

一次更新的数据流：

```text
NSScrollView.layout()                         (AppKit)
  └─ _updatePockets → _updateTopPocketGeometry
       └─ NSScrollPocket.setFrame(...)        posts NSView.frameDidChangeNotification
            └─ ScrollPocketSeparatorClipping.update()            (UIFoundation, same pass)
                 ├─ separatorLine = pocket's content-facing edge, in scroll view coordinates
                 ├─ scroller = verticalScroller, legacy and visible?
                 ├─ line inside the scroller's span by ≥ 1 pt?
                 │     yes → maskLayer.frame = kept range (minus the scroller's x range)
                 │           separator.mask = maskLayer
                 │     no  → separator.mask = nil (only if it is ours)
                 └─ CATransaction(disableActions)
NSScrollPocket update (scroll, luma, appearance …)   (AppKit)
  └─ Separator.frame / color / opacity reset — mask untouched
```

## 详细设计

### 公开 API

```swift
extension FrameworkToolbox where Base: NSScrollView {
    /// Whether the hairline AppKit draws along the content-facing edge of the scroll view's scroll pockets stops at
    /// a legacy vertical scroller instead of running across it. `false` until set, which is AppKit's behaviour.
    ///
    /// With scroll bars shown always, the vertical scroller takes a column of its own beside the clip view, and a
    /// pocket whose edge comes down into that column — the top pocket under a floating group row, which AppKit
    /// registers as one of the pocket's containers — draws its separator across the scroller. Turned on, every
    /// separator that lies at least a point inside the scroller's ends stops where the scroller starts; one along
    /// an end of the scroller, the border of a bar, stays whole, and so does every separator beside an overlay
    /// scroller. The pocket's blur and tint still reach across the whole scroll view.
    ///
    /// Works by masking AppKit's own separator layer, and keeps the mask up to date as the scroll view, its scroller
    /// and its pockets change. Does nothing before macOS 27, or where AppKit's pocket has no such layer.
    public var scrollPocketSeparatorsStopAtScroller: Bool { get nonmutating set }
}
```

调用点：

```swift
// 最简单、也是最常见的（RuntimeViewer 的 NavigatorScrollViewLayout）
scrollView.box.scrollPocketSeparatorsStopAtScroller = true

// 关掉（恢复 AppKit 的默认）
scrollView.box.scrollPocketSeparatorsStopAtScroller = false

// 读回
if scrollView.box.scrollPocketSeparatorsStopAtScroller { … }
```

**命名**：照 AppKit 布尔属性读作对接收者的断言的写法（`floatsGroupRows`、`automaticallyAdjustsContentInsets`），
以 `scrollPocket` 开头与同组的 `scrollPocketStyle(on:)`、`alwaysShownScrollPocketEdges` 对齐；`Separators` 用 AppKit
自己的词（`allowsSeparator`、图层名 `Separator`）；`StopAtScroller` 说清效果。不分边：顶边与底边的判断规则相同，
调用方没有只开一边的理由。读回 `false` 有两种含义（没打开、或打开前系统不支持）——与本组 `alwaysShownScrollPocketEdges`
读回 `nil` 的约定不同，因为这里只是一个开关，打开它在不支持的系统上无害，调用方不需要区分。

### `ScrollPocketSeparatorClipping`

```swift
@MainActor
final class ScrollPocketSeparatorClipping: NSObject {
    static func installed(on scrollView: NSScrollView) -> ScrollPocketSeparatorClipping?
    static func install(on scrollView: NSScrollView)      // idempotent
    func uninstall()                                       // removes masks and observers, detaches

    private weak var scrollView: NSScrollView?
    private var maskLayers: [NSScrollView.ScrollPocketEdge: CALayer] = [:]
    private var observedPockets: [NSScrollView.ScrollPocketEdge: NSView] = [:]
    private var observedScroller: NSScroller?

    func update()
}
```

- **挂载**：`objc_setAssociatedObject(scrollView, &key, clipping, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)`；滚动视图释放时
  随之释放，`deinit` 里不碰 AppKit（滚动视图已在销毁）。
- **观察**：`NotificationCenter` 的 `NSView.frameDidChangeNotification`（clip view、竖滚动条、每条边当前的
  `NSScrollPocket`）与 `NSView.boundsDidChangeNotification`（clip view，打开它的 `postsBoundsChangedNotifications`）。
  每次 `update()` 先核对当前的竖滚动条与每条边的滚动边缘是不是已观察的那个，换了就改观察对象——滚动边缘会被
  AppKit 销毁重建（`_destroyPocketForEdge:`），竖滚动条可以被调用方替换。观察在同一个布局过程中同步触发，mask 与
  AppKit 的新 frame 在同一次 Core Animation 提交里生效，不会闪一帧。
- **找分隔线**：`scrollPocket(on: edge)?.layer?.sublayers` 里 `name == "v8"` 的图层，再在它的 `sublayers` 里找
  `name == "Separator"`。两个名字定义成 `private static let`，注释写明出处（27.2，`sub_18B463018`）。
- **判断与计算**（滚动视图坐标）：
  - 滚动条：`hasVerticalScroller`、`verticalScroller` 非空且未隐藏、`scrollerStyle == .legacy`，否则不截。
  - 分隔线所在的 y：滚动边缘朝向内容的那条边——顶边取离顶部较远的一边，底边取离底部较远的一边（按
    `scrollView.isFlipped` 换算，不假设翻转）。
  - 在滚动条中段：`y >= scroller.minY + 1 && y <= scroller.maxY - 1`。
  - 保留的横向范围：分隔线所在滚动边缘的 `bounds` 减去滚动条的横向范围（滚动条在左侧，即从右到左布局时，保留
    右边那段）。换算到 `Separator` 图层坐标（它的 x 原点就是滚动边缘的 `bounds.minX`），纵向放宽 1 点（mask 比线
    略高，避免 0.5 点线被半像素裁掉）。
  - 只在 `separator.mask` 为空或是本对象挂的那个时才动它；AppKit 将来若自己挂了 mask，就不碰。
  - 所有图层改动包在 `CATransaction.setDisableActions(true)` 里。
- **关掉**：摘掉本对象挂的 mask、移除观察、解除关联。

### 失败与并发

全部在主线程（`@MainActor`；通知在发出它的线程同步投递，AppKit 的布局与滚动都在主线程）。找不到图层、系统低于
macOS 27 时 `update()` 直接返回，不抛错、不记日志（每次滚动都会调用，记日志会刷屏）。

## 替代方案考量

- **收窄整个滚动边缘到 clip view 宽**（在滚动视图布局之后改 `NSScrollPocket` 的 frame）：滚动条那一列顶部会少掉
  模糊与着色，栏下出现一段接缝；而且 `_updatePockets` 每次布局都会改回来，要和 AppKit 抢 frame。用户选了只收短
  分隔线。
- **改 `Separator` 图层的 frame**：AppKit 在十几条路径上（包括滚动）每次都重设它的 frame，改了也会被覆盖；mask
  它从不碰。
- **关掉分隔线（`allowsSeparator = false`）再自己画一条**：要复刻颜色、厚度、随滚动渐显的不透明度和它出现的时机，
  这些都在 AppKit 的模型里，照抄必然走样。
- **让顶部安全区不覆盖滚动条那一列**：安全区是四边的 inset，表达不了「只除去右边一列」；登记的栏本身也横跨整个
  宽度，即使没有安全区，并上栏之后仍是全宽。
- **不让浮动分组行登记成滚动边缘的容器**：浮动标题下就没有模糊了，source list 的浮动行自己不画背景，标题会和
  滚过去的行叠在一起。
- **在下游 RuntimeViewer 里做**：按约定私有接口的封装统一放在本库的 `UIFoundationAppleInternal`，别的项目
  （导航区式的全高列表）同样会遇到。

## 影响

### 源码兼容性（source compatibility）

纯新增：`FrameworkToolbox<NSScrollView>` 多一个属性、模块里多一个 internal 类型。现有调用点不受影响；默认关闭，
不打开时行为与现在完全相同。

### ABI 兼容性（条件项）

不适用 —— 本库以 SPM 源码分发，使用方每次重新编译。

### 下游影响

- 本仓库内：只动 `UIFoundationAppleInternal`（`AppleInternal` trait）与它的测试；示例 App 不受影响。
- **RuntimeViewer**：随本库发版后接入——`NavigatorScrollViewLayout` 在 macOS 26 起的分支里打开这个属性，侧栏、Find、
  Report 等所有导航页一起生效；`RuntimeViewerPackages` 的 UIFoundation 下限从 `0.51.0` 抬到本版本，三个 workspace
  与包自己的 `Package.resolved` 跟着更新。注意这次抬版本会跨过 0.52.0（QuickActionBar 的 `Configuration`，旧的九参数
  `present` 标了废弃），RuntimeViewer 调用旧 `present` 的地方会出废弃警告，Open Quickly 也要在 macOS 26+ 上看一眼。
  这部分作为 RuntimeViewer 的缺陷修复处理，记在它自己的 `ResolvedIssues/`，不另开提案。
- **MachOKitUI、PrivateSymbols、StarLight 等**：不打开这个属性就没有任何变化。

### 文档与示例

- `ScrollPockets.md` 同批更新（用法、契约、坑各一处）。
- `Researchs/AppKit-NSScrollView-ScrollPocket-Internals.md` 新增第 6 节。
- 不加示例 App 演示：效果只在系统设置「始终显示滚动条」时可见，且需要浮动分组行或伸进滚动条中段的容器。

## API 演进与废弃策略

- 无被替代的旧 API。
- 依赖两个私有图层名（`v8`、`Separator`）；AppKit 改名或改结构时属性退化为什么都不做，`ScrollPocketTests` 里钉住
  AppKit 行为的测试会先变红，提示更新。
- semver：minor 版本（计划 0.53.0）。

## 落地步骤

1. **逆向依据与 AppKit 行为测试** —— 改动地图第 1、2 行（已完成）
   - 行为：`topPocketSpansTheWholeScrollViewUnderATopSafeArea`（有顶部安全区时，顶部滚动边缘横跨整个滚动视图，包括常显滚动条那一列）
   - 行为：`floatingGroupRowExtendsTheTopPocketToItsBottom`（分组行浮动时，顶部滚动边缘延伸到它的底边）
   - 行为：`separatorRunsAcrossALegacyScrollerByDefault`（默认情况下 `Separator` 图层与滚动边缘等宽、横穿常显滚动条）
   - 行为：`appKitLeavesTheSeparatorMaskAlone`（滚动、改窗口大小、切外观之后，挂在 `Separator` 上的 mask 仍在，图层不换）
2. **`scrollPocketSeparatorsStopAtScroller` 与 `ScrollPocketSeparatorClipping`** —— 第 3、4、5 行（已完成）
   - 行为：`separatorsRunAcrossTheScrollerUntilTurnedOn`（默认读回 `false`，不挂 mask）
   - 行为：`separatorUnderAFloatingGroupRowStopsAtTheScroller`（打开后，浮动标题下的分隔线只露出到滚动条前）
   - 行为：`separatorAlongTheScrollersEndStaysWhole`（没有浮动标题、线贴着滚动条上端时不截）
   - 行为：`separatorBesideAnOverlayScrollerStaysWhole`（浮动样式滚动条不截）
   - 行为：`hiddenScrollerLeavesTheSeparatorWhole`（自动隐藏的滚动条藏起来时不截）
   - 行为：`maskFollowsTheScrollViewsWidth`（窗口变窄、变宽后保留的宽度跟着 clip view 变）
   - 行为：`maskFollowsTheScrollerStyle`（常显 → 浮动摘掉 mask，浮动 → 常显挂回）
   - 行为：`keptRangeFollowsTheScrollersSide`（滚动条在右侧保留左段、在左侧保留右段，两者不重叠时不截；直接测计算本身）
   - 行为：`turningItOffRemovesTheMasks`（关掉后 mask 摘掉，之后的变化也不再挂）
   - 行为：`settingItTwiceInstallsOnce`（重复打开只有一份观察）
   - 行为：`aMaskOfSomeoneElseIsLeftAlone`（`Separator` 已有别人的 mask 时不替换）
3. **指南** —— 第 6 行：`ScrollPockets.md` 的用法、契约、坑（已完成）
4. **落地与发版** —— 第 7 行：提案取号、`Implemented`、打 tag 0.53.0（已完成）；随后在 RuntimeViewer 接入（见下游影响），由用户在
   常显滚动条下目视确认侧栏、Find、Report 三处（后续项，见决策日志）

测试都会开窗口（与现有 `ScrollPocketTests` 一样放在屏幕外并 order front），在用户不在用的那台机器上跑。

**收尾时必须判断两件事**：配套文档已定为更新 `ScrollPockets.md` 与 `Researchs` 报告，不另写实现说明；新术语——
「分隔线（separator）」在 `Glossary.md` 里是否已有 scroll pocket 相关条目，落地时核对，没有就补一条。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-11-29 | Created as Draft | RuntimeViewer 侧栏的浮动分组标题下，滚动边缘的分隔线横穿常显滚动条。查明是 AppKit 的 `Separator` 图层随顶部安全区横跨整个滚动视图；用户在「收短分隔线」「收窄整个滚动边缘」「保持现状」中选了只收短分隔线，并确认放进本库的 `UIFoundationAppleInternal`。 |
| 2026-11-29 | 规则：线贴着滚动条一端时不截 | 没有浮动标题时，顶部滚动边缘的分隔线就是栏的下沿，栏本身横跨滚动条那一列，截掉一段反而像栏的边框缺了一角；只截落在滚动条中段（离两端至少 1 点）的线。用户确认。 |
| 2026-11-29 | Accepted | 用户批准，开始实现。 |
| 2026-11-29 | In Progress；属性放进新文件 | 实现分支 `feature/scroll-pocket-separators-stop-at-scroller`。`scrollPocketSeparatorsStopAtScroller` 要用一个文件私有的关联属性（`@AssociatedObject`，照 `CustomToolTipManager` 的写法），所以与 `ScrollPocketSeparatorClipping` 放在同一个新文件里，`NSScrollView+ScrollPocket.swift` 不改。测试里找分隔线的写法独立于实现（按图层名直接找），AppKit 改名时钉住行为的测试不会被实现的退化掩盖。 |
| 2026-11-29 | 左侧滚动条改测计算 | 竖滚动条放左还是右由 AppKit 按整个进程决定（`NSScrollViewShouldFlipScrollerForRTL`，默认取 `NSApp.userInterfaceLayoutDirection`，一次算定后缓存），单个滚动视图设 `userInterfaceLayoutDirection` 不起作用，测试进程里滚动条永远在右边（MacBook 实测，这条窗口测试因此失败）。把「保留哪一段」抽成纯函数 `ScrollPocketSeparatorClipping.keptHorizontalRange(ofPocketBounds:besideScrollerAt:)`，用左右两侧的滚动条矩形直接测它，替掉原计划的 `scrollerOnTheLeftKeepsTheRightPart`。 |
| 2026-11-29 | 实现完成，待用户看过后收尾 | 三步已提交。验证：MacBook（macOS 27.2.1）上 `swift test --traits AppleInternal --filter ScrollPocketTests` 34 条全过，整个 `UIFoundationTests` 323 条通过（1 条是测试里早已标注的已知问题）；本机全部 trait 组合编译通过。文档：使用指南 `ScrollPockets.md`（用法、契约 8、坑）与报告第 6 节已同批更新，不另写实现说明；`Glossary.md` 只有 AsyncDocument 的「快照模型」一条，scroll pocket 一族向来不进术语表，本次不加。落地时剩：取号、发版（计划 0.53.0）、RuntimeViewer 接入并请用户在常显滚动条下目视。 |
| 2026-11-29 | Implemented，编号 0046，随 0.53.0 发布 | 用户看过后同意收尾并发版。配套文档登记在头部：使用指南 `ScrollPockets.md` 的「滚动条常显时，别让分隔线横穿滚动条」一节与契约 8，逆向依据为报告第 6 节；不另写实现说明，不加术语（理由见上一行）。后续项：RuntimeViewer 接入（`NavigatorScrollViewLayout` 打开开关、UIFoundation 下限抬到 0.53.0），由它作为缺陷修复另行落地并请用户目视。 |
| 2026-11-29 | 修复：上屏后首次滚动前线未截（0.53.1） | 用户在 RuntimeViewer 里看到页面刚打开时线还横穿滚动条，滚动一下才截掉。导航页在进窗口前就打开开关并设好 clip view 的 inset，滚动视图之后才得到图层、在第一次布局里建 pocket 和分隔线，期间没有任何 frame / bounds 通知。`ScrollPocketSeparatorClipping` 改为同时用 KVO 盯滚动视图的 `layer`、该图层的 `sublayers` 与每个 pocket 的 `v8` 图层的 `sublayers`；回归测试 `separatorIsMaskedBeforeAnyScrolling` 修复前红、修复后绿。报告第 6 节补了时序。 |
