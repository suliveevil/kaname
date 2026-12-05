# Kaname 配置系统

## 1. 采用的方案

Kaname 没有使用外部配置框架（如 `.env`、YAML/TOML 解析器或环境变量注入），而是采用 **纯 Swift + Codable** 的自实现方案，分为三条正交路径：

- **用户应用设置**：通过 `SettingsStore` 将 `AppSettingsSnapshot` 序列化为 `Application Support/Kaname/settings.json`，由 `SettingsPayload` 作为带 schemaVersion 的外壳，并由 `SettingsMigrator` 在启动时做增量迁移。
- **第三方工具快捷键配置**：通过 `ConfigFileScanner` 扫描 Karabiner、skhd、Keyboard Maestro、BetterTouchTool、Hammerspoon、Alfred 等工具的配置文件，将其解析为统一的 `BindingItem` 纳入菜单目录；这部分不是“应用配置”，而是运行时发现的外部快捷键来源。
- **自动化入口（新增）**：通过 `AutomationAction` 枚举统一暴露 AppleScript 动词与 `kaname://` URL 两种无参数命令，最终路由到 `ShortcutEngine` 的展示类方法。该层不修改设置、不执行菜单项，仅做 presentation-only 调用。

## 2. 关键文件与包

| 职责 | 文件 | 说明 |
|---|---|---|
| 设置模型定义 | `Kaname/Core/Pure/AppSettingsModel.swift` | `AppSettingsSnapshot` 及其所有子枚举/结构体（`HotkeySpec`、`TriggerKey`、`TriggerGesture`、`PanelPlacement`、`PanelTheme`、`UsageSortField` 等） |
| 磁盘外壳与迁移 | `Kaname/Core/Pure/SettingsPayload.swift` | `SettingsPayload` 外壳 + `SettingsMigrator`，维护 `currentSchemaVersion = 12` |
| 持久化存储层 | `Kaname/Core/Storage/SettingsStore.swift` | 唯一写入者，基于 `JsonFileStore(fileName: "settings.json")`，带 0.35s 防抖合并与主线程调度 |
| 第三方配置扫描入口 | `Kaname/Core/Pure/ConfigFileScanner.swift` | 聚合 Karabiner/skhd/Keyboard Maestro/BetterTouchTool/Hammerspoon/Alfred 各 scanner |
| 面板页面流式布局 | `Kaname/Core/Pure/PanelPageFlow.swift` | `Card` / `Placement` / `Layout` / `solve` / `fittedHeight` / `stackedHeight`，把卡片按列网格排布并计算 band/contentHeight |
| 头部布局常量 | `Kaname/Core/Pure/HeaderLayout.swift` | searchCharacters=60 / searchFieldWidth / searchMinimumWidth / full/tight/minimal 三档档位 |
| 各第三方 scanner | `KarabinerScanner.swift`、`SkhdScanner.swift`、`KeyboardMaestroScanner.swift`、`BetterTouchToolScanner.swift`、`HammerspoonScanner.swift`、`AlfredScanner.swift` | 各自提供 `parse`（纯文本）+ `scan`（文件系统）两层接口 |
| AppleScript 术语表 | `Kaname/Kaname.sdef` | 声明九个命令，全部映射到 `KanameAutomationCommand` 类，事件 class="Knme" + 四字符 id |
| AppleScript 命令桥 | `Kaname/App/AutomationSupport.swift` | `@objc(KanameAutomationCommand)` 继承 `NSScriptCommand`，`performDefaultImplementation` 读取 commandName 并委托给 `AppDelegate.handleAutomation` |
| 动作枚举与 URL 白名单 | `Kaname/Core/Pure/AutomationAction.swift` | `AutomationAction`（九个无参数 case）+ `AutomationURL.parse`，纯 Foundation 类型，可被测试 |
| 语言本地化 | `Kaname/Core/Pure/L10n.swift` | `AppLanguage` 枚举（system/english/chinese） |
| 设计层组件 | `Kaname/UI/Design/MarqueeText.swift`、`Theme.swift`、`TextComposition.swift`、`Interaction.swift`、`AppIconDragSource.swift`、`Keycap.swift` | 滚动文本视图、主题令牌、文字组合与原语（不参与配置持久化） |
| 引擎搜索会话 | `Kaname/Core/Engine/SearchSession.swift` | search 调色板 corpus key 使用 `state.settings.searchKeyStyle`，并在结果收敛后调用 `scheduleSearchResize()` 异步重算窗口尺寸 |
| 行执行与受限处理 | `Kaname/Core/Engine/RowRunner.swift` | `refuseRestricted(_:style:)` 接收调用面的 `KeyFormatter.Style`，剪贴板内容必须与该行展示一致 |
| 面板会话 | `Kaname/Core/Engine/PanelSession.swift` | 行点击走 `rowRunner.refuseRestricted(item, style: state.settings.keyStyle)` |
| 快捷引擎显示名 | `Kaname/Core/Engine/ShortcutEngine.swift` | `displayName(of:item, style:)` 接收可选 style 参数，默认回退到 `state.settings.keyStyle` |
| 测试 | `Tests/KanameCoreTests/AppSettingsDeltaTests.swift`、`V21SettingsDefaultsTests.swift`、`ConfigScannerTests.swift`、`MenuCacheRoundTripTests.swift`、`AutomationActionTests.swift`、`HeaderLayoutTests.swift`、`OverlayPlacementTests.swift`、`PanelPageFlowTests.swift`、`SearchSessionResetTests.swift` |

