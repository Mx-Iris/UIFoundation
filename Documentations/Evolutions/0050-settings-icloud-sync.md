# 0050 - 设置分支经 iCloud 键值存储在设备间同步

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-16
- **最后更新**: 2026-12-18
- **所属愿景**: 无
- **关联提案**: [0048 用宏生成设置模型的持久化观察](0048-settings-model-macro.md)（属性表与宏，本提案在其上加同步标记）、[0049 设置文件被外部改动时自动回读](0049-settings-external-change-reload.md)（基准与逐分支合并，本提案复用）、[0042 设置存储覆盖全部平台](0042-settings-store-on-all-platforms.md)、[0052 设置的 iCloud 同步改由用户在开关里决定](0052-settings-icloud-sync-toggle.md)（之后的提案：同步改由终端用户打开）
- **实现分支 / PR**: `feature/settings-icloud-sync`（叠在 `feature/settings-external-change-reload` 上）
- **配套文档**: 使用指南 [`SettingsWindow.md`](../SettingsWindow.md) 的「iCloud synchronization」一节
- **网页版**: 同目录同名的 `.html`

## 摘要

宿主给想跨设备同步的设置分支标上 `@CloudSynchronized`，创建 `SettingsStore` 时打开 iCloud 同步。这些分支各占 iCloud 键值存储（`NSUbiquitousKeyValueStore`）里的一个键：本机改动保存后自动上传，别的设备的改动自动合并进来并写进本机文件。没标的分支（窗口状态这类只属于本机的设置）不动。本机文件仍是启动时读取的那份，离线照常工作。

## 动机

**设置现在只存在本机。** `SettingsStore` 只读写一个 `SettingsStorage`，默认是 Application Support 下的 JSON 文件（`Sources/UIFoundationSettings/SettingsStorage.swift`），没有任何跨设备的通道。同一个用户在两台 Mac 上用同一个 App，或者同一个 App 有 Mac 版和 iOS 版（模型层在 0042 之后覆盖了全部平台），每台设备上的设置都得各调一遍。

**不是所有设置都该同步。** XCOrganizer 的设置模型里有 `windowState` 分支（`XCOrganizerPackage/Sources/XCOrganizerAppCore/Settings/Settings.swift`），窗口位置、侧边栏宽度这些只对本机有意义，同步到另一台屏幕不同的设备上反而有害。所以同步必须能按分支挑选；用户定的是「只同步标注过的分支」。

**同类框架都提供了。** sindresorhus/Defaults 的 README 列着「iCloud support: Automatically synchronize data between devices」；fatbobman/ObservableDefaults 用 `@ObservableCloud` 把 `@Observable` 模型的属性接到 `NSUbiquitousKeyValueStore`。

## 前期调研

- **`NSUbiquitousKeyValueStore` 的规则**（Apple 文档 `https://developer.apple.com/documentation/foundation/nsubiquitouskeyvaluestore`，2026-12-16 查）：
  - 平台：macOS 10.7、iOS 5、Mac Catalyst 13.1、tvOS 9、watchOS 9、visionOS 1 起可用，都低于本模块的系统要求（macOS 14 / iOS 17 / tvOS 17 / watchOS 10 / visionOS 1）。
  - 每个 App 只有一个实例，从 `NSUbiquitousKeyValueStore.default` 取，不要子类化。
  - 值必须是 property list 类型，其他类型先归档成 `Data`。
  - 限制：最多 1024 个键；所有值合计 1 MB；单个值最大 1 MB；键最长 128 个 UTF-16 字符，**超长会直接抛出异常**；写入超出配额时，系统以 `NSUbiquitousKeyValueStoreQuotaViolationChange` 为原因发 `didChangeExternallyNotification`，这次写入不生效。
  - 写入先进内存，之后异步落盘、上传；设备没登录 Apple 账号时改动只留在本机，登录后再和服务器对账。
  - 别的设备改了值，系统发 `didChangeExternallyNotification`，`userInfo` 里有 `NSUbiquitousKeyValueStoreChangeReasonKey`（`ServerChange` / `InitialSyncChange` / `QuotaViolationChange` / `AccountChange`）和 `NSUbiquitousKeyValueStoreChangedKeysKey`。
  - `synchronize()` 把内存中的键值和 iCloud 中的同步，启动时调用一次。
  - 文档注明要申请 `com.apple.developer.ubiquity-kvstore-identifier` 权限，并说要经 App Store 或 Mac App Store 分发。
- **Developer ID 分发也能用**：Apple 的 macOS 能力支持表（`https://developer.apple.com/help/account/reference/supported-capabilities-macos`，2026-12-16 查）里「iCloud: iCloud key-value storage」一行，ADP 和 Developer ID 两列都支持，免费的 Apple Developer 账号不支持。所以 Developer ID 分发的 Mac App 带上含这项权限的 provisioning profile 就能用。类文档里那句只提 App Store 的说明比这张表旧，以表为准。
- **现状代码**
  - 属性表、宏、基准（`persistedBaseline`）与逐分支合并分别来自两份关联提案；本提案不重复设计，只在它们之上加同步。
  - `SettingsStore` 的保存在自动保存任务里（`SettingsStore.swift:246`），以及两个 `save()` 重载里。
