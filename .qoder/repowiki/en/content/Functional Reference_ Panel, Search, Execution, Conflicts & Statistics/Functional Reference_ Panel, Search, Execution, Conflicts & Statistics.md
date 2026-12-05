# Functional Reference: Panel, Search, Execution, Conflicts & Statistics

<cite>
**Referenced Files in This Document**   
- [README.md](file://README.md)
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [PanelTriggerAudit.swift](file://Kaname/Core/Pure/PanelTriggerAudit.swift)
- [KeySwallowRules.swift](file://Kaname/Core/Pure/KeySwallowRules.swift)
- [ChordComposition.swift](file://Kaname/Core/Pure/ChordComposition.swift)
- [NavigationKey.swift](file://Kaname/Core/Pure/NavigationKey.swift)
- [SearchPaletteWidth.swift](file://Kaname/Core/Pure/SearchPaletteWidth.swift)
- [HeaderLayout.swift](file://Kaname/Core/Pure/HeaderLayout.swift)
- [UsageStatistics.swift](file://Kaname/Core/Pure/UsageStatistics.swift)
- [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift)
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift)
- [LiveTestVerdict.swift](file://Kaname/Core/Pure/LiveTestVerdict.swift)
- [MarkdownExporter.swift](file://Kaname/Core/Pure/MarkdownExporter.swift)
- [RunFailureNotice.swift](file://Kaname/Core/Pure/RunFailureNotice.swift)
- [FilterChordCompletion.swift](file://Kaname/Core/Pure/FilterChordCompletion.swift)
- [PanelSections.swift](file://Kaname/Core/Pure/PanelSections.swift)
- [SearchScopePlan.swift](file://Kaname/Core/Pure/SearchScopePlan.swift)
- [AutomationAction.swift](file://Kaname/Core/Pure/AutomationAction.swift)
- [KarabinerBridge.swift](file://Kaname/Core/Services/KarabinerBridge.swift)
- [UsageBreakdown.swift](file://Kaname/Core/Pure/UsageBreakdown.swift)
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

This document is the authoritative user-facing behaviour reference for Kaname's panel, search palette, execution flow, conflict resolution and statistics. It describes every feature area named in the product specification — trigger gestures, persistent panel filters and chord navigation, three-section catalogue layout, search grammar, combo lookup, Markdown export, press-the-menu-item-first execution internals, live shortcut testing, the cross-app conflict classification chain, and usage statistics.

Each behaviour identifies its configuration key where one exists, its default value, where it survives an app restart, and any edge case or known limitation that affects how a real user encounters it. Where a behaviour is driven by a specific public type, the reference names that type rather than hiding it inside prose.

Kaname does not install a per-app shortcut file. Its shortcuts come from reading the frontmost application's menu bar through Accessibility, from macOS system hotkeys, and from third-party tool scanners that read configuration files without editing them. That distinction is why several rules are phrased as “the scan sees this, but display may hide it”: hiding a card changes what the user looks at, not what the app knows.

The document follows the repository source exactly. Where a detail cannot be confirmed from the available files, it is not stated as fact.

## Project Structure

The behaviour documented here lives in three layers:

- `Kaname/Core/Pure` holds value-only logic that can run without AppKit: settings snapshots, filtering, composition, audit, search models, export formatting and statistics. These types are explicitly marked `nonisolated` because they must answer questions outside actor boundaries.
- `Kaname/Core/Engine` and `Kaname/Core/Services` hold coordination, scanning, event injection, cache persistence and background work.
- The UI layer binds these values to SwiftUI views; the behaviour itself is defined below, so view details are not repeated here unless they change meaning.

```mermaid
graph TB
    User["User gesture"] --> Trigger["Gesture gate<br/>AppSettingsModel"]
    Trigger --> Queue["Modifier queue<br/>and filter plan"]
    Queue --> Composition["Chord composition"]
    Composition --> Router["Key routing"]
    Router --> Audit["Reachability audit"]
    Router --> Runner["Row runner"]
    Runner --> Exec["Menu item press<br/>or chord replay"]
    Exec --> Stats["Usage recording"]
    Exec -> Notice["Run failure notice"]
    Exec -> Toast["Executed HUD"]
    Router --> Combo["Combo lookup"]
    Router --> Export["Markdown export"]
    Composition --> Surface["Three-section panel"]
    Surface --> Width["Responsive width"]
    Combo --> Conflict["Conflict detection"]
    Conflict --> Cache["On-disk cache"]
    Surface --> Karabiner["Karabiner bridge"]
```

This diagram shows the functional data flow, not a call graph for a single method.

**Diagram sources**
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [ChordComposition.swift](file://Kaname/Core/Pure/ChordComposition.swift)
- [PanelSections.swift](file://Kaname/Core/Pure/PanelSections.swift)
- [UsageStatistics.swift](file://Kaname/Core/Pure/UsageStatistics.swift)
- [MarkdownExporter.swift](file://Kaname/Core/Pure/MarkdownExporter.swift)
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [KarabinerBridge.swift](file://Kaname/Core/Services/KarabinerBridge.swift)

## Core Components

### Settings Snapshot

`AppSettingsSnapshot` is the persisted configuration envelope for most visible behaviours covered in this reference. Each field below is part of the user-facing contract because it changes an observable surface or input rule.

| Key | Default | Behaviour | Persistence |
|---|---|---|---|
| `triggerGesture` | `.hold` | Chooses whether the modifier gesture uses a held state or double-tap timing. | Yes |
| `triggerKey` | `.rightCommand` | Physical key whose press starts the panel; Shift alone never triggers. | Yes |
| `holdDelay` | `0.5` seconds | Pause required after the first down transition before the panel opens in hold mode. | Yes |
| `hotkeyTriggerEnabled` | `true` | Enables all three recorded global hotkeys independently of the modifier gesture. | Yes |
| `modifierTriggerEnabled` | `true` | Enables the modifier gesture independently of the hotkeys. Both off means paused. | Yes |
| `panelHotkey` | `.panelDefault` (`⌃⌥⌘K`) | Shows or toggles the cheat-sheet panel. | Yes |
| `searchHotkey` | `.searchDefault` (`⌃⌥⌘F`) | Opens the global search palette. | Yes |
| `switchHotkey` | `.switchDefault` (`⌃⌥⌘S`) | Switches between the two surfaces when both are supported. | Yes |
| `runRowKey` / `copyRowKey` | Space and Return | Selects which keys execute or copy a highlighted row. | Yes |
| `panelOrder` | `.byModifier` | Shortcut order across the whole list; only this setting controls it. | Yes |
| `columnCount` | `2` | Menu columns for the panel only. | Yes |
| `panelPlacement` | `.coverWindow` | Panel placement mode. | Yes |
| `fixedPanelWidth` | `720` points | Width preference for the fixed panel mode. | Yes |
| `fixedPanelHeight` | `620` points | Height preference for the fixed panel mode. | Yes |
| `keyStyle` / `panelKeyPosition` | Symbols, right | How keys are drawn in the hint panel. | Yes |
| `searchPlacement` | `.coverWindow` | Palette placement mode. | Yes |
| `searchOrder` | `.byRelevance` | Persistent palette ranking. | Yes |
| `showExecutedHUD` | `true` | Displays the 0.75-second executed toast. | Yes |
| `autoAuditUnreachableShortcuts` | `true` | Draws leading status dots even when there is a performance cost per rebuild. | Yes |
| `panelSectionShowConfigTools` | Display toggle only | Controls whether config-tool rows are shown; scanning and conflicts continue either way. | Yes |

The legacy `triggerMode` field exists only for decoding existing preferences; it is not written back. This matters because an old preference must not silently survive as a stored value while being converted into the modern fields.

The two row action keys differ significantly in rules even though they share a type:

- A recorded global hotkey must carry ⌘, ⌥ or ⌃.
- A row key may be bare Return, but never a bare alphabetic character, because doing so would intercept chord typing and modifier-key narrowing.
- Both keys are recorded under **Settings → General → Menu item actions**.

`RowAction` is intentionally separate from the physical key binding. Changing `runRowKey` does not rewire execution semantics; it merely selects which pressed key performs `execute` instead of `copy`.

**Section sources**
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)

### Trigger Gestures

There are four independent control surfaces for triggering: the modifier gesture, the hotkey enable switch, the chosen trigger key, and the gesture subtype. The hold delay applies only when `triggerGesture` is `.hold`; double-tap timing is governed by the dedicated timing model, not by `holdDelay`.

| Behaviour | Configuration | Default | Edge cases |
|---|---|---|---|
| Hold-to-open | `triggerGesture == .hold` | Enabled with `.rightCommand` | A 0.5-second window separates the physical press from the trigger decision. During that interval, a release cancels the gesture and a second modifier press resets the count. |
| Double-tap | `TriggerGesture.doubleTap` | Not enabled by default | Requires the same modifier side twice. A Caps Lock or Shift tap does not count because the gate rejects them early. |
| Custom hotkey | `panelHotkey`, `searchHotkey`, `switchHotkey` | `⌃⌥⌘K`, `⌃⌥⌘F`, `⌃⌥⌘S` | Must pass the recorder's modifier requirement. A bare character is rejected. |
| Trigger semantics | `triggerKey.isPressed(keyCode:modifiers:)` | Any non-Shift modifier | `anyModifier` covers ⌘, ⌥, ⌃ on both sides. Shift is excluded because it is a capital-letter key in normal text input. |
| Capture scope | `TriggerKey.swallowedKeyCodes` | Press plus matching release of the same physical code | Only the side of the modifier used to start the panel is swallowed; other modifiers and Shift stay usable. |

The trigger is a trigger, not a filter token. Holding the chosen modifier does not append it to the filter queue. It is therefore correct that the full menu — including chords such as ⌘C — is shown immediately.

Key swallowing has three channels, and each one is required for a different reason:

1. Escape is consumed regardless of modifiers through `capturedKeyCodes`.
2. Arrow keys, paging punctuation pairs and row-action keys are matched as key-code plus modifier identifiers through `capturedIdentifiers`.
3. Punctuation characters are also matched through `capturedCharacters` because Chinese layouts type `；` on the semicolon ANSI position.

The tolerant flag allows a globally recorded rule to fire even when extra modifiers accompany it, while still rejecting ordinary unrelated typing.

**Section sources**
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [KeySwallowRules.swift](file://Kaname/Core/Pure/KeySwallowRules.swift)

### Modifier Queue and Bare-Letter Narrowing

When the panel is already open, modifier presses accumulate in an ordered filter queue. Releasing them leaves that condition active; clicking a title-bar chip ticks the modifier so it remains down after release. Backspace removes the last token, then goes backwards through ticked modifiers. Pressing the same modifier again anywhere in the queue removes it from that position, and a third press adds it at the end.

A bare letter becomes a search token only when the modifier queue is nonempty. With no modifiers, Shift may still accompany a capital letter for titles, but the letter itself is typed as the query rather than becoming a chord token. Backspacing clears the queue in reverse order — letter first if it arrived last, otherwise the preceding modifier — so the queue always stays in a stable shape after deletion.

The queue is simultaneously a chord entry buffer and a text query. That duality is the reason FilterChordCompletion refuses to auto-complete anything other than exactly one surviving row spelled by one modifier set and one letter.

| Rule | Source | Consequence |
|---|---|---|
| Empty queue makes letters queries | Pure session logic | No accidental chord completion during initial search. |
| One modifier + one letter | `FilterChordCompletion.rowID` | Only exact one-stroke matches complete automatically. |
| More than one surviving row | Same gate | Stays a narrowing list even if one visible row happens to match the spoken chord. |
| Hidden folded-card row | Visible-entry comparison | Folding keeps automatic completion explicit, not implicit. |
| Disabled or restricted row | `PanelRowActionPlan.outcome` | The row narrows but never completes. |
| Unowned probe | Exact match requirement | A probe with no owner is treated as a letter query. |

**Section sources**
- [FilterChordCompletion.swift](file://Kaname/Core/Pure/FilterChordCompletion.swift)

### Chord Navigation and Breadcrumb Backtracking

Multi-stroke shortcuts descend one level per matching step. The breadcrumb shows the current prefix so the user can confirm that the trailing keystroke belongs to the intended chord rather than the surrounding filter queue.

| Action | Result |
|---|---|
| Next matching key | Descends into the child stroke if the probe is a strict prefix. |
| Complete stroke | Runs the row after the press-the-menu-item check. |
| Backspace | Removes the last filter token, then retreats one chord level when no filter tokens remain. |
| Esc while inside a chord | Closes the panel. |
| Next panel open after closing | Starts from an empty prefix. |
| No match for the next key | Keeps the panel open. |

A chord remains displayed with its full modifier set even after those modifiers contributed themselves through the queue. This avoids the misleading display where a ⌘-narrowed item would render only `C`. The composed flag distinguishes “this stroke came partly from the panel” from “this is a normal physical chord”, because only the former requires swallowing the raw keystroke.

`ChordComposition.Resolution.shouldSwallow` is true only when some latched modifier was not physically down and the outcome is not `noMatch`. An ordinary ⌥⌘C typed while the panel is open passes straight through so the target app performs it itself. Swallowing would otherwise create two executions.

**Section sources**
- [ChordComposition.swift](file://Kaname/Core/Pure/ChordComposition.swift)

### Three-Section Catalogue Layout

The panel concatenates three sources without interleave. App rows always come first, system hotkeys follow, and one third-party card follows for each configured tool.

| Section | Heading | Foldable | Display toggle | Scan disabled? |
|---|---|---|---|---|
| App menu | Application name | No | No — always shown, even when empty, because the title name belongs to it. | No |
| System hotkeys | `System hotkeys` | No | Controlled by system-source visibility, not the tool toggle. | No |
| Third-party tools | Tool name | Yes | One card per tool; the toggle hides these rows in the panel only. | No |

Folded cards keep their heading and row count, but their rows leave the walked sequence. Two exceptions matter for usability:

1. When a narrow filter is active, every tool card opens automatically. A matching row must never disappear behind a fold.
2. Row counts are taken from the unfiltered entries before visibility filtering, so a still-folded tool reports correctly.

When **Panel order** is not group mode, the app list is flat and the app card carries the title bar header instead of an internal heading. In group mode, the app heading appears above its rows; the system section always receives its own heading.

Pagination capacity reserves one card for the app, plus one for system if present, plus one card per tool with rows. That budget includes headings too, and tool headings are counted one per non-empty tool rather than merged into a block.

**Section sources**
- [PanelSections.swift](file://Kaname/Core/Pure/PanelSections.swift)

### Selection, Run/Copy and Paging

Selection is arrow-driven, page navigation is separate, and run/copy is a distinct pair of bindings.

| Control | Default | Behaviour |
|---|---|---|
| ↑ / ↓ | Fixed | Move selection within the current page. |
| ← / → | Fixed | Page backward or forward. |
| Run key | Space | Execute the selected row. |
| Copy key | Return | Copy the row's representation; keep the panel open. |
| Esc | Fixed | Close panel or exit nested states. |
| Paging pairs | Semicolon / apostrophe | Additional page controls; additional checkbox pairs are `,`/`.` and `[`/`]`, `-`/`=`, up to four on at once or none. |
| Click on row | Pointer | Performs the same action as the run key. |

Paging punctuation consumes the key while no modifier is held. The front application never receives it directly. After a successful shortcut completion, the key is not consumed, so the receiving application still gets the command.

Row copying differs from the exported Markdown export. Copy returns a single row; Markdown export writes the current match set to a save panel dialog with grouped tables.

**Section sources**
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [NavigationKey.swift](file://Kaname/Core/Pure/NavigationKey.swift)

### Responsive Header Chrome Collapse Order

The header chrome collapses in this exact order as width shrinks below `HeaderLayout` thresholds:

1. Result count leaves first.
2. Favourites toggle leaves.
3. Modifier chips, subtitle and app name collapse together.
4. Query field width shrinks toward its floor.
5. Settings and close buttons remain reachable in all modes.

Thresholds are pure numbers:

- Full layout begins at 600 points.
- Tight layout begins at 460 points.
- Minimal layout occupies everything narrower.
- Minimum palette width gives the field twenty characters.
- Maximum palette width gives it sixty.
- Absolute field floor is 110 points, reached only when the screen forces the palette narrower than twenty characters.

For a 300-point narrow column, the menu column is dropped rather than squeezed, and the sub-level chevron moves to the trailing slot. This guarantees that long menu names never push neighbouring rows out of alignment.

**Section sources**
- [HeaderLayout.swift](file://Kaname/Core/Pure/HeaderLayout.swift)
- [SearchPaletteWidth.swift](file://Kaname/Core/Pure/SearchPaletteWidth.swift)

### Pagination Bounds

“Max menu items per group” is an upper bound, not a guarantee. If the surrounding window fits fewer rows before pushing content below the footer, the panel renders fewer. The panel never exceeds screen height, and it retains one consistent row height across pages even when a later page adds another section card.

Pagination width and placement belong to separate decisions:

- Placement comes from `panelPlacement` for the hint panel and `searchPlacement` for the palette.
- Width for the palette is derived from the ninetieth percentile of rendered row widths, clamped between the minimum and maximum field widths.
- A candidate change smaller than 12 points is discarded, preventing jitter when measuring slightly different results.

An empty palette starts at maximum width because an empty result list usually precedes a wider query. The 90th percentile leaves the single longest row to marquee scrolling rather than pinning the entire window.

**Section sources**
- [SearchPaletteWidth.swift](file://Kaname/Core/Pure/SearchPaletteWidth.swift)
- [HeaderLayout.swift](file://Kaname/Core/Pure/HeaderLayout.swift)

### Focus and Trigger Gates

Several independent gates prevent the panel from opening or continuing when it should not:

| Gate | Purpose |
|---|---|
| `FocusChangeGate` | Closes the panel when focus moves away from its owner app. |
| `TriggerNarrowGate` | Prevents the modifier gesture from re-opening while the panel is already open, or opening for the wrong key phase. |
| `PopupGate` | Respects popover and sheet ownership so a new popup closes a lower-layer pop-up instead of stacking indefinitely. |
| `ScanRequestGate` | Avoids launching expensive AX walks while a scan is already active or when permissions deny it. |
| `DisabledNoticeGate` | Shows the “menu item unavailable” notice once per menu item per three seconds. |
| `OutsideClickPolicy` | Closes the panel when click-through hits an unexpected surface. |
| `SpaceRescanGate` / `TapRecoveryGate` / `InputWatchdog` | Stabilise rescan timing and watchdog recovery. |

These gates are additive. Allowing a key through the input path does not imply that focus, permission, scan or disabled-gate rules will also allow it.

**Section sources**
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)

### Disabled Item Rendering and Context Menu

A row whose underlying `AXEnabled` value is false is greyed out and suffixed with the lock slash glyph. The context menu offers “This menu item is unavailable right now” instead of pretending the row is executable. Clicking it shows the same sentence through a HUD-based notice, at most once per menu item per three seconds.

The notice’s message comes from `RunFailureNotice.key(scanState:)`:

- When the scan state is `.menuBarUnavailable`, the message points to the temporarily hidden menu bar.
- Otherwise it falls back to the generic run-failure sentence.

The three-section catalogue and search results still include disabled rows, because their presence is what tells the user the command exists but cannot currently run. Only the optional visibility toggle controls whether they are listed.

**Section sources**
- [RunFailureNotice.swift](file://Kaname/Core/Pure/RunFailureNotice.swift)

## Detailed Component Analysis

### Search Palette Grammar

The search palette is reachable from `/` inside the panel and by its recorded global hotkey. Its query supports space-separated terms with must-match-all semantics. Tokens combine naturally: ordering is free, and any term must succeed.

| Input form | Meaning |
|---|---|
| `⌘C` | Glyph shortcut, parsed as a combo when asked by combo lookup. |
| `cmd shift 4` | Word aliases for the combination. |
| `opt cmd t` | Ordinal alias variants accepted by the same table. |
| `+` | Separator token that behaves like whitespace between modifier groups. |
| `screenshot full screen` | Two words that both have to match. |
| `move to end of document` | Multi-word phrase matched against command names. |
| Chinese pinyin | Normalized pinyin substring match. |
| Chinese pinyin initials | First letter of each syllable. |
| English word initials | First letter of each word. |
| Modifiers with letters | Modifier tokens plus letter initials; bare letters without a modifier are plain queries. |

Modifiers are deliberately *not* shared between the search alias table and the config scanners. `ComboQuery.modifier(forWord:)` accepts `cmd`, `command`, `opt`, `option`, `alt`, `shift`, `ctrl` and `control`. Keys accept aliases such as `escape`, `enter`, `return`, `backspace`, `del` and `delete`, plus every standard key produced by `KeyMapper` for codes 0x00–0x7F. A spelling that contains more than one key token, a key with no modifiers, or an unknown token fails outright and returns no combo answer. Returning nil preserves normal search semantics: only an actual combo query receives the direct owner-or-free reply.

Combo parsing converts glyphs into spaced words so that `⌥⌘t`, `cmd+t` and `opt cmd t` split identically. The parser then collects exactly one key and one or more modifiers; any other combination is rejected rather than partially interpreted.

Scoping works separately. Choosing another running application replaces the scoped app ID, name and item list and re-ranks for it. Running a menu item activates that scoped app first. The palette banner shows the scoped app’s icon, name and app menu so every row always answers for a specific owner. The palette’s app menu lists the frontmost app plus every regular running app.

Combo lookup answers `owner-or-free` instead of returning an empty result list:

- Empty means nobody else owns the combo, so it is safe and free.
- One owner is not a conflict; the combo may legitimately exist in only one place.
- Multiple owners produce the owner list for the user to inspect.

Results arrive in cards grouped by menu. The combo banner appears when the entire query spells a valid combination. Ordering for palette rows respects `searchOrder`, whereas panel rows respect `panelOrder` and the palette itself never follows `panelOrder`.

Markdown export is a presentation operation, not an execution operation. It saves a grouped table with `Shortcut` and `Action` columns, marks unavailable rows and escapes pipe characters in both columns. It includes a timestamp, time zone, item count and a Kaname source link.

| Export scope | Behaviour |
|---|---|
| Nonempty query | Writes the current filtered matches. |
| Empty query | Writes the full scoped app list. |
| Save panel | User chooses filename and location; the string is fully assembled first. |
| Unavailable rows | Append `_unavailable_` in addition to leaving the shortcut column empty or short. |
| Title or action containing `|` | Escaped with a backslash. |

**Section sources**
- [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift)
- [MarkdownExporter.swift](file://Kaname/Core/Pure/MarkdownExporter.swift)
- [SearchScopePlan.swift](file://Kaname/Core/Pure/SearchScopePlan.swift)

### Search Palette Model Class Diagram

```mermaid
classDiagram
    class ComboQuery {
        +chord(from query) KeyChord
        +modifier(forWord word) ModifierSet
        +key(forWord word) KeyToken
        -knownTokens Set
        -aliases Dictionary
    }

    class ComboLookup {
        +owners(of chord, in items) BindingItem[]
        +answer(for chord, in items) Answer
        +answer(forQuery query, in items) Answer
    }

    class Answer {
        <<enumeration>>
    }

    class Free {
        +KeyChord
    }

    class Claimed {
        +KeyChord
        +BindingItem[] owners
    }

    Answer <|-- Free : "free"
    Answer <|-- Claimed : "claimed"
    ComboLookup --> Answer : "returns"
    ComboLookup --> ComboQuery : "parses"
    ComboLookup --> BindingItem : "reads"
```

**Diagram sources**
- [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift)

### Press-the-Menu-Item-First Strategy

Every runnable row is tried by pressing its actual menu item first. Replay of the typed chord happens only when no Accessibility element is available to press or when activation falls back to a chord.

This design changes several user-visible guarantees:

- A row without a shortcut appears in the list.
- Its shortcut column is empty or blanked.
- Sorting puts it after rows that do have shortcuts.
- Clicking it still executes.
- Recording and auditing still treat it as executable through the activation path.

The strategy is mirrored in `PanelTriggerAudit`. A row with an empty chord has no simulated press to judge; that state is classified as `.noChord`, which is a command property rather than a pipeline failure. Combined with an active activation target, its final verdict is green `.executable`.

```mermaid
flowchart TD
    Start["Selected row"] --> HasElement{"Accessibility element<br/>exists?"}
    HasElement -->|Yes| Press["Press menu item"]
    HasElement -->|No| HasChord{"Typed chord available?"}
    HasChord -->|Yes| Replay["Replay chord into front app"]
    HasChord -->|No| Fail["Show run failure notice"]
    Press --> Success{"Success?"}
    Replay --> Success
    Success --> Record["Record usage"]
    Success --> Toast["Show executed HUD"]
    Success --> Close["Close completed shortcut"]
    Fail --> Notice["Menu-bar-unavailable notice"]
```

**Diagram sources**
- [PanelTriggerAudit.swift](file://Kaname/Core/Pure/PanelTriggerAudit.swift)

### Reachability Auditing Model

Two paths decide reachability. Neither touches a real event sink.

| Path | Blocker values | Final status |
|---|---|---|
| Chord path | `.noChord`, `.claimedByFilter`, `.capturedByPanelKey`, `.unresolvedByRouter`, `.unmappableKey` | Depends on activation path. |
| Activation path | `.disabledItem`, `.refusedByPolicy`, `.noExecutionTarget` | Depends on chord path. |

- Green `.executable`: at least one path works and no chord is blocked.
- Amber `.shortcutBlocked`: the chord path is closed but clicking still runs the row.
- Red `.unreachable`: both paths fail.

`.noChord` never blocks a green verdict, so a clickable menu item is never mislabelled yellow. A row whose chord is intercepted by the filter queue but is still click-executable reports `.shortcutBlocked`, which is precisely the bug category previously masked by calling it unreachable.

The audit receives `routingItems` supplied by the caller, not the panel's own narrowed list. Passing a restricted snapshot would make ⌥⌘M look unreachable because the router did not see the binding it actually consulted.

**Section sources**
- [PanelTriggerAudit.swift](file://Kaname/Core/Pure/PanelTriggerAudit.swift)

### Live Shortcut Testing

Testing a shortcut suspends normal panel behaviour while listening. Two event taps run in listen-only mode so the test cannot itself consume the key. A third observation layer records what actually happened:

| Observation | Verdict tone | Meaning |
|---|---|---|
| Key consumed by an event tap | Confirmed when one candidate; informative with many | Another tool is intercepting. |
| Target app received it and came to front | Confirmed | Best evidence that Kaname's target is correct. |
| Target app received it but was already frontmost | Informative | Evidence, not confirmation of focus change. |
| App reacted but claims no record | Informative | Real interaction without a scanned binding. |
| Key survived all taps, nothing visible changed | Inconclusive | May have been rewritten below macOS, or matched something invisible. |
| Expected chord rewritten below OS | Informative | Notes observed chord versus expected chord. |
| Listen ended with no key | Inconclusive | Nothing arrived while listening. |

The tone is the primary consumer-facing classifier. It decides colour and icon, and the headline and summary messages are generated from it. Where two mechanisms disagree — live observation says one thing while static analysis says another — the real-key observation is documented as the more trustworthy answer, with its blind spots named.

Confidence comes from the event-chain observation, not from file inspection. A macOS system shortcut can swallow a key after it has escaped the tap layer, and there is no observer that can always see that happen. The inconclusive category exists specifically to name that gap.

**Section sources**
- [LiveTestVerdict.swift](file://Kaname/Core/Pure/LiveTestVerdict.swift)

### Conflict Detection Chain

A conflict is any combination claimed by more than one scanner result. The classification is by pairing, not severity:

| Category | Ownership pattern | Verdict tendency | Fix direction |
|---|---|---|---|
| `menuOrder` | One app's menu items only | No stack reasoning needed | macOS menu order; usually acceptable. |
| `systemShadow` | macOS shortcut vs one app menu item | Menu item never fires. | System Settings keyboard shortcuts. |
| `toolShadow` | Installed tool vs one app menu item | Menu item blocked. | Config-tool settings. |
| `toolSelfOverlap` | One tool claiming the same combo twice | Internal redundancy. | The tool's own configuration file. |
| `systemVsSystem` | Two macOS shortcuts | Always-on pair. | System Settings. |
| `systemVsTool` | macOS shortcut vs installed tool | Always-on pair. | Either side. |
| `toolVsTool` | Two installed tools | Always-on pair. | Either tool's configuration. |

`menuOrder` is the only category that is not a real conflict. `isRealConflict` treats everything from tool-self overlap upward as potentially harmful in every app. `isAlwaysOnPair` is the marker that makes a clash bite outside its owning application.

Ownership is deduplicated by `BindingItem.id`. Because identical rows can appear in multiple arrays, the answer is a deduplicated list, not a raw count. The same approach is reused by `ComboLookup`, so the answer a user types and the finding the scanner lists never disagree about who owns a combo.

`LayerVerdict.evaluate` ranks items by `ShortcutLayer`, skips the menu-item layer entirely when it is the lowest layer, picks the single winner when possible, and returns a tied state when registration order decides. Where the tiebreaker is registration order and no on-disk file records it, the verifier names that honestly rather than inventing a winner.

**Section sources**
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)

### Cross-App Conflict Centre and Cache

`ConflictCenter` owns lifecycle and publishes findings into `EngineState`. It does not hold the published array itself; that is a presenter responsibility. The class handles:

| Responsibility | Behaviour |
|---|---|
| `loadCached()` | Reads one small JSON file at launch and repopulates findings. |
| `prepare()` | Shows cached data, then rescans only if nothing is cached and scanning is idle. |
| `rescan()` | Background scan, appending as apps respond. |
| `publishIfDue(_:)` | Throttles redraws to one publication per second. |
| `recompute(items:)` | Recomputes the scoped in-app conflicts whenever that snapshot changes. |
| `resetOwnerFilterIfGone()` | Restores `.all` when the selected owner disappeared. |

The scan starts from external bindings — system bindings combined with all config-tool bindings — and then walks every running application. It ignores the Kaname bundle itself, counts permission-denied applications separately, records a success/failure finish state and clears conflicts when the entire scan fails.

Only the fully complete result is written to disk. A partial result is publishable but not cached, because caching a half-built list would let later launches believe it was finished. The payload carries schema version, a timestamp and only the persisted pieces: chord key and the binding items. Computed fields such as category and verdict are recalculated on load.

| File | Content | Schema guard |
|---|---|---|
| `conflicts-cache.json` | `schemaVersion`, `scannedAt`, `CachedConflict[]` | Version mismatch returns `nil` and forces a fresh scan. |
| Usage store | Per-`app\|shortcut` counts and timestamps | Separate from conflict cache. |

The conflict list filters by category and by related app. Owners appearing in the picker are built from the current conflicts, not from every installed application, so the menu stays useful. Global findings appear under `global` when no application participates.

**Section sources**
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift)
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)

### Execution Internals

The execution decision combines policy, row state, source type and audit outcome. For a selected row:

1. Determine whether the request is `.execute` or `.copy`.
2. Restrict by policy: disabled menu items, restricted system actions and config-tool rows cannot execute.
3. Distinguish `source` type so menu-only commands receive different handling.
4. Use the presence of a chord to choose the fallback path.
5. Press the menu item first.
6. Replay the chord only if pressing the menu element is impossible.
7. On success, update usage and optionally show the executed HUD.
8. On failure, choose between menu-bar-unavailable and generic failure.

Recording is decoupled from display: `usageKey` combines owning app bundle and chord, while titles come from the live scan. A command with no chord is recorded by the composite key and later reconstructed from the chord portion of that key.

The executed toast shows the executed representation and a confirmation mark. It is controlled by `showExecutedHUD`, defaults to visible, and can be disabled entirely. It is separate from the reachability dot, which is controlled by `autoAuditUnreachableShortcuts`. Turning auditing off removes both the per-rebuild audit cost and the visible dots.

**Section sources**
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [PanelTriggerAudit.swift](file://Kaname/Core/Pure/PanelTriggerAudit.swift)
- [RunFailureNotice.swift](file://Kaname/Core/Pure/RunFailureNotice.swift)

### Keyboard Model Diagram

```mermaid
classDiagram
    class KeySwallowRules {
        +SwallowRule[] rules
        +Set~UInt32~ capturedIdentifiers
        +Set~UInt16~ capturedKeyCodes
        +Set~Character~ capturedCharacters
        +isEmpty Bool
        +shouldSwallow(keyCode, modifiers, characters) Bool
        +identifier(keyCode, modifiers) UInt32
    }

    class SwallowRule {
        +UInt16 keyCode
        +ModifierSet modifiers
        +Bool tolerant
    }

    class SwallowedKeyPresses {
        +record(keyCode) void
        +contains(keyCode) Bool
        +take(keyCode) Bool
    }

    class ChordComposition {
        +resolve(prefix, physical, pending, key, items) Resolution
    }

    class Resolution {
        +KeyChord probe
        +Outcome outcome
        +Bool composed
        +KeyChord displayChord
        +shouldSwallow Bool
    }

    class PanelFilterPlan {
        +decision(event, filter, phase, shiftHintActive, triggerPending, triggerKey) Decision
    }

    class KeyEventRouter {
        +route(event, context) RouteAction
    }

    KeySwallowRules --> SwallowRule : "uses"
    ChordComposition --> Resolution : "produces"
    PanelFilterPlan --> KeyEventRouter : "queries routing"
```

**Diagram sources**
- [KeySwallowRules.swift](file://Kaname/Core/Pure/KeySwallowRules.swift)
- [ChordComposition.swift](file://Kaname/Core/Pure/ChordComposition.swift)

### Automation Integrations

Two integrations expose panel behaviour externally: AppleScript through the bundled dictionary and a URL scheme.

| Integration | Entry point | Allowed actions | Arguments |
|---|---|---|---|
| AppleScript | `Kaname.sdef` | Generic script-class command dispatch | None |
| URL scheme | `kaname://` host/path segments | Show panel, toggle panel, show search, toggle surface, close surfaces, show settings, show conflicts, show permissions, show about | None |

All automation cases are idempotent and presentation-only. The absence of parameters is intentional: URLs have no authentication and no reply channel, so actions that modify state, reset data or execute a menu item must not be added through the URL parser. New capabilities are explicit enum cases.

URL validation bounds the total length at 256 characters, rejects userinfo, password and port, and collapses authority plus path into a single segment list so `kaname://panel` and `kaname:panel` resolve identically. A trailing path segment remains as `rest`, so `settings/conflicts/x` does not falsely match `settings/conflicts`.

`AutomationAction.scriptCommandName` maps each case to its scripting command name, allowing one `NSScriptCommand` subclass to serve every verb. The reverse initializer returns `nil` for unknown commands, keeping the whitelist closed.

The Karabiner bridge is not an automation command, but it is part of the public automation surface: it keeps Karabiner-Elements' `kaname_panel` variable synchronized with panel visibility and enabled state.

| Property | Value | Effect |
|---|---|---|
| Default CLI path | `/Library/Application Support/org.pqrs/Karabiner-Elements/bin/karabiner_cli` | Resolved without PATH. |
| Override | `KANAME_KARABINER_CLI` environment variable | Testing override only; not a user preference. |
| Write timeout | `0.8` seconds | Terminates a wedged child process. |
| Coalescing queue | Utility-priority serial queue | Two rapid toggle writes become one effective write. |
| Failure policy | Silent after first reported failure | Missing or busy Karabiner does not interrupt panel use. |
| Clear on exit | `clearAndWait()` | Forces the variable to `0` before process termination. |

The write process discards output, waits on termination, terminates on timeout without waiting again, and checks the termination status. The first failure is logged once; repeated missing-Karabiner conditions are suppressed because they describe a machine state, not transient noise. `clearAndWait()` drains synchronously only during shutdown so that a queued asynchronous drain does not double-pay for a timed-out CLI.

**Section sources**
- [AutomationAction.swift](file://Kaname/Core/Pure/AutomationAction.swift)
- [KarabinerBridge.swift](file://Kaname/Core/Services/KarabinerBridge.swift)

### Usage Statistics Model

Usage is tracked per `app|shortcut` string. There is no raw key event data and no transcribed text.

| Field | Meaning | Stored permanently? |
|---|---|---|
| `count` | Number of times the key was recorded. | Yes |
| `lastUsed` | Most recent recording timestamp. | Yes |
| `totalPresses` | Sum across all records. | Yes |
| Records dictionary | Indexed by usage key. | Yes |

Records are pruned using most-recently-used ordering once `maxRecords` is exceeded. The cap is 800 entries. Pruning sorts by descending `lastUsed` and keeps the newest `maxRecords` entries. Reset clears both the dictionary and `totalPresses`.

`bundleID(fromUsageKey:)` splits on the first pipe and returns `*` when the key does not contain a bundle identifier. The statistics breakdown joins this key against whatever `BindingItem.usageKey` values are known in the current scan. A missing title remains `nil`, while the chord can be reconstructed from the chord portion of the usage key.

Sorting mode is:

1. Highest press count first.
2. Alphabetical by localized, case-insensitive title.
3. Lexicographic usage key as final tie-breaker.

This is independent of `panelOrder` and `searchOrder`. It applies only to the statistics lists.

| Listing | Sort driver |
|---|---|
| Flat statistics page | `UsageBreakdown` press count then title then usage key. |
| Per-app statistics view | Same breakdown, filtered to one bundle ID. |
| Panel | `panelOrder`, not usage sorting. |
| Search palette | Match order, not usage sorting. |

Per-app grouping derives its bucket from `UsageStatistics.bundleID(fromUsageKey:)`, while global entries retain their chord. System and built-in menu items are labelled `*System / built-in` rather than attributed to a private application.

**Section sources**
- [UsageStatistics.swift](file://Kaname/Core/Pure/UsageStatistics.swift)
- [UsageBreakdown.swift](file://Kaname/Core/Pure/UsageBreakdown.swift)

### Privacy and Storage Envelope

Privacy-sensitive facts can be inferred even without storing raw events:

- Counting per-app and per-shortcut usage creates a behavioural fingerprint.
- The usage dictionary contains operating-system applications and command names.
- Conflict results contain discovered application identifiers and config-tool names.
- The conflict cache persists a dated snapshot of those findings.
- Logs can mention Karabiner failures, scan outcomes and diagnostic metadata.

The storage envelope is therefore split deliberately:

| Data | Location | Retention |
|---|---|---|
| User settings | Settings store | Until explicitly reset. |
| Per-app usage records | `~/Library/Application Support/Kaname/usage.json` | LRU-capped at 800 entries until reset. |
| Cross-app conflicts | `conflicts-cache.json` | Until rescanned or replaced. |
| Crash logs and diagnostics | File log store | Subject to rotation policy and diagnostics retention. |
| Logs | Rotated files | Subject to rotation limits. |
| Temporary artifacts | Artifact retainer | Polished by a retention policy. |
| Permissions and grant flight | Preference storage | Independent of usage and conflict data. |

The separation is important: resetting usage does not clear the conflict cache, and exporting a diagnostics report can reveal both sets unless redaction is applied before distribution.

**Section sources**
- [UsageStatistics.swift](file://Kaname/Core/Pure/UsageStatistics.swift)
- [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift)
- [ArtifactRetentionPolicy.swift](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift)
- [LogRotationPolicy.swift](file://Kaname/Core/Pure/LogRotationPolicy.swift)
- [DiagnosticsRedactor.swift](file://Kaname/Core/Pure/DiagnosticsRedactor.swift)

## Dependency Analysis

```mermaid
graph LR
    Settings["AppSettingsSnapshot"] --> Trigger["Trigger gate"]
    Settings --> Swallow["KeySwallowRules"]
    Trigger --> Composition["ChordComposition"]
    Composition --> Router["KeyEventRouter"]
    Router --> Audit["PanelTriggerAudit"]
    Router --> Runner["RowRunner"]
    Runner --> Stats["UsageStatistics"]
    Stats --> Breakdown["UsageBreakdown"]
    Search["Search grammar"] --> Combo["ComboLookup"]
    Combo --> Conflict["ConflictDetector"]
    Conflict --> Centre["ConflictCenter"]
    Centre --> Cache["ConflictCache"]
    Centre --> Sections["PanelSections"]
    Runner --> Notice["RunFailureNotice"]
    Runner --> Toast["Executed HUD setting"]
    Audit --> Completion["FilterChordCompletion"]
```

This dependency map explains why some behaviours cannot be tested in isolation:

- `PanelTriggerAudit` needs a constructed `Context` that mirrors engine routing inputs.
- `ConflictCenter` depends on `CatalogLoader`, `EngineState` and `ConflictDetector`.
- `ConflictDetector` depends only on classification types; it has no UI.
- `ComboLookup` duplicates the owner-set convention that `ConflictDetector` uses, so changing it in one place breaks consistency elsewhere.
- `KarabinerBridge` calls an external process but must not block the UI thread.
- `MarkdownExporter` is pure text rendering and has no side effects.

**Diagram sources**
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [ChordComposition.swift](file://Kaname/Core/Pure/ChordComposition.swift)
- [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift)
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift)
- [UsageStatistics.swift](file://Kaname/Core/Pure/UsageStatistics.swift)
- [UsageBreakdown.swift](file://Kaname/Core/Pure/UsageBreakdown.swift)

## Performance Considerations

Several deliberate design choices exist to keep high-frequency operations cheap:

- Key-swallow decisions begin with an `isEmpty` check because almost every keystroke should pass through.
- `UsageStatistics.prune` only runs when records exceed 800 entries.
- `ConflictCenter.publishIfDue(_:)` coalesces conflict list publications to one per second.
- Cross-app scanning runs off the main thread; only grouping and publishing occur on the main queue.
- The conflict cache reads one small JSON file at launch, avoiding a fifteen-application scan.
- `KarabinerBridge` coalesces rapid state changes and backs its process wait on termination signals.
- `SwallowedKeyPresses` stores swallowed codes in a set so duplicate releases are harmless.
- The 0.9-percentile palette width calculation avoids letting one outlier row dominate measurement, and the 12-point settle tolerance prevents constant window movement.
- Reachability auditing is opt-in through `autoAuditUnreachableShortcuts` because it builds a simulated event and routes it for every inspected item.

The common mistake is assuming that disabling one visual feature disables all related computation. Auto-audit dots depend on the full audit, while `showExecutedHUD` controls only a toast. Disabling the tooltip-style HUD still records usage and still audits internally if auditing remains enabled.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide

### Panel opens but the shortcut seems to do nothing

Check reachability first, because the visible row may still be clickable:

1. Look at the leading status dot: green, amber or red.
2. Amber means the chord is blocked but activation may still work.
3. Red means both chord and activation are closed.
4. If the row has no shortcut, the chord path is `.noChord`, which is a property of the command, not a blocking defect.

Common blockers:

- `.claimedByFilter`: the queue turned the final key into a search token.
- `.capturedByPanelKey`: the key belongs to paging or another panel action.
- `.unresolvedByRouter`: no routing path accepted the probe.
- `.unmappableKey`: the step has no virtual key code.
- `.disabledItem`: `AXEnabled` was false.
- `.refusedByPolicy`: a system or config-tool row is restricted.
- `.noExecutionTarget`: neither an Accessibility element nor a replayable chord is available.

### A conflict exists but the “winner” line is undecided

That indicates `tied` rather than a guaranteed winner. At the same lowest layer, the operating system chooses registration order. Because no on-disk record expresses that order, the verifier does not guess. The fix is to remove one rule at its source — system shortcuts, the application, or the installed tool.

### Combo lookup returns nothing for a combo I know exists

Return `nil` from the combo parser means the query is not a combo at all. Plain text such as `safari screenshot` is handled as a normal search. A combo query requires exactly one key and at least one modifier. Verify the spelling and ensure it is not mixed with arbitrary words.

### Live shortcut test says “inconclusive”

Inconclusive is intentional. It means the key passed all monitored event taps but produced no visible evidence afterwards. macOS or a lower mechanism may have consumed or rewritten it. The test names the blind spot rather than presenting a confident but unproven result.

### Exported Markdown does not preserve pipes

Pipe characters in titles and shortcuts are escaped as `\|`. Table cells are rebuilt from these lines, so an escaped pipe appears as literal backslash plus pipe in the output. This is intentional escaping, not loss of content.

### Karabiner bridge does not log repeatedly

Missing Karabiner is treated as a steady-state machine condition. After the first warning, subsequent failures are silent. To diagnose it, check whether the CLI exists at the default path, whether `KANAME_KARABINER_CLI` overrides it, and whether a wedged daemon caused the 0.8-second write timeout.

**Section sources**
- [PanelTriggerAudit.swift](file://Kaname/Core/Pure/PanelTriggerAudit.swift)
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [LiveTestVerdict.swift](file://Kaname/Core/Pure/LiveTestVerdict.swift)
- [MarkdownExporter.swift](file://Kaname/Core/Pure/MarkdownExporter.swift)
- [KarabinerBridge.swift](file://Kaname/Core/Services/KarabinerBridge.swift)

## Conclusion

This reference documents user-facing behaviour rather than implementation history. The central contracts are:

- Triggering is separate from filtering. The modifier that opens the panel is not its first filter token.
- The modifier queue doubles as chord input, but auto-completion requires exactly one survivor, one modifier set and one letter.
- Every menu row is reachable through activation; the typed chord is a fallback.
- Chord composition swallows only strokes genuinely composed from the panel's contribution.
- Search grammar must-match-all, accepts pinyin, pinyin initials and English word initials, and treats combo spellings as owner-or-free answers instead of empty scans.
- Conflict categories name the responsible pairing; verdicts distinguish definite winners from honest ties.
- The conflict centre caches a complete scan, throttles redraws, and recomputes scoped results without rescanning on every access.
- Live testing reasons from a real keypress and labels confidence levels instead of presenting guesses as facts.
- Usage statistics store identifiers, counts and timestamps only, capped at 800 entries with LRU eviction.
- External automation exposes idempotent presentation actions through a closed AppleScript dictionary and URL whitelist.
- Karabiner integration is best-effort, bounded, silent after the first failure, and cleared reliably on exit.

Wherever the behaviour depends on more than one subsystem, the reference names each contributing gate or model. Where documentation might obscure an uncertainty, the relevant component names the uncertainty directly — most notably in tied-conflict verdicts and inconclusive live-test observations.