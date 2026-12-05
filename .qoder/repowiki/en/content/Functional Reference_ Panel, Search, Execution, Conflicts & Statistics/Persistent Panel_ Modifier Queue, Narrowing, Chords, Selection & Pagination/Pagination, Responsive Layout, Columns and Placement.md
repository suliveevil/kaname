# Pagination, Responsive Layout, Columns and Placement

<cite>
**Referenced Files in This Document**
- [PaginationPlan.swift](file://Kaname/Core/Pure/PaginationPlan.swift)
- [PanelPageFlow.swift](file://Kaname/Core/Pure/PanelPageFlow.swift)
- [PanelBudget.swift](file://Kaname/Core/Pure/PanelBudget.swift)
- [PanelColumnFill.swift](file://Kaname/Core/Pure/PanelColumnFill.swift)
- [PanelOrdering.swift](file://Kaname/Core/Pure/PanelOrdering.swift)
- [PanelSortOrder.swift](file://Kaname/Core/Pure/PanelSortOrder.swift)
- [RowLayout.swift](file://Kaname/Core/Pure/RowLayout.swift)
- [HeaderLayout.swift](file://Kaname/Core/Pure/HeaderLayout.swift)
- [PanelPlacement.swift](file://Kaname/Core/Pure/PanelPlacement.swift)
- [OverlayPlacement.swift](file://Kaname/Core/Pure/OverlayPlacement.swift)
- [SearchPlacement.swift](file://Kaname/Core/Pure/SearchPlacement.swift)
- [PanelAnchorCache.swift](file://Kaname/Core/Pure/PanelAnchorCache.swift)
- [PrefixResolver.swift](file://Kaname/Core/Pure/PrefixResolver.swift)
- [PanelTheme.swift](file://Kaname/Core/Pure/PanelTheme.swift)
- [SearchPaletteWidth.swift](file://Kaname/Core/Pure/SearchPaletteWidth.swift)
- [SearchResultLimits.swift](file://Kaname/Core/Pure/SearchResultLimits.swift)
- [PanelFilterPlan.swift](file://Kaname/Core/Pure/PanelFilterPlan.swift)
- [PagingKeyPlan.swift](file://Kaname/Core/Pure/PagingKeyPlan.swift)
- [OverlayMetrics.swift](file://Kaname/Core/Pure/OverlayMetrics.swift)
- [PanelState.swift](file://Kaname/Core/Pure/PanelState.swift)
- [SurfacePanelController.swift](file://Kaname/UI/Surface/SurfacePanelController.swift)
- [OverlayView.swift](file://Kaname/UI/Overlay/OverlayView.swift)
- [SettingsStore.swift](file://Kaname/Core/Storage/SettingsStore.swift)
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
This document explains how the persistent shortcut panel divides rows into pages, lays them into columns, and anchors itself to the front window or screen edge. It covers pagination bounds (`PaginationPlan`), page transitions (`PanelPageFlow` plus paging key input), the visible item cap (`PanelBudget` vs `SearchResultLimits` vs `SearchPaletteWidth`), column layout and card flow (`PanelColumnFill`, `RowLayout`, `HeaderLayout`), placement and anchoring (`PanelPlacement`, `OverlayPlacement`, `PanelAnchorCache`), ordering and sorting (`PanelOrdering`, `PanelSortOrder`), prefix resolution feeding the paginator (`PrefixResolver`), and theme-driven row/column sizing (`PanelTheme`). For every behaviour it states the setting key, type, default value, persistence location under the data directory, and edge cases such as very short panes, multi-monitor anchoring overflow, and empty-page navigation.

## Project Structure
The relevant types live primarily under `Kaname/Core/Pure`, which keeps layout math free of UI frameworks so thresholds can be asserted without a window. The presentation layer sits under `Kaname/UI`, where `SurfacePanelController` builds frames and `OverlayView` paints the grid and bands; persistence is centralised in `Kaname/Core/Storage`.

```mermaid
graph TB
    subgraph "Pure geometry"
        PaginationPlan["PaginationPlan"]
        PagingKeyPlan["PagingKeyPlan"]
        PanelPageFlow["PanelPageFlow"]
        PanelColumnFill["PanelColumnFill"]
        OverlayMetrics["OverlayMetrics"]
        RowLayout["RowLayout"]
        HeaderLayout["HeaderLayout"]
    end

    subgraph "Session & placement"
        PanelState["PanelState"]
        PanelBudget["PanelBudget"]
        PanelAnchorCache["PanelAnchorCache"]
        OverlayPlacement["OverlayPlacement"]
        SearchPlacement["SearchPlacement"]
    end

    subgraph "Data & search"
        PrefixResolver["PrefixResolver"]
        PanelOrdering["PanelOrdering"]
        PanelSortOrder["PanelSortOrder"]
        SearchResultLimits["SearchResultLimits"]
        SearchPaletteWidth["SearchPaletteWidth"]
    end

    subgraph "Persistence"
        SettingsStore["SettingsStore"]
    end

    PagingKeyPlan --> PaginationPlan
    PanelState --> PanelPageFlow
    PanelState --> PanelBudget
    PanelState --> OverlayMetrics
    OverlayPlacement --> HeaderLayout
    SearchPlacement --> SearchPlacement
    OverlayPlacement --> SearchPlacement
    SearchPaletteWidth --> HeaderLayout
    SearchResultLimits --> PanelSortOrder
    PanelSortOrder --> PanelOrdering
    PrefixResolver --> PanelSortOrder
    PanelPageFlow --> OverlayMetrics
    PanelColumnFill --> OverlayMetrics
    OverlayMetrics --> SettingsStore
```

**Diagram sources**
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [PanelColumnFill.swift:1-64](file://Kaname/Core/Pure/PanelColumnFill.swift#L1-L64)
- [RowLayout.swift:1-128](file://Kaname/Core/Pure/RowLayout.swift#L1-L128)
- [HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)
- [PanelPlacement.swift:1-22](file://Kaname/Core/Pure/PanelPlacement.swift#L1-L22)
- [OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)
- [PanelAnchorCache.swift:1-40](file://Kaname/Core/Pure/PanelAnchorCache.swift#L1-L40)
- [PanelOrdering.swift:1-184](file://Kaname/Core/Pure/PanelOrdering.swift#L1-L184)
- [PanelSortOrder.swift:1-49](file://Kaname/Core/Pure/PanelSortOrder.swift#L1-L49)
- [PrefixResolver.swift:1-80](file://Kaname/Core/Pure/PrefixResolver.swift#L1-L80)
- [PanelTheme.swift:1-40](file://Kaname/Core/Pure/PanelTheme.swift#L1-L40)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [SearchResultLimits.swift:1-53](file://Kaname/Core/Pure/SearchResultLimits.swift#L1-L53)
- [OverlayMetrics.swift:1-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L1-L164)
- [PanelState.swift:1-200](file://Kaname/Core/Pure/PanelState.swift#L1-L200)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)

**Section sources**
- [SettingsStore.swift:1-30](file://Kaname/Core/Storage/SettingsStore.swift#L1-L30)
- [OverlayMetrics.swift:1-40](file://Kaname/Core/Pure/OverlayMetrics.swift#L1-L40)

## Core Components
- **PaginationPlan**: clamps page index to `[0, pageCount)` and implements wrapping forward/backward navigation. A single-page list never reports movement, so callers skip the rebuild.
- **PanelPageFlow**: turns a list of cards into a grid of bands and columns; measures the cheapest number of rows per band that fits an available height; computes a fitted height fixed point. Cards now flow left to right — each takes as many columns as its rows need at the height one column can show, and the next card starts in the following column instead of stacking below a full-width block.
- **PanelBudget**: caps how many rows are reserved for the widest list this session can draw; returns zero when there is nothing to render.
- **PanelColumnFill**: greedy column fill — each column takes as many rows as its capacity allows before moving to the next; falls back to even split only when the page does not fit.
- **RowLayout / HeaderLayout**: compute per-row slot widths and title-bar controls visibility across 300–600+ pt widths.
- **PanelPlacement / OverlayPlacement**: anchor the panel to the front window or visible screen, clamp into the display, and resolve search palette size/frame.
- **PanelOrdering / PanelSortOrder**: shortcut-first order with modifier significance weighting; also provides menu-group permutation indices and stable total ordering via `BindingItem.id`.
- **PrefixResolver**: maps typed prefix tokens to next chord levels and produces `PrefixHit` rows used by the paginator.
- **PanelTheme**: user-facing appearance selector backed by existing light/dark palettes; unknown legacy values follow system (default).

**Section sources**
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [PanelBudget.swift:1-18](file://Kaname/Core/Pure/PanelBudget.swift#L1-L18)
- [PanelColumnFill.swift:1-64](file://Kaname/Core/Pure/PanelColumnFill.swift#L1-L64)
- [RowLayout.swift:1-128](file://Kaname/Core/Pure/RowLayout.swift#L1-L128)
- [HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)
- [PanelOrdering.swift:1-184](file://Kaname/Core/Pure/PanelOrdering.swift#L1-L184)
- [PanelSortOrder.swift:1-49](file://Kaname/Core/Pure/PanelSortOrder.swift#L1-L49)
- [PrefixResolver.swift:1-80](file://Kaname/Core/Pure/PrefixResolver.swift#L1-L80)
- [PanelTheme.swift:1-40](file://Kaname/Core/Pure/PanelTheme.swift#L1-L40)

## Architecture Overview
The panel is a reference card. Rows are ordered by shortcut, narrowed by the typed prefix, paged according to available width and height, and laid out in a greedy column grid. Two lists coexist on the same frame: the pager (a few columns of rows inside flowing cards) and the wider search palette. Both share limits (`SearchResultLimits`) and field-width contracts (`HeaderLayout.searchCharacters`).

```mermaid
flowchart TD
    Start(["User triggers panel"]) --> Resolve["PrefixResolver.hits()"]
    Resolve --> Order["PanelSortOrder + PanelOrdering"]
    Order --> Limits["SearchResultLimits.cappedPerGroup()"]
    Limits --> Budget["PanelBudget.budget(totalRows,pageSize,headings)"]
    Budget --> Flow["PanelPageFlow.layout + solve()"]
    Flow --> Width["SearchPaletteWidth.width(forRowWidths:)"]
    Width --> Metrics["OverlayMetrics.size(...)"]
    Metrics --> Place["OverlayPlacement.searchSize()/searchFrame()"]
    Place --> Render(["Draw bands → cards → columns"])
    Render --> PageNav{"Paging key?"}
    PageNav -->|Yes| Next["PaginationPlan.nextPage()/previousPage()"]
    PageNav -->|No| End(["Idle"])
    Next --> Flow
```

**Diagram sources**
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [OverlayMetrics.swift:1-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L1-L164)
- [OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)

## Detailed Component Analysis

### 1. Pagination Bounds and Transitions
`PaginationPlan` is a pure arithmetic helper used whenever the page index changes. It guarantees the index stays inside bounds even if the result count shrank between two renders. Forward and backward both wrap, except when there is exactly one page — in that case `moved(from:to:pageCount:)` is `false` so the caller skips the whole rebuild, avoiding a flash.

`PagingKeyPlan` decides whether a physical keystroke belongs to a configured paging pair. It prefers the decoded character (CJK full-width punctuation folded to ASCII) and falls back to ANSI key code only when no character was produced. Shift is tolerated; Control/Option/Command always reject the key because they change what the character is. Each enabled pair contributes both a previous and a next step independently.

`PanelPageFlow` is the visual counterpart: it groups rows into cards, places them left-to-right within bands of at most `rowsPerBand` rows per column, and grows a band when a card needs more columns than remain. `solve(cards:columns:availableHeight:)` tries every capacity from 2 up to the total row count and keeps the tallest candidate that still fits; if none fit it returns the shortest overall candidate so the list scrolls rather than breaking layout. `fittedHeight(cards:columns:)` finds a fixed point over the stacked shape so the window sizes to the layout actually drawn.

```mermaid
sequenceDiagram
    participant User as "User"
    participant Router as "PagingKeyPlan"
    participant Flow as "PaginationPlan"
    participant State as "PanelState"
    participant Measure as "PanelPageFlow"

    User->>Router: press next key
    Router->>Router: characters(for:) lookup
    Router-->>State: step = +1
    State->>Flow: nextPage(from:pageIndex, pageCount:)
    Flow-->>State: clamped new index
    Flow->>Flow: moved(index,newIndex,pageCount)
    alt moved == true
        State->>Measure: re-layout for new index
        Measure-->>State: placements + contentHeight
        State->>OverlayMetrics: recomputed frame
    else already on last page
        Note over State: No rebuild, no flash
    end
```

**Diagram sources**
- [PagingKeyPlan.swift:1-137](file://Kaname/Core/Pure/PagingKeyPlan.swift#L1-L137)
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)

#### Setting keys, types, defaults, persistence, and edge cases
| Behaviour | Setting key | Type | Default | Persistence | Edge cases |
|---|---|---|---|---|---|
| Paging pairs | `pagingPairs` | Set of `PagingPair` | `{commaPeriod, brackets, minusEqual, semicolonQuote}` (all enabled) | `Application Support/Kaname/settings.json` | CJK layouts type full-width punctuation; `canonical()` folds it. Modifier combos other than Shift are rejected. |
| Column count | `columnCount` | Int | 3 | Same file | Clamped to `[1,4]`; very narrow panes drop below the minimum. |
| Max items per page | `maxItemsPerPage` | Int | 60 | Same file | Geometry wins; a page never shrinks to zero rows. |
| Description length | `maxDescriptionLength` | Int | 40 | Same file | Truncated titles fall back to rendered chord names for hotkeys. |

**Section sources**
- [PagingKeyPlan.swift:1-137](file://Kaname/Core/Pure/PagingKeyPlan.swift#L1-L137)
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [OverlayMetrics.swift:95-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L95-L164)

### 2. Visible Cap: `PanelBudget` × `SearchResultLimits` × `SearchPaletteWidth`
`PanelBudget` answers "how many rows does the widest list this session might draw need?" It takes `totalRows` (from the widest filtered view), the user's `pageSize`, and the heading/card count, and returns at most `min(totalRows, pageSize)` rows and at least zero headings. When `totalRows` is zero it allocates nothing, so an empty list does not open a page of blank glass.

`SearchResultLimits` applies two shared caps common to both surfaces:
- `cappedPerGroup(_:maxItemsPerPage:)` keeps the first N rows of each `displayGroup`, preserving rank order while preventing one huge group from starving others. An empty group counts like any other and cannot escape the limit.
- `title(for:item:namedBy:maxDescriptionLength:)` cuts displayed titles but passes through nameless system-hotkey chords untouched.

`SearchPaletteWidth` turns per-row measured widths into the palette width. It uses the 90th percentile of row widths so one outlier menu item does not pin the window wide for everyone else, then clamps between `HeaderLayout.searchMinimumWidth` (twenty-character query field) and `HeaderLayout.searchMaximumWidth` (sixty). `settled(current:)` drops changes smaller than 12 pts so typing does not jitter the window.

```mermaid
flowchart TD
    Rows["Ranked results + per-group counts"] --> Cap["SearchResultLimits.cappedPerGroup()"]
    Cap --> RowWidths["Measure row widths"]
    RowWidths --> Percentile["90th percentile"]
    Percentile --> Clamp["Clamp to searchField min/max"]
    Clamp --> Settled["SearchPaletteWidth.settled(candidate,current)"]
    Settled --> PaletteWidth["Palette width applied"]

    Rows --> Budget["PanelBudget.budget(totalRows,pageSize,headings)"]
    Budget --> Frame["PanelState budgets hold frame steady"]
```

**Diagram sources**
- [PanelBudget.swift:1-18](file://Kaname/Core/Pure/PanelBudget.swift#L1-L18)
- [SearchResultLimits.swift:1-53](file://Kaname/Core/Pure/SearchResultLimits.swift#L1-L53)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)

**Section sources**
- [PanelBudget.swift:1-18](file://Kaname/Core/Pure/PanelBudget.swift#L1-L18)
- [SearchResultLimits.swift:1-53](file://Kaname/Core/Pure/SearchResultLimits.swift#L1-L53)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)

### 3. Column Layout: Card Flow, `PanelColumnFill`, `RowLayout`, `HeaderLayout`
Cards are placed into a grid whose width is `columns` and whose vertical unit is `rowsPerBand`. A card's column count is derived from how many rows it holds and how many rows fit in one column: `needed = ceil(rowCount / rowsPerBand)`, clamped against the page width. If the card would overshoot the current band's remaining space, the layout starts the next band and the card takes all available columns. Within the assigned span, `PanelColumnFill.counts` splits the rows greedily into contiguous columns holding at most `rowsPerBand` rows each. Because the split is greedy, only the last column may be partially filled, and flattening the output reproduces the original row order — no row is dropped or reordered.

A card never begins in fewer columns than its rows require, so rows stay under the band's bottom edge. Any band that has rows left over after placing cards has those free columns split evenly between both sides: the overlay offsets the band by `freeColumns(in:) / 2` columns plus one inter-column spacing increment, and a band using all its columns is unaffected. Window height derives from the same arithmetic as the bands — `contentHeight` sums chrome, gaps, and the tallest card in each band, and `fittedHeight` iterates up to eight times until the requested and needed heights agree within 0.5 pt.

The search palette is *not* built on this flow. Its width comes from `SearchPaletteWidth` and `OverlayMetrics.size(for:settings:width:)`, and it uses a single fixed column. Its placement modes exclude `fixedSize`; the palette is always one column and has no Fixed size placement, so the palette is sized purely from row measurements rather than user preference.

Inside each card, the panel draws its columns with `PanelColumnFill.split(group.rows, into: span, capacity: rowsPerBand)`, giving every column the same width computed from `RowLayout.rowWidth(contentWidth:cardWidth - cardInset*2, columns: span)`. Internal column boundaries are painted by `columnRules(columns:filled:)`: a rule is drawn for each column index up to `filledColumns(...)`, where `filledColumns` counts the contiguous non-empty run at the start of the greedy split. A rule is therefore drawn *only* between columns that both hold rows — an internal boundary after the last populated column is skipped. With two columns holding rows only one divider appears.

```mermaid
flowchart TD
    Cards["Card(rowCount, hasTitle)*"] --> Needed["needed = ceil(rows / rowsPerBand), clamped to columns"]
    Needed --> Fit{"Fits remaining space in band?"}
    Fit -->|No| NewBand["band++ ; cursor = 0"]
    Fit -->|Yes| Split["PanelColumnFill.counts(rows, into:span, capacity)"]
    NewBand --> Split
    Split --> Placements["[Placement(band, columnStart, columnSpan, columnRowCounts)]"]
    Placements --> Free["freeColumns(in:band)"]
    Free --> Offset["Lead = freeColumns / 2"]
    Divider["filledColumns > 1"] --> Rule["One hairline per internal boundary up to filled"]
```

**Diagram sources**
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [PanelColumnFill.swift:1-64](file://Kaname/Core/Pure/PanelColumnFill.swift#L1-L64)
- [OverlayView.swift:655-870](file://Kaname/UI/Overlay/OverlayView.swift#L655-L870)

| Aspect | Setting key | Type | Default | Persistence | Notes |
|---|---|---|---|---|---|
| Panel columns | `columnCount` | Int | 3 | `Application Support/Kaname/settings.json` | Clamped to `[1,4]`; the runtime grid is further capped by `OverlayMetrics.columns(forWidth:)`. |
| Panel max width | `fixedPanelWidth` | Double | System-derived | Same file | Used only by `.fixedSize`; the palette ignores it. |
| Panel max height | `fixedPanelHeight` | Double | System-derived | Same file | Applied together with width under `.fixedSize`. |
| Palette minimum width | — | CGFloat | `HeaderLayout.searchMinimumWidth` (≈20 chars) | Derived | Not persisted — set from header constants. |
| Palette maximum width | — | CGFloat | `HeaderLayout.searchMaximumWidth` (≈60 chars) | Derived | Not persisted. |

**Section sources**
- [PanelColumnFill.swift:1-64](file://Kaname/Core/Pure/PanelColumnFill.swift#L1-L64)
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [OverlayView.swift:655-870](file://Kaname/UI/Overlay/OverlayView.swift#L655-L870)
- [OverlayMetrics.swift:100-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L100-L164)
- [SearchPlacement.swift:1-38](file://Kaname/Core/Pure/SearchPlacement.swift#L1-L38)
- [SurfacePanelController.swift:655-765](file://Kaname/UI/Surface/SurfacePanelController.swift#L655-L765)

### 4. Placement: Anchoring, Geometry Constraints and Anchor Cache
`PanelPlacement` declares high-level placement modes for the hint panel (`coverWindow`, `fixedSize`, `fillScreen`, `besideWindow`). `SearchPlacement` is deliberately narrower — no `fixedSize` — because the palette's width is computed from its rows rather than user preference.

`OverlayPlacement` performs the actual geometry. `coverWindowSize(windowFrame:visible:natural:)` measures from the centre of the visible area to the farther edge of the window on each axis and adds `coverMargin` (24 pt) so the panel edges do not kiss the window. `searchSize` selects between fill-screen, cover-window (at least `searchMinHeight` tall) and beside-window. `searchFrame` centres the palette and clamps it into the visible frame.

Multi-monitor overflow is handled by `containedFrame(_:in:)`: the size is clamped to the visible rectangle first, then margins are added only when the frame is small enough that both sides would still fit. Frames are shifted as wholes — never stretched or clipped — so footer positioning is preserved. `topInset(safeAreaTop:)` chooses between the safe-area inset and the regular margin, and `fillScreenFrame(visible:safeAreaTop:)` trims the top behind the menu bar while leaving the origin unchanged. `clampedTop(_:in:safeAreaTop:)` pushes a frame down only when its bottom edge would land inside the safe area.

`PanelAnchorCache` holds the window frame and focused-element frame together with the owning process id. `beginRead(pid:)` asks "should we start reading frames?" and marks ownership. `apply(pid:windowFrame:focusedElementFrame:)` discards stale results whose pid has changed, so a panel opened in another app never reuses the previous app's frame. `invalidate()` resets ownership explicitly.

```mermaid
sequenceDiagram
    participant Engine as "Engine"
    participant Cache as "PanelAnchorCache"
    participant BG as "Background reader"
    participant Place as "OverlayPlacement"

    Engine->>Cache: beginRead(pid:appPid)
    alt new pid or no cached frame
        Cache-->>Engine: true (start read)
    else owned by us and frame present
        Cache-->>Engine: false (reuse cache)
    end

    BG->>BG: measure window and element frames
    BG->>Cache: apply(pid:appPid, frames)
    alt pid matches
        Cache-->>BG: accepted
    else pid drifted
        Cache-->>BG: rejected (stale)
    end

    Engine->>Place: searchSize/windowFrame(size,placement)
    Place-->>Engine: clamped frame inside visible
```

**Diagram sources**
- [PanelAnchorCache.swift:1-40](file://Kaname/Core/Pure/PanelAnchorCache.swift#L1-L40)
- [OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)

**Section sources**
- [PanelPlacement.swift:1-22](file://Kaname/Core/Pure/PanelPlacement.swift#L1-L22)
- [OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)
- [SearchPlacement.swift:1-38](file://Kaname/Core/Pure/SearchPlacement.swift#L1-L38)
- [PanelAnchorCache.swift:1-40](file://Kaname/Core/Pure/PanelAnchorCache.swift#L1-L40)

### 5. Ordering and Sorting: Row Order Within Pages
`PanelOrdering.compare` sorts chords lexicographically by strokes. Modifiers are compared by significance (⌘, ⌥, ⌃, ⇧) rather than printing order, so `⌘C` leads everything built around `⌘`. A stroke containing only modifiers prints before the longer form — "⌘" before "⌘C". Empty chords (commands with no keyboard shortcut) sort after every chord.

`areInIncreasingOrder(lhs:rhs:emphasizing:)` moves chords that use the held `modifiers` set to the front while still listing everything else, giving "which shortcuts want ⌘" precedence without hiding the rest. A stable tie-break uses `BindingItem.id`, so two bindings with the same chord and title (same command in two menus) still compare deterministically — required by `sorted(by:)`.

`sortedByMenuGroup(_:emphasizing:)` keeps every top-level menu contiguous in menu-bar order and preserves shortcut order inside it. `sortedIndicesByMenuGroup` exposes the permutation for views sorting raw hits.

`PanelSortOrder` is the persisted choice between `byModifier` (the shortcut-first reference-card order, default) and `byMenuGroup` (menu-bar grouping). Its generic `sorted(_:by:emphasizing:)` works on any array mapped back through a `BindingItem` accessor without copying, so duplicate IDs stay correct.

For diffing, every `PanelRow` carries an `id` derived from `BindingItem.id` (not composed with a next-key token). This means two panels for the same binding — different chord levels — still identity-match correctly.

```mermaid
flowchart TD
    Items["BindingItem[]"] --> CheckMods["uses(chord,allOf:modifiers)?"]
    CheckMods --> Grouped{"Same priority?"}
    Grouped -->|No| EmitOrder["Higher priority first"]
    Grouped -->|Yes| CompareChords["PanelOrdering.compare(chord)"]
    CompareChords --> ChordOrder{"Different?"}
    ChordOrder -->|No| CompareTitle["title.localizedCaseInsensitiveCompare"]
    ChordOrder -->|Yes| Emission["Emit by chord order"]
    CompareTitle --> TitleOrder{"Different?"}
    TitleOrder -->|No| UseId["BindingItem.id"]
    TitleOrder -->|Yes| Emission
    UseId --> Emission
```

**Diagram sources**
- [PanelOrdering.swift:1-184](file://Kaname/Core/Pure/PanelOrdering.swift#L1-L184)
- [PanelSortOrder.swift:1-49](file://Kaname/Core/Pure/PanelSortOrder.swift#L1-L49)

**Section sources**
- [PanelOrdering.swift:1-184](file://Kaname/Core/Pure/PanelOrdering.swift#L1-L184)
- [PanelSortOrder.swift:1-49](file://Kaname/Core/Pure/PanelSortOrder.swift#L1-L49)
- [PanelState.swift:1-40](file://Kaname/Core/Pure/PanelState.swift#L1-L40)

### 6. Prefix Resolving: Typed Tokens to Chord Levels
`PrefixResolver.probe(after:modifiers:key:alternates:)` builds the probe prefix. While the user holds only modifiers, the key press *replaces* the single-modifier step rather than appending — this is what makes "press ⌘ then C" behave like the ordinary combo `⌘C` instead of a two-stroke sequence.

`hits(for:in:includeDisabled:)` walks every item, computes its relation to the prefix, and emits a `PrefixHit` per reachable binding. Disabled items are skipped unless `includeDisabled` is `true`. `exactMatch(in:for:)` returns the completed binding immediately, preferring an enabled row but falling back to a disabled one so dismissal still happens. `descendantCount(in:for:)` counts continuing bindings to decide whether to drill deeper.

`PrefixHit.id` is the raw binding identifier — no longer suffixed with the next key. A comment explains why: composing an id leaked into `PanelRow.id`, causing run/copy/pin completion flashes to compare two namespaces and do nothing silently. With one row per binding per level, the id is already unique.

```mermaid
flowchart TD
    KeyDown["KeyEvent: key + modifiers"] --> Probe["PrefixResolver.probe()"]
    Probe --> Hits["PrefixResolver.hits()"]
    Hits --> Exact{"exactMatch?"}
    Exact -->|Yes| Run["Execute completion"]
    Exact -->|No| Descendants["descendantCount()"]
    Descendants --> Enough{"Enough children?"}
    Enough -->|Yes| Drill["Rebuild lower level"]
    Enough -->|No| Fallback["Show ambiguous list"]
    Drill --> Paginator["Fed into PanelPageFlow"]
    Fallback --> Paginator
```

**Diagram sources**
- [PrefixResolver.swift:1-80](file://Kaname/Core/Pure/PrefixResolver.swift#L1-L80)
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)

**Section sources**
- [PrefixResolver.swift:1-80](file://Kaname/Core/Pure/PrefixResolver.swift#L1-L80)

### 7. Theme Integration: Row Height, Column Sizing and Header Rendering
`PanelTheme` offers `system`, `light`, and `dark`. Its `init(from:)` maps legacy string values ("paper" → light, "graphite"/"midnight" → dark, "light", "dark") so existing users keep the look they had; anything unrecognized follows the system. `themeSystem` is the effective default.

Row height and column width are not theme-dependent; they come from `OverlayMetrics.rowHeight` (30 pt) and `OverlayMetrics.columnWidth` (248 pt). What the theme affects is header rendering and palette brightness, while `RowLayout` and `HeaderLayout` control truncation behaviour identically regardless of theme. Because `OverlayMetrics` is free of AppKit/SwiftUI, the theme swap is purely a styling decision layered on top of these immutable measurements.

**Section sources**
- [PanelTheme.swift:1-40](file://Kaname/Core/Pure/PanelTheme.swift#L1-L40)
- [OverlayMetrics.swift:1-60](file://Kaname/Core/Pure/OverlayMetrics.swift#L1-L60)
- [RowLayout.swift:1-128](file://Kaname/Core/Pure/RowLayout.swift#L1-L128)
- [HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)

## Dependency Analysis
Layout types depend only on CoreGraphics/Foundation; `OverlayMetrics` is the shared seam between `PanelPageFlow`, `PanelColumnFill`, `RowLayout`, `HeaderLayout`, `OverlayPlacement` and `SearchPaletteWidth`. `PanelSortOrder` composes `PanelOrdering`. `PanelPageFlow` consumes `PanelColumnFill`. `SearchResultLimits` and `SearchPaletteWidth` both consume `HeaderLayout` measurements. All persisted settings are written atomically by `SettingsStore`, debounced by 0.35 s.

```mermaid
graph LR
    PanelSortOrder --> PanelOrdering
    PanelPageFlow --> PanelColumnFill
    PanelPageFlow --> OverlayMetrics
    OverlayPlacement --> HeaderLayout
    SearchPaletteWidth --> HeaderLayout
    SearchResultLimits --> PanelSortOrder
    RowLayout --> OverlayMetrics
    OverlayMetrics --> SettingsStore
    PrefixResolver --> PanelSortOrder
```

**Diagram sources**
- [PanelSortOrder.swift:1-49](file://Kaname/Core/Pure/PanelSortOrder.swift#L1-L49)
- [PanelOrdering.swift:1-184](file://Kaname/Core/Pure/PanelOrdering.swift#L1-L184)
- [PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [SearchResultLimits.swift:1-53](file://Kaname/Core/Pure/SearchResultLimits.swift#L1-L53)
- [RowLayout.swift:1-128](file://Kaname/Core/Pure/RowLayout.swift#L1-L128)
- [OverlayMetrics.swift:1-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L1-L164)

## Performance Considerations
- **Pagination is O(pageCount)**: `nextPage`/`previousPage` are constant-time math; `moved` compares two clamped indices, so repeated presses cost nothing.
- **Solve is O(totalRows)**: `PanelPageFlow.solve` iterates capacities 2..totalRows and calls `layout` once per candidate; `layout` is O(cards). Total work scales linearly with the card count.
- **Fitted height converges quickly**: `fittedHeight` caps iterations at 8 with a 0.5 pt tolerance; in practice it settles in one or two passes.
- **Column fill is greedy O(columns)**: `counts` writes exactly one entry per column; `split` allocates once with `reserveCapacity`.
- **Palette resize is de-bounced**: `SearchPaletteWidth.settled` ignores sub-12-pt changes, preventing jitter on every keystroke.
- **Search results are capped early**: `cappedPerGroup` reserves capacity and stops counting after the limit, so large groups never build unbounded arrays.
- **Persist writes are coalesced**: `SettingsStore.schedulePersist` uses a 0.35 s debounce; `flush()` cancels pending work on termination.

[No sources needed since this section aggregates performance observations already cited above]

## Troubleshooting Guide

### Very Short Panes and Empty Results
- A zero-row budget allocates zero rows and zero headings, so the window collapses to chrome-only rather than opening empty glass.
- A single-page list never reports a page move, so "previous on page 1" is a no-op — this is intentional, not a missing handler.
- `OverlayMetrics.rowsPerColumn` floors to at least one row, so a panel never advertises zero menu items.
- A last page holding a handful of rows is centred vertically instead of sticking to the left edge; the offset is a whole number of columns when the free columns are even and half a column when odd, so a two-of-three-band is centred too.

**Section sources**
- [PanelBudget.swift:1-18](file://Kaname/Core/Pure/PanelBudget.swift#L1-L18)
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)
- [OverlayMetrics.swift:60-94](file://Kaname/Core/Pure/OverlayMetrics.swift#L60-L94)
- [OverlayView.swift:690-707](file://Kaname/UI/Overlay/OverlayView.swift#L690-L707)

### Multi-Monitor Anchoring Overflow
- `containedFrame(_:in:)` clamps width and height to the visible frame *before* computing margins, so a frame exactly as large as the screen retains room for the 8-pt margin on both sides.
- Margins are only added when the frame leaves at least `screenMargin * 2` on each side; otherwise the origin is pinned against the nearest edge.
- `safeAreaTop` is always respected for menu bars and notches: `topInset` prefers the larger of the safe area and the normal margin.
- `clampedTop` shifts the frame down only when the bottom edge crosses the safe-area line, preserving the footer position.

**Section sources**
- [OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)

### Stale Anchor Across App Switches
If a panel opens in app A, then you switch to app B, `PanelAnchorCache.apply` refuses the frame whose `pid` does not match the current owner. `beginRead` also clears both `windowFrame` and `focusedElementFrame` when ownership changes, forcing a fresh read rather than showing A's layout inside B.

**Section sources**
- [PanelAnchorCache.swift:1-40](file://Kaname/Core/Pure/PanelAnchorCache.swift#L1-L40)

### Paging Keys Do Nothing on Non-QWERTY Layouts
Full-width punctuation produced by CJK layouts is folded by `PagingKeyPlan.canonical` before matching. The key code fallback is only consulted when no character decoded, so a Pinyin keystroke never accidentally pages. Only bare letters enter the filter queue; letters carrying physical modifiers are consumed as chord strokes.

**Section sources**
- [PagingKeyPlan.swift:1-137](file://Kaname/Core/Pure/PagingKeyPlan.swift#L1-L137)
- [PanelFilterPlan.swift:1-75](file://Kaname/Core/Pure/PanelFilterPlan.swift#L1-L75)

### Palette Jitters or Is Too Narrow
- The 90th-percentile rule prevents one outlier row from pinning the window.
- `settled(candidate,current)` drops changes smaller than 12 pts.
- `HeaderLayout` enforces a 110 pt field floor, so even a cramped screen still shows a phrase.

**Section sources**
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)

### Long Titles Push the Chord Off Screen
`RowLayout.metrics` reserves the chord slot on *both* alignment strategies and subtracts it from the title calculation, so a long command truncates the title rather than displacing the shortcut column. The menu path is right-aligned next to the chord.

**Section sources**
- [RowLayout.swift:1-128](file://Kaname/Core/Pure/RowLayout.swift#L1-L128)

### Cards Stack Below Instead of Sitting Side by Side
Two cards sit side by side only when each needs as many columns as fit alongside the first card within the band. If either card's `needed` exceeds the remaining space, the second card advances to the next band. Similarly, a card that needs more columns than the page has consumes all of them and grows its band. Check `OverlayMetrics.columns(forWidth:)` to see how the declared `columnCount` shrinks when the window narrows.

**Section sources**
- [PanelPageFlow.swift:82-115](file://Kaname/Core/Pure/PanelPageFlow.swift#L82-L115)
- [OverlayMetrics.swift:109-115](file://Kaname/Core/Pure/OverlayMetrics.swift#L109-L115)

### Column Dividers Appear Missing
Internal rules are drawn only up to `filledColumns(...)`, and `filledColumns` counts the contiguous non-empty run at the start of the greedy split. If a card's rows occupy just one column, `filled > 1` is false and no divider is drawn at all. If two columns are occupied, exactly one divider is drawn between them.

**Section sources**
- [OverlayView.swift:846-870](file://Kaname/UI/Overlay/OverlayView.swift#L846-L870)

## Conclusion
The persistent panel treats width, height, columns and pages as inputs to a single pipeline rather than separate UI concerns. `PaginationPlan` guarantees safe indexing and wraps instead of stalling; `PanelPageFlow` packs cards into the smallest band count that fits, and `PanelColumnFill` keeps the keyboard and eye in the same reading order. Cards now flow horizontally — each takes as many columns as its rows demand and the next card continues in the following column, starting a new band when nothing fits — while free columns at the end of a band are centred symmetrically. `PanelBudget` and `SearchResultLimits` cap the visible surface while `SearchPaletteWidth` derives the palette width from content and clamps it to a readable query field; the palette itself is always one column and has no Fixed size placement. Placement logic is fully geometric and anchored per-process, so cross-app switching and multi-monitor overflow cannot leak state. Ordering is deterministic and stable across identical bindings thanks to `BindingItem.id`. Together these types form a layout contract that can be tested without AppKit, with persistence flowing through a single debounced writer.

[No sources needed since this section summarizes without analysing specific files]