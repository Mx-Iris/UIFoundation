# StatefulOutlineView —— 面向侧栏与导航树的大纲视图

`UIFoundationAppKit` 中的 `OutlineView` 子类，把侧栏与结果树反复踩过的六组 AppKit 行为契约固化在一起：
过滤态展开/选中恢复、按层批量展开、避开悬浮栏与浮动分组头滚动、`reloadData()` 在屏 cell 复用、防抖展开持久化、
macOS 27 单选拖拽回退，以及在开启 `AppleInternal` trait 时自动关闭行高估算防叠行。

决策记录见 [`Evolutions/0054-reusable-appkit-widgets-and-scroll-pocket-layout.md`](Evolutions/0054-reusable-appkit-widgets-and-scroll-pocket-layout.md)。

## 用法

```swift
let (scrollView, outlineView): (NSScrollView, StatefulOutlineView) =
    StatefulOutlineView.scrollableSingleColumnOutlineView()

outlineView.preservesSelectedItemAcrossReloads = true
outlineView.expansionAutosaveName = "MySidebarOutline"
outlineView.persistentObjectForExpansion = { ($0 as? SidebarNode)?.identifier }
outlineView.itemForExpansionPersistentObject = { nodeIndex[$0] }
outlineView.keyDownHandler = { event in
    if event.box.isReturnKeyPress { openSelection(); return true }
    return false
}
```

过滤与还原：

```swift
// 开始过滤前保存展开态，随后 reloadData() 会自动展开全部匹配项
outlineView.beginFiltering()
outlineView.reloadData()

// 清除过滤时保存当前选中项及其祖先链，下一次 reloadData() 增量折叠多余分支并滚动选中原项
outlineView.endFiltering()
outlineView.reloadData()
```

批量展开任意顺序的嵌套项（每层合并为一次 `beginUpdates()` / `endUpdates()`）：

```swift
outlineView.expandItems(targetNodes)
```

滚动并选中指定行（避开 clip view 顶部/底部 inset 以及 `floatsGroupRows = true` 的浮动分组头）：

```swift
outlineView.selectRowBringingIntoView(targetRow)
```

## 必须遵守的契约

1. **不要移除 `mouseDown(with:)` 覆写。** macOS 27 起 AppKit 不分 SDK 将所有 `NSTableView` / `NSOutlineView`
   迁到手势识别器，单选列表拖动不再跟随指针、点击也不再获取 first responder。保留覆写触发 TN3212 兼容回退
   （AppKit 会打印一条禁用手势识别器的预期日志）。
2. **`preservesSelectedItemAcrossReloads` 要求 item 具备稳定 `Hashable` 身份，且列表行缓存已物化。**
   `reloadData()` 在调用 `super.reloadData()` 前读取 `item(atRow: selectedRow)` 并在重载后找回对应行；
   若该项已不在树中则清空选区，不改变滚动位置。
3. **复用在屏 cell 要求 cell 绑定覆盖所有状态。** macOS 26 起，`reloadData()` 会把当前在屏的带 identifier cell
   从行视图摘下、经 `prepareForReuse()` 后优先由 `makeView(withIdentifier:owner:)` 发回，并在 `viewWillDraw()`
   清空余留缓存。更早的系统由 AppKit 自己复用，见第 8 条。任何 cell 配置都必须和滚动复用一样完整重置所有子视图状态。
   **不要去掉这层复用**：macOS 26 起 AppKit 的 `reloadData()` 会丢弃在屏 cell、为下一次布局的每一行新建一个，与列表总行数无关。
   实测侧栏过滤框每次按键重载时新建 37 个 cell、每个布局四五遍，占一次按键 48–74 ms 里的约 39 ms；留用之后只需重新
   绑定、布局两遍，一次重载耗时约减半。
4. **展开持久化的陈旧写保护依赖结构版本号。** 展开/折叠通知按主队列下一轮合并为单次遍历，写入 AppKit 兼容键
   `"NSOutlineView Items <name>"`；若合并窗口内发生了 `reloadData()` / `insertItems` / `removeItems` / `moveItem` /
   `reloadItem(_:reloadChildren: true)`，该次待写会自动放弃，防止新建的未展开树把旧持久化覆写成空数组。
5. **自动关闭行高估算仅在开启 `AppleInternal` trait 时生效。** 开启该 trait 后，每次给 `delegate` 赋值
   （包括代理对象重设）都会立即关闭 `_estimatesRowHeights`，防止带分组行和可展开子项的 source list 叠行
   （背景见 [`TableViewRowHeightEstimation.md`](TableViewRowHeightEstimation.md)）。关闭该 trait 时
   `StatefulOutlineView` 保持零私有 API，可直接用于 App Store 目标。
6. **过滤态与普通选区保留互斥。** 过滤期间由 `beginFiltering()` / `endFiltering()` 全权负责展开与选区恢复，
   `preservesSelectedItemAcrossReloads` 仅在空闲态生效。
7. **批量展开、折叠要包在一次 `beginUpdates()` / `endUpdates()` 里，不要拆开逐个做。** 不在更新事务里时，每次
   `expandItem(_:)` 都会重建该项以下的全部行，代价是「行数 × 展开次数」：20,000 行的列表里展开 540 行，逐个做 85 ms，
   合成一次 9.8 ms。过滤重载、结束过滤与恢复持久化展开都走这条路；宿主自己批量展开时用 `expandItems(_:)`。
8. **macOS 15 及更早不能留用在屏 cell。** 留用之后，过滤时一部分行会变成空白，要滚走再滚回来才恢复（0.56.0 到 0.57.3
   就是这样）。`NSTableRowView` 记着自己每一列的 cell，cell 被 `removeFromSuperview()` 摘走也不会忘。这些系统重载时把有
   identifier 的旧行视图（AppKit 默认的行视图都有）连同它记着的 cell 放进复用队列；旧行视图再被取出来、拿到另一个
   cell 时，AppKit 会把它记着的那个从父视图里移除，不核对那是不是已经成了别的行的 cell。macOS 26 起，重载后的行建出来之前队列已被清空，旧行视图不会再回来。
   在更早的系统上，行都画对的前提下，不留用并不比留用慢：旧行视图带着自己的 cell 回来，AppKit 的
   `makeView(withIdentifier:owner:)` 会把它发回去。在 macOS 15.5 上量过一棵一千多行、混用三种 cell 的树，每次按键
   重新过滤：约七次按键才新建一个 cell；换成「留用但不先摘下」（行也都正确），一次按键的耗时没有差别，都是 25–30 ms，
   所以不值得为这些系统另写一套留用。比 0.57.3 多 1–4 ms，但那时每次约有一半的行是空白的。
   改动这里之后，要在 macOS 15 上跑 `StatefulOutlineViewCellReuseTests`：在更新的系统上，这个问题的测试永远是绿的。
