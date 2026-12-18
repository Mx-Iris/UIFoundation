# 0049 - 设置文件被外部改动时自动回读

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-16
- **最后更新**: 2026-12-18
- **所属愿景**: 无
- **关联提案**: [0005 可观察的设置模型](0005-observable-settings-model.md)、[0048 用宏生成设置模型的持久化观察](0048-settings-model-macro.md)（本提案的逐分支合并依赖它的属性表）、[0050 设置分支经 iCloud 同步](0050-settings-icloud-sync.md)（复用本提案的合并规则）
- **实现分支 / PR**: `feature/settings-external-change-reload`（叠在 `feature/settings-model-macro` 上）
- **配套文档**: 使用指南 [`SettingsWindow.md`](../SettingsWindow.md) 的「External changes」一节
- **网页版**: 同目录同名的 `.html`

## 摘要

设置文件被别的进程改写时，`SettingsStore` 自动读回并按分支合并：本机改过、还没写盘的分支保留本机值，其余分支采纳磁盘上的新值，界面跟着刷新。别的进程包括同一 App 的 helper、扩展、另一个实例，或者手工编辑。保存前也先和磁盘比对，不再把别人刚写进去的内容整个覆盖掉。自定义存储可以通过一个新的可选要求报告外部改动。

## 动机

**现在磁盘上的改动只在启动时读一次，之后读不回来，还会被覆盖。** `SettingsStore` 只在 `load()` 里读存储（`Sources/UIFoundationSettings/SettingsStore.swift:111`、`:131`）。`save()` 把内存里的整个值编码后直接写出（`:192`、`:208`），写之前不看磁盘。`FileSystemSettingsStorage` 也不监听文件（`Sources/UIFoundationSettings/SettingsStorage.swift`）。所以别的进程写入后，本进程内存里还是旧值；下一次自动保存会把整个文件覆盖回去，别人的改动就丢了，没有任何提示。

**这个 API 本身就鼓励共享文件。** `FileSystemSettingsStorage.init(fileURL:)` 的文档注释写的用途之一是「hosts that keep settings inside a group container」（`SettingsStorage.swift` 中该构造器的注释）。App 和它的扩展或 helper 通过 App Group 共用一份设置文件，正是上面那种覆盖会发生的场景。

**iCloud 同步要用同一套「把外来的改动按分支并进来」的机制。** 另一台设备的改动也是一种外部改动，冲突规则必须一致（见关联提案）。

**同类框架已经这样做了。** pointfreeco/swift-sharing 的 `fileStorage` 在磁盘文件被外部改写后自动重新读取（README：「if the file on disk changes from an external write, both instances of `@Shared` will…」）；fatbobman/ObservableDefaults 在 UserDefaults 被外部改动时逐属性通知。

## 前期调研

- **现状代码怎么走的**
  - `SettingsStore.adopt(_:)` 解码后整体替换 `value`，再同步地重新挂观察，旧对象上的回调因 `observationGeneration` 变化而失效，所以载入不会触发回写（`SettingsStore.swift:174`）。本提案的合并沿用这套「改完立刻换代」的办法。
  - 读失败的处理：`recordOutcome(_:)` 在 `.failed` 时暂停保存（`isSavingSuspended`），保护读不懂的数据不被默认值覆盖（`:154`）。
  - `SettingsStorage` 的每个操作都是 async / 同步重载对，同步版本供退出时刷写（`SettingsStorage.swift` 协议注释）。
  - 本仓库测试里的 `RecordingStorage`（`Tests/UIFoundationTests/Settings/SettingsStoreTests.swift:15`）和插件 skill 示例里的测试替身（`AgentPlugins/uifoundation/skills/uifoundation-settings-layer/SKILL.md:56`）都实现了 `SettingsStorage`。新要求必须带默认实现，这些实现才不用改。
- **`Data.write(to:options: [.atomic])` 的写法**：先写临时文件再改名替换。替换后文件的 inode 变了，所以监听旧文件描述符会收到 `delete` 事件。
- **验证过什么**
  - **小实验：别的进程改写设置文件时，哪种监听收得到** —— 做法：一个进程同时挂三种监听：①文件描述符上的 `DispatchSource`（`.write .delete .rename .extend .attrib .link`，收到删除或改名就重新打开）；②父目录上的 `DispatchSource`（`.write`）；③`NSFilePresenter`。另一个进程依次做原子写、原子写、普通写、经 `NSFileCoordinator` 的原子写、原子写、删除、原子重建，最后监听进程自己再原子写一次。结论：
    - 目录监听：原子写、删除、重建都立刻报，原地普通写不报。
    - 文件描述符监听：原子写报 `delete`，需要重新打开；普通写报 `write,extend`；文件被删后要等到重建才能重新挂上。
    - `NSFilePresenter`：未经协调的原子写和普通写都晚大约 1 秒才报；未经协调的删除不报；文件删除重建之后就再也不报了。
    - 本进程自己的写入，前两种监听同样会报。

    所以采用「目录 + 文件描述符」组合，在目录事件里重新挂文件描述符；本进程自己的写入按内容比较滤掉；不用 `NSFilePresenter`。证据：`FileWatchProbe watch …` 与 `FileWatchProbe write … atomic|plain|coordinated|delete` 两个进程，日志节选：`B directory: write fileExists=true` / `A file-fd: delete`（原子写），`A file-fd: write,extend`（普通写，目录无事件），`A file-fd: delete,link` / `B directory: write fileExists=false`（删除，presenter 无事件），`--- SELF atomic write` 后 `A file-fd: delete`。代码在 `/tmp/spikes/settings-file-watch/`（本地，未建分支，未推送），macOS 27.2。
