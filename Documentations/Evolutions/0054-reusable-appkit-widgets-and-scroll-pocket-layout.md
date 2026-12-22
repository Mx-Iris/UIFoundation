# 0054 - 通用 AppKit 控件、工具与滚动口袋布局

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-21
- **最后更新**: 2026-12-22
- **所属愿景**: 无
- **关联提案**: [`0026`](0026-table-view-row-height-estimation.md)、[`0029`](0029-scroll-view-scroll-pockets.md)、[`0038`](0038-scroll-pockets-across-scroll-views.md)、[`0046`](0046-scroll-pocket-separators-stop-at-scroller.md)
- **实现分支 / PR**: `feature/reusable-appkit-widgets-and-scroll-pocket-layout`
- **配套文档**: [`StatefulOutlineView.md`](../StatefulOutlineView.md)、[`ScrollPockets.md`](../ScrollPockets.md)、[`AppKitPlus.md`](../AppKitPlus.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

将 `RuntimeViewer` 在 macOS 15–27 上打磨成熟的零业务 AppKit 通用控件、工具、性能基准与 `AppleInternal` 滚动口袋布局能力上移进 `UIFoundation`，供 `Machina`、`RuntimeViewer` 等多个 macOS 应用共用。不引入任何新外部依赖或新 trait，全量保持源码兼容，并同步修复既有 `Divider` 在初次零宽布局时锁死分栏的问题。

## 动机

`RuntimeViewer`（`next` 分支）在 `RuntimeViewerUI` 与宿主入口里积累了一批完全脱离业务、零 `RxSwift` 耦合的 AppKit 基础设施：带过滤态展开保护与 macOS 27 拖拽修复的 `StatefulOutlineView`、TextKit 2 行号槽、悬浮栏安全区同步器、无焦点闪烁的导航列表工厂、超椭圆应用图标裁剪、设备图标渲染、多面板水位线分高算法、帧率滚动基准，以及构建在本库 `0029`/`0038`/`0046` 之上的整套导航区与多窗格滚动口袋组合层。

随着 `Machina`（新 macOS 逆向 IDE）启动，这些能力即将被第二个应用直接复用。继续留在 `RuntimeViewer` 会导致跨仓拷贝与系统适配漂移：

- **重复踩坑风险**：`StatefulOutlineView` 集成了 macOS 27 单选拖拽回退、`delegate` 变更后关行高估算、`reloadData()` 在屏 cell 复用与防抖展开持久化等六项实测回归；`NavigatorScrollViewLayout` 与 `ToolbarScrollPocketContainerView` 封装了 macOS 26/27 滚动口袋的多条隐蔽几何契约。
- **既有基座缺口**：本库 `Sources/UIFoundationAppKit/Base/Divider.swift` 当前未覆写 `intrinsicContentSize`，在 `NSSplitViewController` 初次 0 宽布局时会被 `NSBoxSeparatorVisualProvider` 误判为 1 pt 竖线并永久锁死分栏——下游此前只能另写 `HorizontalSeparatorView` 绕开。

## 前期调研

逐文件审计了 `RuntimeViewer` `next`（`c0654fc6`）中 26 个候选文件，对照本库 `main`（`7786031`，已发 `0.55.0`）及 `AppKitPlus`（`1f302658`）公开头文件，查证如下事实：

- **Target 依赖方向约束（`Package.swift`）**：
  - 当前 DAG 为 `UIFoundationAppleInternal -> UIFoundationAppKit -> UIFoundationToolbox`，且 `UIFoundationAppKit` 不依赖 `UIFoundationAppleInternalObjC`，`UIFoundationAppleInternal` 不依赖 `AppKitPlus-Release`。
  - `StatefulOutlineView` 99% 为纯公开 AppKit API，仅在 `delegate` 的 `didSet` 中需要关掉私有行高估算开关（`_estimatesRowHeights = false`，见提案 `0026`）。若为这一行把整个 `StatefulOutlineView` 塞进 `UIFoundationAppleInternal`，App Store 应用将无法使用它；若让 `UIFoundationAppKit` 引入 `UIFoundationAppleInternalObjC`，全 trait 构建实测 `NSView_Private.h:73` 的 `@interface NSView () <CALayerDelegate>` 会与 `FilterUI` 中 `FilterSearchField: NSSearchField, CALayerDelegate` 触发冗余遵循编译错误。因此改为保持 `UIFoundationAppKit` 零私有头依赖，仅在 `#if AppleInternal` 下经 `ObjectiveC.runtime` 动态查找并调用 `_setEstimatesRowHeights:`。
  - `NavigatorFilterControlBar`（仅 20 行）继承 `AppKitPlus.NSFilterControlBar` 并覆写 `_scrollPocketElementStyle`，同时依赖 `AppleInternal` 与 `AppKitPlus`。给 `UIFoundationAppleInternal` 增加 `.product(name: "AppKitPlus", package: "AppKitPlus-Release", condition: .when(platforms: appkitPlatforms, traits: ["AppKitPlus"]))` 并以 `#if AppKitPlus && canImport(AppKitPlus)` 包裹，可确保只开 `AppleInternal` 不拉取 `AppKitPlus`，双开时直接可用。
  - 改动 `Package.swift` 会改变 `Package.resolved` 的 `originHash`，按 `AGENTS.md` 规定必须在提交时将 `originHash` 更新为 `shasum -a 256 Package.swift` 并保持 `AppKitPlus-Release` pin 不丢。
- **外部依赖剥离**：
  - 候选文件中仅 `LoadingButton.swift` 与 `ToolbarScrollPocketContainerView.swift` 引入了 `SnapKit`（各自 1–4 条居中或贴边约束），替换为原生 `NSLayoutConstraint` 即可保持本库零 `SnapKit` 依赖。
  - `CheckboxButton+Title.swift` 原实现使用了本库可选 trait `NSAttributedStringBuilder`；改为标准 `NSAttributedString(string:attributes:)` + `NSMutableParagraphStyle` 后在无 trait 默认构建中也可直接编译。
  - `NSToolbarItemViewerOverflowFix.swift`（37 行）与 `SystemAutoFillMenuSuppression.swift`（85 行）实际位于 `RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/App/`，原为 `internal enum`，零业务依赖。
- **命名与 `.box` 冲突排查**：
  - 核查 `AppKitPlus` 公开头文件与本库 `Sources/`，所有新增顶层类型均无命名冲突；`ChoiceFilterControlBarItem` 新增成员均不与 `NSFilterControlBarItem` / `NSBarItem` 撞名。
  - 按 `AGENTS.md` 规定，对系统类 `NSEvent`、`NSAppearance`、`NSImage` 的扩展必须落在 `UIFoundationToolbox` 的 `.box` 命名空间下。
  - `UIFoundationToolbox/AppKit/NSEvent+.swift` 已有 `isNoModifierPressed`（检查 `.deviceIndependentFlagsMask`），**绝不可**用于列表键判断：AppKit 会为小键盘 Enter（keyCode 76）附带 `.numericPad`、为 Forward Delete（keyCode 117）附带 `.function`，二者都落在 `.deviceIndependentFlagsMask` 内；必须只过滤 `[.shift, .control, .option, .command]`。
  - `NSAppearance` 的 `vibrancyCompositingFilter` 返回 Core Animation 私有合成滤镜 `"plusL"` / `"plusD"`（参见 `PlaybackSlider.swift:88`），因此应归入 `UIFoundationAppleInternal`，仅公开变体属性 `nonVibrantVariant` / `vibrantVariant` 留在 `UIFoundationToolbox`。
  - `UIFoundation` 平台下限为 `.macOS(.v14)`：`NSView.displayLink(target:selector:)` 为 macOS 14+，TextKit 2 为 macOS 12+，均满足下限；macOS 26/27 专属逻辑全部由 `#available(macOS 26.0, *)` / `#unavailable(macOS 27.0)` / `#unavailable(macOS 26.0)` 守卫。
- **可迁入的既有回归测试**：`RuntimeViewerAppUITests` 中已有 13 份高质量单元测试（覆盖 `StatefulOutlineView` 6 组契约、`NavigatorScrollViewLayout`、`ToolbarScrollPocketContainerView`、`FloatingBarSafeAreaLayout`、`TagButton`、`ChoiceFilterControlBarItem`、`NSEvent` 列表键、`ApplicationIconMask`、`DeviceGlyph`、`StackedHeightSharing`、`FrameTimingSummary` 与 `HorizontalSeparatorView` 分栏锁死复现），可去业务依赖后迁入 `Tests/UIFoundationTests/`。

## 提议方案

按本库既有四层 target 边界分批迁入，不新增任何 product 或 trait，统一采用 `#if canImport(AppKit) && !targetEnvironment(macCatalyst)` 平台守卫（跨平台算法放 `UIFoundationUtilities`）：

1. **条件依赖布线（`Package.swift`）**：
   - `UIFoundationAppleInternal` 在 `traits: ["AppKitPlus"]` 下条件依赖 `AppKitPlus`。
   - `UIFoundationAppKit` 保持零私有头文件依赖；同步更新 `Package.resolved` 的 `originHash`，维持现有 pins 不变。
2. **工具与纯算法层（`UIFoundationUtilities` + `UIFoundationToolbox` + `UIFoundationAppKit/Utilities`）**：
   - `UIFoundationUtilities` 新增跨平台水位线分高算法 `StackedHeightSharing`。
   - `UIFoundationAppKit/Utilities/` 新增 RAII 事件监听 `EventMonitor`（补充显式 `invalidate()`，存非可选 `[Any]`）与设备图标渲染 `DeviceGlyph`（复用 `UIFoundationToolbox` 的 `NSWorkspace.shared.box.deviceSymbolName`，放在 `UIFoundationAppKit` 以确保伞包 `import UIFoundation` 直接暴露顶层类型）。
   - `UIFoundationToolbox/AppKit/` 既有 `.box` 文件中补充 `NSEvent.box.{isReturnKeyPress,isDeleteKeyPress}`、`NSAppearance.box.{nonVibrantVariant,vibrantVariant}` 与 `NSImage.box.applyingApplicationIconMask()`。
3. **AppKit 控件与性能层（`UIFoundationAppKit`）**：
   - 修复 `Divider`：新增 `orientation: NSUserInterfaceLayoutOrientation = .horizontal`（默认参数 100% 源码兼容 `Divider()`）并覆写 `intrinsicContentSize` 返回 `(noIntrinsicMetric, 1)` 或 `(1, noIntrinsicMetric)`，根治初次零宽布局锁死分栏问题。
   - 新增 `LoadingButton`（去 `SnapKit` 改原生约束）、`TagButton`（macOS 27 非点击透传 `hitTest`）、`SwitchButton` / `CheckboxButton` 带样式标题构造器（去 `NSAttributedStringBuilder` 依赖）、`SelfSizingTableView.scrollableNavigationListTableView(minimumHeight:)`、`FloatingBarSafeAreaLayout`、以及 `#if AppKitPlus && canImport(AppKitPlus)` 守卫的 `ChoiceFilterControlBarItem`。
   - 新增 `StatefulOutlineView`（完整保留 6 条 AppKit 行为契约，并在 `#if AppleInternal` 下于 `delegate` `didSet` 自动关闭 `_estimatesRowHeights`）、`LineNumberRulerView`（原 `ContentLineNumberRulerView`，去除业务前缀）以及 `FrameTimingSummary` + `ScrollViewScrollingBenchmark`。
4. **私有 API 滚动口袋组合与系统补丁（`UIFoundationAppleInternal`）**：
   - 在既有 `ScrollView/` 下新增 `NavigatorScrollViewLayout`、`ScrollPocketBarView`（改为 `open class` 便于直接继承）、`ScrollPocketFilterControlBar`（原 `NavigatorFilterControlBar`，`open class`，受 `AppKitPlus && canImport(AppKitPlus)` 守卫）、`ToolbarScrollPocketContainerView`（去 `SnapKit` 改原生约束）。
   - 在 `Toolbar/`、`Menu/`、`Appearance/` 下新增 `NSToolbarItemViewerOverflowFix`（补幂等 `isInstalled` 守卫）、`SystemAutoFillMenuSuppression` 与 `NSAppearance.box.vibrancyCompositingFilter`。
5. **文档与插件同步**：
   - 新增 `Documentations/StatefulOutlineView.md`，扩展 `Documentations/ScrollPockets.md` 纳入新增四个组合类型，更新 `Documentations/AppKitPlus.md`、`Documentations/README.md`、`AGENTS.md` 索引行，以及 `AgentPlugins/uifoundation/skills/uifoundation-widgets/SKILL.md` 与两份 `plugin.json` 版本号。

### 非目标

- **不同步修改 `RuntimeViewer` 回接或清理旧文件**：本批次仅完成 `UIFoundation` 侧上移与独立验证，待发布/稳定后另开批次切回 `RuntimeViewer` 并删除其 11 个重复文件。
- **不迁入 `WordCloudLayout` / `WordCloudView`**：词云属于特定数据可视化组件，`Machina` 无需求，避免给公共底座增加低频渲染代码。
- **不迁入 `TabStripView`**：仅限 iOS/visionOS，当前聚焦 macOS 桌面共享组件。
- **不导出 `Then`**：本库刻意将 `Then` 维持为 `internal` 协议，不改变该约定。
- **不迁入 `HorizontalSeparatorView.makeForStackedNavigatorLayout()`**：属于 `RuntimeViewer` 特定页面在 `< macOS 26` 下的业务工厂，不放进通用 `Divider`。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Package.swift`、`Package.resolved` | 修改 | 给 `UIFoundationAppleInternal` 加条件 `AppKitPlus` 边，更新 `originHash` | 承载 `ScrollPocketFilterControlBar`，同时保持默认构建零新增依赖与 `UIFoundationAppKit` 零私有头污染 | 1 |
| `Sources/UIFoundationUtilities/StackedHeightSharing.swift` · `StackedHeightSharing` | 新增 | 跨平台多面板水位线公平分高纯算法 | 供 Inspector / 多列表面板共享高度分配 | 2 |
| `Sources/UIFoundationAppKit/Utilities/EventMonitor.swift` · `EventMonitor` | 新增 | RAII 封装全局/局部 `NSEvent` 监听，支持 `invalidate()` 与 `deinit` 自动清理 | 避免事件监听器泄漏，经伞包直接导出 | 2 |
| `Sources/UIFoundationToolbox/AppKit/NSEvent+.swift` · `.box` | 修改 | 新增 `isReturnKeyPress`、`isDeleteKeyPress` | 统一列表键盘判断，避免 `.function`/`.numericPad` 误判 | 2 |
| `Sources/UIFoundationToolbox/AppKit/NSAppearance+.swift` · `.box` | 修改 | 新增 `nonVibrantVariant`、`vibrantVariant` | 统一 vibrancy 外观与非活力外观互转 | 2 |
| `Sources/UIFoundationToolbox/AppKit/NSImage+.swift` · `.box` | 修改 | 新增 `applyingApplicationIconMask()` | 统一连续曲率超椭圆应用图标裁剪 | 2 |
| `Sources/UIFoundationAppKit/Utilities/DeviceGlyph.swift` · `DeviceGlyph` | 新增 | 复刻 Xcode 27 设备图标与渐变着色渲染 | 与 `UIFoundationToolbox` 的 `deviceSymbolName` 配套提供完整设备图标，经伞包直接导出 | 2 |
| `Sources/UIFoundationAppKit/Base/Divider.swift` · `Divider` | 修改 | 新增 `orientation`（默认 `.horizontal`）与 `intrinsicContentSize` 覆写 | 修复 `NSBoxSeparatorVisualProvider` 零宽首次布局锁死分栏 | 3 |
| `Sources/UIFoundationAppKit/Button/LoadingButton.swift` · `LoadingButton` | 新增 | `PushButton` 加载态子类，以原生 Auto Layout 居中 spinner | 去 `SnapKit` 上移可复用加载按钮 | 3 |
| `Sources/UIFoundationAppKit/Button/TagButton.swift` · `TagButton` | 新增 | `BadgeButton` 标签按钮，`isClickable == false` 时 `hitTest` 返回 `nil` | 满足 macOS 27 SDK 手势命中透传与无焦点抢占契约 | 3 |
| `Sources/UIFoundationAppKit/Button/StyleSplittedButton/SwitchButton.swift` · `SwitchButton` | 修改 | 新增不依赖 `NSAttributedStringBuilder` 的带样式标题便利构造器 | 简化复选框排版配置且无 trait 依赖 | 3 |
| `Sources/UIFoundationAppKit/Base/TableView.swift` · `SelfSizingTableView` | 修改 | 新增 `scrollableNavigationListTableView(minimumHeight:)` 工厂 | 固化无焦点闪烁与 `.inset` 后清选态高亮顺序 | 3 |
| `Sources/UIFoundationAppKit/Layout/FloatingBarSafeAreaLayout.swift` · `FloatingBarSafeAreaLayout` | 新增 | 监听兄弟悬浮栏 `frameDidChange` 同帧同步 `additionalSafeAreaInsets.top` | 避免 `viewDidLayout` 滞后一帧导致列表顶栏遮挡 | 3 |
| `Sources/UIFoundationAppKit/Filter/ChoiceFilterControlBarItem.swift` · `ChoiceFilterControlBarItem` | 新增 | `#if AppKitPlus && canImport(AppKitPlus)` 下泛型 pull-down 选项过滤项 | 固化空白第 0 项 face item 与可选中/反选交互 | 3 |
| `Sources/UIFoundationAppKit/Base/StatefulOutlineView.swift` · `StatefulOutlineView` | 新增 | 过滤态展开/选中恢复、避开悬浮栏滚动、macOS 27 单选拖拽、在屏 cell 复用、防抖持久化与 `#if AppleInternal` 关行高估算 | 核心可复用侧边栏与结果树基座 | 4 |
| `Sources/UIFoundationAppKit/Text/LineNumberRulerView.swift` · `LineNumberRulerView` | 新增 | TextKit 2 行号槽（原 `ContentLineNumberRulerView`） | 供纯文本/诊断视图复用，去除业务命名 | 4 |
| `Sources/UIFoundationAppKit/Benchmark/FrameTimingSummary.swift`、`ScrollViewScrollingBenchmark.swift` | 新增 | 帧间隔统计与 `CADisplayLink` + `CFRunLoopObserver` 滚动掉帧基准 | 供各 App 统一量化列表滚动性能 | 4 |
| `Sources/UIFoundationAppleInternal/ScrollView/NavigatorScrollViewLayout.swift`、`ScrollPocketBarView.swift`、`ScrollPocketFilterControlBar.swift`、`ToolbarScrollPocketContainerView.swift` | 新增 | 侧边栏全高滚动口袋布局、bar 样式基类（`NSView` 与 `NSFilterControlBar`）与多窗格独立顶栏容器（去 `SnapKit`） | 将 `0029`/`0038`/`0046` 底层封装提升为开箱即用布局层 | 5 |
| `Sources/UIFoundationAppleInternal/Toolbar/NSToolbarItemViewerOverflowFix.swift`、`Menu/SystemAutoFillMenuSuppression.swift`、`Appearance/NSAppearance+VibrancyFilter.swift` | 新增 | macOS 15 隐藏工具栏项溢出修复（补幂等守卫）、系统 AutoFill 菜单抑制、`vibrancyCompositingFilter` | 统一收敛跨 App 复用的系统私有补丁 | 5 |
| `Tests/UIFoundationTests/...` | 新增 | 迁入并补齐上述全部组件的单元测试与回归契约测试 | 锁定每一条 AppKit / macOS 26/27 行为不变式 | 2–5 |
| `Documentations/StatefulOutlineView.md`、`ScrollPockets.md`、`AppKitPlus.md`、`README.md`、`AGENTS.md`、`AgentPlugins/uifoundation/...` | 新增 / 修改 | 补齐组件契约文档、同步 `AppKitPlus` 影响范围、更新索引与 `uifoundation-widgets` skill 及插件版本 | 满足仓库文档与插件同步规定 | 6 |

## 架构图

### Target 依赖变化与组件落点

```text
UIFoundation (umbrella)
├── UIFoundationUtilities
│   └── + StackedHeightSharing
├── UIFoundationToolbox
│   └── AppKit/
│       ├── ~ NSEvent+.swift       (+ isReturnKeyPress, isDeleteKeyPress)
│       ├── ~ NSAppearance+.swift  (+ nonVibrantVariant, vibrantVariant)
│       └── ~ NSImage+.swift       (+ applyingApplicationIconMask)
├── UIFoundationAppKit
│   ├── existing conditional dep [traits: AppKitPlus] ──▶ AppKitPlus
│   ├── Utilities/
│   │   ├── + EventMonitor.swift
│   │   └── + DeviceGlyph.swift    (uses NSWorkspace.box.deviceSymbolName)
│   ├── Base/
│   │   ├── ~ Divider.swift               (+ orientation, intrinsicContentSize)
│   │   ├── ~ TableView.swift             (+ scrollableNavigationListTableView)
│   │   └── + StatefulOutlineView.swift   (#if AppleInternal: runtime _setEstimatesRowHeights:)
│   ├── Button/
│   │   ├── + LoadingButton.swift         (no SnapKit)
│   │   ├── + TagButton.swift
│   │   └── ~ StyleSplittedButton/SwitchButton.swift (+ title convenience init)
│   ├── Layout/ + FloatingBarSafeAreaLayout.swift
│   ├── Filter/ + ChoiceFilterControlBarItem.swift (#if AppKitPlus && canImport(AppKitPlus))
│   ├── Text/   + LineNumberRulerView.swift
│   └── Benchmark/ + FrameTimingSummary.swift, ScrollViewScrollingBenchmark.swift
└── UIFoundationAppleInternal [traits: AppleInternal]
    ├── existing dep ──▶ UIFoundationAppKit, UIFoundationAppleInternalObjC
    ├── + conditional dep [traits: AppKitPlus] ──▶ AppKitPlus
    ├── ScrollView/
    │   ├── + NavigatorScrollViewLayout.swift
    │   ├── + ScrollPocketBarView.swift
    │   ├── + ScrollPocketFilterControlBar.swift (#if AppKitPlus && canImport(AppKitPlus))
    │   └── + ToolbarScrollPocketContainerView.swift (no SnapKit)
    ├── Toolbar/    + NSToolbarItemViewerOverflowFix.swift
    ├── Menu/       + SystemAutoFillMenuSuppression.swift
    └── Appearance/ + NSAppearance+VibrancyFilter.swift
```

### 侧边栏与多窗格滚动口袋装配关系

```text
Sidebar Page (macOS 26+)                     Multi-Pane Editor Area (macOS 26+)
┌─ Host Container ─────────────────────┐     ┌─ ToolbarScrollPocketContainerView ──┐
│ FloatingBarSafeAreaLayout            │     │ Z-0: ScrollPocketView.captureView   │
│   barView (ScrollPocketBarView)      │     │      [top .. safeArea.top]          │
│     └── frameDidChange ──▶           │     │ Z-1: contentView (SplitView/Panes)  │
│         coveredView.additionalSafe   │     │      [all 4 edges]                  │
│         AreaInsets.top               │     │ Z-2: ScrollPocketView (edge: .top)  │
│                                      │     │      [top .. safeArea.top]          │
│ NavigatorScrollViewLayout            │     │      (independent backdrop group)   │
│   ├── top/inherited overlays ──▶     │     └─────────────────────────────────────┘
│   │   registerScrollPocketContainer  │
│   ├── bottom overlays (e.g.          │
│   │   ScrollPocketFilterControlBar)  │
│   └── StatefulOutlineView            │
│       └── selectRowBringingIntoView  │
└──────────────────────────────────────┘
```

## 界面原型图

无 —— 本提案只向公共库新增可复用的 AppKit 视图类、工具与布局协调器，不改变任何具体应用或示例程序的窗口界面排布。

## 详细设计

### 1. 工具与算法（`UIFoundationUtilities` / `UIFoundationToolbox`）

```swift
// Sources/UIFoundationUtilities/StackedHeightSharing.swift
public enum StackedHeightSharing {
    public struct Demand: Equatable, Sendable {
        public var minimum: CGFloat
        public var preferred: CGFloat
        public init(minimum: CGFloat, preferred: CGFloat)
    }

    public static func minimumHeight(of demands: [Demand], spacing: CGFloat) -> CGFloat
    public static func heights(for demands: [Demand], spacing: CGFloat, in height: CGFloat) -> [CGFloat]
}

// Sources/UIFoundationAppKit/Utilities/EventMonitor.swift
public final class EventMonitor {
    public convenience init()
    public func addGlobalMonitorForEvents(matching mask: NSEvent.EventTypeMask, handler block: @escaping (NSEvent) -> Void)
    public func addLocalMonitorForEvents(matching mask: NSEvent.EventTypeMask, handler block: @escaping (NSEvent) -> NSEvent?)
    public func invalidate()
}

// Sources/UIFoundationToolbox/AppKit/NSEvent+.swift
extension FrameworkToolbox where Base: NSEvent {
    public var isReturnKeyPress: Bool   // keyDown, keyCode in [36, 76], no [shift, control, option, command]
    public var isDeleteKeyPress: Bool   // keyDown, keyCode in [51, 117], no [shift, control, option, command]
}

// Sources/UIFoundationToolbox/AppKit/NSAppearance+.swift
extension FrameworkToolbox where Base: NSAppearance {
    public var nonVibrantVariant: NSAppearance
    public var vibrantVariant: NSAppearance
}

// Sources/UIFoundationToolbox/AppKit/NSImage+.swift
extension FrameworkToolbox where Base: NSImage {
    public func applyingApplicationIconMask() -> NSImage
}

// Sources/UIFoundationAppKit/Utilities/DeviceGlyph.swift
public enum DeviceGlyph {
    public static func image(forModelIdentifier modelIdentifier: String, operatingSystemVersion: String, isSimulator: Bool) -> NSImage?
    public static func symbolImage(forModelIdentifier modelIdentifier: String, operatingSystemVersion: String, isSimulator: Bool) -> NSImage?
}
```

### 2. AppKit 控件、布局与基准（`UIFoundationAppKit`）

```swift
// Sources/UIFoundationAppKit/Base/Divider.swift
public final class Divider: Box {
    public let orientation: NSUserInterfaceLayoutOrientation
    public init(orientation: NSUserInterfaceLayoutOrientation = .horizontal)
    public override var intrinsicContentSize: NSSize
}

// Sources/UIFoundationAppKit/Button/LoadingButton.swift & TagButton.swift
open class LoadingButton: PushButton {
    public var isLoading: Bool = false
}

public final class TagButton: BadgeButton {
    public var isClickable: Bool = true
}

// Sources/UIFoundationAppKit/Button/StyleSplittedButton/SwitchButton.swift
extension SwitchButton {
    public convenience init(
        title: String,
        titleFont: NSFont? = nil,
        titleColor: NSColor? = nil,
        titleSpacing: CGFloat = 5.0
    )
}

// Sources/UIFoundationAppKit/Base/TableView.swift
extension SelfSizingTableView {
    public static func scrollableNavigationListTableView(
        minimumHeight: CGFloat = 80
    ) -> (scrollView: SelfSizingScrollView, tableView: SelfSizingTableView)
}

// Sources/UIFoundationAppKit/Layout/FloatingBarSafeAreaLayout.swift
@MainActor
public final class FloatingBarSafeAreaLayout: NSObject {
    public let barView: NSView
    public let coveredView: NSView
    public init(barView: NSView, coveredView: NSView)
}

// Sources/UIFoundationAppKit/Filter/ChoiceFilterControlBarItem.swift (#if AppKitPlus && canImport(AppKitPlus))
public final class ChoiceFilterControlBarItem<Choice: CaseIterable & CustomStringConvertible & Equatable>: NSFilterControlBarItem {
    public var selectedChoice: Choice?
    public var selectionChanged: ((Choice?) -> Void)?
    public init(image: NSImage?, alternateImage: NSImage?)
}

// Sources/UIFoundationAppKit/Base/StatefulOutlineView.swift
open class StatefulOutlineView: OutlineView {
    open var preservesSelectedItemAcrossReloads: Bool = false
    open var expansionAutosaveName: String?
    open var persistentObjectForExpansion: ((Any) -> String?)?
    open var itemForExpansionPersistentObject: ((String) -> Any?)?
    open var keyDownHandler: ((NSEvent) -> Bool)?

    open func beginFiltering()
    open func endFiltering()
    public func expandItems<Item: Hashable>(_ items: some Sequence<Item>)
    public func selectRowBringingIntoView(_ row: Int)
    open func restoreExpansionFromAutosave()
}

// Sources/UIFoundationAppKit/Text/LineNumberRulerView.swift
public final class LineNumberRulerView: NSRulerView {
    public var gutterBackgroundColor: NSColor = .textBackgroundColor
    public var lineNumberColor: NSColor
    public func reload()
}

// Sources/UIFoundationAppKit/Benchmark/FrameTimingSummary.swift & ScrollViewScrollingBenchmark.swift
public struct FrameTimingSummary: Equatable, Sendable {
    public let frameCount: Int
    public let nominalFrameDuration: TimeInterval
    public let elapsedDuration: TimeInterval
    public let medianWorkDuration: TimeInterval
    public let percentile95WorkDuration: TimeInterval
    public let maximumWorkDuration: TimeInterval
    public let framesOverBudget: Int
    public let missedFrameCount: Int
    public let hitchTimeRatio: Double
    public init(frameIntervals: [TimeInterval], workDurations: [TimeInterval], nominalFrameDuration: TimeInterval)
}

@MainActor
public final class ScrollViewScrollingBenchmark: NSObject {
    public enum Motion: Equatable, Sendable {
        case steady(pointsPerSecond: Double, startFraction: Double)
        case wheelTicks(linesPerTick: Int, framesBetweenTicks: Int)
        case none
    }
    public struct Pass: Equatable, Sendable {
        public var name: String
        public var motion: Motion
        public var duration: TimeInterval
        public init(name: String, motion: Motion, duration: TimeInterval)
    }
    public struct PassResult: Equatable, Sendable {
        public let pass: Pass
        public let summary: FrameTimingSummary
        public let mainThreadSummary: FrameTimingSummary
        public let scrolledDistance: CGFloat
    }
    public init(scrollView: NSScrollView)
    public func run(_ pass: Pass) async -> PassResult
}
```

### 3. 滚动口袋布局与系统补丁（`UIFoundationAppleInternal`）

```swift
// Sources/UIFoundationAppleInternal/ScrollView/NavigatorScrollViewLayout.swift
@MainActor
public final class NavigatorScrollViewLayout: NSObject {
    public static let topContentInsetBeyondSafeArea: CGFloat = 8
    public let scrollView: NSScrollView
    public let topOverlayViews: [NSView]
    public let bottomOverlayViews: [NSView]
    public var inheritedTopOverlayViews: [NSView]
    public init(scrollView: NSScrollView, topOverlayViews: [NSView] = [], bottomOverlayViews: [NSView] = [])
    public func update()
    public func invalidate()
}

// Sources/UIFoundationAppleInternal/ScrollView/ScrollPocketBarView.swift
open class ScrollPocketBarView: NSView {
    @available(macOS 26.0, *)
    open override var _scrollPocketElementStyle: Int { NSView.barScrollPocketElementStyle }
}

// Sources/UIFoundationAppleInternal/ScrollView/ScrollPocketFilterControlBar.swift
// (#if AppKitPlus && canImport(AppKitPlus))
open class ScrollPocketFilterControlBar: NSFilterControlBar {
    @available(macOS 26.0, *)
    open override var _scrollPocketElementStyle: Int { NSView.barScrollPocketElementStyle }
}

// Sources/UIFoundationAppleInternal/ScrollView/ToolbarScrollPocketContainerView.swift
@MainActor
public final class ToolbarScrollPocketContainerView: NSView {
    public let contentView: NSView
    public init(contentView: NSView)
}

// Sources/UIFoundationAppleInternal/Toolbar/NSToolbarItemViewerOverflowFix.swift
public enum NSToolbarItemViewerOverflowFix {
    public static func install()
}

// Sources/UIFoundationAppleInternal/Menu/SystemAutoFillMenuSuppression.swift
public enum SystemAutoFillMenuSuppression {
    public static func install()
}

// Sources/UIFoundationAppleInternal/Appearance/NSAppearance+VibrancyFilter.swift
extension FrameworkToolbox where Base: NSAppearance {
    public var vibrancyCompositingFilter: String
}
```

### 4. 必须保留的底层不变式

- **`StatefulOutlineView`**：
  - 保留 `open override func mouseDown(with event: NSEvent) { super.mouseDown(with: event) }` 以触发 macOS 27 TN3212 单选拖拽与 first-responder 回退。
  - 在 `delegate` `didSet` 中（`#if AppleInternal`）经 `class_getInstanceMethod` 动态查找并调用 `_setEstimatesRowHeights:` 置 `false`（不导入 `UIFoundationAppleInternalObjC`，避免 `NSView_Private.h` 的 `<CALayerDelegate>` 污染 `FilterUI`）。
  - 保留在屏 cell 跨 `reloadData()` 复用池于 `viewWillDraw()` 清空、`dataStructureVersion` 防止异步换树写回陈旧空展开集、以及 `selectRowBringingIntoView` 先滚动布局再选中的顺序。
- **`NavigatorScrollViewLayout`**：保持 `scrollView.automaticallyAdjustsContentInsets = true` 且 `contentView.automaticallyAdjustsContentInsets = false`；macOS 26 设 style 2、macOS 27+ 保持默认 0；开启 `scrollPocketSeparatorsStopAtScroller = true`；更新 inset 时按 `bounds.minY + previousContentInsets.top` 保持滚动距离。
- **`ToolbarScrollPocketContainerView`**：严格维持 `[captureView, contentView, toolbarScrollPocketView]` 的 subview Z-order，前后两层底边均约束到 `safeAreaLayoutGuide.topAnchor`。
- **`SystemAutoFillMenuSuppression`**：仅写 `UserDefaults.standard.register(defaults:)`（不污染磁盘 plist），且文档显式强调必须在首次 `NSApplication.mainMenu` 赋值前调用（`_NSGetBoolAppConfig` 静态缓存）。
- **`NSToolbarItemViewerOverflowFix`**：仅在 `#unavailable(macOS 26.0)` 生效并增加 `isInstalled` 幂等保护，避免重复 swizzle。
- **`SelfSizingTableView.scrollableNavigationListTableView`**：`selectionHighlightStyle = .none` 必须在 `style = .inset` 之后设置。

## 影响

### 源码兼容性（source compatibility）

- **纯新增**：所有新类型、工厂与 `.box` 属性均为新增。`Divider.init(orientation: .horizontal)` 通过默认参数 100% 兼容既有无参 `Divider()`；`Package.swift` 中新增的 `UIFoundationAppleInternal -> AppKitPlus` 条件边受既有 opt-in trait（`AppKitPlus`）约束，默认构建无新增依赖。

### 下游影响

- **本仓库 target**：`UIFoundationUtilities`、`UIFoundationToolbox`、`UIFoundationAppKit`、`UIFoundationAppleInternal` 与 `UIFoundationTests`。
- **`Machina`**：升级依赖版本后可直接取用全套通用控件、大纲基座与滚动口袋布局。
- **`RuntimeViewer`**：本批次零破坏；后续回接批次中可将 `RuntimeViewerUI` 与宿主入口对应文件替换为本库 API，并删除 11 个重复文件（留意 `ContentLineNumberRulerView` → `LineNumberRulerView`、`NavigatorFilterControlBar` → `ScrollPocketFilterControlBar`、`ApplicationIconMask.applied(to:)` → `.box.applyingApplicationIconMask()`、`NSEvent` / `NSAppearance` 迁至 `.box`）。
- **`MachOKitUI`、`PrivateSymbols`、`XCOrganizer`、`StarLight`**：源码完全兼容；若直接使用了 `Divider()`，将自动受益于防分栏锁死修复。

### 文档与示例

- 发版说明可记一句：新增 `StatefulOutlineView`、`LineNumberRulerView`、`FloatingBarSafeAreaLayout`、`LoadingButton`、`TagButton`、`DeviceGlyph`、`StackedHeightSharing`、`ScrollViewScrollingBenchmark` 与 `AppleInternal` 滚动口袋布局套件，并修复 `Divider` 在分栏中的初始固有尺寸问题。

## 落地步骤

1. **[x] 配置条件依赖并锁定 `Package.resolved`** —— `Package.swift`、`Package.resolved`
   - 行为：`swift build`（默认无 trait）、`swift build --traits AppleInternal`、`swift build --traits AppKitPlus` 与全 trait 组合全部编译通过，且 `Package.resolved` 保留 `AppKitPlus-Release` pin 与匹配的新 `originHash`。
2. **[x] 迁入工具与纯算法层并补齐测试** —— `StackedHeightSharing`、`EventMonitor`、`NSEvent+.swift`、`NSAppearance+.swift`、`NSImage+.swift`、`DeviceGlyph`
   - 行为：`StackedHeightSharing` 覆盖全拟合、溢出均分、固定项与低于最小高度夹紧。
   - 行为：`NSEvent.box.isReturnKeyPress` / `isDeleteKeyPress` 接受带 `.numericPad` 的小键盘 Enter 与带 `.function` 的 Forward Delete，并拒绝带修饰键的按键。
   - 行为：`NSImage.box.applyingApplicationIconMask()` 裁剪正方形图标为连续圆角超椭圆、保留点尺寸且原样返回非正方形图。
   - 行为：`DeviceGlyph` 区分实体机三色渐变与模拟器单色，型号优先于平台且未知 iOS 型号回退到 iPhone。
   - 行为：`EventMonitor` 在 `invalidate()` 与释放时安全撤销监听，`NSAppearance.box` 正确往返活力与非活力外观。
3. **[x] 迁入 AppKit 控件、布局与 `Divider` 修复并补齐测试** —— `Divider`、`LoadingButton`、`TagButton`、`SwitchButton`、`SelfSizingTableView`、`FloatingBarSafeAreaLayout`、`ChoiceFilterControlBarItem`
   - 行为：`Divider()` 与 `Divider(orientation: .vertical)` 返回对应轴的固有尺寸，且不再锁死 `NSSplitViewController` 侧栏分隔线。
   - 行为：`LoadingButton` 加载态隐藏文字与图标并禁用点击，恢复后原样还原，零 `SnapKit` 依赖。
   - 行为：`TagButton` 在 `isClickable == false` 时 `hitTest` 返回 `nil` 透传给所在行并切换无障碍角色为 `.staticText`。
   - 行为：`FloatingBarSafeAreaLayout` 在首帧布局与悬浮栏改高时同帧更新 `coveredView.additionalSafeAreaInsets.top`。
   - 行为：`ChoiceFilterControlBarItem` 在开启 `AppKitPlus` 时自动构造空白第 0 项 face item、支持选中与反选且编程赋值不误触发回调。
   - 行为：`SelfSizingTableView.scrollableNavigationListTableView()` 配置 `refusesFirstResponder = true` 且在 `.inset` 后维持 `selectionHighlightStyle == .none`。
4. **[x] 迁入重型视图与滚动基准并迁移回归测试** —— `StatefulOutlineView`、`LineNumberRulerView`、`FrameTimingSummary`、`ScrollViewScrollingBenchmark`
   - 行为：`StatefulOutlineView` 通过 6 组核心回归测试（过滤态展开与选中保护、按层批量展开、避开悬浮栏与浮动分组头滚动、`reloadData()` 在屏 cell 复用、防抖展开持久化与版本陈旧保护、`#if AppleInternal` 下重设 `delegate` 自动关行高估算）。
   - 行为：`LineNumberRulerView` 正确解析 TextKit 2 段落首行行号并在内容变化后刷新槽宽。
   - 行为：`FrameTimingSummary` 与 `ScrollViewScrollingBenchmark.originY` 通过帧预算、掉帧比例、百分位与折返计算测试。
5. **[x] 迁入 `UIFoundationAppleInternal` 滚动口袋布局与系统补丁并补齐测试** —— `NavigatorScrollViewLayout`、`ScrollPocketBarView`、`ScrollPocketFilterControlBar`、`ToolbarScrollPocketContainerView`、`NSToolbarItemViewerOverflowFix`、`SystemAutoFillMenuSuppression`、`NSAppearance+VibrancyFilter`
   - 行为：`NavigatorScrollViewLayout` 在 macOS 26/27 下正确管理顶/底 overlay、继承 overlay 去重注销、保持滚动偏移、设置 `scrollPocketSeparatorsStopAtScroller` 与区分 26/27 pocket 样式。
   - 行为：`ScrollPocketBarView` 与（开 `AppKitPlus` 时的）`ScrollPocketFilterControlBar` 均返回 `NSView.barScrollPocketElementStyle`。
   - 行为：`ToolbarScrollPocketContainerView` 维持 `[captureView, contentView, toolbarScrollPocketView]` 层序、将前后层约束在顶栏安全区带并拥有独立 backdrop group，且零 `SnapKit` 依赖。
   - 行为：`NSToolbarItemViewerOverflowFix.install()` 具备幂等性且在 macOS 26+ 为 no-op；`SystemAutoFillMenuSuppression.install()` 注册非持久化默认值；`NSAppearance.box.vibrancyCompositingFilter` 按深浅返回 `"plusL"` / `"plusD"`。
6. **[x] 补齐文档与 Agent 插件并执行全矩阵验证** —— `Documentations/StatefulOutlineView.md`、`ScrollPockets.md`、`AppKitPlus.md`、`README.md`、`AGENTS.md`、`AgentPlugins/uifoundation/`
   - 行为：新增与更新组件指南，同步 `uifoundation-widgets` skill 并递增两份 `plugin.json` 版本号。
   - 行为：默认无 trait、仅 `AppleInternal`、仅 `AppKitPlus` 与全 trait 构建和测试全部通过，测试输出完整包含 `Test run with … tests` 汇总行。

## 实测结果

在 macOS 27（arm64）上经 `queued-build` 使用独立 scratch 路径验证四组 trait 矩阵，原始退出码均为 `0` 且完整输出 `Test run with … tests` 汇总行：

- **默认无 trait**：`swift test` 退出码 `0` —— 共 **443 项**测试通过（`SelfSizingRowViewsTests` XCTest 9 项 + `UIFoundationWindowedRowsTests` 55 项 + `UIFoundationTests` 362 项 + `UIFoundationSettingsMacrosTests` 17 项）。
- **仅 `AppleInternal`**：`swift test --traits AppleInternal --filter "NavigatorScrollViewLayoutTests|StatefulOutlineViewRowGeometryTests|ToolbarScrollPocketContainerViewTests|AppleInternalSystemFixesTests|ScrollPocketTests|TableViewRowHeightEstimationTests"` 退出码 `0` —— 6 个套件共 **67 项**通过（含 `TableViewRowHeightEstimationTests` 1 项预期 known issue）。
- **仅 `AppKitPlus`**：`swift test --traits AppKitPlus --filter "ChoiceFilterControlBarItemTests|LayerBackedViewBaseClassTests|DividerTests|BasicAppKitWidgetsTests"` 退出码 `0` —— 4 个套件共 **18 项**通过。
- **全部 13 个可选 trait**：`swift build --traits AppKitPlus,AppleInternal,FilterUI,IDEIcons,Navigation,NSAttributedStringBuilder,QuickActionBar,Settings,SpotlightPanel,StatusItemController,SystemHUD,TabBar,WelcomePanel` 退出码 `0`；同组 `swift test` 覆盖全部新增与既有金丝雀套件（22 个套件）退出码 `0`，共 **152 项**通过。
- **未运行项**：`UIFoundationExample-macOS` 示例工程、依赖 `actool` 的 `FilterResourcesTests` 及 Mac Catalyst `UIKitNotificationMessageParityTests` 未运行（本批次未触及示例工程、`FilterUI` 资源目录或 UIKit 通知消息）。

## 后续项

- **第二批（`SourceEditorExtensions`）**：在 `Personal/Library/macOS/SourceEditorExtensions` 独立建包，抽离 `RuntimeViewerSourceEditorBridge` 并补齐自定义 `SourceEditorLanguage` 注册点。
- **第三批（`IDEKit`）**：在 `Personal/Library/macOS/IDEKit` 独立建包，抽离零 `RxSwift` 的 `IDEKitCore` 与 `IDEKit` 外壳层。
- **`RuntimeViewer` 回接**：另开批次将 `RuntimeViewer` `next` 切回使用本批 `UIFoundation` 新 API，并删除 `RuntimeViewerUI` 中 11 个重复文件。
- **低频与跨端组件**：`WordCloudLayout` / `WordCloudView` 与 iOS/visionOS `TabStripView` 待出现第二个使用方时再按需迁移。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-21 | Created as Draft | 启动从 `RuntimeViewer` 向公共库抽取可复用 UI 的第一批：先将零业务的通用控件、工具与 `AppleInternal` 滚动口袋布局上移至 `UIFoundation`，采用轻量提案流程，暂不回接 `RuntimeViewer`。 |
| 2026-12-21 | 架构定案 | 保留 `StatefulOutlineView` 在无 trait 的 `UIFoundationAppKit`，通过 `UIFoundationAppKit` 对 `UIFoundationAppleInternalObjC` 的 `AppleInternal` 条件依赖实现 `#if AppleInternal` 下自动关闭行高估算，避免 App Store 目标无法使用它；给 `UIFoundationAppleInternal` 增加 `AppKitPlus` 条件依赖承载 `ScrollPocketFilterControlBar`。 |
| 2026-12-21 | API 命名定案 | 依 `apple-style-api-design` 去除下游痕迹并贴合 `.box` 约定：`ContentLineNumberRulerView` → `LineNumberRulerView`、`NavigatorFilterControlBar` → `ScrollPocketFilterControlBar`（与 `ScrollPocketBarView` 对称且改为 `open`）、`ApplicationIconMask.applied(to:)` → `NSImage.box.applyingApplicationIconMask()`、`NSEvent` 与 `NSAppearance` 扩展进入 `.box`（私有滤镜入 `UIFoundationAppleInternal`）、`Divider` 新增带默认值的 `orientation:` 参数以兼容既有无参调用。 |
| 2026-12-21 | 范围取舍 | 否决本批迁入 `WordCloudLayout`/`WordCloudView`（`Machina` 无需求）、`TabStripView`（仅 iOS/visionOS）、导出 `Then`（违背本库 internal 约定）与 `makeForStackedNavigatorLayout()`（下游页面专用工厂）。 |
| 2026-12-21 | Accepted | 用户批准提案，按当前会话模式启动 6 步实现（未启用额外可选工序）。 |
| 2026-12-21 | 实测修正 | 全 trait 构建实测发现 `UIFoundationAppKit` 导入 `UIFoundationAppleInternalObjC` 会因 `NSView_Private.h` 的 `<CALayerDelegate>` 导致 `FilterSearchField` 报冗余遵循错误；撤回该条件边，改为 `StatefulOutlineView` 在 `#if AppleInternal` 下经 ObjC runtime 动态调用 `_setEstimatesRowHeights:`。 |
| 2026-12-21 | 模块落点与边界完善 | 核查发现 `UIFoundation` 伞包未 `@_exported import UIFoundationToolbox`，将顶层类型 `DeviceGlyph` 与 `EventMonitor` 落位到 `UIFoundationAppKit/Utilities/` 以确保 `import UIFoundation` 直接可见；同时补齐 `StatefulOutlineView` 过滤态空展开折叠、切换 `expansionAutosaveName` 失效待写与同轮次版本刷新、`LoadingButton` 恢复 `isEnabled`、`LineNumberRulerView` 绑定延迟 `scrollView` 与空文档字号回退、`NavigatorScrollViewLayout.invalidate()` 与 `constrainBoundsRect` 滚动钳位、`ScrollViewScrollingBenchmark` 负位移折返，以及动态 ObjC 方法签名对齐 `ObjCBool`，并同步 `AppKitPlus.md`。 |
| 2026-12-21 | 实现完成 | 实现完成，待用户看过后收尾；文档同步已覆盖 `StatefulOutlineView.md`、`ScrollPockets.md`、`AppKitPlus.md`、`Documentations/README.md`、`AGENTS.md` 与 `uifoundation-widgets` 插件（`1.11.0`），无新增术语需登记。 |
| 2026-12-22 | Implemented | 正式收尾编号 `0054` 并合入 `main`；配套文档已登记 `StatefulOutlineView.md`、`ScrollPockets.md`、`AppKitPlus.md`，确认无新增本库专有术语需登记。 |
