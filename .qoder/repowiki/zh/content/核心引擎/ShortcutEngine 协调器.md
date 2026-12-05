# ShortcutEngine 协调器

<cite>
**本文引用的文件**
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [EngineState.swift](file://Kaname/Core/Engine/EngineState.swift)
- [SessionOwnership.swift](file://Kaname/Core/Pure/SessionOwnership.swift)
- [PresentationPorts.swift](file://Kaname/Core/Ports/PresentationPorts.swift)
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [SearchSession.swift](file://Kaname/Core/Engine/SearchSession.swift)
- [PanelSession.swift](file://Kaname/Core/Engine/PanelSession.swift)
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [RowRunner.swift](file://Kaname/Core/Engine/RowRunner.swift)
- [SettingsStore.swift](file://Kaname/Core/Storage/SettingsStore.swift)
- [UsageStore.swift](file://Kaname/Core/Storage/UsageStore.swift)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构定位](#项目结构定位)
3. [核心组件与依赖关系](#核心组件与依赖关系)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [状态模型、会话归属与单一状态源](#状态模型会话归属与单一状态源)
7. [生命周期与关键流程](#生命周期与关键流程)
8. [并发安全与 @MainActor 隔离](#并发安全与-mainactor-隔离)
9. [性能特征与防抖策略](#性能特征与防抖策略)
10. [面向初学者的说明](#面向初学者的说明)
11. [面向高级开发者的扩展点](#面向高级开发者的扩展点)
12. [故障排查指南](#故障排查指南)
13. [结论](#结论)

## 引言
ShortcutEngine 是 Kaname 的“引擎中央控制器”。它不直接负责菜单扫描、Accessibility 元素查找、UI 绘制或磁盘写入，而是把这些职责交给协作者，并集中管理：
- 输入事件到面板、搜索、热键、组合键的生命周期；
- CatalogCoordinator 的扫描结果发布；
- ConflictCenter 的跨应用冲突检测；
- PanelSession 和 SearchSession 的面板与搜索视图状态；
- RowRunner 的行执行；
- SettingsStore 和 UsageStore 的设置与使用统计；
- EngineState 这一供 UI 层订阅的单一状态源；
- 面板/调色板/注入会话的归属、鼠标指针归还、Space 切换诊断与应用启动终止同步。

对初学者来说，ShortcutEngine 的存在是为了避免每个模块互相调用、各自维护可见状态；对高级开发者来说，它是依赖注入、状态分发、防抖合并、后台任务治理、延迟资源恢复和扩展点的中心。

**章节来源**
- [ShortcutEngine.swift:1-1940](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L1940)

## 项目结构定位
ShortcutEngine 位于 `Core/Engine`，是 Core 层中承担编排职责的类。它与以下模块形成清晰边界：
- `Core/Engine`：会话与协调逻辑（PanelSession、SearchSession、CatalogCoordinator、ConflictCenter、RowRunner）。
- `Core/Ports`：引擎对外部 UI 控制器的协议抽象。
- `Core/Storage`：设置与使用统计的持久化。
- `Core/AX`：菜单栏扫描、权限、窗口几何等系统交互。
- `Core/Pure`：纯决策逻辑（过滤、排序、组合键、策略、会话标识）。
- `UI/`：具体 SwiftUI 控制器，通过 PresentationPorts 被构建并回传。

```mermaid
graph TB
    App["App 层<br/>AppDelegate / PreviewScenarios"] --> Engine["ShortcutEngine"]
    Engine --> State["EngineState"]
    Engine --> Ports["PresentationPorts"]
    Engine --> Catalog["CatalogCoordinator"]
    Engine --> Conflict["ConflictCenter"]
    Engine --> Panel["PanelSession"]
    Engine --> Search["SearchSession"]
    Engine --> Runner["RowRunner"]
    Engine --> Settings["SettingsStore"]
    Engine --> Usage["UsageStore"]
    Catalog --> AX["CatalogLoader / MenuScanner"]
    Runner --> AX
    Conflict --> AX
    Settings --> Disk["settings.json"]
    Usage --> Disk
```

**图表来源**
- [ShortcutEngine.swift:1-250](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L250)
- [PresentationPorts.swift:1-98](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L98)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)

**章节来源**
- [ShortcutEngine.swift:1-250](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L250)
- [PresentationPorts.swift:1-98](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L98)

## 核心组件与依赖关系
ShortcutEngine 在初始化时装配以下协作者：

| 协作者 | 职责 | 注入方式 | 主要副作用 |
|---|---|---|---|
| SettingsStore | 设置持久化、迁移、发布变更流 | 构造参数 | 写入 settings.json |
| UsageStore | 使用统计与收藏持久化 | 构造参数 | 写入 usage.json |
| CatalogCoordinator | 决定扫描什么、何时扫描、是否保留旧目录 | lazy 属性 + 回调闭包 | 更新 catalog、scanState、conflicts |
| ConflictCenter | 跨应用冲突扫描、缓存、筛选 | lazy 属性 + ownerName 回调 | 更新 crossAppConflicts |
| PanelSession | 面板行、分页、选择、过滤、行操作 | lazy 属性 + presenters | 重建面板、通知 Karabiner |
| SearchSession | 搜索面板打开/关闭、作用域、搜索结果 | lazy 属性 + presenters | 切换 search.isVisible、刷新 corpus |
| RowRunner | 解析 Accessibility 元素、运行行、拒绝受限项 | lazy 属性 + presenters | 记录使用、弹出提示、注入快捷键 |
| KeyboardMonitor | 全局键盘与鼠标事件 | 内部实例 | 安装 event tap、吞键、转发事件 |
| AppContextService | 前台应用、运行应用列表 | 内部实例 | 发布 frontmost 变化 |
| AppPermissions | 辅助功能与输入监控权限 | 内部实例 | 请求权限、轮询权限 |
| KarabinerBridge | 向 Karabiner 发送面板可见信号 | 内部实例 | 更新全局变量 |
| DiagnosticsReporter | 诊断报告收集 | lazy 属性 | 读取 state/settings/usage |

```mermaid
classDiagram
    class ShortcutEngine {
        +state : EngineState
        +settingsStore : SettingsStore
        +usageStore : UsageStore
        +catalogCoordinator : CatalogCoordinator
        +conflicts : ConflictCenter
        +panel : PanelSession
        +search : SearchSession
        +rowRunner : RowRunner
        +start()
        +stop()
        +apply(settings)
        +reloadCatalog(force,preserveOnEmpty)
        +activatePanel(waitingForTriggerRelease)
        +dismissPanel()
        +publishInputState()
    }
    class EngineState
    class CatalogCoordinator
    class ConflictCenter
    class PanelSession
    class SearchSession
    class RowRunner
    class SettingsStore
    class UsageStore

    ShortcutEngine --> EngineState : "持有"
    ShortcutEngine --> CatalogCoordinator : "协调扫描"
    ShortcutEngine --> ConflictCenter : "触发冲突重算"
    ShortcutEngine --> PanelSession : "打开/关闭/重建"
    ShortcutEngine --> SearchSession : "启动/退出搜索"
    ShortcutEngine --> RowRunner : "执行行"
    ShortcutEngine --> SettingsStore : "订阅设置变更"
    ShortcutEngine --> UsageStore : "读取收藏/使用统计"
```

**图表来源**
- [ShortcutEngine.swift:1-250](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L250)
- [EngineState.swift:1-339](file://Kaname/Core/Engine/EngineState.swift#L1-L339)
- [CatalogCoordinator.swift:1-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L308)
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [SearchSession.swift:1-395](file://Kaname/Core/Engine/SearchSession.swift#L1-L395)
- [RowRunner.swift:1-364](file://Kaname/Core/Engine/RowRunner.swift#L1-L364)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)

**章节来源**
- [ShortcutEngine.swift:1-250](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L250)

## 架构总览
ShortcutEngine 的职责可概括为：**装配协作者 → 订阅系统事件 → 更新 EngineState → 通过 PresentationPorts 驱动 UI**。同时它还统一处理表面会话归属、注入目标同步、光标原点保护、焦点与 Space 诊断，以及应用启动/终止后的内存快照与应用列表同步。

```mermaid
sequenceDiagram
    participant App as "App 层"
    participant Engine as "ShortcutEngine"
    participant Settings as "SettingsStore"
    participant Catalog as "CatalogCoordinator"
    participant Panel as "PanelSession"
    participant Search as "SearchSession"
    participant Runner as "RowRunner"
    participant UI as "UI 控制器"

    App->>Engine: 构造(settingsStore, usageStore, makePresenters)
    Engine->>Settings: 订阅 $settings
    Engine->>Engine: start()
    Engine->>Catalog: reloadCatalog(force/preserveOnEmpty)
    Catalog-->>Engine: 更新 state.catalog / scanState
    Engine->>Panel: rebuildPanel()
    Engine->>Search: refreshSearch()
    Panel->>UI: presentPanel(state, settings)
    Search->>UI: presentSearch()
    UI->>Engine: 用户操作(面板/搜索/行)
    Engine->>Runner: run(row)
    Runner->>UI: showNotice / copy chord
```

**图表来源**
- [ShortcutEngine.swift:201-500](file://Kaname/Core/Engine/ShortcutEngine.swift#L201-L500)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [SearchSession.swift:1-200](file://Kaname/Core/Engine/SearchSession.swift#L1-L200)
- [RowRunner.swift:1-200](file://Kaname/Core/Engine/RowRunner.swift#L1-L200)
- [PresentationPorts.swift:1-98](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L98)

## 详细组件分析

### ShortcutEngine：协调器
ShortcutEngine 是 `@MainActor final class`，这意味着所有公开方法和可变状态修改都在主线程上串行执行。它的核心责任不是“知道如何扫描菜单”，而是“知道什么时候该让 CatalogCoordinator 去扫描，以及扫描后该让谁重建界面”。

关键设计点：
- 协作者多为 `lazy var`，打破 UI 控制器与 Core 之间的编译期循环依赖。
- 通过 PresenterFactory 把 UI 控制器工厂注入进来，而不是直接 import UI 代码。
- EngineState 是唯一的状态容器；UI 绑定 state.panel、state.search、state.settings 等字段。
- 设置变更通过 Combine 订阅 SettingsStore.$settings，并在 MainActor 上调用 apply。
- `currentInjectionTarget` 是计算属性，从 appContext.frontmost 同步创建 InjectionTarget，供 CatalogCoordinator、PanelSession 和 replayComposed 共享。
- 维护 lastSpaceChangeAt 与 panelOpenedAt，用于区分用户离开应用与迟到的 Space/激活通知。
- 应用启动/终止通知会调用 catalogLoader.invalidateMemory() 和 catalogCoordinator.refreshRunningApps()，保证可搜索应用列表随运行应用变化而更新。

```mermaid
flowchart TD
    Start(["启动"]) --> Init["构造并装配协作者"]
    Init --> Subscribe["订阅 SettingsStore.$settings"]
    Subscribe --> StartEngine["start()"]
    StartEngine --> ObserveFrontmost["观察前台应用变化"]
    StartEngine --> ObserveWorkspace["观察 Space / 激活 / 失焦"]
    StartEngine --> Permissions["开始权限轮询"]
    StartEngine --> Scan["加载系统热键 / 配置工具 / 上次冲突缓存"]
    StartEngine --> RefreshApps["refreshRunningApps()"]
    Scan --> Ready["就绪"]
```

**图表来源**
- [ShortcutEngine.swift:201-500](file://Kaname/Core/Engine/ShortcutEngine.swift#L201-L500)

**章节来源**
- [ShortcutEngine.swift:1-250](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L250)
- [ShortcutEngine.swift:201-500](file://Kaname/Core/Engine/ShortcutEngine.swift#L201-L500)

### EngineState：单一状态源与会话归属
EngineState 是被 `@Observable` 标注的主线程对象，保存两类数据：
- **UI 绑定状态**：panel、search、settings、conflicts、crossAppConflicts、scanState、statusMessage、runningApps、configScan 等。
- **会话内部状态**：phase、prefix、pending、modifierDoubleTap、hyperEscape、catalogGeneration、orderedHitsCache、panelFilterCorpus、injectionTask/searchRunTask 等。

同时，EngineState 现在统一管理 Surface 与 Injection 会话：
- surfaceOwnership 跟踪当前面板/调色板会话；
- injectionOwnership 跟踪当前待执行的注入；
- surfaceSessionToken 暴露给上层查询当前会话；
- beginSurfaceSession 先取消旧注入和 searchRunTask，再开启新会话；
- cancelInjection 重置注入所有权，使旧的 enqueueInjection 返回 .cancelled；
- enqueueInjection 将目标、Outcome 和取消语义收敛到一个位置。

这解决了早期行为：以前 replayComposed 可能在没有前台应用时使用未知目标注入；现在当 currentInjectionTarget 不可用时，路径直接输出 injectTargetUnavailable 失败提示，不再向随机前台应用误注入。

```mermaid
classDiagram
    class EngineState {
        +panel : PanelState
        +panelSelectionIndex : Int
        +settings : AppSettingsSnapshot
        +isListening : Bool
        +conflicts : [BindingConflict]
        +crossAppConflicts : [BindingConflict]
        +scanState : ScanState
        +search : SearchSnapshot
        +phase : EnginePhase
        +prefix : KeyChord
        +catalog : CatalogSnapshot
        +catalogGeneration : Int
        +orderedHitsCache : (key,hits)?
        +panelFilterCorpus : SearchCorpus?
        +surfaceSessionToken : SessionToken
        +beginSurfaceSession() -> SessionToken
        +cancelInjection()
        +enqueueInjection(chord,to,delay) -> Task
        +visibleConflicts() [computed]
        +favoritesPolicy() [computed]
        +chordItems() [computed]
    }
```

**图表来源**
- [EngineState.swift:1-339](file://Kaname/Core/Engine/EngineState.swift#L1-L339)
- [SessionOwnership.swift:1-25](file://Kaname/Core/Pure/SessionOwnership.swift#L1-L25)

**章节来源**
- [EngineState.swift:1-339](file://Kaname/Core/Engine/EngineState.swift#L1-L339)
- [SessionOwnership.swift:1-25](file://Kaname/Core/Pure/SessionOwnership.swift#L1-L25)

### CatalogCoordinator：扫描决策者
CatalogCoordinator 负责“扫描什么、为谁扫描、何时发布”。它不会直接做 AX 遍历，但拥有：
- catalogGeneration：防止慢扫描覆盖快扫描；
- preserveOnEmpty：Space 切换或菜单栏短暂不可用时保留旧目录；
- evaluateExclusion：排除列表中应用隐藏面板；
- recomputeConflicts：把最新 items 交给 ConflictCenter；
- refreshRunningApps：配合应用启动/终止通知同步 runningApps。

新增重要语义：**扫描完成后会调用 publishInputState，在面板可见时 rebuildPanel 并 refreshSearch。** 这样设置页、面板和搜索的 UI 能立即反映最新的扫描结果、禁用标记、过滤语料和预算。

```mermaid
flowchart TD
    Enter(["reload(force, preserveOnEmpty)"]) --> CheckPreview{"预览模式?"}
    CheckPreview -->|是| Return["直接返回"]
    CheckPreview -->|否| GetApp["获取前台应用"]
    GetApp --> HasApp{"有前台应用且非自身?"}
    HasApp -->|否| Clear["清理加载状态并返回"]
    HasApp -->|是| MarkLoading["设置 isCatalogLoading / panel.isScanning"]
    MarkLoading --> Gen["catalogGeneration++"]
    Gen --> Background["后台加载 CatalogSnapshot"]
    Background --> Stale{"仍是最新 generation?"}
    Stale -->|否| Drop["丢弃旧结果"]
    Stale -->|是| Policy{"空结果仍保留旧目录?"}
    Policy -->|是| KeepOld["保留旧目录并结束"]
    Policy -->|否| Publish["发布 catalog / scanState / conflicts"]
    Publish --> Input["publishInputState()"]
    Input --> Exclude["evaluateExclusion()"]
    Exclude --> Visible{"面板可见?"}
    Visible -->|是| Rebuild["rebuildPanel()"]
    Rebuild --> Search["refreshSearch()"]
    Visible -->|否| Search
```

**图表来源**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [CatalogCoordinator.swift:300-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L300-L308)

**章节来源**
- [CatalogCoordinator.swift:1-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L308)

### PanelSession：面板会话
PanelSession 不主动打开或关闭面板，而是从“面板已可见”的状态开始处理：
- 分页计算；
- 收藏过滤；
- 工具区折叠；
- 修饰符窄化；
- 行选择、复制、运行；
- 与 RowRunner 协作执行行。

它现在通过 adoptCursorReturnForCurrentSession 领取 cursorReturnPoint 作为当前会话资源，并由 ScheduleCursorReturn 延迟还原。这使得面板与搜索切换之间可以保留原起点，而较旧会话的延时还原不会覆盖新会话认领的原点。

**章节来源**
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)

### SearchSession：搜索会话
SearchSession 管理搜索面板的独立状态：
- 打开/关闭；
- 从面板进入搜索 `/`；
- 从搜索返回面板；
- 作用域选择；
- 搜索结果选择与执行；
- 受限行拒绝提示。

搜索与面板共享同一个窗口，但是两个独立会话：每次打开搜索都会调用 state.beginSurfaceSession 生成新 surfaceSessionToken，并通过 adoptCursorReturn 认领鼠标原点；hideSearch 则改用 scheduleCursorReturn 延迟还原，确保与面板保持同一份归还语义。此外，SearchSession 内部管理 searchRunTask，确保在执行行时如果会话提前结束（如用户快速关闭搜索），后台任务会被正确取消。

```mermaid
sequenceDiagram
    participant User as "用户"
    participant Engine as "ShortcutEngine"
    participant Search as "SearchSession"
    participant Panel as "PanelSession"
    participant UI as "UI 控制器"

    User->>Engine: 搜索快捷键
    Engine->>Search: showSearch()
    Search->>Panel: dismissPanel()
    Search->>Search: selectSearchScope(nil)
    Search->>Search: beginNewSession()
    Search->>Search: refreshSearch()
    Search->>UI: presentSearch()

    User->>Search: hideSearch()
    Search->>Search: cancel searchRunTask
    Search->>UI: closeSearch()
```

**图表来源**
- [SearchSession.swift:1-200](file://Kaname/Core/Engine/SearchSession.swift#L1-L200)
- [SearchSession.swift:340-395](file://Kaname/Core/Engine/SearchSession.swift#L340-L395)

**章节来源**
- [SearchSession.swift:1-395](file://Kaname/Core/Engine/SearchSession.swift#L1-L395)

### ConflictCenter：跨应用冲突中心
ConflictCenter 把曾经内嵌在 ShortcutEngine 中的复杂扫描逻辑拆出来，职责包括：
- 从磁盘恢复上次冲突扫描结果；
- 首次打开冲突页时按需扫描；
- 后台逐应用扫描；
- 每秒最多一次 UI 发布；
- 将结果写回 EngineState.crossAppConflicts；
- 根据当前发现生成 ownerOptions。

```mermaid
sequenceDiagram
    participant Page as "冲突页面"
    participant Center as "ConflictCenter"
    participant Loader as "CatalogLoader"
    participant State as "EngineState"

    Page->>Center: prepare()
    Center->>State: loadCached()
    alt 没有缓存
        Center->>Center: rescan()
        loop 遍历运行应用
            Center->>Loader: load(app, includeBuiltIn=false)
            Loader-->>Center: items
            Center->>State: publishIfDue(conflicts)
        end
        Center->>State: finish scanning / save cache
    else 有缓存
        Center->>Page: 直接展示
    end
```

**图表来源**
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)

**章节来源**
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)

### RowRunner：行执行器
RowRunner 是“执行一行”的最终入口，负责：
- 从快照或菜单路径解析 Accessibility 元素；
- 区分面板来源与搜索来源；
- 拒绝配置文件来源和受限行为；
- 复制快捷键或菜单路径；
- 通过 presenters.notices 显示提示；
- 调用 usageStore.record 记录使用。

它也是安全边界：即使上层忘记检查限制，run 前也会再次拒绝受保护项。在执行过程中，RowRunner 通过 state.enqueueInjection 统一排队注入，并使用 state.surfaceSessionToken 判断异步阶段是否仍属于有效会话。AX 菜单按下的失败路径与无快捷键路径会通过 RunFailureNotice 输出对应提示；当 target 丢失时，reportInjectionFailure(.targetMissing) 会给出明确的 injectTargetUnavailable 失败提示。

**章节来源**
- [RowRunner.swift:1-364](file://Kaname/Core/Engine/RowRunner.swift#L1-L364)

### SettingsStore 与 UsageStore：存储层
SettingsStore：
- 唯一写入 settings.json；
- 支持 v1/v2 迁移；
- 使用 0.35 秒防抖合并连续设置变更；
- 预览模式下跳过持久化。

UsageStore：
- 记录 per app + chord 的使用次数；
- 只持久化标识和时间戳，不记录原始按键；
- 使用 1.2 秒防抖合并高频写入；
- 使用 utility 队列异步落盘。

**章节来源**
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)

## 状态模型、会话归属与单一状态源
EngineState 是 UI 层绑定的核心对象。ShortcutEngine 负责写，UI 负责读。这样的好处是：
- UI 不需要直接调用 ShortcutEngine 的方法就能响应状态变化；
- 面板、搜索、冲突页、设置页可以订阅同一份 state；
- 扫描、过滤、排序、分页、选择、注入、搜索任务等状态集中在一个对象里，减少“面板显示了 A 而搜索看到 B”的不一致。

新增的会话模型引入两个概念：
- **Surface session（surfaceOwnership + surfaceSessionToken）**：面板/调色板每 openSearch 或 beginSurfaceSession 都会递增，旧 session 的 delayed work 不再能影响新 session。
- **Injection ownership（injectionOwnership + injectionTask）**：每次 enqueueInjection 替换上一个等待发送的组合键，并在 cancelInjection 时被重新标记为过时。

典型绑定示例（以路径形式表达）：
- 面板可见性与面板内容：`state.panel`、`state.panelSelectionIndex`。
- 搜索查询与可见性：`state.search.query`、`state.search.isVisible`、`state.search.selection`。
- 扫描状态：`state.isCatalogLoading`、`state.scanState`、`state.catalogSize`。
- 冲突结果：`state.conflicts`、`state.crossAppConflicts`、`state.visibleConflicts`。
- 权限与监听：`state.hasAccessibility`、`state.hasInputMonitoring`、`state.isListening`。
- 设置快照：`state.settings`。
- 会话与注入：`state.surfaceSessionToken`、`state.injectionTask`、`state.searchRunTask`。

**章节来源**
- [EngineState.swift:1-339](file://Kaname/Core/Engine/EngineState.swift#L1-L339)

## 生命周期与关键流程

### 初始化流程
ShortcutEngine 的初始化完成三件事：
1. 保存 SettingsStore 和 UsageStore；
2. 初始化 EngineState.settings；
3. 订阅设置变更流，并设置搜索查询回调。

```mermaid
sequenceDiagram
    participant App as "App 层"
    participant Engine as "ShortcutEngine"
    participant Settings as "SettingsStore"
    participant State as "EngineState"

    App->>Engine: new(settingsStore, usageStore, makePresenters)
    Engine->>State: state.settings = settingsStore.settings
    Engine->>Settings: subscribe $settings
    Settings-->>Engine: dropFirst().sink(settings)
    Engine->>Engine: apply(settings)
```

**图表来源**
- [ShortcutEngine.swift:201-250](file://Kaname/Core/Engine/ShortcutEngine.swift#L201-L250)

**章节来源**
- [ShortcutEngine.swift:201-250](file://Kaname/Core/Engine/ShortcutEngine.swift#L201-L250)

### apply(settings) 的设置应用路径
SettingsStore 通过 Combine 的 `$settings` 发布新快照；ShortcutEngine 在 MainActor 上调用 apply。apply 会：
- 更新日志级别；
- 更新本地化；
- 重新应用热键吞键；
- 重置 modifierDoubleTap；
- 语言或内置目录相关设置变化时强制重扫；
- 忽略列表变化时评估前应用排除；
- 面板顺序或忽略命令变化时清除 orderedHitsCache；
- 配置工具开关变化时重建过滤语料和预算；
- 面板可见时重建面板并发布输入状态。

```mermaid
flowchart TD
    Enter(["apply(newValue)"]) --> Save["state.settings = newValue"]
    Save --> Log["记录设置差异"]
    Log --> Localize["更新本地化"]
    Localize --> Hotkeys["重新应用热键吞键"]
    Hotkeys --> TriggerReset{"触发方式变化?"}
    TriggerReset -->|是| ResetGesture["重置 ModifierDoubleTap"]
    TriggerReset -->|否| LangCheck{"语言/内置目录变化?"}
    ResetGesture --> LangCheck
    LangCheck -->|是| ForceScan["强制重扫目录"]
    LangCheck -->|否| ExcludeCheck{"排除列表变化?"}
    ForceScan --> ExcludeCheck
    ExcludeCheck -->|是| Evaluate["evaluateExclusion()"]
    ExcludeCheck -->|否| CacheCheck{"面板顺序/忽略命令变化?"}
    Evaluate --> CacheCheck
    CacheCheck -->|是| ClearOrder["清除 orderedHitsCache"]
    CacheCheck --> ConfigTools{"配置工具显示变化?"}
    ClearOrder --> ConfigTools
    ConfigTools -->|是| InvalidateCorpora["清空 searchCorpus / panelFilterCorpus"]
    ConfigTools -->|否| PanelVisible{"面板可见?"}
    InvalidateCorpora --> PanelVisible
    PanelVisible -->|是| Rebuild["rebuildPanel()"]
    Rebuild --> Publish["publishInputState()"]
    PanelVisible -->|否| Publish
```

**图表来源**
- [ShortcutEngine.swift:500-814](file://Kaname/Core/Engine/ShortcutEngine.swift#L500-L814)

**章节来源**
- [ShortcutEngine.swift:500-814](file://Kaname/Core/Engine/ShortcutEngine.swift#L500-L814)

### 触发重扫的流程
ShortcutEngine 暴露 reloadCatalog，内部委托给 CatalogCoordinator.reload。重扫可能来自：
- 前台应用变化；
- Space 切换；
- 权限授予；
- 设置变化；
- 显式刷新。

CatalogCoordinator 保证：
- 只有最新的 catalogGeneration 能发布；
- 预览模式不发布；
- 空结果可按策略保留旧目录；
- 发布后 publishInputState → evaluateExclusion；
- 面板可见时 rebuildPanel 并 refreshSearch；
- 输出扫描诊断日志。

```mermaid
sequenceDiagram
    participant Engine as "ShortcutEngine"
    participant Coordinator as "CatalogCoordinator"
    participant Loader as "CatalogLoader"
    participant Conflicts as "ConflictCenter"
    participant Panel as "PanelSession"
    participant Search as "SearchSession"

    Engine->>Coordinator: reload(force, preserveOnEmpty)
    Coordinator->>Loader: load(app, query)
    Loader-->>Coordinator: CatalogSnapshot
    Coordinator->>Engine: state.catalog / scanState
    Coordinator->>Conflicts: recompute(items)
    Coordinator->>Engine: publishInputState()
    Coordinator->>Engine: evaluateExclusion()
    Coordinator->>Panel: rebuildPanel()
    Coordinator->>Search: refreshSearch()
```

**图表来源**
- [ShortcutEngine.swift:814-900](file://Kaname/Core/Engine/ShortcutEngine.swift#L814-L900)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)

**章节来源**
- [ShortcutEngine.swift:814-900](file://Kaname/Core/Engine/ShortcutEngine.swift#L814-L900)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)

### 面板打开与关闭
面板打开由 activatePanel 完成，包含：
- 阻止 PopupGate 下的弹窗；
- 标记 phase=active；
- 清空 prefix；
- 开始新面板会话；
- 重建行；
- 更新 Karabiner 信号；
- 记录面板拥有者 PID；
- 设置 panelOpenedAt 和 lastSpaceChangeAt 用于焦点诊断。

关闭由 dismissPanel 完成，包含：
- 取消完成高亮任务；
- 重置 phase、prefix、gesture 状态；
- 清空 filter corpus；
- 调用 presenters.panel.presentPanel 提交隐藏状态；
- 调用 scheduleCursorReturn 延迟归还鼠标指针原点。

```mermaid
sequenceDiagram
    participant User as "用户"
    participant Engine as "ShortcutEngine"
    participant Panel as "PanelSession"
    participant UI as "UI 控制器"
    participant Karabiner as "KarabinerBridge"

    User->>Engine: 触发面板
    Engine->>Engine: activatePanel()
    Engine->>Panel: beginNewSession()
    Engine->>Panel: rebuildPanel()
    Engine->>Karabiner: signal(panel visible=true)
    Panel->>UI: presentPanel(visible, rows)

    User->>Engine: Esc / 点击外部
    Engine->>Engine: dismissPanel()
    Engine->>Karabiner: signal(panel visible=false)
    Engine->>UI: presentPanel(hidden)
    Engine->>Engine: scheduleCursorReturn()
```

**图表来源**
- [ShortcutEngine.swift:1300-1614](file://Kaname/Core/Engine/ShortcutEngine.swift#L1300-L1614)
- [ShortcutEngine.swift:1630-1680](file://Kaname/Core/Engine/ShortcutEngine.swift#L1630-L1680)

**章节来源**
- [ShortcutEngine.swift:1300-1614](file://Kaname/Core/Engine/ShortcutEngine.swift#L1300-L1614)
- [ShortcutEngine.swift:1630-1680](file://Kaname/Core/Engine/ShortcutEngine.swift#L1630-L1680)

### 搜索启动与退出
SearchSession.showSearch 会：
- 先关闭面板；
- 选择搜索作用域；
- 调用 state.beginSurfaceSession，取消旧 injection 与 searchRunTask；
- 认领 cursorReturnPoint；
- 开始新搜索会话；
- 刷新搜索结果；
- 设置 search.isVisible；
- 调用 presenters.panel.presentSearch。

SearchSession.hideSearch 则：
- 取消 searchRunTask；
- 关闭搜索界面；
- 调用 scheduleCursorReturn 延迟归还光标。

```mermaid
sequenceDiagram
    participant User as "用户"
    participant Engine as "ShortcutEngine"
    participant Search as "SearchSession"
    participant Panel as "PanelSession"
    participant UI as "UI 控制器"

    User->>Engine: 搜索快捷键
    Engine->>Search: showSearch()
    Search->>Panel: dismissPanel()
    Search->>Search: selectSearchScope(nil)
    Search->>Search: beginNewSession()
    Search->>Search: refreshSearch()
    Search->>UI: presentSearch()

    User->>Search: hideSearch()
    Search->>Search: cancel searchRunTask
    Search->>UI: closeSearch()
```

**图表来源**
- [SearchSession.swift:1-200](file://Kaname/Core/Engine/SearchSession.swift#L1-L200)

**章节来源**
- [SearchSession.swift:1-395](file://Kaname/Core/Engine/SearchSession.swift#L1-L395)

### 组合键重放与注入目标错误
组合键（ChordComposition）最终由 replayComposed 处理。该路径同步捕获 currentInjectionTarget；若没有前台应用，则：
- 输出 inject target unavailable 的诊断；
- 显示 injectTargetUnavailable 失败提示；
- 不再发起任何注入。

这是重要的安全修正：旧实现可能在 target 缺失时继续重试或发出注入消息，新实现明确失败并保持 UI 诚实。

```mermaid
flowchart TD
    Chord["replayComposed(item, probe)"] --> Capture["读取 currentInjectionTarget"]
    Capture --> HasTarget{"有前台应用?"}
    HasTarget -->|否| Fail["显示 injectTargetUnavailable 失败提示"]
    HasTarget -->|是| Record["usageStore.record + 关闭面板"]
    Record --> Queue["state.enqueueInjection(probe, to: target)"]
```

**图表来源**
- [ShortcutEngine.swift:1311-1343](file://Kaname/Core/Engine/ShortcutEngine.swift#L1311-L1343)
- [ShortcutEngine.swift:220-225](file://Kaname/Core/Engine/ShortcutEngine.swift#L220-L225)

**章节来源**
- [ShortcutEngine.swift:1311-1343](file://Kaname/Core/Engine/ShortcutEngine.swift#L1311-L1343)

### 停止、释放与重复实例防护
stop() 现在有更强的幂等性和释放顺序：
1. guard isStarted：第二次 start() 之前被 stop() 调用的实例不会清掉真正运行的实例；
2. isStarted = false 放在前面，让后续守护任务也能观察停止语义；
3. 取消 armedTask、liveTestPollingTask、configScanTask、crossAppRefreshTask、focusRescanWork；
4. 先 cancelInjection 再搜索任务，避免面板关闭后还等待注入完成；
5. stop monitor / appContext / appDirectory / permissions；
6. 置 isListening=false；
7. dismissEverything() 关闭面板与搜索；
8. karabiner.clearAndWait() 进程级收尾。

```mermaid
flowchart TD
    Call["stop()"] --> Guard{"isStarted ?"}
    Guard -->|否| Exit["直接返回"]
    Guard -->|是| StopFlag["isStarted = false"]
    StopFlag --> CancelTasks["取消引擎任务"]
    CancelTasks --> CancelInject["cancelInjection()"]
    CancelInject --> CancelSearch["cancel searchRunTask"]
    CancelSearch --> StopIO["stop monitor / appContext / appDirectory / permissions"]
    StopIO --> SetNotListening["isListening = false"]
    SetNotListening --> CloseUI["dismissEverything()"]
    CloseUI --> Karabiner["karabiner.clearAndWait()"]
```

**图表来源**
- [ShortcutEngine.swift:419-449](file://Kaname/Core/Engine/ShortcutEngine.swift#L419-L449)

**章节来源**
- [ShortcutEngine.swift:419-449](file://Kaname/Core/Engine/ShortcutEngine.swift#L419-L449)

### 焦点与 Space 诊断
ShortcutEngine 在 Workspace 事件中记录最后 Space 变化时间和面板打开时间；当面板处于可见状态时遇到前台应用变化，会输出带 panelAge/spaceAge/owner/incoming 的 focus change 日志，帮助区分：
- 用户切换到其他应用；
- macOS 因动画迟到的 deactivate/activate；
- Space 切换本身。

Space 切换还会额外记录 active Space changed 日志。

**章节来源**
- [ShortcutEngine.swift:307-364](file://Kaname/Core/Engine/ShortcutEngine.swift#L307-L364)
- [ShortcutEngine.swift:768-790](file://Kaname/Core/Engine/ShortcutEngine.swift#L768-L790)

### 应用启动与终止通知同步
AppContextService.onAppsChanged 不再只是静默失效，而是：
- 调用 catalogLoader.invalidateMemory()，使已缓存的可访问性内存快照过期；
- 调用 catalogCoordinator.refreshRunningApps()，同步 runningApps 列表。

这样用户在后台启动或关闭应用时，SearchSession.scope 下拉与应用冲突扫描能更快获得最新可用应用集合，而不必等到下一次完整菜单扫描。

**章节来源**
- [ShortcutEngine.swift:300-311](file://Kaname/Core/Engine/ShortcutEngine.swift#L300-L311)
- [CatalogCoordinator.swift:290-300](file://Kaname/Core/Engine/CatalogCoordinator.swift#L290-L300)

## 并发安全与 @MainActor 隔离
ShortcutEngine、EngineState、CatalogCoordinator、ConflictCenter、PanelSession、SearchSession、RowRunner、SettingsStore、UsageStore 都强调主线程访问规则：

- ShortcutEngine 是 `@MainActor final class`，所有公开方法在主线程执行。
- EngineState 是 `@MainActor @Observable`，UI 绑定和所有突变都由引擎在主线程写入。
- 协作者大多通过闭包回调与引擎通信，避免在后台线程直接修改主线程状态。
- 后台任务如 CatalogCoordinator 的扫描、ConflictCenter 的跨应用扫描、UsageStore 的文件写入，都通过 Task、DispatchQueue 或 utility 队列隔离。
- 需要回到主线程时，使用 `Task { @MainActor in ... }` 或 `MainActor.assumeIsolated`，后者用于明确已知由主线程调度器调用的回调。
- 会话归属通过 SessionOwnership 提供单调 token；surfaceSessionToken 与 injectionOwnership 防止旧会话的任务在面板/搜索切换后继续写入 UI。
- **任务取消机制**：stop()、dismissEverything()、hideSearch()、beginSurfaceSession() 和 cancelInjection() 共同覆盖引擎停播、界面关闭、面板/搜索切换和旧注入覆盖场景。

```mermaid
flowchart TD
    Event["系统事件 / 后台任务"] --> Isolate{"是否需要主线程?"}
    Isolate -->|是| Main["@MainActor 方法"]
    Isolate -->|否| Background["后台 Task / DispatchQueue"]
    Main --> State["写入 EngineState"]
    Background --> Coalesce["防抖 / 合并"]
    Coalesce --> Main
    State --> UI["SwiftUI 重新渲染"]
```

**图表来源**
- [ShortcutEngine.swift:201-500](file://Kaname/Core/Engine/ShortcutEngine.swift#L201-L500)
- [EngineState.swift:1-339](file://Kaname/Core/Engine/EngineState.swift#L1-L339)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [SessionOwnership.swift:1-25](file://Kaname/Core/Pure/SessionOwnership.swift#L1-L25)

**章节来源**
- [ShortcutEngine.swift:201-500](file://Kaname/Core/Engine/ShortcutEngine.swift#L201-L500)
- [EngineState.swift:1-339](file://Kaname/Core/Engine/EngineState.swift#L1-L339)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)

## 性能特征与防抖策略
ShortcutEngine 及其协作者使用了多种性能优化：

| 机制 | 位置 | 目的 |
|---|---|---|
| catalogGeneration | CatalogCoordinator | 防止慢扫描覆盖快扫描 |
| preserveOnEmpty | CatalogCoordinator | Space 切换时保留旧目录 |
| focusRescanGate | ShortcutEngine | 一次焦点切换只触发一次 AX 扫描 |
| orderedHitsCache | EngineState | 复用排序结果，避免每次箭头键重建 |
| rowBudgetCache | EngineState | 复用面板窗口预算 |
| panelFilterCorpus | EngineState | 按 catalog 构建过滤语料，不按每次按键重建 |
| disabledNoticeGate | PanelSession | 禁用行提示最多每间隔出现一次 |
| triggerAuditCache | PanelSession | 缓存可达性审计结果 |
| lastSecureInputLog | EngineState | 每几秒输出一次安全输入日志 |
| SettingsStore 防抖 | SettingsStore | 0.35 秒合并设置写入 |
| UsageStore 防抖 | UsageStore | 1.2 秒合并使用统计写入 |
| ConflictCenter 发布节流 | ConflictCenter | 每秒最多发布一次冲突列表 |
| Karabiner 信号幂等 | ShortcutEngine | 只在面板可见性变化时真正更新 |
| SessionOwnership | EngineState | 面板/搜索/注入会话幂等与越界保护 |
| scheduleCursorReturn | ShortcutEngine | 延迟还原鼠标位置，避免面板/搜索之间抖动 |
| 任务取消 | ShortcutEngine / SearchSession | 及时释放不再需要的后台执行资源 |

这些优化共同保证：用户在快速输入、切换 Space、频繁调整设置时，面板仍然流畅，且不产生大量无意义的 UI 重绘或磁盘写入。

**章节来源**
- [CatalogCoordinator.swift:1-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L308)
- [EngineState.swift:1-339](file://Kaname/Core/Engine/EngineState.swift#L1-L339)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)

## 面向初学者的说明
ShortcutEngine 就像舞台导演：
- 演员是 CatalogCoordinator、PanelSession、SearchSession、ConflictCenter、RowRunner；
- 剧本是 EngineState；
- 观众是 SwiftUI UI 层；
- 后台工作是 CatalogLoader、KeyboardMonitor、FileStore；
- 现代剧务是 CursorReturn、SessionOwnership、FocusDiagnose 等辅助语义。

如果没有 ShortcutEngine，可能出现：
- 面板不知道搜索已经打开；
- 搜索不知道面板正在扫描；
- 设置改了但面板没刷新；
- 后台扫描完成后覆盖了之前的结果；
- 多个地方各自维护“是否正在扫描”的标志，最终不一致；
- 组合键重放时前台应用变了却盲目注入；
- 面板和搜索轮流关的时候，鼠标原点被错误的旧会话恢复。

ShortcutEngine 把这些分散的职责收拢起来，确保：
- 只有一个地方决定何时扫描；
- 只有一个地方决定面板何时打开或关闭；
- 只有一个地方决定行如何执行；
- 只有一个地方发布 UI 可见状态；
- 只有最新的面板或搜索会话能够影响 UI 和行为。

## 面向高级开发者的扩展点
对于希望扩展或重构 ShortcutEngine 的开发者，应优先关注以下边界：

### 依赖注入
- 不要直接 import UI 控制器；改用 PresenterFactory 和 PresentationPorts。
- 如果新增需要 UI 的副作用，应在对应 Protocol 上增加最小接口，而不是扩大 EnginePresenters。
- 如果新增协作者，尽量使用 lazy 属性，避免构造期循环依赖。
- RowRunner、PanelSession 等都通过 injectionTargetForFrontmost 读取 currentInjectionTarget，扩展注入逻辑时应沿用这一通道，不要在多处分别读取前台应用。

### 状态流转
- 所有 UI 可见状态应写入 EngineState，而不是在每个会话对象里再维护一份。
- 如果需要派生状态，优先使用 EngineState 的计算属性。
- 如果需要副作用，使用 EngineState 的 didSet 回调或 ShortcutEngine 的观察者。
- 面板/搜索切换要调用 beginSurfaceSession，确保旧任务被取消、旧 cursorReturn 不被新会话误消费。

### 防抖与幂等
- 后台扫描必须使用 generation 或类似机制判断结果是否过时。
- UI 发布应节流，尤其是长列表场景。
- 设置变更应合并，避免频繁磁盘写入。
- 任务执行需具备可取消性，确保在会话切换或引擎停止时能干净地中断。
- 注入应走 enqueueInjection，不要绕过 engine 直接向 ShortcutInjector.post 发组合键。

### 扩展建议
- 新增扫描源：扩展 CatalogQuery 和 CatalogLoader，而不是直接修改 ShortcutEngine。
- 新增面板行为：扩展 PanelSession，并通过 ShortcutEngine 暴露少量入口。
- 新增搜索行为：扩展 SearchSession，保持与 PanelSession 的解耦。
- 新增行动作：扩展 RowRunner 的拒绝策略和执行分支，并确保统一提示。
- 新增诊断信息：优先使用 Diag.info/.error/.debug，并把敏感值清洗后再输出。

**章节来源**
- [PresentationPorts.swift:1-98](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L98)
- [ShortcutEngine.swift:1-250](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L250)
- [EngineState.swift:1-339](file://Kaname/Core/Engine/EngineState.swift#L1-L339)

## 故障排查指南
常见症状与对应路径：

| 现象 | 可能原因 | 排查路径 |
|---|---|---|
| 面板一直显示“正在扫描” | CatalogCoordinator 提前返回但未清理 isCatalogLoading | 检查 reload 的 guard 分支和 clearLoadingState(ifCurrent:) |
| 切换 Space 后面板未刷新 | focusRescanGate 或 preserveOnEmpty 策略 | 检查 requestFocusRescan 和 CatalogPublishPolicy |
| 权限授予后面板仍为空 | 未强制重扫或内存缓存未失效 | 检查 permissionStateChanged |
| 设置改了但面板未重建 | apply 中没有命中面板重建条件 | 检查 apply(settings) 的分支 |
| 搜索面板无法关闭 | presenters.panel.closeSearch 未被调用 | 检查 hideSearch 和 toggleSearch |
| 快捷键被其他应用截获 | Karabiner 信号未正确更新 | 检查 signalKarabiner 和面板生命周期 |
| 使用统计丢失 | flush 超时或写入队列阻塞 | 检查 UsageStore.flush |
| 设置文件被覆盖或损坏 | Schema 版本不兼容 | 检查 SettingsStore.loadedSchemaVersion 和 canAutomaticallyRewrite |
| 关闭界面后仍有后台任务执行 | 任务取消逻辑未生效 | 检查 stop()、dismissEverything()、hideSearch() |
| 组合键重放失败但没有明确提示 | 前台应用在元素解析或菜单按下期间变化 | 检查 replayComposed 的 currentInjectionTarget 与 injectTargetUnavailable 提示 |
| 面板与搜索之间鼠标原点异常 | cursorReturnSession 归属错位 | 检查 adoptCursorReturnForCurrentSession 与 scheduleCursorReturn |
| focus change 日志难以判断 | panelOpenedAt/lastSpaceChangeAt 过旧或未打印 | 检查面板可见时的 frontmost 变化日志 |
| 搜索范围列表缺少刚启动的应用 | onAppsChanged 未及时刷新 | 检查 catalogLoader.invalidateMemory() 与 refreshRunningApps() |

**章节来源**
- [CatalogCoordinator.swift:1-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L308)
- [ShortcutEngine.swift:500-814](file://Kaname/Core/Engine/ShortcutEngine.swift#L500-L814)
- [ShortcutEngine.swift:1300-1614](file://Kaname/Core/Engine/ShortcutEngine.swift#L1300-L1614)
- [ShortcutEngine.swift:419-449](file://Kaname/Core/Engine/ShortcutEngine.swift#L419-L449)
- [ShortcutEngine.swift:1311-1343](file://Kaname/Core/Engine/ShortcutEngine.swift#L1311-L1343)
- [ShortcutEngine.swift:1630-1680](file://Kaname/Core/Engine/ShortcutEngine.swift#L1630-L1680)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)

## 结论
ShortcutEngine 是一个薄而关键的协调器：它不负责扫描菜单，也不负责绘制面板，但它决定“谁在什么时候做什么”，并把结果集中写入 EngineState。这次关于 SessionOwnership、cursorReturnSession、injectTargetUnavailable、stop() 防御、焦点/Space 诊断和应用列表同步的补充，进一步强化了它的两项核心能力：

1. 一致性：当前台应用变化、会话切换、引擎停止、Space 切换或面板/搜索互换时，状态、行为和 UI 始终由同一组规则驱动。
2. 安全性：注入目标、注入任务、搜索任务、会话 token 和鼠标原点都被明确拥有并可在适当时机取消。

对初学者，可以把 ShortcutEngine 理解为“面板、搜索、扫描、冲突、执行、设置、统计、会话归属”的统一指挥者；对高级开发者，它则是依赖注入、状态分发、防抖合并、后台任务治理、资源归属和扩展边界的核心实现。