# 目录协调与扫描调度（CatalogCoordinator）

<cite>
**本文引用的文件**   
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [CatalogLoader.swift](file://Kaname/Core/AX/CatalogLoader.swift)
- [MenuScanner.swift](file://Kaname/Core/AX/MenuScanner.swift)
- [AppDirectory.swift](file://Kaname/Core/AX/AppDirectory.swift)
- [MenuScanCache.swift](file://Kaname/Core/AX/MenuScanCache.swift)
- [ScanRequestGate.swift](file://Kaname/Core/Pure/ScanRequestGate.swift)
- [SpaceRescanGate.swift](file://Kaname/Core/Pure/SpaceRescanGate.swift)
- [TriggerNarrowGate.swift](file://Kaname/Core/Pure/TriggerNarrowGate.swift)
- [MenuContentPolicy.swift](file://Kaname/Core/Pure/MenuContentPolicy.swift)
- [MenuCachePolicy.swift](file://Kaname/Core/Pure/MenuCachePolicy.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [EngineState.swift](file://Kaname/Core/Engine/EngineState.swift)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与安全](#性能与安全)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 引言
本文聚焦 Kaname 的“应用菜单目录发现、加载、缓存与失效”链路，围绕 `CatalogCoordinator` 如何协调 `MenuScanner`、`CatalogLoader`、`AppDirectory` 与 `MenuScanCache` 展开。文档说明以下问题：
- 前台应用菜单树如何被扫描、合并内置目录并写入缓存。
- 应用启动、焦点变化、Space 切换、菜单栏隐藏或显示、用户手动重扫等场景如何触发 `ScanRequestGate`、`SpaceRescanGate` 与 `TriggerNarrowGate`。
- 内存缓存与磁盘缓存策略，以及 `MenuContentPolicy`、`MenuCachePolicy` 对数据菜单、标题清理与内容裁剪的作用。
- 与 `ShortcutEngine`、`ConflictCenter` 的关系：目录变更后如何重新计算冲突列表与面板结果。
- AX API 调用成本、后台并发、权限检查与错误回退到内置目录的安全设计。

## 项目结构
与目录协调和扫描调度直接相关的代码分布在三个层次：
- 引擎层：`ShortcutEngine` 装配协作对象，`CatalogCoordinator` 决定扫描什么、为谁扫描、何时发布。
- AX 层：`CatalogLoader` 管理扫描生命周期、并发与两级缓存；`MenuScanner` 通过 Accessibility API 遍历菜单；`MenuScanCache` 持久化菜单条目；`AppDirectory` 提供可作用域的前台应用列表。
- 纯逻辑层：`ScanRequestGate` 去重最新请求；`SpaceRescanGate` 合并 Space 切换重复重扫；`TriggerNarrowGate` 处理触发键释放后的面板过滤；`MenuContentPolicy` 区分命令菜单与数据菜单；`MenuCachePolicy` 定义磁盘缓存指纹、有效期与替身规则。

```mermaid
graph TB
    Engine["ShortcutEngine<br/>装配与协调"] --> Coordinator["CatalogCoordinator<br/>扫描决策与发布"]
    Coordinator --> Loader["CatalogLoader<br/>并发扫描与缓存"]
    Loader --> Scanner["MenuScanner<br/>AX 菜单遍历"]
    Loader --> DiskCache["MenuScanCache<br/>JSON 磁盘缓存"]
    Coordinator --> AppDir["AppDirectory<br/>运行中的应用列表"]
    Loader --> Policy["MenuCachePolicy<br/>指纹与过期"]
    Scanner --> ContentPolicy["MenuContentPolicy<br/>数据菜单过滤"]
    Engine --> Conflict["ConflictCenter<br/>跨应用冲突扫描"]
    Coordinator --> State["EngineState<br/>共享状态"]
```

**图表来源**
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [CatalogLoader.swift](file://Kaname/Core/AX/CatalogLoader.swift)
- [MenuScanner.swift](file://Kaname/Core/AX/MenuScanner.swift)
- [MenuScanCache.swift](file://Kaname/Core/AX/MenuScanCache.swift)
- [AppDirectory.swift](file://Kaname/Core/AX/AppDirectory.swift)
- [MenuCachePolicy.swift](file://Kaname/Core/Pure/MenuCachePolicy.swift)
- [MenuContentPolicy.swift](file://Kaname/Core/Pure/MenuContentPolicy.swift)
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [EngineState.swift](file://Kaname/Core/Engine/EngineState.swift)

**章节来源**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [CatalogLoader.swift:1-200](file://Kaname/Core/AX/CatalogLoader.swift#L1-L200)
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [MenuScanCache.swift:1-200](file://Kaname/Core/AX/MenuScanCache.swift#L1-L200)
- [AppDirectory.swift:1-50](file://Kaname/Core/AX/AppDirectory.swift#L1-L50)

## 核心组件
- `CatalogCoordinator`：主线程协调器。负责选择前台应用、构造 `CatalogQuery`、递增生成号、启动后台扫描、丢弃过时结果、更新 `EngineState`、重新计算冲突、重建面板并刷新搜索索引。
- `CatalogLoader`：非隔离扫描器。维护并发队列、信号量、内存缓存与请求门控；按应用身份、进程号、语言、是否包含 Apple 菜单构建缓存键；在 AX 不可用时回退到内置目录。
- `MenuScanner`：AX 遍历器。设置应用元素消息超时，限制最大条目数与深度，跳过系统 Apple 菜单，使用 `MenuContentPolicy` 识别数据菜单，并为可执行行保留 `AXUIElement` 路径。
- `MenuScanCache`：磁盘缓存。以 JSON 存储每个应用的条目、扫描时间与设置指纹，并通过控制文件统一失效；支持正常读取、隐藏菜单栏时的“替身”条目与仅用于展示的旧条目查询。
- `AppDirectory`：运行应用目录。监听应用启动与终止通知，过滤非普通激活的应用、无 bundle ID 的应用与本进程，输出排序后的 `AppEntry`。
- `ScanRequestGate`：请求去重。为每次扫描分配唯一 token，只有最新 token 被视为当前请求；`ScanAdmission` 根据 token 与截止时间决定是否抢占扫描槽位。
- `SpaceRescanGate`：Space 重扫合并。同一进程在短时间窗口内重复触发强制重扫会被丢弃；不同进程立即放行。
- `TriggerNarrowGate`：触发键窄化门。当面板由修饰键打开且仍按住触发键时不缩小列表；释放后清除等待状态；不再按住则进入常规过滤。
- `MenuContentPolicy`：菜单内容策略。按名称识别浏览器历史、书签、阅读列表、下载等数据菜单，限制子节点访问数量，区分命令前缀与数据正文，避免面板被大量无快捷键条目淹没。
- `MenuCachePolicy`：磁盘缓存策略。定义 schema 版本、十分钟内可用的菜单缓存、十二小时内可用于隐藏菜单栏的替身条目，以及基于 fingerprint 的统一失效规则。

**章节来源**
- [CatalogCoordinator.swift:1-299](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L299)
- [CatalogLoader.swift:1-434](file://Kaname/Core/AX/CatalogLoader.swift#L1-L434)
- [MenuScanner.swift:1-332](file://Kaname/Core/AX/MenuScanner.swift#L1-L332)
- [MenuScanCache.swift:1-214](file://Kaname/Core/AX/MenuScanCache.swift#L1-L214)
- [AppDirectory.swift:1-50](file://Kaname/Core/AX/AppDirectory.swift#L1-L50)
- [ScanRequestGate.swift:1-54](file://Kaname/Core/Pure/ScanRequestGate.swift#L1-L54)
- [SpaceRescanGate.swift:1-33](file://Kaname/Core/Pure/SpaceRescanGate.swift#L1-L33)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)
- [MenuCachePolicy.swift:1-83](file://Kaname/Core/Pure/MenuCachePolicy.swift#L1-L83)

## 架构总览
`CatalogCoordinator.reload` 是前台应用菜单扫描的主入口之一。它先做 UI 前置判断：不在预览模式、存在前台应用、不是 Kaname 自身进程；随后标记“正在扫描”，递增 `catalogGeneration`，并在后台任务中调用 `CatalogLoader.load`。

`CatalogLoader.load` 会先检查内存缓存，再尝试从 `MenuScanCache` 恢复磁盘缓存；若都不可用，则调用 `MenuScanner.scan` 遍历 AX 菜单。扫描成功且菜单栏可用时写入磁盘缓存；若菜单栏不可用但存在较新的历史条目，则使用“替身”条目；否则按是否启用内置目录返回空目录或内置命令。最终结果回到主线程，`CatalogCoordinator` 只接受最新 generation 的结果，然后重新计算冲突、清空搜索相关缓存、重建面板并刷新搜索。

```mermaid
sequenceDiagram
    participant User as "用户操作"
    participant Engine as "ShortcutEngine"
    participant Coord as "CatalogCoordinator"
    participant Loader as "CatalogLoader"
    participant Gate as "ScanRequestGate"
    participant Scan as "MenuScanner"
    participant Cache as "MenuScanCache"
    participant Conflict as "ConflictCenter"

    User->>Engine: "触发重扫或界面切换"
    Engine->>Coord: "reload(force, preserveOnEmpty)"
    Coord->>Coord: "检查预览、前台应用、自身进程"
    Coord->>Coord: "递增 catalogGeneration"
    Coord->>Loader: "load(app, query)"
    Loader->>Gate: "begin() 获取 token"
    Loader->>Loader: "检查内存缓存与截止时间"
    alt 内存缓存命中
        Loader-->>Coord: "返回 CatalogSnapshot"
    else 需要磁盘缓存
        Loader->>Cache: "load(identity, fingerprint)"
        alt 磁盘缓存可用
            Loader-->>Coord: "返回恢复快照"
        else 需要真实扫描
            Loader->>Scan: "scan(pid, bundleID, showAppleMenu)"
            Scan-->>Loader: "ScannedMenu"
            Loader->>Cache: "save(...) 或 loadStandIn(...)"
            Loader-->>Coord: "返回 CatalogSnapshot"
        end
    end
    Coord->>Coord: "丢弃过时 generation 的结果"
    Coord->>Conflict: "recomputeConflicts(items)"
    Coord->>Coord: "清空搜索缓存并重建面板"
    Coord-->>User: "面板显示最新菜单树"
```

**图表来源**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [CatalogLoader.swift:1-434](file://Kaname/Core/AX/CatalogLoader.swift#L1-L434)
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [MenuScanCache.swift:1-200](file://Kaname/Core/AX/MenuScanCache.swift#L1-L200)
- [ScanRequestGate.swift:1-54](file://Kaname/Core/Pure/ScanRequestGate.swift#L1-L54)
- [ConflictCenter.swift:1-200](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L200)

## 详细组件分析

### CatalogCoordinator：扫描决策与发布
`CatalogCoordinator` 的职责不是真正遍历菜单，而是决定“谁、什么时候、是否强制扫描”，并把慢扫描包装成无害的异步发布流程。关键行为包括：
- 拒绝预览模式、无前台应用、自身进程。
- 设置 `isCatalogLoading` 与 `panel.isScanning`，保证设置页与面板加载指示能正确收尾。
- 使用 `catalogGeneration` 确保只有最新扫描发布，避免旧应用扫描覆盖新应用菜单。
- 支持 `preserveOnEmpty`：Space 切换时如果新结果为空且没有菜单栏，保留上一次菜单，防止把用户当前可见的命令列表清掉。
- 成功后更新 `state.catalog`、`state.catalogSize`、`usedBuiltInCatalog`、`scanDuration`、`scanState`，并调用 `recomputeConflicts` 与面板重建。
- 清空 `searchCorpus`、`orderedHitsCache`、`panelFilterCorpus`，因为任何改变菜单或外部绑定的重写都必须让过滤语料失效。

```mermaid
flowchart TD
    Start["重载入口 reload(force, preserveOnEmpty)"] --> Preview{"是否预览模式？"}
    Preview -->|是| Return["直接返回"]
    Preview -->|否| Frontmost{"是否存在前台应用？"}
    Frontmost -->|否| Clear["清理加载状态"]
    Frontmost -->|是| SelfCheck{"是否自身进程？"}
    SelfCheck -->|是| Skip["记录调试日志并返回"]
    SelfCheck -->|否| Mark["标记 isCatalogLoading 与 panel.isScanning"]
    Mark --> Gen["递增 catalogGeneration"]
    Gen --> Load["后台调用 CatalogLoader.load"]
    Load --> Stale{"结果是否过时？"}
    Stale -->|是| Drop["丢弃并清理本次加载标志"]
    Stale -->|否| Empty{"preserveOnEmpty 且新结果为空？"}
    Empty -->|是| Keep["保留上次目录并停止扫描标志"]
    Empty -->|否| Publish["发布 CatalogSnapshot"]
    Publish --> Conflicts["重新计算冲突"]
    Conflicts --> Panel["重建面板并刷新搜索"]
    Panel --> End["结束"]
```

**图表来源**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)

**章节来源**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)

### CatalogLoader：并发扫描、内存缓存与磁盘缓存
`CatalogLoader` 是扫描链路的执行中心。其关键设计点如下：
- 并发控制：`scanQueue` 最多允许两个并发扫描，`scanSlots` 信号量限制同时运行的扫描数；元素解析走独立的 `elementQueue`，避免阻塞点击路径。
- 请求门控：每个 `load` 调用通过 `ScanRequestGate.begin()` 获取 token，过期请求不会抢占扫描槽位，也不会发布结果。
- 截止时间：单个扫描最长 1.5 秒；超过截止时间的请求会回答降级快照，而不是让用户长时间等待 AX 服务器。
- 内存缓存：`timeToLive = 20` 秒；缓存键包含应用 identity、pid、是否包含 Apple 菜单、语言与是否显示 Apple 菜单。
- 磁盘缓存：优先尝试 `MenuScanCache.load`，失败时记录 miss 原因；成功恢复后写入内存缓存并缩短 `readDuration`。
- 错误回退：菜单栏不可用且存在较新的历史条目时使用“替身”条目；否则按 `includeBuiltIn` 决定是否返回内置目录。
- 缓存淘汰：内存缓存超过 24 项后删除最旧的条目，避免长期运行占用过多内存。

```mermaid
classDiagram
    class CatalogLoader {
        - scanQueue : "并发扫描队列"
        - scanSlots : "扫描信号量"
        - elementQueue : "元素解析队列"
        - cache : "内存缓存"
        - timeToLive : "20秒"
        - requestGate : "ScanRequestGate"
        - scanDeadline : "1.5秒"
        + load(app, language, includeBuiltIn, showAppleMenu, force) CatalogSnapshot
        + invalidateMemory() void
        + invalidateAll() void
        - scan(request) CatalogSnapshot
        - fallbackSnapshot(request) CatalogSnapshot
        - cachedSnapshot(key) CatalogSnapshot?
        - store(snapshot, key) void
    }

    class MenuScanner {
        + scan(pid, bundleID, showAppleMenu) ScannedMenu
        + element(atAxPath, pid, expectingTitle) AXUIElement?
    }

    class MenuScanCache {
        + load(identity, fingerprint, now) Result
        + loadStandIn(identity, fingerprint, now) Entry?
        + save(identity, fingerprint, items, now) void
        + invalidateAll() void
    }

    class ScanRequestGate {
        + begin() UInt64
        + isCurrent(token) Bool
    }

    CatalogLoader --> MenuScanner : "遍历 AX 菜单"
    CatalogLoader --> MenuScanCache : "读写磁盘缓存"
    CatalogLoader --> ScanRequestGate : "请求去重"
```

**图表来源**
- [CatalogLoader.swift:1-434](file://Kaname/Core/AX/CatalogLoader.swift#L1-L434)
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [MenuScanCache.swift:1-200](file://Kaname/Core/AX/MenuScanCache.swift#L1-L200)
- [ScanRequestGate.swift:1-54](file://Kaname/Core/Pure/ScanRequestGate.swift#L1-L54)

**章节来源**
- [CatalogLoader.swift:1-434](file://Kaname/Core/AX/CatalogLoader.swift#L1-L434)

### MenuScanner：AX 遍历与内容过滤
`MenuScanner` 是实际调用 Accessibility API 的部分，因此必须严格控制风险：
- 权限检查：若当前进程未获得辅助功能权限，直接返回 `.permissionDenied`，而不是伪装成“没有菜单”。
- 超时保护：为应用元素设置 0.35 秒消息超时，避免 AX 服务器卡住导致整个扫描挂起。
- 菜单条检测：若无法读取菜单栏属性，返回 `.menuBarUnavailable`，供上层使用历史“替身”条目。
- 容量限制：最大条目数为 2500，最大递归深度为 7；超过限制时记录警告，而不是无限遍历。
- Apple 菜单：默认跳过系统 Apple 菜单，可通过 `showAppleMenu` 开启。
- 数据菜单过滤：对浏览器历史、书签、阅读列表、下载等菜单使用 `MenuContentPolicy`，只保留顶部命令，避免面板被大量无快捷键的数据行填满。
- 路径还原：保存 `AXUIElement` 的路径；当从磁盘缓存恢复条目后，点击行时重新解析路径并校验标题，防止菜单变化后误触旧命令。

```mermaid
flowchart TD
    Enter["MenuScanner.scan(pid, bundleID, showAppleMenu)"] --> Trust{"辅助功能已授权？"}
    Trust -->|否| Denied["返回 permissionDenied"]
    Trust -->|是| Create["创建 AX 应用元素并设置超时"]
    Create --> MenuBar{"能否读取菜单栏？"}
    MenuBar -->|否| Unavailable["返回 menuBarUnavailable"]
    MenuBar -->|是| Iterate["遍历顶级菜单项"]
    Iterate --> Apple{"是否为 Apple 菜单？"}
    Apple -->|是 且隐藏| NextItem["跳过"]
    Apple -->|否| ReadMenu["读取下拉菜单"]
    ReadMenu --> Decide["MenuContentPolicy 判断命令或数据"]
    Decide --> Collect["收集 BindingItem 与 AX 路径"]
    Collect --> Cap{"是否达到最大条目数？"}
    Cap -->|是| Warn["记录截断警告"]
    Cap -->|否| Done["返回 ScannedMenu"]
```

**图表来源**
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)

**章节来源**
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)

### MenuScanCache 与 MenuCachePolicy：磁盘缓存策略
磁盘缓存采用“控制文件 + 每应用 JSON 条目”的结构：
- `Control` 记录 schema 版本、设置指纹与更新时间。
- `Entry` 记录菜单条目、扫描时间与设置指纹。
- `MenuScanCache.load` 要求控制文件可读、指纹匹配、条目指纹匹配、条目年龄在十分钟内。
- `MenuScanCache.loadStandIn` 允许更长的十二小时年龄，用于菜单栏隐藏时的“替身”条目。
- `MenuCachePolicy.fingerprint` 将 schema 版本与是否显示 Apple 菜单纳入指纹；schema 升级或设置变化会整体失效。
- `prune` 使用 `ArtifactRetentionPolicy.menuCache` 清理旧条目，同时保护控制文件和最近写入的条目。

```mermaid
flowchart TD
    Load["MenuScanCache.load(identity, fingerprint, now)"] --> Control["读取 control.json"]
    Control --> FpMatch{"控制文件指纹匹配？"}
    FpMatch -->|否| MissControl["返回 control/fingerprint 未命中"]
    FpMatch -->|是| Entry["读取 menus-identity.json"]
    Entry --> EntryFp{"条目指纹匹配？"}
    EntryFp -->|否| MissEntry["返回 entryFingerprint 未命中"]
    EntryFp --> Age{"扫描时间在 10 分钟内？"}
    Age -->|否| MissExpired["返回 expired"]
    Age -->|是| Success["返回 Entry"]
```

**图表来源**
- [MenuScanCache.swift:1-200](file://Kaname/Core/AX/MenuScanCache.swift#L1-L200)
- [MenuCachePolicy.swift:1-83](file://Kaname/Core/Pure/MenuCachePolicy.swift#L1-L83)

**章节来源**
- [MenuScanCache.swift:1-200](file://Kaname/Core/AX/MenuScanCache.swift#L1-L200)
- [MenuCachePolicy.swift:1-83](file://Kaname/Core/Pure/MenuCachePolicy.swift#L1-L83)

### AppDirectory：运行中的应用目录
`AppDirectory` 主要服务于搜索作用域与冲突扫描，不直接参与 AX 菜单扫描：
- 监听 `didLaunchApplicationNotification` 与 `didTerminateApplicationNotification`。
- 过滤 `activationPolicy == .regular`、有 `bundleIdentifier`、不是本进程。
- 输出按本地名称排序的 `AppEntry`，并提供图标。
- `CatalogCoordinator.refreshRunningApps` 将其结果写回 `EngineState.runningApps`。

**章节来源**
- [AppDirectory.swift:1-50](file://Kaname/Core/AX/AppDirectory.swift#L1-L50)
- [CatalogCoordinator.swift:201-299](file://Kaname/Core/Engine/CatalogCoordinator.swift#L201-L299)

### 扫描触发门控：ScanRequestGate、SpaceRescanGate、TriggerNarrowGate
- `ScanRequestGate`：为每次扫描分配递增 token，`isCurrent` 只在 token 非零且等于最新值时返回真。`ScanAdmission.decide` 在抢占扫描槽位前检查是否仍是当前请求且未到截止时间。
- `SpaceRescanGate`：同一进程在 0.75 秒内的后续强制重扫被丢弃；换应用后立即放行。`CatalogPublishPolicy.keepsPrevious` 用于 Space 切换后保留旧目录，避免菜单栏尚未挂回导致面板变空。
- `TriggerNarrowGate`：面板由修饰键打开时，如果触发键仍按下，则不缩小列表；释放后清除等待；不再按住则进入常规过滤。

```mermaid
flowchart TD
    Trigger["触发事件"] --> Type{"事件类型"}
    Type -->|扫描请求| Gate["ScanRequestGate.begin()"]
    Gate --> Current{"isCurrent(token)？"}
    Current -->|否| Drop["丢弃旧请求"]
    Current -->|是| Slot["ScanAdmission.decide(...)"]
    Type -->|Space 切换| Space["SpaceRescanGate.shouldScan(pid, date)"]
    Space --> Allow{"是否应扫描？"}
    Allow -->|否| Suppress["抑制重复重扫"]
    Allow -->|是| Rescan["发起强制重扫"]
    Type -->|修饰键变化| Narrow["TriggerNarrowGate.decision(waitingForRelease, triggerKeyDown)"]
    Narrow --> NarrowDecision{"wait / clearPending / narrow"}
```

**图表来源**
- [ScanRequestGate.swift:1-54](file://Kaname/Core/Pure/ScanRequestGate.swift#L1-L54)
- [SpaceRescanGate.swift:1-33](file://Kaname/Core/Pure/SpaceRescanGate.swift#L1-L33)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)

**章节来源**
- [ScanRequestGate.swift:1-54](file://Kaname/Core/Pure/ScanRequestGate.swift#L1-L54)
- [SpaceRescanGate.swift:1-33](file://Kaname/Core/Pure/SpaceRescanGate.swift#L1-L33)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)

## 依赖关系分析
`ShortcutEngine` 是应用启动后组装所有组件的中心：它持有 `CatalogLoader`、`AppDirectory`、`ConflictCenter`、`PanelSession`、`SearchSession` 等，并通过闭包把 `CatalogCoordinator` 需要的副作用注入进去，例如 `recomputeConflicts`、`resetConflictOwnerFilter`、`publishInputState`、`rebuildPanel`、`refreshSearch`。

`CatalogCoordinator` 不直接持有 `ConflictCenter`，而是通过回调调用 `recomputeConflicts`，从而避免循环依赖。`ConflictCenter` 同样使用 `CatalogLoader` 扫描其他运行应用，并将全局系统绑定与配置工具绑定一起进行冲突检测。

```mermaid
graph TB
    Engine["ShortcutEngine"] --> Coord["CatalogCoordinator"]
    Engine --> Loader["CatalogLoader"]
    Engine --> Dir["AppDirectory"]
    Engine --> Conflict["ConflictCenter"]
    Coord --> Loader
    Coord --> Dir
    Coord --> State["EngineState"]
    Conflict --> Loader
    Conflict --> State
```

**图表来源**
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [CatalogCoordinator.swift:1-299](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L299)
- [ConflictCenter.swift:1-200](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L200)
- [EngineState.swift:1-200](file://Kaname/Core/Engine/EngineState.swift#L1-L200)

**章节来源**
- [ShortcutEngine.swift:1-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L200)
- [CatalogCoordinator.swift:1-299](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L299)
- [ConflictCenter.swift:1-200](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L200)
- [EngineState.swift:1-200](file://Kaname/Core/Engine/EngineState.swift#L1-L200)

## 性能与安全
### 性能特性
- 后台扫描：`CatalogLoader` 使用专用并发队列，避免阻塞主线程。
- 并发上限：最多两个扫描并行，防止前端应用频繁切换时产生爆炸式扫描。
- 扫描槽位等待：最多等待 0.5 秒；超时后回答降级快照，而不是让扫描一直占用槽位。
- 扫描截止时间：1.5 秒；超时时返回内存缓存、磁盘缓存或内置目录，保证 UI 响应。
- 内存缓存：20 秒 TTL，最多保留 24 个快照，避免长期运行累积。
- 磁盘缓存：10 分钟可用；隐藏菜单栏时可延至 12 小时的替身条目。
- 元素解析独立队列：点击行时重新解析 AX 路径，不阻塞面板输入。
- 数据菜单裁剪：避免 Safari 历史、书签等大型数据菜单压垮面板。

### 安全特性
- 权限检查：`MenuScanner` 在未授权时明确返回权限错误，而不是静默返回空菜单。
- AX 超时：应用元素消息超时 0.35 秒，降低卡顿应用的影响。
- 自扫描防护：`CatalogCoordinator` 与 `CatalogLoader` 都拒绝扫描 Kaname 自身进程。
- 标题与路径校验：从磁盘缓存恢复的行在点击时重新解析路径并校验标题，防止菜单变化后误触旧命令。
- 缓存指纹：磁盘缓存与设置指纹强绑定，schema 升级或设置变化会整体失效。
- 错误回退：菜单栏不可用时无缝回退到历史替身条目或内置目录，避免面板完全空白。

[本节为通用性能与安全讨论，不直接分析具体代码片段]

## 故障排查指南
常见症状与对应位置：
- 面板始终显示“正在扫描”：检查 `CatalogCoordinator.clearLoadingState` 是否在所有提前返回路径复位 `isCatalogLoading` 与 `panel.isScanning`；确认 `catalogGeneration` 没有被旧扫描覆盖。
- 切换 Space 后面板变空：检查 `SpaceRescanGate.shouldScan` 是否抑制了重复重扫，以及 `CatalogPublishPolicy.keepsPrevious` 是否在菜单栏不可用时保留旧目录。
- 某些应用菜单缺失：查看 `MenuScanner` 的权限与菜单栏可用性日志，确认是否出现 `.permissionDenied` 或 `.menuBarUnavailable`。
- 缓存命中异常：检查 `MenuScanCache.load` 的控制文件指纹、条目指纹与过期时间；注意 schema 版本变更会导致整批缓存失效。
- 面板搜索结果不一致：确认 `CatalogCoordinator` 在更新目录后清空了 `searchCorpus`、`orderedHitsCache`、`panelFilterCorpus` 与对应 key。
- 冲突列表陈旧：确认 `CatalogCoordinator.recomputeConflicts` 与 `ConflictCenter.recompute` 在目录变更后被调用。

**章节来源**
- [CatalogCoordinator.swift:1-299](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L299)
- [SpaceRescanGate.swift:1-33](file://Kaname/Core/Pure/SpaceRescanGate.swift#L1-L33)
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)
- [MenuScanCache.swift:1-200](file://Kaname/Core/AX/MenuScanCache.swift#L1-L200)
- [ConflictCenter.swift:1-200](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L200)

## 结论
`CatalogCoordinator` 是 Kaname 菜单目录协调的核心：它不直接遍历菜单，而是把前台应用、扫描时机、生成号、缓存失效、冲突重建与面板刷新组织在一起。真正的扫描由 `CatalogLoader` 与 `MenuScanner` 承担，并通过 `ScanRequestGate` 保证请求去重，通过 `SpaceRescanGate` 合并 Space 切换重扫，通过 `TriggerNarrowGate` 处理触发键释放后的面板过滤。`MenuContentPolicy` 避免数据菜单污染面板，`MenuCachePolicy` 保证磁盘缓存随设置与时间失效。与 `ShortcutEngine`、`ConflictCenter` 的协作确保了目录变更后冲突列表与面板结果保持一致。整体设计在 AX API 高成本、权限敏感、应用可能卡顿的背景下，提供了后台并发、超时保护、错误回退与分层缓存的可观测、可维护实现。