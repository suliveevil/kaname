# Kaname 诊断日志系统

## 1. 使用的框架与工具

- **Apple `os.Logger`**（Foundation 内置）：用于写入 macOS Unified Log，供开发者通过 `log show --last 10m --predicate 'subsystem == "com.suliveevil.kaname"'` 或 Console.app 查看。
- **自定义文件日志后端**：纯 Swift 实现，按日滚动、批处理写入、保留天数与总大小上限控制。
- **无第三方日志库**：仓库中没有引入 NIO、SwiftLog、CocoaLumberjack 等依赖；所有日志逻辑集中在 `Core/Services/Diag.swift` 与 `Core/Services/FileLogStore.swift`。

## 2. 关键文件

| 文件 | 职责 |
|---|---|
| `Kaname/Core/Services/Diag.swift` | 全局诊断入口，统一门面、级别门控、`os.Logger` 映射、设备信息汇总 |
| `Kaname/Core/Services/FileLogStore.swift` | 按日滚动的文件日志存储，批处理、失败降级、保留策略 |
| `Kaname/Core/Pure/DiagModel.swift` | 级别枚举 `DiagLevel`、标签枚举 `DiagTag`、`ActionRecord` 最近操作镜像模型 |
| `Kaname/Core/Pure/LogLevelFilter.swift` | 文件日志的级别过滤（默认 info+，debug/verbose 需显式开启） |
| `Kaname/Core/Pure/LogRotationPolicy.swift` | 日志文件名、按日滚动判定、7 天保留、20 MB 总量上限、单文件 5 MB 降速阈值 |
| `Kaname/Core/Engine/SearchSession.swift` | 搜索会话，通过 `Diag.info(.ui, ...)` 报告搜索结果收敛与 resize 调度；把 `searchKeyStyle` 传入 `RowRunner.run/refuseRestricted` 以对齐日志和剪贴板显示 |
| `Kaname/Core/Engine/PanelSession.swift` | 面板会话：在 `.noticeRestricted` 路径与行运行路径把自身 `keyStyle` 传给 `RowRunner` |
| `Kaname/Core/Engine/RowRunner.swift` | 行执行器：`run(_:rowID:element:origin:target:style:searchTarget:)` 与 `refuseRestricted(_:style:)` 使用调用方表面的 `KeyFormatter.Style` 生成消息/剪贴板内容 |
| `Kaname/Core/Engine/ShortcutEngine.swift` | `displayName(of:style:)` 新增可选样式参数，由调用方决定热键名渲染形式 |
| `Kaname/App/AutomationSupport.swift` | AppleScript / URL 自动化入口中拒绝未知命令时经 `Diag.warning(.ui, ...)` 记录日志 |
| `Tests/KanameCoreTests/LogLevelFilterTests.swift` | 级别过滤单元测试 |
| `Tests/KanameCoreTests/LogRotationPolicyTests.swift` | 滚动与清理策略单元测试 |

## 3. 架构与设计决策

### 3.1 单一门面 `Diag`

`Diag` 是仓库中唯一对外暴露的诊断入口。调用方不再直接访问 `os.Logger` 或 `FileLogStore`；历史上有第二个门面 `AppLog`，但因“43 个调用点直接写原始 `os.Logger`，导致同一行在控制台可见而文件里缺失”的问题被合并为单门面（见 `Diag.swift` 注释）。每个诊断行都经过同一扇出路径：

```
call site → Diag.<level>(tag, message) → write() → mirror(os.Logger) + FileLogStore.enqueue()
```

`Diag` 是 `nonisolated enum`，内部用 `State` 类持有 `enabled`、`verbose`、`store` 三个全局开关，并用 `NSLock` + `withLock(_:)` 封装读取，再通过 `@unchecked Sendable` 让 event-tap 线程可直接读取，避免主 actor hop。这是文档中明确说明的唯一门面（`Diag.swift` 注释明确指出 “One façade.”），禁止直接调用 `os.Logger` 或 `FileLogStore`。

### 3.2 双通道输出

| 通道 | 用途 | 是否脱敏 | 持久化范围 |
|---|---|---:|---|
| Unified Log (`os.Logger`) | 开发期实时调试，`log show` / Console.app | 不脱敏（`privacy: .public`），仅本地管理员可读 | 由 macOS 管理 |
| 文件日志 (`FileLogStore`) | 用户提交 bug 时可附带的报告 | 经 `Sanitizer.prepare(...)` 清理 home 路径等敏感信息 | 按日滚动，最多 7 天、20 MB |

两个通道共用一次级别门控，但独立开关：Unified Log 始终可用（仅受 `enabled` 控制），文件日志额外受 `LogLevelFilter.shouldLog` 控制。`write()` 对消息参数使用 `@autoclosure () -> String`，确保 debug 行在关闭时只做一次布尔比较，不构造字符串——这对事件 tap 回调路径很关键。

### 3.3 级别体系与门控

