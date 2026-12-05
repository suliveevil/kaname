# Public API Reference: Automation Surface & Integration Protocols

<cite>
**Referenced Files in This Document**
- [Kaname.sdef](file://Kaname/Kaname.sdef)
- [AutomationSupport.swift](file://Kaname/App/AutomationSupport.swift)
- [AppDelegate.swift](file://Kaname/App/AppDelegate.swift)
- [AutomationAction.swift](file://Kaname/Core/Pure/AutomationAction.swift)
- [SettingsPayload.swift](file://Kaname/Core/Pure/SettingsPayload.swift)
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [KarabinerPanelSignal.swift](file://Kaname/Core/Pure/KarabinerPanelSignal.swift)
- [KarabinerBridge.swift](file://Kaname/Core/Services/KarabinerBridge.swift)
- [KarabinerScanner.swift](file://Kaname/Core/Pure/KarabinerScanner.swift)
- [SkhdScanner.swift](file://Kaname/Core/Pure/SkhdScanner.swift)
- [KeyboardMaestroScanner.swift](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift)
- [BetterTouchToolScanner.swift](file://Kaname/Core/Pure/BetterTouchToolScanner.swift)
- [HammerspoonScanner.swift](file://Kaname/Core/Pure/HammerspoonScanner.swift)
- [AlfredScanner.swift](file://Kaname/Core/Pure/AlfredScanner.swift)
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)
- [ConfigTool.swift](file://Kaname/Core/Pure/ConfigTool.swift)
- [DiagnosticsReportBuilder.swift](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift)
- [DiagnosticsRedactor.swift](file://Kaname/Core/Pure/DiagnosticsRedactor.swift)
- [DiagnosticsExporter.swift](file://Kaname/Core/Services/DiagnosticsExporter.swift)
- [ScanState.swift](file://Kaname/Core/Pure/ScanState.swift)
- [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift)
- [AppVersion.swift](file://Kaname/Core/Pure/AppVersion.swift)
- [Package.swift](file://Package.swift)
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

This document describes the external-facing interfaces Kaname exposes to other processes and scripts. It covers three integration surfaces, plus the data formats those surfaces depend on:

- **AppleScript / Automator surface** — declared in `Kaname.sdef`, exposing nine parameterless commands that open or close Kaname's panels and windows.
- **`kaname://` URL handler** — handled by `AppDelegate.applicationWillFinishLaunching(_:)`, routing URL paths to the same `AutomationAction` enum used by the AppleScript commands.
- **Karabiner handshake** — a one-bit variable signal written through `/Library/Application Support/org.pqrs/Karabiner-Elements/bin/karabiner_cli --set-variables`.
- **External config scanning protocol** — the shape of `ConfigBinding` rows emitted by the Karabiner, skhd, Keyboard Maestro, BetterTouchTool, Hammerspoon and Alfred scanners, so third-party integrations can match behaviour.
- **Settings envelope** — `SettingsPayload(schemaVersion:)` schema-version migration rules and which keys appear on each of the seven Settings tabs.
- **Diagnostics output schema** — the JSON report fields produced by `DiagnosticsReportBuilder`, redacted by `DiagnosticsRedactor`, and the zip contents written by `DiagnosticsExporter`.
- **Public KanameCore types** — value types exported by `Package.swift` from `Kaname/Core/Pure`.

The automation layer is deliberately narrow: every accepted action is parameterless, idempotent and presentation-only. A URL scheme has no authentication and no reply channel, so actions that execute menu items, write settings, export files or reset data are intentionally not exposed here.

**Section sources**
- [Kaname.sdef:1-56](file://Kaname/Kaname.sdef#L1-L56)
- [AutomationAction.swift:1-117](file://Kaname/Core/Pure/AutomationAction.swift#L1-L117)
- [AutomationSupport.swift:1-71](file://Kaname/App/AutomationSupport.swift#L1-L71)

## Project Structure

The externally observable surface is small and layered:

```mermaid
graph TB
    subgraph "External Entrypoints"
        AS["AppleScript dictionary<br/>Kaname.sdef"]
        GURL["NSAppleEventManager<br/>kAEGetURL"]
        KARABINER["karabiner_cli process"]
    end

    subgraph "App Layer"
        CMD["KanameAutomationCommand<br/>NSScriptCommand"]
        APP["AppDelegate<br/>GURL handler + flush pending automation"]
        ROUTER["AutomationRouter<br/>MainActor switch"]
    end

    subgraph "Pure Layer (KanameCore)"
        ACTION["AutomationAction<br/>+ AutomationURL"]
        BRIDGE["KarabinerBridge<br/>bounded child run"]
        SIGNAL["KarabinerPanelSignal<br/>variable name + payload"]
    end

    subgraph "Engine Layer"
        ENGINE["ShortcutEngine"]
        SESSION["PanelSession"]
        UI["PresentationPorts<br/>Surface / HUD / Settings"]
    end

    AS --> CMD
    GURL --> APP
    CMD --> ROUTER
    ROUTER --> ENGINE
    ENGINE --> SESSION
    SESSION --> UI
    KARABINER --> BRIDGE
    BRIDGE --> SIGNAL
    ACTION --- CMD
    ACTION --- ROUTER
    ACTION -. resolves .- GURL
```

**Diagram sources**
- [Kaname.sdef:15-56](file://Kaname/Kaname.sdef#L15-L56)
- [AutomationSupport.swift:10-71](file://Kaname/App/AutomationSupport.swift#L10-L71)
- [AppDelegate.swift:120-140](file://Kaname/App/AppDelegate.swift#L120-L140)
- [AutomationAction.swift:20-117](file://Kaname/Core/Pure/AutomationAction.swift#L20-L117)
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)
- [KarabinerPanelSignal.swift:1-40](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L1-L40)

**Section sources**
- [Kaname.sdef:1-56](file://Kaname/Kaname.sdef#L1-L56)
- [AutomationSupport.swift:1-71](file://Kaname/App/AutomationSupport.swift#L1-L71)
- [AppDelegate.swift:1-200](file://Kaname/App/AppDelegate.swift#L1-L200)

## Core Components

### AutomationAction

`AutomationAction` is the single source of truth for every action Kaname accepts from outside its own process. Both the AppleScript dictionary and the `kaname://` URL whitelist resolve to it, so an action cannot be reachable from one entry point while missing from the other.

| Case | Description |
| --- | --- |
| `showPanel` | Open the shortcut hint panel for the frontmost app. |
| `togglePanel` | Open the hint panel; if already visible, close it. |
| `showSearch` | Open the search palette. |
| `toggleSurface` | Swap between the hint panel and the search palette. |
| `closeSurfaces` | Close both the hint panel and the search palette. |
| `showSettings` | Open the Settings window. |
| `showConflicts` | Open the Settings window on the Conflicts page. |
| `showPermissions` | Open the Permissions window. |
| `showAbout` | Open the standard About panel. |

Conformance: `String`, `CaseIterable`, `Sendable`, `nonisolated`. Because the enum is pure (Foundation only), the URL whitelist lives inside the SwiftPM target where it can be tested directly rather than in the AppKit-dependent app target. The `scriptCommandName` computed property maps each case to the sdef command name exactly as Cocoa scripting reports it, and `init?(scriptCommandName:)` performs the reverse lookup over `allCases`, rejecting unknown names with `nil`.

**Return behaviour**: No return channel exists. Both the URL parser and the AppleScript command class return either a resolved action or `nil`; the caller logs refusal and does nothing further.

**Error conditions**: An unrecognised command name yields `nil` and is logged as `automation: rejected unknown AppleScript command '<name>'`. A malformed URL is rejected silently at the parser boundary.

**Section sources**
- [AutomationAction.swift:1-117](file://Kaname/Core/Pure/AutomationAction.swift#L1-L117)
- [AutomationSupport.swift:12-36](file://Kaname/App/AutomationSupport.swift#L12-L36)

### AutomationURL

`AutomationURL` parses `kaname://` strings into `AutomationAction`. The whitelist is closed: an unrecognised host, path, userinfo or port answers `nil`, and the caller logs the refusal. Query strings are never interpreted — an automation action takes no arguments, so `kaname://panel?from=browser` is the same request as `kaname://panel`, and any future parameterised command must be added explicitly rather than smuggled in through a query key.

| URL form | Resolves to | Notes |
| --- | --- | --- |
| `kaname://panel` | `.showPanel` | Path segment only. |
| `kaname://toggle-panel` | `.togglePanel` | Hyphenated path. |
| `kaname://search` | `.showSearch` | |
| `kaname://toggle-surface` | `.toggleSurface` | |
| `kaname://close` | `.closeSurfaces` | |
| `kaname://settings` | `.showSettings` | |
| `kaname://settings/conflicts` | `.showConflicts` | Exact two-segment match. |
| `kaname://permissions` | `.showPermissions` | |
| `kaname://about` | `.showAbout` | |
| `kaname://panel/something` | `nil` | Extra path segments beyond `panel` are rejected. |
| `kaname://settings/foo` | `nil` | Only bare `settings` and `settings/conflicts` are accepted. |

Additional guards: maximum absolute string length 256 characters; userinfo (`user@host`) and passwords are rejected; ports are rejected; host and path are joined into a single segment list so launchers that drop authority slashes resolve identically. A trailing segment remains visible as `rest`, so `settings/conflicts/x` is rejected rather than mistaken for `settings/conflicts`.

**Section sources**
- [AutomationAction.swift:49-117](file://Kaname/Core/Pure/AutomationAction.swift#L49-L117)

### AutomationRouter

`AutomationRouter.perform(_:engine:openAbout:)` is the `@MainActor` static switch that maps an `AutomationAction` onto the engine. Both entry points call it, so there is no second copy of "what show panel means". `openAbout` is a closure because the About panel belongs to `AppDelegate`, not the engine, avoiding a UI dependency in Core.

| Action | Engine method called | Behaviour |
| --- | --- | --- |
| `showPanel` | `engine.activatePanel()` | `ignoringOwnMenu` stays false — an external request must not cover a popup belonging to the app in front. |
| `togglePanel` | `engine.togglePinnedPanel()` | |
| `showSearch` | `engine.showSearch()` | |
| `toggleSurface` | `engine.toggleShortcutSurface()` | |
| `closeSurfaces` | `engine.closeSurfaces()` | |
| `showSettings` | `engine.showSettings()` | |
| `showConflicts` | `engine.showConflicts()` | Opens Settings forced to the Conflicts tab. |
| `showPermissions` | `engine.showPermissionsWindow()` | |
| `showAbout` | `openAbout()` | Closure supplied by `AppDelegate`. |

**Section sources**
- [AutomationSupport.swift:38-71](file://Kaname/App/AutomationSupport.swift#L38-L71)
- [PanelSession.swift:902-905](file://Kaname/Core/Engine/PanelSession.swift#L902-L905)

## Architecture Overview

```mermaid
sequenceDiagram
    participant Script as "AppleScript / Automator"
    participant SDef as "NSAppleEventManager"
    participant Cmd as "KanameAutomationCommand"
    participant Router as "AutomationRouter"
    participant Engine as "ShortcutEngine"
    participant Panel as "SurfacePanelController"

    Script->>SDef: NSScriptCommand("show panel")
    SDef->>Cmd: init(commandDescription:)
    Cmd->>Cmd: performDefaultImplementation()
    Cmd->>Cmd: AutomationAction(scriptCommandName:)
    Cmd->>Router: perform(.showPanel, engine, openAbout)
    Router->>Engine: activatePanel()
    Engine->>Panel: present hint panel
    Panel-->>Engine: panel shown
    Cmd-->>Script: nil (no reply channel)
```

**Diagram sources**
- [AutomationSupport.swift:20-71](file://Kaname/App/AutomationSupport.swift#L20-L71)
- [AutomationAction.swift:20-48](file://Kaname/Core/Pure/AutomationAction.swift#L20-L48)

```mermaid
sequenceDiagram
    participant Launcher as "Launcher / Shortcuts"
    participant AE as "NSAppleEventManager kAEGetURL"
    participant App as "AppDelegate"
    participant Pending as "pendingAutomation queue"
    participant Router as "AutomationRouter"

    Launcher->>AE: kaname://panel
    AE->>App: applicationDidOpenWithEvent(:url:)
    App->>Pending: append(.showPanel)
    Note over Pending: held until engine.start() finishes
    App->>Engine: start()
    App->>App: flushPendingAutomation()
    App->>Router: perform(action, engine, openAbout)
```

**Diagram sources**
- [AppDelegate.swift:120-200](file://Kaname/App/AppDelegate.swift#L120-L200)
- [AppDelegate.swift:100-120](file://Kaname/App/AppDelegate.swift#L100-L120)

## Detailed Component Analysis

### AppleScript / Automator surface

`Kaname.sdef` declares the Kaname Suite (event class `"Knme"`, code `Knme`). Every command uses a four-character id in mixed case to avoid colliding with codes Apple reserves, and every command maps to the same Cocoa class `KanameAutomationCommand`. The command reads `commandDescription.commandName` and looks the action up, so adding a verb cannot leave a command implemented in one entry point but not the other.

| Command | Event id | Description | Parameters | Return |
| --- | --- | --- | --- | --- |
| `show panel` | `KnmeShPn` | Open the shortcut hint panel for the frontmost app. | None | `nil` |
| `toggle panel` | `KnmeTgPn` | Open the hint panel, or close it if visible. | None | `nil` |
| `show search` | `KnmeShSr` | Open the shortcut search palette. | None | `nil` |
| `toggle surface` | `KnmeTgSf` | Swap between the hint panel and the search palette. | None | `nil` |
| `close surfaces` | `KnmeClSf` | Close the hint panel and the search palette. | None | `nil` |
| `show settings` | `KnmeShSt` | Open the Settings window. | None | `nil` |
| `show conflicts` | `KnmeShCf` | Open the Settings window on the Conflicts page. | None | `nil` |
| `show permissions` | `KnmeShPm` | Open the Permissions window. | None | `nil` |
| `show about` | `KnmeShAb` | Open the standard About panel. | None | `nil` |

**Parameter handling**: All commands are parameterless. Any script supplying parameters is still dispatched, but the command ignores them — a deliberate constraint of the surface.

**Return behaviour**: `performDefaultImplementation` returns `nil`. There is no reply object, and AppleScript consumers must treat success as "the command completed without throwing".

**Error conditions**: An unknown command name produces a warning log line and returns `nil`. Commands require macOS Automation permission for the calling process; denied calls fail at the system level before reaching this class.

**Threading**: The command class is `nonisolated final class KanameAutomationCommand: NSScriptCommand`, and both `init(commandDescription:)` and `performDefaultImplementation()` are marked `nonisolated override`. This is required because the SDK declares these hooks as `nonisolated` while this target defaults to `MainActor` isolation; Swift 6 refuses the override otherwise. The body hops back via `MainActor.assumeIsolated`, the same bridge the workspace observers use.

**Deliberately absent**: anything that runs a menu item, posts a keystroke, writes a setting, or exports a file. The custom surface stays limited to presentation-only actions.

**Section sources**
- [Kaname.sdef:1-56](file://Kaname/Kaname.sdef#L1-L56)
- [AutomationSupport.swift:10-71](file://Kaname/App/AutomationSupport.swift#L10-L71)

### `kaname://` URL handler

`applicationWillFinishLaunching(_:)` installs the event handler for `kInternetEventClass` / `kAEGetURL` before AppKit's own launch handling can install one. Explicit registration is the one path that works for both a cold launch and a URL delivered to the already-running instance, because `NSApplicationDelegate.application(_:open:)` is not reliable for an `LSUIElement` app with a custom `@main`.

A request can arrive before `engine.start()` has run — LaunchServices delivers the event during launch, and an accessory app has no window to wait for. Requests are queued in `pendingAutomation` and flushed after `engine.start()`. This avoids dropping the request (which looks like "the URL did nothing") and avoids touching `engine` early, since its lazy factory builds every window controller.

The URL itself is parsed by `AutomationURL.parse(_:)`, which bounds work on an untrusted string to `maxLength = 256`, rejects userinfo/password/port, normalises the path, and switches on the first path segment. A failure to parse answers `nil` and is logged by the caller.

**Section sources**
- [AppDelegate.swift:120-140](file://Kaname/App/AppDelegate.swift#L120-L140)
- [AppDelegate.swift:100-120](file://Kaname/App/AppDelegate.swift#L100-L120)
- [AutomationAction.swift:49-117](file://Kaname/Core/Pure/AutomationAction.swift#L49-L117)

### Karabiner handshake

#### `KarabinerPanelSignal`

The one-bit message Kaname sends to Karabiner-Elements while the panel is up. Karabiner sits below the session event tap and rewrites events at its virtual keyboard, so a rule firing on the trigger key keeps running while the panel is open and the panel receives the rule's output instead of the modifier press. The one-channel Karabiner reads from the outside is a variable.

| Member | Value | Purpose |
| --- | --- | --- |
| `variableName` | `"kaname_panel"` | Variable name Karabiner rules test. Deliberately one plain word — Karabiner matches literally. |
| `payload(panelIsVisible:)` | `{\"kaname_panel\":1}` or `{\"kaname_panel\":0}` | JSON argument passed to `--set-variables`. |
| `desiredState(panelIsVisible:, isEnabled:)` | `true` when visible and enabled, `false` otherwise | Whether the variable should read `1`. Off means `0` even while the panel is visible, so a switch that is off never leaves a stale `1` behind. |

Rules carry `conditions: [{\"type\": \"variable_unless\", \"name\": \"kaname_panel\", \"value\": 1}]` to apply only while the panel is closed.

**Section sources**
- [KarabinerPanelSignal.swift:1-40](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L1-L40)

#### `KarabinerBridge` transport

`KarabinerBridge` owns only the transport. One `karabiner_cli` run per state change, scheduled on its own queue and coalesced: opening and closing the panel twice in a second costs at most one write per state, and the run loop that just drew the panel never waits for a child process. Failure is deliberately quiet — Karabiner may not be installed, its CLI may be busy, and the write may be refused — none of which interrupts the panel the user asked for. The first failure is logged once; after that the bridge stays silent and retries on the next state change.

| Property | Default | Meaning |
| --- | --- | --- |
| `defaultCLIPath` | `KANAME_KARABINER_CLI` if set, otherwise `/Library/Application Support/org.pqrs/Karabiner-Elements/bin/karabiner_cli` | Where the CLI is expected. No PATH entry carries it. |
| `writeTimeout` | `0.8` seconds | Bounded wait before `terminate()` on a wedged child. |
| `isInstalled` | `FileManager.default.isExecutableFile(atPath: defaultCLIPath)` | Whether Karabiner-Elements is found where Kaname looks. |
| `lastWritten` | `Bool?`, `nil` until first successful write | What the variable is believed to hold. |

**`publish(panelIsVisible:, isEnabled:)`** computes the desired value, stores it under `lock`, marks drain scheduled once, and dispatches `drain()` on the bridge queue. Multiple rapid calls collapse into a single drain.

**`clearAndWait()`** sets `desired = false` then synchronously drains on the bridge queue. Called on the way out because the process is about to end and an async write would be cut in half by the exit. Setting the request and draining once means a wedged `karabiner_cli` costs exactly one `writeTimeout` here rather than being paid for twice.

**`drain()`** loads `desired` and `lastWritten`; if they are equal nothing is said. If the CLI is unavailable it reports the first failure only. Otherwise `write(value)` is called; on success `lastWritten` is updated under lock.

**`write(_:)`** creates a `Process`, sets executable to the CLI path and arguments `[--set-variables, payload]`, redirects both stdout and stderr to `/dev/null` (an unread pipe would fill up and block the child until the timeout), registers a `terminationHandler` connected to a semaphore, and waits bounded by `writeTimeout`. On timeout the child is terminated and reported as failed. Exit status non-zero is also reported as a failure. The termination handler fires from the process's own termination queue, so the wait ends the moment the child exits.

**Error reporting**: `reportFailureOnce(_:)` acquires the lock, records whether failure was already reported, unlocks, and logs a single `Karabiner panel signal not sent: ...` warning at `.settings` level only the first time.

**Diagnosis environment variables**:

| Variable | Purpose |
| --- | --- |
| `KANAME_KARABINER_CLI` | Override the CLI path; supports a fake sleeping CLI to prove the bound on a machine without Karabiner installed. Not user-facing. |
| `KANAME_EXPORT_DIAGNOSTICS` | Headless diagnostics export (documented later). |
| `KANAME_RESCAN_CONFLICTS` | Headless cross-app conflict rescan. |
| `KANAME_SELFTEST` | Diagnostic mode: report what the installed copy sees and quit. |
| `KANAME_PREVIEW` | Preview mode: open a named scenario pane on startup. |

**Section sources**
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)
- [AppDelegate.swift:160-200](file://Kaname/App/AppDelegate.swift#L160-L200)

### External config scanning protocol

Scanners emit `ConfigBinding(chord:title:)`, where `chord` is a `KeyChord` and `title` is a human-readable label. `ConfigBinding` is `Hashable` and `Sendable`; it carries no id, usage key or localisation rules, keeping parsers free of the model so a parser test can assert on a chord and a label without building a model first. Scanning begins from `ConfigFileScanner.scan(homeDirectory:tools:)`, which iterates `ConfigTool.allCases` in order and accumulates into `ConfigScanResult(items:counts:unreadable:scannedAt)`.

| Tool | Config file(s) | Binding shape | Special rules |
| --- | --- | --- | --- |
| Karabiner-Elements | `~/.config/karabiner/karabiner.json` | One binding per manipulator whose `from.mandatory` list is non-empty. | Simple modifications remapping one key to another are ignored; a bare-key remap is treated as a remap, not a shortcut. Title falls back to `"Karabiner rule"`. |
| skhd | `~/.config/skhd/skhdrc`, then `~/.skhdrc` | `mod - key : command`. | Split on the last `" - "` because a key can contain a dash. Mode declarations (`::` and `mode < ...`) are skipped. `hyper` expands to command+option+shift+control; `meh` to option+shift+control. A line with no modifiers is not a shortcut. |
| Keyboard Maestro | `~/Library/Application Support/Keyboard Maestro/Keyboard Maestro Macros.plist` | Enabled macros whose triggers include `MacroTriggerType == "HotKey"`. | Disabled groups/macro are skipped. Accepted as either a wrapped `MacroGroups` array or a bare group array. Group name prepends to macro name. |
| BetterTouchTool | `~/Library/Application Support/BetterTouchTool` (newest matching store) | Rows from `ZBTTBASEENTITY` where `BTTTriggerClass == "BTTTriggerTypeKeyboardShortcut"`. | Store opened read-only via `SQLITE_OPEN_READONLY`. Both `BTTEnabled` and `BTTEnabled2` zero mean disabled. App-scoped rows (parent chain resolving to something other than `BT.G`) are skipped. Key code `-1` is layout-adaptive and falls back to `BTTLayoutIndependentChar`. Parent chain walk bounded to 32 hops. |
| Hammerspoon | `~/.hammerspoon/init.lua` | Matches `hs.hotkey.bind(...)` calls whose modifiers and key arguments are literal. | Non-literal modifier tables or identifiers are skipped. Long comments `--[[ ... ]]` and `--` line comments are stripped first. Third argument is used as title when a non-empty string literal. |
| Alfred | `~/Library/Application Support/Alfred/Alfred.alfredpreferences/workflows` | Workflow objects with `type == "alfred.workflow.trigger.hotkey"`. | Disabled workflows are dropped entirely. Triggers with empty `hotstring` are skipped even if keycode/modifier are set. `prefs.json` `current` field is followed first to find the real bundle location. |

**Shared scanner contract**:

- `scan(homeDirectory:fileManager:)` returns `[]` when the tool is not installed or the file cannot be read — an absent file is identical to an unreadable one for the caller.
- Each scanner splits into a pure `parse` taking text/data/plist and a `scan` locating the file.
- All scans respect `maxConfigBytes = 50 MB`.
- `ConfigScanResult.counts[tool]` records how many shortcuts each tool contributed, including empty contributions, so a missing tool is distinguishable from a broken one.
- `unreadable` collects tools whose file exists but could not be parsed.

**Section sources**
- [ConfigFileScanner.swift:1-226](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L226)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [KarabinerScanner.swift:1-107](file://Kaname/Core/Pure/KarabinerScanner.swift#L1-L107)
- [SkhdScanner.swift:1-87](file://Kaname/Core/Pure/SkhdScanner.swift#L1-L87)
- [KeyboardMaestroScanner.swift:1-74](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L1-L74)
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)
- [HammerspoonScanner.swift:1-200](file://Kaname/Core/Pure/HammerspoonScanner.swift#L1-L200)
- [AlfredScanner.swift:1-97](file://Kaname/Core/Pure/AlfredScanner.swift#L1-L97)

### Settings envelope

`SettingsPayload` is the on-disk envelope for `settings.json`:

| Field | Type | Description |
| --- | --- | --- |
| `schemaVersion` | `Int` | Version written by the current build; read by every migrator step comparison. |
| `settings` | `AppSettingsSnapshot` | The persisted settings record. |

**Migration rules**:

- Every field decodes with `decodeIfPresent`, so an older payload has never lost anything and an unknown key is simply ignored and disappears on the next save. There is therefore no rewrite step yet.
- The version is *read*, not only written: that is what tells a future change where to add its step, and it lets the app report that it upgraded a file from an older build.
- `isOutdated(_:)` returns true when `schemaVersion < currentSchemaVersion`.
- `canAutomaticallyRewrite(schemaVersion:)` returns true only when `schemaVersion <= currentSchemaVersion`. A file from a newer build is shown from the decoded subset but every automatic write is refused so the original file survives a downgrade.
- `isFuture(_:)` is `!canAutomaticallyRewrite(...)`.

**Step history**:

| Step | Change | Migration applied |
| --- | --- | --- |
| v3 | Old default pair (↩ runs, ⌘↩ copies) | Migrated only when the stored values match the exact legacy defaults. |
| v5 | Four-way `triggerMode` split into independent switches, gesture and key | `disabled` turns hotkeys off; `holdModifiers` and `doubleTapCommand` set gesture/key accordingly. |
| v6 | Added `panelOrder`; v7 removed `doubleTapWindow` | Nothing to rewrite — defaults reproduce prior behaviour. Legacy key never written back. |
| v9 | Added `showConfigToolsInPanel` | Set to `false` on files earlier than v9. |
| v13 | Split layout settings between the two surfaces | Copies hint panel `keyStyle`/`keyPosition` into palette counterparts for pre-v13 files. |
| v8/v10/v11 | Added `pagingPairs`, `usageSortField`, `karabinerPanelSignalEnabled` | No steps — tolerant decode supplies defaults. |

The migrator clears `triggerMode` before returning `settings.normalized()`.

**Section settings tab mapping**:

| Settings tab | Keys surfaced |
| --- | --- |
| Triggering | `modifierTriggerEnabled`, `hotkeyTriggerEnabled`, `triggerGesture`, `triggerKey`, `holdDelay`, `panelHotkey`, `searchHotkey`, `switchHotkey` |
| Hint panel layout | `panelPlacement`, `fixedPanelWidth`, `fixedPanelHeight`, `keyStyle`, `keyPosition`, `panelOrder`, `columnCount`, `showExecutedHUD`, `autoAuditUnreachableShortcuts` |
| Search palette layout | `searchPlacement`, `searchKeyStyle`, `searchKeyPosition`, `searchOrder`, `maxItemsPerPage` |
| General / Appearance | `theme`, `language`, `showDockIcon`, `showAppleMenu`, `includeBuiltInCatalog` |
| Tools | `scanConfigFiles`, `showConfigToolsInPanel` |
| Diagnostics | `diagnosticsEnabled`, `verboseDiagnostics` |
| Usage | `usageSortField`, `excludeBundleIDs` |

**Section sources**
- [SettingsPayload.swift:1-110](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L110)
- [AppSettingsModel.swift:1-200](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L200)

### Diagnostics output schema

`DiagnosticsReportBuilder.report(_:)` assembles a JSON report. Everything passing through it goes first through `DiagnosticsRedactor.jsonData(payload, homePrefix:)`, so the report contains other applications' window titles and the raw settings blob but only after redaction.

**Top-level fields**:

| Field | Type | Source |
| --- | --- | --- |
| `generatedAt` | ISO 8601 string | `input.generatedAt`. Pinned by the caller so tests produce stable output. |
| `version` | String | `AppVersion.display(shortVersion:commit:)` using `CFBundleShortVersionString` and `KanameCommit`. |
| `build` | String | `CFBundleVersion`, falling back to `"?"`. |
| `bundleID` | String | `Bundle.main.bundleIdentifier`. |
| `bundlePath` | String | `Bundle.main.bundlePath`. |
| `macOS` | String | `ProcessInfo.processInfo.operatingSystemVersionString`. |
| `schemaVersion` | Int | `AppSettingsSnapshot.currentSchemaVersion`. |
| `sanitizerFailedPatterns` | `[String]` | `Sanitizer.failedPatterns`. Empty is the only acceptable value. |
| `hasAccessibility` | Bool | `input.hasAccessibility`. |
| `hasInputMonitoring` | Bool | `input.hasInputMonitoring`. |
| `isListening` | Bool | `input.isListening`. |
| `catalogSize` | Int | `input.catalogSize`. |
| `frontmost` | String | `input.frontmostName`. |
| `frontmostBundleID` | String | `input.frontmostBundleID`. |
| `usedBuiltInCatalog` | Bool | `input.usedBuiltInCatalog`. |
| `panelSelectionIndex` | Int | Index of the selected row. |
| `panelRowCount` | Int | Number of rows rendered. |
| `prefix` | String | Already-rendered prefix text — how a chord is spelled is the panel's decision. |
| `scanDuration` | Number | Milliseconds spent scanning. |
| `scanState` | String | `input.scanState.diagnosticCode`. Stable spelling shared with the file log. |
| `conflicts` | Int | `input.conflictCount`. |
| `systemHotkeys` | Int | `input.systemBindingCount`. |
| `usageTracked` | Int | `input.usageTracked`. |
| `usageTotalPresses` | Int | `input.usageTotalPresses`. |
| `favorites` | Int | `input.favoriteCount`. |
| `dataFolder` | String | `input.dataFolderPath`, home-prefix replaced with `~`. |
| `windowTitles` | `[String]` | `input.windowTitles`, redacted. |
| `logCommand` | String | Shell command quoting the bundle ID for `log show --last 10m`. |
| `crashRecoveryErrors` | `[String]` | Absent when clean. |
| `actionMirrorError` | String | Absent when clean. |
| `logLinesDropped` | Int | Present only when greater than zero. |
| `settings` | Object | Full encoded settings snapshot. On failure, absent and `settingsError` is inserted. |
| `settingsError` | String | Absent when encoding succeeded. |
| `redactedFields` | `[String]` | Inserted only when at least one field changed; sorted. |

**`DiagnosticsRedactor` rules**: walks every string value in the payload recursively, applies `Sanitizer.redact`, records each dotted path that changed (top-level values recorded as `"?"`), replaces the user home prefix with `~`, and outputs pretty-printed JSON with sorted keys. Numeric, boolean and null values pass through unchanged. Arrays are walked element-by-element without index components in the path. Keys themselves are never treated as user data.

**Zip contents produced by `DiagnosticsExporter.export(to:settings:now:)`**:

| Entry | Written by | Redacted |
| --- | --- | --- |
| `session-info.json` | `SessionInfo` + `DiagnosticsRedactor` | Yes |
| `logs/` | `copyContents(of:into:)` excluding `session.active`, `last-actions.json`, `*.partial` | Log files already redacted at `FileLogStore` write boundary |
| `crash/` | Same copy routine | Crash fragments |
| `README.md` | Standard template | N/A |

`SessionInfo` fields:

| Field | Type | Description |
| --- | --- | --- |
| `generatedAt` | String | ISO 8601 timestamp pinned by the caller. |
| `appVersion` | String | `DeviceInfo.appVersion`. |
| `appBuild` | String | `DeviceInfo.appBuild`. |
| `macOSVersion` | String | `DeviceInfo.macOSVersion`. |
| `modelIdentifier` | String | `DeviceInfo.modelIdentifier`. |
| `uptimeSeconds` | Int | `ProcessInfo.processInfo.systemUptime`. |
| `locale` | String | `Locale.current.identifier`. |
| `accessibilityGranted` | Bool | `PermissionCenter.hasAccessibility`. |
| `inputMonitoringGranted` | Bool | `PermissionCenter.hasInputMonitoring`. |
| `diagnosticsEnabled` | Bool | `settings.diagnosticsEnabled`. |
| `verboseEnabled` | Bool | `settings.verboseDiagnostics`. |
| `settingsSummary` | `[String:String]` | Enum-valued settings only — enough to reproduce a layout bug without app-usage profiles. |
| `logFiles` | `[String]` | Copied log filenames, sorted. |
| `crashFiles` | `[String]` | Copied crash filenames, sorted. |
| `logFilesError` | `String?` | Absent when the logs folder was fully read. |
| `crashFilesError` | `String?` | Absent when the crash folder was fully read. |
| `sanitizerFailedPatterns` | `[String]` | Redaction patterns that did not compile. |
| `crashRecoveryErrors` | `[String]?` | Absent when clean. |
| `actionMirrorError` | `String?` | Absent when clean. |
| `logLinesDropped` | `Int?` | Absent when zero. |

`summary(of:)` enumerates `modifierTriggerEnabled`, `hotkeyTriggerEnabled`, `triggerGesture`, `triggerKey`, `panelPlacement`, `panelTheme`, `keyStyle`, `keyPosition`, `columnCount`, `searchPlacement`, `searchKeyStyle`, `searchKeyPosition`, `searchOrder`, `maxItemsPerPage`, `language`, `usageSortField`, `showAppleMenu`, `scanConfigFiles`, `includeBuiltInCatalog`.

**Archive creation**: `ditto` is invoked with `-c -k --sequesterRsrc --keepParent`. Wait is bounded at 20 seconds; on timeout the process is terminated and `archiveTimedOut` is thrown. Success requires termination status zero and an existing destination file. Errors: `archiveFailed`, `archiveTimedOut`, `manifestFailed`.

**Section sources**
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [DiagnosticsExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [ScanState.swift:1-36](file://Kaname/Core/Pure/ScanState.swift#L1-L36)

### Public KanameCore types exported by Package.swift

`Package.swift` defines the `KanameCore` product targeting `Kaname/Core/Pure` with Swift 6 language mode and `StrictConcurrency` enabled. Platforms: `.macOS(.v14)`. The comment states the explicit rationale: "the pure layer is where the migration ends up, so it is checked first: a new non-`Sendable` decision type fails here long before it can reach a tap callback." This means any type in the package target that breaks Sendability fails the build before it can leak into asynchronous callbacks.

**Core value types used across the external protocols**:

| Type | Conformance | Field definitions / rules |
| --- | --- | --- |
| `AutomationAction` | `String`, `CaseIterable`, `Sendable`, `nonisolated` | Nine presentation-only cases; `scriptCommandName` maps each to its sdef verb; `init?(scriptCommandName:)` reverses via `allCases`. |
| `AutomationURL` | `nonisolated` | `scheme = "kaname"`, `maxLength = 256`, `parse(_:) -> AutomationAction?`. Closes on userinfo/password/port/unknown path. |
| `ConfigBinding` | `Hashable`, `Sendable` | `chord: KeyChord`, `title: String`. No id, usage key or localisation. |
| `ConfigScanResult` | `Sendable`, `Equatable` | `items: [BindingItem]`, `counts: [ConfigTool: Int]`, `unreadable: Set<ConfigTool>`, `scannedAt: Date`, `totalCount`. |
| `ConfigTool` | `String`, `Codable`, `CaseIterable`, `Hashable`, `Sendable`, `Identifiable` | Six cases with `displayName`, `layer` and `relativeSearchPaths`. |
| `KeyChord` | `Hashable`, `Codable`, `Sendable` | Composite of `KeyStep` sequence; see below. |
| `ModifierSet` | `OptionSet`, `Hashable`, `Codable`, `Sendable`, `ExpressibleByArrayLiteral` | `rawValue: Int`. Members: `.control`, `.option`, `.shift`, `.command`, `.function` (Globe/Fn). Canonical ordering: Control, Option, Shift, Command. Display ordering: function, control, option, shift, command. Methods: `isSuperset(of:)`, `subtracting(_:)`, `ordered`, `count`. |
| `KeyToken` | `Hashable`, `Codable`, `Sendable`, `Comparable`, `ExpressibleByStringLiteral` | `raw: String`, lowercased on construction/decode. Predefined: `escape`, `backspace`, `forwardDelete`, `space`. Ordering via `KeyOrder.compare`. |
| `KeyOrder` | `nonisolated` | `category(_:)` and `compare(_:_:)`. Blocks: letters (with F-keys in alphabetical position), digits, other printables, named keys. |
| `KeyStep` | `Hashable`, `Codable`, `Sendable` | `modifiers: ModifierSet`, `key: KeyToken?`, `alternates: [KeyToken]`. `isModifierOnly`, `matches(_:)`. Factory: `modifiersOnly(_:)`, `combo(_:_:alternates:)`. |
| `ScanState` | `Equatable`, `Sendable` | `ok`, `noMenus`, `menuBarUnavailable`, `permissionDenied`. `diagnosticCode`: `"ok"`, `"noMenus"`, `"menuBarUnavailable"`, `"permissionDenied"`. |
| `DiagLevel` | `Int`, `CaseIterable`, `Comparable`, `Sendable` | `verbose=0`, `debug=1`, `info=2`, `warning=3`, `error=4`. `character`: `V`, `D`, `I`, `W`, `E`. |
| `DiagTag` | `String`, `CaseIterable`, `Sendable` | `start`, `perm`, `tap`, `scan`, `inject`, `net`, `run`, `settings`, `ui`, `crash`, `exit`, `export`. `keyword`: `"[<tag>]"`. |
| `ActionRecord` | `Codable`, `Equatable`, `Sendable` | `ts: TimeInterval`, `action: String`, `target: String?`. Seconds since 1970. |
| `AppVersion` | `nonisolated` | `shortCommitLength = 7`. `display(shortVersion:commit:)` → `"v<ver> (<hash>)"`. `shortCommit(_:)` preserves the suffix (`fe9e2c0-dirty`) after truncating only hex digits. Bundle extension `kanameVersionDisplay`. |
| `DiagnosticsReportBuilder.Input` | `nonisolated` | See Diagnostics schema table above. |
| `DiagnosticsExporter.SessionInfo` | `Codable` | See zip schema table above. |

**Valid values and transformation rules**:

- `ModifierSet` encodes as a single `Int`; decoding uses `singleValueContainer().decode(Int.self)`.
- `KeyToken` lowercases on decode, so stored tokens are always lowercase.
- `KeyStep.matches(_:)` considers alternates bidirectional — if either side lists the other's token, they match.
- `KeyOrder` ranks special named keys (`return`=0, `tab`=1, `space`=2, `delete`=3, `fdelete`=4, `esc`=5, arrows/page/home/end/pageup/pagedown/help).
- `ScanState.diagnosticCode` provides a stable spelling used in both the file log and the diagnostics report, so a grep finds both.
- `DiagLevel` implements `<` on `rawValue`; `DiagTag.keyword` emits `[tag]` format.

**Backwards compatibility expectations**:

- `SettingsPayload` tolerates unknown keys and older missing keys through `decodeIfPresent`.
- `ScanState` and `DiagLevel`/`DiagTag` use stable string spellings precisely so log-based searches remain stable across versions.
- `AppVersion` prefers the stamped commit over `CFBundleVersion`, reporting `"unknown"` rather than leaking a repeatable marketing number.
- `ConfigBinding` deliberately omits mutable identity and ownership fields, so scanners produce an identical shape regardless of who built the `BindingItem` wrapper around it.

**Deprecation guidance**: The `triggerMode` field in `AppSettingsSnapshot` is documented as a legacy field — read once by `SettingsMigrator` then cleared, never written back. Similarly, `DoubleTapTiming`, `HyperEscape`, `MenuCachePolicy`, `RecordingPolicy` and others follow the pattern of storing a canonical representation while tolerating legacy shapes on decode. Consumers reading `AppSettingsSnapshot` should ignore `triggerMode` after migration and rely on the derived `hotkeyTriggerEnabled`/`modifierTriggerEnabled`/`triggerGesture`/`triggerKey` trio.

**Section sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)
- [AppVersion.swift:1-56](file://Kaname/Core/Pure/AppVersion.swift#L1-L56)
- [DiagModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)
- [AppSettingsModel.swift:1-200](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L200)

## Dependency Analysis

```mermaid
graph LR
    SDef["Kaname.sdef"] --> Cmd["KanameAutomationCommand"]
    Cmd --> Action["AutomationAction"]
    Action --> Router["AutomationRouter"]
    Router --> Engine["ShortcutEngine"]
    Engine --> Panel["SurfacePanelController"]
    Engine --> Session["PanelSession"]
    Session --> Presenter["PresentationPorts"]
    AppDelegate["AppDelegate"] --> AE["NSAppleEventManager"]
    Bridge["KarabinerBridge"] --> Signal["KarabinerPanelSignal"]
    Bridge --> CLI["karabiner_cli --set-variables"]
    Builder["DiagnosticsReportBuilder"] --> Redactor["DiagnosticsRedactor"]
    Exporter["DiagnosticsExporter"] --> Redactor
    Exporter --> Store["DataDirectory"]
    Scanner["ConfigFileScanner"] --> KS["KarabinerScanner"]
    Scanner --> SS["SkhdScanner"]
    Scanner --> KM["KeyboardMaestroScanner"]
    Scanner --> BTT["BetterTouchToolScanner"]
    Scanner --> HS["HammerspoonScanner"]
    Scanner --> AF["AlfredScanner"]
```

**Diagram sources**
- [Kaname.sdef:15-56](file://Kaname/Kaname.sdef#L15-L56)
- [AutomationSupport.swift:10-71](file://Kaname/App/AutomationSupport.swift#L10-L71)
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [ConfigFileScanner.swift:1-226](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L226)

**Coupling and cohesion observations**:

- `KanameAutomationCommand` depends only on `AutomationAction` and `Diag`, with no AppKit import — the command class is pure apart from the `@objc` requirement.
- `AutomationRouter` depends only on `ShortcutEngine` and the `openAbout` closure, keeping the UI dependency out of the core.
- `KarabinerBridge` depends only on `KarabinerPanelSignal` and `Diag`; the actual `Process` plumbing is private.
- `DiagnosticsReportBuilder.Input` is an `@unchecked Sendable` parameter object carrying every fact, avoiding twenty-two arguments and making the report constructible from test values.
- Scan results flow outward through `ConfigScanResult`, with `ConfigTool` providing a stable identity for counts and colours.

**Potential circular dependencies**: None observed. `Kaname/Core/Pure` is the leaf package target with no imports of AppKit or Engine modules. `KarabinerBridge` lives in `Core/Services` and is imported only by engine/session code, not by `Core/Pure`.

**External integration points**:

| Point | Contract |
| --- | --- |
| AppleScript dictionary | Nine verbs, event class `"Knme"`, four-character mixed-case ids, no parameters, return `nil`. |
| `NSAppleEventManager kAEGetURL` | `kaname://` paths mapped by `AutomationURL.parse(_:)`; max 256 chars; reject userinfo/password/port. |
| `karabiner_cli` subprocess | Arguments `[--set-variables, {\"kaname_panel\":1\|0}]`; stdout/stderr to `/dev/null`; terminate on 0.8 s timeout; exit code must be 0. |
| `DiagnosticsExporter.export` | Throws only when nothing usable could be produced; archive timed out at 20 s. |
| Environment variables | `KANAME_KARABINER_CLI`, `KANAME_EXPORT_DIAGNOSTICS`, `KANAME_RESCAN_CONFLICTS`, `KANAME_SELFTEST`, `KANAME_PREVIEW`. |

**Section sources**
- [Kaname.sdef:1-56](file://Kaname/Kaname.sdef#L1-L56)
- [AutomationAction.swift:1-117](file://Kaname/Core/Pure/AutomationAction.swift#L1-L117)
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)
- [DiagnosticsExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)

## Performance Considerations

- **GURL queueing** — `pendingAutomation` holds requests until `engine.start()` completes, avoiding a windowless early dispatch without allocating per-request structs beyond a few `AutomationAction` values.
- **Karabiner bridge coalescing** — multiple `publish` calls within one drain cycle collapse into a single `karabiner_cli` invocation; the queue is created with QoS `.utility` so panel drawing never blocks on it.
- **Write timeout** — `writeTimeout = 0.8 s` prevents a wedged Karabiner daemon from holding a quit hostage. The 20 s ditto timeout in the exporter follows the same discipline.
- **Config file size cap** — `maxConfigBytes = 50 MB` rejects oversized or symlink-ed inputs before allocation.
- **BetterTouchTool parent walk** — bounded to 32 hops to avoid a cyclic chain hanging the scan.
- **Diagnostics build** — `DiagnosticsReportBuilder.report(_:)` performs a single redaction pass over the assembled payload rather than at each field, matching the boundary discipline used by `FileLogStore`.
- **Failure deduplication** — `KarabinerBridge.reportFailureOnce(_:)` logs at most one warning per bridge lifetime; repeated failures stay silent.

**Section sources**
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)
- [ConfigFileScanner.swift:1-226](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L226)
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)

## Troubleshooting Guide

**AppleScript command does nothing**:
1. Verify the calling process has Automation permission. Commands that arrive from an unauthorised process are rejected at the system level.
2. Confirm the verb spelling matches `Kaname.sdef` exactly, e.g. `show panel`, `toggle surface`, `close surfaces`.
3. Check the log for `automation: rejected unknown AppleScript command '<name>'`.

**URL appears to do nothing**:
1. Inspect for a hidden user/pass/port component; `kaname://panel@host` is rejected because userinfo is rejected.
2. Remember query strings are ignored — `kaname://panel?x` and `kaname://panel` behave identically.
3. Excess segments are rejected, so `kaname://settings/conflicts/x` does not match `settings/conflicts`.
4. Confirm the request is not arriving before `engine.start()`; if it does, verify `flushPendingAutomation` ran after startup.

**Karabiner panel signal not sent**:
1. Log line `Karabiner panel signal not sent: karabiner_cli not found at <path>` means the CLI is absent or not executable.
2. `karabiner_cli exited <code> on {"kaname_panel":...}` indicates the child exited with a non-zero status.
3. `karabiner_cli did not exit within 0.8s` indicates a wedged daemon; the child is terminated and the write is reported as failed.
4. The setting persists off even while the panel is visible — a deliberately chosen `desiredState` so the switch genuinely suppresses the rule.
5. Use `KANAME_KARABINER_CLI=/path/to/fake-cli` to prove the bound without a real Karabiner installation.

**Diagnostics report missing fields**:
1. `settingsError` appears when the settings snapshot cannot encode — the rest of the report is still valid and attached.
2. `logLinesDropped` > 0 means the attached log has holes due to the daily cap.
3. `crashRecoveryErrors` is populated when launch-time recovery left fragments behind.
4. `sanitizerFailedPatterns` must be empty; a non-empty list means log lines reached disk and the archive unredacted.

**Diagnostics zip incomplete**:
1. `logFilesError` / `crashFilesError` describe why the corresponding folder was not fully copied.
2. Temporary files `session.active`, `last-actions.json` and `*.partial` are excluded from the archive.
3. `archiveTimedOut` occurs when `ditto` exceeded 20 s, typically because the destination is an unreachable network volume.

**Section sources**
- [AutomationSupport.swift:20-36](file://Kaname/App/AutomationSupport.swift#L20-L36)
- [KarabinerBridge.swift:140-177](file://Kaname/Core/Services/KarabinerBridge.swift#L140-L177)
- [DiagnosticsReportBuilder.swift:90-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L90-L134)
- [DiagnosticsExporter.swift:200-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L200-L268)

## Conclusion

Kaname's external surface is intentionally minimal: nine parameterless, presentation-only AppleScript verbs and a closed `kaname://` URL whitelist, all converging on `AutomationAction`. That convergence is the central design guarantee — a verb cannot be added in one entry point and silently absent in the other.

The Karabiner handshake is equally constrained: one variable, one numeric value, one bounded subprocess run per state change, with an explicit 0.8-second termination path and a first-failure-only log policy. The `clearAndWait` exit path guarantees the variable is driven to `0` without paying the timeout twice.

The configuration scanning protocol standardises on `ConfigBinding(chord:title:)` and `ConfigScanResult`, with `ConfigTool` naming the contributor, its stack layer and its search paths. Adding a source means adding one `ConfigTool` case, one scanner file implementing the agreed `scan(homeDirectory:fileManager:) -> [ConfigBinding]` signature and its parsing helpers.

The settings envelope migrates strictly forward through `SettingsPayload.schemaVersion`, refusing to overwrite a newer-on-disk file. The diagnostics schema pairs a stable, redacted report with a zipped archive containing `session-info.json`, `logs/` and `crash/`, where every writable field documents whether it was absent or merely empty.

Finally, `Package.swift` enforces Sendability at the package target boundary so a concurrency violation fails the build before reaching a tap callback — the same strictness the documentation recommends for any future public type added to the pure layer.