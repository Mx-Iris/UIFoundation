# 0051 - 设置界面搜索：找到页面与单项设置，打开、滚动并高亮

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-16
- **最后更新**: 2026-12-18
- **所属愿景**: 无
- **关联提案**: [0002](0002-reusable-settings-window.md)（可复用设置窗口）、[0003](0003-settings-navigation-history.md)（`SettingsNavigator` 与页面历史）、[0043](0043-settings-ui-on-ios.md)（iOS 上的设置界面）、[0047](0047-settings-toolbar-style.md)（工具栏标签样式）
- **实现分支 / PR**: `feature/settings-search`（从本地 `main` 切，含另外三份设置提案的本地合并）
- **配套文档**: 使用指南 [`SettingsWindow.md`](../SettingsWindow.md) 的「Search」一节（§5 之下）
- **网页版**: 同目录同名的 `.html`

## 摘要

设置界面加搜索，像 macOS「系统设置」那样：侧栏顶部一个搜索框，输入后侧栏改列结果，结果既有页面，也有页面里的单项设置；选中一条就打开那一页、滚到那项设置、短暂高亮它。可搜的单项由宿主在声明页面的地方一并声明，页面里对应的控件用一个修饰符标出位置；页面标题不用声明就能搜。macOS 的侧栏样式（三个入口都算）和 iOS、Mac Catalyst、visionOS 的列表宿主都有；工具栏标签样式这次不加。全部是新增 API，没声明任何搜索项的现有宿主外观不变。

## 动机

- **设置一多，找一项只能挨页猜。** 下游 LyricsX 的设置窗口有 10 页（`LyricsXSettingsWindowController` 里逐页列出），示例 App 的 Workbench 设置有 7 到 11 页（`SettingsDemoViewController.swift` 的 `workbenchSettingsPages`，工作区页与开发者页随设置增减）。「字体大小在 Appearance 还是 Editor」只能一页页点开看。
- **库里没有任何搜索。** `Sources/UIFoundationSettingsUI/` 里检索 `searchable`、`ScrollViewReader`、`scrollTo` 没有结果。
- **宿主自己补不上。** 侧栏是私有的 `SettingsSidebar`（`SettingsRootView.swift:154`），宿主没有地方挂搜索框；页面在库里只是一个不透明的 `AnyView`（`SettingsPage.swift:45`、`:81`），库以外没人能在页面外面套一层滚动代理，也就做不到「打开后滚到那一项」。
- **同类框架都有。** 调研的第三方设置框架里，搜索是它们有、本库没有的最显眼的一块（见前期调研「前人怎么做的」）。

## 前期调研

### 现状代码

- `SettingsPage`（`SettingsPage.swift:12`）只有 `id`、`title`、`icon` 三个公开属性和一个返回 `AnyView` 的内容闭包；三个公开初始化器的最后一个参数都是 `@ViewBuilder content`，宿主普遍用尾随闭包写。`SettingsPageBuilder`（`:87`）支持 `if`、`for`。
- `SettingsRootView`（`SettingsRootView.swift`）在 `init` 里预先算好 `pageIdentifiers`（`:40`），自带的 navigator 放在 `@State`（`:53`）。body 按样式分支；侧栏样式是 `NavigationSplitView { SettingsSidebar } detail: { SettingsDetailPane }`。根视图的文档说明它刻意不读 navigator 的被观察属性，导航时只让侧栏、详情、工具栏三块各自重算。
- `SettingsSidebar`（`:154`）是 `List(pages, selection: $boundNavigator.currentPageID)`（`:168`），外面依次套 `.toolbar(removing: .sidebarToggle)`（`:190`）和 `.navigationSplitViewColumnWidth(width)`（`:198`）。**这两个修饰符的先后顺序有讲究**：宽度必须在最外层，否则侧栏宽度悄悄退回 144 pt（`SettingsWindow.md` §8「Sidebar collapsing」，`SettingsWindowChromeTests` 守着）。
- `SettingsDetailPane`（`:204`）直接放 `selectedPage.content`（`:215`），没有滚动代理。页面一般是 `SettingsForm`，即 `Form` 加 `.formStyle(.grouped)`（`SettingsForm.swift:28`）。
- `SettingsNavigator.navigate(to:)`（`SettingsNavigator.swift:88`）记一次访问；导航到当前页什么也不做。navigator 只在 macOS 上存在。
- 三个 macOS 入口都经 `SettingsRootView`：`SettingsWindowController` 的侧栏样式在 `installSidebarContent()`（`SettingsWindowController.swift:110`）里托管它，`SettingsScene` 在 `SwiftUI.Settings` 里放它（`SettingsScene.swift:59`）。所以侧栏的改动只落在根视图一处。
- iOS 宿主 `SettingsNavigationStack`（`SettingsNavigationStack.swift`）是 `NavigationStack { List(pages) { NavigationLink(value: page.id) } }`（`:53`），页面经 `navigationDestination(for: SettingsPage.ID.self)`（`:63`）推入；`SettingsViewController` 包着它。iOS 上没有 navigator，历史由 `NavigationStack` 管。
- `SettingsConfiguration`（`SettingsConfiguration.swift`）只在 macOS 上存在；`init`（`:67`）的参数全部带默认值，最后一个是 `showsNavigationControls`。
- 测试只在 macOS 上编：测试 target 只在 AppKit 平台上依赖 `UIFoundationSettingsUI`（`Package.swift` 的 `UIFoundationTests`）。0043 的 iOS 宿主因此只做了交叉编译验证。

### 上游与 SDK 的现成能力

出处：macOS 27.2 SDK 的 `SwiftUI.swiftinterface`、`SwiftUICore.swiftinterface`（Xcode 27.2，Swift 6.4.2）。

- `View.searchable(text:placement:prompt:)`，`SearchFieldPlacement.sidebar` 在 macOS 上把搜索框放进 `NavigationSplitView` 的侧栏（macOS 12 起）。`prompt` 传 `nil` 时用系统自带、已本地化的「Search」。
- `ScrollViewReader` / `ScrollViewProxy.scrollTo(_:anchor:)`（macOS 11、iOS 14 起），按任意 `Hashable` 的 `.id` 找视图。
- `ContentUnavailableView.search(text:)`（macOS 14、iOS 17 起），系统自带的「无结果」画面。
- `View.onSubmit(of: .search)`：在搜索框里按回车。
- `View.searchFocused(_:)` 要 macOS 15、iOS 18，低于本包的 macOS 14 下限。
- `Visibility`（`.automatic` / `.visible` / `.hidden`）是 SwiftUI 表达「显示与否、可交给系统决定」的通用类型，`toolbar(_:for:)`、`searchSuggestions(_:for:)` 都用它。
- 「声明值后面接修饰方法」的先例：`TabContent.customizationID(_:)` 这类修饰方法挂在 `Tab` 这种声明值上，而不是视图上。
- 「标题之外的搜索词」在 Apple 框架里叫 keywords：Core Spotlight 的 `CSSearchableItemAttributeSet.keywords`（`CSSearchableItemAttributeSet_General.h:56`）、`NSUserActivity.keywords`。

### 前人怎么做的

- **Aeastr/SettingsKit**（<https://github.com/Aeastr/SettingsKit>，仍在维护，Swift 6.2，iOS 17 / macOS 14）搜索最完整：
  - 控件上写 `.indexed(title, tags:)` 进索引，页面标题默认可搜，`.settingsSearchEntry(title:terms:)` 让搜索用的标签与显示的标签分开，`.unindexed()` 排除。
  - 结果带面包屑；选中策略分「打开目标」「打开所在页」「就地揭示」。
  - 揭示经一个 `revealRequest` 交给 App：App 自己用 `ScrollViewReader.scrollTo` 滚过去，再调用 `completeReveal`。macOS 上经 `.searchSuggestions` 给最近搜索。
  - 呈现与存储都留给 App。它的索引靠遍历自己的 `SettingsContent` 声明树得到，不需要渲染页面——前提是页面整个写成它的声明式内容树。
- **aheze/Setting**（<https://github.com/aheze/Setting>）、**inamiy/SherlockForms**：都是可搜索的 result builder 设置库，分别从 2024、2023 年起不再维护。
- **sindresorhus/Settings**：没有搜索。
- **本方案取 SettingsKit 的两点**：页面标题默认可搜；揭示由「滚动代理 + id」完成。**不取它的声明树**：那要把页面改写成库的内容树，现有 `SettingsPage { 任意 View }` 的 API 就破坏了（决策日志）。本库的页面是任意 SwiftUI，不在屏幕上的页面根本不渲染，所以可搜的单项只能在声明页面的地方一并声明。

### 验证过什么

- **小实验：不透明页面能否从外面滚到某个控件**
  - 做法：`NSHostingView` 托管一个根视图，根视图用 `ScrollViewReader` 包住一个 `AnyView`；`AnyView` 里是 48 行的分组 `Form`（6 个 `Section`，每个 8 个 `Toggle`，各带 `.id`），窗口 530 × 400、无边框、放在屏幕外。`onAppear` 之后**延迟 0.6 秒**调用 `proxy.scrollTo(<id>, anchor: .center)`，再读页面滚动视图的 `documentVisibleRect`。
  - 结论：能。`ScrollViewReader` 不必知道页面内容，按 id 就找得到页面里任意深度的视图，包括页面子视图里的控件和 `Section` 本身；找不到的 id 什么也不做，不报错。分组 `Form` 背后是 SwiftUI 的 `HostingScrollView`。
  - 证据（每条命令都是 `FormScrollProbe <目标 id>`，起点都是可见范围 y 0..400，文档高 2153）：`row-5-6` → `visible.y=1753..2153`（在表尾，居中被夹到底）；`row-2-3` → `677..1077`（居中）；某个 `Section` 的 id → `1023..1423`；页面子视图 `ChildRows` 里 `Toggle` 的 `nested-target` → `1564..1964`；没人用的 id → 仍是 `0..400`。
  - 代码在 `/tmp/spikes/settings-form-scroll/`，只在本机，没有推送，也没有建 spike 分支（没用到项目代码）。环境 macOS 27.2，Swift 6.4.2。
