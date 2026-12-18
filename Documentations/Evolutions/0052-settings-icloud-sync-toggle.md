# 0052 - 设置的 iCloud 同步改由用户在开关里决定

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-16
- **最后更新**: 2026-12-18
- **所属愿景**: 无
- **关联提案**: [0050 设置分支经 iCloud 键值存储在设备间同步](0050-settings-icloud-sync.md)（本提案改它尚未发布的开启方式）、[0051 设置界面搜索](0051-settings-search.md)（开关接入搜索）
- **实现分支 / PR**: `feature/settings-icloud-sync-toggle`（从已在本地合入四份设置提案的 `main` 切出）
- **配套文档**: 使用指南 [`SettingsWindow.md`](../SettingsWindow.md) 的「iCloud synchronization」一节
- **网页版**: 同目录同名的 `.html`

## 摘要

`UIFoundationSettingsUI` 新增一个现成的「Sync with iCloud」开关视图。开发者只做两件事：给要同步的分支标 `@CloudSynchronized`，把开关放进某个设置页。同步默认关闭，由终端用户在每台设备上自己打开或关闭，选择按设备记住；开发者的代码改不了这个开关。打开时，iCloud 上已有的值替换这台设备上的值。

## 动机

**同步现在由开发者一刀切地打开，用户没有选择。** iCloud 同步提案让开发者在创建 store 时传 `cloudSynchronization: .keyValueStore()`，从此这台设备的标记分支一律同步（`Sources/UIFoundationSettings/SettingsStore.swift:203-224`）。终端用户既看不到、也关不掉。而打开同步会让 iCloud 上的值替换本机设置（首次对齐规则，`Documentations/SettingsWindow.md` 第 1135-1140 行），这件事不该在用户不知情时发生。系统与 Apple 自己的 App 都把 iCloud 同步做成用户开关，Xcode 26 的设置里就有一节「Settings Import & Export」带开关。

**每个下游自己做开关，做不好也做不全。** 开关要做三件事：记住每台设备的选择、启动时按选择决定是否同步、运行中打开或关闭。第三件现在根本做不到：`SettingsCloudSynchronizer.start(store:)` 只能调一次，没有停止的办法（`Sources/UIFoundationSettings/SettingsCloudSynchronizer.swift:151`），store 也只在初始化时决定要不要创建它。所以开关和运行时启停都得由库提供。

**现在改没有兼容代价。** iCloud 同步提案只在本机 `main` 上合入、还没推送也没发版，没有下游用过 `.keyValueStore()`。

## 前期调研