- **前人怎么做的**：swift-sharing 的 `fileStorage` 在外部写入后重新读取（README）。它内部用什么机制监听、怎么处理自己的写入，没有查证，本提案不依赖它，只作为同类先例。

## 提议方案

1. **存储报告外部改动的能力。** `SettingsStorage` 新增要求 `makeExternalChangeStream()`，返回一个 `AsyncStream<Void>`：每当存储内容可能被别人改了，就产出一个元素。默认实现返回一个立刻结束的流，意思是「这个存储报告不了外部改动」。现有的自定义存储不用改就能编译，行为也和以前一样。
2. **`FileSystemSettingsStorage` 实现它**，照小实验的结论组合两个监听：
   - 父目录上挂一个事件源：原子替换、删除、重建都会报；
   - 文件描述符上挂一个事件源：原地写入会报；收到删除或改名，或目录事件发现文件换了，就重新挂上；文件不存在时只靠目录监听，直到文件重建。

   一次原子写会触发两三个事件，所以监听器在事件停止 100 ms 之后才产出一个元素。目录不存在时先创建它（保存时本来也会创建）。流结束（store 释放）时取消两个事件源、关闭描述符。
3. **store 什么时候开始听**：第一次 `load()` 读存储**之前**建流（只建一次），读完、记下结果之后才开始迭代；读与建监听之间的外部写入因此被缓冲下来，`load()` 返回后照常回读。还没 `load()` 的 store 不听，`load()` 返回之前也不回读：没读过磁盘，就没有基准可以比较。
4. **基准**：store 记住最近一次读入或写出的完整字节（`lastPersistedData`），以及当时每个分支的编码（`persistedBaseline`，按属性表逐项用带 `.sortedKeys` 的 JSON 编码）。读入、写出、合并之后都更新它们。第一次 `load()` 没读到数据或读失败时，分支基准取当时的值（默认值），否则之后每个分支都会被当成本机改过；之后的 `load()` 读不出东西时保留原基准，免得把还没写盘的本机改动记成已写盘；读不懂的字节也记进 `lastPersistedData`，分支基准不动。写盘时，分支基准在写之前取好，挂起期间的新改动不会被误记为已写盘。某个分支「本机改过、还没写盘」，就是指它当前的编码和基准里的不一样。
5. **收到外部改动时**（`reloadAfterExternalChange()`）：
   1. 同步读一次存储。文件不存在：保存没有暂停时忽略，内存值保留，下次保存会重建文件；保存正因读不懂的数据而暂停时，已经没有要保护的数据，恢复保存并排一次自动保存。其他读取错误：记日志，忽略。
   2. 读到的字节和 `lastPersistedData` 一样：是本进程自己的写入，或者内容没变，忽略——保存暂停时除外：这时只要能解码就照常合并并恢复保存，自己的写入盖掉了读不懂的内容时也能恢复。
   3. 解码失败：照读失败处理，暂停保存并记日志，保护读不懂的数据，内存值不变。之后一次成功的回读或载入会恢复保存，和现在 `load()` 的规则一样。
   4. 解码成功：按第 6 条合并，再更新基准。合并后内存里还有磁盘上没有的本机改动，就安排一次自动保存，把合并后的整体写回去，让磁盘也收敛到合并结果；判定看整个模型而不只看属性表（见第 6 条）。没有的话取消挂起的自动保存、不写盘，避免两个进程互相回写。
