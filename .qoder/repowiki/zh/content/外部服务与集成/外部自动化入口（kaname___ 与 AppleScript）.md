# 外部自动化入口（kaname:// 与 AppleScript）

<cite>
**本文引用的文件**
- [AutomationAction.swift](file://Kaname/Core/Pure/AutomationAction.swift)
- [AutomationSupport.swift](file://Kaname/App/AutomationSupport.swift)
- [AppDelegate.swift](file://Kaname/App/AppDelegate.swift)
- [Kaname.sdef](file://Kaname/Kaname.sdef)
- [AutomationActionTests.swift](file://Tests/KanameCoreTests/AutomationActionTests.swift)
- [Info.plist](file://scripts/Info.plist)
- [build_swiftc.sh](file://scripts/build_swiftc.sh)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [README.md](file://README.md)
</cite>

## 目录
1. [简介](#简介)
2. [动作集合：AutomationAction 枚举](#动作集合automationaction-枚举)
3. [URL 入口：封闭白名单解析](#url-入口封闭白名单解析)
4. [AppleScript 入口：sdef 与单一命令类](#applescript-入口sdef-与单一命令类)
5. [AppDelegate 侧的接收、排队与路由](#appdelegate-侧的接收排队与路由)
6. [构建路径中的注册项](#构建路径中的注册项)
7. [测试保障](#测试保障)
8. [故障排查](#故障排查)
9. [小结](#小结)

## 简介

v2.3.5 为 Kaname 引入了进程外自动化能力：外部进程可以通过 `kaname://` URL scheme 或 AppleScript 两种入口，请求 Kaname 展示或切换自身的界面。两个入口共用同一个 `AutomationAction` 枚举和同一个 `AutomationRouter`，因此任何一个动作都不可能"只在一边存在、在另一边缺失"——这是本设计要防止的核心漂移风险。

动作集合被刻意限制为九个**无参数、幂等、仅控制界面呈现**的动作。执行菜单项、注入按键、写设置、导出诊断、重置统计与退出应用等行为**刻意不暴露**：URL scheme 既没有身份认证也没有回复通道，任何进程甚至网页都能发出一个 `kaname://` 请求；AppleScript 命令则对任何获得"自动化"授权的进程可达。因此对外表面只保留"打开某个窗口/面板"这一类即使被恶意重复触发也无害的操作。

整体调用链如下：

```mermaid
sequenceDiagram
    participant Ext as "外部进程（open / osascript）"
    participant AEL as "Apple Event 分发（GURL / sdef 命令）"
    participant AD as "AppDelegate"
    participant Router as "AutomationRouter"
    participant Eng as "ShortcutEngine"
    Ext->>AEL: kaname://panel 或 tell application "Kaname" to show panel
    AEL->>AD: handleGetURL（URL 路径）
    AEL->>AD: KanameAutomationCommand → handleAutomation（AppleScript 路径）
    AD->>AD: AutomationURL.parse / 直接传入动作
    alt 引擎尚未就绪
        AD->>AD: 追加到 pendingAutomation 队列
    else 已就绪
        AD->>Router: perform(action, engine, openAbout)
        Router->>Eng: activatePanel / showSearch / …
    end
```

**Section sources**
- [AutomationAction.swift:1-14](file://Kaname/Core/Pure/AutomationAction.swift#L1-L14)
- [AppDelegate.swift:230-278](file://Kaname/App/AppDelegate.swift#L230-L278)
- [AutomationSupport.swift:34-70](file://Kaname/App/AutomationSupport.swift#L34-L70)

## 动作集合：AutomationAction 枚举

`AutomationAction` 定义于 [Kaname/Core/Pure/AutomationAction.swift](file://Kaname/Core/Pure/AutomationAction.swift)，是一个 `String` 原始值、`CaseIterable`、`Sendable` 的枚举，共九个用例：

| 用例 | 语义 | URL 拼写 | sdef 命令名 |
| --- | --- | --- | --- |
| `showPanel` | 打开当前前台应用的快捷键提示面板 | `kaname://panel` | `show panel` |
| `togglePanel` | 面板已显示则关闭，否则打开 | `kaname://toggle-panel` | `toggle panel` |
| `showSearch` | 打开搜索调色板 | `kaname://search` | `show search` |
| `toggleSurface` | 在提示面板与搜索调色板之间互换 | `kaname://toggle-surface` | `toggle surface` |
| `closeSurfaces` | 同时关闭面板与搜索 | `kaname://close` | `close surfaces` |
| `showSettings` | 打开设置窗口 | `kaname://settings` | `show settings` |
| `showConflicts` | 打开设置窗口的冲突页 | `kaname://settings/conflicts` | `show conflicts` |
| `showPermissions` | 打开权限引导窗口 | `kaname://permissions` | `show permissions` |
| `showAbout` | 打开标准"关于"面板 | `kaname://about` | `show about` |

每个用例通过 `scriptCommandName` 计算属性映射到 sdef 中的命令名，并有对应的反向初始化器 `init?(scriptCommandName:)`——这让一个 `NSScriptCommand` 子类即可服务全部九个动词（见后文）。

该文件有两条重要的设计约束：

- **纯逻辑（Pure）**：只依赖 Foundation，不引入 AppKit 或 `NSWorkspace`。这使得 URL 白名单留在 SwiftPM 的 `KanameCore` 目标内，可被单元测试直接覆盖（`Tests/KanameCoreTests` 对应同一目标）。
- **显式 `nonisolated`**：App 目标默认 MainActor 隔离，而 AppleScript 命令类要在 `nonisolated` 的 override 中调用这个类型；一个无状态值类型本身也没有携带 actor 的理由，因此显式声明 `nonisolated`。

**Section sources**
- [AutomationAction.swift:16-52](file://Kanime/../Kaname/Core/Pure/AutomationAction.swift#L16-L52)
- [Package.swift:12-25](file://Package.swift#L12-L25)

## URL 入口：封闭白名单解析

`AutomationURL.parse(_:)`（同文件）把任意 `URL` 解析为一个动作或 `nil`。它是一条**封闭白名单**：无法识别的 host、path、userinfo 或端口一律返回 `nil`，由调用方记录拒绝日志。规则逐条如下：

1. **scheme 必须为 `kaname`**（大小写不敏感，先 `lowercased()` 比较）。任何其他 scheme——包括前缀相近的 `kaname2://`——直接拒绝。
2. **长度上限 256**：`static let maxLength = 256`，在解析前先检查 `url.absoluteString.count`。这既限制了在不可信字符串上做的工作量，也保证日志行有限长。
3. **拒绝 userinfo 与端口**：`components.user`、`components.password`、`components.port` 任一非空即拒绝。原因是 `kaname://panel@evil.example` 会被解析成 host 为 `evil.example`、user 为 `panel`——不加这道守卫，一条精心构造的 URL 可以在"看起来是我们的"同时声称另一个权威。
4. **host 与 path 合并为段序列**：先把 path 去掉首尾斜杠并转小写，再按 `/` 切分；若 host 非空则插到段序列头部。这样 `kaname://panel`（带 authority）与 `kaname:panel`（不带 `//`，Apple 的 `open` 与若干启动器会给出这种形式）解析结果完全一致。
5. **尾部多余段视为无效**：第一段作为 `key`，其余段拼成 `rest`；除下面第 6 条外，所有动作都要求 `rest` 为空。因此 `kaname://panel/close`、`kaname://settings/conflicts/delete`、`kaname:///panel/../quit` 均被拒绝——保留 `rest` 可见正是为了防止它们被误认成合法动作。
6. **`settings` 与 `conflicts` 是唯一带子路径的一组**：`settings` 单独出现映射为 `showSettings`，`settings/conflicts` 映射为 `showConflicts`；`settings/permissions` 之类的其他子路径仍被拒绝。
7. **查询串一律不解析**：`parse` 从不读取 `query`/`fragment`。自动化动作不接受参数，所以 `kaname://panel?from=browser&run=rm` 与 `kaname://panel` 是同一个请求；未来若要引入带参数的命令，必须在此处显式新增分支，而不能借道查询键"走私"进来。

解析流程可视化：

```mermaid
flowchart TD
    Start(["收到 URL 字符串"]) --> LenChk{"absoluteString 长度 ≤ 256?"}
    LenChk -->|否| Reject["返回 nil（拒绝）"]
    LenChk -->|是| Scheme{"scheme 小写 == kaname?"}
    Scheme -->|否| Reject
    Scheme -->|是| Auth{"user / password / port 均为空?"}
    Auth -->|否| Reject
    Auth -->|是| Merge["host 与 path 归一化<br/>合并为段序列 segments"]
    Merge --> Key{"首段 key 匹配白名单?"}
    Key -->|"panel / toggle-panel / search /<br/>toggle-surface / close /<br/>permissions / about"| RestEmpty{"rest 为空?"}
    Key -->|settings| Sub{"rest ∈ {空, conflicts}?"}
    Key -->|未知| Reject
    RestEmpty -->|是| Act["返回对应 AutomationAction"]
    RestEmpty -->|否| Reject
    Sub -->|是| Act
    Sub -->|否| Reject
```

**Section sources**
- [AutomationAction.swift:54-117](file://Kaname/Core/Pure/AutomationAction.swift#L54-L117)
- [AutomationActionTests.swift:8-90](file://Tests/KanameCoreTests/AutomationActionTests.swift#L8-L90)

## AppleScript 入口：sdef 与单一命令类

### Kaname.sdef 词典

[Kaname/Kaname.sdef](file://Kaname/Kaname.sdef) 定义了 "Kaname Suite"（事件类 `Knme`）下的九个命令，每个命令的 `<cocoa class>` 都指向同一个 `KanameAutomationCommand`。要点：

- 通过 `XInclude` 引入系统的 `CocoaStandard.sdef`，从而获得 Standard Suite 及 `application` 类。没有直接参数的动词也需要一个脚本主语，而 Cocoa scripting 正是经由 application 类解析该主语的；`version`、`quit` 等标准术语同样来自该文件。
- 命令码为事件类 `Knme` 加四个字符的 id（如 `KnmeShPn`）。使用混合大小写是为了避开 Apple 为自家 suite 保留的全小写四字符码。
- 词典注释明确记录了"刻意缺席"的能力：运行菜单项、投递按键、写设置、导出文件都不提供，理由与 URL 白名单相同。

### 单一 NSScriptCommand 子类

[Kaname/App/AutomationSupport.swift](file://Kaname/App/AutomationSupport.swift) 中的 `KanameAutomationCommand` 是所有九个动词背后唯一的命令类，其设计有三处关键决策：

1. **`@objc(KanameAutomationCommand)` 显式 ObjC 名**：Cocoa scripting 用 `NSClassFromString` 解析 `<cocoa class="..."/>`。Swift 类若不显式指定 `@objc(...)` 名字，运行时名称会带模块前缀，词典将找不到该类。
2. **以 `commandDescription.commandName` 反查动作**：`performDefaultImplementation()` 读取命令名，经 `AutomationAction(scriptCommandName:)` 反查枚举用例。一个类服务全部动词，且动作集合与 URL 白名单天然同源——新增动词不可能只实现了一边。未知命令名记入警告日志并返回 `nil`。
3. **Swift 6 并发下的 `nonisolated` 与回桥主线程**：SDK 中 Cocoa scripting 的两个钩子（`init(commandDescription:)` 与 `performDefaultImplementation()`）是 `nonisolated` 的，而 App 目标默认 MainActor 隔离——类与两个 override 必须显式选择退出，否则 Swift 6 拒绝该 override。方法体内用 `MainActor.assumeIsolated` 回到主线程（Apple event 本就在主线程分发，这与工作区观察者使用的回桥方式一致），随后调用 `AppDelegate.handleAutomation(_:source:)`，来源标记为 `"applescript"`。

```mermaid
classDiagram
    class AutomationAction {
        <<enumeration>>
        showPanel
        togglePanel
        showSearch
        toggleSurface
        closeSurfaces
        showSettings
        showConflicts
        showPermissions
        showAbout
        +String scriptCommandName
        +init?(scriptCommandName String)
    }
    class AutomationURL {
        <<enumeration>>
        +String scheme$
        +Int maxLength$
        +parse(URL) AutomationAction?$
    }
    class KanameAutomationCommand {
        <<nonisolated final class>>
        +performDefaultImplementation() Any?
    }
    class AppDelegate {
        -pendingAutomation : [AutomationAction]
        -automationReady : Bool
        +handleAutomation(AutomationAction, String)
        -handleGetURL(event, reply)
        -flushPendingAutomation()
    }
    class AutomationRouter {
        <<MainActor enum>>
        +perform(action, engine, openAbout)$
    }
    class ShortcutEngine {
        +activatePanel()
        +togglePinnedPanel()
        +showSearch()
        +toggleShortcutSurface()
        +closeSurfaces()
        +showSettings()
        +showConflicts()
        +showPermissionsWindow()
    }
    AutomationURL ..> AutomationAction : "解析产出"
    KanameAutomationCommand ..> AutomationAction : "按 commandName 反查"
    KanameAutomationCommand ..> AppDelegate : "handleAutomation"
    AppDelegate ..> AutomationRouter : "统一路由"
    AppDelegate ..> AutomationURL : "parse"
    AutomationRouter ..> ShortcutEngine : "映射到引擎方法"
```

**Section sources**
- [Kaname.sdef:1-56](file://Kaname/Kaname.sdef#L1-L56)
- [AutomationSupport.swift:1-31](file://Kaname/App/AutomationSupport.swift#L1-L31)
- [AutomationAction.swift:16-52](file://Kaname/Core/Pure/AutomationAction.swift#L16-L52)

## AppDelegate 侧的接收、排队与路由

### GURL 处理器为什么手动注册

`AppDelegate.applicationWillFinishLaunching(_:)` 中通过 `NSAppleEventManager.shared().setEventHandler(...)` 显式注册 `kInternetEventClass` / `kAEGetURL` 的处理器。原因写在注释里：对于 **`LSUIElement`（菜单栏代理）+ 自定义 `@main`** 的应用，`application(_:open:)` 委托回调**不可靠**——只有当 AppKit 自己安装了 GURL 处理器时它才会转发该事件。显式注册是冷启动与"向已运行实例投递 URL"两种场景下唯一都可靠的路径，且注册发生在 AppKit 自身启动处理之前。

### 处理器与安全日志

`handleGetURL(_:withReplyEvent:)` 从事件的 `keyDirectObject` 取出原始字符串，先做长度（≤256）与 `URL(string:)` 构造校验，再交给 `AutomationURL.parse`。**原始 URL 字符串绝不写入日志**——它是不可信输入，查询串里可能携带其他应用的数据；日志中只出现判定结果（"rejected malformed or oversized GURL event" / "rejected unrecognised kaname URL"）以及成功时的动作名（`"automation: <source> -> <action.rawValue>"`）。

### 未就绪时排队：pendingAutomation

`LaunchServices` 可能在 `engine.start()` 完成之前就投递 GURL 事件，而代理类应用没有任何窗口可以"等待"。此时既不丢弃动作（丢弃的表现是"URL 没反应"），也不提前触碰 `engine`（其懒加载工厂会一次性构建全部窗口控制器），而是把动作追加进 `pendingAutomation: [AutomationAction]` 并置日志"queued until the engine starts"。`applicationDidFinishLaunching` 在 `engine.start()` 之后调用 `flushPendingAutomation()`：置 `automationReady = true`，按入队顺序逐个执行积压动作。

### 统一路由：AutomationRouter.perform

两个入口最终汇聚到 `handleAutomation(_:source:)` 这一个漏斗，再由 `performAutomation` 调用 `@MainActor enum AutomationRouter.perform(_:engine:openAbout:)`。路由表把九个动作一一映射到 `ShortcutEngine` 的方法：

| 动作 | 引擎调用 | 备注 |
| --- | --- | --- |
| `showPanel` | `engine.activatePanel()` | `ignoringOwnMenu` 保持默认 `false`：外部请求不得遮挡**前台应用自己的**弹出菜单；只有 Kaname 自身的状态栏菜单才享有该豁免（对比 `StatusItemController.togglePanel` 的用法） |
| `togglePanel` | `engine.togglePinnedPanel()` | 同上，走钉住面板的开合语义 |
| `showSearch` | `engine.showSearch()` | — |
| `toggleSurface` | `engine.toggleShortcutSurface()` | 面板 ↔ 搜索互换 |
| `closeSurfaces` | `engine.closeSurfaces()` | — |
| `showSettings` | `engine.showSettings()` | — |
| `showConflicts` | `engine.showConflicts()` | 设置窗口直达冲突页 |
| `showPermissions` | `engine.showPermissionsWindow()` | — |
| `showAbout` | `openAbout()` 闭包 | 见下 |

`showAbout` 之所以是闭包参数而非引擎方法：About 面板归 `AppDelegate` 所有（`openAboutPanel()` 使用 `orderFrontStandardAboutPanel`，并以统一的版本显示行覆盖 macOS 默认的 "2.2.0 (220)" 拼法）。把它留在 App 层避免了 Core（`ShortcutEngine`）为了一个面板而新增 UI 依赖。由于 `AutomationRouter` 与两个入口都只有一份 switch，"show panel 到底意味着什么"不存在第二份可能漂移的副本。

```mermaid
flowchart TD
    Gurl["GURL 事件<br/>handleGetURL"] --> Parse["AutomationURL.parse<br/>（原始串不入日志）"]
    Script["KanameAutomationCommand<br/>performDefaultImplementation"] --> Lookup["AutomationAction(scriptCommandName:)"]
    Parse -->|nil| LogReject["记录拒绝日志后返回"]
    Parse -->|成功| Funnel["handleAutomation(action, source)"]
    Lookup -->|nil| LogUnknown["记录未知命令日志后返回"]
    Lookup -->|成功| Hop["MainActor.assumeIsolated"] --> Funnel
    Funnel --> Ready{"automationReady?"}
    Ready -->|否| Queue["pendingAutomation.append"]
    Ready -->|是| Perform["performAutomation"]
    Queue -.->|"engine.start() 后<br/>flushPendingAutomation"| Perform
    Perform --> Route["AutomationRouter.perform(engine, openAbout)"]
    Route --> EngineCalls["ShortcutEngine 各 show/toggle/close 方法"]
    Route --> AboutClosure["openAbout 闭包 → AppDelegate.openAboutPanel"]
```

**Section sources**
- [AppDelegate.swift:30-36](file://Kaname/App/AppDelegate.swift#L30-L36)
- [AppDelegate.swift:88-103](file://Kaname/App/AppDelegate.swift#L88-L103)
- [AppDelegate.swift:138-144](file://Kaname/App/AppDelegate.swift#L138-L144)
- [AppDelegate.swift:230-278](file://Kaname/App/AppDelegate.swift#L230-L278)
- [AppDelegate.swift:344-355](file://Kaname/App/AppDelegate.swift#L344-L355)
- [AutomationSupport.swift:34-70](file://Kaname/App/AutomationSupport.swift#L34-L70)
- [ShortcutEngine.swift:1492-1500](file://Kaname/Core/Engine/ShortcutEngine.swift#L1492-L1500)

## 构建路径中的注册项

Kaname 有两条构建路径——Xcode（`xcodebuild`，失败时 `scripts/build_release.sh` 回退到 swiftc）与 swiftc 直构（`scripts/build_swiftc.sh`）——但**共享同一份 [scripts/Info.plist](file://scripts/Info.plist)**。Xcode 目标设置 `INFOPLIST_FILE = scripts/Info.plist` 且保留 `GENERATE_INFOPLIST_FILE = YES`，由 Xcode 把文件内容与生成值合并；这是加入 `CFBundleURLTypes`（字典数组，`INFOPLIST_KEY_*` 只能承载标量）的唯一途径。

与自动化相关的三个键必须与产出的 bundle 保持一致：

| 键 | 值 | 作用 |
| --- | --- | --- |
| `CFBundleURLTypes` | 单项数组：`CFBundleURLSchemes = ["kaname"]`，角色 `Viewer` | 向 LaunchServices 注册 `kaname://` scheme |
| `NSAppleScriptEnabled` | `true` | 启用 Cocoa scripting |
| `OSAScriptingDefinition` | `Kaname.sdef` | 指向 `Contents/Resources/Kaname.sdef` |
| `LSUIElement` | `true` | 代理类应用——也正是 GURL 需手动注册的根因之一 |

sdef 文件的落位方式两条路径不同：Xcode 路径下 `Kaname/` 是 fileSystemSynchronized 组，`Kaname.sdef` 随资源同步进入 bundle；swiftc 回退路径则在 [scripts/build_swiftc.sh](file://scripts/build_swiftc.sh) 中显式 `cp` 到 `Contents/Resources/`，若源文件缺失则直接报错终止（"AppleScript is registered but would be unusable"），防止出现"注册了脚本能力却找不到词典"的半残产物。

**Section sources**
- [Info.plist:1-71](file://scripts/Info.plist#L1-L71)
- [project.pbxproj:51-70](file://Kaname.xcodeproj/project.pbxproj#L51-L70)
- [project.pbxproj:262-263](file://Kaname.xcodeproj/project.pbxproj#L262-L263)
- [build_swiftc.sh:83-91](file://scripts/build_swiftc.sh#L83-L91)
- [build_release.sh:60-75](file://scripts/build_release.sh#L60-L75)

## 测试保障

[Tests/KanameCoreTests/AutomationActionTests.swift](file://Tests/KanameCoreTests/AutomationActionTests.swift) 在纯逻辑目标上锁定上述每一条规则：

- **正例全覆盖**：九个动作各有一条规范 URL，且期望表数量与 `allCases.count` 相等——新增用例而不补 URL 拼写会立刻失败。
- **等价形式**：`kaname:panel`（无 `//`）与 `kaname://panel` 解析一致；scheme 与 host 大小写不敏感。
- **查询忽略而非解析**：`kaname://panel?from=browser&run=rm` 仍等于 `showPanel`；`kaname://settings#conflicts` 仍是 `showSettings`（fragment 不参与）。
- **拒绝类**：异 scheme（含 `kaname2://`）、空 host、未知 host（`quit`、`perform`）、多余尾段（`panel/close`、`settings/conflicts/delete`、`/panel/../quit`）、userinfo 与端口（`panel@evil.example`、`user:pass@panel`、`panel:8080`）、超长串（超过 `maxLength`）、空串与空白串。
- **AppleScript 术语**：九个 `scriptCommandName` 往返一致且互不重复；`"quit"`、`"run menu item"`、空串等未知名被拒。
- **两入口同集合**：`testActionSetMatchesTheDocumentedURLSet` 断言 `allCases.count == 9`，配合前两条测试，使"只在单边存在的动作"无法通过 CI。

**Section sources**
- [AutomationActionTests.swift:1-111](file://Tests/KanameCoreTests/AutomationActionTests.swift#L1-L111)

## 故障排查

结合 README 与实现的已知行为边界：

| 症状 | 原因与处置 |
| --- | --- |
| `osascript` 首次调用弹出系统授权框 | AppleScript 的 Automation 授权属于**发送方**进程（终端等），批准一次即可；宿主策略拒绝时发送方永远调不到 Kaname |
| 面板显示的不是你预期的应用快捷键 | 面板描述的永远是**当时最前台的应用**。从终端触发看到的是终端自己的菜单——先把目标应用带到前台再发请求 |
| URL 发了没反应 | 查看日志：只会看到判定（rejected …）与动作名，不会看到原始 URL。被拒通常是命中白名单某条规则（错误 scheme、userinfo、端口、多余尾段或超长） |
| 冷启动瞬间的 URL 看似丢失 | 实际是被排入 `pendingAutomation`，在 `engine.start()` 完成后按序补放；日志中有 "queued until the engine starts" |
| `showPanel` 没有打开面板 | 前台应用存在弹出菜单/对话框时 `PopupGate` 会拒绝开面板（外部请求的 `ignoringOwnMenu` 恒为 `false`）；或该应用在前台应用排除列表中。两种情况各有 debug 日志说明是哪一道守卫投了反对票 |
| AppleScript 报"未知命令" | 命令名必须与 sdef 完全一致（如 `show panel` 含空格）；`KanameAutomationCommand` 对反查失败的命令名只记警告并返回 `nil` |

**Section sources**
- [AppDelegate.swift:230-266](file://Kaname/App/AppDelegate.swift#L230-L266)
- [ShortcutEngine.swift:1492-1512](file://Kaname/Core/Engine/ShortcutEngine.swift#L1492-L1512)
- [README.md:170-193](file://README.md#L170-L193)

## 小结

外部自动化入口由四层各司其职的结构组成：`AutomationAction`（纯逻辑、可测试的动作真源）、`AutomationURL`（封闭白名单解析器）、`Kaname.sdef` + 单一 `KanameAutomationCommand`（AppleScript 侧的最小胶水）、`AppDelegate` + `AutomationRouter`（接收、排队与到引擎的唯一映射）。动作集合九个字面稳定、无参数、幂等且仅涉及界面呈现；执行菜单项、注入按键、修改设置、导出诊断、重置统计、退出应用被明确排除在外。URL 与 AppleScript 两个入口共享同一枚举与同一路由开关，并由测试锁定"两边必须恰好是同一组九个动作"这一不变量——这是整个设计对抗漂移的关键机制。

[无需来源：本节为全文归纳，不直接分析新的源文件]