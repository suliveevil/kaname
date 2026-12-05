# Conflict Detection & Resolution Types

<cite>
**Referenced Files in This Document**
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [ShortcutLayer.swift](file://Kaname/Core/Pure/ShortcutLayer.swift)
- [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift)
- [LiveTestVerdict.swift](file://Kaname/Core/Pure/LiveTestVerdict.swift)
- [ShortcutTestSession.swift](file://Kaname/Core/Pure/ShortcutTestSession.swift)
- [TapHealth.swift](file://Kaname/Core/Pure/TapHealth.swift)
- [TapDiagnostics.swift](file://Kaname/Core/Pure/TapDiagnostics.swift)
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

This document describes the pure Swift domain types behind Kaname's conflict detection, shortcut testing, and event-tap diagnostics. They live under `Kaname/Core/Pure` so they have no AppKit or operating-system dependencies and can be exercised directly by unit tests.

The group answers four questions during normal use:

| Question | Owner | Output |
|---|---|---|
| What kind of clash is this, and where does the user fix it? | `ConflictCategory.classify(_:)` | A ranked `ConflictCategory`. |
| If several bindings claim one combo, which wins — or why cannot we say? | `LayerVerdict.evaluate(_:)` | `winner(itemID:layer:)`, `tied(itemIDs:layer:)`, or `menuOrder`. |
| Where in the global keyboard stack does a binding hook? | `ShortcutLayer.classify(_:)` | One of `driver`, `eventTap`, `system`, `globalHotKey`, `otherGlobal`, or `menuItem`. |
| Who owns a chord, and did anything else want it too? | `ComboLookup` | Free, claimed, or nothing found at all. |

`LiveTestVerdict` and `ShortcutTestSession` add the empirical half: instead of guessing from config files, they record what a real keypress did and translate that into plain verdicts. `TapHealth` and `TapDiagnostics` keep track of an event tap that the operating system disables when its callback becomes unresponsive.

## Project Structure

```mermaid
graph TB
    subgraph "Conflict detection"
        CD["ConflictDetector"]
        CC["ConflictCategory"]
        LV["LayerVerdict"]
        SL["ShortcutLayer"]
    end

    subgraph "Ownership lookup"
        CL["ComboLookup"]
        CQ["ComboQuery"]
    end

    subgraph "Empirical testing"
        STS["ShortcutTestSession"]
        LTV["LiveTestVerdict"]
        LTO["LiveTestObservation"]
    end

    subgraph "Event tap health"
        TH["TapHealth"]
        TD["TapDiagnostics"]
        TR["TapRecovery"]
    end

    CD --> CC
    CD --> SL
    CC --> SL
    LV --> SL
    CL --> CQ
    STS --> LTV
    STS --> LTO
    LTV --> SL
    TD --> TR
```

**Diagram sources**
- [ConflictDetector.swift:1-321](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L321)
- [ShortcutLayer.swift:1-87](file://Kaname/Core/Pure/ShortcutLayer.swift#L1-L87)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)
- [ShortcutTestSession.swift:1-211](file://Kaname/Core/Pure/ShortcutTestSession.swift#L1-L211)
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)

## Core Components

### `ConflictCategory` and the ranking menu

`ConflictCategory` is backed by raw values, and its explicit ordering is the public contract that keeps the conflict list stable even if cases are inserted or removed:

| Value | Case | Meaning and direction of resolution |
|---|---|---|
| `0` | `menuOrder` | Only one app's menu items overlap. Nothing is broken; the frontmost app decides. |
| `1` | `systemShadow` | A macOS symbolic hotkey shadows an app menu item. Resolve in System Settings → Keyboard → Shortcuts. |
| `2` | `toolShadow` | An installed tool shadows an app menu item. Resolve in that tool's configuration. |
| `3` | `toolSelfOverlap` | One tool binds the same combo twice. Resolve inside that tool. |
| `4` | `systemVsSystem` | Two macOS shortcuts collide. Rare, but a separate problem from everything else. |
| `5` | `systemVsTool` | A macOS shortcut and an always-on tool both claim the combo. |
| `6` | `toolVsTool` | Two always-on tools claim the same combo; equal layers fall back to registration order. |

`classify(_:)` first classifies every binding into a `ShortcutLayer`, separates out always-on bindings, and then reasons about composition:

```mermaid
flowchart TD
    Start(["Classify items"]) --> ClassifyLayers["Map each BindingItem to a ShortcutLayer"]
    ClassifyLayers --> FilterAlwaysOn["Keep only isAlwaysOn layers"]
    FilterAlwaysOn --> Empty{"Any always-on?"}
    Empty -->|No| MenuOrder["Return .menuOrder"]
    Empty -->|Yes| CountSystem["Count .system entries among always-on"]
    CountSystem --> Single{"Only one always-on binding?"}
    Single -->|Yes| SystemCheck{"It is macOS?"}
    SystemCheck -->|Yes| SystemShadow["Return .systemShadow"]
    SystemCheck -->|No| ToolShadow["Return .toolShadow"]
    Single -->|No| CheckTools["Collect config tools of always-on bindings"]
    CheckTools --> SelfOverlap{"All always-on bindings come<br/>from exactly one tool?"}
    SelfOverlap -->|Yes| ToolSelfOverlap["Return .toolSelfOverlap"]
    SelfOverlap -->|No| SystemVsSystem{"Are there any tool bindings?"}
    SystemVsSystem -->|No| SystemVsSystemCase["Return .systemVsSystem"]
    SystemVsSystem -->|Yes| ToolVsTool{"Are there any system bindings?"}
    ToolVsTool -->|No| ToolVsToolCase["Return .toolVsTool"]
    ToolVsTool -->|Yes| SystemVsTool["Return .systemVsTool"]
    SystemShadow --> End(["Done"])
    ToolShadow --> End
    ToolSelfOverlap --> End
    SystemVsSystemCase --> End
    ToolVsToolCase --> End
    SystemVsTool --> End
    MenuOrder --> End
```

`isRealConflict` is false only for `menuOrder`; `isAlwaysOnPair` is true once `toolSelfOverlap` starts, which is where both sides really stay active regardless of focus.

**Section sources**
- [ConflictDetector.swift:108-200](file://Kaname/Core/Pure/ConflictDetector.swift#L108-L200)

### `LayerVerdict.evaluate(_:)` and why ties leave the winner undecided

`LayerVerdict` is intentionally conservative:

```mermaid
flowchart TD
    Start(["Evaluate items"]) --> NonEmpty{"Items non-empty?"}
    NonEmpty -->|No| Nil(["Return nil"])
    NonEmpty -->|Yes| MapLayers["Map each item to ShortcutLayer"]
    MapLayers --> Lowest["Find lowest layer present"]
    Lowest --> MenuLowest{"Is lowest layer menuItem?"}
    MenuLowest -->|Yes| MenuOrder(["Return .menuOrder"])
    MenuLowest -->|No| Contenders["Filter bindings on the lowest layer"]
    Contenders --> One{"Exactly one contender?"}
    One -->|Yes| Winner(["Return .winner(itemID:layer:)"])
    One -->|No| Tied(["Return .tied(itemIDs:layer:)"])
```

A tie means “the input says these bindings sit at the same depth.” Because the file system does not record registration order, the API deliberately returns `tied(itemIDs:layer:)` instead of pretending one wins. Callers must therefore preserve original order and let whichever was registered earlier take precedence, or escalate to a live test when the difference matters.

`winningItemID` is `nil` for both `tied` and `menuOrder`, so callers can branch solely on whether there is a single confident owner.

**Section sources**
- [ConflictDetector.swift:17-71](file://Kaname/Core/Pure/ConflictDetector.swift#L17-L71)

### Why `BindingConflict` carries IDs rather than item copies

`BindingItem` conforms to `Hashable`, but its identity is not stable across rescans: a copy made before the user switches apps is stale the moment the next scan produces new values. Keeping one would create hidden aliases and make equality meaningless. Instead, `LayerVerdict` and `BindingConflict` carry only the stable string identifier, and the caller re-resolves the current object when needed.

The same reasoning appears in the scoped id used when the same chord clashes in more than one app: without including the owner, SwiftUI would merge those rows and draw whichever happened to be processed first.

**Section sources**
- [ConflictDetector.swift:1-15](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L15)
- [ConflictDetector.swift:202-260](file://Kaname/Core/Pure/ConflictDetector.swift#L202-L260)

### `ShortcutLayer` classification

`ShortcutLayer` encodes the known event stack and ranks it by raw value, so lower values receive the key sooner. Classification prefers the explicit `configTool.layer`, because `.configFile` lumps six scanners together and only the scanner knows the correct position:

| Layer | Raw value | Hook point | Typical source |
|---|---|---|---|
| `driver` | `0` | Virtual HID driver beneath macOS | Karabiner-Elements |
| `eventTap` | `1` | CGEvent tap, before symbolic shortcuts | skhd, BetterTouchTool, Keyboard Maestro |
| `system` | `2` | macOS symbolic hotkeys | System Settings |
| `globalHotKey` | `3` | Carbon global hotkeys | Hammerspoon, Alfred |
| `otherGlobal` | `4` | Unknown always-on hook | `.configFile` |
| `menuItem` | `5` | Frontmost application menus | `.menu`, `.builtIn`, `.user` |

`isAlwaysOn` is everything except `menuItem`, and `isSystemLayer` is strictly `.system`. Both are needed to distinguish macOS from a third-party installer in the same `alwaysOn` bucket.

**Section sources**
- [ShortcutLayer.swift:1-87](file://Kaname/Core/Pure/ShortcutLayer.swift#L1-L87)

### `ComboLookup`: owners, free combos, and deliberate strictness

`ComboQuery` converts a user query into a `KeyChord`, but only when the grammar is valid:

- Every token must be a modifier or a supported key name.
- Exactly one key must be present.
- At least one modifier must be present.

This means a bare word like `safari` stays a text search, and `cmd safari` does not accidentally become a combo. Glyphs such as `⌘` are mapped to words before splitting, so `⌘⇧4` and `cmd shift 4` parse the same way.

`ComboLookup` then finds owners using the cache-key grouping key that `ConflictDetector` already uses, so a direct lookup and the conflict list cannot disagree:

```mermaid
sequenceDiagram
    participant Caller as "Caller"
    participant Combo as "ComboLookup"
    participant Query as "ComboQuery"
    participant Items as "BindingItem[]"

    Caller->>Combo: answer(forQuery: "cmd shift 4", in: items)
    Combo->>Query: chord(from: "cmd shift 4")
    alt Modifier + exactly one key
        Query-->>Combo: KeyChord.combo(...)
    else Grammar invalid
        Query-->>Combo: nil
    end
    alt Lookup result is nil
        Combo-->>Caller: nil (plain-text search)
    else Valid chord
        Combo->>Items: filter matching cacheKey
        Combo-->>Caller: Answer.free or Answer.claimed(owners)
    end
```

A single owner is *not* reported as a conflict. That asymmetry is intentional: the conflict list is designed to surface things nobody wants, while `ComboLookup` exists specifically to give useful feedback about chords nobody else claims.

`owners(of:in:)` deduplicates by binding id and preserves input order. This matters because the palette may call the lookup with its own rows plus the external system and tool rows; ownership is a set of bindings, not a count of arrays mentioning one.

**Section sources**
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)

### `LiveTestObservation` and `LiveTestVerdict`

`LiveTestObservation` is the raw measurement produced by the AppKit side: what chord arrived, whether it reached the tail of the event-tap chain, which app activated immediately after, and which app was frontmost when the press started. None of this assumes anything about who caused the activation.

`LiveTestVerdict.evaluate(...)` translates that observation against the current scan results:

```mermaid
flowchart TD
    Start(["Evaluate observation"]) --> Present{"Observation exists?"}
    Present -->|No| NothingSeen(["Nothing seen"])
    Present -->|Yes| ChordMatch{"Observed chord equals<br/>expected chord?"}
    ChordMatch -->|No| Rewritten(["Rewritten(expected, observed)"])
    ChordMatch -->|Yes| Tail{"Reached tail of tap chain?"}
    Tail -->|No| Swallowed(["Swallowed by event tap<br/>candidates from current scan"])
    Tail -->|Yes| Activated{"Something came to the front?"}
    Activated -->|Yes| MatchOwn{"That app claims this combo<br/>in the current scan?"}
    MatchOwn -->|Yes| ReachedAppTrue(["Reached app, came to front"])
    MatchOwn -->|No| Unregistered(["Unregistered app"])
    Activated -->|No| FrontMenu{"Frontmost app had a menu item<br/>for this combo?"}
    FrontMenu -->|Yes| ReachedAppFalse(["Reached app, already frontmost"])
    FrontMenu -->|No| Survived(["Survived unclaimed,<br/>event-tap candidates ruled out"])
```

The tone hierarchy is:

| Tone | Verdict shape | Meaning |
|---|---|---|
| `confirmed` | Exactly one swallowed candidate, or a visible app reaction. | We watched it happen. |
| `informative` | Multiple tapped candidates, unregistered app, rewritten chord, or a menu hit while the app was already focused. | Something real but short of proof. |
| `inconclusive` | The key survived every event tap without visible consequence, or no key arrived. | It vanished somewhere an observer cannot follow. |

Because a macOS system shortcut can swallow a key below the level an external tap can observe, the verdict names that blind spot rather than declaring a possibly wrong winner. This is why `LiveTestVerdict` coexists with `LayerVerdict`: the former replaces the latter where actual evidence exists, and admits its limitations otherwise.

`confirmedItemID` is populated only for the clear case where one specific row can be marked. Every hedged verdict leaves it `nil` so the UI will not mark an uncertain row as settled.

**Section sources**
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)

### `ShortcutTestSession`: lifecycle, state machine, and pairing rules

The session owns three timing constraints rather than hard-coded delays spread through the event handler:

| Constant | Value | Role |
|---|---|---|
| `listenWindow` | `15` seconds | How long the user may press something before the window closes. |
| `settleNanoseconds` | `600_000_000` | Time to wait after the head tap for the tail tap and any app activation. |
| `tailPairingNanoseconds` | `50_000_000` | Window allowing a tail sighting arriving before the head to belong to the same press. |

Its lifecycle is five states plus the unusable condition:

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Listening : begin(chord, permissionGranted)
    Idle --> Unavailable : begin without accessibility permission
    Listening --> Unavailable : abortTapsUnavailable
    Listening --> Listening : tick
    Listening --> Finished : settle
    Listening --> Unavailable : tick reaches zero
    Finished --> Idle : cancel
    Unavailable --> Idle : cancel
```

`begin(chord:permissionGranted:)` stores the target chord and opens a `listening` window unless accessibility is missing, in which case the reason string travels through the state rather than throwing. `tick(remaining:)` drives the countdown and finishes the session with no observation when the window closes.

`keyAtHead(...)` rejects modifier-less keys because they are ordinary typing, and only pairs an early tail sighting when the cache keys match within `tailPairingNanoseconds`. `keyAtTail(_:)` buffers a tail sighting before any head arrives so a late-driven run loop does not lose it.

`appActivated(bundleID:name:selfBundleID:)` deliberately ignores activations belonging to the testing process itself and ignores the app that was already frontmost before the press — those are focus settling, not reactions.

`verdict(for:items:ownerNameForBundleID:)` reads the finished observation but defers presentation logic back to `LiveTestVerdict`. That separation is why the same decision tree can be tested without a keyboard.

**Section sources**
- [ShortcutTestSession.swift:1-211](file://Kaname/Core/Pure/ShortcutTestSession.swift#L1-L211)

### `TapHealth`: limiting recoveries to prevent input freezes

When an event-tap callback blocks, macOS eventually reports that the tap has been disabled. Re-enabling it immediately while the underlying problem persists can freeze the whole input stream, because newly installed taps participate in the same timeout path and block subsequent events until their callback runs.

`TapHealth.recordDisable(trusted:now:)` implements a one-shot recovery budget:

- If accessibility was revoked (`trusted == false`), it replies `.tearDown` immediately — a tap created by this process needs that permission, and retrying costs the input stream.
- It increments `consecutiveDisables` and indexes into `backoff`. With `backoff = [0]`, a single disable returns `.reEnable(after: 0)`; a second disable inside the recovery window returns `.tearDown`.
- Events received before `recoveryWindow` elapsed do **not** reset `consecutiveDisables`. During the fragile period, only a sustained run of activity counts as proof that the tap is serving.

`giveUpAfter` is derived from the backoff length plus one, so the policy documents itself: number of disallows tolerated equals the number of recoveries offered.

`TapRecovery` distinguishes between “try again” and “remove the tap entirely”, and `TapHealth.reset()` clears history for a freshly created tap.

**Section sources**
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)

### `TapDiagnostics`: the line that diagnoses a freeze

Every diagnostic records the fields needed to distinguish genuinely transient failures from a systematically broken tap:

| Field | Purpose |
|---|---|
| `attempt` | Which disable in the current episode, counting from one. Stops climbing when a bug prevents reaching the backoff limit. |
| `trusted` | The process's view of Accessibility. Reads `true` even when the system is refusing events, so the two values together identify stale taps. |
| `enabled` | What the system believes. Disagreement with `trusted` is the signal that the local handle is stale. |
| `stoodForMilliseconds` | Survival time since last enable. Milliseconds points to delivery problems; seconds point to a fresh episode. |
| `recovery` | The decision this type computed. |

`detail` omits the recovery decision so the same string can anchor teardown logs without repeating that the tap was dropped. The enum payload is deliberately minimal so a single pinned line can replay the diagnosis without surrounding context.

**Section sources**
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)

## Architecture Overview

```mermaid
graph TB
    Client["Engine client"]
    CD["ConflictDetector.conflicts(in:external:)"]
    CC["ConflictCategory.classify(items)"]
    LV["LayerVerdict.evaluate(items)"]
    SL["ShortcutLayer.classify(BindingItem)"]
    CL["ComboLookup.answer(for:in:)"]
    LQ["ComboQuery.chord(from:)"]
    STS["ShortcutTestSession"]
    LTV["LiveTestVerdict.evaluate(observation,...)"]
    TH["TapHealth"]
    TD["TapDiagnostics"]
    TI["TapRecovery"]

    Client --> CD
    CD --> CC
    CD --> LV
    CC --> SL
    LV --> SL
    Client --> CL
    CL --> LQ
    Client --> STS
    STS --> LTV
    Client --> TH
    TH --> TD
    TH --> TI
```

**Diagram sources**
- [ConflictDetector.swift:278-321](file://Kaname/Core/Pure/ConflictDetector.swift#L278-L321)
- [ShortcutLayer.swift:49-62](file://Kaname/Core/Pure/ShortcutLayer.swift#L49-L62)
- [ComboLookup.swift:98-134](file://Kaname/Core/Pure/ComboLookup.swift#L98-L134)
- [ShortcutTestSession.swift:87-135](file://Kaname/Core/Pure/ShortcutTestSession.swift#L87-L135)
- [LiveTestVerdict.swift:63-123](file://Kaname/Core/Pure/LiveTestVerdict.swift#L63-L123)
- [TapHealth.swift:55-78](file://Kaname/Core/Pure/TapHealth.swift#L55-L78)

## Detailed Component Analysis

### End-to-end example 1: two tools colliding resolves to `tied`

Scenario: two installed tools register the same combo through their own configuration files.

Input: an `items` array with at least two `BindingItem`s whose `chord.cacheKey` matches and whose `configTool` differs.

Processing:

1. `conflicts(in:items:external:)` groups by chord cache key and discards buckets containing only identical entries.
2. Each `BindingConflict` sorts its members by layer, then title, so the most likely winners appear first.
3. `ConflictCategory.classify(items)` counts always-on bindings. Both tools are always-on, so the initial branch does not apply.
4. The tools collected from the always-on bindings are all instances of the same scanner tool, but `tools.count == alwaysOn.count` requires *every* always-on binding to come from tools. If the bucket contains only tool bindings and at most one distinct tool, `classify` returns `.toolSelfOverlap`; with two different tools it falls through to `.toolVsTool`.
5. `LayerVerdict.evaluate(items)` maps each item to a `ShortcutLayer`. For `.configFile` scanners, the tool supplies `.otherGlobal`, so both map to the same layer.
6. Exactly one lowest layer exists, but more than one binding sits on it. There is no winner, so the result is `tied(itemIDs:layer:)`.

Expected output:

| Field | Value |
|---|---|
| Category | `.toolVsTool` or, when both bindings come from the same tool, `.toolSelfOverlap`. |
| Verdict | `.tied(itemIDs: [...], layer: .otherGlobal)`. |
| `winningItemID` | `nil`. |
| `ownerCount` | Number of distinct `configTool.rawValue` or `appBundleID` values plus `*` for app-scoped entries. |

The caller must compare indices in the originally ordered array, or perform a live test, to pick a winner. Neither change alone is safe.

**Section sources**
- [ConflictDetector.swift:202-276](file://Kaname/Core/Pure/ConflictDetector.swift#L202-L276)
- [ConflictDetector.swift:278-321](file://Kaname/Core/Pure/ConflictDetector.swift#L278-L321)
- [ShortcutLayer.swift:49-62](file://Kaname/Core/Pure/ShortcutLayer.swift#L49-L62)

### End-to-end example 2: macOS shadowing an app menu item

Scenario: macOS has a symbolic hotkey for a chord that also exists as a menu entry in the active application.

Input: one `.system` `BindingItem` plus one `.menu` `BindingItem` sharing the same chord cache key.

Processing:

1. Grouping identifies them as a single conflict bucket.
2. `conflicts(in:...)` orders `.system` (raw value `2`) above `.menuItem` (raw value `5`).
3. `classify(items)` finds exactly one always-on binding and determines it is macOS, returning `.systemShadow`.
4. `LayerVerdict.evaluate(items)` ignores `.menuItem` when computing the minimum, because everything involving a menu item places `menuItem` at the top of the stack.
5. The lowest competing layer is `.system`, and it is represented by exactly one item.
6. Result is `winner(itemID: macOsItemId, layer: .system)`.

Expected output:

| Field | Value |
|---|---|
| Category | `.systemShadow`. |
| Verdict | `winner(itemID:macOSItemId, layer:.system)`. |
| `winningItemID` | The ID of the `.system` binding. |
| `layer` | `.system`. |

Resolution direction: the user removes or remaps the macOS shortcut in System Settings → Keyboard → Shortcuts. A tool-side fix will not help, because macOS wins by construction at layer `2` over `.otherGlobal` and `.menuItem`.

Note that if the bucket contains several `.system` bindings instead of one, the verdict becomes `tied`, even though the category remains `.systemShadow`. The category tells the user where to look; the verdict refuses to lie about which macOS action won.

**Section sources**
- [ConflictDetector.swift:108-140](file://Kaname/Core/Pure/ConflictDetector.swift#L108-L140)
- [ConflictDetector.swift:278-321](file://Kaname/Core/Pure/ConflictDetector.swift#L278-L321)
- [ShortcutLayer.swift:40-62](file://Kaname/Core/Pure/ShortcutLayer.swift#L40-L62)

### End-to-end example 3: looking up `'cmd shift 4'`

Scenario: the user asks what uses `Cmd+Shift+4` directly from the palette, independent of conflicts.

Parsing:

```mermaid
flowchart TD
    Input["cmd shift 4"] --> Lower["lowercased input"]
    Lower --> Scan["Scan tokens"]
    Scan --> Cmd{"cmd ?"}
    Cmd -->|Yes| AddCmd["Add command modifier"]
    AddCmd --> Shift{"shift ?"}
    Shift -->|Yes| AddShift["Add shift modifier"]
    AddShift --> Four{"Known key 4 ?"}
    Four -->|Yes| Build["Build KeyChord.combo(.command | .shift, \"4\")"]
    Shift -->|No| Reject["Reject: no key found"]
    Cmd -->|No| MaybeOther{"Recognized modifier alias?"}
    MaybeOther -->|No| Reject
    Build --> Lookup["ComboLookup.owners(or answer)"]
    Reject --> None(["Return nil"])
```

The glyph table makes modifier symbols split consistently with spelled-out text, and the `arrow` skip token keeps spelled-out navigation helpers usable. The `knownTokens` set is built from `KeyMapper.token(forKeyCode:)` for codes `0x00...0x7F`, so new keys automatically become searchable without editing a second list. Aliases cover `escape/esc`, `enter/return`, `backspace/del/delete`, `forwarddelete`, and pagination keys.

Lookup:

| Step | Input | Result |
|---|---|---|
| Query parsing | `'cmd shift 4'` | `KeyChord.combo(command \| shift, "4")` |
| Matching | Chord cache keys | All `BindingItem` objects claiming the chord |
| Deduplication | By `item.id` | First occurrence preserved in input order |
| Answer | Owners empty | `.free(chord)` |
| Answer | One owner | `.claimed(chord, owners: [owningItem])` |
| Answer | Two tools share the chord | `.claimed(chord, owners: [toolA, toolB])` |

If no owners remain after deduplication, the combo is free — this is exactly the situation the comment describes, where a chord owned by one thing is absent from the conflict list and would otherwise be misread as “not scanned”.

If the user enters plain text such as `safari`, parsing fails early and the whole lookup returns `nil`, keeping the caller's search behaviour intact rather than inventing a chord.

**Section sources**
- [ComboLookup.swift:13-46](file://Kaname/Core/Pure/ComboLookup.swift#L13-L46)
- [ComboLookup.swift:49-96](file://Kaname/Core/Pure/ComboLookup.swift#L49-L96)
- [ComboLookup.swift:98-134](file://Kaname/Core/Pure/ComboLookup.swift#L98-L134)

### Class and value-type relationships

```mermaid
classDiagram
    class BindingItem {
        +id String
        +title String
        +source
        +chord KeyChord
        +configTool
        +appBundleID
    }

    class KeyChord {
        +cacheKey String
    }

    class ShortcutLayer {
        <<enum>>
        +classify(item)
        +badgeKey
        +explanationKey
    }

    class ConflictCategory {
        <<enum>>
        +classify(items)
        +labelKey
        +explanationKey
        +isRealConflict
        +isAlwaysOnPair
    }

    class LayerVerdict {
        <<enum>>
        +evaluate(items)
        +winningItemID
        +layer
    }

    class BindingConflict {
        +id String
        +chordKey String
        +items
        +category
        +verdict
        +ownerCount
        +alwaysOnItems
        +appBundleIDs
        +scoped(to)
    }

    class ComboQuery {
        <<enum>>
        +chord(from)
        +modifier(forWord)
        +key(forWord)
    }

    class ComboLookup {
        <<enum>>
        +owners(of,in)
        +answer(for,in)
        +answer(forQuery,in)
    }

    class LiveTestObservation {
        +chord
        +reachedTail
        +activatedAppName
        +activatedBundleID
        +frontmostAppName
        +frontmostBundleID
    }

    class LiveTestVerdict {
        <<enum>>
        +evaluate(observation,expectedChord,items,...)
        +tone
        +headlineKey
        +headlineArgument
        +summaryKey
        +summaryArgument
    }

    class ShortcutTestState {
        <<enum>>
        +isUnavailable
    }

    class ShortcutTestSession {
        +state
        +testedChord
        +hasPendingPress
        +begin(chord,permissionGranted)
        +abortTapsUnavailable()
        +cancel()
        +tick(remaining)
        +keyAtHead(...)
        +keyAtTail(chord,now)
        +appActivated(...)
        +settle()
        +verdict(for,items,...)
    }

    class TapHealth {
        +recordEvent(now)
        +recordDisable(trusted,now)
        +reset()
    }

    class TapDiagnostics {
        +trigger
        +attempt
        +trusted
        +enabled
        +stoodForMilliseconds
        +recovery
        +detail
        +line
    }

    BindingConflict --> BindingItem : "describes"
    BindingConflict --> ShortcutLayer : "classifies"
    BindingConflict --> ConflictCategory : "derives"
    BindingConflict --> LayerVerdict : "derives"
    ConflictCategory --> ShortcutLayer : "classifies items"
    LayerVerdict --> ShortcutLayer : "ranks"
    ComboLookup --> ComboQuery : "parses"
    ComboLookup --> BindingItem : "finds"
    ShortcutTestSession --> LiveTestObservation : "produces"
    ShortcutTestSession --> LiveTestVerdict : "decides"
    LiveTestVerdict --> ShortcutLayer : "selects earliest hook"
    TapDiagnostics --> TapHealth : "records recovery"
```

**Diagram sources**
- [ConflictDetector.swift:1-321](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L321)
- [ShortcutLayer.swift:1-87](file://Kaname/Core/Pure/ShortcutLayer.swift#L1-L87)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)
- [ShortcutTestSession.swift:1-211](file://Kaname/Core/Pure/ShortcutTestSession.swift#L1-L211)
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)

## Dependency Analysis

Each module pulls only what it needs:

| Type | Direct dependencies | Direction of knowledge flow |
|---|---|---|
| `ShortcutLayer` | `Foundation` | Downstream-only. |
| `ComboQuery` | `Foundation`, `KeyToken`, `ModifierSet`, `KeyMapper` | Parser only; never inspects `BindingItem`. |
| `ComboLookup` | `ComboQuery`, `BindingItem`, `KeyChord` | Ownership only. |
| `ConflictCategory` | `ShortcutLayer`, `L10nKey` | Pure policy. |
| `LayerVerdict` | `ShortcutLayer` | Pure ranking. |
| `BindingConflict` | `BindingItem`, `ShortcutLayer`, `ConflictCategory`, `LayerVerdict` | Aggregation and display helpers. |
| `LiveTestObservation` | `KeyChord` | Observation model only. |
| `LiveTestVerdict` | `LiveTestObservation`, `ShortcutLayer`, `L10nKey`, `KeyFormatter` | Presentation driven by observation. |
| `ShortcutTestState`, `ShortcutTestSession` | `L10nKey`, `KeyChord`, `LiveTestObservation`, `LiveTestVerdict` | State machine only. |
| `TapHealth` | `Foundation` | Recovery policy only. |
| `TapDiagnostics` | `TapHealth` | Reporting only. |

There is no circular import chain inside this group. `ShortcutTestSession` depends on `LiveTestVerdict`, not the reverse; `ConflictCategory` and `LayerVerdict` both depend on `ShortcutLayer`, not on each other.

```mermaid
graph LR
    SL["ShortcutLayer"]
    CQ["ComboQuery"]
    CL["ComboLookup"]
    CC["ConflictCategory"]
    LV["LayerVerdict"]
    BC["BindingConflict"]
    LO["LiveTestObservation"]
    LTV["LiveTestVerdict"]
    STS["ShortcutTestSession"]
    TH["TapHealth"]
    TD["TapDiagnostics"]

    CQ --> CL
    CC --> SL
    LV --> SL
    BC --> CC
    BC --> LV
    LTV --> LO
    LTV --> SL
    STS --> LTV
    TD --> TH
```

**Diagram sources**
- [ShortcutLayer.swift:1-87](file://Kaname/Core/Pure/ShortcutLayer.swift#L1-L87)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [ConflictDetector.swift:1-321](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L321)
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)
- [ShortcutTestSession.swift:1-211](file://Kaname/Core/Pure/ShortcutTestSession.swift#L1-L211)
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)

## Performance Considerations

| Operation | Complexity | Note |
|---|---|---|
| `conflicts(in:external:)` | O(n · m) bucketing plus sorting | n is total input rows; conflict lists are small in practice. |
| `ConflictCategory.classify(_:)` | O(n) | Linear pass over the conflict bucket. |
| `LayerVerdict.evaluate(_:)` | O(n) | One map, one min, and one filtered pass over the bucket. |
| `ComboLookup.owners(of:in:)` | O(n) | Single filter with an in-place seen-set insertion. |
| `ComboQuery.chord(from:)` | O(g + t) | g glyphs replaced once, then whitespace-split and scanned linearly. |
| `LiveTestVerdict.evaluate(...)` | O(n) | Filters and min over `items` once; comparison is constant-time. |
| `TapHealth.recordDisable(...)` | O(1) | Array index bounded by the tiny fixed backoff. |
| `TapHealth.recordEvent(...)` | O(1) | Date subtraction and range check. |

`combo` parsing builds `knownTokens` once through a static initializer rather than recalculating on every query. `ComboLookup` caches the target chord's `cacheKey` in the caller scope and filters against it, avoiding redundant computation inside the loop.

None of these algorithms allocates a nested collection proportional to the input beyond the grouping dictionary, and `ConflictDetector` deliberately collapses duplicate entries before constructing a `BindingConflict`, so a repeated row cannot multiply the conflict graph.

## Troubleshooting Guide

### `LayerVerdict.evaluate(_:)` returns `tied` even though the user clearly sees one action

Verify that both bindings have the same classified layer. If both come from `.configFile` scanners that report different layers, the verdict can split across `.eventTap` and `.otherGlobal` rather than tying — confirm the scanner implementations first. Otherwise the intended behaviour is to return `tied`, and the correct caller fix is to consult original registration order or start a live test.

A second cause is that `items` contains only `.menuItem` bindings. In that case the function returns `.menuOrder`, not a tie, because there is no global stack to rank. Treat `.menuOrder` as “the frontmost application decides by walking its menu,” not as an unresolved conflict.

### `ComboLookup` returns `nil` for a chord I know exists

`answer(forQuery:in:)` only succeeds when `ComboQuery.chord(from:)` succeeds. Confirm that the query contains at least one modifier plus exactly one key. Spellings accepted include:

- `cmd shift 4`
- `command opt f`
- Symbols written as words, with glyphs expanded by the preprocessor.
- Keys named through `alias` mappings or the mapper-derived `knownTokens`.

Unknown words such as application names fail early, which is what keeps those inputs behaving as search strings.

### A live test reports `survivedUnclaimed` even though an app reacted

That verdict means the key reached the tail of the event-tap chain, no app came to the front afterwards, and no menu item in the already-focused app matched. The most likely explanations are:

1. Another application consumed the key without changing focus — for example, a global editor extension or a remote-desktop capture.
2. The app handled it internally without switching away.
3. The scan recorded a different chord spelling than the one actually sent.

The verdict carries `ruledOut`, listing event-tap-layer tools excluded by the same observation. Treat `survivedUnclaimed` as `inconclusive` rather than proof that nothing claimed the chord.

### `rewritten(expected:observed:)` appears in test output

The key the listener heard is not the key expected. This usually means a hook below the tested event-tap chain — typically `.system` or `.globalHotKey` — transformed the modifiers, arrow keys, or function keys before the observer could measure them. Do not assume either side is wrong; inspect the formatter rendering used for both strings to see whether the difference is casing, symbol choice, or a changed modifier set.

### `nothingSeen`

Either the listening window expired before any key reached the head tap, or the session was cancelled. The former happens naturally when the user abandons the test; treat it as inconclusive rather than negative evidence. Before assuming failure, verify that `permissionGranted` passed through `begin` and that the test was still in `.listening` when `settle()` was called.

### Event tap stops responding and the input stream stalls

`TapHealth.giveUpAfter` equals `backoff.count + 1`, so with the default single-element backoff the tap survives exactly one disable attempt and is torn down on the second disable occurring before `recoveryWindow`. If you suspect the heuristic is too aggressive or too slow, examine `TapDiagnostics.attempt` and `stoodForMilliseconds` alongside `trusted` and `enabled`:

- Rapidly repeating `attempt` without incrementing indicates the backoff is never reached — diagnose the loop calling `recordDisable` before the tap settles.
- `trusted == true` and `enabled == false` repeatedly means the local handle is stale rather than the system being hostile.
- Small `stoodForMilliseconds` followed immediately by another disable confirms a blocking callback; large values indicate a later, unrelated episode.

The safest adjustment is not to widen `recoveryWindow` blindly. A premature event during the recovery phase can restart the healthy streak of a dying tap, which is precisely the pattern documented in the type's header.

**Section sources**
- [ConflictDetector.swift:17-71](file://Kaname/Core/Pure/ConflictDetector.swift#L17-L71)
- [ComboLookup.swift:13-46](file://Kaname/Core/Pure/ComboLookup.swift#L13-L46)
- [LiveTestVerdict.swift:63-123](file://Kaname/Core/Pure/LiveTestVerdict.swift#L63-L123)
- [TapHealth.swift:12-85](file://Kaname/Core/Pure/TapHealth.swift#L12-L85)
- [TapDiagnostics.swift:3-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L3-L57)

## Conclusion

The domain described here separates three distinct kinds of authority:

1. `ShortcutLayer` states where a binding plugs into the keyboard event stack.
2. `ConflictCategory` and `LayerVerdict` decide from config-file evidence alone, and explicitly decline to fabricate a winner when only registration order could break the tie.
3. `LiveTestVerdict` and `ShortcutTestSession` replace the guess with an observable fact when the environment permits it, and classify remaining gaps as `informative` or `inconclusive` rather than hiding them.

Alongside that, `ComboLookup` provides a stable ownership query keyed off the same cache key used for conflict grouping, and `TapHealth` plus `TapDiagnostics` keep a failing event tap from paralyzing the input stream by giving it one cautious chance and then removing it.

Because none of these types invoke AppKit or call into the operating system, every scenario described above — including a two-tool collision resulting in `tied`, a macOS-menu-item shadow resolved in the correct direction, and a lookup for `cmd shift 4` — can be asserted against plain value inputs. Adding a new conflict kind therefore requires updating `ConflictCategory` and its associated explanation labels, while adding a new tap-failure symptom requires extending `TapDiagnostics` without changing the existing recovery contract.