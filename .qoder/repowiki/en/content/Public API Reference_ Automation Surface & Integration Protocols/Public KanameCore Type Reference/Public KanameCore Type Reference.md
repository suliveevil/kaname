# Public KanameCore Type Reference

<cite>
**Referenced Files in This Document**
- [Package.swift](file://Package.swift)
- [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift)
- [KeyEvent.swift](file://Kaname/Core/Pure/KeyEvent.swift)
- [KeyMapper.swift](file://Kaname/Core/Pure/KeyMapper.swift)
- [HyperEscape.swift](file://Kaname/Core/Pure/HyperEscape.swift)
- [LatchedTicks.swift](file://Kaname/Core/Pure/LatchedTicks.swift)
- [InputMailbox.swift](file://Kaname/Core/Pure/InputMailbox.swift)
- [MenuContentPolicy.swift](file://Kaname/Core/Pure/MenuContentPolicy.swift)
- [MenuCachePolicy.swift](file://Kaname/Core/Pure/MenuCachePolicy.swift)
- [MenuShortcutModifiers.swift](file://Kaname/Core/Pure/MenuShortcutModifiers.swift)
- [FavoritesPolicy.swift](file://Kaname/Core/Pure/FavoritesPolicy.swift)
- [RecordingPolicy.swift](file://Kaname/Core/Pure/RecordingPolicy.swift)
- [RestrictedActionPolicy.swift](file://Kaname/Core/Pure/RestrictedActionPolicy.swift)
- [IgnoredCommands.swift](file://Kaname/Core/Pure/IgnoredCommands.swift)
- [PanelBudget.swift](file://Kaname/Core/Pure/PanelBudget.swift)
- [PanelPlacement.swift](file://Kaname/Core/Pure/PanelPlacement.swift)
- [PanelTheme.swift](file://Kaname/Core/Pure/PanelTheme.swift)
- [RowLayout.swift](file://Kaname/Core/Pure/RowLayout.swift)
- [NavigationKey.swift](file://Kaname/Core/Pure/NavigationKey.swift)
- [PanelFilter.swift](file://Kaname/Core/Pure/PanelFilter.swift)
- [PaginationPlan.swift](file://Kaname/Core/Pure/PaginationPlan.swift)
- [PanelSections.swift](file://Kaname/Core/Pure/PanelSections.swift)
- [SearchIndex.swift](file://Kaname/Core/Pure/SearchIndex.swift)
- [SearchScopePlan.swift](file://Kaname/Core/Pure/SearchScopePlan.swift)
- [SearchSortOrder.swift](file://Kaname/Core/Pure/SearchSortOrder.swift)
- [SearchSnapshot.swift](file://Kaname/Core/Pure/SearchSnapshot.swift)
- [SearchResultLimits.swift](file://Kaname/Core/Pure/SearchResultLimits.swift)
- [CatalogQuery.swift](file://Kaname/Core/Pure/CatalogQuery.swift)
- [UsageStatistics.swift](file://Kaname/Core/Pure/UsageStatistics.swift)
- [UsageBreakdown.swift](file://Kaname/Core/Pure/UsageBreakdown.swift)
- [UsageSorting.swift](file://Kaname/Core/Pure/UsageSorting.swift)
- [SemanticVersion.swift](file://Kaname/Core/Pure/SemanticVersion.swift)
- [ArtifactRetentionPolicy.swift](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift)
- [LogRotationPolicy.swift](file://Kaname/Core/Pure/LogRotationPolicy.swift)
- [LogLevelFilter.swift](file://Kaname/Core/Pure/LogLevelFilter.swift)
- [RingBuffer.swift](file://Kaname/Core/Pure/RingBuffer.swift)
- [Sanitizer.swift](file://Kaname/Core/Pure/Sanitizer.swift)
- [KeyFormatter.swift](file://Kaname/Core/Pure/KeyFormatter.swift)
- [MarkdownExporter.swift](file://Kaname/Core/Pure/MarkdownExporter.swift)
- [DescriptionCleaner.swift](file://Kaname/Core/Pure/DescriptionCleaner.swift)
- [DiagModel.swift](file://Kaname/Core/Pure/DiagModel.swift)
- [DiagnosticsRedactor.swift](file://Kaname/Core/Pure/DiagnosticsRedactor.swift)
- [DiagnosticsReportBuilder.swift](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift)
- [CrashLogFormatter.swift](file://Kaname/Core/Pure/CrashLogFormatter.swift)
- [L10n.swift](file://Kaname/Core/Pure/L10n.swift)
- [OverlayMetrics.swift](file://Kaname/Core/Pure/OverlayMetrics.swift)
- [KarabinerPanelSignal.swift](file://Kaname/Core/Pure/KarabinerPanelSignal.swift)
- [PendingModifiers.swift](file://Kaname/Core/Pure/PendingModifiers.swift)
- [KeySwallowRules.swift](file://Kaname/Core/Pure/KeySwallowRules.swift)
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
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

`KanameCore` is the Swift Package product exposing the public API of the project's `Core/Pure` directory as a library target named `KanameCore`. It exists to keep the keyboard event handling, menu scanning heuristics, panel layout arithmetic, diagnostics assembly and statistics logic out of the app's shared mutable state so those parts can be unit tested without AppKit or the main actor.

The target has one consumer target, `KanameCoreTests`, and its own path is `Kaname/Core/Pure`. The package declares Swift 6 language mode with `StrictConcurrency` enabled for that target, so every type that does not require mutation across an isolation boundary becomes a value type by default — no shared mutable fields, no unowned global state, and no accidental data race on a static cache.

This document groups every exported pure symbol by domain: key composition, input primitives, menu content policy, panel layout and filtering, search, statistics and usage, storage/model helpers, formatting and export, diagnostics and reporting, localization and utility models. For each type it records the raw value shape, its conformance requirements (`Codable`, `Hashable`, `CaseIterable`, `Sendable`), valid enumerations and transformation rules, and the stability guarantees imposed by the strict-concurrency build configuration. Only Foundation is used as a runtime dependency inside the pure layer; where CoreGraphics or system constants are required they appear only in clearly separated types such as `OverlayMetrics`, `DiagModel` and `CrashLogFormatter`.

## Project Structure

The package declares the platform constraint macOS 14, a single library product and two targets. The `KanameCore` target maps directly onto `Kaname/Core/Pure`; the test target is under `Tests/KanameCoreTests` and depends only on the library itself.

```mermaid
graph TB
    Package["Package.swift"]
    Core["Target KanameCore<br/>path: Kaname/Core/Pure"]
    Tests["Target KanameCoreTests<br/>path: Tests/KanameCoreTests"]
    Platform[".macOS(.v14)"]
    LanguageMode["Swift 6 language mode"]
    Strict["StrictConcurrency (complete)"]

    Package --> Platform
    Package --> Core
    Package --> Tests
    Core --> LanguageMode
    Core --> Strict
    Tests --> Core
```

**Diagram sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)

**Section sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)

## Core Components

Two foundational type families make the rest of the API meaningful.

### ModifierSet

`ModifierSet` is a bit-packed option set using `Int` as its raw value. Its values follow the macOS convention — Control, Option, Shift, Command — plus `function` for the Globe/Fn key, so ordering is deterministic when the set is turned into an ordered array. It conforms to `OptionSet`, `Hashable`, `Codable`, `Sendable` and `ExpressibleByArrayLiteral`.

| Member | Meaning | Notes |
| --- | --- | --- |
| `.control` | Control modifier | Bit 0 |
| `.option` | Option modifier | Bit 1 |
| `.shift` | Shift modifier | Bit 2 |
| `.command` | Command modifier | Bit 3 |
| `.function` | Globe/Fn modifier | Bit 4; not part of the four filter chips |
| `canonicalOrder` | `[.control, .option, .shift, .command]` | Used to narrow events by the modifier the user is holding |
| `all` | All four filter modifiers | Default narrowing set |
| `displayOrder` | `[.function, .control, .option, .shift, .command]` | Matches how macOS renders a shortcut |
| `isEmpty` | True when the raw value is zero | Constant-time check |

Relevant behaviour:

- `isSuperset(of:)` returns true only when every requested modifier is present.
- `subtracting(_:)` produces a new set with the given bits cleared; this is how a chord builder strips the modifier held during narrowing from a live event.
- `ordered` filters `displayOrder`, producing a stable sequence used by rendering and by the search modifier alias table.
- `count` is the number of modifiers in display order.

All members are `nonisolated`, so the arithmetic can run from the background AX scan, the main actor and the diagnostic queue without any crossing cost.

### KeyToken

A `KeyToken` is a normalised non-modifier key press: a lowercase string such as `"a"`, `"f12"`, `"return"` or `"delete"`. It implements `Hashable`, `Codable`, `Sendable`, `Comparable` and `ExpressibleByStringLiteral`. Case folding happens at construction, so token equality never depends on case. Comparison delegates to `KeyOrder.compare`, which places letters first, then digits, then other printable keys and finally named keys, while grouping `F1…F20` against `F` numerically rather than by plain lexicographic order.

Static tokens include `escape`, `backspace` (mapped internally to the string `"delete"`), `forwardDelete` (`"fdelete"`), and `space`. Note that `backspace` stores `"delete"`, which is what matters for comparisons even though the comment names the physical key.

### KeyStep

One chord step: an optional key plus a modifier set and a list of accepted alternate spellings for layout robustness. It conforms to `Hashable`, `Codable` and `Sendable`, and provides:

| Factory | Purpose |
| --- | --- |
| `init(modifiers:key:alternates:)` | Ordinary construction |
| `modifiersOnly(_:)` | A modifier-only step meaning "the user is still pressing the modifiers" |
| `combo(_: _: alternates:)` | A completed step |
| `isModifierOnly` | True when there is no key yet |
| `matches(_:)` | Equality ignoring alternates; two spellings count as the same step |

Alternates are only spellings. Exact identity ignores them, which is why a rule built from one spelling can match a chord parsed through another.

**Section sources**
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)
- [KeyChord.swift:200-420](file://Kaname/Core/Pure/KeyChord.swift#L200-L420)

## Architecture Overview

The pure surface separates the question "what was pressed?" from "what should happen?". `KeyEvent` is the immutable record of a single key event. `KeyMapper` converts between virtual key codes, unicode characters and stable tokens; `KeyChord` composes a sequence of `KeyStep`s; and `KeyFormatter` renders both forward and back toward display columns. The input path uses `InputMailbox` to bound the message passing between the event-tap thread and the main actor, `HyperEscape` to turn a lone hyper stroke into an Escape gesture, and `PendingModifiers` to separate physically held modifiers from title-bar ticks.

```mermaid
classDiagram
    class ModifierSet {
        +Int rawValue
        +Bool isEmpty
        +isSuperset(other) Bool
        +subtracting(other) ModifierSet
        +ordered [ModifierSet]
        +count Int
    }

    class KeyToken {
        +String raw
    }

    class KeyStep {
        +ModifierSet modifiers
        +KeyToken key
        +[KeyToken] alternates
        +isModifierOnly Bool
        +matches(other) Bool
    }

    class KeyEventKind {
        <<enumeration>>
    }

    class KeyEvent {
        +KeyEventKind kind
        +ModifierSet modifiers
        +KeyToken key
        +UInt16 keyCode
        +Bool isRepeat
        +Date happenedAt
        +String? characters
    }

    class PendingModifiers {
        +ModifierSet held
        +ModifierSet latched
        +ModifierSet union
        +ModifierSet effective
        +Bool isEmpty
    }

    ModifierSet --> KeyToken : "used by"
    KeyStep --> ModifierSet : "owns"
    KeyStep --> KeyToken : "optional"
    KeyEvent --> KeyEventKind : "wraps"
    KeyEvent --> ModifierSet : "carries"
    KeyEvent --> KeyToken : "optional"
    PendingModifiers --> ModifierSet : "combines two"
```

**Diagram sources**
- [KeyEvent.swift:1-20](file://Kaname/Core/Pure/KeyEvent.swift#L1-L20)
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)
- [PendingModifiers.swift:1-41](file://Kaname/Core/Pure/PendingModifiers.swift#L1-L41)

**Section sources**
- [KeyEvent.swift:1-20](file://Kaname/Core/Pure/KeyEvent.swift#L1-L20)
- [KeyMapper.swift:1-121](file://Kaname/Core/Pure/KeyMapper.swift#L1-L121)
- [PendingModifiers.swift:1-41](file://Kaname/Core/Pure/PendingModifiers.swift#L1-L41)

## Detailed Component Analysis

### Key Composition and Input

#### KeyChord family

A chord is a sequence of steps. The public surface is `KeyChord`, whose shape includes the step sequence, methods for building and comparing sequences, a factory for modifier-only chords and a constant representing an empty chord. `KeyChord` conforms to the usual protocol set required by settings persistence and dictionary-key use; `ChordComposition` and `CombosLookup` provide the composition and lookup machinery described by their tests.

For documentation, the important contract is that step identity excludes alternates while matching includes them, so rules and parsed chords agree even when different inputs produce alternate spellings. Chords are always compared by exact step count and step ordering; appending one step to another is a distinct operation from merging a second chord into a single flattened sequence.

#### KeySegment

`KeySegment` is the atomic piece of a chord produced by `KeyFormatter.segments(for:)`. It carries a `Kind` discriminating between modifier keys, separators, labels and the actual key glyph, plus a `text` field. It conforms to `Equatable` and `Sendable`. This segment form lets the panel light up individual glyphs without re-parsing rendered text.

#### KeyEvent and KeyEventKind

`KeyEventKind` has four cases: `.flagsChanged`, `.keyDown`, `.keyUp` and `.interruption`. `.interruption` is the signal that the panel must forget its narrowed world because ownership changed.

`KeyEvent` holds the complete description of one event: its kind, modifier set, decoded key token (nullable), raw virtual key code, repeat flag and timestamp. It also exposes a `characters` field that is populated while the panel owns the keyboard. The key may be nil for exotic keys or pure modifier changes, which is why every consumer has to branch on it.

#### KeyMapper

`KeyMapper` is the bridge between macOS virtual key codes and layout-independent tokens. It maintains a primary table and an automatically derived reverse table keyed by `UInt16 → String` and `String → UInt16`.

| Function | Behaviour |
| --- | --- |
| `token(forKeyCode: UInt16)` | Physical token or nil if unknown |
| `keyCode(for:)` | Reverse lookup for replay |
| `token(forKeyCode: Int64)` | Bounds-checked wrapper |
| `token(keyCode:unicode:modifiers:)` | Best-effort live event token |
| `normalize(character:)` | Character-to-token normalisation |

Live token resolution prefers the unicode character when the modifiers are not Control or Option, so AZERTY and Dvorak users see the key they pressed. Otherwise it falls back to the physical key code. `normalize` rejects C0 control characters and DEL before looking them up, so keys like Escape, Tab and Return continue through to their `kVK_*` mapping rather than colliding with unicode code points. The Power key (`0x7F`) is mapped only to support `RestrictedActionPolicy`; Kaname never replays it.

#### HyperEscape

`HyperEscape` implements the Karabiner-style hyper gesture. Armed time, used-key flag and `dismissWindow` (one second) form the state; `process(modifiers:now:)` returns one of four outcomes.

| Outcome | Condition |
| --- | --- |
| `.arm` | Modifiers equal the full hyper set and nothing is armed |
| `.releaseDismiss` | Released cleanly within the window, never used |
| `.clear` | Used, held too long or released late |
| `.none` | No arm was active |

Callers must call `noteKeyUsed()` when any key is consumed while hyper is armed; otherwise a subsequent clean release would be treated as Escape.

#### LatchedTicks

Title-bar modifier ticks need both a set and a push-down stack. Two functions preserve that invariant:

- `toggling(_:latched:order:)` removes the modifier wherever it appears and undoes it, or appends it to the end and adds it to the set.
- `popping(latched:order:)` returns nil when nothing can be undone, so the caller knows the backtick did not consume the input.

Both return new values; the struct holding them is responsible for assignment, which keeps the two halves synchronized.

#### InputMailbox

A bounded buffer of 32 `KeyEvent`s between the tap thread and the engine. Every `post(_:)` either queues the event or records it as dropped and sets `owesReset`. The drain appends one `.interruption` event whenever a reset was owed, placed last so the engine observes the burst before being told to discard it.

| Field | Contract |
| --- | --- |
| `capacity` | 32 keystrokes |
| `queue` | Private, available after drain |
| `droppedSinceLastDrain` | Reset to zero by drain |
| `owesReset` | Cleared by drain once the reset is appended |
| `totalDropped` | Monotonic counter |
| `isFull` | True at capacity |
| `reset()` | Empties everything without touching timestamps |

The guarantee is that dropping a copy cannot stick a key in another app, because the event was already returned to the system on the tap thread. Order inside a batch is preserved.

#### InputWatchdog and InputMailbox co-operation

`InputWatchdog` tracks whether the input session should be considered healthy; it pairs with the mailbox so a backlog of queued events does not become a permanently wedged session. The pair makes the timeout decision based on elapsed real time rather than on how many events accumulated, since the backlog size is capped by design.

#### PanelFilter and PendingModifiers

`PanelFilter` is an ordered queue of `Token` cases — modifier or letter — with `toggleModifier(_:)`, `appendLetter(_:)`, `popLastToken()`, `clear()`, computed `modifiers` and `letters` views and a `query` string joining lowercase letters and rendered modifier symbols. Because it is a queue, backtracking removes whichever token came last.

`PendingModifiers` separates held modifiers from sticky ones. Its `effective` view drops a lone Shift from `held`, because capital letters arrive with Shift down but that is not a narrowing decision. `union` combines both; `isEmpty` checks `effective`. This distinction is what allows the swallow decision to know which keys belong to the session versus which are typed into a command.

#### Swallow Rules

`SwallowRule` represents one global hotkey with optional tolerant matching. `KeySwallowRules` decides per keystroke through four channels: explicit rules, captured identifiers, captured key codes and captured characters. `identifier(keyCode:modifiers:)` packs the low byte as the modifier mask and the remainder as the key code so two events differing only in modifiers do not collide.

`SwallowedKeyPresses` tracks key codes consumed while a surface is open; `take(_:)` returns true only for the matching release and removes the entry, so later presses are judged against current capture state.

**Section sources**
- [KeyChord.swift:1-420](file://Kaname/Core/Pure/KeyChord.swift#L1-L420)
- [KeyMapper.swift:1-121](file://Kaname/Core/Pure/KeyMapper.swift#L1-L121)
- [HyperEscape.swift:1-59](file://Kaname/Core/Pure/HyperEscape.swift#L1-L59)
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)
- [InputMailbox.swift:1-85](file://Kaname/Core/Pure/InputMailbox.swift#L1-L85)
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [PendingModifiers.swift:1-41](file://Kaname/Core/Pure/PendingModifiers.swift#L1-L41)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)

### Menu Content Policy

#### MenuContentPolicy

This enum models how to walk a menu bar node. Its three thresholds are `maxCommandChildren = 200`, `commandPrefix = 48` and `sampleThreshold = 12`, with `sampleLimit = 8` children read before deciding.

| Method | Input | Returns |
| --- | --- | --- |
| `isDataMenu(title:)` | Raw title | Whether it names a known list of user data |
| `decideDataMenuByTitle(childCount:)` | Child count | Always looks like content; oversized menus visited only up to the command prefix |
| `decideOpenMenu(childCount:)` | Child count | Known small commands; oversized only reads the top entries |
| `decideSubmenu(childCount:sampledShortcut:)` | Child count and sample result | Either skip entirely, visit normally or cap at the command prefix |
| `needsSample(childCount:)` | Child count | Whether sampling is worth doing |

`Decision` is `Equatable` and `Sendable`. It carries `looksLikeContent`, `childrenToVisit` and `keepsShortcutlessChildren`, plus `skipsNodeEntirely`. The public API is `nonisolated`; only integer arithmetic touches it, so it can run during the background Accessibility walk.

#### MenuCachePolicy

A disk-cache fingerprinting policy. `schemaVersion` is currently 6 and bumps whenever scan output changes shape; `entryMaxAge` is 600 seconds; `standInMaxAge` is twelve hours.

| Member | Contract |
| --- | --- |
| `schemaVersion` | Stability contract for cached entries |
| `entryMaxAge` | Ten minutes; scans expire quickly while an app is running |
| `standInMaxAge` | Twelve hours; hidden-menu bar fall-back age |
| `fingerprint(showAppleMenu:)` | Produces the settings fingerprint |
| `isControlCurrent(_:fingerprint:)` | Whole-cache invalidation |
| `isEntryUsable(scannedAt:entryFingerprint:fingerprint:now:)` | Inclusive lower bound, exclusive upper bound |
| `mayStandIn(scannedAt:entryFingerprint:fingerprint:now:)` | Same-age rule at the longer stand-in cap |

Future timestamps are rejected by both age checks so a backwards clock jump cannot resurrect old scans. A future-dated log file is still counted toward size retention, which is deliberately stricter.

#### MenuShortcutModifiers

`MenuShortcutModifiers` is a plain value carrying `modifiers: ModifierSet`, `suppressesCommand: Bool` and `unknownBits: Int`. `knownBits` covers all five bits the decoder recognises. `decode(rawValue:)` sets Shift, Option, Control and Fn according to their bit positions, implies Command unless suppression is set, and records anything outside `knownBits` instead of silently dropping it. The scanner refuses to build a chord when `isComplete` is false.

Known bits by position:

| Bit | Meaning |
| --- | --- |
| 0 | Shift |
| 1 | Option |
| 2 | Control |
| 3 | Suppresses Command |
| 4 | Globe/Fn |

Bits above 4 are unknown and reported. `MenuShortcutModifiers` conforms to `Equatable` and `Sendable`.

#### FavoritesPolicy

`FavoritesPolicy` bundles `showsFavoritesOnly`, `pinToTop` and `canBeFiltered`. Both transform methods accept a generic element and an `isFavorite` predicate, so favorites ranking can be applied over bindings, search results and statistics rows without duplicating the rule. The struct is `nonisolated` and its default values represent the current settings surface.

#### RecordingPolicy

`HotkeyTarget` has five cases: panel, search, switcher, runRow and copyRow. `RecordingDecision` has three cases: consume, cancel and assign(HotkeySpec). `RecordingPolicy` computes the decision and enforces:

- A repeated key-down is swallowed without recording.
- An unmmodified Escape cancels.
- Panel, search and switcher targets require at least one of Command, Option or Control.
- Run and copy row targets reject reserved key codes and bare printable characters without modifiers.

`reservedRowKeyCodes` contains Escape and the arrow keys. The decision table is now reachable from tests without mounting the event tap.

#### RestrictedActionPolicy

`RestrictedAction` is a `String`-backed, `CaseIterable`, `Sendable` enumeration covering sleep, restart, shutdown, lockScreen, logOut, forceLogOut and forceQuit. `Restriction` wraps it in `.allowed` and `.restricted(_)` and exposes `isRestricted` and `action`.

Matching is by chord, never by title, because titles localize and some actions appear twice. The internal `Rule` matches a single `KeyStep`, accepting both directions of alternate spelling. Matching requires exactly one step, so a multi-step chord beginning with a restricted prefix stays runnable.

| Rule | Modifiers | Key | Action |
| --- | --- | --- | --- |
| Sleep | Option + Command | power | sleep |
| Restart | Control + Command | power | restart |
| Shutdown | Control + Option + Command | power | shutdown |
| Lock screen | Control + Command | q | lockScreen |
| Log out | Shift + Command | q | logOut |
| Force log out | Option + Shift + Command | q | forceLogOut |
| Force quit | Option + Command | esc | forceQuit |

`PanelRowRequest` has click, execute, copyShortcut and copyMenuItem. `PanelRowOutcome` resolves those into run, copyShortcut, copyMenuItem, noticeUnsupportedSource, noticeRestricted and noticeNothingToCopy. `PanelRowActionPlan.outcome(request:restriction:source:hasChord:)` is the unified decision table consumed by the panel, palette and RowRunner, so a config-row source cannot be executed from one surface and copied from another.

**Section sources**
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)
- [MenuCachePolicy.swift:1-83](file://Kaname/Core/Pure/MenuCachePolicy.swift#L1-L83)
- [MenuShortcutModifiers.swift:1-49](file://Kaname/Core/Pure/MenuShortcutModifiers.swift#L1-L49)
- [FavoritesPolicy.swift:1-30](file://Kaname/Core/Pure/FavoritesPolicy.swift#L1-L30)
- [RecordingPolicy.swift:1-75](file://Kaname/Core/Pure/RecordingPolicy.swift#L1-L75)
- [RestrictedActionPolicy.swift:1-168](file://Kaname/Core/Pure/RestrictedActionPolicy.swift#L1-L168)

### Panel Layout and Filtering

#### PanelBudget

`PanelBudget.budget(totalRows:pageSize:headings:)` clamps visible rows to the page size and floors headings at zero, returning an `Allocation` with `rows` and `headings`. The purpose is frame stability while narrowing, not pagination — a short list must not reserve a full page of blank space.

#### PanelPlacement

`PanelPlacement` is a `String`-backed, `Codable`, `CaseIterable`, `Hashable`, `Sendable` enumeration with cases coverWindow, fixedSize, fillScreen and besideWindow. Each exposes `titleKey`, mapping to placement localizations.

#### PanelTheme

`PanelTheme` is a `String`-backed, `Codable`, `CaseIterable`, `Hashable`, `Sendable` enumeration with cases system, light and dark. Its custom decoder accepts legacy values paper, graphite, midnight and the current names, mapping them to the current appearance semantics; unknown values fall back to system, which is also the default. The mapping is intentional: existing users keep the appearance they chose rather than jumping to the default.

#### RowLayout

`RowLayout` encodes the geometry of one panel row. Static widths define the gutter (conflict badge, chevron and star): `gutterWidth`, `gutterSpacing`, `horizontalPadding`, `columnGap`, `columnSpacing`, `chevronWidth`, `noteThreshold` and `wideThreshold`.

| Member | Value | Purpose |
| --- | --- | --- |
| `gutterWidth` | 44 pt | Conflict badge, gap, chevron, gap and star |
| `gutterSpacing` | 4 pt | Tighter spacing so all markers fit the slot |
| `horizontalPadding` | 8 pt | Row padding on both sides |
| `columnGap` | 8 pt | Gap between the command and trailing cluster |
| `columnSpacing` | 28 pt | Grid column spacing |
| `chevronWidth` | 8 pt | Sub-level chevron slot |
| `noteThreshold` | 300 pt | Below this, menu path is dropped |
| `wideThreshold` | 380 pt | Above this, menu path gets wider share |

Computed members: `metrics(rowWidth:keyPosition:keyStyle:)`, `rowWidth(contentWidth:columns:spacing:)`, `keyWidthCap(for:)`, and the private width helpers `noteWidth`, `keyWidth` and `clamped(_:lower:upper:)`. The metric struct exposes `rowWidth`, `rowContentWidth`, `showsNote`, `noteWidth`, `keyWidth`, `titleWidth`, `gutterWidth` and `noteHugsChord`.

#### NavigationKey

`NavigationDirection` has up, down, left and right. `NavigationKey.direction(keyCode:modifiers:)` interprets bare arrows and Control-F/B/N/P; `NavigationKey.isSlash(keyCode:modifiers:characters:)` identifies the palette's bare slash entry. Paging keys themselves are not here — they are configurable through `PagingKeyPlan`.

#### PanelFilter

Documented earlier in Key Composition and Input; included here because it is the panel's filter model and participates in search scoring through its `query` property.

#### PaginationPlan

`PaginationPlan` loops pages rather than stopping at ends. It offers `clamped(_:pageCount:)`, `nextPage(from:pageCount:)`, `previousPage(from:pageCount:)` and `moved(from:to:pageCount:)`. A one-page list never moves, so the caller avoids rebuilding when there is nowhere to go. Page counts below one are normalized to one before calculation.

#### PanelSections

`PanelSectionID` distinguishes app commands, system hotkeys and one tool block per `ConfigTool`. `PanelEntry` tags a `PrefixHit` with its section and is `Identifiable`, `Equatable` and `Sendable`. `PanelSections` provides:

| Function | Responsibility |
| --- | --- |
| `hits(for:)` | Wrap binding items as prefix hits |
| `combine(_:sections:)` | Concatenate sections in caller-supplied order |
| `combine(app:system:)` | Two-source convenience form |
| `combine(app:system:tool:)` | Fixed app, then system, then tools |
| `sectionOrder(tool:)` | Ordered section IDs including tools |
| `visible(_:expandedTools:narrowing:)` | Fold out closed tool cards |
| `configToolRows(_:showing:)` | Display-only show/hide |
| `counts(in:)` | Per-section row counts |
| `nonEmptySectionCount(appCount:systemCount:toolCount:)` | Block count used by heading budgets |
| `cardAndHeadingBudget(systemCount:toolCounts:appHeading:)` | Cards and headings for the session |
| `boundary(in:)` | Index after app rows |

Tools are counted individually, up to six, because each draws its own card. Non-empty tool cards count even when folded, because a folded card still renders a titled row.

**Section sources**
- [PanelBudget.swift:1-18](file://Kaname/Core/Pure/PanelBudget.swift#L1-L18)
- [PanelPlacement.swift:1-22](file://Kaname/Core/Pure/PanelPlacement.swift#L1-L22)
- [PanelTheme.swift:1-40](file://Kaname/Core/Pure/PanelTheme.swift#L1-L40)
- [RowLayout.swift:1-128](file://Kaname/Core/Pure/RowLayout.swift#L1-L128)
- [NavigationKey.swift:1-47](file://Kaname/Core/Pure/NavigationKey.swift#L1-L47)
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)
- [PanelSections.swift:1-161](file://Kaname/Core/Pure/PanelSections.swift#L1-L161)

### Search

#### SearchCorpus

`SearchCorpus.Document` holds a `BindingItem`, title haystacks, general haystacks, menu group levels, the item's modifier set and its key-token set. The corpus is constructed once per catalog and searches in two modes:

- `matchingItems(for:)` answers "does this row survive", preserving corpus order and avoiding ranking costs.
- `search(_:limit:)` performs bounded insertion into a sorted list of at most `limit` candidates, avoiding a full sort for thousands of documents.

Public predicates include `matches(token:document:)` and `contains(token:in:)`, plus tokenizer, modifier alias and score lookup tables. The score contract is documented: modifier alias outranks key token, which outranks title bonus, which outrank prefix and substring haystack matches. Score weights are named so tests pin the ordering rather than an undocumented numeric.

Known modifier aliases include `cmd`, `command`, `cm`, `com`, `⌘`, and equivalent forms for Option, Control and Shift. Query splitting treats `+` as whitespace, so compound terms work without escaping.

#### SearchScopePlan

`SearchScopePlan.switched(_:appID:name:isRunning:)` starts a clean snapshot scoped to an app when it is running, otherwise idle. `SearchScopePlan.loadState(for:)` maps `ScanState.permissionDenied` to the palette load state, and every other finished state to ready.

#### SearchSortOrder

`SearchSortOrder` has `byRelevance`, `byModifier` and `byMenuGroup`. Unknown stored values fall back to `byRelevance`, preserving the historical palette behaviour. Its `panelOrder` member is nil for relevance and delegates the two reference-card orders to `PanelSortOrder`, so the palette override and the hint panel order cannot drift apart.

#### SearchSnapshot

`SearchSnapshot` is a single value holding query, results, selection, scroll request, visibility, combo answer, scope fields and loading state. `beginNewSession()` clears all of them, including bumping `scrollRequest` so the first row scrolls into view on every open. The engine-side icon and process handle are deliberately absent from this type.

#### SearchResultLimits

`SearchResultLimits.cappedPerGroup(_:maxItemsPerPage:)` limits per group while keeping ordering intact and treating an empty display group like any other. `SearchResultLimits.title(for:item:namedBy:maxDescriptionLength:)` substitutes the rendered chord when the title is the DescriptionCleaner placeholder, and truncates otherwise.

#### CatalogQuery

`CatalogQuery` carries language, `includeBuiltIn`, `showAppleMenu` and `force`. It is created from an `AppSettingsSnapshot` with `force` defaulted to false, so callers change only the field that differs from the three common "this app, from cache" queries. It conforms to `Equatable` and `Sendable`.

**Section sources**
- [SearchIndex.swift:1-200](file://Kaname/Core/Pure/SearchIndex.swift#L1-L200)
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)
- [SearchSortOrder.swift:1-46](file://Kaname/Core/Pure/SearchSortOrder.swift#L1-L46)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)
- [SearchResultLimits.swift:1-53](file://Kaname/Core/Pure/SearchResultLimits.swift#L1-L53)
- [CatalogQuery.swift:1-16](file://Kaname/Core/Pure/CatalogQuery.swift#L1-L16)

### Statistics and Usage

#### UsageRecord and UsageStatistics

`UsageRecord` holds `count` and `lastUsed`. `UsageStatistics` is a `Codable`, `Equatable`, `Sendable` map from usage key to record, tracking `totalPresses` and pruning to `maxRecords = 800` by last-used. `prune()` sorts records by recency and retains the newest `maxRecords`. `record(usageKey:at:)` updates the record and total atomically. `bundleID(fromUsageKey:)` splits the owning bundle identifier off the pipe-delimited key, defaulting to the wildcard.

Only bundle identifiers, counts and timestamps are stored; raw events and menu titles never enter the statistics store.

#### UsageEntry and UsageBreakdown

`UsageEntry` is `Identifiable`, `Equatable` and `Sendable`, wrapping a usage key, optional title, optional chord, press count and last-used time. `UsageBreakdown.entries(for:records:known:)` joins records against bindings by usage key, recovering a chord from the key when the scan has not seen the command. Unknown keys still receive a row with a nil title, which sorts last by description rather than at the top of an alphabetized list. Sorting prioritizes press count, then title, then usage key.

#### UsageSorting

`UsageSortField` has `shortcut`, `app` and `description`; unknown stored values fall back to `shortcut`. `UsageSorting.entries(_:by:appName:)` sorts a flat list by shortcut, then by app name, then by localized description, falling through to chord order and finally usage key as determinism tie-break. Missing titles sort last by using the maximum Unicode scalar rather than the empty string. Shortcut ordering reuses `PanelOrdering.compare` so the Statistics tab and the panel agree on keyboard order.

**Section sources**
- [UsageStatistics.swift:1-47](file://Kaname/Core/Pure/UsageStatistics.swift#L1-L47)
- [UsageBreakdown.swift:1-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L1-L81)
- [UsageSorting.swift:1-107](file://Kaname/Core/Pure/UsageSorting.swift#L1-L107)

### Storage and Model Helpers

#### SemanticVersion

`SemanticVersion` is a `Comparable`, `Equatable`, `Sendable`, `CustomStringConvertible` value with `major`, `minor` and `patch` integers. The failable initializer accepts leading `v` or `V`, strips pre-release metadata after the first hyphen and build metadata after the first plus sign, then splits on dots. Missing minor and patch default to zero. The comparison tuple makes version ordering straightforward and transitive.

#### ArtifactRetentionPolicy and RetentionCandidate

`RetentionCandidate` is `Equatable` and `Sendable`, carrying file name, modification date and a partial-flag. `ArtifactRetentionPolicy` is `Equatable` and `Sendable` with `keepMostRecent` and `optional maximumAge`. Predefined policies are:

| Policy | Keep | Age limit | Reasoning |
| --- | --- | --- | --- |
| `crashReports` | 20 | None | Repeated crashes tend to recur within days; no age cap preserves the only report of a rare bug |
| `menuCache` | 200 | 90 days | Count bounds growth; stale entries supply titles for usage statistics beyond the front app |

`artifactsToDelete(entries:now:)` applies age first, then count, never deleting a partial fragment or the newest non-partial entry. Newest-first sorting uses filename as tie-break so directory enumeration order cannot affect deletion.

#### LogRotationPolicy and LogFileEntry

`LogFileEntry` is `Equatable` and `Sendable`, with name, date and size. `LogRotationPolicy` is a namespace of pure decisions:

| Member | Purpose |
| --- | --- |
| `filePrefix` / `fileExtension` | File naming constants |
| `retentionDays` | Seven-day retention default |
| `totalLimitBytes` | 20 MiB total cap |
| `dailyFileLimitBytes` | Five MiB daily cap |
| `dayStamp(for:timeZone:)` | Calendar-based day stamp |
| `date(fromDayStamp:timeZone:)` | Parses and validates a stamp |
| `fileName(for:timeZone:)` | Full file name |
| `date(fromFileName:timeZone:)` | Parses file name to date |
| `shouldRollover(currentFileName:now:timeZone:)` | Detects day change |
| `filesToPrune(entries:totalLimit:retentionDays:timeZone:now:)` | Applies retention and size rules |

A calendar-day file belongs to the local calendar day, so the roll time is a parameter. Today's file is never deleted, even when exceeding the size cap, and a future-dated file does not pass the retention test but still counts toward the size limit.

#### LogLevelFilter

`LogLevelFilter.shouldLog(level:verboseEnabled:)` always allows error, warning and info. Debug and verbose are permitted only when `verboseEnabled` is true. High-frequency success paths log at debug level and stay out of the file unless the user opts in.

#### RingBuffer

`RingBuffer<T>` is a `final` class protecting a small array with an `NSLock`. Capacity is validated in the initializer. Operations are `append(_:)`, `snapshot()`, `removeAll()`, plus `count` and `isFull`. Overflow discards the oldest entry. Because the capacity is small, O(n) trimming is cheap and the loop is obvious; concurrency safety exists because diagnostics read from the main engine, the event-tap callback and background queues simultaneously.

**Section sources**
- [SemanticVersion.swift:1-32](file://Kaname/Core/Pure/SemanticVersion.swift#L1-L32)
- [ArtifactRetentionPolicy.swift:1-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L1-L95)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)
- [LogLevelFilter.swift:1-18](file://Kaname/Core/Pure/LogLevelFilter.swift#L1-L18)
- [RingBuffer.swift:1-52](file://Kaname/Core/Pure/RingBuffer.swift#L1-L52)

### Formatting and Export

#### Sanitizer

`Sanitizer` is a `nonisolated` namespace performing idempotent sanitization. `prepare(_:homePrefix:)` neutralizes control characters, replaces the home directory with `~` and applies redaction. `redact(_:)` applies compiled regular expressions in order; `failedPatterns` reports patterns that failed compilation rather than crashing.

| Rule | Target | Replacement |
| --- | --- | --- |
| 1 | URL query keys including api_key, access_token, token, secret, password, signature and session_id | `<redacted>` |
| 2 | Remaining URL query segments | `?<query>` |
| 3 | Bearer and Basic headers | Header word plus `<redacted>` |
| 4 | Bare key-value credential pairs | Key plus `<redacted>` |
| 5 | Email addresses | `<email>` |
| 6 | Hex strings of 32 characters or more | `<hex>` |
| 7 | Base64 blobs of 40 characters or more | `<b64>` |

`stripControlCharacters(_:)` converts non-tab control characters and DEL to spaces. `clamp(_:limit:)` returns an empty string for non-positive limits, otherwise cuts after `limit - 1` characters and appends the ellipsis. All redaction is idempotent: markers contain no payload that the following rules could re-match.

#### KeyFormatter

`KeyFormatter.Style` is `Codable`, `CaseIterable`, `Hashable` and `Sendable`, with `symbols` and `words`. Rendering is exposed as `render(_:style:)` for chords, `render(step:style:)` for single steps, `segments(for:chord:style:)`, `segments(for:step:style:)`, `breadcrumb(for:style:)`, `symbol(for:)`, `word(for:)` and `label(for:style:)`. The constant `noShortcutPlaceholder` is `"—"`.

Modifier rendering follows macOS display order, with Globe shown as the globe glyph. Symbol rendering maps special keys to Unicode arrow and return glyphs; words rendering prints function names and direction arrows while uppercasing single-letter keys. `keyWidthCap(for:)` returns 116 pt for symbols and 132 pt for words, consistent with `RowLayout.keyWidthCap`.

#### MarkdownExporter

`MarkdownExporter.render(appName:items:style:language:generatedAt:timeZone:)` builds a Markdown sheet grouped by display group, escaped for table bars, marking unavailable items and appending a footer linking to the repository. It uses the selected key style and the configured language for the fallback system group name.

#### DescriptionCleaner

`DescriptionCleaner.clean(_:)` replaces tabs, newlines and non-breaking spaces, collapses whitespace, strips a trailing shortcut glyph hint, removes leading plus markers and trims again. Empty results become the placeholder `"—"`. `truncate(_:maxLength:)` returns the original text when `maxLength` is at most one and otherwise prefixes `maxLength - 1` characters followed by the ellipsis.

**Section sources**
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [KeyFormatter.swift:1-146](file://Kaname/Core/Pure/KeyFormatter.swift#L1-L146)
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)
- [DescriptionCleaner.swift:1-45](file://Kaname/Core/Pure/DescriptionCleaner.swift#L1-L45)

### Diagnostics and Reporting

#### DiagLevel and DiagTag

`DiagLevel` is a `Int`-backed, `CaseIterable`, `Comparable`, `Sendable` enumeration from verbose through error, with `character` giving the one-character log marker. `DiagTag` is a `String`-backed, `CaseIterable`, `Sendable` enumeration whose raw value equals the bracketed keyword, so `[tap]`-style greps line up without a mapping table. The tag vocabulary is start, perm, tap, scan, inject, net, run, settings, ui, crash and exit.

#### CrashContext, CrashReport and CrashLogFormatter

`CrashContext` is an immutable record of exception name, reason, signal number, occurrence time, application and macOS versions, model identifier, activity state, recent actions and call stack. `CrashReport` is `Codable` and `Equatable` with format version 1 and stores epoch seconds rather than `Date` so serialization format is explicit and stable.

`CrashLogFormatter.signalName(_:)` translates `SIGABRT`, `SIGSEGV`, `SIGBUS`, `SIGILL`, `SIGFPE` and `SIGTRAP` into human names. `makeReport(context:logTail:logTailError:)` flattens context into a report; `render(_:)` emits pretty-printed JSON with sorted keys. `parsePartial(_:)` reconstructs a minimal fragment written from a signal handler. `unrenderable(_:)` always produces parseable JSON containing an error explanation rather than an opaque empty object.

`PartialCrashInfo` carries app version, build, macOS version, model identifier, process identifier, signal number and timestamp — the smallest possible footprint for the signal path.

#### DiagnosticsRedactor

`DiagnosticsRedactor.redact(_:homePrefix:)` walks a `[String: Any]` tree, runs `Sanitizer.redact` over every string and records the dotted path of every field that changed. `jsonData(_:homePrefix:)` serializes the cleaned tree with pretty printing and sorted keys, attaching `redactedFields` only when something was cut. Keys are trusted project vocabulary and are never walked as values, so a field literally named "token" cannot break redaction. Home-directory replacement is intentionally excluded from `redactedFields` because every report contains one.

#### DiagnosticsReportBuilder

`DiagnosticsReportBuilder.Input` bundles every fact needed for the exported report, including generated timestamp, settings snapshot, permissions, catalog size, frontmost application, panel state, scan metrics, conflict count, usage totals, favorite count, data-folder path, window titles, recovery errors, mirror error and log drop count. `report(_:)` assembles the payload, embeds `SchemaVersion.currentSchemaVersion`, copies sanitized failure patterns, serializes settings through the encoder and catches encoding failures by recording `settingsError` rather than aborting the report. Everything then passes through `DiagnosticsRedactor.jsonData`.

```mermaid
flowchart TD
    Start([Diagnostics input]) --> Assemble["Assemble payload"]
    Assemble --> EncodeSettings["Encode settings snapshot"]
    EncodeSettings --> SettingsOK{"Encoding succeeded?"}
    SettingsOK -->|Yes| Attach["Attach settings blob"]
    SettingsOK -->|No| RecordError["Record settingsError"]
    RecordError --> Attach
    Attach --> Redact["Run DiagnosticsRedactor"]
    Redact --> Changed{"Any field changed?"}
    Changed -->|Yes| Mark["Add redactedFields"]
    Changed -->|No| SkipMark["Leave redactedFields absent"]
    Mark --> Serialize["Pretty-print with sorted keys"]
    SkipMark --> Serialize
    Serialize --> End([JSON Data])
```

**Diagram sources**
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)

**Section sources**
- [DiagModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

### Localization

#### L10nKey

`L10nKey` is a large `String`-backed, `CaseIterable`, `Sendable` enumeration covering every user-visible string: application label, menu items, permission panels, trigger configuration, appearance options, statistics sorting, overlay feedback, search palette, conflicts, third-party configuration tools, combo lookup, diagnostics, live shortcut testing and built-in catalog groups. Every presentation-facing type exposes a `titleKey` property returning the appropriate key, so setting screens render through a single lookup.

#### AppLanguage

`AppLanguage` has system, english and chinese, conforms to `String`, `Codable`, `CaseIterable`, `Hashable` and `Sendable`, and maps to its own `L10nKey`. Many presentation enums carry both `titleKey` and, where applicable, a corresponding localizable choice name.

Localization is accessed through the `L10n` helper provided by the service layer; the pure target only exposes the stable key vocabulary.

**Section sources**
- [L10n.swift:1-200](file://Kaname/Core/Pure/L10n.swift#L1-L200)

### Utility Models

#### OverlayMetrics

`OverlayMetrics` is free of AppKit and SwiftUI. It defines column width, row height, padding, header and footer heights, card chrome, minimum and maximum panel heights, grid stride, reserved screen space and column spacing, plus computed sizing:

| Function | Input | Output |
| --- | --- | --- |
| `fillScreenPageSize(visibleFrame:maxItemsPerPage:)` | Visible frame and page setting | Rows for screen-filling density |
| `rowsPerColumn(panelHeight:cardCount:headingCount:)` | Geometry and chrome | Rows guaranteed to be at least one |
| `fittedPageSize(maxItemsPerPage:columns:panelHeight:cardCount:headingCount:)` | Configuration and geometry | Constrained page size |
| `columns(forWidth:)` | Window width | One to four columns |
| `size(for:state:settings:)` | State and settings | Final panel frame |
| `size(for:state:settings:width:)` | Additional explicit width | Final panel frame |

`budgetCards(for:)` distributes the widest-list budget evenly among columns so frame resizing does not reorder cards while the panel narrows.

#### KarabinerPanelSignal

`KarabinerPanelSignal.payload(panelIsVisible:)` encodes the variable name and value into the exact shell argument expected by `--set-variables`. `desiredState(panelIsVisible:isEnabled:)` is false while disabled even when visible, preventing a stale `1` from suppressing the user's rule until the next launch. The variable name is deliberately one word so hand-written Karabiner rules can match it literally.

#### AppSettingsModel types

`AppSettingsSnapshot` is `Codable`, `Equatable` and `Sendable`, bundling trigger configuration, hint-panel layout, palette layout, shared display preferences, statistics defaults, behavior toggles, paging pairs and diagnostics settings. Its fields cover:

- Trigger mode, modifier-trigger enablement, global-hotkey enablement, gesture type, trigger key, hold delay.
- Panel placement, fixed dimensions, key style, key position, panel order and column count.
- Palette placement, palette key style, palette key position and palette sort order.
- HUD, auto-audit unreachable shortcuts, max items per page, max description length, disabled-item visibility.
- Built-in catalog inclusion, Apple-menu inclusion, usage sort field, language, excluded bundles, login-at-launch, ignored commands, theme, favorites configuration, run and copy row keys, paging pairs, configuration-file scanning, Karabiner panel signaling, configuration-tool visibility, diagnostics and verbose logging, Dock icon preference.

Two ranges constrain typed input: `maxItemsPerPageRange` is 6 through 60, and `maxDescriptionLengthRange` is 8 through 80. Defaults are chosen so upgraded installations behave the same way: missing settings fall back to safe values rather than failing.

`HotkeySpec` is `Codable`, `Hashable` and `Sendable`, carrying `keyCode` and `modifiers`. Its `chord` property derives a `KeyChord` from the virtual key code, using a synthetic token when the code is unmappable. `matches(keyCode:modifiers:)` treats the Enter key and keypad Enter as interchangeable in both directions. `capturedIdentifiers` expands every compatible Enter variant into the captured set. Preset defaults cover panel activation, search, switcher, row run, row copy and the legacy pair.

Other related settings-domain types include `KeyPosition`, `RowAction`, `TriggerMode`, `TriggerGesture`, `TriggerKey`, `PagingPair`, `PanelPlacement`, `PanelTheme`, `SearchSortOrder`, `UsageSortField` and `AppLanguage`. They share a consistent pattern: `String`-backed where they are persisted, `CaseIterable` where settings screens enumerate choices, `Hashable` for dictionary use, `Sendable` for cross-isolation passing and a custom `init(from:)` when legacy values must be mapped rather than rejected.

**Section sources**
- [OverlayMetrics.swift:1-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L1-L164)
- [KarabinerPanelSignal.swift:1-40](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L1-L40)
- [AppSettingsModel.swift:1-260](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L260)

### IgnoredCommands

`IgnoredCommand` records the command pattern matched by `IgnoredCommands` membership checking. It participates in the settings graph alongside the exclusion list and the suggestion resolver, and is represented in the UI through dedicated ignored-command locals. Its shape determines whether a match is a bundle identifier, a localized action name or a chord, which drives both the suggestion grammar and the matcher.

**Section sources**
- [IgnoredCommands.swift](file://Kaname/Core/Pure/IgnoredCommands.swift)

## Dependency Analysis

Only Foundation is imported directly by the types examined here. OverlayMetrics additionally imports CoreGraphics because panel frame math needs `CGFloat` and `CGSize`; Diagnostic and Crash types import only Foundation and system constants where absolutely required. No UIKit, SwiftUI, Karabiner SDK, accessibility framework or network library appears in the pure API surface.

```mermaid
graph LR
    Foundation["Foundation"]
    CG["CoreGraphics"]
    MS["ModifierSet"]
    KT["KeyToken"]
    KS["KeyStep"]
    KF["KeyFormatter"]
    SFM["MenuShortcutModifiers"]
    CMP["MenuContentPolicy"]
    MCP["MenuCachePolicy"]
    SAP["ArtifactRetentionPolicy"]
    LRP["LogRotationPolicy"]
    SAN["Sanitizer"]
    DR["DiagnosticsRedactor"]
    OVM["OverlayMetrics"]
    AS["AppSettingsModel"]

    Foundation --> MS
    Foundation --> KT
    Foundation --> KS
    Foundation --> KF
    Foundation --> SFM
    Foundation --> CMP
    Foundation --> MCP
    Foundation --> SAP
    Foundation --> LRP
    Foundation --> SAN
    Foundation --> DR
    CG --> OVM
    MF --> AS
```

**Diagram sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)
- [OverlayMetrics.swift:1-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L1-L164)
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)

External consumption follows a clear direction. Callers construct these values and pass them to services that own I/O, networking, AppKit, Accessibility enumeration and file systems. The pure side returns new values; the service side assigns them. Circular dependencies are avoided because no pure type imports the engine, storage or presentation layers.

| Consumer | Direction | Reason |
| --- | --- | --- |
| Keyboard monitor | Reads | Swallow rules and navigation |
| AX scanners | Read | Content policy, cache policy and description cleaning |
| Engine | Reads and mutates owned copies | Policies, snapshots, budgets and filters |
| Presentation | Reads | Formatters, metrics and localization keys |
| Tests | Construct freely | Every mutating function takes its inputs explicitly |
| Services | Own I/O | Nothing here touches files or networks |

**Section sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)

## Performance Considerations

Several algorithms are documented by their complexity rather than measured at runtime, and a few have explicit bounds designed around worst-case inputs.

| Type | Cost characteristic | Why it matters |
| --- | --- | --- |
| `SearchCorpus.search(_:limit:)` | Bounded insertion at O(k log k) for the kept window | Avoids sorting thousands of documents per keystroke |
| `SearchIndex.contains(token:in:)` | Exact, prefix, substring then subsequence | Short-circuits before subsequence cost |
| `SearchResultLimits.cappedPerGroup(_:maxItemsPerPage:)` | Single pass, hash-map group counting | Applied after ranking |
| `MenuContentPolicy.decideSubmenu(childCount:sampledShortcut:)` | Constant time | Called for every menu node |
| `InputMailbox.post(_:)` | O(1) append, early return at capacity | Burst traffic produces one hop, not one per event |
| `RingBuffer.append(_:)` | O(1) with a bounded O(n) trim | n equals capacity, not event volume |
| `LogRotationPolicy.filesToPrune(...)` | Sorting by date, one pass through survivors | Daily rotation runs infrequently |
| `UsageStatistics.prune()` | Sorts at most 800 records | Happens only after incrementing |
| `Sanitizer.redact(_:)` | One pass over the compiled pattern table | Applied once at the write boundary |

The largest algorithmic risk is `SearchCorpus.search`, which guards against negative limits before allocating the top list and reserves capacity for the kept portion. `SearchIndex.tokens(in:)` does not allocate intermediate arrays larger than the number of query terms. `RingBuffer` uses an array rather than a circular index because capacity 30 makes direct indexing simpler and the O(n) shift negligible compared to I/O.

`MenuCachePolicy` prevents unbounded disk growth through `entryMaxAge` and `standInMaxAge`, while `ArtifactRetentionPolicy.menuCache` caps retained apps at 200. Log retention is bounded by seven days and 20 MiB by default. The 800-record usage cap prevents statistics from growing proportionally to install age.

## Troubleshooting Guide

Three categories of diagnostic failure are surfaced explicitly.

### Sanitizer failed patterns

`Sanitizer.failedPatterns` is populated only when a compiled rule pattern does not validate. It is emitted into the in-app diagnostics section and into the exported archive's session information. A broken pattern degrades to skipping one rule rather than crashing at the first log line, because a logger crash would otherwise prevent any report from reaching the user. Every test run verifies that no rule fails at compile time, so this array is normally empty in development.

### Diagnostics redaction gaps

`DiagnosticsRedactor` reports every changed field by dotted path. If a reader sees a sensitive value with no corresponding `redactedFields` entry, the issue is a path the walker does not descend into — usually a type outside `[String: Any]`, `[Any]` or `String` — rather than a missing regex. A field whose name happens to be a credential word cannot break redaction, because only values are walked.

### Crash report completeness

A crash report may legitimately omit several fields. `recentActionsError` explains an empty action mirror caused by unreadable disk state. `logTail` may be nil when no log file exists for that day, and `logTailError` explains a read failure when one did exist. Both are absent when nothing went wrong, so presence is the signal. `parsePartial(_:)` returns nil when the fragment is too damaged to trust; `unrenderable(_:)` always returns parseable JSON describing the failure.

### Common behavioral diagnostics

| Symptom | Likely cause | Check |
| --- | --- | --- |
| Panel ignores Backspace | `LatchedTicks.popping(latched:order:)` returned nil | Ensure the title bar tick stack is updated together with the set |
| Panel never closes on hyper release | `usedKey` was set or the release exceeded one second | Confirm `noteKeyUsed()` only fires after a consumed key |
| Search returns no matches for a modifier | Alias table does not recognize the token | Compare against the known modifier aliases |
| Cached rows are older than ten minutes | Cache entry expired, not settings fingerprint mismatch | Compare `entryFingerprint` against `MenuCachePolicy.fingerprint(showAppleMenu:)` |
| Log lines disappear under volume | Ring buffer overflow before drain | Inspect `droppedSinceLastDrain` and `totalDropped` |
| A global hotkey does not fire | Tap swallowing rules match it | Verify `KeySwallowRules.shouldSwallow(keyCode:modifiers:characters:)` |
| Menu bar commands flood the panel | `MenuContentPolicy` sampled shortcuts | Confirm the node exceeds `maxCommandChildren` and the sample result |
| Config-tool rows run accidentally | Wrong outcome from `PanelRowActionPlan` | Verify `restriction` and `source` arguments |

**Section sources**
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)
- [InputMailbox.swift:1-85](file://Kaname/Core/Pure/InputMailbox.swift#L1-L85)
- [MenuCachePolicy.swift:1-83](file://Kaname/Core/Pure/MenuCachePolicy.swift#L1-L83)
- [KeySwallowRules.swift:1-101](file://Kaname/Core/Pure/KeySwallowRules.swift#L1-L101)

## Conclusion

`KanameCore` is a carefully bounded library. Its public surface is organized around stable value types rather than actors and shared objects, which is exactly what Swift 6 strict concurrency enables without annotation. Every type documented here is either a descriptor of user intent — a chord, a policy, a menu decision or a settings field — or a computation taking explicit inputs and returning explicit outputs. Mutation happens through pure functions that accept the old state and return the new state, making caches deterministic and making test fixtures cheap to construct.

The concurrency contract is the strongest guarantee this API provides. `nonisolated` structs and enums are value-only by construction; `Sendable` conformance confirms the absence of shared mutable state; `CaseIterable` makes setting screens enumerable from one declaration; `Codable` survives schema migration when combined with a custom `init(from:)` that maps legacy values. Versioning is explicit in three places: `SemanticVersion` compares releases, `MenuCachePolicy.schemaVersion` invalidates cached scans, and `CrashReport.currentFormat` lets a reporter refuse an unrecognized payload.

Stability expectations are equally explicit. New menu content decisions fail to compile if they introduce non-sendable state, new log rotation thresholds are parameterized rather than hard-coded into callers, `MenuShortcutModifiers.decode` reports unknown bits instead of dropping them and `Sanitizer` skips broken rules with a named failure rather than crashing. Deprecation is handled through mapping initializers and migration fields such as `PanelTheme`'s legacy color names, `SearchSortOrder`'s `byRelevance` fallback and `AppSettingsSnapshot`'s missing-key defaults.

The practical consequence for consumers is predictable. Build one value, pass it into a pure function, compare its result, and let the owning service apply it to the mutable state. Anything else — sharing a `ModifierSet` across threads, caching a `SearchCorpus` across sessions or mutating a `RingBuffer` from the event tap without synchronization — immediately violates the contract enforced at compile time.