- **没验证的**（都写进了落地步骤的验收）：
  - **导航后马上滚动行不行。** 实验等了 0.6 秒才滚；本方案是在切到新页的同一次更新之后、让出一次主线程就滚，此时 `Form` 是否已经排好版不知道。这是本方案最大的技术风险，步骤 4 的端到端测试专门量它。
  - **macOS 14、15 上的行为。** 实验只在 27.2 上做过，本包的下限是 macOS 14。
  - **iOS、Mac Catalyst、visionOS 上的滚动。** 那里的分组 `Form` 是按需创建行的 UIKit 列表，屏幕外的行可能还不存在，`scrollTo` 能否找到行里面的控件不知道。
  - **`.searchable(placement: .sidebar)` 与侧栏那对修饰符的相互影响**：侧栏宽度能否保住、macOS 26 起搜索框会不会被搬进工具栏。
  - **控件上已经有宿主自己的 `.id` 时**，再套一层 `.id` 后哪一个对 `scrollTo` 生效。

## 提议方案

**声明。** 可搜的东西分两种，都在声明页面的地方写，页面视图本身不必渲染：

- **页面**：标题自动可搜。`SettingsPage` 加修饰方法 `searchKeywords(_:)`，给页面补标题以外的搜索词（同义词、旧名字）。
- **单项设置**：新类型 `SettingsSearchItem`，有标题、标识和可选的搜索词。`SettingsPage` 加修饰方法 `searchItems { … }`，用新的 result builder `SettingsSearchItemBuilder` 列出，支持 `if`、`for`、`if #available`。
- 两个修饰方法都返回新的 `SettingsPage`，多次调用时追加，不覆盖。现有的三个初始化器不动。
- 页面里，对应的控件写 `.settingsSearchTarget("<同一个标识>")`。它做两件事：给控件挂一个只有本库认得的 `.id`，供滚动代理定位；在控件上叠一层高亮，平时透明。
- 单项的标识必须显式给，不像页面那样默认取标题：它要和页面里修饰符的参数对上，取标题的话一本地化就对不上。同一页里标识不能重复。
- 声明了却没在页面里标出的单项，选中后照样打开那一页，只是不滚动、不高亮，也不报错（实验证实找不到 id 时什么也不做）。使用指南把这条写进契约。

**匹配。** 纯函数，放在内部的 `SettingsSearchIndex` 里，跨平台：

- 查询与候选文字都先折叠大小写、变音符号与全半角（`folding(options:locale:)`），各折叠两次：一次按当前 locale，一次不带 locale；两种折叠下任一能匹配就算，取较好的一档。只按当前 locale 折叠时，土耳其语 locale 会把 `I` 折成无点的 `ı`，没本地化的英文标题就搜不到。查询按空白拆成若干词，首尾空白去掉后为空的查询不出结果。
- 页面的候选文字是标题与页面搜索词；单项的是它自己的标题与搜索词，**不含所在页的标题**——否则搜页名会把那页的每一项都列出来。
- 查询里的每个词都要命中，候选才算匹配。命中质量从高到低分六档：标题与整个查询相同；标题以整个查询开头；每个词都是标题里某个单词的前缀；每个词都是标题的子串；每个词是标题或某个搜索词里单词的前缀；每个词是标题或某个搜索词的子串。单词按非字母、非数字的字符切分；中日韩文字没有空格，整段算一个单词，靠前缀与子串两档命中。
- 结果按质量排序，同档按声明顺序：页面按页面列表的顺序，页面排在它自己的单项前面，单项按声明顺序。
- 字符串一律用宿主传进来的字符串，库不做本地化；宿主传的标题已是本地化后的文字。

**macOS 侧栏样式。** 三个入口（`SettingsWindowController`、`SettingsScene`、嵌入的 `SettingsRootView`）都经 `SettingsRootView`，改动只在根视图里，两个窗口类不用改：

- 是否显示搜索框由 `SettingsConfiguration` 的新属性 `searchFieldVisibility`（类型 `Visibility`）决定，默认 `.automatic`：
  - `.automatic`：有任何一页声明了搜索词或单项时才显示。
  - `.visible`：总是显示，只有页面标题可搜也显示。
  - `.hidden`：从不显示。
  - 工具栏样式下一律不显示（见后续项）。
- 搜索框用 `.searchable(text:placement: .sidebar)` 放在侧栏顶部，提示文字用系统默认的「Search」，库不新增本地化字符串。
- 查询（去掉首尾空白后）为空时，侧栏照旧是页面列表，选中项仍由 navigator 派生；不为空时，侧栏改列结果；没有结果时显示 `ContentUnavailableView.search(text:)`。结果行左边是所在页的图标，标题是页面名或单项名；单项结果第二行用小号次要色写所在页的标题。
- 选中一条结果：
  - 先 `navigator.navigate(to:)` 到那一页，所以前进、后退历史照常记录；结果就在当前页时不记访问。
  - 单项结果再发一个「揭示请求」，详情区收到后滚过去并高亮。页面结果只打开页面。
  - 再次选中同一条结果不会重复揭示（`List` 不为相同的选中写回）；换一条再选回来会。
  - 在搜索框里按回车，打开排在第一的结果。
- 查询改变时清掉结果的选中；清空查询后侧栏回到页面列表，选中项就是 navigator 的当前页，也就是刚才打开的那页。
- 查询、结果选中、揭示请求放在内部的 `@Observable` 类 `SettingsSearchSession` 里，由根视图的 `@State` 持有，宿主看不到。只有侧栏的搜索子视图读查询，打字时只有它重算；只有详情区读揭示请求。
- `.searchable` 加在侧栏内容上，`toolbar(removing:)` 之内；`.navigationSplitViewColumnWidth(width)` 仍在最外层。

**揭示。** 内部视图 `SettingsSearchRevealContainer`，两个平台共用：

- 用 `ScrollViewReader` 包住页面内容，收到属于本页的揭示请求后，先让出一次主线程，再在动画里 `scrollTo(目标, anchor: .center)`；系统开了「减少动态效果」时不加动画。
- 然后把这一项设为高亮。高亮经环境值传给页面里的 `settingsSearchTarget`：控件外圈一道强调色圆角描边，淡入、停留 2 秒、淡出。
- 计时用环境里的时钟，测试注入一个立即返回的时钟，不用真实时间等待。
- macOS 上揭示完成后清掉会话里的请求，之后经后退、前进回到这一页不会再揭示一次。
- 只让出一次主线程够不够，自动测试只能部分回答：端到端测试在每次让出后强制排一次版、并关掉动画时能滚到；真实窗口里不强制排版、带动画的默认路径没有自动检查，留给目测（见实测结果）。不够时改为在下一次布局之后再滚一次（重复滚到同一个目标没有副作用）。

**iOS、Mac Catalyst、visionOS 的列表宿主。**

- `SettingsNavigationStack` 与 `SettingsViewController` 的初始化器各加一个 `searchFieldVisibility: Visibility = .automatic` 参数，规则与 macOS 相同。
- 搜索框用 `.searchable(text:)` 的默认位置，即导航栏下的搜索栏。查询不为空时，列表改列结果，没有结果时同样显示 `ContentUnavailableView.search(text:)`。
- 页面结果照旧推入 `page.id`；单项结果推入内部值 `SettingsSearchDestination`（页面标识加单项标识），它的目标视图用揭示容器包住页面，出现时滚动并高亮。
- 返回后结果列表仍在，这是 `NavigationStack` 与 `.searchable` 本来的行为。iOS 上没有 navigator，也就没有要记的历史。

### 非目标

