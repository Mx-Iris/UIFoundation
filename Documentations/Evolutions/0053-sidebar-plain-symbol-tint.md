# 0053 - 设置侧栏的单色图标交给系统侧栏着色

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-16
- **最后更新**: 2026-12-18
- **所属愿景**: 无
- **关联提案**: [0002](0002-reusable-settings-window.md)（可复用设置窗口，`SettingsPage.Icon` 的来处）
- **实现分支 / PR**: `feature/sidebar-plain-symbol-tint`
- **配套文档**: 使用指南 [`SettingsWindow.md`](../SettingsWindow.md) 讲 `SettingsPage.Icon` 的一段
- **网页版**: 同目录同名的 `.html`

## 摘要

在 macOS 上，`SettingsPage.Icon.plainSymbol(_:tint:)` 不传 `tint` 时，不再把图标涂成主标签色，而是交给系统侧栏着色：
平时用 app 的强调色，选中那一行由系统画成白色——和 Xcode、Finder 的设置侧栏一样。传了 `tint` 的照旧用那个颜色；其他平台照旧。
XCOrganizer、LookInside 的侧栏图标升级后从主标签色（深色外观下白、浅色下黑）变成强调色；LyricsX 要把侧栏改用 `plainSymbol:` 才会变。

## 动机

- **做不出系统侧栏的样子。** `SettingsPageIcon` 给 `.plainSymbol` 硬设了前景色：`.foregroundStyle(tint ?? .primary)`
  （`Sources/UIFoundationSettingsUI/SettingsPageIcon.swift:28`）。不传颜色是主标签色（深色外观下是白色）；传强调色则选中那一行
  仍是强调色，叠在系统的强调色选中高亮上看不清。系统侧栏「平时强调色、选中变白」的效果，宿主怎么传参数都拿不到。
- **有宿主要这个样子。** LyricsX 的设置窗口侧栏现在用 `.symbol` 的底色方块，用户看过后要求改成 Xcode 设置窗口那样的
  单色线条图标（强调色、选中变白）。
- **硬设的主标签色本身也不是系统的默认。** 侧栏里的 `Label` 图标本来就会被系统着色，`.plainSymbol` 的「不传颜色」反而盖掉了它。

## 前期调研

- **系统怎么给侧栏图标着色**（Apple 文档 `ListItemTint`）：「On iOS and macOS, sidebars apply the tint color to `Label` icons,
  which otherwise use the app's accent color by default.」`listItemTint(_:)` 传 `nil` 表示「avoid overriding the inherited tint」。
  所以 `List(.sidebar)` 里一个 `Label` 的图标只要不被设前景色，就是 app 的强调色，选中行的反色由列表自己处理。
- **侧栏行的写法**：`SettingsRootView` 的侧栏是 `List(pages, selection:)`，每行 `Label { Text(page.title) } icon: { SettingsPageIcon(page.icon, size:) }`
  （`Sources/UIFoundationSettingsUI/SettingsRootView.swift:168-173`）。图标在 `Label` 的 icon 位置上，系统的着色会作用到它，
  前提是里面的 `Image` 没有自己的 `foregroundStyle`。
- **工具栏样式不受影响**：工具栏标签的图标走 `SettingsToolbarIcon`，把 `.plainSymbol` 画成模板图，由工具栏着色（0047），不经 `SettingsPageIcon`。
- **谁在用 `.plainSymbol`**（检索本机各仓库）：XCOrganizer `XCOrganizer/Settings/SettingsWindow.swift` 4 处、LookInside
  `LookInside/Settings/SettingsPages.swift` 2 处，都不传 `tint`；LyricsX 只在工具栏样式的 6 个经典页用（走 `SettingsToolbarIcon`，不受影响）。
  RuntimeViewer、MachOKitUI、PrivateSymbols 不用。
- **推测**：传了 `tint` 时选中行仍不反色，这次不改（见非目标）。活动窗口里用强调色、选中变白，按文档成立，由用户在 LyricsX 里看。

## 提议方案

- `.plainSymbol(name, tint: nil)`：在 macOS 上图标不设前景色，由所在的容器决定颜色。在设置侧栏里就是系统的侧栏着色：
  app 的强调色，选中行由系统画成白色；宿主若对侧栏用了 `listItemTint(_:)`，就用那个颜色。iOS、Mac Catalyst、visionOS 上页面列表不是侧栏，
  未加样式的图标会被怎样着色没有验证过，照旧画成主标签色。
- `.plainSymbol(name, tint: someColor)`：照旧用那个颜色，选中行也不变。
- 文档注释与使用指南改成新说法；`.symbol`、`.text`、`.image` 三种带底色方块的图标不变；工具栏样式不变。
- 版本发 `0.55.0`：这是一处看得见的默认行为变化，按 0.x 的惯例升 minor。

