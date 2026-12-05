# Panel Layout, Placement & Filtering Types

<cite>
**Referenced Files in This Document**
- [PanelBudget.swift](file://Kaname/Core/Pure/PanelBudget.swift)
- [PanelColumnFill.swift](file://Kaname/Core/Pure/PanelColumnFill.swift)
- [PanelPlacement.swift](file://Kaname/Core/Pure/PanelPlacement.swift)
- [OverlayPlacement.swift](file://Kaname/Core/Pure/OverlayPlacement.swift)
- [PanelTheme.swift](file://Kaname/Core/Pure/PanelTheme.swift)
- [RowLayout.swift](file://Kaname/Core/Pure/RowLayout.swift)
- [HeaderLayout.swift](file://Kaname/Core/Pure/HeaderLayout.swift)
- [PanelOrdering.swift](file://Kaname/Core/Pure/PanelOrdering.swift)
- [PanelSortOrder.swift](file://Kaname/Core/Pure/PanelSortOrder.swift)
- [PanelHighlighter.swift](file://Kaname/Core/Pure/PanelHighlighter.swift)
- [NavigationKey.swift](file://Kaname/Core/Pure/NavigationKey.swift)
- [PanelKeyIntake.swift](file://Kaname/Core/Pure/PanelKeyIntake.swift)
- [PanelSelection.swift](file://Kaname/Core/Pure/PanelSelection.swift)
- [PanelState.swift](file://Kaname/Core/Pure/PanelState.swift)
- [PanelFilter.swift](file://Kaname/Core/Pure/PanelFilter.swift)
- [FilterChordCompletion.swift](file://Kaname/Core/Pure/FilterChordCompletion.swift)
- [PaginationPlan.swift](file://Kaname/Core/Pure/PaginationPlan.swift)
- [PanelPageFlow.swift](file://Kaname/Core/Pure/PanelPageFlow.swift)
- [PanelSections.swift](file://Kaname/Core/Pure/PanelSections.swift)
- [PanelEmptyKind.swift](file://Kaname/Core/Pure/PanelEmptyKind.swift)
- [PanelRowBuilder.swift](file://Kaname/Core/Pure/PanelRowBuilder.swift)
- [PanelTriggerAudit.swift](file://Kaname/Core/Pure/PanelTriggerAudit.swift)
- [PanelBudgetTests.swift](file://Tests/KanameCoreTests/PanelBudgetTests.swift)
- [PanelFitTests.swift](file://Tests/KanameCoreTests/PanelFitTests.swift)
- [PanelFilterTests.swift](file://Tests/KanameCoreTests/PanelFilterTests.swift)
- [PanelOrderingTests.swift](file://Tests/KanameCoreTests/PanelOrderingTests.swift)
- [NavigationKeyTests.swift](file://Tests/KanameCoreTests/NavigationKeyTests.swift)
- [PanelSectionsTests.swift](file://Tests/KanameCoreTests/PanelSectionsTests.swift)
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

`Kaname/Core/Pure` holds the app's panel data types. Nothing here touches the event tap, menus, Accessibility layers or SwiftUI directly. Each type is either a small configuration enum, an immutable snapshot, or pure arithmetic that turns inputs into outputs with deterministic results. The business layer composes them; `PanelSession` builds and mutates `PanelState`, then hands the resulting snapshot to SwiftUI for display.

This document describes only the pure types: how layout constraints are expressed, where panels are placed, how rows are measured, how filtering and sorting decide what survives, and how structural outputs become groups of rows that the surface can render. Concrete construction examples are given at the end so callers can see which arguments belong together without copying implementation text.

The central idea is separation of concern: `PanelState` records filter tokens, page position, selection, sections and per-row flags without deciding how those values were produced. `PanelFilter`, `PanelSortOrder`, `PanelOrdering`, `PaginationPlan`, `PanelPageFlow` and `PanelRowBuilder` perform calculations instead.

## Project Structure

All types relevant to this document live under `Kaname/Core/Pure`. Their responsibilities cluster naturally:

| Cluster | Types | Responsibility |
|---|---|---|
| Geometry and layout budgets | `PanelBudget`, `RowLayout`, `HeaderLayout`, `PanelPageFlow`, `PanelColumnFill` | How many rows fit, how columns split, how bands flow. |
| Placement and theme | `PanelPlacement`, `OverlayPlacement`, `PanelTheme` | Where the panel sits, whether it covers, fills or beside the window. |
| Ordering and highlighting | `PanelOrdering`, `PanelSortOrder`, `PanelHighlighter` | Which row comes first and which chords glow while modifiers are held. |
| Navigation and selection | `NavigationKey`, `PanelKeyIntake`, `PanelSelection`, `PanelState` | Physical keys → direction → index → bindable surface state. |
| Filtering | `PanelFilter`, `FilterChordCompletion` | Ordered modifier/letter tokens and single-result chord completion. |
| Pagination | `PaginationPlan`, `PanelPageFlow` | Whether paging wraps and how pages change height. |
| Structural output | `PanelSections`, `PanelEmptyKind`, `PanelRowBuilder`, `PanelTriggerAudit` | Section ordering, empty-state meaning, row group assembly and execution verdicts. |

```mermaid
flowchart TD
    Input["Physical key or typed character"] --> Intake["PanelKeyIntake<br/>isConsumedBeforeComposition"]
    Intake --> Direction["NavigationKey.direction"]
    Direction --> Selection["PanelSelection.resolved"]
    Selection --> State["PanelState<br/>pageIndex, flatRowIDs"]
    Input --> Filter["PanelFilter<br/>tokens, query, modifiers"]
    Filter --> Completion["FilterChordCompletion.rowID"]
    Filter --> Order["PanelSortOrder + PanelOrdering"]
    Order --> Builder["PanelRowBuilder.build"]
    Builder --> Sections["PanelSections.combine + visible"]
    Sections --> Page["PanelPageFlow.layout / solve"]
    Page --> Budget["PanelBudget.budget"]
    Placement["OverlayPlacement + PanelPlacement"] --> State
    Theme["PanelTheme"] --> State
```

**Diagram sources**
- [PanelKeyIntake.swift:23-59](file://Kaname/Core/Pure/PanelKeyIntake.swift#L23-L59)
- [NavigationKey.swift:14-47](file://Kaname/Core/Pure/NavigationKey.swift#L14-L47)
- [PanelSelection.swift:25-32](file://Kaname/Core/Pure/PanelSelection.swift#L25-L32)
- [PanelFilter.swift:11-76](file://Kaname/Core/Pure/PanelFilter.swift#L11-L76)
- [FilterChordCompletion.swift:28-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L28-L82)
- [PanelSortOrder.swift:28-49](file://Kaname/Core/Pure/PanelSortOrder.swift#L28-L49)
- [PanelOrdering.swift:150-184](file://Kaname/Core/Pure/PanelOrdering.swift#L150-L184)
- [PanelRowBuilder.swift:48-71](file://Kaname/Core/Pure/PanelRowBuilder.swift#L48-L71)
- [PanelSections.swift:43-161](file://Kaname/Core/Pure/PanelSections.swift#L43-L161)
- [PanelPageFlow.swift:86-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L86-L189)
- [PanelBudget.swift:12-18](file://Kaname/Core/Pure/PanelBudget.swift#L12-L18)
- [OverlayPlacement.swift:18-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L18-L200)
- [PanelPlacement.swift:5-22](file://Kaname/Core/Pure/PanelPlacement.swift#L5-L22)
- [PanelTheme.swift:11-40](file://Kaname/Core/Pure/PanelTheme.swift#L11-L40)

**Section sources**
- [PanelBudget.swift:1-18](file://Kaname/Core/Pure/PanelBudget.swift#L1-L18)
- [PanelState.swift:1-203](file://Kaname/Core/Pure/PanelState.swift#L1-L203)

## Core Components

### Pure layout budget: `PanelBudget`

`PanelBudget` answers one narrow question used by `PanelState.rowBudget`: given a total row count, a page size and the number of headings, how many rows and headings should be reserved for frame sizing? It deliberately does not implement pagination. An empty result set returns zero rows and zero headings; otherwise the allocation is capped at the page size but keeps every heading.

| Argument | Meaning | Output when argument is zero or negative |
|---|---|---|
| `totalRows` | Number of filtered rows this session produced | Returns an allocation of zero rows and zero headings. |
| `pageSize` | Maximum rows shown in one column before pagination applies | Capped to `pageSize`; never allocates more than one page. |
| `headings` | Titled section blocks that reserve space above their rows | Kept as-is; clamped to zero when negative. |

Typical call shape: `PanelBudget.budget(totalRows: pageSize, pageSize: settingMaxItemsPerPage, headings: cardAndHeadingBudget.headings)`. For 80 filtered rows with a page limit of 24 and two headings, the result is 24 rows and two headings — the budget must not request enough room for all 80. For zero total rows the budget releases the whole budget slot.

`PanelBudget.Allocation` carries exactly `rows` and `headings`, is `Equatable` and `Sendable`, and lets callers compare before replacing an old cached budget.

**Section sources**
- [PanelBudget.swift:1-18](file://Kaname/Core/Pure/PanelBudget.swift#L1-L18)
- [PanelBudgetTests.swift:6-16](file://Tests/KanameCoreTests/PanelBudgetTests.swift#L6-L16)

### Column fill: `PanelColumnFill`

`PanelColumnFill` decides how many rows each column receives. Reading order goes down one column before the next, so arrow-key navigation over `flatRowIDs` matches visual reading order. Filling is greedy: the first column consumes up to its capacity, then the second, and so on. Only the last column may be partially filled. When the capacity cannot hold the rows across the requested columns, the algorithm falls back to an even split so no row is lost.

| Method | Inputs | Output |
|---|---|---|
| `split(rows:into:capacity:)` | Row values, column count, maximum rows per column | Subarrays whose flattening equals the original array. |
| `counts(rowCount:into:capacity:)` | Counts only, no values | Number of rows assigned to each column. |
| `evenCounts(_:_:)` | Private helper for the fallback path | Base amount plus one extra per leading column until the remainder is distributed. |

Construction example for measuring a page without drawing it:

| Rows | Columns | Capacity | Expected counts |
|---|---|---|---|
| 20 | 3 | 10 | `[10, 10, 0]` |
| 21 | 3 | 8 | `[8, 8, 5]` |
| 100 | 3 | 8 | Even split because 100 exceeds `3 × 8` → `[34, 33, 33]` |
| 0 | 3 | 8 | `[0, 0, 0]` |

The public contract is invariant-preserving: `split` never drop, duplicate or reorder elements, and `counts` is the same arithmetic used by `split`. `PanelPageFlow` uses `counts` when laying out cards so measurement and rendering cannot drift apart.

**Section sources**
- [PanelColumnFill.swift:1-64](file://Kaname/Core/Pure/PanelColumnFill.swift#L1-L64)

### Panel placement and overlay geometry

`PanelPlacement` names the four user-visible modes: covering the front window, a fixed centred size, filling the screen, or beside the window. Its `titleKey` supplies localized settings labels. It is purely an identity with Codable and hashing support.

`OverlayPlacement` performs all coordinate math:

| Member | Purpose |
|---|---|
| `coverMargin` | Extra breathing room around the cover size. |
| `searchMinimumWidth`, `searchMaximumWidth`, `searchMinHeight` | Search field bounds. |
| `screenMargin` | Distance kept from the visible screen edge. |
| `coverWindowSize(windowFrame:visible:natural:)` | Centres a window-sized rectangle in `visible`, keeping the natural size as a minimum. |
| `coverSize(windowFrame:visible:natural:)` | Falls back to the whole visible frame when no window frame has arrived yet. |
| `coveredHeight(contentHeight:coverHeight:limit:)` | Prefers the cover height but never exceeds `limit`. |
| `containedFrame(_:in:)` | Clamps and shifts a frame so neither axis hangs off `visible`. |
| `topInset(safeAreaTop:)` | Chooses between menu-bar safe area and the generic screen margin. |
| `fillScreenFrame(visible:safeAreaTop:)` | Full-width frame trimmed below the safe area. |
| `clampedTop(_:in:safeAreaTop:)` | Pushes a frame down when it would land inside the top safe area. |
| `searchSize(windowFrame:visible:contentWidth:placement:)` | Size rules for the search palette. |
| `searchFrame(windowFrame:visible:size:placement:)` | Frame for the palette based on placement mode. |
| `besideWindowFrame(windowFrame:visible:size:)` | Right, then left, then below the window. |

For `coveredHeight`, if the content wants 300 points but the window needs 500, the result is still at least 500. For `containedFrame`, a frame already large as the screen is clamped rather than shifted past the edge, because adding margins would push it off.

**Section sources**
- [PanelPlacement.swift:1-22](file://Kaname/Core/Pure/PanelPlacement.swift#L1-L22)
- [OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)
- [PanelFitTests.swift:88-158](file://Tests/KanameCoreTests/PanelFitTests.swift#L88-L158)

### Styling surface: `PanelTheme`

`PanelTheme` now expresses only three options: `system`, `light` and `dark`, each backed by an existing appearance. The localised title maps through `titleKey`. Decoding handles legacy `"paper"`, `"graphite"` and `"midnight"` strings by mapping them to light or dark, while any unrecognized string defaults to `system` — the current default — so old settings do not reset unexpectedly.

| Stored value | Mapped to |
|---|---|
| `system` | System-follow theme. |
| `light` | Light appearance. |
| `dark` | Dark appearance. |
| `paper` | Light appearance. |
| `graphite`, `midnight` | Dark appearance. |
| Any other string | System appearance. |

**Section sources**
- [PanelTheme.swift:1-40](file://Kaname/Core/Pure/PanelTheme.swift#L1-L40)

### Row layout

`RowLayout` is pure width arithmetic. Every column reserves a stable width so the chord column never jumps when a conflict badge appears or disappears. Its reserved gutter includes the conflict badge, gaps, sub-level chevron and favourite star — 44 points total — even when nothing is drawn there.

Thresholds:

| Constant | Value | Effect |
|---|---:|---|
| `gutterWidth` | 44 | Reserved trailing slot width. |
| `horizontalPadding` | 8 | Row-side padding on both sides. |
| `columnGap` | 8 | Gap between normal grid columns. |
| `columnSpacing` | 28 | Spacing consumed by multi-column grids. |
| `chevronWidth` | 8 | Space for the sub-level marker. |
| `noteThreshold` | 300 | Menu path column hidden below this row width. |
| `wideThreshold` | 380 | Menu path receives a wider share above this. |

Two public entry points exist: `rowWidth(contentWidth:columns:spacing:)` divides available width per column, and `metrics(rowWidth:keyPosition:keyStyle:)` produces a `RowLayout.Metrics` record containing `titleWidth`, `keyWidth`, `noteWidth` and flags such as `showsNote` and `noteHugsChord`.

Key widths are style-dependent and clamped:

| KeyFormatter style | Cap |
|---|---:|
| Symbols (rounded squares) | 116 pt |
| Words (plain text) | 132 pt |

A typical metrics call asks for the row width, the key position and whether symbols or words are used, then reads `titleWidth` from the returned metrics. Below 300 points the note column is dropped and only the title and chord remain. Above 380 points the note gets 34 percent of content width, clamped between 88 and 168 points.

**Section sources**
- [RowLayout.swift:1-128](file://Kaname/Core/Pure/RowLayout.swift#L1-L128)

### Header layout and grouped headers

`HeaderLayout` measures the title bar. The search field is sized from a constant 60-character ceiling, 20-character minimum, 7-point advance and 64 points of non-text chrome, giving `searchFieldWidth` and `searchFieldMinimumWidth`. A floor of 110 points guarantees the field stays usable even on very narrow screens. Everything else in the title bar is accounted for by `searchHeaderChrome`, so `searchMinimumWidth` and `searchMaximumWidth` are the sum of field width and header chrome.

`init(width:)` selects between three layouts:

| Condition | Layout | Visible controls |
|---|---|---|
| ≥ 600 pt | `.full` | Result count, favourites toggle, modifier chips, app name, subtitle. |
| ≥ 460 pt | `.tight` | No result count. |
| < 460 pt | `.minimal` | Almost only the search field. |

`PanelSections.cardAndHeadingBudget(appHeading:systemCount:toolCounts:)` provides the grouping side of measurement. It always counts one app card, one system card only when that section has rows, and one card per non-empty tool. Headings follow the same rule except that an app heading is excluded when the app card is headed by the title bar rather than a list heading. Both the card count and heading count feed `PanelBudget` so the widest combined view does not shrink unexpectedly during narrowing.

**Section sources**
- [HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)
- [PanelSections.swift:127-161](file://Kaname/Core/Pure/PanelSections.swift#L127-L161)

### Ordering and sort control

`PanelOrdering` sorts `BindingItem`s by shortcut, treating function keys as the words they print (`f1`, `f2`, `g`). Modifier comparison follows significance — command, option, control, shift — rather than canonical printing order, so a command-only shortcut leads every other modifier level while still grouping related shortcuts. Holding a modifier lifts matching chords to the front without removing anything.

Key behaviour:

| Operation | Input | Output |
|---|---|---|
| `compare(_:_:)` | Two `KeyChord`s | Lexicographic step order, with shorter chords before longer ones when steps match. |
| `uses(_:allOf:)` | One chord and a modifier set | True when some stroke carries every modifier. |
| `areInIncreasingOrder(_:_:emphasizing:)` | Two items plus optional held modifiers | Total order using chord, then case-insensitive title, then item id. |
| `sorted(_:emphasizing:)` | Item array and optional held modifiers | New sorted array. |
| `sortedByMenuGroup(_:emphasizing:)` | Items from one source | Top-level menu-order blocks, shortcut order within each. |
| `sortedIndicesByMenuGroup(_:emphasizing:)` | Same indices-based variant | Permutation of input indices. |

`PanelSortOrder` exposes the choice as `byModifier` and `byMenuGroup`. Its generic `sorted(_:by:emphasizing:)` variant is important because hits carry a reference to their resolved binding; re-indexing by id would collapse two different bindings with the same identifier into one row. It delegates to `PanelOrdering.areInIncreasingOrder` or `PanelOrdering.sortedIndicesByMenuGroup` depending on the chosen strategy.

A representative order without emphasis for these five commands is Copy, Redo, Option-C, Control-Option-C, Control-C. With command emphasised, both command chords lead even though one also requires Shift. Alphabetical title comparison resolves ties, and item id provides the final total tie-break required by Swift’s stable sorting contracts.

**Section sources**
- [PanelOrdering.swift:1-184](file://Kaname/Core/Pure/PanelOrdering.swift#L1-L184)
- [PanelSortOrder.swift:1-49](file://Kaname/Core/Pure/PanelSortOrder.swift#L1-L49)
- [PanelOrderingTests.swift:9-114](file://Tests/KanameCoreTests/PanelOrderingTests.swift#L9-L114)

### Highlight selection computation

`PanelHighlighter.highlightedIDs(items:prefix:heldModifiers:)` returns a `Set<String>` of row identifiers that should glow.

Rule priority:

1. If `prefix` is non-empty and not a bare modifier chord, resolve it against `items` and highlight only matching ids.
2. Otherwise, if physical `heldModifiers` are present, include rows whose first chord step carries every held modifier.
3. Otherwise return an empty set.

This distinction exists because holding ⌥⌘C is a physical shortcut performed on the front application, whereas ⌥⌘ added through the title bar is a filter that continues accepting subsequent letters. Once the user descends into a composed chord, the prefix path takes over and highlights every candidate at the current depth.

Expected output shapes:

| `prefix` | `heldModifiers` | Result |
|---|---|---|
| Empty | None | Empty set. |
| Empty | `[command]` | All rows whose first step contains command. |
| `[⌘C]` | None | Ids whose prefix resolves to that exact chord. |
| `[⌘C]` | `[control]` | Prefix resolution wins; held modifiers do not widen the set. |
| Empty | Empty | Empty set. |

**Section sources**
- [PanelHighlighter.swift:1-25](file://Kaname/Core/Pure/PanelHighlighter.swift#L1-L25)

### Navigation surface

`NavigationDirection` is `{ up, down, left, right }`. `NavigationKey.direction(keyCode:modifiers:)` maps Arrow keys and the Emacs family under Control:

| Key code | Without modifiers | With Control |
|---|---|---|
| 126 | Up | — |
| 125 | Down | — |
| 123 | Left | — |
| 124 | Right | — |
| 35 | — | Up |
| 45 | — | Down |
| 11 | — | Left |
| 3 | — | Right |

Any additional modifier pair makes the mapping reject the press. `NavigationKey.isSlash(keyCode:modifiers:characters:)` returns true only for a plain `/`, preferring the decoded character when present and falling back to the slash key code when decoding was unavailable. Paging keys are deliberately excluded; `PagingKeyPlan` owns the configurable page keys.

`PanelKeyIntake.isConsumedBeforeComposition(...)` decides whether the global event tap should swallow a key before chord composition begins. It returns true for:

| Condition | Reason |
|---|---|
| Plain `/` | Opens the search palette. |
| Escape | Closes the panel regardless of character decoding. |
| Directional arrow or Emacs key over pressed-but-unlatched modifiers | Panel navigation. |
| Configurable paging pair | Own decision is delegated to `PagingKeyPlan.step`. |
| Run/copy action | Delegated to `RowKeyRouter.action`. |

Backspace is intentionally absent here because undoing a latched tick must go through `ShortcutEngine.shouldSwallowComposed`, the only place that knows whether a tick exists. `PanelKeyIntake` documents the difference between physically-held modifiers and latched modifiers precisely to avoid inventing combinations the user did not press.

**Section sources**
- [NavigationKey.swift:1-47](file://Kaname/Core/Pure/NavigationKey.swift#L1-L47)
- [PanelKeyIntake.swift:1-59](file://Kaname/Core/Pure/PanelKeyIntake.swift#L1-L59)
- [NavigationKeyTests.swift:6-37](file://Tests/KanameCoreTests/NavigationKeyTests.swift#L6-L37)

### Selection state

`PanelSelection.resolved(previous:rowCount:)` is the single place that computes the new cursor after rows have been rebuilt.

| Previous | Row count | Result |
|---|---:|---|
| -1 | 0 | -1 |
| Any | 0 | -1 |
| Any | 1 | 0 |
| 0 | ≥ 2 | 0 |
| In range | ≥ 2 | Previous index |
| Out of range | ≥ 2 | -1 |

The critical rule is “exactly one row means select it”. That prevents the which-key promise from breaking when modifier narrowing leaves one row and the user presses Return immediately. Auto-selection for long lists is rejected because selecting the first item from forty could run a shortcut the user did not inspect.

**Section sources**
- [PanelSelection.swift:1-32](file://Kaname/Core/Pure/PanelSelection.swift#L1-L32)

### Bindable panel snapshot

`PanelState` is the read-only-ish surface passed to SwiftUI. Most fields are replaced wholesale whenever the engine recomputes; mutations occur only inside clearly named methods such as `beginRunning`, `endRunning` and `beginNewSession`.

Important fields:

| Field | Ownership | UI purpose |
|---|---|---|
| `groups` | Built by `PanelRowBuilder` | Groups of `PanelRow` values. |
| `flatRowIDs` | Built alongside groups | Arrow, paging and run-key addressing. |
| `filter` | `PanelFilter` queue | Current tokens. |
| `pageCount` | Computed from filtered total and page size | `‹` and `›`. |
| `pageIndex` | Page selection | Current group/page. |
| `heldModifiers` | Current physical modifiers | Used with `PanelHighlighter`. |
| `latchedModifiers`, `latchedOrder` | Title-bar ticks | Sticky narrowing that undoes in LIFO order. |
| `shiftHintActive` | Session-scoped Shift hint | Glyph-mode addressability. |
| `expandedTools` | User fold state | Tool cards opened by the user. |
| `isNarrowing` | Temporary build flag | Keeps tool cards open while filtering. |
| `triggerNarrowPending` | Trigger gesture guard | Prevents the summoning modifier from becoming a filter token. |
| `rowBudget`, `headingBudget`, `cardBudget` | Window-sizing cache | Prevents jumpiness while filters change. |
| `hasSingleMatch` | Derived from `flatRowIDs.count` | Footer hint; selection itself is computed separately. |
| `runningRowID` | Exclusive run gate | Prevents double runs. |

A new session resets page position, completed row, prefixes, filter contents, held and latched modifiers, hint mode, expanded tools and narrow state. It does **not** move the cursor onto `PanelState`; the keyboard cursor lives on `EngineState` and is reset there. This separation keeps presentation state separate from interactive driver state.

```mermaid
sequenceDiagram
    participant Engine as "PanelSession"
    participant Filter as "PanelFilter"
    participant Sort as "PanelSortOrder"
    participant Build as "PanelRowBuilder"
    participant Sections as "PanelSections"
    participant Flow as "PanelPageFlow"
    participant View as "SwiftUI"

    Engine->>Filter: appendLetter or toggleModifier
    Engine->>Engine: rebuildItems()
    Engine->>Sort: sorted(items, emphasizing: held)
    Sort-->>Engine: ordered items
    Engine->>Sections: combine + visible + counts
    Sections-->>Engine: entries, counts
    Engine->>Build: build(specs)
    Build-->>Engine: groups, flatRowIDs
    Engine->>Flow: solve(cards, columns, availableHeight)
    Flow-->>Engine: layout + contentHeight
    Engine->>Engine: beginNewSession(), compute budgets
    Engine-->>View: new PanelState snapshot
    View->>Engine: key events
    Engine->>Filter: popLastToken()
    Engine->>Sort: resort on modified tokens
```

**Diagram sources**
- [PanelState.swift:120-203](file://Kaname/Core/Pure/PanelState.swift#L120-L203)
- [PanelFilter.swift:48-76](file://Kaname/Core/Pure/PanelFilter.swift#L48-L76)
- [PanelRowBuilder.swift:48-71](file://Kaname/Core/Pure/PanelRowBuilder.swift#L48-L71)
- [PanelSections.swift:43-161](file://Kaname/Core/Pure/PanelSections.swift#L43-L161)
- [PanelPageFlow.swift:136-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L136-L189)
- [PanelSortOrder.swift:28-49](file://Kaname/Core/Pure/PanelSortOrder.swift#L28-L49)

**Section sources**
- [PanelState.swift:1-203](file://Kaname/Core/Pure/PanelState.swift#L1-L203)

## Detailed Component Analysis

### Filtering and chord completion

`PanelFilter.Token` is either a modifier set or a lowered letter. Tokens keep insertion order, which is why `toggleModifier` removes the existing instance wherever it appears instead of appending and deduplicating. Removing a middle modifier preserves the relative order of the remaining ones. `query` joins token glyphs and lowercased letters with single spaces, producing `"⌃ f"`-style search text; `modifiers` unions all modifier tokens, and `letters` extracts the characters in order.

Construction pattern:

| Step | Call | Token queue | Query | Modifiers |
|---|---|---|---|---|
| 1 | `toggleModifier(.control)` | `[mod ⌃]` | `"⌃"` | `⌃` |
| 2 | `appendLetter("F")` | `[mod ⌃, letter f]` | `"⌃ f"` | `⌃` |
| 3 | `toggleModifier(.option)` | `[mod ⌃, letter f, mod ⌥]` | `"⌃ f ⌥"` | `⌃ ⌥` |
| 4 | `toggleModifier(.option)` | `[mod ⌃, letter f]` | `"⌃ f"` | `⌃` |
| 5 | `popLastToken()` | `[mod ⌃]` | `"⌃"` | `⌃` |
| 6 | `clear()` | `[]` | `""` | empty |

`FilterChordCompletion.rowID(filter:items:remainingRowIDs:remainingRowCount:)` returns exactly one row identifier when the entire remaining panel converges on a single visible row and that row’s chord exactly matches the last filter token. It refuses to run:

- More than one surviving row.
- Fewer rows than actually displayed.
- An empty filter.
- Zero or more than one letter.
- A filter with no modifier tokens.
- A row whose id differs from the sole displayed row.
- An empty or non-exact chord.
- A disabled row.
- A row whose policy forbids running.

Expected output for the single-chord success case is the matched row id, which the caller executes through the same path used by clicking or the run key. For any ambiguous query — including `⌥ ⌘ h` when multiple matches survive — it returns `nil` and lets the panel continue acting as a filter.

**Section sources**
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)
- [PanelFilterTests.swift:8-82](file://Tests/KanameCoreTests/PanelFilterTests.swift#L8-L82)

### Pagination plan and page flow

`PaginationPlan` assumes the list has at least one page and wraps at boundaries. It offers a clamp for stale indices, `nextPage` and `previousPage` wrapping logic, and a `moved(from:to:pageCount:)` boolean that lets callers skip a full rebuild when the effective page is unchanged.

Call shapes:

| Situation | `from` | `pageCount` | `nextPage` | `previousPage` |
|---|---:|---:|---:|---:|
| Middle page | 2 | 5 | 3 | 1 |
| Last page | 4 | 5 | 0 | 3 |
| First page | 0 | 5 | 1 | 4 |
| Overstated index | 10 | 3 | 1 | 2 |
| Single page | 0 | 1 | 0 | 0 |

`PanelPageFlow` lays grouped cards into bands of columns. Each card occupies `ceil(rows / capacity)` columns, clipped to the page width. When a card cannot start the current band, it moves to the next band and the cursor resets. `PanelColumnFill.counts` then splits that card’s rows into its columns.

`solve(cards:columns:availableHeight:)` tries increasing capacities starting at one, recording the smallest layout that fits and, once overflow begins, remembering the shortest overflowing layout too. `fittedHeight(cards:columns:)` iterates the same candidates eight times to find a fixed point close to the window height. `stackedHeight(cards:columns:)` estimates the previous full-width-card shape, which `fittedHeight` uses as its initial guess so the panel shrinks rather than grows when switching to flowing layout.

`contentHeight(_:cards:)` sums the top and bottom paddings, inter-band gaps and the tallest card in each band. Chrome is computed per card through `chrome(of:)`, adding the vertical inset twice plus the title strip and rule when the card has a title.

```mermaid
flowchart TD
    Start(["Layout request"]) --> ComputeNeeded["Compute needed columns per card"]
    ComputeNeeded --> FitBand{"Can card<br/>start the band?"}
    FitBand -->|No| NextBand["Start next band,<br/>reset column cursor"]
    FitBand -->|Yes| SplitRows["Split card rows<br/>with PanelColumnFill.counts"]
    NextBand --> SplitRows
    SplitRows --> AppendPlacement["Record band, start,<br/>span, column rows"]
    AppendPlacement --> MoreCards{"More cards?"}
    MoreCards -->|Yes| ComputeNeeded
    MoreCards -->|No| Heights["Compute contentHeight"]
    Heights --> Iterate["Try capacities up to totalRows"]
    Iterate --> Best{"Fits within<br/>availableHeight?"}
    Best -->|Yes| KeepBest["Record best layout"]
    Best -->|No| TryOverflow["Keep shortest overflowing layout"]
    KeepBest --> FixedPoint["Iterate fittedHeight up to eight times"]
    TryOverflow --> FixedPoint
    FixedPoint --> End(["Return Layout"])
```

**Diagram sources**
- [PanelPageFlow.swift:86-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L86-L189)
- [PanelColumnFill.swift:45-64](file://Kaname/Core/Pure/PanelColumnFill.swift#L45-L64)

**Section sources**
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)

### Structural output

`PanelSectionID` is `.app`, `.system` or `.tool(ConfigTool)`. `PanelEntry` pairs a `PrefixHit` with its owning section. `PanelSections` then:

1. Wraps binding items into `PrefixHit`s using `hits(for:)`. System items get a nil `nextKey` and zero `remainingSteps` because they represent complete single-stroke shortcuts.
2. Concatenates sections in the requested order without sorting or de-duplication.
3. Provides `combine(app:system:tool:)` for the fixed app-first, system-second, then tool order.
4. Exposes `sectionOrder(tool:)`, `counts(in:)`, `nonEmptySectionCount(...)`, `cardAndHeadingBudget(...)` and `boundary(in:)`.
5. Exposes `visible(entries:expandedTools:narrowing:)` to remove folded tool rows from the walking sequence while preserving their title card.

`PanelEmptyKind` distinguishes four no-results states by fixed precedence: permission requirement, scanning, no favorites, and no matches. Because a missing permission hides everything, it ranks above the scanning message.

`PanelRowBuilder.Spec` describes one row independently of grouping. `build(_:)` creates `PanelRow` objects with sequential indices, collects their ids into `flatRowIDs`, and merges specs sharing the same `groupTitle` into one `PanelGroup`. The id-to-group map prevents repeated linear searches, making grouping O(n) in the number of specs.

`PanelTriggerAudit` is the pure self-check behind the per-row status dot. It simulates two independent execution paths without performing real events:

| Verdict | Conditions |
|---|---|
| Executable | At least one path runs the command and no chord is blocked. |
| Shortcut blocked | Some chord exists but its final key is claimed or unresolved, while activation still works. |
| Unreachable | Neither shortcut nor activation succeeds. |

The two blockers are `ShortcutBlocker` (`noChord`, `claimedByFilter`, `capturedByPanelKey`, `unresolvedByRouter`, `unmappableKey`) and `ActivationBlocker` (`disabledItem`, `refusedByPolicy`, `noExecutionTarget`). `noChord` is treated as a property of the command, not as a failure, so it does not mark the row yellow when clicking would still work. The audit receives the exact `routingItems` the engine will use and the pressable row ids from the current snapshot, so the two-path union reflects the real execution context rather than the currently filtered page.

**Section sources**
- [PanelSections.swift:1-161](file://Kaname/Core/Pure/PanelSections.swift#L1-L161)
- [PanelEmptyKind.swift:1-40](file://Kaname/Core/Pure/PanelEmptyKind.swift#L1-L40)
- [PanelRowBuilder.swift:1-71](file://Kaname/Core/Pure/PanelRowBuilder.swift#L1-L71)
- [PanelTriggerAudit.swift:1-200](file://Kaname/Core/Pure/PanelTriggerAudit.swift#L1-L200)
- [PanelSectionsTests.swift:26-200](file://Tests/KanameCoreTests/PanelSectionsTests.swift#L26-L200)

## Dependency Analysis

The pure layer depends downward on key representation and formatting primitives, not on sessions, windows or SwiftUI.

```mermaid
graph TB
    OverlayPlacement["OverlayPlacement"]
    HeaderLayout["HeaderLayout"]
    PanelPlacement["PanelPlacement"]
    PanelTheme["PanelTheme"]
    PanelFilter["PanelFilter"]
    NavigationKey["NavigationKey"]
    PanelSelection["PanelSelection"]
    PanelOrdering["PanelOrdering"]
    PanelSortOrder["PanelSortOrder"]
    PanelHighlighter["PanelHighlighter"]
    PaginationPlan["PaginationPlan"]
    PanelPageFlow["PanelPageFlow"]
    PanelColumnFill["PanelColumnFill"]
    RowLayout["RowLayout"]
    PanelBudget["PanelBudget"]
    PanelSections["PanelSections"]
    PanelEmptyKind["PanelEmptyKind"]
    PanelRowBuilder["PanelRowBuilder"]
    PanelTriggerAudit["PanelTriggerAudit"]
    PanelState["PanelState"]
    PanelKeyIntake["PanelKeyIntake"]

    PanelKeyIntake --> NavigationKey
    PanelKeyIntake --> PaginationPlan
    PanelState --> PanelFilter
    PanelSortOrder --> PanelOrdering
    PanelHighlighter --> PanelOrdering
    PanelRowBuilder --> PanelTriggerAudit
    PanelPageFlow --> PanelColumnFill
    PanelPageFlow --> RowLayout
    PanelPageFlow --> OverlayPlacement
    PanelColumns["PanelColumnFill"]
    PanelBudget --> HeaderLayout
    PanelFilter --> PanelOrdering
    PanelSections --> PanelSortOrder
    PanelSections --> PanelState
    RowLayout --> HeaderLayout
    OverlayPlacement --> HeaderLayout
```

**Diagram sources**
- [PanelKeyIntake.swift:1-59](file://Kaname/Core/Pure/PanelKeyIntake.swift#L1-L59)
- [PanelState.swift:120-203](file://Kaname/Core/Pure/PanelState.swift#L120-L203)
- [PanelSortOrder.swift:28-49](file://Kaname/Core/Pure/PanelSortOrder.swift#L28-L49)
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [PanelSections.swift:1-161](file://Kaname/Core/Pure/PanelSections.swift#L1-L161)
- [OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)

There is no circular dependency in the pure layer. Ordering feeds sorting and highlighting; filtering depends on the ordering modifier check; pagination and page flow depend on column-fill and overlay metrics; placement depends on header constants; the builder depends on audit verdicts. The only upward consumers are `PanelState`, `PanelKeyIntake`, `PanelSortOrder` and `PanelPageFlow`, none of which reach back into the types below them.

## Performance Considerations

These types are selected for constant or linear cost with small, predictable input sizes. Panel rows normally number in the low hundreds, and column/page/band calculations iterate at most over that set once per rebuild.

| Type | Complexity | Why it matters |
|---|---:|---|
| `PanelColumnFill.split` | O(r) in row count | Called once per card per rebuild. |
| `PanelColumnFill.counts` | O(c) in column count | Used by both measurement and drawing. |
| `PanelRowBuilder.build` | O(n) | Group lookup is stored in a dictionary. |
| `PanelOrdering.compare` | O(m) in chord length | Comparison runs repeatedly inside `sorted(by:)`. |
| `PanelOrdering.menuGroupRanks` | O(n) | Runs once per sort pass. |
| `PanelHighlighter.highlightedIDs` | O(n) unless a non-modifier prefix is active | Short-circuits to a prefix resolver when possible. |
| `PanelPageFlow.solve` | O(c · t) where c = columns and t = total rows | Tested through `fittedHeight`, which caps iterations at eight. |
| `PanelTriggerAudit.audit` | One audit per audited item | Runs on the whole item set so a filtered-out row is not forgotten. |

`PanelPageFlow.fittedHeight` bounds its own iteration at eight attempts and compares floating-point heights within 0.5 points to prevent infinite loops on scaled displays. `PanelColumnFill.split` reserves array storage before appending, avoiding reallocations during per-page column building.

The most important stability guarantee is frame immutability during modifier-driven narrowing. `PanelBudget`, `headingBudget` and `cardBudget` are computed for the widest reachable list of the session and held while token contents change. Changing only the visible page index does not resize the window; folding and unfolding tool cards do, because they genuinely change the panel’s structural chrome.

## Troubleshooting Guide

### A pressed arrow does nothing

Check `NavigationKey.direction` first. Extra modifiers beyond the expected pair make it return `nil`. Remember that `PanelKeyIntake` computes the pressed modifiers by subtracting the physically held set, so a latched modifier must not be passed into the held parameter. If the key has no decoded character, the ANSI key-code branch takes over, which is why virtual keyboards remapping Caps Lock to Escape still close the panel.

### Backspace removes the wrong modifier

Backspace is consumed through `ShortcutEngine.shouldSwallowComposed`, not `PanelKeyIntake`. That is because the engine alone knows whether a tick is currently in flight, and undo must remove the *last* tick rather than whichever modifier happens to come last in signed-set order. Verify that the latching stack is being inspected there rather than assuming `PanelFilter.popLastToken` governs it.

### Narrowing to one row and pressing Return runs nothing

If `PanelSelection.resolved` received a row count of zero, it returns `-1`. A count of one returns zero unconditionally. If `flatRowIDs` is empty while the model still thinks a row exists, the mismatch is in the snapshot producer rather than in `PanelSelection`; the selection guard is correct because it deliberately refuses to invent a selection for an empty page.

### Autocomplete runs the wrong row

`FilterChordCompletion.rowID` requires `remainingRowCount == 1` and `remainingRowIDs.count == 1`. If the narrowed total differs from the rows drawn — for example because a folded card hides a row on the last page — completion is refused. Check that the same item set and page count reach both the completion gate and the row drawer.

### Paging key flashes and returns to page 1

A one-page list should never wrap. Confirm the caller passes the computed `pageCount` rather than a literal, and uses `PaginationPlan.moved` before rebuilding. A stale index is clamped before wrapping, so `-1` becomes `0` rather than indexing out of bounds.

### Panel overlaps its footer or the bottom of the display

`PanelFitTests` asserts that chrome equals header plus rule plus footer plus both content paddings, and that `OverlayMetrics.fittedPageSize` respects the smaller of the user setting and the geometric limit. If rows still disappear, verify that the footer is excluded from `rowBudget` and `headingBudget`, and that `PanelPageFlow.contentHeight` is used rather than the raw sum of rows times row height.

### Cover window leaves a gap at the window edge

`OverlayPlacement.coverWindowSize` adds `coverMargin` to the half-distance from centre to each farther window edge. If a custom margin was applied elsewhere too, the buffer can exceed expectations. Similarly, `containedFrame` only applies `screenMargin` when both axes still have room.

### Third-party tool rows disappear from conflict reports

`PanelSections.configToolRows(_ rows: showing:)` filters only for display. Conflicts, scans and combo answers read the full configuration set. If a row is missing there, the issue is upstream in the scan or config loader, not in `configToolRows`.

### Audit shows unreachable but clicking runs it

That indicates a failure on the click path. Inspect `Verdict.activationBlocker` for `disabledItem`, `refusedByPolicy` or `noExecutionTarget`. A `shortcutBlocked` row is yellow, not red, precisely because activation should still succeed.

**Section sources**
- [NavigationKey.swift:14-47](file://Kaname/Core/Pure/NavigationKey.swift#L14-L47)
- [PanelKeyIntake.swift:23-59](file://Kaname/Core/Pure/PanelKeyIntake.swift#L23-L59)
- [PanelSelection.swift:25-32](file://Kaname/Core/Pure/PanelSelection.swift#L25-L32)
- [FilterChordCompletion.swift:28-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L28-L82)
- [PaginationPlan.swift:12-37](file://Kaname/Core/Pure/PaginationPlan.swift#L12-L37)
- [PanelFitTests.swift:9-86](file://Tests/KanameCoreTests/PanelFitTests.swift#L9-L86)
- [OverlayPlacement.swift:18-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L18-L200)
- [PanelSections.swift:112-126](file://Kaname/Core/Pure/PanelSections.swift#L112-L126)
- [PanelTriggerAudit.swift:23-115](file://Kaname/Core/Pure/PanelTriggerAudit.swift#L23-L115)

## Conclusion

The `Core/Pure` panel types form a layered pipeline rather than a single module. Small enums describe the problem domain — placement, theme, sort order, empty state, section kind. Pure algorithms consume inputs and return immutable results: ordering, filtering tokens, column counts, pagination indices, layout placements and triggered-row audits. `PanelState` then binds those results to SwiftUI without mutating the business decisions that produced them.

The design goals visible in the code are predictability, testability and stability. Pure arithmetic lives where thresholds can be asserted without a window. Geometry and selection are tested with explicit frames and point-sized panels. Rebuild-triggering mutations are isolated to `PanelState`'s lifecycle methods. And the expensive part — fitting page flow — is bounded by eight iterations over known capacities rather than by arbitrary search.

When extending the panel, prefer adding a new pure type or method over changing an existing calculation. Ordering and highlighting already have dedicated owners, and the section-plus-builder path isolates structural changes from row-measurement logic.

## Appendices

### Typical row-construction recipe

1. Collect `BindingItem`s and convert them through `PanelSections.hits(for:)`.
2. Combine sections with `PanelSections.combine(app:system:tool:)` and filter folded tools through `PanelSections.visible`.
3. Order entries with `PanelSortOrder.sorted(_:by:emphasizing:)` or `PanelOrdering` helpers.
4. Split rows into pages and cards, then compute layout with `PanelPageFlow.solve`.
5. Convert items into `PanelRowBuilder.Spec` entries, assigning `groupTitle`, `keySegments`, `note`, section flags and `executionVerdict`.
6. Call `PanelRowBuilder.build` to obtain `groups` and `flatRowIDs`.
7. Measure header and card budgets with `HeaderLayout` and `PanelSections.cardAndHeadingBudget`, then reserve rows via `PanelBudget.budget`.
8. Place panels through `OverlayPlacement.searchFrame` or `coverSize`, choosing the size from `PanelPlacement`.
9. Assemble `PanelState` and let SwiftUI observe the replacement.

### Test anchors worth reusing

| Scenario | Existing test anchor |
|---|---|
| Budget caps at one page and rejects empty lists | `PanelBudgetTests` |
| Exactly N requested rows give N rows | `PanelFitTests.testExactHeightDoesNotLoseARowToRounding` |
| Footer chrome stays out of row space | `PanelFitTests.testChromeIsHeaderRuleFooterAndListPadding` |
| Next and previous wrap correctly | `PanelFitTests.testPageCountUsesTheFittedPageSize` |
| Modifier toggles preserve and restore token order | `PanelFilterTests` |
| Held modifiers lift rows without dropping others | `PanelOrderingTests.testHeldModifierLiftsItsRowsWithoutDroppingTheRest` |
| Function keys sort alongside their printed words | `PanelOrderingTests.testFunctionKeysSortBesideTheirLetter` |
| Embrace and arrow key mapping is exact | `NavigationKeyTests` |
| App section precedes system section | `PanelSectionsTests.testAppSectionComesEntirelyBeforeSystemSection` |
| Tool cards are counted individually | `PanelSectionsTests.testCardBudgetCountsEachToolCard` |
| Duplicated chords keep both rows | `PanelSectionsTests.testSameChordInTwoSourcesKeepsBothRows` |