# 面板系统（PanelSession）

<cite>
**本文引用的文件**   
- [PanelSession.swift](file://Kaname/Core/Engine/PanelSession.swift)
- [ModifierTapTracker.swift](file://Kaname/Core/Pure/ModifierTapTracker.swift)
- [PendingModifiers.swift](file://Kaname/Core/Pure/PendingModifiers.swift)
- [PanelFilter.swift](file://Kaname/Core/Pure/PanelFilter.swift)
- [PanelFilterPlan.swift](file://Kaname/Core/Pure/PanelFilterPlan.swift)
- [PanelOrdering.swift](file://Kaname/Core/Pure/PanelOrdering.swift)
- [PaginationPlan.swift](file://Kaname/Core/Pure/PaginationPlan.swift)
- [PanelSelection.swift](file://Kaname/Core/Pure/PanelSelection.swift)
- [PanelKeyIntake.swift](file://Kaname/Core/Pure/PanelKeyIntake.swift)
- [PanelRowBuilder.swift](file://Kaname/Core/Pure/PanelRowBuilder.swift)
- [PanelState.swift](file://Kaname/Core/Pure/PanelState.swift)
- [PanelSortOrder.swift](file://Kaname/Core/Pure/PanelSortOrder.swift)
- [PresentationPorts.swift](file://Kaname/Core/Ports/PresentationPorts.swift)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构定位](#项目结构定位)
3. [核心组件总览](#核心组件总览)
4. [架构概览](#架构概览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能考虑](#性能考虑)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 引言
本文聚焦 Kaname 的“面板”子系统，目标是解释 `PanelSession` 如何维护一个面向当前前台应用菜单树浏览的面板生命周期，并说明它与全局搜索调色板的职责边界。面板不是普通文本搜索器：它用于在快捷键参考界面中浏览、过滤、排序、分页和运行命令，支持修饰键渐进式过滤以及连击逐级下钻；而全局搜索调色板则面向跨应用的文本查询。

本文重点覆盖：
- 面板可见后的构建流程：行序列、分组、过滤、排序、分页、选择与交互。
- 修饰键跟踪：`ModifierTapTracker` 与 `PendingModifiers` 的区别。
- 过滤机制：`PanelFilter` 的修饰符与字母令牌队列。
- 排序机制：`PanelOrdering` 与 `PanelSortOrder`。
- 分页计算：`PaginationPlan` 与 `panelPageSize`。
- 选择逻辑：`PanelSelection.resolved`。
- 键盘分发：`PanelKeyIntake` 如何区分面板导航与快捷键组合。
- 与 `RowRunner`、`PresentationPorts` 及 UI 面板控制器的集成。
- 增量过滤、分页渲染、避免全量重建与面板尺寸预算。

## 项目结构定位
面板代码分布在 Core 层：
- 引擎状态与渲染编排：`Core/Engine/PanelSession.swift`。
- 纯值对象与算法：`Core/Pure` 下的修饰键、过滤器、排序、分页、选择、行构建、状态快照等。
- 展示端口：`Core/Ports/PresentationPorts.swift`，将面板行为抽象为协议，解耦 UI。
- UI 控制器位于 `UI/Surface/SurfacePanelController.swift`，通过 `EnginePresenters` 与引擎双向通信。

```mermaid
graph TB
    Engine["面板会话<br/>PanelSession"] --> Ports["展示端口<br/>EnginePresenters"]
    Engine --> RowRunner["行执行器<br/>RowRunner"]
    Engine --> State["引擎状态<br/>EngineState"]
    Engine --> Pure["纯值对象<br/>过滤器/排序/分页/选择"]
    Ports --> Surface["UI 面板控制器<br/>SurfacePanelController"]
    Surface --> Engine
```

**图示来源**
- [PanelSession.swift:1-40](file://Kaname/Core/Engine/PanelSession.swift#L1-L40)
- [PresentationPorts.swift:1-40](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L40)

**章节来源**
- [PanelSession.swift:1-40](file://Kaname/Core/Engine/PanelSession.swift#L1-L40)
- [PresentationPorts.swift:1-40](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L40)

## 核心组件总览
| 组件 | 职责 | 关键行为 |
|---|---|---|
| `PanelSession` | 面板生命周期、行构建、过滤、排序、分页、选择、执行入口 | `rebuildPanel()`、`filteredEntries()`、`orderedHits()`、`applyPanelUpdate()`、`nextPage()`、`previousPage()`、`activateCatalogItem()` |
| `ModifierTapTracker` | 把修饰键按下释放转化为“轻敲”或“按住” | `flagsChanged()` 判断时间窗口与是否被其他键消费 |
| `PendingModifiers` | 合并物理按住与标题栏“钉住”的修饰键 | `held`、`latched`、`effective` |
| `PanelFilter` | 修饰符与字母令牌队列，生成过滤查询 | `toggleModifier()`、`appendLetter()`、`query` |
| `PanelFilterPlan` | 决定字母事件是否进入过滤，或弹出最后一个令牌 | `decision()`、`matchingIDs()` |
| `PanelOrdering` | 按快捷键笔画顺序、修饰优先级或菜单分组排序 | `compare()`、`uses()`、`areInIncreasingOrder()`、`sortedByMenuGroup()` |
| `PanelSortOrder` | 配置中的显示排序策略枚举 | `byModifier`、`byMenuGroup` |
| `PaginationPlan` | 页码取整、翻页循环、是否真正移动 | `clamped()`、`nextPage()`、`previousPage()`、`moved()` |
| `PanelSelection` | 重建后恢复选中行 | `resolved(previous, rowCount)` |
| `PanelKeyIntake` | 面板内部键盘输入的分发门控 | `isConsumedBeforeComposition()` |
| `PanelRowBuilder` | 把规范转为分组与扁平行标识 | `build(specs)` |
| `PanelState` | 面板不可变快照，供 UI 渲染 | `groups`、`flatRowIDs`、`filter`、`pageIndex`、`totalCount`、`cardBudget` |
| `PresentationPorts` | 引擎到 UI 的协议接口 | `PanelPresenting`、`EnginePresenters` |

**章节来源**
- [PanelSession.swift:1-120](file://Kaname/Core/Engine/PanelSession.swift#L1-L120)
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)
- [PendingModifiers.swift:1-41](file://Kaname/Core/Pure/PendingModifiers.swift#L1-L41)
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [PanelFilterPlan.swift:1-75](file://Kaname/Core/Pure/PanelFilterPlan.swift#L1-L75)
- [PanelOrdering.swift:1-184](file://Kaname/Core/Pure/PanelOrdering.swift#L1-L184)
- [PanelSortOrder.swift:1-49](file://Kaname/Core/Pure/PanelSortOrder.swift#L1-L49)
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)
- [PanelSelection.swift:1-32](file://Kaname/Core/Pure/PanelSelection.swift#L1-L32)
- [PanelKeyIntake.swift:1-59](file://Kaname/Core/Pure/PanelKeyIntake.swift#L1-L59)
- [PanelRowBuilder.swift:1-71](file://Kaname/Core/Pure/PanelRowBuilder.swift#L1-L71)
- [PanelState.swift:1-195](file://Kaname/Core/Pure/PanelState.swift#L1-L195)
- [PresentationPorts.swift:1-98](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L98)

## 架构概览
`PanelSession` 是主线程上的面板会话：它不负责打开或关闭面板，而是从“面板已可见”开始，维护行数据、分组、页码、选中行和交互结果。每次状态变化时调用 `rebuildPanel()`，最终通过 `presenters.panel.presentPanel(state:settings:)` 把快照交给 UI 面板控制器。

```mermaid
sequenceDiagram
    participant Controller as "UI 面板控制器"
    participant Session as "PanelSession"
    participant Order as "PanelOrdering"
    participant Filter as "PanelFilter / PanelFilterPlan"
    participant Builder as "PanelRowBuilder"
    participant Presenter as "PanelPresenting"
    participant Runner as "RowRunner"

    Controller->>Session: 状态变化触发 rebuildPanel()
    Session->>Session: allPanelEntries()
    Session->>Filter: filteredEntries(allEntries)
    Session->>Order: orderedHits()
    Session->>Session: panelPage(sequence, pageSize)
    Session->>Session: rowSpecs(page entries)
    Session->>Builder: build(specs)
    Session->>Presenter: presentPanel(state, settings)
    Note over Session,Runner: 用户激活行时走 run / activateCatalogItem
```

**图示来源**
- [PanelSession.swift:201-260](file://Kaname/Core/Engine/PanelSession.swift#L201-L260)
- [PanelSession.swift:501-620](file://Kaname/Core/Engine/PanelSession.swift#L501-L620)
- [PanelRowBuilder.swift:1-71](file://Kaname/Core/Pure/PanelRowBuilder.swift#L1-L71)
- [PresentationPorts.swift:18-38](file://Kaname/Core/Ports/PresentationPorts.swift#L18-L38)

**章节来源**
- [PanelSession.swift:201-260](file://Kaname/Core/Engine/PanelSession.swift#L201-L260)
- [PresentationPorts.swift:18-38](file://Kaname/Core/Ports/PresentationPorts.swift#L18-L38)

## 详细组件分析

### 面板生命周期与行构建
`PanelSession` 的生命周期分为三层：
1. **构造阶段**：注入 `EngineState`、`UsageStore`、`Localization`、`EnginePresenters`、`RowRunner` 以及屏幕可见区域、前台应用名、关闭回调等闭包。
2. **重建阶段**：`rebuildPanel()` 依次生成全部条目、过滤、可视序列、分页、行规范、分组与预算，最后写入 `state.panel` 并调用 `presentPanel`。
3. **交互阶段**：处理翻页、选择、点击、复制、运行、下钻、返回上级、撤销修饰键钉住等。

`rebuildPanel()` 的核心步骤：
- 生成 `allPanelEntries()`：应用命中、系统热键、配置工具块。
- 过滤：`filteredEntries()` 只在有过滤令牌时计算匹配集合。
- 可视序列：`visibleEntries()` 根据折叠工具与过滤状态决定是否展开工具卡片。
- 分页：`panelPage()` 用 `panelPageSize` 切出当前页。
- 行规范：`rowSpecs()` 把 `PrefixHit` 转为 `PanelRowBuilder.Spec`。
- 构建与提交：`PanelRowBuilder.build()` 得到分组与扁平行 ID，再更新 `PanelState`。

```mermaid
flowchart TD
    Start(["rebuildPanel"]) --> All["allPanelEntries"]
    All --> Filtered["filteredEntries"]
    Filtered --> Visible["visibleEntries"]
    Visible --> Page["panelPage"]
    Page --> Specs["rowSpecs"]
    Specs --> Build["PanelRowBuilder.build"]
    Build --> Update["applyPanelUpdate"]
    Update --> Present["presentPanel"]
```

**图示来源**
- [PanelSession.swift:201-260](file://Kaname/Core/Engine/PanelSession.swift#L201-L260)
- [PanelSession.swift:260-360](file://Kaname/Core/Engine/PanelSession.swift#L260-L360)

**章节来源**
- [PanelSession.swift:201-260](file://Kaname/Core/Engine/PanelSession.swift#L201-L260)
- [PanelRowBuilder.swift:1-71](file://Kaname/Core/Pure/PanelRowBuilder.swift#L1-L71)

### 修饰键跟踪：ModifierTapTracker 与 PendingModifiers
二者共同支撑两种修饰键输入方式：
- **按住模式**：像 which-key，按住修饰键时列表即时收窄，松开恢复。
- **轻敲模式**：像 Emacs，按下并快速松开修饰键会“钉住”，下一次按键可在已有钉住修饰键基础上继续组成复合快捷键。

`ModifierTapTracker` 负责判断一次修饰键事件是“按住”还是“轻敲”：
- 如果修饰键按下期间有其他键按下，则视为快捷键的一部分，不再作为轻敲。
- 如果修饰键在时间窗口内释放且未被其他键消费，则返回要“钉住”的修饰键集合。
- 该结构无副作用，只输出 `ModifierSet?`。

`PendingModifiers` 负责合并两类修饰键：
- `held`：物理按住的修饰键，随 `flagsChanged` 更新。
- `latched`：标题栏点击或轻敲产生的持久修饰键。
- `effective`：用于列表收窄和高亮显示；单独 ⇧ 不参与物理按住收窄，但标题栏钉住的 ⇧ 仍参与。

```mermaid
classDiagram
    class ModifierTapTracker {
        +startedAt
        +pressed
        +consumedByKey
        +reset()
        +noteKeyPress()
        +flagsChanged(modifiers, previous, now, window)
    }

    class PendingModifiers {
        +held
        +latched
        +union
        +effective
        +isEmpty
    }

    ModifierTapTracker --> PendingModifiers : "产生 latched 修饰键"
```

**图示来源**
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)
- [PendingModifiers.swift:1-41](file://Kaname/Core/Pure/PendingModifiers.swift#L1-L41)

**章节来源**
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)
- [PendingModifiers.swift:1-41](file://Kaname/Core/Pure/PendingModifiers.swift#L1-L41)

### 过滤：PanelFilter 与 PanelFilterPlan
`PanelFilter` 是一个有序令牌队列，令牌可以是修饰符或字母。队列保留用户输入顺序，以便退格键删除“最近添加的令牌”。

关键行为：
- `modifiers`：所有修饰符令牌的并集。
- `letters`：所有字母令牌。
- `query`：修饰符符号与降字母母按顺序拼接的查询字符串。
- `toggleModifier`：添加或移除修饰符令牌。
- `appendLetter`：追加小写字母。
- `popLastToken`：退格删除最后一个令牌。
- `clear`：清空过滤器。

`PanelFilterPlan` 决定键盘事件如何处理：
- 如果是删除键且过滤器非空，则弹出最后一个令牌。
- 只有“裸字母”才会进入过滤器；携带物理修饰键的字母被视为快捷键笔画，不应被过滤吞掉。
- 过滤结果通过匹配器获取匹配项 ID 集合，从而让面板与全局搜索使用一致的匹配语义。

关于拼音匹配：
- 文档未直接实现拼音解析；`PanelFilter.query` 生成查询字符串，实际匹配由底层语料提供。若底层语料支持拼音，面板过滤即可间接支持。

```mermaid
flowchart TD
    Event["键盘事件"] --> Decision{"PanelFilterPlan.decision"}
    Decision -->|append| Append["PanelFilter.appendLetter"]
    Decision -->|popToken| Pop["PanelFilter.popLastToken"]
    Decision -->|none| Ignore["忽略，交由其他路径"]
    Append --> Query["生成 filter.query"]
    Pop --> Query
    Query --> Match["SearchCorpus.matchingItems"]
    Match --> IDs["返回匹配行 ID 集合"]
```

**图示来源**
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [PanelFilterPlan.swift:1-75](file://Kaname/Core/Pure/PanelFilterPlan.swift#L1-L75)

**章节来源**
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [PanelFilterPlan.swift:1-75](file://Kaname/Core/Pure/PanelFilterPlan.swift#L1-L75)

### 排序：PanelOrdering 与 PanelSortOrder
`PanelOrdering` 是面板的排序核心：
- 默认按快捷键本身排序：笔画数更少优先，同一位置比较修饰符重要性，再比较键值。
- 修饰符重要性顺序为 ⌘、⌥、⌃、⇧，使常用修饰符开头的快捷键靠前。
- `uses(_:allOf:)` 判断一个快捷键是否包含某组修饰符，用于“按住修饰键时强调相关行”。
- `areInIncreasingOrder` 与 `sorted` 用于常规排序。
- `sortedByMenuGroup` 与 `sortedIndicesByMenuGroup` 用于“按菜单栏分组”显示。

`PanelSortOrder` 是配置枚举：
- `byModifier`：快捷键参考卡顺序，默认行为。
- `byMenuGroup`：保持每个顶级菜单连续。

```mermaid
classDiagram
    class PanelOrdering {
        <<enum>>
        +compare(lhs, rhs)
        +uses(chord, modifiers)
        +areInIncreasingOrder(lhs, rhs, emphasizing)
        +sorted(items, emphasizing)
        +sortedByMenuGroup(items, emphasizing)
    }

    class PanelSortOrder {
        <<enum>>
        +byModifier
        +byMenuGroup
        +sorted(values, by, emphasizing)
    }

    PanelSortOrder --> PanelOrdering : "委托排序"
```

**图示来源**
- [PanelOrdering.swift:1-184](file://Kaname/Core/Pure/PanelOrdering.swift#L1-L184)
- [PanelSortOrder.swift:1-49](file://Kaname/Core/Pure/PanelSortOrder.swift#L1-L49)

**章节来源**
- [PanelOrdering.swift:1-184](file://Kaname/Core/Pure/PanelOrdering.swift#L1-L184)
- [PanelSortOrder.swift:1-49](file://Kaname/Core/Pure/PanelSortOrder.swift#L1-L49)

### 分页：panelPageSize 与 PaginationPlan
`PanelSession.panelPageSize` 不是简单读取设置中的最大行数，而是根据：
- 设置中的 `maxItemsPerPage`。
- 面板放置策略：全屏填充、固定大小、覆盖窗口、紧邻窗口。
- 列数与面板高度。
- 分区卡片数量与标题数量。
- `OverlayMetrics.fittedPageSize` 的几何约束。

`PaginationPlan` 提供安全的页码操作：
- `clamped`：确保页码始终有效。
- `nextPage` / `previousPage`：循环翻页。
- `moved`：单页时不认为发生移动，避免无意义刷新。

`PanelSession.nextPage()` 与 `previousPage()` 使用 `PaginationPlan`，并在翻页后重置选中行。

```mermaid
flowchart TD
    Input["上一页/下一页"] --> Plan["PaginationPlan.nextPage / previousPage"]
    Plan --> Moved{"是否真正移动"}
    Moved -->|否| Noop["忽略，不重建"]
    Moved -->|是| Update["更新 pageIndex 并重置 selection"]
    Update --> Rebuild["rebuildPanel"]
```

**图示来源**
- [PanelSession.swift:900-960](file://Kaname/Core/Engine/PanelSession.swift#L900-L960)
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)

**章节来源**
- [PanelSession.swift:900-960](file://Kaname/Core/Engine/PanelSession.swift#L900-L960)
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)

### 窗口尺寸预算与卡片 chrome 缓存
窗口尺寸预算用于决定面板框架在不因修饰键收窄或列表内容分布而变化时，应该为最宽列表预留多少空间。其关键改进在于第三个预算：**卡片数**。

预算计算流程：
1. 使用 `unnarrowedBudget()` 构建 `RowBudgetKey`，包含扫描时间、收藏策略、禁用项、忽略签名、系统绑定数量、配置工具分布、工具区展开状态、窄化状态和页面大小。
2. 遍历全部条目，计算顶层分组数量，并把工具行计入 widest list。
3. 使用 `PanelSections.cardAndHeadingBudget` 统计系统绑定区卡片数、每类配置工具的卡片数以及分组标题数。
4. 使用 `PanelBudget.budget(totalRows:pageSize:headings:)` 得到可容纳的 `rows` 与 `headings`。
5. 把 `(key, rows, headings, cards)` 一起写入 `state.rowBudgetCache`。
6. 通过 `panelCardCountForWidestList(budget.cards)` 换算成一页最多需要的卡片列数，写入 `state.panel.cardBudget`。

此前，预算函数虽然调用了 `PanelSections.cardAndHeadingBudget`，但只取出 `rows` 和 `headings`，丢弃了 `cards`。这导致后续页面出现额外卡片时，卡片的 chrome 与间距只能按当前页计算，面板框架可能移动。当前版本把三组预算同步到引擎状态，并通过 `update` 分支传入 `cardBudget`，让 UI 面板控制器始终能按“本会话中最宽列表所需”的卡片布局呈现。

```mermaid
flowchart TD
    Budget["unnarrowedBudget()"] --> Ledger["PanelSections.cardAndHeadingBudget"]
    Ledger --> Allocation["PanelBudget.budget(rows, headings)"]
    Allocation --> Cache["state.rowBudgetCache = (key, rows, headings, cards)"]
    Cache --> Apply["applyPanelUpdate → state.panel.cardBudget = budget.cards"]
```

**图示来源**
- [PanelSession.swift:142-197](file://Kaname/Core/Engine/PanelSession.swift#L142-L197)
- [PanelSession.swift:489](file://Kaname/Core/Engine/PanelSession.swift#L489)
- [EngineState.swift:147](file://Kaname/Core/Engine/EngineState.swift#L147)

**章节来源**
- [PanelSession.swift:142-197](file://Kaname/Core/Engine/PanelSession.swift#L142-L197)
- [PanelSession.swift:489](file://Kaname/Core/Engine/PanelSession.swift#L489)
- [EngineState.swift:147](file://Kaname/Core/Engine/EngineState.swift#L147)

### 选择：PanelSelection
`PanelSelection.resolved` 的规则：
- 没有可选行：返回 `-1`，表示未选中。
- 只剩一行：返回 `0`，自动选中该行。
- 否则：保留之前的选中索引，前提是该索引仍在当前页范围内。

这个规则解决了“按住修饰键后只剩一行，按回车却无响应”的问题，也防止长列表中自动选中用户未观察到的行。

```mermaid
flowchart TD
    Start(["resolved"]) --> Count{"rowCount > 0?"}
    Count -->|否| None["返回 -1"]
    Count -->|是| One{"rowCount == 1?"}
    One -->|是| First["返回 0"]
    One -->|否| Valid{"previous 在范围内?"}
    Valid -->|否| None
    Valid -->|是| Keep["返回 previous"]
```

**图示来源**
- [PanelSelection.swift:1-32](file://Kaname/Core/Pure/PanelSelection.swift#L1-L32)

**章节来源**
- [PanelSelection.swift:1-32](file://Kaname/Core/Pure/PanelSelection.swift#L1-L32)

### 键盘分发：PanelKeyIntake
`PanelKeyIntake.isConsumedBeforeComposition` 决定哪些键在进入快捷键组合前就被面板消费：
- `/`：打开搜索调色板。
- `Esc`：关闭面板。
- 方向键：导航。
- 翻页键对：根据 `PagingKeyPlan`。
- 运行键与复制键：根据 `RowKeyRouter.action`。

重要设计点：
- 它使用物理修饰键，而不是“钉住”的修饰键，因为钉住修饰键不会出现在键事件中。
- 退格键不在这里处理；它属于“撤销钉住修饰键”的路径，由快捷键引擎决定。

```mermaid
flowchart TD
    Key["键事件"] --> Slash{"是 / ?"}
    Slash -->|是| Consume["面板消费"]
    Slash -->|否| Esc{"是 Esc ?"}
    Esc -->|是| Consume
    Esc -->|否| Nav{"是方向键 ?"}
    Nav -->|是| Consume
    Nav -->|否| Page{"是翻页键 ?"}
    Page -->|是| Consume
    Page -->|否| Action{"是运行/复制键 ?"}
    Action -->|是| Consume
    Action -->|否| Compose["交给快捷键组合"]
```

**图示来源**
- [PanelKeyIntake.swift:1-59](file://Kaname/Core/Pure/PanelKeyIntake.swift#L1-L59)

**章节来源**
- [PanelKeyIntake.swift:1-59](file://Kaname/Core/Pure/PanelKeyIntake.swift#L1-L59)

### 与 RowRunner 和 PresentationPorts 的集成
`PanelSession` 不直接执行系统热键或 Accessibility 菜单动作，而是通过：
- `RowRunner`：解析菜单元素、记录使用统计、执行命令。
- `EnginePresenters`：呈现面板、提示通知、打开设置、权限引导等。

典型执行流程：
1. 用户点击或按运行键。
2. `performPanelRow` 根据行来源、限制策略和是否有快捷键确定行为。
3. 可运行的菜单项进入 `activateCatalogItem`。
4. 如果有下一层级，进入 `enterNextLevel` 进行连击下钻。
5. 如果是最终命令，先标记“正在运行”，异步解析元素，然后调用 `rowRunner.run` 并关闭面板。

```mermaid
sequenceDiagram
    participant User as "用户"
    participant Session as "PanelSession"
    participant Plan as "PanelRowActionPlan"
    participant Runner as "RowRunner"
    participant Presenter as "NoticePresenting"

    User->>Session: 点击或运行键
    Session->>Session: performPanelRow
    Session->>Plan: outcome(request, restriction, source)
    alt 可运行
        Session->>Runner: run(item, rowID, element, origin)
    else 复制
        Session->>Session: copyShortcut / copyMenuPath
    else 受限或不可用
        Session->>Presenter: show notice
    end
```

**图示来源**
- [PanelSession.swift:960-1151](file://Kaname/Core/Engine/PanelSession.swift#L960-L1151)
- [PresentationPorts.swift:40-98](file://Kaname/Core/Ports/PresentationPorts.swift#L40-L98)

**章节来源**
- [PanelSession.swift:960-1151](file://Kaname/Core/Engine/PanelSession.swift#L960-L1151)
- [PresentationPorts.swift:40-98](file://Kaname/Core/Ports/PresentationPorts.swift#L40-L98)

### 行执行委托：激活校验与目标捕获
`activateCatalogItem` 是面板中可执行菜单项的统一入口。它的最新关键改进集中在两个时刻：

1. **标记运行后立即捕获目标**  
   在调用 `state.panel.beginRunning(rowID:)` 并 `rebuildPanel()` 之后，方法立即读取 `state.surfaceSessionToken` 和 `injectionTargetForFrontmost()`。这两个值是“此刻的会话所有权”和“此刻的前台注入目标”。

2. **异步元素解析完成后校验**  
   解析过程在后台进行；前台应用可能在解析过程中切换，甚至新面板也可能选中同一名额的一行。因此 `Task` 中使用 `[weak self]` 避免悬垂引用，并在继续之前检查：
   - `self.state.surfaceSessionToken == session`：本任务仍是当前面板会话。
   - `self.state.panel.runningRowID == rowID`：本任务仍是当前运行行。
   - 只有通过校验才结束运行态、记录使用统计、关闭面板并把原始 `target` 传给 `rowRunner.run`。

这防止了新面板或新调色板继承本次运行的目标与完成回调，也防止旧面板在后台完成时误把完成逻辑应用到当前活跃面板。

```mermaid
sequenceDiagram
    participant Click as "用户激活行"
    participant Session as "PanelSession"
    participant State as "EngineState"
    participant Runner as "RowRunner"

    Click->>Session: activateCatalogItem(item, rowID)
    Session->>State: beginRunning(rowID)
    Session->>Session: rebuildPanel()
    Session->>Session: capture session, target = injectionTargetForFrontmost()
    Session->>Runner: resolveElement(forRowID) async
    Runner-->>Session: element 解析完成
    Session->>Session: 校验 surfaceSessionToken 与 runningRowID
    alt 校验通过
        Session->>State: endRunning(rowID)
        Session->>Session: dismissPanel()
        Session->>Runner: run(item, rowID, element, origin, target)
    else 会话或行已变更
        Session->>Session: 忽略，不结束运行态
    end
```

**图示来源**
- [PanelSession.swift:1048-1100](file://Kaname/Core/Engine/PanelSession.swift#L1048-L1100)

**章节来源**
- [PanelSession.swift:1048-1100](file://Kaname/Core/Engine/PanelSession.swift#L1048-L1100)

### 面板与全局搜索的区别
| 维度 | 面板 | 全局搜索调色板 |
|---|---|---|
| 主要用途 | 当前前台应用菜单树浏览与快捷键参考 | 跨应用文本查询 |
| 输入模型 | 修饰键渐进过滤 + 字母令牌队列 + 连击下钻 | 文本字段搜索 |
| 修饰键行为 | 按住收窄、轻敲钉住、标题栏点击钉住 | 通常不以修饰键作为主导航 |
| 行结构 | 分组、分页、选择、运行/复制/下钻 | 搜索结果列表 |
| 过滤来源 | 应用命中标记、系统热键、配置工具行 | 搜索索引与范围计划 |
| 执行目标 | 菜单命令、系统热键、配置工具信息 | 搜索动作或外部工具 |

两者共享部分底层能力，例如匹配语义，但面板更强调“快捷键参考界面”的结构化浏览，而非自由文本检索。

**章节来源**
- [PanelSession.swift:501-620](file://Kaname/Core/Engine/PanelSession.swift#L501-L620)
- [PanelFilterPlan.swift:1-75](file://Kaname/Core/Pure/PanelFilterPlan.swift#L1-L75)

## 依赖关系分析

```mermaid
graph LR
    PanelSession["PanelSession"] --> PanelFilter["PanelFilter"]
    PanelSession --> PanelFilterPlan["PanelFilterPlan"]
    PanelSession --> PanelOrdering["PanelOrdering"]
    PanelSession --> PanelSortOrder["PanelSortOrder"]
    PanelSession --> PaginationPlan["PaginationPlan"]
    PanelSession --> PanelSelection["PanelSelection"]
    PanelSession --> PanelRowBuilder["PanelRowBuilder"]
    PanelSession --> PanelState["PanelState"]
    PanelSession --> PresentationPorts["EnginePresenters"]
    PanelSession --> RowRunner["RowRunner"]
    ModifierTapTracker --> PendingModifiers
    PanelFilter --> PanelFilterPlan
```

**图示来源**
- [PanelSession.swift:1-120](file://Kaname/Core/Engine/PanelSession.swift#L1-L120)
- [PanelSession.swift:501-620](file://Kaname/Core/Engine/PanelSession.swift#L501-L620)
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)
- [PendingModifiers.swift:1-41](file://Kaname/Core/Pure/PendingModifiers.swift#L1-L41)
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [PanelFilterPlan.swift:1-75](file://Kaname/Core/Pure/PanelFilterPlan.swift#L1-L75)

**章节来源**
- [PanelSession.swift:1-120](file://Kaname/Core/Engine/PanelSession.swift#L1-L120)
- [PanelSession.swift:501-620](file://Kaname/Core/Engine/PanelSession.swift#L501-L620)

## 性能考虑
面板系统实现了多处避免全量重建与昂贵计算的优化：

1. **增量过滤**
   - 仅在 `PanelFilter` 非空时构建搜索语料并匹配。
   - 过滤结果只计算匹配 ID 集合，再由 `entries.filter` 筛选，而不是对每行打分。
   - 过滤语料缓存于 `state.panelFilterCorpus`，键包含扫描时间、配置扫描代数、系统绑定数量、工具行开关、键样式与语言。

2. **排序缓存**
   - `orderedHits()` 使用 `OrderedHitsKey` 缓存按前缀、修饰键、收藏策略、禁用项、面板排序策略和忽略签名计算出的有序命中。
   - 收藏规则变化、设置变化或扫描变化都会导致缓存失效。

3. **窗口尺寸三要素预算缓存**
   - `unnarrowedBudget()` 现在同时缓存 `rows`、`headings` 与 `cards`，并由 `PanelState` 公开 `cardBudget`。
   - 这样无论当前页是否包含额外工具卡片，面板 chrome、间距和框架都不会因“仅本页需要更多列”而跳动。

4. **可达性审计缓存**
   - `triggerAudit()` 缓存快捷键可达性审计结果，键包含路由项、面板过滤、前缀、钉住修饰键、Accessibility 元素信息等。
   - 减少昂贵的可达性重算。

5. **分页渲染**
   - `panelPage()` 只对当前页构建行规范，而不是渲染整个序列。
   - `PaginationPlan.moved` 保证单页时不触发重建，避免闪烁。

6. **避免重复执行与跨面板泄漏**
   - `PanelState.runningRowID` 防止同一行重复运行。
   - `beginRunning` / `endRunning` 保证异步解析完成后才释放运行槽。
   - `surfaceSessionToken` 与 `runningRowID` 校验阻止旧面板完成回调错误地结束新面板的运行态。

7. **UI 解耦**
   - 通过 `EnginePresenters` 传递不可变 `PanelState`，UI 替换整个快照，避免部分状态漂移。

这些优化共同保证：用户输入字母、切换修饰键、翻页或点击时，面板能快速响应，同时避免对完整菜单树进行不必要的全量重建，并避免因卡片预算缺失导致的面板尺寸变化。

**章节来源**
- [PanelSession.swift:142-197](file://Kaname/Core/Engine/PanelSession.swift#L142-L197)
- [PanelSession.swift:420-489](file://Kaname/Core/Engine/PanelSession.swift#L420-L489)
- [PanelSession.swift:900-1100](file://Kaname/Core/Engine/PanelSession.swift#L900-L1100)

## 故障排查指南
常见问题与定位要点：

| 现象 | 可能原因 | 排查位置 |
|---|---|---|
| 按住修饰键后只剩一行，按回车无响应 | 旧版本选择逻辑未自动选中唯一行 | `PanelSelection.resolved` |
| 翻页无效 | 单页列表不认为发生移动，或页码未正确钳制 | `PaginationPlan.moved`、`panelPage` |
| 字母键没有缩小结果 | 字母事件携带物理修饰键，被当作快捷键笔画 | `PanelFilterPlan.decision`、`letter(for:)` |
| 修饰键轻敲后列表没有收窄 | 轻敲时间窗口过长或被其他键消费 | `ModifierTapTracker.flagsChanged` |
| 面板关闭但没有日志 | 运行键在未选中行时被忽略 | `performSelectedPanelRow` |
| 点击行无反应 | 行不可用、受限、不支持源或解析失败 | `performPanelRow`、`activateCatalogItem` |
| 复制失败 | 剪贴板拒绝写入 | `copyToPasteboard` 警告日志 |
| 面板尺寸跳动 | 窗口尺寸未按最宽列表预算计算 | `unnarrowedBudget`、`rowBudget`、`headingBudget` |
| 多页时卡片 chrome 或间距跳动 | 第三项卡片预算被计算但未持久化 | `unnarrowedBudget` 返回列表元组，`applyPanelUpdate` 写入 `cardBudget` |
| 面板关闭但目标错误或完成回调泄漏 | 旧面板完成了新面板的任务 | `activateCatalogItem` 中的 `surfaceSessionToken` 与 `runningRowID` 校验 |
| 同一行重复运行 | 旧实现未在开始运行前拦截 | `state.panel.beginRunning` |
| 行执行没有记录统计或没有关闭面板 | 元素解析发生在新的会话或新的行之后 | `Task` 末尾的二次校验分支 |

**章节来源**
- [PanelSelection.swift:1-32](file://Kaname/Core/Pure/PanelSelection.swift#L1-L32)
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)
- [PanelFilterPlan.swift:1-75](file://Kaname/Core/Pure/PanelFilterPlan.swift#L1-L75)
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)
- [PanelSession.swift:420-489](file://Kaname/Core/Engine/PanelSession.swift#L420-L489)
- [PanelSession.swift:1048-1100](file://Kaname/Core/Engine/PanelSession.swift#L1048-L1100)

## 结论
`PanelSession` 是 Kaname 面板系统的中枢：它把当前前台应用的菜单树、系统热键和配置工具行组织成可浏览、可过滤、可排序、可分页、可选择、可运行的界面。其设计重点在于：
- 将修饰键的“按住”与“轻敲”分离，使面板既能即时收窄，又能组成多步快捷键。
- 用有序令牌队列表达过滤输入，并与全局搜索共享匹配语义。
- 将排序策略与排序算法分离，支持快捷键参考顺序与菜单栏分组顺序。
- 用几何预算和三要素缓存（行、标题、卡片）避免面板尺寸跳动与溢出。
- 用选择恢复规则保证用户在收窄后能直接运行。
- 用缓存、增量过滤和分页渲染避免全量重建。
- 通过 `PresentationPorts` 与 UI 控制器解耦，并通过 `RowRunner` 安全执行命令。
- 在行执行前后捕获并保持原会话所有权与注入目标，避免跨面板完成回调污染。

对于使用者而言，可以这样理解：面板是“当前应用的快捷键参考与操作入口”，搜索调色板是“跨应用文本查找工具”。两者互补，但职责清晰。