# 0048 - 用宏生成设置模型的持久化观察

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-16
- **最后更新**: 2026-12-18
- **所属愿景**: 无
- **关联提案**: [0005 可观察的设置模型](0005-observable-settings-model.md)、[0042 设置存储覆盖全部平台](0042-settings-store-on-all-platforms.md)、[0049 设置文件被外部改动时自动回读](0049-settings-external-change-reload.md)（用本提案的属性表做逐分支合并）、[0050 设置分支经 iCloud 同步](0050-settings-icloud-sync.md)（用本提案的属性表和宏）
- **实现分支 / PR**: `feature/settings-model-macro`
- **配套文档**: 使用指南 [`SettingsWindow.md`](../SettingsWindow.md) 的「2. The settings model」一节
- **网页版**: 同目录同名的 `.html`

## 摘要

新增 `@SettingsModel` 宏。把它贴在设置模型类上，就会自动生成 `accessPersistedValues()`，并生成一张逐分支的属性表。不该触发保存的属性用 `@PersistenceIgnored` 排除。宿主不用再手写那份分支列表，「漏写一个分支，改它就不会保存」的坑从此消失。Codable 仍由宿主负责（MetaCodable 或手写）。属性表留给后续两份提案，用于逐分支合并和逐分支同步。

## 动机

**手写列表的约定会悄无声息地失效。** `SettingsModel` 要求宿主实现 `accessPersistedValues()`，在里面逐个读出每个会被编码的属性（`Sources/UIFoundationSettings/PersistentSettings.swift:30`）。`SettingsStore` 在 `withObservationTracking` 里调用它，靠这次读取得知哪些属性需要观察（`Sources/UIFoundationSettings/SettingsStore.swift:224`）。使用指南把这一条列为第一条约定（`Documentations/SettingsWindow.md` §8「Every encoded property must be read by `accessPersistedValues()`」）：漏写的分支照样会被编码，但单独改它永远不会触发保存。编译器不会报错，运行时也不报错，只有用户发现「重启后设置没了」才会暴露。

**下游五个模型全部手写这份列表**，而且要和属性声明、编码键保持同步：

| 下游 | 文件 | 手写的分支数 |
|---|---|---|
| LyricsX | `LyricsXPackage/Sources/LyricsXSettings/Settings.swift` | 8 |
| XCOrganizer | `XCOrganizerPackage/Sources/XCOrganizerAppCore/Settings/Settings.swift` | 4 |
| HerdrSidecar | `HerdrSidecarPackage/Sources/HerdrSidecarAppCore/Settings/SidecarSettings.swift` | 3 |
| ReverseEngineeringToolbox | `Components/Sources/SettingsCore/Settings.swift` | 有 |
| 本仓库示例 App | `UIFoundationExample-macOS/…/Demos/SettingsDemoViewController.swift:242` | 7 |

XCOrganizer 在这个方法上写了 15 行注释，专门警告另一个同样不报错的坑：分支要是改成引用类型，原地修改不会触发观察，「所有设置都悄悄不再保存」。

**后续两份提案需要知道模型有哪些分支。** 外部改动回读要按分支合并，iCloud 同步要每个分支占一个键。目前 store 只把模型当成一个整体的 `Codable` 值，不知道它由哪些分支组成。

**同类框架已经用宏解决了这个问题。** fatbobman/ObservableDefaults 用类级宏把 `@Observable` 模型的属性接到 UserDefaults，不需要宿主逐个列出属性（见前期调研）。

## 前期调研

- **现状代码怎么走的**
  - `SettingsModel`：`AnyObject & Codable & Observable`，唯一的要求是 `@MainActor func accessPersistedValues()`（`Sources/UIFoundationSettings/PersistentSettings.swift:30`）。`PersistentSettings` 在它之上加 `static var store`。
  - `SettingsStore.armPersistenceObservation()` 在 `withObservationTracking` 里读 `value.accessPersistedValues()`，每次变化后重新挂观察，并用 `observationGeneration` 让旧回调失效（`Sources/UIFoundationSettings/SettingsStore.swift:224`）。
  - 本包目前没有宏 target。`Package.resolved` 里已经有 swift-syntax 603.0.2，是 FrameworkToolbox（约束 `"600.0.0" ..< "604.0.0"`，`../FrameworkToolbox/Package.swift:146`）和 AssociatedObject（`"509.0.0" ..< "604.0.0"`）间接带进来的。
  - `UIFoundationSettings` target 目前没有任何依赖（`Package.swift` 中 `name: "UIFoundationSettings"` 一段）。
