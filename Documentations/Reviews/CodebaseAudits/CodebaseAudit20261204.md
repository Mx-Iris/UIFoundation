# 代码库体检 2026-12-04

- **分支与提交**: `main` @ `cb61732`（工作树干净）
- **范围**: 首次体检。改动集取近 30 天：自 `3cc25fe` 起 75 个提交、48 个源码文件、约 +4.5k 行；轮转深审 `UIFoundationAppKit/Base`、`Document`、`Menu`、`Toolbar`，`UIFoundationToolbox/AppKit`，`UIFoundationAppleInternal`（不含 `SpotlightPanel/`、`ScrollView/`）；`UIFoundationWindowedRows` 与 `UIFoundationAppKit/WindowedTable` 整个落在改动集里，按深审计；全仓机械扫描
- **降级**:
  - 未装 `jscpd` / `pmd cpd`，重复全靠人工判断。`swiftlint` 已装，但项目没有配置文件，按规定不跑。
  - 补漏找到的 1 条（严重 bug 第 4 条）由主线程对照代码核实，没有另派 agent 复核。
  - 横向排查列出的同类实例都没有另做复核。
  - 本轮出过一次流程差错：主线程把自己生成的内容误当成 finder 结果，并据此派出了复核。发现后已经作废，复核按真实 finder 结果重做；本报告只用重做后的判定。
- **对照已裁决清单**: 跳过 3 条——恒真的 `if #available(macOS 14.0, *)` 及其 else 支路、`MainMenu` 的 Preferences 退路、PlaybackSlider 的计时器帧路径

## 总评

这是首次体检，没有上一轮可比。改动集里新加的 `UIFoundationWindowedRows` / `WindowedTable` 是这轮问题最集中的地方：主线程会同步解析行数，违反它自己文档里的契约 2；搜索模式下会混用显示行号和来源行号；宿主预取的首窗口偏短时会越界崩溃；它还违反锁规则和命名规则。老代码的问题集中在两处：一是从 filter-ui 移植来的 `FilteringMenu`，可能卡死、无限递归、解引用未初始化的指针；二是 `.box` 工具扩展里几个从来没人调用、也没有测试的公开 helper，剪贴板写入条件写反就是其中之一。最该先处理的两件：`SettingsStore` 读档失败后会用默认值覆盖用户的设置文件（丢数据）；`WindowedTable` 打开查找栏或输入关键词时主线程会卡住。

## 严重 bug

### 1. `FilteringMenu` 的 `delegate` 读回自己，「先存后还」会无限递归

- **位置**: `Sources/UIFoundationAppleInternal/Filter/FilteringMenu.swift:34-47`、`:228`
- **判定**: CONFIRMED
- **失败场景**: getter 返回 `super.delegate`，而 `init` 里已经把它设成了 `self`（`:66`）；setter 把传进来的值存到 `wrappedDelegate`。调用方按常见写法先存旧 delegate、事后还原（`let old = menu.delegate; …; menu.delegate = old`），或者用 RxCocoa 式的代理去转发「原 delegate」，结果都是 `wrappedDelegate = self`。此后 `menuNeedsUpdate` 等回调经 `wrappedDelegate?` 转回自己，无限递归，栈溢出崩溃。
- **能复现吗**: 代码路径确定，调用方只要写上面那种代码就会触发。
- **新的还是旧的**: `34f7267`（2026-05-14，port filter-ui controls behind opt-in FilterUI trait）从上游移植时带进来，早已存在，在 `main` 上。
- **值不值得修**: 修。类型是 `open`，`FilterUI` + `AppleInternal` trait 下可用；一旦触发就是崩溃，修法也简单：getter 返回 `wrappedDelegate`。
- **以前修过吗**: 没有。`git log -S` 只命中引入它的那次提交，GitHub 上也没有相关 issue 或 PR。
- **同类实例**: `Sources/UIFoundationAppKit/Filter/FilteringMenu+Public/FilteringMenu_WithoutPrivateAPIUsage.swift:31-34`。这是不依赖私有 API 的版本，getter 和 setter 写法相同，同样会递归（未复核）。

### 2. `FilteringMenu.setUpFilterField` 的循环可能永不退出，主线程卡死

