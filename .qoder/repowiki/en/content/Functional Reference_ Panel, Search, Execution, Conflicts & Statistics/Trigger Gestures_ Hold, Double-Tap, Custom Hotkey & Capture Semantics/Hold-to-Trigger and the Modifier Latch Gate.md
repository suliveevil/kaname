# Hold-to-Trigger and the Modifier Latch Gate

<cite>
**Referenced Files in This Document**
- [KeyboardMonitor.swift](file://Kaname/Core/Input/KeyboardMonitor.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift)
- [LatchedTicks.swift](file://Kaname/Core/Pure/LatchedTicks.swift)
- [TriggerNarrowGate.swift](file://Kaname/Core/Pure/TriggerNarrowGate.swift)
- [ModifierFlags.swift](file://Kaname/Core/Input/ModifierFlags.swift)
- [ModifierTapTracker.swift](file://Kaname/Core/Pure/ModifierTapTracker.swift)
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [PanelState.swift](file://Kaname/Core/Pure/PanelState.swift)
- [PanelKeyIntake.swift](file://Kaname/Core/Pure/PanelKeyIntake.swift)
- [InputWatchdog.swift](file://Kaname/Core/Pure/InputWatchdog.swift)
- [KeySwallowRules.swift](file://Kaname/Core/Pure/KeySwallowRules.swift)
- [Diag.swift](file://Kaname/Core/Services/Diag.swift)
- [LatchedTicksTests.swift](file://Tests/KanameCoreTests/LatchedTicksTests.swift)
- [TriggerNarrowGateTests.swift](file://Tests/KanameCoreTests/TriggerNarrowGateTests.swift)
</cite>

## Table of Contents
1. [Introduction](#introduction)
2. [Project Structure for the Trigger Path](#project-structure-for-the-trigger-path)
3. [The Hold Surface as a Four-Stage Pipeline](#the-hold-surface-as-a-four-stage-pipeline)
4. [Public Models: TriggerMode, TriggerGesture, TriggerKey, and ModifierSet](#public-models-triggermode-triggergesture-triggerkey-and-modifierset)
5. [KeyboardMonitor: Observation on a Dedicated Event-Tap Thread](#keyboardmonitor-observation-on-a-dedicated-event-tap-thread)
6. [The 0.5 s Hold Window and the Armed Phase](#the-05-s-hold-window-and-the-armed-phase)
7. [Distinguishing the Held Modifier with ModifierSet](#distinguishing-the-held-modifier-with-modifierset)
8. [TriggerNarrowGate: The Gutter Between Trigger and Filter Token](#triggernarrowgate-the-gutter-between-trigger-and-filter-token)
9. [LatchedTicks: Keeping a Released Modifier Alive](#latchedticks-keeping-a-released-modifier-alive)
10. [From Press to Panel State via CatalogCoordinator.publishInputState](#from-press-to-panel-state-via-catalogcoordinatorpublishinputstate)
11. [Performance Notes](#performance-notes)
12. [Troubleshooting: Edge Cases and InputWatchdog](#troubleshooting-edge-cases-and-inputwatchdog)
13. [Conclusion](#conclusion)

## Introduction

The hold-to-trigger surface is Kaname's primary entry point for users who open the panel by holding a single modifier instead of pressing a hotkey combination. It answers three layered questions:

| Question | Where it is decided | Model |
|---|---|---|
| Did the user start the gesture? | `ShortcutEngine.considerArming(_:)` reading `settings.triggerGesture`, `triggerKey`, and `modifierTriggerEnabled` | `TriggerGesture`, `TriggerKey` |
| Is the press only a trigger, or does it begin filtering the list? | `TriggerNarrowGate.deciction(...)` while `triggerNarrowPending` is set | `TriggerNarrowGate.Decision` |
| Does the menu item survive after the key is released? | `LatchedTicks.toggling(_:)` / `popping(latched:order:)` combined with `PanelState.latchedModifiers` | `LatchedTicks` |

A fourth concern keeps the whole pipeline stable under thread wedges: `KeyboardMonitor` owns the tap callback on its own run loop, backs it with `InputMailbox`, drains on the main thread in batches, and uses `InputWatchdog` to detach a dead tap instead of letting the OS re-enable it while nothing runs.

The documentation below follows one physical key press all the way to an immutable `PanelState`. No private internals are reproduced; every claim maps to a file, type, method, or test.

## Project Structure for the Trigger Path

```mermaid
flowchart LR
    Tap["CGEvent tap<br/>KeyboardMonitor"] --> Mailbox["Bounded mailbox<br/>on tap thread"]
    Mailbox --> Drainer["Main-thread drain"]
    Drainer --> Engine["ShortcutEngine.handle(event:)"]
    Engine --> Arm["considerArming / armed phase"]
    Engine --> Mod["handleModifiers"]
    Arm --> Open["togglePinnedPanel / rebuild"]
    Mod --> Narrow["narrowWithHeldModifiers"]
    Narrow --> Gate["TriggerNarrowGate"]
    Narrow --> Tick["LatchedTicks"]
    Mod --> Publish["publishInputState()"]
    Publish --> State["PanelState snapshot"]
    State --> UI["SwiftUI panel build"]
```

**Diagram sources**
- [KeyboardMonitor.swift:250-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L250-L755)
- [ShortcutEngine.swift:860-1059](file://Kaname/Core/Engine/ShortcutEngine.swift#L860-L1059)
- [ShortcutEngine.swift:1380-1449](file://Kaname/Core/Engine/ShortcutEngine.swift#L1380-L1449)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)
- [PanelState.swift:1-200](file://Kaname/Core/Pure/PanelState.swift#L1-L200)

**Section sources**
- [KeyboardMonitor.swift:250-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L250-L755)
- [ShortcutEngine.swift:860-1059](file://Kaname/Core/Engine/ShortcutEngine.swift#L860-L1059)
- [ShortCutEngine.swift:1380-1449](file://Kaname/Core/Engine/ShortcutEngine.swift#L1380-L1449)

## The Hold Surface as a Four-Stage Pipeline

The pipeline has four clearly separated stages rather than one large event handler.

1. **Observation.** `CGEvent.tapCreate(_:callback:)` is installed once and drained from `tapThreadMain()` on a dedicated thread. `flagsChanged` is turned into a `KeyEvent` before anything else touches the system.
2. **Holding gate.** While `phase` is `.idle` or `.armed`, `ShortcutEngine.considerArming(_:)` arms or cancels based on whether the configured `TriggerKey` is down. The delay itself lives in `armShow()`, not at this switch.
3. **Open gate.** Once armed long enough, `togglePinnedPanel(waitingForTriggerRelease:)` opens the panel and records `triggerNarrowPending = true`. Until that modifier goes up, `flagsChanged` must not become a filter token.
4. **Token lane.** After release, modifier events reach `narrowWithHeldModifiers(...)`, where they either narrow the list, flip the hint layer, update `heldModifiers`, attempt a tap-latch through `ModifierTapTracker`, and finally publish the new snapshot.

This split means the 0.5 s wait cannot accidentally append characters, because character handling lives behind `routeKeyDown(event:)`, which receives events only after the filter and chord routers have already claimed their keys.

**Section sources**
- [KeyboardMonitor.swift:560-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L560-L755)
- [ShortcutEngine.swift:860-1059](file://Kaname/Core/Engine/ShortcutEngine.swift#L860-L1059)
- [ShortcutEngine.swift:1380-1449](file://Kaname/Core/Engine/ShortcutEngine.swift#L1380-L1449)

## Public Models: TriggerMode, TriggerGesture, TriggerKey, and ModifierSet

These are the settings and value types a consumer configures the path with. They are defined in pure or shared Core files so both the engine and the settings surface can import them without creating cycles.

| Type | File | Purpose | Init / construction notes | Equality & hashing semantics |
|---|---|---|---|---|
| `TriggerMode` | [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift) | Legacy pre-v5 configuration field. Decoded only; migrated into `triggerGesture`, `holdDelay`, and `hotkeyTriggerEnabled` at load time. Never written back. | Raw `String` case enum plus `Codable`. | Generated `Hashable`; never part of live decisions. |
| `TriggerGesture` | [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift) | Chooses between `.hold` and `.doubleTap`. | String-backed case enum; read from `AppSettingsSnapshot.triggerGesture`. | Case identity. |
| `TriggerKey` | [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift) | One physical trigger modifier plus a side-specific key code set. | String-backed case enum; `keyCodes` returns the `UInt16` codes for left/right variants. | Case identity + derived `Hashable`. |
| `ModifierSet` | [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift) | Set of active modifiers used across the entire app. | `rawValue`, `init(arrayLiteral:)`, and `ExpressibleByArrayLiteral`. Can be composed by union, subtraction, superset test, and canonical order traversal. | `OptionSet`, `Hashable`, `Codable`, `Sendable`, array literal. Order comes from `canonicalOrder` / `displayOrder` only at iteration sites, never stored. |

`TriggerKey` adds two decision helpers required by the trigger path:

- `isPressed(keyCode:modifiers:)` — true if the physical code belongs to the key, or if no specific key is recorded and the modifier set is non-empty but not exclusively Shift.
- `swallowedKeyCodes` — the modifier's key codes consumed by the event tap while the gesture is live.

**Section sources**
- [AppSettingsModel.swift:1-200](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L200)
- [KeyChord.swift:1-80](file://Kaname/Core/Pure/KeyChord.swift#L1-L80)

## KeyboardMonitor: Observation on a Dedicated Event-Tap Thread

### Why a dedicated thread matters

The class comment explains the failure it prevents directly: when the tap callback ran on the main run loop, any main-thread wedge could leave a `CFMachPort` enabled while its callback never ran, so every key and click in the session waited out the macOS timeout. Three measured episodes ended in a power-button reset. Moving the callback off the main thread means the swallow decision no longer needs a synchronous call into the engine; it reads a published `ComposedSwallowState` snapshot instead.

### Ownership map

| Field | Access rule | Reason |
|---|---|---|
| `onEvent` | Assigned once on main; called from drain | Bridge to `@MainActor ShortcutEngine`. |
| `withLock { ... }` | Tap thread, watchdog queue, main thread | Shared mutable state. |
| `mailbox` | Written on tap thread; drained on main | Bounded and batched. |
| `pingAcknowledged` | Written on tap thread; read on watchdog queue | Watchdog liveness signal. |
| `decodesKeyEvents` | Toggled on main; read under lock on tap thread | Unicode decode is expensive and unnecessary most of the time. |
| `modifierSwallowKeyCodes` | Updated from `applyTriggerSwallowing()` on main | Tells the tap when to eat the trigger modifier press/release. |
| `composedSwallowState` | Published via `updateComposedSwallowState(_:)` from main | Pure decision without a main-actor hop. |
| `health`, `lastEnableAt`, `recoveryGate`, `pendingReEnable` | Under lock; recovery scheduled on tap run loop | Keeps recovery independent of the main thread. |

### Event path for `flagsChanged`

```mermaid
sequenceDiagram
    participant User as "User"
    participant Tap as "KeyboardMonitor callback"
    participant KeyMap as "describe(_:kind:)"
    participant Monitor as "emit(...)"
    participant Main as "drainMailbox()"
    participant Engine as "handle(event:)"

    User->>Tap: Physical modifier flag change
    Tap->>KeyMap: Build flagsChanged KeyEvent with keyCode
    KeyMap-->>Tap: KeyEvent{kind: .flagsChanged}
    Tap->>Monitor: Post into bounded mailbox
    Monitor->>Main: Single async drain request
    Main-->>Engine: handler(event)
    Engine->>Engine: handleModifiers(event)
    Engine-->>Tap: Nothing is eaten; return Unmanaged.passUnretained(event)
```

**Diagram sources**
- [KeyboardMonitor.swift:560-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L560-L755)
- [ShortcutEngine.swift:860-1059](file://Kaname/Core/Engine/ShortcutEngine.swift#L860-L1059)

The tap decides swallowing *before* emitting. For a `flagsChanged` event:

1. Build a `KeyEvent` with the real `keyCode`. A placeholder zero would break `TriggerKey.isPressed(keyCode:modifiers:)`, which distinguishes left ⌘ (code 55) from right ⌘ (code 54).
2. Read `modifierSwallowKeyCodes.contains(keyCode)` under `withLock`.
3. Consume only while the gesture is armed **and** no popup menu is present. Dock's "Force Quit" tooltip appears while Option is held over the item; swallowing the modifier there would break the platform UX.
4. Return `nil` to stop propagation, otherwise pass it through.

### Coalescing repeated presses

Two mechanisms prevent a fast series of modifier presses from becoming one slow backlog:

- **Per-event batching.** `emit(_:)` posts into `InputMailbox`. Only if a drain is *not already scheduled* does it set `drainScheduled` and schedule one main-thread hop. A burst therefore costs one screen transition rather than one per keystroke.
- **Back pressure.** If the mailbox overflows, `drainMailbox()` logs the drop count and continues delivering the queued events. An overflow log line is produced even when dropped, so developers get a concrete number in the diagnostic log rather than silent loss.

This design intentionally accepts being one event stale on the main thread rather than blocking the tap thread. A single wrong swallow answer affects one keystroke, whereas a synchronous main-actor hop freezes the whole keyboard during a wedge.

**Section sources**
- [KeyboardMonitor.swift:250-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L250-L755)
- [KeyboardMonitor.swift:560-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L560-L755)
- [Diag.swift:1-200](file://Kaname/Core/Services/Diag.swift#L1-L200)

## The 0.5 s Hold Window and the Armed Phase

`holdDelay` defaults to `0.5` seconds in `AppSettingsSnapshot`. The public configuration shape is:

| Setting | Default | Effect on the hold path |
|---|---:|---|
| `modifierTriggerEnabled` | `true` | Enables or disables the modifier gesture entirely. |
| `triggerGesture` | `.hold` | Selects `.hold` or `.doubleTap`. |
| `triggerKey` | `.rightCommand` | Selects one physical key; `.anyModifier` covers Control, Option, and Command on both sides except Shift. |
| `holdDelay` | `0.5` | Time spent in `.armed` before the panel becomes visible. |

`ShortcutEngine.considerArming(pressed:)` short-circuits immediately unless the gesture is enabled and equals `.hold`. When the trigger key is pressed, it calls `armShow()`. When the key goes up, it cancels the arm.

The important contract for callers: if cancellation happens while still `.armed`, the engine resets `phase` to `.idle` and clears `prefix`. That means a rapid release inside the hold window does **not** open the panel, nor does it leak into the filter queue—the prefix was cleared synchronously by the cancel branch, and no later key-down enters composition until another trigger opens the panel.

The actual open call records `waitingForTriggerRelease` using the press edge itself. A double-tap trigger may open while the second press is still down; the boolean handles both a single held trigger and the second press of a double tap.

**Section sources**
- [AppSettingsModel.swift:150-200](file://Kaname/Core/Pure/AppSettingsModel.swift#L150-L200)
- [ShortcutEngine.swift:1020-1059](file://Kaname/Core/Engine/ShortcutEngine.swift#L1020-L1059)

## Distinguishing the Held Modifier with ModifierSet

`ModifierSet` is declared in `KeyChord.swift` as a Swift `OptionSet` with four explicit bits plus a fifth for the Globe/Fn key. The four filter chips correspond exactly to the modifiers a user holds to narrow a catalogue.

| Property / Method | Role in the trigger path |
|---|---|
| `control`, `option`, `shift`, `command`, `function` | Bit members. |
| `canonicalOrder` | Iterates `.control`, `.option`, `.shift`, `.command`. Used when enqueuing new modifier tokens so the chip order is stable. |
| `displayOrder` | Ordered render order including `function`. |
| `subtracting(_:)` | Removes modifiers physically held for narrowing so navigation or paging keys can match against what remains. |
| `isSuperset(of:)` | Used by swallow rules for tolerant matching. |
| `contains(_:)` | Central discriminator: does the modifier set still include the trigger key? |

The tap bridges raw flags into this value through `ModifierSet.from(cgEventFlags:)` in `ModifierFlags.swift`. Its mirror, `ModifierSet.cgEventFlags(for:)`, is what `ShortcutInjector` posts back through the HID tap when replaying a composed chord. Because these two functions are paired in one extension, they cannot drift independently.

`TriggerKey.isPressed(keyCode:modifiers:)` answers the first narrow question:

- For a specific key, both the physical `keyCode` and the expected modifier must be present.
- For `.anyModifier`, any non-empty modifier set qualifies except a lone `[.shift]`.
- A lone Shift is excluded because capital-letter typing arrives with it, and treating it as a gesture would confuse ordinary text input.

`narrowWithHeldModifiers(...)` then computes `added = modifiers.subtracting(previous)`. Only modifiers that *changed on this edge* become filter tokens. The press enqueues once regardless of how long it is held, and a release does not enqueue anything.

After enqueuing, `state.panel.heldModifiers` is assigned from `state.panel.filter.modifiers`. `heldModifiers` stays in step with the visible filter chips, while `filter.modifiers` is the authoritative source.

**Section sources**
- [KeyChord.swift:1-80](file://Kaname/Core/Pure/KeyChord.swift#L1-L80)
- [ModifierFlags.swift:1-41](file://Kaname/Core/Input/ModifierFlags.swift#L1-L41)
- [AppSettingsModel.swift:1-200](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L200)
- [ShortcutEngine.swift:860-1059](file://Kaname/Core/Engine/ShortcutEngine.swift#L860-L1059)

## TriggerNarrowGate: The Gutter Between Trigger and Filter Token

`TriggerNarrowGate` is deliberately small and stateless beyond its inputs. It answers exactly one question: *does this modifier event narrow the panel?*

```mermaid
flowchart TD
    Start(["decision(waitingForRelease, triggerKeyDown)"]) --> Waiting{"waitingForRelease?"}
    Waiting -->|No| Narrow["Return .narrow"]
    Waiting -->|Yes| Down{"triggerKeyDown?"}
    Down -->|Yes| Wait["Return .wait"]
    Down -->|No| Clear["Return .clearPending"]
```

**Diagram sources**
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)

| Returned action | What happens in `narrowWithHeldModifiers(...)` | Why |
|---|---|---|
| `.wait` | Returns immediately. No token, no rebuild. | The trigger key is still down; treating it as a filter prefix narrows the list before the user sees it. |
| `.clearPending` | Sets `triggerNarrowPending = false` and resets `heldModifiers` to `[]`. | The release edge finishes the gutter. Holding the trigger again should look like a fresh gesture, not a partial token. |
| `.narrow` | Falls through to normal modifier narrowing logic. | The trigger is no longer pending; the event is an ordinary modifier such as Shift or the second modifier in a chord. |

The implementation matches the documented rule exactly:

```swift
guard waitingForRelease else { return .narrow }
return triggerKeyDown ? .wait : .clearPending
```

It is state-driven, not time-based. A fixed grace window would misfire on a quick double tap and would still narrow a slow release. The only transient flag is `PanelState.triggerNarrowPending`.

### How the gutter is enforced end to end

1. `togglePinnedPanel(waitingForTriggerRelease: pressed)` sets `triggerNarrowPending = true`.
2. Every subsequent `flagsChanged` reaches `narrowWithHeldModifiers(...)` early, guarded by `if state.panel.triggerNarrowPending`.
3. The guard calls `TriggerNarrowGate.decision(waitingForRelease: true, triggerKeyDown: isPressed(...))`.
4. `.clearPending` resets both the flag and `heldModifiers`, so the next press becomes a completely fresh narrow.
5. Any other modifier arriving while pending takes the `.wait` branch and is ignored for narrowing.
6. Non-`flagsChanged` input passes through the normal route. A physical letter typed while the trigger is held therefore never becomes a token, because `handleKeyDown(...)` consults `PanelFilterPlan.decision(for:filter:phase:shiftHintActive:triggerPending:triggerKey:)`, which sees the pending flag and refuses to append letters until release.

The test suite confirms this exact shape:

- `.wait` while the trigger is down.
- `.clearPending` on its release.
- `.narrow` for every following press, including another trigger press after release.
- Hotkey-trigger sessions skip gating entirely.
- Double-tap mode waits for the second press and narrows on the next separate press.
- Shift is never treated as a blocker.

**Section sources**
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [ShortcutEngine.swift:860-1059](file://Kaname/Core/Engine/ShortcutEngine.swift#L860-L1059)
- [TriggerNarrowGateTests.swift:1-68](file://Tests/KanameCoreTests/TriggerNarrowGateTests.swift#L1-L68)

## LatchedTicks: Keeping a Released Modifier Alive

### The problem

`ModifierSet` is an unordered bit set. Drawing and set operations want that property, but undo needs order: if a user ticks ⌘, then ⌥, Backspace must drop ⌥, not whichever happened to sort last in canonical order.

`LatchedTicks` solves this by keeping two representations in one struct:

| Field | Representation | Access pattern |
|---|---|---|
| `latched: ModifierSet` | Ordered, deduplicated set | Draw chips and compose with other sets. |
| `order: [ModifierSet]` | Insertion order | Find the last tick, remove it, keep older indices valid. |

### API and return semantics

#### `toggling(_:latched:order:) -> (latched: ModifierSet, order: [ModifierSet])`

Takes a list of candidate modifier sets from one incoming event—`ModifierSet.canonicalOrder` filtered by `added`—and flips each independently. For every modifier found in `order`:

- Remove it from both `order` and `latched`.
- Otherwise, append it to `order` and insert it into `latched`.

Returns a new pair without mutating its inputs. This makes callers safe to reuse the received values for logging or downstream comparisons.

#### `popping(latched:order:) -> (latched: ModifierSet, order: [ModifierSet])?`

Removes the last element from `order`, then removes the same value from `latched`. Returns `nil` when `order` is empty. The `nil` is the escape hatch that lets Backspace fall through to its secondary meaning—going up one chord level—only when no tick was actually undone.

### Relationship to `ModifierTapTracker`

The latch has two distinct owners:

- **Hold behavior.** `state.panel.heldModifiers` follows the physical keys on the wire. Releasing ⌘ removes it immediately; the list widens back to full size.
- **Tap behavior.** `ModifierTapTracker.flagsChanged(...)` compares the current modifiers with the previous ones, tracks `startedAt`, aggregates multiple modifier-flag events that arrive separately, and records whether any ordinary key was pressed while it was down. It returns a non-empty set only when:
  1. The key went down and came up within the window.
  2. No other key became part of the press.
  3. The press did not begin while another modifier was already down—that earlier modifier is the genuine trigger, not a tap candidate.
  4. The resulting set is non-empty.

The tracker is fed from `narrowWithHeldModifiers(...)` *after* the press-side token is enqueued, explicitly so the release cannot tick the same modifier twice. The function also forces Shift to empty before feeding it, so Shift never becomes a tick candidate.

`panel.popLatched()` drives `LatchedTicks.popping(latched:order:)`; if it succeeds, `refreshAfterLatchedChange()` updates the snapshot, and the view rebuilds with one fewer sticky chip.

```mermaid
classDiagram
    class LatchedTicks {
        +static toggling(modifiers, latched, order) tuple
        +static popping(latched, order) tuple?
    }
    class ModifierSet {
        +rawValue
        +canonicalOrder
        +subtracting(other)
        +contains(modifier)
        +isSuperset(of)
    }
    class ModifierTapTracker {
        -startedAt
        -pressed
        -consumedByKey
        +reset()
        +noteKeyPress()
        +flagsChanged(modifiers, previous, now, window) ModifierSet?
    }
    class PanelState {
        +latchedModifiers
        +latchedOrder
        +triggerNarrowPending
        +heldModifiers
        +beginNewSession()
    }
    LatchedTicks --> ModifierSet : "uses"
    ModifierTapTracker --> ModifierSet : "aggregates candidates"
    PanelState --> LatchedTicks : "holds result pairs"
    PanelState --> ModifierSet : "stores both views"
```

**Diagram sources**
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)
- [PanelState.swift:1-200](file://Kaname/Core/Pure/PanelState.swift#L1-L200)
- [KeyChord.swift:1-80](file://Kaname/Core/Pure/KeyChord.swift#L1-L80)

### Tests verify the exact contract

| Scenario | Assertion |
|---|---|
| Tickle ⌘, then ⌥, then pop | Remaining order and set are `⌘`; the last tick disappears. |
| Toggle the same modifier twice | Result is empty, and `popping` returns `nil`. |
| Pop an empty state | `nil`. |

`panel.beginNewSession()` zeroes `latchedModifiers`, `latchedOrder`, and `triggerNarrowPending`, so a panel opened on another Space or after dismissal starts with a clean title bar.

**Section sources**
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)
- [LatchedTicksTests.swift:1-29](file://Tests/KanameCoreTests/LatchedTicksTests.swift#L1-L29)
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)
- [PanelState.swift:1-200](file://Kaname/Core/Pure/PanelState.swift#L1-L200)

## From Press to Panel State via CatalogCoordinator.publishInputState

`CatalogCoordinator` owns scans; `ShortcutEngine` owns the event loop. Both converge on `publishInputState()` because both mutate fields that the tap needs to decide whether to swallow or forward.

`CatalogCoordinator.reload(force:preserveOnEmpty:)` schedules a background scan, verifies the generation still matches, applies catalog rows, recomputes conflicts, calls `publishInputState()`, then conditionally rebuilds the panel and refreshes the search corpus. It also resets `searchCorpus`, `orderedHitsCache`, `panelFilterCorpus`, and `panelFilterCorpusKey` whenever the catalog changes; these are keyed so the panel and palette compute identically.

`ShortcutEngine.publishInputState()` builds a fresh `ComposedSwallowState`:

| Snapshot field | Value taken from | Consumed by |
|---|---|---|
| `isTestingShortcut` | `state.isTestingShortcut` | Skip swallow while recording tests. |
| `panelIsActive` | Visible and `.active` | Avoid swallowing panel navigation while inactive. |
| `hasLatchedModifiers` | `!state.panel.latchedModifiers.isEmpty` | Tap-level logic needing the sticky channel. |
| `prefix` | `state.prefix` | Chord-level composition. |
| `pending` | `state.pending` | Chord sequencing. |
| `heldModifiers` | `state.panel.heldModifiers` | Navigation and swap-out decisions. |
| `filter` | `state.panel.filter` | Composition and swallows. |
| `runRowKey`, `copyRowKey` | Settings row keys | Row actions before composition. |
| `pagingPairs` | `state.settings.pagingPairs` | Paging channels. |
| `catalogItems` | `state.chordItems` | Composed-stroke completion. |
| `shiftHintsActive`, `hintRowCount` | Panel snapshot | Hint-layer routing. |

`KeyboardMonitor.updateComposedSwallowState(_:)` stores it under `withLock`. Later, `shouldSwallowComposed(_:)` reads it under the same lock. Nothing on the tap thread calls the engine directly.

```mermaid
sequenceDiagram
    participant Tap as "KeyboardMonitor"
    participant Engine as "ShortcutEngine"
    participant Coordinator as "CatalogCoordinator"
    participant Store as "KeyboardMonitor"
    participant View as "SwiftUI"

    Engine->>Engine: Mutate state.panel, state.prefix, etc.
    Engine->>Engine: publishInputState()
    Engine->>Store: monitor.updateComposedSwallowState(snapshot)
    Note over Store: Stored under NSLock on main thread

    Coordinator->>Engine: publishInputState()
    Coordinator->>Engine: rebuildPanel(), refreshSearch()
    Engine->>View: SwiftUI observes PanelState

    Tap->>Store: updateComposedSwallowState(snapshot)
    Tap->>Tap: shouldSwallowComposed(event)
    Tap-->>Tap: Decide without main-thread hop
```

**Diagram sources**
- [CatalogCoordinator.swift:1-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L308)
- [ShortcutEngine.swift:1380-1449](file://Kaname/Core/Engine/ShortcutEngine.swift#L1380-L1449)
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L200)
- [KeyboardMonitor.swift:560-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L560-L755)

Every mutation that crosses from the event thread into `PanelState` should eventually reach `publishInputState()`, because:

1. The observer writes `state.panel` wholesale.
2. The panel builder derives display values from it.
3. `PanelState` contains only immutable-looking snapshots for the UI layer (`PanelGroup`, `PanelRow`), while engine-owned mutable state such as `filter`, `heldModifiers`, and `latchedOrder` is replaced atomically by observers.
4. `PanelState` exposes `isEmpty`, `hasSingleMatch`, `beginRunning(rowID:)`, and `endRunning(rowID:)`, so the panel derives counts and owns the run slot.

**Section sources**
- [CatalogCoordinator.swift:1-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L308)
- [ShortcutEngine.swift:1380-1449](file://Kaname/Core/Engine/ShortcutEngine.swift#L1380-L1449)
- [PanelState.swift:1-200](file://Kaname/Core/Pure/PanelState.swift#L1-L200)
- [PanelKeyIntake.swift:1-59](file://Kaname/Core/Pure/PanelKeyIntake.swift#L1-L59)

## Performance Notes

The hold-to-trigger path was redesigned around thread isolation, and five properties matter together.

| Cost driver | Original shape | Current shape | Impact |
|---|---|---|---|
| Tap callback location | Main run loop | Dedicated `Thread` with `tapThreadMain()` running a CFRunLoop | The front app, settings window, or Finder cannot stall the tap. |
| Swallow decision | Synchronous call to engine | Snapshot from `ComposedSwallow.decide` | No main-actor hop on every keystroke. |
| Per-event hops | One `DispatchQueue.main.async` | `InputMailbox` coalesced to one hop per drain | A 30 s wedge no longer accumulates and replays thousands of keystrokes at once. |
| Character decoding | Every key press | Controlled by `decodesKeyEvents`, flipped only while recording or with an active panel | Saves a `CFString` allocation and locale-dependent conversion for most presses. |
| Watchdog timing | None | `DispatchSourceTimer` every 1.5 s on a named queue | Detaches a wedged tap after two consecutive missed acknowledgements instead of leaving the OS retry loop indefinitely. |

Additional details:

- `Diagnostic.write` evaluates the message only after level and verbosity checks, because it is passed as an autoclosure. A debug log on the hot path costs one comparison when verbose logging is off.
- `InputWatchdog.tick(acknowledged:)` requires `unresponsiveTicks >= 2` before detaching, because one missed ping can be a slow disk or allocator rather than a permanent wedge.
- Recovery work items are scheduled on the tap run loop, not the main queue, precisely so a stuck main thread cannot delay enabling a disabled tap.
- Watchdog detach emits a `KeyEvent(kind: .interruption)` into the engine so the UI does not think it is still controlling the panel during the freeze.

**Section sources**
- [KeyboardMonitor.swift:250-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L250-L755)
- [InputWatchdog.swift:1-61](file://Kaname/Core/Pure/InputWatchdog.swift#L1-L61)
- [Diag.swift:1-200](file://Kaname/Core/Services/Diag.swift#L1-L200)
- [ShortcutEngine.swift:1380-1449](file://Kaname/Core/Engine/ShortcutEngine.swift#L1380-L1449)

## Troubleshooting: Edge Cases and InputWatchdog

### Rapid release inside the hold window

Flow:

1. `flagsChanged` marks the gesture armed.
2. Key release arrives before `armShow()` completes.
3. `considerArming(pressed: false)` calls `cancelArm()`.
4. Because `phase == .armed`, it sets `phase = .idle` and `prefix = .empty`.
5. No panel is opened.
6. `triggerNarrowPending` is not affected, because it is only set by the open path.
7. The next `flagsChanged` sees the idle/armed gates first and behaves normally.

Nothing leaks into the filter queue, because characters never reach `PanelKeyIntake`'s append branch until the panel is open and `routeKeyDown(event:)` runs.

### Modifier-only releases while the panel is visible

If a modifier goes up while the panel is open, `narrowWithHeldModifiers(...)` recomputes `added = modifiers.subtracting(previous)`. A release contributes nothing to `added`, so no token is enqueued. However:

- `state.panel.heldModifiers` is updated from `state.panel.filter.modifiers`, so chips drawn in the title bar stay consistent with the remaining filter.
- `heldModifiers` feeds `PanelHighlighter`, which highlights surviving chords containing the same physical modifier.
- `PanelKeyIntake.isConsumedBeforeComposition(...)` subtracts `held` from the event modifiers before checking direction and paging keys. This is why the gutter exists: while ⌘ is down, every event carries ⌘, so a bare run key must match against `modifiers.subtracting(.command)`.
- `KeySwallowRules.shouldSwallow(...)` treats `capturedKeyCodes` and `capturedCharacters` separately from `capturedIdentifiers`, so Escape and paging characters continue working even when `rules` is empty.

### A held modifier that lands as a completed chord

When a letter is appended through `handleKeyDown`, the build first runs `PanelFilterPlan.decision(...)`. If it is `.append(character)`:

1. Append to `state.panel.filter`.
2. Sync `heldModifiers`.
3. Reset `prefix = .empty`.
4. Rebuild the panel.
5. Ask `completedFilterChordRowID()` whether the filter spells exactly one row.

Only then does it call `runAddressedPanelRow(rowID:)`, which delegates to `panel.performPanelRow(rowID:action: .execute)`. This ordering ensures a one-row narrowing looks like a run while the user still retains the choice to keep typing.

### `InputWatchdog` landing cases

```mermaid
flowchart TD
    Start(["watchdogTick"]) --> Snapshot["Read pingAcknowledged, tap, isRunning, tapRunLoop under lock"]
    Snapshot --> Ping{"Acknowledged?"}
    Ping -->|No| Inc["unresponsiveTicks += 1"]
    Inc --> Enough{">= 2 and not detached?"}
    Enough -->|No| Stop([Return .none])
    Enough -->|Yes| Detach["Set tapDetached, return .detachTap"]
    Detach --> Disable["tap tap: enable(false)"]
    Ping -->|Yes| Zero["Reset unresponsiveTicks"]
    Zero --> Was{"Was detached?"}
    Was -->|Yes| Reattach["Clear tapDetached, return .reattachTap"]
    Reattach --> Enable["Schedule enable(true) on tap run loop"]
    Was -->|No| Stop
```

**Diagram sources**
- [KeyboardMonitor.swift:640-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L640-L755)
- [InputWatchdog.swift:1-61](file://Kaname/Core/Pure/InputWatchdog.swift#L1-L61)

| Failure mode | Detection | Behavior |
|---|---|---|
| Tap thread stops answering | Two consecutive `tick(acknowledged: false)` | `tapDetached = true`, tap disabled, shortcut surface darkened. |
| Tap recovers | A ping arrives on the watch queue | `tapDetached = false`, re-enabled from the *tap run loop*. |
| Disable delivered through the callback | Callback runs after health update | Emits `.interruption`, attempts recovery through `recoveryGate`, and tears down if untrusted. |
| Permission lost | `hasAccessibility()` returns false | Tear down reason is `.permissionLost`. |
| Repeated disable without passing traffic | `TapHealth` counter grows | Eventually `.tearDown` instead of infinite re-enable. |

A subtle but important detail: when the watchdog decides to detach, the tap callback has already posted `.interruption` into `handleDisable`. The watchdog detachment is therefore *after* the UI has been told something went wrong. That gives the application a chance to close panels before the tap port is disabled—a momentary overlap that avoids the panel remaining visible after the keyboard stream it depends on is already considered gone.

### Practical diagnostics

Use the unified log subsystem `com.suliveevil.kaname` and the categories `tap` and `ui`. Relevant lines include:

- `"input watchdog: tap thread unresponsive for N ticks with the tap enabled — detaching the tap to free the input stream"`
- `"input watchdog: tap thread recovered — tap re-enabled"`
- `"event tap torn down (...): ..."`, carrying the teardown reason.
- `"input backlog overflowed: dropped N event(s), told the engine to resync"`

File sink writes go through `Diag`, which is sanitized before export. Unified log writes skip sanitization because they remain local to the developer machine.

**Section sources**
- [ShortcutEngine.swift:1020-1059](file://Kaname/Core/Engine/ShortcutEngine.swift#L1020-L1059)
- [KeyboardMonitor.swift:250-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L250-L755)
- [PanelKeyIntake.swift:1-59](file://Kaname/Core/Pure/PanelKeyIntake.swift#L1-L59)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [InputWatchdog.swift:1-61](file://Kaname/Core/Pure/InputWatchdog.swift#L1-L61)

## Conclusion

The hold-to-trigger surface works by separating four responsibilities that were easy to mix in a single big handler:

| Responsibility | Model | Decision site |
|---|---|---|
| Gesture config | `TriggerGesture`, `TriggerKey`, `holdDelay` | `considerArming(pressed:)` |
| Timing gate | `Phase` `.armed` vs `.active` | Arm and cancel branches in `considerArming` |
| Trigger-filter separation | `TriggerNarrowGate` | Early branch of `narrowWithHeldModifiers(...)` |
| Sticky modifier state | `LatchedTicks` | Title-bar undo and composition |

The safety net is equally structured:

- `KeyboardMonitor` owns the tap on a dedicated thread.
- `ModifierFlags` bridges `CGEventFlags` to `ModifierSet` in both directions.
- `ModifierSet` provides the exact discrimination needed between the held trigger and every other pressed key.
- `TriggerNarrowGate` draws a strict border that the initial trigger cannot cross into filtering.
- `LatchedTicks` preserves order alongside `ModifierSet` so Backspace undoes the last tick.
- `CatalogCoordinator` and `ShortcutEngine` converge on `publishInputState()` so the tap always reads the same snapshot the panel built.
- `InputWatchdog` converts a wedged tap thread into temporary shortcut darkness rather than a frozen keyboard.

For readers implementing related behavior, the safest sequence is: choose `TriggerGesture` and `TriggerKey` from `AppSettingsModel`, gate on `state.phase`, apply `TriggerNarrowGate.decision(...)` before touching `state.panel.filter`, store results in `PanelState.latchedModifiers` and `latchedOrder` through `LatchedTicks`, and finish by calling `publishInputState()` so the event-tap swallow decision stays consistent with what the view displays.