- **store 怎么开同步**：`SettingsStore.init` 在配置带键值存储、且模型有标记分支时创建 `SettingsCloudSynchronizer`，否则记一条 fault（`SettingsStore.swift:213-229`）。第一次 `load()` 记下结果后，`startCloudSynchronizationIfReady()` 在保存未暂停时启动它（`SettingsStore.swift:317-342`）。
- **同步器的生命周期**：`start(store:)` 先建外部变更流、再 `synchronize()`、再 `reconcileEveryBranch()`；只能调一次。监听任务只在 `deinit` 里取消（`SettingsCloudSynchronizer.swift:136-164`）。它的状态（已交换的编码、待写盘的采纳值、读不了的分支）都只对一次运行有意义，所以停掉后丢弃、再开时新建，比在原对象上复位简单。
- **首次对齐正好是「以 iCloud 为准」**：`reconcileEveryBranch()` 对 iCloud 有的键走 `adoptCloudValue`，值不同就采纳 iCloud 的，只有本机改过、还没写盘的分支例外；iCloud 缺的键只在本机基准来自真实文件时才上传（`SettingsCloudSynchronizer.swift:259-281`）。新开关打开时新建一个同步器并启动，就是一次首次对齐，正是用户定的规则。
- **`package(set)` 合法**：SE-0386 引入 `package` 访问级别，也能用作 setter 的访问级别。Swift 自己的测试里就有 `public package(set) var publicGetPkg: Int = 2`（`swift/test/Sema/accessibility_package.swift:32`）。`UIFoundationSettings` 与 `UIFoundationSettingsUI` 在同一个包里，所以界面层能拨开关、包外只能读。
- **库的界面文字只有英文**：`Sources/UIFoundationSettingsUI/Resources/Localizable.xcstrings` 源语言 `en`，只有 Back / Done / Forward 三条、没有任何译文；代码里写 `Text("Back", bundle: #bundle, comment: …)`（`SettingsRootView.swift:416`）。
- **搜索怎么接**：搜索条目由页面用 `.searchItems { }` 静态声明（`SettingsPage.swift:100`），控件用 `.settingsSearchTarget(_:)` 标出位置（`SettingsSearchTarget.swift:25`）。条目不能从视图里自动发现，所以库提供一个现成条目，开关自己标位置。
- **SwiftUI 的先例**：带模型类型的视图入口，SwiftUI 写作 `.modelContainer(for: Item.self)`；本库的 `AppSettings` 用 `Root: PersistentSettings` 加类型级 `Root.store` 找到 store（`AppSettings.swift:39-49`）。开关照这两处：参数 `for:` 接模型类型，内部读 `Model.store`。
- **Xcode 的开关不是同步**：截图里 Xcode 写的是「Keep a copy in iCloud — Store a copy of these settings for other devices to import」，是存一份副本、让别的设备手动导入，旁边配「Export… / Import…」。我们做的是实时同步，所以只借它的样子（标题、说明、右侧开关），文案另写。
- **小实验：能不能按 iCloud 登录状态把开关置灰** —— 做法：读 Apple 文档原文，再在 macOS 27.2 的 dyld shared cache 里反编译 `-[NSFileManager ubiquityIdentityToken]` 的调用链（只做静态分析，没有运行探针，也没有本地分支）。结论：**不能**。`ubiquityIdentityToken` 反映的是「这台设备开没开 iCloud 云盘」，不是「键值存储能不能同步」。已登录但关了 iCloud 云盘时它是 `nil`，键值存储却照常工作；没有 CloudKit 容器时 `CKContainer.accountStatus` 也用不了；`synchronize()` 的返回值与账户无关。没找到别的公开信号。证据：
  - 文档原文：「An opaque token that represents the current user's iCloud Drive Documents identity」，并写明 CloudKit 客户端不该拿它判断登录状态。
  - 调用链：`-[NSFileManager ubiquityIdentityToken]`（Foundation）→ `LBCopyUbiquityAccountToken`（CloudDocs）→ XPC `com.apple.bird.token`；守护进程里 `-[BRCXPCTokenClient currentAccountCopyTokenWithBundleID:version:reply:]` 先查 `-[ACAccount(BRAdditions) br_isEnabledForCloudDocs]`，即账户的 iCloud 云盘开关，不满足就回 `nil`。
  - 未登录时的写入，文档原文：「If the device doesn't have an active Apple account, the changes remain only on the current device. When the person signs into their account, the system forwards any changes …」。所以开关打开而设备未登录时不会出错，登录后自动开始同步。
  - macOS 上确定；iOS 27.2 只比对到同一组字符串，推测实现相同。「键值存储与 iCloud 云盘开关无关」只有字符串级证据，属推测。

## 提议方案

1. **开关视图。** `UIFoundationSettingsUI` 新增 `SettingsCloudSynchronizationToggle`：一行 `Toggle`，左边标题「Sync with iCloud」加一行说明，右边开关，放进任何 `SettingsForm` 的 `Section` 即可。它只接受模型类型，自己经 `Model.store` 读写；文字、外观和行为都不提供配置项。
2. **选择按设备记住，默认关闭。** 开关状态存进 `UserDefaults.standard`，键由同步键前缀派生，所以同一 App 的不同模型互不干扰。它本身不进 iCloud：每台设备各自决定。
3. **只有开关能拨。** `SettingsStore` 新增两个属性：`isCloudSynchronizationAvailable`（只读：配置提供了键值存储、且模型至少有一个标记分支）和 `isCloudSynchronizationEnabled`（包外只读、包内可写，用 `public package(set)`）。开发者能读当前状态，但打不开也关不掉。
4. **运行中打开。** 写入选择，新建同步器；`load()` 之后、保存没暂停时立刻启动，否则沿用现有时机等到那时。启动即一次首次对齐：iCloud 有的值替换本机的（本机改过、还没写盘的分支除外），iCloud 缺的键在本机基准来自文件时上传。
5. **运行中关闭。** 写入选择，同步器调一次 `synchronize()` 把已经交给键值存储的写入推出去，取消监听，然后丢弃。本机文件和 iCloud 上的值都不动。之后本机的改动不再上传，别的设备的改动也不再合并进来。再次打开时按第 4 条重新对齐，所以关着期间本机改过的标记分支会被 iCloud 上的值替换（用户定的规则，开关说明里写明）。
6. **`cloudSynchronization:` 改成「经什么同步」。** 默认值从 `.disabled` 改为 `.keyValueStore()`，意思是「提供给用户，经 iCloud 键值存储」；`.disabled` 表示不提供，开关显示为不可用，留给测试与预览。`.keyValueStore(_:keyPrefix:)` 的存储参数改为可选、默认 `nil`，`nil` 表示用户打开时才取 `NSUbiquitousKeyValueStore.default`。这样没打开过同步的 App 完全不碰 iCloud 键值存储。键长检查仍在 store 初始化时做，与开没开无关，过长的键照样在开发时就停住进程。
7. **「没有标记分支」的 fault 挪到开关上。** 默认配置改了以后，store 初始化时再报这条，所有不用 iCloud 的 App 都会挨一条 fault。改为开关第一次出现、而 store 的配置提供了键值存储但没有标记分支时报一次。
8. **只在不可用时置灰。** 配置是 `.disabled` 或没有标记分支时，开关置灰并保持关闭。不按 iCloud 登录状态置灰：没有可靠信号（见前期调研的小实验），而未登录时打开也无害，键值存储把值留在本机、登录后自动同步。说明文字写明需要登录 iCloud。
9. **接入搜索。** 开关自己带 `.settingsSearchTarget(_:)`；库提供 `SettingsSearchItem.cloudSynchronization`，开发者想让它被搜到，就把它加进那一页的 `.searchItems { }`。
10. **示例 App 能看到开关。** 示例的设置模型给 `general`、`appearance`、`editor` 三个分支标 `@CloudSynchronized`，General 页加一节「iCloud」放开关并声明搜索条目。示例以 `CODE_SIGNING_ALLOWED=NO` 构建、没有键值存储权限，拨开不会真的同步，只用来看界面和开关状态。