## 3. 架构与约定

### 3.1 用户设置的生命周期（不变）

1. `SettingsStore.init` 先尝试从 `settings.json` 读取 `SettingsPayload`；若不存在，回退到旧版 `UserDefaults` key `settings.v2`（2.0 之前的 UserDefaults blob）；再不存在则创建空 `AppSettingsSnapshot()`。
2. 读取后立即 `writeNow()` 写出一次，确保数据目录非空且升级后缺失键被显式落盘。
3. 对 `@Published var settings` 的赋值触发 `schedulePersist()`，通过 `DispatchWorkItem` 延迟 0.35s 合并写操作；终止时调用 `flush()` 强制落盘。
4. 写入前检查 `SettingsMigrator.canAutomaticallyRewrite(schemaVersion:)`，若文件 schema 比当前 build 新，拒绝写入并记录错误日志，避免降级丢失字段。
5. `resetToDefaults()` 重置快照并在 macOS 13+ 上同步 `SMAppService.mainApp` 登录项状态。
6. 预览模式（`beginPreviewSession` / `endPreviewSession`）会备份真实设置、停止持久化，保证截图回放不污染用户文件。

### 3.2 Schema 版本迁移（不变）

- `AppSettingsSnapshot.currentSchemaVersion = 12` 是单一事实源。
- `SettingsMigrator.migrate(_:)` 用 `if payload.schemaVersion < N { ... }` 链式步骤，按升序排列，每个注释说明该版本的变更原因。
- 已验证的迁移点：v3（行键默认值）、v5（`triggerMode` 拆成 `hotkeyTriggerEnabled`/`modifierTriggerEnabled`/`triggerGesture`/`triggerKey`）、v9（`showConfigToolsInPanel`，旧文件默认关闭）。
- 所有字段解码都使用 `decodeIfPresent`，未知键直接丢弃；新增字段通过默认值兼容，不需要 rewrite 步骤。

### 3.3 第三方快捷键配置扫描（不变）

`ConfigFileScanner.scan(homeDirectory:tools:)` 遍历 `ConfigTool.allCases`，对每个 tool 调用其 `scan` 方法，产出 `ConfigScanResult`（items / counts / unreadable）。每个 scanner 遵循 `parse`（纯函数）+ `scan`（文件系统）契约；文件大小上限 50MB（`maxConfigBytes = 50 * 1024 * 1024`）。

### 3.4 自动化入口（不变）

AppleScript 与 URL 两条入口共用同一个 `AutomationAction` 枚举，保证一个动词不可能只在一个入口生效而另一个漏掉：

- **AppleScript**：`Kaname.sdef` 中九个 `<command>` 全部指向 `KanameAutomationCommand`；`NSScriptCommandDescription.commandName`（如 `"show panel"`）通过 `AutomationAction(scriptCommandName:)` 反查枚举，再由 `AutomationRouter.perform(_:engine:openAbout:)` 分发到引擎方法。
- **URL**：`AutomationURL.parse(_:)` 解析 `kaname://...`，要求 scheme 精确匹配、禁止 userinfo/password/port，并对绝对字符串长度施加 `maxLength = 256` 限制；路径段映射规则与 sdef 命令语义一一对应（`panel` → showPanel、`toggle-panel` → togglePanel、`search` → showSearch、`toggle-surface` → toggleSurface、`close` → closeSurfaces、`settings/conflicts` → showConflicts、`permissions` → showPermissions、`about` → showAbout）。
- **路由**：`AutomationRouter` 是 `@MainActor` 上的静态 switch，把 action 转调 `ShortcutEngine.activatePanel()`/`togglePinnedPanel()`/`showSearch()`/`toggleShortcutSurface()`/`closeSurfaces()`/`showSettings()`/`showConflicts()`/`showPermissionsWindow()`，以及 `AppDelegate.openAbout`。
- **安全边界**：注释明确限定这组命令是 parameterless、idempotent、presentation-only 的；任何执行菜单项、写入设置、导出文件或重置数据的操作都不应加入此枚举。AppleScript 需要 Automation 权限，URL 无认证通道，因此两者都被视为不可信输入。