- **位置**: `Sources/UIFoundationAppleInternal/Filter/FilteringMenu.swift:118-127`
- **判定**: CONFIRMED
- **失败场景**: 循环条件是 `while targetMenu.highlightedItem?.hasSubmenu == true && targetMenu != menu`。`targetMenu` 走到子菜单 S 后，如果 S 的高亮项挂着普通 `NSMenu`，或挂着一个还没打开的 FilteringMenu（`carbonMenu == nil`），循环体就不会再改 `targetMenu`，条件恒真。用户在嵌套子菜单里、高亮停在带子菜单的项上时打字，主线程就卡死。
- **能复现吗**: 触发条件就是上面这个菜单结构，加上一次键入。
- **新的还是旧的**: `34f7267`（2026-05-14），早已存在，在 `main` 上。
- **值不值得修**: 修。用户能走到，后果是 App 卡死。
- **以前修过吗**: 没有。

### 3. `FilteringMenu.performFiltering` 解引用未初始化的指针，且每次都泄漏

- **位置**: `Sources/UIFoundationAppleInternal/Filter/FilteringMenu.swift:164-205`
- **判定**: 泄漏 CONFIRMED；崩溃 PLAUSIBLE
- **失败场景**: `contentView` 每次都经 `allocate(capacity: 1)` 申请，整个函数没有 `deallocate`，每过滤一次就漏一块。`carbonMenu` 为 nil 时，`:204-205` 仍对没有初始化的 `pointee` 调 `takeUnretainedValue()`。如果 `:68-69` 检测到私有 selector 缺失、提前 return，`carbonMenu` 就会永远是 nil，于是每次 `menuWillOpen` 都会走到这里。
- **能复现吗**: 泄漏是确定的。崩溃取决于 `kEventMenuOpening` 是否总在 `menuWillOpen` 之前到达，本地没有记录；要证实，可以在 `performFiltering` 入口记录 `carbonMenu` 是否为 nil。
- **新的还是旧的**: `34f7267`（2026-05-14），早已存在。
- **值不值得修**: 修。改成栈上变量，并在 `carbonMenu == nil` 时跳过，就能同时消除泄漏和崩溃。
- **以前修过吗**: 没有。
- **同类实例**: 同文件 `:268-270`。`actualSize` 初值是 -1，又不检查 `GetEventParameter` 的返回值，取不到 `kEventParamKeyUnicodes` 时会走到 `allocate(capacity: -1)` 而 trap（PLAUSIBLE，未复核）。`:257-263` 每次 `menuWillOpen` 都用 `[self]` 再注册一个 Carbon 处理器，可能形成循环引用并不断累积（PLAUSIBLE，未复核）。

### 4. `ViewportCache` 预取的首窗口偏短时，`row(at:)` 越界崩溃

- **位置**: `Sources/UIFoundationWindowedRows/ViewportCache.swift:133-143`、`:200-204`
- **判定**: CONFIRMED（主线程核实，没有另派 agent 复核）
- **失败场景**: `init` 只用 `min(windowSize, preComputed.count, totalCount)` 截短宿主预取的首窗口，偏短时既不补齐，也不放弃注入，于是 `windows[0]` 可能比 `windowSize` 短。`row(at:)` 只检查窗口在不在，不检查长度，直接取 `cachedRows[index - windowIndex * windowSize]`。例如宿主预取 50 行，而 `policy.windowSize` 是 200、总行数超过 50，表格一请求第 50 到 199 行中的任何一行，就 `Array index out of range`，主线程崩溃。
- **能复现吗**: 首窗口由宿主自己预取后经 `FirstWindowStorage.store(_:)` 存入，长度由宿主决定（`WindowedRowSource.swift:21-45`）。`WindowedRows.md`、`WindowedTable.md` 和源码注释都没有要求它等于 `windowSize`；唯一的测试 `ViewportCacheTests.swift:118` 只覆盖了长度正好相等的情况。
- **新的还是旧的**: `ca5eb74`（2026-11-10，从 FrameworkToolbox 接手这个数据层）搬进来，上次体检基线之后出现，在 `main` 上，0.46.0 起已发布。更早的来历在 FrameworkToolbox。
- **值不值得修**: 修。下游 MachOKitUICore 就靠这一层，崩溃在主线程上；修法是窗口长度不足 `min(windowSize, totalCount)` 时不注入。
- **以前修过吗**: 本仓库里没有。

