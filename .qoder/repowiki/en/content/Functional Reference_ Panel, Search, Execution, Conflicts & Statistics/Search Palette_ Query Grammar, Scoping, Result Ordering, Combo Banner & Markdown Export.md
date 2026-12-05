# Search Palette: Query Grammar, Scoping, Result Ordering, Combo Banner & Markdown Export

<cite>
**Referenced Files in This Document**
- [CatalogQuery.swift](file://Kaname/Core/Pure/CatalogQuery.swift)
- [SearchIndex.swift](file://Kaname/Core/Pure/SearchIndex.swift)
- [SearchScopePlan.swift](file://Kaname/Core/Pure/SearchScopePlan.swift)
- [SearchSortOrder.swift](file://Kaname/Core/Pure/SearchSortOrder.swift)
- [SearchSnapshot.swift](file://Kaname/Core/Pure/SearchSnapshot.swift)
- [SearchKeyRouter.swift](file://Kaname/Core/Pure/SearchKeyRouter.swift)
- [SearchPlacement.swift](file://Kaname/Core/Pure/SearchPlacement.swift)
- [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift)
- [MarkdownExporter.swift](file://Kaname/Core/Pure/MarkdownExporter.swift)
- [SearchResultLimits.swift](file://Kaname/Core/Pure/SearchResultLimits.swift)
- [SearchPaletteWidth.swift](file://Kaname/Core/Pure/SearchPaletteWidth.swift)
- [SearchSession.swift](file://Kaname/Core/Engine/SearchSession.swift)
- [OverlayView.swift](file://Kaname/UI/Overlay/OverlayView.swift)
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [OverlayPlacement.swift](file://Kaname/Core/Pure/OverlayPlacement.swift)
- [HeaderLayout.swift](file://Kaname/Core/Pure/HeaderLayout.swift)
- [SearchCorpusMatchTests.swift](file://Tests/KanameCoreTests/SearchCorpusMatchTests.swift)
- [MarkdownExporterTests.swift](file://Tests/KanameCoreTests/MarkdownExporterTests.swift)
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

The search palette is the cross-app searchable surface used to locate application commands, system shortcuts, and tool actions without navigating menus. A query typed into the field is parsed into tokens, matched against a prebuilt corpus of command titles, keyboard chords, modifier names, menu-group levels, metadata haystacks, and Chinese pinyin forms, then ordered by relevance before being capped by shared result limits.

Beyond text searching, the same session also supports shortcut-oriented input: when a phrase can be parsed as a key combination — plus or glyphs for ⌘, ⌥, ⇧, or ⌃ — `ComboLookup` answers directly rather than producing an ordinary card list. The user can narrow the palette to one app through `SearchScopePlan`, choose among three sort strategies with `SearchSortOrder`, control which rows appear through `SearchResultLimits`, and place the window with `SearchPlacement`. Window width no longer follows a fixed value or the query length; it is derived from the ninety-first percentile of measured result-row widths, held between a twenty-character and a sixty-character search-field budget, and resized only after the visible results settle so the window does not move while the user types.

This document traces every rule back to its pure model so that the grammar, scoping, ranking, banner selection, and export contract are testable separately from AppKit rendering.

## Project Structure

The relevant pieces live in Kaname's pure core layer under `Core/Pure`, with UI glue outside the models and engine scheduling in `Core/Engine`:

| Responsibility | Primary file | Supporting files |
|---|---|---|
| Query loading | [`CatalogQuery.swift`](file://Kaname/Core/Pure/CatalogQuery.swift) | — |
| Tokenization, matching, scoring | [`SearchIndex.swift`](file://Kaname/Core/Pure/SearchIndex.swift) | `Pinyin`, `ModifierSet`, `KeyFormatter` |
| Session lifecycle and ranking composition | [`SearchSession.swift`](file://Kaname/Core/Engine/SearchSession.swift) | `CatalogCoordinator`, `RowRunner` |
| Scope lifecycle and load state | [`SearchScopePlan.swift`](file://Kaname/Core/Pure/SearchScopePlan.swift) | [`SearchSnapshot.swift`](file://Kaname/Core/Pure/SearchSnapshot.swift), `ScanState` |
| Sort override strategy | [`SearchSortOrder.swift`](file://Kaname/Core/Pure/SearchSortOrder.swift) | `PanelSortOrder` |
| Session value and identity | [`SearchSnapshot.swift`](file://Kaname/Core/Pure/SearchSnapshot.swift) | `ComboLookup.Answer`, `SearchLoadState` |
| Navigation dispatch | [`SearchKeyRouter.swift`](file://Kaname/Core/Pure/SearchKeyRouter.swift) | `NavigationKey`, `KeyCode` |
| Window placement | [`SearchPlacement.swift`](file://Kaname/Core/Pure/SearchPlacement.swift), [`OverlayPlacement.swift`](file://Kaname/Core/Pure/OverlayPlacement.swift) | `HeaderLayout` |
| Unique combo resolution | [`ComboLookup.swift`](file://Kaname/Core/Pure/ComboLookup.swift) | `KeyChord`, `BindingItem` |
| Markdown export | [`MarkdownExporter.swift`](file://Kaname/Core/Pure/MarkdownExporter.swift) | `KeyFormatter` |
| Row capping and title truncation | [`SearchResultLimits.swift`](file://Kaname/Core/Pure/SearchResultLimits.swift) | `DescriptionCleaner` |
| Width budgeting | [`SearchPaletteWidth.swift`](file://Kaname/Core/Pure/SearchPaletteWidth.swift) | `MarqueeText`, `HeaderLayout` |
| Presentation layout and controls | [`OverlayView.swift`](file://Kaname/UI/Overlay/OverlayView.swift) | `OverlayHeaderView`, `OverlaySearchContentView` |
| Public configuration keys and defaults | [`AppSettingsModel.swift`](file://Kaname/Core/Pure/AppSettingsModel.swift) | `SettingsStore`, `SettingsMigrator` |

```mermaid
graph TB
    CatalogLoader["CatalogLoader<br/>loads bindings"] --> Index["SearchCorpus / SearchIndex<br/>precomputes corpus"]
    Index --> QueryParser["Query tokenizer<br/>+ replaced by spaces"]
    QueryParser --> MatchTest["matches(token:document:)<br/>must-match-all"]
    MatchTest --> Score["score(token:document:)"]
    Score --> Ranked["Bounded insertion<br/>per token AND sum"]
    Ranked --> Favorites["Favorites pinned<br/>by UsageStore.isFavorite"]
    Favorites --> ComboCheck["ComboLookup.answer(forQuery:in:)"]
    ComboCheck --> Banner{"Unique owner?"}
    Banner -->|Yes| DirectAnswer["Session comboAnswer"]
    Banner -->|No| Cards["Cards after SearchResultLimits.cappedPerGroup"]
    Cards --> Sort["SearchSortOrder.panelOrder<br/>or correlation ranking"]
    Sort --> Width["SearchPaletteWidth.width<br/>and settled(_:current:)"]
    Width --> Placement["SearchPlacement<br/>OverlayPlacement.searchSize"]
    Placement --> Resize["scheduleSearchResize<br/>debounce 280 ms"]
```

**Diagram sources**
- [SearchIndex.swift:1-200](file://Kaname/Core/Pure/SearchIndex.swift#L1-L200)
- [SearchSession.swift:380-432](file://Kaname/Core/Engine/SearchSession.swift#L380-L432)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)
- [SearchSortOrder.swift:1-46](file://Kaname/Core/Pure/SearchSortOrder.swift#L1-L46)
- [SearchResultLimits.swift:1-53](file://Kaname/Core/Pure/SearchResultLimits.swift#L1-L53)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [SearchSession.swift:309-323](file://Kaname/Core/Engine/SearchSession.swift#L309-L323)

**Section sources**
- [SearchIndex.swift:1-200](file://Kaname/Core/Pure/SearchIndex.swift#L1-L200)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)
- [SearchPlacement.swift:1-38](file://Kaname/Core/Pure/SearchPlacement.swift#L1-L38)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [SearchSession.swift:309-323](file://Kaname/Core/Engine/SearchSession.swift#L309-L323)

## Core Components

### CatalogQuery

`CatalogQuery` is the four-knob request passed to `CatalogLoader.load`: language, whether built-in commands are included, whether Apple menus are scanned, and whether scanning should bypass caches. Its purpose is not full-text searching; it selects what the catalogue must produce. Because several callers want "this application's own cached commands," they build a snapshot-based query and change only the differing field.

| Field | Purpose | Persistence |
|---|---|---|
| `language` | Localised labels and pinyin behaviour for the source catalogue | `AppSettingsSnapshot.language` |
| `includeBuiltIn` | Adds the app's built-in catalogue | `AppSettingsSnapshot.includeBuiltInCatalog` |
| `showAppleMenu` | Includes macOS top-level menus | `AppSettingsSnapshot.showAppleMenu` |
| `force` | Bypasses cache for this load | Always `false`; transient on the struct |

The default value constructed from `AppSettingsSnapshot` sets `force = false`. The struct conforms to `Equatable` and `Sendable`, so it can be compared and shared across concurrency boundaries without rebuilding identical loads.

**Section sources**
- [CatalogQuery.swift:1-16](file://Kaname/Core/Pure/CatalogQuery.swift#L1-L16)

### SearchIndex and SearchCorpus

The corpus is built once per catalogue from `BindingItem` values. Each document holds:

- The binding itself.
- Title haystacks: lowercased title, all pinyin-derived forms, and English word-initial letters.
- General haystacks: rendered chord, joined step keys, and joined modifier word + symbol forms.
- Group levels, nearest ancestor first, each kept separate.
- Modifier set, key-token set, and item reference.

Two entry paths exist because the search surface and the hint panel have different ordering needs:

1. `search(_:limit:)` ranks by relevance using bounded insertion. It keeps exactly the best candidates up to `limit`, avoiding a full array sort so each keystroke does not pay `O(n log n)` over expensive localised comparisons.
2. `matchingItems(for:)` returns survival-only results in original corpus order. This is deliberately weight-free and is pinned by tests to select exactly the rows scored by `search`, even though their ordering differs.

A negative limit short-circuits to no results instead of letting `prefix(_:)` trap. An empty token list means "no filter" and returns at most `limit` documents.

**Section sources**
- [SearchIndex.swift:1-200](file://Kaname/Core/Pure/SearchIndex.swift#L1-L200)
- [SearchCorpusMatchTests.swift:1-136](file://Tests/KanameCoreTests/SearchCorpusMatchTests.swift#L1-L136)

### SearchScopePlan

A scope switch begins from a pure `SearchSnapshot` and returns a new `SearchSnapshot`. When the chosen app ID is `nil`, the palette falls back to the frontmost app. When the app ID exists but the process is not running, the palette stays idle — mirroring the earlier engine guard rather than beginning an infinite reload.

| Field | Before switching | After a running-scoped scan |
|---|---|---|
| `scopeAppID` | Previous app or `nil` | Selected app ID or `nil` |
| `scopeName` | Empty string while loading | Display name after resolution |
| `scopeItems` | Empty array during planning | Full scoped catalogue once loaded |
| `usedBuiltInCatalog` | False initially | Propagated to the finished snapshot |
| `loadState` | `.idle` unless already loading | `.loading`, then `.ready` or `.permissionDenied` |

`loadState(for:)` treats every outcome except permission denial as ready, because an empty scoped result is still an answer.

**Section sources**
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)

### SearchSortOrder

Three strategies exist. Relevance is the default and the behaviour retained from earlier builds, so existing settings do not require migration. Unknown values also decode as `byRelevance` instead of failing the whole settings file.

| Case | Behaviour | Delegation |
|---|---|---|
| `byRelevance` | Composite score first, then title, then item ID | No panel delegation |
| `byModifier` | Reference-card ordering by shortcut, ⌘ first | `PanelSortOrder.byModifier` |
| `byMenuGroup` | Every top-level menu remains together in menu-bar order | `PanelSortOrder.byMenuGroup` |

Only non-relevance strategies delegate to a panel sort. This ensures there is exactly one decision point about how "modifier order" and "menu group order" compare, rather than each view re-implementing the rule.

**Section sources**
- [SearchSortOrder.swift:1-46](file://Kaname/Core/Pure/SearchSortOrder.swift#L1-L46)

### SearchSnapshot

`SearchSnapshot` is the single value describing one palette session. It owns the query, result list, selection index, scroll request token, visibility flag, direct combo answer, app scope fields, scoped items, load state, and built-in usage. Engine-side handles — the scoped app's icon, process identifier, AX catalog, and click target — stay out of it.

`beginNewSession()` resets everything except leaving the scroll request incremented through `&+= 1`, giving it another chance to keep the selected row visible. The deliberate exclusion of lingering state is documented in the implementation: the previous open's query, results, selection, scroll request, combo answer, scope, and load state must not survive into the next open.

Stability comes from `ranksBefore` using score, then case-insensitive localized title comparison, then item ID. Because IDs are the final tiebreaker, two tied rows cannot swap positions between keystrokes.

**Section sources**
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)
- [SearchIndex.swift:1-200](file://Kaname/Core/Pure/SearchIndex.swift#L1-L200)

### SearchKeyRouter

`SearchKeyRouter.action` decides between four actions without touching AppKit:

| Condition | Action |
|---|---|
| Empty query and bare slash | Return to panel |
| Directional arrow mapped by `NavigationKey` | Move selection by delta |
| Left/right direction | Pass through to editor |
| Escape | Close |
| Down arrow under other modifiers | Move selection down |
| Up arrow under other modifiers | Move selection up |
| Default | Pass through to editor |

Tab is not intercepted while the search box is focused, because Tab is the system focus-traversal key there. A surface without a text field — the panel — remains responsible for changing surfaces with Tab. Bare arrows move the selection; left/right movement still passes through because moving caret inside a single-line field is not handled here.

**Section sources**
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)

### SearchPlacement and OverlayPlacement

`SearchPlacement` has exactly three cases. There is no `fixedSize` because the palette's width is decided by its contents; a stored preference would override that choice rather than refine it.

| Case | Width | Placement rule |
|---|---|---|
| `coverWindow` | Rows decide content width; clamped by visible frame | Centred on front window, height at least window height |
| `fillScreen` | Whole visible screen width | Fills screen below safe area |
| `besideWindow` | Rows decide content width | Right of window, then left, then below |

Unknown values decode to `coverWindow` instead of losing the entire persisted payload. `OverlayPlacement.searchSize` applies the case, `OverlayPlacement.searchFrame` computes origin, and `containedFrame` trims off-screen placement while preserving relative sizing.

**Section sources**
- [SearchPlacement.swift:1-38](file://Kaname/Core/Pure/SearchPlacement.swift#L1-L38)
- [OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)

### ComboLookup

`ComboQuery.chord(from:)` normalises glyphs and `+` to spaces, then scans tokens: modifiers accumulate, while at most one key may remain. Any token that is neither a recognised modifier nor an acceptable key causes parsing to fail, so bare words such as "safari" stay text searches. After parsing, there must be exactly one key and at least one modifier; otherwise the phrase is not a combo.

`ComboLookup.owners(of:in:)` matches on `KeyChord.cacheKey` and deduplicates by `BindingItem.id`. The deduplicated result is passed to `ComboLookup.answer(for:in:)`, which produces either `.free` (nothing claims it) or `.claimed` (one or more owners).

The important distinction is that a single owner is not a conflict — the conflict list only shows combinations claimed by two or more sources. Therefore, when a unique owning combination is found, the palette displays it directly through `Session.comboAnswer` rather than showing a normal result card.

**Section sources**
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)

### MarkdownExporter

Export starts from the current scoped result list and renders one Markdown table per display group. Groups with an empty `displayGroup` fall back to a localized "system" heading. The shortcut column uses the no-shortcut placeholder when the binding has no chord, and disabled items receive the `_unavailable_` marker. Pipe characters in titles and shortcut strings are escaped, and the output ends with a document separator and attribution line.

The public signature accepts application name, bound items, key formatter style, language, generation timestamp, and time zone. The round-trip contract verified by tests includes the app heading, both group headings, correctly escaped special characters in titles, and the unavailable marker for disabled items.

**Section sources**
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)
- [MarkdownExporterTests.swift:1-24](file://Tests/KanameCoreTests/MarkdownExporterTests.swift#L1-L24)

### SearchResultLimits

Two caps are applied:

| Cap | Applied where | Effect |
|---|---|---|
| `maxItemsPerPage` per group | In `cappedPerGroup(results:maxItemsPerPage:)` | At most N rows per `displayGroup`, keeping the highest-ranked group prefix |
| `maxDescriptionLength` | In `title(for:item:namedBy:maxDescriptionLength:)` | Truncates displayed title unless the item is named only by its chord |

Both values come from shared configuration read by the hint panel and the palette, because both are large lists whose rows should feel consistent. Group capping is applied after ranking and selection, so the selected row cannot jump to a later group simply because an earlier group filled its quota. An empty `displayGroup` is treated like any other group rather than escaping the cap.

**Section sources**
- [SearchResultLimits.swift:1-53](file://Kaname/Core/Pure/SearchResultLimits.swift#L1-L53)

### SearchPaletteWidth

The palette no longer uses a constant 1000-point window. Instead, it measures every row's natural width and takes the 90th percentile, then clamps to the search field's twenty-to-sixty-character budget. One outlier row widens the marquee target instead of pinning every short card.

The candidate width is compared with the current window width using a 12-point settle tolerance, so typing a character whose percentile does not cross the threshold avoids visibly shaking the window. An empty row-width list returns maximum width, since the currently visible empty list usually means the user is still typing.

| Constant | Meaning |
|---|---|
| `minimum` | Twenty characters in the search field |
| `maximum` | Sixty characters in the search field |
| `percentile` | 0.9 — longest tenth ignored for layout |
| `settleTolerance` | 12 points below which the width stays unchanged |
| `keyColumn` | Fixed 116-point shortcut column |
| `listInset` | 12 points horizontal padding for the list |
| `rowInset` | 12 points horizontal padding per row |
| `titleGap` | 12 points spacing around text blocks |
| `spacerMinimum` | 8-point minimum spring width |

**Section sources**
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)

## Architecture Overview

```mermaid
classDiagram
    class CatalogQuery {
        +AppLanguage language
        +Bool includeBuiltIn
        +Bool showAppleMenu
        +Bool force
        +init(settings)
    }

    class SearchSnapshot {
        +String query
        +[BindingItem] results
        +Int selection
        +Int scrollRequest
        +Bool isVisible
        +ComboLookup.Answer comboAnswer
        +String? scopeAppID
        +String scopeName
        +[BindingItem] scopeItems
        +SearchLoadState loadState
        +Bool usedBuiltInCatalog
        +beginNewSession()
        +isEmpty Bool
    }

    class SearchCorpus {
        +[Document] documents
        +search(query, limit) [BindingItem]
        +matchingItems(for) [BindingItem]
        -score(tokens, document) Int?
        -tokens(in) [String]
        -matches(token, document) Bool
        -fuzzy(token, in) Int?
        -modifierAlias(token) ModifierSet?
        -latinInitials(of) String
    }

    class ComboLookup {
        +answer(forQuery, in) Answer?
        +owners(of, in) [BindingItem]
    }

    class SearchScopePlan {
        +switched(search, appID, name, isRunning) SearchSnapshot
        +loadState(for) SearchLoadState
    }

    class SearchSortOrder {
        +byRelevance
        +byModifier
        +byMenuGroup
        +panelOrder PanelSortOrder?
        +init(from)
    }

    class SearchResultLimits {
        +cappedPerGroup(results, maxItemsPerPage) [BindingItem]
        +title(for, namedBy, maxDescriptionLength) String
    }

    class SearchKeyRouter {
        +action(keyCode, modifiers, isQueryEmpty, characters) SearchKeyAction
    }

    class SearchPlacement {
        +coverWindow
        +fillScreen
        +besideWindow
        +init(from)
    }

    class MarkdownExporter {
        +render(appName, items, style, language, generatedAt, timeZone) String
    }

    class SearchPaletteWidth {
        +width(forRowWidths) Double
        +settled(candidate, current) Double
        +rowWidth(title, subgroup, restricted) Double
        +min, max, percentile, settleTolerance
    }

    class SearchSession {
        +showSearch()
        +toggleSearch()
        +selectSearchResult(index, scrollIntoView)
        +moveSearchSelection(delta)
        +scheduleSearchResize()
    }

    CatalogQuery --> SearchSnapshot : "selects catalogue provenance"
    SearchCorpus --> SearchSnapshot : "fills results and selection"
    ComboLookup --> SearchSnapshot : "populates comboAnswer"
    SearchScopePlan --> SearchSnapshot : "produces new session snapshot"
    SearchSortOrder --> SearchSnapshot : "decides ordering"
    SearchResultLimits --> SearchSnapshot : "applies grouped row limits"
    SearchKeyRouter --> SearchSnapshot : "moves selection"
    SearchPlacement --> SearchSnapshot : "chooses presentation frame"
    MarkdownExporter --> SearchSnapshot : "exports current results"
    SearchPaletteWidth --> SearchSnapshot : "sized results"
    SearchSession --> SearchSnapshot : "drives refresh and resize"
```

**Diagram sources**
- [CatalogQuery.swift:1-16](file://Kaname/Core/Pure/CatalogQuery.swift#L1-L16)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)
- [SearchSortOrder.swift:1-46](file://Kaname/Core/Pure/SearchSortOrder.swift#L1-L46)
- [SearchResultLimits.swift:1-53](file://Kaname/Core/Pure/SearchResultLimits.swift#L1-L53)
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)
- [SearchPlacement.swift:1-38](file://Kaname/Core/Pure/SearchPlacement.swift#L1-L38)
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [SearchSession.swift:309-432](file://Kaname/Core/Engine/SearchSession.swift#L309-L432)

## Detailed Component Analysis

### 1. Query Grammar and Term Combination

#### Space separation and plus normalization

Every term goes through `SearchIndex.tokens(in:)`, which:

1. Lowercases the entire query.
2. Replaces every `+` with a space.
3. Splits on whitespace.
4. Returns the resulting non-empty terms.

Because `+` becomes a space, phrases such as `cmd+opt+x` and `op cm x` describe the same modifier-and-key sequence. Empty substrings produced by repeated whitespace are removed by Swift's `split(whereSeparator:)`.

#### Bare term versus modifier alias pair

Tokenisation does not distinguish bare words from alias pairs. A single lowercase token is tested in this order:

1. `modifierAlias(token)` — does it name a modifier alone?
2. `document.keyTokens.contains(token)` — does it match a literal key name or chord symbol?
3. Title haystack match.
4. Menu-group level match.
5. Remaining haystack match, including chord text and joined modifier words.

The parser distinguishes search terms from combo spelling in `ComboLookup`, not in the general tokenizer. That makes `"cmd t"` pass through as plain text if the modifier rules in `ComboQuery` require an exact, strict combo shape, while the same tokens successfully search the corpus.

| Token form | Search path | Combo path |
|---|---|---|
| `print` | Exact, prefix, substring, subsequence against title/chord/metadata | Not a combo |
| `pri` | Prefix and subsequence match | Not a combo |
| `cmd` | Modifier alias | Alone, no key → not a combo |
| `cmd+t` | Modifiers and key token | Normalised to spaces, then parsed as combo |
| `⌘⇧4` | Glyphs become space-separated words; key/token match | Converted by glyph substitution |
| `safari` | Matches haystack containing "safari" | Not a combo |

#### Must-match-all semantics

`SearchCorpus.score(tokens:document:)` adds one token score and returns `nil` if any token fails. `matchingItems(for:)` wraps the same predicate with `allSatisfy` when multiple tokens are present. The effect is logical AND across tokens.

The matcher is defined in one place and exercised by two implementations:

- Scoring computes weights and sums them.
- Matching computes only boolean truth.

Tests verify that the two sets are identical for multi-term queries and that the match-only path keeps original corpus order rather than applying ranked order.

```mermaid
flowchart TD
    Start(["Incoming query"]) --> Lower["Lowercase"]
    Lower --> Plus["Replace '+' with space"]
    Plus --> Split["Split on whitespace"]
    Split --> Tokens["Token array"]
    Tokens --> Empty{"Empty?"}
    Empty -->|Yes| NoFilter["Return up to limit rows"]
    Empty -->|No| FirstTerm["Apply must-match-all"]
    FirstTerm --> TokenLoop{"For each term"}
    TokenLoop --> Alias{"Is modifier alias?"}
    Alias -->|Yes and present| Accept["Accept"]
    Alias -->|No| KeyToken{"Is key token?"}
    KeyToken -->|Yes| Accept
    KeyToken -->|No| TitleHaystack{"Title match?"}
    TitleHaystack -->|Yes| Accept
    TitleHaystack -->|No| GroupLevel{"Group level match?"}
    GroupLevel -->|Yes| Accept
    GroupLevel -->|No| OtherHaystack{"Other haystack match?"}
    OtherHaystack -->|Yes| Accept
    OtherHaystack -->|No| Reject["Reject document"]
    Accept --> NextTerm{"More tokens?"}
    NextTerm -->|Yes| TokenLoop
    NextTerm -->|No| Rank["Sum token scores"]
    Reject --> End(["End"])
    Rank --> Keep["Keep ranked candidate"]
    Keep --> Limit{"Within limit?"}
    Limit -->|Yes| Insert["Insert into bounded list"]
    Limit -->|No| Discard["Discard worse candidate"]
    Insert --> End
    Discard --> End
```

**Diagram sources**
- [SearchIndex.swift:1-200](file://Kaname/Core/Pure/SearchIndex.swift#L1-L200)
- [SearchIndex.swift:201-296](file://Kaname/Core/Pure/SearchIndex.swift#L201-L296)
- [SearchCorpusMatchTests.swift:1-136](file://Tests/KanameCoreTests/SearchCorpusMatchTests.swift#L1-L136)

**Section sources**
- [SearchIndex.swift:1-200](file://Kaname/Core/Pure/SearchIndex.swift#L1-L200)
- [SearchCorpusMatchTests.swift:1-136](file://Tests/KanameCoreTests/SearchCorpusMatchTests.swift#L1-L136)

### 2. Modifier Aliases and Alias Resolution

Recognised aliases are whole-word, lowercase matches with no glyph handling:

| Alias tokens | Resolved modifier |
|---|---|
| `cmd`, `command`, `cm`, `com`, `⌘` | Command |
| `opt`, `option`, `alt`, `op`, `⌥` | Option |
| `ctrl`, `control`, `ctl`, `ct`, `⌃` | Control |
| `shift`, `sft`, `sh`, `⇧` | Shift |

The documentation comment explicitly notes that these are deliberately not shared with config scanners, because those grammars accept substrings or use key-descriptor semantics rather than whole-word search aliases. Similarly, `ComboQuery.modifier(forWord:)` accepts only `cmd/command`, `opt/option/alt`, `ctrl/control`, and `shift`. This difference is intentional: combo spelling is stricter than search matching.

When a term resolves to a `ModifierSet`, `Score.modifierAlias` contributes a fixed 600-point bonus. A document whose `modifiers` field contains that set matches immediately, before title or haystack checks.

`SearchCorpus.makeDocument` builds the document's `modifiers` field from the first chord step. It also joins human-readable and symbolic modifier words into one haystack, so a query such as "⌘ s" can match the combined modifier record even when the literal symbol is not adjacent to the key.

**Section sources**
- [SearchIndex.swift:1-200](file://Kaname/Core/Pure/SearchIndex.swift#L1-L200)
- [SearchIndex.swift:201-296](file://Kaname/Core/Pure/SearchIndex.swift#L201-L296)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)

### 3. Chinese Pinyin and Pinyin-Initials Matching

Pinyin extraction lives in `Pinyin.forms(of:)`. The function skips non-CJK input early, converts Mandarin Unicode to Latin, then folds case, diacritics, and width. The folded form is split on whitespace and apostrophe, producing syllables. From that sequence it derives three haystacks:

1. All syllables joined — full continuous pinyin.
2. Syllables separated by spaces.
3. First letter of each syllable joined — the pinyin initials form.

These are appended to the title haystack list alongside the original lowercased title and the Latin-first-letter form. None is required to survive filtering.

The pinyin contribution affects **matching first** and **scoring second**. A term that survives as a pinyin substring, prefix, or subsequence is accepted, and its fuzzy score is added into the same pool as the title haystack score. Pinyin does not have a separate rank bucket higher than title or chord score; it participates in whichever haystack category matched. Consequently, a direct Latin-title prefix can outrank a pinyin substring match, because the exact/fixed bonuses in `fuzzy(token:in:)` take priority over position-dependent substring and subsequence deductions.

```mermaid
flowchart TD
    Input["Chinese title"] --> CJKCheck{"Any codepoint > 0x2E80?"}
    CJKCheck -->|No| NoPinyin["Return empty pinyin forms"]
    CJKCheck -->|Yes| ToLatin["Mandarin to Latin"]
    ToLatin --> Fold["Case, diacritic, width fold"]
    Fold --> Split["Split on whitespace and apostrophe"]
    Split --> Forms{"Non-empty syllables?"}
    Forms -->|No| NoPinyin
    Forms -->|Yes| JoinAll["Joined syllables"]
    Forms --> JoinSpace["Space-joined syllables"]
    Forms --> Initials["First letters joined"]
    JoinAll --> Include["Append to title haystacks"]
    JoinSpace --> Include
    Initials --> Include
    Include --> Score["Participate in fuzzy score"]
```

**Diagram sources**
- [SearchIndex.swift:201-296](file://Kaname/Core/Pure/SearchIndex.swift#L201-L296)
- [SearchCorpusMatchTests.swift:1-136](file://Tests/KanameCoreTests/SearchCorpusMatchTests.swift#L1-L136)

**Section sources**
- [SearchIndex.swift:201-296](file://Kaname/Core/Pure/SearchIndex.swift#L201-L296)
- [SearchCorpusMatchTests.swift:1-136](file://Tests/KanameCoreTests/SearchCorpusMatchTests.swift#L1-L136)

### 4. Word-Initials Matching for English Titles

`latinInitials(of:title:)` splits a title on non-alphanumeric characters, discards empty parts, and requires more than one word. If there is only one word, it returns an empty string and therefore contributes nothing. Otherwise, it takes the first letter of each remaining word, joins it, and lowercases the result.

That initial-letter form becomes one of the title haystacks, so a partial query such as `"pri"` can match a title containing "Print". The initial-string path is separate from pinyin initials: the former operates on ASCII alphabetic words in the original title, while the latter originates from Mandarin conversion.

An empty initial string is filtered out when the document is built, so titles with fewer than two alphanumeric-word components never advertise an unreliable single-letter bucket.

**Section sources**
- [SearchIndex.swift:201-296](file://Kaname/Core/Pure/SearchIndex.swift#L201-L296)

### 5. Must-Match-All Semantics and Score Composition

#### Per-token score

For each token, `score(token:document:)` computes the best available source:

| Source | Weight | Notes |
|---|---|---|
| Modifier alias present in document | 600 | Whole-modifier query |
| Literal key token in chord steps | 550 | Highest exact-key reward |
| Title haystack fuzzy match | fuzzy value + 90 | Extra bonus for matching the command name |
| Group level fuzzy match | fuzzy value divided by `2^(level + 1)` | Nearest level is halved; ancestors halve again |
| Other haystack fuzzy match | raw fuzzy value | Chord text, modifier text, etc. |

If no haystack matches, the token returns `nil`, and `score(tokens:document:)` cancels the whole document. This is the mathematical expression of must-match-all: every token must find at least one haystack.

The menu-path levels are intentionally discounted. A leaf name is what the user intends to reach; an ancestor only states location. Even the nearest menu level receives half its haystack score, and farther ancestors receive progressively smaller values. This preserves the intended contract that a title or chord match outranks a purely locational match.

Fuzzy scoring within each haystack:

| Match type | Base value |
|---|---|
| Exact equality | 2000 |
| Prefix | 1500 |
| Substring | 1200 − min(offset, 200) |
| Subsequence | max(50, 600 − gaps × 4) |

A substring closer to the start of the haystack scores higher than one deeper in the string. Gaps reduce the subsequence score, with a floor at 50.

#### Total order beyond score

`ranksBefore(lhs:rhs:)` orders by descending score, then ascending localized-case-insensitive title, then ascending item ID. The ID is the final discriminator so that the order is stable across rebuilds. Because `search` uses a bounded binary-insertion buffer rather than sorting the full hit list, every candidate inserted along the way needs a deterministic total order.

| Component | Priority |
|---|---|
| Exact modifier alias | Highest |
| Exact literal key token | Very high |
| Exact/fixed prefix title match | High |
| Substring/subsequence haystack match | Lower |
| Menu path match | Discounted further |

**Section sources**
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)

### 6. App Scoping Banner via SearchScopePlan

Selecting an app in the palette asks `SearchScopePlan.switched(_:appID:name:isRunning:)` to produce the next `SearchSnapshot`. The returned snapshot:

- Sets `scopeAppID` to the chosen ID or `nil`.
- Clears `scopeName` and `scopeItems`.
- Resets `usedBuiltInCatalog`.
- Leaves the state `.idle` when the target app is unknown or not running.
- Sets `scopeName` and `.loading` when the app is running and available.

The critical performance property is that this transition does not rebuild the whole catalogue itself. `SearchScopePlan` is pure state; the surrounding engine schedules the new scan and publishes the finished result. Until the scanner completes, `scopeItems` remains empty and `loadState` indicates progress rather than a finished list. Once the scan finishes, `SearchScopePlan.loadState(for:)` maps `ScanState.permissionDenied` to `.permissionDenied` and every other outcome to `.ready`, including an empty result.

Because `SearchScopePlan` operates on `SearchSnapshot` without holding AX windows, icons, or process references, the heavy AppKit side of scanning can run concurrently while the palette transitions to a clearly documented loading state.

```mermaid
sequenceDiagram
    participant User as "User"
    participant Plan as "SearchScopePlan"
    participant Engine as "SearchEngine"
    participant Catalog as "CatalogLoader"
    participant Index as "SearchCorpus"
    participant View as "Search Palette"

    User->>Plan: "selected app id/name/running"
    Plan->>View: "next Snapshot with loading state"
    Note over View: "scopeItems cleared, scopeName updated"
    Engine->>Catalog: "load scoped CatalogQuery"
    Catalog-->>Engine: "scoped BindingItem sequence"
    Engine->>Index: "build or reuse corpus"
    Index-->>View: "results + selection"
    View-->>User: "ready list for narrowed scope"
```

**Diagram sources**
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)

**Section sources**
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)
- [CatalogQuery.swift:1-16](file://Kaname/Core/Pure/CatalogQuery.swift#L1-L16)

### 7. Result Card Ordering and Stable Identity

`SearchCorpus.search` implements a bounded top-N insertion algorithm:

1. Allocate a buffer sized up to `limit`.
2. For each document, compute the score.
3. Skip the document if it cannot outrank the current worst candidate.
4. Binary-search for its correct position.
5. Insert.
6. Remove the last candidate when the buffer exceeds `limit`.

The complexity is roughly O(N · log L), where N is the number of documents and L is the result limit, instead of O(N log N) over every matching row. More importantly, it avoids repeatedly invoking `localizedCaseInsensitiveCompare` on thousands of rows.

Identity stability depends on `ranksBefore`. Two rows with equal scores and equal localized titles are distinguished by item ID. Tests assert this property explicitly: matching rows that differ in order must still produce the same stable result set across keystrokes, even though matching order and score order are intentionally different concepts.

The engine composes this ranking into the palette's final ordering in `SearchSession.refreshSearch`: favourite pinning runs first, then `state.settings.searchOrder.panelOrder` reorders the pinned list when an override is active, then favourites are pinned again so a favourite stays on top regardless of the chosen strategy. Only `byModifier` and `byMenuGroup` apply here — `byRelevance` is `nil` and leaves correlation ranking untouched. The per-group cap runs last, so the selected row cannot escape its group merely because an earlier group exceeded the limit.

```mermaid
stateDiagram-v2
    [*] --> Typing
    Typing --> ComputeTokens : "query changed"
    ComputeTokens --> EmptyFilter : "no tokens"
    ComputeTokens --> MustMatchAll : "one or more tokens"
    EmptyFilter --> CandidateBuffer : "return documents.prefix(limit)"
    MustMatchAll --> CandidateBuffer : "AND-summed scores"
    CandidateBuffer --> Ordered : "bounded binary insertion"
    Ordered --> FavoritePin : "pin favourites first"
    FavoritePin --> Override : "apply SearchSortOrder.panelOrder"
    Override --> FavoritePin2 : "re-pin favourites"
    FavoritePin2 --> Limited : "remove worse candidates"
    Limited --> Completed : "result array"
    Completed --> Typing : "user types"
    Completed --> ComboBanner : "combo resolves uniquely"
    ComboBanner --> Completed : "combo resolved"
```

**Diagram sources**
- [SearchIndex.swift:1-200](file://Kaname/Core/Pure/SearchIndex.swift#L1-L200)
- [SearchSession.swift:393-405](file://Kaname/Core/Engine/SearchSession.swift#L393-L405)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)

**Section sources**
- [SearchIndex.swift:1-200](file://Kaname/Core/Pure/SearchIndex.swift#L1-L200)
- [SearchSession.swift:380-432](file://Kaname/Core/Engine/SearchSession.swift#L380-L432)
- [SearchCorpusMatchTests.swift:1-136](file://Tests/KanameCoreTests/SearchCorpusMatchTests.swift#L1-L136)

### 8. Combo Banner from ComboLookup

`ComboLookup.answer(forQuery:in:)` is the switch between ordinary cards and a direct answer:

1. Parse the query as a `KeyChord`.
2. If parsing fails, return `nil` and treat the input as normal text search.
3. Look up owners by chord cache key.
4. Deduplicate owners by binding ID.
5. Return `.free` if no owner is found, or `.claimed` with all owners if at least one owner exists.

A unique owner is represented by the `.claimed` variant whose owners array has length one. The documentation explains why this appears as a banner: a previously owned-by-one combo returned an empty list, which visually resembled a missing scan. Now a unique owner speaks clearly, while genuine conflicts get a separate conflict experience.

The banner replaces ordinary cards because it already names the action precisely. Showing it as a normal row would reintroduce the ambiguity it was designed to replace.

```mermaid
sequenceDiagram
    participant User as "User"
    participant Router as "SearchKeyRouter"
    participant Lookup as "ComboLookup"
    participant Corpus as "SearchCorpus"
    participant Session as "SearchSnapshot"

    User->>Router: "shortcut-like query"
    Router->>Lookup: "answer(forQuery, in items)"
    Lookup->>Lookup: "parse chord strictly"
    Lookup->>Lookup: "match KeyChord.cacheKey"
    Lookup->>Lookup: "deduplicate by BindingItem.id"
    alt Exactly one owner
        Lookup-->>Session: ".claimed(chord, owners: [owner])"
        Note over Session: "comboAnswer shown as direct answer"
    else Multiple owners
        Lookup-->>Session: ".claimed with many owners"
        Note over Session: "shown as banner listing claimants"
    else Free or not parseable
        Lookup-->>Corpus: "nil, continue text search"
        Note over Corpus: "normal ranked cards"
    end
```

**Diagram sources**
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)

**Section sources**
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)

### 9. Markdown Export Contract

`MarkdownExporter.render` performs a deterministic transformation over the scoped result list:

1. Render the ISO timestamp in the requested time zone.
2. Write a title header including the application name.
3. Write a descriptive line with generation timestamp and item count.
4. Bucket items by `displayGroup`.
5. Preserve first-seen group order.
6. Emit one Markdown section per non-empty bucket.
7. Escape pipe characters in shortcut and title cells.
8. Use the no-shortcut placeholder when a binding has no chord.
9. Mark disabled items with `_unavailable_`.
10. Terminate with a separator and attribution line.

Round-trip verification covers a two-row example spanning two groups:

| Assertion | What it verifies |
|---|---|
| Contains `# Kaname — Demo` | Application name header |
| Contains `## Edit` | Correct localized group heading |
| Contains `## File` | Group ordering and heading format |
| Contains escaped pipe in shortcut cell | Special-character safety |
| Contains escaped pipe in title cell | `Copy \| Paste` escaping |
| Contains `Save As _(unavailable)_` | Disabled-item label |

The persistence contract is the function's full argument list rather than a single exported file format: application name, bound items, formatting style, language, timestamp, and time zone. The test pins both timestamp and time zone so output comparisons remain deterministic.

**Section sources**
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)
- [MarkdownExporterTests.swift:1-24](file://Tests/KanameCoreTests/MarkdownExporterTests.swift#L1-L24)

### 10. Navigation Keys, Result Limits, and Palette Width

#### Navigation

`SearchKeyRouter` provides selection movement, escape-driven close, and bare-slash return to panel. Arrow selection works physically; Emacs-style alternatives work through `NavigationKey.direction`. Left/right arrows pass through, because the palette field is single-line. Tab is preserved for system focus traversal.

#### Result limits

| Setting | Consumer | Default behaviour |
|---|---|---|
| `maxItemsPerPage` | `SearchResultLimits.cappedPerGroup` | One flat capped result array |
| `maxDescriptionLength` | `SearchResultLimits.title` | Shared between panel and palette row titles |

Group capping preserves ranked order within each card and prevents an overfull group from hiding remaining groups. The title accessor prefers the rendered chord for items whose title equals `DescriptionCleaner.placeholder`, so a nameless hotkey is identified by its chord rather than truncated nonsense text. Both values persist through `AppSettingsSnapshot.maxItemsPerPage` (default `24`, range `6…60`) and `AppSettingsSnapshot.maxDescriptionLength` (default `30`, range `8…80`), decoded and encoded as the `maxItemsPerPage` and `maxDescriptionLength` storage keys.

#### Palette width

`SearchPaletteWidth.width(forRowWidths:)` sorts measured widths and indexes the 90th percentile, clamping between twenty and sixty characters. `SearchPaletteWidth.settled(_:current:)` suppresses changes smaller than 12 points, preventing jitter while the user types.

The width source moved away from a fixed window floor after v2.3.6. Previously, a constant 1000-point baseline derived from the query field dictated the window; today the ninetieth percentile of measured result-row widths supplies the real constraint, and the window width sits inside the twenty-to-sixty-character band enforced by `HeaderLayout.searchMinimumWidth` and `HeaderLayout.searchMaximumWidth`. `HeaderLayout.searchFieldWidth(forPaletteWidth:)` consumes the title-bar remainder, meaning query length never dictates window width and long title bars shrink the search field rather than widening the whole window.

The following constants drive the arithmetic:

| Constant | Value | Purpose |
|---|---|---|
| `listInset` | 12 | Horizontal padding on each side of the result list |
| `rowInset` | 12 | Horizontal padding on each side of a row |
| `titleGap` | 12 | Spacing between stacked title block and the shortcut area |
| `spacerMinimum` | 8 | Non-shrinking gap between title text and the shortcut column |
| `keyColumn` | 116 | Five 20-pt keycaps with four 3-pt gaps |
| `percentile` | 0.9 | Longest tenth ignored for layout |
| `settleTolerance` | 12 | Change smaller than this keeps the existing width |
| `minimum` | `HeaderLayout.searchMinimumWidth` | Twenty searchable field characters |
| `maximum` | `HeaderLayout.searchMaximumWidth` | Sixty searchable field characters |

`SearchPaletteWidth.rowWidth(title:subgroup:restricted:)` combines the text block with the spacer, the optional "why this will not run" restricted line, and the fixed shortcut column. The `title` and `subgroup` measurements are taken from SwiftUI geometry, but the percentile and clamp decisions themselves remain pure and testable.

#### Resize debounce

The debouncing belongs to the engine, not to the width model. `SearchSession.scheduleSearchResize()` cancels any pending resize task, starts a fresh `@MainActor` task, sleeps for approximately 280 ms, and finally calls `presenters.panel.resizeSearch()`. A newly started typing run invalidates the previous one, so a burst of keystrokes sizes the palette once instead of every character. The sleep duration was chosen specifically because resizing a window mid-read is worse than letting it arrive slightly wide.

`hideSearch()` cancels and clears the task too, so closing the palette does not leave a deferred resize that could resurface a hidden window.

`OverlayView` wires `SearchPaletteWidth.listInset` into the search-content container, `SearchPaletteWidth.keyColumn`, `SearchPaletteWidth.titleGap`, `SearchPaletteWidth.spacerMinimum`, and `SearchPaletteWidth.rowInset` into each row layout, and passes `settings.maxDescriptionLength` into the title limiter. The export button in the palette header triggers the same `MarkdownExporter` route as the panel export.

#### Width summary

| Constraint | Source | Purpose |
|---|---|---|
| Ninetieth-percentile row width | `SearchPaletteWidth.percentile` | Ignores longest outlier |
| Clamp to field budget | `SearchPaletteWidth.minimum` / `maximum` | Keeps 20–60 field characters |
| Layout settle tolerance | `SearchPaletteWidth.settleTolerance` | Prevents jitter |
| Fixed shortcut column | `SearchPaletteWidth.keyColumn` | Visual alignment |
| Debounced resize | `SearchSession.scheduleSearchResize` | One adjustment per typing burst |
| Screen margin | `OverlayPlacement.screenMargin` | Keeps panel fully visible |
| Cover margin | `OverlayPlacement.coverMargin` | Breathing room around front window |
| Minimum search height | `OverlayPlacement.searchMinHeight` | Prevents popover appearance |
| Title-bar remainder | `HeaderLayout.searchFieldWidth(forPaletteWidth:)` | Search field shrinks instead of widening the window |

**Section sources**
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)
- [SearchResultLimits.swift:1-53](file://Kaname/Core/Pure/SearchResultLimits.swift#L1-L53)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [SearchSession.swift:309-432](file://Kaname/Core/Engine/SearchSession.swift#L309-L432)
- [OverlayView.swift:1447-1804](file://Kaname/UI/Overlay/OverlayView.swift#L1447-L1804)
- [AppSettingsModel.swift:187-209](file://Kaname/Core/Pure/AppSettingsModel.swift#L187-L209)
- [OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)
- [SearchPlacement.swift:1-38](file://Kaname/Core/Pure/SearchPlacement.swift#L1-L38)
- [HeaderLayout.swift:1-94](file://Kaname/Core/Pure/HeaderLayout.swift#L1-L94)

## Dependency Analysis

```mermaid
graph LR
    Settings["AppSettingsSnapshot"] --> CatalogQuery
    Settings --> SearchSortOrder
    Settings --> SearchResultLimits
    Settings --> SearchPlacement
    Settings --> SearchSession
    CatalogQuery --> CatalogLoader
    CatalogLoader --> SearchIndex
    SearchIndex --> SearchCorpus
    SearchCorpus --> SearchSnapshot
    SearchSnapshot --> SearchScopePlan
    SearchIndex --> ComboLookup
    SearchSnapshot --> MarkdownExporter
    SearchSnapshot --> SearchResultLimits
    SearchSnapshot --> SearchSortOrder
    SearchSnapshot --> SearchPlacement
    SearchPlacement --> OverlayPlacement
    HeaderLayout --> SearchPaletteWidth
    SearchPaletteWidth --> OverlayPlacement
    SearchSession --> SearchSnapshot
```

**Diagram sources**
- [CatalogQuery.swift:1-16](file://Kaname/Core/Pure/CatalogQuery.swift#L1-L16)
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)
- [SearchSortOrder.swift:1-46](file://Kaname/Core/Pure/SearchSortOrder.swift#L1-L46)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)
- [SearchResultLimits.swift:1-53](file://Kaname/Core/Pure/SearchResultLimits.swift#L1-L53)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [SearchSession.swift:309-432](file://Kaname/Core/Engine/SearchSession.swift#L309-L432)
- [OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)

The dependency direction is mostly unidirectional:

1. `CatalogQuery` describes catalogue provenance without depending on presentation state.
2. `SearchIndex` consumes bindings and produces ranked or matched results without knowing who calls it.
3. `SearchSnapshot` is the shared pure session value.
4. `SearchScopePlan` transforms snapshots; it does not depend on search results.
5. `ComboLookup` compares chords and bindings independently of the text-search pipeline.
6. Presentation concerns — sorting, width, placement, limits, export — compose around `SearchSnapshot` and `SearchCorpus` rather than mutating them.
7. `SearchSession` is the sole engine-side bridge that invokes `CatalogCoordinator`, `RowRunner`, `UsageStore`, and the presenters while keeping every data transformation pure.

There is no circular dependency among the core pure models. Configuration flows inward from `AppSettingsSnapshot`, search state flows outward into the presentation surface, and metrics/IDs provide stable identity.

**Section sources**
- [CatalogQuery.swift:1-16](file://Kaname/Core/Pure/CatalogQuery.swift#L1-L16)
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)
- [SearchSortOrder.swift:1-46](file://Kaname/Core/Pure/SearchSortOrder.swift#L1-L46)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)
- [SearchResultLimits.swift:1-53](file://Kaname/Core/Pure/SearchResultLimits.swift#L1-L53)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [SearchSession.swift:309-432](file://Kaname/Core/Engine/SearchSession.swift#L309-L432)
- [OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)

## Performance Considerations

Several decisions make the search surface responsive on large catalogues:

| Decision | Why it matters |
|---|---|
| Corpus built once per catalogue | Title, pinyin, chord, modifier, key-token, and group information are computed at scan time |
| Tokeniser is cheap and shared | `search` and `matchingItems` reuse `tokens(in:)` and the same predicate family |
| Negative limit short-circuits | Avoids calling `prefix(_:)` with an illegal argument |
| Empty-token fast path | A blank search returns at most `limit` items without scoring |
| Bounded insertion | Only the top `limit` candidates need ordering |
| Comparison cost avoided | `localizedCaseInsensitiveCompare` runs only on plausible candidates |
| Group-level score decay | Ancestor menu levels degrade faster than leaf titles |
| Group-cap applied after selection | Selection cannot shift to another group solely due to quota overflow |
| Width settle tolerance | Typing near the percentile boundary does not relocate the window |
| 90th-percentile width | One long menu item does not widen every card |
| Strict combo parsing | Rejecting ambiguous text reduces unnecessary lookups |
| Debounced resize | A typing burst sizes the window once instead of every character |
| Favorites pinned twice | Re-pinning after an override keeps favourites above the reordered body without extra passes |
| `matchingItems` ignores scoring | Hint-panel survival checks never pay for relevance ranking |
| `ranksBefore` uses item ID | The bounded insertion remains deterministic even with identical titles |

The 280 ms debounce in `SearchSession.scheduleSearchResize()` is distinct from the 12-point settle tolerance. The tolerance decides whether two candidate widths differ enough to matter; the debounce decides whether the operating system should actually perform a window layout and move after a stream of results. Together they mean that typing through a few thousand bindings rarely relocates the window, while a genuinely wider result set eventually wins the settle race.

**Section sources**
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [SearchResultLimits.swift:1-53](file://Kaname/Core/Pure/SearchResultLimits.swift#L1-L53)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [SearchSession.swift:309-323](file://Kaname/Core/Engine/SearchSession.swift#L309-L323)

## Troubleshooting Guide

| Symptom | Likely cause | Verification |
|---|---|---|
| Phrase does not match anything | One term failed the must-match-all check | Confirm every token finds at least one haystack |
| Combo query behaves like ordinary text | Parsing rejected an unknown token, missing key, or missing modifier | Check `ComboQuery.chord(from:)` strictness |
| Unique owning combo appears instead of a card | `ComboLookup` found exactly one owner | Inspect `.claimed(owners:)` arity |
| Shortcut listed twice in combo banner | Deduplication did not run or caller supplied duplicates | Verify `BindingItem.id` uniqueness |
| Chinese text does not match | Input lacked CJK codepoints or yielded no pinyin syllables | Confirm `Pinyin.forms(of:)` non-empty result |
| English initial match missing | Title had one or zero alphanumeric words | Check `latinInitials(of:title:)` requirement |
| Match result list differs from ranked list | Different contract: match-list keeps corpus order | Compare sets, not order |
| Ranking order moves between keystrokes | Tied rows without a stable discriminator | Verify item-ID tiebreaker |
| Scoped app never loads | App ID is `nil`, process not running, or permission denied | Inspect `.loading` and `.permissionDenied` |
| Empty scoped result looks broken | Scan completed and produced `ready`, not `.idle` | `loadState(for:)` maps non-denied results to ready |
| Markdown table contains vertical bars | Unescaped pipe characters | Verify escaping in exporter and tests |
| Disabled shortcut lacks marker | Export called with enabled binding | Inspect `isEnabled` branch |
| Palette jumps or resizes while typing | Percentile moved past settle tolerance | Compare candidate width and current width |
| Width too wide for small screen | Clamping happened after percentile selection | Confirm `OverlayPlacement` visible-frame clamp |
| Old placement setting breaks decoding | New `SearchPlacement` case added | Verify fallback to `coverWindow` |
| Sort preference lost | Unknown sort decoded as `byRelevance` | Verify reverse compatibility |
| Row title cut into chord nonsense | Item uses description placeholder | Prefer rendered chord for placeholder-titled rows |
| Search field swallowed by a wide title | `searchFieldWidth` now takes the title-bar remainder | Check `HeaderLayout.searchFieldWidth(forPaletteWidth:)` |
| Results sorted differently than expected | Override is active, or favourites pinned second | Inspect `SearchSortOrder.panelOrder` and double pin |
| Resize still fires after quick bursts | Previous task was not cancelled | Verify `scheduleSearchResize` cancellation path |
| Excessive window relayout during typing | Settle tolerance smaller than actual width drift | Compare `settleTolerance` with 12-point delta |

**Section sources**
- [SearchIndex.swift:1-296](file://Kaname/Core/Pure/SearchIndex.swift#L1-L296)
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [SearchScopePlan.swift:1-44](file://Kaname/Core/Pure/SearchScopePlan.swift#L1-L44)
- [SearchSortOrder.swift:1-46](file://Kaname/Core/Pure/SearchSortOrder.swift#L1-L46)
- [SearchPlacement.swift:1-38](file://Kaname/Core/Pure/SearchPlacement.swift#L1-L38)
- [SearchResultLimits.swift:1-53](file://Kaname/Core/Pure/SearchResultLimits.swift#L1-L53)
- [SearchPaletteWidth.swift:1-80](file://Kaname/Core/Pure/SearchPaletteWidth.swift#L1-L80)
- [SearchSession.swift:309-432](file://Kaname/Core/Engine/SearchSession.swift#L309-L432)
- [OverlayView.swift:1447-1804](file://Kaname/UI/Overlay/OverlayView.swift#L1447-L1804)
- [OverlayPlacement.swift:1-200](file://Kaname/Core/Pure/OverlayPlacement.swift#L1-L200)
- [MarkdownExporter.swift:1-64](file://Kaname/Core/Pure/MarkdownExporter.swift#L1-L64)
- [MarkdownExporterTests.swift:1-24](file://Tests/KanameCoreTests/MarkdownExporterTests.swift#L1-L24)
- [SearchCorpusMatchTests.swift:1-136](file://Tests/KanameCoreTests/SearchCorpusMatchTests.swift#L1-L136)

## Conclusion

The search palette composes several well-bounded responsibilities:

- `CatalogQuery` describes catalogue sourcing.
- `SearchIndex` tokenises, matches, and ranks, while keeping exact must-match-all semantics across space-separated and `+`-separated terms.
- Modifier aliases, pinyin forms, pinyin initials, and English word initials participate as haystack categories with distinct fuzzy weights.
- `SearchScopePlan` switches scope without rebuilding the catalogue eagerly and represents progress with explicit load states.
- `SearchSortOrder` separates relevance ranking from reference-card overrides while sharing meaning with the hint panel; it is the default `byRelevance` and decodes unknown values compatibly.
- `SearchSnapshot` keeps session state and stable identity atomic.
- `ComboLookup` intercepts unique owning combinations before ordinary cards are produced.
- `MarkdownExporter` exports scoped results through a fully deterministic, tested contract.
- `SearchResultLimits` enforces the shared `maxItemsPerPage` and `maxDescriptionLength` constraints that the panel and the palette both read.
- `SearchPaletteWidth` derives palette width from the ninetieth percentile of measured result-row widths, clamped between the twenty- and sixty-character search-field budgets, and drops changes smaller than 12 points.
- `SearchPlacement`, `OverlayPlacement`, and `HeaderLayout` decide frame size, origin, and title-bar field allocation.
- `SearchSession` coordinates favourites pinning, optional override sorting, per-group capping, the debounce-resize gate, and the published `SearchSnapshot`, keeping the window steady while typing.
- `SearchKeyRouter` routes navigation without touching AppKit.

Every behavioural rule above is pinned by at least one source model or test, so the palette can be understood and verified without tracing AppKit state machines.