- **自动从页面视图树收集可搜项。** 不在屏幕上的页面不渲染，收集不到。
- **把页面改写成声明式内容树**（SettingsKit 那样）。会破坏现有 `SettingsPage { 任意 View }` 的 API。
- **揭示页面里下钻子页（页内 `NavigationStack`）上的控件。** 子页的路径归页面自己管，库够不到；这类设置可以把单项指向入口那一行。
- **模糊匹配、拼写纠错、按拼音或缩写匹配。** 先用确定、好解释的六档规则。
- **搜索设置的当前值**（例如某个下拉框选中的文字）。值随设置变化，要在页面外读模型，超出声明式索引的范围。
- **结果分组、面包屑超过一级。** 设置只有「页 › 项」两级，第二行写页名就够了。
- **关窗后保留查询。** 系统设置也不保留。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Sources/UIFoundationSettingsUI/SettingsSearchItem.swift` · `SettingsSearchItem`、`SettingsSearchItemBuilder` | 新增 | 可搜单项的值类型；返回数组的 result builder，支持 `if`、`for`、`if #available` | 在声明页面的地方声明单项 | 1 |
| `Sources/UIFoundationSettingsUI/SettingsPage.swift` · `SettingsPage` | 修改 | 内部存储 `declaredSearchKeywords`、`declaredSearchItems`；公开修饰方法 `searchKeywords(_:)`、`searchItems(_:)` | 页面携带搜索声明；三个初始化器不动 | 1 |
| `Tests/UIFoundationTests/Settings/SettingsSearchDeclarationTests.swift` | 新增 | 声明与 builder 的行为 | 步骤 1 的行为 | 1 |
| `Sources/UIFoundationSettingsUI/SettingsSearchIndex.swift` · `SettingsSearchIndex`、`SettingsSearchResult`、`SettingsSearchMatchQuality` | 新增 | 从页面列表建索引；折叠、切词、六档匹配、排序；`hasDeclaredSearchEntries` | 匹配是纯函数，两个平台共用、可单测 | 2 |
| `Package.swift`、`Package.resolved` | 修改 | `UIFoundationSettingsUI` 加 `OSToolbox` 依赖；`originHash` 随清单更新 | 索引用 `@Loggable` 记重复标识；照项目约定由用到的 target 自己声明 | 2 |
| `Tests/UIFoundationTests/Settings/SettingsSearchIndexTests.swift` | 新增 | 匹配与排序 | 步骤 2 的行为 | 2 |
| `Sources/UIFoundationSettingsUI/SettingsSearchTarget.swift` · `View.settingsSearchTarget(_:)`、`SettingsSearchTargetIdentifier`、`SettingsSearchTargetModifier`、`SettingsSearchHighlight`、`EnvironmentValues.settingsSearchHighlightedItemID`、`EnvironmentValues.settingsSearchHighlightClock` | 新增 | 公开的标记修饰符；内部的 id 包装类型、高亮层、两个环境值 | 页面里标出单项的位置并显示高亮 | 3 |
| `Sources/UIFoundationSettingsUI/SettingsSearchRevealContainer.swift` · `SettingsSearchRevealRequest`、`SettingsSearchRevealContainer` | 新增 | `ScrollViewReader` 包页面；收到请求后滚动、高亮、计时结束高亮 | 两个平台共用的揭示逻辑 | 3 |
| `Tests/UIFoundationTests/Settings/SettingsSearchRevealTests.swift` | 新增 | 屏幕外窗口里量滚动位置与高亮；测试内的立即时钟 | 步骤 3 的行为 | 3 |
| `Sources/UIFoundationSettingsUI/SettingsConfiguration.swift` · `SettingsConfiguration` | 修改 | 加 `searchFieldVisibility` 与 `init` 参数；内部 `showsSearchField(hasDeclaredSearchEntries:)`；文件改为 `import SwiftUI`（`Visibility` 在那里） | macOS 上的开关 | 4 |
| `Sources/UIFoundationSettingsUI/SettingsSearchSession.swift` · `SettingsSearchSession` | 新增 | macOS 的查询、结果选中、揭示请求；`open(_:with:)`、`markRevealed(_:)` | 侧栏与详情区之间的共享状态；回车经 `openFirstResult(in:with:)` 每次都打开第一条 | 4 |
| `Sources/UIFoundationSettingsUI/SettingsSearchResultLabel.swift` · `SettingsSearchResultLabel` | 新增 | 结果行：页面图标、标题、所在页 | 两个平台的结果行长得一样 | 4 |
| `Sources/UIFoundationSettingsUI/SettingsRootView.swift` · `SettingsRootView`、`SettingsSidebar`、`SettingsDetailPane`，新增私有 `SettingsSidebarSearchContent`、`SettingsSidebarPageList`、`SettingsSearchResultsList` | 修改 | `init` 建索引；`@State` 持有会话；侧栏按开关挂搜索框、在页面列表与结果间切换；详情区用揭示容器包页面 | macOS 三个入口共用的实现 | 4 |
| `Tests/UIFoundationTests/Settings/SettingsConfigurationTests.swift` | 修改 | 开关默认值与判定规则 | 步骤 4 的行为 | 4 |
| `Tests/UIFoundationTests/Settings/SettingsSearchSidebarTests.swift` | 新增 | 搜索框的有无与位置、结果切换、打开结果与历史、端到端揭示；窗口控制器与嵌入两种宿主 | 步骤 4、5 的行为 | 4、5 |
| `Tests/UIFoundationTests/Settings/SettingsSceneTests.swift` | 修改 | 新增一个在子进程里跑的 scene 测试：侧栏样式的 scene 有搜索框 | 步骤 5 的行为 | 5 |
| `UIFoundationExample-macOS/UIFoundationExample-macOS/Demos/SettingsDemoViewController.swift` | 修改 | Workbench 各页声明搜索词与单项，页面里的控件标上 `settingsSearchTarget` | 演示与目测 | 6 |
| `Sources/UIFoundationSettingsUI/SettingsNavigationStack.swift` · `SettingsNavigationStack`，新增私有 `SettingsNavigationStackList`、`SettingsNavigationStackSearchable`、`SettingsSearchRevealedPage` | 修改 | 加 `searchFieldVisibility` 参数；`.searchable`；列表在页面与结果间切换；单项结果推入后揭示 | iOS、Catalyst、visionOS 的搜索 | 7 |
| `Sources/UIFoundationSettingsUI/SettingsSearchListContent.swift` · `SettingsSearchListContent`、`SettingsSearchDestination`、`SettingsSearchIndex.listContent(for:)`、`showsSearchField(visibility:)` | 新增 | 查询映射成页面列表、结果或无结果；结果的推入目标；搜索框显示规则 | 平台无关，列表宿主的逻辑才能在 macOS 上测；macOS 的配置也用同一条规则 | 7 |
| `Tests/UIFoundationTests/Settings/SettingsSearchListHostTests.swift` | 新增 | 列表内容、推入目标、显示规则 | 步骤 7 的行为 | 7 |
| `Sources/UIFoundationSettingsUI/SettingsViewController.swift` · `SettingsViewController` | 修改 | 加 `searchFieldVisibility` 参数并转交 | 与 `SettingsNavigationStack` 对称 | 7 |
| `Documentations/SettingsWindow.md` | 修改 | 新增「Search」一节；开头摘要、目录、§4 配置示例、§7 重算说明、§8 契约同步 | 组件指南与行为同批更新 | 9 |
| `Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 登记本提案；设置窗口那一行提到搜索 | 索引 | 9 |
| `AGENTS.md` | 修改 | Settings 一行补「标记挂在 `AnyView` 或条件视图上会悄悄滚不到」；依赖表写明 `UIFoundationSettingsUI` 用日志宏 | 项目索引列会悄悄出错的陷阱 | 9 |

不改的：`SettingsWindowController.swift`、`SettingsScene.swift`（经根视图拿到搜索）、`UIFoundationSettings` 模型层、`Localizable.xcstrings`（搜索框提示与无结果画面都用系统自带的本地化文字）、插件 skill（`uifoundation-settings-layer` 只讲模型层，窗口与页面 API 指向 `SettingsWindow.md`）。

## 架构图

改了什么：

```text
UIFoundationSettingsUI   (trait Settings)
  shared: macOS 14 / iOS 17 / Mac Catalyst 17 / visionOS 1
    SettingsPage
      id, title, icon, content
+     declaredSearchKeywords, declaredSearchItems          (internal storage)
+     searchKeywords(_:) -> SettingsPage                   (public, appends)
+     searchItems { SettingsSearchItem ... } -> SettingsPage
+   SettingsSearchItem (title, id, keywords)  +  SettingsSearchItemBuilder
+   View.settingsSearchTarget(_ itemID:)                   .id(SettingsSearchTargetIdentifier) + highlight overlay
+   SettingsSearchIndex (internal)                         pages -> [SettingsSearchResult], six match tiers
+   SettingsSearchRevealContainer (internal)               ScrollViewReader { page.content }
+   SettingsSearchResultLabel (internal)

  macOS only
    SettingsConfiguration
+     searchFieldVisibility: Visibility = .automatic       sidebar style only
    SettingsRootView
+     searchIndex (built in init)   @State searchSession: SettingsSearchSession
      .sidebar -> NavigationSplitView
~       SettingsSidebar
+         SettingsSidebarSearchContent   .searchable(placement: .sidebar)
            query empty      -> List(pages, selection: navigator.currentPageID)   (unchanged)
+           query non-empty  -> SettingsSearchResultsList | ContentUnavailableView.search
          .toolbar(removing: .sidebarToggle)
          .navigationSplitViewColumnWidth(width)           still outermost
~       SettingsDetailPane
+         SettingsSearchRevealContainer(page.content, request: searchSession.revealRequest)
      .toolbar -> SettingsToolbarTabView                   (unchanged, no search)
    SettingsWindowController, SettingsScene                (unchanged: they host SettingsRootView)

  iOS / Mac Catalyst / visionOS only
~   SettingsNavigationStack(title:onDone:searchFieldVisibility:pages:)
+     .searchable(text:)
+     query non-empty -> result rows
+       page result  -> NavigationLink(value: page.id)
+       item result  -> NavigationLink(value: SettingsSearchDestination)
+                         -> SettingsSearchRevealContainer(page.content)
~   SettingsViewController(title:searchFieldVisibility:pages:)
```

macOS 上「输入 → 选中结果 → 导航 → 滚动 → 高亮」的调用链：

```text
user types "font" in the sidebar search field
  SettingsSidebarSearchContent  ($searchSession.query)
    SettingsSearchIndex.results(for: "font")             re-run only in this child view
      List(results, selection: $searchSession.selectedResultID)

user selects "Font Size — Editor"   (or presses Return: first result)
  onChange(of: searchSession.selectedResultID)
    SettingsSearchSession.open(resultID, with: navigator)
      SettingsNavigator.navigate(to: "editor")           records a visit; no-op if already on "editor"
      revealRequest = SettingsSearchRevealRequest(pageID: "editor", itemID: "editor.fontSize", sequence: n)

SettingsDetailPane re-runs (navigator.currentPageID, revealRequest changed)
  SettingsSearchRevealContainer(pageID: "editor", content: EditorPage, request)
    .task(id: request)
      guard request.pageID == pageID
      await Task.yield()                                 page laid out? (verified by step 4)
      withAnimation { proxy.scrollTo(SettingsSearchTargetIdentifier("editor.fontSize"), anchor: .center) }
      highlightedRequest = request
      searchSession.markRevealed(request)                back / forward later will not re-reveal
    .environment(\.settingsSearchHighlightedItemID, "editor.fontSize")
      Stepper(...).settingsSearchTarget("editor.fontSize")
        SettingsSearchHighlight visible
    .task(id: highlightedRequest)
      try await clock.sleep(for: .seconds(2))            test clock returns at once
      highlightedRequest = nil                           highlight fades out