### 3.5 默认值与常量位置（不变）

全局热键默认值集中定义在 `HotkeySpec` 静态成员；行为策略以不可变结构体形式位于 `Core/Pure`，供 UI 层消费但不直接持久化。

### 3.6 设计层与配置的隔离（不变）

UI 设计原语集中在 `Kaname/UI/Design` 下，包括 `MarqueeText`、`Theme`、`TextComposition`、`Interaction`、`AppIconDragSource`、`Keycap`。这些类型参与布局/动画，但**不持有也不读写** `AppSettingsSnapshot`、`SettingsStore` 或任何第三方配置——它们是消费的被动方，由上层（如面板行构建逻辑）决定何时传入 `isActive` 等驱动状态。

`MarqueeText` 的具体约定：
- 单行 `fixedSize` 文本，只在 hover 活跃（`isActive`）时沿 X 轴单向平移到末尾，**不循环、不自反向**；离开 hover 即刻还原到初始位置（零时长动画 snap）。
- 可用宽度来自 `GeometryReader`；内部 `ZStack` 使用 `offset` 移动内容而非改写布局属性，因此不影响 `RowLayout` 与分页算术。
- 尾部通过 18 pt 固定宽度的渐变遮罩提示“还有更多内容”（仅 idle 态），避免占用滚动距离。
- 通过 `PreferenceKey ContentSizeKey` 向上汇报内容尺寸；外层 `.frame(height: contentSize.height)` 使组件高度等于一行，不会拉伸双行搜索结果。
- 通过 `.animation(value: MarqueeState(active:travel:))` 重绑动画目标，避免 panel resize 后继续飞向旧的 travel 值；同时用 `transaction.disablesAnimations` 在离开时取消飞行中动画。
- 通过 `accessibilityHidden(true)` 隐藏自身，完整名称仍由父级 row 提供给 VoiceOver。
- **不检查** `NSUserInterfaceReducedMotionActive`；在当前实现下 `active` 状态驱动的全部动画均会响应系统的 Reduced Motion 偏好（SwiftUI 自动忽略禁用动画）。这是本组件与 Accessibility 的唯一协作点：它不主动探测减少动效开关，而是依赖 SwiftUI 对 `.animation` 的整体约束。**注意**：该组件目前未暴露 `isReducedMotionPreferred` 或等效布尔来让滚动完全静音。

### 3.7 面板流式布局与头部字段宽度（不变）

`PanelPageFlow` 引入页面卡片流式排版替代「每卡占满整行」的旧行为：卡片按面板列网格排布并计算 band / contentHeight，使 15 行的系统热键不再占据第一列留空——`layout(cards:columns:rowsPerBand:)` 把卡片左到右排入 bands，每张卡片占用其行数所需的列数（`needed = ceil(rows/capacity)`），`PanelColumnFill.counts` 把超宽卡片均匀分配到多列；`solve(cards:columns:availableHeight:)` 从 capacity=1 到 totalRows 逐个尝试容量，找到最贴合 `availableHeight` 的布局；`fittedHeight(cards:columns:)` 迭代最多 8 次收敛，返回能让列表既不滚动也不留空玻璃的最小窗口高度；`stackedHeight(cards:columns:)` 保留旧的全宽块计算作为基准。该类型对 `CGFloat` 做纯算术，不持有任何 AppKit 类型，阈值都可断言。

`HeaderLayout` 引入搜索字段相关常量与三档宽度档位：`searchCharacters = 60` 表示调色板查询字段能显示的最长短语长度；`searchCharacterAdvance = 7`（pt）是对 60 字样本实测的平均字符宽度；`searchFieldChrome = 64`（pt）包含左右 padding、放大镜图标、间隔与 clear 按钮；`searchFieldWidth = searchCharacters * searchCharacterAdvance + searchFieldChrome`；`searchHeaderChrome = 516`（pt）是标题栏除字段外的其余 chrome 总宽；`searchMinimumWidth = searchFieldWidth + searchHeaderChrome` 保证字段始终能显示 60 字符。`init(width:)` 按宽度分 `full`（≥600）、`tight`（≥460）、`minimal` 三档，对应的 `fieldIdeal` 分别为 `searchFieldWidth` / 170 / 110，`fieldMin` 分别为 `searchFieldWidth` / 90 / 56。`OverlayPlacement.searchSize(windowFrame:visible:)` 以 `HeaderLayout.searchMinimumWidth` 作为调色板最小宽度，返回最小 460pt 高、不超过可见区域的尺寸；`searchFrame` 基于该尺寸计算居中结果，保证字段不被裁剪。

