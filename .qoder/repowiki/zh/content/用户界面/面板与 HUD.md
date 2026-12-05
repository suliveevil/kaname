# 面板与 HUD

<cite>
**本文引用的文件**   
- [SurfacePanelController.swift](file://Kaname/UI/Surface/SurfacePanelController.swift)
- [HUDPanelController.swift](file://Kaname/UI/HUD/HUDPanelController.swift)
- [PresentationPorts.swift](file://Kaname/Core/Ports/PresentationPorts.swift)
- [PanelSession.swift](file://Kaname/Core/Engine/PanelSession.swift)
- [EngineState.swift](file://Kaname/Core/Engine/EngineState.swift)
- [PanelState.swift](file://Kaname/Core/Pure/PanelState.swift)
- [RowRunner.swift](file://Kaname/Core/Engine/RowRunner.swift)
- [OverlayPlacement.swift](file://Kaname/Core/Pure/OverlayPlacement.swift)
- [PanelPlacement.swift](file://Kaname/Core/Pure/PanelPlacement.swift)
- [HeaderLayout.swift](file://Kaname/Core/Pure/HeaderLayout.swift)
- [SearchPaletteWidth.swift](file://Kaname/Core/Pure/SearchPaletteWidth.swift)
- [OverlayMetrics.swift](file://Kaname/Core/Pure/OverlayMetrics.swift)
- [PanelPageFlow.swift](file://Kaname/Core/Pure/PanelPageFlow.swift)
- [SearchRowMetrics.swift](file://Kaname/UI/Overlay/SearchRowMetrics.swift)
- [OverlayView.swift](file://Kaname/UI/Overlay/OverlayView.swift)
- [Main.swift](file://Kaname/App/Main.swift)
</cite>

## 目录

1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与渲染预算](#性能与渲染预算)
8. [交互流程](#交互流程)
9. [故障排查](#故障排查)
10. [结论](#结论)

## 引言

本项目的悬浮面板和 HUD 提示承担两类用户体验目标：

| 界面 | 用户目标 | 技术目标 |
|---|---|---|
| 悬浮面板 | 快速浏览、过滤并运行快捷键或菜单项，同时保持当前窗口可见。 | 用单一 `NSPanel` 承载 SwiftUI 内容，维护生命周期、层级、Space 定位，并与引擎状态同步。 |
| HUD 提示 | 在快捷键执行后给出短促反馈，如成功标记、失败说明或安全输入提示。 | 使用独立面板显示轻量文字，自动定位、淡入淡出，并在无障碍读屏中朗读结果。 |

对初学者而言，面板是"命令选择器"，HUD 是"执行回执"。对高级开发者而言，它们分别是通过 `PanelPresenting` 和 `NoticePresenting` 协议接入 Core 层的两个 UI 控制器，分别负责窗口装配、定位算法、外部点击处理、Space 切换失效，以及 HUD 的展示时机与关闭策略。

搜索面板宽度由结果内容决定，而不是固定为一个数值：它取结果行宽度的第 90 百分位，并把结果落在 `HeaderLayout.searchMinimumWidth`（对应查询框 20 个字符）与 `HeaderLayout.searchMaximumWidth`（对应 60 个字符）之间；超长标题交给 `MarqueeText` 悬停滚动，不再把面板撑满整屏。这个规则定义在 `SearchPaletteWidth`，文本测量定义在 `SearchRowMetrics`，两者共享同一组常量以保证窗口尺寸与行度量一致。

## 项目结构

与面板和 HUD 直接相关的代码分布在 UI 层、Core 端口层、引擎层和纯数据层：

```mermaid
graph TB
    Main["应用入口<br/>Main.swift"] --> AppDelegate["应用委托<br/>构建控制器"]
    AppDelegate --> Engine["ShortcutEngine<br/>协调逻辑"]
    Engine --> Presenters["EnginePresenters<br/>五个端口"]
    Presenters --> PanelPort["PanelPresenting<br/>面板端口"]
    Presenters --> NoticePort["NoticePresenting<br/>HUD 端口"]
    PanelPort --> Surface["SurfacePanelController<br/>SwiftUI 面板"]
    NoticePort --> HUD["HUDPanelController<br/>提示面板"]
    Engine --> Session["PanelSession<br/>面板会话"]
    Engine --> State["EngineState<br/>可观察状态"]
    State --> PureState["PanelState<br/>不可变快照"]
    Session --> Placement["OverlayPlacement<br/>定位算法"]
    Session --> Filter["PanelFilter<br/>过滤队列"]
    Session --> Pagination["PaginationPlan<br/>分页计划"]
    Session --> Budget["PanelBudget<br/>尺寸预算"]
    PureState --> Metrics["OverlayMetrics<br/>布局算术"]
    PureState --> Flow["PanelPageFlow<br/>卡片流式排布"]
    Surface --> Metrics
    Surface --> Layout["HeaderLayout<br/>查询字段宽度"]
    Surface --> MetricsWidth["SearchRowMetrics<br/>行文本测量"]
    MetricsWidth --> PaletteWidth["SearchPaletteWidth<br/>百分位宽度"]
    Placement --> PaletteWidth
```

**图表来源**
- [Main.swift:1-28](file://Kaname/App/Main.swift#L1-L28)
- [PresentationPorts.swift:1-98](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L98)
- [SurfacePanelController.swift:1-460](file://Kaname/UI/Surface/SurfacePanelController.swift#L1-L460)
- [HUDPanelController.swift:1-165](file://Kaname/UI/HUD/HUDPanelController.swift#L1-L165)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [EngineState.swift:1-200](file://Kaname/Core/Engine/EngineState.swift#L1-L200)
- [SearchRowMetrics.swift:1-47](file://Kaname/UI/Overlay/SearchRowMetrics.swift#L1-L47)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)

**章节来源**
- [Main.swift:1-28](file://Kaname/App/Main.swift#L1-L28)
- [PresentationPorts.swift:1-98](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L98)

## 核心组件

### SurfacePanelController：承载 SwiftUI 面板

`SurfacePanelController` 是一个主线程协程上的窗口控制器，负责：

1. 持有唯一 `SurfacePanel`，同时托管快捷方式面板和搜索调色板。
2. 通过 `PanelPresenting` 协议暴露给 Core 层，使引擎不直接依赖具体 UI 实现。
3. 维护三种模式：隐藏、面板、搜索。
4. 缓存锚定窗口和焦点元素坐标，并在 Space 或屏幕参数变化时失效。
5. 根据 `PanelState`、设置和屏幕可见区域计算面板尺寸与帧。
6. 安装全局鼠标监听，实现外部点击关闭。
7. 将 SwiftUI 根视图 `OverlayView` 挂载到面板内容视图，并通过环境注入引擎、状态、设置和本地化对象。
8. 以 `appliedSearchWidth` 记录调色板上一次生效的宽度，配合 `SearchPaletteWidth.settled(_:current:)` 避免结果列表在第 90 百分位上微小抖动时逐按键移动窗口。

关键职责边界：

| 职责 | 说明 |
|---|---|
| 窗口生命周期 | 打开、关闭、隐藏、模式切换由控制器管理。 |
| 定位算法 | 覆盖、固定、整屏、旁侧四种布局由 `OverlayPlacement` 提供。 |
| 搜索宽度 | 列宽由 `SearchRowMetrics.contentWidth` 测得，经 `SearchPaletteWidth.width(forRowWidths:)` 取百分位，再经 `settled` 去抖后交给 `OverlayPlacement.searchSize`。 |
| 外部点击 | 监听左键和右键按下，若点击落在面板外则调用引擎关闭。 |
| Space 切换 | 监听 `activeSpaceDidChangeNotification` 和屏幕参数变化，清空锚点缓存。 |
| SwiftUI 绑定 | 面板内容通过 `engine.state` 订阅 `PanelState`，避免频繁重建。 |

**章节来源**
- [SurfacePanelController.swift:1-200](file://Kaname/UI/Surface/SurfacePanelController.swift#L1-L200)
- [SurfacePanelController.swift:380-460](file://Kaname/UI/Surface/SurfacePanelController.swift#L380-L460)

### HUDPanelController：反馈提示

`HUDPanelController` 用于显示短暂反馈，包括：

- 快捷键成功执行的"✓"提示。
- 快捷键失败的失败提示。
- 解释性信息，例如安全输入导致面板消失的原因。

它通过 `NoticePresenting` 协议被引擎调用，不需要知道面板、行或窗口控制器的存在。

关键行为：

| 行为 | 说明 |
|---|---|
| 成功提示 | 显示简短标题，约 0.75 秒后消失。 |
| 失败提示 | 至少保留 5 秒，便于阅读错误。 |
| 信息提示 | 约 2.5 秒，不附加成功标记。 |
| 文本宽度 | 限制在 180–520 pt，最多三行换行。 |
| 位置 | 位于鼠标所在屏幕底部上方约 90 pt，水平居中。 |
| 无障碍 | 通过低优先级公告朗读完整结果，避免只读"✓"。 |
| 关闭策略 | 先淡出，再在主线程上调用 `orderOut`。 |

**章节来源**
- [HUDPanelController.swift:1-165](file://Kaname/UI/HUD/HUDPanelController.swift#L1-L165)

### PresentationPorts：UI 解耦接口

端口层定义了 Core 需要的五类窗口能力：

| 端口 | 用途 |
|---|---|
| `PanelPresenting` | 打开/关闭快捷方式面板和搜索调色板。 |
| `NoticePresenting` | 显示 HUD 反馈。 |
| `SettingsPresenting` | 打开设置或冲突页面。
| `PermissionsPresenting` | 打开权限引导。 |
| `PermissionGuidePresenting` | 显示拖拽图标权限引导。 |

`EnginePresenters` 把五个端口组合成一次构造参数传入引擎，从而消除编译期循环依赖。运行时仍允许控制器回调引擎（例如外部点击关闭），但 Core 不再需要知道具体 UI 类型。

**章节来源**
- [PresentationPorts.swift:1-98](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L98)

### EngineState 与 PanelState：状态分层

`EngineState` 是主线程可观察对象，保存引擎驱动的全部状态。其中 `panel` 字段是一个不可变的 `PanelState` 快照；键盘光标索引 `panelSelectionIndex` 单独保存，以避免每次箭头键都替换整个面板快照。

`PanelState` 描述面板当前页、分组、选中行、过滤条件、提示层、工具卡片展开状态等。它是纯数据结构，适合跨线程传递和测试；SwiftUI 通过观察 `EngineState` 来重绘，而不是直接持有可变面板状态。

这种设计的关键好处是：

- 面板内容以快照形式呈现，减少状态漂移。
- 选择移动只影响少量行，而不必重建全部视图。
- 过滤、分页、排序等纯逻辑可以独立于 UI 实现。

**章节来源**
- [EngineState.swift:1-200](file://Kaname/Core/Engine/EngineState.swift#L1-L200)
- [PanelState.swift:1-195](file://Kaname/Core/Pure/PanelState.swift#L1-L195)

## 架构总览

面板和 HUD 的整体协作如下：

```mermaid
sequenceDiagram
    participant User as "用户"
    participant Engine as "ShortcutEngine"
    participant Session as "PanelSession"
    participant Port as "PanelPresenting"
    participant Panel as "SurfacePanelController"
    participant SwiftUI as "OverlayView"
    participant Runner as "RowRunner"
    participant HUD as "HUDPanelController"

    User->>Engine: 触发快捷键或手势
    Engine->>Session: 更新 EngineState / PanelState
    Session->>Port: presentPanel(state, settings)
    Port->>Panel: presentPanel(...)
    Panel->>Panel: 计算屏幕、尺寸、帧
    Panel->>SwiftUI: 渲染 PanelState
    User->>SwiftUI: 点击某一行
    SwiftUI->>Engine: 请求运行该行
    Engine->>Runner: resolveElement + run
    Runner-->>Engine: 执行结果
    Engine->>HUD: show(chord, title, kind)
    HUD->>HUD: 淡入、定位、定时淡出
```

**图表来源**
- [SurfacePanelController.swift:120-200](file://Kaname/UI/Surface/SurfacePanelController.swift#L120-L200)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [RowRunner.swift:1-200](file://Kaname/Core/Engine/RowRunner.swift#L1-L200)
- [HUDPanelController.swift:60-165](file://Kaname/UI/HUD/HUDPanelController.swift#L60-L165)

## 详细组件分析

### SurfacePanelController 的生命周期与窗口层级

#### 窗口初始化与层级

面板使用无边框、非激活面板样式，背景透明，带阴影，且不被任务循环选中。层级设为 `.statusBar`，与 HUD 保持一致，低于系统弹出菜单，但高于普通浮动窗口。集合行为允许加入所有 Space，并作为全屏辅助窗口，避免被系统全屏 Space 完全压制。

#### 模式切换

| 模式 | 是否可获取焦点 | 主要用途 |
|---|---:|---|
| 隐藏 | 否 | 面板未显示。 |
| 面板 | 否 | 快捷方式列表。 |
| 搜索 | 是 | 搜索调色板，临时接管键盘焦点。 |

切换回面板时会移除搜索键盘监听、恢复前一个前台应用；切换到搜索时会启用焦点并安装搜索键盘监听。

#### Space 与屏幕变化

当 Space 改变或屏幕参数变化时，控制器不会立即重新定位面板，而是清空锚点几何缓存。下一次打开面板时再读取前台应用的窗口和焦点元素，避免复用旧 Space 的坐标。

```mermaid
flowchart TD
    Start["Space 或屏幕变化"] --> Invalidate["取消几何任务<br/>清空锚点缓存"]
    Invalidate --> NextOpen["下次打开面板"]
    NextOpen --> ReadAnchor["后台读取前台窗口与焦点元素"]
    ReadAnchor --> AnchorReady{"锚点可用？"}
    AnchorReady -->|是| Layout["按布局计算尺寸和帧"]
    AnchorReady -->|否| Fallback["使用可见屏幕或中心位置"]
    Layout --> Show["orderedFrontRegardless"]
    Fallback --> Show
```

**图表来源**
- [SurfacePanelController.swift:60-120](file://Kaname/UI/Surface/SurfacePanelController.swift#L60-L120)
- [SurfacePanelController.swift:280-340](file://Kaname/UI/Surface/SurfacePanelController.swift#L280-L340)

#### 外部点击关闭

控制器安装全局鼠标事件监听，判断点击是否落在面板矩形之外。如果是，则根据当前模式调用引擎关闭面板或搜索调色板。这个检查每次绘制面板时都会更新，因为面板可能随列表移动。

#### SwiftUI 内容安装

SwiftUI 根视图只在首次加载时安装一次。后续切换面板或搜索模式时，只更换内容和焦点策略，不重建整个 `NSHostingView`。这样能减少不必要的 SwiftUI 重建。

**章节来源**
- [SurfacePanelController.swift:1-120](file://Kaname/UI/Surface/SurfacePanelController.swift#L1-L120)
- [SurfacePanelController.swift:201-340](file://Kaname/UI/Surface/SurfacePanelController.swift#L201-L340)

### HUDPanelController 的显示时机与关闭策略

HUD 不关心面板是否打开、当前过滤条件是什么，也不关心行是否能运行。它只接收一段消息、一个结果类型和一段持续时间。

典型调用路径：

```mermaid
sequenceDiagram
    participant Runner as "RowRunner"
    participant Engine as "ShortcutEngine"
    participant HUD as "HUDPanelController"

    Runner->>Engine: 执行成功或失败
    Engine->>HUD: show(chord, title, kind)
    HUD->>HUD: 组装文案与无障碍公告
    HUD->>HUD: 计算宽度、高度、位置
    HUD->>HUD: alpha 从 0 过渡到 1
    HUD->>HUD: 延迟后淡出
    HUD->>HUD: 完成回调中 orderOut
```

**图表来源**
- [HUDPanelController.swift:60-165](file://Kaname/UI/HUD/HUDPanelController.swift#L60-L165)

关闭策略要点：

1. 新提示会取消上一个隐藏任务，避免多个 HUD 叠加。
2. 成功提示最短，失败提示最长。
3. 动画完成后回到主线程关闭窗口。
4. 无障碍公告在绘制路径上发布，但不受显示时长控制。

**章节来源**
- [HUDPanelController.swift:1-165](file://Kaname/UI/HUD/HUDPanelController.swift#L1-L165)

### 搜索面板宽度：从固定 1000 pt 到结果驱动的自适应宽度

搜索面板宽度不再恒定。过去只要查询字段能容纳 60 个字符就固定为 1000 pt，于是三个字母的标题也只能住进 1000 pt 的窗口里，右侧大片留白把快捷键列推到了最边缘。现在宽度由当前显示的结果决定，取值范围在 `HeaderLayout.searchMinimumWidth`（20 个字符）到 `HeaderLayout.searchMaximumWidth`（60 个字符）之间。

这一决策分为两条相互衔接的算术链：

| 阶段 | 组件 | 责任 |
|---|---|---|
| 文本测量 | `SearchRowMetrics`（AppKit，主线程单例枚举） | 以行内字体逐项测量标题、副标题和禁用标记的宽度，生成纯数字。 |
| 宽度决策 | `SearchPaletteWidth`（无状态的纯枚举） | 从行宽数组中取第 90 百分位，并以 `searchMinimumWidth` / `searchMaximumWidth` 钳制；再用 `settled(_:_:)` 对相邻结果的去抖。 |
| 布局约束 | `HeaderLayout` | 给出 `searchFieldFloor`（110 pt）、`searchFieldMinimumWidth`、`searchFieldWidth` 以及 `searchMinimumWidth`、`searchMaximumWidth`。 |
| 放置与定位 | `OverlayPlacement` | 用 `contentWidth` 算出宽高，再以 `searchMinHeight` 与窗口高度/可见区域决定面板尺寸，最后返回居中的 frame。 |

`SearchPaletteWidth` 的纯算术常量共同描述了「一行想要多宽」：

| 常量 | 值 | 含义 |
|---|---|---|
| `listInset` | 12 | 结果列表左右各 12 pt 的内边距。 |
| `rowInset` | 12 | 单行左右各 12 pt 的内边距。 |
| `titleGap` | 12 | 行内 `HStack` 间隔。 |
| `spacerMinimum` | 8 | 行的伸缩空间，最少不小于该值。 |
| `keyColumn` | 116 | 固定快捷键列：5 个 20 pt 按键 + 4 个 3 pt 间隙，不随内容变化。 |
| `percentile` | 0.9 | 第 90 百分位，让最长的十分之一菜单项交给 `MarqueeText` 滚动而不撑宽整窗。 |
| `settleTolerance` | 12 | 候选宽度相对当前宽度只差不到 12 pt 时视为已稳定，避免逐按键移动窗口。 |

`rowWidth(title:subgroup:restricted:)` 把标题、副标题和受限说明拼成一行所需的宽度：标题与副标题叠放时取较者；受限说明有值时追加 `titleGap + restricted + titleGap`，最终加上两侧 `listInset + rowInset`、行内弹簧与快捷键列。`width(forRowWidths:)` 先把所有行宽排序，用 `(count - 1) × 0.9` 四舍五入后的下标挑出第 90 百分位，再夹进 `minimum` 与 `maximum`；空列表返回最大值——此时通常是正在输入中，下一个词条很可能需要更宽的空间。`settled(_:_:)` 则是最后的防抖：宽度还没跨过 `settleTolerance` 就沿用上一帧，保证一列本身没有变化的搜索结果不会因为百分位在 0.9 分界处上下跳而每敲一字都搬一次窗口。

`SearchRowMetrics.contentWidth(for:titleFor:localization:)` 是 AppKit 侧的唯一测量入口。它对每条 `BindingItem` 取得 `RestrictedActionPolicy.restriction(for:)`，把禁用状态下标题右边的"−"记号也计入标题宽度，用 `TypeScale.caption` 测量副标题和受限原因文本，再统一交给 `SearchPaletteWidth.rowWidth(...)`。由于这里使用的是行自身的字体，得到的宽度与 `SearchResultRow` 实际绘制的内容完全一致；而真正的宽度取舍交给 `SearchPaletteWidth`，从而保证窗口尺寸与行内容永远不会各自推算出一个对方不知道的数字。

`HeaderLayout` 去掉了原有的 `fieldIdeal` / `fieldMin`，改为 `static func searchFieldWidth(forPaletteWidth width: Double) -> Double`，让查询框吃掉标题栏剩下的空间：`(width − searchHeaderChrome)` 向上取到至少 `searchFieldFloor`（110 pt），向下取到 `searchFieldWidth`（60 字符所需宽度）。因此面板可以停留在任意宽度上，查询框始终占满剩余空间——只有 1000 pt 时才拿到完整的 60 字符，比它窄时仍然能看到 20 个字符以上，远比强制钉死 1000 pt 更有弹性。`searchMinimumWidth = searchFieldMinimumWidth + searchHeaderChrome`、`searchMaximumWidth = searchFieldWidth + searchHeaderChrome` 都是同一个表达式的两端，而不是两套独立的审美设定。

`HeaderLayout.init(width:)` 的三个布局档位依然以 600 / 460 pt 为阈值划分 `.full` / `.tight` / `.minimal`，只是 `showsCount`、`showsFavoritesToggle`、`showsModifierFilter`、`showsAppName`、`showsSubtitle` 的开关逻辑不再依赖 `fieldIdeal` 之类的字段宽度，而是直接以布局档位决定。注意最窄的调色板也走 `.full` 标题栏——计数、收藏开关与修饰键筛选都在上面，`fieldFloor` 保证了即使在很窄的屏幕上也能看到可用的查询框。

```mermaid
flowchart TD
    Items["BindingItem 列表"] --> Measure["SearchRowMetrics.measure<br/>逐项 title/subgroup/restricted"]
    Measure --> RowWidths["[Double] 行宽数组"]
    RowWidths --> Percentile["Sort → 第 90 百分位"]
    Percentile --> Clamp["夹入 searchMinimumWidth / searchMaximumWidth"]
    Clamp --> Settled{"与 appliedSearchWidth 差值 < settleTolerance？"}
    Settled -->|是| Keep["沿用上一宽度"]
    Settled -->|否| Apply["提交为新 palette 宽度"]
    Apply --> Field["searchFieldWidth(forPaletteWidth:)<br/>查收起标题栏剩余空间"]
    Field --> Overlay["OverlayPlacement.searchSize / searchFrame"]
```

**图表来源**
- [SearchRowMetrics.swift:1-47](file://Kaname/UI/Overlay/SearchRowMetrics.swift#L1-L47)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)
- [OverlayPlacement.swift:120-132](file://Kaname/Core/Pure/OverlayPlacement.swift#L120-L132)

**章节来源**
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [SearchRowMetrics.swift:1-47](file://Kaname/UI/Overlay/SearchRowMetrics.swift#L1-L47)
- [HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)
- [OverlayPlacement.swift:1-132](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L132)
- [SurfacePanelController.swift:393-414](file://Kaname/UI/Surface/SurfacePanelController.swift#L393-L414)

### 面板尺寸与布局算术

面板的尺寸由一组相互对齐的纯算术常量决定：窗口控制器用同一组常量算窗体大小，SwiftUI 视图也用同一组常量算内容高度，因此两者永远不会产生偏差。这类数值集中在 `OverlayMetrics` 中，而标题栏各控件的显示规则与搜索字段宽度集中在 `HeaderLayout` 中。

#### HeaderLayout：搜索字段宽度与标题栏裁剪

`HeaderLayout` 是一个无状态的枚举，把所有与标题栏宽度有关的阈值声明为纯算术常量，从而可以脱离 AppKit 做断言测试。

| 常量 | 值 | 含义 |
|---|---|---|
| `searchCharacters` | 60 | 查询字段在足够宽的调色板上显示的最大字符数；这是上限，不是下限。 |
| `searchMinimumCharacters` | 20 | 结果最窄时查询框仍能展示的短语级字符数。 |
| `searchCharacterAdvance` | 7 | 查询字段字体的单字符前进宽度，实测 60 字符样本落在 6.2–6.9 pt。 |
| `searchFieldChrome` | 64 | 字段内非文本空间：左右 16 pt 内边距 + 14 pt 放大镜 + 8 pt 间隔 + 26 pt 清除按钮。 |
| `searchFieldWidth` | 484 | `60 × 7 + 64`，查询字段达到 60 字符所需的最小宽度。 |
| `searchFieldMinimumWidth` | 204 | `20 × 7 + 64`，20 字符查询所需宽度。 |
| `searchFieldFloor` | 110 | 查询框的最小宽度，窄于 `searchMinimumWidth` 时也允许打字。 |
| `searchHeaderChrome` | 516 | 除搜索字段外的标题栏其余部分。 |
| `searchMinimumWidth` | 720 | `searchFieldMinimumWidth + searchHeaderChrome`。 |
| `searchMaximumWidth` | 1000 | `searchFieldWidth + searchHeaderChrome`。 |

`searchFieldWidth(forPaletteWidth:)` 是唯一的外部 API：去掉 `searchHeaderChrome` 后用 `searchFieldFloor` 做下限、`searchFieldWidth` 做上限，确保窗口多宽查询框就多宽，不再是一套硬编码的 `fieldIdeal` / `fieldMin` 两套取值。

`HeaderLayout.init(width:)` 的三个布局档位及显隐规则：

| Case | 宽度阈值 | `showsCount` | `showsFavoritesToggle` | `showsModifierFilter` | `showsAppName` | `showsSubtitle` |
|---|---|---:|---:|---:|---:|---:|
| `.full` | ≥ 600 pt | 是 | 是 | 是（约 89 pt） | 是 | 是 |
| `.tight` | ≥ 460 pt | 否 | 是 | 是 | 是 | 是 |
| `.minimal` | < 460 pt | 否 | 否 | 否 | 否 | 否 |

**章节来源**
- [HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)

#### OverlayMetrics：面板尺寸常量

`OverlayMetrics` 是与 AppKit 无关的布局数学，面板控制器用它决定窗口尺寸，SwiftUI 视图用它计算内容高度，二者共享同一份数字。

| 常量 | 值 | 含义 |
|---|---|---|
| `columnWidth` | 248 | 一列的自然宽度。 |
| `rowHeight` | 30 | 一行的高度。 |
| `padding` | 16 | 外层间距，接近设计规范 16–20 pt 区间的下限。 |
| `groupHeaderHeight` | 24 | 分组标题高度。 |
| `cardHorizontalInset` | 6 | 卡片水平内边距。 |
| `cardVerticalInset` | 4 | 卡片垂直内边距。 |
| `cardGap` | 10 | 相邻卡片之间的间隙。 |
| `cardRuleHeight` | 1 | 卡片标题条下方的发丝线，包含在头部的预留高度内。 |
| `maxPanelHeight` | 720 | 面板最大高度。 |
| `minPanelHeight` | 190 | 面板最小高度。 |
| `headerHeight` | 54 | 标题栏高度。 |
| `footerHeight` | 32 | 页脚高度。 |
| `ruleHeight` | 1 | 分割线高度。 |
| `contentTopPadding` | 8 | 列表滚动视图顶部内边距。 |
| `contentBottomPadding` | 10 | 列表滚动视图底部内边距。 |
| `denseColumnStride` | 300 | 覆盖整屏时的列栅格跨度。 |
| `screenVerticalReserve` | 150 | 屏幕为自己保留的空间——菜单栏、Dock 与面板自身的 chrome。 |
| `columnSpacing` | 18 | 相邻网格列之间的间隙，与 `RowLayout.columnSpacing` 保持同步。 |

`chromeHeight` 由 `headerHeight + ruleHeight + footerHeight + contentTopPadding + contentBottomPadding` 累加而来，代表一页中任何位置都不能使用的空间，因此页脚不能压在一行之上。

#### rowsPerColumn / fittedPageSize / columns(forWidth:)

`rowsPerColumn(panelHeight:cardCount:headingCount:)` 按当前面板高度扣除 chrome、组标题、卡片内边距与卡片间间隙后，向下取整得到每列行数；加上一行永不真正消失的保底保障。

`fittedPageSize(maxItemsPerPage:columns:panelHeight:cardCount:headingCount:)` 把用户配置的最大条目数当作上限，把几何容量作为另一个上限，二者取较小值，再与 1 取较大值。

`columns(forWidth:)` 按 `columnWidth + columnSpacing` 的步进计算一屏能放下几列，范围限定在 1 到 4 之间。注意它与 `denseColumnStride` 是两套步进：列数只走 `columns(forWidth:)` 的步长，而覆盖整屏页面走 `denseColumnStride`，避免填屏页比它所占据的窗口还矮。

**章节来源**
- [OverlayMetrics.swift:1-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L1-L164)

#### 卡片流式排布（PanelPageFlow）

新的卡片流式排布让每张卡片按其行数所需的列数自动占地：卡片从左向右依次放置，同一条目中的下一张卡片紧接在前一张之后；如果当前行剩余的横向空间不足以放下下一张卡片，就换到下一行继续放置。两张能并排的卡片会被画在同一行里。

`Card(rowCount:hasTitle:)` 描述卡片持有几行、是否带有标题条。`layout(cards:columns:rowsPerBand:)` 用"游标"推进当前行的已占用列数：需要 `needed = ceil(rows / capacity)` 列，实际占用不超过列数；如果游标超过列数，则换到下一行并从 0 开始；列内行数以 `PanelColumnFill.counts(rows,into:capacity:)` 均匀拆分。

`fittedHeight(cards:columns:)` 是"页面正好填满窗口"的目标高度：先以 `stackedHeight` 作为起始高度，最多 8 次收敛迭代，反复求解当前高度下的最佳布局并取其 `contentHeight`，直到变化小于 0.5 pt 为止。这样得到的不是能装下的最小高度，而是页面会实际渲染出的那一个高度，既不会滚动也不会留下空玻璃带。

预算列表的处理方式也相应调整：面板的 `unnarrowedBudget()` 提供的是总行数、总行数与卡片总数，但没有逐张卡片的分配；于是 `OverlayMetrics.budgetCards(for:)` 先把总行数平均分配到若干假卡片中，多余的一行依次分发到前面的卡片上，并按有标题的组数决定哪些假卡片带标题条。这样做是为了在过滤过程中保持卡片数量不变，从而使过滤期间的面板尺寸稳定——真实页面即使真有两张一大一小的卡片，也一定能放进假卡片构成的同样格子中。

`PanelSession.panelPageSize` 同样采用这套流式度量：它为每一段数据生成 `PanelPageFlow.Card`（app 段、系统热键段、每个有行的配置工具各一张卡片），再用 `fittedHeight` 求出实际需要的内容高度，而不是沿用堆叠形状为每个并列卡片预留一整条空玻璃。

```mermaid
flowchart TD
    Cards["按分组生成的 Card 序列"] --> Columns["确定列数"]
    Columns --> Place["按行能力计算每张卡片所需列数"]
    Place --> Fit{"当前行还剩空间？"}
    Fit -->|是| Continue["继续放置到同一行"]
    Fit -->|否| Band["换到下一行，游标归零"]
    Continue --> Next["处理下一张卡片"]
    Band --> Next
    Next --> Height["按各列最大行数计算内容高度"]
    Height --> Converge["多次求解直至稳定"]
```

**图表来源**
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [OverlayMetrics.swift:120-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L120-L164)
- [PanelSession.swift:80-120](file://Kaname/Core/Engine/PanelSession.swift#L80-L120)

#### 尺寸稳定性与避免频繁重绘

面板的尺寸稳定性主要来自三个机制：

1. **未收窄预算**：面板窗口的尺寸基于"最宽列表"的预算计算，而不是当前过滤后的行数。这样修饰键压住时，面板不会因行数减少而跳动。
2. **帧比较**：只有面板帧发生变化时才调用 `setFrame`，避免每个按键都触发整个窗口重绘。
3. **流式高度**：`size(for:state:settings:width:)` 现在依赖 `PanelPageFlow.fittedHeight(cards:columns:)` 从流的卡片形状计算面板高度，而不是按堆叠形状预留空玻璃。
4. **搜索宽度去抖**：`SearchPaletteWidth.settled(_:current:)` 配合 `appliedSearchWidth`，防止第 90 百分位在小数点上晃动导致面板每帧平移。

`PanelBudget.budget` 负责把总行数、每页行数和标题数转换为窗口应预留的行数和标题数。`PanelSession.panelPageSize` 会根据屏幕可见区域、列数和卡片预算计算每页最大行数。

`OverlayMetrics.size(for:state:settings:width:)` 的具体做法是：先用设置的列数得到面板自然宽度，再按 `columns(forWidth:)` 校准列数；随后把 `PanelState.groups` 映射成 `PanelPageFlow.Card`（标题为空即不带标题条的快捷列表），如果此时没有卡片则用一张 1 行的占位卡片代替；接着分别计算真实页面的 `fittedHeight` 和预算假卡片的 `fittedHeight`，二者取较大值作为内容高度；最后叠加 `headerHeight + ruleHeight + footerHeight + content`，并用 `minPanelHeight` 和 `maxPanelHeight` 钳制，再把宽度与 300 pt 取较大值。

**章节来源**
- [OverlayMetrics.swift:100-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L100-L164)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [SurfacePanelController.swift:120-200](file://Kaname/UI/Surface/SurfacePanelController.swift#L120-L200)
- [SurfacePanelController.swift:393-414](file://Kaname/UI/Surface/SurfacePanelController.swift#L393-L414)

### 面板定位算法

定位算法集中在 `OverlayPlacement`，并由 `SurfacePanelController` 根据设置选择不同布局。

#### 四种面板布局

| 布局 | 行为 | 适用场景 |
|---|---|---|
| 覆盖窗口 | 以前景窗口为锚，确保面板至少覆盖其可视区域，留边距。 | 不希望遮挡太多桌面。 |
| 固定大小 | 使用用户设置的宽度和高度，限制在可见区域内居中。 | 希望面板尺寸稳定。 |
| 整屏 | 占据屏幕可见区域，但避开顶部安全区域。 | 希望最大化行数。 |
| 旁侧 | 放在前景窗口右侧，必要时回退到左侧或上方。 | 保留原窗口可见。 |

#### 定位决策流程

```mermaid
flowchart TD
    Entry["打开面板"] --> PickScreen["选择屏幕：<br/>锚窗口所在屏幕 > 鼠标所在屏幕 > 主屏幕"]
    PickScreen --> ComputeSize["根据布局计算自然尺寸"]
    ComputeSize --> CoverCheck{"是否覆盖窗口？"}
    CoverCheck -->|是| EnsureCover["保证高度至少等于窗口高度"]
    CoverCheck -->|否| KeepSize["保持自然尺寸"]
    EnsureCover --> ComputeFrame["计算最终帧"]
    KeepSize --> ComputeFrame
    ComputeFrame --> Clamp["约束到可见区域"]
    Clamp --> Place["设置面板帧并置顶"]
```

**图表来源**
- [OverlayPlacement.swift:1-130](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L130)
- [SurfacePanelController.swift:340-546](file://Kaname/UI/Surface/SurfacePanelController.swift#L340-L546)

#### 搜索调色板宽度来源

搜索调色板的宽度来自 `SearchRowMetrics.contentWidth`，经由 `SearchPaletteWidth` 的第 90 百分位与 `settled` 去抖后交给 `OverlayPlacement.searchSize`，再由 `searchFrame` 返回以锚窗口为中心、钳制在可见区域内的 frame。`OverlayPlacement` 自身只提供两个边界常量 `searchMinimumWidth` 和 `searchMaximumWidth`（直接转发自 `HeaderLayout`），不再自行持有一张 1000 pt 的固定宽度表。`searchSize` 会把宽度与可视区域宽度取较小值，并把高度限制在 `[searchMinHeight, visible.height]`；没有窗口框时回落至 `searchMinHeight` 高度，全屏窗则直接铺满可见高度。

#### 旁侧布局细节

旁侧布局优先放在前景窗口右侧，垂直方向与窗口顶部对齐。如果超出屏幕右边缘，则尝试左侧；如果仍重叠焦点元素，则尝试窗口上方或屏幕底部附近。最终所有候选都会被约束到可见区域。

**章节来源**
- [OverlayPlacement.swift:1-132](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L132)
- [SurfacePanelController.swift:380-460](file://Kaname/UI/Surface/SurfacePanelController.swift#L380-L460)
- [PanelPlacement.swift:1-22](file://Kaname/Core/Pure/PanelPlacement.swift#L1-L22)

### 面板与 Core 层的解耦

面板控制器不直接引用 `ShortcutEngine` 的业务类型，而是通过 `PanelPresenting` 暴露必要方法。同样，HUD 只通过 `NoticePresenting` 暴露提示能力。

引擎构造时接收 `EnginePresenters`，然后调用端口方法。这样：

- Core 层可以独立编译和测试。
- UI 层可以替换具体窗口实现。
- 端口数量限制在每个窗口一个职责，降低耦合。

**章节来源**
- [PresentationPorts.swift:1-98](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L98)

## 依赖关系分析

```mermaid
classDiagram
    class ShortcutEngine {
        +state : EngineState
        +presenters : EnginePresenters
        +frontmostProcessIdentifier()
        +dismissPanel()
        +hideSearch()
        +updateOutsideMouseSwallow(panelFrame, appWindowFrame)
    }

    class EnginePresenters {
        +panel : PanelPresenting
        +notices : NoticePresenting
        +settings : SettingsPresenting
        +permissions : PermissionsPresenting
        +guide : PermissionGuidePresenting
    }

    class PanelPresenting {
        <<protocol>>
        +presentPanel(state, settings)
        +presentSearch()
        +close()
        +closeSearch()
        +targetVisibleFrame()
        +resizeSearch()
    }

    class NoticePresenting {
        <<protocol>>
        +show(chord, title, kind)
        +showNotice(text, kind)
    }

    class SurfacePanelController {
        -mode : Mode
        -panel : NSPanel
        -anchor : PanelAnchorCache
        -appliedSearchWidth : CGFloat
        +presentPanel(state, settings)
        +presentSearch()
        +close()
        +closeSearch()
        +resizeSearch()
        +targetVisibleFrame()
    }

    class HUDPanelController {
        -panel : NSPanel
        +show(chord, title, kind)
        +showNotice(text, kind)
    }

    class PanelSession {
        +panelPageSize : Int
        +rowBudget : Int
    }

    class EngineState {
        +panel : PanelState
        +panelSelectionIndex : Int
    }

    class PanelState {
        +groups : [PanelGroup]
        +pageIndex : Int
        +pageCount : Int
        +filter : PanelFilter
        +flatRowIDs : [String]
    }

    class OverlayMetrics {
        +columnWidth
        +columnSpacing
        +cardGap
        +maxPanelHeight
        +minPanelHeight
        +headerHeight
        +footerHeight
        +fittedPageSize()
        +size()
    }

    class PanelPageFlow {
        +layout()
        +contentHeight()
        +fittedHeight()
        +stackedHeight()
    }

    class HeaderLayout {
        +searchCharacters
        +searchMinimumCharacters
        +searchCharacterAdvance
        +searchFieldChrome
        +searchFieldWidth
        +searchFieldMinimumWidth
        +searchFieldFloor
        +searchHeaderChrome
        +searchMinimumWidth
        +searchMaximumWidth
        +searchFieldWidth(forPaletteWidth)
    }

    class SearchPaletteWidth {
        +listInset
        +rowInset
        +titleGap
        +spacerMinimum
        +keyColumn
        +percentile
        +settleTolerance
        +minimum
        +maximum
        +rowWidth(title:subgroup:restricted:)
        +width(forRowWidths:)
        +settled(candidate,current:)
    }

    class SearchRowMetrics {
        +contentWidth(for:titleFor:localization:)
    }

    class OverlayPlacement {
        +searchMinimumWidth
        +searchMaximumWidth
        +searchMinHeight
        +searchSize(windowFrame:visible:contentWidth:)
        +searchFrame(windowFrame:visible:size:)
    }

    ShortcutEngine --> EnginePresenters : "持有"
    EnginePresenters --> PanelPresenting : "包含"
    EnginePresenters --> NoticePresenting : "包含"
    SurfacePanelController ..|> PanelPresenting : "实现"
    HUDPanelController ..|> NoticePresenting : "实现"
    PanelSession --> EngineState : "读取"
    PanelSession --> PanelState : "消费快照"
    PanelSession --> OverlayMetrics : "计算 pageSize"
    OverlayMetrics --> PanelPageFlow : "fittedHeight(cards:columns:)"
    SurfacePanelController --> SearchRowMetrics : "测量行宽"
    SearchRowMetrics --> SearchPaletteWidth : "交由其决定宽度"
    OverlayPlacement --> HeaderLayout : "转发 minimum / maximum"
    OverlayPlacement --> SearchPaletteWidth : "clamp 到 field 宽度区间"
    SurfacePanelController --> OverlayPlacement : "placement"
```

**图表来源**
- [PresentationPorts.swift:1-98](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L98)
- [SurfacePanelController.swift:1-460](file://Kaname/UI/Surface/SurfacePanelController.swift#L1-L460)
- [HUDPanelController.swift:1-60](file://Kaname/UI/HUD/HUDPanelController.swift#L1-L60)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [EngineState.swift:1-200](file://Kaname/Core/Engine/EngineState.swift#L1-L200)
- [PanelState.swift:1-195](file://Kaname/Core/Pure/PanelState.swift#L1-L195)
- [OverlayMetrics.swift:1-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L1-L164)
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [SearchRowMetrics.swift:1-47](file://Kaname/UI/Overlay/SearchRowMetrics.swift#L1-L47)
- [OverlayPlacement.swift:1-132](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L132)

**章节来源**
- [PresentationPorts.swift:1-98](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L98)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)

## 性能与渲染预算

### SwiftUI 重绘优化

- `EngineState` 是 `@Observable`，面板视图直接绑定 `state.panel`。
- `PanelState` 是不可变快照，每次重建时整体替换，避免部分字段错位。
- 键盘光标 `panelSelectionIndex` 独立于 `PanelState`，因此箭头键只让受影响行失效。
- 面板内容视图只安装一次，后续切换模式不重建宿主视图。
- 面板帧只有在变化时才设置，减少 AppKit 层窗口重绘。

### 面板尺寸预算

`PanelSession.panelPageSize` 考虑：

- 用户配置的每页最大行数。
- 目标屏幕的可见区域。
- 面板布局：整屏、固定大小、覆盖窗口或旁侧。
- 系统绑定、配置工具卡片和标题占用的空间。
- `OverlayMetrics.fittedPageSize` 计算的最终行数。

`unnarrowedBudget()` 则基于"未收窄列表"计算窗口应预留的行数和标题数，避免修饰键引起面板跳变。由于修饰键只会移除行，窗口尺寸一旦从不收窄预算算出就会保持稳定，列表可以在框架内部滑动。

### 行执行成本

`RowRunner.resolveElement` 会先尝试从已有目录快照取 Accessibility 元素；如果没有，则通过 `CatalogLoader` 异步解析。挂起的程序不会阻塞面板，因为解析发生在目录加载器的元素队列中。

### 搜索宽度测量成本

`SearchRowMetrics.contentWidth` 是每行一次 AppKit 文本测量，不做布局，也不触发 `OverlayView` 完整重绘。测量结果直接交给 `SearchPaletteWidth.width(forRowWidths:)`，宽度决策与去抖都在纯 Swift 中完成；真正移动面板帧只在 `resizeSearch`（引擎端 debounce 之后）才发生，因此不会每敲一次键就搬迁一次窗口。

**章节来源**
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [RowRunner.swift:1-200](file://Kaname/Core/Engine/RowRunner.swift#L1-L200)
- [SurfacePanelController.swift:120-200](file://Kaname/UI/Surface/SurfacePanelController.swift#L120-L200)
- [SearchRowMetrics.swift:1-47](file://Kaname/UI/Overlay/SearchRowMetrics.swift#L1-L47)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)

## 交互流程

### 面板打开流程

```mermaid
sequenceDiagram
    participant Engine as "ShortcutEngine"
    participant Session as "PanelSession"
    participant State as "EngineState"
    participant Presenter as "PanelPresenting"
    participant Controller as "SurfacePanelController"

    Engine->>Session: 启动面板会话
    Session->>State: 设置 panel.isVisible = true
    Session->>Presenter: presentPanel(PanelState, settings)
    Presenter->>Controller: presentPanel(...)
    Controller->>Controller: ensureContent()
    Controller->>Controller: refreshGeometry(pid)
    Controller->>Controller: 计算屏幕、尺寸、帧
    Controller->>Controller: orderFrontRegardless()
    Controller->>Controller: 安装外部点击监听
```

**图表来源**
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [SurfacePanelController.swift:120-200](file://Kaname/UI/Surface/SurfacePanelController.swift#L120-L200)

### 搜索宽度计算流程

```mermaid
sequenceDiagram
    participant Engine as "ShortcutEngine (debounce)"
    participant Controller as "SurfacePanelController.resizeSearch"
    participant Metrics as "SearchRowMetrics"
    participant Palette as "SearchPaletteWidth"
    participant Placement as "OverlayPlacement"
    participant Panel as "SurfacePanel"

    Engine->>Controller: resizeSearch()
    Controller->>Metrics: contentWidth(for:, titleFor:, localization:)
    Metrics->>Metrics: 每项 measure(title/subgroup/restricted)
    Metrics->>Palette: rowWidth(title:subgroup:restricted:)
    Palette->>Palette: width(forRowWidths:) 取第 90 百分位
    Palette->>Palette: settled(candidate, current: appliedSearchWidth)
    Controller->>Placement: searchSize(windowFrame, visible, contentWidth)
    Placement->>Placement: clamp 到 visible.width，height ∈ [searchMinHeight, windowFrame.height]
    Controller->>Panel: setContentSize(size) / setFrame(frame, display: true)
    Controller->>Controller: appliedSearchWidth = size.width
```

**图表来源**
- [SurfacePanelController.swift:393-414](file://Kaname/UI/Surface/SurfacePanelController.swift#L393-L414)
- [SearchRowMetrics.swift:15-47](file://Kaname/UI/Overlay/SearchRowMetrics.swift#L15-L47)
- [SearchPaletteWidth.swift:40-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L40-L80)
- [OverlayPlacement.swift:120-132](file://Kaname/Core/Pure/OverlayPlacement.swift#L120-L132)

### 过滤流程

过滤由 `PanelFilter` 维护一个有序令牌队列。修饰符令牌和字母令牌混合排列，删除操作总是移除最后一个令牌。过滤器查询会把修饰符符号和小写字母拼接成空格分隔的查询串。

```mermaid
flowchart TD
    Input["用户输入修饰符或字母"] --> Tokenize["生成修饰符令牌或字母令牌"]
    Tokenize --> Append["追加到过滤队列尾部"]
    Append --> Rebuild["重建面板快照"]
    Rebuild --> Highlight["高亮当前按住修饰符对应的行"]
    Rebuild --> Page["根据新行数重新分页"]
```

**图表来源**
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [PanelState.swift:1-195](file://Kaname/Core/Pure/PanelState.swift#L1-L195)

### 分页流程

分页由 `PaginationPlan` 处理，保证页码始终有效。翻页时如果只有一页，则视为没有移动，避免无意义的界面闪烁。

```mermaid
flowchart TD
    Key["下一页或上一页"] --> Clamp["将当前页码约束到有效范围"]
    Clamp --> Next["计算目标页码"]
    Next --> Wrap{"是否到达边界？"}
    Wrap -->|是| Loop["循环到首尾另一侧"]
    Wrap -->|否| Move["移动到相邻页"]
    Loop --> Changed{"页码实际变化？"}
    Move --> Changed
    Changed -->|是| Rebuild["重建页面"]
    Changed -->|否| Skip["跳过重建"]
```

**图表来源**
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)

### 运行行流程

行运行由 `RowRunner` 统一处理，区分面板来源和搜索来源。受限或配置文件来源的行会被拒绝，并通过 HUD 说明原因。

```mermaid
flowchart TD
    Click["用户点击或按下运行键"] --> Begin["PanelState.beginRunning(rowID)"]
    Begin --> Claim{"是否已有运行中的行？"}
    Claim -->|是| Ignore["忽略重复点击"]
    Claim -->|否| Resolve["解析 Accessibility 元素"]
    Resolve --> CheckRestricted{"是否受限或不允许？"}
    CheckRestricted -->|是| Refuse["通过 HUD 提示并复制快捷键或路径"]
    CheckRestricted -->|否| Execute["执行快捷键或菜单动作"]
    Execute --> Result{"执行成功？"}
    Result -->|是| Success["HUD 显示成功"]
    Result -->|否| Failure["HUD 显示失败"]
    Success --> End["结束运行状态"]
    Failure --> End
    Refuse --> End
```

**图表来源**
- [PanelState.swift:140-195](file://Kaname/Core/Pure/PanelState.swift#L140-L195)
- [RowRunner.swift:1-200](file://Kaname/Core/Engine/RowRunner.swift#L1-L200)

**章节来源**
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)
- [PanelState.swift:1-195](file://Kaname/Core/Pure/PanelState.swift#L1-L195)
- [RowRunner.swift:1-200](file://Kaname/Core/Engine/RowRunner.swift#L1-L200)

## 故障排查

### 面板无法显示

可能原因：

1. 面板模式不是 `panel`，而是 `hidden` 或 `search`。
2. SwiftUI 内容尚未安装，`contentInstalled` 仍为假。
3. 引擎未调用 `presentPanel`，或 `PanelState.isVisible` 为假。
4. 面板被 `orderOut` 关闭，但没有重新置顶。

排查建议：

- 确认引擎已经更新 `EngineState.panel` 并调用 `presentPanel`。
- 检查 `SurfacePanelController.ensureContent()` 是否已执行。
- 查看调试日志中的"面板已置顶"输出，确认 `isVisible` 和 `isOnActiveSpace`。
- 若搜索调色板打开过，确认没有误调 `closeSearch` 或 `dismissEverything`。

**章节来源**
- [SurfacePanelController.swift:120-200](file://Kaname/UI/Surface/SurfacePanelController.swift#L120-L200)
- [SurfacePanelController.swift:201-340](file://Kaname/UI/Surface/SurfacePanelController.swift#L201-L340)

### 面板被其他窗口遮挡

可能原因：

1. 面板层级低于某些浮动窗口。
2. 面板没有调用 `orderFrontRegardless`。
3. 系统全屏 Space 属于另一个进程，普通浮动窗口可能被系统全屏窗口覆盖。
4. HUD 和面板层级相同，但 HUD 通常更窄，更容易被大型应用窗口遮挡。

排查建议：

- 确认面板层级为 `.statusBar`，且 `collectionBehavior` 包含 `canJoinAllSpaces` 和 `fullScreenAuxiliary`。
- 确认面板最后调用的是 `orderFrontRegardless`，而不是仅设置可见性。
- 检查是否有其他自定义窗口设置了更高层级。
- 使用调试日志中的 `level` 值确认面板层级。

**章节来源**
- [SurfacePanelController.swift:40-100](file://Kaname/UI/Surface/SurfacePanelController.swift#L40-L100)
- [HUDPanelController.swift:1-60](file://Kaname/UI/HUD/HUDPanelController.swift#L1-L60)

### 跨 Space 位置异常

可能原因：

1. Space 切换后仍使用旧的锚窗口坐标。
2. 屏幕参数变化后没有刷新可见区域。
3. 后台几何读取仍在进行，但 UI 已经用了旧帧。
4. 面板打开时前台应用已经变化，`pid` 与锚点不匹配。

排查建议：

- 确认 Space 或屏幕变化时触发了 `invalidateAnchorGeometry`。
- 确认 `geometryTask` 已被取消，且 `isRefreshingGeometry` 已重置。
- 确认下次打开面板时重新读取前台进程的前景窗口和焦点元素。
- 检查 `anchor.apply` 返回失败时是否重试了新的 `pid`。

**章节来源**
- [SurfacePanelController.swift:60-120](file://Kaname/UI/Surface/SurfacePanelController.swift#L60-L120)
- [SurfacePanelController.swift:201-240](file://Kaname/UI/Surface/SurfacePanelController.swift#L201-L240)

### 面板位置不在预期屏幕

可能原因：

1. 锚窗口不在主屏幕。
2. 鼠标所在屏幕与锚窗口屏幕不同。
3. 没有可用屏幕时回退到了主屏幕。
4. 分页计算使用了错误的可见区域，导致多页溢出。

排查建议：

- 确认 `targetScreen()` 选择了锚窗口所在屏幕。
- 确认 `availableVisibleFrame` 来自 `PanelSession`，而不是直接使用 `NSScreen.main`。
- 检查 `OverlayPlacement.containedFrame` 是否把面板约束到了目标屏幕可见区域。
- 核对 `panelPageSize` 使用的屏幕是否与面板最终放置屏幕一致。

**章节来源**
- [SurfacePanelController.swift:340-420](file://Kaname/UI/Surface/SurfacePanelController.swift#L340-L420)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [OverlayPlacement.swift:1-132](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L132)

### HUD 提示消失太快或太长

可能原因：

1. 连续多次触发 HUD，前一个提示被新提示取消。
2. 成功、失败、信息三类提示的持续时间不同。
3. 动画完成回调中没有回到主线程关闭窗口。

排查建议：

- 确认调用方传递的 `NoticeKind` 正确。
- 成功提示默认约 0.75 秒，失败提示约 5 秒，信息提示约 2.5 秒。
- 确认 `DispatchWorkItem` 没有被意外重复创建。
- 检查动画完成回调是否通过 `Task { @MainActor in ... }` 关闭面板。

**章节来源**
- [HUDPanelController.swift:60-165](file://Kaname/UI/HUD/HUDPanelController.swift#L60-L165)

### 面板打开后迅速缩小或跳动

可能原因：

1. 过滤后立即用当前页数计算窗口尺寸，而不是用未收窄预算。
2. 修饰键改变了可见行数，导致每帧重算窗口大小。
3. 覆盖窗口模式下，内容高度小于窗口高度。
4. 面板宽度低于 `searchMinimumWidth`，导致搜索字段被压缩，头部布局从 `.full` 跳到 `.tight` 或 `.minimal`。

排查建议：

- 确认窗口尺寸来自 `unnarrowedBudget` 或 `rowBudget`，而不是当前页行数。
- 确认覆盖布局中 `coveredHeight` 保留了足够的窗口覆盖高度。
- 确认 `panelSize` 和 `panelFrame` 使用同一套屏幕和布局规则。
- 确认 `HeaderLayout.searchMinimumWidth` 与 `searchMaximumWidth` 仍然是 `searchFieldMinimumWidth + searchHeaderChrome` 与 `searchFieldWidth + searchHeaderChrome` 的两个端点，不要再引用已经不存在的 `fieldIdeal` / `fieldMin`。
- 确认 `searchFieldWidth(forPaletteWidth:)` 的实现是 `min(max(width - searchHeaderChrome, searchFieldFloor), searchFieldWidth)`。
- 确认 `OverlayMetrics.size(for:state:settings:width:)` 使用的是 `PanelPageFlow.fittedHeight(cards:columns:)`，而非旧的 `stackedHeight` 预留空玻璃的逻辑。

**章节来源**
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [SurfacePanelController.swift:340-420](file://Kaname/UI/Surface/SurfacePanelController.swift#L340-L420)
- [HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)
- [OverlayMetrics.swift:100-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L100-L164)
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)

### 搜索面板宽度不符合预期

可能原因：

1. 仍然认为搜索面板恒定为 1000 pt，实际上现在由 `SearchPaletteWidth.width(forRowWidths:)` 决定。
2. 结果列表只有一个条目，第 90 百分位恰好就是它自己，因此宽度由这一行决定。
3. 第 90 百分位落在 `searchMaximumWidth`（1000 pt）以内，但非常接近，看起来像"总是 1000 pt"。
4. 宽度变化没反映出来，因为 `SearchPaletteWidth.settled` 在差值小于 `settleTolerance`（12 pt）时拒绝变更。

排查建议：

- 打印 `SearchRowMetrics.contentWidth` 返回的原始宽度，再对比 `SearchPaletteWidth.minimum`（720 pt）和 `maximum`（1000 pt）。
- 确认 `overlay placement.searchMinimumWidth` 和 `searchMaximumWidth` 确实是 `HeaderLayout` 对应值的 `CGFloat` 转发。
- 确认 `SearchRowMetrics` 与 `SearchResultRow` 使用同一组常量（`listInset`、`rowInset`、`titleGap`、`spacerMinimum`、`keyColumn`）：测量用的是这些值，视图也是按这些值布局，否则窗口尺寸会与行内容出现不一致。
- 若列表第 90 百分位在 990 pt 左右，12 pt 的去抖阈值会让窗口停在 1000 pt 或 990 pt 之间，属于预期行为。
- 确认 `applySearchSize(visible:)` 在每次成功后写回 `appliedSearchWidth = size.width`，否则 `settled` 会不断返回新值。

**章节来源**
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [SearchRowMetrics.swift:1-47](file://Kaname/UI/Overlay/SearchRowMetrics.swift#L1-L47)
- [HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)
- [OverlayPlacement.swift:1-132](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L132)
- [SurfacePanelController.swift:393-414](file://Kaname/UI/Surface/SurfacePanelController.swift#L393-L414)

### 卡片流导致的页高不符合预期

可能原因：

1. 仍然以为每张卡片独占一行，忽略了相邻卡片会并排占据同一行。
2. 预算假卡片的行列分布与实际分布差异过大，导致预算高度偏大。
3. `fittedHeight` 的 8 次收敛尚未稳定，早期返回值偏大。

排查建议：

- 使用 `PanelPageFlow.layout(cards:columns:rowsPerBand:)` 的 `freeColumns(in:)` 验证每行的剩余空间。
- 通过 `PanelPageFlow.contentHeight(_:)` 手工核算每行的 tallest card。
- 检查 `OverlayMetrics.budgetCards(for:)` 分发的假卡片是否保持了原有的 `cardBudget` 数量。

**章节来源**
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [OverlayMetrics.swift:120-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L120-L164)

## 结论

SurfacePanelController 和 HUDPanelController 共同构成了 Kaname 的用户界面出口：前者负责复杂的面板生命周期、SwiftUI 渲染、Space 定位和外部交互；后者负责简洁、稳定的执行反馈。两者通过 PresentationPorts 与 Core 层解耦，使引擎可以独立演进，也令 UI 实现可以被替换和测试。

关于面板尺寸与布局，当前版本的关键点有三条：

1. **搜索面板宽度由结果决定。** 固定 1000 pt 的设计在三个字母标题的列表中会产生巨大浪费。现在 `SearchRowMetrics` 逐项测量标题、副标题与受限说明的宽度，`SearchPaletteWidth.width(forRowWidths:)` 从排序后的行宽数组取出第 90 百分位，再夹进 `HeaderLayout.searchMinimumWidth`（720 pt，20 个字符）与 `HeaderLayout.searchMaximumWidth`（1000 pt，60 个字符）之间；`settled(_:current:)` 以 12 pt 为容差避免每按键搬家。`HeaderLayout.searchFieldWidth(forPaletteWidth:)` 让查询框吃掉标题栏剩余空间，不再使用已移除的 `fieldIdeal` / `fieldMin`；超长标题交给 `MarqueeText` 悬停滚动，而不是撑满面板。
2. **`SearchPaletteWidth` 是一组纯算术常量。** `listInset`/`rowInset`/`titleGap`/`spacerMinimum`/`keyColumn`（116）、`percentile`（0.9）、`settleTolerance`（12），以及 `rowWidth`、`width`、`settled` 三件事，构成宽度决策的全部；文本测量则位于 `SearchRowMetrics`，由它把 AppKit 的 `NSString.size(withAttributes:)` 换算成 `SearchPaletteWidth` 能消化的 `Double`。
3. **窗口与行维度用同一组常量对齐。** `SearchPaletteWidth.listInset`、`rowInset`、`titleGap`、`spacerMinimum`、`keyColumn` 既是 `SearchRowMetrics` 测量的依据，也是 `SearchResultRow` 绘制行布局的依据。两者一旦分离，窗口尺寸就会与行内容悄悄分歧——这也是 `W026` 中要求文档必须标注 `SearchRowMetrics` 与 `SearchResultRow` 共用常量的原因。

关于面板尺寸与布局，另外两条保持不变：一是 `OverlayMetrics` 中的一组常量共同决定了面板最大/最小高度、列宽高、卡片间距与 chrome 高度，`rowsPerColumn`、`fittedPageSize` 与 `columns(forWidth:)` 各自负责不同布局阶段的容量计算；二是 `PanelPageFlow` 带来的卡片流式排布——卡片按自身行数索取列数、当前行不够则换行，预算假卡片把总行数均匀拆分进多张卡片，而 `OverlayMetrics.size(for:state:settings:width:)` 通过 `PanelPageFlow.fittedHeight(cards:columns:)` 计算面板高度，不再按堆叠形状预留空玻璃。

测试已经随设计一起迁移到 `Tests/KanameCoreTests/HeaderLayoutTests.swift`（查询框 20–60 字符、`searchFieldWidth(forPaletteWidth:)`、`fieldFloor`、最窄调色板仍走 `.full` 标题栏、`OverlayPlacement.searchMinimumWidth` / `searchMaximumWidth` 由 `HeaderLayout` 推导）和 `Tests/KanameCoreTests/OverlayPlacementTests.swift`（`searchSize` 跟随结果宽度、`searchFrame` 以窗口而非屏幕居中、窄屏幕下宽度不受限）。这保证了"查询框宽度""面板最小/最大宽度""搜索面板宽高"三处取值不会各算各的。

对于初学者，最重要的理解是：面板是选择界面，HUD 是反馈界面；它们都由引擎驱动，但不知道对方的具体实现。对于高级开发者，最重要的是：窗口层级、Space 失效、尺寸预算、过滤队列、分页计划和外部点击关闭，都是各自明确的责任边界，不应混在一起；而宽度、列数、卡片高度这些数字，应该全部集中在 `HeaderLayout`、`SearchPaletteWidth` 与 `OverlayMetrics` 中，供窗口与视图共同引用。`SearchRowMetrics` 承担唯一的 AppKit 测量职责，把结果交给 `SearchPaletteWidth` 做取舍——测量本身不纯，但使用它的决策必须是纯的，这样才能断言，也才能在不需要打开窗口的时候验证面板宽度是否正确。