- **测试环境**：`swift test` 的测试进程没有任何权限，不能用真的 `NSUbiquitousKeyValueStore` 验证同步，只能用替身。真实的跨设备同步只能用带权限的签名构建，在两台登录了同一个 Apple 账号的设备上验证。

## 提议方案

1. **同步标记 `@CloudSynchronized`**：标在设置模型的分支属性上，是一个展开为空的标记，由 `@SettingsModel` 读取，在属性表对应的项里记下「要同步」。同一个属性同时标了 `@PersistenceIgnored` 时，宏报错：不持久化的东西没法同步。手写属性表的模型，在 `PersistedProperty` 的构造器里传 `isCloudSynchronized: true`。
2. **打开同步**：`SettingsStore` 的构造器新增参数 `cloudSynchronization`，默认 `.disabled`。打开时写 `.keyValueStore()`，可以传入具体的 `NSUbiquitousKeyValueStore` 和键前缀，默认分别是 `.default` 和「模型类型名 + `.`」（例如 `Settings.appearance`）。前缀带上类型名，一个 App 有几个设置模型时键不会撞；代价是改了模型类型名，旧的云端键就作废了，和窗口位置的自动保存名一样，使用指南写明。
3. **键的校验**：store 构造时逐个检查同步分支的键。超过 128 个 UTF-16 字符就 `preconditionFailure`：系统遇到这种键会直接抛异常，这是程序员的错误，越早暴露越好。打开了同步但属性表里一个同步分支都没有时，`#log(.fault)` 报一次，比如忘了贴宏，或者忘了标记。
4. **本机文件仍是启动时的依据。** 同步在第一次 `load()` 成功或得到 `.noStoredData` 之后启动；`load()` 失败、保存被暂停期间不启动，等保存恢复后再启动，否则采纳下来的云端值也存不进本机。启动时：注册 `didChangeExternallyNotification`，调用 `synchronize()`，然后做一次全量对账（第 7 条）。同步启动之后，每次读到新内容的 `load()` 也做一次全量对账，并丢掉内存里已不再持有的「采纳待写盘」记录，免得之后把文件里的旧值传上去。
5. **上传**：某个同步分支的本机值「落定」之后（且内存值等于已写盘的值，正在等写盘的分支先不上传），它的编码和上次上传或下载的值不同，就 `set(_:forKey:)` 写进键值存储，系统负责之后的上传。上传的是已经写进文件的那份值（store 的分支基准），不是内存里的当前值：异步写盘期间的新编辑、合并时保留的本机未写分支，都要等写盘后才上传。第一次 `load()` 之前的保存不上传，留给启动时的对账。落定指自动保存或 `save()` 成功写盘，或者外部改动回读合并之后。同步版本的 `save()`（退出时刷写）上传之后再调用一次 `synchronize()`，尽量在进程结束前让改动落盘。编码超过 1 MB（1,048,576 字节，`SyncedDefaults` 的 `maximumDataLengthPerKey` 返回 `0x100000`）的分支不上传，每个分支每次运行记一次 fault 日志；正好等于上限照常上传。系统自己报配额超限时也记 fault 日志。
6. **下载与合并**：收到 `didChangeExternallyNotification` 后，先切到主线程处理：
   - `ServerChange`：对 `ChangedKeys` 里属于同步分支的键逐个处理（`InitialSyncChange` 与 `AccountChange` 一样做全量对账，见下一条与第 7 条）。解码云端数据；本机这个分支改过、还没写盘（编码和基准不同），就保留本机值，它写盘后会上传，服务器上后写的一方赢；否则写进当前对象。采纳的值要写进本机文件，所以这里**不**抑制观察，让它照常触发自动保存。采纳后把「上次上传或下载的值」设成采纳值用本版本重新编码的结果（不存云端原始字节，否则字段不同的两个版本会互相改写），避免把刚下载的值又传回去。采纳的值写盘之前，这个分支不上传文件里的旧基准（`adoptedEncodingsAwaitingWrite`），否则一次外部文件合并或进行中的保存会把旧值传上去盖掉别的设备的改动；判断「本机改过」时，当前编码既不等于基准、也不等于等待写盘的采纳值才算。云端值与本机当前编码相同只做记录，不写进对象。保存暂停期间除配额超限外的变更都先不处理，恢复保存后做一次全量对账。
   - `AccountChange`：换了账号，云端内容整个换了，对所有同步分支做全量对账：云端有这个键就按上一条处理，没有就上传本机值。
   - `QuotaViolationChange`：记 fault 日志，不做别的。
   - 原因值不认识或缺少原因键：当作一次全量对账（第 7 条）。对账可重复执行，Apple 以后加的原因多半也意味着值变了，丢掉反而可能漏掉改动。
   - 云端数据解码失败（多半是新版本 App 写的、这一版读不懂的格式）：跳过这个键，记日志，并且这次运行期间不再上传这个分支，免得把新格式的数据换回旧格式。这与本机读不懂设置文件时暂停保存是同一个原则。本机改过、还没写盘的分支也要试解码云端值（`PersistedProperty.canDecode`，只判断不赋值），读不懂同样标记。之后只要见到这个分支能解码的云端值（采纳、相同，或因本机未写盘的改动而没采纳），或者全量对账时云端已没有这个键，就解除标记：挡上传的理由是保护读不懂的云端值，它没了，理由也就没了。