`DiagLevel`（枚举，定义于 `Pure` 层）提供 `.verbose`、`.debug`、`.info`、`.warning`、`.error` 五级，并附带 `.character`（单字符 `V/D/I/W/E`）。`LogLevelFilter.shouldLog` 的规则：

- `.error`、`.warning`、`.info`：**始终记录**到文件日志。
- `.debug`、`.verbose`：**仅在 `verboseEnabled` 为真时**记录。

代码注释明确说明了设计意图：“当故障发生时日志恰好变安静比没有日志更糟”，因此错误和警告永不因级别门控被静默。

### 3.4 分类标签 `DiagTag`

`DiagTag`（`String` rawValue）提供 `.start`、`.perm`、`.tap`、`.scan`、`.inject`、`.net`、`.run`、`.settings`、`.ui`、`.crash`、`.exit`、`.export`，并提供 `[keyword]` 形式的 `keyword` 属性用于拼入日志行。`Diag.logger(for:)` 将其映射到四个 `os.Logger` 实例之一：

- `scanLogger`（category=`scan`）：菜单扫描、目录加载
- `inputLogger`（category=`input`）：事件 tap、按键吞咽、注入、行执行
- `storageLogger`（category=`storage`）：settings.json / usage.json 读写
- `uiLogger`（category=`ui`）：窗口、权限、网络、更新检查、导出、崩溃

**每个 `Diag` 调用都必须带 `DiagTag`**：标签决定 `os.Logger` 的 category，也是文件日志行中的结构化字段（`[tag.keyword]`）。

### 3.5 文件日志存储模型

`FileLogStore` 是 `nonisolated final class`，持有静态共享实例 `shared`，内部通过私有串行队列 `DispatchQueue(label: "com.suliveevil.kaname.diag.file", qos: .utility)` 保护所有可变状态。外部调用者（包括主线程上的事件 tap 回调）只 `enqueue`，因此磁盘 I/O 不会阻塞用户输入。

写入格式固定为：

```
yyyy-MM-dd HH:mm:ss.SSS <level_char> <tag.keyword> <sanitized_message>
```

例如：`2026-10-23 14:02:01.123 D [scan] ...` 时间戳格式化器使用 `en_US_POSIX` Locale 以确保稳定可解析。

批处理策略：每 32 行（`batchSize`）或 0.2 秒（`flushInterval`）触发一次 flush；终止时使用 `flushNow(timeout: 0.5)` 同步刷盘。

### 3.6 滚动与保留策略

`LogRotationPolicy` 是纯函数式类型（`nonisolated enum`），不含任何共享可变状态，以便安全地在日志队列上调用。规则：

- 文件名：`kaname-YYYY-MM-DD.log`，日期基于本地日历日的午夜切分。
- 单文件大小超过 5 MB（`dailyFileLimitBytes`）后，静默丢弃低于 `.warning` 的行，并追加一条 summary 警告。
- 保留最近 7 天的文件。
- 所有日志文件总大小不超过 20 MB；超出时从最旧的非当日文件开始删除。
- 未来日期的文件不会被 retention 规则剔除，但仍计入总量上限。

### 3.7 健壮性与降级约定

代码中的设计原则反复强调：**日志不能破坏它要观察的应用**。

- `FileLogStore` 内部错误一律转为 no-op，不抛异常。
- 打开文件失败时最多每分钟重试一次（`openRetryInterval = 60s`），避免在磁盘已满时产生 I/O storm。
- 写入失败时保留至多 `retainedFailureLines = batchSize * 2 = 64` 条 warning/error 行作为降级缓冲，其余累计到 `droppedLineCountTotal`，并在诊断报告中暴露。
- 如果当天文件超大，低于 `.warning` 的行会先被计数（`droppedBelowWarning`），然后在下一轮 flush 中写入一条 summary 警告行后再清空缓冲。

### 3.8 启动与配置

应用启动时在 `AppDelegate`/`Main.swift` 中调用 `Diag.configure(enabled: Bool, verbose: Bool, store: FileLogStore)`，或通过 `applySettings(AppSettingsSnapshot)` 从设置中动态启用/禁用。`ActionRecorder` 通过 `Diag.action(name,target:)` 记录最近操作镜像，用于崩溃报告；该调用在 `isEnabled` 为假时短路返回，不进入 ActionRecorder。

### 3.9 引擎层面日志与显示风格的解耦

`RowRunner.run(_:rowID:element:origin:target:style:searchTarget:)` 和 `RowRunner.refuseRestricted(_:style:)` 接收一个 `KeyFormatter.Style` 参数，来源是调用方表面的 `state.settings.keyStyle`（`PanelSession` 与 `SearchSession` 各自传入）。这保证了：

