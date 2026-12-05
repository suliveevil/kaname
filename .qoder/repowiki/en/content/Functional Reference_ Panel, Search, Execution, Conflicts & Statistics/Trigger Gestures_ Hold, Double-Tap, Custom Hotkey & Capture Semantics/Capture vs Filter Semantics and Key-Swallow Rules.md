# Capture vs Filter Semantics and Key-Swallow Rules

<cite>
**Referenced Files in This Document**   
- [KeyboardMonitor.swift](file://Kaname/Core/Input/KeyboardMonitor.swift)
- [KeySwallowRules.swift](file://Kaname/Core/Pure/KeySwallowRules.swift)
- [KeyEvent.swift](file://Kaname/Core/Pure/KeyEvent.swift)
- [KeyEventRouter.swift](file://Kaname/Core/Pure/KeyEventRouter.swift)
- [HyperEscape.swift](file://Kaname/Core/Pure/HyperEscape.swift)
- [ShortcutInjector.swift](file://Kaname/Core/Input/ShortcutInjector.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [KeyFormatter.swift](file://Kaname/Core/Pure/KeyFormatter.swift)
- [KeySwallowRulesTests.swift](file://Tests/KanameCoreTests/KeySwallowRulesTests.swift)
- [KeyEventRouterTests.swift](file://Tests/KanameCoreTests/KeyEventRouterTests.swift)
- [TROUBLESHOOTING.md](file://docs/en/TROUBLESHOOTING.md)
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

Kaname sits between macOS and the frontmost application as an **event tap**: it receives every keyboard press before the app does. For each keystroke it must answer one question with a binary result:

- **Consume early (swallow).** The event never reaches the app. Kaname uses the key for itself — opening the panel, navigating rows, dismissing it, or composing a chord.
- **Forward (filter pass-through).** Kaname hands the event to `KeyEventRouter`, which decides what kind of stroke it is, and eventually lets the front application handle its own shortcut when nothing claims it.

The distinction matters because the two paths have opposite consequences. A swallowed `⌘C` does not become a menu action in the front app; a forwarded `⌘C` becomes that action only if no Kaname binding matched first. Getting this wrong is invisible to the user but devastating for behaviour: a shortcut stops firing, or the front app receives a key it never asked for and types unexpected characters into the wrong field.

This document traces that boundary precisely. It starts with the swallow decision made inside the event tap, then follows a key through the router into either the panel's surface or back to the app via `ShortcutInjector`. It documents the public models involved — `KeySwallowRules`, `KeyEvent`, `KeyEventRouter`, and `HyperEscape` — and their enum cases, matching rules, and return values. Finally it provides concrete examples and troubleshooting guidance for the most common report: "Kaname eats my shortcuts".

## Project Structure

The swallow-and-forward split lives across three layers:

| Layer | Responsibility | Primary files |
|-------|----------------|---------------|
| Input pipeline | Global event tap, raw → `KeyEvent`, early swallow, mailbox hand-off | [KeyboardMonitor.swift](file://Kaname/Core/Input/KeyboardMonitor.swift) |
| Pure decision models | Swallow rule evaluation, event representation, routing, hyper/escape state, injector | [KeySwallowRules.swift](file://Kaname/Core/Pure/KeySwallowRules.swift), [KeyEvent.swift](file://Kaname/Core/Pure/KeyEvent.swift), [KeyEventRouter.swift](file://Kaname/Core/Pure/KeyEventRouter.swift), [HyperEscape.swift](file://Kaname/Core/Pure/HyperEscape.swift) |
| Engine coordination | Owns the monitor, applies hotkeys, composes strokes, restores cursor focus | [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift) |
| Application delivery | Posts synthetic key events to the intended app after restoring frontmost focus | [ShortcutInjector.swift](file://Kaname/Core/Input/ShortcutInjector.swift) |

```mermaid
graph TB
    subgraph "Input Pipeline"
        Tap["CGEvent Tap<br/>on dedicated thread"]
        Monitor["KeyboardMonitor<br/>describe + shouldSwallow + emit"]
        Mailbox["InputMailbox<br/>bounded batch"]
    end

    subgraph "Pure Decision Models"
        Rules["KeySwallowRules<br/>shouldSwallow"]
        Event["KeyEvent<br/>kind + modifiers + key"]
        Router["KeyEventRouter<br/>route + composedStroke"]
        Hyper["HyperEscape<br/>arm / releaseDismiss / clear / none"]
    end

    subgraph "Orchestration and Delivery"
        Engine["ShortcutEngine<br/>phase + prefix + pending"]
        Injector["ShortcutInjector<br/>activate + postSteps"]
    end

    Tap --> Monitor
    Monitor --> Rules
    Monitor --> Event
    Monitor --> Mailbox
    Mailbox --> Engine
    Engine --> Router
    Engine --> Hyper
    Engine --> Injector
    Injector --> App["Frontmost Application"]
```

**Diagram sources**
- [KeyboardMonitor.swift:565-620](file://Kaname/Core/Input/KeyboardMonitor.swift#L565-L620)
- [KeySwallowRules.swift:57-100](file://Kaname/Core/Pure/KeySwallowRules.swift#L57-L100)
- [KeyEvent.swift:1-20](file://Kaname/Core/Pure/KeyEvent.swift#L1-L20)
- [KeyEventRouter.swift:1-160](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L160)
- [HyperEscape.swift:1-59](file://Kaname/Core/Pure/HyperEscape.swift#L1-L59)
- [ShortcutInjector.swift:1-120](file://Kaname/Core/Input/ShortcutInjector.swift#L1-L120)

**Section sources**
- [KeyboardMonitor.swift:565-620](file://Kaname/Core/Input/KeyboardMonitor.swift#L565-L620)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [KeyEvent.swift:1-20](file://Kaname/Core/Pure/KeyEvent.swift#L1-L20)

## Core Components

### `KeyEvent`: the immutable snapshot delivered along the pipeline

`KeyEvent` is the data form the tap builds and the rest of the program reasons about. It carries only identity fields that affect routing:

| Field | Purpose | Notes |
|-------|---------|-------|
| `kind` | Distinguishes flags, key-down, key-up, interruption | Drives separate branches in `KeyboardMonitor`; only `keyDown` enters composition |
| `modifiers` | The modifier set at the instant of the event | Used by identifier channel, hotkey matching, row-key filtering, and injected replay |
| `key` | The mapped token, or `nil` for pure modifiers and exotic keys | `nil` short-circuits most panel logic except Escape, which matches on keyCode alone |
| `keyCode` | Raw virtual key code | Used for Escape detection, modifier left/right discrimination, and pressed-key accounting |
| `isRepeat` | Whether this is autorepeat | Prevents running the same row repeatedly while a key is held |
| `happenedAt` | Timestamp | Used by hyper/escape timing |
| `characters` | Typed text when available | Attached only on key-down; used for CJK paging character matching and `/` identification |

`key` can be `nil` when there is no mappable key — for example a pure modifier change or an exotic key — and routes still must handle that case without crashing.

**Section sources**
- [KeyEvent.swift:1-20](file://Kaname/Core/Pure/KeyEvent.swift#L1-L20)

### `KeySwallowRules`: the swallow decision

`KeySwallowRules` is a pure value type answering `shouldSwallow(keyCode:modifiers:characters:) -> Bool`. Its design reflects one important fact: almost every keystroke belongs to the application, so the cheap refusal path is checked first and kept extremely lightweight.

It consults four channels in order:

1. **`capturedKeyCodes`** — key codes consumed regardless of modifiers. Currently Escape.
2. **`capturedIdentifiers`** — key plus modifier pair encoded as a single `UInt32` identifier. Modifier-sensitive, so a captured plain `;` does not eat `⌥;`.
3. **`capturedCharacters`** — the exact typed character, used for paging pairs where a CJK layout produces different Unicode than the ANSI key code implies. Shift is tolerated here because one spelling of a paging key may use Shift even though the other does not.
4. **User-defined `rules`** — global hotkey specifications. Exact modifier match wins; a tolerant rule accepts any superset of the recorded modifiers. Tolerance widens only the matched key code — it does not leak across keys.

| Channel | When it wins | Modifier behaviour |
|---------|--------------|--------------------|
| capturedKeyCodes | Always, even when all other channels are empty | Ignored entirely |
| capturedIdentifiers | Exact modifier mask match | Strict |
| capturedCharacters | No modifiers other than optional Shift, and the first character matches | Shift-tolerant only |
| rules | keyCode match plus exact or tolerant modifier match | Exact or superset depending on `tolerant` |

`isEmpty` returns `true` when the user rules collection is empty, which is the common idle case. The guard against `isEmpty` exists so the Escape key-code channel is reachable even when nothing else is captured; removing it would silently disable Escape whenever the other sets were empty.

**Section sources**
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [KeySwallowRulesTests.swift:1-157](file://Tests/KanameCoreTests/KeySwallowRulesTests.swift#L1-L157)

### `KeyEventRouter` and `KeyDownAction`: the forward path decisions

When a key escapes the swallow filter, it is routed by `KeyEventRouter.route(_:in:)`. The router returns a `KeyDownAction` describing exactly what the engine should do next:

| Action | Meaning |
|--------|---------|
| `.hotkey(HotkeyChoice)` | A configured global hotkey matched — toggle the named surface |
| `.none` | Nothing to do: idle phase, repeat press, or no key token |
| `.cancelArm` | Key arrived while a trigger was arming — cancel the arm and drop the prefix |
| `.dismiss` | Escape while the panel is active |
| `.showSearch` | `/` alone while active — swap the list for the search palette |
| `.moveSelection(Int)` | Navigation moved selection by delta |
| `.page(Int)` | Page key moved page by delta |
| `.performRow(RowAction)` | Run/copy key on a non-repeating press |
| `.undoLatched` | Backspace while ticks are composed |
| `.goUpLevel` | Backspace climbing one level when no ticks remain |
| `.passThrough(item:probe:)` | This stroke *is* the shortcut: let the front app perform it |
| `.replayComposed(item:probe:)` | Stroke assembled from latched ticks — replay the composed chord |
| `.descend(probe:)` | Stroke opened a deeper prefix level |
| `.noMatch(heldModifiers:)` | Stroke matched nothing — keep ticks, narrow by physical modifiers |

The routing order mirrors exactly the inline walk the engine used before the split:

1. Hotkeys (`panelHotkey`, `searchHotkey`, `switchHotkey`) — answered in any phase, in declared load-bearing order.
2. Phase switch — `.idle` returns `.none`, `.armed` returns `.cancelArm`, `.active` enters panel ownership.
3. Panel-owned keys — Escape (keyCode-first, before the token guard), `/`, Tab, navigation, paging, row keys, backspace.
4. Chord composition fallback — resolve against the catalog.

A subtle but consequential detail: backspace returning `.action(.none)` is terminal. It must not fall through to chord composition, because there is no stroke to build and falling through would behave differently. The router comment records that this specific confusion turned a terminal backspace into a fall-through in an earlier revision.

**Section sources**
- [KeyEventRouter.swift:1-282](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L282)
- [KeyEventRouterTests.swift:1-150](file://Tests/KanameCoreTests/KeyEventRouterTests.swift#L1-L150)

### `HyperEscape`: the escape-hatch modifier machine

Karabiner-style hyper (Control + Option + Shift + Command) is treated as a single conceptual Escape. It is modelled as a small state machine:

| Outcome | Trigger | Result |
|---------|---------|--------|
| `.arm` | A lone hyper press, `armedAt` was nil | Narrow the panel to hyper entries |
| `.releaseDismiss` | Clean release with no elapsed window exceeded and no intervening key used | Dismiss the panel |
| `.clear` | Press ended but either another key was used or the window was exceeded | Clear the arm; treat hyper as ordinary narrowing |
| `.none` | No armed hyper present | No-op |

`process(modifiers:now:)` answers this based purely on whether the current modifier set equals the full four-modifier set, the timestamp of the press, and the `usedKey` flag. `noteKeyUsed()` marks that another key was pressed under hyper, which invalidates the clean-release escape. The dismiss window defaults to 1.0 second; holding hyper longer converts the gesture from "dismissive escape" into a modifier that narrows the list rather than closing it.

**Section sources**
- [HyperEscape.swift:1-59](file://Kaname/Core/Pure/HyperEscape.swift#L1-L59)

### `ShortcutInjector`: the boundary with the frontmost application

When the router decides the stroke should run in the target application, `ShortcutInjector.post(_:to:delay:)` performs the actual delivery. It is deliberately defensive because posting to whatever happens to be in front would deliver to a random window.

| Stage | Verdict outcome | Guard |
|-------|-----------------|-------|
| Steps resolution | `.emptyChord` | `InjectionPlan.steps(for:)` must produce at least one step |
| Target presence | `.targetMissing` | `NSRunningApplication(processIdentifier:)` succeeds |
| Front activation | `.targetNotFrontmost` | `waitUntilActive` times out |
| Post-wait recheck | Refusal derived from timeline mismatch | Target changed during delay |
| Step pre-check | `.targetNotFrontmost` or `.targetMissing` | Checked before each step |
| Event creation | `.eventCreationFailed` | `CGEventSource` / `CGEvent` construction fails |
| Success | `.sent` | All steps posted |

After verification, the injector posts each step with a small inter-stroke interval so the application perceives them as typed characters. Before posting it validates once more that the target is still frontmost; a multi-step chord cancelled mid-sequence stops instead of completing.

`postKey(keyCode:flags:)` creates a paired down/up event and posts it at `.cghidEventTap`. The `down` and `up` share the same flags so the key appears naturally pressed and released.

**Section sources**
- [ShortcutInjector.swift:1-223](file://Kaname/Core/Input/ShortcutInjector.swift#L1-L223)

## Architecture Overview

The complete request lifecycle for a key stroke crosses four boundaries.

```mermaid
sequenceDiagram
    participant User as "User Keyboard"
    participant Tap as "CGEvent Tap"
    participant Monitor as "KeyboardMonitor"
    participant Rules as "KeySwallowRules"
    participant Engine as "ShortcutEngine"
    participant Router as "KeyEventRouter"
    participant Injector as "ShortcutInjector"
    participant App as "Frontmost Application"

    User->>Tap: "keystroke"
    Tap->>Monitor: "handle(type:event:)"
    Monitor->>Rules: "shouldSwallow(keyCode, modifiers, characters)"
    Rules-->>Monitor: "Bool"

    alt swallow
        Monitor->>Monitor: "recordSwallowedKeyDown"
        Monitor->>Monitor: "emit(keyEvent)"
        Monitor-->>Tap: "nil (consume)"
        Monitor->>Engine: "onEvent(event) via mailbox"
        Engine->>Router: "route(event, in context)"
        Router-->>Engine: "KeyDownAction.hotkey|dismiss|moveSelection|..."
        Engine-->>Monitor: "updates to rules and panel state"
    else forward
        Monitor->>Monitor: "emit(keyEvent)"
        Monitor-->>Tap: "Unmanaged.passUnretained(event)"
        Monitor->>Engine: "onEvent(event) via mailbox"
        Engine->>Router: "route(event, in context)"
        Router-->>Engine: "KeyDownAction.passThrough|replayComposed|none"
        Engine->>Injector: "post(chord, to target)"
        Injector->>App: "CGEvent post to target app"
        Injector-->>Engine: "InjectionOutcome"
    end
```

**Diagram sources**
- [KeyboardMonitor.swift:565-620](file://Kaname/Core/Input/KeyboardMonitor.swift#L565-L620)
- [KeySwallowRules.swift:57-100](file://Kaname/Core/Pure/KeySwallowRules.swift#L57-L100)
- [KeyEventRouter.swift:80-200](file://Kaname/Core/Pure/KeyEventRouter.swift#L80-L200)
- [ShortcutInjector.swift:38-120](file://Kaname/Core/Input/ShortcutInjector.swift#L38-L120)

## Detailed Component Analysis

### Early consume branch: `KeyboardMonitor.handle(type:event:)`

Every keystroke enters `handle(type:event:)` and is dispatched by type. The swallow decision is computed inside the `keyDown` and `keyUp` cases using three independent questions combined with logical OR:

```mermaid
flowchart TD
    Start(["handle type == keyDown"]) --> Describe["describe(kind: .keyDown)<br/>keyCode + modifiers + key + characters"]
    Describe --> RepeatCheck{"repeatOfSwallowedPress?"}
    RepeatCheck -->|Yes| MarkRecorded["recordSwallowedKeyDown"]
    RepeatCheck -->|No| Swallow["shouldSwallow(...)"]
    Swallow --> Composed["shouldSwallowComposed(...)"]
    Composed --> Record{"consume?"}
    Record -->|Yes| MarkRecorded
    Record -->|No| Emit["emit(keyEvent)"]
    Emit --> ReturnNil{"consume?"}
    ReturnNil -->|Yes| Nil["return nil<br/>front app sees nothing"]
    ReturnNil -->|No| Pass["return Unmanaged.passUnretained(event)<br/>forward for normal processing"]
    MarkRecorded --> Emit
```

**Diagram sources**
- [KeyboardMonitor.swift:565-620](file://Kaname/Core/Input/KeyboardMonitor.swift#L565-L620)

Three points deserve emphasis:

1. **Repeat-of-swallowed-press.** A held key may arrive again after the capture rules have disappeared. If only the rule were consulted, the later repeat would not match and leak into the app. Tracking by physical key code solves this: the press is remembered independently of current rules.
2. **Release pairing.** The same rule applies to `keyUp`, and `takeSwallowedKeyDown(_:)` clears the stored code only for the matching release. Modifiers may change between press and release, which is why the match is by code alone.
3. **Emit always runs.** Even a swallowed event is emitted so the engine observes the input stream and updates its internal state. The difference between the two paths is the CGEvent return value, not whether the engine learns about the event.

The modifier branch for `.flagsChanged` is special: when a modifier that participates in the trigger gesture is held, its press and release are swallowed unless a popup menu such as Dock's Force Quit is currently showing. The `PopupGate.menuPresent()` check exists specifically so swallowing a modifier cannot break that menu.

**Section sources**
- [KeyboardMonitor.swift:565-755](file://Kaname/Core/Input/KeyboardMonitor.swift#L565-L755)

### The early-consume list

The following table lists the situations where a keystroke is consumed before reaching `KeyEventRouter`. Each entry comes from a distinct branch so the ordering of questions is observable.

| Situation | Where decided | Why swallowed |
|-----------|---------------|---------------|
| Modifier press/release of the trigger key | `.flagsChanged` branch in `handle` | Avoids replaying the trigger press; released immediately when a popup is visible |
| Escape | `KeySwallowRules.capturedKeyCodes` + `KeyEventRouter` keyCode-first | Must work even when Caps Lock remaps Esc to a virtual key with no character |
| Panel navigation keys while pinned | `KeySwallowRules.capturedIdentifiers` + `capturedCharacters` | Arrow, Return, Escape and paging keys belong to the surface |
| Backspace in chord mode | `KeyEventRouter.ownerKey` backspace branch | Undoes a tick or climbs a level — terminal, no chord built |
| Composed-stroke keys | `ComposedSwallowState` snapshot | Keys belonging to an in-progress chord must not reach the app while composition is live |
| Repeat of a previously swallowed press | `swallowedKeyPresses` set | Repeats and releases of consumed keys follow the original ownership |
| Outside click while surface owns pointer | Mouse branch | Click between app window and surface closes the surface |

For Escape specifically, two protections coexist. First, `KeySwallowRules` captures `KeyCode.escape` unconditionally so the panel always reacts even with zero capture state. Second, `KeyEventRouter.routeActiveKey` inspects `event.keyCode == KeyCode.escape` *before* requiring `event.key`, so a virtual keyboard remapping Caps Lock to Escape still dismisses the panel.

**Section sources**
- [KeySwallowRules.swift:69-96](file://Kaname/Core/Pure/KeySwallowRules.swift#L69-L96)
- [KeyEventRouter.swift:100-135](file://Kaname/Core/Pure/KeyEventRouter.swift#L100-L135)
- [KeyboardMonitor.swift:565-620](file://Kaname/Core/Input/KeyboardMonitor.swift#L565-L620)

### The forward boundary: `KeyEventRouter` route order

The forward path is fully deterministic and fully testable because it returns an action rather than performing side effects directly. The ordering invariant is documented inside the router:

1. **Hotkeys win in every phase.** `hotkey(settings:)` checks `panelHotkey`, then `searchHotkey`, then `switchHotkey`. Two bindings sharing a chord answer to the first declaration. When `settings.hotkeyTriggerEnabled` is false the whole branch short-circuits and returns `nil`, which makes the engine fall through — this preserves the old pause behaviour where both triggers off means nothing consumes anything.
2. **Phase gates panel ownership.** Idle keys return `.none`; armed keys return `.cancelArm`; active keys enter the panel key set.
3. **Panel-owned keys consume before composition.** Escape (keyCode-first), `/`, Tab, navigation, paging, row keys, and backspace are tested in that order. Every question is terminal.
4. **Chord resolution is last.** Only if the event survives panel ownership does it reach `composedStroke`.

Inside `composedStroke`, the outcome is split by whether the catalog returned a composed sequence:

| Catalog outcome | Result | Rationale |
|-----------------|--------|-----------|
| `.complete(composed: true)` | `.replayComposed(item:probe:)` | The tap swallowed the physical key, so the panel owes the assembled chord to the app |
| `.complete(composed: false)` | `.passThrough(item:probe:)` | The already-composed stroke *is* the shortcut and must run in the front app |
| `.descend` | `.descend(probe:)` | Deeper prefix level opened |
| `.noMatch` | `.noMatch(heldModifiers:)` | Keep ticks and narrow by physical modifiers |

**Section sources**
- [KeyEventRouter.swift:78-282](file://Kaname/Core/Pure/KeyEventRouter.swift#L78-L282)

### Cursor-return point restoration after injection

A command executed from the panel normally clicks a row and then dismisses the surface. That leaves the pointer wherever the panel placed it, while the target application has lost the user's insertion point or selection. To fix this, `ShortcutEngine` maintains a `cursorReturnPoint` scoped to a session:

```mermaid
stateDiagram-v2
    [*] --> NotTracking
    NotTracking --> Tracking : "cursorMoved(point)"
    Tracking --> Tracking : "cursor moves within same session"
    Tracking --> Restored : "session ends or cursorReturnSession changes"
    Restored --> NotTracking : "point cleared"
    Tracking --> Invalidated : "older session deferred close arrives"
    Invalidated --> Tracking : "cursorReturnSession remains newer"
```

The cursor position is adopted by the current session and restored when that session closes. A deferred dismissal from an older session must not overwrite the point adopted by a newer panel, which is why both the point and the owning `SessionToken` are tracked.

**Section sources**
- [ShortcutEngine.swift:120-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L120-L200)

### Concrete examples

#### Example 1: Holding ⌘ then pressing C

Holding Command produces a `.flagsChanged` event. Because the modifier is part of the trigger gesture, its press and release are swallowed so the trigger press is not replayed. Meanwhile, the active modifiers narrow the candidate list — `C` is filtered to entries beginning with the current modifier prefix.

When `C` arrives:

- If the held modifier is *not* registered as a global trigger, the modifier branch returns control and the key continues.
- `KeySwallowRules.shouldSwallow` evaluates: `capturedKeyCodes` usually contains Escape only, so Escape still works while the panel is open; `capturedIdentifiers` holds the panel's own keys; `capturedCharacters` covers paging characters; the user's rules cover configured global hotkeys. None match `⌘C` unless it was defined as one.
- The event is forwarded to `KeyEventRouter.route`. In `.idle` it returns `.none` and reaches the app. In `.active` it reaches `composedStroke`, which resolves against the catalog.
- A catalog hit with `composed == false` yields `.passThrough`, which becomes a synthesized CGEvent pair posted through `ShortcutInjector` after verifying the target is frontmost.
- A catalog hit with `composed == true` yields `.replayComposed`, so the assembled chord is replayed rather than the physical keys being sent unchanged.

**Section sources**
- [KeyboardMonitor.swift:565-620](file://Kaname/Core/Input/KeyboardMonitor.swift#L565-L620)
- [KeySwallowRules.swift:69-96](file://Kaname/Core/Pure/KeySwallowRules.swift#L69-L96)
- [KeyEventRouter.swift:150-200](file://Kaname/Core/Pure/KeyEventRouter.swift#L150-L200)
- [ShortcutInjector.swift:38-120](file://Kaname/Core/Input/ShortcutInjector.swift#L38-L120)

#### Example 2: Pressing Escape to close the panel

Escape takes two fast paths, in dependency order:

1. **Early in `routeActiveKey`** — `event.keyCode == KeyCode.escape` returns `.dismiss` before `event.key` is inspected. This handles virtual keyboards and Caps Lock remaps where no character token exists.
2. **Inside swallow evaluation** — Escape is always added to `capturedKeyCodes`, so `KeySwallowRules.shouldSwallow` returns `true` and the event never reaches the router at all. The combination ensures the panel responds even if something downstream forgets the Escape rule, and guarantees the application behind it does not receive a stray Escape.

If the user presses hyper (all four modifiers) instead, `HyperEscape.process` arms the gesture. A clean release within the dismiss window returns `.releaseDismiss`, which the caller converts into a dismiss. Any intervening key call `noteKeyUsed()`, converting that outcome into `.clear` so the release no longer counts as Escape.

**Section sources**
- [KeyEventRouter.swift:100-115](file://Kaname/Core/Pure/KeyEventRouter.swift#L100-L115)
- [KeySwallowRules.swift:69-96](file://Kaname/Core/Pure/KeySwallowRules.swift#L69-L96)
- [HyperEscape.swift:20-58](file://Kaname/Core/Pure/HyperEscape.swift#L20-L58)

#### Example 3: ⌘⌃⇧X landing on a row versus falling through

Assume the target app defines ⌘⌃⇧X as a native shortcut and Kaname defines no matching binding.

Sequence:

1. ⌘ press — swallowed modifier press; modifiers narrowed to Candidate Set X.
2. ⌃ press — swallowed modifier press; narrowed to Candidate Set Y.
3. ⇧ press — swallowed modifier press; narrowed to Candidate Set Z.
4. `X` press — not in `capturedKeyCodes`, not in `capturedIdentifiers`, not a paging character, not a configured rule. Forwarded to `KeyEventRouter.route`.
5. Inside `composedStroke`, `ChordComposition.resolve` finds no match and returns `.noMatch(heldModifiers:)`.
6. The router returns `.noMatch`, the engine keeps the ticks and narrows further, and the physical modifier state is handed to the app. Because no key was swallowed beyond the initial modifier presses, the frontmost application receives the final chord and performs its own shortcut.

If instead the catalog resolves to a complete item with `composed == false`, the router returns `.passThrough(item:probe:)`. The runner forwards this to `ShortcutInjector.post`, which activates the app's process, waits until it is frontmost, verifies again immediately before each step, and posts the composite chord. The `.noMatch` branch is the correct fall-through behaviour when nothing claims the combination.

**Section sources**
- [KeyEventRouter.swift:150-200](file://Kaname/Core/Pure/KeyEventRouter.swift#L150-L200)
- [ShortcutInjector.swift:38-120](file://Kaname/Core/Input/ShortcutInjector.swift#L38-L120)

### Public model reference

| Model | Kind | Members | Role |
|-------|------|---------|------|
| `KeyEventKind` | enum | `flagsChanged`, `keyDown`, `keyUp`, `interruption` | Classifies the event for the dispatcher |
| `KeyEvent` | struct | `kind`, `modifiers`, `key`, `keyCode`, `isRepeat`, `happenedAt`, `characters` | Immutable event snapshot passed across all layers |
| `SwallowRule` | struct | `keyCode`, `modifiers`, `tolerant` | One user hotkey specification |
| `KeySwallowRules` | struct | `rules`, `capturedIdentifiers`, `capturedKeyCodes`, `capturedCharacters`, `isEmpty`, `identifier(keyCode:modifiers:)`, `shouldSwallow(keyCode:modifiers:characters:)` | Evaluates the swallow decision |
| `SwallowedKeyPresses` | struct | `record`, `contains`, `take` | Tracks consumed key-downs by code so repeats and releases follow ownership |
| `KeyEventRouter` | enum | `route`, `hotkey` | Pure routing function returning `KeyDownAction` |
| `KeyDownAction` | enum | `hotkey`, `none`, `cancelArm`, `dismiss`, `showSearch`, `moveSelection`, `page`, `performRow`, `undoLatched`, `goUpLevel`, `passThrough`, `replayComposed`, `descend`, `noMatch` | Describes every meaning of a routed key |
| `HotkeyChoice` | enum | `panel`, `search`, `switcher` | Which configured surface matched |
| `RoutingContext` | struct | `phase`, `settings`, `panel`, `prefix`, `pending`, `items` | Parameter object shared by four routing functions |
| `HyperEscape` | struct | `armedAt`, `usedKey`, `dismissWindow`, `process(modifiers:now:)`, `noteKeyUsed()` | Arms on lone hyper, dismisses on clean release |
| `HyperEscape.Outcome` | enum | `arm`, `releaseDismiss`, `clear`, `none` | State transition result |

**Section sources**
- [KeyEvent.swift:1-20](file://Kaname/Core/Pure/KeyEvent.swift#L1-L20)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [KeyEventRouter.swift:1-282](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L282)
- [HyperEscape.swift:1-59](file://Kaname/Core/Pure/HyperEscape.swift#L1-L59)

## Dependency Analysis

`KeyEventRouter` depends outward only on the models below it. It must not depend on the engine's concrete state type so the router can stay pure and unit-testable without importing the orchestrator. The router consumes six inputs from the engine and returns one action; `RoutingContext` bundles them because several functions require the same six parameters together.

```mermaid
graph LR
    Engine["ShortcutEngine"] --> Router["KeyEventRouter"]
    Engine --> Hyper["HyperEscape"]
    Engine --> Injector["ShortcutInjector"]
    Router --> ChordComposition["ChordComposition"]
    Router --> HotkeyMatcher["HotkeyMatcher"]
    Router --> NavigationKey["NavigationKey"]
    Router --> PagingKeyPlan["PagingKeyPlan"]
    Router --> RowKeyRouter["RowKeyRouter"]
    Injector --> InjectionPlan["InjectionPlan"]
    Router --> RoutingContext["RoutingContext"]
    Router --> KeyEvent["KeyEvent"]
```

**Diagram sources**
- [KeyEventRouter.swift:1-282](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L282)
- [ShortcutEngine.swift:120-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L120-L200)
- [ShortcutInjector.swift:1-120](file://Kaname/Core/Input/ShortcutInjector.swift#L1-L120)

### Coupling notes

| Relationship | Type | Risk | Mitigation |
|--------------|------|------|------------|
| Router ↔ engine state | Router reads `RoutingContext` fields | Circular import if router knows engine type | Context bundles only identity fields; router stays in `Pure/` |
| Monitor ↔ engine | Monitor calls `onEvent` closure | Synchronous main-actor call would freeze input | Bounded mailbox batches and drains asynchronously |
| Inject ↔ workspace | Injector checks `NSWorkspace.frontmostApplication` | Target can leave between activation and post | Pre-step refusal checked before every step |
| Monitor ↔ settings/swallow | Monitor reads `KeySwallowRules` and `ComposedSwallowState` snapshots | Concurrent read/write races | All mutable state guarded by `withLock` |

**Section sources**
- [KeyEventRouter.swift:50-75](file://Kaname/Core/Pure/KeyEventRouter.swift#L50-L75)
- [KeyboardMonitor.swift:280-360](file://Kaname/Core/Input/KeyboardMonitor.swift#L280-L360)
- [ShortcutInjector.swift:150-223](file://Kaname/Core/Input/ShortcutInjector.swift#L150-L223)

## Performance Considerations

Two characteristics shape this subsystem's performance profile.

**The cheap refusal path dominates.** Almost every keystroke belongs to the frontmost application, so `KeySwallowRules.isEmpty` is checked first, followed by a small ordered sequence of set lookups and comparisons. None of these allocate, and the dominant structure is a `Set<UInt32>` for identifiers. This matters because the function runs once per keystroke on the event tap's dedicated thread.

**The event path avoids main-thread blocking.** The entire reason the event tap drains on its own thread and publishes into a bounded mailbox is that a synchronous hop to the main actor from the callback could stall the whole session. The current design:

| Concern | Design | Reason |
|---------|--------|--------|
| Tap callback execution | Dedicated `Thread` with its own `CFRunLoop` | Main wedges cannot block the callback |
| Engine hand-off | `InputMailbox` drained on the main queue | No synchronous call from tap thread |
| Drain scheduling | Coalesced via `drainScheduled` | Burst costs one hop, not one per event |
| Overflow protection | Dropping excess events and logging | Stalled main thread cannot accumulate unbounded history |
| Watchdog | Ping on the tap run loop, detach if unresponsive | Detects the failure that a disabled tap alone misses |
| Recovery | Scheduled on the tap run loop | A wedged main thread cannot hold a dead tap installed |
| Activation timeout | 0.5 s polling at 20 ms intervals | Short enough not to pad success latency, long enough not to spin |
| Inter-stroke gap | 40 ms | Makes multi-step chords appear typed rather than telegraphed |

The cost of activation time is deliberate: `ShortcutInjector.activate(timeout:)` is called from the runner path, and adding a fixed wait would delay a successful activation noticeably. Polling at 20 ms instead of busy-looping keeps CPU low while avoiding the extra latency that `DispatchQueue.async` introduces.

[No sources needed since this section consolidates existing implementation choices rather than analysing new files]

## Troubleshooting Guide

The question "Kaname eats my shortcuts" has four distinguishable causes. Each has a log category, a visible symptom, and a concrete check.

### Symptom matrix

| Symptom | Likely cause | Log tag | First check |
|---------|--------------|---------|-------------|
| Panel opens but the key the user expected to land nowhere does nothing | Global hotkey rule claims it | `[settings]` + `[run]` | Open Settings → Conflicts; verify which side won |
| Shortcut works outside Kaname but not while the panel is focused | Karabiner rule rewritten the key below Kaname | `[settings] Karabiner panel signal not sent` | Add `variable_unless` condition for `kaname_panel` |
| Neither Kaname nor the app gets anything | Accessibility denied or secure input | `[tap] event tap installed (accessibility granted)` and `[perm] secure input` | Check Settings → Permissions; leave the password field |
| A shortcut that should have reached the app is reported as missing | Injection target changed during activation delay | `[inject] target changed during the wait` | Reproduce with the app already in front |
| Escape does not close the panel | Tap disabled, or Escape swallowed by another tool | `[tap] disabled by the system` | Export diagnostics and inspect the status row |
| Typing a CJK paging character pages correctly in the search field but not elsewhere | Character channel not consulted outside capture scope | Log character decoding | Verify `PagingKeyPlan.characters` includes the layout glyph |

### TCC permission gaps

Two permissions gate different halves of the subsystem:

- **Accessibility** grants the ability to install and drive an event tap at the session level. Without it, `KeyboardMonitor.start()` throws `accessibilityDenied` and no keystrokes are observed. The permission is tied to the bundle signature, so ad-hoc signed rebuilds invalidate it — run `./scripts/setup_signing.sh` once to create a stable identity.
- **Input Monitoring** is required on some systems for key delivery to reach applications at all. A listener marked active in Diagnostics while nothing passes through usually indicates the grant is absent. Secure input also hides events globally; password fields, login windows and some terminals show `[perm] secure input` for this reason.

Reinstalling the app under a different signature or switching accounts can silently revoke accessibility without a visible prompt. That is what `[perm] accessibility` lines record as the "it worked yesterday" case.

**Section sources**
- [TROUBLESHOOTING.md:1-200](file://docs/en/TROUBLESHOOTING.md#L1-L200)

### Karabiner rule ordering

Karabiner-Elements rewrites the keyboard bus *below* Kaname's event tap. A Karabiner rule bound to the same key therefore fires first and delivers its rewritten result. A `left_command` rule with `to_if_alone`, a Caps Lock remap, or a Hyper mapping can intercept the press that Kaname expects to interpret.

The fix is to make the Karabiner rule conditional on the panel not being visible. `ShortcutEngine` writes the variable `kaname_panel` through `KarabinerBridge` whenever a surface is shown; add:

```
conditions: [{"type": "variable_unless", "name": "kaname_panel", "value": 1}]
```

to the relevant rule. When the write fails — CLI missing or configuration rejected — `[settings] Karabiner panel signal not sent: …` is logged once. The full JSON explanation is in the project's FAQ documentation.

**Section sources**
- [TROUBLESHOOTING.md:80-100](file://docs/en/TROUBLESHOOTING.md#L80-L100)

### Verifying behaviour with diagnostics

Diagnostics are local and never uploaded. They live under `~/Library/Application Support/Kaname/logs/`, alongside crash reports and a last-actions file. An archive can be generated without the UI:

```sh
KANAME_EXPORT_DIAGNOSTICS=/tmp/kaname.zip /Applications/Kaname.app/Contents/MacOS/Kaname
```

Filter with:

```sh
log show --last 10m --predicate 'subsystem == "com.suliveevil.kaname"'
```

The diagnostic export contains the live status of the key listener, which is the fastest confirmation that the tap is active. Combine it with the keyword table from the troubleshooting guide to identify whether the failure originates in tap installation, permission checking, scanning, or injection.

For a shortcut that appears to disappear while the panel is open, confirm the following in order:

1. Tap status row says active. If not, grant Accessibility (and Input Monitoring if needed).
2. No Karabiner rule intercepts the modified key while the panel is shown.
3. The key is not listed among Kaname's own hotkeys — check Settings → Conflicts.
4. If the panel is active, the key was evaluated as a panel-owned key before reaching chord resolution.
5. If the key reached chord resolution, confirm the catalog contains a match and whether it resolved as composed or pass-through.
6. If the runner reached injection, verify the target was still frontmost after the activation delay.

```mermaid
flowchart TD
    Symptom["Shortcut claimed eaten"] --> Q1{"Is the tap status<br/>active in Diagnostics?"}
    Q1 -->|No| FixPerm["Grant Accessibility and/or Input Monitoring"]
    Q1 -->|Yes| Q2{"Any Karabiner rule<br/>for this key?"}
    Q2 -->|Yes| FixKb["Add variable_unless kaname_panel"]
    Q2 -->|No| Q3{"Does a Kaname hotkey claim it?"}
    Q3 -->|Yes| FixBinding["Remove or reorder the conflicting binding"]
    Q3 -->|No| Q4{"Was the panel active?"}
    Q4 -->|Yes| Q5{"Was the key consumed<br/>as panel-owned?"}
    Q5 -->|Yes| InspectCapture["Inspect capturedIdentifiers and capturedKeyCodes"]
    Q5 -->|No| Q6{"Did chord composition<br/>resolve?"}
    Q6 -->|No| Fallthrough["Expected: event falls through to the app"]
    Q6 -->|Yes| Q7{"resolved.composed?"}
    Q7 -->|Yes| Replay["Runner replays composed chord"]
    Q7 -->|No| PassThrough["Runner asks app to perform the shortcut"]
    Q4 -->|No| Fallthrough
```

**Diagram sources**
- [KeyboardMonitor.swift:565-620](file://Kaname/Core/Input/KeyboardMonitor.swift#L565-L620)
- [KeyEventRouter.swift:80-200](file://Kaname/Core/Pure/KeyEventRouter.swift#L80-L200)
- [ShortcutInjector.swift:38-120](file://Kaname/Core/Input/ShortcutInjector.swift#L38-L120)
- [TROUBLESHOOTING.md:1-200](file://docs/en/TROUBLESHOOTING.md#L1-L200)

**Section sources**
- [TROUBLESHOOTING.md:1-200](file://docs/en/TROUBLESHOOTING.md#L1-L200)
- [KeyEventRouter.swift:80-200](file://Kaname/Core/Pure/KeyEventRouter.swift#L80-L200)
- [ShortcutInjector.swift:38-120](file://Kaname/Core/Input/ShortcutInjector.swift#L38-L120)

## Conclusion

The capture-versus-filter boundary is the smallest and most critical decision in the keystroke pipeline. Everything else — panel display, catalog ranking, cursor restoration, conflict reporting — depends on getting this one Boolean right.

The design separates that Boolean cleanly from everything else:

- **Early consumption** happens in `KeyboardMonitor` against four channels in `KeySwallowRules` and a few direct branches for Escape, modifier presses, and mouse interaction. A swallowed event is still emitted to the engine, but `nil` is returned so the app never sees it.
- **Forwarding** sends the `KeyEvent` through the bounded mailbox into `KeyEventRouter`, whose return value describes intent without performing it. The router is pure, serializes exactly the old inline order, and returns explicit actions rather than implicit side effects.
- **The app boundary** is `ShortcutInjector`, which verifies the target process, activates it, polls until it is frontmost, rechecks immediately before every step, and posts paired down/up events. Failure is reported as a specific `InjectionOutcome` instead of being mistaken for a silent no-op.
- **Cursor restoration** is tracked per session so a later panel or search palette does not clobber a newer owner's restoration point.

Concrete expectations are now expressible as data: `capturedKeyCodes = [escape]` means Escape is always swallowed; `capturedIdentifiers` excludes the modifier-specific spellings the panel does not own; a tolerant rule widens only its own key; backspace in chord mode is terminal and never builds a stroke; and an unmatched composed stroke produces `.noMatch(heldModifiers:)` so the application performs its own shortcut.

For users, the actionable distinctions are: deny Accessibility and nothing is observed; Karabiner rules fire below Kaname unless guarded by `kaname_panel`; a global hotkey claiming a chord prevents the front app from seeing it; and diagnostics status plus conflict inspection separate genuine bugs from expectation mismatches.

[No sources needed since this section summarizes findings without introducing new implementation analysis]