7. **全量对账**（启动、换账号、首次下载 `InitialSyncChange`、不认识的原因时）：云端有这个键，就按第 6 条逐键处理（相等时解除「读不懂」标记，比较对象是内存值与等待写盘的采纳值）；云端没有这个键，只有本机基准真的来自磁盘（读到了能解码的文件、写过盘或合并过）、并且内存值等于已写盘的值时才上传本机值（内存已超前于文件的，清掉记录，等它自己写盘后上传），否则把默认值记成已同步、不上传，等用户真改了再传。也就是说，第一次在一台已有自定义设置的设备上打开同步时，云端已有的值优先；新设备不会把默认值传上去盖掉别的设备。使用指南写明这一点。
8. **测试注入**：内部定义一个最小的键值存储协议（读、写、`synchronize()`、变更通知），`NSUbiquitousKeyValueStore` 遵循它，测试里用内存替身。对外的 `keyValueStore(_:keyPrefix:)` 只接受 `NSUbiquitousKeyValueStore`，不公开这个协议，公开接口保持最小。

### 非目标

- **同步整个模型或未标注的分支**：用户定为只同步标注过的分支，本机状态默认不动。
- **CloudKit 或 iCloud Drive 文件同步**：设置体量小、结构简单，键值存储正合适，而且不需要额外的容器配置。
- **分支内部的字段级合并**：粒度是顶层分支，同一分支两台设备同时改，服务器上后写的赢。
- **冲突提示界面**：理由同外部回读提案。
- **在示例 App 里打开同步**：示例 App 以 `CODE_SIGNING_ALLOWED=NO` 构建，带不了权限；改用测试替身验证逻辑，真实同步交给带签名的下游 App 验证。
- **把 `UIFoundationSettingsUI` 的界面状态（选中页、窗口位置）纳入同步**：它们不在设置模型里。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Sources/UIFoundationSettings/SettingsModelMacros.swift` | 修改 | 新增 `@CloudSynchronized` 宏声明 | 同步标记 | 1 |
| `Sources/UIFoundationSettingsMacros/CloudSynchronizedMacro.swift` · `CloudSynchronizedMacro` | 新增 | 展开为空的 peer 宏 | 标记 | 1 |
| `Sources/UIFoundationSettingsMacros/UIFoundationSettingsMacrosPlugin.swift` | 修改 | 注册 `CloudSynchronizedMacro` | 不注册就用不了 | 1 |
| `Sources/UIFoundationSettingsMacros/SettingsModelMacro.swift` · `SettingsModelMacro` | 修改 | 读到 `@CloudSynchronized` 时给表项加 `isCloudSynchronized: true`；与 `@PersistenceIgnored` 同时出现时报错 | 把标记传到属性表 | 1 |
| `Sources/UIFoundationSettingsMacros/SettingsModelDiagnostic.swift` | 修改 | 新增「同时标了 ignored 与 synchronized」的错误 | 诊断 | 1 |
| `Sources/UIFoundationSettings/PersistedProperty.swift` · `PersistedProperty` | 修改 | 构造器新增 `isCloudSynchronized: Bool = false`，公开只读属性 `isCloudSynchronized` | 表项带同步标记 | 1 |
| `Tests/UIFoundationSettingsMacrosTests/SettingsModelMacroTests.swift` | 修改 | 同步标记的展开与诊断 | 宏的契约 | 1 |
| `Sources/UIFoundationSettings/SettingsCloudSynchronization.swift` · `SettingsCloudSynchronization` | 新增 | 公开配置：`.disabled`、`.keyValueStore(_:keyPrefix:)` | 打开同步的入口 | 2 |
| `Sources/UIFoundationSettings/CloudKeyValueStore.swift` · `CloudKeyValueStore` | 新增 | internal 协议：`data(forKey:)`、`set(_:forKey:)`、`synchronize()`、变更通知的异步序列；`NSUbiquitousKeyValueStore` 遵循它 | 测试注入 | 2 |
| `Sources/UIFoundationSettings/SettingsCloudSynchronizer.swift` · `SettingsCloudSynchronizer` | 新增 | internal、`@MainActor`：键的计算与校验、全量对账、上传、处理通知、记住上次上传或下载的值、读不懂的键 | 同步逻辑本体 | 3、4、5 |
| `Sources/UIFoundationSettings/SettingsStore.swift` · `SettingsStore` | 修改 | 构造器新增 `cloudSynchronization` 参数；持有同步器；`load()` 之后、恢复保存后启动它；写盘成功、回读合并后通知它 | 接入点 | 3、4 |
| `Tests/UIFoundationTests/Settings/SettingsCloudSynchronizerTests.swift` | 新增 | 内存替身驱动的上传、下载、对账、账号切换、坏数据、配额、键长度 | 同步的契约 | 3、4、5 |
| `Tests/UIFoundationTests/Settings/InMemoryCloudKeyValueStore.swift` | 新增 | 测试替身：内存字典 + 可以手动发的变更事件 | 测试支持 | 3 |
| `Tests/UIFoundationTests/Settings/SettingsCloudSynchronizationTests.swift` | 新增 | 配置类型、默认前缀、`userInfo` 解析与变更流转发 | 第 2 步的契约 | 2 |
| `Tests/UIFoundationTests/Settings/SettingsCloudSynchronizationTwoDeviceTests.swift` | 新增 | 两台设备共用一个模拟 iCloud 的替身，验证收敛 | 检查点 C1 | C1 |
| `Documentations/SettingsWindow.md` | 修改 | 新增一节「iCloud synchronization」：标记、打开方式、权限与 provisioning profile、键名与改类型名的后果、首次打开时云端优先、限制 | 使用指南与行为同批改 | 6 |
| `AgentPlugins/uifoundation/skills/uifoundation-settings-layer/SKILL.md` | 修改 | 增加「跨设备同步」一段：何时标 `@CloudSynchronized`、哪些分支不该标、要哪项权限 | skill 描述的公开 API 变了 | 6 |
| `AgentPlugins/uifoundation/.claude-plugin/plugin.json`、`.codex-plugin/plugin.json` | 修改 | `version` 1.8.0 → 1.9.0 | 插件只在版本号变化时更新 | 6 |
| `Documentations/README.md`、`AGENTS.md` 的 Settings 一行 | 修改 | 文档索引补同步说明；项目索引补「没有权限时同步悄悄不发生」 | 索引与指南一致；这是会悄悄出错的陷阱 | 6 |

## 架构图

改了什么：

```text
  @SettingsModel macro
    reads  @PersistenceIgnored