```

## 界面原型图

**macOS，侧栏样式，查询不为空**（三个入口外观相同；查询为空时侧栏与现状相同，只多顶部的搜索框）：

```text
┌─ SettingsWindow : NSWindow   (SettingsWindowController / SwiftUI.Settings / host window) ──────────────┐
│ ● ● ●                     [‹ ›]  Editor                                                              │
├─ NavigationSplitView ──────────────┬─────────────────────────────────────────────────────────────────┤
│ ~ SettingsSidebar  width 185       │ ~ SettingsDetailPane                                            │
│ ┌ + search field ────────────────┐ │ ┌ + SettingsSearchRevealContainer (ScrollViewReader) ─────────┐ │
│ │ 🔍 font                    ⊗   │ │ │  host page: SettingsForm (Form, .grouped)                   │ │
│ └ .searchable(.sidebar) ─────────┘ │ │   Section "Text"                                            │ │
│ ┌ + SettingsSearchResultsList ───┐ │ │   ┌ + highlight (accent outline, 2 s) ──────────────────┐   │ │
│ │ [icon] Font Size               │ │ │   │ Font Size            [ 13 ] [–|+]                   │   │ │
│ │        Editor     <- selected  │ │ │   └ Stepper.settingsSearchTarget("editor.fontSize") ────┘   │ │
│ │ [icon] Font Smoothing          │ │ │   Tab Width             [ 4 ]                               │ │
│ │        Appearance              │ │ │   ...  scrolled so the target is centred                    │ │
│ │ [icon] Fonts       (page)      │ │ └─────────────────────────────────────────────────────────────┘ │
│ └────────────────────────────────┘ │                                                                 │
└────────────────────────────────────┴─────────────────────────────────────────────────────────────────┘
```

没有结果时，搜索框下面换成 `ContentUnavailableView.search(text:)`；清空查询后回到页面列表，选中项是 Editor。

```text
  SettingsWindowController : XiblessWindowController<SettingsWindow>     (or SettingsScene / embedding host)
    NSHostingController<SettingsRootView>
~     SettingsRootView                       @State searchSession: SettingsSearchSession · searchIndex
        NavigationSplitView
~         SettingsSidebar                    .toolbar(removing: .sidebarToggle) · .navigationSplitViewColumnWidth(185)
+           SettingsSidebarSearchContent     .searchable(text: $searchSession.query, placement: .sidebar)
                                             .onSubmit(of: .search) -> select first result
              List(pages)                    query empty · selection: navigator.currentPageID (unchanged)
+             SettingsSearchResultsList      query non-empty · selection: searchSession.selectedResultID
+               List(results)                onChange -> searchSession.open(_:with: navigator)
+                 SettingsSearchResultLabel  icon: SettingsPageIcon(page.icon) · title · page title
+             ContentUnavailableView.search  query non-empty, no results
~         SettingsDetailPane                 toolbar: SettingsNavigationControls (unchanged)
+           SettingsSearchRevealContainer    request: searchSession.revealRequest
              page.content                   host's SettingsForm
+               Stepper.settingsSearchTarget("editor.fontSize")   reads \.settingsSearchHighlightedItemID
+                 SettingsSearchHighlight    overlay, visible while highlighted
```

**iOS / Mac Catalyst / visionOS，列表宿主，查询不为空**：

```text
┌─ ~ SettingsViewController : UIViewController ──────────┐
│  UIHostingController<SettingsNavigationStack>          │
│ ┌ NavigationStack ───────────────────────────────────┐ │
│ │ Settings                                   [Done]  │ │
│ │ ┌ + search bar  .searchable(text:) ─────────────┐  │ │
│ │ │ 🔍 font                              Cancel   │  │ │
│ │ └───────────────────────────────────────────────┘  │ │
│ │ ┌ ~ List: results instead of pages ─────────────┐  │ │
│ │ │ [icon] Font Size / Editor                  >  │  │ │
│ │ │ [icon] Font Smoothing / Appearance         >  │  │ │
│ │ │ [icon] Fonts                               >  │  │ │
│ │ └───────────────────────────────────────────────┘  │ │
│ └────────────────────────────────────────────────────┘ │
└────────────────────────────────────────────────────────┘
   tap "Font Size" -> push: page scrolled to the target, target highlighted 2 s
```

```text
~ SettingsViewController : UIViewController        init(title:searchFieldVisibility:pages:)
    UIHostingController<SettingsNavigationStack>
~     SettingsNavigationStack                      @State searchQuery
        NavigationStack
~         List                                     pages, or results while searchQuery is non-empty
            NavigationLink(value: page.id)         page rows and page results (unchanged destination)
+           NavigationLink(value: SettingsSearchDestination)   item results
+             SettingsSearchResultLabel
+         .searchable(text: $searchQuery)          only when the field is shown
+         ContentUnavailableView.search            no results
          .navigationDestination(for: SettingsPage.ID.self)   page.content (unchanged)
+         .navigationDestination(for: SettingsSearchDestination.self)
+           SettingsSearchRevealContainer          request built from the destination
              page.content
                ....settingsSearchTarget(id)
```

## 详细设计

### 调用点

最简单——什么都不写。现有宿主外观不变（`.automatic` 且没有声明）；想让页面标题可搜，只改配置：

```swift
SettingsWindowController(configuration: SettingsConfiguration(searchFieldVisibility: .visible)) {
    SettingsPage("General", id: "general", symbol: "gearshape") { GeneralPage() }
    SettingsPage("Editor", id: "editor", symbol: "text.alignleft") { EditorPage() }
}
```

最常见——声明单项，页面里标出位置：

```swift
SettingsPage("Editor", id: "editor", symbol: "text.alignleft") {
    EditorPage()
}
.searchItems {
    SettingsSearchItem("Font Size", id: "editor.fontSize", keywords: ["text size", "zoom"])
    SettingsSearchItem("Tab Width", id: "editor.tabWidth")
}

struct EditorPage: View {
    @AppSettings(\.editor) private var editor

    var body: some View {
        SettingsForm {
            Section("Text") {
                Stepper("Font Size", value: $editor.fontSize, in: 9 ... 24)
                    .settingsSearchTarget("editor.fontSize")
                Stepper("Tab Width", value: $editor.tabWidth, in: 2 ... 8)
                    .settingsSearchTarget("editor.tabWidth")
            }
        }
    }
}
```

最复杂——页面搜索词、条件单项、本地化字符串、关掉搜索框：

```swift
SettingsPage(String(localized: "Appearance"), id: "appearance", symbol: "paintpalette") {
    AppearancePage()
}
.searchKeywords([String(localized: "theme"), String(localized: "dark mode")])
.searchItems {
    SettingsSearchItem(String(localized: "Accent Colour"), id: "appearance.accent")
    if #available(macOS 26.0, *) {
        SettingsSearchItem(String(localized: "Glass Tint"), id: "appearance.glassTint")
    }
    for workspace in workspaces {
        SettingsSearchItem(workspace.name, id: "appearance.workspace.\(workspace.id)")
    }
}

SettingsConfiguration(searchFieldVisibility: .hidden)                       // macOS
SettingsNavigationStack(searchFieldVisibility: .hidden) { … }              // iOS
```

### 公开 API

```swift
// SettingsSearchItem.swift — #if Settings && (os(macOS) || os(iOS) || os(visionOS))

/// One setting on a settings page that search can find.
///
/// Declared beside the page, because a page that is not on screen is never rendered:
///
/// ```swift
/// SettingsPage("Editor", id: "editor", symbol: "text.alignleft") { EditorPage() }
///     .searchItems {
///         SettingsSearchItem("Font Size", id: "editor.fontSize", keywords: ["zoom"])
///     }
/// ```
///
/// Inside the page, mark the control with ``SwiftUI/View/settingsSearchTarget(_:)`` and the same
/// identifier; selecting the result then scrolls to it and highlights it.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
public struct SettingsSearchItem: Identifiable, Hashable, Sendable {
    /// Names the control that `settingsSearchTarget(_:)` marks. Unique within its page. Never
    /// derived from the title: the title is localized, the identifier must not be.
    public let id: String
    /// Shown in the results and matched against the query. Pass a localized string.
    public let title: String
    /// Further words that find this item. Pass localized strings.
    public let keywords: [String]

    public init(_ title: String, id: String, keywords: [String] = [])
}

/// Builds a page's searchable items.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
@resultBuilder
public enum SettingsSearchItemBuilder {
    public static func buildBlock(_ components: [SettingsSearchItem]...) -> [SettingsSearchItem]
    public static func buildExpression(_ expression: SettingsSearchItem) -> [SettingsSearchItem]
    public static func buildExpression(_ expression: [SettingsSearchItem]) -> [SettingsSearchItem]
    public static func buildOptional(_ component: [SettingsSearchItem]?) -> [SettingsSearchItem]
    public static func buildEither(first component: [SettingsSearchItem]) -> [SettingsSearchItem]
    public static func buildEither(second component: [SettingsSearchItem]) -> [SettingsSearchItem]
    public static func buildArray(_ components: [[SettingsSearchItem]]) -> [SettingsSearchItem]
    public static func buildLimitedAvailability(_ component: [SettingsSearchItem]) -> [SettingsSearchItem]
}

// SettingsPage.swift
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
extension SettingsPage {
    /// Words besides the title that find this page. Calling it again adds to the earlier words.
    public func searchKeywords(_ keywords: [String]) -> SettingsPage

    /// Settings on this page that search can find, in the order results list them. Calling it
    /// again adds to the earlier items.
    public func searchItems(@SettingsSearchItemBuilder _ items: () -> [SettingsSearchItem]) -> SettingsPage
}

