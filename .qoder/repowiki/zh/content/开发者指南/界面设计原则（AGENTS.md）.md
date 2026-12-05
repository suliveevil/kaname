# 界面设计原则（AGENTS.md）

<cite>
**本文引用的文件**
- [AGENTS.md](file://AGENTS.md)
- [HeaderLayout.swift](file://Kaname/Core/Pure/HeaderLayout.swift)
- [PanelPageFlow.swift](file://Kaname/Core/Pure/PanelPageFlow.swift)
- [HeaderLayoutTests.swift](file://Tests/KanameCoreTests/HeaderLayoutTests.swift)
- [PanelPageFlowTests.swift](file://Tests/KanameCoreTests/PanelPageFlowTests.swift)
- [OverlayPlacementTests.swift](file://Tests/KanameCoreTests/OverlayPlacementTests.swift)
- [SurfacePanelController.swift](file://Kaname/UI/Surface/SurfacePanelController.swift)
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

这份文档只记录 AGENTS.md 中的两条界面设计原则，以及它们对应的实现位置与测试断言。这两条原则不是装饰性的风格建议，而是有具体数值、计算公式和断言的契约：

1. 搜索查询字段必须能显示 60 个字符。
2. 面板一页使用流动卡片网格，而不是每张分类卡片各占一整行。

之所以把它们写在 AGENTS.md，是因为后续改动很容易静默破坏它们——比如为了省一个像素而缩短查询框，或者把卡片退回全宽带——而这些“小改”不会在 UI 预览里立刻暴露问题。原则旁保留了数字和测试，所以回归会被 `swift test` 拦住。

第二条原则尤其值得注意：`PanelPageFlow` 明确以旧的全宽带行为作为起点，`stackedHeight` 计算的是旧布局下的高度，流式布局的目标是“从它开始往下收敛”，从而让窗口高度不因为改用 Flow 而变大。

## 项目结构

两条原则分别落在两个互不依赖的纯 Swift 类型上，两者都被放进 SwiftPM target `KanameCore`，因此可以脱离 AppKit 单独测试。

```mermaid
graph TB
    AGENTS["AGENTS.md<br/>界面设计原则"]
    A_HEADER["Kaname/Core/Pure/HeaderLayout.swift"]
    A_FLOW["Kaname/Core/Pure/PanelPageFlow.swift"]
    A_HDR_TEST["Tests/KanameCoreTests/HeaderLayoutTests.swift"]
    A_FLOW_TEST["Tests/KanameCoreTests/PanelPageFlowTests.swift"]
    A_PLACE_TEST["Tests/KanameCoreTests/OverlayPlacementTests.swift"]
    A_SURFACE["Kaname/UI/Surface/SurfacePanelController.swift"]
    OVERLAY_PLACEMENT["OverlayPlacement.searchWidth"]

    AGENTS --> A_HEADER
    AGENTS --> A_FLOW
    A_HEADER --> A_HDR_TEST
    A_FLOW --> A_FLOW_TEST
    A_PLACE_TEST --> OVERLAY_PLACEMENT
    OVERLAY_PLACEMENT --> A_SURFACE
    A_HEADER -.->|"searchFieldWidth + searchHeaderChrome"| OVERLAY_PLACEMENT
```

**图源**
- [AGENTS.md:12-22](file://AGENTS.md#L12-L22)
- [HeaderLayout.swift:1-88](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L88)
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [HeaderLayoutTests.swift:1-46](file://Tests/KanameCoreTests/HeaderLayoutTests.swift#L1-L46)
- [PanelPageFlowTests.swift:1-134](file://Tests/KanameCoreTests/PanelPageFlowTests.swift#L1-L134)
- [OverlayPlacementTests.swift:80-152](file://Tests/KanameCoreTests/OverlayPlacementTests.swift#L80-L152)
- [SurfacePanelController.swift:82-95](file://Kaname/UI/Surface/SurfacePanelController.swift#L82-L95)

**节来源**
- [AGENTS.md:12-22](file://AGENTS.md#L12-L22)
- [HeaderLayout.swift:1-88](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L88)
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)

## 核心组件

| 原则 | 负责组件 | 关键常量或方法 | 验证位置 |
|---|---|---|---|
| 查询字段至少显示 60 个字符 | `HeaderLayout` | `searchCharacters = 60`、`searchCharacterAdvance = 7`、`searchFieldChrome = 64`、`searchHeaderChrome = 516`、`searchFieldWidth`、`searchMinimumWidth` | `HeaderLayoutTests.testThePrincipleIsSixtyCharacters`、`testTheFieldIsWideEnoughForSixtyCharactersOfText`、`testThePaletteWidthIsTheFieldPlusTheRestOfTheTitleBar`、`testThePaletteLayoutKeepsTheFieldAtItsSixtyCharacters`、`testNarrowScreensKeepTheOldFieldWidths` |
| 一页卡片流进同一套列网格 | `PanelPageFlow` | `Card`、`Placement`、`layout(cards:columns:rowsPerBand:)`、`contentHeight`、`solve`、`fittedHeight`、`stackedHeight` | `PanelPageFlowTests` 中关于并排、换带、行守恒、`fittedHeight` 与 `stackedHeight` 的全部用例 |

第一条原则通过 `HeaderLayout.searchFieldWidth = 60 × 7 + 64 = 484 pt`，再加上 `searchHeaderChrome = 516 pt`，得到面板最小宽度 1000 pt，也就是 `OverlayPlacement.searchWidth`。第二条原则通过 `PanelPageFlow.layout` 与 `PanelPageFlow.fittedHeight` 共同决定卡片的位置与面板高度。

**节来源**
- [HeaderLayout.swift:8-29](file://Kaname/Core/Pure/HeaderLayout.swift#L8-L29)
- [HeaderLayoutTests.swift:10-45](file://Tests/KanameCoreTests/HeaderLayoutTests.swift#L10-L45)
- [PanelPageFlow.swift:20-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L20-L189)
- [PanelPageFlowTests.swift:16-134](file://Tests/KanameCoreTests/PanelPageFlowTests.swift#L16-L134)

## 架构总览

这条页面展示的是界面契约如何从 AGENTS.md 落到 `Kaname/Core/Pure` 中的纯函数，再由测试约束。

```mermaid
flowchart TD
    RULE["AGENTS.md 界面设计原则"]
    SEARCH["HeaderLayout<br/>searchCharacters = 60"]
    WIDTH["searchFieldWidth<br/>= 60 × 7 + 64"]
    CHROME["searchHeaderChrome = 516"]
    PANEL_WIDTH["OverlayPlacement.searchWidth = 1000 pt"]
    SURFACE["SurfacePanelController<br/>panel 初始宽度"]
    FLOW["PanelPageFlow<br/>layout / fittedHeight"]
    GRID["同一张列网格<br/>每卡按其行数占列数"]
    TESTS["HeaderLayoutTests<br/>PanelPageFlowTests<br/>OverlayPlacementTests"]

    RULE --> SEARCH
    RULE --> FLOW
    SEARCH --> WIDTH
    WIDTH --> PANEL_WIDTH
    PANEL_WIDTH --> SURFACE
    FLOW --> GRID
    SEARCH --> TESTS
    PANEL_WIDTH --> TESTS
    FLOW --> TESTS
    GRID --> TESTS
```

**图源**
- [AGENTS.md:15-22](file://AGENTS.md#L15-L22)
- [HeaderLayout.swift:13-29](file://Kaname/Core/Pure/HeaderLayout.swift#L13-L29)
- [PanelPageFlow.swift:20-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L20-L189)
- [OverlayPlacementTests.swift:88-150](file://Tests/KanameCoreTests/OverlayPlacementTests.swift#L88-L150)
- [SurfacePanelController.swift:82-86](file://Kaname/UI/Surface/SurfacePanelController.swift#L82-L86)

## 详细组件分析

### 搜索查询字段必须显示 60 个字符

#### 原因与约束条件

查询不是逐个键位拼写，而是按短语读取。用户输入如 “screenshot full screen” 或 “move to end of document” 时，如果输入框只展示前半句，后半句就只能盲打。这个交互成本由字段宽度承担，而不是由用户猜测。

规则的实际含义是：

- `HeaderLayout.searchCharacters == 60`。
- 字段内可用文本宽度为 `searchFieldWidth - searchFieldChrome`，应等于 60 个字符步进。
- 面板在 `OverlayPlacement.searchWidth` 时，标题栏走最宽布局 `.full`，查询字段理想宽度与最小宽度都等于 `searchFieldWidth`。
- 当屏幕宽度无法容纳 1000 pt 的面板时，面板会被钳到可见区域；此时原则不再成立，但代码会保留原来更小的字段宽度，而不是继续压缩查询区导致动作按钮被挤出。

这种“例外优先说明”的做法很关键：原则表达的是期望形状，窄屏是已知且已经命名的降级路径，而不是未处理的边界。

#### 算术链

```mermaid
flowchart LR
    CHAR["60"] --> ADV["× 7 pt<br/>字符步进"]
    ADV --> TEXT["文字区宽度"]
    CHROME["+ 64 pt<br/>内边距与图标"] --> FIELD["searchFieldWidth"]
    FIELD --> MIN["+ 516 pt<br/>searchHeaderChrome"]
    MIN --> PANEL["OverlayPlacement.searchWidth"]
```

**图源**
- [HeaderLayout.swift:13-29](file://Kaname/Core/Pure/HeaderLayout.swift#L13-L29)

#### 视图层如何使用该宽度

面板控制器创建底层窗口时使用 `OverlayPlacement.searchWidth` 作为宽度。也就是说，60 个字符这条规则最终会体现在 `NSRect` 尺寸上；如果未来有人改为固定数值，第一个会失败的测试就是宽度测试。

**节来源**
- [AGENTS.md:15-18](file://AGENTS.md#L15-L18)
- [HeaderLayout.swift:13-29](file://Kaname/Core/Pure/HeaderLayout.swift#L13-L29)
- [HeaderLayout.swift:47-73](file://Kaname/Core/Pure/HeaderLayout.swift#L47-L73)
- [HeaderLayoutTests.swift:10-45](file://Tests/KanameCoreTests/HeaderLayoutTests.swift#L10-L45)
- [OverlayPlacementTests.swift:88-150](file://Tests/KanameCoreTests/OverlayPlacementTests.swift#L88-L150)
- [SurfacePanelController.swift:82-86](file://Kaname/UI/Surface/SurfacePanelController.swift#L82-L86)

### 面板使用流动卡片网格而非每个分类独占整行

#### 旧行为的代价

旧实现让每张分类卡片占据一整行整高。典型例子是一页系统快捷键共 15 行、面板三列：卡片边框横跨全部三列，行却被挤进第一列，后面留出两列空玻璃。下一张卡片只能从那条空白下面开始放置。这既浪费了横向空间，也让面板高度更接近所有卡片依次堆叠的结果。

#### 当前算法的职责

`PanelPageFlow` 用枚举加几个结构化数据描述布局，不做 View：

- `Card` 记录一张卡的行数与是否有标题。
- `Placement` 记录卡片所在的带号、起始列、占用列数，以及每一列的行数分布。
- `layout` 从左向右排卡；卡片所需列数由其行数和每列容量向上取整得到。
- 如果当前剩余空间放不下整张卡，就换到下一条带；卡片不会被缩到更少列，因为那样会把行推到带底部之外。
- `contentHeight` 按最高卡片计算每条带的高度，再累加列表上下内边距与带间间距。
- `solve` 尝试不同 `rowsPerBand`，选能放入可用高度的最大高度。
- `fittedHeight` 是用于窗口的“精确高度”，对同一个高度重新求解，直到内容高度稳定，保证页面既不滚动也不留下底部分玻璃。
- `stackedHeight` 回退到“每张卡片各占一行”的形状。

```mermaid
flowchart TD
    START(["布局入口"])
    CAP["capacity = rowsPerBand"]
    NEEDED["needed = ceil(rows ÷ capacity)<br/>至少 1 列"]
    SPAN["span = min(needed, columns)"]
    FIT{"cursor + span ≤ columns?"}
    NEXTBAND["换带<br/>cursor = 0"]
    COUNTS["columnRowCounts<br/>= PanelColumnFill.counts"]
    PLACE["加入 Placement"]
    CURSOR["cursor += span"]
    END(["返回 Layout"])

    START --> CAP --> NEEDED --> SPAN --> FIT
    FIT -->|否| NEXTBAND --> COUNTS
    FIT -->|是| COUNTS
    COUNTS --> PLACE --> CURSOR --> END
    CURSOR --> FIT
```

**图源**
- [PanelPageFlow.swift:58-110](file://Kaname/Core/Pure/PanelPageFlow.swift#L58-L110)

#### 高度收敛策略

`fittedHeight` 不从最小的 `rowsPerBand` 开始递增，而是以旧式堆叠高度作为上界，反复求解并取最小值，直到两次结果差距小于 0.5 pt。这样面板不会因为改用 Flow 而变高；对于原本就会并排的卡片，它会收敛到更矮的并列高度。

这也解释了为什么需要 `stackedHeight`：没有它，就没有明确的“旧形状”。这条差值保证了“窗口不会为多余玻璃预留额外高度”。

```mermaid
stateDiagram-v2
    [*] --> 初始高度
    初始高度 --> 求解 : "rowsPerBand = 1"
    求解 --> 求解 : "增大 rowsPerBand"
    求解 --> 确定 : "内容高度稳定"
    求解 --> 确定 : "超过可用高度且无更好候选"
    确定 --> [*]
```

**图源**
- [PanelPageFlow.swift:112-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L112-L189)

#### 测试覆盖的关键点

- 两张卡在一带内并排：一张占两列，另一张占一列，起始列分别是 0 和 2。
- 放不下的卡进入下一条带，而不是缩小列数。
- 每张卡列方向行数相加等于原始行数，零行折叠卡仍占一列。
- 一带高度是最高的卡片加上其 chrome 与行高。
- `solve` 选出能放入高度的最大 `rowsPerBand`。
- `fittedHeight` 不超过 `stackedHeight`，并对同一高度自反求解后相等。
- 只有真正能并排时才并排；两列面板中，占满两列的大卡后面的卡会换带。

**节来源**
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [PanelPageFlowTests.swift:12-134](file://Tests/KanameCoreTests/PanelPageFlowTests.swift#L12-L134)

### 这条原则为何要写进 AGENTS.md

`PanelPageFlow` 的代码注释清楚记录了旧行为与 Flow 的区别，这是技术证据；但人类维护者可能只看 `PanelPageFlow.swift` 而忽略旧形状带来的回归风险。例如：

- 有人为了节省一行高度，把“卡片不缩小列数”的判断删掉，看起来排版还是满的，但某类卡片会在低处出现溢出。
- 有人为了迎合某个特殊场景，把 `fittedHeight` 改成直接返回固定值或简单求和，Flow 就不再自修复，底部分玻璃会出现。
- 有人把卡片槽数由 `max(1, needed)` 改为其他取值，使某些空行集合变得不稳定。

这些修改大多不改变最外层 API，也不会立刻报构建错误，却会改变真实画面。写入 AGENTS.md 的作用是给出一句可直接执行的判断标准：

- 一页是否仍然共享同一套列网格；
- 是否仍有“放不下就换带”的安全网；
- 窗口高度是否由实际使用的 `PanelPageFlow` 布局算出；
- 面板是否不再比旧式全宽带更高。

配合 `PanelPageFlowTests` 和 `OverlayPlacementTests`，这条原则就变成了可执行的验收条件，而不只是文档语言。

## 依赖关系分析

```mermaid
graph LR
    HDR["HeaderLayout"]
    WIDTH["OverlayPlacement.searchWidth"]
    SURF["SurfacePanelController"]
    FLOW["PanelPageFlow"]
    COL["PanelColumnFill"]
    METRIC["OverlayMetrics"]

    HDR --> WIDTH
    WIDTH --> SURF
    FLOW --> COL
    FLOW --> METRIC
```

**图源**
- [HeaderLayout.swift:13-29](file://Kaname/Core/Pure/HeaderLayout.swift#L13-L29)
- [PanelPageFlow.swift:20-110](file://Kaname/Core/Pure/PanelPageFlow.swift#L20-L110)
- [OverlayPlacementTests.swift:88-150](file://Tests/KanameCoreTests/OverlayPlacementTests.swift#L88-L150)
- [SurfacePanelController.swift:82-86](file://Kaname/UI/Surface/SurfacePanelController.swift#L82-L86)

`HeaderLayout` 本身不需要任何 AppKit 类型，但它的输出参与 `OverlayPlacement.searchWidth` 的计算；测试直接把 `HeaderLayout.searchFieldWidth + HeaderLayout.searchHeaderChrome` 与 `OverlayPlacement.searchWidth` 做相等断言，从而把纯逻辑和呈现配置绑定起来。

`PanelPageFlow` 依赖 `OverlayMetrics` 与 `PanelColumnFill`，但这些都属于同层的纯几何模型，不是视图文档对象。`fittedHeight` 的循环上限是 8 次迭代，失败分支会回退到最少容量的布局，因此不会因为输入异常无限等待。

## 性能考虑

这两条原则的开销主要来自固定大小的纯算术，不建立视图层级：

- `HeaderLayout` 中的字段宽度、字段最小值、布局档位和布尔显隐属性都是常数时间计算。
- `PanelPageFlow.layout` 对每张卡片执行一次 O(1) 算术，整体时间复杂度近似 O(n)。
- `contentHeight` 遍历 `placements`，每次取同带的最大高度，复杂度约 O(k)，其中 k 为卡片数量。
- `solve` 最多尝试 `totalRows` 种 `rowsPerBand`，并在失败条件下保留最近的最小候选；内部调用 `layout` 与 `contentHeight`，因此是 O(totalRows × n)。
- `fittedHeight` 把 solve 最多执行 8 轮，并始终选择最小结果，因此它是 `solve` 的常数次封装。

需要注意的是，`fittedHeight` 的上界来自 `stackedHeight`，即“每张卡片各占一行”的完整排列。对于卡片很多、列数较多的一页，这个上界会比实际的并列高度大不少，所以 `solve` 的搜索范围可能比较宽。若将来页面卡片数量明显增长，可以把搜索上限切分为二分区间，而不是线性扫描 `2...totalRows`。

**节来源**
- [HeaderLayout.swift:8-73](file://Kaname/Core/Pure/HeaderLayout.swift#L8-L73)
- [PanelPageFlow.swift:58-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L58-L189)
- [PanelPageFlowTests.swift:104-134](file://Tests/KanameCoreTests/PanelPageFlowTests.swift#L104-L134)

## 故障排查指南

| 现象 | 可能的原因 | 排查步骤 |
|---|---|---|
| 查询框只显示一半短语 | 可能缩短了 `searchCharacters`、`searchFieldWidth`、`searchMinimumWidth` 或 `OverlayPlacement.searchWidth` 其中之一 | 先运行 `HeaderLayoutTests`；确认 `searchCharacters == 60` 且面板宽度断言通过；再检查窄屏分支是否误扩展到了正常宽度 |
| 窄屏上查询框反而比宽屏还宽 | `.tight` 或 `.minimal` 的字段宽度被改成大于 `searchFieldWidth` | 检查 `fieldIdeal`、`fieldMin`，并参考 `testNarrowScreensKeepTheOldFieldWidths` |
| 面板右下角多出空白玻璃 | `fittedHeight` 没有收敛到实际绘制布局 | 运行 `PanelPageFlowTests` 中关于 `fittedHeight` 的用例；确认 `contentHeight(solve(...))` 等于窗口高度 |
| 面板高度比原来更高 | Flow 被替换成全宽带或手动累加高度 | 确认新布局使用的是 `PanelPageFlow.fittedHeight`，并且不大于 `stackedHeight` |
| 某张卡片底部的行被截断 | 卡片被允许缩小列数 | 检查 `layout` 中 `needed` 与 `span` 的逻辑，确保不放得下的卡一定换带 |
| 折叠卡片不再出现标题区 | 折叠卡的 `rowCount` 或 `hasTitle` 不符合预期 | 使用 `testFoldedCardStillTakesOneColumn` 的形状做对照 |
| 双列面板中第二张大卡位置错乱 | 认为“只要列数够就能并排” | 阅读 `testTwoColumnPanelCannotPutBothCardsSideBySide` 的行为，并注意 `freeColumns(in:)` 只在单带内统计 |

排查时优先运行对应类型的测试，再看 `AGENTS.md` 中的断言原文。原则里的数字应当成为下一步修改的检查清单：改了 `HeaderLayout` 就同步检查三条宽度断言，改了 `PanelPageFlow` 就同步检查并列、换带、行守恒、`fittedHeight` 上界与自反性。

**节来源**
- [HeaderLayoutTests.swift:10-45](file://Tests/KanameCoreTests/HeaderLayoutTests.swift#L10-L45)
- [PanelPageFlowTests.swift:16-134](file://Tests/KanameCoreTests/PanelPageFlowTests.swift#L16-L134)

## 结论

这两条界面设计原则的价值在于它们同时拥有三层证据：

1. **契约层**：AGENTS.md 用一句话写明数字和目标，便于审查者和后续 agent 引用。
2. **实现层**：`HeaderLayout` 与 `PanelPageFlow` 保持为纯 Swift 枚举与结构体，阈值集中、可重复计算。
3. **验证层**：`HeaderLayoutTests`、`PanelPageFlowTests` 与 `OverlayPlacementTests` 把数值关系、布局形态和面板尺寸收敛变成不可绕过的事实。

第一条原则保护的是输入可用性，第二条保护的是信息密度和窗口形状的稳定性。二者共同的要求是：任何面向像素的小改都必须经过同一条断言回路。这样，以后“缩短两个字段的几磅”和“把卡片退回全宽带”这类改动，都不会再以静默方式影响用户看到的界面。