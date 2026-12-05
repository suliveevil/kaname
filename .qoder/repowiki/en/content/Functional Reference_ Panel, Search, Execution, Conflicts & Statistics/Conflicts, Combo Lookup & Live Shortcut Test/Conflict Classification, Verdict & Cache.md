# Conflict Classification, Verdict & Cache

<cite>
**Referenced Files in This Document**
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [ShortcutLayer.swift](file://Kaname/Core/Pure/ShortcutLayer.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
- [ConfigTool.swift](file://Kaname/Core/Pure/ConfigTool.swift)
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift)
- [EngineState.swift](file://Kaname/Core/Engine/EngineState.swift)
- [ConflictRowView.swift](file://Kaname/UI/Settings/ConflictRowView.swift)
- [ConflictDetectorTests.swift](file://Tests/KanameCoreTests/ConflictDetectorTests.swift)
- [ConflictAnalysisTests.swift](file://Tests/KanameCoreTests/ConflictAnalysisTests.swift)
- [ExternalConflictTests.swift](file://Tests/KanameCoreTests/ExternalConflictTests.swift)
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

This chapter documents the end-to-end pipeline behind **Settings → Conflicts**: how Kaname discovers that two things want the same keyboard chord, what kind of clash it is, which side "wins" according to the macOS event stack, and how that answer becomes a persisted `conflicts-cache.json` file. The goal is to make every stage traceable for both maintainers and users who see an unfamiliar diagnosis row.

The pipeline has five stages:

1. **Catalog scan** — each running app's menu bar plus system hotkeys plus third-party tool configs are flattened into `BindingItem` rows (menu items, system shortcuts, config-file bindings).
2. **Grouping** — `ConflictDetector.conflicts(in:external:)` buckets rows by `chord.cacheKey` and drops identical duplicates.
3. **Classification** — `ConflictCategory.classify(_:)` labels each bucket as `menuOrder`, `systemShadow`, `toolShadow`, `toolSelfOverlap`, `systemVsSystem`, `systemVsTool`, or `toolVsTool`.
4. **Verdict** — `LayerVerdict.evaluate(_:)` picks a winner, reports a tie, or defers to menu order.
5. **Persistence** — `ConflictCenter.rescan()` aggregates per-app findings, writes `CachedConflict` payloads through `ConflictCache.save(_:at:)`, and `ConflictCache.load()` repopulates `EngineState.crossAppConflicts` on launch.

Understanding these boundaries is essential because **categories are not severities**. A category describes *who collides*; severity was the old flat ordering. When two registered owners share the exact same chord there is genuinely no winner at the classification level, and `LayerVerdict.evaluate` returns the tied verdict where registration order decides execution at runtime. Readers who see "no winner" should know this is an honest admission, not a bug.

## Project Structure

The conflict pipeline spans four packages plus one UI module. The pure detection logic lives in `Core/Pure`; the coordinator that owns lifecycle lives in `Core/Engine`; the disk contract lives in `Core/Services`; and the rendering layer lives in `UI/Settings`.

```mermaid
graph TB
    subgraph "Core / Pure"
        BindingItem["BindingItem<br/>one discoverable shortcut"]
        ShortcutLayer["ShortcutLayer<br/>keyboard event stack"]
        ConfigTool["ConfigTool<br/>Karabiner, skhd, Hammerspoon …"]
        ConflictDetector["ConflictDetector<br/>group + classify + sort"]
        BindingConflict["BindingConflict<br/>derived finding"]
        LayerVerdict["LayerVerdict<br/>winner or tie"]
        ConflictCategory["ConflictCategory<br/>who collides"]
    end

    subgraph "Core / Engine"
        ConflictCenter["ConflictCenter<br/>rescan + aggregate + publish"]
        CatalogLoader["CatalogLoader<br/>per-app catalog cache"]
        EngineState["EngineState<br/>published crossAppConflicts"]
    end

    subgraph "Core / Services"
        ConflictCache["ConflictCache<br/>conflicts-cache.json"]
        CachedConflict["CachedConflict<br/>chordKey + items"]
    end

    subgraph "UI / Settings"
        ConflictRowView["ConflictRowView<br/>badge + owner list + verdict"]
    end

    CatalogLoader --> ConflictCenter
    ConflictCenter --> ConflictDetector
    ConflictDetector --> BindingConflict
    BindingConflict --> ConflictCategory
    BindingConflict --> LayerVerdict
    ConflictCategory --> ShortcutLayer
    LayerVerdict --> ShortcutLayer
    ConfigTool --> ShortcutLayer
    BindingItem --> ConfigTool
    ConflictCenter --> ConflictCache
    ConflictCache --> EngineState
    EngineState --> ConflictRowView
    ConflictRowView --> ShortcutLayer
```

**Diagram sources**
- [ConflictDetector.swift:1-180](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L180)
- [ConflictCenter.swift:1-160](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L160)
- [ConflictCache.swift:1-42](file://Kaname/Core/Services/ConflictCache.swift#L1-L42)
- [ShortcutLayer.swift:1-87](file://Kaname/Core/Pure/ShortcutLayer.swift#L1-L87)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)

**Section sources**
- [ConflictDetector.swift:1-321](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L321)
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)
- [ConflictCache.swift:1-42](file://Kaname/Core/Services/ConflictCache.swift#L1-L42)

## Core Components

The pipeline is driven by three value types and three consumers:

| Component | Location | Responsibility |
| --- | --- | --- |
| `BindingItem` | [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift) | Immutable row describing one discoverable shortcut: chord, title, group, source, optional app bundle ID, optional owning `ConfigTool`. Provides a stable `id` used as SwiftUI identity and a `usageKey` used for statistics. |
| `ShortcutLayer` | [ShortcutLayer.swift](file://Kaname/Core/Pure/ShortcutLayer.swift) | Int-valued enum of the seven positions in the macOS keyboard event stack, ordered so lower raw values win earlier. Supplies `classify(_:)` and predicates `isAlwaysOn` / `isSystemLayer`. |
| `ConfigTool` | [ConfigTool.swift](file://Kaname/Core/Pure/ConfigTool.swift) | Six named third-party tools whose layer is derived from the tool itself, not from the generic `.configFile` source. Also carries relative search paths for each scanner. |
| `ConflictCategory` | [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift) | Seven-way label answering "which two things want this combo?" Used as the sort key and filter picker value. |
| `LayerVerdict` | [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift) | Best-guess winner selection over `ShortcutLayer`, explicitly returning `.tied` when registration order would decide instead of inventing a name. |
| `BindingConflict` | [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift) | Derived finding carrying chord, members, computed `category`, computed `verdict`, owner count, and app scope. |
| `ConflictCenter` | [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift) | Main-actor coordinator that loads cached state, scans apps in background tasks, publishes throttled results, and persists only fully-complete scans. |
| `ConflictCache` | [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift) | Versioned JSON envelope with `schemaVersion`, `scannedAt`, and `[CachedConflict]`. Read once at launch; write only on full success. |
| `ConflictRowView` | [ConflictRowView.swift](file://Kaname/UI/Settings/ConflictRowView.swift) | Renders the chord, category badge, verdict text, owner list, and live-test callout for a single `BindingConflict`. |

Two test files validate the public contract without touching any service: `ConflictDetectorTests.swift` asserts grouping semantics (distinct titles on the same chord become one conflict, exact duplicate rows are ignored), and `ConflictAnalysisTests.swift` exercises every `ConflictCategory` branch plus owner filtering.

**Section sources**
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [ShortcutLayer.swift:1-87](file://Kaname/Core/Pure/ShortcutLayer.swift#L1-L87)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [ConflictDetectorTests.swift:1-17](file://Tests/KanameCoreTests/ConflictDetectorTests.swift#L1-L17)
- [ConflictAnalysisTests.swift:1-200](file://Tests/KanameCoreTests/ConflictAnalysisTests.swift#L1-L200)

## Architecture Overview

The flow starts from the settings page calling `ConflictCenter.prepare()`, which loads any previously written payload before scanning, then either delegates to the existing scan task or kicks off `ConflictCenter.rescan()`. Scanning runs detached, builds per-app conflicts via `ConflictDetector.detectConflicts(in:externals:)`, merges them through `CrossAppConflictBuilder`, and publishes throttled results back onto `EngineState`. On full completion the builder's sorted list is handed to `ConflictCache.save(_:at:)`.

```mermaid
sequenceDiagram
    participant Page as "Settings Conflicts View"
    participant Center as "ConflictCenter"
    participant Loader as "CatalogLoader"
    participant Detector as "ConflictDetector"
    participant State as "EngineState"
    participant Cache as "ConflictCache"

    Page->>Center: prepare()
    Center->>State: read crossAppConflicts
    Center->>Cache: load()
    alt cached payload present and schema matches
        Cache-->>State: populated crossAppConflicts + scannedAt
        Note over State: page renders immediately, no AX walk
    else empty cache
        Center->>Center: rescan()
        Center->>State: isScanningCrossApp = true
        State-->>Page: .scanning
        loop for each running app
            Center->>Loader: catalogItems(for:)
            Loader-->>Center: [BindingItem], ScanState
            Center->>Detector: detectConflicts(in: externals:)
            Detector-->>Center: [BindingConflict]
            Center->>State: publishIfDue(conflicts) (≤ 1/s)
        end
        opt scan completed fully
            Center->>Cache: save(conflicts, at: scannedAt)
        end
    end
```

**Diagram sources**
- [ConflictCenter.swift:40-150](file://Kaname/Core/Engine/ConflictCenter.swift#L40-L150)
- [ConflictCache.swift:26-41](file://Kaname/Core/Services/ConflictCache.swift#L26-L41)

**Section sources**
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)

## Detailed Component Analysis

### `ConflictDetector.classify(items)` — Pairwise Grouping then Category Assignment

`ConflictDetector.conflicts(in:external:)` is the entry point for every caller — the single-app panel detector and the cross-app center both pass it. It performs three passes:

1. **Bucket by chord.** Every item whose chord has at least one non-nil key step is appended into a dictionary keyed by `item.chord.cacheKey`. Both `items` and `external` feed the same bucket.
2. **Deduplicate.** For each bucket with more than one member, `title` and `id` are collected. Only entries whose `id` was newly inserted are kept, so rows produced by the same scanner invocation are not treated as conflicting with themselves. The deduplicated list must contain more than one distinct title — two menu rows sharing the exact same cleaned title are simply duplicates, not a collision.
3. **Sort inside the bucket.** Items are ordered by layer raw value ascending, breaking ties by `title`. This ordering is purely for deterministic display; classification ignores it.

The returned array is then sorted globally by `BindingConflict.bySeverity`, which compares `category` descending, then `ownerCount` descending, then `chordKey` ascending.

#### `ConflictCategory.classify(_:)` Decision Tree

The classifier receives the already-deduplicated set of `BindingItem` values for one chord. Its decision path is:

```mermaid
flowchart TD
    Start(["classify(items)"]) --> MapLayers["layers = map items -> ShortcutLayer.classify(item)"]
    MapLayers --> HasAlwaysOn{"any always-on layer?"}
    HasAlwaysOn -->|No| MenuOrder["return .menuOrder"]
    HasAlwaysOn -->|Yes| CountParts["systemCount + toolCount among always-on layers"]
    CountParts --> OneSide{"alwaysOn.count == 1 ?"}
    OneSide -->|Yes| SystemOrTool{"systemCount == 1 ?"}
    SystemOrTool -->|Yes| SystemShadow["return .systemShadow"]
    SystemOrTool -->|No| ToolShadow["return .toolShadow"]
    OneSide -->|No| SameToolCheck{"all always-on members<br/>belong to exactly one tool?"}
    SameToolCheck -->|Yes| SelfOverlap["return .toolSelfOverlap"]
    SameToolCheck -->|No| NoTools{"toolCount == 0 ?"}
    NoTools -->|Yes| SystemVsSystem["return .systemVsSystem"]
    NoTools -->|No| NoSystem{"systemCount == 0 ?"}
    NoSystem -->|Yes| ToolVsTool["return .toolVsTool"]
    NoSystem -->|No| Mixed["return .systemVsTool"]
```

**Diagram sources**
- [ConflictDetector.swift:100-160](file://Kaname/Core/Pure/ConflictDetector.swift#L100-L160)
- [ShortcutLayer.swift:38-58](file://Kaname/Core/Pure/ShortcutLayer.swift#L38-L58)

#### Worked Example for Each Category

The following examples trace realistic inputs through `classify`. In every case `items` is the deduplicated, multi-title set for one chord.

**Category `menuOrder`** — no always-on member at all. Both sides are app menu rows, so macOS walks the frontmost app's menu in order. `classify` returns early at the first guard.

Input rows:
- `BindingItem(chord: cmd+N, title: "New", group: ["File"], source: .menu, appBundleID: com.example.Editor)`
- `BindingItem(chord: cmd+N, title: "New Window", group: ["File"], source: .menu, appBundleID: com.example.Editor)`

Decision path: `ShortcutLayer.classify` maps both to `.menuItem`; `alwaysOn.filter { isAlwaysOn }` is empty; returns `.menuOrder`. Note that `menuOrder.isRealConflict` is `false` while `isAlwaysOnPair` is also `false`.

**Category `systemShadow`** — exactly one always-on member, and it is the macOS symbolic layer.

Input rows:
- `BindingItem(chord: cmd+shift+3, title: "Screenshot", group: ["File"], source: .menu, appBundleID: com.example.App)`
- `BindingItem(chord: cmd+shift+3, title: "Save picture of screen as file", group: ["System hotkeys"], source: .system)`

Decision path: layers are `[.menuItem, .system]`; `alwaysOn` has length 1; `systemCount == 1` → `.systemShadow`. The menu item can never fire because the system shortcut swallows the event first.

**Category `toolShadow`** — exactly one always-on member, and it is a tool rather than macOS.

Input rows:
- `BindingItem(chord: cmd+shift+3, title: "Screenshot", group: ["File"], source: .menu, appBundleID: com.example.App)`
- `BindingItem(chord: cmd+shift+3, title: "Remap", group: ["Karabiner-Elements"], source: .configFile, configTool: .karabiner)`

Decision path: `shortcutLayer.classify` resolves Karabiner's `.configFile` source to `.driver` via `ConfigTool.layer`; `alwaysOn` has length 1 and `systemCount == 0` → `.toolShadow`.

**Category `toolSelfOverlap`** — multiple always-on members but they all belong to the same single tool.

Input rows:
- `BindingItem(chord: cmd+shift+3, title: "Hyper + D", group: ["Karabiner-Elements"], source: .configFile, configTool: .karabiner)`
- `BindingItem(chord: cmd+shift+3, title: "Hyper + S", group: ["Karabiner-Elements"], source: .configFile, configTool: .karabiner)`

Decision path: `alwaysOn` length is 2. The code collects `configTool` from all always-on members into `tools`; `tools.count == alwaysOn.count` (both 2) and `Set(tools).count == 1` → `.toolSelfOverlap`. The comment explains why this matters: labeling it `.toolVsTool` would misdirect the user to a second tool's configuration when the problem lives inside one tool's rule set.

**Category `systemVsSystem`** — exactly two always-on members, both on the macOS symbolic layer.

Input rows:
- `BindingItem(chord: cmd+shift+3, title: "Screenshot", group: ["System hotkeys"], source: .system)`
- `BindingItem(chord: cmd+shift+3, title: "Save picture of screen as file", group: ["System hotkeys"], source: .system)`

Decision path: `alwaysOn` length 2; `tools` collection is empty since neither has a `configTool`, so `tools.count != alwaysOn.count` → same-tool check fails; `toolCount == 0` → `.systemVsSystem`.

**Category `systemVsTool`** — mixed always-on pair across the two sides.

Input rows:
- `BindingItem(chord: cmd+shift+3, title: "Screenshot", group: ["System hotkeys"], source: .system)`
- `BindingItem(chord: cmd+shift+3, title: "Remap", group: ["Karabiner-Elements"], source: .configFile, configTool: .karabiner)`

Decision path: `alwaysOn` length 2; same-tool check fails (`tools.count < alwaysOn.count`); `toolCount != 0` and `systemCount != 0` → fall-through to `.systemVsTool`.

**Category `toolVsTool`** — two always-on tools, different owners.

Input rows:
- `BindingItem(chord: cmd+shift+3, title: "Remap", group: ["Karabiner-Elements"], source: .configFile, configTool: .karabiner)`
- `BindingItem(chord: cmd+shift+3, title: "hs", group: ["Hammerspoon"], source: .configFile, configTool: .hammerspoon)`

Decision path: `alwaysOn` length 2; `tools = [.karabiner, .hammerspoon]`, so `Set(tools).count == 2` → same-tool check fails; `toolCount == 2` and `systemCount == 0` → `.toolVsTool`. This is the last case checked, so any remaining mixed combination is funneled here.

These transitions are covered by tests: two-menu-item overlap is `.menuOrder`, system covering menu item is `.systemShadow`, always-on pair is `.systemVsTool`, tool covering menu item is `.toolShadow`, two tools is `.toolVsTool`, same-tool rules is `.toolSelfOverlap`, two system hotkeys is `.systemVsSystem`, and `testAlwaysOnPairsSortAheadOfMenuOverlaps` confirms the global sort puts definite clashes above menu overlaps.

**Section sources**
- [ConflictDetector.swift:90-180](file://Kaname/Core/Pure/ConflictDetector.swift#L90-L180)
- [ShortcutLayer.swift:38-58](file://Kaname/Core/Pure/ShortcutLayer.swift#L38-L58)
- [ConfigTool.swift:25-40](file://Kaname/Core/Pure/ConfigTool.swift#L25-L40)
- [ConflictAnalysisTests.swift:70-150](file://Tests/KanameCoreTests/ConflictAnalysisTests.swift#L70-L150)

### `LayerVerdict.evaluate(_:)` — Winner, Tie, or Deferral

Where classification answers "what kind of clash", the verdict answers "which side wins?". It is deliberately conservative:

```mermaid
flowchart TD
    Start(["evaluate(items)"]) --> Empty{"items.isEmpty?"}
    Empty -->|Yes| Nil["return nil"]
    Empty -->|No| Classify["layered = map -> ShortcutLayer.classify(item)"]
    Classify --> Lowest["lowest = min(layers)"]
    Lowest --> MenuCheck{"lowest == .menuItem ?"}
    MenuCheck -->|Yes| MenuOrder["return .menuOrder"]
    MenuCheck -->|No| Contenders["contenders = filter items whose layer == lowest"]
    Contenders --> Single{"contenders.count == 1 ?"}
    Single -->|Yes| Winner["return .winner(itemID, layer)"]
    Single -->|No| Tied["return .tied(itemIDs, layer)"]
```

**Diagram sources**
- [ConflictDetector.swift:20-70](file://Kaname/Core/Pure/ConflictDetector.swift#L20-L70)

The three outcomes matter in distinctly different situations:

- **`.winner(itemID, layer)`** — exactly one binding sits strictly lower than every other. `winningItemID` returns its id; the caller marks that member in the owner list and prints a localized name plus the layer explanation.
- **`.tied(itemIDs, layer)`** — several bindings share the lowest layer. Because registration order is the real tiebreaker and nothing on disk records it, the verdict refuses to pick a name and prints the tied message. The caller shows the owner list for manual inspection rather than hiding the ambiguity behind a fake winner.
- **`.menuOrder`** — the lowest layer present is `.menuItem`, meaning no global hook is involved at all and the frontmost app's own menu walk decides. `evaluate` returns `.menuOrder` even though `LayerVerdict.evaluate`'s `guard let lowest` would otherwise fall through.

The distinction between category and verdict is the crux of this chapter. Categories describe membership; verdicts describe ordering. When `ConflictCategory` is `.menuOrder`, `evaluate` returns `.menuOrder` because `lowest == .menuItem`. When `evaluate` reaches `.menuOrder`, `verdictText` short-circuits to the localized menu-order string, and `ConflictRowView.verdict` suppresses the winner line entirely because printing "macOS most likely wins" next to a menu-only badge would contradict the diagnosis above it.

A subtlety: `LayerVerdict.evaluate` takes `[BindingItem]` rather than `BindingConflict`, so it classifies every member afresh. If you ever hand it a subset of a conflict's items, the result may differ from `BindingConflict.verdict`. All current callers pass the full member list, so the two stay in sync by construction.

**Section sources**
- [ConflictDetector.swift:20-90](file://Kaname/Core/Pure/ConflictDetector.swift#L20-L90)
- [ConflictRowView.swift:55-95](file://Kaname/UI/Settings/ConflictRowView.swift#L55-L95)

### Resolution Chain Through `ConflictCenter`

`ConflictCenter` owns everything outside the pure detection math. It holds references to `EngineState`, `CatalogLoader`, and a weak `ownerName` resolver; `lastPublish` timestamps throttle redraws.

#### What It Consumes

Its internal `externalBindings` accessor concatenates `state.systemBindings` and `state.configBindings`. These come from the AX scanner and the external config scanners respectively. The center does not itself invoke the scanners — it reads whatever `EngineState` currently holds, which means changes to external-scanner toggles take effect the next time `recompute` or `rescan` re-runs.

#### Per-App vs Cross-App Aggregation

Two separate flows exist:

- **Single-app conflicts** — `recompute(items: external:)` calls `ConflictDetector.conflicts(in:items:external:)` and assigns both `state.conflicts` and `state.conflictIDs`. This drives the per-app panel, not the cross-app table.
- **Cross-app conflicts** — `rescan()` iterates `state.runningApps` (excluding the app's own bundle), loads each catalog via `catalogLoader.load(query:)` with `includeBuiltIn = false`, and feeds every app's items into a shared `CrossAppConflictBuilder`. Global findings arrive first from the empty-item path; per-app findings follow with `keepingAppsOnly: true`. Each successful run increments `successes`, each permission-denied snapshot increments `failures`.

The builder keeps ids unique and supplies `sorted()` for the main-thread publisher. `publishIfDue(_:)` is rate-limited to one assignment per second, because rebuilding the view hierarchy for hundreds of cards on every intermediate result would stall the page.

#### Verdict Flow Into the Persisted Cache

After the app loop finishes, the coordinator computes a `ConflictScanState.finished(successes:failures:)` outcome and writes:

- Failed scans clear `crossAppConflicts` and `crossAppScannedAt` to nil.
- Complete or partial scans populate `crossAppConflicts` and `crossAppScannedAt`, and **only complete scans** invoke `ConflictCache.save`. Partial scans leave the previous cache untouched.
- Idle and scanning states are no-ops.

This asymmetry is important: a partially-scanned run never pollutes the cache with a stale half-scan. The next launch will reload whichever payload still exists, and a fresh `rescan` will overwrite it only when fully finished.

```mermaid
sequenceDiagram
    participant App as "Running Apps List"
    participant Center as "ConflictCenter"
    participant Builder as "CrossAppConflictBuilder"
    participant Cache as "ConflictCache"
    participant State as "EngineState"

    Center->>State: crossAppRefreshTask = Task { ... }
    Center->>State: isScanningCrossApp = true
    loop per app
        Center->>Builder: addGlobal(detectConflicts([], externals))
        Center->>Center: catalogItems(for: app)
        Center->>Builder: add(detectConflicts(items, externals), keepingAppsOnly: true)
        Center->>State: publishIfDue(builder.sorted()) (throttled)
    end
    Center->>State: crossAppScanState = finished(...)
    alt outcome == .complete
        Center->>Cache: save(crossAppConflicts, at: scannedAt)
    else .partial or .failed
        Note over Cache: payload unchanged
    end
    Center->>State: isScanningCrossApp = false
    Center->>State: resetOwnerFilterIfGone()
```

**Diagram sources**
- [ConflictCenter.swift:70-150](file://Kaname/Core/Engine/ConflictCenter.swift#L70-L150)
- [ConflictCache.swift:32-41](file://Kaname/Core/Services/ConflictCache.swift#L32-L41)

**Section sources**
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)

### `ConflictCache` Read/Write Contract

`ConflictCache` is deliberately minimal. It exposes a `currentVersion` constant, a private `JsonFileStore("conflicts-cache.json")`, a `load()` returning an optional `ConflictCachePayload`, and a `save(_:at:)`. There is no explicit `fileURL` property on the type body, but the storage implementation backs it through the store.

The payload schema has three fields:

| Field | Type | Meaning |
| --- | --- | --- |
| `schemaVersion` | `Int` | Must equal `currentVersion` for load to succeed; mismatched payloads are dropped and treated as absent. |
| `scannedAt` | `Date` | Timestamp attached to the successful scan; surfaced on the page. |
| `conflicts` | `[CachedConflict]` | Serialized findings. |

Each `CachedConflict` stores only `chordKey` and `items` — the minimum needed to reconstruct `BindingConflict`. The `id`, `category`, `verdict`, `ownerCount`, `appBundleIDs`, and `isGlobalOnly` properties are recomputed on load from the restored members, precisely because derived state is fragile to store and expensive to recompute.

`load()` deserializes and validates version before returning, and `save(...)` writes a new payload keyed by the provided timestamp (defaults to `now`). Both conform to `Codable`, `Equatable`, and `Sendable`, so they cross isolation boundaries cleanly.

Reload happens in `ConflictCenter.loadCached()`, which is called first by `prepare()`. On a hit it maps each `CachedConflict` into a `BindingConflict` scoped to the alphabetically first app bundle id, copies `scannedAt` and `.complete` into `EngineState`, resets the failed-app counter, and normalizes an orphaned owner filter back to "all".

**Section sources**
- [ConflictCache.swift:1-42](file://Kaname/Core/Services/ConflictCache.swift#L1-L42)
- [ConflictCenter.swift:52-80](file://Kaname/Core/Engine/ConflictCenter.swift#L52-L80)

### Persistence Location, Versioning, and Refresh Semantics

`conflicts-cache.json` lives in the application support directory alongside `settings.json` and `usage.json`. The privacy documentation lists it explicitly as the last cross-app conflict scan, kept so opening the Conflicts tab does not trigger a fifteen-application Accessibility walk. Its status is documented as rebuildable derived data.

**Versioning** uses a simple integer stamp declared as `currentVersion`. `load()` rejects anything whose `schemaVersion` differs, making format upgrades self-healing: an old file silently degrades to "empty cache" and is regenerated, rather than corrupting state. This is a lighter-weight variant of the `SettingsPayload.schemaVersion` migration chain used for user data, because the conflict payload shape is expected to be stable across versions.

**Refresh triggers** are explicit and narrow:

- `prepare()` calls `loadCached()`, then rescans only if `crossAppConflicts` is empty **and** no scan is already in flight.
- `rescan()` cancels the previous refresh task, sets `isScanningCrossApp = true`, and detaches a utility-priority task. The task iterates apps, publishing throttled intermediate results, then closes with the final outcome.
- A complete result is saved; a partial result deliberately preserves the prior cache so users still see something usable rather than an empty page mid-flight.
- `reload` or settings changes do not automatically touch the cache — only a fresh `rescan` replaces it.

Because the cache survives across launches and is only rewritten on full success, readers must understand when a manual refresh is required. Adding a binding, changing an external scanner toggle, enabling/disabling a tool's config reader, or editing a Karabiner/Hammerspoon/alred preference all change `externalBindings`, but `conflicts-cache.json` still reflects the previous run until the next `rescan` completes.

**Section sources**
- [ConflictCache.swift:1-42](file://Kaname/Core/Services/ConflictCache.swift#L1-L42)
- [ConflictCenter.swift:52-150](file://Kaname/Core/Engine/ConflictCenter.swift#L52-L150)

### How `ConflictRowView` Renders the Diagnosis

`ConflictRowView` receives a single `BindingConflict` and splits layout into header, verdict, members, and live test.

The **header** composes a compact `KeycapView` of the first item's chord alongside a `CategoryBadge`. The badge maps category to fill and stroke colors: `menuOrder` uses a secondary color at low opacity, `systemShadow` and `toolShadow` use orange, and the four always-on-pair categories (`toolSelfOverlap`, `systemVsSystem`, `systemVsTool`, `toolVsTool`) use red. This coloring encodes severity visually without storing severity as data.

The **verdict** block is conditional: `verdictText` is shown only when `conflict.category.isAlwaysOnPair` is true — that is, whenever the clash involves two always-on sources. For menu-only overlaps the winner line would be meaningless, and the surrounding explanation paragraph covers the whole story. The text itself branches on `conflict.verdict`:

- `.winner(_, _)` looks up the matching item by id and formats the owner display name plus the layer explanation. If the item cannot be found, it falls back to the unknown verdict message.
- `.tied` renders the localized tied message.
- `.menuOrder` renders the localized menu-order message.

The **members** list iterates `conflict.items` and draws a `LayerBadge` next to `<owner> — <title>`. `LayerBadge` renders `ShortcutLayer.classify(item)` as a small tag. Unnamed system hotkeys carry a placeholder dash as their title, so accessibility labels substitute the panel's display name instead of producing two em dashes.

The **live test** region switches on `state.liveTestState`: listening shows a spinner plus cancel; finished shows a `LiveTestCallout` for the row's chord; idle and unavailable show the start button or the reason. `isCurrentTest` compares `engine.liveTestChord` against the row's chord, and `startButton` invokes `engine.startLiveTest(for: chord)`.

Settings toggles disable individual sources by preventing their `BindingItem`s from entering the catalog in the first place — a disabled scanner contributes no entries to `state.configBindings`, so those entries never reach `detectConflicts`, never enter `grouped`, and therefore never appear in the rendered conflict list. The filter selectors (`ConflictOwnerFilter.app`, `global`, `all`) and `ConflictTypeOption` remain independent of the enabled-disabled state: filtering hides rows, disabling removes them from production entirely.

```mermaid
flowchart TD
    Row["ConflictRowView(conflict)"] --> Header["Header:<br/>chord + CategoryBadge"]
    Row --> VerdictBlock["Verdict block"]
    Row --> Members["Members list:<br/>LayerBadge + owner/title"]
    Row --> LiveTest["Live test region"]

    VerdictBlock --> PairCheck{"category.isAlwaysOnPair?"}
    PairCheck -->|No| ExplanationOnly["Show explanation paragraph only"]
    PairCheck -->|Yes| GetVerdict{"conflict.verdict"}
    GetVerdict --> Winner[".winner -> displayOwner + layer explanation"]
    GetVerdict --> Tied[".tied -> localized tied message"]
    GetVerdict --> MenuOrder[".menuOrder -> localized menu-order message"]

    Members --> ForEach["For each item:<br/>ShortcutLayer.classify(item)"]
    LiveTest --> CheckState{"state.liveTestState"}
    CheckState --> Listening["listening -> spinner + cancel"]
    CheckState --> Finished["finished -> LiveTestCallout"]
    CheckState --> Unavailable["unavailable -> reason text"]
    CheckState --> Idle["idle -> start button"]
```

**Diagram sources**
- [ConflictRowView.swift:15-200](file://Kaname/UI/Settings/ConflictRowView.swift#L15-L200)

**Section sources**
- [ConflictRowView.swift:1-258](file://Kaname/UI/Settings/ConflictRowView.swift#L1-L258)

## Dependency Analysis

The dependency graph is intentionally layered: pure values depend only on `Foundation` and adjacent value types; the engine depends on those values plus the loader and state; services depend only on value types and a thin JSON store; the UI depends on state, localization, and formatting helpers.

```mermaid
classDiagram
    class BindingItem {
        +String id
        +KeyChord chord
        +String title
        +[String] group
        +Bool isEnabled
        +BindingSource source
        +String? appBundleID
        +String? axPath
        +ConfigTool? configTool
        +String usageKey
        +makeID(...) String
        +makeUsageKey(...) String
    }

    class ShortcutLayer {
        +Int rawValue
        +classify(item) ShortcutLayer
        +isAlwaysOn Bool
        +isSystemLayer Bool
        +badgeKey L10nKey
        +explanationKey L10nKey
    }

    class ConfigTool {
        +displayName String
        +layer ShortcutLayer
        +relativeSearchPaths [String]
    }

    class ConflictCategory {
        +labelKey L10nKey
        +explanationKey L10nKey
        +isRealConflict Bool
        +isAlwaysOnPair Bool
        +classify(items) ConflictCategory
    }

    class LayerVerdict {
        +winningItemID String?
        +layer ShortcutLayer?
        +evaluate(items) LayerVerdict?
    }

    class BindingConflict {
        +String id
        +String chordKey
        +[BindingItem] items
        +category ConflictCategory
        +verdict LayerVerdict?
        +ownerCount Int
        +alwaysOnItems [BindingItem]
        +appBundleIDs Set~String~
        +scoped(to) BindingConflict
    }

    class ConflictCenter {
        +loadCached() void
        +prepare() void
        +rescan() void
        +recompute(items) void
        +ownerOptions [ConflictOwnerFilter]
    }

    class ConflictCache {
        +currentVersion Int
        +load() ConflictCachePayload?
        +save(conflicts, at) void
    }

    class ConflictRowView {
        +body View
    }

    ConfigTool --> ShortcutLayer : "decides layer"
    BindingItem --> ConfigTool : "owns"
    BindingConflict --> BindingItem : "aggregates"
    BindingConflict --> ConflictCategory : "computes"
    BindingConflict --> LayerVerdict : "computes"
    ConflictCategory --> ShortcutLayer : "uses for alwaysOn / isSystemLayer"
    LayerVerdict --> ShortcutLayer : "compares layers"
    ConflictCenter --> BindingConflict : "produces"
    ConflictCenter --> ConflictCache : "persists"
    ConflictRowView --> BindingConflict : "renders"
    ConflictRowView --> ShortcutLayer : "classifies members"
```

**Diagram sources**
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [ShortcutLayer.swift:1-87](file://Kaname/Core/Pure/ShortcutLayer.swift#L1-L87)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [ConflictDetector.swift:1-321](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L321)
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)
- [ConflictCache.swift:1-42](file://Kaname/Core/Services/ConflictCache.swift#L1-L42)
- [ConflictRowView.swift:1-258](file://Kaname/UI/Settings/ConflictRowView.swift#L1-L258)

No circular dependencies exist. The only reference cycle risk — a closure back into the engine — is already avoided by capturing `ownerName` weakly on the caller side, as documented in `ConflictCenter`'s property comments.

**Section sources**
- [ConflictDetector.swift:1-321](file://Kaname/Core/Pure/ConflictDetector.swift#L1-L321)
- [ConflictCenter.swift:1-229](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L229)

## Performance Considerations

The conflict subsystem contains several deliberate performance safeguards:

- **Caching avoids repeated AX walks.** `conflicts-cache.json` is read once at launch. Without it, opening the Conflicts page triggers a fifteen-application Accessibility traversal, which is the single most expensive thing the page can do.
- **Throttled publication.** `publishIfDue(_:)` caps redraws to one per second. Sixteen redraws of a few hundred-card list is exactly the stall the gate prevents.
- **Background work on a utility task.** `rescan()` detaches a utility-priority `Task`, so the AX walk and per-app catalog loading never block the main thread.
- **Derived state stays derived.** `category`, `verdict`, `ownerCount`, `appBundleIDs`, and `alwaysOnItems` are properties recomputed on access, not stored fields. `CachedConflict` serializes only `chordKey` and `items`, so the cost of reconstruction is paid on demand rather than at write time.
- **Identifier uniqueness.** `BindingItem.id` includes chord, title, group, source, app bundle ID, tool, and AX path, so dynamic menus with repeated names do not merge rows incorrectly.
- **Ownership calculation uses distinct owners.** `ownerCount` collapses all items of one tool or one app into a single count, so a tool that registers the same chord twice does not inflate the severity ranking.

A subtle consequence of caching plus throttling is that intermediate results are published but never persisted unless the run completes. If a user interrupts a long scan or the process exits mid-traversal, the cache retains its previous contents — a safe degradation rather than a half-populated result.

**Section sources**
- [ConflictCenter.swift:110-150](file://Kaname/Core/Engine/ConflictCenter.swift#L110-L150)
- [ConflictCache.swift:1-42](file://Kaname/Core/Services/ConflictCache.swift#L1-L42)
- [BindingItem.swift:75-115](file://Kaname/Core/Pure/BindingItem.swift#L75-L115)

## Troubleshooting Guide

### "No winner" appears on a row — is this wrong?

No. This is the intended behavior of `LayerVerdict.evaluate` when `contenders.count > 1`. When two registered owners sit on the same layer, the true tiebreaker is registration order at runtime, and no persisted record captures that order. The verifier therefore returns `.tied(itemIDs, layer)` and `ConflictRowView` prints the localized tied message instead of guessing.

This is why category and verdict are kept separate. Two `.systemVsTool` rows can look similar but one resolves to `.winner` and the other to `.tied` — the former has a deterministically lower layer, the latter shares the bottom of the stack with another tool. The verdict row is the honest answer; the live-test callout is the way to settle the tie empirically.

### A conflict disappears after I change a setting or enable a scanner

`conflicts-cache.json` is consulted before any scan. If a previously written cache exists, `prepare()` populates `EngineState.crossAppConflicts` from it and returns without scanning. Therefore:

- Changes to external scanner toggles take effect only on the next `rescan`, not instantly.
- Editing a Karabiner rule, adding a Hammerspoon mapping, or installing a new tool requires a fresh scan before the corresponding row appears or the classification updates.
- `rescan()` is safe to call repeatedly — it cancels the previous task first.

To force a refresh, navigate away and back, or trigger a rescan through the engine so `loadCached` sees an empty state.

### A stale row remains visible

Stale rows come from one of three causes:

1. **A previous incomplete scan left a cache entry.** `ConflictCache.save` runs only for `.complete`. If the process terminated during a `.partial` run, the older file is still loaded. Deleting `conflicts-cache.json` forces regeneration.
2. **An owner filter points at an app that is no longer present.** `resetOwnerFilterIfGone()` handles this by falling back to `.all`, but the underlying conflict list is rebuilt from `EngineState.crossAppConflicts`, so a cached stale list can surface if `prepare()` was never re-run.
3. **Menu-scan fingerprints changed without a rescan.** Per-app catalogs go through `CatalogLoader` with its own policy (`MenuCachePolicy.schemaVersion = 6`, fingerprinting by `showAppleMenu`). A change in Apple-menu visibility invalidates the menu cache, and only a catalog reload picks up the difference.

### External scanner results never appear

Confirm the scanner contributes to `state.configBindings`. External bindings are consumed through `externalBindings`, which is reconstructed from `state.systemBindings + state.configBindings` on every call site. If a scanner is disabled, its entries never enter `externalBindings`, so `detectConflicts` never sees them and no conflict row is produced — this is correct behavior, not a bug.

### Permission-denied applications reduce coverage

When `catalogItems(for:)` returns a snapshot whose `state == .permissionDenied`, `rescan()` increments `failures` rather than `successes`. A partially-failed scan produces a `.partial` outcome, which skips `ConflictCache.save`. The user sees fewer findings and a failure count, and the previous cache remains intact.

### Duplicate rows for the same chord

`ConflictDetector` deduplicates by `id` and requires more than one distinct title inside a bucket. If two `BindingItem` rows have identical `id`, title, group, source, app, tool, and AX path, only one survives — this is intentional and prevents a genuine app-menu row from being reported as conflicting with itself. Rows that differ anywhere in that tuple survive and are grouped correctly.

**Section sources**
- [ConflictDetector.swift:220-321](file://Kaname/Core/Pure/ConflictDetector.swift#L220-L321)
- [ConflictCenter.swift:52-150](file://Kaname/Core/Engine/ConflictCenter.swift#L52-L150)
- [ConflictCache.swift:1-42](file://Kaname/Core/Services/ConflictCache.swift#L1-L42)
- [BindingItem.swift:75-115](file://Kaname/Core/Pure/BindingItem.swift#L75-L115)
- [ConflictAnalysisTests.swift:70-150](file://Tests/KanameCoreTests/ConflictAnalysisTests.swift#L70-L150)

## Conclusion

The conflict pipeline separates concerns sharply enough that each stage can be reasoned about independently. `ConflictDetector` performs pure grouping and classification, `LayerVerdict` makes a conservative best-guess selection and explicitly reports ties, `ConflictCenter` coordinates scanning and persistence, `ConflictCache` provides a versioned low-cost read path, and `ConflictRowView` renders the diagnosis without re-implementing any of the logic.

The single most important conceptual point for users and maintainers alike is that **a category is not a severity**. Categories tell you who collides; severity was a flat historical ordering that this rewrite abandoned in favor of actionable pairing labels. When two registered owners share the exact same chord, there is genuinely no winner at the classification level, and `LayerVerdict.evaluate` returns the tied verdict with registration order as the implicit runtime tiebreaker. A "no winner" row is the system admitting it cannot distinguish two equal hooks — and offering the live-test callout so the user can observe the actual keypress behavior instead.

`conflicts-cache.json` is the bridge between "the scan happened once" and "the page opens instantly." It survives across launches, degrades safely on schema mismatch, and is only overwritten when a full scan succeeds. Understanding when a re-scan is required — after changing a scanner toggle, adding a binding, or editing a tool config — is the difference between chasing a phantom bug and clicking refresh.