+   reads  @CloudSynchronized        → PersistedProperty(…, isCloudSynchronized: true)
  PersistedProperty<Model>
    name
+   isCloudSynchronized
  SettingsStore<Value>
    init(defaultValue:storage:autoSaveDelay:
+        cloudSynchronization: SettingsCloudSynchronization = .disabled)
+   cloudSynchronizer: SettingsCloudSynchronizer<Value>?
+ SettingsCloudSynchronization        .disabled | .keyValueStore(_:keyPrefix:)
+ SettingsCloudSynchronizer<Value>    @MainActor
+   ├── synchronizedBranches: [SynchronizedBranch]   property + key "<prefix><propertyName>"
+   ├── lastSynchronizedEncodings: [propertyName: Data]   last uploaded or downloaded
+   ├── adoptedEncodingsAwaitingWrite: [propertyName: Data]
+   ├── unreadableBranchNames: Set<String>         not uploaded until a decodable cloud value is seen
+   └── keyValueStore: any CloudKeyValueStore
+ CloudKeyValueStore (internal protocol)
+   ├── NSUbiquitousKeyValueStore      (production)
+   └── InMemoryCloudKeyValueStore     (tests)
```

数据流：

```text
launch
  SettingsStore.load()  ─▶ .loaded / .noStoredData           (not while saving is suspended)
    └─▶ synchronizer.start(store:)
          ├── observe didChangeExternallyNotification
          ├── keyValueStore.synchronize()
          └── reconcileEveryBranch()
                for each synchronized branch:
                  cloud has a value → adoptCloudValue(_:for:)   (same rules as a ServerChange key)
                  cloud missing     → baseline came from storage and memory == settled ?
                                        yes → upload the settled value
                                        no  → record defaults as synchronized / wait for its own write

local edit
  appearance.usesLargeText = true
    └─▶ auto-save writes Settings.json
          └─▶ synchronizer.branchesDidSettle()
                settled == memory and settled != lastSynchronizedEncodings ? → keyValueStore.set(data, forKey: "Settings.appearance")

other device
  didChangeExternallyNotification
    └─▶ main actor: synchronizer.handleExternalChange(_:)
          ServerChange (changed keys) → adoptCloudValue(_:for:) per key
                decode fails      → skip, mark unreadable, log
                locally dirty     → keep local (uploads after its save); record the cloud value
                else              → copy into value → auto-save to file; lastSynchronizedEncodings = re-encoded adoption
          InitialSyncChange / AccountChange / unrecognized → reconcileEveryBranch()
          QuotaViolationChange → fault log
          saving suspended → defer; reconcile when saving resumes
```

## 界面原型图

无：本提案只改模型层。设置页面不需要知道哪些分支在同步，被采纳的值经由观察自然刷新。

## 详细设计

公开 API：

```swift
/// Marks a branch of a settings model for synchronization through iCloud
/// key-value storage. Read by ``SettingsModel()``; expands to nothing.
@attached(peer)
public macro CloudSynchronized() = #externalMacro(module: "UIFoundationSettingsMacros", type: "CloudSynchronizedMacro")

// PersistedProperty, as the macro proposal declares it, gains one stored
// property and one defaulted initializer parameter:
public struct PersistedProperty<Model: SettingsModel> {
    public let name: String

    /// Whether the store synchronizes this branch through iCloud when the
    /// store's ``SettingsCloudSynchronization`` is enabled.
    public let isCloudSynchronized: Bool

    public init<Value: Codable>(
        _ keyPath: ReferenceWritableKeyPath<Model, Value>,
        name: String,
        isCloudSynchronized: Bool = false
    )
}

/// Whether, and through what, a ``SettingsStore`` synchronizes the branches
/// marked ``CloudSynchronized()`` between a person's devices.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
public struct SettingsCloudSynchronization {
    /// Nothing leaves this device. The default.
    ///
    /// Computed rather than stored: the value can hold an
    /// `NSUbiquitousKeyValueStore`, so a stored static would be shared
    /// non-`Sendable` state.
    public static var disabled: SettingsCloudSynchronization { get }

