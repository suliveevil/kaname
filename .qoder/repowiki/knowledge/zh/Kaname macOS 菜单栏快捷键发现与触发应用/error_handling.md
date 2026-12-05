## 1. 采用的系统与方法

仓库是纯 Swift/macOS 应用，没有引入第三方错误库，也没有使用 Objective-C 风格的 `NSError` 抛出或 `NSException`。错误处理完全基于 Swift 标准库：

- **可抛函数** (`throws` / `try`)：用于 I/O、编解码、外部命令执行等可能失败的操作（例如 `DiagnosticsExporter.export(to:)` 中的 `FileManager`、`JSONEncoder`、`Process.run()` 失败）。
- **枚举错误类型**：定义在出错模块内部，遵循 `Error` 或 `LocalizedError`。
- **Result 类型**：对“正常情况占绝大多数、失败只是缺省语义”的路径（菜单缓存读取）使用 `Result<T, E>` 而非异常——注意当前实现实际走的是 `MenuCachePolicy.isEntryUsable` / `isControlCurrent` 等返回 `Bool` 的判定函数，配合上层 `MenuScanCache` 以原因枚举形式反馈不可用性。
- **无 `recover`**：全仓未发现 `do { } catch { }` 后调用 `recover` 的用法；崩溃通过 CrashReporter/Diag 上报而非恢复。
- **极少使用 `fatalError`**：仅 UI 层 `AppIconDragSource.swift` 中一个 `init(coder:)` 断言被标记为“未使用”。

新增的 AppleScript 与 URL 自动化入口采用**白名单拒绝**模式：`AutomationAction` 与 `AutomationURL.parse` 对未知命令、未知 URL scheme/path、携带 userinfo/password/port 的 URL 直接返回 `nil`，由上层统一记录 `Diag.warning(.ui, "automation: rejected …")`，而不是抛错——因为外部事件源（AppleScript、LaunchServices GURL）本身不接受返回值，只能靠日志表达拒绝原因。

## 2. 关键文件与位置

| 文件 | 作用 |
|---|---|
| `Kaname/Core/Input/KeyboardMonitor.swift` | 全局键盘监控的错误模型 `KeyboardMonitorError: LocalizedError`，区分“辅助功能权限缺失”和“事件监听创建失败”，并返回本地化文案；同时提供 `TeardownReason`（permissionLost/unresponsive）作为回调外状态，避免在 tap 线程上抛错 |
| `Kaname/Core/Services/DiagnosticsExporter.swift` | 诊断导出错误 `ExportError: LocalizedError`（归档失败/超时、manifest 构建失败），以及半结构化失败记录 `FolderCopy`（`copied` / `skipped` / `failure`） |
| `Kaname/Core/Pure/MenuCachePolicy.swift` | 缓存可用性的纯判定：`schemaVersion`、`fingerprint(showAppleMenu:)`、`isControlCurrent(_:_:)`、`isEntryUsable(_:entryFingerprint:fingerprint:now:)` 以及 `standInMaxAge` / `mayStandIn` 兜底旧扫描的十二小时宽容窗口 |
| `Kaname/Core/Pure/DiagnosticsReportBuilder.swift` | 报告构建输入 `struct Input`，字段以可选值表达“健康状态”（如 `crashRecoveryErrors = []`、`actionMirrorError = nil`），把错误从数据侧暴露给表现层而非抛错 |
| `Kaname/Core/Pure/CrashLogFormatter.swift`、`CrashRecoveryStatus.swift` | 崩溃日志格式化与恢复状态——不抛错，而是把崩溃片段作为数据收集 |
| `Kaname/Core/Services/FileLogStore.swift` | 日志写入时捕获并计数丢行（`droppedLineCount`），不向调用方抛错；同时承担红写边界，使导出层拿到已脱敏的数据 |
| `Kanam/UI/Design/AppIconDragSource.swift` | 唯一一处 `fatalError("init(coder:) is not used")` |
| `Kaname/App/AutomationSupport.swift` | AppleScript 命令类 `KanameAutomationCommand` 与路由 `AutomationRouter`，对未知命令返回 nil 并记警告日志 |
| `Kaname/Core/Pure/AutomationAction.swift` | 九个无参数自动化动作的白名单枚举 `AutomationAction` 与 URL 解析器 `AutomationURL`，所有非法输入返回 `nil`；明确声明“URL 方案无认证、无回复通道，任何执行菜单项/写设置/导出的操作都不能成为 case” |
| `Kaname/App/AppDelegate.swift` | URL 入口 `handleGetURL` 与统一 funnel `handleAutomation`，引擎未就绪时排队等待；headless 诊断导出路径用 `do/catch` 写 stderr 后退出 |
| `Kaname/UI/Design/MarqueeText.swift` | 滚动文本视图设计原语，其 `accessibilityHidden(true)` 让 VoiceOver 忽略滚动动画自身，名称仍由外层 row 暴露 |
| `Kaname/Core/Engine/ShortcutEngine.swift` | 引擎协调层；`displayName(of:item:style:)` 新增可选 `KeyFormatter.Style` 参数并把默认分支退化为传 `state.settings.keyStyle` 的包装，使 hint panel 与 palette 各自持有自己的样式 |
| `Kaname/Core/Engine/SearchSession.swift` | 搜索调色板会话；调用 `RowRunner.refuseRestricted(item, style:)`、`run(..., style: searchKeyStyle, ...)`，并在结果收敛后通过 `scheduleSearchResize()` 异步 resize |
| `Kaname/Core/Engine/PanelSession.swift` | 面板会话；在 `.noticeRestricted` 分支与 `execute(row:...)` 中向 `refuseRestricted`、`RowRunner.run` 传入面板自身的 `state.settings.keyStyle` |
| `Kaname/Core/Engine/RowRunner.swift` | 行执行者；`refuseRestricted(_ item:, style:)` 与 `run(..., style:)` 均从调用方取得表面样式，保证剪贴板内容与行显示一致 | |

