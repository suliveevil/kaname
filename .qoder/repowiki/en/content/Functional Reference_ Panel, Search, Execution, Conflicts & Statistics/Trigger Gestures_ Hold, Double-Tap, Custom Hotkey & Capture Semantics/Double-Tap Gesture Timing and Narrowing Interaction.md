# Double-Tap Gesture Timing and Narrowing Interaction

<cite>
**Referenced Files in This Document**
- [CommandDoubleTap.swift](file://Kaname/Core/Pure/CommandDoubleTap.swift)
- [DoubleTapTiming.swift](file://Kaname/Core/Pure/DoubleTapTiming.swift)
- [TriggerNarrowGate.swift](file://Kaname/Core/Pure/TriggerNarrowGate.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [EngineState.swift](file://Kaname/Core/Engine/EngineState.swift)
- [PopupGate.swift](file://Kaname/Core/Input/PopupGate.swift)
- [TapDiagnostics.swift](file://Kaname/Core/Pure/TapDiagnostics.swift)
- [CommandDoubleTapTests.swift](file://Tests/KanameCoreTests/CommandDoubleTapTests.swift)
- [DoubleTapTimingTests.swift](file://Tests/KanameCoreTests/DoubleTapTimingTests.swift)
- [TriggerNarrowGateTests.swift](file://Tests/KanameCoreTests/TriggerNarrowGateTests.swift)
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

This document describes the double-tap trigger surface: the gesture "press the trigger modifier key twice to pin the panel", and how the engine turns two physical key edges into a decision rather than an extra filter token.

The gesture lives on three small, pure components plus one integration point:

- `DoubleTapTiming` — the timing tolerance model. It clamps macOS's own double-click speed into a safe window range so neither an extreme user setting nor a very slow machine can change what the gesture means.
- `ModifierDoubleTap` — the state machine that records the first tap's release time, records when the second tap began, and decides whether a release completed the gesture or was just a single tap.
- `TriggerNarrowGate` — the decision about whether a held-modifier event should narrow the open panel while the triggering key is still physically down.
- `ShortcutEngine.handleModifiers` — where the two types are composed with the configuration (`triggerGesture == .doubleTap`, `triggerKey.isPressed`) and with `PopupGate`, which prevents apps from swallowing the diagnostic taps.

The public API surfaces through `AppSettingsSnapshot.triggerGesture` (a `.doubleTap` value), `AppSettingsSnapshot.triggerKey`, and `NSEvent.doubleClickInterval`. The engine stores one instance of `ModifierDoubleTap` in `EngineState.modifierDoubleTap`.

**Section sources**
- [DoubleTapTiming.swift:1-20](file://Kaname/Core/Pure/DoubleTapTiming.swift#L1-L20)
- [CommandDoubleTap.swift:1-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L1-L79)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [EngineState.swift:120-124](file://Kaname/Core/Engine/EngineState.swift#L120-L124)

## Project Structure

The gesture spans four layers of the repository:

| Layer | File | Responsibility |
| --- | --- | --- |
| Pure policy | `DoubleTapTiming.swift` | Derives the allowed gap from the system double-click interval and clamps it. |
| Pure state machine | `CommandDoubleTap.swift` | Owns edge history and answers whether a complete double-tap just finished. |
| Pure gate | `TriggerNarrowGate.swift` | Decides wait / clear-pending / narrow without any timer. |
| Engine integration | `ShortcutEngine.swift` | Reads settings, calls the state machine, opens the panel, and routes narrow decisions. |
| Cross-process guard | `PopupGate.swift` | Detects pop-ups so they do not swallow modifier events used by the gesture. |
| Diagnostics | `TapDiagnostics.swift` | Reports tap-health failures observed during these flows. |

```mermaid
flowchart TD
    Key["Physical key edge"] --> Gate["PopupGate<br/>is a popup on screen?"]
    Gate -->|no| Engine["ShortcutEngine.handleModifiers"]
    Gate -->|yes| Forward["Forward unchanged"]
    Engine --> Tap{"triggerGesture ==<br/>.doubleTap?"}
    Tap -->|no| Narrow["Normal narrow path"]
    Tap -->|yes| State["ModifierDoubleTap.process"]
    State --> Decision{"process returns true?"}
    Decision -->|yes| Panel["togglePinnedPanel<br/>(triggerNarrowPending = pressed)"]
    Decision -->|no| EdgeHandled["event consumed as edge only"]
    Panel --> Trigger["TriggerNarrowGate.decision"]
    Trigger --> Wait["wait — keep full list"]
    Trigger --> Clear["clearPending — drop flag, no rebuild"]
    Trigger --> Narrow
```

**Diagram sources**
- [ShortcutEngine.swift:905-980](file://Kaname/Core/Engine/ShortcutEngine.swift#L905-L980)
- [PopupGate.swift:20-50](file://Kaname/Core/Input/PopupGate.swift#L20-L50)
- [TriggerNarrowGate.swift:20-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L20-L30)

**Section sources**
- [ShortcutEngine.swift:905-1010](file://Kaname/Core/Engine/ShortcutEngine.swift#L905-L1010)
- [EngineState.swift:120-124](file://Kaname/Core/Engine/EngineState.swift#L120-L124)

## Core Components

### `DoubleTapTiming` — the timing tolerance model

`DoubleTapTiming` is a non-isolated enum that owns one static closed range and one derived window. Its design intent, documented in its doc comment, is that the window is **not** a user preference: it follows macOS's already-tuned double-click speed, but is clamped so an extreme setting cannot alter the gesture's semantics.

- `range`: a `ClosedRange<TimeInterval>` equal to `0.25...0.6`. The lower bound keeps two fast presses from merging; the upper bound stops a stray press much later from completing a gesture that ended long ago.
- `window(systemDoubleClickInterval:)` returns the clapped window. If the interval is non-finite (`.infinity` or `.nan`) it falls back to the lower bound instead of opening the gesture indefinitely. A finite value inside the range passes through unchanged; below the floor it is raised; above the ceiling it is lowered.

The tests confirm every branch: pass-through at 0.4, clamp-up at 0.1 → 0.25, clamp-down at 1.2 → 0.6, and the `.infinity` / `.nan` fallback to 0.25. The migration test confirms the old `doubleTapWindow` field was removed from the persisted payload schema.

A key design consequence: because the window is derived purely from system data plus constants, it is free of hidden global state and trivially testable.

**Section sources**
- [DoubleTapTiming.swift:1-20](file://Kaname/Core/Pure/DoubleTapTiming.swift#L1-L20)
- [DoubleTapTimingTests.swift:1-46](file://Tests/KanameCoreTests/DoubleTapTimingTests.swift#L1-L46)

### `ModifierDoubleTap` — the edge-decision state machine

`ModifierDoubleTap` is a `nonisolated struct` implementing `Equatable`. The doc comment is explicit about what is and is not timed: only the gap between the two taps is timed. How long a finger stays on a key is irrelevant — a slow press is still a tap, and a trigger held through the second tap completes when it comes up.

Private state:

| Field | Type | Meaning |
| --- | --- | --- |
| `isPressed` | `Bool` | Trigger key state on the previous event; used for edge detection. |
| `pressIsCandidate` | `Bool` | The current press belongs to the gesture; a typed key clears it so a chord's release does not become a tap. |
| `firstTapEndedAt` | `Date?` | When the first tap ended; the second tap must begin within the window. |
| `secondTapDownAt` | `Date?` | When the second press began, if it is the second half of the gesture. |

Public API:

- `process(pressed:now:window:) -> Bool` — feeds one `flagsChanged` edge. Returns `true` only on the release that completes the second tap. The first single tap is remembered and never acted on.
- `cancel()` — resets all three fields, used when a real typed key interrupts the candidate stream.

The internal flow of `process` is:

```mermaid
flowchart TD
    Start(["process(pressed, now, window)"]) --> Defer["defer: isPressed = pressed"]
    Defer --> DownCheck{"pressed AND NOT wasPressed?"}
    DownCheck -->|Yes| GapTooLong{"has firstTapEndedAt<br/>AND now - first > window?"}
    GapTooLong -->|Yes| Reset["Clear firstTapEndedAt & secondTapDownAt"]
    GapTooLong -->|No| KeepOld["Keep existing first tap"]
    Reset --> MarkCandidate["pressIsCandidate = true"]
    KeepOld --> MarkCandidate
    MarkCandidate --> WasSecond{"firstTapEndedAt != nil?"}
    WasSecond -->|Yes| RecordDown["secondTapDownAt = now"]
    WasSecond -->|No| NoRecord["No second record"]
    RecordDown --> ReturnFalse["return false"]
    NoRecord --> ReturnFalse
    DownCheck -->|No| UpCheck{"NOT pressed AND wasPressed?"}
    UpCheck -->|Yes| HasSecond{"secondTapDownAt != nil?"}
    HasSecond -->|Yes| Complete["Clear candidate, clear first end,<br/>return true"]
    HasSecond -->|No| FirstEnd{"pressIsCandidate?"}
    FirstEnd -->|Yes| SetEnd["firstTapEndedAt = now"]
    FirstEnd -->|No| Skip["Nothing recorded"]
    SetEnd --> ReturnFalseUp["return false"]
    Skip --> ReturnFalseUp
    UpCheck -->|No| ReturnDefault["return false"]
    ReturnFalse --> End(["Exit"])
    ReturnFalseUp --> End
    ReturnDefault --> End
    Complete --> End
```

**Diagram sources**
- [CommandDoubleTap.swift:42-74](file://Kaname/Core/Pure/CommandDoubleTap.swift#L42-L74)

Concrete decision flow, expressed as snippet paths:

- `pressTimestamp` → `firstTapEndedAt` is set on the first release; `secondTapDownAt` is set on the second down. Both live on the struct. See [CommandDoubleTap.swift:20-40](file://Kaname/Core/Pure/CommandDoubleTap.swift#L20-L40).
- `isWithinWindow()` → `now.timeIntervalSince(firstTapEndedAt) > window`; see [CommandDoubleTap.swift:48-55](file://Kaname/Core/Pure/CommandDoubleTap.swift#L48-L55).
- `shouldActivate()` → the overall return of `process`, `true` exactly when `secondTapDownAt` was present on the release edge; see [CommandDoubleTap.swift:60-72](file://Kaname/Core/Pure/CommandDoubleTap.swift#L60-L72).

Edge cases covered by tests:

- One quick press-and-release only records the first half. See [CommandDoubleTapTests.swift:10-16](file://Tests/KanameCoreTests/CommandDoubleTapTests.swift#L10-L16).
- Two taps inside the window complete. See [CommandDoubleTapTests.swift:18-25](file://Tests/KanameCoreTests/CommandDoubleTapTests.swift#L18-L25).
- Gap at the boundary: exact values are avoided in assertions because `Date` arithmetic makes the exact boundary ambiguous in floating point; the test uses 0.39 / 0.44 to stay clearly inside. See [CommandDoubleTapTests.swift:27-35](file://Tests/KanameCoreTests/CommandDoubleTapTests.swift#L27-L35).
- A typed key cancels the candidate; the chord's release must not become a first tap. See [CommandDoubleTapTests.swift:37-47](file://Tests/KanameCoreTests/CommandDoubleTapTests.swift#L37-L47).
- The second tap may be held longer than the window. See [CommandDoubleTapTests.swift:49-56](file://Tests/KanameCoreTests/CommandDoubleTapTests.swift#L49-L56).
- A slow first press still counts as the first tap. See [CommandDoubleTapTests.swift:58-66](file://Tests/KanameCoreTests/CommandDoubleTapTests.swift#L58-L66).
- A second press after the window starts a fresh first tap. See [CommandDoubleTapTests.swift:68-77](file://Tests/KanameCoreTests/CommandDoubleTapTests.swift#L68-L77).
- A stale candidate does not fire on an unrelated later release. See [CommandDoubleTapTests.swift:79-92](file://Tests/KanameCoreTests/CommandDoubleTapTests.swift#L79-L92).
- Releasing a key that was never pressed is ignored. See [CommandDoubleTapTests.swift:94-99](file://Tests/KanameCoreTests/CommandDoubleTapTests.swift#L94-L99).

**Section sources**
- [CommandDoubleTap.swift:1-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L1-L79)
- [CommandDoubleTapTests.swift:1-94](file://Tests/KanameCoreTests/CommandDoubleTapTests.swift#L1-L94)

### `TriggerNarrowGate` — preventing the second tap from becoming a filter token

`TriggerNarrowGate` is a `nonisolated enum` whose `decision(waitingForRelease:triggerKeyDown:) -> Decision` answer drives the narrow input loop. The doc comment explains why it exists: the press that summons the panel is a trigger, not a filter. With hold-to-open the modifier is still physically down when the panel appears, and treating it as a held prefix would narrow the list before the user sees it. The panel records that it is waiting for that key's release; this gate is the single place that decides what a modifier event means.

`Decision` is an `Equatable` enum with three members:

| Case | Condition | Effect |
| --- | --- | --- |
| `wait` | `waitingForRelease == true` AND `triggerKeyDown == true` | Ignore the event, keep the full list. |
| `clearPending` | `waitingForRelease == true` AND `triggerKeyDown == false` | Clear the flag, do not narrow. |
| `narrow` | `waitingForRelease == false` | Narrow as usual regardless of `triggerKeyDown`. |

Implementation is three lines: if not waiting for release, always narrow; otherwise return `wait` when the trigger key is still down and `clearPending` otherwise. There is no timer; the comment explicitly rejects a grace window as something that would misfire on a quick double tap and still narrow a slow release.

The interaction with the narrow input loop matters: `handleModifiers` is the *only* caller of this gate for modifier events. In the `active` phase it runs inside `narrowWithHeldModifiers`, and the gate answer either short-circuits the whole function (`return` on `wait`) or clears the flag and returns early on `clearPending`, so no narrow rebuild happens. Only `break` out of the switch reaches the rest of the narrow logic, which is exactly the `narrow` case. This ordering is essential — if narrowing happened before the gate check, the second tap would be recorded as a filter token.

Tests cover: trigger hold does not narrow, trigger release does not narrow, press after release narrows (both directions), hotkey trigger leaves later modifiers narrowing, the double tap's second press waits then narrows, and Shift is not a trigger. See [TriggerNarrowGateTests.swift:1-68](file://Tests/KanameCoreTests/TriggerNarrowGateTests.swift#L1-L68).

**Section sources**
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [TriggerNarrowGateTests.swift:1-68](file://Tests/KanameCoreTests/TriggerNarrowGateTests.swift#L1-L68)

### Engine composition — settings, activation, and the narrow loop

The integration lives entirely in `ShortcutEngine`. `handleModifiers` is the entry point.

Step-by-step flow:

1. Compute `pressed` using `state.settings.modifierTriggerEnabled && state.settings.triggerKey.isPressed(keyCode:modifiers:event.keyCode)`. Only the configured trigger key's edges belong to the gesture; every other modifier still narrows the panel when it is already open.
2. If `modifierTriggerEnabled`, `triggerGesture == .doubleTap`, and `ModifierDoubleTap.process(...)` returns `true`, log `Diag.debug(.ui, "trigger: modifier double-tap")` and call `togglePinnedPanel(waitingForTriggerRelease: pressed)`. The `pressed` flag becomes the panel's `triggerNarrowPending` value.
3. The window passed to `process` is `DoubleTapTiming.window(systemDoubleClickInterval: NSEvent.doubleClickInterval)`.
4. Otherwise fall through to the normal narrow path (`narrowWithHeldModifiers`) or arm/dismiss handling.

When the panel is opened by a modifier, `triggerNarrowPending` is set. `narrowWithHeldModifiers` then re-evaluates the same trigger key against each incoming modifier event via `TriggerNarrowGate.decision(waitingForRelease: true, triggerKeyDown: triggerDown)`. On `wait` it returns immediately — the event never reaches the narrow build. On `clearPending` it sets `triggerNarrowPending = false` and resets `heldModifiers = []`. On `narrow` it breaks out and continues to the normal narrow logic, including the Shift-hint flip and the lone-hyper escape sequence.

Configuration reset is important: `apply(settings:)` resets `state.modifierDoubleTap = ModifierDoubleTap()` whenever `modifierTriggerEnabled`, `hotkeyTriggerEnabled`, `triggerGesture`, or `triggerKey` changes, so a changed trigger key cannot carry stale press edges across sessions.

**Section sources**
- [ShortcutEngine.swift:455-520](file://Kaname/Core/Engine/ShortcutEngine.swift#L455-L520)
- [ShortcutEngine.swift:905-1010](file://Kaname/Core/Engine/ShortcutEngine.swift#L905-L1010)

### `PopupGate` — making sure app pop-ups do not swallow the diagnostic taps

`PopupGate` answers whether a cross-process popup is on screen. It solves two problems with one answer: Kaname must not open over a popup the user is working in, and it must not swallow a modifier a popup needs — the Dock "Force Quit" menu only appears while Option is held, so eating Option breaks the menu. Because accessibility hit testing returns the element under the menu (not the menu itself) and `NSMenu.didBeginTrackingNotification` never fires for another process' menu, the window server is consulted: a popup menu is the window parked at `CGWindowLevelForKey(.popUpMenuWindow)`.

- `menuPresent(excludingOwner:)` checks screen-only windows at the popup layer, optionally excluding a PID.
- `present(pid:ignoringOwnMenu:)` combines the popup menu check with the front app's dialog/sheet check, respecting `ignoringOwnMenu` for Kaname's own status menu.
- `dialogPresent(pid:)` reads AX windows with a 0.15 s messaging timeout so a busy or wedged app never stalls the caller, and picks only the frontmost window rather than scanning all of them — scanning every window was wrong against Safari, which kept a Start Page window with `AXDialog` subrole and stopped every trigger.

For the double-tap gesture specifically, this matters because the two diagnostic taps occur before the panel is drawn. If a running app's popup consumed the modifier events, the engine would never see them, and the user would get no diagnostic signal at all. By checking `PopupGate.present(...)` before dispatching, the engine forwards those events through so the gesture can observe them cleanly.

**Section sources**
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-L89)

## Architecture Overview

```mermaid
classDiagram
    class DoubleTapTiming {
        <<enum>>
        +range : ClosedRange~TimeInterval~
        +window(systemDoubleClickInterval) TimeInterval
    }

    class ModifierDoubleTap {
        <<struct>>
        -isPressed : Bool
        -pressIsCandidate : Bool
        -firstTapEndedAt : Date?
        -secondTapDownAt : Date?
        +process(pressed, now, window) Bool
        +cancel() void
    }

    class TriggerNarrowGate {
        <<enum>>
        +decision(waitingForRelease, triggerKeyDown) Decision
    }

    class Decision {
        <<enum>>
        +wait
        +clearPending
        +narrow
    }

    class ShortcutEngine {
        +handleModifiers(event)
        +narrowWithHeldModifiers(modifiers, previous, event)
        +apply(settings)
    }

    class EngineState {
        +modifierDoubleTap : ModifierDoubleTap
        +panel : PanelState
    }

    class PopupGate {
        +menuPresent(excludingOwner) Bool
        +present(pid, ignoringOwnMenu) Bool
    }

    Decision <|-- TriggerNarrowGate : "nested"
    ModifierDoubleTap --> DoubleTapTiming : "uses window()"
    ShortcutEngine --> ModifierDoubleTap : "reads"
    ShortcutEngine --> DoubleTapTiming : "derives window"
    ShortcutEngine --> TriggerNarrowGate : "routes narrow"
    ShortcutEngine --> EngineState : "mutates"
    ShortcutEngine --> PopupGate : "checks popup presence"
    EngineState --> ModifierDoubleTap : "owns"
```

**Diagram sources**
- [DoubleTapTiming.swift:1-20](file://Kaname/Core/Pure/DoubleTapTiming.swift#L1-L20)
- [CommandDoubleTap.swift:1-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L1-L79)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [ShortcutEngine.swift:905-1010](file://Kaname/Core/Engine/ShortcutEngine.swift#L905-L1010)
- [EngineState.swift:120-124](file://Kaname/Core/Engine/EngineState.swift#L120-L124)
- [PopupGate.swift:20-50](file://Kaname/Core/Input/PopupGate.swift#L20-L50)

### Sequence diagram — double-tap activation

```mermaid
sequenceDiagram
    participant Sys as "macOS key event"
    participant Gate as "PopupGate"
    participant Engine as "ShortcutEngine.handleModifiers"
    participant Tap as "ModifierDoubleTap"
    participant Window as "DoubleTapTiming"
    participant Panel as "PanelState"

    Sys->>Gate: flagsChanged with trigger modifier
    Gate->>Gate: menuPresent / present(pid, ignoringOwnMenu)
    alt popup on screen
        Gate-->>Sys: forward unchanged
    else no popup
        Gate-->>Engine: forwarded modifier edge
        Engine->>Engine: compute pressed from triggerKey.isPressed
        Engine->>Window: window(systemDoubleClickInterval)
        Window-->>Engine: clamped window
        Engine->>Tap: process(pressed, event.happenedAt, window)
        alt gesture complete
            Tap-->>Engine: true
            Engine->>Panel: togglePinnedPanel(waitingForTriggerRelease: pressed)
            Engine-->>Sys: consume (do not narrow)
        else single tap
            Tap-->>Engine: false
            Engine->>Engine: narrowWithHeldModifiers / considerArming
        end
    end
```

**Diagram sources**
- [ShortcutEngine.swift:905-980](file://Kaname/Core/Engine/ShortcutEngine.swift#L905-L980)
- [DoubleTapTiming.swift:13-19](file://Kaname/Core/Pure/DoubleTapTiming.swift#L13-L19)
- [CommandDoubleTap.swift:42-74](file://Kaname/Core/Pure/CommandDoubleTap.swift#L42-L74)
- [PopupGate.swift:20-50](file://Kaname/Core/Input/PopupGate.swift#L20-L50)

### Flowchart — trigger-narrow gate ordering

```mermaid
flowchart TD
    Enter(["modifier event received"]) --> Phase{"panel phase?"}
    Phase -->|active| NarrowPath["narrowWithHeldModifiers"]
    Phase -->|idle armed| Arm["considerArming"]
    NarrowPath --> Pending{"triggerNarrowPending?"}
    Pending -->|false| NextLogic["Shift hint, hyper escape, narrow tokens"]
    Pending -->|true| TriggerDown{"trigger key<br/>still down?"}
    TriggerDown -->|yes| Wait["return — keep full list"]
    TriggerDown -->|no| Clear["set pending=false<br/>heldModifiers=[]<br/>return"]
    Clear --> NextLogic
    NextLogic --> Exit(["event handled"])
    Wait --> Exit
    Arm --> Exit
```

**Diagram sources**
- [ShortcutEngine.swift:980-1010](file://Kaname/Core/Engine/ShortcutEngine.swift#L980-L1010)
- [TriggerNarrowGate.swift:20-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L20-L30)

## Detailed Component Analysis

### Timing tolerance model

The tolerance model answers one question: given the system double-click speed, how long is "soon enough" for a second tap? The answer is a `ClosedRange<TimeInterval>` of `0.25...0.6`, derived once per call of `window(...)`.

| Input category | System value | Returned window |
| --- | --- | --- |
| Normal user setting | e.g. 0.4 | 0.4 |
| Very fast machine | e.g. 0.1 | 0.25 (floor clamp) |
| Very slow user setting | e.g. 1.2 | 0.6 (ceiling clamp) |
| Non-finite (`.infinity` / `.nan`) | any | 0.25 |

The clamping is intentionally applied in the pure type rather than in the UI, which keeps the decision side-effect-free and testable. The tests verify all four categories. Note that the stored `doubleTapWindow` property was removed from the persisted settings payload: the migration decodes version-6 files that still carry it, drops the key on the next encode, and bumps the schema version to 13.

**Section sources**
- [DoubleTapTiming.swift:1-20](file://Kaname/Core/Pure/DoubleTapTiming.swift#L1-L20)
- [DoubleTapTimingTests.swift:1-46](file://Tests/KanameCoreTests/DoubleTapTimingTests.swift#L1-L46)

### State machine internals

The state machine models a single gesture, not a continuous stream. Three pieces of state are enough:

- Edge tracking: `isPressed` remembers the last reported state so `process` can detect down/up transitions.
- Candidate tracking: `pressIsCandidate` marks a press that might be the start of a gesture; it is cleared by `cancel()` when a typed key interrupts the stream, and also cleared when a first tap completes without a second.
- Timing anchors: `firstTapEndedAt` (when the first tap released) and `secondTapDownAt` (when the second tap pressed down).

Important behavioural properties, each backed by a test:

1. **Only the gap is timed.** A slow finger on the second tap still completes the gesture. Test: second tap held to 0.6 past `t0` while the window is 0.3.
2. **The first press's duration is irrelevant.** A slow first press still counts as the first tap. Test: release after 0.5 s with a 0.3 s window.
3. **A key typed between the two taps cancels everything.** After `cancel()`, the chord's release is not recorded as a first tap. Test: press → cancel → release returns false.
4. **A press after the window restarts as a new first tap**, not the second half of the old candidate.
5. **A stale candidate never fires on a later unrelated release.**
6. **Releasing a key that was never pressed is silently ignored** — no crash, no accidental activation.

### Configuration surface

Configuration arrives through `AppSettingsSnapshot`. Relevant fields documented by the callers:

| Setting | Role |
| --- | --- |
| `modifierTriggerEnabled` | Required for any modifier-based trigger behaviour. |
| `triggerGesture` | When `.doubleTap`, the `ModifierDoubleTap` state machine is active. |
| `triggerKey` | The physical key whose edges the gate honours; left/right identity is decided here. |
| `hotkeyTriggerEnabled` | Changing it resets `ModifierDoubleTap`, since hotkeys and modifier gestures are exclusive surfaces. |

The engine guards the gesture behind both `modifierTriggerEnabled` and `triggerGesture == .doubleTap` together, so enabling modifier triggers alone does nothing and enabling double-tap alone does nothing.

Reset rules: `apply(settings:)` resets `state.modifierDoubleTap = ModifierDoubleTap()` when any of `modifierTriggerEnabled`, `hotkeyTriggerEnabled`, `triggerGesture`, or `triggerKey` differs from the previous snapshot. This guarantees that changing the trigger key discards stale press edges carried over from the old key.

**Section sources**
- [ShortcutEngine.swift:455-520](file://Kaname/Core/Engine/ShortcutEngine.swift#L455-L520)
- [ShortcutEngine.swift:905-980](file://Kaname/Core/Engine/ShortcutEngine.swift#L905-L980)

### How the two taps compose into the panel's modifier queue

The double-tap does **not** enqueue individual characters. Instead, the completed gesture bypasses the filter input entirely:

- `process(...)` returns `true` on the second release, and the engine calls `togglePinnedPanel(waitingForTriggerRelease: pressed)`.
- `pressed` is forwarded as `waitingForTriggerRelease`. If the second press is still held when the panel opens, `triggerNarrowPending` becomes `true`.
- While `triggerNarrowPending` is `true`, `TriggerNarrowGate.decision` returns `wait` for the trigger key and `clearPending` for its release, so no narrow rebuild occurs until the release happens.
- Once released, the flag is dropped and `heldModifiers` is reset to empty, so subsequent modifier events are ordinary narrow inputs.

This is why the gesture feels like "pin the panel" rather than "type the trigger key twice": the two modifier edges were observed for their timing, not converted into text.

**Section sources**
- [ShortcutEngine.swift:930-980](file://Kaname/Core/Engine/ShortcutEngine.swift#L930-L980)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)

### Why the gate order matters relative to the narrow input loop

The narrow input loop in `narrowWithHeldModifiers` has a strict order:

1. `triggerNarrowPending` check with `TriggerNarrowGate.decision` runs **before** anything else.
2. `wait` returns immediately — no narrow.
3. `clearPending` clears the flag and `heldModifiers` then returns — no narrow.
4. Only `break` out of the switch reaches the rest of the logic, which handles Shift hint flipping, the lone-hyper escape sequence, and the narrow-token building.

If step 1 ran after step 4, the second tap would already have been turned into a filter token by the narrow logic. The gate being first is what makes the second tap activate instead of filtering.

**Section sources**
- [ShortcutEngine.swift:980-1010](file://Kaname/Core/Engine/ShortcutEngine.swift#L980-L1010)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)

## Dependency Analysis

```mermaid
graph TB
    subgraph "Pure domain types"
        DTT["DoubleTapTiming"]
        MD["ModifierDoubleTap"]
        TNG["TriggerNarrowGate"]
    end

    subgraph "Engine"
        SE["ShortcutEngine"]
        ES["EngineState"]
    end

    subgraph "Input"
        PG["PopupGate"]
    end

    subgraph "Tests"
        DTTC["DoubleTapTimingTests"]
        MDTT["ModifierDoubleTapTests"]
        TTGTC["TriggerNarrowGateTests"]
    end

    DTTC --> DTT
    MDTT --> MD
    TTGTC --> TNG

    SE --> MD
    SE --> DTT
    SE --> TNG
    SE --> PG
    ES --> MD
    MD --> DTT
```

**Diagram sources**
- [DoubleTapTiming.swift:1-20](file://Kaname/Core/Pure/DoubleTapTiming.swift#L1-L20)
- [CommandDoubleTap.swift:1-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L1-L79)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [ShortcutEngine.swift:905-1010](file://Kaname/Core/Engine/ShortcutEngine.swift#L905-L1010)
- [EngineState.swift:120-124](file://Kaname/Core/Engine/EngineState.swift#L120-L124)
- [PopupGate.swift:20-50](file://Kaname/Core/Input/PopupGate.swift#L20-L50)

Coupling summary:

- `ModifierDoubleTap` depends only on `DoubleTapTiming` conceptually (the caller supplies the window); it has no dependency on `Foundation` beyond `Date`/`TimeInterval`.
- `ShortcutEngine` is the sole integrator: it reads settings, derives the window, mutates `EngineState`, and invokes the panel.
- `TriggerNarrowGate` has zero dependencies and no state, making it cheap to call on every modifier event.
- `PopupGate` is a hard `ApplicationServices` / `CoreGraphics` / AppKit dependency and is deliberately called outside the pure core.

No circular dependencies exist among the pure types; the cycle direction is strictly `engine → pure → engine state`.

**Section sources**
- [ShortcutEngine.swift:905-1010](file://Kaname/Core/Engine/ShortcutEngine.swift#L905-L1010)
- [EngineState.swift:120-124](file://Kaname/Core/Engine/EngineState.swift#L120-L124)

## Performance Considerations

- `DoubleTapTiming.window(...)` is called once per modifier event. It performs two comparisons and two bounds operations on a cached `ClosedRange`, so it is effectively constant cost.
- `ModifierDoubleTap.process(...)` does at most a handful of optional checks and assignments — no allocations, no logging. The `defer` block updates `isPressed` unconditionally at exit.
- `TriggerNarrowGate.decision(...)` is a single `guard` followed by an ternary. It is designed to be called on every modifier event while the panel is active and costs virtually nothing.
- `PopupGate.menuPresent(...)` walks the on-screen window list and compares layer numbers; it is called before the gesture path so it only pays that cost once per event, before any expensive panel work.

The dominant cost path is therefore the popup check, which is gated behind the gesture enablement. The tests exercise the pure branches extensively, so performance regressions show up as behavioural regressions first.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide

Common failure modes and where to look:

| Symptom | Likely cause | Where to inspect |
| --- | --- | --- |
| Second tap registered as two separate keystrokes | The gap exceeded the window, so the second press started a fresh first tap | `ModifierDoubleTap` resetting `firstTapEndedAt`/`secondTapDownAt` |
| Gesture never activates despite two quick taps | System double-click interval non-finite, or `triggerGesture` not `.doubleTap` | `DoubleTapTiming.window` fallback, `handleModifiers` guard |
| Triggered key appears as a filter token | The narrow path ran before the gate check | `narrowWithHeldModifiers` gate ordering |
| Panel closes immediately on the second tap | `triggerNarrowPending` not set, so the second press narrows instead of activating | `togglePinnedPanel(waitingForTriggerRelease:)` argument |
| Diagnostic taps swallowed by an app popup | `PopupGate.present` did not intercept, or the popup was excluded | `PopupGate.menuPresent` / `dialogPresent` |
| Tap health freeze repeats | `TapDiagnostics` shows stale enablement versus trusted | `TapDiagnostics.detail` / `line` |

Diagnostic output: `Diag.debug(.ui, "trigger: modifier double-tap")` logs on activation, and `TapDiagnostics.line` produces a single pinned line containing attempt counter, trusted/enabled flags, milliseconds stood, and recovery action. Any repeat of the same attempt number without climbing indicates the backoff was never reached — the specific regression pattern documented in the `TapDiagnostics` doc comment.

**Section sources**
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)
- [PopupGate.swift:20-50](file://Kaname/Core/Input/PopupGate.swift#L20-L50)
- [ShortcutEngine.swift:930-980](file://Kaname/Core/Engine/ShortcutEngine.swift#L930-L980)

## Conclusion

The double-tap trigger surface is a compact composition of three pure components and one integration point:

- `DoubleTapTiming` fixes the tolerance model in code, deriving it from macOS's own double-click speed and clamping it so user settings cannot change the gesture's meaning.
- `ModifierDoubleTap` owns the edge-level state: the first tap's release time, the second tap's down time, and the candidate flag that distinguishes a gesture from a chord. Its `process` method answers the activation question in constant time with no allocations.
- `TriggerNarrowGate` prevents the second tap from ever becoming a filter token, using a gate-order-first approach inside `narrowWithHeldModifiers` so the narrow path never runs before the decision.
- `ShortcutEngine` wires configuration (`triggerGesture == .doubleTap`, `triggerKey`), derives the window from `NSEvent.doubleClickInterval`, opens the panel with `waitingForTriggerRelease` set to the current press state, and resets the state machine whenever trigger-related settings change.
- `PopupGate` ensures app pop-ups do not swallow the modifier edges required for the gesture to fire.

Together they deliver a gesture that is "two clean taps with nothing in between" — timed by the gap, not by how long fingers rest on keys — and that composes into the panel's modifier queue rather than into the filter text.

[No sources needed since this section summarizes without analyzing specific files]