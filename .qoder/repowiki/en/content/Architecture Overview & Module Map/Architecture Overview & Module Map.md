# Architecture Overview & Module Map

<cite>
**Referenced Files in This Document**
- [Package.swift](file://Package.swift)
- [Main.swift](file://Kaname/App/Main.swift)
- [AppDelegate.swift](file://Kaname/App/AppDelegate.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [PresentationPorts.swift](file://Kaname/Core/Ports/PresentationPorts.swift)
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [EngineState.swift](file://Kaname/Core/Engine/EngineState.swift)
- [PanelSession.swift](file://Kaname/Core/Engine/PanelSession.swift)
- [SearchSession.swift](file://Kaname/Core/Engine/SearchSession.swift)
- [SettingsStore.swift](file://Kaname/Core/Storage/SettingsStore.swift)
- [KarabinerBridge.swift](file://Kaname/Core/Services/KarabinerBridge.swift)
- [Diag.swift](file://Kaname/Core/Services/Diag.swift)
- [CrashReporter.swift](file://Kaname/Core/Services/CrashReporter.swift)
- [DiagnosticsExporter.swift](file://Kaname/Core/Services/DiagnosticsExporter.swift)
- [KeyboardMonitor.swift](file://Kaname/Core/Input/KeyboardMonitor.swift)
- [DisabledNoticeGate.swift](file://Kaname/Core/Pure/DisabledNoticeGate.swift)
- [TriggerNarrowGate.swift](file://Kaname/Core/Pure/TriggerNarrowGate.swift)
- [OutsideClickPolicy.swift](file://Kaname/Core/Pure/OutsideClickPolicy.swift)
- [RestrictedActionPolicy.swift](file://Kaname/Core/Pure/RestrictedActionPolicy.swift)
- [ScanRequestGate.swift](file://Kaname/Core/Pure/ScanRequestGate.swift)
- [TapRecoveryGate.swift](file://Kaname/Core/Pure/TapRecoveryGate.swift)
- [SpaceRescanGate.swift](file://Kaname/Core/Pure/SpaceRescanGate.swift)
- [HyperEscape.swift](file://Kaname/Core/Pure/HyperEscape.swift)
- [ARCHITECTURE.md](file://docs/en/ARCHITECTURE.md)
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
10. [Appendices](#appendices)

## Introduction

Kaname is a menu-bar accessory that observes menus and keystrokes, resolves chords into rows, and exposes those rows through a persistent panel and an optional search palette. Its design separates four distinct responsibilities:

1. **App layer** — process lifecycle, window ownership, status item, URL handler, crash reporter, and diagnostics export entry points.
2. **Orchestrator** — `ShortcutEngine`, which coordinates input, scanning, ranking, conflict detection, and session management, but does not implement pure decisions itself.
3. **Platform wiring** — Accessibility scanning, Carbon/system hotkey reading, Karabiner variable writes, usage JSON, diagnostics files, and SwiftUI windows.
4. **Pure logic** — the SwiftPM target `KanameCore` under `Core/Pure`, which contains only Foundation and can be compiled and tested without AppKit, SwiftUI, or any runtime process state.

The central contract between these layers is `PresentationPorts`. Because `ShortcutEngine` imports only its port protocols instead of concrete SwiftUI controllers, the Orchestrator never knows about SwiftUI at all. The same principle keeps the Engine from importing the UI while still allowing a controller to ask the engine to close itself — a compile-time decoupling with a deliberate runtime dependency loop.

The repository also maintains one explicit compile-time purity gate: `Package.swift` builds the `KanameCore` product directly from `Core/Pure` using Swift 6 language mode with `StrictConcurrency` enabled. Any non-`Sendable` decision type created there fails during package compilation, before it could escape into a tap callback or background task. This makes purity checkable by the toolchain rather than by inspection.

The document covers:

- The four-layer layout and the single allowed import direction (`App → Core`).
- The presenter factory/port mechanism and why it avoids a compile-time cycle.
- The `EngineState` plus session-object split and what each object owns.
- Each guard and policy as an immutable or minimal-state pure value.
- Coalesced writes in `SettingsStore` (~0.35 s debounce) and `KarabinerBridge` (~1 s per drain).
- Structured logging, crash reporting, and zip+JSON diagnostics export.
- Component relationship maps and the six end-to-end pathways.

[No sources needed since this section summarizes without analyzing specific source files]

## Project Structure

```mermaid
graph TB
    Main["App / Main<br/>NSApplication delegate setup"]
    AppDelegate["App / AppDelegate<br/>lifecycle, stores, preview, rescan"]
    Engine["Core / Engine / ShortcutEngine<br/>orchestrator"]
    Ports["Core / Ports / PresentationPorts<br/>five protocols"]
    State["Core / Engine / EngineState<br/>published + session state"]
    Panels["Core / Engine / PanelSession<br/>row rendering"]
    Search["Core / Engine / SearchSession<br/>palette session"]
    Catalog["Core / Engine / CatalogCoordinator<br/>scan admission"]
    Mon["Core / Input / KeyboardMonitor<br/>dedicated tap thread"]
    Settings["Core / Storage / SettingsStore<br/>debounced writer"]
    Usage["Core / Storage / UsageStore<br/>usage statistics"]
    Diagnostics["Core / Services / Diag<br/>diagnostics façade"]
    Reporter["Core / Services / CrashReporter<br/>signal handlers"]
    Bridge["Core / Services / KarabinerBridge<br/>variable transport"]
    Pure["Core / Pure<br/>SwiftPM KanameCore"]

    Main --> AppDelegate
    AppDelegate --> Engine
    AppDelegate --> Settings
    AppDelegate --> Usage
    Engine --> Ports
    Engine --> State
    Engine --> Panels
    Engine --> Search
    Engine --> Catalog
    Engine --> Mon
    Engine --> Diagnostics
    Engine --> Bridge
    Catalog --> Pure
    Panels --> Pure
    Search --> Pure
    Bridge --> Pure
    Settings --> Pure
    Mon --> Pure
    Diagnostics --> Pure
    AppDelegate --> Reporter
```

**Diagram sources**
- [Main.swift:15-27](file://Kaname/App/Main.swift#L15-L27)
- [AppDelegate.swift:1-200](file://Kaname/App/AppDelegate.swift#L1-L200)
- [ShortcutEngine.swift:1-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L200)
- [PresentationPorts.swift:1-101](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L101)
- [EngineState.swift:1-200](file://Kaname/Core/Engine/EngineState.swift#L1-L200)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)
- [Package.swift:1-28](file://Package.swift#L1-L28)

**Section sources**
- [Main.swift:1-28](file://Kaname/App/Main.swift#L1-L28)
- [Package.swift:1-28](file://Package.swift#L1-L28)
- [ARCHITECTURE.md:1-166](file://docs/en/ARCHITECTURE.md#L1-L166)

## Core Components

### Four-layer split

| Layer | Directory | Responsibility | Boundary rule |
|---|---|---|---|
| App | `App/` | `NSApplication` setup, single-instance guard, global URL listener, store construction, preview/rescue modes, status item | Imports Core; constructs presenters; never imported by Core |
| Orchestrator | `Core/Engine/` | Coordinates monitors, catalogs, sessions, conflict center, row runner, diagnostics; publishes state; owns lifecycles | Imports AppKit/Foundation for coordination; never imports UI |
| Platform wiring | `Core/AX/`, `Core/Input/`, `Core/Services/`, `Core/Storage/` | Menu scanning, hotkey reading, HID injection, JSON persistence, diagnostic archives | Can import Pure |
| Pure logic | `Core/Pure/` | Models, policies, gates, scanners, matchers, indexers, exporters | Only Foundation |

The only permitted import direction into the engine is `App → Core`. Core’s dependency graph flows inward toward `Core/Pure`. This matters because `Diagnostic*`, `Sanitizer*`, and `CrashLogFormatter` types live under Pure, and the exporter reads them after they have already passed through sanitization boundaries.

**Section sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)
- [ARCHITECTURE.md:1-166](file://docs/en/ARCHITECTURE.md#L1-L166)

### Presenter factory and port contract

`ShortcutEngine` declares:

- `typealias Phase = EnginePhase` — the phase type lives in pure code so `KeyEventRouter` can read it without depending on the engine.
- `typealias PresenterFactory = @MainActor (ShortcutEngine) -> EnginePresenters` — a closure built by `AppDelegate`, receiving the fully constructed engine.
- `lazy var presenters: EnginePresenters = makePresenters(self)` — deferred construction breaks the initialization cycle.

`EnginePresenters` groups five independent roles: `PanelPresenting`, `NoticePresenting`, `SettingsPresenting`, `PermissionsPresenting`, and `PermissionGuidePresenting`. Splitting into five protocols means a component needing only HUD output cannot call settings or permissions methods. Concrete controllers remain under `UI/`; their file names are implementation details, and Core only names these five interfaces.

At runtime the graph is circular: a panel controller calls back into the engine, such as dismissal or input-state publication. The design deliberately accepts this because the compiler no longer requires the whole UI to build Core. Unit tests for `Core/Pure` and package targets can therefore run without SwiftUI.

```mermaid
classDiagram
    class ShortcutEngine {
        +PresenterFactory makePresenters
        +EnginePresenters presenters
        +EngineState state
        +panel()
        +search()
        +catalogCoordinator()
    }

    class EnginePresenters {
        +PanelPresenting panel
        +NoticePresenting notices
        +SettingsPresenting settings
        +PermissionsPresenting permissions
        +PermissionGuidePresenting guide
    }

    class PanelPresenting {
        <<protocol>>
        +presentPanel(state, settings)
        +presentSearch()
        +resizeSearch()
        +close()
        +closeSearch()
        +targetVisibleFrame() CGRect?
    }

    class NoticePresenting {
        <<protocol>>
        +show(chord, title, kind)
        +showNotice(text, kind)
    }

    class SettingsPresenting {
        <<protocol>>
        +showSettings()
        +showConflicts()
    }

    class PermissionsPresenting {
        <<protocol>>
        +showPermissions()
    }

    class PermissionGuidePresenting {
        <<protocol>>
        +presentPermissionGuide(permission, localization)
    }

    ShortcutEngine --> EnginePresenters : "holds"
    EnginePresenters --> PanelPresenting : "contains"
    EnginePresenters --> NoticePresenting : "contains"
    EnginePresenters --> SettingsPresenting : "contains"
    EnginePresenters --> PermissionsPresenting : "contains"
    EnginePresenters --> PermissionGuidePresenting : "contains"
```

**Diagram sources**
- [ShortcutEngine.swift:1-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L200)
- [PresentationPorts.swift:1-101](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L101)

**Section sources**
- [ShortcutEngine.swift:1-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L200)
- [PresentationPorts.swift:1-101](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L101)

### EngineState plus session objects

`EngineState` is `@Observable` and `@MainActor`. It holds two very different kinds of data:

**Published state.** Values the SwiftUI surfaces observe directly: `panel`, `settings`, `conflicts`, `systemBindings`, `configBindings`, `search`, `crossAppConflicts`, `isScanningCrossApp`, `liveTestState`, and every scan/result/cache field. Every mutation comes from the engine on the main thread, so SwiftUI bindings stay correct.

**Session state.** Coordination values that describe transient interaction: `phase`, `prefix`, `pending`, `previousModifiers`, `modifierDoubleTap`, `hyperEscape`, `modifierTap`, `lastSecureInputLog`. These are mostly plain values whose mutations are guarded by Pure state machines such as `ModifierDoubleTap`, `HyperEscape`, and `ModifierTapTracker`.

Beyond state, `EngineState` owns catalog snapshots, generation counters, corpus caches, surface ownership tokens, and in-flight tasks. Session objects receive the snapshot and operate on it, returning new values where possible.

The important split is that the UI binds to `EngineState`, while transient behavior belongs to `PanelSession`, `SearchSession`, `LiveTestCoordinator`, and similar collaborators. A row selection change should not replace an entire panel snapshot when only the selection index changed; the engine updates the index so view invalidation stays narrow. Similarly, search results are driven by the typed query, not stored as a reactive property.

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Listening : "tap enables monitor"
    Idle --> Scanning : "catalog load starts"
    Scanning --> Idle : "results published or dropped"
    Listening --> Prefix : "trigger press"
    Listening --> Narrow : "non-trigger modifier"
    Prefix --> Active : "release trigger"
    Narrow --> Active : "prefix forms a chord"
    Active --> Executing : "run key"
    Executing --> Active : "completion highlight"
    Active --> Idle : "dismiss"
```

[No sources needed since this diagram shows conceptual session flow rather than exact code structure]

**Section sources**
- [EngineState.swift:1-200](file://Kaname/Core/Engine/EngineState.swift#L1-L200)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [SearchSession.swift:1-200](file://Kaname/Core/Engine/SearchSession.swift#L1-L200)

### Guard-gate and policy model

Guard-gate types are small, mostly immutable values with one responsibility. They accept a current situation and return a decision or record a bounded observation.

| Type | Role | Key fields or inputs |
|---|---|---|
| `DisabledNoticeGate` | One explanation per disabled row within a time window | `lastRowID`, `lastShownAt`, constant interval |
| `TriggerNarrowGate` | Distinguishes trigger hold, release, and normal narrowing | Boolean flags for waiting state and trigger key state |
| `OutsideClickPolicy` | Click location policy | Two screen rectangles; point containment |
| `RestrictedActionPolicy` | Whitelist of machine-wide actions and row action planning | Chord whitelist; binding source and requested action |
| `ScanRequestGate` | Token per asynchronous scan request | Monotonic token under a lock |
| `ScanAdmission` | Pre-slot-decision whether a scan may occupy a loader slot | Current-token test, deadline, and timeout policy |
| `TapRecoveryGate` | Prevents duplicate recovery handling for a disabled tap | Pending flag plus running-state parameter |
| `SpaceRescanGate` | Deduplicates Space-change rescans per app | Last app PID and timestamp with configurable interval |
| `CatalogPublishPolicy` | Preserves previous catalog across an empty forced scan | Previous count, new count, and menu-bar availability |
| `HyperEscape` | Hyper-key-as-Escape state machine | Arm timestamp and used-flag transitions |

Every policy uses values rather than shared mutable context, which makes outcomes deterministic and testable with identical inputs. `HyperEscape.process` is a clean example: lone hyper arms, another key marks use, a clean quick release dismisses, otherwise the arm clears. No wall clock or hidden singleton controls it.

```mermaid
flowchart TD
    Start(["Modifier event"]) --> IsWait{"Waiting for trigger release?"}
    IsWait -->|No| Narrow["Allow normal narrowing"]
    IsWait -->|Yes| TriggerDown{"Trigger key still down?"}
    TriggerDown -->|Yes| Wait["Keep full list"]
    TriggerDown -->|No| Clear["Clear pending flag and do not narrow"]
    Narrow --> End(["Decision applied"])
    Wait --> End
    Clear --> End
```

**Diagram sources**
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)

**Section sources**
- [DisabledNoticeGate.swift:1-26](file://Kaname/Core/Pure/DisabledNoticeGate.swift#L1-L26)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [OutsideClickPolicy.swift:1-36](file://Kaname/Core/Pure/OutsideClickPolicy.swift#L1-L36)
- [RestrictedActionPolicy.swift:1-168](file://Kaname/Core/Pure/RestrictedActionPolicy.swift#L1-L168)
- [ScanRequestGate.swift:1-54](file://Kaname/Core/Pure/ScanRequestGate.swift#L1-L54)
- [TapRecoveryGate.swift:1-28](file://Kaname/Core/Pure/TapRecoveryGate.swift#L1-L28)
- [SpaceRescanGate.swift:1-33](file://Kaname/Core/Pure/SpaceRescanGate.swift#L1-L33)
- [HyperEscape.swift:1-59](file://Kaname/Core/Pure/HyperEscape.swift#L1-L59)

### Compile-time purity gate

`Package.swift` declares the library name, macOS 14 platform minimum, the `KanameCore` library product, and the two targets. Critically, the target path is `Kaname/Core/Pure` and it enforces:

- Swift 6 language mode.
- `StrictConcurrency` experimental feature.

The comment in the manifest explicitly states the reason: Core/Pure is the migration destination, so a new non-`Sendable` decision type will fail during package compilation before it can reach a tap callback. Under the project’s default main-actor isolation policy, this is stricter than ordinary application builds alone would guarantee. Testing lives separately in `Tests/KanameCoreTests`, depending on `KanameCore`.

This gate has three practical consequences:

1. Pure modules cannot depend on AppKit or SwiftUI.
2. Policies must be `Sendable` if they leave the host module.
3. Tests for models, scanners, matchers, ordering, formatting, conflict detection, search indexing, and exporting can run off-process.

Because `Diag`, `Sanitizer`, and crash-related types sit under Pure, exported content passes redaction even when the diagnostic path runs from a background queue or exception context.

**Section sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)

## Architecture Overview

The engine sits between input events and user-facing surfaces while delegating almost everything else to collaborators. `ShortcutEngine` is annotated `@MainActor` and marked deliberately thin in its own documentation: pure decisions belong in prefix resolution and ordering; accessibility work belongs in `MenuScanner`; persistence belongs in the stores; drawing belongs to SwiftUI.

Concrete collaborators are constructed lazily inside `ShortcutEngine`:

- `monitor` — global key tap.
- `appContext` — frontmost application identity.
- `catalogLoader` — AX menu scanning.
- `appDirectory` — available apps for scope browsing.
- `karabiner` — variable bridge.
- `updateChecker` — manual update probe.
- `presenters` — built once through the App-provided factory.
- `conflicts` — cross-app conflict index.
- `bindingEditor` — recording edits.
- `rowRunner` — element resolution, menu activation, and chord replay.
- `catalogCoordinator` — scan policy and result publication.
- `liveTest` — listen-only verification session.
- `search` — palette session.
- `panel` — row listing and paging.
- `diagnostics` — support report assembly.

```mermaid
sequenceDiagram
    participant OS as "macOS Event Tap"
    participant Monitor as "KeyboardMonitor"
    participant Engine as "ShortcutEngine"
    participant Panel as "PanelSession"
    participant Runner as "RowRunner"
    participant Usage as "UsageStore"

    OS->>Monitor: Key event
    Monitor->>Monitor: Apply swallow rules
    Monitor-->>Engine: KeyEvent asynchronously
    Engine->>Engine: Route prefix and phase
    Engine->>Panel: Rebuild visible rows
    Panel->>Runner: Resolve requested row
    Runner->>Usage: Record usage intent
    Runner-->>Engine: Execution outcome
    Engine->>Panel: Update completion highlight
```

**Diagram sources**
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L200)
- [ShortcutEngine.swift:1-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L200)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)

### Component relationship map

```mermaid
graph LR
    MainEntry["Main"]
    Delegate["AppDelegate"]
    Engine["ShortcutEngine"]
    State["EngineState"]
    Catalog["CatalogCoordinator"]
    Scanner["MenuScanner"]
    Cache["MenuScanCache"]
    Conflicts["ConflictCenter"]
    Ports["PresentationPorts"]
    Panel["PanelSession"]
    Search["SearchSession"]
    Runner["RowRunner"]
    Live["LiveTestCoordinator"]
    Diag["Diag"]
    Karabiner["KarabinerBridge"]
    Monitor["KeyboardMonitor"]
    Matcher["HotkeyMatcher"]
    Usage["UsageStore"]

    MainEntry --> Delegate
    Delegate --> Engine
    Delegate --> Diag
    Engine --> State
    Engine --> Catalog
    Engine --> Panel
    Engine --> Search
    Engine --> Runner
    Engine --> Conflicts
    Engine --> Live
    Engine --> Ports
    Engine --> Karabiner
    Engine --> Diag
    Catalog --> Scanner
    Catalog --> Cache
    Catalog --> Conflicts
    Catalog --> Ports
    Monitor --> Match["HotkeyMatcher"]
    Monitor --> Diag
    Panel --> Runner
    Search --> Runner
    Runner --> Usage
    Panel --> Ports
    Search --> Ports
```

**Diagram sources**
- [AppDelegate.swift:1-200](file://Kaname/App/AppDelegate.swift#L1-L200)
- [ShortcutEngine.swift:1-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L200)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L200)

## Detailed Component Analysis

### Application layer

`KanameMain.main()` creates an `NSApplication` instance, assigns the main-actor-isolated `AppDelegate` as its delegate, sets `.accessory` activation policy, and runs the run loop. The comment explains why the legacy SwiftUI `MenuBarExtra` scene was replaced: macOS can drop or re-parent the status item without handing the app a usable handle, and creating a SwiftUI `Settings` scene showed an empty window at launch. An agent owning its `NSStatusItem` has no scenes to misconfigure, and every window opens on demand through an `NSWindowController`.

`AppDelegate.init` installs the crash reporter before touching disk, constructs `SettingsStore` and `UsageStore`, configures structured logging from initial preferences, begins the crash-report sentinel, and logs launch summary, redaction-policy status, and resolved language. Later launch steps include:

- Installing the GURL event handler before AppKit can install its own.
- Selecting regular vs accessory activation from preference.
- Self-test mode, single-instance guard, and background activity.
- Headless diagnostics export from an environment variable.
- Login-item synchronization and engine startup.
- Optional conflict rescan from another environment variable.
- Status item installation, main menu wiring, and optional preview.

Termination runs one exit sequence: sentinel cleanup first, then both store flushes, and finally anything that contacts another process. The ordering is documented explicitly — items are sorted by how much they cannot recover later.

```mermaid
sequenceDiagram
    participant Main as "KanameMain"
    participant App as "NSApplication"
    participant Delegate as "AppDelegate"
    participant Store as "SettingsStore"
    participant Log as "Diag"
    participant Report as "CrashReporter"

    Main->>App: Create shared instance
    Main->>App: Set delegate
    App->>Delegate: didFinishLaunching
    Delegate->>Report: install()
    Delegate->>Store: construct
    Delegate->>Log: configure from initial settings
    Delegate->>Report: beginSession()
    Delegate->>Delegate: start engine
    Delegate->>Store: flush on termination
    Report->>Report: markCleanExit()
```

**Diagram sources**
- [Main.swift:15-27](file://Kaname/App/Main.swift#L15-L27)
- [AppDelegate.swift:1-200](file://Kaname/App/AppDelegate.swift#L1-L200)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-L200)

**Section sources**
- [Main.swift:1-28](file://Kaname/App/Main.swift#L1-L28)
- [AppDelegate.swift:1-200](file://Kaname/App/AppDelegate.swift#L1-L200)

### Orchestrator and state split

`ShortcutEngine` owns the public coordination surface: `start()`, `dismissPanel()`, `activatePanel()`, `refreshSearch()`, `rescanCrossAppConflicts()`, `startPreview()`, and diagnostics assembly. It also owns the transient pointer-location tracking and the focus-dispatch window so repeated notifications collapse into one focus-loss close and one rescan.

Its dependencies show the intended shape clearly:

| Dependency | Kind | Why lazy |
|---|---|---|
| `presenters` | Factory closure over protocols | Builds concrete UI controllers outside Core |
| `conflicts` | Coordinator | Needs `ownerName(forBundleID:)` |
| `bindingEditor` | Editor | Needs settings store and a hotkey-swallow updater |
| `rowRunner` | Executor | Needs presentation callbacks |
| `catalogCoordinator` | Scan coordinator | Needs dismiss, conflict recomputation, and input-state hooks |
| `liveTest` | Tester session | Needs external bindings and listening callback |
| `search` | Palette session | Needs catalog coordinator and execution path |
| `panel` | Panel session | Needs row runner and presentation callbacks |
| `diagnostics` | Report builder | Needs state, settings, usage, and frontmost info |

The `EngineState` split deserves emphasis here. Published properties drive SwiftUI; session properties coordinate gestures; catalog and cache entries survive rebuilds but expire when their owning snapshot changes. Surface ownership uses opaque tokens so an old surface's delayed action cannot fire into a newer one.

**Section sources**
- [ShortcutEngine.swift:1-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L200)
- [EngineState.swift:1-200](file://Kaname/Core/Engine/EngineState.swift#L1-L200)

### Catalog scanning pathway

`CatalogCoordinator.reload(force:preserveOnEmpty:)` decides who to scan, protects against stale publications, and only calls the heavy loader after asserting the request is current. It increments `catalogGeneration`, captures the captured generation, and runs the actual load in a detached task. When the result returns, it checks twice:

1. Whether preview mode ended the reason for the scan.
2. Whether another scan beat it with a higher generation.

Both branches clear loading state through `clearLoadingState(ifCurrent:)` and return without publishing. The generation counter is therefore the primary cancellation signal. If a forced rescan produced nothing but kept a useful previous catalog, `CatalogPublishPolicy.keepsPrevious(...)` preserves it instead of showing an empty panel. Otherwise the new catalog is published, conflicts recomputed, caches cleared, and surfaces refreshed.

```mermaid
flowchart TD
    Reload(["reload(force, preserveOnEmpty)"]) --> Preview{"Preview active?"}
    Preview -->|Yes| Drop["Drop early"]
    Preview -->|No| Frontmost{"Frontmost app known?"}
    Frontmost -->|No| ClearState["Clear loading state"]
    Frontmost -->|Yes| SelfCheck{"Is self?"}
    SelfCheck -->|Yes| Debug["Skip own process"]
    SelfCheck -->|No| MarkLoad["Set isCatalogLoading and increment generation"]
    MarkLoad --> Background["Start background load"]
    Background --> BackEarly{"Stale or preview?"}
    BackEarly -->|Yes| Cleanup["Clear loading state for generation"]
    BackEarly -->|No| Empty{"Preserve-on-empty eligible?"}
    Empty -->|Yes| KeepPrev["Keep previous catalog"]
    Empty -->|No| Publish["Replace catalog and publish"]
    Publish --> Recompute["Recompute conflicts and refresh surfaces"]
```

**Diagram sources**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)

**Section sources**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)

### Trigger pathway

The trigger path moves input through a dedicated tap thread. `KeyboardMonitor` creates the tap and drains it on its own run loop. The crucial design change described in its comments is that a main-thread wedge previously left an enabled tap with a callback that could not run — every subsequent key waited out the tap timeout and could force a power-button reset. On a dedicated thread the tap keeps accepting events, the swallow decision reads a published `ComposedSwallowState` snapshot, and the engine receives keys asynchronously.

The monitor maintains:

- Swallow rules.
- Modifier codes swallowed during a live gesture.
- Decoding mode.
- Outside-click swallow rectangles.
- Consumed key-down tracking.
- Health and backoff state.
- A watchdog.
- A bounded `InputMailbox`.
- A drain-flatten flag so a burst costs one main-thread hop instead of one per event.

Before entering the event pipeline, the tap applies `KeySwallowRules` and `ChordComposition` policies. Those policies are pure: they compute whether the stroke should be swallowed purely from the current input and configuration snapshot.

```mermaid
sequenceDiagram
    participant Kernel as "Kernel event stream"
    participant Tap as "Tap run loop"
    participant Rules as "KeySwallowRules"
    participant Compose as "ChordComposition"
    participant Mailbox as "InputMailbox"
    participant Engine as "ShortcutEngine"
    participant Row as "PanelSession"

    Kernel->>Tap: Raw key event
    Tap->>Rules: Classify input
    Rules-->>Tap: Swallow decision
    Tap->>Compose: Compose chord
    Compose-->>Tap: Stroke and swallow hint
    Tap->>Mailbox: Queue key
    Mailbox-->>Engine: Single drained batch
    Engine->>Row: Update rows or execute
```

**Diagram sources**
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L200)

**Section sources**
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L200)

### Execution pathway

A panel row activation goes through a consistent plan. `RestrictedActionPolicy.restriction(for:)` classifies the row as allowed or restricted, preferring chord matching over localized titles. `PanelRowActionPlan.outcome(request:restriction:source:hasChord:)` then converts the requested action into the final outcome: run, copy shortcut, copy menu item, unsupported-source notice, restriction notice, or no-copy notice. Config-file rows have no execution path; restricted actions have no execution path; ordinary shortcuts run.

`RowRunner` resolves the accessible element, presses it through `MenuTrigger`, and falls back to `ShortcutInjector` chord replay when appropriate. It records usage and reports success or failure through `presenters.notices`. Both the panel and the search palette ask the same plan, so clicking a restricted row behaves the same as pressing its run key.

```mermaid
flowchart TD
    Request(["Row activation request"]) --> Source{"Config-file row?"}
    Source -->|Yes| CopyRoute{"Has chord?"}
    CopyRoute -->|Yes| CopyShortcut["Copy shortcut"]
    CopyRoute -->|No| NothingToCopy["Say nothing to copy"]
    Source -->|No| Restrict{"Restricted action?"}
    Restrict -->|Yes| Restricted["Show restriction notice or copy"]
    Restrict -->|No| Allowed{"Allowed?"}
    Allowed -->|Yes| Execute["Resolve and execute"]
    Allowed -->|No| NothingToCopy
    Execute --> Result(["Outcome reported"])
```

**Diagram sources**
- [RestrictedActionPolicy.swift:1-168](file://Kaname/Core/Pure/RestrictedActionPolicy.swift#L1-L168)

**Section sources**
- [RestrictedActionPolicy.swift:1-168](file://Kaname/Core/Pure/RestrictedActionPolicy.swift#L1-L168)
- [SearchSession.swift:1-200](file://Kaname/Core/Engine/SearchSession.swift#L1-L200)

### Settings write pathway

`SettingsStore` is the single writer of `Application Support/Kaname/settings.json`. Its `@Published` `settings` property compares the new value against `oldValue` and skips persistence while loading or when there is no effective change. Changes go through `schedulePersist()`, which:

1. Honors preview mode by refusing to write to disk.
2. Cancels any pending write.
3. Schedules a `DispatchWorkItem` on the main queue after `writeDelay`, currently `0.35` seconds.
4. Clears the pending reference when the item fires.
5. Writes atomically through `JsonFileStore.save(...)`.

The delay is long enough to absorb slider drags and text-edit bursts but short enough that a crash loses at most one gesture. `flush()` cancels any outstanding item and forces an immediate write. It is called on termination, where the ordinary timer would otherwise never run.

Migration runs during initialization: a schema version is recorded, older 1.x preferences or the old 2.0 UserDefaults blob are migrated, and a future schema is opened read-only with a logged warning.

```mermaid
flowchart TD
    Change(["settings assignment"]) --> Loading{"Still loading?"}
    Loading -->|Yes| Ignore["Do not persist"]
    Loading -->|No| Changed{"New value different?"}
    Changed -->|No| Ignore
    Changed -->|Yes| Preview{"Preview session?"}
    Preview -->|Yes| MemoryOnly["Reject disk write"]
    Preview -->|No| Cancel["Cancel previous write"]
    Cancel --> Schedule["Schedule 0.35 s write"]
    Schedule --> Expired{"Timer fired?"}
    Expired -->|No| Waiting["Stay queued"]
    Expired -->|Yes| Schema{"Readable schema version?"}
    Schema -->|No| Refuse["Refuse overwrite"]
    Schema -->|Yes| Atomic["Write atomic payload"]
    Atomic --> Done(["Persistent"])
```

**Diagram sources**
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)

**Section sources**
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)

### Usage record pathway

Usage records flow from `RowRunner` through `UsageStore`, which debounces and batches writes. The separation allows a rapid series of executions without competing disk writers. Read paths are separate from write paths: the engine asks whether a command is a favorite or needs updated counts, while the store handles scheduling.

This mirrors the `SettingsStore` pattern, though usage data is derived and less critical to lose instantly. The audit harness script `verify_usage_store_isolation.sh` exists in the repository specifically to confirm the store remains isolated from other subsystems.

**Section sources**
- [ARCHITECTURE.md:1-166](file://docs/en/ARCHITECTURE.md#L1-L166)

### Conflict resolution pathway

`ConflictCenter` maintains a per-owner index across running applications. `ShortcutEngine` supplies a lazy owner-name fetcher, and `CatalogCoordinator` supplies the fresh binding list whenever a catalog publication completes. `SearchSession` and the settings window can additionally request a cross-app scan, whose progress appears on `EngineState` as `isScanningCrossApp`, `crossAppScanState`, `crossAppFailedAppCount`, and `crossAppScannedAt`.

Resolution is a combination of three parts:

1. **Detection** — `ConflictDetector` identifies bindings claiming the same chord.
2. **Indexing** — `ConflictCenter` associates findings with the owning application.
3. **Policy** — `BindingSource`, `RestrictedActionPolicy`, and the visibility rules decide whether a binding is shown, copied, or hidden.

The purge path in `CatalogCoordinator.clearForIdentityChange()` resets catalogs, system/config bindings, search corpus, and conflict lists when the frontmost app identity changes. Stale rows must not masquerade as the next app's complete catalog.

**Section sources**
- [ShortcutEngine.swift:1-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L200)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)

### Karabiner bridging pathway

`KarabinerBridge` transports a boolean panel-state signal to Karabiner Elements through `karabiner_cli`. It is `nonisolated` and `@unchecked Sendable` because:

- Drain scheduling and CLI execution happen on a utility queue.
- Failure must be quiet.
- A missing or wedged child must not block the caller.
- The first failure is reported once.

It coalesces adjacent state changes under a single drain. `publish(panelIsVisible:isEnabled:)` sets the desired value, marks one drain scheduled, and returns immediately. The worker picks up the latest value and only speaks when the value differs from `lastWritten`. `clearAndWait()` sets the desired value to `false` and synchronously drains exactly once on shutdown, preventing a lingering `1` from suppressing the user's rule until the next launch.

Each child process is terminated if it exceeds `writeTimeout`, currently `0.8` seconds. Output is discarded because nothing reads the pipe — keeping the reader open would block the child and recreate the original unbounded-wait problem.

```mermaid
sequenceDiagram
    participant Engine as "ShortcutEngine"
    participant Bridge as "KarabinerBridge"
    participant Queue as "Utility dispatch queue"
    participant CLI as "karabiner_cli"
    participant Daemon as "Karabiner daemon"

    Engine->>Bridge: publish(visible, enabled)
    Bridge->>Bridge: Set desired value
    Bridge->>Queue: Schedule drain
    Queue->>Bridge: drain()
    Bridge->>Bridge: Compare lastWritten
    alt Available and different
        Bridge->>CLI: --set-variables payload
        CLI->>Daemon: Variable update
        Daemon-->>CLI: Exit status
        Bridge->>Bridge: Record lastWritten
    else Unavailable or unchanged
        Bridge->>Bridge: Stay silent
    end
```

**Diagram sources**
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)

**Section sources**
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)

## Dependency Analysis

```mermaid
graph TB
    subgraph AppLayer["App Layer"]
        M["Main"]
        A["AppDelegate"]
    end

    subgraph Orchestration["Orchestration"]
        E["ShortcutEngine"]
        ES["EngineState"]
        CCO["CatalogCoordinator"]
        PS["PanelSession"]
        SS["SearchSession"]
        CC["ConflictCenter"]
        RR["RowRunner"]
        LTC["LiveTestCoordinator"]
    end

    subgraph Wiring["Platform Wiring"]
        KMON["KeyboardMonitor"]
        MS["MenuScanner"]
        MSC["MenuScanCache"]
        SB["KarabinerBridge"]
        SES["SettingsStore"]
        US["UsageStore"]
        DG["Diag"]
        CR["CrashReporter"]
        DE["DiagnosticsExporter"]
    end

    subgraph Pure["Pure Logic - KanameCore"]
        POL["Policies"]
        GATE["Gates"]
        SCAN["Scanners"]
        IDX["Indexers"]
        MODEL["Models"]
    end

    M --> A
    A --> E
    A --> SES
    A --> US
    A --> DG
    A --> CR
    E --> ES
    E --> CCO
    E --> PS
    E --> SS
    E --> CC
    E --> RR
    E --> LTC
    E --> KMON
    E --> SB
    E --> DG
    E --> SES
    E --> US
    CCO --> MS
    CCO --> MSC
    PS --> RR
    SS --> RR
    KMON --> DG
    SES --> DG
    DE --> CR
    DE --> DG
    MS --> POL
    MS --> GATE
    RR --> POL
    SS --> GATE
    PS --> GATE
```

**Diagram sources**
- [ShortcutEngine.swift:1-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L200)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)
- [Package.swift:1-28](file://Package.swift#L1-L28)

The enforced direction is `App → Core`. Within Core, wiring depends on Pure; orchestration depends on wiring and Pure; Pure has no outward dependency on the rest of the project except `Foundation`. The ports break the remaining compile-time edge: `Core/Ports/PresentationPorts.swift` defines only protocol shapes, and `AppDelegate` instantiates the concrete controllers.

Two notable runtime reversals are accepted deliberately:

- Controllers hold a `ShortcutEngine` so they can ask it to dismiss themselves.
- The engine holds `EnginePresenters` and invokes presentation methods.

The compiler constraint is removed; the runtime graph is intentionally allowed to be mutual. This trades a harder-to-see connection for a testable, compilable engine module.

**Section sources**
- [PresentationPorts.swift:1-101](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L101)
- [ARCHITECTURE.md:1-166](file://docs/en/ARCHITECTURE.md#L1-L166)

## Performance Considerations

| Path | Mechanism | Impact |
|---|---|---|
| Settings write | Debounced `DispatchWorkItem` at 0.35 s | Batched slider and editor bursts become one atomic JSON write |
| Karabiner variable | Coalesced drain on a utility queue with ~0.8 s write timeout | Multiple panel open/close toggles within one second cost one child process |
| Main-thread input hop | Bounded `InputMailbox` and single drain flag | Long main-thread wedges do not accumulate unbounded key replays |
| Tap thread | Dedicated run loop away from `main` | Event processing survives a blocked main thread |
| Catalog load | Background concurrency limit of two with generation gating | Slow scans from a prior app cannot overwrite a newer result |
| Focus rescan | Collapsed via `FocusRescanGate` and a single work item | Space or desktop transitions produce one rescan |
| Space rescan | `SpaceRescanGate` with a per-app interval | Repeated Space notifications within the interval are discarded |
| Disabled notice | `DisabledNoticeGate` with a fixed interval | The same clicked row explains itself once per period |
| Panel page budget | Cached by `RowBudgetKey` | Rebuilds reuse sizing when inputs have not changed |
| Filter corpus | Built once per catalog, invalidated when catalog or keys change | Inline filtering does not rescan on every arrow key |
| Conflict analysis | Lazy evaluation and cached counts | Full conflict detection is not forced on every search |

The recurring pattern is *ask once, debounce aggressively, and validate freshness before paying*. Generation tokens and owned tokens are the consistency primitives behind expensive async operations; intervals and queues control pacing.

[No sources needed since this section aggregates patterns already analyzed above]

## Troubleshooting Guide

### Structured logging

`Diag` is the single facade. Call sites use tags such as `.start`, `.scan`, `.ui`, `.storage`, `.export`, `.crash`, and `.exit`. Calls pass autoclosure messages, so building the message costs only a comparison when the level is filtered out. Two sinks are used:

- Unified log — full-resolution developer view through `log show`.
- File sink — durable log surviving process death, sanitized before writing.

The internal logger selection follows a tag table rather than a generic category, so diagnostic searches group related lines cleanly. `applySettings(_:)` lets a running session rotate logging verbosity without restarting.

### Crash reporting

`CrashReporter.install()` is called before `SettingsStore` touches any file. That is the earliest realistic crash point, and leaving the app without a crash reporter there would hide the root cause. Installation is main-actor-isolated only for the single AppKit call; everything else is genuinely `nonisolated`, because POSIX handlers run on arbitrary threads.

There are two independent capture mechanisms:

1. `NSException` — handler runs inside a live runtime and writes the full report immediately.
2. Fatal signal — arming pre-computes fragment paths and pre-encodes signal-specific text. At fault time, the handler opens the file, writes a minimal record, and re-raises so the system stack remains intact.

A `session.active` sentinel distinguishes a real crash from a clean unexpected exit. `CrashReporter.beginSession()` reports previous fragments, claims the sentinel, arms fragment writing, prunes old reports, and logs whether signal capturing is actually armed. `markCleanExit()` removes the sentinel only when this process owns it.

### Exported diagnostics archive

`DiagnosticsExporter.export(to:settings:)` copies `logs/` and `crash/` into a temporary bundle, writes `session-info.json` through `DiagnosticsRedactor`, and zips it with `ditto`. Nothing in the exporter performs network operations. Importantly, it documents:

- Redaction ran at the write boundary.
- The manifest itself is redacted.
- Missing logs or crashes are reported as fields rather than thrown.
- A failed archive is only thrown when nothing usable was produced.
- Sanitizer failures appear in `sanitizerFailedPatterns`, which is the one exported error that must remain empty.

Headless export is triggered through `KANAME_EXPORT_DIAGNOSTICS=/path/to/report.zip` from `AppDelegate`, and headless conflict scanning uses `KANAME_RESCAN_CONFLICTS=1`.

**Section sources**
- [Diag.swift:1-201](file://Kaname/Core/Services/Diag.swift#L1-L201)
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-L200)
- [DiagnosticsExporter.swift:1-200](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L200)
- [AppDelegate.swift:1-200](file://Kaname/App/AppDelegate.swift#L1-L200)

## Conclusion

Kaname’s architecture turns a complex keyboard-and-accessibility system into four layers with strict compile-time edges:

1. **App** owns lifecycle, processes, URLs, stores, previews, and export entry points.
2. **Orchestrator** coordinates input, scanning, conflict discovery, sessions, and presentation.
3. **Platform wiring** owns AccessKit, Carbon, HID, storage, diagnostics, and windows.
4. **Pure logic** owns models, scanners, matchers, policies, and gates with no UI dependency.

The most valuable architectural decisions are portable beyond this specific codebase:

- **Port contracts instead of concrete classes** keep a coordinator testable without spawning a SwiftUI window tree.
- **Immutable policies plus minimal gate state** make high-frequency decisions predictable.
- **A SwiftPM target enforcing Swift 6 strict concurrency** catches non-`Sendable` decisions at package build time.
- **Debounced, atomic writes** protect both configuration and transient diagnostics from burst writes.
- **Background scans with generation gating** keep slow scans harmless.
- **A dedicated tap thread and bounded mailbox** keep the event stream alive when the UI hangs.
- **Dual crash capture plus a clean-sentinel distinction** preserves actionable information in the worst exit paths.

Future work should continue expanding pure logic out of the orchestrator rather than adding more coordination to `ShortcutEngine`. When a branching decision can be expressed as inputs and outputs, it belongs in Pure; when it involves timing, threads, screens, or persistence, it belongs closer to the platform layer.

[No sources needed since this section summarizes without analyzing specific source files]

## Appendices

### End-to-end pathway summary

| Pathway | Entry | Layers touched | Primary outputs |
|---|---|---|---|
| Trigger | Global key event | AppKit tap → Pure chord policy → Orchestrator → Panel | Visible rows or narrowed list |
| Execution | Row click or run key | Orchestrator → Policy plan → AX or injector → Usage | Outcome notice and usage record |
| Scan | Frontmost change, setting, or forced rescan | Coordinator → Generator → Loader → Catalog → Conflicts | Updated catalog and search corpus |
| Settings write | `@Published` assignment | Orchestrator → Store → Debounce → Atomic JSON | `settings.json` |
| Usage record | Successful or attempted action | Orchestrator → Store → Debounced background write | `usage.json` |
| Conflict resolution | Catalog publication or manual scan | Coordinator → Detector → Indexer → UI | Per-owner conflict view |

### Configuration references

| Concern | Implementation | Default or constant |
|---|---|---|
| Purity gate | SwiftPM target path and language mode | Swift 6, `StrictConcurrency` |
| Settings debounce | `SettingsStore.writeDelay` | 0.35 seconds |
| Karabiner timeout | `KarabinerBridge.writeTimeout` | 0.8 seconds |
| Disabled notice window | `DisabledNoticeGate.interval` | 3 seconds |
| Space rescan window | `SpaceRescanGate.interval` | 0.75 seconds |
| Hyper-dismiss window | `HyperEscape.dismissWindow` | 1.0 second |
| Panel page budget | `PanelSession.panelPageSize` | Derived from frame and column count |
| Logging facets | `Diag.diagTag` cases | `scan`, `input`, `storage`, `ui` |

[No sources needed since this appendix consolidates earlier analysis]