### 非目标

- **导出 / 导入设置文件**：用户定了只做开关，导入导出是另一项功能。
- **开发者在代码里打开或关闭同步**：用户的要求就是只由开关决定；需要强制同步的 App 不在考虑之内。
- **自定义开关的文字与样式**：先保持统一，有真实需求再开放。
- **打开时弹框让用户选以谁为准**：用户定了以 iCloud 为准。
- **关闭时删除 iCloud 上的数据**：别的设备可能还开着同步，删了会把它们的设置一起抹掉。
- **tvOS 与 watchOS 的开关**：`UIFoundationSettingsUI` 不覆盖这两个平台，它们上的 store 没有入口能打开同步，等于不同步。
- **其他语言的译文**：库的字符串目录现在只有英文，开关的文字随之只有英文。
- **按 iCloud 登录状态置灰或提示**：没有可靠的公开信号，见前期调研的小实验。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Sources/UIFoundationSettings/SettingsCloudSynchronization.swift` · `SettingsCloudSynchronization` | 修改 | 存储参数改可选并延迟取用；内部多带一个选择存储；文档改为「经什么同步、由用户打开」 | 默认配置不能碰 iCloud；测试要能注入选择 | 1 |
| `Sources/UIFoundationSettings/SettingsCloudSynchronizationChoice.swift` · `SettingsCloudSynchronizationChoice` | 新增 | 按设备读写开关状态：`UserDefaults` 版与测试用的内存版 | 记住用户的选择 | 1 |
| `Sources/UIFoundationSettings/SettingsStore.swift` · `SettingsStore` | 修改 | 默认参数改 `.keyValueStore()`；新增 `isCloudSynchronizationAvailable`、`isCloudSynchronizationEnabled`；按选择创建同步器；初始化时只做键长检查；删去初始化里的 fault，新增供开关调用的 package 方法报这条 fault | 核心改动 | 1、2 |
| `Sources/UIFoundationSettings/SettingsCloudSynchronizer.swift` · `SettingsCloudSynchronizer` | 修改 | 新增 `stop()`；键长检查抽成静态方法供 store 在初始化时调用 | 运行中关闭；不开也要查键长 | 1、2 |
| `Sources/UIFoundationSettingsUI/SettingsCloudSynchronizationToggle.swift` · `SettingsCloudSynchronizationToggle` | 新增 | 开关视图：标题、说明、置灰、搜索目标、出现时报 fault | 对外唯一入口 | 3 |
| `Sources/UIFoundationSettingsUI/SettingsSearchItem.swift` · `SettingsSearchItem` | 修改 | 新增静态成员 `cloudSynchronization` | 让开关能被搜到 | 3 |
| `Sources/UIFoundationSettingsUI/Resources/Localizable.xcstrings` | 修改 | 新增开关的标题、说明与搜索条目文字 | 界面文字 | 3 |
| `Tests/UIFoundationTests/Settings/SettingsCloudSynchronizationChoiceTests.swift` | 新增 | 选择的默认值、持久化、可用性、键长检查；运行中打开、关闭、再打开的同步行为 | 步骤 1、2 的测试 | 1、2 |
| `Tests/UIFoundationTests/Settings/SettingsCloudSynchronizationToggleTests.swift` | 新增 | 开关的状态推导、经 binding 启停、fault 与搜索条目 | 步骤 3 的测试 | 3 |
| `Tests/UIFoundationTests/Settings/SettingsCloudSynchronizationTests.swift`、`SettingsCloudSynchronizationTwoDeviceTests.swift`、`SettingsCloudSynchronizerTests.swift` 等现有同步测试 | 修改 | 构造 store 时用内存选择存储并设为已打开 | 同步不再随配置自动开启 | 1 |
| `UIFoundationExample-macOS/UIFoundationExample-macOS/Demos/SettingsDemoViewController.swift` | 修改 | 三个分支标 `@CloudSynchronized`；General 页加「iCloud」一节与搜索条目 | 能看到开关 | 4 |
| `Documentations/SettingsWindow.md` | 修改 | 「iCloud synchronization」一节改写打开方式，补开关、选择存储、关闭与再打开的行为；第 8 节契约同步改 | 指南与行为同批 | 5 |
| `AgentPlugins/uifoundation/skills/uifoundation-settings-layer/SKILL.md`、`AgentPlugins/uifoundation/.claude-plugin/plugin.json`、`AgentPlugins/uifoundation/.codex-plugin/plugin.json` | 修改 | 用法改为「标记分支 + 放开关」；`version` 1.9.0 → 1.10.0 | 下游 agent 的技能随公开 API 变 | 5 |
| `AGENTS.md`（`CLAUDE.md` 是它的链接） | 修改 | Settings 一条里 `.keyValueStore()` 的说法改为由开关打开 | 索引与行为一致 | 5 |
| `Documentations/Evolutions/0050-settings-icloud-sync.md` | 修改 | 「关联提案」加本提案 | 两份互链 | 1 |
| `Documentations/Evolutions/README.md` | 修改 | 新增本提案一行 | 索引 | 1 |

## 架构图

改了什么：

```text
UIFoundationSettingsUI
+ SettingsCloudSynchronizationToggle<Model: PersistentSettings> : View
+     reads   Model.store.isCloudSynchronizationAvailable
+     binds   Model.store.isCloudSynchronizationEnabled          (package setter)
~ SettingsSearchItem
+     static cloudSynchronization
          │
          ▼
