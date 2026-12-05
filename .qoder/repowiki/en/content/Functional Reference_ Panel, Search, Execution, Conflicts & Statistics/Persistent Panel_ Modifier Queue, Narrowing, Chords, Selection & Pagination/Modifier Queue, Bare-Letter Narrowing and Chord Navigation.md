# Modifier Queue, Bare-Letter Narrowing and Chord Navigation

<cite>
**Referenced Files in This Document**   
- [PanelFilter.swift](file://Kaname/Core/Pure/PanelFilter.swift)
- [PanelState.swift](file://Kaname/Core/Pure/PanelState.swift)
- [ModifierTapTracker.swift](file://Kaname/Core/Pure/ModifierTapTracker.swift)
- [LatchedTicks.swift](file://Kaname/Core/Pure/LatchedTicks.swift)
- [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift)
- [ChordComposition.swift](file://Kaname/Core/Pure/ChordComposition.swift)
- [FilterChordCompletion.swift](file://Kaname/Core/Pure/FilterChordCompletion.swift)
- [KeySwallowRules.swift](file://Kaname/Core/Pure/KeySwallowRules.swift)
- [SystemHotkeyNames.swift](file://Kaname/Core/Pure/SystemHotkeyNames.swift)
- [CommandDoubleTap.swift](file://Kaname/Core/Pure/CommandDoubleTap.swift)
- [EnginePhase.swift](file://Kaname/Core/Pure/EnginePhase.swift)
- [PanelFilterPlan.swift](file://Kaname/Core/Pure/PanelFilterPlan.swift)
- [TriggerNarrowGate.swift](file://Kaname/Core/Pure/TriggerNarrowGate.swift)
- [PendingModifiers.swift](file://Kaname/Core/Pure/PendingModifiers.swift)
- [NavigationKey.swift](file://Kaname/Core/Pure/NavigationKey.swift)
- [SearchKeyRouter.swift](file://Kaname/Core/Pure/SearchKeyRouter.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [PanelSession.swift](file://Kaname/Core/Engine/PanelSession.swift)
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

The Kaname panel is driven by one consistent idea: every keystroke first becomes a *token*, and the current token queue is the single source of truth for narrowing, navigation and chord completion. A modifier press does not immediately redraw the list; it adds or removes a modifier token at its correct position. A non-modifier press adds a lowercase letter token only when the panel already has a meaningful filter. Backspace always undoes the last decision, whether that decision was a latched modifier tick or a typed letter.

Two parallel input histories coexist without confusing each other:

- The **filter token queue** records what the user typed into the panel — `⌃ ⌘ f i`, for example — and drives substring matching against row titles through a must-match-all policy.
- The **chord composition history** records where the current stroke leaves off inside a multi-step menu path — a `breadcrumb` of chords such as `⌘K`, then `⌘K ⌘C`.

This document explains both together, because the same physical key can either append a token to the queue or descend into a chorded submenu depending on what the queue currently says and whether the resulting probe matches an exact shortcut rather than merely some of its children.

## Project Structure

The relevant code lives in two layers:

| Layer | Responsibility | Representative files |
|---|---|---|
| Pure model layer | Value types that can be unit-tested in isolation | `PanelFilter`, `KeyChord`, `ChordComposition`, `LatchedTicks`, `ModifierTapTracker` |
| Engine wiring layer | Stateful coordination, phase routing, scanning and rebuilding | `PanelSession`, `CatalogCoordinator`, `PanelFilterPlan`, `TriggerNarrowGate` |

```mermaid
graph TB
    PanelFilter["PanelFilter<br/>ordered token queue"]
    PendingModifiers["PendingModifiers<br/>held plus latched"]
    LatchedTicks["LatchedTicks<br/>set with undo order"]
    ModifierTapTracker["ModifierTapTracker<br/>tap-versus-hold detector"]
    PanelFilterPlan["PanelFilterPlan<br/>append-or-pop decision"]
    TriggerNarrowGate["TriggerNarrowGate<br/>trigger release gate"]
    ChordComposition["ChordComposition<br/>one-level chord resolution"]
    FilterChordCompletion["FilterChordCompletion<br/>single-row auto-run"]
    KeySwallowRules["KeySwallowRules<br/>swallow-or-pass gate"]
    SystemHotkeyNames["SystemHotkeyNames<br/>stock shortcut names"]
    CommandDoubleTap["CommandDoubleTap<br/>double-tap pinning"]
    CatalogCoordinator["CatalogCoordinator<br/>scan and publish"]
    PanelSession["PanelSession<br/>rebuild and run"]

    ModifierTapTracker --> LatchedTicks
    LatchedTicks --> PendingModifiers
    PanelFilterPlan --> PanelFilter
    TriggerNarrowGate --> PanelFilterPlan
    PendingModifiers --> ChordComposition
    ChordComposition --> FilterChordCompletion
    PanelFilter --> FilterChordCompletion
    KeySwallowRules --> ChordComposition
    SystemHotkeyNames --> ChordComposition
    CommandDoubleTap --> PanelSession
    CatalogCoordinator --> PanelSession
    PanelFilter --> PanelSession
```

**Diagram sources** 
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [PanelFilterPlan.swift:1-75](file://Kaname/Core/Pure/PanelFilterPlan.swift#L1-L75)
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)
- [PendingModifiers.swift:1-41](file://Kaname/Core/Pure/PendingModifiers.swift#L1-L41)
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)
- [CommandDoubleTap.swift:1-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L1-L79)
- [PanelSession.swift:1-100](file://Kaname/Core/Engine/PanelSession.swift#L1-L100)
- [CatalogCoordinator.swift:1-50](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L50)

**Section sources**
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [PanelState.swift:1-200](file://Kaname/Core/Pure/PanelState.swift#L1-L200)

## Core Components

### Token accumulation and the ordered queue

A `PanelFilter` holds a plain array of tokens. Each token is either a `modifier(ModifierSet)` or a `letter(Character)`. Order is preserved, because Backspace must remove precisely the last added thing — not necessarily the last modifier according to macOS's own sort order.

The public shape matters more than the storage details:

| Property or method | Type | Behaviour |
|---|---|---|
| `tokens` | `[Token]` | Private array; order is guaranteed, duplicates are allowed so the user can toggle the same modifier again |
| `isEmpty` | `Bool` | True when no token has been appended |
| `modifiers` | `ModifierSet` | Union of every modifier token, used as the actual narrowing dimension |
| `letters` | `[Character]` | Lowercase letters in queue order |
| `query` | `String` | Modifier glyphs and lowercased letters joined with spaces, for example `"⌃ f"` |
| `toggleModifier(_:)` | `mutating` | Removes an existing modifier token wherever it sits, otherwise appends it |
| `appendLetter(_:)` | `mutating` | Lowercases, normalizes to a single character and appends |
| `popLastToken()` | `mutating` → `Token?` | Pops the trailing token and returns it |
| `clear()` | `mutating` | Empties the whole queue |

The ordering rule implemented by `toggleModifier(_:)` is deliberate: pressing a modifier that is already in the queue removes it from its recorded position instead of moving it to the tail. That keeps `⌥ F` visually and logically intact while toggling Control.

The `query` string is what ultimately enters the search corpus, but `matchingIDs(filter:corpus:)` uses the entire `PanelFilter` as an opaque handle, so the query format cannot drift between the filter plan and the search implementation.

The trigger press that opened the panel is itself a modifier token. Until its release edge arrives, the trigger narrow gate treats any further modifier change as part of opening the overlay rather than as filter input. That is why `PanelState.triggerNarrowPending` exists alongside `PanelFilter`.

**Section sources**
- [PanelFilter.swift:9-76](file://Kaname/Core/Pure/PanelFilter.swift#L9-L76)
- [PanelState.swift:60-110](file://Kaname/Core/Pure/PanelState.swift#L60-L110)
- [PanelFilterPlan.swift:34-52](file://Kaname/Core/Pure/PanelFilterPlan.swift#L34-L52)

### Modifier recording through the latch

`ModifierTapTracker` observes pressed-and-released modifier edges and distinguishes three cases:

| Input pattern | Result | Why |
|---|---|---|
| Quick release with nothing else held during the press | One tap returning the full modifier set | Emacs-style ticking |
| Release after another key was pressed | No tap | The modifier became half of a shortcut |
| Press released slower than the configured window | No tap | Treated as a continuing hold |
| Press observed while something was already down | Combined press record | Two separate modifier events count as one tap |

The crucial detail is that `pressed`, `consumedByKeyPress` and `startedAt` survive until the release branch reads them and resets the tracker. If those fields were cleared on the initial press edge, a modifier used together with a subsequent key would still be reported as a tap on its own release, which breaks the shortcircuit.

`LatchedTicks` owns the persistent side of a tap. It maintains both a `ModifierSet` and the insertion order as `[ModifierSet]`, because a set cannot answer "which one came last". Its two operations are:

| Operation | Returns | Semantics |
|---|---|---|
| `toggling(_:latched:order:)` | `(ModifierSet, [ModifierSet])` | Removes and unsets a tick if present, otherwise appends and sets it |
| `popping(latched:order:)` | `(ModifierSet, [ModifierSet])?` | Undoes the final tick; `nil` means there was nothing consumed |

`Popping` intentionally returns `nil` on an empty history, so `Backspace` can fall through to its second meaning — navigating up a chord breadcrumb — only after confirming that no latched tick was removed.

`PendingModifiers` keeps the two input channels separate:

| Field | Lifetime | Role |
|---|---|---|
| `held` | Transient across `flagsChanged` events | Physically down right now |
| `latched` | Sticky through the current sequence | Tapped or title-bar-chipped, cleared on sequence completion |
| `union` | Derived | Physical modifiers plus sticky ticks |
| `effective` | Derived | Narrowing and highlighting; a lone held Shift is excluded because capitalisation is not a filtering dimension |

`ComposedSwallow` is not part of this repository snapshot, but its role here is defined by `ChordComposition`: a composed stroke whose outcome is anything other than `.noMatch` must be swallowed so the front application does not also receive the bare physical event.

| Configuration element | Kind | Default or origin | Notes |
|---|---|---|---|
| Tap timing window | `TimeInterval` supplied to `ModifierTapTracker.flagsChanged(now:window:)` | Defined by caller | Determines quick-release tapping |
| Tick order | `[ModifierSet]` owned by `LatchedTicks` | Empty until first tap | Backs `Backspace` undo |
| Effective narrow set | `ModifierSet` computed by `PendingModifiers.effective` | Empty | Excludes a lone held Shift |
| Trigger press flag | `PanelState.triggerNarrowPending` | False | Prevents the summoning modifier from becoming filter text |

**Section sources**
- [ModifierTapTracker.swift:7-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L7-L77)
- [LatchedTicks.swift:7-45](file://Kaname/Core/Pure/LatchedTicks.swift#L7-L45)
- [PendingModifiers.swift:7-41](file://Kaname/Core/Pure/PendingModifiers.swift#L7-L41)
- [PanelState.swift:88-96](file://Kaname/Core/Pure/PanelState.swift#L88-L96)

### Backspace semantics

`PanelFilter.popLastToken()` performs exactly one operation: it removes the array's final element and returns the discarded token as an optional. The engine decides afterwards how to interpret the returned token and whether `Backspace` should instead walk back one breadcrumb level.

Because the return type is optional, `nil` signals "the queue had nothing to discard". Callers that combine latched-tick undo with chord backtrack must test for `nil` before consuming a Backspace, otherwise a session that ended with an empty filter could appear to have successfully navigated away even though no state changed.

The documented behaviour is precise: `⌫` removes whatever the user most recently introduced. If the last token is a letter, it disappears from the filter and the remaining letters keep their must-match-all relationship. If the last token is a modifier, the corresponding modifier chip is unticked instead.

| Previous state | Backspace action | Resulting state |
|---|---|---|
| `⌃ F` | Pop last token | `⌃` remains; the `F` substring filter is gone |
| `⌃` | Pop last token | Empty queue; the list returns to its unnarrowed form |
| Ticked `⌥`, none left in queue | Undo last tick | `⌥` comes out of the latch |
| Sequence already finished, no tokens | Fall through to chord backtrack | Moves up one level, or closes the panel if there is no parent |

**Section sources**
- [PanelFilter.swift:63-71](file://Kaname/Core/Pure/PanelFilter.swift#L63-L71)
- [LatchedTicks.swift:32-45](file://Kaname/Core/Pure/LatchedTicks.swift#L32-L45)
- [PanelState.swift:88-96](file://Kaname/Core/Pure/PanelState.swift#L88-L96)

### Bare-letter narrowing

Single non-modifier characters become substring filters against row title text. The filter is applied as many independent terms joined by spaces, and every term must match. There is no partial-term OR expansion: appending a letter tightens the result instead of widening it.

For example:

| Queue | Meaning | Narrowing effect |
|---|---|---|
| `(empty)` | No filter | Full catalogue view |
| `⌘ F` | Hold Command and press F once | Every row whose cleaned title contains `F`, plus rows matching the `⌘F` chord |
| `⌘ F i` | Command+F, then `i` | Rows whose title contains both `F` and `i`, plus rows matching `⌘FI` |
| `i f` | `i` then `f` | Rows containing both, in any order within the title |

The lowercased `query` string is produced by mapping each token: modifier sets through `KeyFormatter.symbol(for:)` and letters through `.lowercased()`, separated by single spaces. The search corpus interprets the joined string as several space-delimited requirements, so modifier glyphs and subsequent letters compose the same way a multi-word search does.

`PanelFilterPlan.decision(for:filter:phase:shiftHintActive:triggerPending:triggerKey:)` is the entry point that turns a raw `KeyEvent` into `append`, `popToken` or `none`. Its guard order reflects priority:

1. Ignore unless the engine is in the active phase.
2. Ignore while the Shift hint layer is active.
3. Ignore while the panel is still waiting for its trigger key to release.
4. Ignore if the physical key is one of the configured trigger key codes.
5. Return `popToken` on `Delete` when the filter is already non-empty.
6. Reject a letter entirely unless the filter already contains something.
7. Reject repeated keys and any key that does not decode to a single lowercase `a`–`z` character.
8. Reject any key carrying modifiers other than a standalone Shift, because a modifier-carrying character is chord input.

`PanelFilterPlan.letter(for:)` is narrower than the general decision. It accepts only a raw character in the ASCII letter range with no modifiers except Shift. This distinction matters: `⌥⌘M` must never disappear from the host application as panel query text, even though its letters would otherwise satisfy a literal character check.

```mermaid
flowchart TD
    Event["KeyEvent"] --> PhaseCheck["Engine phase active"]
    PhaseCheck --> HintCheck["Shift hint inactive"]
    HintCheck --> TriggerPending{"Still waiting for trigger release?"}
    TriggerPending -->|Yes| NoAppend["Do not append a letter"]
    TriggerPending -->|No| TriggerKey{"Physical key equals trigger key code?"}
    TriggerKey -->|Yes| NoAppend
    TriggerKey -->|No| Delete{"Delete key and queue non-empty?"}
    Delete -->|Yes| Pop["Pop last token"]
    Delete -->|No| FilterEmpty{"Filter empty?"}
    FilterEmpty -->|Yes| NoAppend
    FilterEmpty -->|No| Repeat{"Key repeat or not a single lowercase letter?"}
    Repeat -->|Yes| NoAppend
    Repeat -->|No| Append["Append lowercase letter token"]
```

**Diagram sources**
- [PanelFilterPlan.swift:34-75](file://Kaname/Core/Pure/PanelFilterPlan.swift#L34-L75)
- [PanelFilter.swift:9-76](file://Kaname/Core/Pure/PanelFilter.swift#L9-L76)

**Section sources**
- [PanelFilterPlan.swift:1-75](file://Kaname/Core/Pure/PanelFilterPlan.swift#L1-L75)
- [PanelFilter.swift:38-61](file://Kaname/Core/Pure/PanelFilter.swift#L38-L61)

### Chord navigation

A `KeyChord` represents a sequence of steps, where each step may be modifier-only or a modifier plus a completed key token. A chord of length greater than one is a breadcrumb: the first element is the menu level, and later elements describe deeper levels.

| Concept | Type | Role |
|---|---|---|
| One-level chord | `KeyChord` | Can represent a complete shortcut or an open prefix |
| Step | `KeyStep` | Modifiers, optional completing key and layout alternates |
| History | `ChordComposition.Resolution.probe` | The assembled stroke built from the prefix and pending modifiers |
| Outcome | `ChordComposition.Outcome` | Complete, descend or no match |
| Composition mode | `ChordComposition.Resolution.composed` | Whether any modifier came from the latched channel |
| Decision helper | `ChordComposition.shouldSwallow` | Consumes the event only when physically combined with panel-provided modifiers |

`ChordComposition.resolve(prefix:physical:pending:key:in:)` answers what the latest key means relative to the current breadcrumb. It computes the stroke by unioning the event's physical modifiers with the pending latched set, probes the catalog for descendants, and classifies the result:

- An exact `BindingItem` → `.complete(item)`.
- One or more descendants under the same probe → `.descend`.
- Nothing reachable → `.noMatch`.

A descending stroke must also decide whether the underlying physical event reaches the front application. If the latched channel contributed a modifier that is not physically held, the panel supplied part of the stroke and therefore must consume it — letting the key through would execute the shortcut twice. If the user simply pressed `⌥⌘C` naturally, the event passes through untouched.

Enter completes the current chord. When it produces a completed item whose action plan reports `.run`, the engine executes it directly. Backspace is more nuanced: it first tries to pop a latched tick; if nothing was popped, it pops one level from the chord breadcrumb, or clears the panel if there is no parent page.

`FilterChordCompletion.rowID(filter:items:remainingRowIDs:remainingRowCount:)` implements the special case in which a queue spelling one-stroke chord is actually a request to run a command rather than enter submenu navigation. Its gates are strict:

| Gate | Purpose |
|---|---|
| Exactly one surviving row overall and one on the drawn page | Guarantees an unambiguous address |
| Queue non-empty | A bare query never runs anything |
| Exactly one letter | `⌥ ⌘ h h` is still filtering |
| At least one modifier | A bare letter is search, not a chord |
| Row is enabled | Disabled rows have no chord run path |
| Chord relation is exact | A longer prefix is still a breadcrumb, not completion |
| Restricted-action policy allows run | A read-only system action stays readonly |

If all of these agree, the engine can skip the extra activation path normally taken by clicking a row.

```mermaid
sequenceDiagram
    participant User as "User"
    participant Router as "Key router"
    participant Filter as "PanelFilterPlan"
    participant Compose as "ChordComposition"
    participant Run as "Action runner"

    User->>Router: Physical key press
    Router->>Filter: Decide append or pop
    alt Appendable letter
        Filter-->>Router: Append token to queue
    else Backspace
        Filter-->>Router: Pop last token
    end
    Router->>Compose: Resolve prefix, physical modifiers, pending latched, key
    Compose->>Compose: Probe descendant count
    alt Exact match with runnable action
        Compose-->>Router: Complete
        Router->>Run: Execute BindingItem
    else Descendant available
        Compose-->>Router: Descend into next breadcrumb level
    else No match
        Compose-->>Router: Pass through unless composition requires swallow
    end
```

**Diagram sources**
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)
- [PanelFilterPlan.swift:34-75](file://Kaname/Core/Pure/PanelFilterPlan.swift#L34-L75)
- [BindingItem.swift:16-70](file://Kaname/Core/Pure/BindingItem.swift#L16-L70)

**Section sources**
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)
- [KeyChord.swift:120-200](file://Kaname/Core/Pure/KeyChord.swift#L120-L200)
- [BindingItem.swift:16-70](file://Kaname/Core/Pure/BindingItem.swift#L16-L70)

### Trigger gesture configuration

The trigger mechanism combines three small pieces:

| Piece | Role |
|---|---|
| `TriggerKey` | Selects the physical key(s), including distinguishing left from right modifier keys |
| `TriggerMode` | Decides how long the trigger must be held before arming the panel |
| `TriggerGesture` | Describes the gesture accepted for opening the panel |

The trigger's time budget is governed by `CommandDoubleTap.process(pressed:now:window:)`, which tracks only the gap between taps. Its state machine works as follows:

| Event | Current state transition | Output |
|---|---|---|
| Press begins while another press is awaiting | Begin second tap candidate | `false` |
| Press begins after the double-tap window expired | Forget earlier press; start fresh first tap | `false` |
| Release ends a second tap | Clear candidate state and report double-tap | `true` |
| Release ends a single press with a stored previous tap end | Record as first tap, wait for window | `false` |
| Typed key observed | Cancel candidate tracking | — |

`DoubleTapTiming` supplies the cap referenced by the comment in the type. Only the inter-tap interval participates in the decision; holding the trigger key on the second tap still counts when it releases.

The stock shortcuts macOS itself exposes are named through `SystemHotkeyNames`. The data table maps a `ModifierSet` and a `KeyToken` to English and Chinese labels, and is intentionally restricted to assignments a stock Mac ships with. A user reassignment or a custom third-party binding does not get a false name; the caller falls back to printing the shortcut itself.

| Category | Examples covered by the naming table | Lookup rule |
|---|---|---|
| Spotlight and input | Command Space, Control Space, Control-Command Space | Single step, matching modifiers and key |
| Mission Control and Spaces | Control arrow keys | Single step, Control plus direction |
| Screenshots | Command-Shift 3–6 and clipboard variants | Exact modifier-mask and numeric key |
| Session control | Control-Command Q, Command-Shift Q | Exact combination |
| Apps and windows | Command Tab, Command Grave, Command M | Exact combination |
| Menus and focus | Command-/ , Control-Command D, Control F2/F3/F8 | Exact combination |

`SystemHotkeyNames.name(for:language:)` guards on `chord.steps.count == 1`, so a genuine breadcrumb like `⌘K ⌘S` never receives the label of an unrelated single press.

| Configuration element | Source | Effect |
|---|---|---|
| Double-tap gap limit | `DoubleTapTiming` | Caps how far apart two clean taps can be |
| Trigger key identity | `TriggerKey` | Chooses left vs right modifier and physical code set |
| Trigger mode | `TriggerMode` | Controls armed versus immediate activation |
| Stock shortcut display name | `SystemHotkeyNames` | Human-readable label when the chord is a system assignment |

**Section sources**
- [CommandDoubleTap.swift:1-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L1-L79)
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)
- [EnginePhase.swift:1-16](file://Kaname/Core/Pure/EnginePhase.swift#L1-L16)

### Swallow rules

`KeySwallowRules` is the value-type boundary between the global hotkey world and the panel's captured surface. It evaluates four channels in priority order:

| Channel | Storage | Scope | Example use |
|---|---|---|---|
| Global hotkeys | `[SwallowRule]` | Configured `keyCode` and `ModifierSet` | A user-defined shortcut belonging to Kaname |
| Captured identifiers | `Set<UInt32>` | Key code and modifier mask packed into a 32-bit value | Arrow keys and Enter while pinned |
| Captured key codes | `Set<UInt16>` | Code only | Escape regardless of modifiers |
| Captured characters | `Set<Character>` | Normalised character, allowing Shift | Paging pairs in CJK layouts |

`identifier(keyCode:modifiers:)` packs the low byte as the modifier mask and shifts the key code into the upper bits. This lets different modifier spellings of the same ANSI key collide on the identifier only when the caller intends them to be equivalent; the caller is responsible for applying the same packing before querying.

The escape hatch is important: `shouldSwallow` first checks `capturedKeyCodes` outside the `isEmpty` guard. Leaving it inside would silently disable Escape whenever the rest of the capture set is empty, because the guard returns `false` early.

A swallowed key-down is tracked separately in `SwallowedKeyPresses`. It records physical key codes so a simultaneous held pair can be released without leaking either auto-repeat or key-up event through the surface's capture rules once the panel has closed.

| Decision | Condition | Result |
|---|---|---|
| Immediate refusal | All four channels empty | Event continues to the front application |
| Force capture | Physical key code listed | Always consumed |
| Identifier match | Equal packed key plus modifiers | Consumed |
| Character match | No modifiers other than optional Shift | Consumed |
| Hotkey rule match | Exact code, or tolerant superset | Consumed |

**Section sources**
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)

## Architecture Overview

```mermaid
flowchart LR
    KeyEvent["Raw keyboard event"] --> Routing["PanelFilterPlan.decision"]
    KeyEvent --> Phasing["EnginePhase"]
    KeyEvent --> Triggers["TriggerNarrowGate"]
    KeyEvent --> Modifiers["ModifierTapTracker"]
    Modifiers --> Latch["LatchedTicks"]
    Latch --> Pending["PendingModifiers.latched"]
    Pending --> ChordRes["ChordComposition.resolve"]
    ChordRes --> Completion["FilterChordCompletion.rowID"]
    Routing --> FilterQueue["PanelFilter.queue"]
    FilterQueue --> Rebuild["PanelSession.rebuildPanel"]
    ChordRes --> Swallow["KeySwallowRules"]
    Rebuild --> Render["PanelState snapshot"]
    Completion --> Rebuild
    Pending --> Render
    ChordRes --> Render
```

**Diagram sources**
- [PanelFilterPlan.swift:34-75](file://Kaname/Core/Pure/PanelFilterPlan.swift#L34-L75)
- [ModifierTapTracker.swift:35-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L35-L77)
- [LatchedTicks.swift:11-45](file://Kaname/Core/Pure/LatchedTicks.swift#L11-L45)
- [PendingModifiers.swift:25-41](file://Kaname/Core/Pure/PendingModifiers.swift#L25-L41)
- [ChordComposition.swift:38-72](file://Kaname/Core/Pure/ChordComposition.swift#L38-L72)
- [FilterChordCompletion.swift:53-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L53-L82)
- [PanelSession.swift:1-50](file://Kaname/Core/Engine/PanelSession.swift#L1-L50)

## Detailed Component Analysis

### Token accumulation end-to-end

The intended flow is:

1. A `flagsChanged` event feeds `ModifierTapTracker.flagsChanged(_:previous:now:window:)`.
2. On a qualifying quick release, the tracker returns the modifier set that should be ticked.
3. `LatchedTicks.toggling(_:latched:order:)` updates both the retained set and its undo order.
4. `PendingModifiers.latched` reflects the new sticky state.
5. The incoming event may also feed `PanelFilterPlan.decision(for:...)`; if it yields a letter, `PanelFilter.appendLetter(_:)` grows the token array.
6. The engine observes `PanelState.filter` and calls `PanelSession.rebuildPanel()`.
7. `PanelFilter.query` becomes the search corpus probe.

```mermaid
sequenceDiagram
    participant Monitor as "Keyboard monitor"
    participant Tracker as "ModifierTapTracker"
    participant Latch as "LatchedTicks"
    participant Pending as "PendingModifiers"
    participant Plan as "PanelFilterPlan"
    participant Filter as "PanelFilter"
    participant State as "PanelState"
    participant Session as "PanelSession"

    Monitor->>Tracker: flagsChanged(modifiers, previous, now, window)
    Tracker-->>Monitor: ModifierSet on qualifying tap
    Monitor->>Latch: toggling(tapped, latched, order)
    Latch-->>Monitor: Updated set and undo order
    Monitor->>Pending: Assign updated latched
    Monitor->>Plan: decision(event, filter, phase, hint, trigger, triggerKey)
    Plan-->>Monitor: Append or pop token
    Monitor->>Filter: appendLetter(character) or popLastToken()
    Filter-->>State: New queued tokens
    State->>Session: rebuildPanel()
```

**Diagram sources**
- [ModifierTapTracker.swift:45-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L45-L77)
- [LatchedTicks.swift:11-30](file://Kaname/Core/Pure/LatchedTicks.swift#L11-L30)
- [PanelFilterPlan.swift:34-52](file://Kaname/Core/Pure/PanelFilterPlan.swift#L34-L52)
- [PanelFilter.swift:52-71](file://Kaname/Core/Pure/PanelFilter.swift#L52-L71)
- [PanelSession.swift:1-50](file://Kaname/Core/Engine/PanelSession.swift#L1-L50)

#### Must-match-all composition

Each additional token contributes a required term:

| Sequence | Tokens | Required matches |
|---|---|---|
| `⌘ F` | Command modifier + `f` | Title contains `F`, or exact `⌘F` shortcut |
| `⌘ F i` | Command modifier + `f` + `i` | Title contains both `F` and `i`, or exact `⌘FI` shortcut |
| `i f` | `i` + `f` | Title contains both, in any order among the title text |
| `⌘ i f` | Command + `i` + `f` | Same multi-term requirement, plus command filtering |

The space-delimited `query` string is deliberately not parsed as a single regular expression. It is fed straight to the search corpus, so the same implementation serves the palette and the panel and avoids one-off substrings drifting between the two.

### Chord history and descent

A `KeyStep` carries its own layout robustness through `alternates`. `matches(_:)` compares key identity while accepting alternate spellings produced by different keyboard layouts, so a German `z` and an English `y` in the wrong configuration do not break an already-recorded chord.

The difference between a completed chord and a descending breadcrumb is entirely about descendant count. `PrefixResolver.descendantCount(in:for:)` tells `ChordComposition` that the probe is not yet final. This separation is what allows `⌘K` to remain selectable as a prompt while `⌘K ⌘C` resolves to a specific item.

| Situation | Outcome | Next action |
|---|---|---|
| Exact match and action plan allows run | `complete(item)` | Run immediately |
| Descendants exist | `descend` | Add level to chord breadcrumb |
| No match and not composed | `noMatch` | Let the event reach the front application |
| No match but composed | `noMatch` with `composed = true` | Swallow so the panel-provided modifier does not leak |

`FilterChordCompletion` exists because the ordinary chord resolution would call `.descend` for a queue spelling a one-stroke chord, leaving the user having typed `⌥⌘H` with no selection happening. The completion gate short-circuits around the panel's own snapshot: it reads the surviving row count and ids rather than duplicating row-filtering logic.

**Section sources**
- [KeyChord.swift:120-200](file://Kaname/Core/Pure/KeyChord.swift#L120-L200)
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)

### Trigger gesture internals

`ModifierDoubleTap` stores four fields and exposes one public mutator:

| Field | Type | Invariant |
|---|---|---|
| `isPressed` | `Bool` | Mirrors the trigger key on the previously processed event |
| `pressIsCandidate` | `Bool` | True while the current press might complete the gesture |
| `firstTapEndedAt` | `Date?` | Set on release of the first tap |
| `secondTapDownAt` | `Date?` | Set when the second press begins |

Only the second release can return `true`. A typed key cancels the whole candidate chain, which prevents the trigger's release from being recorded as a gesture after a real shortcut letter arrived.

`TriggerNarrowGate` is purely state-driven. It does not try to guess a millisecond grace period. Its three outputs are:

| Decision | Trigger condition | Effect |
|---|---|---|
| `wait` | Still waiting for release and trigger key is still down | Keep the panel showing its full list |
| `clearPending` | Waiting for release and the key just went up | Reset the flag without narrowing |
| `narrow` | Not waiting anymore | Apply the normal modifier-as-filter rule |

The reason this must be explicit rather than implicit is that the trigger modifier is physically held when the panel first appears. Treating it as ordinary narrow input would shrink the list before the user sees it, and treating every subsequent modifier change as the trigger would make the menu permanently invisible to narrow-by-holding.

**Section sources**
- [CommandDoubleTap.swift:12-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L12-L79)
- [TriggerNarrowGate.swift:1-30](file://Kaname/Core/Pure/TriggerNarrowGate.swift#L1-L30)
- [EnginePhase.swift:1-16](file://Kaname/Core/Pure/EnginePhase.swift#L1-L16)

### Swallow rules as a decision tree

```mermaid
flowchart TD
    Start(["ShouldSwallow(input)"]) --> Empty{"All capture channels empty?"}
    Empty -->|Yes| Pass(["Pass to front application"])
    Empty -->|No| EscapeCheck{"Captured key code matches?"}
    EscapeCheck -->|Yes| Consume(["Consume event"])
    EscapeCheck -->|No| IdCheck{"Captured identifier matches?"}
    IdCheck -->|Yes| Consume
    IdCheck -->|No| ShiftChars{"Modifiers equal Shift only and captured character matches?"}
    ShiftChars -->|Yes| Consume
    ShiftChars -->|No| RuleCheck{"User rule matches exactly or as superset?"}
    RuleCheck -->|Yes| Consume
    RuleCheck -->|No| Pass
```

**Diagram sources**
- [KeySwallowRules.swift:44-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L44-L101)

**Section sources**
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)

## Dependency Analysis

```mermaid
graph TB
    subgraph FilterPath
        Filter["PanelFilter"]
        Plan["PanelFilterPlan"]
        State["PanelState"]
        Session["PanelSession"]
        Corpus["SearchCorpus"]
    end

    subgraph ModifierPath
        Tracker["ModifierTapTracker"]
        Latch["LatchedTicks"]
        Pending["PendingModifiers"]
    end

    subgraph ChordPath
        Step["KeyStep"]
        Chord["KeyChord"]
        Res["ChordComposition"]
        Completion["FilterChordCompletion"]
    end

    subgraph Policy
        Rules["KeySwallowRules"]
        Names["SystemHotkeyNames"]
        DoubleTap["CommandDoubleTap"]
    end

    Tracker --> Latch
    Latch --> Pending
    Pending --> Res
    Plan --> Filter
    Filter --> State
    State --> Session
    Res --> Completion
    Completion --> Session
    Res --> Rules
    Res --> Names
    DoubleTap --> Session
    FilterPlanDep["PanelFilterPlan.depends_on"] --> Plan
    ChordSteps["KeyChord.depends_on"] --> Step
```

**Diagram sources**
- [PanelFilter.swift:9-76](file://Kaname/Core/Pure/PanelFilter.swift#L9-L76)
- [PanelFilterPlan.swift:1-75](file://Kaname/Core/Pure/PanelFilterPlan.swift#L1-L75)
- [PanelState.swift:88-110](file://Kaname/Core/Pure/PanelState.swift#L88-L110)
- [ModifierTapTracker.swift:7-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L7-L77)
- [LatchedTicks.swift:7-45](file://Kaname/Core/Pure/LatchedTicks.swift#L7-L45)
- [PendingModifiers.swift:1-41](file://Kaname/Core/Pure/PendingModifiers.swift#L1-L41)
- [KeyChord.swift:120-200](file://Kaname/Core/Pure/KeyChord.swift#L120-L200)
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)
- [CommandDoubleTap.swift:1-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L1-L79)
- [PanelSession.swift:1-50](file://Kaname/Core/Engine/PanelSession.swift#L1-L50)

There are no circular dependencies among these pure types. A cycle can arise only through the engine closures, where `CatalogCoordinator` and `PanelSession` pass lambdas such as `publishInputState()` and `rebuildPanel()` back to the coordinator. Those lambdas cross the MainActor boundary and connect the value-layer decision to state mutation.

**Section sources**
- [CatalogCoordinator.swift:1-50](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L50)
- [PanelSession.swift:1-50](file://Kaname/Core/Engine/PanelSession.swift#L1-L50)

## Performance Considerations

The implementation makes several deliberate trade-offs worth stating explicitly.

| Choice | Cost benefit | Risk |
|---|---|---|
| `tokens` as an array instead of a set | Deterministic `popLastToken()` without guessing modifier sort order | Duplicate modifier tokens require linear scan in `toggleModifier(_:)`, acceptable because queues stay short |
| `PanelFilterPlan.matchingIDs` returns only matching ids | Avoids building scores and sorting hits the engine will reorder anyway | Requires a second ordering pass downstream |
| Empty queue returns `nil` from `matchingIDs` | Shortcut evaluation does not have to branch on empty query strings | Caller must treat `nil` as "no filter" consistently |
| Latched history kept as `[ModifierSet]` | Backspace can undo last tick in O(1) with no external index | Insertion and removal cost grow with number of distinct ticks, again limited by the four hardware modifier chips |
| `PendingModifiers.effective` recomputed on access | Cannot diverge from `held` and `latched` | Small derived work evaluated repeatedly during rebuild |
| `ChordComposition.Resolution` is a pure value | Wrong swallowing or missing completion is caught by tests instead of silent double execution | Slightly more indirection per keystroke |
| `CatalogCoordinator` drops stale scans using generation counters | Prevents an old slow scan from overwriting newer results | Keeps a closure reference graph through the lambda chain |

The single largest recurring cost mentioned in the codebase is row visibility auditing. `PanelSession` caches its last reachability result keyed by everything that affects it, so arrow-key navigation does not recompute one pure route per shortcut on every repaint.

**Section sources**
- [PanelFilterPlan.swift:24-31](file://Kaname/Core/Pure/PanelFilterPlan.swift#L24-L31)
- [PanelSession.swift:31-43](file://Kaname/Core/Engine/PanelSession.swift#L31-L43)
- [LatchedTicks.swift:9-14](file://Kaname/Core/Pure/LatchedTicks.swift#L9-L14)
- [CatalogCoordinator.swift:38-98](file://Kaname/Core/Engine/CatalogCoordinator.swift#L38-L98)

## Troubleshooting Guide

| Symptom | Likely cause | Resolution path |
|---|---|---|
| Typing a letter while the panel is empty does nothing | `PanelFilterPlan.decision(for:...)` rejects letters until the filter is non-empty | First open with a modifier, or type the trigger; then letters apply as multi-term substring filters |
| `⌥⌘M` does not run while the panel is open | The character-with-modifiers branch in `PanelFilterPlan.letter(for:)` treats it as chord input | Confirm `ChordComposition` did not classify the stroke as `.noMatch` without swallowing, so the host application receives it |
| Backspace closes the panel unexpectedly | The queue is empty and the remaining chord breadcrumb has no parent level | Verify the `LatchedTicks.popping` result before falling through; `nil` means nothing was undone and further chord unwind must happen separately |
| Holding the trigger modifier narrows the list before the panel opens | `PanelState.triggerNarrowPending` not respected by the modifier handler | Use `TriggerNarrowGate`, which treats the trigger key as `wait` until its release edge clears the flag |
| Releasing the modifier before the panel closes leaves the panel in a partially narrowed state | `heldModifiers` follows physical keys and is not automatically synchronized when the modifier comes up mid-session | Confirm `PanelState.heldModifiers` is reset on `beginNewSession()` and rebuilt from current events during the next key cycle |
| A chord typed as `⌘ K ⌘ C` does not descend | The first-level probe has zero descendants under the assembled stroke | Check `PrefixResolver.descendantCount(in:for:)` rather than `exactMatch` alone |
| Ticking `⌥` then `⌘` and pressing Backspace removes the wrong modifier | The undo order did not reflect tick arrival order | Confirm `LatchedTicks.toggling` appended each new tick; `popping` always inspects `order.last` |
| A stock system shortcut prints the wrong name | The chord has more than one step, or its modifiers/key differ from the table | `SystemHotkeyNames.name(for:language:)` returns `nil` for any multi-step or unrecognized chord |
| Double-tapping the trigger never pins the window | Either tap exceeded `DoubleTapTiming`, a key was typed between them, or the second tap never released before cancellation | Feed both press and release edges to `ModifierDoubleTap.process(pressed:now:window:)`; verify `cancel()` is not called by intervening key activity |
| Escape does nothing while the panel is unpinned | Escape is checked before the `isEmpty` rejection | Ensure `capturedKeyCodes` still contains Escape when the surface owns the keyboard |
| CJK paging fails despite the key being registered | The character differs from the layout-specific symbol | Confirm `capturedCharacters` received the layout-spelled character; the identifier channel alone only knows the ANSI code |
| A row narrowed to survives typing its exact chord but does not run | Only one of the `FilterChordCompletion` gates failed | Inspect `remainingRowCount`, surviving row id equality, single-letter guard, exact chord relation, enablement, and restricted-action plan |

**Section sources**
- [PanelFilterPlan.swift:34-75](file://Kaname/Core/Pure/PanelFilterPlan.swift#L34-L75)
- [ChordComposition.swift:38-72](file://Kaname/Core/Pure/ChordComposition.swift#L38-L72)
- [LatchedTicks.swift:32-45](file://Kaname/Core/Pure/LatchedTicks.swift#L32-L45)
- [SystemHotkeyNames.swift:66-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L66-L88)
- [CommandDoubleTap.swift:40-79](file://Kaname/Core/Pure/CommandDoubleTap.swift#L40-L79)
- [KeySwallowRules.swift:44-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L44-L101)
- [FilterChordCompletion.swift:53-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L53-L82)
- [PanelState.swift:170-200](file://Kaname/Core/Pure/PanelState.swift#L170-L200)

## Conclusion

The panel's filter model separates three concerns cleanly:

1. The **queue** remembers the user's additions in input order so Backspace can undo the last decision.
2. The **latch** remembers tapped modifiers independently from physical holding keys, so strokes can be composed from multiple physical sources and the last tick can be removed without ambiguity.
3. The **chord resolver** distinguishes completion, descent and no match, and only consumes physical events when the panel actually contributed part of the stroke.

Bare-letter narrowing never competes with chord input, because `PanelFilterPlan` refuses a modifier-carrying letter and refuses a letter while the filter is empty. Must-match-all composition applies uniformly to letters and modifier glyphs, which keeps the query model simple. The rare case where a typed chord should run immediately is handled by a dedicated, heavily gated completion function rather than by relaxing the general rules.

The design's strongest invariant is that every destructive input decision has a corresponding undo path: `popLastToken()` for the queue, `LatchedTicks.popping(latched:order:)` for the sticky modifier, and breadcrumb unwinding through the chord history. When all three return nothing, Backspace has genuinely reached the top of the current session.

## Appendices

### Per-config tables

| Key | Type | Default | Owner | Notes |
|---|---|---|---|---|
| `ModifierTapTracker.window` | `TimeInterval` | Provided by the caller that invokes the tracker | Modifier tap handling | Quick-release threshold |
| `PanelState.latchedOrder` | `[ModifierSet]` | Empty | Latched tick management | Undoes last tick |
| `PanelState.heldModifiers` | `ModifierSet` | Empty | Event routing | Tracks physical holding state |
| `PanelState.triggerNarrowPending` | `Bool` | False | Trigger open/close | Suppresses initial modifier narrowing |
| `PanelFilterPlan.shiftHintActive` | `Bool` | False | `PanelState` | Gives Shift hint layer priority over filter input |
| `KeySwallowRules.capturedIdentifiers` | `Set<UInt32>` | Empty | Surface capture | Key-plus-modifier pairs |
| `KeySwallowRules.capturedKeyCodes` | `Set<UInt16>` | Empty | Surface capture | Unconditional codes such as Escape |
| `KeySwallowRules.capturedCharacters` | `Set<Character>` | Empty | Surface capture | Layout-specific paging symbols |
| `KeySwallowRules.rules` | `[SwallowRule]` | Empty | User configuration | Global hotkey intercepts |
| `SystemHotkeyNames.lookup` | `[String : Entry]` | Generated from `entries` | Named shortcut table | Single-step stock mappings only |
| `ModifierDoubleTap.firstTapEndedAt` | `Date?` | `nil` | `CommandDoubleTap` | Begins second-tap detection |
| `CommandDoubleTap.window` | `TimeInterval` | From `DoubleTapTiming` | Double-tap gesture | Gap between first and second tap |
| `ChordComposition.pending` | `PendingModifiers` | Passed into `resolve(...)` | Chord composition | Combines physical and latched modifiers |

### Edge cases

| Edge case | Expected behaviour | Where it is resolved |
|---|---|---|
| Empty filter and a Backspace | No token popped; chord backtrack is attempted separately | `PanelFilter.popLastToken()` returns `nil`; call site tests for it |
| Empty filter and a letter | Letter is not appended | `PanelFilterPlan.decision` rejects it |
| Releasing the modifier before the panel closes | `heldModifiers` follows the physical key; sticky `latchedModifiers` survives if they were tapped | `ModifierTapTracker.reset()`, `PanelState.beginNewSession()` |
| Chord with no matching children | `ChordComposition` returns `.noMatch`; swallow depends on composition, not on descendant presence | `ChordComposition.resolve(...)` |
| Chord spelled as filtered queue that exactly matches one row | `FilterChordCompletion` can select it for direct run | `rowID(filter:items:remainingRowIDs:remainingRowCount:)` |
| More than one surviving row | Auto-completion is suppressed even if the chord spells perfectly | Count gate in `FilterChordCompletion` |
| Multiple identical modifier tokens in the queue | `toggleModifier(_:)` toggles whichever copy is found | Array-based token storage |
| Modifier used together with another key | Not treated as a tap | `ModifierTapTracker.noteKeyPress()` sets `consumedByKeyPress` |
| Trigger key released while the panel is still opening | Transition from `wait` to `clearPending` rather than narrowing | `TriggerNarrowGate` |
| Non-stock chord assigned by the user | No human name; fallback prints the shortcut | `SystemHotkeyNames.name(for:language:)` |
| Simultaneously held swallowed keys | Both remain tracked and both releases are captured | `SwallowedKeyPresses` set |

**Section sources**
- [PanelFilter.swift:9-76](file://Kaname/Core/Pure/PanelFilter.swift#L9-L76)
- [PanelFilterPlan.swift:34-75](file://Kaname/Core/Pure/PanelFilterPlan.swift#L34-L75)
- [ChordComposition.swift:38-72](file://Kaname/Core/Pure/ChordComposition.swift#L38-L72)
- [FilterChordCompletion.swift:53-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L53-L82)
- [ModifierTapTracker.swift:19-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L19-L77)
- [SystemHotkeyNames.swift:66-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L66-L88)
- [KeySwallowRules.swift:68-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L68-L101)

### Cross-references to engine publication and rebuild points

`CatalogCoordinator.reload(force:preserveOnEmpty:)` publishes the freshly scanned state through `publishInputState()` and then, when the panel is visible, calls `rebuildPanel()` followed by `refreshSearch()`. Before doing so it clears the previous catalog snapshot, sizes, search and panel-filter corpora, conflict cache, row-budget cache and ordered hits cache, so no stale composite can be rendered after a newer catalog arrives.

`PanelSession.rebuildPanel()` takes the current `PanelState` snapshot, incorporates `PanelFilter.query` and `PendingModifiers.effective`, computes group headings, ordering, paging, highlight state and the running-row lock, and then renders it through the presenter. Any mutable state that changes the visible list — including the filter queue and latched modifiers — must eventually reach this rebuild so the SwiftUI view does not observe inconsistent fields.

| Concern | Published to | Consumed by |
|---|---|---|
| Scanned catalog and exclusion state | `publishInputState()` | UI and state observers |
| Visible rows, groups and filter | `rebuildPanel()` | Overlay renderer |
| Search corpus scope | `refreshSearch()` | Search palette |
| Conflicts | `recomputeConflicts([...])` | Conflict column and diagnostics |
| Capture-set refresh | `onCapturedKeysChanged()` | Global event interception |

**Section sources**
- [CatalogCoordinator.swift:38-125](file://Kaname/Core/Engine/CatalogCoordinator.swift#L38-L125)
- [PanelSession.swift:1-50](file://Kaname/Core/Engine/PanelSession.swift#L1-L50)