### 5. `SettingsStore` 读档失败后，下一次保存会用默认值覆盖原设置文件

- **位置**: `Sources/UIFoundationSettings/SettingsStore.swift:130-141`、`:199`
- **判定**: CONFIRMED
- **失败场景**: `adopt` 失败时返回 `.failed(error)`，`value` 保持默认值，`init` 里装好的持久化观察仍然在跑。之后有两条路会覆盖原文件：一是用户改任意一项，1 秒后 `save()` 把「默认值 + 这一项」原子写入；二是退出时文档要求无条件执行的 flush，什么都不改也会把默认值写进去。触发条件是设置文件损坏，或者新版本解码不了旧格式；结果是用户的设置被静默清掉，与 `SettingsWindow.md:547`「leaves the stored bytes alone so a later build can still recover them」矛盾。
- **能复现吗**: 准备一个解码失败的设置文件，启动后退出即可。
- **新的还是旧的**: `e661d91`（2026-08-12，add a reusable settings window behind a Settings trait）引入，`3845bd4` 重构 `adopt` 时行为没变。早已存在，在 `main` 上。
- **值不值得修**: 修。这是丢用户数据，而且文档承诺的恰好相反；修法是 load 失败时停掉持久化，或者先把原文件备份成另一个名字。
- **以前修过吗**: 没有。

### 6. 剪贴板写入的条件写反：有内容时什么都不写，空集合时反而清空剪贴板

- **位置**: `Sources/UIFoundationToolbox/AppKit/NSPasteboard+PasteboardReadWriting.swift:49`
- **判定**: CONFIRMED
- **失败场景**: `guard objects.isEmpty != false else { return }` 只在集合为空时才往下走。`NSPasteboard.box.strings` / `fileURLs` / `urls` 的 setter，以及 `writeToPasteboard()`（`:20`、`:27`、`:34`），都会落到这个重载上：`String`、`URL` 不遵守 `NSPasteboardWriting`，接不住它们的是 `NSPasteboard+.swift:66` 那个泛型重载。结果是写非空内容时什么都不写；设 `nil` 或空数组时反而调用 `clearContents()`，把用户剪贴板上原有的内容清掉。
- **能复现吗**: `NSPasteboard.general.box.strings = ["x"]` 之后读回来，剪贴板没有变化。
- **新的还是旧的**: `a30bdfa`（2024-02-10，Add some extensions），早已存在。仓库、测试、示例里都没有调用方，所以一直没人发现。
- **值不值得修**: 修。公开 API 的主功能完全失效，还可能清掉用户剪贴板，改一行即可。
- **以前修过吗**: 没有。

### 7. `WindowedTable` 查找栏开着时换数据源，主线程会同步解析行数

- **位置**: `Sources/UIFoundationWindowedRows/WindowedRowsController.swift:231`；`Sources/UIFoundationAppKit/WindowedTable/WindowedTableViewDataSource.swift:85-87`、`:113-123`；`WindowedFindIndexScanner.swift`（读 `displayedRows.count`）
- **判定**: CONFIRMED
- **失败场景**: `setSource` 先在 `:231` 发出 `.reloadAllRows`，而后台解析行数的任务要到 `:248` 才创建。`handle` 收到事件后调 `invalidateFindIndex`；查找栏可见，于是立即 `rebuildIndex()`，走到 `startFindIndexScan`，读取 `displayedRows.count`，也就是 `source.totalCount`。`WindowedLazyBox` 的 resolver 就这样在主线程上跑了起来。文档说行数解析可能要扫描整个文件，主线程会卡住这么久。这违反了 `WindowedRows.md` 的契约 2「别在主线程上读 `totalCount`」。
- **能复现吗**: 让行数解析人为变慢，打开查找栏后调用 `setSource`。
- **新的还是旧的**: `869b155`（2026-11-09，show a WindowedRowsController's rows in an NSTableView）加上 `ca5eb74`（2026-11-10），上次体检基线之后出现，0.46.0 起已发布。
- **值不值得修**: 修。宿主正常使用就会遇到，后果是卡顿。
- **以前修过吗**: 没有。