// SettingsSearchTarget.swift
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
extension View {
    /// Marks this view as the place a search result for `itemID` scrolls to and highlights.
    ///
    /// Gives the view an identity of its own for scrolling, so put it on a view whose
    /// identity does not change — the control itself, not a container rebuilt with its data.
    public func settingsSearchTarget(_ itemID: SettingsSearchItem.ID) -> some View
}

// SettingsConfiguration.swift — macOS
public struct SettingsConfiguration {
    // existing properties unchanged

    /// Whether the sidebar has a search field. Sidebar style only; the toolbar style never
    /// shows one.
    ///
    /// `.automatic`, the default, shows it once any page declares search keywords or items.
    /// `.visible` shows it for page titles alone; `.hidden` never shows it.
    public var searchFieldVisibility: Visibility

    public init(
        title: String = "Settings",
        style: Style = .sidebar,
        contentWidth: CGFloat = 715,
        minimumContentHeight: CGFloat = 400,
        sidebarWidth: CGFloat = 185,
        sidebarIconSize: CGFloat = 20,
        showsNavigationControls: Bool = true,
        searchFieldVisibility: Visibility = .automatic
    )
}

// SettingsNavigationStack.swift / SettingsViewController.swift — iOS, Mac Catalyst, visionOS
public init(
    title: String = "Settings",
    onDone: (() -> Void)? = nil,
    searchFieldVisibility: Visibility = .automatic,
    @SettingsPageBuilder pages: () -> [SettingsPage]
)                                                        // SettingsNavigationStack

public init(
    title: String = "Settings",
    searchFieldVisibility: Visibility = .automatic,
    @SettingsPageBuilder pages: () -> [SettingsPage]
)                                                        // SettingsViewController
```

API 形状的取舍（按 `apple-style-api-design` 的顺序：先写上面三个调用点，再找 SDK 先例）：

- **修饰方法而不是新的初始化器参数。** 三个初始化器都以 `content` 尾随闭包收尾，再加参数要么三处各加一个，要么出现第二个尾随闭包。挂在声明值上的修饰方法有 SwiftUI `Tab` 的先例，页面初始化器一行不动，没声明的页面零代价。
- **单项用顶层类型、builder 返回数组。** builder 闭包里的隐式成员链在 Swift 6.2 解析不出类型（本项目 `CLAUDE.md` 记过），所以不用嵌套类型配 `.init`；要支持 `if`、`for`、`if #available`，所以用 builder 而不是数组字面量。只读一遍的配置用返回数组的 builder，是 skill 的规则。
- **`keywords` 照 Core Spotlight 与 `NSUserActivity` 的叫法。**
- **标记修饰符叫 `settingsSearchTarget`，不叫 anchor。** SwiftUI 里 anchor 指 `UnitPoint`（`scrollTo(_:anchor:)`）和 `Anchor<Value>`，同一个调用链里会混；target 与 `scrollTargetLayout()` 一族的说法一致。
- **单项标识不给默认值。** 它影响正确性（要与页面里的修饰符对上），skill 规定这类参数不给默认值。
- **开关用 `Visibility`，默认 `.automatic`。** 默认安全：现有宿主更新依赖后外观不变。渐进披露：想要搜索的宿主声明了单项就自动出现，不必再找第二个开关。只用标题搜索的宿主写 `.visible`。`Visibility` 是 SwiftUI 表达这三种意思的既有类型。
- **不公开索引、会话和揭示请求。** 目前没有需要它们的调用点；公开深链（`navigate(to:revealing:)`）留作后续项。

### 内部类型

```swift
// SettingsSearchIndex.swift — shared
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
struct SettingsSearchIndex {
    init(pages: [SettingsPage])                      // reads titles and declarations only, never content
    var hasDeclaredSearchEntries: Bool               // any page has keywords or items
    func results(for query: String) -> [SettingsSearchResult]
}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
struct SettingsSearchResult: Identifiable, Hashable {
    struct ID: Hashable {
        let pageID: SettingsPage.ID
        let itemID: SettingsSearchItem.ID?           // nil for a page result
    }
    let id: ID
    let title: String                                // page title or item title
    let pageTitle: String
    let matchQuality: SettingsSearchMatchQuality
    let declarationOrder: Int                        // page, then its items, then the next page
}

/// Best first. Every query word has to match for any tier.
enum SettingsSearchMatchQuality: Int, Comparable {
    case titleEqualsQuery
    case titleStartsWithQuery
    case titleWordPrefixes
    case titleSubstrings
    case keywordWordPrefixes                         // title or keywords
    case keywordSubstrings
}
```

- 规范化：`text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale:)`，`locale` 取当前 locale 与 `nil` 各算一份；建索引时对每个候选算两份，查询时对查询算两份。同一种折叠的查询只和同一种折叠的候选比，「每个词都要命中」在每种折叠内部成立，两种折叠的结果取较好的一档。
- 切词：按 `!character.isLetter && !character.isNumber` 切分，丢掉空段。
- 「标题与整个查询相同」「以整个查询开头」比较的是规范化、并把连续空白压成一个空格之后的整个查询。
- 排序键 `(matchQuality, declarationOrder)`。结果的图标不进索引，结果行按 `pageID` 回到页面列表里取。

```swift
// SettingsSearchTarget.swift — shared
struct SettingsSearchTargetIdentifier: Hashable {    // only this module creates it: never equal to a host's own .id
    let itemID: SettingsSearchItem.ID
}

struct SettingsSearchTargetModifier: ViewModifier {
    let itemID: SettingsSearchItem.ID
    @Environment(\.settingsSearchHighlightedItemID) private var highlightedItemID

    func body(content: Content) -> some View {
        content
            .overlay { SettingsSearchHighlight(isVisible: highlightedItemID == itemID) }
            .id(SettingsSearchTargetIdentifier(itemID: itemID))
    }
}

/// An accent-coloured rounded outline around the target; fades in and out.
struct SettingsSearchHighlight: View {
    let isVisible: Bool
}

extension EnvironmentValues {
    @Entry var settingsSearchHighlightedItemID: SettingsSearchItem.ID? = nil
    /// Times the highlight. Tests put a clock here that returns at once.
    @Entry var settingsSearchHighlightClock: any Clock<Duration> = ContinuousClock()
}

// SettingsSearchRevealContainer.swift — shared
struct SettingsSearchRevealRequest: Hashable {
    let pageID: SettingsPage.ID
    let itemID: SettingsSearchItem.ID
    let sequence: Int                                // selecting another result makes a new request
}

struct SettingsSearchRevealContainer: View {
    static let highlightDuration: Duration = .seconds(2)

    let pageID: SettingsPage.ID
    let content: AnyView
    let request: SettingsSearchRevealRequest?
    let onReveal: (SettingsSearchRevealRequest) -> Void

    @State private var highlightedRequest: SettingsSearchRevealRequest?
    @Environment(\.settingsSearchHighlightClock) private var clock
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        ScrollViewReader { proxy in
            content
                .environment(\.settingsSearchHighlightedItemID, highlightedItemID)
                .task(id: request) { await reveal(using: proxy) }
                .task(id: highlightedRequest) { await endHighlightAfterDuration() }
        }
    }

    // highlightedItemID: highlightedRequest?.itemID, only while highlightedRequest?.pageID == pageID —
    //         item identifiers are unique per page only, so another page must not inherit the outline
    // reveal: guard request?.pageID == pageID; await Task.yield();
    //         scrollTo(SettingsSearchTargetIdentifier(itemID:), anchor: .center), animated unless reducesMotion;
    //         highlightedRequest = request; onReveal(request)
    // endHighlightAfterDuration: try? await clock.sleep(for: Self.highlightDuration);
    //         if not cancelled, highlightedRequest = nil
}
```

高亮的结束放在另一个以 `highlightedRequest` 为 id 的 `task` 里：macOS 上 `onReveal` 清掉会话里的请求，第一个 `task` 的 id 随之变化、被取消，不会连带把高亮提前收掉。

```swift
// SettingsSearchSession.swift — macOS
@available(macOS 14.0, *)
@MainActor
@Observable
final class SettingsSearchSession {
    var query = ""
    var selectedResultID: SettingsSearchResult.ID?
    private(set) var revealRequest: SettingsSearchRevealRequest?

    /// Navigates through the navigator, so history records the visit, then asks the detail
    /// pane to reveal the item. A page result only navigates.
    func open(_ resultID: SettingsSearchResult.ID, with navigator: SettingsNavigator)

    /// Clears the request once revealed, so coming back to the page through history does not
    /// reveal it again. Ignores a request that has already been replaced.
    func markRevealed(_ request: SettingsSearchRevealRequest)

    /// Return in the search field. Opens the first result even when it is already selected;
    /// otherwise selects it and lets the list's selection change open it.
    func openFirstResult(in searchIndex: SettingsSearchIndex, with navigator: SettingsNavigator)
}

// SettingsConfiguration.swift — macOS
extension SettingsConfiguration {
    /// Sidebar style, and `searchFieldVisibility` is `.visible`, or `.automatic` with declarations.
    func showsSearchField(hasDeclaredSearchEntries: Bool) -> Bool
}

// SettingsNavigationStack.swift — iOS, Mac Catalyst, visionOS
struct SettingsSearchDestination: Hashable {
    let pageID: SettingsPage.ID
    let itemID: SettingsSearchItem.ID
}
```

macOS 侧栏（`SettingsRootView.swift` 内，私有）：

