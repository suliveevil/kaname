# AX 菜单扫描

<cite>
**本文引用的文件**   
- [MenuScanner.swift](file://Kaname/Core/AX/MenuScanner.swift)
- [CatalogLoader.swift](file://Kaname/Core/AX/CatalogLoader.swift)
- [AppDirectory.swift](file://Kaname/Core/AX/AppDirectory.swift)
- [BuiltInCatalog.swift](file://Kaname/Core/Pure/BuiltInCatalog.swift)
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [AppContextService.swift](file://Kaname/Core/AX/AppContextService.swift)
- [AppPermissions.swift](file://Kaname/Core/AX/AppPermissions.swift)
- [PermissionCenter.swift](file://Kaname/Core/AX/PermissionCenter.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
- [ChordComposition.swift](file://Kaname/Core/Pure/ChordComposition.swift)
- [MenuShortcutModifiers.swift](file://Kaname/Core/Pure/MenuShortcutModifiers.swift)
- [MenuContentPolicy.swift](file://Kaname/Core/Pure/MenuContentPolicy.swift)
- [WorkspaceObservation.swift](file://Kaname/Core/AX/WorkspaceObservation.swift)
- [EngineState.swift](file://Kaname/Core/Engine/EngineState.swift)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与稳定性建议](#性能与稳定性建议)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 简介
本文说明 Kaname 如何通过 macOS Accessibility API 递归遍历前台应用的菜单栏和菜单树，并把这些菜单项聚合为可搜索、可执行的快捷键目录。文档面向两类读者：
- 初学者：解释 AX UIElement、NSAccessibilityMenu 和菜单树结构；说明什么是“应用菜单”“菜单栏”“子菜单”“菜单项”。
- 高级开发者：说明扫描协议、失败重试、AX 会话生命周期、缓存策略，以及与 CatalogCoordinator 的协作方式。

关键概念：
- AX UIElement：macOS Accessibility 框架中的元素句柄，代表一个窗口、按钮、菜单或菜单项。AXUIElement 是 Core Foundation 类型，不是线程安全的 Swift 对象，但单个句柄在保留期间的属性读取和发送操作由系统负责线程安全。
- NSAccessibilityMenu / AXUIElement 菜单：在代码中不直接持有 `NSAccessibilityMenu` 实例，而是通过 `AXMenuBarAttribute` 获取菜单栏，再通过子元素枚举展开菜单树。
- 菜单树：菜单栏包含多个顶级菜单项（如“文件”“编辑”），每个顶级菜单下又可能包含下拉菜单，下拉菜单内再包含命令行或文件夹式子菜单。

## 项目结构
AX 菜单扫描相关代码主要分布在以下模块：
- `Core/AX`：扫描器、目录加载器、权限、工作区观察、应用上下文。
- `Core/Pure`：纯数据模型，如 `BindingItem`、修饰符解码、菜单内容策略。
- `Core/Engine`：协调层，决定何时扫描、如何合并结果、如何处理过期状态。
- `UI` 和其他模块仅消费最终目录快照，不直接调用 AX。

```mermaid
graph TB
    Coordinator["CatalogCoordinator<br/>协调扫描与发布"] --> Loader["CatalogLoader<br/>缓存、超时、回退"]
    Loader --> Scanner["MenuScanner<br/>递归遍历 AX 菜单树"]
    Scanner --> Policy["MenuContentPolicy<br/>命令 vs 数据菜单决策"]
    Loader --> BuiltIn["BuiltInCatalog<br/>内置快捷方式目录"]
    Loader --> Cache["MenuScanCache<br/>磁盘缓存"]
    Coordinator --> State["EngineState<br/>全局引擎状态"]
    Coordinator --> AppDir["AppDirectory<br/>运行中的应用列表"]
    Loader --> Context["AppContextService<br/>前台应用"]
```

**图表来源**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [CatalogLoader.swift:1-200](file://Kaname/Core/AX/CatalogLoader.swift#L1-L200)
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)
- [BuiltInCatalog.swift:1-147](file://Kaname/Core/Pure/BuiltInCatalog.swift#L1-L147)
- [AppDirectory.swift:1-50](file://Kaname/Core/AX/AppDirectory.swift#L1-L50)
- [AppContextService.swift:1-78](file://Kaname/Core/AX/AppContextService.swift#L1-L78)
- [EngineState.swift:1-200](file://Kaname/Core/Engine/EngineState.swift#L1-L200)

**章节来源**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [CatalogLoader.swift:1-200](file://Kaname/Core/AX/CatalogLoader.swift#L1-L200)
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [AppDirectory.swift:1-50](file://Kaname/Core/AX/AppDirectory.swift#L1-L50)

## 核心组件
- `MenuScanner`：后台扫描器，从进程 ID 出发读取 AX 菜单栏，递归遍历菜单项，解析标题、键等价、修饰符、启用状态和层级路径。
- `CatalogLoader`：扫描入口与缓存层，负责并发控制、超时、内存缓存、磁盘缓存、内置目录回退。
- `AppDirectory`：维护运行中的应用标识、Bundle ID、名称和图标，供面板按应用过滤。
- `BuiltInCatalog`：内置快捷方式集合，作为 AX 不可用时的降级源。
- `CatalogCoordinator`：协调前台应用变化、扫描调度、结果发布和 UI 状态更新。
- `AppContextService`：跟踪前台应用，区分“拥有菜单栏的应用”和“真正的前台应用”。
- `BindingItem`：扫描结果的统一数据模型，携带键组合、标题、分组路径、启用状态、来源、AX 路径等。
- `MenuShortcutModifiers`：将 AX 修饰符位图转换为内部修饰符集合。
- `MenuContentPolicy`：判断菜单是“命令菜单”还是“数据列表”，避免把浏览历史、书签列表当作命令扫描。

**章节来源**
- [MenuScanner.swift:1-332](file://Kaname/Core/AX/MenuScanner.swift#L1-L332)
- [CatalogLoader.swift:1-434](file://Kaname/Core/AX/CatalogLoader.swift#L1-L434)
- [AppDirectory.swift:1-50](file://Kaname/Core/AX/AppDirectory.swift#L1-L50)
- [BuiltInCatalog.swift:1-147](file://Kaname/Core/Pure/BuiltInCatalog.swift#L1-L147)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [AppContextService.swift:1-78](file://Kaname/Core/AX/AppContextService.swift#L1-L78)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [MenuShortcutModifiers.swift:1-49](file://Kaname/Core/Pure/MenuShortcutModifiers.swift#L1-L49)
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)

## 架构总览
Kaname 的菜单扫描流程分为三层：
1. **协调层**：`CatalogCoordinator` 根据前台应用决定是否扫描、何时刷新、如何发布结果。
2. **加载层**：`CatalogLoader` 管理并发、超时、内存缓存和磁盘缓存，并在 AX 不可用时选择内置目录。
3. **扫描层**：`MenuScanner` 通过 AX 遍历菜单栏和菜单树，产出 `BindingItem` 和 AX 元素映射。

```mermaid
sequenceDiagram
    participant UI as "界面"
    participant Coordinator as "CatalogCoordinator"
    participant Loader as "CatalogLoader"
    participant Scanner as "MenuScanner"
    participant AX as "macOS AX"
    participant Cache as "磁盘缓存"
    participant BuiltIn as "BuiltInCatalog"

    UI->>Coordinator: "重新加载目录"
    Coordinator->>Coordinator: "检查前台应用、生成版本号"
    Coordinator->>Loader: "load(app, query)"
    Loader->>Loader: "查询内存缓存"
    alt 内存命中且未过期
        Loader-->>Coordinator: "返回缓存快照"
    else 未命中
        Loader->>Cache: "尝试恢复磁盘缓存"
        alt 磁盘缓存有效
            Loader-->>Coordinator: "返回恢复快照"
        else 需要真实扫描
            Loader->>Scanner: "scan(pid, bundleID)"
            Scanner->>AX: "读取菜单栏"
            Scanner->>AX: "递归遍历菜单"
            Scanner-->>Loader: "ScannedMenu"
            Loader->>Cache: "保存成功扫描"
            Loader-->>Coordinator: "返回扫描快照"
        end
    end
    alt AX 无菜单且允许内置
        Loader->>BuiltIn: "items(language)"
        BuiltIn-->>Loader: "内置条目"
    end
    Coordinator-->>UI: "发布目录、冲突、搜索语料"
```

**图表来源**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [CatalogLoader.swift:201-434](file://Kaname/Core/AX/CatalogLoader.swift#L201-L434)
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [BuiltInCatalog.swift:1-147](file://Kaname/Core/Pure/BuiltInCatalog.swift#L1-L147)

## 详细组件分析

### MenuScanner：AX 菜单递归扫描器
`MenuScanner` 的核心职责是从前台应用的进程 ID 读取 AX 菜单栏，然后递归遍历菜单项。它不直接依赖 SwiftUI 或主线程，而是在后台队列执行，避免阻塞界面。

关键点：
- 使用 `AXIsProcessTrusted()` 检测 AX 权限。
- 创建应用 AX 元素并设置消息超时，防止繁忙应用阻塞扫描。
- 读取 `kAXMenuBarAttribute` 获得菜单栏。
- 遍历菜单栏子项，跳过 Apple 菜单（除非显式开启）。
- 对每个下拉菜单判断是“命令菜单”还是“数据菜单”。
- 递归收集菜单项标题、键等价、修饰符、启用状态和 AX 路径。
- 限制最大深度和最大条目数，避免大型历史或书签菜单拖垮系统。

```mermaid
flowchart TD
    Start["开始扫描"] --> CheckTrust["检查 AX 信任"]
    CheckTrust -->|未授权| ReturnDenied["返回权限拒绝状态"]
    CheckTrust -->|已授权| CreateApp["创建应用 AX 元素"]
    CreateApp --> SetTimeout["设置 AX 消息超时"]
    SetTimeout --> GetMenuBar["读取菜单栏"]
    GetMenuBar -->|无菜单栏| ReturnUnavailable["返回菜单栏不可用"]
    GetMenuBar --> IterateBar["遍历菜单栏顶级项"]
    IterateBar --> FilterApple{"是否 Apple 菜单？"}
    FilterApple -->|跳过| NextBar["下一个顶级项"]
    FilterApple -->|保留| IterateMenus["遍历下拉菜单"]
    IterateMenus --> DecideData{"是否数据菜单？"}
    DecideData -->|是| LimitVisit["只读命令前缀"]
    DecideData -->|否| VisitAll["访问全部子项"]
    LimitVisit --> Collect["收集菜单项"]
    VisitAll --> Collect
    Collect --> DepthCheck{"深度或条目上限？"}
    DepthCheck -->|达到上限| Stop["停止递归"]
    DepthCheck -->|未达到| Recurse["递归子菜单"]
    Recurse --> Collect
    Stop --> Done["返回扫描结果"]
```

**图表来源**
- [MenuScanner.swift:1-332](file://Kaname/Core/AX/MenuScanner.swift#L1-L332)
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)

#### 如何启动一次菜单扫描
从调用方角度看，不需要直接构造 `MenuScanner`。通常路径是：
1. `AppContextService` 发现前台应用变化。
2. `CatalogCoordinator.reload(force:)` 发起扫描。
3. `CatalogLoader.load(...)` 进入缓存和超时逻辑。
4. 最终调用 `MenuScanner.scan(pid, bundleID, showAppleMenu)`。

因此，“启动一次菜单扫描”的代码示例可以理解为：
- 调用入口：[CatalogCoordinator.reload](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)。
- 加载入口：[CatalogLoader.load](file://Kaname/Core/AX/CatalogLoader.swift#L1-L200)。
- 实际扫描：[MenuScanner.scan](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)。

**章节来源**
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [CatalogLoader.swift:1-200](file://Kaname/Core/AX/CatalogLoader.swift#L1-L200)

#### 如何遍历菜单节点
`MenuScanner.readMenuBarItem` 遍历菜单栏顶级项；`readMenu` 遍历下拉菜单；`collect` 递归遍历子菜单。每次递归时：
- 读取标题。
- 读取子菜单。
- 提取键组合。
- 如果是叶子且有键组合，或处于“保留无键命令”的数据菜单前缀区域，则加入结果。
- 否则继续递归子菜单。

**章节来源**
- [MenuScanner.swift:1-332](file://Kaname/Core/AX/MenuScanner.swift#L1-L332)

#### 如何处理禁用菜单项
`collect` 会读取 `kAXEnabledAttribute`，默认回退为启用。如果 AX 返回禁用，则 `BindingItem.isEnabled` 为 false。面板仍显示该行，但不应被视为可直接执行的活跃命令。

**章节来源**
- [MenuScanner.swift:201-332](file://Kaname/Core/AX/MenuScanner.swift#L201-L332)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)

#### 如何提取 keyEquivalent 和修饰符组合
AX 提供三类信息：
- 字符键：`kAXMenuItemCmdCharAttribute`。
- 物理虚拟键：`kAXMenuItemCmdVirtualKeyAttribute`。
- 修饰符位图：`kAXMenuItemCmdModifiersAttribute`。

`shortcutChord` 先解码修饰符，再决定优先使用字符键还是物理键，最后生成 `KeyChord.combo`。如果修饰符位图中存在未知位，则拒绝构建快捷键，避免回放错误的组合。

```mermaid
flowchart TD
    ReadChar["读取字符键"] --> ReadVKey["读取虚拟键"]
    ReadVKey --> ReadMod["读取修饰符位图"]
    ReadMod --> Decode["MenuShortcutModifiers.decode"]
    Decode --> Complete{"修饰符可识别？"}
    Complete -->|否| WarnUnknown["记录未知修饰符并放弃快捷键"]
    Complete -->|是| ChoosePrimary{"是否 Option 或 Control？"}
    ChoosePrimary -->|是| UsePhysical["优先物理键"]
    ChoosePrimary -->|否| UseChar["优先字符键"]
    UsePhysical --> BuildChord["构建 KeyChord"]
    UseChar --> BuildChord
    BuildChord --> AddAlternates["补充替代键"]
    AddAlternates --> ReturnChord["返回键组合"]
```

**图表来源**
- [MenuScanner.swift:201-332](file://Kaname/Core/AX/MenuScanner.swift#L201-L332)
- [MenuShortcutModifiers.swift:1-49](file://Kaname/Core/Pure/MenuShortcutModifiers.swift#L1-L49)

**章节来源**
- [MenuScanner.swift:201-332](file://Kaname/Core/AX/MenuScanner.swift#L201-L332)
- [MenuShortcutModifiers.swift:1-49](file://Kaname/Core/Pure/MenuShortcutModifiers.swift#L1-L49)

### CatalogLoader：扫描聚合、缓存与回退
`CatalogLoader` 是扫描系统的中枢。它负责：
- 并发限制：最多同时两个扫描任务。
- 超时保护：单次扫描最长 1.5 秒，超时时返回缓存或内置目录。
- 内存缓存：以应用标识、PID、语言、是否显示 Apple 菜单等为键。
- 磁盘缓存：持久化成功扫描的结果，避免每次打开面板都重新遍历 AX。
- 内置目录回退：当 AX 不可用、菜单栏不可见或应用没有可用菜单时，返回内置快捷方式。

```mermaid
classDiagram
    class CatalogLoader {
        +load(app, language, includeBuiltIn, showAppleMenu, force) CatalogSnapshot
        +load(app, query) CatalogSnapshot
        +resolveElement(atAxPath, pid, expectingTitle) ResolvedAXElement?
        +invalidateMemory() void
        +invalidateAll() void
        -scan(request) CatalogSnapshot
        -fallbackSnapshot(for request) CatalogSnapshot
        -builtInItems(for request) [BindingItem]
        -cachedSnapshot(for key) CatalogSnapshot?
        -store(snapshot, for key) void
    }

    class CatalogSnapshot {
        +items [BindingItem]
        +elements [String: AXUIElement]
        +hasMenuBar bool
        +scannedAt Date
        +readDuration TimeInterval
        +appIdentity String
        +appPID pid_t?
        +state ScanState
        +usedBuiltInCatalog bool
    }

    CatalogLoader --> CatalogSnapshot : "生产"
    CatalogLoader --> MenuScanner : "调用"
    CatalogLoader --> BuiltInCatalog : "回退"
```

**图表来源**
- [CatalogLoader.swift:1-434](file://Kaname/Core/AX/CatalogLoader.swift#L1-L434)
- [BuiltInCatalog.swift:1-147](file://Kaname/Core/Pure/BuiltInCatalog.swift#L1-L147)

#### 内置目录回退机制
回退发生在 `CatalogLoader.scan` 中：
1. 如果 AX 扫描得到有菜单栏且非空菜单，则直接使用扫描结果。
2. 如果菜单栏不可用但有上次有效的“占位扫描”，则恢复该快照，保持应用自身菜单行，但不附带可点击的 AX 元素。
3. 如果允许内置目录且上述路径都失败，则使用 `BuiltInCatalog.items(language)` 填充结果。
4. 如果禁止内置目录，则返回空目录。

此外，`fallbackSnapshot` 会在扫描被抢占或超时时再次尝试内存缓存、磁盘缓存或内置目录，确保 UI 不会一直等待。

**章节来源**
- [CatalogLoader.swift:201-434](file://Kaname/Core/AX/CatalogLoader.swift#L201-L434)
- [BuiltInCatalog.swift:1-147](file://Kaname/Core/Pure/BuiltInCatalog.swift#L1-L147)

### AppDirectory：应用目录
`AppDirectory` 维护用户可见的运行应用列表。它监听 `NSWorkspace` 的启动和终止通知，过滤掉辅助进程、无 Bundle ID 的应用和 Kaname 自身，并按本地化名称排序。

`AppEntry` 包含：
- PID。
- Bundle ID。
- 应用名称。
- 图标。

注意：`AppDirectory` 主要负责“有哪些应用”，不负责 AX 菜单；AX 菜单属于 `FrontmostApp` 和 `CatalogLoader` 的职责范围。

**章节来源**
- [AppDirectory.swift:1-50](file://Kaname/Core/AX/AppDirectory.swift#L1-L50)
- [WorkspaceObservation.swift:1-38](file://Kaname/Core/AX/WorkspaceObservation.swift#L1-L38)

### BindingItem：扫描结果数据模型
`BindingItem` 是所有来源的统一表示，包括 AX 菜单、内置目录、系统热键和用户配置。它的关键字段包括：
- `chord`：键组合。
- `title`：清理后的标题。
- `group`：菜单路径，例如 `["文件", "打开"]`。
- `isEnabled`：是否启用。
- `source`：来源类型。
- `appBundleID`：所属应用。
- `axPath`：AX 菜单树中的索引路径，用于后续定位 AX 元素。
- `usageKey` 和 `id`：用于统计和 SwiftUI 身份。

**章节来源**
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)

### CatalogCoordinator：与 CatalogLoader 的协作
`CatalogCoordinator` 不直接调用 AX，而是：
- 获取前台应用。
- 防止扫描 Kaname 自身。
- 标记“正在扫描”。
- 调用 `catalogLoader.load`。
- 丢弃旧版本扫描结果。
- 保留上一次有效目录，避免强制重扫后出现短暂空白。
- 更新 `EngineState.catalog`、冲突、搜索语料和面板状态。
- 输出诊断日志，包括是否有菜单栏、是否使用内置目录、扫描时长和状态码。

**章节来源**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [EngineState.swift:1-200](file://Kaname/Core/Engine/EngineState.swift#L1-L200)

## 依赖关系分析
AX 菜单扫描的依赖链如下：
- `CatalogCoordinator` 依赖 `CatalogLoader`、`AppDirectory`、`EngineState`。
- `CatalogLoader` 依赖 `MenuScanner`、`BuiltInCatalog`、磁盘缓存和权限探测。
- `MenuScanner` 依赖 `AXValueReader`、`MenuContentPolicy`、`Sanitizer`、`KeyMapper`、`KeyChord`。
- `AppContextService` 通过 `WorkspaceObservation` 监听前台应用变化。
- `AppPermissions` 和 `PermissionCenter` 提供 AX 权限状态和系统设置跳转。

```mermaid
graph LR
    Coordinator["CatalogCoordinator"] --> Loader["CatalogLoader"]
    Coordinator --> State["EngineState"]
    Coordinator --> Dir["AppDirectory"]
    Loader --> Scanner["MenuScanner"]
    Loader --> BuiltIn["BuiltInCatalog"]
    Scanner --> Policy["MenuContentPolicy"]
    Context["AppContextService"] --> Workspace["WorkspaceObservation"]
    Permissions["AppPermissions"] --> PermissionCenter["PermissionCenter"]
```

**图表来源**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [CatalogLoader.swift:1-434](file://Kaname/Core/AX/CatalogLoader.swift#L1-L434)
- [MenuScanner.swift:1-332](file://Kaname/Core/AX/MenuScanner.swift#L1-L332)
- [AppContextService.swift:1-78](file://Kaname/Core/AX/AppContextService.swift#L1-L78)
- [WorkspaceObservation.swift:1-38](file://Kaname/Core/AX/WorkspaceObservation.swift#L1-L38)
- [AppPermissions.swift:1-200](file://Kaname/Core/AX/AppPermissions.swift#L1-L200)
- [PermissionCenter.swift:1-40](file://Kaname/Core/AX/PermissionCenter.swift#L1-L40)

**章节来源**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [CatalogLoader.swift:1-434](file://Kaname/Core/AX/CatalogLoader.swift#L1-L434)
- [MenuScanner.swift:1-332](file://Kaname/Core/AX/MenuScanner.swift#L1-L332)
- [AppContextService.swift:1-78](file://Kaname/Core/AX/AppContextService.swift#L1-L78)

## 性能与稳定性建议

### 避免在高频回调中重复创建 AXUIElement
- AX 元素应仅在需要时创建，不要在每个 UI 刷新或每个按键事件中反复创建。
- `MenuScanner` 在后台扫描时创建应用元素并设置超时；`CatalogLoader.resolveElement` 使用独立队列重新解析 AX 路径，而不是在主线程上阻塞。
- `CatalogSnapshot.elements` 保存扫描期间创建的 AX 元素映射，便于快速触发命令。

### 注意主线程调用限制
- AX 调用可能阻塞，因此扫描放在 `DispatchQueue` 上。
- `CatalogCoordinator` 是主线程协调者，只负责状态切换和发布结果。
- `AppDirectory`、`AppContextService`、`WorkspaceObservation` 都是主线程观察者，负责接收 `NSWorkspace` 通知。

### 处理权限弹窗阻塞场景
- 对于 Accessibility 权限，`AppPermissions` 明确预注册策略：不直接弹出系统提示，而是引导用户打开系统设置并通过拖拽启用。
- `PermissionCenter.hasAccessibility` 提供线程无关的权限检测。
- `CatalogLoader` 在未授权时不使用缓存绕过，直接进入降级路径，避免误以为已有菜单。

### 控制扫描规模
- 最大条目数：2500。
- 最大深度：7。
- 数据菜单采样：最多读取 8 个子项判断是否数据菜单。
- 大型历史、书签、下载列表只保留顶部命令，不展开全部内容。

### 超时与并发
- 扫描并发上限：2。
- 扫描超时：1.5 秒。
- 超时后返回缓存或内置目录，保证面板不会被卡住。

**章节来源**
- [MenuScanner.swift:1-332](file://Kaname/Core/AX/MenuScanner.swift#L1-L332)
- [CatalogLoader.swift:1-434](file://Kaname/Core/AX/CatalogLoader.swift#L1-L434)
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)
- [AppPermissions.swift:1-200](file://Kaname/Core/AX/AppPermissions.swift#L1-L200)
- [PermissionCenter.swift:1-40](file://Kaname/Core/AX/PermissionCenter.swift#L1-L40)
- [WorkspaceObservation.swift:1-38](file://Kaname/Core/AX/WorkspaceObservation.swift#L1-L38)

## 故障排查指南

### AX 权限缺失
现象：
- 扫描返回权限拒绝状态。
- 面板为空，且没有菜单。

处理：
- 检查 `PermissionCenter.hasAccessibility`。
- 通过 `AppPermissions` 打开系统设置，引导用户启用 Accessibility。
- 不要在代码中频繁调用可能触发系统弹窗的权限请求，尤其是会预注册但未启用的路径。

**章节来源**
- [MenuScanner.swift:1-L100](file://Kaname/Core/AX/MenuScanner.swift#L1-L100)
- [AppPermissions.swift:1-200](file://Kaname/Core/AX/AppPermissions.swift#L1-L200)
- [PermissionCenter.swift:1-40](file://Kaname/Core/AX/PermissionCenter.swift#L1-L40)

### 菜单栏隐藏或不可用
现象：
- 应用本身可能有菜单，但当前全屏、自动隐藏菜单栏、Mission Control 等场景下 AX 无法读取菜单栏。
- 扫描返回“菜单栏不可用”，但可能恢复上次缓存的“占位菜单”。

处理：
- 等待菜单栏恢复后再触发重新扫描。
- 不要立即切换到内置目录，以免用户认为应用完全失去快捷键。
- 如果必须强刷，`CatalogCoordinator` 支持保留上一次目录的策略，避免短暂空白。

**章节来源**
- [MenuScanner.swift:1-L120](file://Kaname/Core/AX/MenuScanner.swift#L1-L120)
- [CatalogLoader.swift:201-L434](file://Kaname/Core/AX/CatalogLoader.swift#L201-L434)
- [CatalogCoordinator.swift:1-L200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)

### AX 对象失效
现象：
- 应用切换、进程重启、菜单结构变化后，之前缓存的 AX 元素可能失效。
- 通过 `axPath` 重新定位时可能找不到元素。

处理：
- `CatalogLoader.resolveElement` 会重新遍历 AX 路径并校验标题。
- 如果找不到目标元素，不应强行使用旧元素，而应视为不可触发。
- 应用变更时调用 `invalidateMemory`，避免继续使用旧 PID 对应的 AX 元素。

**章节来源**
- [CatalogLoader.swift:201-L320](file://Kaname/Core/AX/CatalogLoader.swift#L201-L320)
- [MenuScanner.swift:1-L200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [AppContextService.swift:1-L78](file://Kaname/Core/AX/AppContextService.swift#L1-L78)

### 应用切换
现象：
- 前台应用变化后，面板仍显示旧应用菜单。
- 菜单栏拥有者与前台应用不一致。

处理：
- `AppContextService.refresh` 优先使用菜单栏拥有者，否则回退到前台应用。
- 应用标识或 PID 变化时，清空缓存并触发重新扫描。
- `CatalogCoordinator` 使用版本号丢弃旧扫描结果。

**章节来源**
- [AppContextService.swift:1-L78](file://Kaname/Core/AX/AppContextService.swift#L1-L78)
- [CatalogCoordinator.swift:1-L200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)

### 菜单栏隐藏时的行为与错误恢复
- 扫描发现菜单栏不可用时，返回 `menuBarUnavailable`。
- 如果存在有效的上次扫描占位快照，则恢复其菜单项。
- 如果允许内置目录，则使用内置快捷方式。
- 如果禁止内置目录，则返回空目录。

**章节来源**
- [MenuScanner.swift:1-L120](file://Kaname/Core/AX/MenuScanner.swift#L1-L120)
- [CatalogLoader.swift:201-L434](file://Kaname/Core/AX/CatalogLoader.swift#L201-L434)

## 结论
AX 菜单扫描在 Kaname 中是一个分层清晰的子系统：
- `MenuScanner` 专注 AX 遍历和键组合解析。
- `CatalogLoader` 负责缓存、超时、并发和回退。
- `CatalogCoordinator` 负责协调前台应用变化、扫描生命周期和 UI 状态。
- `AppDirectory` 和 `AppContextService` 提供应用上下文。
- `BuiltInCatalog` 提供稳定降级源。
- `BindingItem` 提供统一数据模型。

对于初学者，最重要的是理解：AX 菜单树不是扁平列表，而是由菜单栏、顶级菜单、下拉菜单、子菜单和菜单项组成的层次结构；扫描必须区分“命令”和“数据”，否则会陷入浏览器历史或书签列表。

对于高级开发者，重点是：AX 调用不能放在高频回调或主线程阻塞路径中；权限、超时、并发、缓存和应用切换必须协同处理；AX 元素失效时必须重新定位，而不能复用旧句柄。