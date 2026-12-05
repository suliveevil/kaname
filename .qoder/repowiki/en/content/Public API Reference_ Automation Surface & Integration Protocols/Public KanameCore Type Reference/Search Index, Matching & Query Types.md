# Search Index, Matching & Query Types

<cite>
**Referenced Files in This Document**
- [SearchIndex.swift](file://Kaname/Core/Pure/SearchIndex.swift)
- [CatalogQuery.swift](file://Kaname/Core/Pure/CatalogQuery.swift)
- [AutomationAction.swift](file://Kaname/Core/Pure/AutomationAction.swift)
- [SearchScopePlan.swift](file://Kaname/Core/Pure/SearchScopePlan.swift)
- [SearchSortOrder.swift](file://Kaname/Core/Pure/SearchSortOrder.swift)
- [SearchSnapshot.swift](file://Kaname/Core/Pure/SearchSnapshot.swift)
- [SearchKeyRouter.swift](file://Kaname/Core/Pure/SearchKeyRouter.swift)
- [SearchPlacement.swift](file://Kaname/Core/Pure/SearchPlacement.swift)
- [SearchPaletteWidth.swift](file://Kaname/Core/Pure/SearchPaletteWidth.swift)
- [PanelSortOrder.swift](file://Kaname/Core/Pure/PanelSortOrder.swift)
- [PagingKeyPlan.swift](file://Kaname/Core/Pure/PagingKeyPlan.swift)
- [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift)
- [MarkdownExporter.swift](file://Kaname/Core/Pure/MarkdownExporter.swift)
- [AutomationSupport.swift](file://Kaname/App/AutomationSupport.swift)
- [Kaname.sdef](file://Kaname/Kaname.sdef)
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [SearchSession.swift](file://Kaname/Core/Engine/SearchSession.swift)
- [SearchCorpusMatchTests.swift](file://Tests/KanameCoreTests/SearchCorpusMatchTests.swift)
- [SearchKeyRouterTests.swift](file://Tests/KanameCoreTests/SearchKeyRouterTests.swift)
- [SearchScopePlanTests.swift](file://Tests/KanameCoreTests/SearchScopePlanTests.swift)
- [ComboLookupTests.swift](file://Tests/KanameCoreTests/ComboLookupTests.swift)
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
This document explains the search domain that drives Kaname's search palette: how catalog items become an index corpus, how a typed expression is tokenised and scored, which apps contribute results, how results are limited and ordered, what state the visible panel exposes, how keystrokes become commands, and how AppleScript plus `kaname://` URLs reach the same small action surface as internal routing.

The goal is to make both consumers and maintainers trace one user command — for example “cmd shift 4” — through query parsing, matching, ownership lookup, and presentation without guessing which module owns which behaviour.

## Project Structure
The search domain is split into two layers:

- Pure value types under `Core/Pure`, holding corpus, query shape, scope plan, sort choice, visible snapshot, key routing, placement width, paging strokes, combo resolution, Markdown export and automation actions. These avoid UI or event-loop dependencies and can be tested directly.
- Engine code under `Core/Engine`, such as `SearchSession` and `CatalogCoordinator`, that orchestrates scanning, cache invalidation, scope transitions and result publication into the shared snapshot.

```mermaid
graph TB
    Session["SearchSession<br/>opens / resets scope refreshes"]
    Coordinator["CatalogCoordinator<br/>builds CatalogQuery then scans"]
    CatalogQuery["CatalogQuery<br/>settings → scan knobs"]
    Loader["CatalogLoader<br/>returns CatalogSnapshot"]
    Corpus["SearchCorpus<br/>documents + tokens + scores"]
    Snapshot["SearchSnapshot<br/>query + results + scope + selection"]
    Router["SearchKeyRouter<br/>directions + Esc + slash"]
    PaletteWidth["SearchPaletteWidth<br/>percentile clamped width"]
    SortOrder["SearchSortOrder<br/>relevance vs reference orders"]
    Exporter["MarkdownExporter<br/>rows → Markdown"]
    Action["AutomationAction<br/>AppleScript / URL verbs"]
    ScriptClass["KanameAutomationCommand<br/>sdef dispatcher"]
    Engine["ShortcutEngine<br/>panel, search, surfaces"]

    Session --> Coordinator
    Coordinator --> CatalogQuery
    Coordinator --> Loader
    Loader --> Coordinator
    Coordinator --> Corpus
    Coordinator --> Session
    Session --> Snapshot
    Router --> Session
    Session --> SortOrder
    Session --> PaletteWidth
    Session --> Exporter
    ScriptClass --> Action
    Action --> Engine
```

**Diagram sources**
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [CatalogQuery.swift:1-16](file://Kaname/Core/Pure/CatalogQuery.swift#L1-L16)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [SearchSession.swift:1-200](file://Kaname/Core/Engine/SearchSession.swift#L1-L200)
- [SearchSortOrder.swift:1-46](file://Kaname/Core/Pure/SearchSortOrder.swift#L1-L46)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [AutomationAction.swift:1-117](file://Kaname/Core/Pure/AutomationAction.swift#L1-L117)
- [AutomationSupport.swift:1-71](file://Kaname/App/AutomationSupport.swift#L1-L71)

**Section sources**
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [CatalogQuery.swift:1-16](file://Kaname/Core/Pure/CatalogQuery.swift#L1-L16)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)

## Core Components
| Component | Responsibility | Domain location |
|---|---|---|
| `SearchCorpus` and `Document` | Precompute searchable haystacks for each catalog item and perform fast filtering or ranked search | [SearchIndex.swift](file://Kaname/Core/Pure/SearchIndex.swift) |
| `CatalogQuery` | Encodes one catalog load request from settings and per-call overrides | [CatalogQuery.swift](file://Kaname/Core/Pure/CatalogQuery.swift) |
| `SearchScopePlan` | Translates an app-choice decision into the next `SearchSnapshot` and maps finished scan state | [SearchScopePlan.swift](file://Kaname/Core/Pure/SearchScopePlan.swift) |
| `SearchSortOrder` | Chooses relevance ranking or delegates to `PanelSortOrder` | [SearchSortOrder.swift](file://Kaname/Core/Pure/SearchSortOrder.swift) |
| `SearchSnapshot` | Single source of truth for query, results, selection, scroll hint, combo answer and scope state | [SearchSnapshot.swift](file://Kaname/Core/Pure/SearchSnapshot.swift) |
| `SearchKeyRouter` | Converts physical arrows, Emacs keys, Esc and bare slash into pure navigation actions | [SearchKeyRouter.swift](file://Kaname/Core/Pure/SearchKeyRouter.swift) |
| `SearchPlacement` and `SearchPaletteWidth` | Decide where the overlay appears and how wide it is after measuring rows | [SearchPlacement.swift](file://Kaname/Core/Pure/SearchPlacement.swift), [SearchPaletteWidth.swift](file://Kaname/Core/Pure/SearchPaletteWidth.swift) |
| `PagingKeyPlan` | Decides whether a punctuation stroke pages the list | [PagingKeyPlan.swift](file://Kaname/Core/Pure/PagingKeyPlan.swift) |
| `ComboLookup` and `ComboQuery` | Turn a spelled-out chord expression into owners or a free-combo answer | [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift) |
| `AutomationAction` and `AutomationURL` | Closed surface for AppleScript and `kaname://` URLs | [AutomationAction.swift](file://Kaname/Core/Pure/AutomationAction.swift) |
| `MarkdownExporter` | Renders selected results for external reference | [MarkdownExporter.swift](file://Kaname/Core/Pure/MarkdownExporter.swift) |
| `KanameAutomationCommand` and sdef | Public scriptable bridge dispatching to `AutomationAction` | [AutomationSupport.swift](file://Kaname/App/AutomationSupport.swift), [Kaname.sdef](file://Kaname/Kaname.sdef) |

**Section sources**
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [CatalogQuery.swift:1-16](file://Kaname/Core/Pure/CatalogQuery.swift#L1-L16)
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)
- [SearchSortOrder.swift:1-46](file://Kaname/Core/Pure/SearchSortOrder.swift#L1-L46)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)
- [SearchPlacement.swift:1-38](file://Kaname/Core/Pure/SearchPlacement.swift#L1-L38)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [PagingKeyPlan.swift:1-137](file://Kaname/Core/Pure/PagingKeyPlan.swift#L1-L137)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)
- [AutomationAction.swift:1-117](file://Kaname/Core/Pure/AutomationAction.swift#L1-L117)
- [AutomationSupport.swift:1-71](file://Kaname/App/AutomationSupport.swift#L1-L71)
- [Kaname.sdef:1-56](file://Kaname/Kaname.sdef#L1-L56)

## Architecture Overview
A typed search query flows through four stages: catalogue ingestion, index construction, scoring or match-only filtering, and rendering bounded by limits and ordering rules.

```mermaid
flowchart TD
    Settings["AppSettingsSnapshot"]
    CatalogQueryNode["CatalogQuery"]
    CatalogLoader["CatalogLoader.load"]
    CatalogSnapshot["CatalogSnapshot.items"]
    SearchCorpusNode["SearchCorpus(items)"]
    Tokens["tokenise query"]
    Path{"Which path?"}
    MatchOnly["matchingItems(for:)"]
    Score["search(limit:)"]
    Limits["Result window bound"]
    Ordering["SearchSortOrder / PanelSortOrder"]
    SnapshotNode["SearchSnapshot"]

    Settings --> CatalogQueryNode
    CatalogQueryNode --> CatalogLoader
    CatalogLoader --> CatalogSnapshot
    CatalogSnapshot --> SearchCorpusNode
    Tokens --> Path
    Path -->|match only| MatchOnly
    Path -->|palette| Score
    MatchOnly --> Limits
    Score --> Limits
    Limits --> Ordering
    Ordering --> SnapshotNode
```

**Diagram sources**
- [CatalogQuery.swift:1-16](file://Kaname/Core/Pure/CatalogQuery.swift#L1-L16)
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [SearchSession.swift:1-200](file://Kaname/Core/Engine/SearchSession.swift#L1-L200)

## Detailed Component Analysis

### SearchIndex corpus building
`SearchCorpus` converts each `BindingItem` into a `Document`. The document keeps:

- Original item reference.
- Title haystacks including lowercased title, pinyin full syllables, spaced syllables and initials, plus Latin word-initials where more than one alphabetic word exists.
- General haystacks including rendered chord text, space-joined key names and joined modifier words and symbols.
- Menu group levels reversed so nearest ancestors appear first.
- Modifier set and raw key token set for exact matching.

Document construction feeds these haystacks once; subsequent queries never re-measure AppKit strings. Chinese titles are expanded only when they contain non-basic East Asian scalars; empty haystack arrays are filtered before storage.

```mermaid
classDiagram
    class BindingItem
    class Pinyin {
        +forms(text) String[]
    }
    class ModifierSet
    class KeyToken
    class Document {
        +item
        +titleHaystacks
        +haystacks
        +groupLevels
        +modifiers
        +keyTokens
    }
    class SearchCorpus {
        +documents
        +init(items, style)
        +search(query, limit)
        +matchingItems(query)
        +matches(token, document) bool
        +contains(token, haystack) bool
        +tokens(query) String[]
        +modifierAlias(token) ModifierSet?
        +score(tokens, document) Int?
        +makeDocument(item, style) Document
    }

    SearchCorpus "1" o-- "*" Document : "holds"
    Document --> BindingItem : "references"
    Document --> ModifierSet : "stores"
    Document --> KeyToken : "excludes"
    SearchCorpus ..> Pinyin : "expands Chinese"
```

**Diagram sources**
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)

**Section sources**
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)

#### Term tokenisation and separator handling
`tokens(in:)` lowercases the whole query, replaces every `+` with a space, splits on whitespace and produces unordered terms. That means expressions such as “cmd+opt+x” and “op cm x” share the same term set. Empty-token queries do not run expensive matching; they simply return every document up to the caller’s limit.

Modifier aliases accept glyphs plus short forms used inside search, including “cm”, “com”, “opt”, “op”, “ctl”, “ct”, “sft” and “sh”. Combo parsing keeps stricter word tables precisely because search accepts convenient abbreviations while a combo query must be unambiguous.

**Section sources**
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)

#### Matching and scoring structure
Every token contributes independently. A token matches if its alias exists in the item modifiers, if it exactly equals any raw key token, if it appears in any title haystack, if it appears in any menu-group level, or if it appears in general haystacks. Three substring-like matches exist:

1. Exact haystack equality receives the highest base value.
2. Prefix match receives the prefix value.
3. Substring score decreases with position but caps at the configured offset.
4. Subsequence matching counts gaps between characters, with a floor so very long gaps still produce a usable rank.

The final score is the sum across tokens. For menu groups, each ancestor level halves the previous contribution, so a match near the leaf ranks above an identical match further up the menu tree. Title matches receive a dedicated bonus, and an exact modifier or key-token match outranks fuzzy title work even when that work would otherwise dominate.

A stable secondary order compares title case-insensitively, then id, so repeated keystrokes cannot swap equal-score rows unpredictably.

**Section sources**
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [SearchCorpusMatchTests.swift:1-136](file://Tests/KanameCoreTests/SearchCorpusMatchTests.swift#L1-L136)

#### Bounded insertion instead of full sorting
The palette needs roughly sixty rows, not all matches. Rather than sorting every hit and paying `O(n log n)` comparisons per keystroke, the implementation maintains a bounded sorted list. A candidate below the current worst score is discarded early. When inserting into the top-k slice, binary search locates the position and the tail is dropped. Empty queries also guard against negative limits before touching `prefix(_:)`, so illegal input stays safe rather than crashing in a fast path.

The match-only predicate returns exactly the documents the scoring path would accept. Its tests assert that multi-term AND semantics, single-term shortcuts and empty queries produce identical row sets; only the evaluation differs, keeping both implementations synchronized by constraint.

**Section sources**
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [SearchCorpusMatchTests.swift:1-136](file://Tests/KanameCoreTests/SearchCorpusMatchTests.swift#L1-L136)

### SearchIndex lifecycle: add, remove and reset
There is no incremental add or remove API because the corpus represents a complete catalog generation. The correct lifecycle is:

1. Build catalog items through `CatalogLoader`.
2. Construct one `SearchCorpus` for that item list.
3. Rebuild whenever catalog contents change.

Invalidation happens in `CatalogCoordinator`, which clears `searchCorpus`, the filter corpus and related caches before recomputing panel output and refreshing the search. A scope change starts the corresponding catalog load; the old indexed state must not survive an identity change.

**Section sources**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)

### SearchScopePlan
`SearchScopePlan.switched` takes the existing snapshot and app metadata and publishes the starting state for a chosen scope:

| Input | Effect |
|---|---|
| `appID == nil` | Clears `scopeAppID`, `scopeName`, `scopeItems` and sets `loadState` to `.idle` |
| Non-nil `appID` with `isRunning == false` | Keeps `loadState = .idle`; the chooser should not pretend the app is present |
| Running `appID` | Sets `scopeAppID`, stores display `name`, empties cached scope items and sets `loadState = .loading` |
| Every branch | Resets `usedBuiltInCatalog` |

`SearchScopePlan.loadState(for:)` treats finished catalog scans as `.ready`, except a permission denial, which maps to `.permissionDenied`. This preserves the semantic difference between “empty because nothing matched” and “nothing could be scanned”.

The effective scope influences cost because scoped loads explicitly disable the built-in catalog fallback and reuse cached scans. Broad searches over system bindings and configuration files touch additional scanners and larger catalogs.

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Loading : "switched running appID"
    Idle --> Idle : "frontmost or stopped appID"
    Loading --> Ready : "finished scan"
    Loading --> PermissionDenied : "permission denied"
    Ready --> Loading : "next scope switch"
    PermissionDenied --> Idle : "user changes scope or reloads"
```

**Diagram sources**
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)

**Section sources**
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)
- [SearchScopePlanTests.swift:1-50](file://Tests/KanameCoreTests/SearchScopePlanTests.swift#L1-L50)

### SearchSortOrder
`SearchSortOrder.byRelevance` is the default and retains earlier palette ranking. `byModifier` and `byMenuGroup` delegate to `PanelSortOrder`; relevance returns `nil` to signal “do not override the computed ranking.” Unknown values decode back to `.byRelevance` so older or newer settings files keep working instead of failing the entire settings payload.

`byModifier` gives a reference-card layout, listing everything owned by a shortcut modifier together. `byMenuGroup` keeps native menu-bar grouping intact.

**Section sources**
- [SearchSortOrder.swift:1-46](file://Kaname/Core/Pure/SearchSortOrder.swift#L1-L46)
- [PanelSortOrder.swift:1-49](file://Kaname/Core/Pure/PanelSortOrder.swift#L1-L49)

### SearchResultLimits
The search path passes `limit` into `SearchCorpus.search`. The implementation guards against zero and negative limits before evaluating any token. An empty query returns `documents.prefix(limit)`; matching queries fill a bounded buffer and drop anything beyond it during insertion.

This is the bounding step before rendering: it prevents thousands of matches from being compared or inserted, and guarantees that the palette window size does not grow with uncapped output.

**Section sources**
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)

### SearchSnapshot
The snapshot bundles query, results, selection, scroll hint, visibility, combo answer and scope fields into one value. The engine-side image and live catalog stay outside it, because they are not serialisable plain state.

`beginNewSession()` resets query, results, selection, combo answer, load state, built-in flag and all scope fields. Scroll request is bumped using bitwise addition so repeat resets cannot overflow, and the scroll hint is preserved as part of transitioning to an empty top-of-list view. `isEmpty` only inspects results, so an empty list with loading or provenance metadata still reports accurately.

| Field | Meaning |
|---|---|
| `query` | Current typed expression |
| `results` | Ranked or filtered `BindingItem` list |
| `selection` | Active row index |
| `scrollRequest` | Presentation cue to scroll the selected row into view |
| `comboAnswer` | `ComboLookup.Answer` when the query resolves to a chord |
| `scopeAppID` | Chosen target app, or `nil` for frontmost |
| `scopeName` | Display name shown for a non-nil scope |
| `scopeItems` | Cached scoped catalog snapshot while loading continues |
| `loadState` | Idle, loading, ready or permission-denied |
| `usedBuiltInCatalog` | Whether the fallback built-in catalog contributed rows |

**Section sources**
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)

### SearchKeyRouter
`SearchKeyRouter.action` converts keyboard input into one pure action without knowing whether the palette or panel owns the window.

| Input | Result |
|---|---|
| Bare up/down | Move selection −1 or +1 |
| Emacs `⌃N`/`⌃P` | Move selection down/up |
| Left/right arrow, bare or combined | Pass to text field caret movement |
| Directional key under other modifiers | Keep vertical arrows moving selection; horizontal arrows pass through |
| `Escape` | Close palette |
| Bare `/` with empty query | Return to panel |
| Slash with modifiers or non-empty query | Pass through |
| Tab with focus in search | Pass through; surface switching lives in the panel layer |
| Any unrecognised character | Pass through |

The design rejects `⌘⌃P`-style combinations as navigation, preserving their application meaning. It also avoids swallowing Tab while the search editor owns focus, which previously trapped the caret.

```mermaid
flowchart TD
    Start(["Key event"])
    SlashCheck{"Empty query<br/>and bare slash?"}
    Navigation{"NavigationKey.direction()?"}
    Vertical{"Direction is up or down?"}
    Horizontal{"Direction is left or right?"}
    EscapeCheck{"Escape?"}
    ModArrow{"Bare up or down<br/>under other modifiers?"}
    PassThrough["passThrough"]
    Move["moveSelection(delta)"]
    Close["close"]
    Return["returnToPanel"]

    Start --> SlashCheck
    SlashCheck -->|Yes| Return
    SlashCheck -->|No| Navigation
    Navigation -->|Down| Move
    Navigation -->|Up| Move
    Navigation -->|Left or Right| PassThrough
    Navigation -->|None| EscapeCheck
    EscapeCheck -->|Yes| Close
    EscapeCheck -->|No| ModArrow
    ModArrow -->|Yes| Move
    ModArrow -->|No| PassThrough
```

**Diagram sources**
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)

**Section sources**
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)
- [SearchKeyRouterTests.swift:1-188](file://Tests/KanameCoreTests/SearchKeyRouterTests.swift#L1-L188)

### SearchPlacement and SearchPaletteWidth
`SearchPlacement` describes overlay placement with three options: cover the front window, fill the visible screen or sit beside it. Unlike `PanelPlacement`, there is no fixed-size option, because palette width is derived from measured row content rather than user geometry.

`SearchPaletteWidth` computes a width from percentile row widths and clamps it between a twenty-character minimum and sixty-character maximum. It uses:

- List and row padding.
- Title spacing gap.
- Spacer minimum spring width.
- Fixed shortcut key column width.
- Ninety-percentile row width.
- Settle tolerance to ignore subpoint jitter.

An empty result list returns the widest allowed palette, because a wide palette is more likely to accommodate the next typed character. Width changes below the settle tolerance are rejected so hovering and frequent typing do not move the window on every frame.

**Section sources**
- [SearchPlacement.swift:1-38](file://Kaname/Core/Pure/SearchPlacement.swift#L1-L38)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)

### PagingKeyPlan
`PagingKeyPlan` maps a key to a paging step or `nil`. It is character-first, so the active IME layout wins over synthetic physical key codes. Full-width CJK punctuation is folded back to ASCII, and Shift is tolerated because a punctuation symbol may require it. Combinations involving ⌃, ⌥ or ⌘ remain shortcut layers and never page.

Four independent paging pairs expose previous and next. Both the event tap swallow list and the panel router consult this planner, which makes it impossible for the typed-page character and the swallowed character to drift apart.

**Section sources**
- [PagingKeyPlan.swift:1-137](file://Kaname/Core/Pure/PagingKeyPlan.swift#L1-L137)

### CatalogQuery and CatalogCoordinator integration
`CatalogQuery` carries language, built-in inclusion, Apple-menu inclusion and a force flag. Construction copies the relevant settings snapshot, so callers can mutate only the fields that differ.

`CatalogCoordinator.reload` builds a default `CatalogQuery`, optionally forces a rescan, runs the background load, drops stale generations, preserves previous catalog content under `preserveOnEmpty`, then updates catalog size, build-in usage, scan duration, scan state and conflict data. It clears the search corpus and filter corpus, republishes input state and finally calls `refreshSearch` so the palette picks up the new catalog.

`loadScopedCatalog(for:)` is the palette-specific variant: it starts from settings but disables built-in catalog inclusion, because a scope is about one application’s own commands.

**Section sources**
- [CatalogQuery.swift:1-16](file://Kaname/Core/Pure/CatalogQuery.swift#L1-L16)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)

### ComboQuery and ComboLookup
`ComboQuery.chord(from:)` normalises glyph notation and `+` into spaces, recognises modifier words, skips literal “arrow”, and requires exactly one key plus at least one modifier. Without those constraints, “safari” would no longer behave as text search and “cmd safari” would incorrectly become a chord.

Accepted spellings include “cmd shift 4”, “cmd+shift+4”, “⌘⇧4” and key aliases such as “escape” or “delete”. Ambiguous spelling is deliberately refused rather than guessed.

`ComboLookup.answer(forQuery:in:)` returns:

- `free(chord)` when no binding claims it.
- `claimed(chord, owners:)` when one or more bindings claim it.
- `nil` when the input is not a valid combo expression, letting ordinary search continue normally.

Ownership is deduplicated by binding identifier and grouped on the chord’s cache key so the lookup agrees with `ConflictDetector`.

**Example query walk-through**

Query: “cmd shift 4”

1. Glyph/pluses normalise to lowercase tokens “cmd”, “shift” and “4”.
2. Tokens are parsed as two modifiers and one key.
3. A `KeyChord` combo is produced.
4. Owner lookup filters items whose chord cache key matches and deduplicates by `id`.
5. A single owner yields `claimed`, with `[BindingItem(title: "Screenshot", ...)]`; none yields `free`.
6. `ComboLookup.Answer.items` is empty for `free` and contains the deduplicated owners for `claimed`.
7. The palette uses `comboAnswer` rather than treating the entry as an ordinary ranked row.

**Section sources**
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [ComboLookupTests.swift:1-206](file://Tests/KanameCoreTests/ComboLookupTests.swift#L1-L206)

### AutomationAction and its public surface
The enum declares nine parameterless actions. Each has a `scriptCommandName` mapping used by Cocoa scripting, and `allCases` enables reverse lookup by command name. No action executes arbitrary menus, writes settings, exports files or deletes data, because neither the URL scheme nor AppleScript provides authentication.

`AutomationURL` validates host, path, userinfo, password and port before interpreting the command. Length is bounded to 256 characters. Supported hosts and paths include panel, toggle-panel, search, toggle-surface, close, settings, settings/conflicts, permissions and about. Everything else returns `nil`, and the calling layer logs the refusal.

`KanameAutomationCommand.performDefaultImplementation()` reads `commandDescription.commandName`, finds the matching `AutomationAction`, warns if unknown and invokes `AutomationRouter.perform(_:engine:openAbout:)` on the MainActor. `AutomationRouter` forwards each case to one `ShortcutEngine` method.

```mermaid
flowchart TD
    Client["Shell / Automator / URL"]
    Sdef["Kaname.sdef"]
    Command["KanameAutomationCommand"]
    Lookup["AutomationAction(scriptCommandName:)"]
    Router["AutomationRouter.perform(action:)"]
    Engine["ShortcutEngine methods"]

    Client --> Sdef
    Sdef --> Command
    Command --> Lookup
    Lookup -->|found| Router
    Lookup -->|nil| Reject["Warning log"]
    Router --> Engine
```

**Diagram sources**
- [Kaname.sdef:1-56](file://Kaname/Kaname.sdef#L1-L56)
- [AutomationAction.swift:1-117](file://Kaname/Core/Pure/AutomationAction.swift#L1-L117)
- [AutomationSupport.swift:1-71](file://Kaname/App/AutomationSupport.swift#L1-L71)

| sdef command | `AutomationAction` | Engine target |
|---|---|---|
| show panel | `showPanel` | Activate hint panel for frontmost |
| toggle panel | `togglePanel` | Toggle pinned hint panel |
| show search | `showSearch` | Open search session |
| toggle surface | `toggleSurface` | Swap between hint panel and search palette |
| close surfaces | `closeSurfaces` | Close both surfaces |
| show settings | `showSettings` | Open Settings window |
| show conflicts | `showConflicts` | Open Settings Conflicts page |
| show permissions | `showPermissions` | Open Permissions window |
| show about | `showAbout` | Present About panel via closure |

**Section sources**
- [Kaname.sdef:1-56](file://Kaname/Kaname.sdef#L1-L56)
- [AutomationAction.swift:1-117](file://Kaname/Core/Pure/AutomationAction.swift#L1-L117)
- [AutomationSupport.swift:1-71](file://Kaname/App/AutomationSupport.swift#L1-L71)

### MarkdownExporter
`MarkdownExporter.render(appName:items:style:language:generatedAt:timeZone:)` produces a Markdown sheet suitable for the palette’s export flow. Its steps are:

1. Format `generatedAt` using the supplied time zone.
2. Write header, generated timestamp, count and blank line.
3. Bucket items by display group, falling back to the localized system group.
4. Emit a Markdown heading for each bucket in encountered order.
5. Write a Shortcut–Action table.
6. Render either the formatted chord, the no-shortcut placeholder for press-only entries, or a dash-safe escaped form when pipes are present.
7. Mark disabled items as unavailable.
8. Append footer and attribution.

The function escapes pipe characters in both key and title so the generated Markdown does not break table parsing.

**Section sources**
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)

## Dependency Analysis
The following diagram shows how the search-domain modules relate. Pure value types depend only on Foundation and `KanameCore` enums such as `BindingItem` and `ModifierSet`. The engine depends on both the index and the public surface types.

```mermaid
graph LR
    CatalogQuery --> CatalogCoordinator
    CatalogCoordinator --> SearchIndex
    CatalogCoordinator --> SearchSession
    SearchSession --> SearchSnapshot
    SearchSession --> SearchSortOrder
    SearchSession --> SearchPlacement
    SearchSession --> SearchPaletteWidth
    SearchSession --> PagingKeyPlan
    SearchSession --> ComboLookup
    SearchSnapshot --> ComboLookup
    SearchKeyRouter --> SearchSession
    AutomationSupport --> AutomationAction
    AutomationSupport --> SearchSession
```

**Diagram sources**
- [CatalogQuery.swift:1-16](file://Kaname/Core/Pure/CatalogQuery.swift#L1-L16)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [SearchSession.swift:1-200](file://Kaname/Core/Engine/SearchSession.swift#L1-L200)
- [SearchSortOrder.swift:1-46](file://Kaname/Core/Pure/SearchSortOrder.swift#L1-L46)
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)

The main risk in this graph is the dependency from engine components onto pure value types. Because those types have no UI or thread isolation requirements, changing one side requires fewer behavioural tests when contracts stay narrow. Indirect coupling enters through the shared `BindingItem` model, which carries menu group, chord, source and enabled state used by index, conflict detection, rendering and export.

**Section sources**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)

## Performance Considerations
| Concern | Design choice | Impact |
|---|---|---|
| Token splitting | Lowercase once, replace `+` with space, split whitespace | Avoids per-haystack tokenisation |
| Token matching | Alias set, key-token set and haystack loops return on first hit | Stops scanning a document after the first successful haystack |
| Rank computation | One integer per token sum | Avoids floating-point comparisons |
| Top-k retrieval | Bounded insertion with binary search | Keeps memory near `limit` and avoids full `localizedCaseInsensitiveCompare` sort per keystroke |
| Stable ordering | Score, localized title comparison, then id | Prevents deterministic swaps caused by unstable sort |
| Scope cost | Scoped scans use `includeBuiltIn = false` | Reduces scanner fanout for a single-app query |
| Width stability | Percentile plus settle tolerance | Avoids unnecessary window resizing |
| Automation bounds | URL length cap and rejected userinfo/port | Keeps logging finite and blocks spoofed authority |
| Corpus rebuild | Full rebuild on catalog update | Keeps index and query semantics equivalent; rebuild point centralised |

[No sources needed since this section aggregates documented performance characteristics]

## Troubleshooting Guide

**Search matches nothing unexpectedly**
- Confirm the query is not empty but contains only tokens that fail `contains(token:in:)`.
- Check whether the token came from `modifierAlias` or requires an exact `keyTokens` match.
- Inspect whether the item actually has the expected chord, title, group levels or modifier set in its stored haystacks.
- Compare with `matchingItems(for:)`: if that returns rows but `search` does not, the problem is in the score accumulation or `fuzzy` distance calculation.

**Combo query returns unexpected results**
- Verify the string parses as a combo: it must contain at least one modifier and exactly one key.
- “cmd safari” is intentionally treated as text, not a chord.
- Use `ComboQuery.chord(from:)` directly to inspect whether parsing succeeded.
- Remember `ComboLookup` deduplicates by binding id, so passing overlapping lists still yields a unique owner.

**Search palette does not reopen after closing**
- `hideSearch` cancels the search and resize tasks, sets `isVisible = false` and schedules cursor return.
- Ensure the presenter call that closes the search pair is not cancelled earlier.
- Opening again calls `beginNewSession`, which resets query, results, scope and load state.

**Scope appears stuck in loading**
- `SearchScopePlan.switched` keeps `loadState = .idle` unless the selected app is running.
- If a scan finished, `SearchScopePlan.loadState(for:)` maps only `.permissionDenied` away from `.ready`; all other `ScanState` values resolve to ready.
- `CatalogCoordinator.clearLoadingState` must be called on every early-return path; otherwise the spinner and scanning flags stay true.

**Keystrokes type instead of navigating**
- Arrows carry modifiers other than the sole control flag, or Tab still has focus: both route to `passThrough`.
- Only bare vertical navigation, Emacs vertical combination and Esc currently move selection or close the palette.
- Bare `/` only returns to the panel when the query is empty and modifiers are absent.

**Automation command silently ignored**
- The sdef verb name must exactly match `AutomationAction.scriptCommandName`.
- URLs exceeding 256 characters, or containing userinfo, password or port, reject before reaching the switch.
- Unimplemented verbs cause a warning log through `Diag.warning` rather than executing the default action.

**Exported Markdown has broken tables**
- Pipe characters in shortcut labels or titles are escaped by the exporter.
- Press-only commands render as dashes or the no-shortcut placeholder, depending on whether `chord` is empty.
- Disabled rows gain the `_unavailable_` suffix.

**Section sources**
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)
- [AutomationAction.swift:1-117](file://Kaname/Core/Pure/AutomationAction.swift#L1-L117)
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)

## Conclusion
The search domain isolates query semantics behind pure types. A typed expression becomes tokens, applies consistent prefix/substring/subsequence and modifier tests, sums token contributions and selects top-k candidates without fully sorting. `SearchScopePlan` separates the pure scope transition from engine-owned images and process handles, so a running versus stopped app always produces predictable idle or loading state. `SearchSnapshot` is the single view-facing record, `SearchKeyRouter` defines the interaction contract, and `AutomationAction` shares one closed verb set between AppleScript and `kaname://`. Together these types make every visible search result traceable from catalogue ingestion through scoring, scoping, limits and presentation.