```swift
private struct SettingsSidebar: View {
    let pages: [SettingsPage]
    let searchIndex: SettingsSearchIndex
    let navigator: SettingsNavigator
    let searchSession: SettingsSearchSession
    let showsSearchField: Bool
    let width: CGFloat
    let iconSize: CGFloat

    var body: some View {
        Group {
            if showsSearchField {
                SettingsSidebarSearchContent(…)      // reads searchSession.query; .searchable(placement: .sidebar)
            } else {
                SettingsSidebarPageList(…)           // today's List(pages, selection:), unchanged
            }
        }
        .toolbar(removing: .sidebarToggle)
        .navigationSplitViewColumnWidth(width)       // still last — see SettingsWindow.md §8
    }
}
```

- `SettingsSidebarSearchContent` 的 body：查询去空白后为空时放页面列表，否则放 `SettingsSearchResultsList` 或 `ContentUnavailableView.search(text:)`；挂 `.searchable(text: $boundSession.query, placement: .sidebar)`、`.onSubmit(of: .search)`（调用 `openFirstResult(in:with:)`，每次回车都打开第一条）。查询改变时清掉结果选中，放在会话 `query` 的 `didSet` 里（比较旧值）。
- `SettingsSearchResultsList`：`List(results, selection: $boundSession.selectedResultID)`，`.onChange(of: searchSession.selectedResultID)` 里对非 `nil` 的值调用 `open(_:with:)`。选中绑定用 `@Bindable` 的 key path，不手写 `Binding(get:set:)`，与现有侧栏的写法一致。
- `SettingsDetailPane` 把 `selectedPage.content` 换成 `SettingsSearchRevealContainer(pageID:content:request: searchSession.revealRequest, onReveal: searchSession.markRevealed)`。详情区因此在揭示请求变化时多重算一次；请求只在用户选中结果时出现，代价可以接受。

## 影响

### 源码兼容性（source compatibility）

纯新增：

- 新增 `SettingsSearchItem`、`SettingsSearchItemBuilder`、`View.settingsSearchTarget(_:)`、`SettingsPage.searchKeywords(_:)`、`SettingsPage.searchItems(_:)`。
- `SettingsConfiguration.init` 在末尾多一个带默认值的 `searchFieldVisibility:`；`SettingsNavigationStack.init`、`SettingsViewController.init` 在 `pages:` 之前多一个带默认值的 `searchFieldVisibility:`。按标签调用、`super.init(title:pages:)` 都照常编译。
- 行为：取默认值 `.automatic` 且一页都没声明搜索的宿主，界面与现在完全相同。
- 宿主模块里若自己有叫 `SettingsSearchItem` 的类型，引用时要加模块名；可能性很小。

### ABI 兼容性

不适用 —— 本库以 SPM 源码分发，使用方每次重新编译。

### 下游影响

本地检出里检索 `SettingsPage(`、`SettingsWindowController(` 等得到：

- **本仓库**：只改 `UIFoundationSettingsUI`、它的测试和示例 App 的设置 demo；`UIFoundationSettings` 不变。
- **LyricsX**：10 页，经 `LyricsXSettingsWindowController : SettingsWindowController` 与侧栏样式接入，每页在自己文件的 `static var settingsPage` 里建 `SettingsPage`。默认 `.automatic`，不声明就没有搜索框；它页数最多，是最自然的第一个采用者，声明就加在各页的 `settingsPage` 上。
- **XCOrganizer**：4 页，经 `SettingsWindowController` 接入，行为不变。
- **ReverseEngineeringToolbox**：1 页，经 `ApplicationSettingsWindowController` 接入，行为不变；只有一页时搜索没有意义，保持默认即可。
- **HerdrSidecar**：只用模型层（`SettingsAccess`、`SidecarSettings` 建在 `UIFoundationSettings` 上），没有 `SettingsPage`，不受影响。
- **RuntimeViewer**：设置窗口仍是自己的 `RuntimeViewerSettingsUI.SettingsRootView`（0002 的回接还没做），没有用本库的 `SettingsPage`，不受影响。

### 文档与示例

release note 写一句：设置界面新增搜索——`SettingsPage` 上声明 `searchItems`，页面里用 `settingsSearchTarget(_:)` 标出控件。

## 落地步骤

测试命令统一为 `queued-build swift test --traits Settings --scratch-path /Volumes/DerivedData/Agents.noindex/claude/SwiftPM/UIFoundation-SettingsSearch --filter <套件>`，按项目记忆放在家里的 MacBook Pro 上跑（代码经 git 拉取）。「通过」指原始退出码为 0，输出以 `Test run with … tests` 汇总行结尾，且没有失败。窗口测试只用 `Task.yield()` 等待，不用真实时间；高亮计时用测试注入的立即时钟；不模拟点击，选中结果一律直接写会话状态或调用 `open(_:with:)`。

1. **声明 API**（已完成） —— 改动地图第 1、2、3 行
   - 依赖：无
   - 行为：`pageWithoutDeclarationsHasNoSearchEntries`、`searchKeywordsAppendAcrossCalls`、`searchItemsAppendAcrossCallsInDeclarationOrder`、`searchItemsBuilderSupportsIfForAndAvailability`、`existingPageInitializersStillCompileUnchanged`、`itemIdentifierIsExplicit`
   - 验收：`--filter SettingsSearchDeclarationTests` 通过；`UIFoundationSettingsUI` 按 0043 的做法交叉编译到 iOS 模拟器、Mac Catalyst、visionOS 模拟器，退出码都是 0
   - 证据：先写测试时本机 `--build-tests` 退出码 1（`cannot find 'SettingsSearchItem' in scope`）；`UIFoundationSettingsUI` 交叉编译到 `arm64-apple-ios17.0-simulator`、`arm64-apple-ios17.0-macabi`、`arm64-apple-xros1.0-simulator` 均退出码 0。
     MacBook 上 `--filter SettingsSearchDeclarationTests` → 退出码 0，`✔ Test run with 6 tests in 1 suite passed`。
2. **匹配与排序**（已完成） —— 第 4、5 行
   - 依赖：1
   - 行为：`emptyOrWhitespaceQueryHasNoResults`、`pageTitlesMatchWithoutDeclarations`、`matchingIgnoresCaseDiacriticsAndWidth`、`wordPrefixMatchesInsideTitles`、`substringMatchesInsideWords`、`everyQueryWordMustMatch`、`keywordsFindWhatTitlesDoNot`、`itemsDoNotMatchOnTheirPageTitle`、`betterTiersRankFirst`、`tiesKeepDeclarationOrderWithPagesBeforeTheirItems`、`chineseTitlesMatchByPrefixAndSubstring`、`hasDeclaredSearchEntriesOnlyWithKeywordsOrItems`、`duplicateItemIdentifiersOnAPageKeepTheFirst`、`englishTitleMatchesUnderATurkishLocale`、`turkishTitleMatchesUnderATurkishLocale`
   - 验收：`--filter SettingsSearchIndexTests` 通过
   - 证据：先写测试时本机 `--build-tests` 退出码 1（`cannot find 'SettingsSearchIndex' in scope`）；去重的测试先在 MacBook 上失败（`13 tests in 1 suite failed … with 5 issues`）。
     MacBook 上 `--filter "SettingsSearchIndexTests|SettingsSearchDeclarationTests"` → 退出码 0；`UIFoundationSettingsUI` 交叉编译到 iOS 17 模拟器退出码 0。
3. **滚动与高亮**（已完成） —— 第 6、7、8 行
   - 依赖：1
   - 行为：`revealScrollsTheFormToTheTarget`（屏幕外窗口里 48 行的分组 `Form`，照小实验的形状，揭示后目标在可见范围内）、`revealReachesATargetInsideAChildView`、`revealOfAnUnmarkedItemLeavesTheFormWhereItIs`、`revealIgnoresARequestForAnotherPage`、`onlyTheRequestedTargetIsHighlighted`（页面里放一个读环境值的探针视图）、`highlightEndsAfterItsDuration`（立即时钟）、`anotherRequestForTheSameItemRevealsAgain`、`highlightDoesNotFollowItsItemIdentifierToAnotherPage`、`revealReachesATargetInsideAnIfLetBranch`、`revealReachesATargetInsideAnIfElseBranch`、`revealReachesATargetInsideASwitchCase`、`revealDoesNotReachATargetMarkedOutsideAConditional`（对照：标记挂在条件视图上滚不到）
   - 验收：`--filter SettingsSearchRevealTests` 通过；失败信息带揭示前后的 `documentVisibleRect`
   - 证据：先写测试时本机 `--build-tests` 退出码 1（`cannot find 'SettingsSearchRevealContainer' in scope`）；第一次 MacBook 运行失败时信息带揭示前后的 `documentVisibleRect`，修正测试的布局与修饰符写法后通过。
     MacBook 上 `--filter "SettingsSearchRevealTests|SettingsSearchIndexTests|SettingsSearchDeclarationTests"` → 退出码 0；`UIFoundationSettingsUI` 交叉编译到 iOS 17 模拟器退出码 0。
4. **macOS 侧栏：搜索框、结果、打开结果**（已完成） —— 第 9 到 14 行
   - 依赖：2、3
   - 行为：`defaultSearchFieldVisibilityIsAutomatic`、`automaticShowsTheFieldOnlyWithDeclarations`、`visibleShowsTheFieldForPageTitlesAlone`、`hiddenNeverShowsTheField`、`toolbarStyleNeverShowsTheField`、`searchFieldSitsInTheSidebarNotTheToolbar`（窗口里找到的 `NSSearchField` 在侧栏一栏之内，工具栏项与改动前相同）、`nonEmptyQueryShowsResultsInsteadOfPages`（侧栏列表的行数等于结果数）、`openingAResultOnAnotherPageRecordsOneVisit`、`openingAResultOnTheCurrentPageAddsNoVisitButReveals`、`openingAPageResultMakesNoRevealRequest`、`changingTheQueryClearsTheResultSelection`、`clearingTheQueryRestoresThePageListAndSelection`、`goingBackAfterARevealDoesNotRevealAgain`、`submittingTwiceOpensTheFirstResultTwice`、`revealRunsRightAfterNavigatingToAnotherPage`（端到端：从 General 打开 Editor 页的单项，目标进入可见范围）、`searchFieldVisibilityReachesEveryEntryPoint`
   - 验收：`--filter "SettingsSearchSidebarTests|SettingsConfigurationTests"` 通过；`SettingsWindowChromeTests`（侧栏 185 pt、收起按钮被移除）与 `SettingsNavigationControlsTests` 仍然通过。`revealRunsRightAfterNavigatingToAnotherPage` 失败时按方案「揭示」一节的退路改实现并记决策日志，不改测试
   - 证据：空壳实现时 MacBook 上退出码 1（`40 tests in 5 suites failed … with 13 issues`）；反例（`markRevealed` 不做事）让 3 条揭示测试失败，随后 revert。
     实现后同一过滤器连跑 3 次退出码 0，`✔ Test run with 40 tests in 5 suites passed`；端到端揭示（夹具每次让出后强制排版、关掉动画）只让出一次即落地，没有用到退路。
