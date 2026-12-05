# AppleScript Actions & GURL Scheme Surface

<cite>
**Referenced Files in This Document**
- [Kaname.sdef](file://Kaname/Kaname.sdef)
- [AppDelegate.swift](file://Kaname/App/AppDelegate.swift)
- [AutomationSupport.swift](file://Kaname/App/AutomationSupport.swift)
- [AutomationAction.swift](file://Kaname/Core/Pure/AutomationAction.swift)
- [AutomationActionTests.swift](file://Tests/KanameCoreTests/AutomationActionTests.swift)
</cite>

## Table of Contents
1. [Introduction](#introduction)
2. [Project Structure](#project-structure)
3. [Core Components](#core-components)
4. [Architecture Overview](#architecture-overview)
5. [AppleScript Action Reference](#applescript-action-reference)
6. [GURL Scheme Reference](#gurl-scheme-reference)
7. [Startup and Pending Automation](#startup-and-pending-automation)
8. [Client Integration Patterns](#client-integration-patterns)
9. [Security Considerations](#security-considerations)
10. [Failure Modes](#failure-modes)
11. [Troubleshooting Guide](#troubleshooting-guide)
12. [Conclusion](#conclusion)

## Introduction

Kaname exposes a small, parameter-free automation surface for external callers. The surface has two independent entry points that converge on the same action enum:

1. An AppleScript / Automator verb set declared in `Kaname/Kaname.sdef`.
2. A `kaname://...` URL scheme handled by the app delegate.

Both map to cases of `AutomationAction`, which is the single source of truth for what can be invoked remotely. Every case is presentation-only and idempotent: it opens or toggles a panel, palette, Settings window, Permissions window, or About panel; it does not execute menus, write settings, export files, or perform side effects beyond bringing UI to the foreground. This deliberate boundary exists because neither invocation method has authentication.

The automation surface is intentionally limited, but its inputs come from third-party processes. That is why the URL parser rejects userinfo, passwords, ports, extra path segments, unknown hosts, unrecognised verbs, malformed values, overlong strings, and unrecognized schemes. Unknown commands are logged rather than executed, and cold-launch invocations are queued until the engine has started.

[No sources needed since this section introduces the surface without analyzing specific implementation lines]

## Project Structure

The public automation layer is split across four files:

| File | Responsibility |
| --- | --- |
| `Kaname.sdef` | Declares nine Cocoa-scriptable commands with event class `Knme` and the target Objective-C command class |
| `AutomationAction.swift` | Defines the shared action enum, script-name mapping, and the URL whitelist |
| `AutomationSupport.swift` | Implements the `NSScriptCommand` subclass and the `AutomationRouter` switch |
| `AppDelegate.swift` | Installs the GURL handler, accepts cold-start events, queues them, and coalesces them into one startup sequence |
| `AutomationActionTests.swift` | Verifies every action has a URL spelling, no action is missing from either entry point, and refusals behave as specified |

```mermaid
graph TB
    Client["External Caller<br/>Shortcuts, Terminal, another app"] --> AS["AppleScript Dictionary<br/>Kaname.sdef"]
    Client --> GURL["NSAppleEventManager kAEGetURL"]
    AS --> Cmd["KanameAutomationCommand"]
    GURL --> Delegate["AppDelegate.handleGetURL"]
    Cmd --> Shared["AutomationRouter.perform"]
    Delegate --> Shared
    Shared --> Engine["ShortcutEngine Presentation Methods"]
    Shared --> About["Open standard About panel"]
    Engine --> Windows["Panel, Search Palette, Settings,<br/>Permissions, HUD, Status Item"]
```

**Diagram sources**
- [Kaname.sdef:27-54](file://Kaname/Kaname.sdef#L27-L54)
- [AutomationSupport.swift:1-71](file://Kaname/App/AutomationSupport.swift#L1-L71)
- [AppDelegate.swift:240-284](file://Kaname/App/AppDelegate.swift#L240-L284)
- [AutomationAction.swift:20-117](file://Kaname/Core/Pure/AutomationAction.swift#L20-L117)

**Section sources**
- [Kaname.sdef:1-56](file://Kaname/Kaname.sdef#L1-L56)
- [AutomationAction.swift:1-117](file://Kaname/Core/Pure/AutomationAction.swift#L1-L117)
- [AutomationSupport.swift:1-71](file://Kaname/App/AutomationSupport.swift#L1-L71)
- [AppDelegate.swift:1-408](file://Kaname/App/AppDelegate.swift#L1-L408)

## Core Components

### AutomationAction

`AutomationAction` is a non-isolated, `Sendable` string-backed enum with exactly nine cases. It is pure Foundation and contains no AppKit dependencies so that the URL whitelist can live inside the testable SwiftPM core.

| Case | Script name | Intended effect |
| --- | --- | --- |
| `showPanel` | `show panel` | Open the shortcut hint panel for the frontmost app |
| `togglePanel` | `toggle panel` | Open or close the pinned panel |
| `showSearch` | `show search` | Open the shortcut search palette |
| `toggleSurface` | `toggle surface` | Swap between the hint panel and the search palette |
| `closeSurfaces` | `close surfaces` | Close both visible surfaces |
| `showSettings` | `show settings` | Show the Settings window |
| `showConflicts` | `show conflicts` | Show Settings focused on the Conflicts page |
| `showPermissions` | `show permissions` | Show the Permissions window |
| `showAbout` | `show about` | Show the standard macOS About panel |

`scriptCommandName` returns the Cocoa scripting verb, and `init?(scriptCommandName:)` performs a linear lookup over `allCases`. Both return an optional, failing when the incoming string is empty or not part of the fixed vocabulary. The tests enforce that all cases remain unique, that unknown names reject, and that the total remains nine so that adding a verb without updating the URL dictionary breaks the build.

**Section sources**
- [AutomationAction.swift:20-117](file://Kaname/Core/Pure/AutomationAction.swift#L20-L117)
- [AutomationActionTests.swift:78-111](file://Tests/KanameCoreTests/AutomationActionTests.swift#L78-L111)

### KanameAutomationCommand

`KanameAutomationCommand` is annotated `@objc(KanameAutomationCommand)` and inherits from `NSScriptCommand`. Cocoa scripting locates it through the `<cocoa class="..." />` value in `Kaname.sdef`. Both overrides must be `nonisolated` because the SDK declares them as such even under Swift 6's default MainActor isolation.

`performDefaultImplementation()` reads the resolved command name, converts it to an `AutomationAction`, logs and returns `nil` for unknown commands, and then dispatches to `AppDelegate.handleAutomation(source: "applescript")` on the main actor. The method always returns `nil`, so AppleScript sees a void result rather than a returned string. There is no way for an AppleScript caller to distinguish success from failure through the call result itself.

**Section sources**
- [AutomationSupport.swift:1-37](file://Kaname/App/AutomationSupport.swift#L1-L37)

### AutomationRouter

`AutomationRouter.perform(_:engine:openAbout:)` is the only place where an `AutomationAction` becomes behaviour. `openAbout` is passed as a closure so the router does not depend on `AppDelegate`. Each action calls exactly one engine method:

| Action | Engine method | Effect |
| --- | --- | --- |
| `showPanel` | `activatePanel` | Activates the frontmost panel; `ignoringOwnMenu` stays `false` |
| `togglePanel` | `togglePinnedPanel` | Opens or closes the pinned panel |
| `showSearch` | `showSearch` | Opens the search palette |
| `toggleSurface` | `toggleShortcutSurface` | Toggles between hint panel and search palette |
| `closeSurfaces` | `closeSurfaces` | Closes both panels |
| `showSettings` | `showSettings` | Shows the Settings window |
| `showConflicts` | `showConflicts` | Shows Settings on the Conflicts page |
| `showPermissions` | `showPermissionsWindow` | Shows the Permissions window |
| `showAbout` | Closure bound in `performAutomation` | Displays the standard About panel |

Because the router is the sole dispatcher for both URL and AppleScript paths, the two entry points cannot drift apart unless their shared tests fail.

```mermaid
flowchart TD
    Entry["AutomationAction received"] --> Switch{"Which action?"}
    Switch -->|"showPanel"| Panel["engine.activatePanel()"]
    Switch -->|"togglePanel"| Toggle["engine.togglePinnedPanel()"]
    Switch -->|"showSearch"| Search["engine.showSearch()"]
    Switch -->|"toggleSurface"| Swap["engine.toggleShortcutSurface()"]
    Switch -->|"closeSurfaces"| Close["engine.closeSurfaces()"]
    Switch -->|"showSettings"| Settings["engine.showSettings()"]
    Switch -->|"showConflicts"| Conflicts["engine.showConflicts()"]
    Switch -->|"showPermissions"| Perm["engine.showPermissionsWindow()"]
    Switch -->|"showAbout"| About["open About panel closure"]
    Panel --> Done([No returned value])
    Toggle --> Done
    Search --> Done
    Swap --> Done
    Close --> Done
    Settings --> Done
    Conflicts --> Done
    Perm --> Done
    About --> Done
```

**Diagram sources**
- [AutomationSupport.swift:44-71](file://Kaname/App/AutomationSupport.swift#L44-L71)
- [AutomationAction.swift:20-44](file://Kaname/Core/Pure/AutomationAction.swift#L20-L44)

**Section sources**
- [AutomationSupport.swift:39-71](file://Kaname/App/AutomationSupport.swift#L39-L71)

### AppDelegate GURL and Automation Funnel

`applicationWillFinishLaunching(_:)` registers `handleGetURL(_:withReplyEvent:)` as the handler for `kInternetEventClass` + `kAEGetURL`. Registration happens here rather than relying on `NSApplicationDelegate.application(_:open:)`, which is unreliable for `LSUIElement` apps with custom launch entry points.

`handleGetURL`:

- Extracts the direct object string.
- Rejects overlong or malformed values.
- Parses through `AutomationURL.parse`.
- Logs the rejection reason and discards the raw payload.
- Passes only the validated `AutomationAction` into the shared funnel.

`handleAutomation(_action:source:)` is open to the file-scoped `KanameAutomationCommand`. If `automationReady` is false, the action is appended to `pendingAutomation` and the method returns immediately. Otherwise it calls `performAutomation(action)`.

`performAutomation(_:)` invokes `AutomationRouter.perform` with the current engine and a weakly-captured closure bound to `AppDelegate.openAboutPanel()`.

**Section sources**
- [AppDelegate.swift:106-113](file://Kaname/App/AppDelegate.swift#L106-L113)
- [AppDelegate.swift:240-284](file://Kaname/App/AppDelegate.swift#L240-L284)

## Architecture Overview

The public surface is deliberately shallow. External callers never reach the engine directly through Swift APIs; they go through Cocoa scripting or the Internet event stream, both of which validate through the same enum before invoking the same router.

```mermaid
sequenceDiagram
    participant Caller as "External Process"
    participant AS as "KanameAutomationCommand"
    participant GM as "NSAppleEventManager"
    participant AD as "AppDelegate"
    participant Router as "AutomationRouter"
    participant Eng as "ShortcutEngine"
    participant Win as "AppKit Windows"

    Note over Caller,Guru: AppleScript path
    Caller->>AS: invoke Cocoa scripting verb
    AS->>AD: handleAutomation(source: "applescript")
    AD->>Router: perform(action, engine, openAbout)
    Router->>Eng: activatePanel / togglePinnedPanel / showSearch ...
    Eng->>Win: bring panel or window forward

    Note over Caller,Guru: GURL path
    Caller->>GM: send kAEGetURL
    GM->>AD: handleGetURL(event, reply)
    AD->>AD: AutomationURL.parse(url)
    AD->>Router: perform(action, engine, openAbout)
    Router->>Eng: same engine methods as AppleScript
    Eng->>Win: same UI effect
```

**Diagram sources**
- [Kaname.sdef:33-53](file://Kaname/Kaname.sdef#L33-L53)
- [AutomationSupport.swift:14-37](file://Kaname/App/AutomationSupport.swift#L14-L37)
- [AppDelegate.swift:240-284](file://Kaname/App/AppDelegate.swift#L240-L284)
- [AutomationAction.swift:46-117](file://Kaname/Core/Pure/AutomationAction.swift#L46-L117)

## AppleScript Action Reference

All nine actions share identical calling conventions.

### Invocation shape

Every command takes no positional parameters and produces no useful return value. Cocoa scripting resolves the verb to `KanameAutomationCommand`, whose `performDefaultImplementation()` always returns `nil`. Therefore:

| Aspect | Behaviour |
| --- | --- |
| Parameters | None accepted or validated |
| Return value | Always `nil` |
| Error propagation | No exception type; failures appear as ignored invocations and diagnostics entries |
| Rejected commands | Unknown verb names produce a warning log and `nil`; there is no throw |
| Availability constraint | Valid, but deferred while the application is starting |

### Parameter table

| Command | sdef code | Type constraint | Optional argument defaults | Returns | Notes |
| --- | --- | --- | --- | --- | --- |
| `show panel` | `KnmeShPn` | String verb name only | None | `nil` | Opens the hint panel for the frontmost app |
| `toggle panel` | `KnmeTgPn` | String verb name only | None | `nil` | Idempotent open/close |
| `show search` | `KnmeShSr` | String verb name only | None | `nil` | Opens the search palette |
| `toggle surface` | `KnmeTgSf` | String verb name only | None | `nil` | Swaps between panel and search palette |
| `close surfaces` | `KnmeClSf` | String verb name only | None | `nil` | Closes both visible overlays |
| `show settings` | `KnmeShSt` | String verb name only | None | `nil` | Brings up the Settings window |
| `show conflicts` | `KnmeShCf` | String verb name only | None | `nil` | Opens Settings at the Conflicts page |
| `show permissions` | `KnmeShPm` | String verb name only | None | `nil` | Opens the Permissions window |
| `show about` | `KnmeShAb` | String verb name only | None | `nil` | Uses the standard macOS About panel; version comes from the bundle, not a command argument |

### Return conventions summary

| Concern | Value |
| --- | --- |
| Successful action | `nil`, action performed after router execution |
| Unknown verb | `nil`, plus `"automation: rejected unknown AppleScript command"` diagnostic |
| App not yet ready | `nil`, action enqueued for later flush |
| Accessibility denial | `nil`, visible denial may occur inside the relevant UI flow but the command itself does not raise a distinct value |

### Cold-launch behaviour

If a command arrives during launch, `handleAutomation` sets `automationReady = false` temporarily and stores the action. After `engine.start()` finishes and `flushPendingAutomation()` runs once, the stored commands replay in arrival order. Because the queue is captured and cleared atomically inside the flush step, repeated concurrent cold invocations do not duplicate work beyond what the queue naturally preserves.

**Section sources**
- [Kaname.sdef:33-53](file://Kaname/Kaname.sdef#L33-L53)
- [AutomationSupport.swift:1-37](file://Kaname/App/AutomationSupport.swift#L1-L37)
- [AppDelegate.swift:250-284](file://Kaname/App/AppDelegate.swift#L250-L284)

## GURL Scheme Reference

### Accepted URL forms

The URL parser operates on normalized, lowercased path segments. Host and leading slashes are treated together so both `kaname://panel` and `kaname:panel` resolve identically. Query strings and fragments are never interpreted.

| URL | Resolved action |
| --- | --- |
| `kaname://panel` | `showPanel` |
| `kaname:panel` | `showPanel` |
| `KANAME://PANEL` | `showPanel` |
| `kaname://toggle-panel` | `togglePanel` |
| `kaname://search` | `showSearch` |
| `kaname://toggle-surface` | `toggleSurface` |
| `kaname://close` | `closeSurfaces` |
| `kaname://settings` | `showSettings` |
| `kaname://settings/conflicts` | `showConflicts` |
| `kaname://permissions` | `showPermissions` |
| `kaname://about` | `showAbout` |
| `kaname://panel?from=browser` | `showPanel`, query ignored |
| `kaname://settings#conflicts` | `showSettings`, fragment ignored |

### Parser rules

| Rule | Consequence |
| --- | --- |
| Scheme must equal `kaname` | `https://`, `file:///`, `kaname2://`, missing scheme, or lowercase variations of the whole URL reject the input |
| Absolute URL length must be ≤ 256 bytes | Overlength URLs are discarded before parsing |
| User info and password must be absent | `kaname://panel@evil.example` and similar authority spoofing are refused |
| Port must be absent | Prevents confusing authority indirection through numeric sockets |
| Extra path segments are rejected except the explicit `settings/conflicts` pair | `kaname://panel/close` is refused; `kaname://settings/conflicts/x` is also refused |
| Trailing slashes are stripped before segment matching | Normalizes `kaname://settings/` without introducing an empty first segment |
| Empty or unparseable URLs reject | Invalid percent-encoding and blank text do not crash the resolver |

### Parameter schema for URL-based automation

Unlike normal URL handlers, these URLs accept **no effective runtime arguments**. Security depends on the closed whitelist rather than on validating a named parameter field.

| Concept | Value |
| --- | --- |
| Scheme | `kaname` |
| Authority slashes | Optional; host-less form still maps to the same actions |
| Path segments | One or two allowed values per verb group |
| Query string | Present in the URL, but ignored by design |
| Fragment | Present in the URL, but ignored by design |
| User, password, port | Must be missing |
| Returned value | None; the delegate passes only the verified `AutomationAction` forward |

### Behavior compared with AppleScript

| Dimension | AppleScript | `kaname://` URL |
| --- | --- | --- |
| Entry point | Cocoa scripting verb | Internet event class and ID |
| Validation | `scriptCommandName` lookup | `AutomationURL.parse` |
| Dispatch target | Same `handleAutomation` funnel | Same `handleAutomation` funnel |
| Diagnostic tag | `source: "applescript"` | `source: "url"` |
| Cold-launch handling | Enqueue if pending | Enqueue if pending |
| Unknown input | Unknown verb warning | Unrecognised URL warning |
| Authentication | Automation permission required | None; trust is bounded to the whitelist |
| Result channel | `nil` | None; the delegate does not fill the reply descriptor |

**Section sources**
- [AutomationAction.swift:46-117](file://Kaname/Core/Pure/AutomationAction.swift#L46-L117)
- [AutomationActionTests.swift:5-77](file://Tests/KanameCoreTests/AutomationActionTests.swift#L5-L77)
- [AppDelegate.swift:240-284](file://Kaname/App/AppDelegate.swift#L240-L284)

## Startup and Pending Automation

Cold-launch ordering matters because LaunchServices can deliver a GURL event during process initialization, before windows exist. Rather than drop the request or access lazily constructed UI, `AppDelegate` installs the URL handler during `applicationWillFinishLaunching(_:)`, continues normal bootstrap, starts the engine, and then flushes the pending queue exactly once.

```mermaid
flowchart TD
    Start(["Process begins"]) --> Install["Install kAEGetURL handler"]
    Install --> Bootstrap["Create stores, configure diagnostics, install crash reporting"]
    Bootstrap --> SingleGuard["Ensure single instance"]
    SingleGuard --> HeadlessCheck{"Self-test or export mode?"}
    HeadlessCheck -->|Yes| HeadlessExit["Perform headless task and terminate"]
    HeadlessCheck -->|No| EngineStart["engine.start()"]
    EngineStart --> TriggerTip["Show trigger tip"]
    TriggerTip --> Flush{"Any pending automation?"}
    Flush -->|No| Ready([automationReady = true])
    Flush -->|Yes| Replay["Mark ready, copy queue, remove old references, replay in order"]
    Replay --> Ready
    Ready --> StatusItem["Install status item, menu bar, dock icon observer"]
```

**Diagram sources**
- [AppDelegate.swift:106-113](file://Kaname/App/AppDelegate.swift#L106-L113)
- [AppDelegate.swift:115-150](file://Kaname/App/AppDelegate.swift#L115-L150)
- [AppDelegate.swift:257-274](file://Kaname/App/AppDelegate.swift#L257-L274)

The coalescing model is simpler than a debounced batch reducer: every pre-ready invocation is appended to `pendingAutomation` and replayed sequentially at startup completion. The array is copied to a local variable before clearing, so the original retained reference escapes destruction while the loop runs. If no action was received, the clear leaves an empty collection.

**Section sources**
- [AppDelegate.swift:34-35](file://Kaname/App/AppDelegate.swift#L34-L35)
- [AppDelegate.swift:106-150](file://Kaname/App/AppDelegate.swift#L106-L150)
- [AppDelegate.swift:257-274](file://Kaname/App/AppDelegate.swift#L257-L274)

## Client Integration Patterns

Use these patterns only with whitelisted actions. Do not attempt to pass executable content through query strings or fragment identifiers; those parts are ignored by the URL parser and should be considered dead input.

### NSAppleScript invocation

An AppleScript caller invokes any of the nine verbs through the `Kaname Suite` subject. The correct subject name comes from `Kaname.sdef`'s Standard Suite inheritance, so tools like Shortcuts or Terminal locate the application by bundle identifier. Every verb accepts no arguments and returns `nil`. The practical return-value check is therefore absence of an exception thrown by the system scripting bridge, combined with diagnostics verification rather than programmatic confirmation of UI state.

### Bundle-path style automation from Swift

A native Swift client may use `Bundle.main.bundlePath` to obtain the Kaname app bundle directory, construct `nsurl-execute-url` options or `LSOpenURLsWithRole`-style invocation targets, or rely on `NSWorkspace.shared.open(URL)`. For a URL scheme caller, compose `URL(string:)` with one of the accepted `kaname://...` forms and pass the result to an Open URL API. The URL itself must never contain user-controlled command suffixes; prefer a small static list of permitted mappings.

### Automator shell wrappers

An Automator Run Shell Script action can call `osascript -e '...'` for AppleScript verbs or `open "kaname://..."` for URL-style invocation. Keep the wrapper minimal and static so the only dynamic input is whether the action appears, not what it contains.

### Bash one-liners

| Goal | Example pattern |
| --- | --- |
| Show the panel | Use `open kaname://panel` |
| Toggle the panel | Use `open kaname://toggle-panel` |
| Open search | Use `open kaname://search` |
| Toggle surface | Use `open kaname://toggle-surface` |
| Close surfaces | Use `open kaname://close` |
| Open Settings | Use `open kaname://settings` |
| Open Conflicts | Use `open kaname://settings/conflicts` |
| Open Permissions | Use `open kaname://permissions` |
| Open About | Use `open kaname://about` |
| Enumerate bindings | This surface cannot enumerate bindings; use Kaname's exported diagnostics or settings store instead |
| Check visibility | No direct query exists; verify the owning window or panel state through diagnostics or recorded session data rather than automation |

None of these one-lines authenticate the caller. Any process that can call `openURL` or inject a KDEvent with Internet event class and `kAEGetURL` can supply the same whitelisted payload. That is why the whitelist is closed and parameterless.

**Section sources**
- [AutomationAction.swift:46-117](file://Kaname/Core/Pure/AutomationAction.swift#L46-L117)
- [AppDelegate.swift:240-284](file://Kaname/App/AppDelegate.swift#L240-L284)

## Security Considerations

### Arbitrary URL invocation

A URL has no authentication. The design response is a closed grammar:

- Only the `kaname` scheme is accepted.
- Only known path keys are recognized.
- Only exact or explicitly permitted subpaths match.
- UserInfo, password, and port are rejected.
- Extra trailing segments make matches fail.
- Maximum raw URL length is 256 characters.
- Unknown inputs produce a warning diagnostic rather than executing anything.

The `settings/conflicts` case permits exactly one additional segment. Anything longer, shorter, or differently named is rejected.

### Third-party configuration parsing

Clients should not parse untrusted config documents and splice them into URLs. Acceptable configuration should be a small static list of action names mapped to safe literal URLs. If a launcher adds new behaviours in the future, those must become explicit `AutomationAction` cases, and the matching test will fail until every entry point is updated together.

### Automation permission requirement

AppleScript exposure is gated by macOS Automation permission, not by the URL scheme. Anyone who can programmatically issue the same Internet event or run AppleScript without Automation permission will see the same restricted verb set — but the guard is against arbitrary automation privilege escalation, not general network-style access control. Treat the URL scheme as convenient automation rather than a secure IPC endpoint.

### Diagnostics input boundaries

The raw GURL string is never logged. Only the parsed action raw value and generic rejection messages appear in diagnostics, protecting sensitive URL contents. Unknown or malformed events log rejection reasons without copying the full untrusted payload.

**Section sources**
- [Kaname.sdef:10-24](file://Kaname/Kaname.sdef#L10-L24)
- [AutomationAction.swift:46-117](file://Kaname/Core/Pure/AutomationAction.swift#L46-L117)
- [AppDelegate.swift:240-259](file://Kaname/App/AppDelegate.swift#L240-L259)
- [AutomationActionTests.swift:37-77](file://Tests/KanameCoreTests/AutomationActionTests.swift#L37-L77)

## Failure Modes

| Condition | Observable outcome | Recovery |
| --- | --- | --- |
| Unknown AppleScript verb | Command returns `nil`; warning log records the rejected command name | Verify the verb spelling against `Kaname.sdef` |
| Unknown or invalid `kaname://` URL | Request discarded; warning log states that the URL was unrecognised | Use one of the documented URL forms |
| Overlong URL | Rejects before parsing | Keep URLs short and free of injected data |
| URL contains userinfo, password, or port | Rejects silently | Remove `user:password@host` and `:port` |
| Extra segments after an accepted verb | Rejects silently | Ensure no trailing path beyond `settings/conflicts` |
| Query or fragment present | Ignored; action still executes | Do not rely on them for configuration |
| App not yet launched | Request queued | The same action replays once startup completes |
| Second process already running | Existing instance activated; second instance terminates | Wait for the existing instance and retry if necessary | |
| Accessibility denied | Panel or search may refuse to appear | Direct the user to Privacy & Security → Automation | |
| System Events denied | Accessibility enumeration fails | Grant Kaname permission to Monitor your input | |
| Malformed URL input | Parser throws nil or refuses decoding | Validate URLs statically | |

Cold-launch deferral does not mean “the command failed.” It means the action was stored and replayed after `automationReady` became true. If an automation script observes nothing immediately after launching Kaname, the safest next step is to inspect startup diagnostics rather than retry automatically.

**Section sources**
- [AutomationSupport.swift:14-37](file://Kaname/App/AutomationSupport.swift#L14-L37)
- [AppDelegate.swift:257-274](file://Kaname/App/AppDelegate.swift#L257-L274)
- [AutomationAction.swift:46-117](file://Kaname/Core/Pure/AutomationAction.swift#L46-L117)

## Troubleshooting Guide

### Confirm the app is reachable

1. Determine the installed bundle path rather than depending on `$PATH` scripts that may select an older location.
2. Test a known-safe URL like `kaname://about`. The About panel exists specifically because it is unlikely to be blocked by panel restrictions.
3. If no panel responds, try `show settings`; the Settings window provides diagnostics output even when overlay behavior is restricted.

### Inspect automation decisions

Look for the following diagnostic categories in Kaname's logs:

| Log signal | Meaning |
| --- | --- |
| `automation: URL handler installed` | GURL registration occurred before launch handlers finished |
| `automation: applescript -> <action>` | AppleScript verb reached the shared router |
| `automation: url -> <action>` | Whitelist-valid URL reached the shared router |
| `automation: rejected unknown AppleScript command` | Cocoa scripting resolved a name, but the enum did not recognize it |
| `automation: rejected malformed or oversized GURL event` | Event string was unusable or exceeded 256 characters |
| `automation: rejected unrecognised kaname URL` | Scheme, host/path, userinfo, port, or verb was not authorized |

### Verify cold-launch ordering

If a cold-invoked URL appears lost:

1. Capture diagnostics while reproducing the exact launch sequence.
2. Confirm the GURL handler line precedes engine start.
3. Confirm `automationReady` transitions from false to true only once.
4. Confirm `flushPendingAutomation` copies, clears, and replays without re-entering the queue.
5. If the app is already running, avoid restarting solely to observe queue replay; the running instance will enqueue instead.

### Check OS accessibility authorizations

The automation API itself does not require Accessibility, but the panel, search palette, and most menu inspection depend on it. Typical checks are:

- System Settings → Privacy & Security → Automation → Kaname.
- System Settings → Privacy & Security → Accessibility → Kaname.
- Whether the invoker requires Accessibility too, especially when a helper app launches the automation chain.

When Accessibility is missing, some requests succeed at the automation layer but produce no visible surface. Prefer a settings or About invocation first to prove reachability, then investigate input monitoring separately.

### Validate client URL composition

Run a static assertion or unit test covering every supported form before shipping the launcher. The repository already verifies:

- All nine actions have known URL spellings.
- `kaname:` without `//` still matches.
- Scheme and host are case-insensitive.
- Query strings are ignored, not parsed.
- Other schemes, unknown hosts, extra segments, userinfo, ports, overlong payloads, and malformed strings are rejected.

Adopt the same test discipline for custom launchers that build `kaname://` values dynamically.

**Section sources**
- [AppDelegate.swift:106-113](file://Kaname/App/AppDelegate.swift#L106-L113)
- [AppDelegate.swift:240-284](file://Kaname/App/AppDelegate.swift#L240-L284)
- [AutomationActionTests.swift:5-77](file://Tests/KanameCoreTests/AutomationActionTests.swift#L5-L77)

## Conclusion

Kaname's external automation surface consists of nine parameterless presentation actions exposed by two independent channels that converge on a single enum and router. AppleScript derives verbs from `Kaname.sdef`; URLs are derived from a closed whitelist in `AutomationURL`. Both routes validate input strictly, discard untrusted payloads from logs, defer pre-ready calls until startup finishes, and execute identical engine behaviour.

The practical integration rule is strict simplicity: invoke only the documented verbs, compose only whitelisted URLs, treat all invocations as potentially arriving before the app is ready, and verify reachability through diagnostics rather than assuming successful UI display. The tests, documentation comments, and parser guards together make that contract easier to maintain than a loose parameterful interface would.

[No sources needed since this section summarizes findings without adding new analysis]