- **下游的编码方式**：LyricsX、XCOrganizer 用 MetaCodable 的 `@Codable` + `@Default(...)` 生成 Codable，用 `@IgnoreCoding` 排除字段；HerdrSidecar 和示例 App 手写 `init(from:)` / `encode(to:)`，用 `decodeIfPresent ?? 默认值` 兼容缺键。LyricsX 的分支属性带 `didSet`。
- **前人怎么做的**
  - Observation：`@Observable` 宏和 `Observable` 协议同名；宏通过 extension 补上协议遵循；`@ObservationIgnored` 用来排除属性。
  - SwiftData：`@Model` 宏，加上 `@Transient`、`@Attribute(...)` 这类属性级标记。
  - fatbobman/ObservableDefaults（https://github.com/fatbobman/ObservableDefaults）：`@ObservableDefaults` 类级宏，把被观察的属性接到 UserDefaults，并在外部改动时逐属性通知。
- **验证过什么**
  - **小实验：自制宏能否和 `@Observable` 叠用、生成观察列表和属性表** —— 做法：写一个成员宏，扫描类体内的存储 `var`，生成 `accessPersistedValues()` 和 `static var persistedProperties`，再写一个展开为空的同级标记宏（peer macro）；分别按 `@Observable @Macro` 和 `@Macro @Observable` 两种顺序贴在类上，宏与同名协议放在同一模块。结论：两种顺序都能编译，行为一致。宏和同名协议可以共存（`extension X: PersistedSettings {}` 能编译）。生成的列表包含带 `didSet` 的属性，跳过了带标记的、`@ObservationIgnored` 的、计算属性和 `static` 属性。改任一分支的叶子字段都会触发观察，改被排除的属性不会。属性表能逐分支编码，也能解码后写回另一个实例。实验里的名字是 `@PersistedSettings`、`@SettingsTransient`、协议 `PersistedSettings`，分别对应本提案的 `@SettingsModel`、`@PersistenceIgnored`、`SettingsModel`。证据：`queued-build swift build --package-path /tmp/spikes/settings-macro …` 退出码 0；运行输出 `ObservableFirst keys: ["general", "appearance"]`、`edit of @SettingsTransient windowFrame: onChange fired = false`、`decoded into fresh model, general.confirmsBeforeQuitting = true`、`MacroFirst leaf edit: onChange fired = true`。代码在 `/tmp/spikes/settings-macro/`（本地，未建分支，未推送）。
  - 宏只能看到声明处写出来的源码，看不到类型信息，所以没法判断某个分支是值类型还是引用类型，只能在运行时判断（见提议方案第 6 条）。

## 提议方案

1. **`@SettingsModel` 宏**贴在设置模型类上，与 `@Observable` 并用，顺序不限。它做两件事：
   - 成员部分：生成 `accessPersistedValues()`，逐个直接读取被持久化的属性（`_ = general`），和手写版完全一样，展开结果一眼能看懂；再生成 `static var persistedProperties`，即属性表。
   - extension 部分：类还没有遵循 `SettingsModel` 时，补上这个遵循，并照抄类上的 `@available`。类已经写了 `: PersistentSettings`（它细化自 `SettingsModel`）时，编译器不会要求宏再补，这一部分就不生成任何东西。
   - 生成的两个成员跟随类的访问级别：`public` / `open` 的类生成 `public`，`package` 的生成 `package`，其余不加修饰。下游模型多是 `public` 类，`public` 协议的要求必须由 `public` 成员实现。
   - 生成代码里的类型带模块前缀（`UIFoundationSettings.PersistedProperty`），宿主模块里有同名类型时也不会被遮蔽。
2. **哪些属性算被持久化的**：类体内直接声明的实例存储 `var`，带 `willSet` / `didSet` 的也算。以下几类排除：
   - `let`：不会变，无需观察；
   - `static` / `class` 属性和计算属性；
   - 标了 `@ObservationIgnored` 的：本来就观察不到；
   - 标了 `@PersistenceIgnored` 的；
   - 标了 MetaCodable 的 `@IgnoreCoding` 或 `@IgnoreEncoding` 的：它们不写进文件，当分支观察只会触发空保存，类型不是 Codable 时还会让展开代码报看不懂的错。`@IgnoreDecoding` 仍然编码，照常计入。手写 Codable 时省略的属性，宏看不出来，要标 `@PersistenceIgnored`。

   这些标记都按特性名的最后一段匹配，带模块名的写法（`@Observation.ObservationIgnored`、`@MetaCodable.IgnoreCoding`）同样生效。

   一行声明多个变量（`var a = 1, b = 2`）时逐个计入。
