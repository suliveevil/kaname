# Execution Model: Menu Press, Chord Replay, Cursor Restoration, HUD Toast & Usage Recording

<cite>
**Referenced Files in This Document**
- [RowRunner.swift](file://Kaname/Core/Engine/RowRunner.swift)
- [PanelSession.swift](file://Kaname/Core/Engine/PanelSession.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [MenuTrigger.swift](file://Kaname/Core/AX/MenuTrigger.swift)
- [ShortcutInjector.swift](file://Kaname/Core/Input/ShortcutInjector.swift)
- [HUDPanelController.swift](file://Kaname/UI/HUD/HUDPanelController.swift)
- [UsageStore.swift](file://Kaname/Core/Storage/UsageStore.swift)
- [UsageStatistics.swift](file://Kaname/Core/Pure/UsageStatistics.swift)
- [RunFailureNotice.swift](file://Kaname/Core/Pure/RunFailureNotice.swift)
- [InjectionTargetPolicy.swift](file://Kaname/Core/Pure/InjectionTargetPolicy.swift)
- [PresentationPorts.swift](file://Kaname/Core/Ports/PresentationPorts.swift)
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

This document describes the full execution pipeline that runs from the moment a user selects a row in Kaname's panel or search palette until the action lands in the target application — including what happens when it does not. The pipeline is intentionally designed around two complementary strategies:

1. **Primary strategy — Accessibility menu press.** The engine first asks the operating system to perform the `kAXPressAction` on the resolved menu element. This is the only way to trigger commands that have no keyboard shortcut at all, and it is also the most faithful trigger for commands that do have a shortcut (it exercises the app's own validation exactly as clicking the menu would).
2. **Fallback chord replay.** If the AX press is refused (stale element, app ignores the action), and the row carries a stored chord, the code replays that chord using `CGEvent` injected by `ShortcutInjector`. A one-shot delay before posting ensures the chord is not accidentally doubled if the user pressed again while waiting.

A third branch exists for rows that have **neither** an element to press nor a chord — in this case the code reports a failure rather than doing nothing silently.

The pipeline also preserves the mouse cursor position taken when the surface opened, shows a transient HUD toast confirming success, records usage statistics into a capped LRU store, and surfaces failures through `RunFailureNotice` localized strings.

## Project Structure

The execution path crosses five modules. `PanelSession` decides *what* to run and records usage before pressing; `RowRunner` owns the press-and-fallback sequencing; `MenuTrigger` performs the AX press off the main actor; `ShortcutInjector` performs the CGEvent-based replay after verifying the target is frontmost; `HUDPanelController` presents the brief confirmation; `UsageStore` + `UsageStatistics` persist per-app usage; and `RunFailureNotice` supplies the correct failure sentence depending on whether the menu bar was reachable.

```mermaid
graph TB
    subgraph "UI Layer"
        Panel["PanelSession"]
        HUD["HUDPanelController"]
    end

    subgraph "Core Engine"
        RowRunner["RowRunner"]
        UsageStore["UsageStore"]
        ShortEng["ShortcutEngine (cursor)"]
    end

    subgraph "System Integration"
        MenuTrigger["MenuTrigger"]
        ShortcutInjector["ShortcutInjector"]
    end

    subgraph "Persistence"
        Stats["UsageStatistics"]
        FileStore["usage.json"]
    end

    Panel --> RowRunner
    RowRunner --> UsageStore
    UsageStore --> Stats
    Stats --> FileStore
    RowRunner --> MenuTrigger
    RowRunner --> ShortcutInjector
    RowRunner --> HUD
    RowRunner --> ShortEng
```

**Diagram sources**
- [PanelSession.swift:1028-1100](file://Kaname/Core/Engine/PanelSession.swift#L1028-L1100)
- [RowRunner.swift:200-376](file://Kaname/Core/Engine/RowRunner.swift#L200-L376)
- [MenuTrigger.swift:1-46](file://Kaname/Core/AX/MenuTrigger.swift#L1-L46)
- [ShortcutInjector.swift:1-200](file://Kaname/Core/Input/ShortcutInjector.swift#L1-L200)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)

**Section sources**
- [PanelSession.swift:1028-1100](file://Kaname/Core/Engine/PanelSession.swift#L1028-L1100)
- [RowRunner.swift:1-376](file://Kaname/Core/Engine/RowRunner.swift#L1-L376)

## Core Components

| Component | Responsibility | Key Types / Methods |
|---|---|---|
| `PanelSession` | Owns visible rows, decides execute vs. descend-level, claims running state, records usage, then calls `RowRunner` | `activate(rowID:)`, `activateCatalogItem(_:rowID:)`, `run(item:rowID:)` |
| `RowRunner` | Primary press → fallback replay sequencing, guard checks, usage recording, notice reporting | `run(...)`, `runSystemHotkey(_:)`, `refusesExecution(_:)`, `reportInjectionFailure(_:)` |
| `MenuTrigger` | Performs the AX `kAXPressAction` off the main actor with a 250 ms timeout | `press(_:) async -> Bool` |
| `ShortcutInjector` | Replays a chord via `CGEvent` after verifying the target became frontmost | `post(_:to:delay:)`, `prepareFrontmost(_:)`, `postSteps(_:target:)` |
| `HUDPanelController` | Brief toast for success/info/failure with VoiceOver announcements | `show(chord:title:kind:)`, `showNotice(text:kind:)` |
| `UsageStore` | In-memory `UsageStatistics` updates + debounced file write | `record(usageKey:at:)`, `schedulePersist()`, `flush(timeout:)` |
| `UsageStatistics` | Per-key count + last-used, LRU prune at 800 entries | `record(usageKey:at:)`, `prune()`, `bundleID(fromUsageKey:)` |
| `RunFailureNotice` | Chooses between "menu bar hidden" and generic failure based on scan state | `key(scanState:) -> L10nKey` |

**Section sources**
- [RowRunner.swift:1-376](file://Kaname/Core/Engine/RowRunner.swift#L1-L376)
- [PanelSession.swift:1028-1100](file://Kaname/Core/Engine/PanelSession.swift#L1028-L1100)
- [MenuTrigger.swift:1-46](file://Kaname/Core/AX/MenuTrigger.swift#L1-L46)
- [ShortcutInjector.swift:1-200](file://Kaname/Core/Input/ShortcutInjector.swift#L1-L200)
- [HUDPanelController.swift:1-165](file://Kaname/UI/HUD/HUDPanelController.swift#L1-L165)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [UsageStatistics.swift:1-47](file://Kaname/Core/Pure/UsageStatistics.swift#L1-L47)
- [RunFailureNotice.swift:1-15](file://Kaname/Core/Pure/RunFailureNotice.swift#L1-L15)

## Architecture Overview

The pipeline is a sequence of guarded hand-offs. Each stage can short-circuit and report a specific outcome rather than failing silently.

```mermaid
sequenceDiagram
    participant User as "User"
    participant Panel as "PanelSession"
    participant Runner as "RowRunner"
    participant Trigger as "MenuTrigger"
    participant Injector as "ShortcutInjector"
    participant Store as "UsageStore"
    participant HUD as "HUDPanelController"

    User->>Panel: select row, Enter
    Panel->>Runner: activateCatalogItem(item, rowID)
    Runner->>Runner: refusesExecution(item)?
    Runner->>Store: record(usageKey)  (panel records first)
    Runner->>Panel: dismissPanel()
    Runner->>Trigger: press(element)
    alt AX press succeeds
        Trigger-->>Runner: true
        Runner->>HUD: show(chord, title)  (if setting enabled)
    else AX press fails
        Trigger-->>Runner: false
        Runner->>Runner: item.chord.isEmpty?
        alt row has chord
            Runner->>Injector: post(chord, to: target, delay)
            Injector->>Injector: prepareFrontmost(target)
            Injector->>Injector: waitUntilActive + stepRefusal
            Injector-->>Runner: .sent / .cancelled / errors
            alt .sent
                Runner->>HUD: show(chord, title)
                Runner->>Store: record(usageKey)  (search branch)
            else failure
                Runner->>HUD: showNotice(injectTargetUnavailable / panelRunFailed)
            end
        else row has no chord
            Runner->>HUD: showNotice(RunFailureNotice.key)
        end
    end
```

**Diagram sources**
- [PanelSession.swift:1028-1100](file://Kaname/Core/Engine/PanelSession.swift#L1028-L1100)
- [RowRunner.swift:200-376](file://Kaname/Core/Engine/RowRunner.swift#L200-L376)
- [MenuTrigger.swift:1-46](file://Kaname/Core/AX/MenuTrigger.swift#L1-L46)
- [ShortcutInjector.swift:1-200](file://Kaname/Core/Input/ShortcutInjector.swift#L1-L200)

## Detailed Component Analysis

### 1. The Primary Strategy — Accessibility Menu Press

The panel resolves the live `AXUIElement` behind a row, then calls `MenuTrigger.press(_:)` asynchronously off the main actor. The 250 ms messaging timeout prevents a wedged app from freezing the UI, and a non-success error is logged and propagated as `false` so the caller falls back. Because `kAXPressAction` is performed directly on the element, the app's own validation gates are honored — a menu item disabled in a given context simply refuses the press.

```mermaid
flowchart TD
    Start([Resolve element]) --> HasEl{"Element present?"}
    HasEl -->|No| NoChordCheck["Check row.chord"]
    HasEl -->|Yes| Press["MenuTrigger.press(element)"]
    Press --> Result{"AXUIElementPerformAction == success?"}
    Result -->|Yes| Success["Report executed notice"]
    Result -->|No| NoChordCheck
    NoChordCheck --> ChordEmpty{"item.chord.isEmpty?"}
    ChordEmpty -->|Yes| Failure["RunFailureNotice.show()"]
    ChordEmpty -->|No| Replay["ShortcutInjector.post(chord)"]
```

**Diagram sources**
- [RowRunner.swift:200-376](file://Kaname/Core/Engine/RowRunner.swift#L200-L376)
- [MenuTrigger.swift:1-46](file://Kaname/Core/AX/MenuTrigger.swift#L1-L46)

**Section sources**
- [MenuTrigger.swift:1-46](file://Kaname/Core/AX/MenuTrigger.swift#L1-L46)
- [RowRunner.swift:200-376](file://Kaname/Core/Engine/RowRunner.swift#L200-L376)

### 2. Fallback Chord Replay and One-Shot Timing

When the AX press returns `false` and `item.chord` is non-empty, the code calls `state.enqueueInjection(item.chord, to: target, delay: ...)`. The delay is not arbitrary: for `.panel` it is `0.12` seconds, for `.search` it is `0.18` seconds. The delay exists precisely because a second rapid activation must not race with the pending replay — without it, a repeat click while the first replay is still being scheduled could cause a double chord.

Inside `ShortcutInjector.post(_:to:delay:)`, the flow is:

1. `Task.isCancelled` checkpoint immediately.
2. Resolve the chord into `InjectionStep`s via `InjectionPlan.steps(for:)`; if none exist, return `.emptyChord`.
3. `prepareFrontmost(target)` — verify the process exists, activate it if needed, wait up to `activationTimeout` (0.5 s) polling at `activationPollInterval` (0.02 s).
4. Sleep for the injected `delay`.
5. Re-verify via `InjectionTimeline.outcome(beforeDelay:afterDelay:)` — both pre-delay and post-delay must be `.send`.
6. Post each step with `stepInterval` (0.04 s) gaps, re-verifying before every stroke.

```mermaid
flowchart TD
    Entry([post(_:to:delay:)]) --> Cancelled{"Task.isCancelled?"}
    Cancelled -->|Yes| CancelOut([Return .cancelled])
    Cancelled -->|No| Steps{"InjectionPlan.steps exists?"}
    Steps -->|No| Empty([Return .emptyChord])
    Steps -->|Yes| Prep["prepareFrontmost(target)"]
    Prep --> PrepOk{"Success?"}
    PrepOk -->|No| FailOut([Return prepared failure])
    PrepOk -->|Yes| WaitSleep{"delay > 0?"}
    WaitSleep -->|Yes| DoSleep["Task.sleep(delay)"]
    WaitSleep -->|No| Verify
    DoSleep --> Verify{"afterDelay check"}
    Verify -->|Mismatch| FrontmostErr([Return .targetNotFrontmost])
    Verify -->|Match| PostSteps["postSteps(steps, target)"]
    PostSteps --> StrokeLoop{"More strokes?"}
    StrokeLoop -->|Yes| StepRefuse{"stepRefusal ok?"}
    StepRefuse -->|No| StepFail([Return targetMissing / targetNotFrontmost])
    StepRefuse -->|Yes| PostKey["postKey(code, flags)"]
    PostKey --> More{"index < steps - 1?"}
    More -->|Yes| Gap["sleep(stepInterval)"]
    More -->|No| Done([Return .sent])
    Gap --> StrokeLoop
```

**Diagram sources**
- [ShortcutInjector.swift:1-200](file://Kaname/Core/Input/ShortcutInjector.swift#L1-L200)
- [InjectionTargetPolicy.swift:1-116](file://Kaname/Core/Pure/InjectionTargetPolicy.swift#L1-L116)

**Section sources**
- [ShortcutInjector.swift:1-200](file://Kaname/Core/Input/ShortcutInjector.swift#L1-L200)
- [InjectionTargetPolicy.swift:1-116](file://Kaname/Core/Pure/InjectionTargetPolicy.swift#L1-L116)

### 3. Cursor-Return Restoration

Before the panel or palette takes focus, `ShortcutEngine.scheduleCursorReturn()` captures the current pointer location via `Self.cursorPoint()` (`CGEvent(source: nil)?.location`) and stores the owning session token. Restoration is deferred until the surface closes:

- `adoptCursorReturnForCurrentSession()` sets `cursorReturnPoint` only if unset, and pins `cursorReturnSession` to the current surface token.
- `putCursorBack(session:)` restores only when the token still matches, `isPreviewing` is false, no surface is visible, and the pointer actually moved more than 2 points. It then calls `CGWarpMouseCursorPosition(origin)` and re-associates the hardware mouse with the cursor via `CGAssociateMouseAndMouseCursorPosition(boolean_t(1))` to keep pointer and device cursor in sync.

If no origin was captured (e.g., the surface opened via hotkey and never moved the pointer), the restoration becomes a no-op, avoiding an unnecessary warp.

**Section sources**
- [ShortcutEngine.swift:1580-1650](file://Kaname/Core/Engine/ShortcutEngine.swift#L1580-L1650)

### 4. HUD Toast Presentation and Lifetime Policy

`HUDPanelController` conforms to `NoticePresenting`. Two presentation entry points exist:

- `show(chord:title:kind:)` — success path; appends `✓` for `.success`, otherwise uses the raw body. Calls `present(_:announcement:after:)`.
- `showNotice(text:kind:)` — standalone explanatory notices (e.g., permission issues).

Lifetime policy is driven by `duration(for:)`:

| Kind | Display duration | Purpose |
|---|---|---|
| `.success` | 0.75 s | Quick "command executed" feedback |
| `.failure` | 5.0 s | Failure needs reading time |
| `.info` | 2.5 s | Explanatory, not an outcome |

Width is capped at 520 pt (minimum 180 pt); height grows to fit up to three lines. Positioning centers horizontally within the screen containing the mouse, offset 90 pt above the bottom. VoiceOver support is provided via `NSAccessibility.post(..., .announcementRequested)` with a low priority so it does not interrupt an in-progress reading. The panel is animated in over 0.12 s and out over 0.22 s.

**Section sources**
- [HUDPanelController.swift:1-165](file://Kaname/UI/HUD/HUDPanelController.swift#L1-L165)
- [PresentationPorts.swift:1-101](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L101)

### 5. Usage Recording and LRU Pruning

Recording flows through `UsageStore.record(usageKey:at:)`, which mutates `statistics` (an `UsageStatistics` value) and calls `schedulePersist()`. Persistence is debounced: a pending work item is cancelled and rescheduled on a utility queue with a 1.2 s delay, so multiple rapid runs coalesce into one file write. On termination, `flush(timeout:)` forces a write with a bounded 0.5 s wait.

`UsageStatistics.record(usageKey:at:)` increments the count and updates `lastUsed`, then calls `prune()`. `prune()` drops the least-recently-used entries once `records.count > maxRecords` (800). Keys are `bundleID|chord` strings; `bundleID(fromUsageKey:)` splits on the first `|` and falls back to `"*"`.

```mermaid
classDiagram
    class UsageStore {
        +UsageStatistics statistics
        +Set~String~ favorites
        +record(usageKey, at) void
        +toggleFavorite(usageKey) void
        +reset() void
        +flush(timeout) void
        -schedulePersist() void
    }
    class UsageStatistics {
        +Int totalPresses
        +Dictionary~String,UsageRecord~ records
        +record(usageKey, at) void
        +prune() void
        +bundleID(fromUsageKey) String
    }
    class UsageRecord {
        +Int count
        +Date lastUsed
    }
    UsageStore --> UsageStatistics : "mutates + persists"
    UsageStatistics --> UsageRecord : "maps key to"
```

**Diagram sources**
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [UsageStatistics.swift:1-47](file://Kaname/Core/Pure/UsageStatistics.swift#L1-L47)

**Section sources**
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [UsageStatistics.swift:1-47](file://Kaname/Core/Pure/UsageStatistics.swift#L1-L47)

### 6. Failure Notification via RunFailureNotice

`RunFailureNotice.key(scanState:)` maps the scan state to a localization key:

- `ScanState.menuBarUnavailable` → `.panelRunMenuBarHidden` ("the menu bar is not readable right now")
- Otherwise → `.panelRunFailed` (generic failure)

This distinction matters because a hidden menu bar is temporary and actionable (a user-facing answer), whereas a stale element is a property of the row. `ReportInjectionFailure(_:)` maps injection outcomes to notices:

| Outcome | Notice text |
|---|---|
| `.cancelled` | None (engine-initiated abort) |
| `.targetMissing`, `.targetNotFrontmost` | `.injectTargetUnavailable` |
| `.emptyChord`, `.eventCreationFailed` | `.panelRunFailed` |

**Section sources**
- [RunFailureNotice.swift:1-15](file://Kaname/Core/Pure/RunFailureNotice.swift#L1-L15)
- [RowRunner.swift:330-376](file://Kaname/Core/Engine/RowRunner.swift#L330-L376)

### 7. "Row Has a Shortcut" vs. "Row Has No Shortcut"

The critical divergence point is inside `RowRunner.run(_:_:_:origin:target:style:)`:

- **Row has a shortcut** (`!item.chord.isEmpty`): after a failed AX press, the code proceeds to `state.enqueueInjection(...)`. On `.sent`, the toast shows the rendered chord and — for the `.search` origin — `usageStore.record(usageKey:)` is called. For `.panel` origin, usage was recorded *before* the press (in `activateCatalogItem`).
- **Row has no shortcut** (`item.chord.isEmpty`): the code logs a specific error ("menu press failed and row ... has no shortcut to replay") and shows a `RunFailureNotice`-based failure notice, leaving the surface open (nothing ran, so there is nothing to dismiss).

Additionally, `refusesExecution(_:)` blocks `.configFile` items entirely (showing `.panelUnsupportedSource`) and any item whose `RestrictedActionPolicy.restriction(for:)` is restricted (showing `.panelRestrictedNotice`), both returning `true` before any press attempt.

```mermaid
flowchart TD
    Run(["RowRunner.run"]) --> Refuse{"refusesExecution(item)?"}
    Refuse -->|Yes| Blocked["Show unsupported / restricted notice"]
    Refuse -->|No| SessionCheck{"surfaceSessionToken unchanged?"}
    SessionCheck -->|No| Drop([Exit silently])
    SessionCheck -->|Yes| HasEl{"element != nil?"}
    HasEl -->|Yes| Press["await MenuTrigger.press"]
    Press --> PressOK{"pressed == true?"}
    PressOK -->|Yes| Executed["showExecutedNotice + usage (search)"]
    PressOK -->|No| HasChord{"item.chord.isEmpty?"}
    HasChord -->|Yes| NoChord["Log + RunFailureNotice.show()"]
    HasChord -->|No| TargetOK{"target != nil?"}
    TargetOK -->|No| MissingTarget["reportInjectionFailure(.targetMissing)"]
    TargetOK -->|Yes| Enqueue["enqueueInjection(chord, delay)"]
    Enqueue --> Outcome{"outcome == .sent?"}
    Outcome -->|Yes| Executed2["showExecutedNotice + usage (search)"]
    Outcome -->|No| InjectFail["reportInjectionFailure(outcome)"]
```

**Diagram sources**
- [RowRunner.swift:200-376](file://Kaname/Core/Engine/RowRunner.swift#L200-L376)

**Section sources**
- [RowRunner.swift:200-376](file://Kaname/Core/Engine/RowRunner.swift#L200-L376)

## Dependency Analysis

The engine holds protocols (`PanelPresenting`, `NoticePresenting`, `SettingsPresenting`, `PermissionsPresenting`, `PermissionGuidePresenting`) defined in `PresentationPorts.swift`. Concrete controllers live under `UI/` and are wired once by `AppDelegate`. This breaks the compile-time cycle between Core and UI while allowing runtime callbacks.

```mermaid
graph LR
    RowRunner --> MenuTrigger
    RowRunner --> InjectionTarget["InjectionTargetPolicy"]
    RowRunner --> UsageStore
    RowRunner --> Presenters["EnginePresenters"]
    PanelSession --> RowRunner
    PanelSession --> UsageStore
    ShortcutEngine --> PanelSession
    HUDPanelController --> PresentationPorts
    UsageStore --> UsageStatistics
    UsageStore --> FileStore["JsonFileStore"]
```

**Diagram sources**
- [PresentationPorts.swift:1-101](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L101)
- [RowRunner.swift:1-376](file://Kaname/Core/Engine/RowRunner.swift#L1-L376)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)

**Section sources**
- [PresentationPorts.swift:1-101](file://Kaname/Core/Ports/PresentationPorts.swift#L1-L101)

## Performance Considerations

- **AX press off the main actor**: `MenuTrigger.press(_:)` is `@concurrent`/`nonisolated` because a synchronous `AXUIElementPerformAction` could freeze the panel indefinitely against a hung app. The 250 ms timeout bounds this.
- **Debounced persistence**: `UsageStore.schedulePersist()` batches writes behind a 1.2 s window on a utility queue, preventing a synchronous whole-file write on the main thread from causing a visible hitch during rapid runs.
- **Bounded flushing**: `flush(timeout: 0.5)` avoids hanging on quit by using `DispatchGroup.wait` with a hard limit.
- **Cursor warp cost**: `putCursorBack()` guards against warping when movement is below 2 points, avoiding unnecessary `CGWarpMouseCursorPosition` calls.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide

Common failure scenarios and how they surface:

| Scenario | Guard / Check | Response |
|---|---|---|
| AX permission dropped mid-flight | `InjectionTimeline.verdict` + `stepRefusal` on every step | `.targetMissing` or `.targetNotFrontmost` → `injectTargetUnavailable` notice |
| Chord's target app has no visible window | `prepareFrontmost` waits `activationTimeout`; if not active, `.targetNotFrontmost` | `injectTargetUnavailable` notice |
| AX press fails and row has no chord | `item.chord.isEmpty` branch | `RunFailureNotice.key` → `panelRunMenuBarHidden` or `panelRunFailed` |
| Config row executed directly | `refusesExecution` checks `.configFile` | `panelUnsupportedSource` info notice |
| Restricted action executed directly | `RestrictedActionPolicy.restriction(for:)` | `panelRestrictedNotice` info notice |
| Target disappears between checks | `InjectionTimeline.outcome(before:after:)` requires both `.send` | `.targetNotFrontmost` → `injectTargetUnavailable` |
| Pasteboard refuses copy | `pasteboard.setString` returns false | `Diag.error` with char count |
| `CGEvent` creation fails | `postKey` returns false | `.eventCreationFailed` → `panelRunFailed` |
| Replay cancelled (shutdown / newer replay) | `Task.isCancelled` checkpoints | `.cancelled` → no failure reported |

**Section sources**
- [RowRunner.swift:200-376](file://Kaname/Core/Engine/RowRunner.swift#L200-L376)
- [ShortcutInjector.swift:1-200](file://Kaname/Core/Input/ShortcutInjector.swift#L1-L200)
- [RunFailureNotice.swift:1-15](file://Kaname/Core/Pure/RunFailureNotice.swift#L1-L15)

## Conclusion

The execution model is built around defensive sequencing: the AX press is tried first because it works for chords-without-shortcuts and mirrors real user clicks; chord replay is the precise fallback, gated by multiple `CGEvent`-level verifications so nothing posts into the wrong app. Cursor position is captured once per session and restored only when meaningful. Success is acknowledged with a brief HUD toast, and usage is recorded idempotently with a deterministic LRU cap. Every failure has an explicit branch that surfaces a localized message rather than failing silently.

[No sources needed since this section summarizes without analyzing specific files]