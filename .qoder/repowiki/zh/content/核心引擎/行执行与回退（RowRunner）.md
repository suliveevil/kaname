# 行执行与回退（RowRunner）

<cite>
**本文引用的文件**
- [RowRunner.swift](file://Kaname/Core/Engine/RowRunner.swift)
- [MenuTrigger.swift](file://Kaname/Core/AX/MenuTrigger.swift)
- [ShortcutInjector.swift](file://Kaname/Core/Input/ShortcutInjector.swift)
- [InjectionTargetPolicy.swift](file://Kaname/Core/Pure/InjectionTargetPolicy.swift)
- [KeySwallowRules.swift](file://Kaname/Core/Pure/KeySwallowRules.swift)
- [UsageStore.swift](file://Kaname/Core/Storage/UsageStore.swift)
- [PanelSession.swift](file://Kaname/Core/Engine/PanelSession.swift)
- [SearchSession.swift](file://Kaname/Core/Engine/SearchSession.swift)
- [EngineState.swift](file://Kaname/Core/Engine/EngineState.swift)
- [InjectionPlan.swift](file://Kaname/Core/Pure/InjectionPlan.swift)
- [SessionOwnership.swift](file://Kaname/Core/Pure/SessionOwnership.swift)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能考虑](#性能考虑)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 简介
本文聚焦 Kaname 引擎中“选中一行菜单项后如何执行”的核心流程，尤其是 `RowRunner` 的选择与回退策略：先尝试通过 Accessibility 直接点击目标应用中的菜单元素；若元素失效、菜单不可访问或目标应用拒绝按下操作，则回退到 `ShortcutInjector`，把已解析的快捷键通过 CGEvent HID 注入到之前同步捕获的目标应用。对于连击（KeyChord / ChordComposition），系统在激活目标之前整条回放计划被解析为 `InjectionStep` 列表，成功后按顺序回放多段按键。

文档同时说明调用方如何通过新的必填 `target: InjectionTarget?` 参数解决异步菜单扫描期间的“当前前台应用漂移”，并指出 EngineState 表面会话令牌与注入拥有权令牌在 AX 点击返回后、搜索目标 activate() 派发前、以及注入结果发布前的校验位置。进一步解释 `InjectionPlan` 为何优先使用主映射键、再按记录顺序尝试替写字母映射、遇到不可映射步骤即整体拒绝，以及 `KeySwallowRules`、`UsageStore`、`EnginePhase` 等相邻行为如何配合这一更新后的执行路径。最后提供面板点击、复制命令、多级连击、usage.json 统计和会话取消的示例，并覆盖 AX 权限不足、目标应用未响应、CGEvent 注入失败及旧会话回放的风险缓解。

## 项目结构
围绕行执行的代码主要分布在以下模块：
- 执行层：`RowRunner` 是选中行的最终执行者；`PanelSession` 与 `SearchSession` 负责交互入口、生命周期和目标捕获。
- 输入层：`ShortcutInjector` 负责将解析好的 `KeyChord` 安全地注入到指定目标；`EngineState.enqueueInjection` 统一调度注入任务与令牌。
- 纯逻辑层：`InjectionTargetPolicy` 判断前台是否为目标应用；`KeySwallowRules` 决定是否吞掉原始事件；`InjectionPlan` 把完整弦量成可重放的步骤序列；`ChordComposition` 处理面板连击深入。
- 存储层：`UsageStore` 以 bundleID|chord 为键记录 usage.json 统计与收藏夹，并提供延迟写入与 flush 超时保护。
- 数据模型：`KeyChord`、`InjectionStep`、`InjectionOutcome`、`SessionToken` 描述按键步骤、回放状态与会话归属。

```mermaid
graph TB
    Panel["面板会话<br/>PanelSession"] --> Runner["行执行器<br/>RowRunner"]
    Search["搜索调色板<br/>SearchSession"] --> Runner
    Runner --> MenuTrigger["菜单触发器<br/>MenuTrigger.press"]
    Runner --> Injector["快捷键注入器<br/>ShortcutInjector"]
    Injector --> Policy["注入目标策略<br/>InjectionTargetPolicy"]
    Runner --> Usage["使用统计存储<br/>UsageStore"]
    Runner --> Plan["注入计划<br/>InjectionPlan"]
    Runner -.-> State["引擎状态<br/>EngineState"]
    State --> Ownership["会话拥有权<br/>SessionOwnership"]
    Composition["连击组合<br/>ChordComposition"] --> Swallow["吞键规则<br/>KeySwallowRules"]
```

**图表来源**
- [PanelSession.swift:1028-1090](file://Kaname/Core/Engine/PanelSession.swift#L1028-L1090)
- [SearchSession.swift:133-205](file://Kaname/Core/Engine/SearchSession.swift#L133-L205)
- [RowRunner.swift:212-329](file://Kaname/Core/Engine/RowRunner.swift#L212-L329)
- [ShortcutInjector.swift:27-223](file://Kaname/Core/Input/ShortcutInjector.swift#L27-L223)
- [InjectionTargetPolicy.swift:7-116](file://Kaname/Core/Pure/InjectionTargetPolicy.swift#L7-L116)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [InjectionPlan.swift:1-39](file://Kaname/Core/Pure/InjectionPlan.swift#L1-L39)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [EngineState.swift:170-232](file://Kaname/Core/Engine/EngineState.swift#L170-L232)
- [SessionOwnership.swift:1-25](file://Kaname/Core/Pure/SessionOwnership.swift#L1-L25)

**章节来源**
- [RowRunner.swift:1-60](file://Kaname/Core/Engine/RowRunner.swift#L1-L60)
- [PanelSession.swift:1028-1090](file://Kaname/Core/Engine/PanelSession.swift#L1028-L1090)
- [SearchSession.swift:133-205](file://Kaname/Core/Engine/SearchSession.swift#L133-L205)

## 核心组件
- `RowRunner`：行执行的唯一终点。它先拒绝配置文件源或受限制策略的行，再尝试 `MenuTrigger.press`；若失败且存在快捷键，则通过 `EngineState.enqueueInjection` 交给 `ShortcutInjector`。面板与搜索两种 Origin 的成功时机不同，但共享同一回退逻辑；`runSystemHotkey` 无 AX 菜单元素，因此先捕获前台目标、关闭面板再回放。
- `MenuTrigger`：仅做一次 AX 操作。它设置元素级消息超时并在失败时写诊断日志，不会自行决定用户应看到什么。
- `ShortcutInjector`：对已确定的 `InjectionTarget` 调用 `InjectionPlan.steps`，整条解析成功后才激活目标应用；等待前后两次用 `InjectionTimeline` 检查前台应用；每个步骤前再次执行 `stepRefusal`。只有 `sent` 才算发送成功；其余情况包括 `cancelled`、`targetMissing`、`targetNotFrontmost`、`emptyChord`、`eventCreationFailed`。
- `EngineState.enqueueInjection`：每次调用创建新的注入拥有权令牌，取消上一项任务，并把实际回调结果用新令牌所有权重新封装：若老任务后来完成，返回 `.cancelled`。
- `InjectionTargetPolicy`：比较目标 PID 与前台 PID，必要时再比较 Bundle ID；输出 send/noFrontmostApp/wrongApp/notActive。
- `KeySwallowRules`：基于全局热键规则、面板捕获的键码与标识符、Escape 硬吞、分页字符回答是否需要吞掉原始事件。
- `UsageStore`：内存修改后延迟 1.2 秒在 utility 队列写 usage.json；flush 带 0.5 秒超时；不存原始按键，只存 bundleID|chord 与时间戳。
- `InjectionPlan`：过滤修饰键步骤；任一非修饰步骤不可映射即整体拒绝 emptyChord；主映射键失败时才尝试 alternates。
- `SessionOwnership`：为 surface 和 injection 分别维护单调递增 token；老会话不能在后续 UI 变更或按键发出后冒充“仍属当前”。

**章节来源**
- [RowRunner.swift:212-329](file://Kaname/Core/Engine/RowRunner.swift#L212-L329)
- [MenuTrigger.swift:1-46](file://Kaname/Core/AX/MenuTrigger.swift#L1-L46)
- [ShortcutInjector.swift:27-223](file://Kaname/Core/Input/ShortcutInjector.swift#L27-L223)
- [EngineState.swift:200-232](file://Kaname/Core/Engine/EngineState.swift#L200-L232)
- [InjectionTargetPolicy.swift:7-116](file://Kaname/Core/Pure/InjectionTargetPolicy.swift#L7-L116)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [InjectionPlan.swift:1-39](file://Kaname/Core/Pure/InjectionPlan.swift#L1-L39)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [SessionOwnership.swift:1-25](file://Kaname/Core/Pure/SessionOwnership.swift#L1-L25)

## 架构总览
RowRunner 的执行链路已经改为“由调用方同步捕获目标，再由 RowRunner/ShortcutInjector 在回放前二次验证”的模式：

```mermaid
sequenceDiagram
    participant User as "用户"
    participant Panel as "面板会话"
    participant Search as "搜索会话"
    participant Runner as "RowRunner"
    participant AX as "Accessibility 菜单触发"
    participant State as "EngineState"
    participant Injector as "ShortcutInjector"
    participant System as "macOS CGEvent"
    participant Store as "UsageStore"

    User->>Panel: "点击某一行"
    Panel->>Panel: "beginRunning(row)"
    Panel->>Panel: "surfaceSessionToken + 捕获 InjectionTarget"
    Panel->>Runner: "resolveElement(rowID)"
    Runner-->>Panel: "AXUIElement? 或 nil"
    Panel->>Runner: "run(item, rowID, element, origin=panel, target)"

    alt "允许执行且有 AX 元素"
        Runner->>AX: "press(element)"
        AX-->>Runner: "pressed"
        opt "AX 成功"
            Runner->>Store: "立即记录统计"
            Runner-->>User: "显示已执行提示"
        else "AX 失败"
            Runner->>Runner: "检查是否有快捷键"
            opt "有快捷键"
                Runner->>State: "enqueueInjection(chord, to: target, delay)"
                State->>Injector: "post(chord, to: target, delay)"
                Injector->>System: "InjectionPlan.steps → CGEvent"
                System-->>Injector: "sent/failed"
                Injector-->>State: "outcome"
                alt "sent"
                    state->>Store: "面板不在这里记录（已由 AX 分支记过）"
                    Runner-->>User: "显示已执行提示"
                else "非 sent"
                    Runner-->>User: "显示失败通知或忽略 cancelled"
                end
            else "无快捷键"
                Runner-->>User: "显示不可运行通知"
            end
        end
    else "禁止执行"
        Runner-->>User: "显示受限或不受支持通知"
    end
```

**图表来源**
- [PanelSession.swift:1048-1088](file://Kaname/Core/Engine/PanelSession.swift#L1048-L1088)
- [RowRunner.swift:212-329](file://Kaname/Core/Engine/RowRunner.swift#L212-L329)
- [EngineState.swift:219-232](file://Kaname/Core/Engine/EngineState.swift#L219-L232)
- [ShortcutInjector.swift:27-223](file://Kaname/Core/Input/ShortcutInjector.swift#L27-L223)

## 详细组件分析

### 目标捕获与新增的 run(...) 签名
`RowRunner.run` 现在包含一个必填的 `target: InjectionTarget?` 和一个可选的 `searchTarget: NSRunningApplication?`。其关键约束是：**不能再假定调用时可以读取“当前前台应用”**。原因有三：
- AX 菜单元素可能在后台应用中被遍历，不应自动偷取焦点。
- 面板和搜索路径之间可能插入异步等待；前台可在等待期间变化。
- `SearchSession` 可能从另一个作用域扫描目标，而不是严格意义上的 frontmost 应用。

调用方必须同步承担这个责任：
- **面板路径**：`PanelSession.activateCatalogItem` 在进入异步 `rowRunner.resolveElement` 前，保存 `state.surfaceSessionToken` 和 `injectionTargetForFrontmost()` 的结果；只有在会话仍未替换、runningRowID 仍是该行时才继续执行。
- **搜索路径**：`SearchSession.activateSearchResult` 先构造目标 `NSRunningApplication` 与 `InjectionTarget`；如果是作用域应用且不活跃，先 `scoped.activate()`，再异步调用 `triggerSearchItem`；`triggerSearchItem` 在 AX 遍历完成后把 `item`、`targetApp`、`injectionTarget` 和原始 `session` 传给 `rowRunner.run`。

如果 `target` 为 nil，RowRunner 会跳过全部回退，直接调用 `reportInjectionFailure(.targetMissing)`，并显示“目标不可用”类通知。这意味着遗漏目标捕获不再是静默失败，而是明确暴露为不可回放。

#### 示例：点击面板中的一行
```swift
// PanelSession.activateCatalogItem 的行为（逻辑摘要）
let session = state.surfaceSessionToken
let target = injectionTargetForFrontmost()
Task { @MainActor in
    let element = await rowRunner.resolveElement(forRowID: rowID)
    guard state.surfaceSessionToken == session else { return }
    // ... 结束 running、记录统计、dismissPanel ...
    await rowRunner.run(item, rowID: rowID, element: element, origin: .panel, target: target)
}
```

这里没有把 `current foreground app` 作为延迟读入回放阶段；即使 `resolveElement` 等待了很久，`target` 仍是对应点击那一刻的前台进程。

**章节来源**
- [RowRunner.swift:212-308](file://Kaname/Core/Engine/RowRunner.swift#L212-L308)
- [PanelSession.swift:1048-1088](file://Kaname/Core/Engine/PanelSession.swift#L1048-L1088)
- [SearchSession.swift:133-205](file://Kaname/Core/Engine/SearchSession.swift#L133-L205)

### 会话令牌与注入拥有权：避免旧回放劫持新界面
EngineState 有两组所有权令牌：
- `surfaceSessionToken`：用于面板/调色板生命周期的 UI 状态；`beginSurfaceSession()` 在打开搜索、测试或新回放前撤销上一个会话。
- `injectionOwnership`：用于注入任务；`cancelInjection()` 提升注入序列号并取消未完成的回放。

校验点分布在三个层次：
1. `RowRunner.run` 开始处读取 `session = state.surfaceSessionToken`，随后在 AX 成功分支内、回退分支入口再次比较该 token。
2. `SearchSession.triggerSearchItem` 同样保留原始 `session`，在 AX 元素解析之后检查 `Task.isCancelled` 和 `state.surfaceSessionToken == session`。
3. `EngineState.enqueueInjection` 每次创建新的 `token = injectionOwnership.begin()`，并把回调封装成新任务：即使底层 `ShortcutInjector.post` 已经完成，若新注入已经启动，旧回调返回 `.cancelled`。

这一设计解决了“旧会话完成时，界面已经是下一个面板/搜索结果”的问题：不是靠阻塞线程同步刷新，而是让陈旧任务继续运行但在发布 UI 或副作用前自我否决。

```mermaid
flowchart TD
    Token["开始回放"] --> ReadToken["读取 surfaceSessionToken 并缓存"]
    ReadToken --> AXWalk["异步解析 AX 元素"]
    AXWalk --> CheckAx{"AX 成功？"}
    CheckAx -->|是| ValidateSurface{"surfaceSessionToken 仍属当前会话？"}
    CheckAx -->|否| Enqueue["enqueueInjection(target, chord)"]
    ValidateSurface -->|否| StopOld["中止旧会话行为"]
    ValidateSurface -->|是| MaybeActivate["searchTarget.activate()"]
    MaybeActivate --> CheckInject{"enqueueInjection 仍拥有 token？"}
    Enqueue --> CheckInject
    CheckInject -->|否| Cancelled["返回 .cancelled"]
    CheckInject -->|是| PostSteps["postSteps 逐步骤回放"]
    PostSteps --> Outcome{"最终注入结果"}
```

**图表来源**
- [RowRunner.swift:221-308](file://Kaname/Core/Engine/RowRunner.swift#L221-L308)
- [SearchSession.swift:175-205](file://Kaname/Core/Engine/SearchSession.swift#L175-L205)
- [EngineState.swift:200-232](file://Kaname/Core/Engine/EngineState.swift#L200-L232)
- [SessionOwnership.swift:1-25](file://Kaname/Core/Pure/SessionOwnership.swift#L1-L25)

**章节来源**
- [EngineState.swift:170-232](file://Kaname/Core/Engine/EngineState.swift#L170-L232)
- [RowRunner.swift:221-308](file://Kaname/Core/Engine/RowRunner.swift#L221-L308)
- [SearchSession.swift:88-205](file://Kaname/Core/Engine/SearchSession.swift#L88-L205)
- [SessionOwnership.swift:1-25](file://Kaname/Core/Pure/SessionOwnership.swift#L1-L25)

### InjectionPlan：整条连击提前解析而非逐步跳过
旧的 ShortcutInjector 描述中曾暗示“逐步跳过无法映射的键”，但实现证据已改为由 `InjectionPlan.steps` 在激活目标之前一次性构建 `InjectionStep` 列表：

1. 过滤修饰键步骤；如果没有非修饰步骤，返回 nil。
2. 对每个 `KeyStep`，先试记录的主映射键，找不到再依次尝试 `alternates`。
3. **任意一步不可映射就整体返回 nil**。
4. 成功后 `ShortcutInjector.post` 才开始激活应用，并按顺序 post `keyDown/keyUp`，在非最后一步之间加入约 0.04 秒间隔。

这样做的好处是：如果命令是 `⌃K ⌘R`，而中间某个键在当前键映射下不可翻译，系统不会因为前半段已经发布而留下残缺快捷键；整条回放都会被拒绝为 `.emptyChord`，调用方知道“什么都没发”。

```mermaid
flowchart TD
    Start["ShortcutInjector.post(KeyChord)"] --> Plan["InjectionPlan.steps(for: chord)"]
    Plan --> Filter["过滤修饰键步骤"]
    Filter --> Empty{"有非修饰步骤？"}
    Empty -->|否| Reject["返回 nil → .emptyChord"]
    Empty -->|是| MapEach["逐个 key 找 keyCode"]
    MapEach --> Primary["优先 step.key"]
    Primary --> Alt["否则按 alternates 顺序尝试"]
    Alt --> Fail{"任何步骤都找不到 keyCode？"}
    Fail -->|是| Reject
    Fail -->|否| Resolve["生成 InjectionStep 列表"]
    Resolve --> Activate["激活目标并检查前台"]
    Activate --> Steps["逐步 replay KeyDown/KeyUp"]
```

**图表来源**
- [InjectionPlan.swift:11-39](file://Kaname/Core/Pure/InjectionPlan.swift#L11-L39)
- [ShortcutInjector.swift:27-115](file://Kaname/Core/Input/ShortcutInjector.swift#L27-L115)
- [ShortcutInjector.swift:204-223](file://Kaname/Core/Input/ShortcutInjector.swift#L204-L223)

这与面板连击 `ChordComposition` 不同：`ChordComposition` 负责根据物理按键和挂起修饰键决定“进入下一级菜单还是完成命令”，属于交互式探针；而 `InjectionPlan` 负责把已完成或可回放绑定的 `KeyChord` 转为实际的 CGEvent 输入步骤。

**章节来源**
- [InjectionPlan.swift:1-39](file://Kaname/Core/Pure/InjectionPlan.swift#L1-L39)
- [ShortcutInjector.swift:27-115](file://Kaname/Core/Input/ShortcutInjector.swift#L27-L115)
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)

### 面板与搜索的来源差异
虽然 RowRunner 合并了执行逻辑，但两条路径的语义仍有区别：

| 行为 | 面板（origin=.panel） | 搜索（origin=.search） |
|---|---|---|
| AX 点击成功 | 立即显示已执行 HUD，并调用 `Diag.action` | 先把 `searchTarget?.activate()` 派发到主队列，再记录统计 |
| 统计记录时机 | AX 成功后立即记录 `usageKey` | 仅在注入结果为 `.sent` 时记录；AX 成功则按上面分支记录 |
| 回退时 HUD | 等到 `enqueueInjection.value` 后判断 `outcome == .sent` | 同上，统计放在注入成功分支之外 |
| 目标不可用 | 显示失败通知 | 同上，且搜索路径本身不显示“已执行”HUD |
| 无快捷键 | 显示“不可运行/菜单不可回放”通知 | 同上，并保持搜索面板可见 |

这说明更新原因中对搜索统计描述的修正已落实：**不再是在注入成功分支之外无条件记录**，而是“注入成功才记录”；AX 成功路径已在各自分支内记录。

```mermaid
flowchart TD
    Start["RowRunner.run"] --> AXOK{"AX 点击成功？"}
    AXOK -->|是| Origin{"origin？"}
    Origin -->|panel| RecordPanel["记录 usageKey → showExecutedNotice"]
    Origin -->|search| Activated["searchTarget.activate()"]
    Activated --> RecordSearch["record(usageKey)"]
    AXOK -->|否| HasChord{"是否有快捷键？"}
    HasChord -->|否| NoChord["显示不可运行通知"]
    HasChord -->|是| Replay["enqueueInjection"]
    Replay --> Result{"outcome == .sent？"}
    Result -->|是| Sent["显示提示（面板）或记录统计（搜索）"]
    Result -->|否| Failure["reportInjectionFailure"]
```

**图表来源**
- [RowRunner.swift:227-308](file://Kaname/Core/Engine/RowRunner.swift#L227-L308)

**章节来源**
- [RowRunner.swift:227-308](file://Kaname/Core/Engine/RowRunner.swift#L227-L308)

### runSystemHotkey：先捕获目标，再关闭面板并回放
系统热键没有 AX 菜单元素，因此走独立路径：
1. 先调用 `injectionTargetForFrontmost()` 同步捕获前台应用。
2. 立刻 `usageStore.record(usageKey:)`。
3. `dismissPanel()` 让界面回到上一个前景应用。
4. 如果 `target` 为空，报告 `.targetMissing`。
5. 立即显示已执行提示（面板设置的“执行反馈”承诺必须兑现）。
6. 通过 `state.enqueueInjection(system.chord, to: target)` 提交回放。

```mermaid
flowchart TD
    Start["runSystemHotkey(system)"] --> Capture["capturedInjectionTargetForFrontmost()"]
    Capture --> RecordStat["record usageKey"]
    RecordStat --> Dismiss["dismissPanel()"]
    Dismiss --> ValidTarget{"target 存在？"}
    ValidTarget -->|否| Report["reportInjectionFailure(.targetMissing)"]
    ValidTarget -->|是| ShowNotice["showExecutedNotice"]
    ShowNotice --> Enqueue["state.enqueueInjection(chord, to: target)"]
```

**图表来源**
- [RowRunner.swift:312-329](file://Kaname/Core/Engine/RowRunner.swift#L312-L329)

**章节来源**
- [RowRunner.swift:312-329](file://Kaname/Core/Engine/RowRunner.swift#L312-L329)

### 快捷键注入：Activation 与逐步骤守卫
ShortcutInjector 的工作顺序如下：
1. 过滤空弦；若 `InjectionPlan.steps` 返回 nil，直接返回 `.emptyChord`。
2. `prepareFrontmost(target)`：若目标进程不存在，返回 `.targetMissing`；若不活跃则调用 `app.activate()` 并等待至 `activationTimeout`；等待期间任务取消会返回 `.cancelled`；超时返回 `.targetNotFrontmost`。
3. 等待后调用 `frontmostState()`，并用 `InjectionTimeline.verdict` 对比。
4. 通过 `InjectionTimeline.outcome(beforeDelay, afterDelay)`：两个检查都必须为 `.send`，否则返回 `.targetNotFrontmost`。
5. `postSteps(steps, target)`：循环播放每个 `InjectionStep`；每次循环先检查 `Task.isCancelled`，再检查 `stepRefusal`，最后创建并发布 CGEvent。

```mermaid
sequenceDiagram
    participant Runner as "RowRunner / SearchSession"
    participant Injector as "ShortcutInjector"
    participant App as "NSRunningApplication"
    participant Workspace as "NSWorkspace"
    participant Timeline as "InjectionTimeline"

    Runner->>Injector: "post(chord, to: target)"
    Injector->>Injector: "steps = InjectionPlan.steps(chord)"
    alt "无法解析整条弦"
        Injector-->>Runner: ".emptyChord"
    else "可回放"
        Injector->>App: "activate()（需要时）"
        Injector->>Workspace: "frontmostState()"
        Injector->>Timeline: "verdict(before)"
        Injector->>Injector: "sleep(delay)"
        Injector->>Timeline: "verdict(after)"
        alt "before != .send 或 after != .send"
            Injector-->>Runner: ".targetNotFrontmost"
        else "准备就绪"
            loop 每个 step
                Injector->>Timeline: "stepRefusal(target, index)"
                Injector->>Workspace: "CGEvent(keyDown/keyUp)"
            end
            Injector-->>Runner: ".sent"
        end
    end
```

**图表来源**
- [ShortcutInjector.swift:27-203](file://Kaname/Core/Input/ShortcutInjector.swift#L27-L203)
- [InjectionTargetPolicy.swift:69-116](file://Kaname/Core/Pure/InjectionTargetPolicy.swift#L69-L116)

**章节来源**
- [ShortcutInjector.swift:27-223](file://Kaname/Core/Input/ShortcutInjector.swift#L27-L223)
- [InjectionTargetPolicy.swift:7-116](file://Kaname/Core/Pure/InjectionTargetPolicy.swift#L7-L116)
- [InjectionPlan.swift:1-39](file://Kaname/Core/Pure/InjectionPlan.swift#L1-L39)

### KeySwallowRules：吞键决策
`KeySwallowRules` 是高频键路径上的纯值判断，不持有运行时对象，便于测试。它合并四类通道：
- 用户的全局热键 `SwallowRule`，含 tolerant 容忍超集修饰。
- `capturedIdentifiers`：面板正在使用的“键+修饰”标识符。
- `capturedKeyCodes`：如 Escape 在任何修饰状态下都被吞掉。
- `capturedCharacters`：分页字符集合，使用 Shift 允许的字符匹配覆盖 CJK 布局差异。

当所有通道都为空时，`isEmpty == true`，快速返回 false，避免频繁分配或查找。

```mermaid
flowchart TD
    Enter["shouldSwallow(keyCode, modifiers, characters)"] --> Empty{"isEmpty？"}
    Empty -->|是| Pass["透传给前台应用"]
    Empty -->|否| Escape{"keyCode ∈ capturedKeyCodes？"}
    Escape -->|是| Swallow["吞键"]
    Escape -->|否| Identifier{"identifier ∈ capturedIdentifiers？"}
    Identifier -->|是| Swallow
    Identifier -->|否| Paging{"Shift 单一修饰且 first(characters) ∈ capturedCharacters？"}
    Paging -->|是| Swallow
    Paging -->|否| Global{"匹配全局 SwallowRule？"}
    Global -->|是| Swallow
    Global -->|否| Pass
```

**图表来源**
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)

**章节来源**
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)

### UsageStore：统计与收藏夹
UsageStore 使用 `bundleID|chord` 作为记录键。面板路径在 AX 成功后立即记录，搜索路径只在 ShortcutInjector 返回 `.sent` 时记录。这确保：
- AX 成功但不需要回放的情况不被漏记。
- 回退注入失败也不会错误地把统计标记为成功。
- 收藏开关和统计数据都延迟写入，减少主线程卡顿。
- 应用退出时通过 `flush(timeout: 0.5)` 终止待写任务并强制写入；超时会记录设置相关的诊断信息。

**章节来源**
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [RowRunner.swift:227-308](file://Kaname/Core/Engine/RowRunner.swift#L227-L308)

### 连击与多级菜单的回放
连击有两种语义需要注意区分：
- **面板内的交互式连击**：`ChordComposition` 在每次按键后判断是否完成命令、继续深入层级，还是 noMatch。若是“面板参与组合”，KeySwallowRules 会吞掉对应按键，防止前台应用重复处理。
- **绑定项的完整 KeyChord 回放**：一旦 RowRunner 确定要回放快捷键，就会把它交给 `InjectionPlan` 和 `ShortcutInjector`。此时不需要再次做连击探测，而是要保证每段按键能稳定发送到正确窗口。

连击多级菜单的实际触发方式：
1. 用户输入命令的多个阶段；面板逐级构建 `prefix`。
2. 到达最后阶段后，PanelSession 选择最终命令行。
3. 如果下一级别仍存在，`nextLevelStep` 不为 nil，则进入 `enterNextLevel` 加深连击。
4. 否则 `RowRunner.run` 尝试 AX 点击，失败后回放整条 KeyChord。

**章节来源**
- [PanelSession.swift:1092-1130](file://Kaname/Core/Engine/PanelSession.swift#L1092-L1130)
- [RowRunner.swift:212-308](file://Kaname/Core/Engine/RowRunner.swift#L212-L308)
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)

### 使用示例与验证

#### 示例 1：点击面板中的一行
- 调用栈：`PanelSession.activate` → `run` → `activateCatalogItem` → 捕获 `target` → 异步 `rowRunner.resolveElement` → `RowRunner.run(element, origin=panel, target)`。
- 成功路径：AX 成功后立刻 `usageStore.record(usageKey)`；如果设置了 `showExecutedHUD`，显示提示。
- 失败路径：AX 失败但没有 chord → 显示不可运行通知；AX 失败且有 chord → 等待注入结果。

#### 示例 2：复制受限或不受支持的命令
- `refuseRestricted` 会优先尝试把 chord 复制到剪贴板；若无 chord，则复制菜单路径；均失败后仍显示受限通知。
- 搜索侧的 `canRunFromSearch` 使用 `PanelRowActionPlan` 判断并复用 `refuseRestricted`，且不关闭搜索面板，避免“关界面等于执行成功”的误解。

#### 示例 3：连击触发多级菜单
- 面板检测到还有下一阶步，则 `enterNextLevel` 追加 probe，不清除已选行，而是重建列表展示下一级。
- 到达最终命令后，才会回到 RowRunner 的执行优先级。

#### 示例 4：查看 usage.json 中的统计更新
- 观察 Application Support/Kaname/usage.json 中对应 `bundleID|chord` 的记录。
- 面板点击通常能在下一次 flush 周期中看到次数增加。
- 搜索路径只有在注入成功时更新计数；若目标不可前台或 CGEvent 创建失败，统计不会被标记成功。
- 程序正常退出时会调用 flush，但若磁盘无响应，控制台可能出现类似“usage.json write did not finish within 0.5s”的诊断。

#### 示例 5：确认会话令牌生效
- 快速切换目标应用或在回退注入等待期间关闭面板/搜索。
- 老任务应得到 `.cancelled`，而不应该弹出本不属于当前界面的 HUD，也不应在另一应用的菜单中意外触发快捷键。

**章节来源**
- [RowRunner.swift:172-203](file://Kaname/Core/Engine/RowRunner.swift#L172-L203)
- [RowRunner.swift:212-329](file://Kaname/Core/Engine/RowRunner.swift#L212-L329)
- [SearchSession.swift:133-205](file://Kaname/Core/Engine/SearchSession.swift#L133-L205)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)

## 依赖关系分析
RowRunner 现在是面板和搜索的共同执行终端；它不再自己猜测前台应用，而是接收已捕获的 InjectionTarget，并通过 EngineState 把注入工作委托给 ShortcutInjector。

```mermaid
graph LR
    PanelSession -->|"capture target before async AX"| RowRunner
    SearchSession -->|"create InjectionTarget & searchTarget"| RowRunner
    RowRunner --> MenuTrigger
    RowRunner --> UsageStore
    RowRunner --> EngineState
    EngineState --> ShortcutInjector
    ShortcutInjector --> InjectionPlan
    ShortcutInjector --> InjectionTargetPolicy
    ChordComposition --> KeySwallowRules
```

**图表来源**
- [PanelSession.swift:1048-1088](file://Kaname/Core/Engine/PanelSession.swift#L1048-L1088)
- [SearchSession.swift:133-205](file://Kaname/Core/Engine/SearchSession.swift#L133-L205)
- [RowRunner.swift:212-329](file://Kaname/Core/Engine/RowRunner.swift#L212-L329)
- [EngineState.swift:219-232](file://Kaname/Core/Engine/EngineState.swift#L219-L232)
- [ShortcutInjector.swift:27-223](file://Kaname/Core/Input/ShortcutInjector.swift#L27-L223)
- [InjectionPlan.swift:1-39](file://Kaname/Core/Pure/InjectionPlan.swift#L1-L39)
- [InjectionTargetPolicy.swift:7-116](file://Kaname/Core/Pure/InjectionTargetPolicy.swift#L7-L116)

**章节来源**
- [RowRunner.swift:212-329](file://Kaname/Core/Engine/RowRunner.swift#L212-L329)
- [ShortcutInjector.swift:27-223](file://Kaname/Core/Input/ShortcutInjector.swift#L27-L223)

## 性能考虑
- AX 元素解析发生在 CatalogLoader 的元素队列上，避免悬垂应用冻结面板；`RowRunner.resolveElement` 还做了快照身份缓存，只把元素 memoize 到正确的 catalog/searchScopeCatalog。
- ShortcutInjector 的激活等待使用 0.02 秒轮询，最长 0.5 秒，并在步骤间隔使用约 0.04 秒，保证目标应用能把多步连击识别为连续输入。
- UsageStore 的主线程操作只是内存修改；持久化通过 `DispatchQueue` 延后 1.2 秒写入，flush 使用 `DispatchGroup.wait(timeout:)`，避免退出时被慢速磁盘卡住。
- KeySwallowRules.isEmpty 的快速失败和 value-type 设计适合键盘高频路径。
- `Task.sleep` 是取消检查点：ShortCircuitInjector 在准备阶段、等待阶段、每步回放前检查 `Task.isCancelled`；EngineState.enqueueInjection 用新 token 包装回调，让被替换任务不发布 UI 变化。

[本节为通用性能建议，基于现有行为总结，不直接复制具体代码片段]

## 故障排查指南

### 常见问题与表现
- **AX 权限不足或菜单元素失效**：`MenuTrigger.press` 失败并写 `.inject` 日志；RowRunner 若有 chord 则回退，若无 chord 则显示“不可运行/菜单不可回放”类失败通知。
- **目标进程消失**：`prepareFrontmost` 找不到 `NSRunningApplication(processIdentifier:)`，返回 `.targetMissing`；RowRunner 显示“目标不可用”，不假装执行成功。
- **目标应用未回到前台**：激活等待超时或 `InjectionTimeline.verdict` 不是 send，返回 `.targetNotFrontmost`；日志记录预期 pid/bundle 与当前前台 pid/bundle 的不匹配。
- **前台应用在被等待期间发生变化**：beforeDelay 与 afterDelay 不一致时，ShortCircuitInjector 记录“target changed during the wait”并返回 `.targetNotFrontmost`。
- **连接键不可映射**：`InjectionPlan.steps` 对任一非修饰步骤找不到 keyCode，整体返回 nil，注入端返回 `.emptyChord`；不会出现部分快捷键残留。
- **CGEvent 创建失败**：`postKey` 创建 keyDown/keyUp 任一失败，返回 `.eventCreationFailed`，RowRunner 显示“运行失败”。
- **注入被取消**：引擎停止、搜索会话关闭或新回放顶替旧回放；回调中 `!injectionOwnership.owns(token)` 返回 `.cancelled`，RowRunner 只显示内部日志，不报“运行失败”。
- **目标为 nil**：由于新签名的 `target` 必填语义，RowRunner 在未捕获前台时直接按 `.targetMissing` 失败，避免静默落到当前随机前台。

### 定位方法
1. 查看诊断日志中的 `.inject` 条目：
   - `ax-press failed`：AX 路径失败。
   - `target pid ... is gone`：目标进程消失。
   - `did not become frontmost` / `target changed during the wait`：目标激活或等待失败。
   - `could not create key events for virtual key ...`：CGEvent 失败。
   - `empty or unmappable chord, nothing posted`：InjectionPlan 整条拒绝。
   - `replay cancelled ...` 或 `replay cancelled, no failure reported`：被取消，不代表应用侧失败。
2. 检查 usage.json：确认统计是否对 bundleID|chord 出现，并注意搜索路径只有在注入成功时才更新统计。
3. 对比 `state.surfaceSessionToken` 和调用方缓存的 session：若旧面板/搜索仍在执行，应看到会话早已被 `beginSurfaceSession` 取代。
4. 对连击问题：确认是否是面板连击（应经 ChordComposition）还是完整绑定的回放（应经 InjectionPlan）；前者关心吞键，后者关心逐步骤投放。

**章节来源**
- [RowRunner.swift:212-345](file://Kaname/Core/Engine/RowRunner.swift#L212-L345)
- [ShortcutInjector.swift:27-223](file://Kaname/Core/Input/ShortcutInjector.swift#L27-L223)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [EngineState.swift:200-232](file://Kaname/Core/Engine/EngineState.swift#L200-L232)

## 结论
RowRunner 仍是 Kaname 行执行的统一入口，但其可靠性重点已从“执行时找到前台应用”迁移到“调用方同步捕获目标，并在整个异步路径中使用 session 与 injection 令牌做守护”。具体变化包括：
- `run(...)` 新增必填 `target: InjectionTarget?`，target 为 nil 时直接按 `.targetMissing` 失败。
- `PanelSession.activateCatalogItem` 与 `SearchSession.activateSearchResult` 都在异步 AX 元素遍历之前捕获目标；搜索路径还会先激活作用域应用，再把 searchTarget 传进去。
- Surface 会话令牌在 AX 点击返回后、搜索目标 activate() 派发前进行校验；旧会话不会冒名显示 HUD 或改变状态。
- 注入拥有权令牌保证旧 `enqueueInjection` 任务即使完成也返回 `.cancelled`，不被新注入覆盖。
- `InjectionPlan.steps` 在激活前先解析完整 KeyChord；任一步骤不可映射导致整条被拒绝，而不是中途失败留下残缺快捷键。
- 搜索来源的使用统计在注入结果为 `.sent` 时记录；面板来源在 AX 成功后立即记录。
- `runSystemHotkey` 改为先捕获前台目标，再关闭面板，最后传入 enqueueInjection。

面对 AX 权限不足、目标应用未响应、CGEvent 注入失败、旧回放竞态和不可映射键等情况，系统通过明确的失败分支、日志、通知以及 `.cancelled` 语义，让用户看到的是“没运行”或“目标不可用”，而不是误以为命令已成功。PanelSession、SearchSession、ShortcutInjector、InjectionTargetPolicy、KeySwallowRules 和 UsageStore 共同构成了这一回退链，使 Kaname 既能优先模仿真实点击，又能在后台恢复可靠的快捷键回放。