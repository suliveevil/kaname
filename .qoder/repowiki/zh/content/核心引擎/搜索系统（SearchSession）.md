# 搜索系统（SearchSession）

<cite>
**本文引用的文件**
- [SearchSession.swift](file://Kaname/Core/Engine/SearchSession.swift)
- [CatalogQuery.swift](file://Kaname/Core/Pure/CatalogQuery.swift)
- [SearchScopePlan.swift](file://Kaname/Core/Pure/SearchScopePlan.swift)
- [SearchIndex.swift](file://Kaname/Core/Pure/SearchIndex.swift)
- [SearchKeyRouter.swift](file://Kaname/Core/Pure/SearchKeyRouter.swift)
- [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift)
- [SearchSnapshot.swift](file://Kaname/Core/Pure/SearchSnapshot.swift)
- [MarkdownExporter.swift](file://Kaname/Core/Pure/MarkdownExporter.swift)
- [PanelSession.swift](file://Kaname/Core/Engine/PanelSession.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [EngineState.swift](file://Kaname/Core/Engine/EngineState.swift)
- [SessionOwnership.swift](file://Kaname/Core/Pure/SessionOwnership.swift)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [会话生命周期与激活语义](#会话生命周期与激活语义)
7. [依赖关系分析](#依赖关系分析)
8. [性能考量](#性能考量)
9. [故障排查指南](#故障排查指南)
10. [结论](#结论)
11. [附录：使用示例](#附录使用示例)

## 引言
本文件聚焦 Kaname 的搜索系统：打开搜索面板、解析查询、切换作用域、构建并维护可搜索索引、通过 Combo Lookup 快速定位组合键、渲染搜索结果，以及导出 Markdown。它同时解释 SearchSession 与 PanelSession 的区别：搜索不依赖当前修饰键上下文，而是基于全文匹配与组合查询；搜索会话每次打开都重置状态，避免旧查询污染新结果。

更新重点围绕最新的会话所有权与激活语义：`showSearch` 不再只是显示一个独立窗口，而是调用 `state.beginSurfaceSession()` 撤销上一个 surface 的延迟工作，并通过 `adoptCursorReturn` 接管由面板保留的鼠标原点；`hideSearch` 则通过 `scheduleCursorReturn` 把原点归还给调色板的生命周期。`activateSearchResult` 在隐藏搜索前捕获 `surfaceSessionToken`、目标应用及其 `InjectionTarget`，并在异步触发路径中对会话令牌执行双重校验，最终把 `injectionTarget` 传给 `RowRunner.run`，避免过期的搜索任务按压行或注入输入。

## 项目结构
搜索相关代码分布在 Engine 层与 Pure 层：
- Engine 层负责用户交互、窗口可见性、作用域切换、刷新结果、调用 RowRunner 执行命令，以及与引擎表面会话和 Cursor Return 机制协调。
- Pure 层提供纯值对象：搜索快照、查询表达、作用域计划、键盘路由、组合查找、索引与文档分词。

```mermaid
graph TB
    SS["SearchSession<br/>搜索会话"] --> SSP["SearchScopePlan<br/>作用域计划"]
    SS --> SSI["SearchIndex.SearchCorpus<br/>搜索索引"]
    SS --> SL["SearchSnapshot<br/>搜索快照"]
    SS --> CL["ComboLookup<br/>组合查找"]
    SS --> ME["MarkdownExporter<br/>Markdown 导出"]
    SS --> ES["EngineState / SurfaceSession<br/>会话令牌与 Cursor Return"]
    SKR["SearchKeyRouter<br/>搜索键盘路由"] --> SS
    CE["CatalogCoordinator<br/>目录协调器"] --> SS
    RS["RowRunner<br/>行执行器"] --> SS
```

**图表来源**
- [SearchSession.swift:1-120](file://Kaname/Core/Engine/SearchSession.swift#L1-L120)
- [SearchSession.swift:201-395](file://Kaname/Core/Engine/SearchSession.swift#L201-L395)
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)
- [EngineState.swift:180-220](file://Kaname/Core/Engine/EngineState.swift#L180-L220)
- [SessionOwnership.swift:1-25](file://Kaname/Core/Pure/SessionOwnership.swift#L1-L25)

## 核心组件
- SearchSession：搜索面板的会话控制器，负责打开、关闭、选择作用域、移动选择、激活结果、刷新结果和生成 Markdown。最新实现还管理表面会话令牌和指针原点归还。
- CatalogQuery：描述目录加载的三个开关与语言偏好，是 CatalogLoader 的统一参数。
- SearchScopePlan：把“切换到某个应用”或“回到前台应用”的规则封装为纯值，决定快照中的 scopeAppID、scopeName、loadState 等字段。
- SearchIndex.SearchCorpus：按 catalog 构建一次化的文档集合，支持标题、拼音、英文首字母、菜单分组路径、修饰键、快捷键名等多字段匹配与评分排序。
- SearchKeyRouter：在搜索框内把键盘事件路由到移动选择、关闭、返回面板或透传给文本编辑器。
- ComboLookup：把形如 “cmd shift 4” 的查询解析成 KeyChord，并回答谁拥有该组合键。
- SearchSnapshot：搜索面板的一次性值视图，包含查询、结果、选择、滚动请求、可见性、组合查找答案、作用域信息和加载状态。
- SessionOwnership / EngineState.surfaceSessionToken：用于标识当前面板或搜索会话的所有权，使取消或切换后的异步任务不再操作已废弃的界面。
- PanelSession：面板会话，负责面板的行分页、布局、筛选、排序和触发审计；与搜索不同，它强依赖修饰键上下文和面板行为。

**章节来源**
- [SearchSession.swift:1-120](file://Kaname/Core/Engine/SearchSession.swift#L1-L120)
- [SearchSession.swift:201-395](file://Kaname/Core/Engine/SearchSession.swift#L201-L395)
- [CatalogQuery.swift:1-16](file://Kaname/Core/Pure/CatalogQuery.swift#L1-L16)
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)
- [EngineState.swift:180-220](file://Kaname/Core/Engine/EngineState.swift#L180-L220)
- [SessionOwnership.swift:1-25](file://Kaname/Core/Pure/SessionOwnership.swift#L1-L25)

## 架构总览
SearchSession 是搜索功能的入口和协调者。用户输入通过 SearchKeyRouter 进入，SearchSession 根据查询和当前作用域从 SearchCorpus 中检索结果，并通过 ComboLookup 判断是否为组合键查询。最终结果由 SearchSnapshot 统一暴露给界面，也可通过 MarkdownExporter 导出。整个流程受 EngineState.surfaceSessionToken 保护，确保跨异步边界的激活语义正确。

```mermaid
sequenceDiagram
    participant User as "用户"
    participant Router as "SearchKeyRouter"
    participant Session as "SearchSession"
    participant State as "EngineState"
    participant Corpus as "SearchCorpus"
    participant Combo as "ComboLookup"
    participant Snapshot as "SearchSnapshot"
    participant Runner as "RowRunner"

    User->>Session: 打开搜索面板
    Session->>State: beginSurfaceSession()
    Session->>Session: adoptCursorReturn()
    Session->>Snapshot: beginNewSession()
    Session->>Session: refreshSearch()
    Session->>Corpus: search(query, limit)
    Corpus-->>Session: 排名结果
    Session->>Combo: answer(forQuery)
    Combo-->>Session: 组合键答案
    Session->>Snapshot: results / comboAnswer / loadState
    User->>Session: 确认选择
    Session->>State: capture session token + targetApp + injectionTarget
    Session->>Runner: run(item, origin=search, target=injectionTarget)
```

**图表来源**
- [SearchSession.swift:52-112](file://Kaname/Core/Engine/SearchSession.swift#L52-L112)
- [SearchSession.swift:168-200](file://Kaname/Core/Engine/SearchSession.swift#L168-L200)
- [SearchSession.swift:201-395](file://Kaname/Core/Engine/SearchSession.swift#L201-L395)
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)
- [EngineState.swift:200-220](file://Kaname/Core/Engine/EngineState.swift#L200-L220)

## 详细组件分析

### CatalogQuery：搜索表达式与目录查询
CatalogQuery 不是搜索字符串本身，而是 CatalogLoader.load 的参数模型，表示“哪个语言的目录”“是否包含内置目录”“是否显示 Apple 菜单”“是否强制刷新”。它让多个调用方以相同方式构造“当前应用的命令、来自缓存”的查询，只修改差异字段。

- 字段语义
  - language：本地化语言。
  - includeBuiltIn：是否包含内置目录。
  - showAppleMenu：是否展示 Apple 菜单。
  - force：是否强制重新扫描。

- 设计意义
  - 把目录加载策略抽象为不可变值，便于比较、测试和复用。
  - 与搜索无关，但影响 SearchSession 刷新时看到的菜单项集合。

**章节来源**
- [CatalogQuery.swift:1-16](file://Kaname/Core/Pure/CatalogQuery.swift#L1-L16)

### SearchScopePlan：作用域切换
SearchScopePlan 把“选择作用域”变成纯函数：输入一个 SearchSnapshot、可选 appID、名称和运行状态，输出新的 SearchSnapshot。

- 切换到前台应用：appID 为 nil，清空 scopeAppID，标记 idle。
- 切换到运行中的应用：设置 scopeName，loadState 为 loading，等待 CatalogCoordinator 异步完成。
- 切换到未运行的应用：保持 idle，不会假装扫描成功。
- 扫描完成后的 loadState：只有 permissionDenied 映射为权限拒绝，其他扫描结束状态都是 ready。

```mermaid
flowchart TD
    Start(["选择作用域"]) --> CheckApp{"appID 存在且应用正在运行？"}
    CheckApp -->|否| Idle["设置 loadState=idle<br/>清空 scopeItems"]
    CheckApp -->|是| Loading["设置 scopeName<br/>loadState=loading"]
    Loading --> Async["异步加载 scoped catalog"]
    Async --> Done["更新 scopeItems / loadState / usedBuiltInCatalog"]
    Idle --> End(["返回新快照"])
    Done --> End
```

**图表来源**
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)

**章节来源**
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)

### SearchIndex：可搜索菜单项索引
SearchIndex.SearchCorpus 在每个 catalog 上构建一次，避免每次按键都扫描原始 BindingItem。

- 文档结构
  - item：原始菜单项。
  - titleHaystacks：标题、中文拼音全拼、空格分隔拼音、英文单词首字母。
  - haystacks：快捷键渲染文本、键序列、修饰键词表。
  - groupLevels：菜单分组路径，最近祖先在前。
  - modifiers：修饰键集合。
  - keyTokens：键名的不可变集合。

- 查询处理
  - tokens：小写、把 `+` 替换为空格、空白分割，形成无序 AND 词元。
  - matches：修饰键别名、键名、标题、分组路径、haystacks 多字段命中。
  - contains：精确前缀、子串、子序列模糊匹配。
  - fuzzy：对单个 token 计算分数，包括精确、前缀、子串偏移惩罚、子序列间隔惩罚。
  - score：对所有 token 求和，任一 token 失败则整体不匹配。
  - search：带 top-k 插入排序，默认限制 60 条；空查询返回最多 400 条，用于“展示整个作用域列表”。

- 复杂度
  - 构建：O(n)，n 为菜单项数量。
  - 单次搜索：最坏 O(n log k)，k 为结果上限；早期跳过不命中文档可降低常数。
  - 模糊匹配：每个 haystack 可能进行字符遍历，受限于标题长度和词元数。

```mermaid
flowchart TD
    Enter(["search(query, limit)"]) --> Tokens["tokens(query)"]
    Tokens --> Empty{"tokens 为空？"}
    Empty -->|是| ReturnAll["documents.prefix(limit).map(item)"]
    Empty -->|否| Scan["遍历 documents"]
    Scan --> Score["score(tokens, document)"]
    Score --> Hit{"是否命中？"}
    Hit -->|否| NextDoc["下一个文档"]
    Hit -->|是| Insert["top-k 插入排序"]
    Insert --> Trim["超过 limit 则移除末尾"]
    Trim --> More{"还有文档？"}
    More -->|是| Scan
    More -->|否| ReturnTop["返回 top items"]
    ReturnAll --> Exit(["返回"])
    ReturnTop --> Exit
```

**图表来源**
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)

**章节来源**
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)

### SearchKeyRouter：键盘输入路由
SearchKeyRouter 在搜索框获得焦点时工作，目标是让箭头键控制搜索结果而不是移动光标。

- 返回面板：仅当查询为空且按下 `/` 时返回面板。
- 导航键：
  - 物理方向键或 Emacs 风格控制键：下移、上移。
  - 左右键始终透传，因为单行搜索框没有垂直方向的光标移动。
  - 带修饰的方向键仍作为选择移动，而不是被文本编辑器吞掉。
- Escape：关闭搜索。
- Tab：不在此处截获，留给系统焦点遍历。

```mermaid
flowchart TD
    Input(["键盘事件"]) --> Slash{"空查询且 '/'？"}
    Slash -->|是| Return["returnToPanel"]
    Slash -->|否| Nav{"NavigationKey.direction ?"}
    Nav -->|down| MoveDown["moveSelection(+1)"]
    Nav -->|up| MoveUp["moveSelection(-1)"]
    Nav -->|left/right| PassLeftRight["passThrough"]
    Nav -->|否| Escape{"Escape？"}
    Escape -->|是| Close["close"]
    Escape -->|否| ArrowCheck{"down/up？"}
    ArrowCheck -->|是| MoveArrow["moveSelection"]
    ArrowCheck -->|否| Pass["passThrough"]
```

**图表来源**
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)

**章节来源**
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)

### ComboLookup：组合键快速定位
ComboLookup 解决“谁占用了某个组合键”的问题。它的输入可以是直接 KeyChord，也可以是用户输入的查询字符串。

- ComboQuery.chord：
  - 将 ⌘、⌥、⇧、⌃ 和 `+` 标准化为空格。
  - 识别修饰词：cmd、command、opt、option、alt、shift、ctrl、control。
  - 识别键名：标准键码映射 + 别名 escape、enter、backspace、delete 等。
  - 严格规则：至少一个修饰键，且恰好一个键名；否则视为普通文本搜索。
- ComboLookup.answer：
  - 先按 chord.cacheKey 过滤所有候选项。
  - 按 binding.id 去重，保持输入顺序。
  - 返回 free 或 claimed，claimed 附带所有者列表。

```mermaid
flowchart TD
    Q(["输入查询"]) --> Parse["ComboQuery.chord(from)"]
    Parse --> Valid{"解析为合法组合键？"}
    Valid -->|否| Nil["返回 nil<br/>走普通搜索"]
    Valid -->|是| Match["ComboLookup.owners(of chord)"]
    Match --> Owners{"是否有所有者？"}
    Owners -->|否| Free[".free(chord)"]
    Owners -->|是| Claimed[".claimed(chord, owners)"]
```

**图表来源**
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)

**章节来源**
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)

### SearchSnapshot：搜索结果快照与 Markdown 导出
SearchSnapshot 是搜索面板的唯一值视图。它把查询、结果、选择、滚动请求、可见性、组合键答案、作用域信息、加载状态和内置目录使用情况打包在一起。

- beginNewSession：每次打开搜索面板都清空查询、结果、选择、滚动请求、组合键答案、加载状态、内置目录标志和作用域信息。
- isEmpty：用于区分“空查询展示整个列表”和“无结果”。
- Markdown 导出：
  - 如果查询为空，导出当前作用域的完整 items。
  - 如果有查询，导出搜索结果。
  - 标题使用 scopeName；未指定作用域时使用引擎的应用名。
  - 使用 MarkdownExporter.render，传入 appName、items、keyStyle 和 localization.language。

```mermaid
classDiagram
    class SearchSnapshot {
        +string query
        +BindingItem[] results
        +int selection
        +int scrollRequest
        +bool isVisible
        +ComboLookup.Answer comboAnswer
        +string? scopeAppID
        +string scopeName
        +BindingItem[] scopeItems
        +SearchLoadState loadState
        +bool usedBuiltInCatalog
        +beginNewSession()
        +isEmpty : bool
    }

    class MarkdownExporter {
        +render(appName, items, style, language) string
    }

    SearchSnapshot --> MarkdownExporter : "makeSearchMarkdown 使用"
```

**图表来源**
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)

**章节来源**
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)

### SearchSession：查询解析、作用域切换、结果分组与渲染
SearchSession 连接用户界面、目录数据、索引和组合键查找。

- 打开与关闭
  - showSearch：隐藏面板、选择作用域、调用 `beginSurfaceSession()` 撤销上一个 surface，调用 `adoptCursorReturn()` 接管指针原点，然后 beginNewSession 并刷新。
  - hideSearch：取消 `searchRunTask`，隐藏搜索视图，关闭窗口后调度 `cursorReturn` 归还，避免调色板的后续动作消耗原属于搜索的面板原点。
  - showSearchFromPanel：仅在面板可见且搜索未显示时打开。
  - returnToPanelFromSearch：搜索视图非空时返回面板。
- 选择与激活
  - selectSearchResult：按索引设置选择并触发滚动。
  - moveSearchSelection：边界保护后上下移动选择。
  - activateSearchResult：检查可激活性和策略限制，必要时激活目标应用，再调用 RowRunner.run，origin 为 search。
- 作用域
  - searchItems：未限定作用域时合并 catalog.items、systemBindings 和配置工具行；限定作用域时使用 scopeItems。
  - selectSearchScope：切换 scopeAppID、清空 corpus，异步加载 scoped catalog，完成后重建 corpus 和结果。
- 刷新流程
  - 计算 corpusKey，包含 scopeAppID、catalog 时间戳、scoped catalog 时间戳、item 数量、配置绑定数量、配置扫描时间、配置工具显示开关、keyStyle、language。
  - 首次或 key 变化时构建 SearchCorpus。
  - 计算 comboItems：未限定作用域时补充隐藏的配置文件工具行；限定作用域时补充 externalBindings。
  - 执行搜索：空查询 limit 为 400，非空 limit 为 60；过滤 ignored 和禁用项；可选 favorites 置顶。
  - 设置 loadState 和 usedBuiltInCatalog，选中第一项并增加滚动请求。

```mermaid
sequenceDiagram
    participant UI as "界面"
    participant SS as "SearchSession"
    participant CC as "CatalogCoordinator"
    participant SC as "SearchCorpus"
    participant CL as "ComboLookup"
    participant RR as "RowRunner"

    UI->>SS: showSearch()
    SS->>SS: selectSearchScope(nil)
    SS->>SS: beginNewSession()
    SS->>SS: refreshSearch()
    SS->>SC: search(query, limit)
    SC-->>SS: 排名结果
    SS->>CL: answer(forQuery, comboItems)
    CL-->>SS: comboAnswer
    SS->>SS: filter / favorites / selection
    UI->>SS: confirmSearchSelection()
    SS->>RR: run(item, origin=search)
```

**图表来源**
- [SearchSession.swift:52-112](file://Kaname/Core/Engine/SearchSession.swift#L52-L112)
- [SearchSession.swift:168-395](file://Kaname/Core/Engine/SearchSession.swift#L168-L395)

**章节来源**
- [SearchSession.swift:1-120](file://Kaname/Core/Engine/SearchSession.swift#L1-L120)
- [SearchSession.swift:201-395](file://Kaname/Core/Engine/SearchSession.swift#L201-L395)

### 与 PanelSession 的区别
PanelSession 管理面板的可见页面、列数、卡片预算、标题预算、页码、触发审计缓存和行运行逻辑。它更关注面板的几何适配、分页、分组和修饰键上下文下的行为。SearchSession 则专注于搜索：
- 搜索不依赖修饰键上下文，而是基于全文匹配和组合查询。
- 搜索每次打开都重置状态，面板则维持自身可见性。
- 搜索的结果由 SearchCorpus 排名；面板结果由 PanelSections、PanelFilter、PanelOrdering 等共同决定。
- 搜索可导出 Markdown；面板更侧重即时交互和运行。

**章节来源**
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)

## 会话生命周期与激活语义
这是本次更新的核心：搜索不再是孤立显示的窗口，而是共享面板窗口的另一个 surface，因此必须与 EngineState 的表面会话和 Cursor Return 机制协作。

### 打开搜索：撤销旧会话、接管指针原点
`openSearch` 在打开搜索时执行以下顺序：
1. `dismissPanel()`：隐藏之前的面板。
2. `selectSearchScope(nil)`：恢复默认作用域，保留引擎当时已知的前台作用域信息。
3. `state.beginSurfaceSession()`：撤销上一个 surface 的延迟任务，发出新的 `surfaceSessionToken`。
4. `adoptCursorReturn()`：把面板原本保留的指针原点交给当前搜索。
5. `state.search.beginNewSession()`：清空搜索快照。
6. 刷新并显示搜索视图。

这意味着“调色板打开”会主动接管由面板产生的 delayed panel dismissal 所对应的鼠标原点，而不是让隐藏面板的后续动作消费它。

**章节来源**
- [SearchSession.swift:52-86](file://Kaname/Core/Engine/SearchSession.swift#L52-L86)
- [EngineState.swift:200-220](file://Kaname/Core/Engine/EngineState.swift#L200-L220)

### 关闭搜索：归还指针原点
`hideSearch`：
1. 取消 `state.searchRunTask`。
2. 隐藏搜索。
3. 调用 `presenters.panel.closeSearch()`。
4. 调用 `scheduleCursorReturn()`：把之前 adopt 的原点归还给调色板生命周期。

这保证搜索关闭时的清理不会误用属于调色板的指针原点。

**章节来源**
- [SearchSession.swift:87-100](file://Kaname/Core/Engine/SearchSession.swift#L87-L100)

### 激活结果：捕获令牌、目标应用与 InjectionTarget
`activateSearchResult` 的关键行为：
- 检查可激活性与 `canRunFromSearch`。
- 构造 `session = state.surfaceSessionToken`。
- 确定目标应用：优先使用 scoped 进程，其次是 `searchTargetApplication`，最后是 frontmost。
- 构造 `injectionTarget = InjectionTarget(processID:, bundleIdentifier:)`。
- 隐藏搜索。
- 若目标为非活动应用，先激活，再以 200ms 延迟调用 `triggerSearchItem`。
- 立即调用的异步分支也携带 session、targetApp 和 injectionTarget。

`triggerSearchItem` 现在接受 `(item, targetApp, injectionTarget, session)`，并在三个位置校验：
1. 入口：`Task.isCancelled` 和 `state.surfaceSessionToken == session`。
2. 元素解析之后：再次防止异步元素遍历过期后继续按压行。
3. `rowRunner.run`：把 `injectionTarget` 作为 target 传入，并把 `searchTarget` 设为 `targetApp`。

**章节来源**
- [SearchSession.swift:112-200](file://Kaname/Core/Engine/SearchSession.swift#L112-L200)

### 会话令牌与所有权
`EngineState.beginSurfaceSession()` 调用 `cancelInjection()`、取消 `searchRunTask`，并通过 `surfaceOwnership.begin()` 发布新的令牌。`SessionOwnership` 维护单调递增的 rawValue；旧令牌永远不会等于 current，因此旧任务的二次校验会直接退出。

```mermaid
flowchart TD
    Open["showSearch / openSearch"] --> Begin["beginSurfaceSession()"]
    Begin --> Token["new surfaceSessionToken"]
    Open --> Adopt["adoptCursorReturn()"]
    Activate["activateSearchResult"] --> Capture["capture token + targetApp + injectionTarget"]
    Capture --> Hide["hideSearch()"]
    Hide --> AsyncRun["triggerSearchItem"]
    AsyncRun --> Guard1{"surfaceSessionToken == session ?"}
    Guard1 -->|否| Drop["丢弃过期任务"]
    Guard1 -->|是| Resolve["resolveElement / rowRunner.run"]
    Resolve --> Guard2{"session still valid ?"}
    Guard2 -->|否| Drop
    Guard2 -->|是| Execute["run(item, target=injectionTarget)"]
```

**图表来源**
- [SearchSession.swift:52-200](file://Kaname/Core/Engine/SearchSession.swift#L52-L200)
- [EngineState.swift:200-220](file://Kaname/Core/Engine/EngineState.swift#L200-L220)
- [SessionOwnership.swift:1-25](file://Kaname/Core/Pure/SessionOwnership.swift#L1-L25)

## 依赖关系分析
SearchSession 依赖外部模块，但尽量通过闭包和接口减少耦合。新增的表面会话语义增加了与 EngineState 的耦合，目的是保证异步激活的可.cancel 性和防错性。

```mermaid
graph LR
    SS["SearchSession"] --> ES["EngineState"]
    SS --> US["UsageStore"]
    SS --> LC["Localization"]
    SS --> RR["RowRunner"]
    SS --> CC["CatalogCoordinator"]
    SS --> PR["EnginePresenters"]
    SS --> SI["SearchIndex.SearchCorpus"]
    SS --> SP["SearchScopePlan"]
    SS --> SL["SearchSnapshot"]
    SS --> CL["ComboLookup"]
    SS --> ME["MarkdownExporter"]
    SKR["SearchKeyRouter"] --> SS
```

**图表来源**
- [SearchSession.swift:1-120](file://Kaname/Core/Engine/SearchSession.swift#L1-L120)
- [SearchSession.swift:201-395](file://Kaname/Core/Engine/SearchSession.swift#L201-L395)
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)
- [EngineState.swift:180-220](file://Kaname/Core/Engine/EngineState.swift#L180-L220)

**章节来源**
- [SearchSession.swift:1-395](file://Kaname/Core/Engine/SearchSession.swift#L1-L395)

## 性能考量
- 增量索引
  - SearchCorpus 按 catalog 构建一次，使用 corpusKey 缓存；scopeAppID、catalog 时间戳、配置扫描时间等变化才重建。
  - SearchSnapshot.beginNewSession 清空状态，避免重复计算历史查询。
- 模糊匹配优化
  - contains 先做 hasPrefix 和 range(of) 快速命中，再退化为子序列匹配。
  - fuzzy 对 exact、prefix、substring 和 subsequence 分别赋权重，避免不必要的昂贵比较。
- 结果截断
  - 非空查询 limit 为 60，空查询 limit 为 400，防止一次性排序全部结果。
  - 使用 top-k 插入而非全量排序，降低 O(n log n) 成本。
- 延迟渲染
  - scoped catalog 异步加载，先标记 loading，再更新 scopeItems 和 loadState。
  - scrollRequest 只在需要滚动时递增，避免 hover 导致频繁滚动。
- 组合键查找
  - ComboLookup 使用 cacheKey 和 id 去重，避免重复扫描和重复所有者。
- 异步激活与令牌防护
  - `activateSearchResult` 提前捕获 `surfaceSessionToken`，并对目标应用激活与延迟任务加 guard。
  - `triggerSearchItem` 在元素解析前后两次校验当前 session，避免过期点击或过期注入。
  - `hideSearch` 取消 `searchRunTask`，配合 `SessionOwnership` 防止旧任务影响新 surface。

[本节为通用性能讨论，不直接分析具体代码片段]

## 故障排查指南
- 搜索结果为空
  - 检查 isStarted 是否允许刷新。
  - 检查 isIgnored 和 isEnabled 过滤是否排除了预期项。
  - 检查 favoritesPolicy.canBeFiltered 和 pinningFavoritesFirst 是否改变了结果顺序。
- 作用域未切换
  - 确认 selectSearchScope 传入的 appID 是否与 state.search.scopeAppID 不同。
  - 确认应用是否正在运行；未运行应用会保持 idle。
  - 检查 CatalogCoordinator.loadScopedCatalog 是否返回正确的 scanState。
- 组合键查询无效
  - 确认查询能被 ComboQuery.chord 解析为合法组合键；否则返回 nil，走普通搜索。
  - 检查 comboItems 是否包含隐藏的工具行或 externalBindings。
- Markdown 导出内容异常
  - 空查询时导出的是 searchItems，非空查询时导出的是 state.search.results。
  - 确认 scopeName 是否为空，未指定作用域时回退到 engine 的应用名。
- 搜索结果执行了错误应用或过时任务
  - 确认 activateSearchResult 已捕获 surfaceSessionToken。
  - 确认 triggerSearchItem 在元素解析后仍通过 `state.surfaceSessionToken == session` 校验。
  - 确认隐藏搜索后 scheduleCursorReturn 已被调用，避免面板延迟关闭误用搜索的指针原点。

**章节来源**
- [SearchSession.swift:52-200](file://Kaname/Core/Engine/SearchSession.swift#L52-L200)
- [SearchSession.swift:201-395](file://Kaname/Core/Engine/SearchSession.swift#L201-L395)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)

## 结论
SearchSession 把搜索功能拆分为清晰职责：作用域切换由 SearchScopePlan 描述，查询解析由 CatalogQuery 和 SearchCorpus 承担，键盘输入由 SearchKeyRouter 路由，组合键查找由 ComboLookup 独立处理，结果快照由 SearchSnapshot 统一暴露。最新实现进一步把搜索纳入 EngineState 的表面会话体系：打开时撤销旧 surface、接管指针原点，激活前捕获目标应用与 InjectionTarget，并在元素解析和行执行之间多次校验会话令牌，从而避免过期搜索任务按压行或注入。性能方面通过增量索引、模糊匹配优化、结果截断和延迟渲染保证交互流畅；同时保留 Markdown 导出能力，方便记录和分享搜索结果。

[本节为总结，不直接分析具体文件]

## 附录：使用示例
以下示例描述典型操作流程，不涉及具体代码实现：

- 打开搜索面板
  - 通过引擎调用 showSearch。
  - SearchSession 调用 dismissPanel、selectSearchScope(nil)、state.beginSurfaceSession、adoptCursorReturn 并 beginNewSession，随后刷新并显示搜索视图。
  - 参考：[SearchSession.swift:52-86](file://Kaname/Core/Engine/SearchSession.swift#L52-L86)

- 输入英文单词首字母与中文拼音
  - SearchCorpus.makeDocument 会为标题构建英文首字母和中文拼音形式。
  - SearchCorpus.tokens 把查询切分为多个词元；contains 支持前缀、子串、子序列。
  - 参考：[SearchIndex.swift:201-296](file://Kaname/Core/Pure/SearchIndex.swift#L201-L296)

- 切换作用域
  - 调用 selectSearchScope(appID)。
  - SearchScopePlan.switched 生成新快照；若应用运行则标记 loading，异步加载 scoped catalog。
  - 参考：[SearchSession.swift:201-260](file://Kaname/Core/Engine/SearchSession.swift#L201-L260)、[SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)

- 查看 Combo Lookup 建议
  - 输入 “cmd shift 4” 或 “⌘⇧4”。
  - ComboQuery.chord 解析为 KeyChord；ComboLookup.answer 返回 free 或 claimed。
  - 参考：[ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)

- 导出搜索结果
  - 调用 makeSearchMarkdown。
  - 空查询导出当前作用域 items，非空查询导出 results。
  - MarkdownExporter.render 使用 appName、items、keyStyle 和 language。
  - 参考：[SearchSession.swift:260-300](file://Kaname/Core/Engine/SearchSession.swift#L260-L300)、[MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)

- 关闭搜索并避免错误激活
  - 确认 SearchSession.hideSearch 已取消 searchRunTask、关闭搜索视图并调用 scheduleCursorReturn。
  - 确认 activateSearchResult 已在隐藏搜索前捕获 surfaceSessionToken、targetApp 和 injectionTarget。
  - 参考：[SearchSession.swift:87-112](file://Kaname/Core/Engine/SearchSession.swift#L87-L112)、[SearchSession.swift:112-200](file://Kaname/Core/Engine/SearchSession.swift#L112-L200)