### 非目标

- **传了 `tint` 时选中行也反色**：要改成 `listItemTint(.fixed(tint))` 之类的做法，这次没有宿主需要，也没有实测，不顺手改。
- **给 `.plainSymbol` 加新参数或新增一种图标**：「不传颜色就交给系统」与 SwiftUI `listItemTint(nil)` 的意思一致，不需要新接口。
- **带底色方块的图标改着色规则**：那是 System Settings 的样子，与本提案无关。
- **iOS、Mac Catalyst、visionOS 上改默认颜色**：那里的页面列表不是侧栏，改了没法在这次验证。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Sources/UIFoundationSettingsUI/SettingsPageIcon.swift` · `SettingsPageIcon` | 修改 | `.plainSymbol` 只在传了 `tint` 时设前景色 | 不传颜色时交给侧栏着色 | 1 |
| `Sources/UIFoundationSettingsUI/SettingsPage.swift` · `SettingsPage.Icon.plainSymbol` 与 `init(_:id:plainSymbol:tint:content:)` 的文档注释 | 修改 | 写明 `tint` 为 `nil` 时用侧栏的颜色（强调色、选中变白） | 契约随行为改 | 1 |
| `Tests/UIFoundationTests/Settings/SettingsPageIconTests.swift` | 修改 | 离屏渲染侧栏 `List`，取图标像素判断颜色 | 锁住两条行为 | 1 |
| `Documentations/SettingsWindow.md` | 修改 | 讲 `SettingsPage.Icon` 那段改成新说法 | 指南随契约同批改 | 1 |
| `Documentations/Evolutions/README.md` | 修改 | 登记本提案 | 索引 | 1 |

## 架构图

```text
SettingsRootView (sidebar)
  List(pages, selection:)              system sidebar list: tints Label icons (accent; white when selected)
    Label { Text(title) } icon: {
      SettingsPageIcon(icon, size:)
        .plainSymbol(name, tint: nil)
-         Image(name).foregroundStyle(.primary)        overrides the sidebar's tint
+         Image(name)                                  takes the sidebar's tint (macOS; .primary elsewhere)
        .plainSymbol(name, tint: color)
          Image(name).foregroundStyle(color)           unchanged
        .symbol / .text / .image  -> badge             unchanged
    }