## 3. 架构与约定

### 3.1 错误分层

1. **底层 I/O / 系统 API**：直接 `throw`（例如 `DiagnosticsExporter.export(to:)` 中 `FileManager`、`JSONEncoder`、`Process.run()` 的失败）。`export` 注释明确：“Throws only when nothing usable could be produced.”
2. **领域层**：将底层错误映射为业务语义的枚举（`KeyboardMonitorError.accessibilityDenied`、`ExportError.archiveTimedOut`，以及 `MenuCachePolicy` 的指纹/时效判定逻辑）。
3. **表现层**：UI 侧（权限引导面板、设置窗口）只消费这些枚举，并通过 `L10n.string` 显示用户可读消息。
4. **外部事件边界**（AppleScript、GURL）：不抛错，也不吞掉——解析失败即 `nil` + `Diag.warning`，成功则进入统一的 `handleAutomation(action, source:)` funnel。
5. **可观测副作用层**：`FileLogStore.droppedLineCount`、`ActionRecorder.shared.mirrorError`、`Sanitizer.failedPatterns`、`CrashReporter.recoveryStatus.messages` 这类字段不是抛错，而是把部分失败收敛到可序列化/可展示的聚合状态里，再由报告组装层（`DiagnosticsReportBuilder.Input`、`DiagnosticsExporter.SessionInfo`）统一拼进 `session-info.json`。

### 3.2 `LocalizedError` 的使用约定

`KeyboardMonitorError` 和 `ExportError` 都实现 `errorDescription`，并在 switch 分支中通过 `L10n.string(..., language: .english)` 取英文文案。这说明该仓库的本地化策略是“错误描述走 L10n 键”，而不是硬编码字符串。`LocalizedError` 使得 AppKit 错误弹窗可以直接展示这些信息。

### 3.3 返回值语义的设计选择

- **I/O 边界** → `throws`，因为调用者通常需要知道“到底哪里失败了”。
- **可预期的降级/不可用** → 以 `Bool` + 指纹/时效判定的组合（`MenuCachePolicy`）或直接 `nil` + 拒绝日志（`AutomationURL.parse`）表达，因为“缓存不可用”不是错误而是正常降级路径，调用方可以安全地回退到实时扫描或内置目录。
- **部分失败聚合** → `FolderCopy`（`copied` / `skipped` / `failure`）以及 `SessionInfo.logFilesError` / `crashFilesError`，注释写明：“a partial report is still worth attaching”。这是仓库对“部分失败”的核心约定：**尽量产出可用产物，把缺失原因附带在报告中**，绝不让单个锁文件或临时文件阻止整个归档。

### 3.4 线程安全与错误传播

`KeyboardMonitor` 使用 `NSLock` + `defer unlock` 的手写配对，代码注释强调“手写配对比 `defer` 更可靠，因为一次遗漏 unlock 就会死锁输入流”。错误不在回调内抛出——tap 运行在独立线程上，主线程阻塞只会延迟面板响应，不会冻结事件流；回调外的行为（`onTeardown(TeardownReason)`）通过闭包信号传递，而不是让 tap 线程上的函数抛出。这体现了“错误不在回调内抛出，而是在回调外以状态/信号表达”的设计。

