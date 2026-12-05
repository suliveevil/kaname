# AppleScript & Automator Automation Actions

<cite>
**Referenced Files in This Document**   
- [Kaname.sdef](file://Kaname/Kaname.sdef)
- [AutomationSupport.swift](file://Kaname/App/AutomationSupport.swift)
- [AppDelegate.swift](file://Kaname/App/AppDelegate.swift)
- [AutomationAction.swift](file://Kaname/Core/Pure/AutomationAction.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [PresentationPorts.swift](file://Kaname/Core/Ports/PresentationPorts.swift)
- [PanelSession.swift](file://Kaname/Core/Engine/PanelSession.swift)
- [SearchSession.swift](file://Kaname/Core/Engine/SearchSession.swift)
- [SettingsWindowController.swift](file://Kaname/UI/Settings/SettingsWindowController.swift)
- [AutomationActionTests.swift](file://Tests/KanameCoreTests/AutomationActionTests.swift)
</cite>

## Table of Contents

1. [Introduction](#introduction)
2. [AppleScript Terminology Surface](#applescript-terminology-surface)
3. [Routing Path from AppleScript to the Engine](#routing-path-from-applescript-to-the-engine)
4. [Action Reference](#action-reference)
5. [Complete Call Flow Sequence Diagram](#complete-call-flow-sequence-diagram)
6. [Scripting Examples for Common Scenarios](#scripting-examples-for-common-scenarios)
7. [App Launch and Queued Requests](#app-launch-and-queued-requests)
8. [Error Handling, Thread Safety, and Security Model](#error-handling-thread-safety-and-security-model)
9. [Dependency Analysis](#dependency-analysis)
10. [Troubleshooting Guide](#troubleshooting-guide)
11. [Conclusion](#conclusion)

## Introduction

Kaname exposes nine presentation-only actions through AppleScript, Shortcuts, and Automator using its `Kaname.kaname` suite definition. These commands can open or toggle Kaname’s shortcut hint panel, search palette, settings window, conflicts page, permissions window, and about panel. They cannot run a menu item, inject keystrokes, modify persistent configuration, export files, or reset data; the terminology intentionally omits anything that requires authentication because it is reachable from any process that has macOS Accessibility/Automation permission.

This document describes each command exactly as defined in the application’s `.sdef`, documents parameter types and return values, explains how incoming commands reach `ShortcutEngine`, states which operations actually manipulate engine state versus those that merely change window visibility, and provides concrete scripting examples suitable for manual use or automated workflows.

The design intent matters for automation users: every action is parameterless and idempotent. There is no reply payload and no way to distinguish one caller from another, so the automation surface exists strictly for controlled presentation control rather than general-purpose orchestration.

[No sources needed since this section provides an overview without analyzing specific source code lines]

## AppleScript Terminology Surface

The file `Kaname/Kaname.sdef` declares a custom suite named “Kaname Suite” with event class code `Knme`. Each verb is backed by the single Objective-C-visible Swift class `KanameAutomationCommand`, so all nine commands share exactly one implementation path instead of one controller per verb. Every command also maps to a case of the pure, testable `AutomationAction` enum, which means a verb added in one entry point cannot drift out of sync with the other.

All nine verbs take zero parameters and return nothing. Cocoa scripting uses `performDefaultImplementation` on the command class; the default result is `nil`, which AppleScript reports as success unless the command throws. None of these commands throw, so AppleScript sees successful completion for every valid verb.

| Command | sdef Code | Purpose | Parameters | Return Value | Requires Running Engine |
|---|---|---|---|---|---|
| `show panel` | `KnmeShPn` | Open the shortcut hint panel for the frontmost app | None | Success (`nil`) | Yes, though queued until ready |
| `toggle panel` | `KnmeTgPn` | Open or close the shortcut hint panel depending on current visibility | None | Success (`nil`) | Yes, though queued until ready |
| `show search` | `KnmeShSr` | Open the shortcut search palette | None | Success (`nil`) | Yes, though queued until ready |
| `toggle surface` | `KnmeTgSf` | Switch between the shortcut hint panel and the search palette | None | Success (`nil`) | Yes, though queued until ready |
| `close surfaces` | `KnmeClSf` | Close both the hint panel and the search palette | None | Success (`nil`) | Yes, though queued until ready |
| `show settings` | `KnmeShSt` | Open the Settings window | None | Success (`nil`) | Yes, though queued until ready |
| `show conflicts` | `KnmeShCf` | Open the Settings window focused on Conflicts | None | Success (`nil`) | Yes, though queued until ready |
| `show permissions` | `KnmeShPm` | Open the Permissions window | None | Success (`nil`) | Yes, though queued until ready |
| `show about` | `KnmeShAb` | Open the standard About panel | None | Success (`nil`) | Yes, though queued until ready |

All commands use lowercase names with ordinary spaces, not underscores, and they are invoked directly against the application object without an additional subject noun. A verb not declared in `Kaname.sdef` fails at script-compile time in tools such as Script Editor or when validated statically, but `KanameAutomationCommand.performDefaultImplementation` logs an unrecognized command if something calls Cocoa scripting indirectly with an unknown name. In that case, routing stops before the switch statement and returns `nil`.

**Section sources**
- [Kaname.sdef:1-56](file://Kaname/Kaname.sdef#L1-L56)
- [AutomationSupport.swift:1-71](file://Kaname/App/AutomationSupport.swift#L1-L71)
- [AutomationAction.swift:1-117](file://Kaname/Core/Pure/AutomationAction.swift#L1-L117)

## Routing Path from AppleScript to the Engine

Cocoa scripting resolves the `<cocoa class>` declaration in the `.sdef` through `NSClassFromString`, which requires the explicit `@objc(KanameAutomationCommand)` label in Swift. The framework constructs `NSScriptCommand` instances with the command description and then calls `performDefaultImplementation`. That method reads `commandDescription.commandName` and looks up the matching `AutomationAction` case. If there is no match, it records a diagnostic warning and returns `nil` without touching the rest of the stack.

Because `AutomationAction` is pure Foundation and marked `nonisolated`, it can be created off the main thread without violating Swift 6 isolation rules. The comment in `AutomationSupport.swift` notes that Apple events arrive on the main thread and then re-enters the `MainActor` explicitly via `MainActor.assumeIsolated`. `handleAutomation` is marked `@MainActor`, so once the hop completes, `AppDelegate` can safely update its pending queue and call into the engine.

`AppDelegate.handleAutomation` performs only two responsibilities:

1. Record diagnostics and append to `pendingAutomation` while `automationReady` is `false`.
2. Otherwise dispatch immediately to `performAutomation`, which delegates to `AutomationRouter.perform` and receives a closure capturing the same `AppDelegate` for the `show about` case.

`AutomationRouter.perform` is the single place that decides what each action does. It takes the `ShortcutEngine` plus an `openAbout` closure. Keeping `openAbout` outside the engine preserves Core’s rule that it must not depend on App-layer UI classes. The router itself is marked `@MainActor`, so the entire decision tree runs where AppKit expects it.

```mermaid
flowchart TD
    Client["Calling Process"] --> Cocoa["Cocoa Scripting Host"]
    Cocoa --> Sdef["Kaname.sdef Verb Resolver"]
    Sdef --> Command["KanameAutomationCommand.performDefaultImplementation"]
    Command --> Lookup{"Action Recognized?"}
    Lookup -->|No| Unknown["Log 'rejected unknown AppleScript command'"]
    Lookup -->|Yes| MainHops["MainActor.assumeIsolated hop"]
    MainHops --> Handle["AppDelegate.handleAutomation"]
    Handle --> Ready{"automationReady?"}
    Ready -->|No| Queue["Append to pendingAutomation"]
    Ready -->|Yes| Perform["performAutomation"]
    Perform --> Router["AutomationRouter.perform"]
    Router --> ActionMap{"AutomationAction case"}
    ActionMap --> PanelActions["activatePanel / togglePinnedPanel / showSearch<br/>toggleShortcutSurface / closeSurfaces"]
    ActionMap --> WindowActions["showSettings / showConflicts / showPermissionsWindow"]
    ActionMap --> About["openAbout() closure"]
```

**Diagram sources**
- [AutomationSupport.swift:1-71](file://Kaname/App/AutomationSupport.swift#L1-L71)
- [AppDelegate.swift:257-278](file://Kaname/App/AppDelegate.swift#L257-L278)
- [AutomationAction.swift:1-117](file://Kaname/Core/Pure/AutomationAction.swift#L1-L117)

### Why the Router Exists Separately

A separate router makes the routing contract easy to reason about without dragging `NSApplication` or window controllers into Core. Only the About action needs a dependency owned by `AppDelegate`; everything else is delegated back to `ShortcutEngine`, which owns the panel session, search session, conflict center, permission bridge, and presenter factories.

**Section sources**
- [AutomationSupport.swift:36-71](file://Kaname/App/AutomationSupport.swift#L36-L71)
- [AppDelegate.swift:257-278](file://Kaname/App/AppDelegate.swift#L257-L278)

## Action Reference

Every action below follows the form:

```text
tell application "Kaname" to <verb>
```

All verbs accept no direct parameters and complete successfully in AppleScript unless an unimplemented command is used.

### `show panel`

Opens the shortcut hint panel for the currently frontmost application. Internally it calls `ShortcutEngine.activatePanel`. This respects the exclusion policy: if the frontmost app is excluded, the engine logs and does not open anything, but the command still completes successfully.

Key characteristics:
- No parameters.
- Returns nothing; AppleScript treats the successful run as completion.
- Idempotent: invoking it again while already visible keeps the existing panel in focus.
- Not a blind click on a popup: `ignoringOwnMenu` remains `false`, so the command will not cover a popup belonging to the active foreground application.

**Requires running engine.**

### `toggle panel`

Opens the shortcut hint panel if it is not visible or is inactive, and closes it if it is currently showing and active. This maps to `ShortcutEngine.togglePinnedPanel`, which first heals a stale panel owner before inspecting `state.panel.isVisible` and `state.phase`.

Key characteristics:
- No parameters.
- Safe to invoke repeatedly during a script loop; repeated calls do not create duplicate panels.
- Closing behavior depends on the panel being in `.active` phase; if it is stuck in another phase, only opening continues.

**Requires running engine.**

### `show search`

Opens the shortcut search palette. Internally this reaches `SearchSession.showSearch`, which opens a fresh palette. Unlike navigating inside an existing search, this call does not resume the previous query: the field, first row, scope plan, and Shift-hint layer all begin fresh.

Key characteristics:
- No parameters.
- Does not preserve prior query state.
- Returns nothing on completion.

**Requires running engine.**

### `toggle surface`

Swaps between the shortcut hint panel and the search palette. `ShortcutEngine.toggleShortcutSurface` inspects the search visibility and panel visibility separately:

- If the search palette is visible, it hides the search and activates the panel.
- If the panel is visible and active, it dismisses the panel and opens search.
- Neither visible implies a neutral outcome rather than an error.

Key characteristics:
- No parameters.
- Stable under repeated invocation because state guards prevent toggling twice in one call.
- Useful in workflows that alternate between broad search and filtered shortcut browsing.

**Requires running engine.**

### `close surfaces`

Dismisses both the hint panel and the search palette through `dismissEverything`. The documentation comments in `ShortcutEngine.closeSurfaces` note it is also used internally before opening the settings interface.

Key characteristics:
- No parameters.
- Clears the active panel owner context along with the visible surfaces.
- Returns nothing even if neither surface was visible.

**Requires running engine.**

### `show settings`

Opens the settings window. `ShortcutEngine.showSettings` forwards to `PanelSession.showSettings`, which closes current surfaces first and then calls `presenters.settings.showSettings`. `SettingsWindowController` implements the `SettingsPresenting` protocol port so the same window serves both the initial view and later navigation without creating multiple independent settings copies.

Key characteristics:
- No parameters.
- Reuses the existing settings window if it is already open.
- Returns nothing.

**Requires running engine.**

### `show conflicts`

Opens the settings window directly on the Conflicts page. It maps to `PanelSession.showConflicts`, which first closes active surfaces and then instructs the settings presenter to present the conflicts tab.

Key characteristics:
- No parameters.
- Best suited for support workflows where the user should inspect cross-app hotkey collisions immediately after launch.
- Like `show settings`, it reuses or creates a single settings window.

**Requires running engine.**

### `show permissions`

Opens the Permissions window. `ShortcutEngine.showPermissionsWindow` clears existing surfaces before calling `presenters.permissions.showPermissions`. The controller is built with a callback to the settings hosting window, which allows the permissions window to coexist alongside the settings pane.

Key characteristics:
- No parameters.
- Clears other surfaces before revealing the permissions interface.
- Returns nothing.

**Requires running engine.**

### `show about`

Shows the standard macOS about panel. Because the about panel belongs to `AppDelegate` rather than `ShortcutEngine`, the action passes an `openAbout` closure through `AutomationRouter.perform`. `AppDelegate.performAutomation` supplies the closure so the correct instance wins in multi-process diagnostics or preview scenarios.

Key characteristics:
- No parameters.
- Does not require an input-monitoring engine beyond normal app readiness; it is purely presentation driven by the owning delegate.
- Returns nothing.

**Requires running engine.**

### Parameter and Error Summary

| Aspect | Rule |
|---|---|
| Direct parameters | None for any of the nine commands. |
| Named parameters | Not supported. |
| Return value | Always succeeds and returns nothing. |
| Missing app | The operating system launches it if the automation host can locate and activate it. |
| Unrecognized command | Cocoa scripting may validate it early; runtime fallback logs “automation: rejected unknown AppleScript command”. |
| Frontmost app excluded | `show panel` logs and does not open the panel, but still completes successfully. |
| Engine not yet ready | Command is appended to `pendingAutomation` and executed once `engine.start()` finishes. |
| Threading | All work happens on the `@MainActor`; background hosts never touch window state directly. |

**Section sources**
- [AutomationSupport.swift:36-71](file://Kaname/App/AutomationSupport.swift#L36-L71)
- [AppDelegate.swift:257-278](file://Kaname/App/AppDelegate.swift#L257-L278)
- [ShortcutEngine.swift:1492-1497](file://Kaname/Core/Engine/ShortcutEngine.swift#L1492-L1497)
- [ShortcutEngine.swift:1977-1996](file://Kaname/Core/Engine/ShortcutEngine.swift#L1977-L1996)
- [ShortcutEngine.swift:1906-1912](file://Kaname/Core/Engine/ShortcutEngine.swift#L1906-L1912)
- [ShortcutEngine.swift:1658-1660](file://Kaname/Core/Engine/ShortcutEngine.swift#L1658-L1660)
- [ShortcutEngine.swift:1675-1676](file://Kaname/Core/Engine/ShortcutEngine.swift#L1675-L1676)
- [ShortcutEngine.swift:658-661](file://Kaname/Core/Engine/ShortcutEngine.swift#L658-L661)
- [PanelSession.swift:896-905](file://Kaname/Core/Engine/PanelSession.swift#L896-L905)
- [SearchSession.swift:55-68](file://Kaname/Core/Engine/SearchSession.swift#L55-L68)
- [SettingsWindowController.swift:100-103](file://Kaname/UI/Settings/SettingsWindowController.swift#L100-L103)

## Complete Call Flow Sequence Diagram

The diagram traces one complete request from an automation caller through Cocoa scripting, AppDelegate state queuing, routing, and finally the engine operation selected by `AutomationAction`.

```mermaid
sequenceDiagram
    participant Caller as "AppleScript or Shortcuts Host"
    participant Cocoa as "Cocoa Scripting Framework"
    participant Command as "KanameAutomationCommand"
    participant Delegate as "AppDelegate"
    participant Router as "AutomationRouter"
    participant Engine as "ShortcutEngine"
    participant Presenter as "Panel / Search / Settings Controller"

    Caller->>Cocoa: tell application "Kaname" to show search
    Cocoa->>Command: performDefaultImplementation
    Command->>Command: resolve commandDescription.commandName
    Command->>Command: parse AutomationAction(scriptCommandName)
    Command->>Delegate: handleAutomation(action, source: "applescript")
    Delegate->>Delegate: check automationReady
    alt Engine not ready
        Delegate->>Delegate: append to pendingAutomation
    else Engine ready
        Delegate->>Engine: performAutomation(action)
        Delegate->>Router: perform(action, engine, openAbout)
        Router->>Engine: chosen automation method
        Engine->>Presenter: present or toggle requested surface
        Presenter-->>Engine: presentation completed
        Engine-->>Caller: implicit success
    end
```

**Diagram sources**
- [AutomationSupport.swift:23-71](file://Kaname/App/AutomationSupport.swift#L23-L71)
- [AppDelegate.swift:257-278](file://Kaname/App/AppDelegate.swift#L257-L278)
- [AutomationAction.swift:36-55](file://Kaname/Core/Pure/AutomationAction.swift#L36-L55)
- [ShortcutEngine.swift:658-661](file://Kaname/Core/Engine/ShortcutEngine.swift#L658-L661)

## Scripting Examples for Common Scenarios

All examples below use the canonical form documented by `Kaname.sdef`. They are written so a human can paste them directly into Script Editor or an Automator Run AppleScript action.

### Toggle the Hint Panel on Demand

Useful for a keyboard-driven shortcut workflow that simply wants to know whether the panel is visible without deciding between open and close manually.

```text
tell application "Kaname"
    try
        activate
        delay 0.5
        toggle panel
    end try
end tell
```

The `try` block protects scripts launched by automation runners that do not expect missing-application failures. `delay 0.5` gives the OS a chance to finish launching if the app was started by the call.

### Open the Search Palette From an Automator Workflow

Automator often starts a background process, so include activation and safe termination around the automation command.

```text
tell application "Kaname"
    activate
    set didRun to (count of events) > 0
    if didRun is false then
        show search
    end if
end tell
```

For deterministic scheduling, prefer the dedicated action:

```text
tell application "Kaname" to show search
```

Do not pass arguments. The terminology contains no positional or keyword parameters, so appending values causes AppleScript to fail.

### Show Settings Without Opening the Whole Menu Bar Interaction Set

If a workflow only needs the configuration interface, use `show settings`:

```text
tell application "Kaname"
    activate
    show settings
end tell
```

`ShortcutEngine.showSettings` closes existing surfaces first, so calling `show settings` after leaving the panel open produces a clean transition rather than stacking windows.

### Jump Straight to the Conflicts Page

Use `show conflicts` when the goal is inspection rather than full settings navigation:

```text
tell application "Kaname" to show conflicts
```

### Reset Both Surfaces Before Another Action

A safe pattern before opening search or settings is to close everything first:

```text
tell application "Kaname" to close surfaces
tell application "Kaname" to show search
```

`close surfaces` works independently of whether the panel, search palette, or both are active.

### Show Permissions When Accessibility Is Not Enabled

```text
tell application "Kaname" to show permissions
```

Kaname surfaces this separately from the general settings window so that users prompted by permission checks can reach the exact location without scanning menus.

### Show About From a Diagnostic Script

```text
tell application "Kaname" to show about
```

`show about` is routed through `AppDelegate.openAboutPanel` rather than directly through `ShortcutEngine`, keeping Core free of `NSApplication` knowledge.

### Waiting for Completion in Long Workflows

Because commands complete synchronously on the main actor and return no value, a caller cannot await a visible-window event from AppleScript. Reliable long-running workflows should either:

1. Activate the app and wait briefly for launch.
2. Use Kaname’s normal triggers—menu bar item, global hotkey, or URL scheme—as the actual trigger point for downstream steps.
3. Avoid treating “no error” as proof that a window is fully rendered.

[No sources needed since this section demonstrates usage patterns rather than analyzing new implementation details]

## App Launch and Queued Requests

A major source of confusion for automation callers is what happens when the app is not yet running or is still initializing.

LaunchServices delivers a `kaname://` URL during launch, sometimes before `applicationDidFinishLaunching` completes. For the AppleScript surface, the equivalent risk is an event arriving before `engine.start()` runs. The solution is the `pendingAutomation` queue guarded by `automationReady`.

The sequence is:

1. `AppDelegate` installs the URL and AppleScript handlers during `applicationWillFinishLaunching`.
2. During `applicationDidFinishLaunching`, the engine starts.
3. After starting, `flushPendingAutomation` sets `automationReady` to `true`, snapshots the queue, clears the array, and replays each action.

There is no lifetime cap on queued actions, but because startup occurs once per process, the queue grows at most by one batch per launch cycle.

```mermaid
flowchart TD
    Event["AppleScript or URL Event"] --> Handler{"AppDelegate automation handler"}
    Handler --> Ready{"automationReady"}
    Ready -->|False| Queue["pendingAutomation.append(action)"]
    Queue --> StartLater["Wait for applicationDidFinishLaunching"]
    Ready -->|True| Dispatch["performAutomation"]
    StartLater --> Flush["flushPendingAutomation"]
    Flush --> MarkReady["Set automationReady = true"]
    MarkReady --> Replay["Replay every queued action"]
    Replay --> Dispatch
    Dispatch --> Router["AutomationRouter.perform"]
```

**Diagram sources**
- [AppDelegate.swift:29-35](file://Kaname/App/AppDelegate.swift#L29-L35)
- [AppDelegate.swift:257-272](file://Kaname/App/AppDelegate.swift#L257-L272)
- [AppDelegate.swift:110-165](file://Kaname/App/AppDelegate.swift#L110-L165)

A practical consequence: calling `show search` immediately after programmatically activating Kaname does not crash, but it also does not instantly guarantee that the window is drawn. Automation scripts should treat the call as “request received and scheduled,” not necessarily “rendered now.”

**Section sources**
- [AppDelegate.swift:29-35](file://Kaname/App/AppDelegate.swift#L29-L35)
- [AppDelegate.swift:110-165](file://Kaname/App/AppDelegate.swift#L110-L165)
- [AppDelegate.swift:257-272](file://Kaname/App/AppDelegate.swift#L257-L272)

## Error Handling, Thread Safety, and Security Model

### Error Handling Rules

| Situation | Behavior |
|---|---|
| Unknown command name | Log a rejection and return `nil`; routing does not continue. |
| Frontmost app excluded | `activatePanel` logs and exits without opening the panel. |
| Engine not ready | Action enters `pendingAutomation` and runs later. |
| Application not running | macOS starts it before delivering the command. |
| Multiple simultaneous requests | Each request becomes an element in `pendingAutomation`; replay is sequential over a copied snapshot. |
| Invalid automation request | No exception is thrown; callers see successful completion unless a known unsupported argument is parsed by the script host. |

None of the nine commands write persisted state. The safest way to interpret an unexpected empty result is: the app accepted the request, the action matched a known case, and the engine decided not to mutate state because of a guard condition.

### Thread-Safety Expectations

The relevant types carry clear isolation boundaries:

| Type | Isolation | Responsibility |
|---|---|---|
| `AutomationAction` | `nonisolated` | Stateless value type mapping strings to cases. |
| `AutomationURL` | `nonisolated` | URL parsing with length, authority, and whitelist checks. |
| `KanameAutomationCommand` | `nonisolated` | Overrides required by the non-isolated SDK, then hops to the main actor. |
| `AutomationRouter` | `@MainActor` | Decides which engine method to call. |
| `AppDelegate.handleAutomation` | `@MainActor` | Updates the pending queue and calls the router. |
| `ShortcutEngine` | `@MainActor` | Owns state and UI-driven sessions. |
| `SettingsPresenting` and `PermissionsPresenting` protocols | `@MainActor` | Declared in `PresentationPorts.swift`. |

Swift 6 style in this file requires explicit `nonisolated` on the `NSScriptCommand` overrides because the SDK hooks are not isolated, while the target defaults to main-actor isolation. The comment in `AutomationSupport.swift` states that `MainActor.assumeIsolated` is the intended bridge, consistent with how workspace observers return to the main thread elsewhere in the app.

`ShortCutEngine` is `@MainActor`, meaning all public methods—including `activatePanel`, `togglePinnedPanel`, `showSearch`, `toggleShortcutSurface`, `closeSurfaces`, `showSettings`, `showConflicts`, and `showPermissionsWindow`—must run on the main thread. This is guaranteed for AppleScript because Cocoa scripting posts events on AppKit’s event loop and the command class bridges into `MainActor` before reaching `AppDelegate`.

### Security Model

The `.sdef` header explicitly documents why the automation surface is narrow: there is no authentication mechanism on a URL scheme or AppleScript verb, so the exposed set is limited to parameterless, presentation-only operations. Commands cannot execute arbitrary menu items, post keystrokes, modify settings, export files, or reset data.

The URL whitelist mirrors the AppleScript action set precisely, including strict tests that reject userinfo, password fields, ports, extra segments, unknown hosts, schemes other than `kaname`, malformed URLs, and excessively long strings. This same defensive posture carries across to the AppleScript layer through the shared `AutomationAction` enum.

**Section sources**
- [Kaname.sdef:1-56](file://Kaname/Kaname.sdef#L1-L56)
- [AutomationSupport.swift:1-71](file://Kaname/App/AutomationSupport.swift#L1-L71)
- [AutomationAction.swift:1-117](file://Kaname/Core/Pure/AutomationAction.swift#L1-L117)
- [PresentationPorts.swift:70-80](file://Kaname/Core/Ports/PresentationPorts.swift#L70-L80)
- [ShortcutEngine.swift:1-25](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L25)
- [AutomationActionTests.swift:1-111](file://Tests/KanameCoreTests/AutomationActionTests.swift#L1-L111)

## Dependency Analysis

At the automation boundary, the dependency direction is deliberately restrictive:

```mermaid
graph TB
    Sdef["Kaname.sdef Commands"] --> Command["KanameAutomationCommand"]
    Command --> Action["AutomationAction"]
    Command --> Delegate["AppDelegate"]
    Delegate --> Router["AutomationRouter"]
    Router --> Engine["ShortcutEngine"]
    Engine --> Session["PanelSession and SearchSession"]
    Engine --> Settings["SettingsWindowController via SettingsPresenting"]
    Engine --> Permissions["PermissionsWindowController via PermissionsPresenting"]
    Engine --> Port["Core Ports"]
    Router --> About["AppDelegate.openAboutPanel closure"]
```

**Diagram sources**
- [AutomationSupport.swift:36-71](file://Kaname/App/AutomationSupport.swift#L36-L71)
- [AppDelegate.swift:274-278](file://Kaname/App/AppDelegate.swift#L274-L278)
- [PresentationPorts.swift:70-80](file://Kaname/Core/Ports/PresentationPorts.swift#L70-L80)

The important constraint is that `AutomationRouter` accepts `ShortcutEngine` as a parameter and receives the About presenter as a closure. `ShortcutEngine` does not import `AppDelegate`, and `AutomationAction` imports only Foundation. Tests import only `KanameCore`, confirming the split.

| Component | Can Import | Must Not Import | Reason |
|---|---|---|---|
| `AutomationAction` | Foundation | AppKit, NSWorkspace, `Kaname` app targets | Enables SwiftPM testing and closed-set validation. |
| `AutomationRouter` | `AutomationAction`, `ShortcutEngine`, closure | `AppDelegate`, window controllers | Keeps routing decoupled from delegate ownership. |
| `AppDelegate` | All above plus engine presenters | Nothing restricted here | Final integration layer. |
| `ShortcutEngine` | Engine-core types, presenter protocols | Concrete window-controller classes | Preserves Core/App architecture. |

**Section sources**
- [AutomationAction.swift:1-26](file://Kaname/Core/Pure/AutomationAction.swift#L1-L26)
- [AutomationSupport.swift:36-71](file://Kaname/App/AutomationSupport.swift#L36-L71)
- [AutomationActionTests.swift:1-5](file://Tests/KanameCoreTests/AutomationActionTests.swift#L1-L5)
- [PresentationPorts.swift:70-80](file://Kaname/Core/Ports/PresentationPorts.swift#L70-L80)

## Troubleshooting Guide

| Symptom | Likely Cause | Resolution |
|---|---|---|
| AppleScript reports an unknown command | The verb spelling differs from `Kaname.sdef`. | Verify lowercase names with spaces: `show panel`, `show search`, `toggle surface`. |
| Call appears to do nothing during launch | Request arrived before `engine.start()`. | This is expected; the action is queued and replayed automatically after startup. |
| `show panel` does not appear | The frontmost app matches an exclusion policy. | Check exclusion settings; the engine logs the reason and the command still succeeds. |
| `toggle surface` seems to skip one side | One surface had already been dismissed or never opened. | Inspect engine state with diagnostics before relying on toggles. |
| Search does not contain previous query | `show search` starts a fresh palette session. | Treat it as “start new search”, not “resume search”. |
| Settings window does not open | Launcher could not resolve the command before startup. | Ensure the app is activated and allow time for startup. |
| Permission window and settings window appear to clash | Multiple presentation calls stacked quickly. | Use `close surfaces` before opening a different configuration window. |
| No log output from AppleScript host | Cocoa scripting swallows `nil` return values. | Treat the absence of an exception as completion, not as confirmation of rendering. |
| Repeated calls behave identically | Each action is designed to be idempotent. | This is intentional, not a lost-request bug. |

### Debugging Checklist

1. Confirm the exact verb spelling by comparing it to `Kaname.sdef`.
2. Confirm the app is activating rather than remaining background-only.
3. Look for logs indicating `automation:` handling; queued messages include “queued until the engine starts”.
4. Check whether the frontmost application is excluded from panel activation.
5. Use `close surfaces` before trying a different surface if earlier calls succeeded silently.
6. Remember that successful completion does not prove a window finished drawing.

**Section sources**
- [AutomationSupport.swift:23-35](file://Kaname/App/AutomationSupport.swift#L23-L35)
- [AppDelegate.swift:257-272](file://Kaname/App/AppDelegate.swift#L257-L272)
- [AutomationAction.swift:1-26](file://Kaname/Core/Pure/AutomationAction.swift#L1-L26)
- [AutomationActionTests.swift:64-111](file://Tests/KanameCoreTests/AutomationActionTests.swift#L64-L111)

## Conclusion

Kaname’s AppleScript and Automator surface consists of nine well-defined, parameterless, presentation-only commands. Their vocabulary lives in `Kaname.sdef`, their identity lives in `AutomationAction`, their routing lives in `AutomationRouter`, and their effect lives in `ShortcutEngine`. The strong separation between these layers makes the surface testable and prevents accidental extension into state-changing or privileged territory.

Users should treat every action as a safe, synchronous request whose timing guarantees apply to processing order rather than to immediate window rendering. Requests received before the engine is ready are reliably queued and replayed after launch. Calls made while the app is excluded or while an invalid verb is provided may produce no visible effect, but only truly unrecognized verbs fail through logging rather than throwing. With proper sequencing, these verbs are suitable for automating visibility control without introducing unsafe execution paths.

[No sources needed since this section summarizes findings rather than analyzing new source lines]