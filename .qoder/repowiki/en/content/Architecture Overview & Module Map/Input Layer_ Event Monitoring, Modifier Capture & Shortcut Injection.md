# Input Layer: Event Monitoring, Modifier Capture & Shortcut Injection

<cite>
**Referenced Files in This Document**
- [KeyboardMonitor.swift](file://Kaname/Core/Input/KeyboardMonitor.swift)
- [ModifierFlags.swift](file://Kaname/Core/Input/ModifierFlags.swift)
- [PopupGate.swift](file://Kaname/Core/Input/PopupGate.swift)
- [ShortcutInjector.swift](file://Kaname/Core/Input/ShortcutInjector.swift)
- [ShortcutTester.swift](file://Kaname/Core/Input/ShortcutTester.swift)
- [LatchedTicks.swift](file://Kaname/Core/Pure/LatchedTicks.swift)
- [KeyEventRouter.swift](file://Kaname/Core/Pure/KeyEventRouter.swift)
- [InputMailbox.swift](file://Kaname/Core/Pure/InputMailbox.swift)
- [InputWatchdog.swift](file://Kaname/Core/Pure/InputWatchdog.swift)
- [ModifierTapTracker.swift](file://Kaname/Core/Pure/ModifierTapTracker.swift)
- [HyperEscape.swift](file://Kaname/Core/Pure/HyperEscape.swift)
- [CommandDoubleTap.swift](file://Kaname/Core/Pure/CommandDoubleTap.swift)
- [DoubleTapTiming.swift](file://Kaname/Core/Pure/DoubleTapTiming.swift)
- [TriggerNarrowGate.swift](file://Kaname/Core/Pure/TriggerNarrowGate.swift)
- [KeySwallowRules.swift](file://Kaname/Core/Pure/KeySwallowRules.swift)
- [SystemHotkeyReader.swift](file://Kaname/Core/AX/SystemHotkeyReader.swift)
- [SystemHotkeyNames.swift](file://Kaname/Core/Pure/SystemHotkeyNames.swift)
- [KeyEvent.swift](file://Kaname/Core/Pure/KeyEvent.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [ShortcutTestSession.swift](file://Kaname/Core/Pure/ShortcutTestSession.swift)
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
This document describes Kaname's input layer: how a global event tap captures keystrokes and mouse clicks on its own thread, how modifier gestures (hold-to-trigger, double-tap, HyperEscape as a single Escape) are modelled without coupling to the main thread, how key events are routed to the panel or a target app, and how short keys are injected back through `CGEvent`. It also covers the listen-only live test harness used for shortcut diagnostics and the backpressure / watchdog safety that keeps the keyboard alive even when the UI thread stalls.

The design intent is consistent across this layer: keep time-sensitive, cross-process work off the main actor; represent every decision as pure data (`KeyEvent`, `KeyDownAction`, `RoutingContext`) so it can be unit-tested; and bound any asynchronous hand-off so a stuck main thread cannot accumulate an unbounded backlog.

[No sources needed since this section summarises design intent rather than analysing specific files]

## Project Structure
The input layer spans three packages plus the orchestrating engine.

- `Core/Input` — AppKit/Carbon boundary components: the tap, modifier bridging, popup gating, injection and the listen-only tester.
- `Core/Pure` — stateless decision types and small machines: routing, swallowing, timing, latched ticks, test sessions, hyper escape, system hotkey names.
- `Core/AX` — external shortcut discovery reading Carbon symbolic hotkeys.
- `Core/Engine` — `ShortcutEngine`, which wires the monitor into the catalog, panel session and row runner.

```mermaid
graph TB
    subgraph "AppKit Boundary"
        KM["KeyboardMonitor<br/>global CGEvent tap"]
        MF["ModifierFlags<br/>bridge CGEventFlags / NSEvent.ModifierFlags"]
        PG["PopupGate<br/>cross-process popup detection"]
        SI["ShortcutInjector<br/>press menu item + CG chord replay"]
        ST["ShortcutTester<br/>head/tail listen-only taps"]
    end

    subgraph "Pure Decision Layer"
        KR["KeyEventRouter<br/>KeyDownAction decision"]
        KS["KeySwallowRules<br/>swallow or pass through"]
        LT["LatchedTicks<br/>modifier order + pop"]
        MT["ModifierTapTracker<br/>tap vs hold"]
        DT["CommandDoubleTap / DoubleTapTiming"]
        HE["HyperEscape"]
        TN["TriggerNarrowGate"]
        IM["InputMailbox<br/>bounded buffer"]
        IW["InputWatchdog<br/>ping / detach"]
        CH["SystemHotkeyReader / SystemHotkeyNames"]
        EV["KeyEvent / KeyEventKind"]
        SES["ShortcutTestSession"]
    end

    subgraph "Orchestrator"
        SE["ShortcutEngine"]
    end

    KM --> KR
    KM --> KS
    KM --> IM
    KM --> IW
    KM --> MF
    KM --> ST
    KM --> SE
    SF["ShortcutEngine"] --> KM
    KR --> KV["PanelSession / RowRunner / SearchSession"]
    SI --> MF
    ST --> SES
    CH --> KR
    KM --> PG
```

**Diagram sources**
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L200)
- [ShortcutEngine.swift:1-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L200)
- [KeyEventRouter.swift:1-120](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L120)
- [InputMailbox.swift:1-85](file://Kaname/Core/Pure/InputMailbox.swift#L1-L85)

**Section sources**
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L200)
- [ShortcutEngine.swift:1-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L200)

## Core Components
The input layer is built around a small set of cooperating responsibilities.

| Component | Responsibility | Concurrency note |
|---|---|---|
| `KeyboardMonitor` | Installs a global `CGEvent` tap on a dedicated thread; decides per-event swallow; posts events into `InputMailbox`; pings `InputWatchdog` | Tap callback is `nonisolated`; everything shared with the main thread goes through `NSLock`. |
| `ModifierFlags` | Bridges between `NSEvent.ModifierFlags`, `CGEventFlags` and the pure `ModifierSet`. | `nonisolated` because the tap callbacks run off-main. |
| `ModifierTapTracker` | Distinguishes hold-to-open from emacs-style tap (quick release, no key typed). | Pure machine driven by flags-change edges. |
| `LatchedTicks` | Keeps a modifier tick set plus insertion order so ⌫ undoes the last tick. | Immutable-returning static helpers, value type. |
| `HyperEscape` | Karabiner-style lone ⌃⌥⇧⌘ pressed as Escape, armed within a 1 s window. | Stateful but pure over time. |
| `CommandDoubleTap` | Two clean presses of the trigger key within the double-click window pin the panel. | Only the gap is timed. |
| `DoubleTapTiming` | Clamps the system double-click interval into `[0.25, 0.6]`. | Pure function, no UI. |
| `KeyEventRouter` | Pure `KeyDownAction` from `KeyEvent` + context; mirrors the engine's original walk. | `nonisolated`, never touches main. |
| `KeySwallowRules` | Global answer to "eat or let through", combining user rules, captured keys and paging characters. | Value type with cheap `isEmpty` fast path. |
| `InputMailbox` | Bounded (32) buffer between the tap thread and the main actor; drops newest-first debt tracked as `.interruption`. | `nonisolated struct`, `mutating` under caller lock. |
| `InputWatchdog` | Pings the tap thread; after two unanswered ticks detaches the tap so the stream stays alive. | Own queue, separate from main. |
| `PopupGate` | Cross-process popup/sheet/dialog detection via window-layer scan and AX front-window inspection. | `nonisolated enum`, blocking call guarded by short AX timeout. |
| `ShortcutInjector` | Activates the owning app, verifies the target is still frontmost, then replays each step with `postKey`. | `@MainActor`, polls until activation timeout. |
| `ShortcutTester` | Head-tail listen-only pair; one press proved to have crossed or been swallowed by another tap. | `@MainActor`, both taps passive. |
| `ShortcutTestSession` | Pure state machine for the listener: `idle → listening → finished`. | `nonisolated enum` / `struct`. |

**Section sources**
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L200)
- [ModifierFlags.swift:1-41](file://Kaname/Core/Input/ModifierFlags.swift#L1-L41)
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)
- [KeyEventRouter.swift:1-120](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L120)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [InputMailbox.swift:1-85](file://Kaname/Core/Pure/InputMailbox.swift#L1-L85)
- [InputWatchdog.swift:1-61](file://Kaname/Core/Pure/InputWatchdog.swift#L1-L61)
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-L89)
- [ShortcutInjector.swift:1-200](file://Kaname/Core/Input/ShortcutInjector.swift#L1-L200)
- [ShortcutTester.swift:1-200](file://Kaname/Core/Input/ShortcutTester.swift#L1-L200)
- [ShortcutTestSession.swift:1-200](file://Kaname/Core/Pure/ShortcutTestSession.swift#L1-L200)

## Architecture Overview
The global tap owns its thread, its run loop and its recovery. Every real event is answered synchronously on that thread: the tap consults `KeySwallowRules` and the published composed-stroke snapshot to decide whether to return the event unchanged or eat it. Events that should reach the engine are posted into `InputMailbox`; the drain happens on the main thread inside a single `DispatchQueue.main.async` hop, batching several events before handing them to `ShortcutEngine`. Meanwhile `InputWatchdog` pings the tap thread once per 1.5 s; two unanswered ticks cause the watchdog to permanently disable the tap from outside the wedged thread, keeping the keyboard stream moving at the cost of losing Kaname's shortcuts for the duration.

```mermaid
sequenceDiagram
    participant User as "User Keyboard"
    participant Tap as "KeyboardMonitor tap thread"
    participant Rules as "KeySwallowRules"
    participant MB as "InputMailbox"
    participant Main as "ShortcutEngine (main)"
    participant WD as "InputWatchdog"

    User->>Tap: flagsChanged / keyDown / keyUp
    Tap->>Rules: shouldSwallow(code, modifiers, chars)
    Rules-->>Tap: true / false
    alt swallowed
        Tap->>MB: post(event) (drops if full)
        Tap-->>User: nil (event consumed)
    else passed through
        Tap-->>User: event (forwarded)
    end

    Note over MB,Main: One async hop batches N events
    MB-->>Main: events + dropped count + .interruption if owedReset
    Main->>Main: handleKeyDown() -> route() -> execute()

    WD->>Tap: CFRunLoopPerformBlock ping
    Tap-->>WD: sets acknowledged flag
    WD->>WD: tick(acknowledged)
    WD->>Tap: enable(false) if 2 unanswered ticks
```

**Diagram sources**
- [KeyboardMonitor.swift:200-549](file://Kaname/Core/Input/KeyboardMonitor.swift#L200-L549)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [InputMailbox.swift:1-85](file://Kaname/Core/Pure/InputMailbox.swift#L1-L85)
- [InputWatchdog.swift:1-61](file://Kaname/Core/Pure/InputWatchdog.swift#L1-L61)

## Detailed Component Analysis

### KeyboardMonitor — Global Tap, Dedicated Thread, Backpressure
`KeyboardMonitor` is a `nonisolated final class @unchecked Sendable`. The only mutable state is protected by a single `NSLock` and accessed through `withLock`. Four callback properties (`onEvent`, `onTeardown`, `hasAccessibility`, `onOutsideMousePress`) are assigned once before `start()` and never written again; they are read from the tap thread but must never be tied to the main actor, hence `nonisolated`.

Thread ownership:
- `start()` creates the `CGEventTap`, the `CFRunLoopSource`, then spawns a new `Thread` named `"Kaname event tap"`.
- `tapThreadMain()` runs `CFRunLoopRun()` on that thread and schedules the source on `kCFRunLoopDefaultMode`.
- `stop()` cancels pending re-enables, resets health and mailbox, disables the tap port and stops the run loop.

Event handling is split by type. For real input (`flagsChanged`, `keyDown`, `keyUp`, mouse buttons) the callback consults `KeySwallowRules` and the published `ComposedSwallowState`, optionally records a consumed key into `SwallowedKeyPresses` so repeats and releases are swallowed too, and either returns the event untouched or consumes it. For the special cases `.tapDisabledByTimeout` / `.tapDisabledByUserInput` it logs diagnostic context and either schedules a backoff re-enable or tears the monitor down.

Backpressure: `InputMailbox` is bounded to 32 events. When full, `post` increments drop counters, sets `owesReset = true`, and returns `false`. A burst of queued posts therefore collapses into exactly one `DispatchQueue.main.async` hop (guarded by `drainScheduled`), and the batch is drained atomically with an appended `.interruption` event whenever `owesReset` was set. The comment explains why this is safe here: the *real* event was already returned to the system before anything was enqueued, so dropping the engine's copy cannot leave a key stuck in another application.

Watchdog: `InputWatchdog` lives on its own queue (`com.suliveevil.kaname.tap-watchdog`). Each tick pings the tap run loop via `CFRunLoopPerformBlock`; the ping callback sets `pingAcknowledged`. `tick(acknowledged:)` accumulates `unresponsiveTicks` and, at `ticksBeforeDetach == 2`, flips `tapDetached` and returns `.detachTap`, causing the watchdog to disable the tap port from outside the wedged thread. `reattachTap` re-enables on the next successful ping.

Recovery and teardown: `handleDisable(trigger:)` emits an `.interruption` event releasing whatever the panel holds, then either schedules a `DispatchWorkItem` on the tap run loop (cancelled on stop) or calls `stop()` and reports `permissionLost` / `unresponsive` via `onTeardown`.

```mermaid
flowchart TD
    Start(["start()"]) --> Perm{"Has Accessibility?"}
    Perm -->|No| Err["throw accessibilityDenied"]
    Perm -->|Yes| Create["Create CGEventTap + CFRunLoopSource"]
    Create --> Ok{"Sources created?"}
    Ok -->|No| Fail["Throw tapCreationFailed"]
    Ok -->|Yes| Launch["Spawn 'Kaname event tap' thread"]
    Launch --> RunLoop["tapThreadMain(): addSource + CFRunLoopRun"]
    RunLoop --> Callback["handle(type,event)"]
    Callback --> Swallow{"KeySwallowRules.shouldSwallow?"}
    Swallow -->|Yes| Record["Record consumed keycode"]
    Record --> Enq["InputMailbox.post(event)"]
    Swallow -->|No| Pass["Return event unchanged"]
    Enq --> Drain["One main-thread async hop batches events"]
    Drain --> Route["ShortcutEngine.handleKeyDown"]
    Callback -.->|.tapDisabledByTimeout| Disable["handleDisable -> reEnable delay or tearDown"]
    Disable --> Stop["stop() + reset mailbox + cancel pending"]
```

**Diagram sources**
- [KeyboardMonitor.swift:200-549](file://Kaname/Core/Input/KeyboardMonitor.swift#L200-L549)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [InputMailbox.swift:1-85](file://Kaname/Core/Pure/InputMailbox.swift#L1-L85)

**Section sources**
- [KeyboardMonitor.swift:1-549](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L549)
- [InputMailbox.swift:1-85](file://Kaname/Core/Pure/InputMailbox.swift#L1-L85)
- [InputWatchdog.swift:1-61](file://Kaname/Core/Pure/InputWatchdog.swift#L1-L61)

### ModifierRepresentation and Gesture Machines
`ModifierFlags` provides three bridges. `from(flags:)` converts `NSEvent.ModifierFlags` to `ModifierSet`, and `from(cgEventFlags:)` converts `CGEventFlags` — both `nonisolated` because the tap callback runs off-main. The inverse `cgEventFlags(for:)` composes a `CGEventFlags` mask for `postKey`, including `maskSecondaryFn` for `.function`.

Gestures are modelled as small state machines:

- **`ModifierTapTracker`** tracks a press-and-release edge of a modifier. `startedAt`, `pressed` and `consumedByKey` distinguish hold-to-open from emacs-style tap: a release yields the tapped modifiers only if no other key was pressed while the modifier was down and the elapsed time fits `window`.
- **`CommandDoubleTap`** records the trigger key's edge history (`isPressed`, `pressIsCandidate`, `firstTapEndedAt`, `secondTapDownAt`) and completes on a second press/release pair whose gap is within the window from `DoubleTapTiming`. The window is clamped to `[0.25, 0.6]`.
- **`HyperEscape`** arms on a bare ⌃⌥⇧⌘ press, clears the arm if another key was pressed (`noteKeyUsed()`), and returns `.releaseDismiss` only when released cleanly within `dismissWindow` (1.0 s).
- **`TriggerNarrowGate`** is state-driven rather than time-based: `decision(waitingForRelease:, triggerKeyDown:)` returns `.wait` while the trigger key is still down, `.clearPending` on its first release, and `.narrow` afterwards.

```mermaid
stateDiagram-v2
    [*] --> Armed : "lone hyper press"
    Armed --> Clear : "usedKey or elapsed > 1.0 s"
    Armed --> ReleaseDismiss : "modifiers empty + < 1.0 s + not used"
    Clear --> [*]
    ReleaseDismiss --> [*]
```

**Diagram sources**
- [HyperEscape.swift:1-59](file://Kaname/Core/Pure/HyperEscape.swift#L1-L59)

```mermaid
stateDiagram-v2
    [*] --> Idle : "no press tracked"
    Idle --> Candidate : "trigger key went down"
    Candidate --> FirstTap : "trigger came up"
    FirstTap --> SecondTap : "trigger down within window"
    SecondTap --> Complete : "trigger up (any hold length)"
    FirstTap --> Idle : "gap > window"
    SecondTap --> Idle : "cancel()"
    Complete --> [*]
```

**Diagram sources**
- [CommandDoubleTap.swift:1-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L1-L79)
- [DoubleTapTiming.swift:1-20](file://Kaname/Core/Pure/DoubleTapTiming.swift#L1-L20)

**Section sources**
- [ModifierFlags.swift:1-41](file://Kaname/Core/Input/ModifierFlags.swift#L1-L41)
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)
- [CommandDoubleTap.swift:1-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L1-L79)
- [DoubleTapTiming.swift:1-20](file://Kaname/Core/Pure/DoubleTapTiming.swift#L1-L20)
- [HyperEscape.swift:1-59](file://Kaname/Core/Pure/HyperEscape.swift#L1-L59)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)

### KeyEventRouter — Dispatching Key Events
`KeyEventRouter` takes a `KeyEvent` and a `RoutingContext` and returns one of `KeyDownAction`:

- `.hotkey(HotkeyChoice)` — a configured global hotkey matched, toggle the named surface.
- `.none` — idle, repeat of a row key, or event carried no key token.
- `.cancelArm` — key pressed while trigger was arming.
- `.dismiss` — Escape while active.
- `.showSearch` — `/` alone while active.
- `.moveSelection(Int)` / `.page(Int)` — navigation and paging deltas.
- `.performRow(RowAction)` — run/copy on a non-repeating press.
- `.undoLatched` — ⌫ undo of the last latched tick.
- `.goUpLevel` — ⌫ climb one chord level.
- `.passThrough(item:probe:)` — the stroke *is* the shortcut performed by the front app.
- `.replayComposed(item:probe:)` — composed chord replay from latched ticks.
- `.descend(probe:)` — deeper prefix level.
- `.noMatch(heldModifiers:)` — narrow by physical modifiers.

The router deliberately matches the original engine's inline walk order so the pure choice and the execution side cannot drift. Inside `.active`, panel-owned keys (`/`, Tab, arrow/navigation, paging pairs, row keys, ⌫) are consumed before the remaining event is fed to chord composition, and a repeat is bailed early to avoid replaying the same stroke on every key-repeat tick.

`RoutingContext` bundles `phase`, `settings`, `panel`, `prefix`, `pending` and `items`, so four functions in this file take identical parameters and the router depends inward only on this value object.

```mermaid
flowchart TD
    Evt(["KeyEvent"]) --> HK{"Any global hotkey?"}
    HK -->|Yes| Hot["hotkey(choice)"]
    HK -->|No| Phase{"EnginePhase"}
    Phase -->|Idle| None["none"]
    Phase -->|Armed| CancelArm["cancelArm"]
    Phase -->|Active| Owned{"Panel-owned key?"}
    Owned -->|Escape| Dismiss["dismiss"]
    Owned -->|Slash/Tab| ShowSearch["showSearch"]
    Owned -->|Nav/Page| MovePage["moveSelection/page"]
    Owned -->|Row key| Perform["performRow"]
    Owned -->|Backspace| UndoGo["undoLatched / goUpLevel"]
    Owned -->|Not ours| Repeat{"isRepeat?"}
    Repeat -->|Yes| None
    Repeat -->|No| Compose["composedStroke() -> descend / noMatch"]
    Owned -.->|not slash/tab| None
```

**Diagram sources**
- [KeyEventRouter.swift:1-200](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L200)

**Section sources**
- [KeyEventRouter.swift:1-200](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L200)
- [KeyEvent.swift:1-20](file://Kaname/Core/Pure/KeyEvent.swift#L1-L20)

### KeySwallowRules — Which Keys Reach the Target App
`KeySwallowRules` answers "eat this keystroke or let it through". Three channels combine:

- `rules: [SwallowRule]` — user global hotkeys, with optional `tolerant` superset matching.
- `capturedIdentifiers` — key + modifier pairs the panel currently owns, encoded via `identifier(keyCode:modifiers:)` where the low byte is the modifier mask and the code sits above it.
- `capturedKeyCodes` — absolute key codes such as Escape, regardless of modifiers.
- `capturedCharacters` — paging-pair characters, judged allowing Shift so a CJK layout spelling works.

`isEmpty` is the cheap refusal guard for the common case of no capture. `shouldSwallow` checks absolute codes, identifiers, character channel, then iterates `rules` (including tolerant superset matches). The `SwallowedKeyPresses` companion is a `Set<UInt16>` so two held-swallowed keys do not leak their releases or repeats when the surface closes; `take(_:)` returns whether the code was present, removing it so later presses are judged against current capture rules.

**Section sources**
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)

### PopupGate — Popup Suppression Around Trigger
`PopupGate` prevents Kaname from opening beneath a popup the user is interacting with, and prevents eating a modifier the popup needs (for example Dock "Force Quit" appears while Option is held over an item). Menu detection walks `CGWindowListCopyWindowInfo` looking for the window at `kCGWindowLayer` equal to `popUpMenuWindow` (level 101), excluding menus owned by `ownPID` so Kaname's own status menu does not block itself. Dialog/sheet detection uses AX: `AXValueReader.elements(kAXWindowsAttribute, of:)`, picks the focused or first window, then checks `AXDialog` / `AXSheet` roles and subroles; `AXUIElementSetMessagingTimeout(app, 0.15)` bounds the read so a busy app never stalls the caller.

**Section sources**
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-L89)

### ShortcutInjector — Pressing a Menu Item and Chord Replay
`ShortcutInjector` activates the target app, waits (default `activationTimeout` 0.5 s, polled at `activationPollInterval` 0.02 s), verifies the target is still frontmost, and then posts each `InjectionStep` with `stepInterval` 0.04 s between strokes. The chord is fully resolved *before* activation so an unmappable later step cannot leave a partial sequence behind. Every suspension is a cancellation checkpoint: `Task.isCancelled` is checked before activation, during the delay wait, and before every step. If the target disappears mid-sequence, `stepRefusal` returns `.targetMissing` or `.targetNotFrontmost`. `postKey` sends individual keystrokes using `ModifierSet.cgEventFlags(for:)`.

```mermaid
sequenceDiagram
    participant Engine as "ShortcutEngine"
    participant Inv as "ShortcutInjector"
    participant Target as "Target App"
    participant CG as "CoreGraphics"

    Engine->>Inv: post(chord, to: InjectionTarget, delay?)
    Inv->>Inv: InjectionPlan.steps(for: chord)
    alt chord empty or unmappable
        Inv-->>Engine: .emptyChord
    else
        Inv->>Target: activate()
        Inv->>Target: waitUntilActive(timeout 0.5)
        alt cancelled during wait
            Inv-->>Engine: .cancelled
        else
            Inv->>Target: verify still frontmost
            alt changed during wait
                Inv-->>Engine: refusal
            else
                loop each step
                    Inv->>Inv: stepRefusal(target, index)
                    alt target changed
                        Inv-->>Engine: .targetNotFrontmost
                    else
                        Inv->>CG: postKey(keyCode, flags)
                        alt last step -> break
                            continue
                        end
                    end
                end
                Inv-->>Engine: success
            end
        end
    end
```

**Diagram sources**
- [ShortcutInjector.swift:1-200](file://Kaname/Core/Input/ShortcutInjector.swift#L1-L200)
- [ModifierFlags.swift:1-41](file://Kaname/Core/Input/ModifierFlags.swift#L1-L41)

**Section sources**
- [ShortcutInjector.swift:1-200](file://Kaname/Core/Input/ShortcutInjector.swift#L1-L200)
- [ModifierFlags.swift:1-41](file://Kaname/Core/Input/ModifierFlags.swift#L1-L41)

### ShortcutTester — Listen-Only Taps for Live Testing
`ShortcutTester` installs a pair of listen-only taps: head-of-chain (`observeAtHead`) and tail-of-chain (`observeAtTail`). Because macOS chains taps in order, a head hit with no tail hit proves some intervening tap ate the key — a fact config parsing can never express. Both taps are passive so Kaname cannot alter or swallow the key being measured. On a press, `stepAside()` restores focus to the original app, `startCountdown()` drives a 15-s window, and `settle()` waits `settleNanoseconds` (600 ms) for the tail sighting and any app activation before forming an observation. `reenableTaps()` retries a disabled tap once, then removes it and lets the countdown finish with an honest "no press observed" verdict. `teardown()` cancels timers, removes observers and taps and flips `onListeningChanged(false)` so the engine suspends its own swallowing.

```mermaid
flowchart TD
    S(["start(for chord)"]) --> Install["installTaps()"]
    Install -->|Fail| Abort["abortTapsUnavailable"]
    Install -->|OK| Side["stepAside() + startCountdown()"]
    Side --> Head{"Head hears chord with modifier?"}
    Head -->|Yes| Settle["settleNanoseconds settle"]
    Head -->|No| Wait["wait for press"]
    Settle --> Tail{"Tail also sees chord?"}
    Tail -->|Yes| Obs["LiveTestObservation(reachedTail=true)"]
    Tail -->|No| ObsFalse["LiveTestObservation(reachedTail=false)"]
    Obs --> Finish(["finished(observation)"])
    ObsFalse --> Finish
    Wait --> Time["countdown reaches 0"]
    Time --> NoObs(["finished(nil)"])
```

**Diagram sources**
- [ShortcutTester.swift:1-200](file://Kaname/Core/Input/ShortcutTester.swift#L1-L200)
- [ShortcutTestSession.swift:1-200](file://Kaname/Core/Pure/ShortcutTestSession.swift#L1-L200)

**Section sources**
- [ShortcutTester.swift:1-200](file://Kaname/Core/Input/ShortcutTester.swift#L1-L200)
- [ShortcutTestSession.swift:1-200](file://Kaname/Core/Pure/ShortcutTestSession.swift#L1-L200)

### SystemHotkeyReader and SystemHotkeyNames — External Hotkeys
`SystemHotkeyReader.read(language:)` calls `CopySymbolicHotKeys`, maps `kHISymbolicHotKeyModifiers` bits to `ModifierSet`, builds a `KeyChord.combo(modifiers, token)`, deduplicates by `cacheKey`, and resolves titles: when `kHISymbolicHotKeyDescription` is empty it falls back to `SystemHotkeyNames.name(for:language:)`, which looks the chord up in a table of known stock macOS assignments and returns only chords that can honestly be named. Entries include Spotlight, Mission Control, screenshots, Lock Screen, Switch Apps, Next/Previous Window, Minimize, Force Quit, Help menu, Dictionary, and bar focus items — spanning multiple languages. These feed conflict detection as the "external" set.

**Section sources**
- [SystemHotkeyReader.swift:1-64](file://Kaname/Core/AX/SystemHotkeyReader.swift#L1-L64)
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)

### Execution Path — From Routing to Action
Once `KeyEventRouter` produces a `KeyDownAction`, `ShortcutEngine` executes the corresponding side effect: toggling surfaces, driving the search palette, paging, narrowing by held modifiers, composing the next latched tick via `LatchedTicks.toggling(...)/popping(...)`, or running the row via `RowRunner`/`ShortcutInjector`. `KeyEventKind.interruption` is injected by `KeyboardMonitor` when the tap is disabled, letting the engine release anything it was holding.

```mermaid
flowchart LR
    Route(["KeyDownAction"]) -->|hotkey| Surface["Toggle surface"]
    Route -->|dismiss| Dismiss["Dismiss panel"]
    Route -->|showSearch| Search["Switch to search palette"]
    Route -->|moveSelection| Sel["Move selection"]
    Route -->|page| Pg["Change page"]
    Route -->|performRow| Run["RowRunner.run()"]
    Route -->|undoLatched| TickU["LatchedTicks.popping()"]
    Route -->|goUpLevel| Up["Climb chord level"]
    Route -->|passThrough| Pass["Activate + post chord"]
    Route -->|replayComposed| Rep["Replay composed chord"]
    Route -->|descend| Comp["Compose next latched tick"]
    Route -->|noMatch| Narrow["Narrow by heldModifiers"]
```

**Diagram sources**
- [KeyEventRouter.swift:1-200](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L200)
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)

**Section sources**
- [KeyEventRouter.swift:1-200](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L200)
- [KeyEvent.swift:1-20](file://Kaname/Core/Pure/KeyEvent.swift#L1-L20)

## Dependency Analysis
The input layer has shallow outward dependencies and strong internal cohesion.

```mermaid
graph LR
    KM["KeyboardMonitor"] --> KR["KeyEventRouter"]
    KM --> KS["KeySwallowRules"]
    KM --> IM["InputMailbox"]
    KM --> IW["InputWatchdog"]
    KM --> MF["ModifierFlags"]
    KM --> ST["ShortcutTester"]
    ST --> SES["ShortcutTestSession"]
    KM --> PG["PopupGate"]
    KM --> EV["KeyEvent"]
    KR --> KV["PanelState / BindingItem"]
    SE["ShortcutEngine"] --> KM
    SE --> RP["RowRunner"]
    SI["ShortcutInjector"] --> MF
```

**Diagram sources**
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L200)
- [ShortcutEngine.swift:1-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L200)
- [ShortcutTester.swift:1-200](file://Kaname/Core/Input/ShortcutTester.swift#L1-L200)

Coupling summary:
- `KeyboardMonitor` depends on `KeySwallowRules`, `KeyEvent`, `ModifierFlags`, `InputMailbox`, `InputWatchdog`, `PopupGate`, `ShortcutTester` and the `@MainActor` `ShortcutEngine` through `onEvent`.
- `KeyEventRouter` depends only on pure types (`KeyEvent`, `RoutingContext`, `ModifierSet`, `KeyToken`, `KeyChord`).
- `ShortcutInjector` depends on `ModifierFlags` and `CoreGraphics`.
- `ShortcutTester` depends on `AppKit`, `CoreGraphics`, `Foundation` and `ShortcutTestSession`.
- No cycles exist between the pure package and the engine; the engine imports the input boundary, but the boundary never imports the engine except via the `onEvent` closure supplied by the app layer.

**Section sources**
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L200)
- [KeyEventRouter.swift:1-120](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L120)
- [ShortcutInjector.swift:1-200](file://Kaname/Core/Input/ShortcutInjector.swift#L1-L200)
- [ShortcutTester.swift:1-200](file://Kaname/Core/Input/ShortcutTester.swift#L1-L200)

## Performance Considerations
- **Tap thread isolation.** The tap runs on its own thread and answers the system synchronously. A main-thread wedge therefore cannot stall the input stream; delays only affect panel rendering. See the tap-thread comments and `tapThreadMain` / `watchdogTick`.
- **Batched hand-off.** `InputMailbox` capacity of 32 drops the *newest* event when full, keeping the most recent panel state. `drainScheduled` ensures a burst produces one `DispatchQueue.main.async` hop rather than one per event.
- **Cheap swallow path.** `KeySwallowRules.isEmpty` short-circuits the normal case (no capture); identifier encoding packs keyCode and modifier mask into a single `UInt32` avoiding per-event allocations.
- **Bounded AX reads.** `PopupGate.dialogPresent` caps AX messaging at 0.15 s so a wedged app cannot block the check.
- **Watchdog detachment.** After two consecutive unanswered pings (each 1.5 s) the watchdog disables the tap, trading shortcuts for input freedom. Reattach requires two more successful pings.
- **Activation polling.** `ShortcutInjector` uses `activationTimeout` 0.5 s at `activationPollInterval` 0.02 s, and inter-stroke `stepInterval` 0.04 s.
- **Passive test taps.** `ShortcutTester.reenableTaps()` limits re-enabling to one retry, avoiding infinite re-enabling churn.

[No sources needed since this section generalises guidance derived from the cited components]

## Troubleshooting Guide

**Symptom: a key is swallowed and never reaches the target app.**
- Check `KeySwallowRules.shouldSwallow` inputs: `capturedKeyCodes` (Escape unconditional), `capturedIdentifiers` (key + modifier pair), `capturedCharacters` (paging characters, Shift tolerated), and `rules` (user global hotkeys, including tolerant superset matches). Verify that the modifier set published by the engine matches what was recorded.
- Inspect `SwallowedKeyPresses` behaviour: a consumed key-down means repeats and the matching key-up are also swallowed; releasing the wrong code will not clear another outstanding one.
- Confirm the compose path: while the panel is open, `updateCapturedKeys` / `updateCapturedCharacters` drive `swallowRules.captured*` fields, and `updateDecodesKeyEvents` gates decoding. If the panel forgets it owns a key, the release leaks to the app.

**Symptom: a multi-step chord is missed or half-posted.**
- In `ShortcutInjector.post`, check `task.isCancelled` paths: cancellation before activation, during the delay wait, or before a step causes an early `.cancelled`. Also check `stepRefusal`, which re-verifies frontmost immediately before each stroke; a focus change returns `.targetNotFrontmost` or `.targetMissing`.
- Confirm `InjectionPlan.steps(for:)` produced a non-empty plan; an unmappable later step yields `.emptyChord`.
- Use `ShortcutTester` head/tail reporting: if the head receives the chord but the tail does not, another tap in the chain swallowed it — that is observable evidence, not speculation.

**Symptom: the target app is interfered with or receives unexpected keys.**
- Ensure `ShortcutInjector.prepareFrontmost` / `frontmostState` see the expected bundleID/isActive before posting. Logs record pid, bundleID and actual frontmost.
- Check `KeySwallowRules.rules[tolerant:]`: a binding recorded as ⌃⌥⇧⌘C also fires on ⌃⌥⇧⌘⌘C, which can shadow app-defined bindings.
- Verify `PopupGate.present(pid:ignoringOwnMenu:)` suppression; a popup or sheet in the front app can gate the trigger entirely.

**Symptom: the keyboard freezes or shortcuts go dark.**
- Inspect `InputWatchdog.unresponsiveTicks` / `tapDetached`. Two consecutive 1.5 s pings with no acknowledgement detach the tap from the input stream. Recovery requires two successful pings.
- Review `KeyboardMonitor.handleDisable` — repeated disables log via `TapDiagnostics` with `attempt`, `trusted`, `enabled`, `stoodForMilliseconds`, and `recovery`; `tearDown` fires `unresponsive` or `permissionLost` via `onTeardown`.
- Confirm the watchdog timer is running: `startWatchdog` schedules on `com.suliveevil.kaname.tap-watchdog`; `stopWatchdog` cancels it and resets ping state.

**Section sources**
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [ShortcutInjector.swift:1-200](file://Kaname/Core/Input/ShortcutInjector.swift#L1-L200)
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-L89)
- [InputWatchdog.swift:1-61](file://Kaname/Core/Pure/InputWatchdog.swift#L1-L61)
- [KeyboardMonitor.swift:200-549](file://Kaname/Core/Input/KeyboardMonitor.swift#L200-L549)
- [ShortcutTester.swift:1-200](file://Kaname/Core/Input/ShortcutTester.swift#L1-L200)

## Conclusion
Kaname's input layer separates three concerns tightly: raw capture on a dedicated thread (`KeyboardMonitor`), pure decision-making about gestures and routing (`KeyEventRouter`, `KeySwallowRules`, `ModifierTapTracker`, `CommandDoubleTap`, `HyperEscape`, `TriggerNarrowGate`, `LatchedTicks`), and controlled re-injection into the originating app (`ShortcutInjector`) or live diagnosis (`ShortcutTester`). Backpressure through `InputMailbox` and watchdog-gated detachment through `InputWatchdog` ensure that a stalled main thread or a wedged tap thread can never freeze the whole keyboard. Keeping the heavy lifting off the main actor, representing every decision as plain data, and bounding every async hop make the behaviour predictable and testable across the entire trigger-to-execution path.

[No sources needed since this section summarises findings without analyzing specific files]