3. **`@PersistenceIgnored`** 是一个展开为空的标记，只给 `@SettingsModel` 读。带这个标记的属性改了不会触发保存，后续的逐分支合并和同步也会跳过它。它**不影响编码**：编码仍归宿主管，不想写进文件的属性，宿主还要在 Codable 里把它排除（例如 MetaCodable 的 `@IgnoreCoding`）。使用指南要把这一点写明。
4. **属性表 `PersistedProperty<Model>`**：一项对应一个被持久化的顶层属性，带属性名和一个可写的 key path。对外只公开名字和构造器，生成的代码要用它们，手写模型也可以自己拼一张表。表项提供的读取、编码比较、实例间复制、解码写回这四种操作都是 `internal`，只给 store 和后续两份提案用。编码比较用带 `.sortedKeys` 的 `JSONEncoder`，同样的值总是得到同样的字节。
5. **`SettingsModel` 新增要求 `static var persistedProperties`**，默认实现返回空数组，手写的模型不用改就能编译。空表的意思只有一个：「这个模型没有提供逐分支信息」，用到它的功能各自退化（规则写在对应提案里）。`accessPersistedValues()` 仍是没有默认实现的要求，不用宏也不手写时照旧编译报错，不会悄悄退化成什么都不观察。
6. **引用类型分支的运行时提醒**：store 第一次挂观察时检查属性表。值是类类型的分支，用 `#log(.fault)` 报一次「这个分支是引用类型，原地修改不会触发保存」。只报一次，不 trap，因为整体替换这类分支仍然有效，有的宿主可能有意这样用。数组、可选值里装着类的情况不报，只在使用指南里提醒。
7. **宏的诊断**：
   - 贴在非 class 上：报错。
   - 贴在非 `final` 的 class 上：报错，并给出加上 `final` 的 fix-it。属性表的类型是 `[PersistedProperty<Self>]`，生成代码里写的是具体类名，非 final 的类满足不了这个要求，与其让用户看到一串看不懂的类型错误，不如直接报出原因。
   - 一个被持久化的属性都没有：警告。
   - `#if` 块里的存储 `var`（嵌套的 `#if` 也算）：宏不跟着 `#if` 生成代码，所以逐个警告，提示移出 `#if` 或标 `@PersistenceIgnored`；带第 2 条任一排除标记（`@PersistenceIgnored`、`@ObservationIgnored`、`@IgnoreCoding`、`@IgnoreEncoding`）的不警告。
   - 非 `final` 时只生成 `accessPersistedValues()`，属性表交给协议的默认实现，extension 部分不生成，让宏自己的那条错误是用户看到的唯一一条。
8. **宏所在的位置**：新增宏 target `UIFoundationSettingsMacros`，`UIFoundationSettings` 依赖它。本包直接依赖 swift-syntax，版本约束与 FrameworkToolbox 一致（`"600.0.0" ..< "604.0.0"`），依赖图里不会多出新版本。宏的声明放在 `UIFoundationSettings` 里，和整个模块一样包在 `#if Settings` 之内。

### 非目标