UIFoundationSettings
~ SettingsStore<Value>
~     init(..., cloudSynchronization: = .keyValueStore())        (was .disabled)
+     isCloudSynchronizationAvailable: Bool                      (public get)
+     isCloudSynchronizationEnabled: Bool                        (public get, package set)
~     cloudSynchronizer: SettingsCloudSynchronizer<Value>?       (created on enable, dropped on disable)
- init: fault "no branch is marked"                              (moved to the toggle)
~ SettingsCloudSynchronization
~     keyValueStore(_: NSUbiquitousKeyValueStore? = nil, keyPrefix:)   (store resolved on enable)
+     choice: SettingsCloudSynchronizationChoice                 (internal)
+ SettingsCloudSynchronizationChoice                             (internal; UserDefaults or in-memory)
~ SettingsCloudSynchronizer<Value>
+     stop()
```

开关的数据流：

```text
launch
  SettingsStore.init
    → check every key's length (precondition, on or off)
    → choice.isEnabled ? makeCloudSynchronizer() : nil
  store.load()
    → startCloudSynchronizationIfReady()  → synchronizer.start(store:)

person turns the toggle on
  Toggle.isOn = true
    → store.isCloudSynchronizationEnabled = true          (ignored when unavailable)
      → choice.setEnabled(true)
      → makeCloudSynchronizer()                           (NSUbiquitousKeyValueStore.default resolved here)
      → startCloudSynchronizationIfReady()
          → synchronize() + reconcileEveryBranch()        (iCloud values replace local ones)

person turns the toggle off
  Toggle.isOn = false
    → store.isCloudSynchronizationEnabled = false
      → choice.setEnabled(false)
      → synchronizer.stop()  → synchronize(); cancel external change task
      → cloudSynchronizer = nil
```

## 界面原型图

示例 App 的 General 页加一节。开关在可用、不可用两种状态下的样子：

```text
┌─ GeneralSettingsPage : View ──────────────────────────────────────┐
│ SettingsForm (Form, .grouped)                                     │
│ ┌ Section "Startup" ────────────────────────────────────────────┐ │
│ │ …                                                             │ │
│ └───────────────────────────────────────────────────────────────┘ │
│ ┌ Section "Documents" ──────────────────────────────────────────┐ │
│ │ …                                                             │ │
│ └───────────────────────────────────────────────────────────────┘ │
│ + iCloud                                                          │
│ ┌ + Section ────────────────────────────────────────────────────┐ │
│ │ + SettingsCloudSynchronizationToggle<WorkbenchSettings>       │ │
│ │   Sync with iCloud                                   [ ◯━━ ]  │ │
│ │   Keeps these settings the same on your devices signed in     │ │
│ │   to iCloud. Turning it on replaces them with the ones there. │ │
│ └───────────────────────────────────────────────────────────────┘ │
└───────────────────────────────────────────────────────────────────┘

