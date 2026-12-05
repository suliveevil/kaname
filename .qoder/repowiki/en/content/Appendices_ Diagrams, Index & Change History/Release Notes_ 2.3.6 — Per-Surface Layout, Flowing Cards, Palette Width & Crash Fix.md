# Release Notes: 2.3.6 — Per-Surface Layout, Flowing Cards, Palette Width & Crash Fix

<cite>
**Referenced Files in This Document**
- [docs/en/releases/v2.3.6.md](file://docs/en/releases/v2.3.6.md)
- [docs/zh-CN/releases/v2.3.6.md](file://docs/zh-CN/releases/v2.3.6.md)
- [docs/en/RELEASES.md](file://docs/en/RELEASES.md)
- [Kaname/Core/Pure/SearchPaletteWidth.swift](file://Kaname/Core/Pure/SearchPaletteWidth.swift)
- [Kaname/Core/Pure/HeaderLayout.swift](file://Kaname/Core/Pure/HeaderLayout.swift)
- [Kaname/Core/Pure/OverlayPlacement.swift](file://Kaname/Core/Pure/OverlayPlacement.swift)
- [Kaname/Core/Pure/PanelColumnFill.swift](file://Kaname/Core/Pure/PanelColumnFill.swift)
- [Kaname/Core/Pure/PanelPageFlow.swift](file://Kaname/Core/Pure/PanelPageFlow.swift)
- [Kaname/Core/Pure/RowLayout.swift](file://Kaname/Core/Pure/RowLayout.swift)
- [Kaname/Core/Pure/SearchSortOrder.swift](file://Kaname/Core/Pure/SearchSortOrder.swift)
- [Kaname/Core/Pure/PanelPlacement.swift](file://Kaname/Core/Pure/PanelPlacement.swift)
- [Kaname/UI/Overlay/OverlayView.swift](file://Kaname/UI/Overlay/OverlayView.swift)
- [Kaname/Core/Pure/SettingsSidebarMetrics.swift](file://Kaname/Core/Pure/SettingsSidebarMetrics.swift)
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
Kaname 2.3.6 is a concentrated feature-and-fix bundle released on top of 2.3.5. The headline change is that the two user-facing surfaces — the shortcut hint panel and the search palette — now each keep their own layout configuration, so an end user can treat one as a compact reference card and the other as a dense lookup table without cross-contamination. The same cycle also introduces a flow-based card grid for the panel, a results-driven palette width, a non-collapsible settings sidebar measured from the active language, and ownership-driven grouping on the Appearance page; plus a crash fix and a run of smaller correctness improvements.

The release note set lives in `docs/en/releases/v2.3.6.md` and `docs/zh-CN/releases/v2.3.6.md`, with summary entries in `docs/en/RELEASES.md`. All claims below are tied to either those documents or the owning pure Swift types in `Kaname/Core/Pure`.

## Project Structure
The surface-specific layout behaviour in this release is expressed almost entirely through value types under `Kaname/Core/Pure`: `SearchPaletteWidth` decides palette width, `HeaderLayout` derives query-field sizing, `PanelPageFlow` and `PanelColumnFill` drive the new card grid, `RowLayout` sizes individual rows, and `SearchSortOrder` / `PanelPlacement` carry the per-surface choices. `OverlayView` is the only view-layer consumer of the result, reading computed values once and passing them down so the draw phase cannot observe stale state.

```mermaid
graph TB
    subgraph "Per-surface models"
        SW["SearchPaletteWidth"]
        HL["HeaderLayout"]
        OP["OverlayPlacement"]
        SSO["SearchSortOrder"]
        PP["PanelPlacement"]
        PCF["PanelColumnFill"]
        PPF["PanelPageFlow"]
        RL["RowLayout"]
        BBM["SettingsSidebarMetrics"]
    end
    subgraph "UI"
        OV["OverlayView"]
    end
    SW --> HL
    SW --> OP
    PPF --> PCF
    PPF --> RL
    OV --> PPF
    OV --> PCF
    OV --> RL
    OV --> SW
    OV --> HL
    OP --> HL
```

**Diagram sources**
- [Kaname/Core/Pure/SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [Kaname/Core/Pure/HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)
- [Kaname/Core/Pure/OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)
- [Kaname/Core/Pure/PanelColumnFill.swift:1-64](file://Kaname/Core/Pure/PanelColumnFill.swift#L1-L64)
- [Kaname/Core/Pure/PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [Kaname/Core/Pure/RowLayout.swift:1-128](file://Kaname/Core/Pure/RowLayout.swift#L1-L128)
- [Kaname/Core/Pure/SearchSortOrder.swift:1-46](file://Kaname/Core/Pure/SearchSortOrder.swift#L1-L46)
- [Kaname/Core/Pure/PanelPlacement.swift:1-22](file://Kaname/Core/Pure/PanelPlacement.swift#L1-L22)
- [Kaname/Core/Pure/SettingsSidebarMetrics.swift:1-35](file://Kaname/Core/Pure/SettingsSidebarMetrics.swift#L1-L35)
- [Kaname/UI/Overlay/OverlayView.swift:620-739](file://Kaname/UI/Overlay/OverlayView.swift#L620-L739)

**Section sources**
- [docs/en/releases/v2.3.6.md:1-93](file://docs/en/releases/v2.3.6.md#L1-L93)
- [docs/zh-CN/releases/v2.3.6.md:1-34](file://docs/zh-CN/releases/v2.3.6.md#L1-L34)

## Core Components
This release changes how the two surfaces are sized and laid out, not merely how they look. The following components are the ones that own the observable behaviours described in the release notes.

| Component | Responsibility | Behaviour introduced in 2.3.6 |
|---|---|---|
| `SearchPaletteWidth` | Derive palette width from result row widths | Ninetieth percentile clamped between the field's twenty-character and sixty-character widths; settle tolerance prevents window jitter while typing. |
| `HeaderLayout` | Size the palette query field | Sixty characters at maximum, twenty at minimum, derived purely from character advance and chrome. |
| `OverlayPlacement` | Resolve palette size and frame | Width comes from `SearchPaletteWidth`; only height follows the front window; no **Fixed size** placement exists for the palette. |
| `PanelPageFlow` | Place cards into bands across columns | Each card occupies only the columns its rows need; unfilled space in a band is split evenly. |
| `PanelColumnFill` | Distribute rows within a card | Greedy fill down the first column before touching the next, falling back to even split when capacity overflows. |
| `RowLayout` | Size a single row | Fixed trailing gutter slot so the chord column never shifts; reserved conflict marker keeps alignment stable. |
| `SearchSortOrder` | Select palette ranking | Adds **By relevance** as the default ranking separate from the panel's `byModifier` / `byMenuGroup`. |
| `PanelPlacement` | Select hint panel placement | Retains `fixedSize`, which belongs to the hint panel alone. |
| `SettingsSidebarMetrics` | Measure non-hideable sidebar | Width built from the longest label in the current language rather than a number tuned for English. |

**Section sources**
- [Kaname/Core/Pure/SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [Kaname/Core/Pure/HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)
- [Kaname/Core/Pure/OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)
- [Kaname/Core/Pure/PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [Kaname/Core/Pure/PanelColumnFill.swift:1-64](file://Kaname/Core/Pure/PanelColumnFill.swift#L1-L64)
- [Kaname/Core/Pure/RowLayout.swift:1-128](file://Kaname/Core/Pure/RowLayout.swift#L1-L128)
- [Kaname/Core/Pure/SearchSortOrder.swift:1-46](file://Kaname/Core/Pure/SearchSortOrder.swift#L1-L46)
- [Kaname/Core/Pure/PanelPlacement.swift:1-22](file://Kaname/Core/Pure/PanelPlacement.swift#L1-L22)
- [Kaname/Core/Pure/SettingsSidebarMetrics.swift:1-35](file://Kaname/Core/Pure/SettingsSidebarMetrics.swift#L1-L35)

## Architecture Overview
The layout chain flows from surface choice into purely arithmetic helpers, then into a single measurement pass, then into rendering. Nothing about the resulting dimensions is computed inside the view graph where closures capture live storage — `OverlayView` explicitly captures `state.panel.groups` once, solves the page layout against that snapshot, and hands both the layout and the group array down to `bandView`.

```mermaid
sequenceDiagram
    participant User as "User keystroke"
    participant View as "OverlayView"
    participant Flow as "PanelPageFlow"
    participant Fill as "PanelColumnFill"
    participant Row as "RowLayout"
    participant Band as "bandView"

    User->>View: Type / resize / rebuild
    View->>View: Capture groups + compute cards
    View->>Flow: solve(cards, columns, availableHeight)
    Flow->>Fill: counts(rows, into, capacity)
    Fill-->>Flow: per-column row counts
    Flow->>Row: metrics(rowWidth, keyPosition, keyStyle)
    Row-->>Flow: fixed gutter and title widths
    Flow-->>View: placements, rowsPerBand, bandCount
    View->>Band: render each band with the captured layout
    Band-->>User: Stable card positions, no index jump
```

**Diagram sources**
- [Kaname/UI/Overlay/OverlayView.swift:620-739](file://Kaname/UI/Overlay/OverlayView.swift#L620-L739)
- [Kaname/Core/Pure/PanelPageFlow.swift:60-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L60-L189)
- [Kaname/Core/Pure/PanelColumnFill.swift:1-64](file://Kaname/Core/Pure/PanelColumnFill.swift#L1-L64)
- [Kaname/Core/Pure/RowLayout.swift:1-128](file://Kaname/Core/Pure/RowLayout.swift#L1-L128)

## Detailed Component Analysis

### Per-Surface Layout Settings
Appearance previously shared every switch across the two surfaces. In 2.3.6, key style, key position, panel order and placement belong to the surface in question; theme, rows per group, description length and the visibility of unavailable menu items remain shared because the two surfaces ultimately render the same list structure. Columns is owned by the hint panel alone.

- `PanelPlacement` declares `coverWindow`, `fixedSize`, `fillScreen` and `besideWindow` for the hint panel. The palette has no `fixedSize` entry, because its width is derived from content (`OverlayPlacement.searchSize`).
- `SearchSortOrder` adds `byRelevance` as a third option alongside `byModifier` and `byMenuGroup`, reusing `PanelSortOrder` for anything that delegates to it and using `.byRelevance` as the decode fallback so unknown entries do not break a settings file.
- Shared switches survive the split because they read from a single source rather than being duplicated per surface.

```mermaid
classDiagram
    class SearchSortOrder {
        <<nonisolated enum>>
        +byRelevance
        +byModifier
        +byMenuGroup
        +titleKey
        +panelOrder()
        +init(from decoder)
    }
    class PanelPlacement {
        <<nonisolated enum>>
        +coverWindow
        +fixedSize
        +fillScreen
        +besideWindow
        +titleKey
    }
    class OverlayPlacement {
        <<nonisolated enum>>
        +searchMinimumWidth
        +searchMaximumWidth
        +searchSize(...)
        +searchFrame(...)
        +besideWindowFrame(...)
    }
    OverlayPlacement --> SearchSortOrder : "no fixed-size placement for palette"
    PanelPlacement ..> PanelPlacement : "per-hint-panel only"
```

**Diagram sources**
- [Kaname/Core/Pure/SearchSortOrder.swift:1-46](file://Kaname/Core/Pure/SearchSortOrder.swift#L1-L46)
- [Kaname/Core/Pure/PanelPlacement.swift:1-22](file://Kaname/Core/Pure/PanelPlacement.swift#L1-L22)
- [Kaname/Core/Pure/OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)

**Section sources**
- [docs/en/releases/v2.3.6.md:9-19](file://docs/en/releases/v2.3.6.md#L9-L19)
- [docs/en/RELEASES.md:38-44](file://docs/en/RELEASES.md#L38-L44)
- [Kaname/Core/Pure/SearchSortOrder.swift:1-46](file://Kaname/Core/Pure/SearchSortOrder.swift#L1-L46)
- [Kaname/Core/Pure/PanelPlacement.swift:1-22](file://Kaname/Core/Pure/PanelPlacement.swift#L1-L22)

### Results-Driven Palette Width
Before 2.3.6 the palette was a constant 1000 pt — the width at which the query field renders sixty characters. Short titles therefore sat in a very wide window with the shortcut column pushed to the far edge.

The new decision splits into two parts:

1. `SearchPaletteWidth.width(forRowWidths:)` sorts the measured row widths and picks the element at the ninetieth percentile. One unusually long menu item does not pin the whole palette at its maximum; the long row stays readable because `MarqueeText` scrolls it when the pointer rests on it. An empty list returns the maximum width, matching the expectation that a still-typing query will eventually be wider.
2. The value is clamped by `HeaderLayout.searchMinimumWidth` (twenty characters) and `HeaderLayout.searchMaximumWidth` (sixty characters). Inside that envelope the query field takes whatever title-bar space remains, via `HeaderLayout.searchFieldWidth(forPaletteWidth:)`, clamped to a twelve-point field floor.
3. `settled(current:_:)` drops candidate changes smaller than twelve points, so a wobble of a point or two while typing does not move the window.

```mermaid
flowchart TD
    Start(["row widths known"]) --> Empty{"Any rows?"}
    Empty -->|No| MaxWidth["Return maximum width"]
    Empty -->|Yes| Sort["Sort widths ascending"]
    Sort --> Percentile["Pick element at index = percentile × (count − 1)"]
    Percentile --> Clamp["Clamp to min twenty characters … max sixty characters"]
    Clamp --> Settled["settled(candidate, current)"]
    Settled --> Dropped{"Difference < 12 pts?"}
    Dropped -->|Yes| Keep["Keep current width"]
    Dropped -->|No| Apply["Apply new width"]
    Keep --> End(["No window movement"])
    Apply --> End(["Resize window once"])
```

**Diagram sources**
- [Kaname/Core/Pure/SearchPaletteWidth.swift:35-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L35-L80)
- [Kaname/Core/Pure/HeaderLayout.swift:30-94](file://Kaname/Core/Pure/HeaderLayout.swift#L30-L94)

**Section sources**
- [docs/en/releases/v2.3.6.md:19-24](file://docs/en/releases/v2.3.6.md#L19-L24)
- [docs/en/RELEASES.md:45-47](file://docs/en/RELEASES.md#L45-L47)
- [Kaname/Core/Pure/SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [Kaname/Core/Pure/HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)
- [Kaname/Core/Pure/OverlayPlacement.swift:156-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L156-L200)

### Flowing Cards Across the Column Grid
A panel card used to be a full-width block: a card containing fifteen system hotkeys in a three-column panel occupied all three columns, so the next card began underneath a band of empty space. Cards now flow — a card takes only the columns its rows need, the next card continues in the following column, and one that cannot fit where the current band has room starts the next band.

`PanelPageFlow` owns that logic end-to-end:

- `Card` records row count and whether the card has a title strip.
- `layout(cards:columns:rowsPerBand:)` computes how many columns each card needs (`rounded-up row count divided by rows-per-band`) and places cards left to right until the cursor would exceed the column count, at which point it advances to the next band.
- `PanelColumnFill.counts(_:into:capacity:)` distributes the card's rows greedily down the first column; only if `rowCount > columns × capacity` does it fall back to an even split — preserving the old shape exactly where it was safer, guaranteeing no row is dropped.
- `placements(in:)` and `freeColumns(in:)` give the view everything needed to centre leftover space on both sides of a band.
- `contentHeight(_:)` sums padding, per-band tallies and inter-band gaps.
- `solve(cards:columns:availableHeight:)` tries capacities starting at one and keeps the smallest layout that fits; a second branch selects a candidate narrower than the previous best when nothing fits, avoiding overflow.
- `fittedHeight(cards:columns:)` converges on a height that leaves no scroll and no glass beneath the last band.

```mermaid
flowchart TD
    Start(["cards, columns, rowsPerBand"]) --> Iterate{"More cards?"}
    Iterate -->|No| Build["Assemble Layout"]
    Iterate -->|Yes| Need["needed = ceil(rows / rowsPerBand)"]
    Need --> Span["span = min(needed, columns)"]
    Span --> Fits{"cursor + span <= columns"}
    Fits -->|No| NextBand["band++, cursor = 0"]
    Fits -->|Yes| Split["counts(rows, into: span, capacity)"]
    NextBand --> Split
    Split --> Append["Record Placement(cardIndex, band, columnStart, columnSpan, columnRowCounts)"]
    Append --> Advance["cursor += span"]
    Advance --> Iterate
    Build --> Height["contentHeight(layout, cards)"]
    Height --> Fit{"fits in availableHeight?"}
    Fit -->|No| TryCapacity["Try next capacity"]
    Fit -->|Yes| Return["Return best layout"]
```

**Diagram sources**
- [Kaname/Core/Pure/PanelPageFlow.swift:60-156](file://Kaname/Core/Pure/PanelPageFlow.swift#L60-L156)
- [Kaname/Core/Pure/PanelColumnFill.swift:24-64](file://Kaname/Core/Pure/PanelColumnFill.swift#L24-L64)

**Section sources**
- [docs/en/releases/v2.3.6.md:24-27](file://docs/en/releases/v2.3.6.md#L24-L27)
- [docs/en/RELEASES.md:48-50](file://docs/en/RELEASES.md#L48-L50)
- [Kaname/Core/Pure/PanelPageFlow.swift:1-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L1-L189)
- [Kaname/Core/Pure/PanelColumnFill.swift:1-64](file://Kaname/Core/Pure/PanelColumnFill.swift#L1-L64)
- [Kaname/UI/Overlay/OverlayView.swift:620-739](file://Kaname/UI/Overlay/OverlayView.swift#L620-L739)

### Non-Hideable Language-Measured Sidebar
Removing the toolbar button did not remove collapse behaviour: the View menu, ⌃⌘S and dragging the divider to zero could still hide the sidebar, leaving a navigationless window with no way back. In 2.3.6 the sidebar is a fixed-width column that cannot be collapsed or dragged, and its width is derived from the longest label currently shown in the active language rather than a hard-coded number that fits English but truncates Chinese.

`SettingsSidebarMetrics` measures the symbol plus symbol gap plus the longest label width plus inset slack, then clamps the result against a defined minimum. The type is intentionally owned by the sidebar rather than spread into view code, keeping the calculation deterministic.

**Section sources**
- [docs/en/releases/v2.3.6.md:27-29](file://docs/en/releases/v2.3.6.md#L27-L29)
- [Kaname/Core/Pure/SettingsSidebarMetrics.swift:1-35](file://Kaname/Core/Pure/SettingsSidebarMetrics.swift#L1-L35)

### Appearance Page Grouped by Owner
The Appearance page reorganised its controls by owner: the hint panel's layout controls sit in the hint panel, the palette's in the search palette, and the first section is named **General**. Within the hint panel, layout rows are shown flat — one control per row — rather than buried behind a disclosure row, matching the behaviour already used by the palette's section. A section header that previously drew over its container's rounded top edge is gone with the disclosure.

This is presentation-level work layered on top of the per-surface model change: the model split made ownership explicit, and the UI reordered itself accordingly.

**Section sources**
- [docs/en/releases/v2.3.6.md:29-32](file://docs/en/releases/v2.3.6.md#L29-L32)
- [docs/en/RELEASES.md:138-141](file://docs/en/RELEASES.md#L138-L141)

### Crash Fix: Index-Out-of-Range While Typing
Every crash report filed on 2026-12-05 was a `SIGTRAP` faulting on the same line: an out-of-range index inside `bandView`, which read `state.panel.groups` from within a `ForEach` closure. That closure runs later than the layout construction pass. When a rebuild shrank the group array in between, a stale card position paired with the newer array, and any fast-enough keystroke landing in that window took the index past the end.

The fix is straightforward and deliberate: `groups` is captured once, immediately before solving the layout, and passed down alongside `flow` into `bandView`. The draw loop iterates only over placements produced by the solved layout, so a position can never address a card that no longer exists. The `OverlayView` comment around this path explains the ordering contract explicitly.

```mermaid
flowchart TD
    Rebuild["Panel rebuild triggered"] --> Capture["Capture groups NOW"]
    Capture --> Solve["Solve PanelPageFlow from cached groups"]
    Solve --> PassDown["Pass groups + flow to bandView"]
    PassDown --> Draw["ForEach over flow.placements"]
    Draw --> Safe["cardIndex always valid"]
    Stale["Old: ForEach reads live state_panel.groups"] --> Bad["Stale cardIndex + shrunk array"]
    Bad --> Crash["SIGTRAP index out of range"]
```

**Diagram sources**
- [Kaname/UI/Overlay/OverlayView.swift:632-659](file://Kaname/UI/Overlay/OverlayView.swift#L632-L659)

**Section sources**
- [docs/en/releases/v2.3.6.md:32-37](file://docs/en/releases/v2.3.6.md#L32-L37)
- [docs/en/RELEASES.md:126-129](file://docs/en/RELEASES.md#L126-L129)
- [Kaname/UI/Overlay/OverlayView.swift:620-739](file://Kaname/UI/Overlay/OverlayView.swift#L620-L739)

### Repaint Layout Churn
Repainting the panel previously dirtied the window's layout even when the frame had not moved, because `setContentSize` ran on every redraw and defeated the identical-frame check below it. Every keystroke therefore paid for a full window layout regardless of motion. The repaint no longer triggers layout unless the frame changed.

**Section sources**
- [docs/en/releases/v2.3.6.md:37-38](file://docs/en/releases/v2.3.6.md#L37-L38)
- [docs/en/RELEASES.md:131-132](file://docs/en/RELEASES.md#L131-L132)

### Palette Applying Shared List Limits
Rows per group and description length were read only by the hint panel; the search palette held its own constants and never truncated a title. The palette now applies the shared limits, so both surfaces honour the same truncation rules.

**Section sources**
- [docs/en/releases/v2.3.6.md:38-39](file://docs/en/releases/v2.3.6.md#L38-L39)

### Em Dash for Commands Without Chords
A command that has no keyboard shortcut now shows an em dash in the hint panel, matching what the palette has always done. The slot is allocated either way, so nothing shifts.

**Section sources**
- [docs/en/releases/v2.3.6.md:39-40](file://docs/en/releases/v2.3.6.md#L39-L40)

### Clipped Command Name Fade
A clipped command name fades out instead of ending in a hard cut. The fade disappears while the pointer is on the row, since marquee scrolling is intended to reveal the real end. This complements `RowLayout`'s fixed gutter and chord-cap design: the chord slot stays put, and the title gets the remaining space, capped at a minimum so it never collapses to nothing.

**Section sources**
- [docs/en/releases/v2.3.6.md:40-41](file://docs/en/releases/v2.3.6.md#L40-L41)
- [Kaname/Core/Pure/RowLayout.swift:1-128](file://Kaname/Core/Pure/RowLayout.swift#L1-L128)

### Column Dividers Only Between Populated Columns
A panel card draws a column divider only between columns that both hold rows. The `PanelColumnFill.counts` result supplies the per-column row counts, so a partially filled last column is genuinely empty rather than rendered as a blank column requiring decoration.

**Section sources**
- [docs/en/releases/v2.3.6.md:41](file://docs/en/releases/v2.3.6.md#L41)
- [Kaname/Core/Pure/PanelColumnFill.swift:24-64](file://Kaname/Core/Pure/PanelColumnFill.swift#L24-L64)

### Readability Improvements
Several small contrast decisions landed together:

- A panel card's row count is quieter than its title.
- Matched text in the search palette remains readable on the selected row.
- The panel's conflict warning is no longer the quietest glyph in the title bar.
- A settings card's on/off heading is no longer the faintest text on the page.
- The permission guide now gives each reason for the run key its own line instead of cutting a third reason off mid-sentence at two lines.

These are presentation refinements rather than behavioural shifts; they affect legibility without changing what data is shown.

**Section sources**
- [docs/en/releases/v2.3.6.md:41-44](file://docs/en/releases/v2.3.6.md#L41-L44)

### Test Suite Size
The suite reaches 1018 tests. This is reported as a status marker rather than a functional change.

**Section sources**
- [docs/en/releases/v2.3.6.md:45](file://docs/en/releases/v2.3.6.md#L45)
- [docs/zh-CN/releases/v2.3.6.md:33](file://docs/zh-CN/releases/v2.3.6.md#L33)

## Dependency Analysis
The per-surface surface split creates a clean dependency direction: view code depends on models, and the models depend only on each other and on pure geometry. There is no direct access to `state.panel` inside `ForEach` children after the crash fix, which removes the circular observation path that caused the original issue.

```mermaid
graph LR
    Model["AppSettingsModel"] --> SW["SearchPaletteWidth"]
    Model --> HL["HeaderLayout"]
    Model --> SSO["SearchSortOrder"]
    Model --> PP["PanelPlacement"]
    View["OverlayView"] --> SW
    View --> PPF["PanelPageFlow"]
    View --> RL["RowLayout"]
    PPF --> PCF["PanelColumnFill"]
    PPF --> RL
    View --> OPM["OverlayPlacement"]
```

**Diagram sources**
- [Kanime/UI/Overlay/OverlayView.swift:620-739](file://Kaname/UI/Overlay/OverlayView.swift#L620-L739)
- [Kaname/Core/Pure/PanelPageFlow.swift:60-189](file://Kaname/Core/Pure/PanelPageFlow.swift#L60-L189)
- [Kaname/Core/Pure/SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)

There is no circular dependency among these types: `HeaderLayout` exposes constants only, `SearchPaletteWidth` references `HeaderLayout` in one direction, and `OverlayPlacement` wraps `HeaderLayout` values. The view is the sole consumer.

**Section sources**
- [Kaname/Core/Pure/HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)
- [Kaname/Core/Pure/SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [Kaname/Core/Pure/OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)

## Performance Considerations
Two performance-related changes matter in day-to-day use:

1. **Resizing is gated.** `SearchPaletteWidth.settled` treats a candidate change smaller than twelve points as noise. Without it, the ninetieth percentile could wobble by a point or two across successive keystrokes and the window would jitter. Combined with `HeaderView`'s settle-while-list-still-changes approach, the palette settles to its final size after a short burst of typing rather than during it.
2. **Repaint no longer relayouts.** Because `setContentSize` no longer runs unconditionally on redraw, the identical-frame check is effective again. Keystrokes that do not actually move the panel pay only for paint, not for a full window layout.

`PanelPageFlow.solve` tries increasing capacities sequentially rather than binary-searching, bounded by the total row count. This is linear in the worst case but cheap for typical pages, and it guarantees finding the smallest fitting layout — the kind of behaviour that cannot be inferred algebraically when a taller column can sometimes mean fewer bands.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide

### SIGTRAP While Typing in the Panel
**Symptom:** The app crashes with `SIGTRAP` when typing quickly inside the panel.  
**Cause:** A `ForEach` child closure reading `state.panel.groups` saw a stale card index against a narrowed array.  
**Fix:** Groups are captured once and handed down with the solved layout; indices now only ever address cards that exist. If a crash recurs, verify that no layout pass reads live state from inside a later-rendering closure.

**Section sources**
- [docs/en/releases/v2.3.6.md:32-37](file://docs/en/releases/v2.3.6.md#L32-L37)
- [Kaname/UI/Overlay/OverlayView.swift:632-659](file://Kaname/UI/Overlay/OverlayView.swift#L632-L659)

### Palette Resizes During Typing
**Symptom:** The palette jumps its horizontal position while you type.  
**Cause:** Small percentage wobble.  
**Resolution:** `settled` suppresses candidates within twelve points of the current width. If the palette still moves, confirm the window is not being forced into a size outside the `[minimum, maximum]` clamp.

**Section sources**
- [Kaname/Core/Pure/SearchPaletteWidth.swift:66-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L66-L80)

### Applescript Automation Boundary `-10004`
**Symptom:** An Automation caller receives `‑10004`.  
**Cause:** The host process denied Apple events to the calling process. This is a TCC boundary, not a Kaname error — the granting application must be authorised to send Automation events. The nine URL scheme actions are unaffected by this grant.

**Section sources**
- [docs/en/releases/v2.3.6.md:60-62](file://docs/en/releases/v2.3.6.md#L60-L62)

### Notarisation Warning After Upgrade
**Symptom:** Gatekeeper warns on first launch after upgrading from the DMG.  
**Cause:** This build is signed locally with the `Kaname Local` identity and is not notarized. Homebrew re-applies the quarantine attribute on every upgrade.  
**Resolution:** Approve once in System Settings → Privacy & Security, or remove the quarantine attribute with `xattr -dr com.apple.quarantine /Applications/Kaname.app`.

**Section sources**
- [docs/en/releases/v2.3.6.md:56-59](file://docs/en/releases/v2.3.6.md#L56-L59)
- [docs/en/RELEASES.md:104-112](file://docs/en/RELEASES.md#L104-L112)

### Bundle Identifier and Signing Identity
The bundle identifier and signing identity are unchanged, so an existing Accessibility grant survives the upgrade. Quit Kaname before running `brew upgrade --cask kaname`, or the old process retains a deleted binary.

**Section sources**
- [docs/en/releases/v2.3.6.md:54-55](file://docs/en/releases/v2.3.6.md#L54-L55)

### Cross-Links to Known Work Items
- **W015** — per-surface layout settings (key style, key position, order, placement) versus shared switches.  
- **W013** — palette width driven by results rather than a fixed 1000 pt constant.  
- **W021** — flowing cards across the column grid instead of full-width bands.  
- **W062** — per-surface layout settings reordering the Appearance page and renaming the shared section to **General**.

[No sources needed since these links identify external issue selectors rather than code]

## Conclusion
Kaname 2.3.6 concentrates two orthogonal improvements: independent layout configuration for the hint panel and the search palette, and a flow-based card grid that respects the panel's column geometry rather than treating each card as its own band. Both are backed by pure arithmetic in `PanelPageFlow`, `PanelColumnFill` and `RowLayout`, and both are consumed in a single measurement pass that deliberately avoids capturing live state from late-rendering closures. The width heuristic for the palette adds a ninetieth-percentile gate and a stability threshold so resizing is informative rather than distracting. Together with the sidebar's language-measured width, the Ownership-based Appearance grouping, and the crash fix, the release is primarily about predictability — layouts stop mutating because something else rebuilt, not because the drawing pass observed different state.

For anyone upgrading: the bundle identifier and signing identity are unchanged, so the Accessibility grant persists; existing palette settings carry over; the Homebrew cask resolves to this build once the tap is updated; and the first launch may require approving an unnotarized local build.

[No sources needed since this section summarizes without analyzing specific files]

## Appendices

### Appendix A — Upgrade Checklist
- Quit Kaname before `brew upgrade --cask kaname`.
- Approve the local-sign, unnotarized DMG once via System Settings → Privacy & Security, or strip the quarantine attribute.
- Expect the Appearance page to reorganise: layout controls are split by surface, the first section is **General**, and the palette keeps its existing settings.
- If an Automation caller fails with `‑10004`, grant the sending process Apple event permission — this is a TCC boundary.

**Section sources**
- [docs/en/releases/v2.3.6.md:54-62](file://docs/en/releases/v2.3.6.md#L54-L62)
- [docs/en/RELEASES.md:136-144](file://docs/en/RELEASES.md#L136-L144)

### Appendix B — Related Documentation
- Full changelog: https://github.com/suliveevil/kaname/blob/main/CHANGELOG.md
- General installation and troubleshooting: [docs/en/RELEASES.md](file://docs/en/RELEASES.md)
- Permission requirements: [docs/en/PERMISSIONS.md](file://docs/en/PERMISSIONS.md)
- Troubleshooting guide: [docs/en/TROUBLESHOOTING.md](file://docs/en/TROUBLESHOOTING.md)

**Section sources**
- [docs/en/releases/v2.3.6.md:93](file://docs/en/releases/v2.3.6.md#L93)