- **生成 Codable**：下游已经用 MetaCodable 的 `@Codable` 或手写编码，再生成一份会和 `@Codable` 冲突。用户定了宏不碰 Codable。
- **观察分支内部的字段**：观察粒度仍是顶层属性，和现在手写的效果一样，改变粒度属于另一件事（指南 §7）。
- **深入数组和可选值去检查引用类型**：判断规则会变复杂、误报变多；只在指南里提醒。
- **自动迁移下游**：宏是纯新增，下游删掉手写列表、贴上宏，按各自节奏迁移，不在本提案里改。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Package.swift` | 修改 | 新增依赖 swift-syntax `"600.0.0" ..< "604.0.0"`；新增 `.macro(name: "UIFoundationSettingsMacros")`；`UIFoundationSettings` 依赖它，并依赖 `OSToolbox`；第 3 步再加测试 target `UIFoundationSettingsMacrosTests` | 宏需要独立的编译单元；日志宏需要 `OSToolbox` | 1、3 |
| `Package.resolved` | 修改 | 只更新 `originHash`（`shasum -a 256 Package.swift`），各个 pin 不动 | 改 manifest 后哈希不匹配，SwiftPM 会在不带 trait 的情况下重新解析，进而删掉 AppKitPlus 的 pin（见 CLAUDE.md） | 1 |
| `Sources/UIFoundationSettingsMacros/UIFoundationSettingsMacrosPlugin.swift` · `UIFoundationSettingsMacrosPlugin` | 新增 | `CompilerPlugin` 入口 | 宏插件入口 | 1 |
| `Sources/UIFoundationSettings/SettingsModelMacros.swift` | 新增 | `@SettingsModel`、`@PersistenceIgnored` 的宏声明 | 对外入口 | 1 |
| `Sources/UIFoundationSettings/PersistedProperty.swift` · `PersistedProperty` | 新增 | 公开的 `name` 与构造器；internal 的读取、编码比较、复制、解码写回 | 属性表的元素 | 2 |
| `Sources/UIFoundationSettings/PersistentSettings.swift` · `SettingsModel` | 修改 | 新增要求 `static var persistedProperties`，默认实现返回空数组；更新文档注释示例为宏写法 | 属性表的入口；手写模型照旧编译 | 2 |
| `Sources/UIFoundationSettingsMacros/SettingsModelMacro.swift` · `SettingsModelMacro` | 新增 | member + extension 宏实现：收集属性、生成两个成员、补遵循、诊断 | 核心 | 3 |
| `Sources/UIFoundationSettingsMacros/PersistenceIgnoredMacro.swift` · `PersistenceIgnoredMacro` | 新增 | 展开为空的 peer 宏 | 标记 | 3 |
| `Sources/UIFoundationSettingsMacros/SettingsModelDiagnostic.swift` · `SettingsModelDiagnostic` | 新增 | 四条诊断消息与 fix-it | 宏报错 | 3 |
| `Tests/UIFoundationSettingsMacrosTests/SettingsModelMacroTests.swift` | 新增 | 展开快照：各种属性写法、两种顺序、诊断与 fix-it | 宏的契约 | 3 |
| `Tests/UIFoundationTests/Settings/PersistedPropertyTests.swift` | 新增 | 手写表的四种操作 | 表的契约 | 2 |
| `Tests/UIFoundationTests/Settings/SettingsStoreTests.swift` | 修改 | 引用类型分支只报一次、值类型不报的两个测试 | 第 5 步的行为 | 5 |
| `Documentations/README.md` | 修改 | SettingsWindow 的介绍改成新约定 | 文档索引与指南一致 | 6 |
| `Documentations/CodeReviewDecisions.md` | 修改 | 登记自审里判为不修的两条发现 | 已裁决清单 | 自审 |
| `Tests/UIFoundationTests/Settings/SettingsModelMacroBehaviorTests.swift` | 新增 | 贴宏的模型接上 store：每个分支的修改都会保存，被排除的不保存，带 `didSet` 的照常 | 端到端行为 | 4 |
| `Sources/UIFoundationSettings/SettingsStore.swift` · `SettingsStore` | 修改 | 第一次挂观察时检查属性表，对引用类型分支报一次日志；日志器来自 internal 协议 `SettingsStoreLogging`（标 `@Loggable`），store 遵循它 | 提议方案第 6 条 | 5 |
| `UIFoundationExample-macOS/…/Demos/SettingsDemoViewController.swift` | 修改 | 示例模型改用 `@SettingsModel`，删掉手写的 `accessPersistedValues()`；手写 Codable 保留 | 演示新写法 | 6 |
| `Documentations/SettingsWindow.md` | 修改 | §1 与 §2 的示例换成宏写法；§8 的第一条约定改为「用宏就不必手写；不用宏时照旧」，并补上 `@PersistenceIgnored` 与编码的关系、引用类型分支的提醒 | 使用指南与行为同批改 | 6 |
| `AgentPlugins/uifoundation/skills/uifoundation-settings-layer/SKILL.md` | 修改 | 第 26、81、275 行附近讲 `accessPersistedValues()` 的地方改成推荐宏 | skill 描述的公开 API 变了 | 6 |
| `AgentPlugins/uifoundation/.claude-plugin/plugin.json`、`.codex-plugin/plugin.json` | 修改 | `version` 1.6.0 → 1.7.0 | 插件只在版本号变化时更新 | 6 |
| `AGENTS.md`（`CLAUDE.md` 是它的符号链接） | 修改 | Settings window 一行改写成新的约定；依赖表补 swift-syntax，并写明 `UIFoundationSettings` 也用 `@Loggable` | 项目索引里的约定与依赖要和实现一致 | 6 |

## 架构图

模块与依赖（改动前后）：

```text
  UIFoundationSettings            (#if Settings; no dependencies before)
+   ├── UIFoundationSettingsMacros   .macro target
+   │     └── swift-syntax  "600.0.0" ..< "604.0.0"  (already pinned at 603.0.2)
+   └── OSToolbox                    @Loggable / #log
  UIFoundationSettingsUI
    └── UIFoundationSettings
+ UIFoundationSettingsMacrosTests    (test target)
+   └── UIFoundationSettingsMacros, SwiftSyntaxMacrosGenericTestSupport
```

宏展开（宿主写的 → 编译器看到的）：

```text
  @Observable                              @Observable
  @SettingsModel                           final class Settings: PersistentSettings {
  final class Settings: PersistentSettings {   var general = General()
      var general = General()                  var appearance = Appearance() { didSet { … } }
      var appearance = Appearance() {          @PersistenceIgnored var lastOpenedPage = ""
          didSet { … }                         @ObservationIgnored var relay: Relay?
      }                                  +     @MainActor func accessPersistedValues() {
      @PersistenceIgnored                +         _ = general
      var lastOpenedPage = ""            +         _ = appearance
      @ObservationIgnored                +     }
      var relay: Relay?                  +     @MainActor static var persistedProperties: [UIFoundationSettings.PersistedProperty<Settings>] {
      static let store = …               +         [UIFoundationSettings.PersistedProperty(\Settings.general, name: "general"),
  }                                      +          UIFoundationSettings.PersistedProperty(\Settings.appearance, name: "appearance")]
                                         +     }
                                               static let store = …
                                           }
                                           (no extension: PersistentSettings already implies SettingsModel)
```

谁用属性表：

```text
SettingsModel.persistedProperties
├── SettingsStore.armPersistenceObservation()        reference-type check, once        (this proposal)
├── SettingsStore merge on external change           encodedValue / copyValue          (external-change-reload)
└── SettingsCloudSynchronizer                        encodedValue / decodeValue        (icloud-sync)
```

## 界面原型图

无：本提案只改模型层与宏，不涉及界面。

## 详细设计

宏声明（`Sources/UIFoundationSettings/SettingsModelMacros.swift`）：

```swift
#if Settings

/// Generates ``SettingsModel/accessPersistedValues()`` and
/// ``SettingsModel/persistedProperties`` from the class's stored `var`s, and
/// adds the `SettingsModel` conformance when the class does not declare it.
///
/// ```swift
/// @Observable
/// @SettingsModel
/// final class Settings: PersistentSettings {
///     var general = General()
///     var appearance = Appearance()
///     @PersistenceIgnored var lastOpenedPage = ""
///
///     @MainActor
///     static let store = SettingsStore(defaultValue: Settings(), storage: …)
/// }
/// ```
///
/// Encoding stays the class's own: write `Codable` by hand or with a coding macro.
@attached(member, names: named(accessPersistedValues), named(persistedProperties))
@attached(extension, conformances: SettingsModel)
public macro SettingsModel() = #externalMacro(module: "UIFoundationSettingsMacros", type: "SettingsModelMacro")

/// Leaves a stored property out of ``SettingsModel()``'s observation list and
/// property table: changing it does not schedule a save, and per-branch merging
/// and synchronization skip it. Does not affect encoding.
///
/// MetaCodable's `@IgnoreCoding` and `@IgnoreEncoding` leave a property out the
/// same way, so a property carrying one needs no `@PersistenceIgnored`. A
/// property that a hand-written `Codable` leaves out must be marked with it:
/// the macro cannot see the coding keys.
@attached(peer)
public macro PersistenceIgnored() = #externalMacro(module: "UIFoundationSettingsMacros", type: "PersistenceIgnoredMacro")

#endif
```

属性表与协议（`PersistedProperty.swift`、`PersistentSettings.swift`）：

```swift
/// One top-level stored property of a settings model that persistence tracks.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, tvOS 17.0, watchOS 10.0, visionOS 1.0, *)
public struct PersistedProperty<Model: SettingsModel> {
    /// The property's name in source. Stable identifier for per-branch features.
    public let name: String

    let valueIsReferenceType: Bool
    let accessValue: @MainActor (Model) -> Void
    let encodedValue: @MainActor (Model) throws -> Data
    let copyValue: @MainActor (_ source: Model, _ destination: Model) -> Void
    let decodeValue: @MainActor (Data, Model) throws -> Void

    public init<Value: Codable>(_ keyPath: ReferenceWritableKeyPath<Model, Value>, name: String)
}

public protocol SettingsModel: AnyObject, Codable, Observable {
    @MainActor func accessPersistedValues()
    @MainActor static var persistedProperties: [PersistedProperty<Self>] { get }
}

extension SettingsModel {
    /// No per-branch information. Features that need it fall back as their
    /// documentation describes.
    @MainActor public static var persistedProperties: [PersistedProperty<Self>] { [] }
}
```

`encodedValue` 用一个模块内共享的 `JSONEncoder`，`outputFormatting = [.sortedKeys]`，只用来比较，不写进文件。

宏收集属性的规则（`SettingsModelMacro.collectPersistedPropertyNames(in:)`），按顺序判断：

1. 成员不是 `VariableDeclSyntax` → 跳过；
2. `bindingSpecifier` 不是 `var` → 跳过；
3. 修饰符含 `static` / `class` → 跳过；
4. 特性名的最后一段是 `ObservationIgnored`、`PersistenceIgnored`、`IgnoreCoding` 或 `IgnoreEncoding` → 跳过；
5. 对每个 binding：模式不是简单标识符 → 跳过；有 accessor 块，且不全是 `willSet` / `didSet` → 是计算属性，跳过；
6. 其余按声明顺序计入。

诊断（`SettingsModelDiagnostic`）：

| 情形 | 严重度 | 消息 | fix-it |
|---|---|---|---|
| 不是 class | error | `@SettingsModel can only be applied to a class` | 无 |
| class 不是 final | error | `@SettingsModel requires a final class` | 插入 `final` |
| 没有被持久化的属性 | warning | `@SettingsModel found no stored 'var' to persist` | 无 |
| `#if` 块里有存储 `var` | warning | `@SettingsModel does not persist '<name>' declared inside '#if'; move it out of the '#if' or mark it @PersistenceIgnored` | 无 |

宏展开测试用 swift-syntax 自带的 `SwiftSyntaxMacrosGenericTestSupport.assertMacroExpansion(_:expandedSource:diagnostics:macroSpecs:failureHandler:)`，失败交给 Swift Testing 的 `Issue.record`。不引入 pointfreeco/swift-macro-testing，少一个依赖。

## 影响

### 源码兼容性（source compatibility）

纯新增。`SettingsModel` 的新要求带默认实现，现有手写模型不改也能编译。新增的顶层名字是 `SettingsModel`（宏，与已有协议同名，和 `Observable` 一样）、`PersistenceIgnored`、`PersistedProperty`。宿主模块里已经有同名类型时会遮蔽它们，这种情况可能性很低，也不影响已有代码。

### 下游影响

- 本仓库：`UIFoundationSettings`、`UIFoundationSettingsUI`（无需改动）、示例 App（迁移到宏）。
- 下游仓库：LyricsX、XCOrganizer、HerdrSidecar、ReverseEngineeringToolbox 都在手写 `accessPersistedValues()`。升级后不改也能编译，想用宏时贴上 `@SettingsModel`、删掉手写方法即可；它们的 MetaCodable `@Codable` 与宏可以并存。
- 构建成本：只用 `UIFoundationSettings` product 的宿主，从此要编译 swift-syntax（SwiftPM 有预编译版本时除外）。四个下游都已经通过 MetaCodable 或 FrameworkToolbox 依赖 swift-syntax，实际不增加成本。
- 宏信任：UIFoundation 从此自带宏，Xcode 会把它当作一个新的宏来源，下游 Xcode 工程第一次构建时要在提示里信任（Trust & Enable）它；无人值守的 `xcodebuild` 要加 `-skipMacroValidation`。这是 Xcode 对所有带宏的包的通行规则，没有在下游工程里实测提示文字。

### 文档与示例（条件项）

发版说明加一句：「`@SettingsModel` 替你生成 `accessPersistedValues()`」。

## 落地步骤

1. **搭骨架：宏 target、依赖与空声明**（已完成） —— 改动地图第 1–4 行
   - 依赖：无
   - 行为：`settingsMacroTargetBuildsWithTheSettingsTrait`；`packageResolvedKeepsEveryPinAfterTheManifestEdit`（这两条是构建层面的事实，由下面的验收证明，没有同名测试）
   - 验收：`swift build --traits Settings` 退出码 0；`git diff Package.resolved` 只有 `originHash` 一行变化，AppKitPlus 的 pin 还在
   - 证据：`queued-build swift build --traits Settings --scratch-path …/SwiftPM/UIFoundation-SettingsModelMacro` → 退出码 0，日志含 `UIFoundationSettingsMacros` 与 `Build complete!`。
     `git diff Package.resolved` 只有 `originHash` 一行，新值 `21ecf214…` 等于当时的 `shasum -a 256 Package.swift`（第 3 步加测试 target 后随 manifest 更新为 `6c07ac06…`）；`appkitplus-release` 0.24.0、`swift-syntax` 603.0.2 的 pin 不变。

2. **属性表与协议要求**（已完成） —— 第 5、6、11 行
   - 依赖：步骤 1
   - 行为：`handBuiltTableReadsEachProperty`；`encodedValueIsStableAcrossKeyOrder`；`copyValueMovesOneBranchBetweenInstances`；`decodeValueWritesBackIntoTheModel`；`modelWithoutTableReportsAnEmptyTable`
   - 验收：`swift test --traits Settings --filter PersistedPropertyTests` 退出码 0，输出以 `Test run with … tests` 汇总行结尾（只有单元测试）
   - 证据：先写测试时本机 `--build-tests` 退出码 1（`cannot find type 'PersistedProperty' in scope`）。
     `remote-build --host macbook -- queued-build swift test --traits Settings --filter PersistedPropertyTests …` → 退出码 0，`✔ Test run with 5 tests in 1 suite passed`。

3. **宏实现与展开测试**（已完成） —— 第 7–10 行
   - 依赖：步骤 2
   - 行为：`collectsStoredVarsInDeclarationOrder`；`includesPropertiesWithObservers`；`skipsLetStaticComputedIgnoredAndObservationIgnored`；`expandsMultipleBindingsInOneDeclaration`；`addsConformanceOnlyWhenMissing`；`rejectsNonClass`；`rejectsNonFinalClassWithFixIt`；`warnsWhenNothingIsPersisted`；`generatedMembersFollowTheClassAccessLevel`；`expandsTheSameOnEitherSideOfObservable`；`warnsAboutStoredVarsInsideIfConfig`；`skipsPropertiesExcludedFromCoding`；`namesABacktickedPropertyWithoutItsBackticks`
   - 验收：`swift test --traits Settings --filter SettingsModelMacroTests` 退出码 0（只有单元测试）
   - 证据：先写测试时本机 `--build-tests` 退出码 1（`cannot find 'SettingsModelMacro' in scope`）；`#if` 警告的测试先在 MacBook 上失败（`Expected 2 diagnostics but received 0`）。
     `remote-build --host macbook -- queued-build swift test --traits Settings --filter Settings …`（自审两轮的修复之后重跑）→ 退出码 0，宏测试 `✔ Test run with 13 tests in 1 suite passed`。

4. **贴宏的模型接上 store 的行为**（已完成） —— 第 12 行
   - 依赖：步骤 3
   - 行为：`editToEveryPersistedBranchSchedulesASave`；`editToAnIgnoredPropertyDoesNotSave`；`branchWithDidSetStillSaves`；`macroBeforeAndAfterObservableBehaveTheSame`；`tableMatchesTheObservedProperties`
   - 验收：`swift test --traits Settings --filter SettingsModelMacroBehaviorTests` 退出码 0（只有单元测试）
   - 证据：反例（去掉一个模型的 `@SettingsModel`，手写列表漏掉 `volume`）在 MacBook 上退出码 1，`✘ Test run with 5 tests in 1 suite failed … with 6 issues`。
     还原后 `remote-build --host macbook -- queued-build swift test --traits Settings --filter SettingsModelMacroBehaviorTests …` → 退出码 0，`✔ Test run with 5 tests in 1 suite passed`。

C1. **检查点：宏可以替代手写列表**（已完成） —— 依赖：步骤 2、3、4
   - 验收：把 `SettingsStoreTests` 里的 `DemoSettings` 临时改用宏（只在本地，不提交），全部 `SettingsStoreTests` 照样通过 → 宏生成的列表与手写版效果相同
   - 证据：`DemoSettings` 临时贴上 `@SettingsModel`、删掉手写列表，`--filter SettingsStoreTests` 在 MacBook 上退出码 0，`✔ Test run with 23 tests in 2 suites passed`。
     临时改动以一个提交跑完即 revert，最终代码与改动前一致。

5. **引用类型分支的提醒**（已完成） —— 第 13 行
   - 依赖：步骤 2
   - 行为：`referenceTypeBranchIsReportedOnce`；`valueTypeBranchesAreNotReported`（用 internal 的检查函数断言被报告的属性名，不断言日志文本）
   - 验收：`swift test --traits Settings --filter SettingsStoreTests` 退出码 0（只有单元测试）
   - 证据：先写测试时本机 `--build-tests` 退出码 1（`has no member 'reportedReferenceTypeBranchNames'`）。
     `remote-build --host macbook -- queued-build swift test --traits Settings --filter SettingsStoreTests …` → 退出码 0，`✔ Test run with 25 tests in 2 suites passed`；记录改为逐条追加后，去掉守卫的反例让 `SettingsStoreTests.swift:529` 失败。

6. **示例 App、使用指南、插件 skill**（已完成） —— 第 14–18 行
   - 依赖：步骤 4、5
   - 行为：`exampleSettingsModelUsesTheMacro`（示例 App 没有测试 target，由下面的构建验收证明）
   - 验收：从名为 `UIFoundation` 的目录构建示例 App（`swift-xcode-build build --project UIFoundationExample-macOS/UIFoundationExample-macOS.xcodeproj --scheme UIFoundationExample-macOS -- CODE_SIGNING_ALLOWED=NO`）退出码 0；`rg -n "accessPersistedValues" Documentations/SettingsWindow.md AgentPlugins/` 只剩「不用宏时」的说明；两个 `plugin.json` 都是 1.7.0
   - 证据：示例 App 先删手写方法、不加宏时构建退出码 65（`Type 'WorkbenchSettings' does not conform to protocol 'SettingsModel'`）；贴上 `@SettingsModel` 后从名为 `UIFoundation` 的临时副本构建 → 退出码 0，`** BUILD SUCCEEDED **`。
     `rg -n "accessPersistedValues" Documentations/SettingsWindow.md AgentPlugins/` 只剩机制说明、宏的生成结果与「不用宏时」的写法；两个 `plugin.json` 都是 1.7.0。

C2. **检查点：全 trait 构建与整套设置测试**（已完成） —— 依赖：步骤 1–6
   - 验收：CLAUDE.md 里的全 trait `swift build` 退出码 0；`swift test --traits Settings --filter Settings` 退出码 0，并有汇总行（测试按项目约定放到 MacBook 上跑）
   - 证据：本机全 trait `queued-build swift build --traits AppKitPlus,…,WelcomePanel …` → 退出码 0，`Build complete!`。
     `remote-build --host macbook -- queued-build swift test --traits Settings --filter Settings …` → 退出码 0：`✔ Test run with 103 tests in 15 suites passed`，宏测试 target `✔ Test run with 13 tests in 1 suite passed`（自审两轮的修复之后重跑）。

## 实测结果

最终验证（自审第 2 轮的修复之后，2026-12-16）：本机全 trait `swift build` 退出码 0；MacBook（macOS 27.2，Xcode 27.2）上 `swift test --traits Settings --filter Settings` 退出码 0；示例 App 从名为 `UIFoundation` 的临时副本构建 `BUILD SUCCEEDED`。

| 测试 target | 套件 | 测试数 | 结果 |
|---|---|---|---|
| `UIFoundationSettingsMacrosTests` | `SettingsModelMacroTests` | 13 | 全部通过 |
| `UIFoundationTests`（`--filter Settings`） | 15 个，含新增的 `PersistedPropertyTests`、`SettingsModelMacroBehaviorTests` | 103 | 全部通过 |

没做的验证：没有在下游 Xcode 工程里实测宏信任提示；没有把下游四个 App 迁移到宏（后续项）。

## 后续项

- **下游迁移**：LyricsX、XCOrganizer、HerdrSidecar、ReverseEngineeringToolbox 各自删掉手写列表、贴上宏；本提案落地后逐个做，不阻塞。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-16 | Created as Draft | 对比同类设置框架后发现，手写 `accessPersistedValues()` 是本模块最容易悄悄出错的约定，ObservableDefaults 已经用宏消除了它 |
| 2026-12-16 | 宏不生成 Codable | 用户决定；下游大多用 MetaCodable 的 `@Codable`，再生成一份会冲突，宏只负责观察列表和属性表 |
| 2026-12-16 | 生成逐分支属性表 | 外部改动回读的逐分支合并、iCloud 的分键同步都需要知道模型由哪些分支组成，表放在本提案里，后两份直接用 |
| 2026-12-16 | 宏与协议同名 `SettingsModel` | 照 `@Observable` / `Observable` 的先例；小实验证明同名可以共存 |
| 2026-12-16 | 要求 final class | 属性表的类型是 `[PersistedProperty<Self>]`，非 final 的类满足不了；改成报清楚的错误 |
| 2026-12-16 | 引用类型分支只记日志、不 trap | 整体替换这类分支仍然有效，trap 会误伤有意这样用的宿主 |
| 2026-12-16 | 展开测试用 swift-syntax 自带的 GenericTestSupport | 少引入一个第三方依赖，失败转给 Swift Testing |
| 2026-12-16 | 属性表不要求 `Sendable`，操作都是 `@MainActor` 闭包 | 表只在主线程用；本包是 Swift 5 语言模式，key path 字面量不会推断为 `Sendable`，要求它会让生成代码在下游报错 |
| 2026-12-16 | 可选工序：用了带验收、做小实验，没用独立方案对比 | 用户选择 |
| 2026-12-16 | Accepted | 用户批准，与另外三份设置提案一起认可；实现顺序为宏 → 外部回读 → iCloud，搜索可并行 |
| 2026-12-16 | 实现方式：每步交给 subagent，照提案跑验收 | 用户选择 |
| 2026-12-16 | In Progress | 在 `feature/settings-model-macro` 上开始实现，基线为 `main` |
| 2026-12-16 | 测试 target 推迟到第 3 步声明 | 没有源文件的测试 target 会让 manifest 报错；第 3 步有了展开测试再声明 |
| 2026-12-16 | 生成成员跟随类的访问级别 | 下游模型多是 `public` 类，`public` 协议的要求要由 `public` 成员实现；提案初稿漏了这一条 |
| 2026-12-16 | 生成代码带模块前缀 | 宿主模块里有同名类型时不会被遮蔽 |
| 2026-12-16 | `#if` 里的存储 `var` 报警告，不跟着 `#if` 生成 | 跳过而不提示会悄悄不保存，正是本提案要消除的坑；跟着 `#if` 生成要把数组字面量拆成逐条追加，复杂度不值 |
| 2026-12-16 | 非 `final` 时只生成观察列表 | 属性表交给默认实现、不补遵循，宏自己的错误就是唯一一条 |
| 2026-12-16 | `@Loggable` 贴在 internal 协议上，store 遵循它 | FrameworkToolbox 0.19.0 的 `@Loggable` 给生成成员标 `@available(macOS 11…)`，贴在标了 macOS 14 的类上会报「more available than enclosing scope」；协议上的默认实现没有这个限制 |
| 2026-12-16 | 宏也把 MetaCodable 的 `@IgnoreCoding` / `@IgnoreEncoding` 当排除标记 | 自审第 1 轮：编码里排除、观察仍开着的属性会被当成分支，类型不是 Codable 时报错落在展开代码里；下游五个 App 里四个用 MetaCodable |
| 2026-12-16 | 引用类型分支的报告改为逐条追加记录 | 自审第 1 轮：整体赋值时，去掉「只报一次」的守卫测试也照样通过 |
| 2026-12-16 | 下游影响补上 Xcode 的宏信任 | 自审第 2 轮：UIFoundation 第一次带宏，下游 Xcode 工程要信任它，CI 要跳过宏校验 |
| 2026-12-16 | 同步改 `AGENTS.md` 的 Settings 一行与依赖表 | 那一行写的正是本提案改掉的约定；改动地图初稿漏了它 |
| 2026-12-16 | C1 用「临时提交 + revert」在 MacBook 上跑 | 验收要求改动不留在代码里，而 `remote-build` 只接受已提交的改动 |
| 2026-12-16 | 实现者可以自己提交代码再跑测试 | 项目约定 `swift test` 放到 MacBook 上跑，`remote-build` 只接受已提交的改动；提案文件仍由主会话改 |
| 2026-12-16 | 实现完成，待用户看过后收尾 | 6 个落地步骤与 C1、C2 完成；自审两轮，修 2 条一般、4 条建议，2 条建议登记为不修 |
| 2026-12-18 | Implemented | 与另外五份设置相关提案一并落地进 `main`，取号 0048。配套文档：使用指南「2. The settings model」一节已同批更新，不另写实现说明；新术语「属性表」登记进术语表。 |