`OverlayMetrics.heightForState` 通过 `PanelPageFlow.fittedHeight` 反求窗口高度，使面板尺寸与流式布局互相一致。`RowLayout` 保留标题 min(60, content-reserved) 的截断语义。`PanelColumnFill.counts` 被 `PanelPageFlow` 用于把超宽卡片均匀分配到多列以避免溢出。

### 3.8 测试覆盖（不变）

- `HeaderLayoutTests` 断言 full/tight/minimal 三档下 fieldIdeal/fieldMin/searchMinimumWidth/searchHeaderChrome 的数值一致性。
- `OverlayPlacementTests` 验证 searchSize/searchFrame 在 windowFrame 为空/有值以及屏幕边界下的居中与包络行为。
- `PanelPageFlowTests` 断言 stackedHeight >= fittedHeight 的单调性、layout 各 placement 的 columnSpan/rows 正确性以及 fixed point 迭代的收敛。

### 3.9 搜索样式与配置键的一致性（新增）

配置变更对搜索调色板的影响需要体现为 corpus 失效与窗口重新适配，具体约定如下：

- **display name 风格来源**：`ShortcutEngine.displayName(of:item, style:)` 新增可选 `style` 参数，默认回落到 `state.settings.keyStyle`；PanelSession 调用处显式传入 `state.settings.keyStyle`，保证面板行的显示键与剪贴板复制一致。
- **受限行复制风格统一**：`RowRunner.refuseRestricted(_:style:)` 的参数签名改为 `style: KeyFormatter.Style`，并把调用面（面板或搜索调色板）自己的键风格传下来；`SearchSession.confirmSearchSelection` 中的受限分支改为 `rowRunner.refuseRestricted(item, style: state.settings.searchKeyStyle)`，`PanelSession` 改为 `rowRunner.refuseRestricted(item, style: state.settings.keyStyle)`。这一约束的强制依据是源码注释：`style is the calling surface's own key style. What gets copied to the pasteboard has to match what the row showed: a palette drawn with words that copies glyphs hands the user a different shortcut than the one they were looking at.` 即剪贴板内容与该行展示必须同风格，属于已被注释表述明确的约定，不是作者推断。
- **corpusKey 纳入 searchKeyStyle**：`SearchSession.refreshSearch()` 构造 `corpusKey` 数组的最后几段为 `state.settings.showConfigToolsInPanel`、`state.settings.searchKeyStyle.rawValue`、`localization.language.rawValue`。注释明确指出：调色板的 corpus 索引的是渲染后的 chord，因此键风格变化必须重建 corpus（而不是复用旧缓存）。
- **结果收敛后异步 resize**：`refreshSearch()` 在修正 `corpusKey` 之后调用 `scheduleSearchResize()`；该方法在 `state.search.isVisible == true` 时取消旧任务并派生一个新的 `Task`，`@MainActor` 上休眠 280ms 后调用 `presenters.panel.resizeSearch()`。方法注释解释了节奏取舍：调色板宽度随结果而变化，如果在每次击键时都调整窗口会导致跳动，因此等待列表先收敛再一次性调尺寸；且调色板的初次打开不走这条路，而是由 `openSearch` 在可见之前刷新，再由 `presentSearch` 根据找到的结果直接给出尺寸。
- **受影响的搜索会话生命周期**：`selectSearchScope` 在切换 app 时 `state.searchCorpus = nil` 后调用 `refreshSearch()`，`confirmSearchSelection` 在运行结果前也刷新，以保证 corpus、combo answer 三者始终描述同一列表（代码注释说明 `searchItems` 只会读取一次 per refresh，避免一次按键重建列表四次）。

### 3.10 面板运行与引擎集成约定（配套更新）

- PanelSession 的 run/refuseRestricted 现在都把 `state.settings.keyStyle` 作为参数传给 RowRunner，使得「面板显示」「面板点击」「受限提示」三个路径共享同一个键风格，从而保持一致的剪贴板输出和日志输出。
- `SearchSession.refreshSearch` 在 corpus 重建之后总是走到 `scheduleSearchResize()`，使得任何改变 `searchKeyStyle` 的 `AppSettingsSnapshot` 更新都能引起调色板宽度重算；这与 `corpusKey` 的变化是互补的两件事：一个负责索引失效（保证答案正确），一个负责窗口尺寸（保证显示宽度正确）。
- `ShortcutEngine.refreshSearch()`（第 1950 行附近）对外暴露同一语义，允许外部驱动者（例如设置页监听 setting change）在不重建整个 Session 的前提下重跑搜索，而不必重新构造 SearchSession。