6. **合并规则**（用户定为逐分支合并）：
   - **模型有属性表**（用了 `@SettingsModel`，或手写了表）：逐个分支比较。本机改过、还没写盘的分支保留本机值——除非本机值恰好和外部值相同，那就当作已写盘，基准改为外部值，不再写盘；其余分支，外部值和本机值不同就用 key path 写进当前对象。当前对象不换，只有真正变了的分支会通知观察者，界面里持有这个对象的地方照常工作。
   - **模型没有属性表**：分不出分支，只能整体采纳外部值，替换 `value`，和 `load()` 一样，并取消已经排好的自动保存。本机还没写盘的改动（最多一个自动保存间隔，默认 1 秒）会丢。使用指南写明这一点，并建议用宏。
   - 合并时写进去的值不能触发保存：写完立刻重新挂观察、换代，让写入引起的回调失效。需要保存时由第 5.4 步明确安排。
   - **要不要写盘看整个模型**：合并后，本机值自上次读写以来确实改过（整个模型的编码和记下的 `persistedValueEncoding` 不同），并且和外部值不同，才排保存；否则取消挂起的保存。只看属性表会漏掉表外属性（手写表没列全，或标了 `@PersistenceIgnored` 仍参与编码）的改动；只看「和外部值不同」又会让两个进程为一个表外属性的不同值来回互写。任一边编码失败按「要写」处理。
7. **写入挂起期间的合并要写回。** 异步 `save()` 等待存储写入时可能离开主线程，这期间的回读可能把外部改动并进内存；写入完成后仍按等待前的快照记录基准（与磁盘一致），但只要期间有合并改动过内存，就再排一次自动保存，把合并结果写回去。同步 `save()` 中间没有挂起点，不受影响。
8. **保存前先读一次。** 存储能报告外部改动时（流还没结束），`save()` 的两个重载在写之前先同步读一次存储。读到的内容和 `lastPersistedData` 不一样，就先按第 5、6 条合并，再编码写出；读到读不懂的内容，照读失败处理：暂停保存，`save()` 抛 `SaveError.storedDataNotLoaded`，什么都不写；文件不存在或别的读取错误，照常写。这样即使外部写入发生在本进程处理事件之前，也不会被覆盖。读和写之间仍有几毫秒的空档，本提案接受这个空档（见非目标）。不报告外部改动的存储不做这一步，行为和成本都不变。

### 非目标

- **文件协调（`NSFileCoordinator`）**：只有所有写方都参与协调才有用，手工编辑和别的工具不会参与；小实验也显示 `NSFilePresenter` 在删除重建后就失灵。
- **完全消除读写之间的空档**：要跨进程加锁，代价和复杂度都超过设置文件的需要。
- **分支内部的三方合并**：合并粒度是顶层属性。同一个分支两边都改了，本机赢。
- **冲突提示界面**：设置改动都很小，按规则静默合并即可。
- **关闭回读的开关**：目前没有需要关掉的场景，需要时再给 `FileSystemSettingsStorage` 加一个选项。
- **同一进程里两个 store 共用一个文件**：「一个模型类型一个 store」本来就是约定（指南 §8）。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Sources/UIFoundationSettings/SettingsStorage.swift` · `SettingsStorage` | 修改 | 新增要求 `makeExternalChangeStream()`，默认实现返回立刻结束的流 | 存储报告外部改动的入口 | 1 |
| `Sources/UIFoundationSettings/SettingsStorage.swift` · `FileSystemSettingsStorage` | 修改 | 实现 `makeExternalChangeStream()`，创建监听器 | 文件存储能报告外部改动 | 2 |
| `Sources/UIFoundationSettings/FileSystemChangeMonitor.swift` · `FileSystemChangeMonitor` | 新增 | internal（`UIFoundationSettings` 已由宏提案接上 `OSToolbox`，`Package.swift` 不用再改）：目录与文件描述符两个事件源、重新挂载、100 ms 合并、取消；状态放在一个 `Mutex<State>` 里 | 小实验得出的监听组合 | 2 |
| `Sources/UIFoundationSettings/SettingsStore.swift` · `SettingsStore` | 修改 | 新增 `lastPersistedData`、`persistedBaseline`；读入、写出时更新；首次 `load()` 后开始听流；`reloadAfterExternalChange()`；`merge(_:)`；`save()` 写前先读 | 回读、合并、写前比对 | 3、4、5 |
| `Tests/UIFoundationTests/Settings/SettingsStoreExternalChangeTests.swift` | 新增 | 用可控的替身存储测回读与合并的各条规则 | store 的契约 | 3、4、5 |
| `Tests/UIFoundationTests/Settings/FileSystemChangeMonitorTests.swift` | 新增 | 真文件：原子写、普通写、删除重建、连续写合并、另一个进程（`Process` 跑 `/bin/sh`）写入 | 监听器的契约 | 2 |
| `Documentations/SettingsWindow.md` | 修改 | §6 表格加「External changes」一行；§8 补合并粒度与「没有属性表时整体采纳」；`init(fileURL:)` 与 App Group 的说明 | 使用指南与行为同批改 | 6 |
| `AgentPlugins/uifoundation/skills/uifoundation-settings-layer/SKILL.md` | 修改 | 讲保存行为的段落（第 32–41 行附近）补一句：文件被外部改动会按分支合并；自定义存储可实现新要求 | skill 描述的行为变了 | 6 |
| `AgentPlugins/uifoundation/.claude-plugin/plugin.json`、`.codex-plugin/plugin.json` | 修改 | `version` 1.7.0 → 1.8.0 | 插件只在版本号变化时更新 | 6 |
| `Sources/UIFoundationSettings/SettingsStorage.swift` 的文档注释、`AGENTS.md` 的 Settings 一行 | 修改 | 目录在开始监听时就会创建、文件可经 App Group 共享；没有属性表时外部改动整体替换、丢掉未写盘的改动 | 注释与项目索引要和行为一致 | 6 |

## 架构图

改了什么：

```text
  SettingsStorage (protocol)
    save / load  (async + sync pairs)