### 8. 行数还没解析完时输入关键词，主线程会阻塞在行数锁上

- **位置**: `Sources/UIFoundationWindowedRows/WindowedRowsController.swift:435-441`；`WindowedRowSearch.swift:189-193`、`:253-258`
- **判定**: CONFIRMED
- **失败场景**: `applySearchKeyword` 只检查 `source` 是否非空，不检查缓存是否已经装好；`WindowedRowSearch.init` 和 `start()` 都会读 `source.totalCount`。如果后台正在 resolver 里持有锁，主线程就卡在 `WindowedLazyBox` 的锁上，直到行数算完；如果后台还没开始，主线程就自己从头算一遍。
- **能复现吗**: 在 `setSource` 之后、`install` 之前输入关键词，等 200 ms 防抖过去即可。
- **新的还是旧的**: `ca5eb74`（2026-11-10），上次体检基线之后出现。
- **值不值得修**: 修。和第 7 条同属一类，可以一起修：缓存装好之前，把关键词暂存起来。
- **以前修过吗**: 没有。
- **同类实例**: `WindowedRowsController.swift:273-277`。`install` 不管搜索是否已经开始，都把 `numberOfDisplayedRows` 设成全部行数；小数据源上一批就扫完、主线程回调又抢在 `install` 之前时，表格会一直显示全部行，其中多出来的都是占位行（PLAUSIBLE，未达门槛，见「下一轮」）。

### 9. 搜索模式下，把显示行号当成来源行号交给缓存

- **位置**: `Sources/UIFoundationAppKit/WindowedTable/WindowedTableViewDataSource.swift:91-96`、`:139-154`；`Sources/UIFoundationWindowedRows/WindowedRowsController.swift:271`、`:368`、`:393-400`
- **判定**: CONFIRMED（后果比 finder 报的轻）
- **失败场景**: `reportVisibleRange`、`forwardVisibleRange`、`settle`、`prewarm` 传给 `ViewportCache` 的都是显示行号，没有经过 `filteredRowIndices` 换算，违反 `WindowedRows.md` 的契约 5。可见的匹配行最终仍能取回（`row(atDisplayedRow:)` 会先换算），但缓存取回的是不相干的窗口，会把只留 4 个窗口的缓存里有用的窗口挤掉；松手后的同步取行在搜索模式下也失效，拖完滚动条后看到的是占位行。
- **能复现吗**: 在百万行的数据源上搜索，然后拖动滚动条。
- **新的还是旧的**: `ca5eb74` 与 `869b155`（2026-11），上次体检基线之后出现。
- **值不值得修**: 修，优先级排在第 7、8 条之后。
- **以前修过吗**: 没有。

### 10. Toolbar 构建器用创建顺序生成 identifier，又默认开着 autosave，用户的工具栏布局会被套错

- **位置**: `Sources/UIFoundationAppKit/Toolbar/NSToolbar+Builder.swift:19-34`、`:227-238`；`ToolbarItem.swift:244`
- **判定**: CONFIRMED
- **失败场景**: 不传 identifier 时，工具栏和条目的 identifier 由进程内计数器按创建顺序编号（`"Toolbar N"`、`"ToolbarItem N"`），而 `allowsUserCustomization` 默认为 `true`，`autosavesConfiguration` 跟着它也开着。两次启动之间只要创建顺序变了（新版本多加了一个按钮、先打开了另一个窗口），defaults 里存着的用户布局就会套到别的工具栏或条目上，而且套错的结果会继续被保存下去。
- **能复现吗**: 自定义一次工具栏，然后在它之前再多创建一个条目，重启。
- **新的还是旧的**: `345a134`（2026-05-17，NSMenu and NSToolbar declarative builders），早已存在。
- **值不值得修**: 修。改成没有显式 identifier 时不开 autosave，或者要求必须传 identifier。
- **以前修过吗**: 没有。
- **同类实例**（同一次提交引入，均未另做复核）:
  - `NSToolbar+Builder.swift:129-131`：`toolbar(_:itemForItemIdentifier:willBeInsertedIntoToolbar:)` 不看 flag，总是返回同一个实例，违反 SDK `NSToolbar.h:217`「each time this method is called a new item must be returned」。打开 Customize Toolbar 面板时会出现什么症状，还没实测。
  - `NSToolbar+Separator.swift:20`：所有分隔线共用 `"UIFoundation.Toolbar.separator"` 这一个 identifier，放两条时，同一个 `NSToolbarItem` 实例会被插入两次。