Unavailable (.disabled, or no branch marked): the same row, dimmed, switch off.
```

```text
  GeneralSettingsPage : View
    SettingsForm
      Form (.grouped)
        Section "Startup"
        Section "Documents"
+       Section                       header: "iCloud"
+         SettingsCloudSynchronizationToggle<WorkbenchSettings> : View
+           Toggle                    isOn: WorkbenchSettings.store.isCloudSynchronizationEnabled
+             Text                    "Sync with iCloud"
+             Text                    description
+           .disabled                 !WorkbenchSettings.store.isCloudSynchronizationAvailable
+           .settingsSearchTarget     SettingsSearchItem.cloudSynchronization.id
```

## 详细设计

```swift
// UIFoundationSettings

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
public struct SettingsCloudSynchronization {
    /// The store synchronization would go through; `nil` for `.disabled`.
    /// Called only when the person turns synchronization on.
    let makeCloudKeyValueStore: (@MainActor () -> any CloudKeyValueStore)?
    let keyPrefix: String?
    /// Where this device's on/off choice lives. `nil` means the
    /// `UserDefaults.standard` entry for the resolved key prefix.
    let choice: SettingsCloudSynchronizationChoice?

    /// Nothing is offered: the toggle shows dimmed and off.
    public static var disabled: SettingsCloudSynchronization { get }

    /// Offered to the person through iCloud key-value storage, off until
    /// they turn it on with `SettingsCloudSynchronizationToggle`.
    ///
    /// - Parameter keyValueStore: `nil` uses `NSUbiquitousKeyValueStore.default`,
    ///   read only once synchronization is turned on.
    public static func keyValueStore(
        _ keyValueStore: NSUbiquitousKeyValueStore? = nil,
        keyPrefix: String? = nil
    ) -> SettingsCloudSynchronization
}

/// One device's on/off choice. Not synchronized.
struct SettingsCloudSynchronizationChoice {
    var isEnabled: @MainActor () -> Bool
    var setEnabled: @MainActor (Bool) -> Void

    /// Reads and writes `UserDefaults` under
    /// "UIFoundationSettings.CloudSynchronization." + keyPrefix + "isEnabled",
    /// so `Settings.` becomes "UIFoundationSettings.CloudSynchronization.Settings.isEnabled".
    static func userDefaults(_ defaults: UserDefaults, keyPrefix: String) -> Self
    /// For tests.
    static func inMemory(isEnabled: Bool) -> Self
}

extension SettingsStore {
    public init(
        defaultValue: Value,
        storage: any SettingsStorage,
        autoSaveDelay: Duration = .seconds(1),
        cloudSynchronization: SettingsCloudSynchronization = .keyValueStore()
    )

    /// Whether this store can synchronize at all: configured with a key-value
    /// store, and with at least one branch marked `@CloudSynchronized`.
    public var isCloudSynchronizationAvailable: Bool { get }

    /// Whether the person turned synchronization on for this device. Always
    /// `false` while unavailable. Changed only by `SettingsCloudSynchronizationToggle`.
    public package(set) var isCloudSynchronizationEnabled: Bool { get set }

    /// Logs the "no branch is marked" fault once per store, when the
    /// configuration offers a key-value store but the model marks no branch.
    package func reportUnavailableCloudSynchronizationIfNeeded()
}

extension SettingsCloudSynchronizer {
    /// Pushes what was handed to the key-value store, stops listening and
    /// reads or writes nothing more. The store drops the synchronizer after.
    func stop()

    /// The precondition the initializer runs today, callable without a
    /// synchronizer: the store checks every key while synchronization is off.
    static func checkKeyLengths(keyPrefix: String, properties: [PersistedProperty<Value>])
}

