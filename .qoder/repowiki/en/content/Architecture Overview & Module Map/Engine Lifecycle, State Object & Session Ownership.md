# Engine Lifecycle, State Object & Session Ownership

<cite>
**Referenced Files in This Document**
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [EngineState.swift](file://Kaname/Core/Engine/EngineState.swift)
- [PanelSession.swift](file://Kaname/Core/Engine/PanelSession.swift)
- [CatalogCoordinator.swift](file://Kameleon/Core/Engine/CatalogCoordinator.swift)
- [SearchSession.swift](file://Kameleon/Core/Engine/SearchSession.swift)
- [LiveTestCoordinator.swift](file://Kameleon/Core/Engine/LiveTestCoordinator.swift)
- [DiagnosticsReporter.swift](file://Kameleon/Core/Engine/DiagnosticsReporter.swift)
- [RowRunner.swift](file://Kameleon/Core/Engine/RowRunner.swift)
- [KeyboardMonitor.swift](file://Kameleon/Core/Input/KeyboardMonitor.swift)
- [SessionOwnership.swift](file://Kameleon/Core/Pure/SessionOwnership.swift)
- [TriggerNarrowGate.swift](file://Kameleon/Core/Pure/TriggerNarrowGate.swift)
- [ScanRequestGate.swift](file://Kameleon/Core/Pure/ScanRequestGate.swift)
</cite>

## Table of Contents
1. Introduction
2. Project Structure
3. Core Components
4. Architecture Overview
5. Detailed Component Analysis
6. Dependency Analysis
7. Performance Considerations
8. Troubleshooting Guide
9. Conclusion

## Introduction

This document explains Kaname's orchestrator layer with a focus on `ShortcutEngine`. It clarifies the split between one long-lived state object and several short-lived session objects, describes every collaborator and its lifetime, traces the three main invocation sequences (trigger, execution, search), and analyzes the gate mechanisms that keep input and scanning safe against stale work.

The central idea is straightforward: `ShortcutEngine` coordinates. `EngineState` is the single published model that the UI binds to. Every transient surface — the shortcut panel, the search palette, the live test flow, and the diagnostics report — owns its own session object and is created when the surface appears and released when it disappears. `SessionOwnership` tracks which asynchronous work belongs to which visible surface so that one interaction cannot affect another after the user has moved on.

## Project Structure

The engine layer sits under `Core/Engine`, drawing on pure policy types from `Core/Pure`, cross-cutting services from `Core/Services`, storage through `Core/Storage`, accessibility data from `Core/AX`, and global input from `Core/Input`.

```mermaid
graph TB
    subgraph "Input"
        KM["KeyboardMonitor"]
    end

    subgraph "Engine"
        SE["ShortcutEngine"]
        ES["EngineState"]
        CC["CatalogCoordinator"]
        PS["PanelSession"]
        SS["SearchSession"]
        RTC["LiveTestCoordinator"]
        DR["DiagnosticsReporter"]
        RR["RowRunner"]
    end

    subgraph "Pure"
        SO["SessionOwnership"]
        TNG["TriggerNarrowGate"]
        SRG["ScanRequestGate"]
    end

    subgraph "Support"
        SS2["SettingsStore"]
        US["UsageStore"]
        L10N["Localization"]
        AP["AppPermissions"]
        ACD["AppContextService"]
        CL["CatalogLoader"]
        AD["AppDirectory"]
        KB["KarabinerBridge"]
        UC["UpdateChecker"]
    end

    KM --> SE
    SE --> ES
    SE --> CC
    SE --> PS
    SE --> SS
    SE --> RTC
    SE --> DR
    SE --> RR
    SE --> SO
    CC --> SRG
    PS --> TNG
    RR --> SE
```

**Diagram sources**
- [ShortcutEngine.swift](file://Kameleon/Core/Engine/ShortcutEngine.swift)
- [EngineState.swift](file://Kameleon/Core/Engine/EngineState.swift)
- [PanelSession.swift](file://Kameleon/Core/Engine/PanelSession.swift)
- [CatalogCoordinator.swift](file://Kameleon/Core/Engine/CatalogCoordinator.swift)
- [SearchSession.swift](file://Kameleon/Core/Engine/SearchSession.swift)
- [LiveTestCoordinator.swift](file://Kameleon/Core/Engine/LiveTestCoordinator.swift)
- [DiagnosticsReporter.swift](file://Kameleon/Core/Engine/DiagnosticsReporter.swift)
- [RowRunner.swift](file://Kameleon/Core/Engine/RowRunner.swift)
- [KeyboardMonitor.swift](file://Kameleon/Core/Input/KeyboardMonitor.swift)
- [SessionOwnership.swift](file://Kameleon/Core/Pure/SessionOwnership.swift)
- [TriggerNarrowGate.swift](file://Kameleon/Core/Pure/TriggerNarrowGate.swift)
- [ScanRequestGate.swift](file://Kameleon/Core/Pure/ScanRequestGate.swift)

The file structure separates responsibilities cleanly:

| Area | Responsibility |
|---|---|
| `Core/Engine` | Orchestrates input, catalog loading, ranking, panels, search, testing, diagnostics, and row execution. |
| `Core/Pure` | Pure decision types, gates, models, policies, and scanners without owning side effects. |
| `Core/Services` | External integrations such as Karabiner notifications, localization, crash logging, and update checking. |
| `Core/Storage` | Persistent settings and usage records. |
| `Core/AX` | Accessibility reads, app directories, permission tracking, and menu bar scans. |
| `Core/Input` | Global event taps, modifier flags, chord injection, and keyboard routing helpers. |

## Core Components

### ShortcutEngine

`ShortcutEngine` is a `@MainActor final class` and the single entry point into the orchestration layer. Its design intent is explicit: it performs only decisions and dispatches real work. Catalog access stays in `MenuScanner`, persistence stays in the stores, and rendering stays in SwiftUI.

Its collaborators are declared at construction time and fall into two groups.

**Direct collaborators** — held for the whole engine lifetime:

| Collaborator | Type | Lifetime | Responsibility |
|---|---|---|---|
| `state` | `EngineState` | Same as engine | The only published model; holds panel state, prefix, pending modifiers, catalog snapshots, caches, and in-flight tasks. |
| `settingsStore` | `SettingsStore` | Same as engine | Settings snapshots, hotkey targets, recording policy, and persistent preferences. |
| `usageStore` | `UsageStore` | Same as engine | Favorite status, usage counts, total presses, and the data folder URL. |
| `localization` | `Localization` | Same as engine | User-facing messages used by the panel, search, runner, and diagnostics. |
| `permissions` | `AppPermissions` | Same as engine | Accessibility and input monitoring status, driven from TCC or preview mode. |
| `monitor` | `KeyboardMonitor` | Same as engine | Global key tap, swallow rules, modifier swallowing, captured keys, mouse outside-click handling, and the watchdog. |
| `appContext` | `AppContextService` | Same as engine | Frontmost app identity, bundle ID, and name. |
| `catalogLoader` | `CatalogLoader` | Same as engine | Catalog queries, element resolution, and cache management. |
| `appDirectory` | `AppDirectory` | Same as engine | Application directory lookups needed for conflict ownership. |
| `karabiner` | `KarabinerBridge` | Same as engine | Tells Karabiner whether a panel is on screen so the panel-aware rule stands down. |
| `updateChecker` | `UpdateChecker` | Same as engine | Background update checks reported through the panel. |
| `presenters` | `EnginePresenters` | Lazy | Panels owned by the App layer; constructed lazily to break the cycle where controllers need the engine in their initializers. |

**Lazy collaborators** — constructed once, the first time they are used:

| Collaborator | Construction triggers | Responsibility |
|---|---|---|
| `conflicts` | First request | Cross-app conflict scan, keyed off engine-owned app naming. |
| `bindingEditor` | First request | Record-and-edit bindings while applying Karabiner swallowing. |
| `rowRunner` | First request | Resolve elements, run rows, replay chords, record usage, and refuse restricted actions. |
| `catalogCoordinator` | First request | Decide what to scan, manage generations, publish results, and recompute conflicts. |
| `liveTest` | First request | Listen for a chord, poll the tester, and publish verdicts. |
| `search` | First request | Search palette lifecycle, scope selection, query ranking, and search-origin execution. |
| `panel` | First request | Rows, ordering, paging, selection, navigation, and row actions. |
| `diagnostics` | First request | Build a JSON report from current visible state. |

### EngineState

`EngineState` is an `@Observable @MainActor final class` and the bridge between coordination and presentation. It is observable so views can bind directly to fields such as `state.panel`, `state.search.query`, and `state.prefix`. It deliberately combines two categories in one object rather than one per subsystem:

1. **Published state** — everything the UI observes, including panel contents, settings snapshot, scan status, conflicts, search snapshot, system bindings, live-test state, and running applications.
2. **Session state** - values mutated during an active interaction but not drawn verbatim by the UI: the engine phase, the composed prefix, physically held and latched modifiers, the previous-modifier set, modifier double-tap state, hyper-escape state, modifier-tap tracking, and timing logs.
3. **Caches** — catalog snapshots, generation counters, ordered-hit cache, row-budget cache, filter corpus, usage breakdown, and conflict IDs.
4. **Search scope** — scoped application catalog, process identifier, corpus key, and index.
5. **In-flight tasks** - armed task, completion highlight task, injection hand-off task, plus two `SessionOwnership` trackers.

Two ownership tokens matter for correctness:

- `injectionOwnership` guards the delayed key injection that can outlive a closed surface.
- `surfaceOwnership` covers both panel and palette sessions, exposing `beginSurfaceSession()` and the shared `surfaceSessionToken`.

`beginSurfaceSession()` cancels any prior injection, cancels and clears the pending search-run task, and advances the epoch returned by `surfaceOwnership`. That token is then compared before deferred search activation or injected keystrokes proceed.

### Session Objects

Four session objects are constructed once inside the engine and owned until their surface closes.

| Session | Owns | Bound to | Created / Disowned |
|---|---|---|---|
| `PanelSession` | Rows, ordering, page size, selection, filtering, tool sections, trigger audit, disabled notices. | The panel window and its visible rows. | Built on first use; rebuilt whenever the panel is shown and modified while open. Disposed conceptually when the panel is dismissed and no longer referenced by the engine. |
| `SearchSession` | Search field text, results, selection, scroll requests, result scrolling, scope choices, and palette visibility. | The same window as the panel, but as the active search surface. | Built on first use; each open resets the palette state through `openSearch()`, while hide returns the caller to the panel or closes the window depending on context. |
| `LiveTestCoordinator` | Shortcuts currently being tested and the countdown task. | `state.liveTestState` only; the coordinator polls `ShortcutTester`. | Built on first use; starts and stops through explicit calls, cancelling its polling task when done. |
| `DiagnosticsReporter` | None except immutable references. | `makeReport()` returns a value; it never updates state itself. | Created for reporting and reused because it captures only references and produces read-only snapshots. |

`PanelSession` is intentionally narrow. It assumes the panel is already visible, changes only rows, order, pages, selection, and filtered items, and never opens or closes itself. Window visibility, phase transitions, captured keys, pointer handling, and dismissal belong to `ShortcutEngine`.

`SearchSession` is independent from `PanelSession`. Opening the search through `/` dismisses the panel, resets the scope, begins a fresh surface session, adopts the cursor-return origin, creates a new search session, bumps `searchFocusToken`, refreshes results, sets `search.isVisible`, and presents the search view. Hiding the search cancels the search-run and resize tasks, clears visibility, closes the search view, and schedules pointer restoration.

`LiveTestCoordinator` wraps `ShortcutTester`, which owns its own polling loop and state. Because polling mutates tester state directly, the coordinator periodically copies it into `state.liveTestState` instead of pushing updates out of the tester.

`DiagnosticsReporter` takes a read-only snapshot of visible state, settings, usage, and frontmost bundle ID. It throws if serialization fails, but reports settings errors inside the payload rather than dropping the whole report.

### TriggerNarrowGate and ScanRequestGate

`TriggerNarrowGate` is a pure enum with a static `decision(waitingForRelease:triggerKeyDown:)` method. It answers one question: may this modifier event narrow the open panel? The cases are `wait`, `clearPending`, and `narrow`. The gate is state-driven rather than time-based, which avoids misfiring on quick double-taps or still narrowing while a slow release is outstanding.

`ScanRequestGate` issues monotonically increasing scan tokens under a lock. `begin()` claims the newest token; `isCurrent(_:)` treats token 0 as non-current and returns true only for the latest request. This prevents older background scans from publishing stale catalog results or holding limited slots past their usefulness.

`ScanAdmission` complements the gate by deciding whether a queued scan deserves one of two load-slots. If the request is not current, or the deadline has passed, it answers immediately from cached or built-in data rather than consuming a slot that newer work needs. The slot-wait timeout is half of the loader's overall deadline, which reserves budget for acquisition and completion.

## Architecture Overview

`ShortcutEngine` composes all collaborators and exposes them through lazy properties. The App layer supplies `makePresenters`, which builds the panels. The engines then pass controlled closures back into the engine, avoiding import cycles where controller code needs the engine but the engine must not know about specific controllers.

```mermaid
classDiagram
    class ShortcutEngine {
        +EngineState state
        +SettingsStore settingsStore
        +UsageStore usageStore
        +Localization localization
        +AppPermissions permissions
        +KeyboardMonitor monitor
        +AppContextService appContext
        +CatalogLoader catalogLoader
        +AppDirectory appDirectory
        +KarabinerBridge karabiner
        +UpdateChecker updateChecker
        +SessionToken surfaceSessionToken
        +beginSurfaceSession() SessionToken
        +publishInputState() void
        +rebuildPanel() void
        +refreshSearch() void
        +execute(row) void
        +showHUD(chord, title, kind) void
        +diagnosticsReport() Data
    }

    class EngineState {
        +PanelState panel
        +SearchSnapshot search
        +KeyChord prefix
        +CatalogSnapshot catalog
        +Int catalogGeneration
        +Bool isListening
        +Bool hasAccessibility
        +AppSettingsSnapshot settings
        +SessionToken surfaceSessionToken
        +beginSurfaceSession() SessionToken
    }

    class PanelSession {
        +rebuildPanel() void
        +panelPageSize Int
        +moveSelection(delta) void
        +performSelectedPanelRow(action) void
    }

    class SearchSession {
        +showSearch() void
        +hideSearch() void
        +toggleSearch() void
        +activateSearchResult(index) void
    }

    class LiveTestCoordinator {
        +start(for chord) void
        +cancel() void
        +verdict(for chord) LiveTestVerdict
        +startCountdown() void
    }

    class DiagnosticsReporter {
        +makeReport() Data
    }

    class RowRunner {
        +resolveElement(forRowID) AXUIElement
        +run(item, rowID, element, origin, target, style, searchTarget) void
        +refuseRestricted(item, style) void
    }

    class CatalogCoordinator {
        +reload(force, preserveOnEmpty) void
        +loadScopedCatalog(for) CatalogSnapshot
        +clearForIdentityChange() void
    }

    KeyboardMonitor ..> ShortcutEngine : "delivers events"
    CatalogCoordinator ..> ShortcutEngine : "publishes input state and rebuilds panel"
    PanelSession ..> RowRunner : "delegates row actions"
    SearchSession ..> RowRunner : "delegates search row execution"
    LiveTestCoordinator ..> ShortcutEngine : "reads external bindings"
    DiagnosticsReporter ..> EngineState : "reads snapshots"
    RowRunner ..> EngineState : "reads catalog and settings"
```

**Diagram sources**
- [ShortcutEngine.swift](file://Kameleon/Core/Engine/ShortcutEngine.swift)
- [EngineState.swift](file://Kameleon/Core/Engine/EngineState.swift)
- [PanelSession.swift](file://Kameleon/Core/Engine/PanelSession.swift)
- [CatalogCoordinator.swift](file://Kameleon/Core/Engine/CatalogCoordinator.swift)
- [SearchSession.swift](file://Kameleon/Core/Engine/SearchSession.swift)
- [LiveTestCoordinator.swift](file://Kameleon/Core/Engine/LiveTestCoordinator.swift)
- [DiagnosticsReporter.swift](file://Kameleon/Core/Engine/DiagnosticsReporter.swift)
- [RowRunner.swift](file://Kameleon/Core/Engine/RowRunner.swift)
- [KeyboardMonitor.swift](file://Kameleon/Core/Input/KeyboardMonitor.swift)

The important architectural contract is indirect coupling through callbacks. `CatalogCoordinator` does not call the panel directly; it asks the engine to publish input state and optionally rebuild the panel. Similarly, `RowRunner` uses a closure to dismiss the panel rather than importing it. This keeps the engine thin and lets the App layer substitute different presenters.

## Detailed Component Analysis

### State-object vs session-object split

| Aspect | `EngineState` | Session objects |
|---|---|---|
| Lifetime | Entire application session | Interaction surface duration |
| Visibility | Published to SwiftUI | Not observed directly by views |
| Mutated by | All engine collaborators | Only its own methods, plus shared closures provided by the engine |
| Examples | `panel`, `prefix`, `catalog`, `search`, `phase`, `pendingModifiers`, `orderedHitsCache` | `PanelSession.selection`, `SearchSession.results`, live-test countdown handle, report builder inputs |
| Reset behavior | Caches cleared explicitly by owner when a meaningful property changes | Replaced when the user opens a new panel or search session |

`EngineState` also holds per-surface tokens. `surfaceSessionToken` comes from `surfaceOwnership`, and `beginSurfaceSession()` revokes earlier surface work before starting a new epoch. `cursorReturnSession` is a separate ownership tracker so a deferred click return attached to an old panel never restores the cursor chosen by a later palette.

### Column of responsibilities

```mermaid
graph LR
    A["KeyboardMonitor"] --> B["ShortcutEngine"]
    B --> C["CatalogCoordinator"]
    B --> D["PanelSession"]
    B --> E["SearchSession"]
    B --> F["LiveTestCoordinator"]
    B --> G["DiagnosticsReporter"]
    C --> C1["CatalogLoader"]
    C --> C2["AppDirectory"]
    D --> D1["RowRunner"]
    E --> E1["RowRunner"]
    D1 --> D2["CatalogLoader"]
    D1 --> D3["UsageStore"]
    E1 --> E2["UsageStore"]
    D1 --> D4["EngineState"]
```

**Diagram sources**
- [ShortcutEngine.swift](file://Kameleon/Core/Engine/ShortcutEngine.swift)
- [CatalogCoordinator.swift](file://Kameleon/Core/Engine/CatalogCoordinator.swift)
- [PanelSession.swift](file://Kameleon/Core/Engine/PanelSession.swift)
- [SearchSession.swift](file://Kameleon/Core/Engine/SearchSession.swift)
- [RowRunner.swift](file://Kameleon/Core/Engine/RowRunner.swift)

### Input path: press → KeyboardMonitor → ShortcutEngine → CatalogCoordinator → PanelSession

A physical press follows a thread-safe chain. `KeyboardMonitor` runs on its own dedicated run loop, not the main run loop. The tap callback decodes the event, decides whether to pass it through or hand it to the engine, and publishes an `KeyEvent` asynchronously via a bounded mailbox to avoid filling the main queue during a wedge.

```mermaid
sequenceDiagram
    participant Hardware as "macOS Event Tap"
    participant Monitor as "KeyboardMonitor"
    participant Engine as "ShortcutEngine"
    participant Coordinator as "CatalogCoordinator"
    participant Panel as "PanelSession"

    Hardware->>Monitor: Physical key event
    Monitor->>Monitor: Decode, classify, decide swallow
    Monitor->>Engine: onEvent(KeyEvent)
    Engine->>Engine: Evaluate trigger, prefix, chord, and phase
    Engine->>Coordinator: reload(force: false)
    Coordinator->>Coordinator: Increment catalogGeneration
    Coordinator->>Coordinator: CatalogLoader.load(app, query)
    Coordinator->>Coordinator: Drop stale generation if mismatched
    Coordinator-->>Engine: publishInputState()
    Engine->>Monitor: updateComposedSwallowState(snapshot)
    Coordinator->>Panel: rebuildPanel() if panel is visible
    Panel->>Panel: Compute rows, page, selection, and cache
```

**Diagram sources**
- [KeyboardMonitor.swift](file://Kameleon/Core/Input/KeyboardMonitor.swift)
- [ShortcutEngine.swift](file://Kameleon/Core/Engine/ShortcutEngine.swift)
- [CatalogCoordinator.swift](file://Kameleon/Core/Engine/CatalogCoordinator.swift)
- [PanelSession.swift](file://Kameleon/Core/Engine/PanelSession.swift)

Two details make this chain safe:

1. `publishInputState()` builds a pure `ComposedSwallowState` snapshot and hands it to `KeyboardMonitor`. The tap thread compares against that snapshot instead of calling back onto the main actor.
2. `CatalogCoordinator.reload()` increments `state.catalogGeneration` before awaiting the loader. On completion it drops results whose generation no longer matches. Older scans also clear only the scanning flags they started, which prevents an early exit from leaving the settings indicator spinning forever.

### Start bootstrap

`ShortcutEngine.start()` is the documented bootstrap sequence even though the concrete implementation spans many lines of the engine file. In summary:

1. Initialize `EngineState` with settings and defaults.
2. Provide the presenter factory supplied by the App layer.
3. Construct or adopt collaborators, most of which stay empty until first use.
4. Attach workspace and activation observers for front-app changes, Space switches, and deactivation.
5. Start the global keyboard tap on its own thread and connect `onEvent` to the engine.
6. Publish the initial compose state to `KeyboardMonitor`.
7. Perform the first catalog load for the current frontmost app.
8. Expose public API for HUD, settings, conflicts, diagnostics, and panel manipulation.

After start, every subsequent modifier change, panel navigation key, or search query flows through the same channels without recreating the engine.

### Execution path: ShortcutEngine.execute(row) → RowRunner.run(item) → menu press or chord replay

Execution is gated twice: first by caller-side eligibility, then by `RowRunner.refusesExecution()`.

```mermaid
flowchart TD
    Start(["Execute row"]) --> Eligible{"Caller checked PanelRowActionPlan?"}
    Eligible -->|No| Abort["Do not execute"]
    Eligible -->|Yes| Refused{"RowRunner refusesExecution?"}
    Refused -->|Config source| ShowInfo["Show unsupported notice"]
    Refused -->|Restricted action| CopyOrNotice["Copy chord or path, show reason"]
    Refused -->|Allowed| Resolve["Resolve AX element"]
    Resolve --> Resolved{"Element found?"}
    Resolved -->|No| MenuReplay["Fall back to chord replay"]
    Resolved -->|Yes| TryMenu["Try menu item press"]
    TryMenu --> MenuOK{"Menu press succeeded?"}
    MenuOK -->|Yes| Success["Record usage, dismiss, complete"]
    MenuOK -->|No| MenuReplay
    MenuReplay --> Inject["Post chord or inject key"]
    Inject --> Complete(["Finish"])
    ShowInfo --> Complete
    CopyOrNotice --> Complete
    Abort --> Complete
```

**Diagram sources**
- [RowRunner.swift](file://Kameleon/Core/Engine/RowRunner.swift)
- [ShortcutEngine.swift](file://Kameleon/Core/Engine/ShortcutEngine.swift)

The crucial difference between surfaces is recorded in `RowRunner.Origin`:

| Origin | Usage recording | Panel behavior | Result display |
|---|---|---|---|
| `.panel` | Before pressing | Dismisses itself first | Standard completion highlight |
| `.search` | After success | Stays open unless required | No HUD, scoped app brought forward if necessary |

`RowRunner.resolveElement(forRowID:)` checks the search scope catalog first, then the front-app catalog, then falls back to rebuilding the AX path when the snapshot carries no elements. Element walking happens on the catalog loader queue so a hung app cannot freeze the panel, and resolved elements are memoized only for the snapshot that issued the request.

`RowRunner.refusesExecution()` rejects configuration-source rows outright and handles restricted actions by copying either the chord or the menu path, depending on availability, then showing a notice. It never hides the surface by itself because nothing ran.

### Search path

Opening the search palette goes through `SearchSession.openSearch()`:

1. Dismiss the panel.
2. Select the nil scope so the engine still knows the previous scope while clearing cached catalogs.
3. Call `state.beginSurfaceSession()`, advancing the token.
4. Adopt the cursor-return origin.
5. Create a fresh search session and bump `searchFocusToken`.
6. Refresh results, mark the palette visible, and present the search view.

Typing changes `state.search.query`, which triggers the `didSet` handler that invokes the search-change callback installed by `ShortcutEngine`. That call is the boundary where catalog-dependent work restarts; `EngineState.search` itself is never resubmitted, which prevents a re-search loop.

`SearchSession.activateSearchResult(_:)` captures the current `surfaceSessionToken` and scoped application identity *before* hiding the palette, then schedules activation after a short delay if the searched application must be activated first. Both activation paths reject stale tokens.

### TriggerNarrowGate interaction with the trigger key

When the panel opens on a modifier hold, the next `flagsChanged` event would otherwise narrow the list before the user sees anything. `TriggerNarrowGate.decision(waitingForRelease:triggerKeyDown:)` distinguishes three outcomes:

- `waitingForRelease == false` → always narrow.
- The trigger modifier is still held → wait.
- The trigger modifier was just released → clear pending and do not narrow for that event.

Because the gate is purely state-driven, a slow user releasing a modifier later is handled correctly by transition rather than a timer expiring too soon.

### ScanRequestGate and slot admission

Background catalog loads carry a concurrency limit. Two complementary controls prevent obsolete work from consuming resources:

1. `ScanRequestGate` marks an older token noncurrent as soon as a newer `begin()` returns.
2. `ScanAdmission.decide(isCurrent:now:deadline:)` allows a slot scan only while the request is current and within the deadline.

If admission is denied, the coordinator answers from existing cache or built-in data. This keeps responsiveness high when apps switch faster than accessibility can scan their menus.

```mermaid
flowchart TD
    Begin(["Begin reload"]) --> Token["ScanRequestGate.begin()"]
    Token --> Current{"Is request current?"}
    Current -->|No| Cached["Answer from cache or built-in"]
    Current -->|Yes| Deadline{"Before deadline?"}
    Deadline -->|No| Cached
    Deadline -->|Yes| SlotWait["Acquire load slot"]
    SlotWait --> RunLoad["Run CatalogLoader.load"]
    RunLoad --> CheckCurrent{"Same token still current?"}
    CheckCurrent -->|No| Drop["Drop result"]
    CheckCurrent -->|Yes| Publish["Publish state and rebuild"]
```

**Diagram sources**
- [CatalogCoordinator.swift](file://Kameleon/Core/Engine/CatalogCoordinator.swift)
- [ScanRequestGate.swift](file://Kameleon/Core/Pure/ScanRequestGate.swift)

### Lifecycle of each session object

| Event | State change | Panel effect | Search effect | Injection protection |
|---|---|---|---|---|
| Open panel | `beginSurfaceSession()` advances `surfaceOwnership` | Rows rebuilt; selection restored; page recomputed | Palette hidden if it was open | Previous injection and search-run task cancelled |
| Open palette | `openSearch()` calls `beginSurfaceSession()` | Panel dismissed | Fresh query, results, scope, and focus token | Prior session cursor origin adopted |
| Close panel | Dismiss clears phase, captured keys, and focused surface | `PanelState.hidden` is published | No direct change unless search requested panel focus | Cursor return handled by `cursorReturnSession` |
| Close palette | `hideSearch()` cancels search-run and resize tasks | Returns to panel | Palette becomes invisible | New surface token blocks late activation |
| Change front app | `CatalogCoordinator.clearForIdentityChange()` and `reload(...)` | Invalidates catalog, cache, conflicts, and search corpus | Clears scoped corpus and invalidation state | Running apps list updated |
| Start live test | `startCountdown()` polls `ShortcutTester.state` | Panel may dismiss while testing | Not affected | Polling task stored in engine state and cancelled on stop |
| Generate diagnostics | `DiagnosticsReporter.makeReport()` | Snapshot only | Snapshot only | No mutation |

## Dependency Analysis

The primary dependency direction flows inward toward pure state and outward toward system integration. `ShortcutEngine` depends on almost everything, but higher layers should not depend on `ShortcutEngine` from inside the core package — presenters and controllers are supplied by the App layer.

```mermaid
graph TB
    SE["ShortcutEngine"] --> ES["EngineState"]
    SE --> KS["KeyboardState<br/>KeyboardMonitor"]
    SE --> CC["CatalogCoordinator"]
    SE --> PS["PanelSession"]
    SE --> SS["SearchSession"]
    SE --> LTC["LiveTestCoordinator"]
    SE --> DR["DiagnosticsReporter"]
    ES --> SO["SessionOwnership"]
    CC --> SCL["ScanRequestGate"]
    PS --> TN["TriggerNarrowGate"]
    PS --> RR["RowRunner"]
    SS --> RR
    RR --> CL["CatalogLoader"]
    RR --> US["UsageStore"]
    DR --> ES
```

**Diagram sources**
- [ShortcutEngine.swift](file://Kameleon/Core/Engine/ShortcutEngine.swift)
- [EngineState.swift](file://Kameleon/Core/Engine/EngineState.swift)
- [PanelSession.swift](file://Kameleon/Core/Engine/PanelSession.swift)
- [CatalogCoordinator.swift](file://Kameleon/Core/Engine/CatalogCoordinator.swift)
- [SearchSession.swift](file://Kameleon/Core/Engine/SearchSession.swift)
- [LiveTestCoordinator.swift](file://Kameleon/Core/Engine/LiveTestCoordinator.swift)
- [DiagnosticsReporter.swift](file://Kameleon/Core/Engine/DiagnosticsReporter.swift)
- [RowRunner.swift](file://Kameleon/Core/Engine/RowRunner.swift)
- [KeyboardMonitor.swift](file://Kameleon/Core/Input/KeyboardMonitor.swift)
- [ScanRequestGate.swift](file://Kameleon/Core/Pure/ScanRequestGate.swift)
- [TriggerNarrowGate.swift](file://Kameleon/Core/Pure/TriggerNarrowGate.swift)
- [SessionOwnership.swift](file://Kameleon/Core/Pure/SessionOwnership.swift)

### Collaborator responsibility and lifetime table

| Collaborator | Responsibility | Creation point | Destruction point | Mutation scope |
|---|---|---|---|---|
| `state` | Published state, session state, catalog, caches, tasks, ownership tokens. | Engine initialization. | Never while the engine exists. | Every engine collaborator. |
| `settingsStore` | Settings snapshots and hotkey/target persistence. | Constructor. | Application lifetime. | Engine writes settings targets; stores persist them. |
| `usageStore` | Favorites, tracked count, total presses, data folder URL. | Constructor. | Application lifetime. | Runner records usage; reset clears it. |
| `localization` | Localized strings for panel, runner, diagnostics, and notices. | Field initializer. | Application lifetime. | Read-only for callers. |
| `permissions` | Accessibility/input monitoring trust state. | Field initializer. | Application lifetime. | Driven by TCC or preview environment variable. |
| `keyboardMonitor` | Global event tap, swallow rules, capture, watch-dog, mail-box drain. | Field initializer. | Application lifetime. | Thread-safe under internal lock. |
| `appContext` | Frontmost app identity and name. | Field initializer. | Application lifetime. | Workspace observer updates it. |
| `catalogLoader` | Catalog load, element walking, element cache. | Field initializer. | Application lifetime. | Catalog coordinator and runner. |
| `appDirectory` | Bundle-to-application resolution. | Field initializer. | Application lifetime. | Conflicts and scanner owners. |
| `karabiner` | Panel-on-screen signal to Karabiner. | Field initializer. | Application lifetime. | Presenters open/close the panel. |
| `updateChecker` | Periodic update checks. | Field initializer. | Application lifetime. | Engine activates it as configured. |
| `presenters` | Panel, palette, permissions, and notice windows. | First present request via `makePresenters(self)`. | Owned by App layer; engine holds only closures. | Engine commands only through injected presenters. |
| `conflicts` | Conflict detection across running apps. | First conflict operation. | Application lifetime. | Engine and catalog coordinator. |
| `bindingEditor` | Binding capture and edit workflow. | First editing request. | Application lifetime. | Editor and engine hotkey swallowing. |
| `rowRunner` | Row execution, element resolution, and restricted-action refusal. | First run or resolve request. | Application lifetime. | Panel and search sessions. |
| `catalogCoordinator` | Catalog lifecycle, exclusions, generations, and publication. | First reload request. | Application lifetime. | Engine and workspace observers. |
| `liveTest` | Chord listening, verdicts, and countdown polling. | First test request. | Application lifetime. | Test start, cancel, and poll. |
| `search` | Search lifecycle, scope, query, and palette execution. | First search request. | Application lifetime; session state resets per open. | Search operations and reset. |
| `panel` | Row layout, ordering, pagination, and selection. | First panel request. | Application lifetime; content rebuilt frequently. | Input router and engine mutations. |
| `diagnostics` | Report snapshot assembly. | Diagnostic request. | Reusable; no side effects. | Diagnostic caller only. |

## Performance Considerations

Several design choices aim at keeping input responsive and avoiding unnecessary layout work.

| Pattern | Purpose | Where implemented |
|---|---|---|
| Dedicated tap thread | Prevents main-thread wedges from blocking the event tap or freezing the keyboard. | `KeyboardMonitor.start()` |
| Bounded input mailbox | Prevents thousands of events from accumulating during a stuck main thread. | `KeyboardMonitor.mailbox` and `drainScheduled` |
| Generation guard | Drops stale catalog scans produced by earlier apps. | `CatalogCoordinator.reload()` |
| Scan admission | Avoids waiting for a load slot when a newer request or deadline already decided. | `ScanRequestGate` and `ScanAdmission` |
| Composed-swallow snapshot | Lets the tap thread answer swallow questions without touching the main actor. | `publishInputState()` and `updateComposedSwallowState(_:)` |
| Budget cache | Keeps frame geometry stable across modifier presses by sizing from the widest possible list. | `PanelSession.unnarrowedBudget()` |
| Filter-corpus cache | Builds the inline-filter corpus once per catalog instead of once per keystroke. | `CatalogCoordinator` and `EngineState.panelFilterCorpusKey` |
| Ordered-hit cache | Reuses hit results when modifiers did not move anything meaningful. | `EngineState.orderedHitsCache` |
| Lazy collaborators | Delays work and reference cycles until they are needed. | All `private lazy var` members of `ShortcutEngine`. |
| Pure decision enums | Replace timers with state transitions for trigger gating. | `TriggerNarrowGate` |
| Async element walk | Prevents a hung Accessibility lookup from freezing the panel. | `RowRunner.resolveElement(forRowID:)` |

## Troubleshooting Guide

### A session closes while its panel stays open

If a delayed surface session is dismissed but `state.panel.isVisible` remains true, further keyboard events may appear bound to a ghost panel. Verify that dismissal sets `EngineState.panel` to a hidden variant, clears captured keys, and removes the observer responsible for the open panel. Remember that `dismissEverything()` is sometimes used instead of `hideSearch()`, so it must also cancel pending search activation tasks.

**Section sources**
- [ShortcutEngine.swift:1646-1660](file://Kameleon/Core/Engine/ShortcutEngine.swift#L1646-L1660)
- [SearchSession.swift:141-156](file://Kameleon/Core/Engine/SearchSession.swift#L141-L156)

### An injected keystroke fires for the wrong app

`RowRunner` and `SearchSession` capture `surfaceSessionToken` before hiding a surface and guard later work with it. A missed check means a delayed chord or activation can enter a newer session. When debugging, confirm that:

1. The token is captured before any hide or dismiss.
2. The guarded task checks `state.surfaceSessionToken == session` before continuing.
3. `beginSurfaceSession()` cancelled any previous injection task.

**Section sources**
- [SearchSession.swift:186-252](file://Kameleon/Core/Engine/SearchSession.swift#L186-L252)
- [EngineState.swift:265-296](file://Kameleon/Core/Engine/EngineState.swift#L265-L296)

### Stale engine state after a frontmost app change

A frontmost app change requires the catalog, ordered-hit cache, filter corpus, conflict list, search corpus, and panel row budget to become invalid together. Missing any one makes the panel inconsistent — for example, rows from the old app remaining while the new app name is shown.

Confirm that `CatalogCoordinator.clearForIdentityChange()` clears all caches and that the subsequent reload performs a full publish followed by `rebuildPanel()` and `refreshSearch()` only for those visible surfaces.

**Section sources**
- [CatalogCoordinator.swift:235-249](file://Kameleon/Core/Engine/CatalogCoordinator.swift#L235-L249)
- [ShortcutEngine.swift:1666](file://Kameleon/Core/Engine/ShortcutEngine.swift#L1666)

### TriggerNarrowGate narrows too early or too late

If the panel narrows before the user sees results, check whether `waitingForRelease` is still true while the trigger modifier is held. If it never stops narrowing, verify that the panel records the exact trigger key and that `flagsChanged` contains it while pressed but not afterward. Time-based fallbacks are incorrect here; the correct fix is to update the gate flag on the corresponding key-down and key-up pairs.

**Section sources**
- [TriggerNarrowGate.swift:9-30](file://Kameleon/Core/Pure/TriggerNarrowGate.swift#L9-L30)
- [ShortcutEngine.swift:964](file://Kameleon/Core/Engine/ShortcutEngine.swift#L964)

### Old scans still publish after switching apps

If the older app's menu reappears after a fast switch, inspect the generation comparison. The load must compare `generation == self.state.catalogGeneration`, and early returns must call `clearLoadingState(ifCurrent:generation:)` so neither `isCatalogLoading` nor `panel.isScanning` remains true. A bare `clearLoadingState()` could steal the flags from a newer scan that started while the old one exited.

**Section sources**
- [CatalogCoordinator.swift:65-136](file://Kameleon/Core/Engine/CatalogCoordinator.swift#L65-L136)

### Scans wait too long for a load slot

When catalog requests pile up behind slow Accessibility operations, `ScanAdmission.slotWaitTimeout` limits how long one request waits for a slot. If the timeout feels too long or too short, remember that it is deliberately one half of the loader deadline, so the remaining budget covers slot acquisition and actual scanning. Reducing it more aggressively increases cache reuse but risks serving stale results longer.

**Section sources**
- [ScanRequestGate.swift:38-54](file://Kameleon/Core/Pure/ScanRequestGate.swift#L38-L54)

### Key strokes disappear while recording a binding

Recording temporarily disables swallow rules for the modifier being recorded so the recorder can see it. If the toggle is off while a key is pressed, `applyHotkeySwallowing()` reinstates the rules, and the tap again swallows the combination. Confirm the recorder sets `recordingTarget` to a non-nil value and clears it consistently after recording succeeds or fails.

**Section sources**
- [ShortcutEngine.swift:1414-1429](file://Kameleon/Core/Engine/ShortcutEngine.swift#L1414-L1429)
- [KeyboardMonitor.swift:160-190](file://Kameleon/Core/Input/KeyboardMonitor.swift#L160-L190)

### Panel navigation leaves a key in the front application

Panel navigation identifiers are published both with and without the physically held modifiers. If a navigation key reaches the front app, check `updateKeyCapture()`, especially the branch that adds the identifier unioned with `heldModifiers` while the list is narrowed.

**Section sources**
- [ShortcutEngine.swift:1686-1715](file://Kameleon/Core/Engine/ShortcutEngine.swift#L1686-L1715)

### Diagnostics report lacks settings

`DiagnosticsReporter.makeReport()` catches encoding errors from settings enrichment and records them in the payload instead of throwing. If the settings section is missing, inspect `settingsError` in the produced report before assuming the reporter failed entirely.

**Section sources**
- [DiagnosticsReporter.swift:36-68](file://Kameleon/Core/Engine/DiagnosticsReporter.swift#L36-L68)

## Conclusion

`ShortcutEngine` achieves simplicity by separating three concerns. First, `EngineState` is the single published source of truth for everything the UI can observe. Second, session objects own only the transient surface state relevant to the currently visible panel or palette. Third, `SessionOwnership` provides an opaque, monotonically increasing token that turns cancellation into a simple equality check for any asynchronous hand-off.

The three critical paths share this shape:

- The trigger path converts a physical event into an asynchronous key event, then into a catalog load, then into a publish-callable `publishInputState()` followed by an optional panel rebuild.
- The execution path validates eligibility twice, resolves the row's element, attempts the native menu press, and replays the chord as a fallback.
- The search path opens a fresh session, captures ownership before any dismissal, and refuses to act once the token no longer belongs to the caller.

Correctness depends mostly on four housekeeping habits. Clear every cache associated with an identity change. Compare the current surface token before acting on delayed work. Clear loading and scanning flags along every early-return path. And distinguish between the prompt that opened a surface and the narrow caused by later modifier or search changes.