### 11. `addGestureRecognizer(for:action:)` 只能加不能移除，容易形成循环引用

- **位置**: `Sources/UIFoundationToolbox/AppKit/NSView+.swift:38-44`
- **判定**: CONFIRMED（循环引用部分）
- **失败场景**: 每调用一次就新加一个 recognizer，并往 `actionHandlers`（view 用 `.retain` 持有，`:63`）里追加一个 handler，库没有提供任何移除途径。闭包只要强引用这个 view，或强引用持有这个 view 的控制器，就形成循环引用，view 永远不会释放。在复用的 cell 里调用，点一次会触发 N 次。
- **新的还是旧的**: `bd5fd79`（2024-05-10），早已存在，仓库里没有调用方。
- **值不值得修**: 修，优先级低。返回一个用来移除的 token，或在文档里写明要 `[weak]` 捕获。
- **以前修过吗**: 没有。

### 12. `selectPreviousRow` 差一，第 0 行永远选不到

- **位置**: `Sources/UIFoundationToolbox/AppKit/NSTableView+.swift:127`
- **判定**: CONFIRMED
- **失败场景**: 守卫写的是 `row > 0`。选中第 1 行时算出 `row = 0`，被守卫挡掉；表格只有一行且没有选中时同样不动，而文档注释说这种情况会选中最后一行。
- **新的还是旧的**: `53aa0ac`（2026-01-09），早已存在。
- **值不值得修**: 修，改一个字符。
- **以前修过吗**: 没有。

### 待确认（PLAUSIBLE，后果是崩溃）

| 位置 | 机制 | 还缺什么证据 | 建议 |
|------|------|-------------|------|
| `WindowedRowsController.swift:282-291` | 搜索分支发出的 `reloadRows` 没有截到 `numberOfDisplayedRows` 以内（非搜索分支 `:294-296` 截了），节流期间可能把越界行号交给 `reloadData(forRowIndexes:columnIndexes:)` | AppKit 收到越界行号是抛异常还是忽略，需要探针实测 | 待确认；修法很便宜，可以直接加上截断 |
| `CustomToolTipManager.swift:97,185,229,234`；`BackdropView.swift:282,519-544,579-582` | 对私有 ivar 和私有键做 KVC，事先没有检查是否存在；将来系统一删就抛 `NSUnknownKeyException` | 当前系统上这些都存在（`Researchs/AppKit-NSToolTipManager-Internals.md`）；同模块的 ScrollPocket 和 GlassEffect 会先检查 | 待确认：只影响 `AppleInternal` trait；可以统一补上存在性检查，或者每次系统升级时回归一遍 |
| `BackdropView.swift:447-494,579-590` | apply 和 unapply 各自靠「此刻 `window.contentView == self`」触发，时机不对称；`observer!` 可能解包到 nil | 在两个回调里打印 `window.contentView === self`，覆盖三种设置 contentView 的方式 | 待确认 |

## 规则

### 新增违规（近 30 天）

| 规则 | 位置 | 说明 |
|------|------|------|
| AGENTS.md「Locks are FrameworkToolbox's `Mutex` … never `NSLock`」「Put every guarded field into one `Mutex<State>`」 | `UIFoundationWindowedRows/WindowedRowsScheduler.swift:46`、`WindowedLazyBox.swift:26`、`WindowedRowSource.swift:30`、`WindowedRowSearch.swift:155`、`:158`；`Tests/UIFoundationWindowedRowsTests/TestSupport.swift:25`、`:91` | `ca5eb74` 从 FrameworkToolbox 原样搬入。这个 target 已经依赖 `OSToolbox`，改起来没有依赖上的障碍。`WindowedRowSearch` 两把锁各护一个 `var`，复核确认两者之间没有必须原子完成的读改写。 |
| 全局「任何缩写都不允许……ID、info、temp 不算例外」 | `ViewportWindowingPolicy.swift:36`、`:43`（`scrollCoalesceMillis`、`searchDebounceMillis`）；`ViewportCache.swift:10`、`:75`、`:90`、`:115`、`:116`、`:306`（`lastFetchDurationMillis`、`diagnosticInfo`、`dumpDiagnosticInfo`、`info`、`elapsedMillis`） | 都是公开 API，0.46.0 起已发布，改名要加 `@available(*, deprecated, renamed:)`。同一个包里另有拼全的 `loadingIndicatorDelayMilliseconds`。 |

