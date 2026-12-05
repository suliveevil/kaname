# Combo Lookup

<cite>
**Referenced Files in This Document**
- [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
- [CatalogQuery.swift](file://Kaname/Core/Pure/CatalogQuery.swift)
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [ComboLookupBanner.swift](file://Kaname/UI/Overlay/ComboLookupBanner.swift)
- [SearchSession.swift](file://Kaname/Core/Engine/SearchSession.swift)
- [SearchSnapshot.swift](file://Kaname/Core/Pure/SearchSnapshot.swift)
- [OverlayView.swift](file://Kaname/UI/Overlay/OverlayView.swift)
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

`ComboLookup` is the query surface behind Kaname’s direct ownership answer: instead of forcing the user to read an empty results list, it returns a meaningful value for every chord that spells out as a key combination. For any `KeyChord`, it answers **“who owns this?”**, including the case where nobody does.

The type deliberately avoids nil or empty collections for “nobody”:

- `Answer.free(_)` represents “nothing claims this combo”.
- `Answer.claimed(_:owners:)` represents one or more bindings matching the same chord.

This makes `free` observable by SwiftUI and other callers without guessing whether an empty collection means “not scanned”, “error”, or “unowned”. It also aligns with the conflict detector: both use the chord cache key, so they agree about which rows belong to the same chord, even when only one app claims it.

## Project Structure

Combo lookup sits between three layers:

| Layer | Responsibility | Representative files |
|---|---|---|
| Pure query model | Parse typed queries, match chords, deduplicate owners | [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift), [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift) |
| Engine pipeline | Select input scope, run search, publish `ComboLookup.Answer?` | [SearchSession.swift](file://Kaname/Core/Engine/SearchSession.swift), [SearchSnapshot.swift](file://Kaname/Core/Pure/SearchSnapshot.swift) |
| Presentation | Render free vs claimed state from the answer | [ComboLookupBanner.swift](file://Kaname/UI/Overlay/ComboLookupBanner.swift), [OverlayView.swift](file://Kaname/UI/Overlay/OverlayView.swift) |

```mermaid
graph TB
    subgraph "Pure layer"
        Query["ComboQuery"]
        Lookup["ComboLookup"]
        Answer["ComboLookup.Answer<br/>free / claimed"]
        Item["BindingItem"]
    end

    subgraph "Engine layer"
        Snapshot["SearchSnapshot<br/>comboAnswer / scopeItems"]
        Session["SearchSession<br/>search + refresh"]
        Coordinator["CatalogCoordinator<br/>loadScopedCatalog(for:)"]
    end

    subgraph "UI layer"
        Banner["ComboLookupBanner"]
        SearchContent["OverlaySearchContentView"]
    end

    Query --> Lookup
    Item --> Lookup
    Lookup --> Answer
    ScanScope["scoped catalog"] --> Coordinator
    Coordinator --> Snapshot
    Session --> Snapshot
    Session --> Lookup
    SearchContent --> Snapshot
    SearchContent --> Banner
    Banner --> Answer
```

**Diagram sources**
- [ComboLookup.swift:77-134](file://Kaname/Core/Pure/ComboLookup.swift#L77-L134)
- [SearchSession.swift:370-373](file://Kaname/Core/Engine/SearchSession.swift#L370-L373)
- [SearchSnapshot.swift:22-29](file://Kaname/Core/Pure/SearchSnapshot.swift#L22-L29)
- [ComboLookupBanner.swift:12-78](file://Kaname/UI/Overlay/ComboLookupBanner.swift#L12-L78)

**Section sources**
- [ComboLookup.swift:1-134](file://Kaname/Core/Pure/ComboLookup.swift#L1-L134)
- [SearchSnapshot.swift:1-58](file://Kaname/Core/Pure/SearchSnapshot.swift#L1-L58)

## Core Components

### Input: parsed chord segments and raw string queries

`ComboLookup` itself works on `KeyChord`. The parsing entry point is `ComboQuery.chord(from:)`, a sibling pure utility that converts the palette’s text input into a strict chord.

Acceptable inputs include:

| Input style | Result | Notes |
|---|---|---|
| `"cmd shift 4"` | Chord with command and shift modifiers plus `4` | Modifier names spelled out |
| `"⌘⇧4"` | Same chord | Unicode glyphs are normalized before tokenizing |
| `"cmd+shift+4"` | Same chord | Pluses become token separators |
| `"opt cmd t"` | Option and command chord targeting `t` | Word ordering does not imply modifier priority |
| `"cmd escape"` | Command plus `esc` | Recognized alias |
| `"cmd left arrow"` | Command plus `left` | Spelled-out key direction is supported |

Rejected inputs return `nil`:

| Input | Reason |
|---|---|
| `"safari"` | No required modifier detected; it must remain a text search |
| `"t"` | Key name without at least one modifier is invalid |
| `"cmd safari"` | Every token must be a known modifier or key name |
| Empty string | Contains neither modifiers nor a target key |

Parsing failures are represented by returning `nil`, not by throwing. Callers should treat a `nil` result as “this query is plain text” rather than an error.

**Section sources**
- [ComboLookup.swift:22-91](file://Kaname/Core/Pure/ComboLookup.swift#L22-L91)

### Return model: owner application plus originating binding row

`ComboLookup.Answer` is the public model for ownership:

| Case | Meaning | `items` |
|---|---|---|
| `.free(KeyChord)` | No currently scanned item matches the chord’s cache key | Empty array |
| `.claimed(KeyChord, owners: [BindingItem])` | One or more items match | All matching rows, deduplicated by id |

Both cases carry the matched chord, so consumers can render the queried combo directly. `.claimed` carries the originating rows; each row includes the bundle ID, config tool, menu group, display title, activation path, and usage key. That row record—not just the app name—is what keeps rendered ownership accurate after renames and app changes.

A single owner is still `.claimed`, not `.free`. This distinction exists specifically because a solo owner never appears in the conflict list; without an explicit ownership answer, a user would see nothing and could incorrectly conclude that no scan has happened.

**Section sources**
- [ComboLookup.swift:77-134](file://Kaname/Core/Pure/ComboLookup.swift#L77-L134)
- [BindingItem.swift:24-128](file://Kaname/Core/Pure/BindingItem.swift#L24-L128)

### Scoping against the active catalog via `CatalogCoordinator`

The lookup does not load catalogs itself. Its role is to evaluate whatever `[BindingItem]` caller supplies. Scope selection belongs to `CatalogCoordinator`, which exposes a scoped-only loader for the search palette:

- `CatalogCoordinator.loadScopedCatalog(for:)` builds a `CatalogQuery` with built-in entries disabled.
- `SearchSession` writes the loaded rows into `SearchSnapshot.scopeItems`.
- During search evaluation, `SearchSession` combines the active scope with external system/config rows and passes the merged array to `ComboLookup`.

For unscoped operations, `SearchSession` merges the current frontmost catalog, system bindings, and optional third-party tool rows before lookup. Because `ComboLookup` compares only `item.chord.cacheKey` and deduplicates by `item.id`, both paths can safely present overlapping data without duplicating owners.

```mermaid
sequenceDiagram
    participant User as "Search Palette"
    participant Session as "SearchSession"
    participant Catalog as "CatalogCoordinator"
    participant Lookup as "ComboLookup"
    participant Snapshot as "SearchSnapshot"
    participant Banner as "ComboLookupBanner"

    User->>Session: "typed query"
    Session->>Catalog: "loadScopedCatalog(for app)"
    Catalog-->>Session: "CatalogSnapshot.items"
    Session->>Snapshot: "scopeItems = snapshot.items"
    Session->>Session: "combine scoped and external rows"
    Session->>Lookup: "answer(forQuery: query, in comboItems)"
    Lookup-->>Session: "Answer.free or Answer.claimed"
    Session->>Snapshot: "comboAnswer = answer"
    User->>Banner: "read comboAnswer"
    Banner->>Banner: "render free or listed owners"
```

**Diagram sources**
- [CatalogCoordinator.swift:182-188](file://Kaname/Core/Engine/CatalogCoordinator.swift#L182-L188)
- [SearchSession.swift:370-373](file://Kaname/Core/Engine/SearchSession.swift#L370-L373)
- [ComboLookup.swift:120-134](file://Kaname/Core/Pure/ComboLookup.swift#L120-L134)
- [ComboLookupBanner.swift:12-78](file://Kaname/UI/Overlay/ComboLookupBanner.swift#L12-L78)

**Section sources**
- [CatalogCoordinator.swift:182-188](file://Kaname/Core/Engine/CatalogCoordinator.swift#L182-L188)
- [SearchSession.swift:370-373](file://Kaname/Core/Engine/SearchSession.swift#L370-L373)

## Architecture Overview

The full lookup decision starts with a typed string, narrows to a chord, selects the correct item set, deduplicates rows, and publishes an answer that SwiftUI can branch on.

```mermaid
flowchart TD
    Start(["User types palette query"]) --> Parse["ComboQuery.chord(from:)"]
    Parse --> IsCombo{"Is it a valid chord?"}
    IsCombo -->|"No"| PlainSearch["Return nil.<br/>Treat as normal search."]
    IsCombo -->|"Yes"| ChooseScope{"Active scope?"}
    ChooseScope -->|"Frontmost or none"| CurrentCatalog["Current catalog + system + config rows"]
    ChooseScope -->|"Named app"| ScopedCatalog["CatalogCoordinator.loadScopedCatalog(for:)"]
    CurrentCatalog --> Merge["Merge into comboItems"]
    ScopedCatalog --> Merge
    Merge --> Match["Match on chord.cacheKey"]
    Match --> Dedupe["Deduplicate by BindingItem.id"]
    Dedupe --> AnyOwners{"Any owners found?"}
    AnyOwners -->|"No"| Free["Answer.free(chord)"]
    AnyOwners -->|"Yes"| Claimed["Answer.claimed(chord, owners)"]
    Free --> Publish["Publish through SearchSnapshot.comboAnswer"]
    Claimed --> Publish
    Publish --> Render["ComboLookupBanner reads answer"]
```

**Diagram sources**
- [ComboLookup.swift:22-134](file://Kaname/Core/Pure/ComboLookup.swift#L22-L134)
- [CatalogCoordinator.swift:182-188](file://Kaname/Core/Engine/CatalogCoordinator.swift#L182-L188)
- [SearchSession.swift:370-373](file://Kaname/Core/Engine/SearchSession.swift#L370-L373)
- [SearchSnapshot.swift:22-29](file://Kaname/Core/Pure/SearchSnapshot.swift#L22-L29)
- [ComboLookupBanner.swift:12-78](file://Kaname/UI/Overlay/ComboLookupBanner.swift#L12-L78)

## Detailed Component Analysis

### ComboQuery: accepted input grammar

`ComboQuery.chord(from:)` is strict by design. A bare word like `"safari"` cannot become a chord, because that would make ordinary app-search text behave like shortcut lookup. At least one modifier is required, and every whitespace-separated token must resolve to either a modifier name or a recognized key token.

Modifier normalization allows three equivalent input styles:

1. Unicode symbols such as `⌘`, `⌥`, `⇧`, and `⌃`.
2. Space-separated English words such as `cmd`, `option`, `shift`, and `control`.
3. Hyphen-plus syntax such as `cmd+shift+4`.

All glyph forms are first mapped into canonical modifier tokens and then split on whitespace. Unknown keys, unknown words, zero modifiers, or multiple target keys all produce `nil`. Aliases such as `escape → esc`, `enter → return`, `backspace/del → delete`, and `forwarddelete → fdelete` keep natural-language queries usable while preserving stable canonical tokens.

Complexity characteristics:

| Operation | Time | Space |
|---|---|---|
| Normalize glyphs and pluses | Proportional to query length | Small constant string buffers |
| Split and classify tokens | Linear in token count | New temporary arrays per split |
| Modifier insertions | Amortized constant per distinct modifier | Fixed-size bit set |
| Final guard and chord construction | Constant | Constant |

Because modifiers form a very small set and key lookups go through prebuilt sets, parsing costs scale primarily with the length of the typed string, not with the size of the catalog.

**Section sources**
- [ComboLookup.swift:22-91](file://Kaname/Core/Pure/ComboLookup.swift#L22-L91)

### ComboLookup: owner determination and the free result

`ComboLookup` implements two responsibilities:

1. `ComboLookup.owners(of:in:)` filters items by chord cache key and removes duplicate ids while preserving first-seen order.
2. `ComboLookup.answer(for:in:)` turns the filtered list into `.free` or `.claimed`.

There is a third, UI-facing entry point:

| Signature | Returns | Behavior |
|---|---|---|
| `ComboLookup.answer(for chord: KeyChord, in items: [BindingItem]) -> Answer` | Always succeeds | Returns `.free` when no owners match |
| `ComboLookup.answer(forQuery query: String, in items: [BindingItem]) -> Answer?` | Optional answer | Returns `nil` when the query is not a combo |
| `ComboLookup.owners(of chord: KeyChord, in items: [BindingItem]) -> [BindingItem]` | Array | Low-level ownership rows used by tests and future consumers |

Neither owner-determination method throws. Errors appear only as absent ownership or `nil` parse results.

Important behavioral notes:

- Ownership depends on `item.chord.cacheKey`. Two bindings with equal modifier/key structure are treated as competing for the same chord even if their titles differ.
- Duplicates are removed by `BindingItem.id`, not by chord. Passing the same row twice yields exactly one owner.
- The returned owners are already unique, but callers may still de-duplicate them before rendering, since higher-level lists can merge sources.
- `.free(items)` always produces an empty `items` array, so UI code can inspect `.items.isEmpty` without switching branches.

```mermaid
classDiagram
    class ComboLookup {
        <<enum>>
        +owners(of chord, in items) [BindingItem]
        +answer(for chord, in items) Answer
        +answer(forQuery query, in items) Answer?
    }

    class ComboQuery {
        <<enum>>
        +chord(from query) KeyChord?
        +modifier(forWord) ModifierSet?
        +key(forWord) KeyToken?
    }

    class Answer {
        <<enum>>
        +free(KeyChord)
        +claimed(KeyChord, owners: [BindingItem])
        +items [BindingItem]
    }

    class BindingItem {
        +id String
        +chord KeyChord
        +title String
        +group [String]
        +source BindingSource
        +appBundleID String?
    }

    ComboQuery --> ComboLookup : "produces input chord"
    ComboLookup --> Answer : "returns"
    Answer --> BindingItem : "contains owners"
    ComboLookup --> BindingItem : "filters by chord"
```

**Diagram sources**
- [ComboLookup.swift:22-134](file://Kaname/Core/Pure/ComboLookup.swift#L22-L134)
- [BindingItem.swift:24-128](file://Kaname/Core/Pure/BindingItem.swift#L24-L128)

**Section sources**
- [ComboLookup.swift:93-134](file://Kaname/Core/Pure/ComboLookup.swift#L93-L134)

### Why “free” is preferred over nothing

An unowned chord previously surfaced as an empty search result. In Swift UI terms, an empty array cannot distinguish between:

- The catalogue has not been scanned yet.
- The search produced no matches.
- A network or scan failure returned zero rows.
- The chord genuinely has no owner.

`ComboLookup.Answer` solves this by making absence an explicit state. SwiftUI and other consumers can write deterministic branches:

```swift
switch search.comboAnswer {
case .free(let chord):
    // Show “no owner” messaging or let the chord fall through to live testing.
case .claimed(_, let owners):
    // Show the owner or ownership hint.
case nil:
    // The query was not a combo; stay in normal search mode.
}
```

The banner renders `.free` with a neutral check icon, while `.claimed` shows keyboard styling and a short owner list when there are three or fewer distinct items. When a source appears twice for one chord, the banner counts its visually distinct lines rather than trusting the raw owner array.

```mermaid
stateDiagram-v2
    [*] --> NotCombo : "plain text query"
    NotCombo --> NotCombo : "type again"
    NotCombo --> Free : "valid chord, no owner"
    NotCombo --> Claimed : "valid chord, one owner"
    NotCombo --> ClaimedMore : "valid chord, multiple owners"
    Free --> Free : "re-parse next keystroke"
    Claimed --> Claimed : "re-parse next keystroke"
    ClaimedMore --> ClaimedMore : "re-parse next keystroke"
    Free --> Claimed : "scan adds owner"
    Claimed --> Free : "owner removed or scan drops it"
```

**Section sources**
- [ComboLookup.swift:93-134](file://Kaname/Core/Pure/ComboLookup.swift#L93-L134)
- [ComboLookupBanner.swift:12-78](file://Kaname/UI/Overlay/ComboLookupBanner.swift#L12-L78)
- [OverlayView.swift:1410-1415](file://Kaname/UI/Overlay/OverlayView.swift#L1410-L1415)

### Rendering in SwiftUI

`ComboLookupBanner` consumes `ComboLookup.Answer` through `@EnvironmentObject` state supplied by the engine’s `SearchSnapshot`. A custom view implementing the same contract should follow these rules:

1. Read `answer.items.isEmpty` to decide whether the chord is free.
2. Use the answered chord for display, not the original query string.
3. Treat `nil` `comboAnswer` as “normal search”; do not treat it as a failed lookup.
4. De-duplicate owners by owner identity and title before listing them.
5. Prefer a short headline over an arbitrary slice of a long owner list.

The banner limits visible owners to three because ownership information longer than that belongs in the results list beneath it. Distinctness uses both the displayed owner and the row title, keeping the banner readable while avoiding repeated lines from overlapping scopes.

**Section sources**
- [ComboLookupBanner.swift:12-78](file://Kaname/UI/Overlay/ComboLookupBanner.swift#L12-L78)

### Concurrency and caller-handled side effects

Both `ComboLookup` functions are `nonisolated`. They have no isolated state and do not mutate the catalogue. This lets callers invoke them during synchronous search planning while the surrounding engine manages main-actor-scoped state updates through `SearchSnapshot`.

Callers should remember:

- Parsing and matching are safe off main.
- Publishing `SearchSnapshot.comboAnswer` belongs to the engine’s normal state-update path.
- SwiftUI views reading `comboAnswer` depend on environment-driven snapshots, not on manual observed-property accessors created inside `ComboLookup`.

**Section sources**
- [ComboLookup.swift:93-134](file://Kaname/Core/Pure/ComboLookup.swift#L93-L134)

## Dependency Analysis

Combo lookup participates in a small, well-bounded dependency chain. It depends on stable identifier and chord models, while the engine composes its inputs.

```mermaid
graph LR
    ComboQuery["ComboQuery"] --> KeyChord["KeyChord"]
    ComboLookup["ComboLookup"] --> ComboQuery
    ComboLookup --> BindingItem
    ComboLookup --> Answer["ComboLookup.Answer"]
    SearchSession["SearchSession"] --> ComboLookup
    SearchSession --> SearchSnapshot
    SearchSession --> CatalogCoordinator
    CatalogCoordinator --> CatalogQuery
    OverlaySearchContentView["OverlaySearchContentView"] --> SearchSnapshot
    ComboLookupBanner["ComboLookupBanner"] --> Answer
```

**Diagram sources**
- [ComboLookup.swift:93-134](file://Kaname/Core/Pure/ComboLookup.swift#L93-L134)
- [SearchSession.swift:370-373](file://Kaname/Core/Engine/SearchSession.swift#L370-L373)
- [SearchSnapshot.swift:22-29](file://Kaname/Core/Pure/SearchSnapshot.swift#L22-L29)
- [CatalogCoordinator.swift:182-188](file://Kaname/Core/Engine/CatalogCoordinator.swift#L182-L188)
- [CatalogQuery.swift:1-16](file://Kaname/Core/Pure/CatalogQuery.swift#L1-L16)

| Consumer | Expected input | Expected handling of `.free` | Error path |
|---|---|---|---|
| `SearchSession` | Typed string or `KeyChord` plus bound rows | Store in `SearchSnapshot.comboAnswer` | `nil` from `answer(forQuery:)` becomes ordinary search |
| `OverlaySearchContentView` | Non-nil `SearchSnapshot.comboAnswer` | Pass to banner | `nil` suppresses the banner |
| `ComboLookupBanner` | Non-nil `Answer` | Show neutral ownership message | Not expected |
| Tests | Known `[BindingItem]` arrays | Branch on `.free` | Assert `nil` for non-combos |

**Section sources**
- [SearchSession.swift:370-373](file://Kaname/Core/Engine/SearchSession.swift#L370-L373)
- [OverlayView.swift:1410-1415](file://Kaname/UI/Overlay/OverlayView.swift#L1410-L1415)
- [ComboLookupTests.swift:60-80](file://Tests/KanameCoreTests/ComboLookupTests.swift#L60-L80)

## Performance Considerations

### Memory-only lookup

`ComboLookup` performs an in-memory filter over the `[BindingItem]` array supplied by the caller. It does not:

- Touch the filesystem.
- Call Accessibility APIs.
- Ask the window server or system shortcuts service.
- Load bundled fallback data.
- Synchronize with other scans.

Its dominant cost is iterating the owned-item array once per search update. Owner filtering and deduplication use hash-based membership checks, so duplicate removal is approximately linear with respect to the number of candidate rows rather than quadratic in raw iteration depth.

### What remains relatively expensive

The heavy work happens elsewhere:

| Concern | Where it happens |
|---|---|
| App menu scanning | `CatalogLoader` / `MenuScanner` |
| System hotkey discovery | `SystemHotkeyReader` |
| Config-file parsing | `ConfigFileScanner` |
| Correlation, filtering, ranking, and selection | `SearchSession` |
| View rebuilds | SwiftUI environment updates |

`ComboLookup` intentionally stays out of those paths. This keeps the ownership answer fast enough to recompute on every character change while the heavier scan stays backgrounded.

### Cache stability guarantees

Both `ComboLookup` and the conflict detector compare rows using `KeyChord.cacheKey`. That shared key definition prevents divergence between the direct ownership answer and the broader conflict analysis. `BindingItem.makeID` further guarantees that identical origins across scopes resolve to a single deduplicated owner, even when the palette’s unscoped and scoped lists overlap.

### Staleness boundary

Lookup reflects **currently scanned** apps only. Newly installed apps, newly registered configuration files, or freshly enabled global hooks will show any related chord as free until the owning scanner finishes and `CatalogCoordinator` publishes the new snapshot. Consumers should treat `.free` as a time-bound observation rather than a permanent guarantee.

**Section sources**
- [ComboLookup.swift:93-134](file://Kaname/Core/Pure/ComboLookup.swift#L93-L134)
- [BindingItem.swift:79-107](file://Kaname/Core/Pure/BindingItem.swift#L79-L107)
- [CatalogCoordinator.swift:182-188](file://Kaname/Core/Engine/CatalogCoordinator.swift#L182-L188)

## Troubleshooting Guide

### The query does not return a lookup answer

When `ComboLookup.answer(forQuery:in:)` returns `nil`, the problem is almost always input shape, not missing data:

| Symptom | Likely cause | Fix |
|---|---|---|
| `"safari"` returns `nil` | Missing required modifier | Type a modifier, or leave it as ordinary search |
| `"t"` returns `nil` | Only a key, no modifier | Add a modifier such as `cmd` |
| `"cmd safari"` returns `nil` | Unknown non-modifier token | Use a recognized key or remove the unknown word |
| `""` returns `nil` | Empty query | Treat as clear-text search |
| `"cmd shift 4"` returns `.free` | Nothing currently scanned owns that chord | Install or rescan the owning app before expecting an owner |

### An owner appears twice in the banner

`ComboLookup.owners(of:in:)` already deduplicates by row id. If a banner duplicates an owner, the presentation layer is likely building a second owner list before combining it with the lookup’s own owners. Remove the extra join or use `ComboLookup`’s returned `items`.

### Reported ownership disappears after switching apps

`SearchSnapshot.comboAnswer` belongs to the search pane. Switching or clearing the palette resets it, and opening a new session explicitly clears the stored answer. If an ownership banner seems stuck, confirm the caller is refreshing `SearchSnapshot` after scope or catalog changes.

### The answer differs from installed-app expectations

Lookup reports only rows already published by `CatalogCoordinator`. A fresh install requires another scan before its bindings appear. If an app repeatedly loses menu access, investigate `CatalogCoordinator` load outcomes, accessibility permissions, and whether the build falls back to the built-in catalogue.

### Live-test verdict disagrees with static lookup

Static lookup describes declared bindings. Live testing observes real modifier interception and application activation. A chord may be reported as owned statically but swallowed by the tap layer, rewritten, or delivered to another app. Treat the static answer as one half of ownership evidence and the live verdict as the runtime confirmation.

**Section sources**
- [ComboLookup.swift:22-134](file://Kaname/Core/Pure/ComboLookup.swift#L22-L134)
- [ComboLookupBanner.swift:52-78](file://Kaname/UI/Overlay/ComboLookupBanner.swift#L52-L78)
- [SearchSnapshot.swift:42-55](file://Kaname/Core/Pure/SearchSnapshot.swift#L42-L55)
- [ComboLookupTests.swift:60-120](file://Tests/KanameCoreTests/ComboLookupTests.swift#L60-L120)

## Conclusion

`ComboLookup` is intentionally narrow: it takes a chord and a binding list, and returns an explicit answer about ownership. `.free` is not an error condition; it is the primary signal that separates “nobody claims this” from “something went wrong” or “the page is still loading.”

Its most important contract is clarity over convenience. Instead of asking SwiftUI to guess meaning from an empty array, it exposes two predictable states and a consistent `items` collection. Because it matches on `KeyChord.cacheKey` and deduplicates by `BindingItem.id`, it agrees with conflict grouping and survives overlapping scope lists. It stays cheap enough for every keystroke, but only as cheap as the caller’s item array—and only as accurate as the last published scan.

Use `ComboLookup` whenever a chord needs a direct yes-or-no ownership signal, especially above a regular results list where an empty row count would otherwise be ambiguous.

[No sources needed since this section summarizes without analyzing specific files]