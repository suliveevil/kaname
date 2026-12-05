# 冲突检测（ConflictCenter）

<cite>
**本文引用的文件**
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [SystemHotkeyReader.swift](file://Kaname/Core/AX/SystemHotkeyReader.swift)
- [SystemHotkeyNames.swift](file://Kaname/Core/Pure/SystemHotkeyNames.swift)
- [LiveTestCoordinator.swift](file://Kaname/Core/Engine/LiveTestCoordinator.swift)
- [ShortcutTester.swift](file://Kaname/Core/Input/ShortcutTester.swift)
- [LiveTestVerdict.swift](file://Kaname/Core/Pure/LiveTestVerdict.swift)
- [TapDiagnostics.swift](file://Kaname/Core/Pure/TapDiagnostics.swift)
- [TapHealth.swift](file://Kaname/Core/Pure/TapHealth.swift)
- [TapRecoveryGate.swift](file://Kaname/Core/Pure/TapRecoveryGate.swift)
- [SettingsWindowController.swift](file://Kaname/UI/Settings/SettingsWindowController.swift)
- [ConflictRowView.swift](file://Kaname/UI/Settings/ConflictRowView.swift)
- [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift)
- [EngineState.swift](file://Kaname/Core/Engine/EngineState.swift)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构中的冲突检测位置](#项目结构中的冲突检测位置)
3. [核心组件职责](#核心组件职责)
4. [系统架构总览](#系统架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与缓存策略](#性能与缓存策略)
8. [用户操作示例：打开冲突页、查看赢家、运行实时测试](#用户操作示例打开冲突页查看赢家运行实时测试)
9. [故障排查指南](#故障排查指南)
10. [结论](#结论)

## 引言
冲突检测子系统负责回答一个用户最常问的问题：某个快捷键被多个来源声明，最终由谁执行。它不是简单的“是否冲突”，而是把应用菜单、系统热键和第三方配置读出来，交给分类器判断冲突类型，再用事件层模型推测可能赢家；同时提供实时按键测试，确认 Karabiner、系统或其他工具是否真正接管了按键。

这个子系统分为三层：
- 聚合层：从应用菜单、系统热键和第三方配置文件收集所有绑定项。
- 分类层：按冲突类型分组，并计算可能赢家。
- 验证层：通过双监听点回放真实按键，观察是否被底层事件监听吞掉或到达目标应用。

## 项目结构中的冲突检测位置
冲突检测横跨 Engine、Pure、AX、Input、UI 和 Services 五个层次：
- `Core/Engine`：`ConflictCenter` 负责跨应用扫描流程，`LiveTestCoordinator` 负责启动实时测试。
- `Core/Pure`：`ConflictDetector` 做纯逻辑分类与赢家判断，`SystemHotkeyNames` 提供系统热键名称，`TapDiagnostics`、`TapHealth`、`TapRecoveryGate` 诊断连击事件监听健康状态。
- `Core/AX`：`SystemHotkeyReader` 读取 Carbon 系统热键。
- `Core/Input`：`ShortcutTester` 安装两个只读事件监听点，完成真实按键观测。
- `UI/Settings`：`SettingsWindowController` 打开设置窗口，`ConflictRowView` 展示冲突行、类别、赢家与实时测试结果。
- `Core/Services`：`ConflictCache` 持久化跨应用冲突结果。
- `Core/Engine`：`EngineState` 是所有 UI 绑定的共享状态容器。

```mermaid
graph TB
    CC["ConflictCenter<br/>跨应用冲突扫描"] --> CD["ConflictDetector<br/>冲突分类与排序"]
    CC --> CS["CatalogLoader<br/>应用菜单加载"]
    CC --> ES["EngineState<br/>状态与缓存"]
    SHR["SystemHotkeyReader<br/>Carbon 系统热键"] --> ES
    SHN["SystemHotkeyNames<br/>系统热键名称表"] --> SHR
    LTC["LiveTestCoordinator<br/>实时测试协调器"] --> ST["ShortcutTester<br/>双监听点测试"]
    LTV["LiveTestVerdict<br/>测试结果解释"] --> LTV
    TRG["TapRecoveryGate<br/>恢复门控"] --> TH["TapHealth<br/>连击健康计数"]
    TD["TapDiagnostics<br/>诊断日志字段"] --> TH
    SWC["SettingsWindowController<br/>设置窗口控制器"] --> SRV["ConflictRowView<br/>冲突行视图"]
    CC --> SWC
```

**图表来源**
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)
- [ConflictDetector.swift:1-321](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L321)
- [SystemHotkeyReader.swift:1-64](file://Kaname/Core/AX/SystemHotkeyReader.swift#L1-L64)
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)
- [LiveTestCoordinator.swift:1-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L1-L77)
- [ShortcutTester.swift:1-345](file://Kaname/Core/Input/ShortcutTester.swift#L1-L345)
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [TapRecoveryGate.swift:1-28](file://Kaname/Core/Pure/TapRecoveryGate.swift#L1-L28)
- [SettingsWindowController.swift:1-103](file://Kaname/UI/Settings/SettingsWindowController.swift#L1-L103)
- [ConflictRowView.swift:1-258](file://Kaname/UI/Settings/ConflictRowView.swift#L1-L258)
- [ConflictCache.swift:1-42](file://Kaname/Core/Services/ConflictCache.swift#L1-L42)
- [EngineState.swift:1-296](file://Kaname/Core/Engine/EngineState.swift#L1-L296)

**章节来源**
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)
- [EngineState.swift:1-296](file://Kaname/Core/Engine/EngineState.swift#L1-L296)

## 核心组件职责
| 组件 | 主要职责 | 关键输入 | 关键输出 |
|---|---|---|---|
| `ConflictCenter` | 触发跨应用冲突扫描、合并外部绑定、节流发布、重建本地冲突 | `EngineState`、`CatalogLoader`、所有者名称闭包 | `crossAppConflicts`、扫描状态、失败应用数 |
| `ConflictDetector` | 按 chord 分组、去重、分类冲突类型、排序 | 应用内 `BindingItem`、外部 `BindingItem` | `BindingConflict` 列表 |
| `SystemHotkeyReader` | 调用 Carbon API 读取系统级符号热键 | macOS 系统 API、语言偏好 | 系统热键 `BindingItem` 列表 |
| `SystemHotkeyNames` | 为已知系统热键提供中英文名称 | `KeyChord` | 人类可读名称或空值 |
| `LiveTestCoordinator` | 启动、轮询、取消实时按键测试 | `EngineState`、外部绑定、所有者名称 | `liveTestState`、`LiveTestVerdict` |
| `ShortcutTester` | 安装头尾两个只读事件监听点，记录真实按键路径 | 目标 chord、权限、工作区通知 | 会话状态与可评估观测 |
| `LiveTestVerdict` | 将观测数据转化为人类可读结论 | 观测、绑定项、所有者映射 | 结论、语气、标题文案 |
| `TapDiagnostics` | 格式化事件监听禁用诊断行 | 触发原因、尝试次数、可信度、启用状态、存活时长 | 稳定日志字符串 |
| `TapHealth` | 统计连续禁用次数、决定是否恢复或放弃 | 时间戳、Accessibility 可信度 | `TapRecovery` |
| `TapRecoveryGate` | 防止重复恢复请求导致状态泄漏 | 监听器运行状态、挂起标志 | 是否应处理新的禁用事件 |
| `SettingsWindowController` | 打开设置窗口并强制进入冲突标签 | `ShortcutEngine` | 带初始 tab 的 SwiftUI 根视图 |
| `ConflictRowView` | 显示冲突 chord、类别徽章、可能赢家、成员列表、实时测试入口 | `BindingConflict`、`EngineState` | SwiftUI 行视图 |
| `ConflictCache` | 跨应用冲突结果序列化到磁盘 | 冲突列表、扫描时间 | 文件缓存 |
| `EngineState` | 持有冲突列表、扫描状态、系统绑定、配置绑定、实时测试状态等 | 引擎协调逻辑 | SwiftUI 绑定属性 |

**章节来源**
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)
- [ConflictDetector.swift:1-321](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L321)
- [SystemHotkeyReader.swift:1-64](file://Kaname/Core/AX/SystemHotkeyReader.swift#L1-L64)
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)
- [LiveTestCoordinator.swift:1-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L1-L77)
- [ShortcutTester.swift:1-345](file://Kaname/Core/Input/ShortcutTester.swift#L1-L345)
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [TapRecoveryGate.swift:1-28](file://Kaname/Core/Pure/TapRecoveryGate.swift#L1-L28)
- [SettingsWindowController.swift:1-103](file://Kaname/UI/Settings/SettingsWindowController.swift#L1-L103)
- [ConflictRowView.swift:1-258](file://Kaname/UI/Settings/ConflictRowView.swift#L1-L258)
- [ConflictCache.swift:1-42](file://Kaname/Core/Services/ConflictCache.swift#L1-L42)
- [EngineState.swift:1-296](file://Kaname/Core/Engine/EngineState.swift#L1-L296)

## 系统架构总览
冲突检测的数据流可以概括为：先构建所有候选绑定，再按 chord 分组，最后对每个分组输出冲突条目。

```mermaid
flowchart TD
    Start(["开始：准备冲突检测"]) --> ReadExternal["读取外部绑定<br/>系统热键 + 第三方配置"]
    ReadExternal --> LoadMenu["加载运行中应用的菜单项"]
    LoadMenu --> GroupByChord["按 chord 分组并去重"]
    GroupByChord --> Classify["分类冲突类型"]
    Classify --> Verdict["根据事件层判断可能赢家"]
    Verdict --> Sort["按严重性、所有者数量、chord 排序"]
    Sort --> Cache["写入跨应用缓存"]
    Sort --> State["更新 EngineState.crossAppConflicts"]
    State --> UI["SettingsWindowController 打开冲突标签<br/>ConflictRowView 渲染行"]
```

**图表来源**
- [ConflictCenter.swift:60-150](file://Kaname/Core/Engine/ConflictCenter.swift#L60-L150)
- [ConflictDetector.swift:240-321](file://Kaname/Core/Pure/ConflictDetector.swift#L240-L321)
- [ConflictCache.swift:1-42](file://Kaname/Core/Services/ConflictCache.swift#L1-L42)
- [SettingsWindowController.swift:60-103](file://Kaname/UI/Settings/SettingsWindowController.swift#L60-L103)
- [ConflictRowView.swift:1-120](file://Kaname/UI/Settings/ConflictRowView.swift#L1-L120)

## 详细组件分析

### ConflictCenter：聚合与调度中心
`ConflictCenter` 是跨应用冲突扫描的主入口。它不直接持有最终冲突结果，而是把结果写入 `EngineState`，让 SwiftUI 页面直接绑定。

关键流程：
1. `prepare()` 先加载缓存；如果还没有冲突且没有在扫描，则触发 `rescan()`。
2. `rescan()` 过滤当前应用自身，遍历其他运行中的应用，依次加载菜单目录。
3. 全局冲突先计算一次，然后每个应用的结果追加到 `CrossAppConflictBuilder`。
4. 发布频率被限制为每秒最多一次，避免大量卡片反复重绘。
5. 扫描完成后保存成功状态的冲突结果到磁盘缓存。
6. `recompute(items:)` 用于本地冲突重建：把应用内绑定与外部绑定一起交给 `ConflictDetector`。
7. `detectConflicts(in:externals:)` 在后台任务中调用纯分类逻辑，主线程只做状态发布。

```mermaid
sequenceDiagram
    participant UI as "设置页面"
    participant CC as "ConflictCenter"
    participant CL as "CatalogLoader"
    participant CD as "ConflictDetector"
    participant ST as "EngineState"
    participant CA as "ConflictCache"

    UI->>CC: prepare()
    CC->>ST: loadCached()
    alt 无缓存或需要刷新
        CC->>CC: rescan()
        loop 遍历运行中的应用
            CC->>CL: 加载应用菜单
            CL-->>CC: 绑定项快照
            CC->>CD: detectConflicts(items, external)
            CD-->>CC: 冲突列表
            CC->>ST: publishIfDue()
        end
        CC->>CA: save(conflicts, scannedAt)
        CC->>ST: crossAppScanState = finished(...)
    else 已有缓存
        CC->>ST: 使用已存储冲突
    end
```

**图表来源**
- [ConflictCenter.swift:20-150](file://Kaname/Core/Engine/ConflictCenter.swift#L20-L150)
- [ConflictCache.swift:20-42](file://Kaname/Core/Services/ConflictCache.swift#L20-L42)

**章节来源**
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)
- [EngineState.swift:1-296](file://Kaname/Core/Engine/EngineState.swift#L1-L296)

### ConflictDetector：冲突分类与可能赢家
`ConflictDetector` 的核心任务是：把多个 `BindingItem` 归入同一个 chord bucket，排除完全相同的重复项，生成 `BindingConflict`，并按严重性排序。

冲突分类由 `ConflictCategory.classify` 决定：
- **菜单顺序重叠**：没有 always-on 层参与，macOS 仅按应用菜单顺序匹配。
- **系统快捷键遮蔽**：系统层与应用菜单项冲突，菜单项永远无法触发。
- **工具 vs 菜单项**：用户安装的第三方工具与菜单项冲突。
- **工具内部重复**：同一工具的规则把同一 chord 绑定两次。
- **系统 vs 系统**：两个 macOS 系统快捷键冲突。
- **系统 vs 工具**：系统快捷键与第三方工具都 always-on。
- **工具 vs 工具**：两个第三方工具都 always-on，同层时由注册顺序决定。

可能赢家由 `LayerVerdict.evaluate` 判断：
- 若最低层仍是菜单层，说明没有全局层竞争，结果是“菜单顺序”。
- 若只有一个 binding 处于最低层，返回唯一赢家。
- 若有多个 binding 处于最低层，返回“并列”，因为注册顺序不在磁盘上记录。

```mermaid
classDiagram
    class BindingConflict {
        +string id
        +string chordKey
        +BindingItem[] items
        +category : ConflictCategory
        +verdict : LayerVerdict?
        +ownerCount : Int
        +alwaysOnItems : BindingItem[]
        +appBundleIDs : Set~String~
        +isGlobalOnly : bool
        +scoped(to) : BindingConflict
    }

    class ConflictCategory {
        <<enum>>
        +menuOrder
        +systemShadow
        +toolShadow
        +toolSelfOverlap
        +systemVsSystem
        +systemVsTool
        +toolVsTool
        +classify(items)
        +labelKey
        +explanationKey
        +isRealConflict
        +isAlwaysOnPair
    }

    class LayerVerdict {
        <<enum>>
        +winner(itemID, layer)
        +tied(itemIDs, layer)
        +menuOrder
        +evaluate(items)
        +winningItemID
        +layer
    }

    class ConflictDetector {
        <<enum>>
        +conflicts(items, external)
        +conflictIDs(items, external)
        +bySeverity(lhs, rhs)
    }

    ConflictDetector --> BindingConflict : "生成"
    BindingConflict --> ConflictCategory : "推导"
    BindingConflict --> LayerVerdict : "推导"
```

**图表来源**
- [ConflictDetector.swift:1-200](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L200)
- [ConflictDetector.swift:201-321](file://Kaname/Core/Pure/ConflictDetector.swift#L201-L321)

**章节来源**
- [ConflictDetector.swift:1-321](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L321)

### SystemHotkeyReader 与 SystemHotkeyNames：系统热键来源
`SystemHotkeyReader` 调用 Carbon 的 `CopySymbolicHotKeys`，把系统级符号热键转换为 `BindingItem`。它过滤掉未启用、缺少修饰符、重复 chord 的条目，并把 key code 映射为 `KeyToken`。

当系统返回的描述为空时，`SystemHotkeyNames` 提供已知系统快捷键的中英文名称。该表只包含可以诚实命名的默认快捷键；如果用户重新分配过，名称会回退到快捷键本身，而不是显示错误名称。

```mermaid
flowchart TD
    A["Carbon CopySymbolicHotKeys"] --> B["解析 keyCode、modifiers、enabled"]
    B --> C{"有修饰符？"}
    C -->|否| D["跳过"]
    C -->|是| E["映射 KeyToken"]
    E --> F["构造 KeyChord"]
    F --> G{"chord 已存在？"}
    G -->|是| H["跳过重复"]
    G -->|否| I["读取描述"]
    I --> J{"描述是否为空？"}
    J -->|是| K["SystemHotkeyNames.name(for:)"]
    J -->|否| L["使用系统描述"]
    K --> M["创建 BindingItem(source=.system)"]
    L --> M
    H --> N["返回列表"]
    D --> N
```

**图表来源**
- [SystemHotkeyReader.swift:1-64](file://Kaname/Core/AX/SystemHotkeyReader.swift#L1-L64)
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)

**章节来源**
- [SystemHotkeyReader.swift:1-64](file://Kaname/Core/AX/SystemHotkeyReader.swift#L1-L64)
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)

### LiveTestCoordinator、ShortcutTester 与 LiveTestVerdict：实时按键测试
实时测试解决的是静态分析无法确定的问题：Karabiner、系统、其他工具是否真的拦截了按键。

`LiveTestCoordinator` 的职责是 UI 侧协调：
- 启动测试后隐藏面板，调用 `ShortcutTester.start(for:)`。
- 每 500 毫秒轮询 `tester.state`，推送到 `state.liveTestState`。
- 测试结束时通过 `verdict(for:items:ownerNameForBundleID:)` 生成结论。

`ShortcutTester` 安装两个只读事件监听点：
- 头部监听点：位于事件链前端，能发现按键是否被下游吞掉。
- 尾部监听点：位于事件链后端，能发现按键是否到达系统或应用。
- 如果头部听到但尾部没听到，说明某个中间监听点吞掉了按键。
- 测试期间不会注入或吞掉按键，只观察。

`LiveTestVerdict` 将观测结果解释为：
- 被事件监听吞掉：可能是 Karabiner 或其他工具。
- 到达应用：可能是菜单项或已注册命令。
- 到达未注册应用：观察到激活，但扫描中没有该 combo。
- 存活但未认领：按键过了事件监听层，但没有可见反应。
- 被改写：实际收到的 chord 与预期不同。
- 无观测：监听窗口关闭前没有任何按键。

```mermaid
sequenceDiagram
    participant Row as "ConflictRowView"
    participant LTC as "LiveTestCoordinator"
    participant ST as "ShortcutTester"
    participant OS as "macOS 事件链"
    participant LTV as "LiveTestVerdict"

    Row->>LTC: start(for: chord)
    LTC->>ST: start(for: chord)
    ST->>OS: 安装头监听点
    ST->>OS: 安装尾监听点
    ST->>ST: 倒计时监听窗口
    Note over ST,OS: 用户按下被测快捷键
    ST->>ST: observeAtHead(chord)
    ST->>ST: observeAtTail(chord)
    ST->>ST: settle()
    LTC->>ST: verdict(for: chord, items, ownerName)
    ST->>LTV: evaluate(observation, expectedChord, items)
    LTV-->>LTC: LiveTestVerdict
    LTC-->>Row: liveTestState 更新
```

**图表来源**
- [LiveTestCoordinator.swift:1-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L1-L77)
- [ShortcutTester.swift:1-345](file://Kaname/Core/Input/ShortcutTester.swift#L1-L345)
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)

**章节来源**
- [LiveTestCoordinator.swift:1-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L1-L77)
- [ShortcutTester.swift:1-345](file://Kaname/Core/Input/ShortcutTester.swift#L1-L345)
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)

### TapDiagnostics、TapHealth 与 TapRecoveryGate：连击回放健康恢复
这三个组件共同维护连击事件监听的健康状态，避免“键盘看似冻结但 CPU 很低”的问题。

- `TapDiagnostics` 是诊断日志的结构化字段，包含触发原因、尝试次数、进程可信度、系统启用状态、存活时长和恢复决策。
- `TapHealth` 管理连续禁用计数：
  - 每次事件经过时，如果在恢复窗口内则忽略，超过恢复窗口才清零计数。
  - 每次禁用时增加计数；在允许的重试预算内返回“重新启用”，否则返回“拆除”。
  - 重试预算设计为极短序列，因为反复重新启用无法运行的 tap 会让输入流更卡。
- `TapRecoveryGate` 防止恢复状态泄漏：
  - 如果已经排队重新启用，新的禁用事件不应重复处理。
  - 恢复任务运行、取消或从未排队后，必须重置挂起标志。

```mermaid
flowchart TD
    Disable["系统报告事件监听被禁用"] --> Gate["TapRecoveryGate.shouldHandleDisable(isRunning)"]
    Gate -->|否| Ignore["忽略：已在恢复中或监听器未运行"]
    Gate -->|是| Health["TapHealth.recordDisable(trusted)"]
    Health --> Trusted{"仍具有 Accessibility 可信度？"}
    Trusted -->|否| Teardown["TapRecovery.tearDown"]
    Trusted -->|是| Budget{"是否仍在重试预算内？"}
    Budget -->|否| Teardown
    Budget -->|是| Reenable["TapRecovery.reEnable(after)"]
    Reenable --> Schedule["TapRecoveryGate.schedule()"]
    Schedule --> Run["恢复任务执行"]
    Run --> Finish["TapRecoveryGate.finish()"]
    Event["事件通过监听点"] --> Record["TapHealth.recordEvent(now)"]
    Record --> Reset["连续禁用计数归零"]
```

**图表来源**
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [TapRecoveryGate.swift:1-28](file://Kaname/Core/Pure/TapRecoveryGate.swift#L1-L28)

**章节来源**
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [TapRecoveryGate.swift:1-28](file://Kaname/Core/Pure/TapRecoveryGate.swift#L1-L28)

### SettingsWindowController 与 ConflictRowView：UI 集成
`SettingsWindowController` 负责打开设置窗口，并提供 `showConflicts()`，强制以冲突标签作为初始 tab。它会替换已存在窗口的 root view，从而绕过 SwiftUI 自身 tab 状态，确保菜单项或冲突徽标可以直接跳转到冲突页。

`ConflictRowView` 展示一行冲突：
- 顶部显示 chord 和 `CategoryBadge`。
- 对于 always-on 冲突，显示 `verdictText`：唯一赢家、并列或菜单顺序。
- 成员列表列出每个 `BindingItem` 的事件层、所有者和标题。
- 底部提供实时测试按钮，并根据 `state.liveTestState` 显示计时、取消、结果或不可用原因。

```mermaid
sequenceDiagram
    participant Menu as "菜单栏或冲突徽标"
    participant SWC as "SettingsWindowController"
    participant View as "SettingsView / ConflictRowView"
    participant State as "EngineState"

    Menu->>SWC: showConflicts()
    SWC->>SWC: present(initialTab:.conflicts)
    SWC->>View: 创建根视图并注入 EnvironmentObject
    View->>State: 读取 crossAppConflicts、conflictOwner、conflictCategory
    View->>View: 渲染 ConflictRowView
    View->>State: 启动/取消实时测试
    State-->>View: liveTestState 变化
```

**图表来源**
- [SettingsWindowController.swift:60-103](file://Kaname/UI/Settings/SettingsWindowController.swift#L60-L103)
- [ConflictRowView.swift:1-200](file://Kaname/UI/Settings/ConflictRowView.swift#L1-L200)
- [EngineState.swift:1-296](file://Kaname/Core/Engine/EngineState.swift#L1-L296)

**章节来源**
- [SettingsWindowController.swift:1-103](file://Kaname/UI/Settings/SettingsWindowController.swift#L1-L103)
- [ConflictRowView.swift:1-258](file://Kaname/UI/Settings/ConflictRowView.swift#L1-L258)

## 依赖关系分析
冲突检测的关键依赖如下：

```mermaid
graph LR
    AppMenu["应用菜单<br/>CatalogLoader"] --> CC["ConflictCenter"]
    ConfigBindings["第三方配置绑定<br/>EngineState.configBindings"] --> CC
    SystemHotkeys["系统热键<br/>EngineState.systemBindings"] --> CC
    CC --> CD["ConflictDetector"]
    CD --> CAT["ConflictCategory"]
    CD --> VER["LayerVerdict"]
    CC --> ESC["EngineState.crossAppConflicts"]
    CC --> CACHE["ConflictCache"]
    UI["ConflictRowView"] --> ESC
    UI --> LIVE["LiveTestCoordinator"]
    LIVE --> TESTER["ShortcutTester"]
    TESTER --> OBS["LiveTestObservation"]
    OBS --> VERDICT["LiveTestVerdict"]
```

**图表来源**
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)
- [ConflictDetector.swift:1-321](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L321)
- [EngineState.swift:1-296](file://Kaname/Core/Engine/EngineState.swift#L1-L296)
- [LiveTestCoordinator.swift:1-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L1-L77)
- [ShortcutTester.swift:1-345](file://Kaname/Core/Input/ShortcutTester.swift#L1-L345)
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)
- [ConflictRowView.swift:1-258](file://Kaname/UI/Settings/ConflictRowView.swift#L1-L258)

**章节来源**
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)
- [ConflictDetector.swift:1-321](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L321)
- [EngineState.swift:1-296](file://Kaname/Core/Engine/EngineState.swift#L1-L296)

## 性能与缓存策略
冲突检测的性能关键点有三处：

1. **跨应用扫描延迟**  
   `ConflictCenter.rescan()` 在每个应用加载完成后增量构建冲突列表，并通过 `publishIfDue()` 限制每秒最多发布一次。这样即使菜单项很多，界面也不会每添加一个应用就完整重绘一次。

2. **磁盘缓存**  
   `ConflictCache` 只在扫描全部成功时保存结果，负载包括 `schemaVersion`、`scannedAt` 和 `CachedConflict` 列表。加载时会检查 schema 版本，避免旧格式破坏新状态。首次打开冲突页会优先使用缓存，只有缓存为空时才扫描。

3. **本地冲突重建**  
   `recompute(items:)` 复用 `ConflictDetector.conflicts`，同时更新 `conflictIDs`，保证面板忽略集合与冲突列表保持一致。

```mermaid
flowchart TD
    Open["打开冲突页"] --> CheckCache["ConflictCache.load()"]
    CheckCache --> HasCache{"有有效缓存？"}
    HasCache -->|是| Restore["恢复 crossAppConflicts、扫描时间、扫描状态"]
    HasCache -->|否| Scan["rescan() 遍历应用"]
    Scan --> Throttle["publishIfDue()<br/>每秒最多一次"]
    Throttle --> Save["成功时 ConflictCache.save()"]
    Restore --> Show["立即显示冲突列表"]
    Save --> Show
```

**图表来源**
- [ConflictCenter.swift:20-150](file://Kaname/Core/Engine/ConflictCenter.swift#L20-L150)
- [ConflictCache.swift:1-42](file://Kaname/Core/Services/ConflictCache.swift#L1-L42)

**章节来源**
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)
- [ConflictCache.swift:1-42](file://Kaname/Core/Services/ConflictCache.swift#L1-L42)

## 用户操作示例：打开冲突页、查看赢家、运行实时测试

### 打开设置中的冲突标签
- 通过菜单栏齿轮或“显示冲突”入口调用 `SettingsWindowController.showConflicts()`。
- 控制器创建或替换根视图，并以 `.conflicts` 作为初始 tab。
- SwiftUI 环境注入 `ShortcutEngine`、`EngineState`、`Localization` 等对象。
- 冲突页面读取 `EngineState.crossAppConflicts`、`conflictOwner`、`conflictCategory` 进行筛选和展示。

**相关实现位置**
- [SettingsWindowController.swift:60-103](file://Kaname/UI/Settings/SettingsWindowController.swift#L60-L103)
- [EngineState.swift:1-296](file://Kaname/Core/Engine/EngineState.swift#L1-L296)

### 查看冲突类型与可能赢家
- 每个冲突行显示 `CategoryBadge`，对应 `ConflictCategory`：菜单顺序、系统遮蔽、工具遮蔽、工具自重叠、系统对系统、系统对工具、工具对工具。
- 如果是 always-on 冲突，行会显示 `verdictText`：
  - 唯一赢家：显示所有者名称和事件层解释。
  - 并列：说明多个 binding 处于同一最低层，注册顺序无法确定。
  - 菜单顺序：说明只有菜单项参与，由前台应用菜单顺序决定。
- 成员列表列出所有 claimant，包括事件层、所有者和应用菜单标题。

**相关实现位置**
- [ConflictRowView.swift:20-120](file://Kaname/UI/Settings/ConflictRowView.swift#L20-L120)
- [ConflictDetector.swift:1-200](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L200)

### 运行实时测试确认快捷键是否被 Karabiner 或系统接管
- 在冲突行点击“开始测试”。
- `ConflictRowView` 调用引擎启动实时测试，`LiveTestCoordinator` 启动 `ShortcutTester`。
- `ShortcutTester` 安装头尾两个只读监听点，等待用户在监听窗口内按键。
- 测试结束后，`LiveTestCoordinator.verdict(for:)` 组合扫描结果与观测结果，生成 `LiveTestVerdict`。
- 常见结论：
  - “被事件监听吞掉”：可能由 Karabiner 或其他工具拦截。
  - “到达应用”：可能是菜单项或已注册命令。
  - “到达未注册应用”：应用有反应，但扫描未发现该 combo。
  - “存活但未认领”：按键通过了事件监听层，没有可见反应。
  - “被改写”：系统或工具改写了 chord。
  - “无观测”：监听窗口关闭前未收到按键。

**相关实现位置**
- [ConflictRowView.swift:120-200](file://Kaname/UI/Settings/ConflictRowView.swift#L120-L200)
- [LiveTestCoordinator.swift:1-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L1-L77)
- [ShortcutTester.swift:1-345](file://Kaname/Core/Input/ShortcutTester.swift#L1-L345)
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)

## 故障排查指南

### 冲突列表为空但快捷键确实有问题
- 检查是否从未触发过跨应用扫描：`crossAppScannedAt` 为 nil 表示尚未扫描。
- 手动触发 `ConflictCenter.prepare()` 或 `rescan()`，让引擎扫描运行中的应用。
- 如果某些应用权限被拒绝，`crossAppFailedAppCount` 会大于零，部分应用菜单可能缺失。
- 若只需确认本地冲突，可使用 `recompute(items:)` 基于当前 catalog 重建。

**相关实现位置**
- [ConflictCenter.swift:20-150](file://Kaname/Core/Engine/ConflictCenter.swift#L20-L150)
- [EngineState.swift:1-296](file://Kaname/Core/Engine/EngineState.swift#L1-L296)

### 系统热键名称显示为短横线或重复快捷键
- Carbon 返回的系统热键描述通常是空的，名称来自 `SystemHotkeyNames`。
- 如果 chord 不在内置表中，名称会留空，UI 用短横线表示“未知名称”。
- 用户重新分配的快捷键不会出现在名称表中，因此显示为快捷键本身，这是有意为之，避免显示错误名称。

**相关实现位置**
- [SystemHotkeyReader.swift:1-64](file://Kaname/Core/AX/SystemHotkeyReader.swift#L1-L64)
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)

### 实时测试一直显示“无观测”或“不可用”
- 可能原因：
  - 没有 Accessibility 权限。
  - 测试窗口关闭前未按键。
  - 测试监听点被系统禁用，且重试一次后仍失败。
  - 实际按键 chord 被改写，导致 `LiveTestVerdict` 报告“被改写”。
- 检查 `ShortcutTester` 的状态和 `LiveTestVerdict` 的具体结论，不要只看颜色。

**相关实现位置**
- [ShortcutTester.swift:1-345](file://Kaname/Core/Input/ShortcutTester.swift#L1-L345)
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)

### 连击回放卡顿或键盘感觉冻结
- 检查 `TapHealth.consecutiveDisables` 是否持续增长。
- 检查 `TapRecoveryGate.isPending` 是否长期为 true，这表示恢复状态泄漏。
- 检查 `TapDiagnostics.detail` 中的 `trusted`、`enabled`、`stoodForMilliseconds`：
  - `trusted=false`：失去 Accessibility，应放弃恢复。
  - `enabled=false`：系统认为监听已禁用。
  - `stoodForMilliseconds` 很小或长期为 null：事件可能没有通过监听回调。
- 若连续禁用超过重试预算，`TapHealth` 会返回 `tearDown`，不再重新启用。

**相关实现位置**
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [TapRecoveryGate.swift:1-28](file://Kaname/Core/Pure/TapRecoveryGate.swift#L1-L28)

## 结论
冲突检测子系统把“哪些东西抢了这个快捷键”和“谁更可能赢”拆成两个问题：前者靠 `ConflictCenter` 聚合应用菜单、系统热键和第三方配置，后者靠 `ConflictDetector` 的分类器和事件层模型。静态分析给出“可能赢家”，实时测试补充“实际赢家”。

这套设计的关键优势是分层清晰：
- 扫描流程在主线程外计算、主线程节流发布。
- 分类逻辑是纯函数式枚举与结构体，便于测试。
- 系统热键通过 Carbon 读取，名称通过内置表补齐。
- 实时测试通过双监听点区分“被事件监听吞掉”和“到达应用”。
- 连击健康恢复克制地重试一次，避免修复一个小问题却制造更大的输入冻结。

对使用者而言，最实用的路径是：先看冲突类型和可能赢家，再对有疑问的快捷键运行实时测试；如果结论指向 Karabiner 或系统快捷键，再回到相应配置界面调整。