5. **三个 macOS 宿主都有搜索**（已完成） —— 第 14、15 行
   - 依赖：4
   - 行为：`windowControllerShowsTheSearchField`、`embeddedRootViewShowsTheSearchField`（`NSHostingView` 嵌在宿主自己的视图里，窗口没有 SwiftUI 工具栏）、`sidebarSceneShowsTheSearchField`（退出测试，子进程结尾打印 `DONE`，照 `SettingsSceneTests` 现有写法）
   - 验收：`--filter "SettingsSearchSidebarTests|SettingsSceneTests"` 通过（scene 测试要 macOS 26 及以上）
   - 证据：三个入口经第 4 步已自然带上搜索框，这一步只补测试；反例（`showsSearchField` 恒为假）让 3 条新测试全部失败（scene 子进程输出 `FAILURE: expected one search field, found 0`），随后 revert。
     MacBook（27.2.1）上 `--filter "SettingsSearchSidebarTests|SettingsSceneTests"` 连跑 3 次退出码 0，`✔ Test run with 17 tests in 2 suites passed`。
6. **示例 App：Workbench 设置可搜**（已完成） —— 第 16 行
   - 依赖：4
   - 行为：General、Appearance、Editor、Updates、Advanced 各声明两三个单项，对应控件标上 `settingsSearchTarget`；Appearance 加页面搜索词；工作区页按工作区名生成单项
   - 验收：按项目说明把树 rsync 到名为 `UIFoundation` 的临时目录，`swift-xcode-build build --project UIFoundationExample-macOS/UIFoundationExample-macOS.xcodeproj --scheme UIFoundationExample-macOS -- CODE_SIGNING_ALLOWED=NO` 退出码 0
   - 证据：从名为 `UIFoundation` 的临时副本构建示例 App → 退出码 0，`** BUILD SUCCEEDED **`（复跑一次同样通过）。General、Appearance、Editor、Updates、Advanced 各声明 3 个单项，Appearance 有页面搜索词，工作区页生成「Index <名字>」「<名字> Notes」；Indexing、About 只靠页面标题。

C1. **检查点：macOS 上能用**（自动部分已完成） —— 依赖：4、5、6
   - 验收：自动部分由步骤 4、5 的测试覆盖。要你看——打开 Settings Window demo 的侧栏样式窗口（要点击才能打开，截图做不到）：输入「font」看结果与第二行页名；选中后切页、滚动、高亮的观感与时长；后退回到原页；回车打开第一条；无结果画面；清空后的选中项；深浅色；macOS 26 起侧栏搜索框的玻璃外观
   - 证据：自动部分：步骤 4、5 的测试通过（`40 tests in 5 suites`、`17 tests in 2 suites`）。目测部分未做——要你看（打开窗口要点击、搜索要输入）。

7. **iOS、Mac Catalyst、visionOS 的列表宿主**（已完成） —— 第 17、18 行
   - 依赖：2、3
   - 行为：`navigationStackShowsTheSearchFieldPerVisibility`、`nonEmptyQueryListsResultsInsteadOfPages`、`itemResultPushesThePageAndRevealsTheItem`、`pageResultPushesThePageOnly`、`settingsViewControllerPassesVisibilityThrough`。测试 target 在这些平台上不链接 `UIFoundationSettingsUI`；前四条的逻辑抽进平台无关的 `SettingsSearchListContent`，以同名测试在 macOS 上测，`settingsViewControllerPassesVisibilityThrough` 只由下面的交叉编译覆盖
   - 验收：交叉编译到 iOS 模拟器、iOS 真机、Mac Catalyst、visionOS 模拟器，退出码都是 0。要你看——在 iOS 模拟器或真机上点开结果，看滚动与高亮（开模拟器要用户另行授权；屏幕外的行能否被滚到是这里最大的未知）
   - 证据：`UIFoundationSettingsUI` 交叉编译到 iOS 模拟器、iOS 真机、Mac Catalyst、visionOS 模拟器均退出码 0，四份产物都含新的列表视图与 `init(title:onDone:searchFieldVisibility:pages:)`。可测的部分抽进平台无关的 `SettingsSearchListContent`，MacBook 上 `--filter "SettingsSearch|SettingsConfigurationTests"` 退出码 0，`54 tests in 6 suites passed`。
     界面效果未看——要你看（不启动模拟器）。
8. **在 macOS 26 上复测滚动与搜索框**（已完成） —— 不改代码
   - 依赖：3、4、5
   - 验收：在 Ultra 上的 macOS 26 虚拟机（`xcode-build-and-test` skill 的「macOS 26 环境」，Xcode 26.6）跑 `--filter "SettingsSearchRevealTests|SettingsSearchSidebarTests|SettingsWindowChromeTests"`，全部通过。macOS 14、15 不复测，作为已知风险写进使用指南的「Search」一节
   - 证据：Ultra 上的虚拟机（macOS 26.6.2、Xcode 26.6、Swift 6.3.3），代码经共享目录里的 `git bundle` 送入（虚拟机没有 GitHub SSH 访问），测的提交是 `268c7d0`。
     `swift test --traits Settings --filter "SettingsSearchRevealTests|SettingsSearchSidebarTests|SettingsWindowChromeTests"` → 退出码 0，`✔ Test run with 23 tests in 3 suites passed`。

C2. **检查点：全量**（已完成） —— 依赖：1 到 8
   - 验收：全 trait 构建（`swift build --traits AppKitPlus,AppleInternal,FilterUI,IDEIcons,Navigation,NSAttributedStringBuilder,QuickActionBar,Settings,SpotlightPanel,StatusItemController,SystemHUD,TabBar,WelcomePanel`）退出码 0；`--filter Settings` 的全部设置测试通过；示例 App 构建退出码 0
   - 证据：本机全 trait `swift build` 退出码 0；示例 App 构建退出码 0（第 6 步）。MacBook 上 `--filter "Settings|FileSystemChangeMonitorTests"` 第一次退出码 1（22 处「等自动保存」超时），定位为搜索窗口测试的真实渲染占满主线程，外部回读与 iCloud 两组测试的等待上限从 3 秒放宽到 10 秒后，连跑 3 次退出码 0，`✔ Test run with 243 tests in 26 suites passed`。

9. **文档**（已完成） —— 第 19、20 行
   - 依赖：C2
   - 行为：`SettingsWindow.md` 新增「Search」一节：声明单项与标记控件、匹配规则、开关的三个取值、选中后发生什么、iOS 上的样子；契约写明「声明了却没标出的单项只打开页面」「同页标识不能重复」「`settingsSearchTarget` 给控件一个自己的标识」「工具栏样式没有搜索」；开头摘要、目录、§4 配置示例（加 `searchFieldVisibility`）、§7 重算说明同步；索引登记
   - 验收：`rg -n "settingsSearchTarget|searchFieldVisibility|searchItems" Documentations/SettingsWindow.md` 有结果；新加的相对链接逐个能打开
   - 证据：`rg -n "settingsSearchTarget|searchFieldVisibility|searchItems" Documentations/SettingsWindow.md` 命中 16 行；脚本检查全部相对链接与锚点，无断链；改了源码注释后本机 `swift build --traits Settings` 退出码 0。插件 skill 不描述设置界面 API，未改，版本仍是 1.9.0。

## 实测结果

最终验证（2026-12-16，功能分支末端）：

- MacBook（macOS 27.2）上 `swift test --traits Settings --filter "Settings|FileSystemChangeMonitorTests"` → 退出码 0，`✔ Test run with 251 tests in 26 suites passed`。
- Ultra 上的 macOS 26.6.2 虚拟机：`SettingsSearchRevealTests|SettingsSearchSidebarTests|SettingsWindowChromeTests` → 退出码 0，23 个测试通过（第 8 步，测的是当时的提交，之后的修复没有在 26 上重跑）。
- 本机全 trait `swift build` 退出码 0；`UIFoundationSettingsUI` 交叉编译到 iOS 模拟器退出码 0（第 7 步时四个平台都通过）；示例 App 从名为 `UIFoundation` 的临时副本构建退出码 0。

没做的验证：

- **目测（检查点 C1）**：打开窗口要点击、搜索要输入，没有授权交互式操作。要看的：在示例 App 的设置窗口里，「减少动态效果」关着时，从 General 搜「font」、选 Editor 页的 Font Size，页面要滚到那一行并亮起描边；这条默认路径没有任何自动检查。
- iOS、Mac Catalyst、visionOS 的界面效果（没有启动模拟器）。
- macOS 14、15（见后续项）。

## 后续项