    /// One key per synchronized branch in iCloud key-value storage.
    ///
    /// Needs the `com.apple.developer.ubiquity-kvstore-identifier` entitlement;
    /// a Developer ID app needs a provisioning profile that carries it.
    ///
    /// - Parameters:
    ///   - keyValueStore: Defaults to the app's only store.
    ///   - keyPrefix: Put before each branch's name to form its key. `nil`
    ///     uses the model's type name and a period, as in `Settings.appearance`.
    @MainActor
    public static func keyValueStore(
        _ keyValueStore: NSUbiquitousKeyValueStore = .default,
        keyPrefix: String? = nil
    ) -> SettingsCloudSynchronization
}

// SettingsStore's designated initializer, in the class body, gains a
// defaulted parameter:
public init(
    defaultValue: Value,
    storage: any SettingsStorage,
    autoSaveDelay: Duration = .seconds(1),
    cloudSynchronization: SettingsCloudSynchronization = .disabled
)
```

现有的三参数构造器就地加上这个带默认值的参数，调用点不用改。

宿主写法：

```swift
@Observable
@Codable
@SettingsModel
final class Settings: PersistentSettings {
    @CloudSynchronized @Default(Appearance.default) var appearance: Appearance = .default
    @CloudSynchronized @Default(General.default) var general: General = .default
    @Default(WindowState.default) var windowState: WindowState = .default      // this Mac only

    @MainActor
    static let store = SettingsStore(
        defaultValue: Settings(),
        storage: FileSystemSettingsStorage(applicationDirectoryName: "MyApp"),
        cloudSynchronization: .keyValueStore()
    )
}
```

内部协议与同步器：

```swift
protocol CloudKeyValueStore: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ data: Data?, forKey key: String)
    @discardableResult func synchronize() -> Bool
    /// Each element: why it changed, and which keys.
    func makeExternalChangeStream() -> AsyncStream<CloudKeyValueStoreChange>
}

struct CloudKeyValueStoreChange: Sendable {
    enum Reason: Sendable, Equatable { case serverChange, initialSyncChange, quotaViolation, accountChange, unrecognized(rawValue: Int?) }
    var reason: Reason
    var changedKeys: [String]
}

