# 代码库体检账本

由 `audit-codebase` 维护。每轮体检先读它决定范围，跑完再更新。

## 模块表

按构建目标划分；`UIFoundationAppKit`、`UIFoundationToolbox`、`UIFoundationAppleInternal` 体量大，按功能目录再拆。「最近深审」写「从未（… 改动集）」的，表示那天只审了改动部分，轮转时仍按从未深审对待。

| 模块 | 路径 | 源码行数 | 最近深审 | 深审时的提交 | 未结的严重问题 |
|------|------|---------|---------|-------------|---------------|
| Toolbox/AppKit | `Sources/UIFoundationToolbox/AppKit/`、`UIFoundationToolbox.swift` | 7,890 | 2026-12-04 | `cb61732` | 3 |
| AppleInternal（其余） | `Sources/UIFoundationAppleInternal/`，不含 `SpotlightPanel/`、`ScrollView/` | 2,129 | 2026-12-04 | `cb61732` | 3（另 2 待确认） |
| WindowedRows | `Sources/UIFoundationWindowedRows/` | 1,778 | 2026-12-04 | `cb61732` | 3（另 1 待确认） |
| AppKit/Toolbar | `Sources/UIFoundationAppKit/Toolbar/` | 2,519 | 2026-12-04 | `cb61732` | 1 |
| AppKit/WindowedTable | `Sources/UIFoundationAppKit/WindowedTable/` | 442 | 2026-12-04 | `cb61732` | 1 |
| AppKit/Base | `Sources/UIFoundationAppKit/Base/` | 1,878 | 2026-12-04 | `cb61732` | 0 |
| AppKit/Menu | `Sources/UIFoundationAppKit/Menu/` | 1,763 | 2026-12-04 | `cb61732` | 0 |
| AppKit/Document | `Sources/UIFoundationAppKit/Document/` | 335 | 2026-12-04 | `cb61732` | 0 |
| Settings | `Sources/UIFoundationSettings/`、`Sources/UIFoundationSettingsUI/` | 1,704 | 从未（2026-12-04 改动集） | — | 1 |
| AppKit/Filter | `Sources/UIFoundationAppKit/Filter/` | 1,913 | 从未 | — | 1（同类实例，未复核） |
| AppKit/QuickActionBar | `Sources/UIFoundationAppKit/QuickActionBar/` | 3,364 | 从未（2026-12-04 改动集） | — | — |
| AppKit/TextFinder | `Sources/UIFoundationAppKit/TextFinder/` | 1,486 | 从未（2026-12-04 改动集） | — | — |
| AppKit/WelcomePanel | `Sources/UIFoundationAppKit/WelcomePanel/` | 1,372 | 从未（2026-12-04 改动集） | — | — |
| AppleInternal/ScrollView | `Sources/UIFoundationAppleInternal/ScrollView/` | 700 | 从未（2026-12-04 改动集） | — | — |
| Component | `Sources/UIFoundationComponent/` | 7,837 | 从未 | — | — |
| AppKit/TabBar | `Sources/UIFoundationAppKit/TabBar/` | 4,002 | 从未 | — | — |
| Shared | `Sources/UIFoundationShared/` | 3,871 | 从未 | — | — |
| AppleInternal/SpotlightPanel | `Sources/UIFoundationAppleInternal/SpotlightPanel/` | 2,556 | 从未 | — | — |
| AppKit 杂项 | `Sources/UIFoundationAppKit/{Button,Controller,Gestures,SegmentControl,Text}/`、`Then.swift` | 2,448 | 从未 | — | — |
| Toolbox/UIKit | `Sources/UIFoundationToolbox/UIKit/` | 2,397 | 从未 | — | — |
| AppKit/Navigation | `Sources/UIFoundationAppKit/Navigation/` | 1,957 | 从未 | — | — |
| Toolbox/Shared | `Sources/UIFoundationToolbox/Shared/` | 1,631 | 从未 | — | — |
| 私有头文件 | `Sources/UIFoundationAppleInternalObjC/`、`Sources/UIFoundationCarbonInternal/` | 1,062 | 从未 | — | — |
| Utilities | `Sources/UIFoundationUtilities/` | 822 | 从未 | — | — |
| AppKit/GridView | `Sources/UIFoundationAppKit/GridView/` | 717 | 从未 | — | — |
| AppKit/PlaybackSlider | `Sources/UIFoundationAppKit/PlaybackSlider/` | 616 | 从未 | — | — |
| AppKit/SystemHUD | `Sources/UIFoundationAppKit/SystemHUD/` | 437 | 从未 | — | — |
| 小模块 | `Sources/UIFoundation/`、`Sources/UIFoundationTypealias/`、`Sources/UIFoundationUIKit/` | 188 | 从未 | — | — |
| AppKit/StatusItemController | `Sources/UIFoundationAppKit/StatusItemController/` | 133 | 从未 | — | — |
| 测试 | `Tests/UIFoundationTests/`、`Tests/UIFoundationWindowedRowsTests/` | 16,692 | 从未 | — | — |
| 示例 App（macOS） | `UIFoundationExample-macOS/UIFoundationExample-macOS/` | 7,604 | 从未 | — | — |
| 示例 ComponentLayoutExample | `UIFoundationExample-macOS/ComponentLayoutExample/` | 10,242 | 从未 | — | — |
| 示例 App（iOS） | `UIFoundationExample-iOS/` | 107 | 从未 | — | — |

