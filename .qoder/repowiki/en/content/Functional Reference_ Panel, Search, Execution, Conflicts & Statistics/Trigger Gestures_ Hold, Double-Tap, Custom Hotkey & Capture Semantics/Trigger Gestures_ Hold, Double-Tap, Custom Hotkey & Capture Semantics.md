# Trigger Gestures: Hold, Double-Tap, Custom Hotkey & Capture Semantics

<cite>
**Referenced Files in This Document**
- [KeyboardMonitor.swift](file://Kaname/Core/Input/KeyboardMonitor.swift)
- [ModifierFlags.swift](file://Kaname/Core/Input/ModifierFlags.swift)
- [PopupGate.swift](file://Kaname/Core/Input/PopupGate.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [CommandDoubleTap.swift](file://Kaname/Core/Pure/CommandDoubleTap.swift)
- [KeySwallowRules.swift](file://Kaname/Core/Pure/KeySwallowRules.swift)
- [TriggerNarrowGate.swift](file://Kaname/Core/Pure/TriggerNarrowGate.swift)
- [SystemHotkeyNames.swift](file://Kaname/Core/Pure/SystemHotkeyNames.swift)
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [PanelState.swift](file://Kaname/Core/Pure/PanelState.swift)
- [LatchedTicks.swift](file://Kaname/Core/Pure/LatchedTicks.swift)
- [DoubleTapTiming.swift](file://Kaname/Core/Pure/DoubleTapTiming.swift)
- [Troubleshooting.md](file://docs/en/TROUBLESHOOTING.md)
</cite>

## Table of Contents
1. [Introduction](#introduction)
2. [Project Structure of the Trigger Surface](#project-structure-of-the-trigger-surface)
3. [Core Components](#core-components)
4. [Architecture Overview](#architecture-overview)
5. [Detailed Component Analysis](#detailed-component-analysis)
6. [Dependency Analysis](#dependency-analysis)
7. [Performance Considerations](#performance-considerations)
8. [Troubleshooting Guide](#troubleshooting-guide)
9. [Conclusion](#conclusion)
10. [Appendices](#appendices)

## Introduction

This document explains how Kaname's three trigger surfaces — hold-to-trigger, double-tap gesture, and custom hotkeys — are observed from the event tap, translated into panel state, and kept from leaking into the frontmost application. It also documents the capture semantics that keep held modifiers out of the filter queue (so a row still shows its full chord such as `⌘C` while the command key is down), the swallow boundary between Kaname and the app, and the edge cases where macOS or a tool like Karabiner interfere. The goal is to give both engineers and users an authoritative account of *why* each behavior exists, backed by the pure types that implement it.

## Project Structure of the Trigger Surface

The trigger surface crosses four layers:

- **Input layer** (`Core/Input`) — the event tap on a dedicated thread decodes raw `CGEvent`s into `KeyEvent`s, bridges `CGEventFlags` to the pure `ModifierSet`, applies popup guards and swallow rules, and fans events asynchronously into the engine.
- **Engine layer** (`Core/Engine`) — `ShortcutEngine` owns session state, decides when to arm/open/dismiss the panel, routes key-downs through `KeyEventRouter`, and publishes a `ComposedSwallowState` snapshot back to the monitor.
- **Pure state layer** (`Core/Pure`) — `ModifierDoubleTap`, `TriggerNarrowGate`, `KeySwallowRules`, `SwallowedKeyPresses`, `LatchedTicks`, and `DoubleTapTiming` are value types and enums with no side effects, so every decision is testable in isolation.
- **Configuration layer** (`Core/Pure/AppSettingsModel.swift`) — `AppSettingsSnapshot`, `TriggerMode`, `TriggerGesture`, `TriggerKey`, and `HotkeySpec` persist the user's choices and carry defaults.

```mermaid
graph TB
    subgraph Input["Input Layer"]
        KM["KeyboardMonitor<br/>dedicated event-tap thread"]
        MF["ModifierFlags<br/>bridge flags"]
        PG["PopupGate<br/>cross-process popup check"]
        KSR["KeySwallowRules<br/>value type"]
    end

    subgraph Engine["Engine Layer"]
        SE["ShortcutEngine<br/>@MainActor"]
        KR["KeyEventRouter"]
        RS["RowRunner"]
    end

    subgraph Pure["Pure State Layer"]
        MDT["ModifierDoubleTap"]
        TNG["TriggerNarrowGate"]
        LKT["LatchedTicks"]
        DTT["DoubleTapTiming"]
        SHN["SystemHotkeyNames"]
    end

    subgraph Config["Configuration"]
        ASM["AppSettingsSnapshot"]
        TK["TriggerKey"]
        TG["TriggerGesture"]
        TM["TriggerMode"]
    end

    KM --> MF
    KM --> PG
    KM --> KSR
    KM --> SE
    SE --> KR
    SE --> RS
    SE --> MDT
    SE --> TNG
    SE --> LKT
    SE --> DTT
    SE --> SHN
    SE --> ASM
    ASM --> TK
    ASM --> TG
    ASM --> TM
```

**Diagram sources**
- [KeyboardMonitor.swift:1-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L755)
- [ShortcutEngine.swift:1-2025](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L2025)
- [ModifierFlags.swift:1-41](file://Kaname/Core/Input/ModifierFlags.swift#L1-L41)
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-L89)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [CommandDoubleTap.swift:1-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L1-L79)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)
- [AppSettingsModel.swift:1-564](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L564)

**Section sources**
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L200)
- [ShortcutEngine.swift:1-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L200)

## Core Components

### KeyboardMonitor — the event tap and the feed to the engine

`KeyboardMonitor` creates an active global key tap whose callback runs on a **dedicated thread**, not the main run loop. This is the central architectural decision for the trigger surface: because the callback never waits on the main thread, a wedged main thread cannot stall the input stream. Every keystroke is decoded into a `KeyEvent`, published to a bounded `InputMailbox`, and delivered asynchronously through the `onEvent` closure. The monitor exposes a small set of publish APIs — `updateSwallowRules`, `updateModifierSwallow`, `updateCapturedKeys`, `updateCapturedKeyCodes`, `updateCapturedCharacters`, `updateComposedSwallowState`, `updateDecodesKeyEvents`, and `updateOutsideMouseSwallow` — all protected by a single `NSLock`. That lock is what makes sharing one instance between the main actor and the tap thread sound under Swift 6; the file annotates the class `nonisolated final class ... @unchecked Sendable` precisely because the contract must be enforced at runtime.

Two observation paths exist. The first is the tap callback itself: `handle(type:event:)` answers `flagsChanged`, `keyDown`, and `keyUp`, optionally consumes the event, then calls `emit`. The second is the recovery and watchdog paths: on a disable notification the monitor emits an `KeyEvent(.interruption, ...)`, which is why the engine can cancel a running gesture and close everything rather than leaving a half-open panel.

**Section sources**
- [KeyboardMonitor.swift:1-120](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L120)
- [KeyboardMonitor.swift:520-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L520-L755)

### ModifierFlags — bridging platform flags to the pure modifier set

`ModifierFlags.from(flags:)` converts an AppKit `NSEvent.ModifierFlags` into `ModifierSet`; `ModifierFlags.from(cgEventFlags:)` does the same for the event tap's `CGEventFlags`. The two must never drift, and they are deliberately placed next to each other here rather than duplicated across views. The inverse, `cgEventFlags(for:)`, is used when posting synthetic keystrokes back through the HID tap via `ShortcutInjector`.

**Section sources**
- [ModifierFlags.swift:1-41](file://Kaname/Core/Input/ModifierFlags.swift#L1-L41)

### PopupGate — the cross-process "is something on top" guard

`PopupGate.menuPresent(excludingOwner:)` walks the window server list and returns true when any window sits at `kCGWindowLayerForKey(.popUpMenuWindow)` (level 101) except the one owned by the process given. This answers both problems simultaneously: Kaname must not open over a popup the user is working in, and it must not swallow a modifier a popup needs — Dock's "Force Quit" only appears while Option is held over the item, so eating Option breaks the menu. A sheet or dialog has no popup-layer window, so `present(pid:ignoringOwnMenu:)` falls through to reading the front app's AX windows and checking whether the focused window (or one of its children) reports `AXSheet` / `AXDialog` role/subrole. The call times AX messaging out at 0.15 s so a busy or wedged app cannot stall the caller.

**Section sources**
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-L89)

### CommandDoubleTap — the state machine behind the double-tap gesture

`ModifierDoubleTap` is a pure state machine. Its fields are the previous pressed state, whether the current press is still part of a candidate gesture, when the first tap ended, and when the second press began. `process(pressed:now:window:)` implements the entire decision:

- On a down edge, if a first tap is waiting and the elapsed time since it ended exceeds the window, the candidate is reset and this press starts a fresh first tap. Otherwise the press becomes a candidate; if there was already a first tap, this begins the second and `secondTapDownAt` is recorded. Always returns false.
- On an up edge, if a second press had begun, both candidate state is cleared and true is returned — a complete double-tap. If only a lone first tap is pending, its end time is recorded and false is returned.
- `cancel()` drops any in-progress candidate so a typed key between modifier edges cannot turn the chord's release into a tap.

Only the gap between the two taps is timed. How long a finger stays on the key is irrelevant; a slow press is still a tap, and a trigger held on the second tap completes when it comes up. `DoubleTapTiming.window(systemDoubleClickInterval:)` derives the window from `NSEvent.doubleClickInterval`, clamped to `0.25...0.6` seconds. Keeping the clamp here — not in the UI — is what makes the decision pure and testable.

**Section sources**
- [CommandDoubleTap.swift:1-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L1-L79)
- [DoubleTapTiming.swift:1-20](file://Kaname/Core/Pure/DoubleTapTiming.swift#L1-L20)

### TriggerNarrowGate — the one place that decides what a modifier event means while the panel is open

`TriggerNarrowGate.Decision` is an enum with three outcomes: `wait`, `clearPending`, and `narrow`. `decision(waitingForRelease:triggerKeyDown:)` is deterministic and time-free:

- If the panel is not waiting for a trigger release, the answer is always `narrow` — ordinary modifier presses narrow the list.
- If a release is awaited and the trigger key is still down, the answer is `wait` — ignore the event, keep the full list.
- If a release is awaited and the trigger key went up, the answer is `clearPending` — clear the flag and do not narrow.

There is no grace window. A 200 ms grace would misfire on a quick double-tap and would still narrow a slow release, which is exactly what the comment in the source warns against. The field that carries this obligation is `PanelState.triggerNarrowPending`, set when the panel opens because the trigger modifier was still down.

**Section sources**
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [PanelState.swift:1-203](file://Kaname/Core/Pure/PanelState.swift#L1-L203)

### KeySwallowRules — who gets which keystroke

`KeySwallowRules` is the pure answer to "eat this keystroke, or let it through?" It is assembled from four channels:

| Channel | Meaning |
|---------|---------|
| `rules` | User's global hotkeys — a keystroke the user named is Kaname's, so the front app must not also see it |
| `capturedIdentifiers` | Key + modifier pairs the panel uses while pinned (arrows, Return, Escape); modifier-sensitive, so ⌥; stays available to the front app while plain `;` belongs to the panel |
| `capturedKeyCodes` | Key codes consumed regardless of modifiers — escape only, because there is no spelling of Escape the panel should let past |
| `capturedCharacters` | Characters of the enabled paging pairs; a CJK layout types `；` for the semicolon key, so the identifier channel (which knows the ANSI code) is not enough |

`identifier(keyCode:modifiers:)` packs the key code above the low byte, so two events differing only in modifiers cannot collide. `shouldSwallow` short-circuits early with `isEmpty`, then checks captured key codes, captured identifiers, the paging character set (with Shift allowed so a layout-spelled page key matches), and finally the user's rules — exact match first, then tolerant match where `modifiers.isSuperset(of: rule.modifiers)`. The `tolerant` flag is set for bindings with three or more modifiers so a recording captured as ⌃⌥⇧⌘C still fires when the user holds one modifier more.

`SwallowedKeyPresses` is a separate set so two swallowed keys can be held at once, releasing either one without making the other's release leak after the surface closed and its capture rules vanished. `take(_:)` removes and returns true only for the release of a consumed press, which is why a later press is judged against the current capture rules rather than an old surface.

**Section sources**
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)

### SystemHotkeyNames — names macOS cannot name

`SystemHotkeyNames` maps a `KeyChord` to a human label for stock macOS shortcuts. `CopySymbolicHotKeys` answers with a key code, a modifier mask and an enabled flag, but leaves the description empty on every current Mac — the human name lives in System Settings, not in the API. Without a name the panel fell back to printing the shortcut twice, so a row read `"⌘M … ⌘M"`. The table includes only chords macOS ships with, keyed by chord, with two deliberate limits: chords the user reassigned are not in the table and keep the shortcut as their label, and both window and app shortcuts are included (⌘M, ⌘⌥M, ⌘`, ⌘Tab) because macOS registers them as symbolic hotkeys. `name(for:language:)` rejects sequences longer than one step so a sequence is not handed the name of an unrelated shortcut, returning nil as a legitimate answer that lets the caller print the shortcut itself.

**Section sources**
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)

### Configuration models

| Model | Purpose |
|-------|---------|
| `TriggerMode` | Legacy pre-v5 mode; decoded only by `SettingsMigrator` and never written back. Cases: `holdModifiers`, `doubleTapCommand`, `hotkey`, `disabled` |
| `TriggerGesture` | How the modifier gesture fires the panel: `.hold` or `.doubleTap` |
| `TriggerKey` | Which physical modifier triggers the panel. `anyModifier` covers every non-Shift modifier; side information lives in `keyCodes`. `modifier` maps to `ModifierSet?`; `isPressed` drives gate decisions. `swallowedKeyCodes` tells the tap which physical keys to eat while the gesture is live |
| `HotkeySpec` | A virtual key plus a modifier set, shared between global hotkeys and row keys. `matches` normalises Return vs keypad Enter; `chord` builds a `KeyChord`. Defaults: panel ⌃⌥⌘K, search ⌃⌥⌘F, switch ⌃⌥⌘S, run row Space, copy row Return |
| `AppSettingsSnapshot` | Persisted settings with defaults. Relevant keys: `triggerMode`, `modifierTriggerEnabled`, `hotkeyTriggerEnabled`, `triggerGesture`, `triggerKey`, `holdDelay`, `panelHotkey`, `searchHotkey`, `switchHotkey`, `runRowKey`, `copyRowKey`, `pagingPairs`, `karabinerPanelSignalEnabled`, `diagnosticsEnabled` |

Defaults of direct interest: `modifierTriggerEnabled = true`, `hotkeyTriggerEnabled = true`, `triggerGesture = .hold`, `triggerKey = .rightCommand`, `holdDelay = 0.5`, `panelOrder = .byModifier`, `pagingPairs = [.semicolonQuote]`, `karabinerPanelSignalEnabled = true`, `diagnosticsEnabled = true`. `currentSchemaVersion = 13`; version 5 replaced `triggerMode` with the three v5 fields, and version 7 removed `doubleTapWindow` because the window now follows the system double-click speed.

**Section sources**
- [AppSettingsModel.swift:1-200](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L200)
- [AppSettingsModel.swift:200-564](file://Kaname/Core/Pure/AppSettingsModel.swift#L200-L564)

## Architecture Overview

The overall input path is a loop that never blocks:

```mermaid
sequenceDiagram
    participant OS as "macOS Event Stream"
    participant Tap as "KeyboardMonitor tap thread"
    participant Gate as "PopupGate"
    participant Rules as "KeySwallowRules"
    participant Mail as "InputMailbox"
    participant Engine as "ShortcutEngine"
    participant Panel as "PanelSession"

    OS->>Tap: CGEvent (flagsChanged / keyDown / keyUp)
    Tap->>Tap: decode keyCode + modifiers
    alt flagsChanged and modifier swallow armed
        Tap->>Gate: menuPresent(excludingOwner:)
        Gate-->>Tap: popup present?
        alt popup present
            Tap-->>OS: pass original modifier event
        else no popup
            Tap-->>OS: consume modifier event
        end
    else regular keystroke
        Tap->>Rules: shouldSwallow(...)
        Rules-->>Tap: consume?
        Tap->>Mail: post(event)
        Mail-->>Engine: onEvent(keys, batched)
    end
    Engine->>Engine: handle / handleModifiers / handleKeyDown / handleKeyUp
    Engine->>Panel: togglePinnedPanel / rebuildPanel / navigate
    Engine->>Tap: updateComposedSwallowState(snapshot)
```

**Diagram sources**
- [KeyboardMonitor.swift:600-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L600-L755)
- [ShortcutEngine.swift:700-1150](file://Kaname/Core/Engine/ShortcutEngine.swift#L700-L1150)
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-L89)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)

## Detailed Component Analysis

### Hold-to-Trigger

Hold-to-trigger is implemented across three files: the arm timer, the modifier handler, and the swallow boundary.

When a modifier press arrives and the phase is idle or armed, `considerArming` sets `state.phase = .armed` and starts a task that sleeps for `state.settings.holdDelay` (default `0.5`). On wake, the task re-checks cancellation and that the phase is still armed before calling `activatePanel(waitingForTriggerRelease: true)`. Cancelling the press calls `cancelArm()`. Note that `holdDelay` is the delay before the panel opens, not a debounce around the modifier event itself.

`activatePanel(waitingForTriggerRelease:ignoringOwnMenu:)` opens the persistent panel and passes `waitingForTriggerRelease: true` for a hold trigger so the still-down modifier cannot narrow until released. It also calls `PopupGate.present(pid:ignoringOwnMenu:)`, skipping open unless no popup is on screen (except Kaname's own status menu). `activatePanel` is reached from the double-tap branch too, so both gestures converge on the same panel lifecycle.

Inside `handleModifiers`, the modifier is considered the trigger only when `modifierTriggerEnabled` and `triggerKey.isPressed(keyCode:modifiers:)` both hold. The trigger key is the only modifier whose press edges belong to the gesture; every other modifier narrows the panel when it is already open. The double-tap branch runs first using `DoubleTapTiming.window(systemDoubleClickInterval:)`; if it returns true, `togglePinnedPanel(waitingForTriggerRelease:pressed)` opens the panel with `waitingForTriggerRelease` reflecting whether the second click is still down.

The actual narrowing while the panel is open goes through `narrowWithHeldModifiers`. When `triggerNarrowPending` is set, the code recomputes `triggerDown` via `state.settings.triggerKey.isPressed(...)` and feeds it to `TriggerNarrowGate.decision(waitingForRelease:true, triggerKeyDown:)`. A `wait` branch returns without touching anything; `clearPending` clears the flag and resets `heldModifiers` to the empty set (so the modifier stops being lit as a prefix); `narrow` falls through to ordinary narrowing. After this gate, a lone hyper press (⌃⌥⇧⌘) is handled by `HyperEscape`, and a lone ⇧ press is ignored because it also arrives while typing capitals.

```mermaid
flowchart TD
    Start(["flagsChanged"]) --> Permission{"Secure input?"}
    Permission -->|Yes| Secure["Show notice and dismiss panel"]
    Permission -->|No| IsTrigger{"modifierTriggerEnabled<br/>&& triggerKey.isPressed?"}
    IsTrigger -->|No| PhaseSwitch{"Phase?"}
    IsTrigger -->|Yes| DT{"gesture == doubleTap?"}
    DT -->|Yes| DTProcess{"ModifierDoubleTap.process"}
    DT -->|No| PhaseSwitch
    DTProcess --> Opened{"gesture completed?"}
    Opened -->|Yes| Toggle["togglePinnedPanel(waitingForTriggerRelease:pressed)"]
    Opened -->|No| PhaseSwitch
    PhaseSwitch --> Active{"phase == active?"}
    Active -->|Yes| Narrow{"triggerNarrowPending?"}
    Narrow -->|Yes| Gate{"TriggerNarrowGate.decision"}
    Gate --> Wait["wait - ignore event"]
    Gate --> Clear["clearPending - drop flag"]
    Gate --> NarrowOrdinary["ordinary narrow"]
    Narrow -->|No| NarrowOrdinary
    Active -->|No| Armed["considerArming -> armed task"]
```

**Diagram sources**
- [ShortcutEngine.swift:700-1006](file://Kaname/Core/Engine/ShortcutEngine.swift#L700-L1006)
- [ShortcutEngine.swift:1499-1550](file://Kaname/Core/Engine/ShortcutEngine.swift#L1499-L1550)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)

**Section sources**
- [ShortcutEngine.swift:700-1150](file://Kaname/Core/Engine/ShortcutEngine.swift#L700-L1150)
- [ShortcutEngine.swift:1499-1550](file://Kaname/Core/Engine/ShortcutEngine.swift#L1499-L1550)

### Double-Tap Gesture

The double-tap path lives in `handleModifiers`. The sequence is: read modifiers, record `previous`, check secure input, compute `pressed` from `triggerKey.isPressed`, then branch on `triggerGesture == .doubleTap` using `ModifierDoubleTap.process(pressed:now:window:)` where `window` comes from `DoubleTapTiming.window(systemDoubleClickInterval:)`. On completion, `togglePinnedPanel(waitingForTriggerRelease:pressed)` opens the panel.

Crucially, `ModifierDoubleTap.process` only produces a trigger from the *second* complete press-and-release pair; the first single tap is remembered and never acted on. A typed key between modifier edges calls `cancel()`, dropping any press in progress so the chord's release does not become a first tap. This is precisely how the second tap never becomes a filter token: if the user pressed the trigger key a second time and then typed a character, `cancel()` wiped the candidate, so the character enters the filter queue normally and the first tap remains unused.

The timing tolerance is encoded entirely in `DoubleTapTiming.range` (`0.25...0.6`), derived from the system double-click interval. There is no user-facing setting for it. Because the decision is pure and depends only on the trigger key's pressed state plus the clock, tests can feed any stream of press/release edges and pin the windowing behaviour.

**Section sources**
- [CommandDoubleTap.swift:1-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L1-L79)
- [DoubleTapTiming.swift:1-20](file://Kaname/Core/Pure/DoubleTapTiming.swift#L1-L20)
- [ShortcutEngine.swift:700-900](file://Kaname/Core/Engine/ShortcutEngine.swift#L700-L900)

### Custom Hotkey Triggers and SystemHotkeyNames

Custom hotkeys are stored as three `HotkeySpec` values — `panelHotkey`, `searchHotkey`, `switchHotkey` — defaulting to ⌃⌥⌘K, ⌃⌥⌘F, and ⌃⌥⌘S. They are turned into swallow rules in `applyHotkeySwallowing`: each enabled spec produces a `SwallowRule` with `tolerant` set when the spec's modifier count is three or more. The rules only take effect while `hotkeyTriggerEnabled` and while nothing is being recorded; otherwise the combinations reach the front app, which is the pause behaviour.

The routing entry point is `perform(action:event:)` on the `.hotkey(let choice)` case, which branches to `panel` (the panel hotkey → `togglePinnedPanel`), `search` (`toggleSearch`), or `switcher` (`toggleShortcutSurface`).

Why system shortcuts that belong to the OS cannot be claimed is documented in `SystemHotkeyNames` and echoed in the troubleshooting guide. macOS decides which binding wins when another binding claims the same combination, so Kaname only reports the conflict. `SystemHotkeyNames` supplies human-readable names for the stock macOS shortcuts so the conflicts page does not show a self-referencing `"⌘M … ⌘M"` title. Because a reassigned chord is not in the table, it falls back to printing the shortcut itself — a wrong name is worse than none, and the silence is intentional.

The same file documents the naming policy in its top-level comment: only chords that can be named honestly are included, and both window and app shortcuts are included because macOS registers them as symbolic hotkeys too.

**Section sources**
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)
- [ShortcutEngine.swift:1300-1400](file://Kaname/Core/Engine/ShortcutEngine.swift#L1300-L1400)

### Capture Semantics — trigger press versus subsequent keystroke

This is the central invariant. The press that summons the panel is a **trigger**, not a filter: with hold-to-open the modifier is still physically down when the panel appears, and treating it as a held prefix would have narrowed the list before the user saw it. `PanelState.triggerNarrowPending` records that obligation, and `TriggerNarrowGate` is the one place that decides what a modifier event means while it is set.

The complementary half of the invariant is that subsequent keystrokes *do* enter the filter queue. In `narrowWithHeldModifiers` the ordinary narrowing path is reached as soon as the gate says `narrow`, and the letter characters produced by `describe` flow into the composed stroke via `KeyEventRouter` and `ChordComposition`. Meanwhile `PanelFilter` accumulates the modifier set and the letters, and `PanelState.filter` is the ordered list of tokens that replaces the old prefix narrowing. A ticked modifier contributes through `latchedModifiers` and `latchedOrder` (`LatchedTicks.toggling` and `popping`), so pressing ⌘ and then ⌥ and pressing ⌫ must drop the ⌥ — the last tick, not the one that happens to come last in ⌃⌥⇧⌘ order.

Because the held modifier never enters the filter, every menu item keeps showing its full shortcut. The row model stores `keySegments` — the chord split into glyphs so the view can emphasise the modifier the user is holding without re-parsing formatted text — and `keyLabel` joins them back. The comment in `PanelState` states the intent directly: "a ⌘ that is held is lit up in the row, not removed from it". `PanelHighlighter` lights up surviving rows' chords from `heldModifiers`. This is why holding ⌘ and seeing "Copy ⌘C" still makes sense — the ⌘ is decorative context, not a consumed filter token.

**Section sources**
- [PanelState.swift:1-203](file://Kaname/Core/Pure/PanelState.swift#L1-L203)
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)

### Key-Swallow Rules and the Boundary with the Front Application

The swallow boundary has two halves, both evaluated inside the tap callback.

**Early consumption.** `flagsChanged` is consumed only when `modifierSwallowKeyCodes.contains(keyCode)` and `!PopupGate.menuPresent()`. So a pop-up always wins: Dock's "Force Quit" requires Option held, and eating Option would break the menu instead of merely suppressing Kaname. `keyDown` and `keyUp` apply `shouldSwallow`, `shouldSwallowComposed`, and for repeats/release the `swallowedKeyPresses` bookkeeping. A repeat of a captured key is consumed even after the panel dismissed, including after the rule that captured its original press vanished; a release is consumed through `takeSwallowedKeyDown`, which clears the key so a later press is judged against the current capture rules rather than an old surface.

**Composed-stroke half.** `shouldSwallowComposed` calls `ComposedSwallow.decide(withLock { composedSwallowState }, event:)`. The snapshot the engine publishes in `publishInputState()` contains `isTestingShortcut`, `panelIsActive`, `hasLatchedModifiers`, `prefix`, `pending`, `heldModifiers`, `filter`, `runRowKey`, `copyRowKey`, `pagingPairs`, `catalogItems`, `shiftHintsActive`, and `hintRowCount`. None of these reads ever calls back into the engine synchronously — a synchronous main-actor call here is what let a wedged main thread freeze the whole keyboard. The direction of staleness (one event stale) is chosen deliberately.

The composition rules decided by `ComposedSwallow` are documented in its own file: the backspace path while composing, the panel's own navigation keys, and then `ChordComposition`. The monitor reads the same pure decision the key handler makes, which is what prevents a shortcut from being run twice.

Where the boundary sits: a swallowed event never reaches the front app at all — `emit` is called but the return value is `nil`. A passed-through event is handed forward with `Unmanaged.passUnretained(event)`. Mouse events follow the same ownership contract: the button-down is recorded so its release is swallowed too, and the dismissal is posted asynchronously because the swallow must happen first.

**Section sources**
- [KeyboardMonitor.swift:600-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L600-L755)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)

### Edge Cases

**Rapid release within the hold window.** If the trigger key is released before `holdDelay` elapses, the armed task is cancelled by `cancelArm()` and the phase returns to idle. Nothing was opened and no filter token was consumed. The `isPressed` latch in `ModifierDoubleTap` is also reset on the up edge, so a rapid tap behaves identically to the hold path with respect to state.

**Modifier-only releases while the panel is up.** When `triggerNarrowPending` is true, `TriggerNarrowGate` answers `.clearPending` on the trigger key's release and sets `triggerNarrowPending = false` and `heldModifiers = []`. The modifier therefore ceases to be lit as a prefix and no narrow is performed. If the panel is open and the modifier is *not* the trigger key, `narrowWithHeldModifiers` proceeds to ordinary narrowing — the distinction is what makes ⌘ different from ⌥ while the panel is shown.

**Conflicts with macOS dictionary/dictionary-services hotkeys.** These live in `SystemHotkeyNames.entries` — notably ⌃⌘D ("Look up in Dictionary") — and are reported as external conflicts by the cross-app scan. Kaname only reports which side won; macOS decides. The conflicts page lists both sides with a type and a likely winner. If a shortcut is marked ⚠︎, that is the signal.

**Karabiner reordering stealing the modifier.** Karabiner-Elements rewrites the keyboard below Kaname's event tap, so a rule bound to the trigger key (a `left_command` with `to_if_alone`, a Caps Lock mapping, a Hyper mapping) fires first and the panel receives only the rule's output. The recommended fix is to add `conditions: [{"type": "variable_unless", "name": "kaname_panel", "value": 1}]` to the rule so it applies only while the panel is closed. `ShortcutEngine.signalKarabiner()` writes that variable on every show and hide, gated by `karabinerPanelSignalEnabled` (default `true`). `[settings]` logs `Karabiner panel signal not sent: …` once if the write fails or the CLI is missing. See `KarabinerPanelSignal` for the full explanation.

**Popup appearing mid-hold.** While the modifier is being held and the panel is being considered, `PopupGate.menuPresent(excludingOwner:pid_t?)(excluding owner:)` returns true for any window at the popup level except the owner's own. The callback returns `nil` for the event, so the modifier never reaches the engine and the panel never opens. The one exception is Kaname's own status menu, which is still on screen while the item the user picked is being dispatched — the very menu the user asked for the panel from must not stop the app.

**Diagnostic export guidance.** Every section in `TROUBLESHOOTING.md` names the log category to look at, and points readers to **Settings → General → Diagnostics → Export diagnostics archive…**, which writes a zip attachable to a bug report. The same archive can be produced without the window by passing `KANAME_EXPORT_DIAGNOSTICS=/tmp/kaname.zip` and launching the binary. Log lines begin with timestamp, level (`V`/`D`/`I`/`W`/`E`), and a tag. The relevant tags for this surface are `tap`, `perm`, `ui`, `scan`, `inject`, and `settings`.

```mermaid
flowchart TD
    Press["Trigger modifier press"] --> Held{"Still held when panel opens?"}
    Held -->|Yes| Pending["triggerNarrowPending = true"]
    Held -->|No| Free["normal narrow"]
    Pending --> Release["trigger key released"]
    Release --> ClearFlag["clearPending: drop flag, reset heldModifiers"]
    ClearFlag --> Open["list fully open"]
    AnyModifier["Any other modifier"] --> OrdinaryNarrow["ordinary narrow"]
    Typing["Subsequent character"] --> Filter["enters filter queue"]
    Filter --> ShowChord["row shows full shortcut<br/>held modifier lit only"]
```

[No sources needed since this diagram shows conceptual workflow, not actual code structure]

**Section sources**
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-L89)
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)
- [Troubleshooting.md:1-200](file://docs/en/TROUBLESHOOTING.md#L1-L200)

## Dependency Analysis

```mermaid
graph LR
    KS["KeyboardMonitor"] --> MF["ModifierFlags"]
    KS --> KSR["KeySwallowRules"]
    KS --> PG["PopupGate"]
    KS --> CS["ComposedSwallowState"]
    CS --> CSS["ComposedSwallow"]
    SE["ShortcutEngine"] --> MDT["ModifierDoubleTap"]
    SE --> TNG["TriggerNarrowGate"]
    SE --> HT["HyperEscape"]
    SE --> LKT["LatchedTicks"]
    SE --> DTT["DoubleTapTiming"]
    SE --> ASM["AppSettingsSnapshot"]
    ASM --> TK["TriggerKey"]
    ASM --> TG["TriggerGesture"]
    ASM --> TM["TriggerMode"]
    SE --> SN["SystemHotkeyNames"]
    SE --> PS["PanelState"]
```

**Diagram sources**
- [KeyboardMonitor.swift:1-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L755)
- [ShortcutEngine.swift:1-2025](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L2025)
- [CommandDoubleTap.swift:1-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L1-L79)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [AppSettingsModel.swift:1-564](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L564)

The dependency graph has two notable properties. First, `ShortcutEngine` is the only consumer of the pure gesture types; the gesture implementations themselves have no imports beyond `Foundation` (and `ApplicationServices` / `CoreGraphics` for `PopupGate` and `AXValueReader`), which is why they can be unit-tested without instantiating the engine. Second, `KeyboardMonitor` holds the only references to the platform bridge types; it composes `KeySwallowRules` internally, which is exactly why the decision became testable after the refactor described in `KeySwallowRules`'s documentation comment — it previously lived inside the 693-line `KeyboardMonitor` class.

**Section sources**
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L200)
- [CommandDoubleTap.swift:1-20](file://Kaname/Core/Pure/CommandDoubleTap.swift#L1-L20)
- [KeySwallowRules.swift:1-50](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L50)

## Performance Considerations

Several design choices exist specifically to prevent the input path from becoming a bottleneck:

- **Dedicated thread.** The event-tap callback never waits on the main thread. A wedged main thread can delay the panel by one hop, but it cannot delay the input stream.
- **Bounded mailbox.** One `DispatchQueue.main.async` per event made the hand-over an unbounded queue: a main thread stuck for thirty seconds accumulated every keystroke and then replayed them all at once. The mailbox bounds the backlog, drops excess events, and drains in a single hop. The cost of a dropped event is a resync request from the receiver.
- **One hop per batch.** `drainScheduled` ensures a burst costs one hop instead of one per event; `emit` posts to the mailbox and only schedules a drain when one is not already in flight.
- **Character decoding disabled by default.** `needsCharacters` is false except while a surface is taking keys or a binding is being recorded. Decoding runs on the event-tap thread for every key press, so `updateDecodesKeyEvents` is called on every mutation that changes the surface state.
- **Snapshot reads.** The swallow decision reads a published `ComposedSwallowState` instead of calling into the engine. `publishInputState` is called after every mutation that touches those fields, so the tap thread's picture may be one event stale — deliberately, because a synchronous main-actor call here froze the keyboard.
- **Empty-shortcircuit.** `KeySwallowRules.isEmpty` returns true for the common case, and the cheap refusal comes first in `shouldSwallow`.
- **Batched focus rescan.** A 0.2 s debounced work item merges overlapping notifications so a Space change and the resulting deactivate/activate fire only one scan.
- **Recovery gating.** `recoveryGate` serialises re-enables so a burst of disables does not pile up attempts and burn the whole budget in one stalled second.
- **Watchdog detachment.** The watchdog pings the tap thread once per 1.5 s; if the callback did not acknowledge, the tap is detached so macOS' own timeout-disable frees the input stream, and reattached once the thread responds again.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide

| Symptom | What to check | Log category |
|---------|---------------|--------------|
| Nothing happens at all | Whether **Modifier gesture** and **Global hotkeys** are both off — that is the pause state | `[tap]` |
| Shortcuts dead after a password field | Secure input hides key events; leave the field and try again | `[perm] secure input` |
| "It worked yesterday" | Accessibility grant revoked, usually by reinstalling under a new signature | `[perm] accessibility` |
| Panel is empty / "built-in catalog" | Scan outcome and whether `noMenus` or `permissionDenied` | `[scan]` |
| A modifier press while the panel is open does something else | Karabiner rewriting below the event tap; add `variable_unless` condition for `kaname_panel` | `[settings]` |
| Chinese input does not work in the search field | Window-level monitors step back while IME is composing | `[input]` |
| A shortcut is marked ⚠︎ | Another binding claims the same combination; macOS decides the winner | `[conflict]` |
| Menu bar icon gone | `[ui]` distinguishes off-screen manager movement from the window disappearing | `[ui]` |

The recommended export path is **Settings → General → Diagnostics → Export diagnostics archive…**, which writes a zip containing daily logs (kept 7 days, 20 MB total), crash reports, the last 30 user actions, and the session sentinel. The archive can also be produced without the window by passing `KANAME_EXPORT_DIAGNOSTICS=/tmp/kaname.zip` and launching the binary. Daily logs live at `~/Library/Application Support/Kaname/logs/kaname-YYYY-MM-DD.log`; crash reports at `~/Library/Application Support/Kaname/crash/kaname-crash-<date>-<kind>.json`.

```mermaid
flowchart TD
    Problem["Something broken"] --> Archive["Export diagnostics archive"]
    Archive --> Logs["~/Library/Application Support/Kaname/logs"]
    Logs --> Categories{"Which category?"}
    Categories -->|"Nothing happens"| Tap["grep [tap]"]
    Categories -->|"Dead after password"| Perm["grep [perm]"]
    Categories -->|"Panel empty"| Scan["grep [scan]"]
    Categories -->|"Modifier does something else"| Settings["grep [settings]"]
    Categories -->|"Icon gone"| UI["grep [ui]"]
    Tap --> Attach["Attach zip to bug report"]
    Perm --> Attach
    Scan --> Attach
    Settings --> Attach
    UI --> Attach
```

**Diagram sources**
- [Troubleshooting.md:1-200](file://docs/en/TROUBLESHOOTING.md#L1-L200)

**Section sources**
- [Troubleshooting.md:1-200](file://docs/en/TROUBLESHOOTING.md#L1-L200)

## Conclusion

Kaname's trigger surface is built from four clearly separated responsibilities. The **input layer** observes raw events on a dedicated thread and applies a popup guard before any swallow decision. The **engine layer** owns session phase, arming timers, and the decision to open or narrow the panel, publishing a stable swallow snapshot back to the tap thread. The **pure state layer** — `ModifierDoubleTap`, `TriggerNarrowGate`, `KeySwallowRules`, `SwallowedKeyPresses`, `LatchedTicks`, `DoubleTapTiming`, `SystemHotkeyNames` — contains all deterministic logic and can be tested by feeding event edges and clocks. The **configuration layer** persists user intent through `AppSettingsSnapshot` with well-documented defaults and a schema-versioned migration story.

The two most important invariants — that the trigger press stays alive as a latch/tick and never enters the filter queue, and that every row therefore continues to display its full shortcut — are enforced jointly by `TriggerNarrowGate`, `PanelState.triggerNarrowPending`, `PanelState.heldModifiers`, and the segmented `keySegments` on `PanelRow`. Together with the swallow boundary defined in `KeySwallowRules` and `KeyboardMonitor`, they produce a panel that opens on a hold or a double-tap, narrows on subsequent keystrokes, and never steals a keystroke the front application expected to receive. The remaining surface area — popup interference during a hold, Karabiner rewrite order, macOS dictionary services conflicts, rapid release inside the hold window, and modifier-only releases while the panel is open — is each addressed by one of the types discussed here, and each is diagnosable through the standard diagnostics export.

[No sources needed since this section summarizes without analyzing specific files]

## Appendices

### Configuration Keys Reference

| Key | Type | Default | Meaning |
|-----|------|---------|---------|
| `triggerMode` | `TriggerMode?` | `nil` (legacy, never written) | Pre-v5 mode; migrated and dropped |
| `modifierTriggerEnabled` | `Bool` | `true` | Whether the modifier gesture is live |
| `hotkeyTriggerEnabled` | `Bool` | `true` | Whether the three global hotkeys are live |
| `triggerGesture` | `TriggerGesture` | `.hold` | `.hold` or `.doubleTap` |
| `triggerKey` | `TriggerKey` | `.rightCommand` | Physical trigger; also drives `swallowedKeyCodes` |
| `holdDelay` | `Double` | `0.5` | Seconds before a hold opens the panel |
| `panelHotkey` | `HotkeySpec?` | ⌃⌥⌘K | Panel hotkey binding |
| `searchHotkey` | `HotkeySpec?` | ⌃⌥⌘F | Search palette hotkey binding |
| `switchHotkey` | `HotkeySpec?` | ⌃⌥⌘S | Shortcut surface hotkey binding |
| `runRowKey` | `HotkeySpec?` | Space | Execute the selected row |
| `copyRowKey` | `HotkeySpec?` | Return | Copy the selected row |
| `pagingPairs` | `Set<PagingPair>` | `[.semicolonQuote]` | Punctuation keys that page |
| `karabinerPanelSignalEnabled` | `Bool` | `true` | Writes `kaname_panel` for Karabiner rules |
| `diagnosticsEnabled` | `Bool` | `true` | Writes logs to `Application Support/Kaname/logs` |

**Section sources**
- [AppSettingsModel.swift:1-200](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L200)
- [AppSettingsModel.swift:200-564](file://Kaname/Core/Pure/AppSettingsModel.swift#L200-L564)

### Public Model Reference

| Model | Location | Responsibility |
|-------|----------|----------------|
| `ModifierDoubleTap` | `CommandDoubleTap.swift` | Press/release edge machine for the double-tap gesture; produces a trigger only on the second complete pair |
| `DoubleTapTiming` | `DoubleTapTiming.swift` | Clamps system double-click interval to `0.25...0.6` |
| `TriggerNarrowGate` | `TriggerNarrowGate.swift` | `Decision.wait/clearPending/narrow` driven only by `waitingForRelease` and `triggerKeyDown` |
| `KeySwallowRules` | `KeySwallowRules.swift` | Pure `shouldSwallow` over four capture channels |
| `SwallowRule` | `KeySwallowRules.swift` | Single rule: `keyCode`, `modifiers`, `tolerant` |
| `SwallowedKeyPresses` | `KeySwallowRules.swift` | Set of swallowed key codes with `record`/`contains`/`take` |
| `SystemHotkeyNames` | `SystemHotkeyNames.swift` | Maps stock macOS `KeyChord` to human name, nil for unknown or multi-step chords |
| `AppSettingsSnapshot` | `AppSettingsModel.swift` | All persisted settings and defaults |
| `TriggerMode` / `TriggerGesture` / `TriggerKey` / `HotkeySpec` | `AppSettingsModel.swift` | Configuration primitives for triggers and hotkeys |
| `PanelState` | `PanelState.swift` | Immutable render snapshot, including `triggerNarrowPending`, `heldModifiers`, `latchedModifiers`, `latchedOrder`, `filter`, `flatRowIDs` |

**Section sources**
- [CommandDoubleTap.swift:1-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L1-L79)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)
- [AppSettingsModel.swift:1-200](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L200)
- [PanelState.swift:1-203](file://Kaname/Core/Pure/PanelState.swift#L1-L203)