**规则措辞**：复核时注意到，AGENTS.md「Override `setup()` … and `firstLayout()` …, not the initializers」从字面看像是要求所有视图都继承 `LayerBackedView`。实际上仓库里有 23 个类直接继承 `NSView`，并在 init 里给 `let` 赋值。本轮把这条规则理解为「只约束 `LayerBackedView` 体系」，相关的 3 条候选（`WindowedFindIndexScanner`、QuickActionBar 的两个视图、`ScrollPocketView`）都判为不违规。

### 存量计数

检查式见账本。本轮是首次体检，「上轮」一栏为空。

| 规则 | 模块 | 本轮 | 上轮 | 变化 |
|------|------|------|------|------|
| R1 `print` | `UIFoundationExample-macOS`（ComponentLayoutExample 演示里的点击回调） | 22 | — | — |
| R1 `print` | `UIFoundationAppKit`（`FilterTokenField.swift:34` 行尾注释里的调试 print） | 1 | — | — |
| R5 非 `Mutex` 的锁 | `UIFoundationWindowedRows` / `UIFoundationWindowedRowsTests` | 5 / 2 | — | — |
| R6 xib / storyboard | `UIFoundationExample-iOS`（`Main.storyboard`、`LaunchScreen.storyboard`，2023 年首次提交带入） | 2 | — | — |
| R10 一两个字母的泛型参数 | `Toolbox` 7、`Utilities` 7、`Shared` 1、`UIKit` 1、`AppKit` 1 | 17 | — | — |
| R11 一两个字母的循环 / 闭包变量 | 示例 35、`Shared` 8、`Component` 8、`Tests` 2、`Toolbox` 1 | 54 | — | — |
| R12 测试里发真实点击 | `Tests/UIFoundationTests/SelfSizingRowViewsTests.swift:215`（2026-07-29，早于这条规则） | 1 | — | — |
| R14 驼峰名里的缩写词尾 | `WindowedRows` 24、`AppKit` 2（`ModernSegmentedControl.swift:535` `highlightIdx`） | 26 | — | — |
| R15 `.box` 之外直接加在 AppKit / UIKit 类型上的公开成员（近似） | 全仓（不含 NotificationMessages） | 152 | — | — |

R15 大多是 DSL 便利方法和已废弃的旧接口。复核挑出的典型：`Menu/NSMenuItem+Convenience.swift` 里 29 个直接挂在 `NSMenuItem` 上的链式方法；`NSButton+.swift:59` 的 `NSControl.StateValue: @retroactive ExpressibleByBooleanLiteral`；`NSEvent+.swift:215-231` 的运算符。其中链式方法和 retroactive 遵循对所有下游都生效，和 Apple 或 AppKitPlus 撞名的风险最大。

## 代码异味与层次

1. **`WindowedRowSearch` / `ViewportCache` 的线程约束只写在文档里**。位置：`ViewportCache.swift:39-45`、`WindowedRowSearch.swift:122-147`。两个类都没标 `@MainActor`，而是在 `Task.detached` 里经 `MainActor.run` 改自身状态；`.synchronous` 模式下扫描任务直接写 `filteredRowIndices` / `lastProgress`，同时 `waitForCompletion` 在另一个线程上读，是一处数据竞争（只出现在测试模式）。代价：编译器查不到线程约束，换到 Swift 6 语言模式会一片报错。更简单的形状：`@MainActor` 类配一个 `nonisolated init`，同步模式改成注入已有的 `WindowedRowsScheduler`。四问：复核 CONFIRMED（`ViewportCache` 要在后台初始化，这一点有文档）；`ca5eb74` 引入；值得在动第 7–9 条时顺手修；没修过。
2. **测试钩子进了公开 API**。位置：`WindowedRowSearch.swift:141-147`、`:281-300`，`WindowedRowsController.swift:449-456`。`currentGenerationForTesting` 只有本仓库的测试在用，而测试是 `@testable import`，改成 internal 就够了；`installSearch(_:keyword:)` 全仓没有调用方，指南也没提。`.synchronous` 加 `waitForCompletion` 是 `WindowedRows.md` 写给宿主测试用的，属于有意设计。四问：CONFIRMED；`ca5eb74`；修起来便宜，但要注意公开 API 的兼容性；没修过。