### 3.5 自动化入口的错误处理约定

- **闭集白名单**：`AutomationAction` 只有九个无参数 case，任何新动作必须显式添加，不能通过 URL query 参数“走私”进来；`AutomationURL.parse` 的注释明确：“a future parameterised command must be added here explicitly rather than smuggled in through a query key”。
- **URL 解析失败 = 静默拒绝**：`AutomationURL.parse` 对超长 URL（`maxLength = 256`）、未知 scheme、userinfo/password/port、未知 path 全部返回 `nil`，由 AppDelegate 记录一条 `Diag.warning` 后丢弃，避免向 LaunchServices 抛出异常。
- **引擎未就绪 = 排队**：`handleAutomation` 在 `automationReady == false` 时将动作追加到 `pendingAutomation`，引擎启动后再 `flushPendingAutomation` 重放，避免 URL 在 `engine.start()` 之前到达时被丢弃。
- **单一分发点**：AppleScript 与 URL 两条通道最终都进入 `AppDelegate.handleAutomation` → `performAutomation` → `AutomationRouter.perform`，确保“某个动词对应哪个引擎方法”只有一份实现。

### 3.6 引擎拆分后的键渲染样式一致性约束

引擎拆分为 PanelSession / RowRunner / SearchSession 三个会话后，面板和搜索调色板各自持有一组独立的 `KeyFormatter.Style`（`settings.keyStyle` 与 `settings.searchKeyStyle`），错误展示与复制内容必须与**产生错误的表面**自身所展示的样式严格一致，否则会出现“行显示 symbols、剪贴板粘贴 words”的不一致。为此建立如下约定：

- **`ShortcutEngine.displayName(of:item:style:)`** 新增显式的 `KeyFormatter.Style` 入参，并把原签名退化为 `displayName(of:item:) -> String` 包装，把 `state.settings.keyStyle` 作为 hint panel 的默认样式向下透传；注释说明 “a palette set to `words` must not name a hotkey with glyphs just because the hint panel uses glyphs”。
- **`RowRunner.refuseRestricted(_ item:, style:)`**：调用面把自己的 `KeyFormatter.Style` 带进来，用于生成 pasteboard 内容与 notice 的 chord；注释强调 “What gets copied to the pasteboard has to match what the row showed”。
- **`RowRunner.run(_, rowID: element: origin: target: style: searchTarget:)`**：同样接收 origin surface 的 style，toast 与剪贴板均按此渲染；debug 行刻意保留 `symbols` 样式，因为“日志行会被人工交叉比对，Settings 中的样式不应改变诊断结论”。
- **`PanelSession.execute(row:)`** 在 `.noticeRestricted` 分支与 `execute(row:rowID:element:origin:target:)` 中分别传入 `state.settings.keyStyle`。
- **`SearchSession.refreshSearch`** 在 `corpusKey` 中改用 `searchKeyStyle.rawValue` 而非 `keyStyle.rawValue`，注释指出“palette 的索引建立在渲染后的 chord 上，样式变化必须重建 corpus”，同时 `MarkdownExporter.render` 也切换为 `searchKeyStyle`。
- **`SearchSession.scheduleSearchResize()`**：结果列表变更后调度一次 `MainActor` 任务，`await Task.sleep(nanoseconds: 280_000_000)` 让列表收敛，再 `presenters.panel.resizeSearch()`；每次调度先 cancel 旧任务，`hideSearch()` 中一并清空 `searchResizeTask`，避免隐藏期间残留任务继续移动窗口。注释解释为什么不逐次按键都重排：“窗口在用户打字过程中跳动比稍宽一些更糟”。

### 3.7 设计原语的交互副作用边界（MarqueeText 协作约定）

滚动文本视图 `MarqueeText` 位于 `Kaname/UI/Design/`，与 `Theme.swift`、`Interaction.swift`、`AppIconDragSource.swift`、`TextComposition.swift` 共同构成 design 层。它并不承载错误，但其行为体现了同一套“失败可预期且不应污染布局”的原则：内容宽度通过 `preference` (`ContentSizeKey`) 由内部的 `GeometryReader` 上报；超出列宽的部分才计算 `travel`，未截断的名称 `travel = 0`，动画恒为 `.linear(duration: 0)`；离开 hover 时通过 `transaction.disablesAnimations = true` 立即撤销；`accessibilityHidden(true)` 使滚动动画本身不参与 VoiceOver。设计原语的视觉反馈都是可预测的“非错误态”表现，真正的错误仍然通过 `LocalizedError` / `Result`（或等价的可判定状态）沿上述分层向上冒泡。