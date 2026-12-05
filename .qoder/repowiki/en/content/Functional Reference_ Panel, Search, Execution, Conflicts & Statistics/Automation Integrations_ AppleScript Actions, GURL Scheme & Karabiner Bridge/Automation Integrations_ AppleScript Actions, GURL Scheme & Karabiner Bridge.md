# Automation Integrations: AppleScript Actions, GURL Scheme & Karabiner Bridge

<cite>
**Referenced Files in This Document**
- [Kaname.sdef](file://Kaname/Kaname.sdef)
- [AutomationSupport.swift](file://Kaname/App/AutomationSupport.swift)
- [AppDelegate.swift](file://Kaname/App/AppDelegate.swift)
- [AutomationAction.swift](file://Kameleon/Core/Pure/AutomationAction.swift)
- [KarabinerBridge.swift](file://Kameleon/Core/Services/KarabinerBridge.swift)
- [KarabinerPanelSignal.swift](file://Kameleon/Core/Pure/KarabinerPanelSignal.swift)
- [SkhdScanner.swift](file://Kameleon/Core/Pure/SkhdScanner.swift)
- [KeyboardMaestroScanner.swift](file://Kameleon/Core/Pure/KeyboardMaestroScanner.swift)
- [BetterTouchToolScanner.swift](file://Kameleon/Core/Pure/BetterTouchToolScanner.swift)
- [HammerspoonScanner.swift](file://Kameleon/Core/Pure/HammerspoonScanner.swift)
- [AlfredScanner.swift](file://Kameleon/Core/Pure/AlfredScanner.swift)
- [ConfigFileScanner.swift](file://Kameleon/Core/Pure/ConfigFileScanner.swift)
- [v2.3.6 release notes](file://docs/en/releases/v2.3.6.md)
</cite>

## Table of Contents
1. [Introduction](#introduction)
2. [Project Structure](#project-structure)
3. [Core Components](#core-components)
4. [Architecture Overview](#architecture-overview)
5. [Detailed Component Analysis](#detailed-component-analysis)
6. [Dependency Analysis](#dependency-analysis)
7. [Performance Considerations](#performance-considerations)
8. [Troubleshooting Guide](#troubleshooting-guide)
9. [Conclusion](#conclusion)

## Introduction
This document describes every external automation surface exposed by the Kaname application and how clients can invoke them safely. It covers three integration channels:

- AppleScript / Automator verbs declared in `Kaname.sdef`, dispatched by a single command class into one action enum.
- The `kaname://` URL scheme parsed by the same whitelist-backed parser used by AppleScript, so there is no divergence between entry points.
- The Karabiner bridge variable handshake (`karabiner_cli --set-variables kaname_panel=1|0`) and the signal that reports current panel visibility.
- External configuration scanners (Skhd, Keyboard Maestro, BetterTouchTool, Hammerspoon, Alfred) that contribute read-only binding rows to conflict analysis.

The surface is deliberately restricted: every accepted action is parameterless, presentation-only, and idempotent. There is no authentication on URL invocation, and AppleScript verbs are reachable from any process granted Accessibility or Automation permission, so no action executes arbitrary menu items, writes settings, exports files, or resets data.

## Project Structure
The automation-related code is split across three layers:

- **Entry point and dispatch**: `AutomationSupport.swift` declares the Cocoa scripting command class and routes each action to the engine; `Kaname.sdef` supplies the verb-to-class mapping. `AppDelegate.swift` installs the URL handler, receives both URL and AppleScript invocations, queues them until the engine is initialized, and passes a source string distinguishing `"applescript"` from `"url"`.
- **Shared protocol type**: `AutomationAction.swift` defines the single enum both AppleScript and the URL parser resolve into, plus the `kaname://` parsing rules and whitelist.
- **Bridge signals and scanners**: `KarabinerBridge.swift` owns the `karabiner_cli` transport, `KarabinerPanelSignal.swift` exposes the desired variable value and a cached view of current visibility; the scanner family reads third-party config metadata and emits `ConfigBinding` rows.

```mermaid
graph TB
    subgraph "External Clients"
        AS["AppleScript / Automator"]
        Browser["Any app with URL handler"]
        Karabiner["karabiner_cli"]
        ThirdParty["Skhd / Keyboard Maestro / BTT / Hammerspoon / Alfred"]
    end

    subgraph "Kaname Entry Points"
        SDEF["Kaname.sdef"]
        Cmd["KanameAutomationCommand"]
        AppDelegate["AppDelegate<br/>GURL + handleAutomation"]
        Parser["AutomationURL.parse"]
    end

    subgraph "Core Protocol"
        Action["AutomationAction"]
    end

    subgraph "Engine Integration"
        Engine["ShortcutEngine"]
    end

    subgraph "Bridge and Scanners"
        Signal["KarabinerPanelSignal"]
        Bridge["KarabinerBridge"]
        Skhd["SkhdScanner"]
        KM["KeyboardMaestroScanner"]
        BTT["BetterTouchToolScanner"]
        HS["HammerspoonScanner"]
        Alfred["AlfredScanner"]
    end

    AS --> SDEF --> Cmd --> AppDelegate
    Browser --> AppDelegate
    Parser --> Action
    Cmd --> Action
    Action --> AppDelegate
    AppDelegate --> Engine
    Bridge --> Signal
    Engine --> Bridge
    Skhd --> Engine
    KM --> Engine
    BTT --> Engine
    HS --> Engine
    Alfred --> Engine
```

**Diagram sources**
- [AutomationSupport.swift:1-71](file://Kameleon/App/AutomationSupport.swift#L1-L71)
- [AutomationAction.swift:1-117](file://Kameleon/Core/Pure/AutomationAction.swift#L1-L117)
- [KarabinerBridge.swift:1-177](file://Kameleon/Core/Services/KarabinerBridge.swift#L1-L177)

**Section sources**
- [AutomationSupport.swift:1-71](file://Kameleon/App/AutomationSupport.swift#L1-L71)
- [AutomationAction.swift:1-117](file://Kameleon/Core/Pure/AutomationAction.swift#L1-L117)

## Core Components

### AutomationAction
`AutomationAction` is the single, protocol-like value type through which all external automation flows. It is pure Foundation, explicitly `nonisolated`, and implements `CaseIterable` and `Sendable`. Each case maps to an `NSScriptCommandDescription.commandName` string so that one script command class serves all nine verbs.

| Case | Script name | Meaning |
|---|---|---|
| `showPanel` | `show panel` | Open the shortcut hint panel for the frontmost app. |
| `togglePanel` | `toggle panel` | Open the panel, or close it if already visible. |
| `showSearch` | `show search` | Open the shortcut search palette. |
| `toggleSurface` | `toggle surface` | Swap between the hint panel and the search palette. |
| `closeSurfaces` | `close surfaces` | Close both the hint panel and the search palette. |
| `showSettings` | `show settings` | Open the Settings window. |
| `showConflicts` | `show conflicts` | Open Settings on the Conflicts page. |
| `showPermissions` | `show permissions` | Open the Permissions window. |
| `showAbout` | `show about` | Open the standard About panel. |

`scriptCommandName` provides the lookup key, and the failable initializer rejects names not present in `allCases`. Because the initializer scans all cases, complexity is O(n) over the number of actions (nine), which is negligible and preferable to maintaining a secondary registry.

**Return conventions**
- Initializers return `nil` for unknown verb names rather than throwing. Callers interpret `nil` as "not recognized" instead of crashing.
- No case returns computed data; all cases are fire-and-forget operations, which matches the unauthenticated, reply-free nature of the entry points.

```mermaid
classDiagram
    class AutomationAction {
        <<enum>>
        +showPanel
        +togglePanel
        +showSearch
        +toggleSurface
        +closeSurfaces
        +showSettings
        +showConflicts
        +showPermissions
        +showAbout
        +scriptCommandName() String
        +init(scriptCommandName: String) AutomationAction?
    }

    class AutomationURL {
        <<enum>>
        +scheme: String
        +maxLength: Int
        +parse(url: URL) AutomationAction?
        +normalizedPath(raw: String) String
    }

    AutomationURL --> AutomationAction : "parses into"
```

**Diagram sources**
- [AutomationAction.swift:1-117](file://Kameleon/Core/Pure/AutomationAction.swift#L1-L117)

**Section sources**
- [AutomationAction.swift:1-117](file://Kameleon/Core/Pure/AutomationAction.swift#L1-L117)

### AutomationURL parser
`AutomationURL.parse(_:)` enforces a closed whitelist:

- Absolute string length bounded to 256 characters before expensive component parsing.
- Scheme must match the canonical `kaname` value when lowercased.
- Userinfo, password, and port segments are rejected — this closes spoofed-authority forms such as `kaname://panel@elsewhere`.
- Host and path are normalized into a segment list so launcher variants that drop authority slashes resolve identically.
- Trailing segments are preserved as `rest` instead of being stripped, so `settings/conflicts/x` does not accidentally match `settings/conflicts`.
- Query strings are ignored because there are no parameters; future commands must be added explicitly.

| Key | Allowed suffixes | Mapped action |
|---|---|---|
| `panel` | none | `showPanel` |
| `toggle-panel` | none | `togglePanel` |
| `search` | none | `showSearch` |
| `toggle-surface` | none | `toggleSurface` |
| `close` | none | `closeSurfaces` |
| `settings` | `""` | `showSettings` |
| `settings` | `conflicts` | `showConflicts` |
| `permissions` | none | `showPermissions` |
| `about` | none | `showAbout` |
| anything else | any | `nil` |

Unrecognized inputs return `nil`; the caller logs the refusal rather than crashing. Complexity is dominated by string splitting and a linear scan of the initial host/path segment list — constant relative to the bounded input size.

**Security considerations**
- No userinfo/password/port acceptance prevents simple authority impersonation.
- Bounded absolute-string length limits log-bombing and memory pressure from malicious URLs.
- No query interpretation guarantees a parameterless surface until one is explicitly wired up here.

**Section sources**
- [AutomationAction.swift:1-117](file://Kameleon/Core/Pure/AutomationAction.swift#L1-L117)

### AppleScript command class and routing
`KanameAutomationCommand` is the sole Cocoa scripting handler for all nine verbs declared in `Kaname.sdef`. It overrides the non-isolated `performDefaultImplementation()` hook because the App target defaults to `MainActor` isolation. The implementation:

1. Reads `commandDescription.commandName`.
2. Looks up an `AutomationAction` via the failable initializer.
3. Logs a warning and returns `nil` if the verb is unknown.
4. Hops to the main actor and forwards to `AppDelegate.handleAutomation(_:source:)` with source `"applescript"`.
5. Returns `nil`, meaning no scriptable result object is produced.

`AutomationRouter.perform(_:engine:openAbout:)` contains the only place where the nine actions are mapped to engine calls. `openAbout` is passed as a closure because the About UI lives on `AppDelegate`, keeping the router free of AppKit dependencies. `showPanel` intentionally leaves `ignoringOwnMenu` off so an externally triggered request cannot cover an existing popup belonging to another application; that exception is reserved for the status-menu toggle.

```mermaid
sequenceDiagram
    participant Client as "Client Process"
    participant Script as "KanameAutomationCommand"
    participant Router as "AutomationRouter"
    participant App as "AppDelegate"
    participant Engine as "ShortcutEngine"

    Client->>Script: NSScriptCommandDescription("show panel")
    Script->>Script: scriptCommandName()
    Script->>Router: perform(.showPanel, ...)
    Router->>App: handleAutomation(.showPanel, "applescript")
    App->>Engine: activatePanel()
    Engine-->>App: done
    App-->>Client: nil (no result)
```

**Diagram sources**
- [AutomationSupport.swift:1-71](file://Kameleon/App/AutomationSupport.swift#L1-L71)

**Section sources**
- [AutomationSupport.swift:1-71](file://Kameleon/App/AutomationSupport.swift#L1-L71)

### AppDelegate cold-launch handling
`AppDelegate.applicationWillFinishLaunching` registers the `kaname:` URL handler and records whether automation has become ready. When `handleAutomation(action, source:)` receives either `"applescript"` or `"url"`, it first logs the incoming action and origin, then guards on an `automationReady` flag. A call arriving while normal launch is still initializing is queued until the engine finishes starting rather than being dropped, which matters because an automation request can arrive before the shortcut engine that answers it is live. The delegate and engine are obtained at invocation time instead of through a stale captured reference, preventing a nil crash when launch order differs from expectation. Cold-launch support therefore applies uniformly to AppleScript and `kaname://` callers; what distinguishes them is the `source` string used in diagnostics, which makes it possible to tell whether a given action came from a trusted script context or from a browser shell-invoked URL.

**Section sources**
- [AutomationSupport.swift:1-71](file://Kameleon/App/AutomationSupport.swift#L1-L71)
- [AppDelegate.swift:97-290](file://Kameleon/App/AppDelegate.swift#L97-L290)

## Architecture Overview
The automation architecture is a narrow funnel: two heterogeneous external entry points collapse into one typed enum, then into one switch. This eliminates duplicate behavior between AppleScript and the URL scheme and makes the permitted surface easy to audit.

```mermaid
graph LR
    A["AppleScript sdef<br/>Kaname.sdef"] --> C["KanameAutomationCommand"]
    B["kaname:// URLs"] --> P["AutomationURL.parse"]
    C --> E["AutomationAction"]
    P --> E
    E --> R["AppDelegate.handleAutomation"]
    R --> X["ShortcutEngine surface methods"]
    X --> V["Visible UI surfaces"]
```

**Diagram sources**
- [AutomationAction.swift:1-117](file://Kameleon/Core/Pure/AutomationAction.swift#L1-L117)
- [AutomationSupport.swift:1-71](file://Kameleon/App/AutomationSupport.swift#L1-L71)

## Detailed Component Analysis

### AppleScript verbs defined in Kaname.sdef
Each verb is declared with its own four-character event code chosen in mixed case to avoid collisions with Apple's reserved lower-case codes. All share `KanameAutomationCommand` via `<cocoa class="..."/>`.

| Verb | Event code | Effect on client |
|---|---|---|
| `show panel` | `KnmeShPn` | Shows the hint panel for the frontmost application. |
| `toggle panel` | `KnmeTgPn` | Opens or closes the panel depending on current visibility. |
| `show search` | `KnmeShSr` | Opens the search palette. |
| `toggle surface` | `KnmeTgSf` | Switches between hint panel and search palette. |
| `close surfaces` | `KnmeClSf` | Closes both overlay surfaces. |
| `show settings` | `KnmeShSt` | Opens Settings. |
| `show conflicts` | `KnmeShCf` | Opens Settings and navigates to Conflicts. |
| `show permissions` | `KnmeShPm` | Opens the Permissions window. |
| `show about` | `KnmeShAb` | Opens the system-style About panel. |

**Return conventions**: scripts receive no meaningful result value. On an unrecognized verb, the command logs a diagnostic warning and returns `nil`, so AppleScript consumers should test the returned value rather than assuming success.

```mermaid
flowchart TD
    Start(["AppleScript verb arrives"]) --> Read["Read NSScriptCommandDescription.commandName"]
    Read --> Lookup{"AutomationAction exists?"}
    Lookup -->|Yes| Route["Dispatch to AppDelegate.handleAutomation"]
    Lookup -->|No| Warn["Log rejection warning"]
    Warn --> ReturnNil(["Return nil to script"])
    Route -> Result(["UI action performed"])
    Result --> ReturnNil
```

**Diagram sources**
- [AutomationSupport.swift:1-71](file://Kameleon/App/AutomationSupport.swift#L1-L71)

**Section sources**
- [Kaname.sdef](file://Kameleon/Kaname.sdef)
- [AutomationSupport.swift:1-71](file://Kameleon/App/AutomationSupport.swift#L1-L71)

### GURL scheme handler and unified dispatch
`AppDelegate.applicationWillFinishLaunching` installs a handler for the `kaname:` scheme, so the same `AutomationAction` enum produced by `AutomationURL.parse(_:)` reaches `AppDelegate.handleAutomation(action, source: "url")` alongside AppleScript. Unknown hosts, extra segments, userinfo, passwords, ports, and over-length strings all produce `nil` instead of performing an action. The decision tree for allowed keys is fixed and closed: adding a new action requires editing the explicit switch cases and, separately, the `sdef` declaration when a scriptable verb is desired.

| Input shape | Outcome |
|---|---|
| Untrusted URL shorter than 256 bytes but invalid scheme | `nil` |
| URL containing userinfo or port | `nil` |
| `kaname://panel` | `.showPanel` |
| `kaname://toggle-panel` | `.togglePanel` |
| `kaname://search` | `.showSearch` |
| `kaname://toggle-surface` | `.toggleSurface` |
| `kaname://close` | `.closeSurfaces` |
| `kaname://settings/conflicts` | `.showConflicts` |
| Any other known key with unexpected trailing text | `nil` |
| Anything else | `nil` |

Because Apple events require Automation permission for the calling process while these URL actions need none, a missing grant appears as a TCC error such as `-10004` for the script form and a silent `nil` result only after the URL parser has failed downstream — always distinguish the two when debugging a refused invocation.

**Section sources**
- [AutomationAction.swift:1-117](file://Kameleon/Core/Pure/AutomationAction.swift#L1-L117)
- [AutomationSupport.swift:1-71](file://Kameleon/App/AutomationSupport.swift#L1-L71)
- [AppDelegate.swift:97-290](file://Kameleon/App/AppDelegate.swift#L97-L290)

### Karabiner bridge handshake and visibility signal
The bridge is a dedicated Swift layer owning the `karabiner_cli` child process, distinct from the `KarabinerPanelSignal` value type it derives its payload from. The documented flow is:

1. An upstream consumer computes the desired variable state using `KarabinerPanelSignal.desiredState(panelIsVisible:isEnabled:)` — the current `kaname_panel` value is `1` only while the panel is visible *and* the bridge is enabled, and `0` otherwise.
2. `KarabinerBridge.publish(panelIsVisible:isEnabled:)` updates the stored desired value, schedules exactly one drain on a utility queue, and coalesces rapid toggles so that opening and closing twice within one second costs at most one write per state change.
3. `drain()` compares the stored desired value against `lastWritten`; if they agree, no CLI is launched. If `karabiner_cli` is not installed or executable, it logs once via `reportFailureOnce` and returns without blocking the panel.
4. `write(value)` runs the CLI once with `--set-variables` followed by `KarabinerPanelSignal.payload(panelIsVisible:)`. Output is discarded through `/dev/null` rather than piped, which avoids blocking a child whose stdout buffer fills.
5. The child is awaited through a semaphore driven by `terminationHandler`. The wait duration is `KarabinerBridge.writeTimeout`, currently `0.8` seconds. On timeout, the child is asked to terminate and reported as failed — notably, `terminate()` itself is *not* waited on, because a wedged child may ignore the signal and waiting would restore the unbounded hang that caused last settings edits to never flush.
6. On exit, `lastWritten` is advanced so subsequent publishes are no-ops. `clearAndWait()` sets the desired value to `false` and synchronously drains once, avoiding a second timed drain behind an asynchronous one so a wedged CLI costs exactly one `writeTimeout` during shutdown.

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> DrainScheduled : publish() requested state differs
    DrainScheduled --> Writing : queue.sync drain() picks latest
    Writing --> Done : terminationStatus == 0, lastWritten updated
    Writing --> TimedOut : writeTimeout reached, child terminated
    Writing --> NotFound : karabiner_cli absent, failure logged once
    Writing --> NotInstalled : not executable, failure logged once
    TimedOut --> Idle
    NotFound --> Idle
    NotInstalled --> Idle
    Done --> Idle
```

**Diagram sources**
- [KarabinerBridge.swift:1-177](file://Kameleon/Core/Services/KarabinerBridge.swift#L1-L177)

`KarabinerPanelSignal` continues to expose the current panel visibility and acts as the read-only view internal components consume instead of re-parsing raw CLI output. Importantly, since v2.3.6 the `kaname_panel` variable is still written per surface context, but it **no longer participates in deciding the panel width**. Panel width is now driven by layout and placement settings that moved out of Appearance into per-surface configuration, and by the results themselves for the search palette. Clients can keep treating `karabiner_cli --set-variables kaname_panel=<0\|1>` as a visibility handshakes and should stop relying on it for sizing decisions when upgrading from older versions.

`defaultCLIPath` looks up `$KANAME_KARABINER_CLI` first and falls back to the standard Karabiner-Elements install location. The environment override exists so tests can prove the bound in `write` without installing Karabiner; it is not a user-facing preference. `isInstalled` mirrors this check and is the shared test used by the Settings UI next to the switch.

**Compatibility note**: Karabiner exposes CLI capabilities differently across versions. Bridges should check for the presence and version of `karabiner_cli` before invoking it and fall back gracefully when unavailable. Version skew commonly manifests as "the bridge never answers", which is why timeouts and child termination are essential rather than optional.

**Security considerations**
- The handshake depends on Karabiner delivering the variable reliably. A stalled Karabiner process or missing `karabiner_cli` binary results in timeout termination rather than hanging the foreground app.
- Because the variable originates outside Kaname, its value is treated as untrusted control input, not as executable code. The only effect is toggling visibility, consistent with the rest of the automation surface.
- Failure is intentionally quiet: the first CLI problem is logged once under `.settings`, after which the bridge stays silent but keeps retrying on the next state change. Repeating a missing-binary state message on every panel toggle would drown more useful telemetry.

**Section sources**
- [KarabinerBridge.swift:1-177](file://Kameleon/Core/Services/KarabinerBridge.swift#L1-L177)
- [KarabinerPanelSignal.swift:1-117](file://Kameleon/Core/Pure/KarabinerPanelSignal.swift#L1-L117)
- [v2.3.6 release notes](file://docs/en/releases/v2.3.6.md)

### External config scanners: read-only integration points
Scanners belong to the read-only integration layer. They probe files written by third-party applications and emit `ConfigBinding` rows describing bindings discovered outside Kaname. They do not modify third-party config files and they do not execute user-authored content — they parse configuration metadata and report ownership.

| Scanner | Config location probed | Emitted binding semantics | Effect when toggled in Settings |
|---|---|---|---|
| `SkhdScanner` | The Skhd configuration file on disk | Rows representing Skhd hotkey definitions found in the file | Enabling it allows those rows to participate in Kaname's conflict detection; disabling removes them from consideration |
| `KeyboardMaestroScanner` | Keyboard Maestro's user-level configuration store | Rows derived from Macro Engine configurations exported by Keyboard Maestro | Toggle determines whether those bindings are included in analysis |
| `BetterTouchToolScanner` | BetterTouchTool's bundle or preferences artifact containing gesture/hotkey mappings | Rows reflecting BTT-triggered shortcuts | Toggling includes or excludes BTT bindings from conflict analysis |
| `HammerspoonScanner` | The Hammerspoon initialization script area scanned for registered hooks | Rows corresponding to hooks detected by scanning the configured file paths | Toggle controls inclusion in cross-tool conflict detection |
| `AlfredScanner` | Alfred workflow metadata containing exported keyboard shortcuts | Rows derived from installed workflows' shortcut declarations | Toggle decides whether Alfred workflows appear as competing bindings |

Every scanner follows the same contract represented by the shared scanner abstraction `ConfigFileScanner`: identify stable file paths, parse stored configuration, and convert each discovered binding into a `ConfigBinding` row including enough identity information for Kaname to detect overlaps with its own registered shortcuts.

Toggling a scanner in Settings does not restart background processes eagerly. Instead, the setting changes the scan policy applied on the next scheduled discovery pass, which bounds the cost of switching tools on or off.

```mermaid
flowchart TD
    File["Third-party config file"] --> Probe{"Scan request issued?"}
    Probe -->|No| Skip["Skip this tool this cycle"]
    Probe -->|Yes| Parse["Parse config contents"]
    Parse --> Valid{"Document valid?"}
    Valid -->|No| Report["Record empty or partial result"]
    Valid -->|Yes| Rows["Emit ConfigBinding rows"]
    Rows --> Merge["Merge into global catalog for conflict analysis"]
    Skip --> End(["No bindings contributed"])
    Report --> End
    Merge --> End
```

**Diagram sources**
- [ConfigFileScanner.swift](file://Kameleon/Core/Pure/ConfigFileScanner.swift)
- [SkhdScanner.swift](file://Kameleon/Core/Pure/SkhdScanner.swift)

**Error behavior**: a missing file is not fatal and normally produces an empty contribution for that scanner. Malformed content should be recorded as a diagnostic rather than propagated as a crash, so a corrupted Skhd or Alfred file does not break Kaname.

**Section sources**
- [SkhdScanner.swift](file://Kameleon/Core/Pure/SkhdScanner.swift)
- [KeyboardMaestroScanner.swift](file://Kameleon/Core/Pure/KeyboardMaestroScanner.swift)
- [BetterTouchToolScanner.swift](file://Kameleon/Core/Pure/BetterTouchToolScanner.swift)
- [HammerspoonScanner.swift](file://Kameleon/Core/Pure/HammerspoonScanner.swift)
- [AlfredScanner.swift](file://Kameleon/Core/Pure/AlfredScanner.swift)
- [ConfigFileScanner.swift](file://Kameleon/Core/Pure/ConfigFileScanner.swift)

## Dependency Analysis

```mermaid
graph TB
    SDEF["Kaname.sdef"] --> CMD["KanameAutomationCommand"]
    CMD --> ACT["AutomationAction"]
    URL["AutomationURL"] --> ACT
    ACT --> ROUTER["AppDelegate.handleAutomation"]
    ROUTER --> APPDELEGATE["AppDelegate + ShortcutEngine API"]
    SIGNAL["KarabinerPanelSignal"] --> BRIDGE["KarabinerBridge"]
    BRIDGE --> ENGINE["ShortcutEngine surface API"]
    SCANNERS["Scanner family"] --> FILESCANNER["ConfigFileScanner"]
    FILESCANNER --> ENGINE
```

**Diagram sources**
- [AutomationSupport.swift:1-71](file://Kameleon/App/AutomationSupport.swift#L1-L71)
- [AutomationAction.swift:1-117](file://Kameleon/Core/Pure/AutomationAction.swift#L1-L117)
- [KarabinerBridge.swift:1-177](file://Kameleon/Core/Services/KarabinerBridge.swift#L1-L177)

Coupling is intentionally low: the core protocol depends only on Foundation, while the script command class and URL parser both depend solely on that protocol. Higher layers — `AppDelegate`, `ShortcutEngine`, and `KarabinerPanelSignal` — depend downward, never upward. This keeps the URL parser testable without bringing in AppKit or workspace services.

Potential indirect coupling worth monitoring:

- Adding a second script command class would create a parallel registration path for the same action set.
- Hard-coding file paths inside individual scanners rather than routing through `ConfigFileScanner` would prevent centralized validation of scan intervals and error reporting.
- Letting the Karabiner bridge hold the child process forever would couple UI responsiveness to an external tool's lifetime; the current design bounds both start and termination.

**Section sources**
- [AutomationSupport.swift:1-71](file://Kameleon/App/AutomationSupport.swift#L1-L71)
- [AutomationAction.swift:1-117](file://Kameleon/Core/Pure/AutomationAction.swift#L1-L117)
- [KarabinerBridge.swift:1-177](file://Kameleon/Core/Services/KarabinerBridge.swift#L1-L177)

## Performance Considerations
- **Enumeration cost**: `AutomationAction.init(scriptCommandName:)` scans `allCases`, an O(9) loop. This is cheap and avoids a secondary dictionary, but keep the action count small as new verbs are added.
- **URL parsing guardrails**: the absolute-string length check happens before `URLComponents` allocation, preventing large or pathological inputs from dominating parser cost.
- **Repeated queries**: `KarabinerPanelSignal` centralizes visibility queries so callers do not each spawn or poll the bridge independently.
- **Bridge coalescing**: `publish` schedules exactly one drain per burst, and `drain` short-circuits whenever `desired == lastWritten`. Rapid open/close pairs therefore issue a minimal number of `karabiner_cli` executions.
- **Child termination bounds**: `writeTimeout` prevents a wedged daemon from blocking app exit; `clearAndWait()` deliberately waits on a single synchronous drain instead of scheduling a second timed one, so startup/shutdown pays `writeTimeout` at most once regardless of how many publishes were queued.
- **Scanner selection**: toggling a scanner changes which configs are included on the next discovery pass rather than restarting scanning immediately, avoiding repeated I/O bursts from rapid Setting edits.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide

### AppleScript verb appears to do nothing
- Verify you are calling the exact verb declared in `Kaname.sdef`, including the space in `show panel` and `show settings`. Cocoa scripting matches the full verb name, not the `code` value.
- Check whether the calling process has the required Automation permission. An unauthorized caller will fail earlier or silently ignore the event depending on how it issues the command.
- Inspect diagnostics for the rejection warning logged when `AutomationAction(scriptCommandName:)` fails to match. A silent `nil` return from the command means the verb name was rejected.

### URL has no effect
- Confirm the scheme is exactly `kaname:` — schemes are compared case-insensitively by lowercase normalization, but most launchers require the colon form.
- Remember that `kaname://panel?from=browser` is treated the same as `kaname://panel` because query strings are not interpreted; adding arguments will not extend the interface.
- If your launcher drops authority slashes, `kaname:panel` resolves like `kaname://panel`. Extra segments are rejected rather than coerced, so `kaname://panel/foo` yields no action.
- Distinguish a TCC refusal from a Kaname refusal: Apple events denied to the sender return `-10004`, whereas `kaname://` actions have no grant requirement and return `nil` only after failing whitelist checks.

### karabiner_cli handshake hangs
- A missing or unreadable `karabiner_cli` binary causes the operation to time out; the waiting side terminates the child process and stops blocking the app. Use `KarabinerBridge.isInstalled` or examine the first logged failure to confirm the path searched by `defaultCLIPath`.
- If the timeout fires every time, check whether Karabiner itself is running and whether the profile supplying the variable is active. The child process is terminated on timeout and is *not* re-waited, so the call returns promptly even if SIGTERM is ignored.
- Use the visibility signal rather than polling the terminal: `KarabinerPanelSignal` reflects the last known state without spawning additional processes.
- After upgrading past v2.3.5, remember that `kaname_panel` no longer influences panel width; a rule that previously tuned width will continue toggling visibility but will not resize the panel. Layout and placement settings are now independent per surface and live elsewhere in Settings.

### Skhd, Alfred or another tool's bindings do not show up
- Verify the scanned file path exists and is readable. A missing file produces an empty result for that scanner rather than a crash.
- Ensure the scanner is enabled in Settings; disabled scanners contribute no bindings even if their config file is present.
- Check that the external tool wrote a stable, parsable configuration format. Malformed documents should degrade to a diagnostic record instead of failing the whole scan.

### Conflict detection disagrees between Kaname and an external tool
- Enable the relevant scanner so its rows enter the conflict analysis pipeline.
- Compare the discovered row identifiers with the original tool: the scanner reports the originating binding but does not alter the third-party config.
- Re-run the scan after changing the external tool's configuration, since scanner discovery runs on schedule rather than instantly reacting to every filesystem write.

### Debugging broken bridges
- Record the action source. AppleScript actions carry `"applescript"`, URL actions carry `"url"`; distinguishing them helps confirm whether a problem came from a script context or from a browser- or shell-invoked URL.
- Capture the resolved `AutomationAction` and the normalized URL path before dispatch. Unknown keys and malformed authorities are rejected before reaching the engine, so a rejected URL always appears in the rejection log path.
- For the Karabiner bridge, measure both wall-clock time and the number of terminations. Frequent terminations indicate a persistent handshake failure rather than a transient one; `writeTimeout` is currently `0.8` seconds and is the ceiling observed by callers.
- For scanners, compare the number of rows contributed per scan against what you expect from the tool's own documentation. A sudden drop to zero usually means a changed file path, format migration, or permission loss.
- For CI or manual verification without Karabiner installed, set `KANAME_KARABINER_CLI` to a small test program instead of the real binary. The same bound applies: if the fake CLI blocks, the caller terminates it after `writeTimeout`.

**Section sources**
- [AutomationSupport.swift:1-71](file://Kameleon/App/AutomationSupport.swift#L1-L71)
- [AutomationAction.swift:1-117](file://Kameleon/Core/Pure/AutomationAction.swift#L1-L117)
- [KarabinerBridge.swift:1-177](file://Kameleon/Core/Services/KarabinerBridge.swift#L1-L177)
- [AppDelegate.swift:97-290](file://Kameleon/App/AppDelegate.swift#L97-L290)

## Conclusion
Kaname exposes a small, deliberate automation surface. Every external invocation — AppleScript, `kaname://` URLs, Karabiner variables, and third-party config files — funnels through one well-defined action enum and one router. This structure keeps the public surface auditable: there is exactly one place where presentation-only behavior is declared, and every accepted action lacks parameters, authentication, or side effects beyond showing or hiding Kaname's own UI.

Clients should use:

- AppleScript only for the nine documented verbs, treating a `nil` return as rejection rather than success and checking Automation permission when the host denies events.
- `kaname://` URLs only for presenting Kaname surfaces, without relying on query arguments as command parameters.
- `karabiner_cli` only to convey intent, expecting a bounded response and reading `KarabinerPanelSignal` for the resulting visibility state. Since v2.3.6, do not use `kaname_panel` for width or layout decisions; those settings moved to per-surface configuration.
- Config scanners indirectly by enabling or disabling tools in Settings, and by interpreting `ConfigBinding` rows as read-only reports from outside Kaname.

Because the entry points are intentionally unauthenticated and parameterless, security-sensitive automations should not route through Kaname directly. Prefer verifying intent at the client boundary and restricting access to automation capability with OS-level Automation permissions.

[No sources needed since this section summarizes without analyzing specific files]