+   makeExternalChangeStream() -> AsyncStream<Void>     default: finishes at once
  FileSystemSettingsStorage
+   makeExternalChangeStream()  ──creates──▶  + FileSystemChangeMonitor
+                                                 ├── DispatchSource on parent directory  (.write)
+                                                 ├── DispatchSource on file descriptor   (.write .extend .delete .rename)
+                                                 └── 100 ms quiet period ─▶ yield ()
  SettingsStore
    value, isSavingSuspended
+   lastPersistedData: Data?                     bytes last read or written
+   persistedBaseline: [String: Data]            per-branch encodings at that moment
    load()        ~ records baseline; first call starts listening
    save()        ~ reads storage first when it reports changes; records baseline
+   reloadAfterExternalChange()
+   merge(_ incoming: Value)                      uses Value.persistedProperties
```

收到外部改动的数据流：

```text
other process writes Settings.json
  └─▶ FileSystemChangeMonitor  (directory / file events, 100 ms quiet)
        └─▶ AsyncStream yields ()                  (stream made before the first load's read)
              └─▶ SettingsStore.reloadAfterExternalChange()        @MainActor
                    └── readBackAndMerge()                         (also the prologue of save())
                          ├── storage.load() missing file
                          │     ├── saving suspended → resume saving, scheduleAutoSave()
                          │     └── otherwise        → ignore (the next save recreates it)
                          ├── data == lastPersistedData and not suspended → ignore (own write / unchanged)
                          ├── decode fails → suspend saving, log
                          └── merge(incoming)
                                ├── table empty → value = incoming          (whole replacement)
                                ├── per branch: changed here (encoded != baseline) and != incoming → keep local
                                │               otherwise, incoming differs → copyValue(incoming → value)
                                ├── re-arm observation (merge writes schedule nothing)
                                ├── record lastPersistedData / persistedBaseline / persistedValueEncoding
                                └── whole value changed here since last persist and != incoming ?
                                      yes → scheduleAutoSave()      no → cancel the pending auto-save

async save() in flight while a merge changes memory → scheduleAutoSave() after the write
```

## 界面原型图

无：本提案只改模型层，界面只是随观察自然刷新，布局不变。

## 详细设计

协议（`SettingsStorage.swift`）：

```swift
public protocol SettingsStorage: Sendable {
    func save(_ data: Data) async throws
    func load() async throws -> Data
    func save(_ data: Data) throws
    func load() throws -> Data

    /// Yields whenever the stored payload may have been changed by someone other
    /// than the store using this storage — another process, another device, a
    /// person editing the file. The store reloads and merges after each element.
    ///
    /// Return a stream that finishes at once when the storage cannot tell; that
    /// is what the default implementation does.
    func makeExternalChangeStream() -> AsyncStream<Void>
}

extension SettingsStorage {
    public func makeExternalChangeStream() -> AsyncStream<Void> {
        AsyncStream { continuation in continuation.finish() }
    }
}
```

监听器（`FileSystemChangeMonitor.swift`，internal）：

```swift
@Loggable(subsystem: "UIFoundationSettings", category: "FileSystemChangeMonitor")
final class FileSystemChangeMonitor: Sendable {
    static let quietPeriod: DispatchTimeInterval = .milliseconds(100)

    init(fileURL: URL, onChange: @escaping @Sendable () -> Void)
    func cancel()

    private struct State {
        var directorySource: (any DispatchSourceFileSystemObject)?
        var fileSource: (any DispatchSourceFileSystemObject)?
        var pendingNotification: DispatchWorkItem?
        var isCancelled = false
    }
    private let state: Mutex<State>          // FrameworkToolbox's Mutex (OSToolbox)
    private let queue: DispatchQueue          // serial, private
}
```

- 两个事件源都在私有串行队列上回调；`onChange` 由合并计时器在队列上调用，流的 continuation 是 `Sendable` 的，直接 `yield`。
- 文件描述符只监听 `.write .extend .delete .rename`：小实验里 `.attrib` 只和 `write,extend` 一起出现，`.link` 只和 `delete` 一起出现，多监听它们不会多报任何改动。
- `Mutex` 无条件遵循 `@unchecked Sendable`（`FrameworkToolbox/Sources/OSToolbox/Mutex.swift:6`），所以事件源放进 `Mutex<State>` 后，监听器能通过 `Sendable` 检查。
- 文件描述符用 `open(path, O_EVTONLY)` 打开；事件含 `.delete` / `.rename` 时取消旧源、关闭描述符，然后尝试重新打开。打开失败（文件不存在）就不挂，等下一次目录事件。
- 锁里只改状态，不调用外部传入的代码：先在锁里取出要取消的源，出锁后再取消（遵守 CLAUDE.md 关于 `withLock` 的约定）。

`FileSystemSettingsStorage.makeExternalChangeStream()`：

```swift
public func makeExternalChangeStream() -> AsyncStream<Void> {
    AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
        let monitor = FileSystemChangeMonitor(fileURL: fileURL) { continuation.yield() }
        continuation.onTermination = { _ in monitor.cancel() }
    }
}
```

`bufferingNewest(1)`：store 还在处理上一次回读时又来了几次改动，只需要再回读一次。

store 的新增部分（`SettingsStore.swift`，均为 internal / private）：

```swift
@ObservationIgnored private var lastPersistedData: Data?
@ObservationIgnored private(set) var persistedBaseline: [String: Data] = [:]   // per-branch encodings
@ObservationIgnored private(set) var persistedValueEncoding: Data?             // whole-model encoding, .sortedKeys
@ObservationIgnored private var externalChangeTask: Task<Void, Never>?
@ObservationIgnored private var hasMadeExternalChangeStream = false
@ObservationIgnored private(set) var storageReportsExternalChanges = false
@ObservationIgnored private var memoryChangingMergeCount = 0                    // compared across an async write