**不审**：`.build/`、`.worktrees/`（构建产物与 worktree）；`Sources/**/Resources/`（asset catalog、`.xcstrings`、`.lproj`）；`*.xcodeproj`、`*.xcworkspace`、`Package.resolved`（工程与锁文件）；`Documentations/`、`Researchs/`、`AgentPlugins/`（文档与 skill，不是源码）。

## 规则检查式

在仓库根运行，结果按行计数（`| wc -l`）。范围变量：`P=(Sources Tests UIFoundationExample-macOS UIFoundationExample-iOS)`，命令里写 `"${P[@]}"`。

| 规则 | 来源 | 检查式 | 2026-12-04 |
|------|------|--------|-----------|
| R1 不用 `print` 打日志 | 全局指令「编码风格」 | 见下方 R1 | 23 |
| R2 不手写 `os.Logger` / `OSSignposter` | 全局指令「编码风格」 | 见下方 R2 | 0 |
| R3 关联对象只经 `@AssociatedObject` | AGENTS.md「storing a value on an object at runtime」 | 见下方 R3 | 0 |
| R4 `@AssociatedObject` 属性不得是 `Any` / `AnyObject` | 同上 | 见下方 R4 | 0 |
| R5 锁只用 FrameworkToolbox 的 `Mutex` | AGENTS.md「adding a lock」 | 见下方 R5 | 7 |
| R6 不用 xib / storyboard | AGENTS.md 开头「no xib, no storyboard」 | 见下方 R6 | 2 |
| R7 不在 TextFinder 之外直接调 `textFinder.performAction(_:)` | AGENTS.md「TextFinder」 | 见下方 R7 | 0 |
| R8 `UIFoundationWindowedRows` 不依赖本仓其他 target 与 UI 框架 | AGENTS.md「Project map」 | 见下方 R8 | 0 |
| R9 AppKitPlus 守卫两半都要 | AGENTS.md「adding a view」 | 见下方 R9 | 0 |
| R10 泛型参数不用一两个字母 | 全局指令「编码风格」 | 见下方 R10 | 17 |
| R11 循环 / 闭包变量不用一两个字母（近似） | 全局指令「编码风格」 | 见下方 R11 | 54 |
| R12 测试里不发真实点击 | AGENTS.md「writing or modifying tests」 | 见下方 R12 | 1 |
| R13 共享代码的 AppKit 守卫带 `!targetEnvironment(macCatalyst)` | AGENTS.md「code shared by AppKit and UIKit」 | 见下方 R13 | 0 |
| R14 驼峰名不用缩写词尾（近似，排除 Apple API 名） | 全局指令「编码风格」 | 见下方 R14 | 26 |
| R15 AppKit / UIKit 类型上的扩展走 `.box`（近似，不含 NotificationMessages） | AGENTS.md「adding an extension」 | 见下方 R15 | 152 |
| R16 同一 target 内源文件 basename 唯一 | AGENTS.md「naming a source file」 | 见下方 R16 | 0 |
| R17 trait 门控功能的源文件整文件包裹 | AGENTS.md「opt-in trait」 | 见下方 R17 | 0 |

只保留最近 6 轮的计数列。规则改了就新增一行；旧行保留到计数归零或规则作废，作废时在「规则」栏注明。