## 效率

1. **搜索进行中，查找栏的索引每约 100 ms 作废重扫一次，永远建不完**。位置：`WindowedRowsController.swift:489-497`、`WindowedTableViewDataSource.swift:85-87`、`TableViewTextFinderClient.swift:102-104`。搜索进度约每 100 ms 发一次 `.reloadAllRows`，每次都 `invalidateFindIndex`；查找栏开着就立即重扫，并取消上一次扫描。百万行的扫描远超 100 ms，所以搜索结束前查找栏一直是空的，CPU 一直在空转；每次 `makeDisplayedRows()` 还会触发 `filteredRowIndices` 整个数组的写时复制。最终结果是对的。更简单的形状：搜索进行中只在 `isComplete` 时作废查找索引。四问：CONFIRMED；`869b155`（2026-11-09）；`WindowedTable.md` 契约 5 没有考虑和搜索进度叠在一起的情况，值得修；没修过。

## 重复代码

1. **两个 TextFinder client 约 120 行几乎相同**。位置：`TableViewTextFinderClient.swift:88-132`、`:270-385` 与 `OutlineViewTextFinderClient.swift:102-107`、`:129-200`、`:400-564`。重复的是 `NSTextFinderClient` 的核心方法、高亮、TextKit 2 辅助方法，以及 generation 样板，最长一段 37 行；`installExternalIndex` 两边已经开始分叉。合并到哪里：抽成一个 internal 的辅助对象。两个类都是 `open`、直接继承 `NSObject`，加公共父类会改变公开的继承关系。重建策略不同（大纲要处理折叠的子树），保留各自的实现。四问：复核 CONFIRMED（用 difflib 逐行比对过）；两边各有历史；值得修；没修过。
2. **QuickActionBar 和 SpotlightPanel 各写了一套窗口尺寸弹簧**。位置：`QuickActionBar+Window.swift:347-462` 与 `SpotlightPanel+WindowFrameAnimator.swift:30-156`，约 40–50 行：同样的 120 Hz `.common` 计时器、`Spring(duration: 0.3, bounce: 0.2)`、0.0005 和 0.01 两个阈值、矩形插值。另外 `SpotlightPanel+WindowFrameAnimator.swift:106-139` 的 `springProgress` / `springHasSettled`，经化简正是 `QuickActionBar+Spring.swift` 在欠阻尼、初速为 0 时的特例。合并到哪里：放进 `UIFoundationAppKit` 中不受 trait 控制的位置，用 `package` 访问级别（`UIFoundationAppleInternal` 依赖它，已有 `FuzzySearch.swift` 这个先例）。四问：CONFIRMED；`555356a`（2026-10-21）一次提交同时引入两份；值得修；没修过。
3. **呈现与收起动画的组装配方重复**。位置：`QuickActionBar+EphemeralWindow.swift:115-153`、`:283-330` 与 `SpotlightPanel+AnimationCoordinator.swift:222-292`，约 60 行：每个轴一组 scale + translation 弹簧、组时长取最大值、alpha 弹簧。两边只在 macOS 14 以下的回退参数上不同，而这些回退分支已经走不到了。合并到哪里：同上一条。四问：CONFIRMED；`6b55096` / `9143717` 与 `2e7cc2d`；值得修；没修过。

## 死代码

