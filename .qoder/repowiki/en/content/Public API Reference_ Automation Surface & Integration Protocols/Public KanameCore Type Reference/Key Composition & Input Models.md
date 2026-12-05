# Key Composition & Input Models

<cite>
**Referenced Files in This Document**
- [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift)
- [ChordComposition.swift](file://Kaname/Core/Pure/ChordComposition.swift)
- [KeyEvent.swift](file://Kaname/Core/Pure/KeyEvent.swift)
- [KeyEventRouter.swift](file://Kaname/Core/Pure/KeyEventRouter.swift)
- [HyperEscape.swift](file://Kaname/Core/Pure/HyperEscape.swift)
- [LatchedTicks.swift](file://Kaname/Core/Pure/LatchedTicks.swift)
- [ModifierTapTracker.swift](file://Kaname/Core/Pure/ModifierTapTracker.swift)
- [InputMailbox.swift](file://Kaname/Core/Pure/InputMailbox.swift)
- [InputWatchdog.swift](file://Kaname/Core/Pure/InputWatchdog.swift)
- [KeySwallowRules.swift](file://Kaname/Core/Pure/KeySwallowRules.swift)
- [HotkeyMatcher.swift](file://Kaname/Core/Pure/HotkeyMatcher.swift)
- [NumericSettingInput.swift](file://Kaname/Core/Pure/NumericSettingInput.swift)
- [FilterChordCompletion.swift](file://Kaname/Core/Pure/FilterChordCompletion.swift)
- [PanelFilter.swift](file://Kaname/Core/Pure/PanelFilter.swift)
- [RowKeys.swift](file://Kaname/Core/Pure/RowKeys.swift)
- [KeyMapper.swift](file://Kaname/Core/Pure/KeyMapper.swift)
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

This document describes the pure input and key-composition models under `Kaname/Core/Pure`. It focuses on how a raw macOS keystroke is turned into a stable token, assembled into chords, routed to hotkeys or panel actions, composed through latched title-bar ticks, captured so the front application does not receive it twice, and validated for numeric setting inputs.

The intended audience includes both contributors and users who want to understand what happens between `KeyboardMonitor` and the search engine: which types own the data, when they change state, what guarantees they provide, and how chord entry avoids mistakes such as treating a bare character as a recorded row key.

## Project Structure

The documentation covers one cohesive layer of `Kaname/Core/Pure`:

| Area | Responsibility | Representative files |
|---|---|---|
| Tokenisation and identity | Physical codes → tokens; chords → ordered steps | [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift), [KeyMapper.swift](file://Kaname/Core/Pure/KeyMapper.swift), [RowKeys.swift](file://Kaname/Core/Pure/RowKeys.swift) |
| Event model | Raw kind, modifiers, repeat state, optional typed text | [KeyEvent.swift](file://Kaname/Core/Pure/KeyEvent.swift) |
| Router composition | Pure routing decision and chord resolution | [KeyEventRouter.swift](file://Kaname/Core/Pure/KeyEventRouter.swift), [ChordComposition.swift](file://Kaname/Core/Pure/ChordComposition.swift) |
| Gesture timers | Hyper Escape window, modifier tap detection, tick lifetime | [HyperEscape.swift](file://Kaname/Core/Pure/HyperEscape.swift), [LatchedTicks.swift](file://Kaname/Core/Pure/LatchedTicks.swift), [ModifierTapTracker.swift](file://Kaname/Core/Pure/ModifierTapTracker.swift) |
| Engine bridging | Bounded mailbox and stall guard | [InputMailbox.swift](file://Kaname/Core/Pure/InputMailbox.swift), [InputWatchdog.swift](file://Kaname/Core/Pure/InputWatchdog.swift) |
| Capture and matching | Swallow decisions and idempotent hotkey resolution | [KeySwallowRules.swift](file://Kaname/Core/Pure/KeySwallowRules.swift), [HotkeyMatcher.swift](file://Kaname/Core/Pure/HotkeyMatcher.swift) |
| Filter-driven completion | Panel filter queue and one-row chord execution | [PanelFilter.swift](file://Kaname/Core/Pure/PanelFilter.swift), [FilterChordCompletion.swift](file://Kaname/Core/Pure/FilterChordCompletion.swift) |
| Setting validation | Numeric draft parsing | [NumericSettingInput.swift](file://Kaname/Core/Pure/NumericSettingInput.swift) |

```mermaid
graph TB
    KeyboardMonitor["KeyboardMonitor<br/>System tap thread"] --> KeyEvent["KeyEvent<br/>Raw event snapshot"]
    KeyEvent --> InputMailbox["InputMailbox<br/>Bounded event queue"]
    InputMailbox --> EngineState["Engine state and phase"]
    KeyEvent --> HotkeyMatcher["HotkeyMatcher"]
    KeyEvent --> KeyEventRouter["KeyEventRouter"]
    KeyEventRouter --> RoutingContext["RoutingContext"]
    KeyEventRouter --> ChordComposition["ChordComposition"]
    ChordComposition --> KeyChord["KeyChord"]
    KeyChord --> PrefixResolver["PrefixResolver"]
    KeyEventRouter --> RowKeys["RowKeyRouter"]
    RowKeys --> HotkeyMatcher
    KeyEventRouter --> KeySwallowRules["KeySwallowRules"]
    KeyEventRouter --> PanelFilter["PanelFilter"]
    PanelFilter --> FilterChordCompletion["FilterChordCompletion"]
    InputMailbox --> InputWatchdog["InputWatchdog"]
    ModifierTapTracker["ModifierTapTracker"] --> LatchedTicks["LatchedTicks"]
    HyperEscape["HyperEscape"] --> KeyEventRouter
```

**Diagram sources**
- [KeyEvent.swift:1-20](file://Kaname/Core/Pure/KeyEvent.swift#L1-L20)
- [InputMailbox.swift:1-85](file://Kaname/Core/Pure/InputMailbox.swift#L1-L85)
- [KeyEventRouter.swift:1-282](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L282)
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [KeyChord.swift:201-420](file://Kaname/Core/Pure/KeyChord.swift#L201-L420)
- [RowKeys.swift:1-115](file://Kaname/Core/Pure/RowKeys.swift#L1-L115)
- [HotkeyMatcher.swift:1-32](file://Kaname/Core/Pure/HotkeyMatcher.swift#L1-L32)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)
- [HyperEscape.swift:1-59](file://Kaname/Core/Pure/HyperEscape.swift#L1-L59)
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)

**Section sources**
- [KeyChord.swift:201-420](file://Kaname/Core/Pure/KeyChord.swift#L201-L420)
- [KeyEvent.swift:1-20](file://Kaname/Core/Pure/KeyEvent.swift#L1-L20)
- [KeyEventRouter.swift:1-282](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L282)
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)

## Core Components

### KeyToken and KeyChord

`KeyToken` is the stable spelling of one non-modifier press. A physical key code becomes a token through `KeyMapper.token(forKeyCode:)`, while a live event may use the produced Unicode character when no Option or Control modifier makes the layout irrelevant. Tokens are stored lowercase and participate in `Hashable`, `Codable`, `Sendable`, `Comparable`, and string-literal construction.

A `KeyChord` is an ordered sequence of `KeyStep` values. Each step contains its modifier set, an optional completing key token, and alternative spellings for the same physical key. Construction is explicit:

- `KeyChord.modifiers(_:)` builds a single modifier-only step.
- `KeyChord.combo(modifiers:_:alternates:)` builds a single-step shortcut.
- The initialiser taking a descriptor parses expressions such as “cmd+shift+3”.
- `KeyChord.from(cacheKey:)` rebuilds a previously serialized chord, including the reserved-character escaping introduced by the v2 cache format.
- `appending(modifiers:key:alternates:)` extends an existing prefix; `droppingLastStep()` removes the most recent stroke; `cacheKey` produces an identity suitable for usage and session comparison.

Equality considers every public field. For step identity, `KeyStep.matches(_:)` treats alternates as spellings only: two steps that differ purely by alternate spelling still match, but two chords differing by alternates compare as distinct because the full struct is part of structural equality. This preserves historical identities without changing chord matching behavior.

A useful invariant for consumers is that **a chord never has an empty first step**: a modifier-only step appears only as a single step representing held-state narrowing, and `from(cacheKey:)` rejects legacy modifier-only entries so a command with no shortcut cannot become a recordable chord. Consequently, bare characters should not be treated as recorded row keys, because a letter alone could also be ordinary query text.

Sample construction patterns are best understood from the API surface:

| Goal | API | Notes |
|---|---|---|
| Single modifier-only step | `KeyChord.modifiers([.command])` | Represents ⌘ being held |
| Two-key chord | `KeyChord.combo([.control], "f")` | One control-F step |
| Multi-stroke chord | append to a prefix chord | `[.combo(.command, "k")]` followed by appending `.combo(.command, "c")` |
| From user-facing descriptor | `init(descriptor:)` | Accepts conventional plus-separated words |
| From persisted identity | `KeyChord.from(cacheKey:)` | Returns `nil` for commands without shortcuts |

Round-trip serialization works through `Codable` and `cacheKey`:

1. Serialize a chord → storage, search index, or settings.
2. Deserialize later → the current app build need not see the originating application yet.
3. Restore → `from(cacheKey:)` reconstructs the steps even if some keys contain non-ASCII characters, provided the payload survives percent decoding.
4. The restored chord participates in `relation(to:)` and `nextKey(after:)` exactly like one built at runtime.

The canonical modifier order is `Control`, `Option`, `Shift`, `Command`; display order inserts Globe/Fn before them. This ordering keeps `isSuperset(of:)` meaningful for narrowing and keeps rendered modifier chips predictable.

#### KeyToken equivalence example

Two tokens created from different input paths can be equal:

| Path 1 | Path 2 | Result |
|---|---|---|
| `KeyToken("C")` | `KeyMapper.normalize(character: "C")` | Equal |
| `KeyToken("return")` | `KeyMapper.token(forKeyCode: return)` | Equal when the code maps to `"return"` |
| `KeyToken("[")` | `KeyMapper.token(forKeyCode: leftBracket)` | Equal when ANSI bracket codes match |

Because `KeyToken` lowercases and normalizes printable characters while keeping named keys stable, exact equality across tokenisation paths is preserved where it matters for shortcuts.

**Section sources**
- [KeyChord.swift:201-420](file://Kaname/Core/Pure/KeyChord.swift#L201-L420)
- [KeyMapper.swift:1-121](file://Kaname/Core/Pure/KeyMapper.swift#L1-L121)

### KeyStroke token formation

`KeyMapper` answers the question “what is this?” by separating three cases:

1. **Option or Control pressed.** Use the physical key code, because the resulting character is meaningful to macOS shortcuts rather than to the user.
2. **Printable character without those modifiers.** Normalize and use the character; this keeps AZERTY and Dvorak layouts intuitive.
3. **Unknown layout combination.** Try the physical table, then fall back to the normalized character.

C0 control characters and delete reject normalization so that Escape, Tab, Return, and Delete resolve by virtual key code instead of becoming unusable or collapsing into `"space"`. Function keys, arrows, keypad values, and named keys map to stable tokens such as `f1`, `left`, `kp.`, and `enter`.

The reverse lookup is used by replay logic. Replaying a shortcut relies on the fact that names are stable, while forward mapping deliberately prefers the layout-appropriate representation unless a modifier forces physical-code interpretation.

### ChordComposition and one-level descent with breadcrumb backtracking

`ChordComposition` converts the physical modifiers carried by an event together with the panel’s pending set into a `probe` chord and decides whether the probe completes a shortcut, descends into a deeper menu level, or matches nothing.

Key points:

- The probe union combines the event’s physical modifiers with `pending.latched`, because a title-bar tick can supply a modifier that was never part of the keystroke itself.
- `composed` is true when any latched modifier was *not* physically down. Only in that case must the tap swallow the physical character.
- `displayChord` returns the resolved probe so the user always sees the full assembled stroke.
- `shouldSwallow` is `true` when the stroke was composed and the outcome is not `.noMatch`; an ordinary key event already represents the shortcut and must pass through to the front application.

Interaction with `FilterChordCompletion` is important: holding the modifier chips narrows the panel, and a following letter belongs to the filter queue instead of being automatically swallowed. Completion therefore asks whether the full queue spells a complete one-letter chord and whether exactly one visible row remains. Auto-running only happens when the remaining panel snapshot is unambiguous and owns that row.

For breadcrumb undo, the design uses `LatchedTicks` to store both the modifier set and its insertion order. `popping(_:)` removes the last inserted tick and returns `nil` when there is nothing to undo, so `⌫` can delegate to chord-level go-up-once behavior rather than silently consuming a missing breadcrumb.

```mermaid
flowchart TD
    Start(["Resolve physical event and pending modifiers"]) --> Union["Union physical and latched modifiers"]
    Union --> Probe["Build probe with PrefixResolver"]
    Probe --> Composed{"Was any pending modifier<br/>supplied by the panel?"}
    Composed -->|Yes| CompleteCheck["Try exact match"]
    Composed -->|No| PassThroughCheck["Treat as ordinary key press"]
    CompleteCheck --> Complete{"Exact match found?"}
    Complete -->|Yes| CompleteAction["Return complete"]
    Complete -->|No| DescendantCount{"Does the probe have descendants?"}
    DescendantCount -->|Yes| Descend["Return descend"]
    DescendantCount -->|No| NoMatch["Return noMatch"]
    PassThroughCheck --> OrdinaryOutcome["Let front application perform shortcut"]
    CompleteAction --> DecideSwallow{"Composed and matched?"}
    DecideSwallow -->|Yes| Swallow["Event must be swallowed"]
    DecideSwallow -->|No| Forward["Forward event normally"]
```

**Diagram sources**
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)

**Section sources**
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)

### KeyEvent and KeyEventRouter

`KeyEventKind` distinguishes flags changes, key down, key up, and interruption. `KeyEvent` carries only the fields the router needs for its decision: kind, stripped modifier set, optional mapped key token, raw `keyCode`, repeat flag, timestamp, and optional typed text consumed while the panel owns the keys.

`KeyEventRouter` is intentionally free of side effects. Its pure output is `KeyDownAction`, describing what the engine should execute rather than performing it directly.

The router applies the following load-bearing order:

1. **Global hotkeys**, checked regardless of engine phase when their switch is enabled.
2. **Idle phase:** do nothing.
3. **Armed phase:** cancel the trigger arm, because a press means the user started typing.
4. **Active phase:** panel-owned keys first, then chord composition.

Inside the active panel, Escape is matched by raw key code before the token guard so that a virtual keyboard remapping Caps Lock to Escape still dismisses the panel. `/` and modifier-free Tab open the search palette. Navigation and paging keys are identified after subtracting the panel’s held modifiers, because those modifiers represent the filter rather than the intended navigation key.

Repeat events reach chord composition only for navigation purposes; running the same shortcut per repetition is rejected. Backspace either undoes a latched tick or climbs one chord level when nothing remains to undo.

Finally, `composedStroke` resolves against `ChordComposition`. If the chord was composed by the panel, the engine replays the assembled chord; otherwise the engine passes the shortcut through to the target application unchanged. A miss keeps the current ticks narrow by the event’s physical modifiers.

```mermaid
sequenceDiagram
    participant Tap as "Keyboard tap"
    participant Mailbox as "InputMailbox"
    participant Router as "KeyEventRouter"
    participant Match as "HotkeyMatcher"
    participant Resolve as "ChordComposition"
    participant Action as "KeyDownAction"

    Tap->>Mailbox: "post(KeyEvent)"
    Mailbox-->>Tap: "schedule drain when needed"
    Mailbox->>Router: "route(event, RoutingContext)"
    Router->>Match: "hotkey(event, settings)"
    alt Global hotkey matched
        Match-->>Router: "HotkeyChoice"
        Router-->>Action: ".hotkey(choice)"
    else Engine phase active
        Router->>Resolve: "resolve(prefix, physical, pending, key, items)"
        Resolve-->>Router: "Resolution"
        alt Composed and completed
            Router-->>Action: ".replayComposed(item, probe)"
        else Passed through
            Router-->>Action: ".passThrough(item, probe)"
        else Descended
            Router-->>Action: ".descend(probe)"
        else Missed
            Router-->>Action: ".noMatch(heldModifiers)"
        end
    else Other phases
        Router-->>Action: ".none", ".cancelArm", or ".dismiss"
    end
```

**Diagram sources**
- [KeyEventRouter.swift:1-282](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L282)
- [KeyEvent.swift:1-20](file://Kaname/Core/Pure/KeyEvent.swift#L1-L20)
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [HotkeyMatcher.swift:1-32](file://Kaname/Core/Pure/HotkeyMatcher.swift#L1-L32)

**Section sources**
- [KeyEvent.swift:1-20](file://Kaname/Core/Pure/KeyEvent.swift#L1-L20)
- [KeyEventRouter.swift:1-282](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L282)

### HyperEscape

`HyperEscape` implements Karabiner-style hyper-as-Escape behavior: a lone press of Control + Option + Shift + Command arms a short dismissal window, and a clean release within that window closes the panel. Pressing another key while hyper is armed marks it used; holding it longer than the window turns it into an ordinary modifier set.

The type tracks:

- `armedAt`: when the armed press began, or `nil` when idle.
- `usedKey`: whether another key was pressed inside the armed window.
- `dismissWindow`: a one-second clean-release threshold.

Its methods include:

| Method | Purpose |
|---|---|
| `process(modifiers:now:)` | Consumes a `flagsChanged` event and returns an outcome |
| `noteKeyUsed()` | Marks the armed hyper as already consumed |
| Equality | Compares armed time, used flag, and static window, so reset tables can detect state changes |

Valid outcomes are `.arm`, `.releaseDismiss`, `.clear`, and `.none`. The type holds no UI references and returns all consequences as data, so the owning component controls animation, logging, and phase changes.

**Section sources**
- [HyperEscape.swift:1-59](file://Kaname/Core/Pure/HyperEscape.swift#L1-L59)

### LatchedTicks

`LatchedTicks` stores both a `ModifierSet` and the chronological order in which its members were added. A plain set would answer `contains(_:)` correctly but could not determine which modifier a backspace should remove.

Public operations:

| Operation | Behavior |
|---|---|
| `toggling(_:latched:order:)` | Ticks or unticks each requested modifier; new ticks go to the end |
| `popping(latched:order:)` | Removes the last tick; returns `nil` when none exists |

Returning `nil` from `popping` is deliberate: it lets the caller distinguish “nothing to undo” from “tick undone”, so backspace can continue to climb a chord level only when no breadcrumb was present. Both halves mutate together inside the function, preventing the set and order from diverging.

**Section sources**
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)

### ModifierTapTracker

`ModifierTapTracker` turns a quick press-and-release of a modifier into a sticky tick while distinguishing it from a genuine modifier-used-in-a-shortcut press. The distinguishing criteria are elapsed time and whether any key pressed while the modifier was held.

It tracks:

- `startedAt`: start of the current tracked press.
- `pressed`: union of all modifiers seen since the press began.
- `consumedByaKey`: became true when another key went down while the modifier was held.

Lifecycle methods are:

| Method | Effect |
|---|---|
| `reset()` | Clears all tracked state |
| `noteKeyPress()` | Marks the currently tracked modifier press as part of a shortcut |
| `flagsChanged(_:previous:now:window:)` | Starts tracking on a non-empty press, merges subsequent modifier changes, and returns the tick set on a qualifying release |

The `previous` parameter prevents a modifier already down when the panel opened from being counted as a fresh tap. On release, only events whose duration is within `window`, whose modifier set is non-empty, and which did not see another key count as taps. Any slower event is a hold; any press that saw another key is interpreted as half of a real shortcut rather than narrowing state.

**Section sources**
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)

### InputMailbox

`InputMailbox` is a bounded channel between the system tap thread and the main-thread engine. Its design responds to a concrete failure mode: queuing one event per main dispatch created an unbounded backlog that multiplied panel opens and closes after the main thread recovered from a wedge.

Capacity is measured in keystrokes, not seconds. When full, the oldest queued state is replaced by the newest event, and `owesReset` records that the panel’s remembered state must be forgotten once the batch drains. The queued copy is discarded, not the original event, so the front application never loses its keystroke.

| Property or method | Purpose |
|---|---|
| `capacity` | Maximum buffered events |
| `isFull` | Fast admission test |
| `post(_:)` | Enqueues when possible; returns `true` only when the enqueue started a new batch |
| `drain()` | Returns queued events in arrival order, optionally appended by one `.interruption` |
| `reset()` | Clears buffer and reset debt for a fresh tap |

The integrity guarantee is partial safety, not perfect correctness: dropping an event cannot freeze the keyboard, but it can leave the panel’s view stale. That debt is paid deterministically at the next drain boundary.

**Section sources**
- [InputMailbox.swift:1-85](file://Kaname/Core/Pure/InputMailbox.swift#L1-L85)

### InputWatchdog

`InputWatchdog` detects a wedged callback thread from outside the tap. Because disable notifications travel through the same callback path, a frozen callback blocks the watchdog’s health checks too. The watchdog pings the tapped thread and detaches the tap when pings stop answering.

Behavior:

| State | Transition |
|---|---|
| Healthy and answered | Clear counter; no action |
| Healthy and missed ping | Increment counter; detach after reaching `ticksBeforeDetach` |
| Detached and answered | Reset counter and reattach |
| Detached and again missed ping | Remain detached |

`reset()` zeroes counters and clears detachment status for a fresh input capture. The intentional trade-off is that global shortcuts disappear while the wedge lasts, while the keyboard itself continues working.

**Section sources**
- [InputWatchdog.swift:1-61](file://Kaname/Core/Pure/InputWatchdog.swift#L1-L61)

### KeySwallowRules

`KeySwallowRules` is the pure value deciding whether the tap consumes a physical stroke. It accepts four channels:

| Channel | Scope | Example |
|---|---|---|
| `rules` | Recorded global hotkeys | User-configured panel shortcut |
| `capturedIdentifiers` | Active identifier pairs | Arrow keys and Return while the panel pins |
| `capturedKeyCodes` | Modifier-free key codes | Escape |
| `capturedCharacters` | Characters of paging pairs | Semicolon spelled differently by a CJK layout |

`identifier(keyCode:modifiers:)` packs the key code and modifier mask into a `UInt32` designed so differing modifiers cannot collide. `shouldSwallow(keyCode:modifiers:characters:)` checks capture channels before evaluating global rules. Global rule matching allows a tolerant superset, so a binding recorded with three or more modifiers still fires when extra modifiers are held.

`SwallowedKeyPresses` complements it by recording swallowed key-down codes. A set supports multiple simultaneously held swallowed keys, and `take(_:)` returns whether the specific recorded press is being released. This prevents a delayed auto-repeat or late key-up from leaking into the front application after the owning surface closed.

**Section sources**
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)

### HotkeyMatcher and Enter equivalence

`HotkeyMatcher` resolves idempotent hotkey identity:

- Exact `keyCode` required.
- Optional key-token check against the spec’s first step key.
- Exact modifier match accepted outright.
- Three-or-more-modifier specs also accept events whose modifier set is a superset, tolerating extra modifiers supplied by hyper-key utilities.

For `Enter` versus Numpad Enter, `KeyAliases.enterCodes(for:)` expands one to both recognized codes. `RowKeyRouter.capturedIdentifiers(run:copy:)` derives captured identifiers from the same run and copy specs, so “handled but not swallowed” and “swallowed but not handled” cannot drift apart. This is the central place to extend alias behavior when a new platform key becomes part of the row contract.

**Section sources**
- [HotkeyMatcher.swift:1-32](file://Kaname/Core/Pure/HotkeyMatcher.swift#L1-L32)
- [RowKeys.swift:1-115](file://Kaname/Core/Pure/RowKeys.swift#L1-L115)

### RowKeyRouter and held-modifier interaction

`RowKeyRouter.action(for:modifiers:run:copy:)` handles the simple un-narrowed case. `RowKeyRouter.action(for:modifiers:held:run:copy:)` solves the common problem where narrowing keeps Command (or Control) down during list movement. It tries four checks in a carefully chosen order:

1. Run against modifiers minus the held set.
2. Copy against modifiers as received.
3. Copy against modifiers minus the held set.
4. Run against modifiers as received.

The comment explicitly warns that while ⌘ is held, ⌘↩ cannot be distinguished from the combo ⌘+Return, so it answers run. Copying under that condition requires using a modifier other than the one used for narrowing, such as ⇧↩. The held argument must be physical modifiers only, never a latched set, because absent physical modifiers cannot be subtracted to invent events.

**Section sources**
- [RowKeys.swift:1-115](file://Kaname/Core/Pure/RowKeys.swift#L1-L115)

### PanelFilter and cross-link to chord consumption

`PanelFilter.Token` distinguishes modifier and letter tokens; the array is the data structure carrying ordering. Ordering is essential because `popLastToken()` removes the last addition, which may be either class.

Relevant properties and mutations:

| Member | Meaning |
|---|---|
| `tokens` | Ordered queue driving pop semantics |
| `isEmpty` | Useful cheap refusal gate |
| `modifiers` | Union of all modifier tokens |
| `letters` | Letter characters in queue order |
| `query` | Space-joined modifier glyphs and lowercase letters |
| `toggleModifier(_:)` | Adds a tail token or removes the modifier wherever it sits |
| `appendLetter(_:)` | Lowercases and appends a letter token |
| `popLastToken()` | Returns the last token, if any |
| `clear()` | Empties the queue |

`filter.modifiers` is exactly what drives narrowing. Because `toggleModifier(_:)` removes the modifier wherever it occurs rather than always rebuilding around the tail, pressing Control while the queue holds `⌥F` retains the correct relative order of the remaining items.

Cross-links for chord-to-panel consumption:

- `FilterChordCompletion.rowID(filter:items:remainingRowIDs:remainingRowCount:)` reads `filter.modifiers` and exactly one trailing letter.
- The constructed `KeyChord.combo(modifiers:letter:)` is compared with `BindingItem.chord.relation(to:) == .exact`.
- `BindingItem.id` limits consideration to the one drawn row.
- `PanelRowActionPlan.outcome(request:.execute,...)` must still permit running, including the `hasChord: true` restriction branch.

This design ensures that filter-driven completion never bypasses the same policy surface used for clicks and context-menu runs.

#### Invariant regarding bare characters

A filter containing only letters without modifier tokens must not drive automatic completion. A bare character belongs to normal filtering and search, never to chord identification. This prevents accidental execution of a row named by a frequently typed letter while the panel is merely narrowed.

```mermaid
stateDiagram-v2
    [*] --> Empty
    Empty --> ModifierAdded : "toggleModifier"
    Empty --> LetterAdded : "appendLetter"
    ModifierAdded --> Empty : "remove modifier"
    ModifierAdded --> LettersQueued : "add letters"
    LettersQueued --> ModifierAdded : "insert earlier modifier"
    LettersQueued --> Empty : "popLastToken until empty"
    ModifierAdded --> CompleteCandidate : "exactly one letter remains with modifier tokens"
    CompleteCandidate --> Executed : "exactly one visible row and relation is exact"
    CompleteCandidate --> Filtering : "more than one surviving row"
    Filtering --> Empty : "clear or repeated pop"
```

**Diagram sources**
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)

**Section sources**
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)

### NumericSettingInput

`NumericSettingInput.value(from:in:)` validates setting drafts independently of any formatter. Its behavior is intentionally strict:

1. Convert full-width digits to half-width when possible.
2. Trim whitespace and newlines.
3. Require a non-empty ASCII digit-only draft.
4. Parse as an integer.
5. Require membership in the supplied closed range.

Any invalid draft returns `nil`, so the caller keeps the previous valid value. Full-width digit handling supports Chinese input-method drafts that are otherwise identical to ordinary numbers.

Valid examples:

| Draft | Range | Result |
|---|---|---|
| `"42"` | `0...200` | `42` |
| `"２"` | `0...10` | `2` |
| `" 7 "` | `1...100` | `7` |
| `"abc"` | `0...99` | `nil` |
| `"12.5"` | `0...50` | `nil` |
| `"300"` | `0...200` | `nil` |

**Section sources**
- [NumericSettingInput.swift:1-22](file://Kaname/Core/Pure/NumericSettingInput.swift#L1-L22)

## Architecture Overview

The input pipeline separates concerns along three boundaries:

| Boundary | Rule |
|---|---|
| Event model | `KeyEvent` holds immutable snapshots; timestamps and typed text exist but do not change routing decisions |
| Decision layer | `KeyEventRouter` and related helpers return `KeyDownAction` and `KeyChord` data |
| Side-effect layer | The engine executes hotkeys, playback, panel state changes, and system forwarding |

Chord data flows in one direction:

```mermaid
flowchart LR
    KeyCode["macOS keyCode UInt16"] --> Mapper["KeyMapper"]
    Mapper --> Token["KeyToken"]
    Token --> Step["KeyStep"]
    Step --> Chord["KeyChord"]
    Chord --> Relation["relation(to:)"]
    Chord --> Display["cacheKey and round-trip restore"]
    Chord --> Resolution["ChordComposition.probe"]
    Resolution --> Router["KeyEventRouter"]
    Router --> Action["KeyDownAction"]
```

**Diagram sources**
- [KeyMapper.swift:1-121](file://Kaname/Core/Pure/KeyMapper.swift#L1-L121)
- [KeyChord.swift:201-420](file://Kaname/Core/Pure/KeyChord.swift#L201-L420)
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [KeyEventRouter.swift:1-282](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L282)

### Type conformance summary

| Type | Primary protocols | Threading model |
|---|---|---|
| `ModifierSet` | `OptionSet`, `Hashable`, `Codable`, `Sendable`, `ExpressibleByArrayLiteral` | `nonisolated` |
| `KeyToken` | `Hashable`, `Codable`, `Sendable`, `Comparable`, `ExpressibleByStringLiteral` | `nonisolated` |
| `KeyOrder` | None beyond Swift defaults | `nonisolated` |
| `KeyStep` | `Hashable`, `Codable`, `Sendable` | `nonisolated` |
| `KeyChord` | `Hashable`, `Codable`, `Sendable` | `nonisolated` |
| `ChordComposition` | None beyond case enums and structs | `nonisolated` |
| `KeyEventKind` | Swift enum default | `nonisolated` |
| `KeyEvent` | Swift struct default | `nonisolated` |
| `HotkeyChoice` | `Equatable` | `nonisolated` |
| `KeyDownAction` | `Equatable` | `nonisolated` |
| `RoutingContext` | Swift struct default | `nonisolated` |
| `KeyEventRouter` | None beyond static members | `nonisolated` |
| `HotkeyMatcher` | None beyond static members | `nonisolated` |
| `SwallowRule` | `Equatable`, `Sendable` | `nonisolated` |
| `KeySwallowRules` | `Equatable` | `nonisolated` |
| `SwallowedKeyPresses` | `Equatable`, `Sendable` | `nonisolated` |
| `HyperEscape` | `Equatable` | `nonisolated` |
| `LatchedTicks` | None beyond static members | `nonisolated` |
| `ModifierTapTracker` | `Equatable`, `Sendable` | `nonisolated` |
| `InputMailbox` | Swift struct default | `nonisolated` |
| `InputWatchdog` | `Equatable` | `nonisolated` |
| `PanelFilter` | `Equatable`, `Sendable` | `nonisolated` |
| `NumericSettingInput` | None beyond static members | `nonisolated` |

None of these types declares `CaseIterable`. They rely on the compiler synthesised conformance where available or remain protocol-free. Concurrency annotations are consistently `nonisolated`, reflecting that these are immutable or self-contained mutable value types passed between threads rather than shared global resources.

## Detailed Component Analysis

### KeyChord lifecycle

A chord is usually constructed incrementally, then serialised for statistics, and finally restored for rendering or audit. The flow below shows that restoration may produce a usable chord even when the originating catalogue scan did not yet observe the corresponding item.

```mermaid
sequenceDiagram
    participant Builder as "Chord builder"
    participant Chord as "KeyChord"
    participant Cache as "Storage"
    participant Restorer as "KeyChord"
    participant Matcher as "relation"

    Builder->>Chord: "append combo"
    Chord-->>Builder: "new prefix"
    Builder->>Cache: "cacheKey"
    Cache-->>Builder: "stable serialized identity"
    Cache->>Restorer: "restore later"
    Restorer-->>Matcher: "compare with current prefix"
    Matcher-->>Restorer: "candidate / exact / descend / unrelated"
```

**Diagram sources**
- [KeyChord.swift:201-420](file://Kaname/Core/Pure/KeyChord.swift#L201-L420)

Important design notes:

- `appending(_:)` allocates a new chord; chords are small value types, so copying costs one additional step array.
- `droppingLastStep()` returns the original chord when it is already empty, making it safe to call repeatedly.
- `relation(to:)` compares step-by-step and distinguishes held-modifier prefixes from complete multi-key steps.
- `nextKey(after:)` and `step(after:)` support incremental help displays.
- `remainingSteps(after:)` counts missing strokes without mutating state.

The `v2|` cache format exists because older history joined steps by a `mods:key` string. Keys containing non-ASCII or reserved characters must be percent-encoded so the identity stays reversible. The `path:` prefix must be rejected, because it identifies a command by menu path rather than a shortcut.

**Section sources**
- [KeyChord.swift:201-420](file://Kaname/Core/Pure/KeyChord.swift#L201-L420)

### KeyEventRouter state transitions

The router itself has no internal state; the caller supplies `RoutingContext`. Its output, `KeyDownAction`, forms an implicit state machine for the calling engine.

```mermaid
stateDiagram-v2
    [*] --> Idle : ".none"
    [*] --> Armed : "trigger detected"
    Armed --> Idle : ".cancelArm"
    Idle --> Active : "show panel"
    Active --> Idle : ".dismiss"
    Active --> Active : ".moveSelection(delta)", ".page(delta)"
    Active --> Descent : ".descend(probe)"
    Descent --> Active : "continue prefix"
    Descent --> Idle : "goUpLevel or dismiss"
    Active --> Execute : ".performRow(action)"
    Execute --> Active : "panel survives"
    Active --> Replay : ".replayComposed(item, probe)"
    Replay --> Active : "shortcut executed"
    Active --> Pass : ".passThrough(item, probe)"
    Pass --> Idle : "front app performed shortcut"
```

**Diagram sources**
- [KeyEventRouter.swift:1-282](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L282)
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)

The split between router and engine removes a long inline walk of hotkey, panel keys, repeats, and chord composition from AppKit-dependent code. Every routing function now depends inward on configuration, phase, and catalog data rather than outward on engine storage.

**Section sources**
- [KeyEventRouter.swift:1-282](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L282)

### Hold-tap vs typing distinction

```mermaid
flowchart TD
    Flags["Modifier flags changed"] --> NonEmpty{"Modifiers non-empty?"}
    NonEmpty -->|Yes| Tracking{"Already tracking?"}
    Tracking -->|No| Fresh{"Previous state empty?"}
    Fresh -->|No| Ignore["Ignore as existing hold"]
    Fresh -->|Yes| Start["Start press, record pressed set"]
    Tracking -->|Yes| Merge["Union additional modifiers"]
    NonEmpty -->|No| Release{"Started before?"}
    Release -->|No| Ignore
    Release -->|Yes| Timing{"Quick and no key used?"}
    Timing -->|Yes| Tap["Return ticked modifiers"]
    Timing -->|No| Hold["Treat as hold or shortcut"]
```

**Diagram sources**
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)

The crucial rule is that any key pressed while a modifier is down invalidates the tap. Without that check, the Command in ⌘C would be misclassified as a sticky narrowing tick.

**Section sources**
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)

### Mailbox overflow contract

```mermaid
flowchart TD
    Post["post(event)"] --> Full{"Queue full?"}
    Full -->|No| Append["Append and signal drain when first"]
    Full -->|Yes| Discard["Increment dropped counters<br/>Mark owesReset = true"]
    Append --> Drain["drain()"]
    Discard --> Drain
    Drain --> Batch{"owesReset ?"}
    Batch -->|Yes| Interrupt["Append .interruption event"]
    Batch -->|No| Plain["Return queued events only"]
    Interrupt --> Reset["Next process must forget panel state"]
    Plain --> Continue["Engine processes events in arrival order"]
```

**Diagram sources**
- [InputMailbox.swift:1-85](file://Kaname/Core/Pure/InputMailbox.swift#L1-L85)

**Section sources**
- [InputMailbox.swift:1-85](file://Kaname/Core/Pure/InputMailbox.swift#L1-L85)

## Dependency Analysis

The primary dependency direction is:

```mermaid
graph TD
    KeyEvent --> Router
    KeyEvent --> HotkeyMatcher
    KeyEvent --> SwallowRules
    KeyEvent --> KeyMapper
    Router --> KeyChord
    Router --> RowKeys
    Router --> ChordComposition
    Router --> PanelFilter
    Router --> KeyEventRouter
    ChordComposition --> KeyChord
    KeyChord --> KeyToken
    KeyToken --> KeyMapper
    RowKeys --> HotkeyMatcher
    FilterChordCompletion --> PanelFilter
    FilterChordCompletion --> KeyChord
    HotkeyMatcher --> KeyToken
    SwallowRules --> ModifierSet
    InputMailbox --> KeyEvent
    InputWatchdog --> InputMailbox
```

**Diagram sources**
- [KeyEvent.swift:1-20](file://Kaname/Core/Pure/KeyEvent.swift#L1-L20)
- [KeyEventRouter.swift:1-282](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L282)
- [KeyChord.swift:201-420](file://Kaname/Core/Pure/KeyChord.swift#L201-L420)
- [HotkeyMatcher.swift:1-32](file://Kaname/Core/Pure/HotkeyMatcher.swift#L1-L32)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)

There are no circular dependencies among the documented types. `KeyChord` and `KeyToken` form one flat chain, `ChordComposition` consumes `KeyChord`, and `FilterChordCompletion` consumes both `PanelFilter` and `KeyChord`. `RowKeyRouter` and `HotkeyMatcher` depend on the same `HotkeySpec` contract, which keeps run and copy matching consistent.

Potential risks worth watching:

1. **Mismatched alias expansion.** Adding a new Enter-like alias without updating `KeyAliases.enterCodes(for:)` and `RowKeyRouter.capturedIdentifiers` creates a hole where one board recognizes the key but the other does not.
2. **Token vs keyCode drift.** A shortcut recorded through `KeyMapper` uses a stable name, whereas routing uses raw key codes. New hardware or external tools may introduce unrecognized codes; falling back to the unicode string must preserve the C0-control rejection so Escape and Return keep their correct behavior.
3. **Backward compatibility of cacheKey.** Changing escaping rules risks breaking old usage history. The `v2|` version marker exists precisely to keep legacy strings readable.
4. **Assuming latched equals physical.** Passing `pending.latched` as `held` in `RowKeyRouter.action(for:modifiers:held:...)` would violate its documented precondition.

**Section sources**
- [KeyChord.swift:201-420](file://Kaname/Core/Pure/KeyChord.swift#L201-L420)
- [RowKeys.swift:1-115](file://Kaname/Core/Pure/RowKeys.swift#L1-L115)
- [KeyMapper.swift:1-121](file://Kaname/Core/Pure/KeyMapper.swift#L1-L121)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)

## Performance Considerations

Several design choices prioritize predictable cost over micro-optimizations:

| Concern | Strategy | Reason |
|---|---|---|
| Bounded event throughput | `InputMailbox.capacity` | Prevents runaway panel activity after a main-thread wedge |
| Cheap empty path | `KeySwallowRules.isEmpty` | Most keystrokes carry no captured state |
| Thread-local mutation | `modifying` value APIs | Avoids locks and shared isolation overhead |
| Allocation-light hotkey matching | Separate lightweight `shouldSwallow` | Event-tap path must avoid unnecessary work |
| Deterministic discard policy | Newest wins, oldest drops | Keeps the freshest panel state instead of replays |
| Stable token identity | Lowercased, layout-aware fallback | Reduces index and cache collisions |
| Explicit router | Pure `KeyDownAction` result | Makes routing branch coverage testable |

`KeyMapper.table` is a static dictionary keyed by `UInt16`, giving O(1) physical-to-token lookup. `KeyMapper.reverseTable` is computed once. `KeyOrder.compare` performs constant-time category checks and special-rank lookups, avoiding expensive string comparisons for arrow and function keys.

`InputMailbox.drain()` clears the queue but retains capacity, so repeated bursts reuse allocated storage instead of repeatedly growing and freeing it. `InputWatchdog` maintains a scalar tick counter and boolean detachment flag, keeping its per-tick work minimal.

## Troubleshooting Guide

| Symptom | Likely cause | Investigation |
|---|---|---|
| A shortcut never fires | Key code mismatch or alias gap | Check `KeyMapper.token(forKeyCode:)` and `HotkeyMatcher.matches`, then verify `KeyAliases.enterCodes(for:)` |
| Escape does not dismiss while typing | Virtual keyboard remapped Caps Lock | Confirm matching uses raw `keyCode` before token conversion |
| Repeat shortcuts run multiple times | Repeat flag reached composition | Confirm `event.isRepeat` was rejected before building the chord |
| Filter chord auto-runs unexpectedly | More than one candidate or wrong policy gate | Verify `remainingRowCount == 1`, `remainingRowIDs.count == 1`, and `relation(to:) == .exact` |
| Chord enters wrong state after drop | Mailbox overflow leaving state owed | Inspect `owesReset` and confirm the interrupt resets panel state |
| Shortcut disappears after reboot | History chord could not restore | Read `cacheKey` and confirm non-ASCII parts survived percent decoding |
| Backspace undoes the wrong modifier | Order not updated alongside the set | Confirm `popping(_:)` operates on the same stored order used by toggling |
| Typed number unexpectedly ignored | Full-width digit, out of range, or non-digit | Inspect draft before and after `fullwidthToHalfwidth` |
| Global hotkey conflicts with panel key | Capture channels inconsistent | Compare `RowKeyRouter.capturedIdentifiers` with `KeySwallowRules.rules` |

Common fixes:

- Keep `row-key` aliases in `KeyAliases` synchronized with every place a key code is consumed as a row action.
- Never treat a bare `Character` as `BindingItem` identity; prefer an explicit `KeyChord` or typed token.
- Always handle the `nil` returned by `ChordComposition.Resolution.shouldSwallow` callers’ optional-looking paths; the property is non-optional, but the underlying reason is composed-only behavior.
- Treat `LatchedTicks.popping`’s `nil` as “no breadcrumb”, not as an error.
- Treat `KeyChord.from(cacheKey:)`’s `nil` as “not a recorded shortcut”, especially for `path:` entries.
- After discarding a mailbox event, reset the panel’s held and latched state on the next drain boundary.

**Section sources**
- [KeyMapper.swift:1-121](file://Kaname/Core/Pure/KeyMapper.swift#L1-L121)
- [KeyEventRouter.swift:1-282](file://Kaname/Core/Pure/KeyEventRouter.swift#L1-L282)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)
- [InputMailbox.swift:1-85](file://Kaname/Core/Pure/InputMailbox.swift#L1-L85)
- [KeyChord.swift:201-420](file://Kaname/Core/Pure/KeyChord.swift#L201-L420)
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)
- [NumericSettingInput.swift:1-22](file://Kaname/Core/Pure/NumericSettingInput.swift#L1-L22)

## Conclusion

The key-composition and input domain layers separate event capture, pure decision-making, and irreversible engine effects. `KeyToken` and `KeyChord` define stable shorthand and chord identity, while `KeyMapper` bridges macOS virtual codes with human-readable tokens. `KeyEventRouter` and `ChordComposition` convert raw keystrokes into an explicit action graph, including the critical distinction between a natural shortcut and one assembled from latched panel ticks.

Gesture state is isolated in `HyperEscape`, `LatchedTicks`, and `ModifierTapTracker`, each returning data that the owner can persist, display, or ignore. `InputMailbox` and `InputWatchdog` protect the keyboard from main-thread wedges without promising perfect panel state recovery. Capture and matching are consolidated in `KeySwallowRules`, `HotkeyMatcher`, and `RowKeyRouter`, so idempotent behavior across platforms and aliases lives in one auditable place.

The strongest invariant is behavioral, not syntactic: chord entry must distinguish a literal letter from a menu-equivalent keystroke. Bare characters may never be treated as recorded row keys, because doing so breaks chord entry and defeats the panel’s purpose as a narrowing interface. Wherever a consumer needs to consume a chord, it should construct a `KeyChord` and test it through `relation(to:)`, `matches` semantics, or the router’s `KeyDownAction` rather than comparing raw characters.