- Toast 提示、剪贴板副本、以及调试日志里的快捷方式文本**来自同一个渲染路径**。
- 调试日志刻意保留 `symbols`（而非随设置切换成 words 等），因为日志行通常是要和其他日志行逐字对比的；注释写明“a style chosen in Settings must not change what a diagnostic says”。
- `ShortutEngine.displayName(of:item:style:)` 同理改为接受 `style`，避免调色板用 `words` 却引用了符号风格的热键名。
- `SearchSession.refreshSearch()` 同时把 `searchKeyStyle` 传递给 `RowRunner.run` / `RowRunner.refuseRestricted`，并把 `searchKeyStyle` 用作 corpusKey 的一部分（因为 corpus 索引渲染后的快捷方式，样式变化必须重建 corpus），还新增了 `scheduleSearchResize()` 在结果收敛后异步请求 panel resize（等待 280 ms，取消已有 task，避免用户输入过程中窗口乱跳）。

注意：此处改变的是“日志/剪贴板/提示框三者显示的快捷方式外观一致”这一契约，`Diag` 门面本身、日志级别与文件滚动策略均未变化。

### 3.10 自动化入口的日志集成

新增的 AppleScript / URL 自动化入口（`AutomationSupport.swift`）在拒绝未知命令时通过 `Diag.warning(.ui, "automation: rejected unknown AppleScript command '\(name)'")` 记录，确保外部可脚本化入口的行为也可被诊断系统捕获，而不绕过 `Diag` 门面。

### 3.11 设计系统与日志的关系

Kaname 的 UI 设计原语（`UI/Design/MarqueeText.swift` 等）构成独立的 design 层，不包含任何诊断输出。`MarqueeText` 负责滚动文本动画及其与 `accessibilityReduceMotion` 的协作，与日志系统无耦合——日志系统的关注点是进程级可观测性，而非视图层的可访问性或动画行为。

## 4. 约定与约束

- **所有诊断输出必须经过 `Diag`**：这是文档中明确说明的唯一门面（`Diag.swift` 注释明确指出 “One façade.”），禁止直接调用 `os.Logger` 或 `FileLogStore`。
- **文件日志默认只保留 info+**：debug/verbose 需要显式开启 `verboseDiagnostics`，见 `LogLevelFilter.shouldLog`。
- **错误和警告永不因级别门控被静默**：`LogLevelFilter` 对 `.error`、`.warning`、`.info` 返回 true，注释称“当故障发生时日志恰好变安静比没有日志更糟”。
- **文件日志文件名必须是 `kaname-YYYY-MM-DD.log`**：`LogRotationPolicy.fileName` 与 `date(fromFileName:)` 互相验证该模式。
- **日志行格式固定**：时间戳 + 空格 + 级别字符 + 空格 + `[tag.keyword]` + 空格 + 消息 + 换行，由 `FileLogStore.append` 硬编码。
- **文件日志中的敏感信息必须脱敏**：所有写入磁盘的消息先经 `Sanitizer.prepare(message, homePrefix: NSHomeDirectory())`；Unified Log 则故意不脱敏。
- **日志 I/O 不得阻塞输入路径**：`FileLogStore` 的所有可变状态由串行队列保护，外部仅 enqueue；事件 tap 回调在主线程也不直接写盘。
- **日志不能抛出或传播错误**：`FileLogStore` 和 `Diag` 的设计注释均声明 failure 是 no-op，避免“日志自身把应用搞崩”。
- **每个 `Diag` 调用都必须带 `DiagTag`**：标签决定 `os.Logger` 的 category，也是文件日志行中的结构化字段（`[tag.keyword]`）。
- **级别与 tag 的单元测试存在**：`LogLevelFilterTests.swift`、`LogRotationPolicyTests.swift` 覆盖核心决策分支。
- **引擎侧日志/剪贴板/Toast 显示的快捷方式必须采用调用方表面的 `KeyFormatter.Style`**：`RowRunner.run(_:...:style:)` 与 `RowRunner.refuseRestricted(_:style:)` 的参数来源分别是 `PanelSession.state.settings.keyStyle` 与 `SearchSession.state.settings.searchKeyStyle`；`RowRunner.run` 中的调试日志刻意不跟随该 style，保持 `symbols` 以利于跨日志对比。
- **搜索 corpusKey 必须包含 `searchKeyStyle`**：`SearchSession.refreshSearch()` 用 `state.settings.searchKeyStyle.rawValue` 拼接 corpusKey，注释写明“corpus indexes the rendered chord, so a style change must rebuild it”。

## 5. 相关测试文件

- `Tests/KanameCoreTests/LogLevelFilterTests.swift`
- `Tests/KanameCoreTests/LogRotationPolicyTests.swift`
- `Tests/KanameCoreTests/CrashLogFormatterTests.swift`
- `Tests/KanameCoreTests/DiagnosticsRedactorTests.swift`
- `Tests/KanameCoreTests/DiagnosticsReportBuilderTests.swift`

这些测试覆盖了级别过滤、按日滚动、保留策略、崩溃日志格式化以及诊断报告构建，表明日志系统的纯决策层是可测试且已验证的。