1. `Sources/UIFoundationAppKit/QuickActionBar/Internal/QuickActionBar+ResultsView.swift:42` 的 `private let keyboardShortcutFont`：全仓只有这一处声明，没有 `@objc`，不可能被动态引用；`git log -S` 显示从 `9143717`（2026-05-16）引入起就没人读过它。建议删掉。
2. `Sources/UIFoundationAppKit/Filter/FilterTokenField/FilterTokenTextStorage.swift:75-124`：约 50 行注释掉的 Objective-C 原版，它的 Swift 移植就在同一文件的 30-70 行。`34f7267` 带入，没有任何说明。建议删掉。
3. 其他注释残留，都是 `34f7267` 带入、不带说明的覆写、delegate 实现和调试 print：`FilterTokenFieldCell.swift:34-40`、`:67-69`、`:156`、`:165-174`、`:197-223`；`FilterSearchField.swift:188`；`FilterTokenField.swift:34`；`FilterSearchFieldCell.swift:70-73`、`:179-181`；`Sources/UIFoundationAppleInternal/Filter/FilteringMenu.swift:218-222`。建议删掉。
4. `Sources/UIFoundationToolbox/AppKit/NSPasteboardItem+.swift:33-45`：注释掉的 `pngImage`，它依赖的 `pngData()` 在全仓不存在，`:32` 的文档注释也成了孤儿（`a30bdfa`）。`NSView+.swift:72-79`、`:115-117`：注释掉的 `GestureRecognizerConfiguration` 枚举草稿，以及 `Press` / `Pan` 空占位，已被同文件 `:81` 的协议取代（`bd5fd79`）。建议删掉。
5. `Sources/UIFoundationAppleInternal/Filter/FilteringMenu.swift:24-31`：八个 `delegateRespondsTo…` 标志只写不读，`responds(to:)` 也没有覆写，所以 `numberOfItems(in:)` 在被包装的 delegate 没实现它时返回 0（按 `NSMenuDelegate` 的约定，0 表示清空菜单）。这些标志要么用起来，要么删掉；菜单会不会因此变空尚未实测。

排除动态引用时搜过：`Sources`、`Tests`、`UIFoundationExample-macOS`（含 `ComponentLayoutExample`）、`AgentPlugins`；注释代码不参与编译，不存在动态引用。

## 建议不修（用户确认后登记进已裁决清单）

| 发现 | 理由 | 重新判断的条件 |
|------|------|---------------|
| `WindowedRowsController` 的 `deinit` 用 `MainActor.assumeIsolated`，最后一个引用在后台线程释放时会 trap（`WindowedRowsController.swift:189-197`、`ViewportScrollCoordinator.swift:120-125`） | 所有闭包都是 `[weak self]`，只有在 `Task.detached` 构造内层闭包的一瞬间临时持有强引用，主线程又恰好在那时放掉最后一个引用才会触发，窗口极窄 | 出现相关崩溃报告时 |
| `NSImage(builtInImageNamed:)` 对 `NSImage(named:)` 强制解包（`NSImage+.swift:437`） | SDK 27.2 的 `NSImage.h` 里，枚举用到的 `Bonjour`、`FolderBurnable`、`IChatTheaterTemplate`、`MobileMe` 都只标了 `API_AVAILABLE`，没有一个被废弃 | SDK 把其中任一名字标为废弃或移除时 |

## 下一轮

- **轮转**：从未深审的模块里，按行数和近期改动挑：`UIFoundationComponent`（7.8k）、`UIFoundationAppKit/TabBar`（4.0k）、`UIFoundationShared`（3.9k）、`UIFoundationAppKit/QuickActionBar`（3.4k，本轮只审了改动部分）、`UIFoundationAppleInternal/SpotlightPanel`（2.6k），合计约 2.2 万行。
- **本轮没覆盖到的**：`Navigation`、`PlaybackSlider`、`WelcomePanel`、`SystemHUD`、`StatusItemController`、`GridView`、AppKit 杂项目录、`Toolbox/Shared`、`Toolbox/UIKit`、`Utilities`、`Settings` 中改动以外的部分、`TextFinder` 中改动以外的部分、测试与示例 App。
- **机制真实、但后果没到严重门槛的 PLAUSIBLE（需要探针实测后再判）**：
  - `install` 覆盖搜索中的显示行数（`WindowedRowsController.swift:273-277`）。
  - `EventTypeMask.box.intersects` 对鼠标事件比的是 `associatedEventsMask`（`NSEvent+.swift:143-144`）。
  - `FilteringMenu` 在没有 delegate 时菜单是否会变空。
  - `FilteringMenu` 的 Carbon 处理器是否在不断累积。
  - Toolbar 的 Customize 面板会不会把条目上的 view 挪走。