private func makeExternalChangeStreamOnFirstLoad() -> AsyncStream<Void>?   // before the first read
private func startListening(to stream: AsyncStream<Void>?)               // after the first load records its outcome
func reloadAfterExternalChange()                                         // @MainActor; internal for tests
private func readBackAndMerge() -> ReadBackOutcome                       // shared by reload and read-before-save
private enum ReadBackOutcome { case unchanged, undecodable, storageEmptiedWhileSuspended, merged(leavesUnwrittenChange: Bool) }
private func merge(_ incoming: Value) -> MergeResult                     // MergeResult { baseline: Encodings; leavesUnwrittenChange: Bool }
private struct Encodings { var branches: [String: Data]; var value: Data? }
private func recordPersisted(_ data: Data?, encodings: Encodings)        // lastPersistedData, persistedBaseline, persistedValueEncoding
```

- `storageReportsExternalChanges`：流在开始迭代后结束（默认实现），就设回 `false`，于是 `save()` 不会再做写前读取。
- `externalChangeTask` 用 `[weak self]` 迭代流；store 释放时任务结束，流的 `onTermination` 取消监听。
- 「本机改过」的判定：`try property.encodedValue(value) != persistedBaseline[property.name]`。编码失败的分支当作本机改过，保留本机值。
- 写前读取用同步的 `storage.load()`，async 和同步两个 `save()` 都用它：文件很小，没必要为它挂起，而且同步的 `save()` 本来就不能挂起。

## 影响

### 源码兼容性（source compatibility）

纯新增。`SettingsStorage` 的新要求带默认实现，下游自己实现的存储和测试替身不用改。行为变化：用 `FileSystemSettingsStorage` 的 App，设置文件被外部改写后会被读回合并，而不是在下次保存时被覆盖。这是本提案的目的，也会写进发版说明。

### 下游影响

- 本仓库：`UIFoundationSettings`；`UIFoundationSettingsUI` 无需改动。
- 下游仓库：LyricsX、XCOrganizer、HerdrSidecar、ReverseEngineeringToolbox 都用 `FileSystemSettingsStorage`，升级后自动获得回读。它们的模型目前没有属性表，所以在迁移到 `@SettingsModel` 之前，外部改动会被整体采纳。它们都没有第二个写同一文件的进程，实际触发的只有手工编辑。

### 文档与示例（条件项）

发版说明加一句：「设置文件被别的进程改写后，`SettingsStore` 会读回并按分支合并」。

## 落地步骤

1. **协议新要求与默认实现**（已完成） —— 改动地图第 1 行
   - 依赖：无
   - 行为：`defaultExternalChangeStreamFinishesImmediately`；`existingStoragesStillConform`
   - 验收：`swift build --traits Settings` 退出码 0；`swift test --traits Settings --filter SettingsStoreTests` 退出码 0（只有单元测试）
   - 证据：先写测试时本机 `--build-tests` 退出码 1（`has no member 'makeExternalChangeStream'`）；本机 `swift build --traits Settings` 退出码 0。
     `remote-build --host macbook -- queued-build swift test --traits Settings --filter "SettingsStoreTests|SettingsStoreExternalChangeTests" …` → 退出码 0，`✔ Test run with 27 tests in 3 suites passed`。

2. **文件监听器**（已完成） —— 第 2、3、5、7 行
   - 依赖：步骤 1
   - 行为：`atomicReplacementIsReported`；`inPlaceWriteIsReported`；`deletionThenRecreationIsReported`；`burstOfWritesYieldsOnce`；`writeFromAnotherProcessIsReported`；`cancellingStopsReportingAndClosesDescriptors`；`inPlaceWriteAfterAtomicReplacementIsReported`；`missingDirectoryIsCreatedAndWatched`；`endingTheStreamClosesDescriptors`
   - 验收：`swift test --traits Settings --filter FileSystemChangeMonitorTests` 退出码 0。其中「另一个进程」用 `Process` 跑 `/bin/sh -c 'printf … > tmp && mv tmp Settings.json'`，是真正的跨进程写入
   - 证据：先写测试时本机 `--build-tests` 退出码 1（`cannot find 'FileSystemChangeMonitor' in scope`）；反例（安静期改为 0 ms）让 `burstOfWritesYieldsOnce` 失败，随后 revert。
     `remote-build --host macbook -- queued-build swift test --traits Settings --filter "FileSystemChangeMonitorTests|SettingsStoreTests|SettingsStoreExternalChangeTests" …` 连跑 5 次均退出码 0，`✔ Test run with 36 tests in 4 suites passed`。

3. **store 回读：基准、自写过滤、整体采纳**（已完成） —— 第 4、6 行
   - 依赖：步骤 1
   - 行为：`listeningStartsAfterTheFirstLoad`；`ownWriteIsIgnored`；`unchangedContentIsIgnored`；`missingFileIsIgnored`；`undecodableChangeSuspendsSaving`；`laterGoodChangeResumesSaving`；`modelWithoutTableAdoptsTheWholeValue`；`adoptingDoesNotWriteBack`；`releasingTheStoreEndsTheStream`；`baselineRecordsEachBranch`；`deletedFileWhileSuspendedResumesSaving`；`writeDuringTheFirstLoadIsReadBack`；`ownWriteOverUndecodableBytesResumesSaving`；`laterFailedLoadKeepsUnsavedEdits`；`otherReadErrorsAreIgnoredAndSaveStillWrites`（后五条来自自审）
   - 验收：`swift test --traits Settings --filter SettingsStoreExternalChangeTests` 退出码 0（只有单元测试）
   - 证据：先写测试时本机 `--build-tests` 退出码 1（`has no member 'reloadAfterExternalChange'`、`'persistedBaseline'`）。
     MacBook 上 `--filter "SettingsStoreExternalChangeTests|SettingsStoreTests|FileSystemChangeMonitorTests"` 连跑 3 次退出码 0（`46 tests in 4 suites`）；连同其余用到 store 的套件复跑一次 `62 tests in 7 suites passed`。

4. **逐分支合并**（已完成） —— 第 4、6 行
   - 依赖：步骤 3；宏提案的步骤 2（属性表）
   - 行为：`cleanBranchTakesTheIncomingValue`；`dirtyBranchKeepsTheLocalValue`；`keptLocalBranchSchedulesASave`；`mergeKeepsTheSameModelInstance`；`mergeNotifiesOnlyChangedBranches`；`branchThatFailsToEncodeCountsAsDirty`；`branchChangedTheSameWayIsNotSavedAgain`；`editOutsideTheTableSurvivesAMerge`；`unchangedValueOutsideTheTableIsNotWrittenBack`（后两条来自自审）
   - 验收：同上过滤器，退出码 0（只有单元测试）
   - 证据：只有测试时在 MacBook 上退出码 1（`53 tests in 4 suites failed … with 11 issues`）；反例（合并后不重新挂观察）让两条「不写盘」的测试失败，随后 revert。
     实现后 `--filter "SettingsStoreExternalChangeTests|SettingsStoreTests|FileSystemChangeMonitorTests"` 连跑 5 次退出码 0，`✔ Test run with 53 tests in 4 suites passed`。

5. **写前读取**（已完成） —— 第 4、6 行
   - 依赖：步骤 4
   - 行为：`saveMergesAnExternalWriteItHasNotSeenYet`；`synchronousSaveAlsoReadsFirst`；`storageWithoutChangeReportingSkipsTheRead`；`saveOverUndecodableExternalWriteSuspendsSaving`；`mergeDuringAsynchronousWriteIsWrittenBack`；`streamThatEndsStopsTheReadBeforeSaving`（来自自审）
   - 验收：同上过滤器，退出码 0（只有单元测试）
   - 证据：只有测试时在 MacBook 上退出码 1（`57 tests in 4 suites failed … with 12 issues`，只有 4 个新测试失败）。
     实现后同一过滤器连跑 3 次退出码 0（`57 tests in 4 suites passed`）；连同其余用到 store 的套件 `73 tests in 7 suites passed`。

C1. **检查点：两个进程改同一份设置文件**（已完成） —— 依赖：步骤 2–5
   - 验收：一个测试里用真文件建 store，`load()` 后在本进程改分支 A（不等自动保存），同时用 `Process` 从另一个进程原子写入「分支 B 改了」的文件，等待回读 → 内存里 A 是本机值、B 是外部值；之后磁盘文件同时含 A 和 B 的新值
   - 证据：测试 `SettingsStoreTwoProcessTests.externalProcessAndLocalEditMergeIntoOneFile`（真文件，`/bin/sh` 从另一个进程原子写入）。反例（`merge(_:)` 恒整体采纳）让第 144、153 行的断言失败，随后 revert。
     MacBook 上连跑 4 次退出码 0：内存里 A 是本机值、B 是外部值，随后磁盘文件同时含两者。

6. **使用指南与插件 skill**（已完成） —— 第 8–10 行
   - 依赖：C1
   - 行为：`guideDocumentsExternalChanges`（文档层面的事实，由下面的验收证明，没有同名测试）
   - 验收：`rg -n "External changes" Documentations/SettingsWindow.md` 有结果；两个 `plugin.json` 版本号一致且已增加
   - 证据：`rg -n "External changes" Documentations/SettingsWindow.md` 7 行命中（目录、§6 表格三行、新小节、§8 两行）；两个 `plugin.json` 都是 1.8.0；改了文档注释后本机 `swift build --traits Settings` 退出码 0。

C2. **检查点：全 trait 构建与整套设置测试**（已完成） —— 依赖：步骤 1–6
   - 验收：全 trait `swift build` 退出码 0；`swift test --traits Settings --filter Settings` 退出码 0 并有汇总行（测试按项目约定放到 MacBook 上跑）
   - 证据：自审三轮的修复之后重跑：本机全 trait `swift build` 退出码 0；MacBook 上 `--filter "Settings|FileSystemChangeMonitorTests"` 退出码 0，
     `✔ Test run with 145 tests in 18 suites passed`，宏测试 `✔ Test run with 13 tests in 1 suite passed`。

## 实测结果

最终验证（自审第 3 轮的修复之后，2026-12-16）：本机全 trait `swift build` 退出码 0；MacBook（macOS 27.2，Xcode 27.2）上 `swift test --traits Settings --filter "Settings|FileSystemChangeMonitorTests"` 退出码 0。

| 测试 target | 套件 | 测试数 | 结果 |
|---|---|---|---|
| `UIFoundationTests` | 18 个，含新增的 `SettingsStoreExternalChangeTests`、`SettingsStoreTwoProcessTests`、`FileSystemChangeMonitorTests` | 145 | 全部通过 |
| `UIFoundationSettingsMacrosTests` | `SettingsModelMacroTests` | 13 | 全部通过 |

监听器与两进程测试用真实文件和 `/bin/sh` 子进程，连跑多次未见不稳定。没做的验证：没有在 iOS 上实测挂起恢复后的事件送达；没有在真实的 App Group 容器里实测。

## 后续项

- **关闭回读的选项**：等真有宿主需要再给 `FileSystemSettingsStorage` 加。
- **回到前台时补读一次（iOS）**：挂起期间的文件事件在恢复后照样会送达，暂时没有必要；有反例再加。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-16 | Created as Draft | 对比同类框架后发现：设置文件被外部改写会被下次保存悄悄覆盖，而 `init(fileURL:)` 的文档正鼓励把文件放进 App Group 共享 |
| 2026-12-16 | 冲突按分支合并 | 用户决定：本机改过、还没写盘的分支保留本机值，其余采纳外部值 |
| 2026-12-16 | 监听用目录 + 文件描述符，不用 `NSFilePresenter` | 小实验：目录监听收不到原地写入，文件描述符在原子替换后要重新挂；presenter 晚 1 秒，且删除重建后失灵 |
| 2026-12-16 | 自写按内容比较过滤 | 两种事件源都会报本进程自己的写入；比较字节不依赖时序 |
| 2026-12-16 | 回读读到坏数据就暂停保存 | 与 `load()` 失败时保护存储数据的规则一致 |
| 2026-12-16 | 没有属性表时整体采纳外部值 | 分不出分支；最近一次写盘之后的改动会丢，指南写明并建议用宏 |
| 2026-12-16 | 保存前先读一次，只对能报告改动的存储做 | 堵住「外部写入早于事件处理」的覆盖；别的存储不付这个成本 |
| 2026-12-16 | 可选工序：用了带验收、做小实验，没用独立方案对比 | 用户选择 |
| 2026-12-16 | Accepted | 用户批准，与另外三份设置提案一起认可；实现顺序为宏 → 外部回读 → iCloud，搜索可并行 |
| 2026-12-16 | 叠在 `feature/settings-model-macro` 上实现 | 第 4 步要用宏提案的属性表；宏分支已在本地合进 `main`，还没推送 |
| 2026-12-16 | In Progress；实现方式：每步交给 subagent，照提案跑验收 | 用户为这一组设置提案选的实现方式 |
| 2026-12-16 | 改动地图删去 `Package.swift` 一行 | 宏提案已让 `UIFoundationSettings` 依赖 `OSToolbox`，日志器也已有 `SettingsStoreLogging` |
| 2026-12-16 | 安静期用 `DispatchTimeInterval`，不用 `Duration` | `Duration` 要 iOS 16，而 `FileSystemSettingsStorage` 没有可用性标注（包的 iOS 下限是 13）；监听器本来就跑在 `DispatchQueue` 上 |
| 2026-12-16 | `@Loggable` 直接贴在监听器类上 | 它没有可用性标注，不会和宏生成成员的 macOS 11 标注冲突，不需要 `SettingsStoreLogging` 那样的协议 |
| 2026-12-16 | 没读到数据时用当时的值记分支基准 | 基准为空时，下一次正常的外部写入会因每个分支都「改过」而被默认值盖掉 |
| 2026-12-16 | 读不懂的字节也记进 `lastPersistedData` | 文件被改回同样读不懂的内容时不必再报一次；改成能读的内容照常回读并恢复保存 |
| 2026-12-16 | 整体采纳时取消已排好的自动保存；store 的 `deinit` 取消监听任务 | 被覆盖的本机改动已不在，那次保存只会原样写回外部值；只靠 `[weak self]` 时任务一直等在流上，监听不会结束 |
| 2026-12-16 | 两边改成同一个值的分支不再写盘 | 否则两个进程会为同一个值来回重写 |
| 2026-12-16 | 标了 `@PersistenceIgnored` 却仍参与编码的属性不参与合并 | 它本来就不被跟踪；这种写法的后果在使用指南里写明，建议从编码里一并排除 |
| 2026-12-16 | 写前读到读不懂的内容时暂停保存并抛 `storedDataNotLoaded` | 与 `load()` 失败时保护读不懂数据的规则一致，不把它覆盖掉 |
| 2026-12-16 | 回读与写前读取共用 `readBackAndMerge()` | 两处的合并规则必须一致 |
| 2026-12-16 | `AGENTS.md` 的 Settings 一行补上「没有属性表时外部改动整体替换」 | 那一行列的是会悄悄出错的陷阱，这一条正是 |
| 2026-12-16 | 保存暂停期间文件被删就恢复保存 | 自审第 1 轮：否则这一会话之后的改动都不落盘；文件没了，就没有要保护的数据 |
| 2026-12-16 | 异步写入期间发生的合并在写完后再排一次保存 | 自审第 1 轮：否则合并进来的分支要等下一次无关的保存才写回，磁盘一直停在本进程的旧值 |
| 2026-12-16 | 合并后要不要写盘看整个模型的编码 | 自审第 2 轮：只看属性表会丢掉表外属性的改动；修复时又发现只比「和外部值不同」会让两个进程为表外属性互写，所以加上「本机自上次读写以来确实改过」的条件 |
| 2026-12-16 | 第一次读之前先建流 | 自审第 2 轮：读与建监听之间的外部写入原本会漏掉，直到本机第一次保存 |
| 2026-12-16 | 保存暂停时读回与上次相同的可读字节也恢复保存 | 自审第 2 轮：自己的写入盖掉读不懂的内容后，原本会一直停在暂停状态 |
| 2026-12-16 | 之后的 `load()` 读不出东西时保留原基准 | 自审第 3 轮：否则未写盘的本机改动被记成已写盘，下一次外部写入合并时会被悄悄覆盖 |
| 2026-12-16 | 实现完成，待用户看过后收尾 | 6 个落地步骤与 C1、C2 完成；自审三轮，修 5 条一般、10 条建议，4 条判为不修记进已裁决清单 |
| 2026-12-18 | Implemented | 与另外五份设置相关提案一并落地进 `main`，取号 0049。配套文档：使用指南「External changes」一节，不另写实现说明；新术语「设置分支」「持久化基准」登记进术语表。 |