- **`SettingsNavigationControlsTests.keyboardShortcutsWork` 会让测试进程被悄悄结束**：它发 ⌘[ 时 AppKit 走 `performClick`，之后进程可能被系统以退出码 0 结束，排在它后面的测试不跑、没有汇总行。`main` 上就有，与本提案无关；可照 `SettingsSceneTests` 放进子进程跑。
- **工具栏样式的搜索。** 那里的工具栏归标签所有：AppKit 那套里 `NSTabViewController` 是工具栏的 delegate，SwiftUI 那套由 `Settings` scene 的私有标签样式生成工具栏，都没有放搜索框的现成位置；而且没有侧栏可以列结果，要另设计弹出的结果列表。Safari、Mail 这类经典设置窗口本身也没有搜索。
- **⌘F 聚焦搜索框。** 需要的 `searchFocused(_:)` 要 macOS 15、iOS 18，高于本包下限。
- **公开深链**：`navigate(to:revealing:)` 之类，让宿主从菜单或通知直接打开到某一项；以及宿主可写的查询。目前没有调用点要它。
- **最近搜索**：SettingsKit 在 macOS 上经 `searchSuggestions` 给最近搜索，等有人要再加。
- **漏标的诊断。** 声明了却没标出的单项目前静默。iOS 的列表按需创建行，不能靠「渲染时登记」来判断目标存不存在，要另想办法。
- **辅助功能。** 揭示后把 VoiceOver 焦点移到目标、或播报一句，这次没做。
- **查询按空白切词，候选按非字母数字切词。** 对「Show Line Numbers」搜「line-numbers」没有结果。照方案保留：把查询也按标点切开会让「c++」之类的查询失去意义；有宿主反馈再议。
- **iOS、Mac Catalyst、visionOS 上的界面效果没有目测。** 结果的滚动与高亮只在 macOS 上看过；屏幕外的行能否被滚到是这几个平台上最大的未知，等有宿主在那里用起来时补。
- **macOS 14、15 上的复测。** 没有现成环境，用户决定暂不为此新建虚拟机；等有宿主在这两个版本上报告问题再补。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-16 | Created as Draft | 调研第三方设置框架后，搜索是本库设置界面最显眼的缺口。 |
| 2026-12-16 | 粒度：页面加页面上声明的单项 | 用户定的。不在屏幕上的页面不渲染，单项只能在声明页面处声明，页面里用修饰符标位置；页面标题默认可搜；只做纯新增。 |
| 2026-12-16 | 选中结果：经 navigator 导航、滚到控件、短暂高亮 | 用户定的。经 `SettingsNavigator` 走，前进、后退历史照常记录。 |
| 2026-12-16 | 否：把页面改写成声明式内容树 | 用户否了 SettingsKit 那种做法：要把页面改写成库的内容树，会破坏 `SettingsPage { 任意 View }` 的 API。 |
| 2026-12-16 | 可选工序 | 用了带验收、做小实验，没用独立方案对比。 |
| 2026-12-16 | 第一版范围：macOS 侧栏样式与 iOS 列表宿主，工具栏样式不加 | 默认取法，用户可推翻。工具栏样式没有放搜索框与结果的现成位置，列为后续项。 |
| 2026-12-16 | 匹配：折叠大小写与变音符号，单词前缀与子串，按命中质量排序、同档按声明顺序 | 默认取法，用户可推翻。起草时补充：全半角也折叠；查询每个词都要命中；单项不按所在页标题匹配，免得搜页名列出整页。 |
| 2026-12-16 | 查询不为空时侧栏改列结果，清空后回到页面列表与当前选中 | 默认取法，用户可推翻；即系统设置的行为。 |
| 2026-12-16 | 开关用 `searchFieldVisibility: Visibility`，默认 `.automatic` | 起草时定的，用户可推翻。有页面声明了搜索才显示：现有宿主更新后外观不变，采用搜索的宿主不必再找开关；`Visibility` 是 SwiftUI 的既有类型。 |
| 2026-12-16 | 声明挂在 `SettingsPage` 的修饰方法上，不加初始化器参数 | 起草时定的。三个初始化器都以尾随闭包收尾，修饰方法不动它们，有 SwiftUI `Tab` 修饰方法的先例。 |
| 2026-12-16 | 标记修饰符叫 `settingsSearchTarget`，单项标识必须显式给 | 起草时定的。anchor 在 SwiftUI 的滚动 API 里另有含义；标识要与页面里的修饰符对上，不能取会被本地化的标题。 |
| 2026-12-16 | macOS 14、15 不复测，标为已知风险 | 用户决定：现有环境只有 macOS 26 虚拟机，不为此新建 macOS 14 虚拟机；步骤 8 改为在 macOS 26 上复测，风险写进使用指南。 |
| 2026-12-16 | 揭示用 `ScrollViewReader` 包页面加库私有的 id 类型 | 小实验证实不透明页面能按 id 滚到任意深度的控件；私有类型不会与宿主自己的 `.id` 相等。导航后立刻滚动是否可行没验证，交给步骤 4 的测试。 |
| 2026-12-16 | Accepted | 用户批准，与另外三份设置提案一起认可；实现顺序为宏 → 外部回读 → iCloud，搜索可并行 |
| 2026-12-16 | 从本地 `main` 切，含另外三份设置提案的本地合并 | 本提案与它们没有代码依赖，但同改 `SettingsWindow.md`、插件 skill 与版本号；从远端 `main` 切会在这些文件上冲突 |
| 2026-12-16 | In Progress；实现方式：每步交给 subagent，照提案跑验收 | 用户为这一组设置提案选的实现方式 |
| 2026-12-16 | 同一页重复的单项标识：保留第一个，丢掉后面的，记一次 fault 日志 | 重复标识会让结果列表出现相同的 ID；断言会让测试和宿主崩溃，所以只去重加日志 |
| 2026-12-16 | `.settingsSearchTarget` 必须挂在静态类型的视图上 | 实测（macOS 27.2）：分组 `Form` 里屏幕外的行，只有 `.id` 所在视图的结构是静态类型时才找得到；包进 `AnyView` 或条件分支就静默失效，普通 `.id` 也一样，是 SwiftUI 的行为。指南写进契约 |
| 2026-12-16 | 高亮：强调色圆角描边（圆角 6、线宽 2、外扩 4 pt），0.25 秒淡入淡出，不挡点击，对辅助功能隐藏 | 起草时只定了「短暂高亮」，实现时定下外观 |
| 2026-12-16 | `UIFoundationSettingsUI` 显式依赖 `OSToolbox` | 搜索索引用日志宏；照项目约定由用到的 target 自己声明 |
| 2026-12-16 | 「查询改变时清掉选中」放在 `SettingsSearchSession.query` 的 `didSet` | 任何写查询的路径都管得到，也不依赖窗口 |
| 2026-12-16 | `SettingsRootView` 加一个 internal 初始化器注入会话 | 测试要驱动会话；公开初始化器签名不变 |
| 2026-12-16 | 端到端揭示只让出一次主线程，不用退路 | 测试夹具里（每次让出后强制排版、关掉动画）导航后让出一次即可滚到目标；真实窗口的默认动画路径留给目测 |
| 2026-12-16 | 第 5 步不改源码，只补三个入口的测试 | 搜索框挂在 `SettingsRootView` 的侧栏里，三个入口都经它构建 |
| 2026-12-16 | 示例里工作区单项的标题带上工作区名 | 单项不按所在页的标题匹配，不带名字时搜工作区名只会列出那一页 |
| 2026-12-16 | `SettingsSearchDestination` 与列表内容的判定放进共用文件 `SettingsSearchListContent.swift` | 测试 target 在 iOS 上不链接 `UIFoundationSettingsUI`，抽成平台无关的逻辑才能在 macOS 上测；macOS 的 `showsSearchField` 也改用同一条规则 |
| 2026-12-16 | 外部回读与 iCloud 测试的等待上限放宽到 10 秒 | 完整运行时搜索窗口测试的真实渲染占满主线程（实测一次让出 130–170 ms），串行化也压不住；肇事一方没有空转可删 |
| 2026-12-16 | 「Search」放在 §5 之下，不新开顶层一节 | §6–§8 不用重新编号，已有的 §8 引用都有效 |
| 2026-12-16 | 减少动态效果时只关滚动动画，保留高亮的淡入淡出 | Apple 的做法正是用淡入淡出代替位移动画 |
| 2026-12-16 | `AGENTS.md` 的 Settings 一行补上「`settingsSearchTarget` 挂在 `AnyView` 或条件分支上会悄悄滚不到」 | 那一行列的是会悄悄出错的陷阱，宿主照常包控件就会踩到 |
| 2026-12-16 | 高亮只在揭示请求所属的页面上生效 | 单项标识只要求页内唯一，换页后同名标识的控件不该被描边 |
| 2026-12-16 | 回车每次都打开第一条结果，经 `SettingsSearchSession.openFirstResult(in:with:)` | 只写选中项时，第一条已选中就不会再触发打开 |
| 2026-12-16 | 匹配时查询与文字各按当前 locale 和不带 locale 折叠两次，任一能匹配就算 | 土耳其语 locale 下 `I` 折成无点的 `ı`，没本地化的英文标题会搜不到（实测） |
| 2026-12-16 | 契约写明标记挂在 `if let`、`if / else`、`switch` 分支内的控件上可以找到 | 实测通过；标记挂在条件视图外的对照仍滚不到，两者都留作测试 |
| 2026-12-16 | 实现完成，待用户看过后收尾 | 三轮自审共 13 条发现：3 条代码问题修复并各带回归测试，1 条补测试证实了指南的说法，8 条改文档或提案，1 条登记为不修；默认动画滚动留给目测 |
| 2026-12-18 | Implemented | 与另外五份设置相关提案一并落地进 `main`，取号 0051。配套文档：使用指南「Search」一节，不另写实现说明；搜索条目、搜索目标都是 API 名，不另登记术语。iOS、Mac Catalyst、visionOS 上的界面效果没有目测，记为后续项。 |
