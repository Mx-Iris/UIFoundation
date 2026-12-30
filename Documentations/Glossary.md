# 术语表

本项目专有名词与约定用法 —— 只收 UIFoundation 特有的：自造词与内部代号、本库特有的缩写、
通用术语在本库里的特定含义、以及容易混淆的近义词对。

跨项目通用的术语（Mach-O、slice、ABI 与源码兼容性之别、entitlement 等）收录在全局术语表中，
本表不重复登记。全局表不在本仓库内，位于 iCloud Global 镜像的 `Documentations/Glossary.md`。

**不收**语言与框架的通用术语（Swift 的 `optional`、AppKit 的 `NSView`），收进来只会稀释。

## 维护约定

提案或专题文章引入新术语时，**同批次**登记进本表。文档里首次出现该术语时展开一次并链到这里，
之后不必每篇重复解释。

## 术语

### 快照模型（snapshot model）

`AsyncDocument` 的读写拆法，分保存和打开两个方向：

- **保存**：先在主线程上**同步**把要写的内容复制成一个值，这个值就是快照；再在后台 `async` 写盘。
- **打开或恢复**：先在后台 `async` 读出快照，再在主线程上**同步**把它填回文档。

选型时与它对照的是「原钩子改 async」：把 NSDocument 原有的 `data(ofType:)`、`read(from:ofType:)` 直接改成
`async`，在主线程上执行。这条路被否决了。

macOS 27 SwiftUI 的 `Document` 协议在 API 上也是快照模型。见 [AsyncDocument](AsyncDocument.md) 与提案
[0030](Evolutions/0030-async-document.md)。

### 设置分支（settings branch）

设置模型的一个顶层存储属性，例如 `Settings.general`，通常是值类型。几件事都以它为单位、不再往里细分：
设置文件被外部改写时按分支合并；iCloud 同步时每个分支占一个键，`@CloudSynchronized` 标在分支上；两台设备
同时改同一分支，后写的整体胜出。所以只属于本机的字段要放进单独的分支。见 [SettingsWindow](SettingsWindow.md)
与提案 [0049](Evolutions/0049-settings-external-change-reload.md)、[0050](Evolutions/0050-settings-icloud-sync.md)。

### 属性表（property table）

`SettingsModel.persistedProperties`：每个持久化的分支一项（`PersistedProperty`），带名字、读写编码的闭包和
是否同步的标记。由 `@SettingsModel` 宏生成。没有属性表的模型，外部改动只能整体采纳，也不能同步。见提案
[0048](Evolutions/0048-settings-model-macro.md)。

### 持久化基准（persisted baseline）

`SettingsStore` 记下的「存储里现在是什么」：每个分支在最近一次读盘、写盘或合并时的编码。内存里某个分支的
编码与基准不同，说明这台设备改过它、还没写盘；外部回读和 iCloud 同步都靠这一点决定保留本机的值还是采纳
外来的值。见提案 [0049](Evolutions/0049-settings-external-change-reload.md)。

### 首次对齐（first reconcile）

iCloud 同步每次启动时——应用启动后第一次加载，或用户重新打开同步开关——把每个同步分支与 iCloud 上的键
对一遍：iCloud 有值就采纳（本机改过、还没写盘的分支除外）；缺这个键、而本机基准来自真实文件时才上传本机值。
所以打开同步时，iCloud 上已有的值胜出。见提案 [0050](Evolutions/0050-settings-icloud-sync.md)、
[0052](Evolutions/0052-settings-icloud-sync-toggle.md)。

### 主窗口（primary window）

`WindowLifecycleController` 的用语：Dock 图标代表的那种窗口。文档 App 里是文档窗口，其他 App 里是有标题栏、
不是面板的窗口，delegate 可以改。与 AppKit 的 main window（`NSWindow.isMainWindow`，当前正在操作的那一个）
不是一回事：主窗口可以同时有好几个，也可以都不是 main。见[指南](WindowLifecycle.md)。

### 历史

本表原有的五条（`ExclaveCore / ExclaveKit`、`field 与 column`、`guest 进程`、`style（呈现样式）`、
`platform（本项目含义）`）全部随 RunningApplicationKit 并入时登记，已在 2026-09-05
随 [0014](Evolutions/0014-running-application-merge.md) 的撤销一并移除 —— 它们描述的代码
不在本库中了。需要查阅的话，它们仍在原仓库
[`Mx-Iris/RunningApplicationKit`](https://github.com/Mx-Iris/RunningApplicationKit) 的术语表里。