@MainActor
final class SettingsCloudSynchronizer<Value: SettingsModel> {
    init(keyValueStore: any CloudKeyValueStore, keyPrefix: String, properties: [PersistedProperty<Value>])
    func start(store: SettingsStore<Value>)
    func branchesDidSettle()                         // after a write to disk or a reload merge; uploads from store.persistedBaseline
    func synchronizeIfStarted()                      // the synchronous save() calls it after branchesDidSettle()
}
```

- `NSUbiquitousKeyValueStore` 遵循 `CloudKeyValueStore` 时，用 `NotificationCenter.default.notifications(named: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: nil)` 转出变更流，按发送者的 `ObjectIdentifier` 过滤（`NSUbiquitousKeyValueStore` 不是 `Sendable`，不能交给 `object:`）；原因和键由 `CloudKeyValueStoreChange.init(userInfo:)` 从 `userInfo` 的两个键读出，转发逻辑是可测的 `externalChanges(postedBy:to:)`。
- 判断「本机改过」用外部回读提案里的 `persistedBaseline`（同一个 store 持有），规则相同。
- `keyPrefix` 为 `nil` 时用 `String(describing: Value.self) + "."`。
- 编码用属性表的 `encodedValue`（带 `.sortedKeys`），解码写回用 `decodeValue`，两者都来自宏提案。

## 影响

### 源码兼容性（source compatibility）

纯新增。`SettingsStore` 的构造器多了一个带默认值的参数；`PersistedProperty` 的构造器多了一个带默认值的参数。新增的顶层名字：`CloudSynchronized`、`SettingsCloudSynchronization`。

### 下游影响

- 本仓库：`UIFoundationSettings`、`UIFoundationSettingsMacros`；`UIFoundationSettingsUI` 无需改动。
- 下游仓库：LyricsX、XCOrganizer、HerdrSidecar、ReverseEngineeringToolbox 不打开同步就没有任何变化。想打开的需要三件事：迁移到 `@SettingsModel`、给要同步的分支加标记、给 App 加 iCloud 键值存储权限（Developer ID 分发的还要带上含这项权限的 provisioning profile）。

### 文档与示例（条件项）

发版说明加一句：「标了 `@CloudSynchronized` 的设置分支可以经 iCloud 在设备间同步」。

## 落地步骤

1. **同步标记进属性表**（已完成） —— 改动地图第 1–6 行
   - 依赖：宏提案全部落地
   - 行为：`cloudSynchronizedMarksTheTableEntry`；`unmarkedBranchIsNotSynchronized`；`ignoredAndSynchronizedTogetherIsAnError`；`handBuiltEntryCanBeSynchronized`；`synchronizedPropertyInsideIfConfigStillWarns`；`compiledTableCarriesTheSynchronizationMark`
   - 验收：`swift test --traits Settings --filter SettingsModelMacroTests` 与 `--filter PersistedPropertyTests` 退出码 0（只有单元测试）
   - 证据：先写测试时本机 `--build-tests` 退出码 1（`cannot find 'CloudSynchronizedMacro' in scope`）。
     MacBook 上 `--filter "SettingsModelMacroTests|PersistedPropertyTests|SettingsModelMacroBehaviorTests"` → 退出码 0，`17 tests in 1 suite passed`、`12 tests in 2 suites passed`。

2. **配置类型与内部协议**（已完成） —— 第 7、8 行
   - 依赖：步骤 1
   - 行为：`disabledIsTheDefault`；`defaultKeyPrefixIsTheModelTypeName`；`ubiquitousStoreConformsToCloudKeyValueStore`；`changeReadsReasonAndKeysFromUserInfo`；`changeWithAnUnknownReasonIsDeliveredAsUnrecognized`；`changeWithoutAReasonIsDeliveredAsUnrecognized`；`externalChangeStreamRelaysEveryChangeTheObservedObjectPosts`
   - 验收：`swift build --traits Settings` 退出码 0；上述测试通过（只有单元测试）
   - 证据：先写测试时本机 `--build-tests` 退出码 1（`cannot find type 'CloudKeyValueStoreChange' in scope`）；`UIFoundationSettings` 对 iOS 17 模拟器交叉编译退出码 0。
     MacBook 上 `--filter SettingsCloudSynchronizationTests` → 退出码 0，`✔ Test run with 9 tests in 1 suite passed`。

3. **启动与上传**（已完成） —— 第 9–12 行
   - 依赖：步骤 2；外部回读提案的步骤 3（基准）
   - 行为：`synchronizationStartsAfterASuccessfulLoad`；`synchronizationWaitsWhileSavingIsSuspended`；`missingCloudKeyUploadsTheLocalValue`；`savedChangeUploadsOnlyChangedBranches`；`unmarkedBranchIsNeverUploaded`；`terminationFlushSynchronizesAfterUploading`；`tooLongKeyStopsAtConstruction`；`enabledWithoutSynchronizedBranchesLogsOnce`；`synchronousLoadStartsSynchronization`；`keyLengthLimitCountsUTF16CodeUnits`；`keyAtTheLimitConstructs`；`saveBeforeLoadUploadsNothing`；`branchAdoptedFromAnExternalFileChangeIsUploaded`（原列在第 4 步，这一步已实现）
   - 验收：`swift test --traits Settings --filter SettingsCloudSynchronizerTests` 退出码 0（只有单元测试，用内存替身）
   - 证据：先写测试时本机 `--build-tests` 退出码 1（`extra argument 'cloudSynchronization' in call`）。
     MacBook 上 `--filter "SettingsCloudSynchronizerTests|SettingsCloudSynchronizationTests|SettingsStoreExternalChangeTests|SettingsStoreTests"` 连跑 3 次退出码 0，`✔ Test run with 80 tests in 5 suites passed`；键超长由 exit test 证明进程终止。

4. **下载与合并**（已完成） —— 第 9–12 行
   - 依赖：步骤 3；外部回读提案的步骤 4（逐分支合并）
   - 行为：`serverChangeAdoptsACleanBranchAndSavesItLocally`；`serverChangeKeepsADirtyBranch`；`adoptedValueIsNotUploadedBack`；`initialSyncChangeReconcilesEveryBranch`；`accountChangeReconcilesAndUploadsMissingKeys`；`unrecognizedReasonReconcilesEveryBranch`；`startReconcileAdoptsADifferingCloudValue`；`secondServerChangeBeforeTheSaveIsAdopted`；`externalFileChangeWhileAnAdoptionAwaitsItsWriteUploadsNothingStale`；`serverChangeWhileSavingIsSuspendedWaitsForResumption`；`revertedLocalEditAfterAKeptCloudChangeIsUploaded`；`editAfterAnAdoptionDoesNotUploadTheFilesOlderValueOnAReload`；`reconcileWithAnEqualCloudValueClearsTheUnreadableMark`；`reconcileSeesARevertWhileAnAdoptionAwaitsItsWrite`；`newDeviceDoesNotUploadDefaultsAtStart`；`deviceWithAStoredFileUploadsMissingKeysAtStart`；`decodableCloudValueClearsTheMarkEvenWhenTheLocalChangeIsKept`；`reconcileDoesNotUploadAnOlderFileValueForAMissingKeyWhileAnEditIsUnwritten`；`reconcileDoesNotUploadThePreAdoptionValueForAMissingKeyWhileTheAdoptionIsUnwritten`；`laterLoadAfterAnAdoptionDoesNotUploadTheFilesOlderValue`（自审补充）（`branchAdoptedFromAnExternalFileChangeIsUploaded` 已在第 3 步完成）
   - 验收：同上过滤器，退出码 0（只有单元测试）
   - 证据：只有测试时 MacBook 上退出码 1（`89 tests in 5 suites failed … with 32 issues`，10 个新测试全部失败）；反例（去掉「采纳后等写盘」的守卫）让两条竞态测试失败，随后 revert。
     实现后同一过滤器连跑 3 次退出码 0，`✔ Test run with 89 tests in 5 suites passed`。

5. **出错与限制**（已完成） —— 第 9、11 行
   - 依赖：步骤 4
   - 行为：`undecodableCloudValueIsSkippedAndNeverOverwritten`；`quotaViolationIsLogged`；`branchOverOneMegabyteIsNotUploaded`；`dirtyBranchMeetingAnUndecodableCloudValueIsNotUploaded`；`dirtyBranchMeetingADecodableCloudValueIsNotMarked`；`canDecodeChecksWithoutAssigning`
   - 验收：同上过滤器，退出码 0（只有单元测试）
   - 证据：只有测试时 MacBook 上退出码 1（`92 tests in 5 suites failed … with 19 issues`；补本机改过分支那条时 `101 tests in 6 suites failed … with 5 issues`），失败的都只是新测试。
     实现后同一组过滤器连跑 3 次退出码 0，`✔ Test run with 101 tests in 6 suites passed`。

C1. **检查点：两台设备经同一个键值存储收敛**（已完成） —— 依赖：步骤 3–5
   - 验收：一个测试里建两个 store（各自的临时文件），共用一个内存替身，替身把一方写入的键以 `ServerChange` 通知另一方：A 改 `appearance`、B 改 `general`，都保存后 → 两个 store 内存和文件里的两个分支都一致；没标记的 `windowState` 各自保留
   - 证据：测试 `SettingsCloudSynchronizationTwoDeviceTests.twoDevicesConvergeThroughOneKeyValueStore`（两台设备各有真文件，共用一个模拟 iCloud 的替身，一方写入以 `serverChange` 通知另一方）。反例（永不采纳云端值）让它超时失败，随后 revert。
     MacBook 上连跑 4 次退出码 0：两边内存与文件都含 `appearance`、`general` 两处改动，`windowState` 各自保留。

6. **使用指南与插件 skill**（已完成） —— 第 13–15 行
   - 依赖：C1
   - 行为：`guideDocumentsICloudSynchronization`（文档层面的事实，由下面的验收证明，没有同名测试）
   - 验收：`rg -n "iCloud synchronization" Documentations/SettingsWindow.md` 有结果；两个 `plugin.json` 版本号一致且已增加
   - 证据：`rg -n "iCloud synchronization" Documentations/SettingsWindow.md` 有结果（写下时 3 行；自审修文档后为 7 行）；两个 `plugin.json` 都是 1.9.0，均能按 JSON 解析。

C2. **检查点：全 trait 构建、整套设置测试、真实同步**（自动部分已完成） —— 依赖：步骤 1–6
   - 验收：全 trait `swift build` 退出码 0；`swift test --traits Settings --filter Settings` 退出码 0 并有汇总行（测试按项目约定放到 MacBook 上跑）。真实跨设备同步：要你看：在一个下游 App 里打开同步、带权限签名，两台登录同一 Apple 账号的 Mac 上各开一份，在一台改一个标了标记的设置，几十秒内另一台的设置窗口里跟着变，没标记的设置不变
   - 证据：本机全 trait `swift build` 退出码 0；MacBook 上 `--filter "Settings|FileSystemChangeMonitorTests"` 退出码 0，`✔ Test run with 194 tests in 21 suites passed`，宏测试 `17 tests in 1 suite passed`（自审三轮的修复之后重跑）。
     真实跨设备同步未做：要你看（带权限的签名构建，两台登录同一 Apple 账号的 Mac）。

## 实测结果

最终验证（自审第 3 轮的修复之后，2026-12-16）：本机全 trait `swift build` 退出码 0；MacBook（macOS 27.2，Xcode 27.2）上 `swift test --traits Settings --filter "Settings|FileSystemChangeMonitorTests"` 退出码 0；`UIFoundationSettings` 对 iOS 17 模拟器交叉编译退出码 0。

| 测试 target | 套件 | 测试数 | 结果 |
|---|---|---|---|
| `UIFoundationTests` | 21 个，含新增的 `SettingsCloudSynchronizerTests`、`SettingsCloudSynchronizationTests`、`SettingsCloudSynchronizationTwoDeviceTests` | 194 | 全部通过 |
| `UIFoundationSettingsMacrosTests` | `SettingsModelMacroTests` | 17 | 全部通过 |

没做的验证：真实的跨设备同步没有做，需要带 `com.apple.developer.ubiquity-kvstore-identifier` 权限的签名构建、两台登录同一 Apple 账号的设备（C2 里的「要你看」）；缺权限时系统是否在 Console 留一行提示没有实测。

## 后续项

- **`@CloudSynchronized` 贴在 `let`、`static` 或计算属性上没有诊断**：这些属性本来就不进属性表，标记不起作用；目前没人这样写，需要时给宏加一条警告。
- **示例 App 演示同步**：需要带权限的签名构建，示例 App 目前不签名；等有固定的开发者账号配置再加。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-16 | Created as Draft | 对比同类框架（Defaults、ObservableDefaults）后，用户新增需求：用 `NSUbiquitousKeyValueStore` 把设置同步到 iCloud |
| 2026-12-16 | 只同步标注过的分支，每个分支一个键 | 用户决定；窗口状态这类本机设置默认不动，分键让两台设备同时改不同分支时互不覆盖 |
| 2026-12-16 | 冲突规则与外部回读一致 | 本机改过、还没写盘的分支保留本机值，其余采纳云端值；两份提案共用一套基准 |
| 2026-12-16 | 本机文件仍是启动依据，同步在载入后启动 | 离线照常工作；读不懂本机文件、保存暂停时不同步，否则采纳的值存不下来 |
| 2026-12-16 | 首次对账时云端优先 | 云端已有的值代表别的设备最近的选择；本机后来的改动会在写盘后上传 |
| 2026-12-16 | 读不懂的云端值本次运行不再上传该分支 | 与本机读不懂文件时暂停保存是同一原则，避免旧版本把新格式换回旧格式 |
| 2026-12-16 | 键前缀默认用模型类型名 | 一个 App 多个设置模型时键不撞；改类型名的后果写进指南 |
| 2026-12-16 | 公开接口只接受 `NSUbiquitousKeyValueStore`，替身协议 internal | 公开面最小；测试经 `@testable` 注入 |
| 2026-12-16 | Developer ID 分发可用 | Apple 能力支持表显示 Developer ID 支持 iCloud key-value storage，以它为准 |
| 2026-12-16 | 可选工序：用了带验收、做小实验，没用独立方案对比 | 用户选择；本提案的技术事实都能从文档查清，没有单独做实验 |
| 2026-12-16 | Accepted | 用户批准，与另外三份设置提案一起认可；实现顺序为宏 → 外部回读 → iCloud，搜索可并行 |
| 2026-12-16 | 叠在 `feature/settings-external-change-reload` 上实现 | 依赖宏提案的属性表与外部回读提案的基准、合并规则；两条分支都已在本地合进 `main`，还没推送 |
| 2026-12-16 | In Progress；实现方式：每步交给 subagent，照提案跑验收 | 用户为这一组设置提案选的实现方式 |
| 2026-12-16 | 同步标记与任一排除标记同时出现时报错，落在 `@CloudSynchronized` 上 | 不持久化的东西没法同步；`#if` 里的冲突也报 |
| 2026-12-16 | 不认识的变更原因当作全量对账，不丢弃 | 对账可重复执行；新原因多半也意味着值变了 |
| 2026-12-16 | 变更流按发送者过滤，不把 store 交给 `object:` | `NSUbiquitousKeyValueStore` 在 27.2 SDK 里不是 `Sendable`；这样切到 Swift 6 模式也没有警告 |
| 2026-12-16 | 上传取 store 的分支基准，不取内存值 | 上传的应是已写进文件的值；异步写盘期间的新编辑与合并时保留的未写分支不该提前出设备 |
| 2026-12-16 | 打开同步但没有同步分支时不创建同步器 | 只报一次 fault；没有属性表的模型也走这条 |
| 2026-12-16 | 「上次交换的值」记重新编码的结果 | 记云端原始字节时，字段不同的两个版本会为同一个值来回改写 |
| 2026-12-16 | 采纳值写盘前不上传该分支的旧基准 | 实现中发现的竞态：外部文件合并或进行中的保存会把文件里的旧值传上去，盖掉别的设备的改动 |
| 2026-12-16 | 保存暂停时先不处理云端变更，恢复后全量对账 | 与「保存暂停时不启动同步」一致：采纳的值此时存不进本机文件 |
| 2026-12-16 | 1 MB 取 1,048,576 字节 | 文档只写 1 megabyte；`SyncedDefaults` 的 `maximumDataLengthPerKey` 返回 `0x100000` |
| 2026-12-16 | 本机改过的分支也试解码云端值，`PersistedProperty` 加只解码不赋值的 `canDecode` | 否则本机改动写盘后会用旧格式把新格式覆盖掉，正是第 5 条要防的情况 |
| 2026-12-16 | `AGENTS.md` 的 Settings 一行补上「没有权限时同步悄悄不发生」 | 那一行列的是会悄悄出错的陷阱 |
| 2026-12-16 | 新设备启动时不上传默认值，并把默认值记成已同步 | 自审第 1 轮：Apple 说明首次下载期间的写入要延后；原方案只是把问题推迟到第一次写盘，修复时改成只上传真正改过的分支 |
| 2026-12-16 | `InitialSyncChange` 做全量对账 | 补做首次下载期间被丢弃的写入，并采纳云端值 |
| 2026-12-16 | 只在内存值等于已写盘的值时上传；保留本机值时记下云端的新值 | 自审第 1 轮：前者防「采纳后又改」时传出文件里的旧值，后者防改回原值后两边永久不一致 |
| 2026-12-16 | 见到能解码的云端值就解除「读不懂」标记 | 自审第 2 轮：本机改动被保留时标记原本不解除，本机后写的值一直不上传，下次启动反被云端旧值盖掉 |
| 2026-12-16 | 对账补传缺失的键也要求内存值等于已写盘的值 | 自审第 2 轮：与平时上传同一规则，免得先传出文件里的旧值 |
| 2026-12-16 | 同步启动后，读到新内容的 `load()` 做一次全量对账 | 自审第 3 轮：否则重新 load 后，挂着的自动保存会把文件里的旧值传上去，盖掉刚采纳的别的设备的值 |
| 2026-12-16 | 缺权限时的说法改为「App 收不到错误，系统可能在 Console 留一行」 | 自审第 3 轮：系统镜像里有对应的提示字符串，不能断言没有日志 |
| 2026-12-16 | 实现完成，待用户看过后收尾 | 6 个落地步骤与 C1、C2 的自动部分完成；自审三轮，修 1 条严重、6 条一般、9 条建议，3 条判为不修记进已裁决清单 |
| 2026-12-18 | Implemented | 与另外五份设置相关提案一并落地进 `main`，取号 0050。配套文档：使用指南「iCloud synchronization」一节，不另写实现说明；新术语「首次对齐」登记进术语表。开启方式在同批落地的 0052 里改为由终端用户在开关里决定。 |
