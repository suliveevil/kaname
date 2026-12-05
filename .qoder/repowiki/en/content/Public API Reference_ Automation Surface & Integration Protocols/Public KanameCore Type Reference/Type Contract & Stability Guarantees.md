# Type Contract & Stability Guarantees

<cite>
**Referenced Files in This Document**
- [Package.swift](file://Package.swift)
- [README.md](file://README.md)
- [SettingsPayload.swift](file://Kaname/Core/Pure/SettingsPayload.swift)
- [SemanticVersion.swift](file://Kaname/Core/Pure/SemanticVersion.swift)
- [AppVersion.swift](file://Kaname/Core/Pure/AppVersion.swift)
- [EnginePhase.swift](file://Kaname/Core/Pure/EnginePhase.swift)
- [PanelState.swift](file://Kaname/Core/Pure/PanelState.swift)
- [KeyFormatter.swift](file://Kaname/Core/Pure/KeyFormatter.swift)
- [TriggerNarrowGate.swift](file://Kaname/Core/Pure/TriggerNarrowGate.swift)
- [InputWatchdog.swift](file://Kaname/Core/Pure/InputWatchdog.swift)
- [PresentationPorts.swift](file://Kaname/Core/Ports/PresentationPorts.swift)
- [ci.yml](file://.github/workflows/ci.yml)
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

This document describes the **public contract and stability guarantees** of the `KanameCore` library target. It is written so that both new contributors and long-time maintainers can reason about what a public symbol in the core layer may look like, how it must be written, and why the compiler enforces those rules today.

The library target is declared in `Package.swift`. It exposes a single `.library(name: "KanameCore", targets: ["KanameCore"])`, rooted at `Kaname/Core/Pure`, built with Swift 6 language mode and `enableExperimentalFeature("StrictConcurrency")`. That target is the only place where the keyboard engine logic, panel state, settings models, scanning results, conflict detection, diagnostics, and versioning live — compiled once and linked into both the app executable and the test bundle.

The central rule of this contract is purity under strict concurrency: every exposed type in `Kaname/Core/Pure` must be nonisolated, value-only (no class inheritance), and `Sendable` across the concurrency boundary. The Swift 6 toolchain will refuse to compile any decision type that is not `Sendable` before it can reach an event-tap callback — meaning the failure surfaces at edit time, not at runtime. Foundation is the only permitted runtime dependency there; AppKit, Combine, os, and Carbon are forbidden and live behind the App-layer ports.

Because these symbols are recompiled into both the application and its tests on every change, they must remain stable. There is no separate distribution format of `KanameCore`; its ABI-like surface is whatever `import KanameCore` imports. The deprecation policy for persisted data is encoded in the schema-version field of `SettingsPayload`, which acts as the compatibility boundary between builds.

**Section sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)
- [README.md:1-30](file://README.md#L1-L30)

## Project Structure

The repository splits the project into layers by responsibility rather than by technology:

| Layer | Path | Purpose | Runtime Dependencies |
| --- | --- | --- | --- |
| Core/Pure | `Kaname/Core/Pure` | Pure value models, engines, policies, scanners, formatters, and migration. Zero UI dependencies. | `Foundation` only |
| Core/AX | `Kaname/Core/AX` | Accessibility API accessors for menu bars, windows, and permissions. | `Foundation` + AppKit accessibility |
| Core/Engine | `Kaname/Core/Engine` | Orchestrates scanning, conflict analysis, search sessions, and panel lifecycle. | Depends on `Pure` and `AX` |
| Core/Input | `Kaname/Core/Input` | Keyboard monitor, shortcut injection, modifier tracking. | App-level bridge to event taps |
| Core/Ports | `Kaname/Core/Ports` | Protocols describing what the UI layer provides (`PanelPresenting`, `NoticePresenting`, `SettingsPresenting`, `PermissionsPresenting`, `PermissionGuidePresenting`). | `AppKit` + `Foundation` |
| Core/Services | `Kaname/Core/Services` | Crash reporting, localization bridge, file log store, update checker. | App-level integrations |
| Core/Storage | `Kaname/Core/Storage` | On-disk persistence for settings and usage statistics. | Filesystem I/O |
| App | `Kaname/App` | `Main.swift`, `AppDelegate`, preview scenarios. Glue between engine and UI. | Everything above |
| UI | `Kaname/UI/**` | SwiftUI views, panel controllers, HUD, permissions guide, settings window. | `AppKit` + `SwiftUI` |
| Tests | `Tests/KanameCoreTests` | One test per pure family; coverage enforced against `Kaname/Core/Pure` only. | `KanameCore` |

```mermaid
graph TB
    subgraph "App Layer"
        App["App<br/>Main.swift, AppDelegate"]
        UI["UI<br/>Views, Controllers"]
    end

    subgraph "Core Layer"
        Ports["Ports<br/>PresentationPorts.swift"]
        Engine["Engine<br/>Orchestrators"]
        AX["AX<br/>Accessibility API"]
        Input["Input<br/>Keyboard monitoring"]
        Services["Services<br/>Crash, Logs, Update"]
        Storage["Storage<br/>Settings, Usage"]
    end

    subgraph "Pure Layer (KanameCore)"
        Pure["Kaname/Core/Pure<br/>Value types, engines,<br/>policies, scanners,<br/>formatters, versions"]
    end

    App --> UI
    App --> Engine
    UI --> Ports
    Engine --> Pure
    Engine --> AX
    Engine --> Input
    Engine --> Storage
    Engine --> Services
    Services --> Storage
    AX --> Engine
    Pure --> Engine
    Ports --> App
```

**Diagram sources**
- [Package.swift:8-24](file://Package.swift#L8-L24)
- [PresentationPorts.swift:1-20](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L20)

The `KanameCore` product owns exactly one target path: `Kaname/Core/Pure`. The build script comments in the manifest explain the ordering intent explicitly — because the pure layer is where migration lives, the Swift 6 check that rejects a non-`Sendable` decision type runs *first*, well before anything touches a tap callback.

**Section sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)

## Core Components

The following families are the backbone of the public contract. They are all value-only, `nonisolated`, and where they cross an isolation or storage boundary, `Sendable`. Types that represent configuration values also adopt `Codable` and, when the cases form an enumeration over user-facing choices, `CaseIterable`.

### Value Model Families

| Family | Representative Symbol | Role | Required Conformance |
| --- | --- | --- | --- |
| Configuration enums | `KeyPosition`, `RowAction`, `TriggerGesture`, `TriggerKey`, `KeyFormatter.Style` | User-selectable options surfaced in settings and panels. | `String`, `Codable`, `CaseIterable`, `Hashable`, `Sendable` |
| Configuration snapshots | `AppSettingsSnapshot` (consumed via `SettingsPayload`) | Envelope for on-disk settings. | `Codable`, nested `Sendable` members |
| Version values | `SemanticVersion` | Comparison of built versus installed releases. | `Comparable`, `Equatable`, `Sendable`, `CustomStringConvertible` |
| Display strings | `AppVersion` | Single canonical spelling of the app's version across every surface. | `nonisolated` static-only interface |
| State snapshots | `PanelState`, `PanelGroup`, `PanelRow` | Immutable-on-read snapshot observed by SwiftUI; every field replaced wholesale. | `nonisolated`, `Identifiable` (rows/groups), `Sendable` fields |
| Phase/state enums | `EnginePhase` | Where the panel session currently is: idle, armed, active. | `Equatable`, `Sendable` |
| Policy enums | `RecordingPolicy`, `InjectionTargetPolicy`, `RestrictedActionPolicy`, `MenuCachePolicy`, `SearchResultLimits` | Behaviour toggles without side effects. | `Hashable`, `Sendable`, `Codable` where persisted |
| Key chord types | `KeyChord`, `KeyStep`, `KeyToken` | The typed representation of a chord, including modifiers and keys. | `Equatable`, `Sendable`, `Codable` |
| Filter and selection | `PanelFilter`, `PanelSelection`, `PendingModifiers`, `ModifierSet` | Modifier queues, narrow filters, and selection resolution. | `Hashable`, `Sendable` |
| Result verdicts | `LiveTestVerdict`, `PanelTriggerAudit.Verdict`, `LogTailResult` | Outcomes of a live shortcut test or a tail read. | `Equatable`, `Sendable` |
| Diagnostics | `TapHealth`, `TapDiagnostics`, `RunFailureNotice`, `Sanitizer` | Observability and redaction. | `Equatable`, `Sendable`, `Codable` |
| Gates and trackers | `TriggerNarrowGate`, `InputWatchdog`, `FocusChangeGate`, `SpaceRescanGate`, `ScanRequestGate`, `LatchedTicks` | State-driven decision points driven by events, never timers. | `Equatable`, `Sendable` |
| Scanners | `AlfredScanner`, `KarabinerScanner`, `SkhdScanner`, `KeyboardMaestroScanner`, `BetterTouchToolScanner`, `HammerspoonScanner`, `ConfigFileScanner` | Read-only parsing of third-party config sources. | `Hashable` (result models), `Sendable` |
| Formatters and exporters | `KeyFormatter`, `MarkdownExporter`, `CrashLogFormatter`, `DescriptionCleaner` | Deterministic string rendering. | `nonisolated`, stateless |

A defining pattern is that **pure decision types are plain `enum`s with `Equatable` (and often `Sendable`) cases**, never classes and never stored closures or references. `TriggerNarrowGate.Decision` is the archetypal example: three literal cases deciding whether a `flagsChanged` event should be ignored, clear a pending flag, or narrow the list — and the whole function is `nonisolated`.

**Section sources**
- [AppSettingsModel.swift:1-80](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L80)
- [KeyFormatter.swift:1-40](file://Kaname/Core/Pure/KeyFormatter.swift#L1-L40)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [InputWatchdog.swift:1-61](file://Kaname/Core/Pure/InputWatchdog.swift#L1-L61)
- [EnginePhase.swift:1-16](file://Kaname/Core/Pure/EnginePhase.swift#L1-L16)

## Architecture Overview

The layering of `KanameCore` is intentionally restrictive. The dependency direction is strictly one-way, and the only escape hatch from the pure layer is through protocol ports defined in `Kaname/Core/Ports`. Those ports are what keep `Core/Engine` free of `AppKit`: the engine declares the shape of the UI it needs, and `AppDelegate` constructs the real controllers and hands them over as `EnginePresenters`. The object graph is still mutual at runtime, but the *compile-time* knowledge is gone — which is precisely what made the engine untestable and unbuildable on its own before the split.

```mermaid
sequenceDiagram
    participant Tap as "Event tap thread"
    participant Guard as "TriggerNarrowGate"
    participant Engine as "ShortcutEngine (Pure)"
    participant Port as "PanelPresenting (Ports)"
    participant View as "SurfacePanelController (UI)"

    Tap->>Guard: decision(waitingForRelease, triggerKeyDown)
    Guard-->>Tap: .wait | .clearPending | .narrow
    Tap->>Engine: process keystroke / flags change
    Engine->>Engine: compute PanelState + AppSettingsSnapshot
    Engine->>Port: presentPanel(state, settings)
    Port->>View: draw overlay from snapshot
    View-->>Port: close() on outside click
    Port-->>Engine: panel dismissed
```

**Diagram sources**
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [PresentationPorts.swift:1-101](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L101)

### The Purity Gate

`Package.swift` applies two settings to the `KanameCore` target: `swiftLanguageMode(.v6)` and `enableExperimentalFeature("StrictConcurrency")`. Combined, this makes every isolated actor and every shared reference require an explicit `@Sendable` transfer. Because `Kaname/Core/Pure` contains no `class` definitions in its public surface and no global mutable state, the correct implementation is to mark everything `nonisolated`. Any type that accidentally carries an isolated reference, a non-Sendable closure, or a non-`Sendable` enum case becomes a hard compile error:

- It fails on the `KanameCore` target itself, during the same incremental rebuild triggered by editing the file.
- It fails in the app target before the offending type ever reaches a tap callback.
- It fails in the test bundle, since `KanameCoreTests` depends on `KanameCore`.

This is the most important practical implication of the architecture: **the compiler is your gatekeeper, and it is configured to guard against threading problems at the exact point where you introduce them.**

**Section sources**
- [Package.swift:8-20](file://Package.swift#L8-L20)

## Detailed Component Analysis

### Settings Payload, Migration, and Schema Versions

`SettingsPayload` is the envelope for `settings.json`. It is `nonisolated` and `Codable`, containing only a `schemaVersion: Int` and an `AppSettingsSnapshot`. The migration logic lives in the same file as `SettingsMigrator`, which is deliberate: migration is where the payload is upgraded, and keeping it beside the envelope means the reader always sees the current version next to the transformation.

The migration strategy is **read-first and tolerant**:

- Every field decodes with `decodeIfPresent`, so an older payload loses nothing.
- Every schema change so far has been additive or a plain deletion — an unknown key is silently ignored and disappears on the next save.
- There is therefore no rewrite step yet; the version is still *read*, not only written, so a future change knows where to insert its step and can report that it upgraded a file from an older build.

```mermaid
flowchart TD
    Start(["Read settings.json"]) --> Decode["Decode SettingsPayload with decodeIfPresent"]
    Decode --> CheckFuture{"schemaVersion > currentVersion?"}
    CheckFuture -->|Yes| ShowDecodedOnly["Show decoded subset<br/>refuse automatic rewrite"]
    CheckFuture -->|No| Migrate["migrate(payload) - steps applied in order"]
    Migrate --> ClearLegacy["Clear TriggerMode to nil"]
    ClearLegacy --> Normalize["Apply normalized() defaults"]
    Normalize --> ReturnSettings["Return AppSettingsSnapshot"]
    ShowDecodedOnly --> End(["Persisted file survives downgrade"])
    ReturnSettings --> End
```

**Diagram sources**
- [SettingsPayload.swift:1-110](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L110)

#### Compatibility Boundary Rules

| Rule | Implementation | Why |
| --- | --- | --- |
| Old files are safe | `decodeIfPresent` everywhere | No field loss across upgrades |
| Newer build writes refused | `canAutomaticallyRewrite(schemaVersion:)` returns false when the file is newer | A downgrade cannot clobber unknown fields |
| Future files still render | `isOutdated(_:)` and `canAutomaticallyRewrite(...)` are consulted before writing | Users see partial state instead of a crash |
| Unknown keys drop | Default-decoded fields fill in absent values | Additive changes need no step |
| Legacy decisions survive only if exact | e.g. v4 legacy run/copy pair matched by identity only | A custom pair is never mutated halfway |
| TriggerMode cleared after migration | `settings.triggerMode = nil` after v5 split | The pre-v5 setting is fully represented by the three v5 fields |

The `triggerMode` history is the clearest illustration of the deprecation policy. `TriggerMode` is still declared `Codable` and `CaseIterable` so old files round-trip through decoding, but it is set to `nil` at the end of `migrate`. The four legacy cases — `holdModifiers`, `doubleTapCommand`, `hotkey`, `disabled` — each map deterministically onto the trio of v5 fields (`hotkeyTriggerEnabled`, `modifierTriggerEnabled`, `triggerGesture`, `triggerKey`). Crucially, only the exact legacy defaults move; anything the user recorded is treated as a decision and left alone, half-new or half-old.

**Section sources**
- [SettingsPayload.swift:1-110](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L110)

### SemanticVersion — Built vs Installed

`SemanticVersion` is a minimal semantic-version struct used by the update checker. It normalizes incoming strings by stripping a leading `v`/`V`, discarding pre-release suffixes (the part after `-`) and metadata (the part after `+`), then splitting on `.`. If the first component cannot parse as an integer, the initializer returns `nil` — malformed input is rejected rather than producing a default version.

Comparison is performed by tuple comparison over `(major, minor, patch)`, which gives lexicographic precedence consistent with Xcode-style version semantics. `description` renders `major.minor.patch`, which the diagnostics export and the About tab use.

The contract worth noting: `init?(raw:)` is the only way to construct a version from text, so every consumer must handle the `nil` case explicitly. There is no implicit coercion, which keeps comparison failures visible at the call site rather than surfacing as a silent zero-version later.

**Section sources**
- [SemanticVersion.swift:1-32](file://Kaname/Core/Pure/SemanticVersion.swift#L1-L32)

### AppVersion — Canonical Version Spelling

`AppVersion` is the single source of truth for how the app labels itself everywhere. Its documentation states the design goal directly: a build is identified by the *source it was built from*, not by a monotonic build number that merely repeats the marketing version. The short commit is stamped into `Info.plist` as `KanameCommit` by `scripts/stamp_commit.sh`, and the parentheses carry it, suffix included — for example `fe9e9e2c0-dirty` for a modified tree.

Two behaviors matter for stability:

- A bundle built outside the stamping script has no commit to show and says `unknown` rather than falling back to `CFBundleVersion`. That is intentional: the build number was exactly the thing this format exists to stop displaying.
- `shortCommit(_:)` truncates only the hex digits, preserving whatever comes after — so appending `(-dirty)` survives truncation.

`AppVersion.display` is `static` and takes optional inputs; `Bundle.kanameVersionDisplay` wraps it and caches the result of the single dictionary lookup. Because there is one spelling for every surface — the About tab, the launch log, the diagnostics export, the crash report — drifting apart is structurally impossible.

**Section sources**
- [AppVersion.swift:1-56](file://Kaname/Core/Pure/AppVersion.swift#L1-L56)

### PanelState, PanelRow, and PanelGroup — Snapshot Semantics

`PanelState` is the immutable-on-read snapshot that SwiftUI observes. Its documented invariant is that every field is replaced wholesale — there is no partial state to get out of sync. The snapshot holds both the structural view (`groups`, `pageIndex`, `pageCount`, `totalCount`) and transient bookkeeping that belongs to the panel session (`filter`, `heldModifiers`, `latchedModifiers`, `latchedOrder`, `completedRowID`, `shiftHintActive`, `expandedTools`, `isNarrowing`, `triggerNarrowPending`, `runningRowID`).

Two derived properties illustrate the design discipline:

- `hasSingleMatch` reads `flatRowIDs.count == 1` rather than storing a second copy of row count, with the comment that drift is exactly what a second copy produces.
- `beginRunning(rowID:_)` claims a run slot and returns `false` if another run is already in flight, while `endRunning(_:)` releases it only when the id still matches — so a stale completion after the panel moved to another app clears nothing else's state.

`PanelRow` and `PanelGroup` carry `id: String` so rows can be addressed without flattening in the view, and `PanelGroup.totalCount: Int?` distinguishes "this page's rows are all there is" (explicitly `nil`) from a paged section where the heading must still print the real total. The `-1` index sentinel serves double duty as "not addressable" and as the cursor's null state, compared only for rows whose `index >= 0`.

```mermaid
classDiagram
    class PanelState {
        +bool isVisible
        +bool isScanning
        +bool isPinned
        +[String] prefixLabels
        +[PanelGroup] groups
        +Int pageIndex
        +Int pageCount
        +Int totalCount
        +String appName
        +bool hasConflicts
        +bool usedBuiltInCatalog
        +bool showsFavoritesOnly
        +[String] flatRowIDs
        +PanelFilter filter
        +ModifierSet heldModifiers
        +ModifierSet latchedModifiers
        +[ModifierSet] latchedOrder
        +String? completedRowID
        +bool shiftHintActive
        +Set~ConfigTool~ expandedTools
        +bool isNarrowing
        +bool triggerNarrowPending
        +String? runningRowID
        +Int rowBudget
        +Int headingBudget
        +Int cardBudget
        +Bool isEmpty
        +Bool hasSingleMatch
        +mutating beginRunning(rowID) Bool
        +mutating endRunning(rowID) void
        +mutating beginNewSession() void
    }

    class PanelGroup {
        +String id
        +String title
        +[PanelRow] rows
        +Int? totalCount
        +Bool isCollapsible
        +Bool isExpanded
        +ConfigTool? tool
    }

    class PanelRow {
        +String id
        +[Segment] keySegments
        +String title
        +String note
        +Bool isGroup
        +Bool isEnabled
        +Bool hasConflict
        +Int index
        +Bool isHighlighted
        +Bool isCompleted
        +Bool isFavorite
        +String? hintLabel
        +BindingSource source
        +RestrictedAction? restriction
        +Bool hasChord
        +Verdict? executionVerdict
        +String keyLabel
        +Bool isRestricted
    }

    PanelState "1" o--> "many" PanelGroup : "contains"
    PanelGroup "1" o--> "many" PanelRow : "contains"
```

**Diagram sources**
- [PanelState.swift:1-200](file://Kaname/Core/Pure/PanelState.swift#L1-L200)

**Section sources**
- [PanelState.swift:1-200](file://Kaname/Core/Pure/PanelState.swift#L1-L200)

### KeyFormatter — Rendering Without State

`KeyFormatter` is a `nonisolated` namespace-style enum that renders chords the way macOS does — `⌃⌥⇧⌘` order, no separators, `⇧⌘3`. It defines an internal `Style` case type (`symbols`, `words`) and exposes `render(_:style:)`, `render(step:style:)`, and `breadcrumb(for:style:)` as its public surface.

Inside it, `Segment` is a small struct carrying a `Kind` and `text`. `Kind` is a nested enum over `modifier(ModifierSet)`, `key`, `separator`, and `label`. Both `Segment` and `Kind` are `Sendable`, because the segments travel between threads when composing a rendered label for diagnostics. The `noShortcutPlaceholder` constant is `—"`, documented as deliberately meaningful: a blank column would look like a rendering bug, whereas a dash clearly means "this command has no shortcut".

`label(for:key:style:)` maps raw token names into display glyphs and words, covering function keys, navigation keys, and single-character letters (uppercased when a letter). `symbol(for:)` and `word(for:)` resolve modifiers consistently, and `🌐` is the function-modifier symbol.

Because rendering is deterministic and stateless, `KeyFormatter` can be called safely from nonisolated scanners and verdicts under the app target's default MainActor isolation — exactly the contract the comment promises.

**Section sources**
- [KeyFormatter.swift:1-146](file://Kaname/Core/Pure/KeyFormatter.swift#L1-L146)

### TriggerNarrowGate — State-Driven Decisions Over Timers

`TriggerNarrowGate` decides whether a `flagsChanged` event may narrow the open panel. Its `Decision` enum has three literal cases: `.wait`, `.clearPending`, and `.narrow`. The `decision(waitingForRelease:triggerKeyDown:)` function returns `.narrow` immediately when the panel was not opened by a modifier hold, and otherwise chooses between `.wait` (still holding) and `.clearPending` (just released).

The documentation explains why a timer-based approach was rejected: a 200 ms grace window would misfire on a quick double tap and would still narrow a slow release. The gate is state-driven, which makes it correct by construction — the flag is the only record of intent, and the event stream updates it.

**Section sources**
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)

### InputWatchdog — Thread Wedge Detection

`InputWatchdog` is a `nonisolated` struct modelling the outside view of a failure that the tap itself cannot report about. Its `Action` enum has `none`, `detachTap`, and `reattachTap`. `ticksBeforeDetach` is a `static let` of `2`, giving one tick of tolerance for a heavy moment such as slow disk or a busy allocator.

The critical insight — and the reason this type matters for the contract — is the delivery problem: the tap callback now runs on its own thread, and a disable notification is delivered *through* the callback. If that thread wedges while the tap is enabled, every event waits in front of a callback that cannot run, system timeout notifications queue behind the wedge, and `TapHealth` never hears anything. The watchdog pings the tap thread from its own queue; while pings come back it does nothing, and when they stop it detaches the tap from the input stream from the outside — a disabled tap is harmless, events go straight to the front app, and it reattaches once the thread answers again. The trade is deliberate: shortcuts go dark for as long as the wedge lasts, but the keyboard never does.

```mermaid
stateDiagram-v2
    [*] --> Healthy : "reset()"
    Healthy --> Healthy : "tick(acknowledged: true)"
    Healthy --> Unresponsive : "tick(acknowledged: false)"
    Unresponsive --> Healthy : "tick(acknowledged: true)"
    Unresponsive --> Detached : "unresponsiveTicks >= 2"
    Detached --> Detached : "tick(acknowledged: false)"
    Detached --> Healthy : "tick(acknowledged: true) - reattachTap"
```

**Diagram sources**
- [InputWatchdog.swift:1-61](file://Kaname/Core/Pure/InputWatchdog.swift#L1-L61)

**Section sources**
- [InputWatchdog.swift:1-61](file://Kaname/Core/Pure/InputWatchdog.swift#L1-L61)

### PresentationPorts — The Only Exit from Pure

`PresentationPorts.swift` defines the five protocols that `Core/Engine` may call: `PanelPresenting`, `NoticePresenting`, `SettingsPresenting`, `PermissionsPresenting`, and `PermissionGuidePresenting`, grouped into `EnginePresenters`. All are `@MainActor` and `AnyObject` except `NoticeKind`, which is a `nonisolated enum NoticeKind: Sendable` over `.success`, `.failure`, and `.info`.

The file's header comments explain the motivation verbatim: the engine previously built the four UI controllers itself, each taking `engine: self` back, creating a cycle in the type graph that meant `ShortcutEngine` could not be checked without the whole UI. The dependency now runs `App → Core → these ports`, and the concrete classes stay in `UI/`. The comment notes that the object graph is still mutual at runtime — a controller calls `engine.dismissPanel()` — and that this is deliberate; what is gone is the *compile-time* knowledge.

`NoticeKind` is the cleanest example of the stability contract in action: a small, explicit, `Sendable` enumeration that describes a kind of notice without any AppKit references. The default methods on `NoticePresenting` (two-argument `show(chord:title:)` and `showNotice(text:)`) supply `.success` and `.info` respectively, so call sites cannot accidentally omit a kind.

**Section sources**
- [PresentationPorts.swift:1-101](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L101)

## Dependency Analysis

The dependency relationships are constrained to prevent the very cycles the port protocol split was designed to eliminate. The table below maps actual file-to-file edges discovered in the pure layer.

```mermaid
graph LR
    SettingsPayload["SettingsPayload.swift"] --> AppSettingsModel["AppSettingsModel.swift"]
    AppSettingsModel --> L10n["L10n.swift"]
    AppVersion["AppVersion.swift"] --> L10n
    SemanticVersion["SemanticVersion.swift"]
    PanelState["PanelState.swift"] --> KeyFormatter["KeyFormatter.swift"]
    KeyFormatter --> KeyChord["KeyChord"]
    TriggerNarrowGate["TriggerNarrowGate.swift"]
    InputWatchdog["InputWatchdog.swift"]
    KeyEventRouter["KeyEventRouter.swift"] --> EnginePhase["EnginePhase.swift"]
    Composite["Composite Policies<br/>ConflictedDetector, InjectionPlan, KeySwallowRules"] --> RestrictedAction["RestrictedActionPolicy"]
    Scanners["Alfred / Karabiner / Skhd / <br/>Keyboard Maestro / BetterTouchTool / Hammerspoon"] --> ConfigFile["ConfigFileScanner"]
    Diagnostics["DiagnosticsReportBuilder / DiagnosticsRedactor"] --> Sanitizer["Sanitizer.swift"]
```

**Diagram sources**
- [SettingsPayload.swift:1-110](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L110)
- [AppSettingsModel.swift:1-80](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L80)
- [KeyFormatter.swift:1-40](file://Kaname/Core/Pure/KeyFormatter.swift#L1-L40)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [InputWatchdog.swift:1-61](file://Kaname/Core/Pure/InputWatchdog.swift#L1-L61)

### Permitted vs Forbidden Dependencies

| Dependency | Status | Location | Reason |
| --- | --- | --- | --- |
| `Foundation` | Permitted | All of `Kaname/Core/Pure` | No OS-specific behaviour needed |
| `AppKit` | Forbidden | Not imported in `Kaname/Core/Pure` | Live behind `Core/Ports/PresentationPorts.swift` |
| `Combine` | Forbidden | Not imported in `Kaname/Core/Pure` | Replaced by synchronous snapshots and `Equatable` diffs |
| `os` | Forbidden | Not imported in `Kaname/Core/Pure` | Logging handled by services layer |
| `Carbon` | Forbidden | Not imported in `Kaname/Core/Pure` | System hotkey handling lives in `Core/AX` |
| `SwiftUI` | Forbidden | Not imported in `Kaname/Core/Pure` | Views are in `Kaname/UI` |

The consequence for maintainers is simple: if you find yourself needing to import AppKit in a `Kaname/Core/Pure` file, the right answer is usually to widen an existing port protocol in `PresentationPorts.swift` rather than to reach into `AppKit` directly. Adding a new method to a port is a deliberate extension of the contract; importing AppKit in the pure layer is a regression.

**Section sources**
- [PresentationPorts.swift:1-20](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L20)

## Performance Considerations

Several design choices in the pure layer have direct performance implications, and they are documented in the code comments rather than hidden.

- **`PanelState` sizing budgets are computed once per panel session.** `rowBudget`, `headingBudget`, and `cardBudget` are initialized to `0` and fall back to the rows on screen until computed. Sizing from the page on screen caused the frame to jump on every modifier press, because narrowing removes rows by definition and releasing the key put them back. The frame is now set from this budget once and holds while the list moves inside it. `0` means "not computed yet" — a deliberate sentinel rather than a lazy optional.
- **`PanelState.hasSingleMatch` is derived, never stored.** A second copy of "how many rows there are" would drift. The same discipline applies to `isEmpty`, which is a computed property over `groups.isEmpty`.
- **`PanelState.beginRunning(rowID:)` returns a boolean** so a double-click cannot queue two activations of the same row, and `endRunning(rowID:)` refuses to clear a slot belonging to another row. This converts a potential deadlock into a no-op.
- **`TriggerNarrowGate` avoids a timer.** A 200 ms grace window would misfire on a quick double tap and still narrow a slow release. The stateful gate is deterministic and O(1).
- **`InputWatchdog.ticksBeforeDetach = 2` absorbs one heavy moment.** A single missed ping would not detach the tap, avoiding a brief blip of lost shortcuts on slow disks or busy allocators.
- **`KeyFormatter` parses once, segments once.** The segmented form is passed down to the view, so the view does not re-parse formatted text — the segmented form and the joined string cannot disagree.
- **`AppVersion` caches the `Bundle` dictionary lookup** through `kanyeVersionDisplay`, so the About tab, launch log, diagnostics export, and crash report all share one read.

Coverage enforcement adds a further structural guarantee: the CI job requires at least 70% line coverage over `Kaname/Core/Pure`, and the job fails outright rather than warning. The comment explains the reasoning — the pure code is the only target with a test runner, so a drop below the floor must fail the job.

**Section sources**
- [PanelState.swift:1-200](file://Kaname/Core/Pure/PanelState.swift#L1-L200)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [InputWatchdog.swift:1-61](file://Kaname/Core/Pure/InputWatchdog.swift#L1-L61)
- [KeyFormatter.swift:1-40](file://Kaname/Core/Pure/KeyFormatter.swift#L1-L40)
- [AppVersion.swift:1-56](file://Kaname/Core/Pure/AppVersion.swift#L1-L56)
- [ci.yml:80-118](file://.github/workflows/ci.yml#L80-L118)

## Troubleshooting Guide

### Common Contract Violations and How the Compiler Reports Them

| Symptom | Likely Cause | Where It Fails |
| --- | --- | --- |
| `cannot capture non-Sendable '...' in a globally-concurrent context` | A value-type member carries a reference to an isolated actor or a closure captured from a local scope | `KanameCore` target build |
| `type does not conform to 'Sendable'` | An enum or struct has a non-`Sendable` associated value | `KanameCore` target build |
| `initializer 'init(dictionaryLiteral:)' has been renamed to 'init(from:decoder:)'` | Forgetting `Codable` on a model stored in `SettingsPayload` or a scan result | `KanameCore` target build |
| `value of type 'X' has no member 'y'` | Extending a configuration enum without updating every consumer | App target build |
| Coverage drops below 70% | A new pure type or branch added without a test | CI `Coverage (pure logic)` step |

### Fixing a Non-Sendable Decision Type

The most frequent violation is a decision enum that captures state. The correction pattern is:

1. Make every associated value `Sendable` (typically a bare `String`, `Int`, `UInt16`, `Bool`, or another documented pure enum).
2. If the decision needs data, pass the data explicitly through the function parameters rather than capturing it.
3. If the decision type is used as a map key or stored in a `Set`, add `Hashable`.
4. If it is a configuration enumeration, add `Codable` and `CaseIterable` alongside `Hashable` and `Sendable`.

The `TriggerNarrowGate.Decision` type follows this pattern exactly: `case wait`, `.clearPending`, `.narrow` carry no data at all, so conformance is free and the type is trivially `Sendable`. When data *is* required, follow `TriggerNarrowGate.decision(waitingForRelease:triggerKeyDown:)`, which accepts both values as arguments and returns a literal case — no capture, no state.

### Handling `SettingsMigrator` Upgrade Failures

- A file from a newer build is shown from the decoded subset and every automatic write is refused. This is the correct behaviour: the original file survives a downgrade. Consumers must call `isFuture(_:)` or `canAutomaticallyRewrite(schemaVersion:)` before attempting to persist.
- If `migrate(_:)` appears to skip a change, check the `if payload.schemaVersion < N { ... }` guards. Each guard corresponds to a specific schema boundary, and adding a new one requires choosing the correct previous-version marker.
- Remember that `settings.triggerMode = nil` runs at the end of every migration. If a type that represents the old trigger mode remains in the payload after migration, it has been cleared — any remaining presence indicates a missing migration branch.

### Diagnosing Panel Jumps or Stutter

If the panel resizes unexpectedly, check `PanelState.rowBudget`, `headingBudget`, and `cardBudget`. A value of `0` means the budget has not been computed yet and falls back to the rows on screen; the comment in the snapshot explains that this is deliberate. If the panel is closing too eagerly, inspect `PanelState.runningRowID` — `beginRunning(rowID:)` blocks concurrent runs and `endRunning(rowID:)` guards against clearing a stale identifier.

### Investigating Lost Shortcuts During a Wedge

If shortcuts go dark temporarily, inspect `InputWatchdog.unresponsiveTicks` and `tapDetached`. Two consecutive unanswered pings triggers `.detachTap`; answering again transitions to `.reattachTap` and resets the counter. A persistent `.detachTap` indicates the tap thread is still wedged, and the diagnostic log should show the watchdog pings stopping — not the tap disabling itself, since disable is delivered *through* the callback.

**Section sources**
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [SettingsPayload.swift:1-110](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L110)
- [PanelState.swift:1-200](file://Kaname/Core/Pure/PanelState.swift#L1-L200)
- [InputWatchdog.swift:1-61](file://Kaname/Core/Pure/InputWatchdog.swift#L1-L61)

## Conclusion

The `KanameCore` target is defined by a small number of rules, and the Swift 6 strict-concurrency settings make them enforceable rather than aspirational:

1. **One product, one target.** `Package.swift` declares a single `.library(name: "KanameCore", targets: ["KanameCore"])` rooted at `Kaname/Core/Pure`.
2. **Swift 6 plus strict concurrency.** `swiftLanguageMode(.v6)` and `enableExperimentalFeature("StrictConcurrency")` apply to that target, and the build-order comment states the intent: a non-`Sendable` decision type fails here long before it reaches a tap callback.
3. **Value-only, nonisolated, `Sendable`.** Every exposed type must be a struct or enum with no class inheritance and no global state. Types crossing the concurrency boundary must be `Sendable`; types persisted or transmitted must be `Codable`; types used as set/dictionary keys must be `Hashable`; enumerations over configuration or UI choices must be `CaseIterable`.
4. **Foundation only in the pure layer.** AppKit, Combine, os, and Carbon are forbidden and live behind the App-layer ports. `PresentationPorts.swift` is the approved escape hatch, and extending it is a deliberate contract change rather than a convenience.
5. **Schema version is the compatibility boundary.** `SettingsPayload.schemaVersion` drives read-first migration, refuses files newer than the running build, and records upgrade status without rewriting payloads unless the schema allows it.
6. **Deprecation is data-driven, not binary.** `TriggerMode` remains decodable so old files load, is fully expanded into v5 fields by `migrate(_:)`, and is then set to `nil` — making the deprecation observable and irreversible for stored data.
7. **Stability because of dual compilation.** Pure symbols are recompiled into both the app and its tests on every change, so their public shape is effectively ABI-stable and must not change arbitrarily.

Practical guidance for adding a new public enum or struct without violating the Sendable purity gate: start with `nonisolated`, make every stored property a `Sendable` value type, prefer `String`-backed enums for user-facing choices, add `Codable`, `CaseIterable`, and `Hashable` together, keep associated values free of closures or isolated actors, and ask whether the type truly belongs in `Kaname/Core/Pure` before reaching for AppKit — if it does, extend a port protocol in `PresentationPorts.swift` instead. The compiler will enforce the rest, and the test target guarantees it stays covered.

## Appendices

### Appendix A: Public Contract Checklist for New Symbols

| Question | Answer Expected |
| --- | --- |
| Is the symbol a struct or enum? | Yes. Classes belong in the UI layer. |
| Is it marked `nonisolated`? | Yes, unless it genuinely needs isolation. |
| Are all stored properties `Sendable`? | Yes. Check every nested type too. |
| Does it cross an isolation boundary? | Then it must be `Sendable`. |
| Is it persisted or transmitted? | Then it must be `Codable`. |
| Is it used in a `Set` or as a dictionary key? | Then it must be `Hashable`. |
| Is it a configuration or UI enumeration? | Then it should be `CaseIterable`. |
| Does it need AppKit, Combine, os, or Carbon? | No — extend a port protocol instead. |
| Is there a test for its invariants? | Yes — coverage is gated at 70%. |
| Does it participate in migration? | If yes, update `SettingsMigrator` guards. |

### Appendix B: Schema Version History Reference

| Version | Change | Migration Step |
| --- | --- | --- |
| v3 | Legacy default run/copy key pair | Moves only the exact legacy pair |
| v4 | Normalized run/copy defaults | Identity-checked against legacy defaults |
| v5 | Splits `triggerMode` into three independent switches plus gesture and key | Maps all four legacy cases; clears `triggerMode` |
| v6 | Adds `panelOrder` | No step — default decodes correctly |
| v7 | Removes `doubleTapWindow` | Ignored and dropped on next save |
| v9 | Adds `showConfigToolsInPanel` (default off) | Steps in guard; also copies layout key style/position for palette |
| v10 | Adds `usageSortField` | No step — default or unknown falls back |
| v11 | Adds `karabinerPanelSignalEnabled` | No step — default applies |
| v13 | Splits layout settings between the two surfaces | Copies palette key style and key position from hint panel for pre-split files |

**Section sources**
- [SettingsPayload.swift:50-110](file://Kaname/Core/Pure/SettingsPayload.swift#L50-L110)

### Appendix C: Per-Family API Reference Cross-References

| Family | See Also |
| --- | --- |
| Configuration models | `AppSettingsModel.swift` — `KeyPosition`, `RowAction`, `TriggerMode`, `TriggerGesture`, `TriggerKey` |
| Versioning | `SemanticVersion.swift`, `AppVersion.swift` |
| State snapshots | `PanelState.swift`, `PanelGroup`, `PanelRow` |
| Key rendering | `KeyFormatter.swift` |
| Decision gates | `TriggerNarrowGate.swift`, `FocusChangeGate.swift`, `SpaceRescanGate.swift`, `ScanRequestGate.swift`, `TapRecoveryGate.swift` |
| Watchdog and health | `InputWatchdog.swift`, `TapHealth.swift`, `TapDiagnostics.swift` |
| Scanners | `AlfredScanner.swift`, `KarabinerScanner.swift`, `SkhdScanner.swift`, `KeyboardMaestroScanner.swift`, `BetterTouchToolScanner.swift`, `HammerspoonScanner.swift`, `ConfigFileScanner.swift` |
| Diagnostics | `DiagnosticsReportBuilder.swift`, `DiagnosticsRedactor.swift`, `CrashLogFormatter.swift`, `Sanitizer.swift` |
| Policies | `RecordingPolicy.swift`, `InjectionTargetPolicy.swift`, `RestrictedActionPolicy.swift`, `MenuCachePolicy.swift`, `SearchResultLimits.swift`, `EnginePolicy.swift`, `FavoritesPolicy.swift`, `MenuContentPolicy.swift` |
| Ports and integration | `PresentationPorts.swift` |

[No sources needed since this appendix aggregates previously sourced material]