SettingsToolbarIcon (toolbar style)                      unchanged: template image, the toolbar tints it
```

## 界面原型图

无：不改任何排布，只改侧栏单色图标的颜色。

## 详细设计

```swift
// Sources/UIFoundationSettingsUI/SettingsPageIcon.swift
public var body: some View {
    switch icon {
    case .plainSymbol(let name, let tint):
        let glyph = Self.image(named: name)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
        if let tint {
            glyph.foregroundStyle(tint)
        } else {
            #if os(macOS)
            glyph            // the sidebar tints a Label's icon: the accent colour, white when selected
            #else
            glyph.foregroundStyle(.primary)
            #endif
        }
    case .symbol, .text, .image:
        badge
    }
}
```

测试的做法：把一行 `List { Label { Text("General") } icon: { … } }.listStyle(.sidebar)` 放进排在最后面的窗口里的 `NSHostingView`，
`cacheDisplay` 成位图后统计各颜色的像素数。窗口不是活动窗口，系统侧栏把图标都画成灰色、不论 `listItemTint` 设了什么，所以不传 `tint` 的那条
不找某个颜色，而是与同一侧栏里「同一字形、不设任何样式」的一行比较：两行的颜色分布完全相同，就说明图标没有自己的颜色、着色归侧栏；
旧写法的白色（浅色外观下黑色）字形会让两行不同；再要求这一行与「没有图标」的一行不同，免得列表没画出来时空跑通过。深浅两种外观各跑一遍。
传了红色的那条与带底色方块的那条找红色像素。

## 影响

### 源码兼容性（source compatibility）

纯行为变化，没有接口增删：所有现有调用都照常编译。不传 `tint` 的 `.plainSymbol` 侧栏图标在 macOS 上从主标签色变成侧栏着色，其他平台不变。

### 下游影响

- 本仓库：只有 `UIFoundationSettingsUI`，而且只有 macOS。
- **LyricsX**：会把侧栏样式的 10 个页从 `symbol:` 改成 `plainSymbol:`（它的提案 0006 里改），工具栏样式的 6 个经典页不受影响。
- **XCOrganizer**（4 页）、**LookInside**（2 页）：不改代码，升级后侧栏图标从主标签色变成强调色、选中变白。
- RuntimeViewer、MachOKitUI、PrivateSymbols：不用 `.plainSymbol`，不受影响。

### 文档与示例

- 发版说明写一句：「`plainSymbol` 不传 `tint` 时，侧栏图标改用系统侧栏的颜色（强调色，选中变白）」。
- 发版：本机 `main` 上压着另一个会话等验收的本地合并（设置模型宏），所以 `0.55.0` 打在这条功能分支的提交上（分支从已推送的 `main` 切出），
  不从本机 `main` 发；功能分支合进 `main` 留到收尾，等 `main` 上那批推送之后再合，或由用户另定。

## 落地步骤

1. **不传颜色的单色图标交给侧栏着色，文档与测试同批**（完成） —— 改动地图全部各行
   - 行为：plainSymbolWithoutTintTakesTheSidebarTint；plainSymbolWithTintKeepsItsColour；badgeIconsAreUnchanged

## 实测结果

- 本机（macOS 27.2，Xcode 27.2）：`swift test --traits Settings --filter UIFoundationTests.Settings` → 退出码 0，88 个测试通过；
  打开全部可选 trait 的 `swift build` → 退出码 0。
- `SettingsPageIconSidebarTintTests` 在深浅两种外观下都通过；把 `SettingsPageIcon` 换回旧写法后，`plainSymbolWithoutTintTakesTheSidebarTint`
  在两种外观下都失败。
- 排在后面的测试窗口里量到：系统自己的侧栏 `Label` 图标与新写法不传颜色的字形都画成暗灰（深色外观下 sRGB 约 0.1），旧写法是白色（约 0.9）；
  非活动窗口里列表的 `listItemTint(.fixed(_:))` 不起作用。所以测试按「与不设样式的字形画得一样」来判断。
- 没做的：活动窗口里的强调色与选中变白没有自动化测试，由用户在 LyricsX 里看；iOS、Mac Catalyst、visionOS 的代码路径没有构建（行为与旧写法相同）。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-16 | Created as Draft | 起因：LyricsX 的设置侧栏要做成 Xcode 那样的单色图标（强调色、选中变白），`.plainSymbol` 硬设了前景色做不到。 |
| 2026-12-16 | 改 `.plainSymbol` 不传颜色时的默认，不新增接口 | 用户决定：与 SwiftUI `listItemTint(nil)` 的意思一致；代价是 XCOrganizer 与 LookInside 的侧栏图标也一起变色。否掉了「另加一种图标写法、只给 LyricsX 用」。 |
| 2026-12-16 | 可选工序：都没用（带验收、独立方案对比、做小实验） | 改动只有一个视图分支加测试与文档；界面效果由用户在 LyricsX 里看。 |
| 2026-12-16 | 功能分支从已推送的 `main`（`ff88e7a`）切出，`0.55.0` 打在功能分支上 | 本机 `main` 上有另一会话等验收、未推送的本地合并，从它切出或在它上面发版会把那批改动一起发出去。 |
| 2026-12-16 | 用户批准，开始实现 | 在当前会话里做，不带验收。 |
| 2026-12-16 | 测试改为与「不设样式的字形」比较颜色分布，不找强调色 | 测试窗口不是活动窗口，系统侧栏把图标画成灰色、不理会 `listItemTint`；新写法与系统图标一致、旧写法是白色，测试在旧写法上失败。 |
| 2026-12-16 | 改动只在 macOS 生效，其他平台照旧画主标签色 | 自审指出 iOS、visionOS 的页面列表也用这个图标；那里不是侧栏，改了无法验证。 |
| 2026-12-16 | 测试在深浅两种外观下各跑，并要求图标行与空行不同；去掉非活动窗口里不可能失败的「列表绿色不出现」断言 | 自审第 1 轮：旧写法的主标签色在两种外观下分别是白与黑，只测一种证不了回归；比较颜色分布还要防列表没画出来时空跑通过。 |
| 2026-12-16 | 实现完成，待用户看过后收尾 | 自审 2 轮，第 2 轮 clean；`0.55.0` 发版与合进 `main` 留待用户决定。 |
| 2026-12-16 | 用户看过 LyricsX 里的效果，实现完成，待合并进 `main` | 本机 `main` 上压着另一会话三个功能的本地合并、该会话还在 `main` 检出里工作，这次不在那里合、不取号；交给它落地自己那批时一并合进 `main`，编号到那时再取。`0.55.0` 已从本分支发布。 |
| 2026-12-18 | Implemented | 与五份设置提案一并落地进 `main`，取号 0053。配套文档：使用指南讲 `SettingsPage.Icon` 的一段已同批更新；不另写实现说明，无新术语。 |
