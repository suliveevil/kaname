# Persistent Panel: Modifier Queue, Narrowing, Chords, Selection & Pagination

<cite>
**Referenced Files in This Document**
- [PanelSession.swift](file://Kaname/Core/Engine/PanelSession.swift)
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [PanelFilter.swift](file://Kaname/Core/Pure/PanelFilter.swift)
- [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift)
- [ChordComposition.swift](file://Kaname/Core/Pure/ChordComposition.swift)
- [FilterChordCompletion.swift](file://Kaname/Core/Pure/FilterChordCompletion.swift)
- [PanelBudget.swift](file://Kaname/Core/Pure/PanelBudget.swift)
- [LatchedTicks.swift](file://Kaname/Core/Pure/LatchedTicks.swift)
- [HeaderLayout.swift](file://Kaname/Core/Pure/HeaderLayout.swift)
- [DisabledNoticeGate.swift](file://Kaname/Core/Pure/DisabledNoticeGate.swift)
- [MenuContentPolicy.swift](file://Kaname/Core/Pure/MenuContentPolicy.swift)
- [PanelRowBuilder.swift](file://Kaname/Core/Pure/PanelRowBuilder.swift)
- [PanelSelection.swift](file://Kaname/Core/Pure/PanelSelection.swift)
- [PaginationPlan.swift](file://Kaname/Core/Pure/PaginationPlan.swift)
- [PanelColumnFill.swift](file://Kaname/Core/Pure/PanelColumnFill.swift)
- [ModifierTapTracker.swift](file://Kaname/Core/Pure/ModifierTapTracker.swift)
- [PanelTriggerAudit.swift](file://Kaname/Core/Pure/PanelTriggerAudit.swift)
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
This document explains the persistent panel — the main interaction surface opened by a trigger key or gesture. It covers the full lifecycle from `CatalogCoordinator.publishInputState()` into `PanelSession.rebuildPanel()`, and every user-visible behaviour: modifier queue, bare-letter narrowing, chord navigation with breadcrumb backtracking, selection plus Run/Copy Keys actions, pagination bounds and column layout, responsive layout, menu grouping versus flat list mode, disabled-item rendering, and focus/trigger gates that close the panel on outside-click and focus change. For each behaviour, configuration keys, defaults, persistence location, edge cases, and the public model that drives it are named.

## Project Structure
The persistent panel is built from engine code (lifecycle and session state), pure models (filter, chords, budgets, fill, placement), and UI presentation (overlay controllers). The catalog coordinator owns scan coordination and publishes state updates that drive rebuilds.

```mermaid
graph TB
    CC["CatalogCoordinator<br/>scan orchestration"] --> CS["EngineState / Session State"]
    CC --> PS["PanelSession<br/>session state + rendering"]
    PS --> PF["PanelFilter<br/>modifier + letter tokens"]
    PS --> CB["PanelRowBuilder<br/>row/group construction"]
    PS --> PCF["PanelColumnFill<br/>column split"]
    PS --> PB["PanelBudget<br/>budget allocation"]
    PS --> PL["PanelPlacement<br/>anchor + screen selection"]
    PS --> HL["HeaderLayout<br/>title-bar chrome"]
    PS --> PP["PaginationPlan<br/>page index loop"]
    CC -.->|"publishInputState / rebuildPanel"| PS
```

**Diagram sources**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)

**Section sources**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)

## Core Components
- `PanelSession`: owns session state, visible rows, ordering, pagination, selection, and rendering; receives callbacks to rebuild; caches per-screen geometry for page counting.
- `CatalogCoordinator`: decides what to scan and when; on publish it refreshes search, recomputes conflicts, and conditionally calls `rebuildPanel`.
- `PanelFilter`: ordered queue of modifier and letter tokens; exposes `modifiers`, `letters`, and `query`; supports toggle, append, pop, clear.
- `KeyChord` / `KeyStep` / `ModifierSet` / `KeyToken`: base types for modifiers, keyed tokens, and chord steps; include display ordering and comparison used across filtering and routing.
- `ChordComposition`: composes physical event modifiers with latched panel modifiers, probes items, and returns completion/descend/no-match.
- `FilterChordCompletion`: detects when the token queue spells a complete one-stroke chord and narrows the panel to exactly one eligible row; returns its id.
- `PanelColumnFill`: greedy column fill, even-split fallback.
- `PanelBudget`: budget for widest-list stability.
- `PaginationPlan`: clamped indices and wrapped next/previous.
- `PanelSelection`: resolved selection after rebuild.
- `MenuContentPolicy`: data-menu classification and sample decision.
- `PanelRowBuilder`: constructs groups and flat row ids from specs.
- `PanelTriggerAudit`: per-row reachability verdict over shortcut and activation paths.
- `DisabledNoticeGate`: throttles disabled-row notices.
- `HeaderLayout`: title bar chrome collapse thresholds.
- `ModifierTapTracker`: tap-versus-hold distinction for modifiers.

**Section sources**
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)
- [PanelColumnFill.swift:1-64](file://Kaname/Core/Pure/PanelColumnFill.swift#L1-L64)
- [PanelBudget.swift:1-18](file://Kaname/Core/Pure/PanelBudget.swift#L1-L18)
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)
- [PanelSelection.swift:1-32](file://Kaname/Core/Pure/PanelSelection.swift#L1-L32)
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)
- [PanelRowBuilder.swift:1-71](file://Kaname/Core/Pure/PanelRowBuilder.swift#L1-L71)
- [PanelTriggerAudit.swift:1-200](file://Kaname/Core/Pure/PanelTriggerAudit.swift#L1-L200)
- [DisabledNoticeGate.swift:1-26](file://Kaname/Core/Pure/DisabledNoticeGate.swift#L1-L26)
- [HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)

## Architecture Overview
The end-to-end lifecycle begins with a catalog reload. When the reload completes, `CatalogCoordinator.reload` publishes input state and then, if the panel is visible, rebuilds it. `PanelSession` derives page size, budget, filter corpus, ordering, grouping, sections, and rows; it also handles chord resolution, filter chord completion, selection resolution, and pagination.

```mermaid
sequenceDiagram
    participant Client as "Caller / Input Router"
    participant CC as "CatalogCoordinator"
    participant CL as "CatalogLoader"
    participant ES as "EngineState"
    participant PS as "PanelSession"
    participant PR as "Presenters"

    Client->>CC: reload(force, preserveOnEmpty)
    CC->>ES: isCatalogLoading = true
    CC->>PR: presentPanel(state.panel, settings)
    CC->>CL: load(app, query)
    CL-->>CC: CatalogSnapshot
    CC->>ES: set catalog + sizes + scan fields
    CC->>ES: panel.isScanning = false
    CC->>CC: publishInputState()
    CC->>CC: evaluateExclusion()
    CC->>PS: rebuildPanel()  (panel.isVisible)
    PS->>PS: panelPageSize / budget / filter / order / build / fill / audit
    PS->>PR: presentPanel(state.panel, settings)
```

**Diagram sources**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)

**Section sources**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)

## Detailed Component Analysis

### (1) Modifier Queue
**Behaviour**
- Per stroke, the queue appends tokens in the order they arrive: `toggleModifier` removes an already-present modifier wherever it sits and otherwise appends, preserving relative order of other tokens; `appendLetter` lowercases and appends a single character token.
- `popLastToken` removes whichever token was last regardless of whether it was a modifier or a letter, so Backspace always undoes the most recent token.
- Release keeps the latch alive only for a tap. `ModifierTapTracker.flagsChanged` counts as a tap when the release is within the window and no key was consumed while down; the returned `ModifierSet` is converted into ticked modifiers via `LatchedTicks.toggling`/`popping`, maintaining both the set and the tick order. Ticking appends new modifiers; popping drops the most recent tick, returning nil when there is nothing to undo so Backspace can fall through to another meaning (such as chord backtracking).

**Configuration keys**
- Trigger gesture / swallowing rules: `triggerKey`, modifier chips driven by `panelPlacement` vs `settings` columns; swallowing controlled via `ComposedSwallow` and `KeyEventRouter` interactions.
- Persistence location: `data directory` under settings store.

**Edge cases**
- A modifier held open before opening the panel is not counted as a tap; `ModifierTapTracker` requires `previous.isEmpty`.
- A modifier used together with a key during the same press is not a tap because `consumedByKeyPressed = true`.
- Releasing quickly but after the tap window resets without ticking anything.

**Public model**
- `PanelFilter.Token` (`modifier` / `letter`), `tokens`, `toggleModifier`, `appendLetter`, `popLastToken`, `clear`, `modifiers`, `letters`, `query`.
- `LatchedTicks.toggling` / `popping` maintain `(latted: ModifierSet, order: [ModifierSet])`.

**Section sources**
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)
- [ModifierTapTracker.swift:1-77](file://Kaname/Core/Pure/ModifierTapTracker.swift#L1-L77)
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-L45)

### (2) Bare-Letter Narrowing
**Behaviour**
- Single non-modifier keystrokes are appended as letters in `PanelFilter.appendLetter`; the resulting `letters` array is fed into the filter plan and acts as a substring filter against row titles. Multiple typed tokens compose with must-match-all semantics across the whole queue, so each additional letter narrows further rather than replacing earlier ones.
- `PanelFilter.query` joins modifier glyphs and lowercase letters in queue order separated by spaces, providing the stable filter string.

**Configuration keys**
- `panelOrder` controls grouping/ordering of rows but does not change substring matching itself.
- `showDisabledItems` controls whether disabled rows participate in results.
- Default values come from the settings snapshot read by the session.

**Edge cases**
- Empty filter means no substring filter.
- Letters are always lowercased; multi-character tokens do not exist — each keystroke adds at most one character.

**Public model**
- `PanelFilter.letters`, `PanelFilter.query`.

**Section sources**
- [PanelFilter.swift:1-76](file://Kaname/Core/Pure/PanelFilter.swift#L1-L76)

### (3) Chord Navigation with Breadcrumb Backtracking
**Behaviour**
- `ChordComposition.resolve` builds a `probe` from `physical` + `pending.latched`, calls `PrefixResolver.probe(after:)`, and distinguishes `complete(BindingItem)`, `descend`, and `noMatch`. If part of the probe came from the panel rather than the physical event, `shouldSwallow` becomes true for composed strokes that did not match nothing.
- Inside a chord, `FilterChordCompletion.rowID` detects when the queue spells a complete one-stroke chord and the narrowed panel has exactly one surviving row. Only then does it return the row id so the engine takes the standard run path instead of leaving the user waiting to press Space or click.
- Descend opens a deeper level of a multi-stroke chord such as ⌘K → ⌘C; Backspace returns to the parent page.

**Configuration keys**
- Chord handling participates in `KeyEventRouter` routing decisions; settings governing capture and replay influence whether a chord is let through or performed.

**Edge cases**
- A chord that is only a prefix of a longer one returns `.descend` and does not auto-run.
- Auto-run is deliberately blocked when more than one row survives, when the queue has no modifiers, more than one letter, or when the row is disabled/restricted/config-tool-owned.
- `shouldSwallow` is false for ordinary events with no panel contribution, allowing the front app to handle them directly.

**Public model**
- `ChordComposition.Resolution.probe`, `outcome`, `displayChord`, `shouldSwallow`.
- `FilterChordCompletion.rowID(filter, items, remainingRowIDs, remainingRowCount) -> String?`.
- `KeyChord.combo(modifiers, KeyToken)` and relation/equality helpers.

```mermaid
flowchart TD
    Start(["Stroke arrives"]) --> Compose["ChordComposition.resolve(prefix, physical, pending, key, items)"]
    Compose --> Probe{"PrefixResolver.exactMatch?"}
    Probe -->|Yes| Complete["Outcome = complete(item)"]
    Probe -->|No| Descendant{"descendantCount > 0?"}
    Descendant -->|Yes| Descend["Outcome = descend"]
    Descendant -->|No| NoMatch["Outcome = noMatch"]
    Complete --> Swallow{"composed && outcome != .noMatch?"}
    Descend --> Swallow
    NoMatch --> Swallow
    Swallow -->|Yes| Consume["swallow event"]
    Swallow -->|No| Pass["let event pass"]
```

**Diagram sources**
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)

**Section sources**
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [FilterChordCompletion.swift:1-82](file://Kaname/Core/Pure/FilterChordCompletion.swift#L1-L82)
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)

### (4) Selection and Run / Copy Keys Actions
**Behaviour**
- After rebuild, `PanelSelection.resolved(previous, rowCount)` applies: no rows → `-1` (nothing selected); exactly one row → select index `0`; otherwise the previous index when still in range. This prevents Return from being dead when narrowing leaves exactly one row.
- The panel runs a selected row through action plans. Rows whose restriction yields `.run` execute; others show disabled behavior. Disabled rows never run.
- `RowAction` outcomes derive from restricted action policy and source; copy-to-clipboard is available as a secondary action where applicable, and selection is persisted across page changes via `flatRowIDs`.

**Configuration keys**
- `RestrictedActionPolicy` and `source` determine eligibility to run.
- Defaults come from settings and binding metadata.

**Edge cases**
- A count of one inside a folded card does not run — only the drawn row counts.
- Disabled rows have the gate refuse execution; disabled notices show once per row interval.

**Public model**
- `PanelSelection.resolved(previous, rowCount) -> Int`.
- `DisabledNoticeGate.shouldShow(rowID, at now) -> Bool`.
- `RowActionPlan.outcome(request, restriction, source, hasChord)`.

```mermaid
flowchart TD
    Rebuild["Rebuild rows"] --> Select["PanelSelection.resolved(previous, rowCount)"]
    Select --> One{"rowCount == 1?"}
    One -->|Yes| Sel1["Select index 0"]
    One -->|No| InRange{"previous >= 0 && < rowCount?"}
    InRange -->|Yes| SelPrev["Select previous"]
    InRange -->|No| None["Nothing selected (-1)"]
    Run["Run selected row"] --> Gate["RestrictedActionPolicy + RowRunner gate"]
    Gate -->|Allowed| Execute["Execute action"]
    Gate -->|Refused| Disabled["Disabled notice / fallback actions like copy keys"]
```

**Diagram sources**
- [PanelSelection.swift:1-32](file://Kaname/Core/Pure/PanelSelection.swift#L1-L32)
- [DisabledNoticeGate.swift:1-26](file://Kaname/Core/Pure/DisabledNoticeGate.swift#L1-L26)

**Section sources**
- [PanelSelection.swift:1-32](file://Kaname/Core/Pure/PanelSelection.swift#L1-L32)
- [DisabledNoticeGate.swift:1-26](file://Kaname/Core/Pure/DisabledNoticeGate.swift#L1-L26)

### (5) Pagination Bounds, Columns, ›/‹, Scroll Wheel/Page Up/Down
**Behaviour**
- `PanelSession.panelPageSize` computes a pagesize based on `settings.maxItemsPerPage` and the visible frame of the target screen. It uses the placement case to decide column count and panel height, then passes `maxItemsPerPage`, columns, panelHeight, cardCount, headingCount to `OverlayMetrics.fittedPageSize`.
- Column fill is greedy to capacity: `PanelColumnFill.split(counts(...))` fills the first column up to `capacity` before moving to the next, falling back to an even split when capacity cannot hold the page.
- Page traversal uses `PaginationPlan.clamped`, `nextPage(from:to:)`, `previousPage(from:to:)`, which wrap around for multiple pages and never move for a single page. Arrow keys navigate; the scroll wheel and Page Up/Down follow the same page transition semantics.

**Configuration keys**
- `maxItemsPerPage` default `24` caps the page; actual page size may be smaller due to geometry.
- `columnCount` default `2`; `fixedPanelWidth` default `720`; `panelPlacement` default `.coverWindow`.
- Placement affects columns: `.fillScreen` derives from visible width, `.fixedSize` from width and max columns, `.coverWindow`/`.besideWindow` use `columnCount`.
- Persistence location: settings stored under the data directory.

**Edge cases**
- A short list reserves only its own rows; other sections' cards still cost their frame.
- On a narrower secondary display, page counting uses the controller’s chosen screen, not `NSScreen.main`, to avoid overflow.

**Public model**
- `PanelSession.panelPageSize`, `PanelColumnFill.split`, `counts`, `PaginationPlan.clamped`, `nextPage`, `previousPage`.

**Section sources**
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [PanelColumnFill.swift:1-64](file://Kaname/Core/Pure/PanelColumnFill.swift#L1-L64)
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)

### (6) Responsive Layout
**Behaviour**
- `PanelBudget.budget(totalRows, pageSize, headings)` clamps rows to `pageSize` while keeping headings non-negative, giving the widest-list stability the session needs.
- `HeaderLayout` collapses title-bar chrome first — result count, favourites toggle, subtitle and app name — then shrinks the search field, keeping minimum widths. Thresholds are computed in `init(width)` mapping to `.full`, `.tight`, `.minimal`, and expose `showsCount`, `showsFavoritesToggle`, `showsModifierFilter`, `showsAppName`, `showsSubtitle`.

**Configuration keys**
- `HeaderLayout` constants are derived from measurement: search field character widths, headroom, and chrome sizes.
- Layout shape is driven by measured width rather than explicit setting bits, but the palette's overall width comes from `SearchPaletteWidth`.

**Edge cases**
- A narrow palette (single-column, beside the window) can reach ~300 pt; headers shrink to keep a usable field width floor.

**Public model**
- `PanelBudget.Allocation(rows, headings)`, `PanelBudget.budget(...)`.
- `HeaderLayout.searchCharacters`, `searchMinimumCharacters`, `searchCharacterAdvance`, `searchFieldChrome`, `searchFieldWidth(forPaletteWidth:)`, modes.

**Section sources**
- [PanelBudget.swift:1-18](file://Kaname/Core/Pure/PanelBudget.swift#L1-L18)
- [HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)

### (7) Menu Grouping versus Flat List Mode
**Behaviour**
- `PanelRowBuilder.build(specs)` groups rows by `groupTitle` using a dictionary and accumulates rows into `PanelGroup`s while appending each spec id to `flatRowIDs`. Ordering and grouping follow the same inputs: app section heading and system bindings heading.
- Menu content classification is driven by `MenuContentPolicy`: known data menus by title, child count thresholds, sampling limits, and submenu sample decisions determine whether children are commands or content. Data menus keep only shortcut-carrying children above a `commandPrefix`.

**Configuration keys**
- `panelOrder` controls whether the app section renders with a grouping header.
- `MenuContentPolicy.maxCommandChildren`, `commandPrefix`, `sampleLimit`, `sampleThreshold`, and `dataMenuTitles` govern classification.
- Defaults come from constants defined in the policy.

**Edge cases**
- A large nested list with no shortcuts is skipped entirely once sampled.
- A menu known by name as data keeps only shortcut-carrying rows and visits up to the command prefix even if the child count is huge.

**Public model**
- `PanelRowBuilder.Spec`, `PanelRowBuilder.build(specs) -> (groups, flatRowIDs)`.
- `MenuContentPolicy.Decision(looksLikeContent, childrenToVisit, keepsShortcutlessChildren)`, plus helper decisions.

**Section sources**
- [PanelRowBuilder.swift:1-71](file://Kaname/Core/Pure/PanelRowBuilder.swift#L1-L71)
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)

### (8) Disabled-Item Rendering
**Behaviour**
- A disabled row looks the same whether briefly busy or permanently unavailable, so clicking it must explain itself. `DisabledNoticeGate.shouldShow(rowID, at now)` returns true only once per row within a fixed interval; repeated clicks on the same row within the window are suppressed.
- Disabled rows never run: the gating table refuses execution and the audit marks the activation blocker accordingly. The status dot reflects both paths: executable, shortcut-blocked, or unreachable.

**Configuration keys**
- `showDisabledItems` enables or hides disabled rows from listing; when shown, the audit and gating remain active.
- Persistence location: settings stored under the data directory.

**Edge cases**
- Moving to another row starts a fresh explanation interval — each row may speak once per interval.
- A row can be executable via activation even when its chord path is blocked; this is yellow `shortcutBlocked`, not red `unreachable`.

**Public model**
- `DisabledNoticeGate.lastRowID`, `lastShownAt`, `shouldShow(rowID, at now)`.
- `PanelTriggerAudit.Status(executable, shortcutBlocked, unreachable)`, `Verdict`, `Result`.

**Section sources**
- [DisabledNoticeGate.swift:1-26](file://Kaname/Core/Pure/DisabledNoticeGate.swift#L1-L26)
- [PanelTriggerAudit.swift:1-200](file://Kaname/Core/Pure/PanelTriggerAudit.swift#L1-L200)

### (9) Focus / Trigger Gates that Close the Panel
**Behaviour**
- Outside-click and focus-change gates observe mouse and focus events; a click outside or focus shift closes the panel. The session holds dismissal closures (`dismissPanel`, `dismissEverything`) and a presenters façade that re-presents the current state on every rebuild; closing happens through those gates rather than inside rendering.
- `CatalogCoordinator.evaluateExclusion` dismisses the panel when the frontmost bundle ID is excluded, preventing a panel that should never appear.

**Configuration keys**
- Trigger gesture is configured by `triggerKey`; swallowing rules determine whether the triggering event is consumed.
- Persistence location: settings stored under the data directory.

**Edge cases**
- An empty forced rescan that retains the previous catalog does not dismiss or publish if `preserveOnEmpty` conditions hold.
- During preview/scenario runs, scanning early-returns and loading flags are cleared by dedicated paths to avoid stale “scanning” indicators.

**Public model**
- Dismissal closures bound to `PanelSession` initializer parameters; `evaluateExclusion` in `CatalogCoordinator`.

**Section sources**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)

## Dependency Analysis
```mermaid
graph LR
    PF["PanelFilter"] --> KF["KeyFormatter / KeyToken"]
    PS["PanelSession"] --> PF
    PS --> PCF["PanelColumnFill"]
    PS --> PB["PanelBudget"]
    PS --> PL["PanelPlacement"]
    PS --> HL["HeaderLayout"]
    PS --> PDP["PanelPageFlow / PaginationPlan"]
    PS --> RB["PanelRowBuilder"]
    PS --> PT["PanelTriggerAudit"]
    CC["CatalogCoordinator"] --> PS
    CC --> ES["EngineState"]
```

**Diagram sources**
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)

**Section sources**
- [PanelSession.swift:1-200](file://Kaname/Core/Engine/PanelSession.swift#L1-L200)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)

## Performance Considerations
- The trigger-audit answer is expensive (one route per shortcut) and is cached keyed by everything it reads; a catalog rescan, filter change, or settings change clears it so recomputation happens only when needed.
- Page sizing uses the controller’s chosen visible frame rather than the main screen to avoid extra work from miscounted overflow and to avoid reflows caused by shrinking frames on modifier toggles.
- Filtering and ordering feed shared caches (ordered hits, search corpus, filter corpus) keyed by stable snapshots; clearing these caches consistently prevents divergent answers between the panel and the palette.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide
- **Panel stays showing “scanning”** — ensure loading flags are reset on all early-return branches in the publish path; the coordinator explicitly resets `isCatalogLoading` and `panel.isScanning` in success and failure flows, including when the generation is stale.
- **Return key appears dead when narrowing to one row** — selection resolution forces index `0` when exactly one row remains; verify the rebuilt `rowCount` and that `PanelSelection.resolved` ran.
- **Chord unexpectedly swallowed** — `ChordComposition.shouldSwallow` depends on `composed` and outcome; confirm whether the probe matched something or merely descended.
- **Bare letter does not filter** — check that the token is a letter token (not a modifier) and that the filter plan is consulted with the correct phase and trigger key.
- **Pagination key seems to do nothing** — for a single-page result, `PaginationPlan.moved` returns false intentionally; the panel skips the rebuild to avoid flashing.
- **Disabled row notices repeat** — verify `DisabledNoticeGate.interval` and that row id changed between attempts; repeated clicks within the window are intentionally suppressed.

**Section sources**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [PanelSelection.swift:1-32](file://Kaname/Core/Pure/PanelSelection.swift#L1-L32)
- [ChordComposition.swift:1-72](file://Kaname/Core/Pure/ChordComposition.swift#L1-L72)
- [PaginationPlan.swift:1-37](file://Kaname/Core/Pure/PaginationPlan.swift#L1-L37)
- [DisabledNoticeGate.swift:1-26](file://Kaname/Core/Pure/DisabledNoticeGate.swift#L1-L26)

## Conclusion
The persistent panel is driven by a small set of pure models composing filter tokens, chords, budgets, column fills, placement, and pagination, orchestrated by `PanelSession` and triggered by `CatalogCoordinator`. Every user-visible behaviour maps to a documented model: the modifier queue preserves insertion order and undo semantics; bare letters compose as must-match-all substrings; chord composition distinguishes complete/descend/no-match while FilterChordCompletion auto-runs only under strict unambiguous conditions; selection resolves sensibly after rebuild; pagination wraps safely; responsive layout collapses chrome predictably; menu classification keeps panels fast; disabled items explain themselves and never run; and focus/trigger gates keep the panel out of the way. Configuration keys live in the settings snapshot and persist under the data directory, with well-defined defaults.