// UIFoundationSettingsUI

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
public struct SettingsCloudSynchronizationToggle<Model: PersistentSettings>: View {
    /// ```swift
    /// Section("iCloud") {
    ///     SettingsCloudSynchronizationToggle(for: Settings.self)
    /// }
    /// ```
    public init(for modelType: Model.Type)
    public var body: some View
}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
extension SettingsSearchItem {
    /// The toggle's search item: title "Sync with iCloud",
    /// id "UIFoundationSettings.cloudSynchronization", keywords "synchronization", "devices".
    public static var cloudSynchronization: SettingsSearchItem { get }
}
```

- **`isCloudSynchronizationEnabled` 的读写**：store 里一个受观察的私有存储属性保存当前值，初始化时从选择存储读出（不可用时恒为 `false`）；公开属性是它的计算包装，所以 SwiftUI 的开关能观察到变化。setter 在值不变或不可用时什么都不做。
- **新建同步器的时机**：初始化时选择为打开就建；setter 打开时建。建好后一律走 `startCloudSynchronizationIfReady()`，它已经处理「还没 load」「保存暂停中」两种等待。
- **开关的文字**（英文，进字符串目录）：标题「Sync with iCloud」；说明「Keeps these settings the same on your devices signed in to iCloud. Turning it on replaces them with the ones there.」；搜索条目的关键词「synchronization」「devices」（标题里的「Sync」「iCloud」已经搜得到）。
- **开关的标签**：`Toggle(isOn:) { Text(title); Text(description) }`，在分组 `Form` 里第二个 `Text` 会显示成副标题。

## 影响

### 源码兼容性（source compatibility）

对已发布的版本是纯新增：iCloud 同步还没发版。对本机已合入、未发布的 iCloud 同步 API 有三处改变，没有下游用过：

- `cloudSynchronization:` 的默认值从 `.disabled` 改为 `.keyValueStore()`；
- `.keyValueStore()` 不再直接打开同步，要用户在开关里打开；
- `.keyValueStore(_:keyPrefix:)` 的第一个参数从 `NSUbiquitousKeyValueStore` 改为可选，原来的写法照样能编译。

### ABI 兼容性

不适用 —— 本库以 SPM 源码分发，使用方每次重新编译。

### 下游影响

- 本仓库：`UIFoundationSettings`、`UIFoundationSettingsUI`、`UIFoundationTests`、示例 App。
- 下游仓库：RuntimeViewer、LyricsX 等用设置层的 App 都没用过 iCloud 同步。默认配置虽然改成了 `.keyValueStore()`，但它们没有标记分支，也不会放开关，所以不碰 iCloud、行为不变，也不会多出 fault。MachOKitUI、PrivateSymbols 不用设置层，不受影响。

### 文档与示例

- 发版说明写一句：设置的 iCloud 同步改由终端用户在 `SettingsCloudSynchronizationToggle` 里打开，默认关闭。

## 落地步骤

1. **选择存储与可用性：同步只在用户打开后才启动**（已完成） —— 改动地图第 1、2、3、4、8、10、15、16 行
   - 依赖：无
   - 行为：`storeWithMarkedBranchesStaysOffUntilEnabled`（选择关闭时，经过 `load()` 和保存，内存键值存储没有被读写）
   - 行为：`defaultConfigurationDoesNotResolveKeyValueStoreUntilEnabled`（关闭时不调用存储工厂）
   - 行为：`enabledChoiceStartsSynchronizationAfterLoad`（选择已打开，`load()` 之后才启动）
   - 行为：`userDefaultsKeyIsDerivedFromThePrefix`、`userDefaultsChoiceIsOffUntilWritten`、`storeReadsStandardDefaultsUnderItsPrefix`（没注入选择时读 `UserDefaults.standard` 里由前缀派生的键）
   - 行为：`defaultConfigurationIsAvailable`、`disabledConfigurationIsUnavailableAndStaysOff`、`modelWithoutMarkedBranchIsUnavailable`
   - 行为：`defaultConfigurationDoesNotReportAnUnmarkedModel`；`offeredWithoutSynchronizedBranchesIsReportedOnceWhenTheToggleAppears`（fault 改由开关调用时报，只报一次）
   - 行为：`overlongKeyStopsTheProcessEvenWhileOff`（exit test）
   - 行为：现有同步测试在「选择已打开」下全部照旧通过
   - 验收：`remote-build --host macbook -- queued-build swift test --traits Settings --filter 'SettingsCloud' --scratch-path …` → 退出码 0，输出以 `Test run with … tests` 汇总行结束、0 失败
   - 证据：`remote-build --host macbook -- swift test --traits Settings --filter 'SettingsCloud' …` → MacBook 上 exit 0；`✔ Test run with 60 tests in 4 suites passed`，含新套件「SettingsStore cloud synchronization choice」与键长 exit test

2. **运行中打开与关闭**（已完成） —— 改动地图第 3、4、8 行
   - 依赖：步骤 1
   - 行为：`enablingAtRuntimeAdoptsCloudValues`（iCloud 已有不同的值，打开后本机采纳并写盘）
   - 行为：`enablingAtRuntimeUploadsBranchesTheCloudLacks`（本机基准来自文件、iCloud 缺键时上传）
   - 行为：`enablingBeforeLoadStartsAfterLoad`、`enablingWhileSavingSuspendedWaitsForResume`
   - 行为：`settingEnabledWhileUnavailableDoesNothing`
   - 行为：`choiceWrittenByTheSetterIsReadByTheNextStore`（setter 写进选择存储，下一个 store 读到）
   - 行为：`disablingStopsAdoptingRemoteChanges`（关闭后别的设备的改动不进本机）
   - 行为：`disablingStopsUploadingLocalEdits`（关闭后本机写盘不上传）
   - 行为：`disablingSynchronizesOnce`
   - 行为：`reenablingReplacesEditsMadeWhileOffWithCloudValues`
   - 行为：`togglingRepeatedlyLeavesOneListener`（反复开关后只有一个同步器在监听）
   - 行为：`enabledFlagIsObservable`（开关状态可被 Observation 观察，开关视图才会跟着刷新）
   - 验收：同步骤 1 的命令 → 退出码 0，汇总行 0 失败
   - 证据：同步骤 1 的命令 → MacBook 上 exit 0；`✔ Test run with 71 tests in 4 suites passed`（比步骤 1 多出的 11 个即本步的启停测试）

3. **开关视图、文字与搜索条目**（已完成） —— 改动地图第 5、6、7、9 行
   - 依赖：步骤 2
   - 行为：`toggleReflectsStoreChoice`（store 打开或关闭，开关跟着变）
   - 行为：`toggleWritesChoiceThroughStore`（经开关的 binding 写入，store 启停）
   - 行为：`toggleIsDisabledWhenUnavailable`
   - 行为：`toggleReportsMissingMarkedBranchOnce`（真实渲染，经 `onAppear` 报一次）
   - 行为：`cloudSynchronizationSearchItemIsFound`（标题里的词与关键词都搜得到；开关自己标为它的搜索目标，滚动与高亮在步骤 4 的示例 App 里看）
   - 验收：同步骤 1 的命令换成 `--filter 'SettingsCloudSynchronizationToggle|SettingsSearch'` → 退出码 0；再在本机跑全 trait 构建 `queued-build swift build --traits AppKitPlus,AppleInternal,FilterUI,IDEIcons,Navigation,NSAttributedStringBuilder,QuickActionBar,Settings,SpotlightPanel,StatusItemController,SystemHUD,TabBar,WelcomePanel --scratch-path …` → 退出码 0
   - 证据：`… --filter 'SettingsCloudSynchronizationToggle|SettingsSearch'` → MacBook 上 exit 0，`✔ Test run with 55 tests in 6 suites passed`，含套件「SettingsCloudSynchronizationToggle」；本机全 trait `swift build` → exit 0

4. **示例 App 放上开关**（已完成） —— 改动地图第 11 行
   - 依赖：步骤 3
   - 行为：示例设置模型的 `general`、`appearance`、`editor` 标了 `@CloudSynchronized`
   - 行为：General 页最后一节是「iCloud」，里面是开关，可拨动
   - 行为：搜「iCloud」能找到开关、选中后滚到那一行并高亮
   - 验收：从名为 `UIFoundation` 的临时副本跑 `swift-xcode-build build --project UIFoundationExample-macOS/UIFoundationExample-macOS.xcodeproj --scheme UIFoundationExample-macOS -- CODE_SIGNING_ALLOWED=NO` → 退出码 0；要你看：设置窗口 General 页的 iCloud 一节、拨动开关、搜「iCloud」
   - 证据：`git archive` 到名为 `UIFoundation` 的临时目录，`swift-xcode-build build … -- CODE_SIGNING_ALLOWED=NO` → exit 0，`** BUILD SUCCEEDED **`（4 条警告都是原有的资源目录警告）；界面要你看：设置窗口 General 页最后的 iCloud 一节、拨动开关、搜「iCloud」

5. **文档与下游技能**（已完成） —— 改动地图第 12、13、14 行
   - 依赖：步骤 3
   - 行为：使用指南的「打开同步」改为「标记分支 + 放开关」，写明选择按设备存、关闭与再打开的行为、`.disabled` 的用途
   - 行为：插件技能同步改写，两个 `plugin.json` 的 `version` 为 1.10.0
   - 验收：`grep -n "keyValueStore()" Documentations/SettingsWindow.md AgentPlugins/uifoundation/skills/uifoundation-settings-layer/SKILL.md AGENTS.md` → 剩下的每处都按新语义描述；两个 `plugin.json` 的版本一致
   - 证据：`grep -n "keyValueStore()" …` → 只剩指南第 1088 行与插件技能第 193 行，两处都写「只说经什么同步、用户打开才取用」；两个 `plugin.json` 都是 `1.10.0`

C1. **检查点：整套测试与全 trait 构建**（已完成） —— 依赖：步骤 1-5
   - 验收：按分四段的办法在 MacBook 上跑全 trait 整套测试 → 每段都有汇总行；只有含 main 上已知两个失败的那两段退出码为 1，其余为 0；全 trait 构建退出码 0
   - 证据：MacBook 上四段 `swift test --traits <全部 13 个>`：23 / 41 / 7 / 799 个测试，退出码 1 / 0 / 0 / 1，每段都有 `Test run with …` 汇总行；失败只有 `QuickActionBarPresentationTests.swift:35` 与 `MainMenuTests.swift:200` 两个 main 上已知的；全 trait `swift build` 见步骤 3

## 实测结果

- **最终验证**：MacBook（macOS 27.2）上全 trait 整套测试分四段跑，870 个测试，只挂 main 上已知的两个（`QuickActionBarPresentationTests.swift:35`、`MainMenuTests.swift:200`）；最后一次改动之后，`--filter 'SettingsCloud'` 全部通过。本机全 trait `swift build` 与示例 App 构建（`CODE_SIGNING_ALLOWED=NO`）通过。
- **新测试确实抓得住回退**：临时给 `isCloudSynchronizationOn` 加上 `@ObservationIgnored`，`enabledFlagIsObservable` 在 MacBook 上失败（两条断言），撤掉后通过。
- **没做的验证**：
  - 真实的跨设备同步没做：示例 App 不签名，没有键值存储权限；同步逻辑用内存替身验证。
  - 开关的界面（位置、文字、拨动、搜「iCloud」后滚动并高亮）没截图，留给用户在示例 App 里看：设置窗口要点开才出现，启动后看不到。
  - iOS、visionOS 上的开关外观没看。

## 后续项

- **开关文字的其他语言译文**：库的字符串目录整体只有英文，补译文应当一次做全，不单为这两句开头。
- **tvOS 与 watchOS 上的开关**：等 `UIFoundationSettingsUI` 覆盖这两个平台再做。
- **真实的跨设备验证，以及 iOS、visionOS 上开关的样子**：要带键值存储权限的签名构建与设备，示例 App 不签名；等第一个下游接入时补。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-16 | Created as Draft | 用户希望由终端用户决定是否同步：开发者只标属性、放一个库提供的开关，同步的开关逻辑由库掌握。 |
| 2026-12-16 | 只做开关 | 用户定：不做 Xcode 那样的导出 / 导入，那是另一项功能。 |
| 2026-12-16 | 打开时以 iCloud 为准 | 用户定：与现有首次对齐规则一致；代价是关闭期间本机的改动在再次打开时被替换，开关说明里写明。否掉了「值不同时弹框选择」（多一个界面）和「以本机为准」（会冲掉别的设备的设置）。 |
| 2026-12-16 | 另起提案 | iCloud 同步提案已实现完成，本次是新能力，按一次改动一份提案另写，两份互链。 |
| 2026-12-16 | 可选工序 | 用了带验收、做小实验，没用独立方案对比。 |
| 2026-12-17 | 不按登录状态置灰 | 小实验查明 `ubiquityIdentityToken` 反映的是 iCloud 云盘而非键值存储，会误伤关了云盘的用户，也没有别的公开信号；未登录时打开无害，改为在说明里写明需要登录 iCloud。 |
| 2026-12-17 | Accepted | 用户批准，开始实现。 |
| 2026-12-17 | 实现方式 | 在当前会话里做，照提案跑验收、写证据。 |
| 2026-12-17 | 叠在本机 `main` 上 | 功能分支从本机 `main` 切出：它含四份设置提案的本地合并（未推送），本提案依赖其中的 iCloud 同步与设置搜索。 |
| 2026-12-17 | `keyValueStore(_:keyPrefix:)` 不再标 `@MainActor` | 它不再当场取 `NSUbiquitousKeyValueStore.default`，取用挪进主线程隔离的闭包，工厂本身在哪里调都行，与 `.disabled` 一致。 |
| 2026-12-17 | 自审三轮 | 三轮都判 clean，共 9 条建议级发现：7 条已改（测试断言、提案与索引措辞、改名会丢开关选择的文档、两处注释、补「状态可观察」的测试），1 条登记为不修（同一模型多个 store 时选择不互通），1 条随提案改正文（`keyValueStore` 不再标 `@MainActor`）。 |
| 2026-12-17 | 实现完成 | 待用户看过后收尾。文档判断：使用指南、`AGENTS.md`、插件技能已同批更新；没有需要另写的实现说明，也没有新术语。 |
| 2026-12-18 | Implemented | 与另外五份设置相关提案一并落地进 `main`，取号 0052。文档判断同上一条「实现完成」；它用到的「首次对齐」随 0050 登记进术语表。 |