```bash
# R1
rg -n '(^|[^.\w])print\(' -g '*.swift' "${P[@]}" | rg -v '^[^:]+:[0-9]+:\s*//' | rg -v 'func print\(|///'
# R2
rg -n '\bLogger\(|OSSignposter\(|\bos_log\(|\bNSLog\(' -g '*.swift' "${P[@]}"
# R3
rg -n 'objc_[gs]etAssociatedObject|(^|[^.\w@])[gs]etAssociatedObject\(' -g '*.swift' -g '*.m' "${P[@]}"
# R4
rg -nU '@AssociatedObject[^\n]*\n[^\n]*\bvar \w+\s*:\s*(Any|AnyObject)\b' -g '*.swift' "${P[@]}"
# R5
rg -n '\b(NSLock|NSRecursiveLock|os_unfair_lock|OSAllocatedUnfairLock|pthread_mutex_t|NSConditionLock)\b' -g '*.swift' "${P[@]}"
# R6
find . \( -name '*.xib' -o -name '*.storyboard' \) -not -path './.build/*' -not -path './.worktrees/*'
# R7
rg -n 'textFinder\.performAction\(' -g '*.swift' -g '!**/TextFinder/**' "${P[@]}"
# R8
rg -n '^\s*(@_exported )?import (UIFoundation|AppKit|UIKit|Cocoa)' Sources/UIFoundationWindowedRows
# R9
rg -n '#if\s+AppKitPlus\s*$|#if\s+canImport\(AppKitPlus\)\s*$' -g '*.swift' Sources
# R10
rg -nP '<\s*[A-Z]{1,2}\s*(:|,|>)' -g '*.swift' "${P[@]}"
# R11
rg -nP '\bfor\s+(case\s+let\s+)?\(?[a-z]{1,2}(\s*,\s*[a-z_]{1,2})*\)?\s+in\b|\{\s*\(?[a-z]{1,2}(\s*,\s*[a-z_]{1,2})*\)?\s+in\b' -g '*.swift' "${P[@]}" | rg -v '^[^:]+:[0-9]+:\s*//'
# R12
rg -n 'performClick\(|CGEvent\(mouseEventSource' -g '*.swift' Tests | rg -v '^[^:]+:[0-9]+:\s*//'
# R13
rg -n '^\s*#(if|elseif)\s+canImport\(AppKit\)\s*(//.*)?$' -g '*.swift' Sources
# R14
rg -nP '\b[a-z]\w*(Millis|Info|Idx|Ctx|Btn|Img|Cfg|Tmp)\b' -g '*.swift' Sources | rg -v '^[^:]+:[0-9]+:\s*//' \
  | rg -v 'userInfo|printInfo|processInfo|draggingInfo|typeInfo|bundleInfo|contextInfo|bitmapInfo|auxiliaryInfo'
# R15（输出一个总数，不必再 wc -l）
for f in $(rg -l '^(public |@MainActor )*extension (NS|UI)[A-Z]\w*' -g '*.swift' -g '!**/NotificationMessages/**' Sources); do
  awk '/^(public |@MainActor )*extension (NS|UI)[A-Z][A-Za-z0-9_.]*/ {inext=1; next}
       /^extension |^public extension |^@MainActor extension / {inext=0} /^}/ {inext=0}
       inext && /^    (@[A-Za-z]+ )*(public|open) (static |class |convenience |override |final |@objc )*(func|var|let|init|subscript|class|struct|enum|typealias)/ {n++}
       END {print n+0}' "$f"
done | awk '{s+=$1} END {print s}'
# R16（每行一个重名）
for t in Sources/* Tests/*; do find "$t" \( -name '*.swift' -o -name '*.m' -o -name '*.c' \) -exec basename {} \; | sed 's/\.[^.]*$//' | sort | uniq -d; done
# R17：逐个 trait 目录检查第一行代码是否就是带该 trait 的 #if（AppleInternal 由 Package.swift 在 target 级门控，不查）
#   TabBar、QuickActionBar、Navigation、FilterUI、SystemHUD、WelcomePanel、StatusItemController、SpotlightPanel、
#   Settings、NSAttributedStringBuilder、IDEIcons 各自的目录
```

## 运行记录

| 日期 | 分支 | 提交 | 范围 | 严重 bug | 结构类 | 报告 |
|------|------|------|------|---------|--------|------|
| 2026-12-04 | `main` | `cb61732` | 首次。改动集（近 30 天，48 个源码文件）+ 轮转 Toolbox/AppKit、AppleInternal（其余）、Base、Menu、Toolbar、Document；WindowedRows、WindowedTable 全量 | 12（另 3 条待确认） | 13 | [CodebaseAudit20261204.md](CodebaseAudit20261204.md) |
