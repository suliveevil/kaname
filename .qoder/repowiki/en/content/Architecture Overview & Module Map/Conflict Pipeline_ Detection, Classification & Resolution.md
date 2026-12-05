# Conflict Pipeline: Detection, Classification & Resolution

<cite>
**Referenced Files in This Document**
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [ConflictCenter.swift](file://KanamCore/Engine/ConflictCenter.swift)
- [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift)
- [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift)
- [ComboLookupBanner.swift](file://Kaname/UI/Overlay/ComboLookupBanner.swift)
- [LiveTestCoordinator.swift](file://Kaname/Core/Engine/LiveTestCoordinator.swift)
- [ShortcutTester.swift](file://Kaname/Core/Input/ShortcutTester.swift)
- [LiveTestVerdict.swift](file://Kaname/Core/Pure/LiveTestVerdict.swift)
- [TapHealth.swift](file://Kaname/Core/Pure/TapHealth.swift)
- [TapDiagnostics.swift](file://Kaname/Core/Pure/TapDiagnostics.swift)
- [ShortcutLayer.swift](file://Kaname/Core/Pure/ShortcutLayer.swift)
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)
- [KarabinerScanner.swift](file://Kaname/Core/Pure/KarabinerScanner.swift)
- [SkhdScanner.swift](file://Kaname/Core/Pure/SkhdScanner.swift)
- [KeyboardMaestroScanner.swift](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift)
- [BetterTouchToolScanner.swift](file://Kaname/Core/Pure/BetterTouchToolScanner.swift)
- [HammerspoonScanner.swift](file://Kaname/Core/Pure/HammerspoonScanner.swift)
- [AlfredScanner.swift](file://Kaname/Core/Pure/AlfredScanner.swift)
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

The conflict pipeline answers one question users ask constantly: *"who is stealing my ⌘⇧4?"* It takes a set of bindings discovered by scanning application menus and third-party tool configuration files, classifies each clash, resolves the likely winner, persists the result on disk, and exposes it in the Settings → Conflicts page. A second branch — `ComboLookup` — answers the same "who owns this combo?" question inline inside the search palette, so a user typing a literal shortcut gets a direct answer rather than an empty list.

A third branch is the live shortcut test. Because `LayerVerdict` reasons from config files and can only guess, `ShortcutTester` installs two listen-only event taps (one at the head of the macOS event chain and one at the tail) and records whether the key survived to the end. `LiveTestCoordinator` orchestrates that session and produces a `LiveTestVerdict` that is either confirmed, informative, or inconclusive.

This document traces the full flow: `ConflictDetector.classify(items)` → `LayerVerdict.evaluate` → persistence in `ConflictCache` (`conflicts-cache.json`) → display in Settings → Conflicts, with emphasis on the external scanners, `ComboLookup`, and the live test.

## Project Structure

The conflict pipeline spans four layers of the codebase:

| Layer | Responsibility | Representative Files |
| --- | --- | --- |
| **Pure classification** | Deterministic, no-I/O decisions about who wins and what kind of clash it is | `ConflictDetector.swift`, `ShortcutLayer.swift` |
| **Aggregation & scanning** | Coordinates catalog scans, collects external bindings, builds conflicts | `ConflictCenter.swift`, `CatalogCoordinator.swift` |
| **External scanners** | Parse per-tool config files into canonical `ConfigBinding` rows | `KarabinerScanner.swift`, `SkhdScanner.swift`, `KeyboardMaestroScanner.swift`, `BetterTouchToolScanner.swift`, `HammerspoonScanner.swift`, `AlfredScanner.swift`, `ConfigFileScanner.swift` |
| **Persistence & UI** | Disk cache, lookup banner, live test orchestration, verdict presentation | `ConflictCache.swift`, `ComboLookupBanner.swift`, `LiveTestCoordinator.swift`, `ShortcutTester.swift`, `LiveTestVerdict.swift` |

```mermaid
graph TB
    subgraph "Scanning"
        CC["ConflictCenter<br/>rescan() / prepare()"]
        CL["CatalogLoader<br/>menu scan per app"]
        CS["ConfigFileScanner.scan()<br/>external tools"]
    end

    subgraph "Classification"
        CD["ConflictDetector.conflicts(in:external:)"]
        CV["LayerVerdict.evaluate(items)"]
        CAT["ConflictCategory.classify(items)"]
        SL["ShortcutLayer.classify(item)"]
    end

    subgraph "Persistence"
        CF["ConflictCache<br/>conflicts-cache.json"]
    end

    subgraph "Presentation"
        SETTINGS["Settings → Conflicts"]
        LOOKUP["ComboLookupBanner<br/>search palette"]
        TEST["LiveTestCoordinator + ShortcutTester"]
    end

    CL --> CC
    CS --> CC
    CC --> CD
    CD --> CAT
    CD --> CV
    CV --> SL
    CC --> CF
    CF --> SETTINGS
    CD --> SETTINGS
    CD --> LOOKUP
    TEST --> SETTINGS
```

**Diagram sources**
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift)

**Section sources**
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift)

## Core Components

### ConflictDetector and ConflictCategory

`ConflictDetector` is a static best-guess engine. It groups all bindings that share a chord cache key, then for each group computes two things independently:

- `category: ConflictCategory` — what *kind* of clash it is (which determines where the user has to go).
- `verdict: LayerVerdict?` — which binding most likely receives the combo, or why that cannot be said.

Both are derived properties on `BindingConflict` from its `items`; they are recomputed rather than stored so they can never drift out of sync with the data describing them. The `ownerCount` counts distinct owners, not distinct items — one tool binding the same combo twice is still one owner, because universal boilerplate shared by many owners is weaker evidence than a combo two unrelated owners happened to pick.

`ShortcutLayer` is the ranking substrate. Ordering is by raw value: lower means earlier in the stack, hence more likely to win. The five meaningful positions are driver (Karabiner), event tap (skhd, BTT, Keyboard Maestro), system, global hotkey (Hammerspoon, Alfred), other-global (any always-on tool whose hook point cannot be told from config), and menu item (frontmost-app-only). Note that the "tied" verdict exists precisely because two bindings on the same layer are decided by registration order, which no config file records.

**Section sources**
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [ShortcutLayer.swift](file://Kaname/Core/Pure/ShortcutLayer.swift)

### LayerVerdict

`LayerVerdict.evaluate(items)` returns `nil` for empty input, otherwise:

1. Map every item to its `ShortcutLayer`.
2. Find the lowest layer present.
3. If the lowest layer is `.menuItem`, return `.menuOrder` — nothing global is involved and there is no stack to reason about; the frontmost app decides by walking its own menus.
4. Filter to contenders at the lowest layer. One contender → `.winner(itemID:layer:)`. Two or more → `.tied(itemIDs:layer:)`.

The distinction between "winner" and "tied" is central to the UX: when layers tie, registration order decides rather than severity. The comment in the source explains why `itemID`s are strings rather than `BindingItem` references: every copy of a binding is a different value across a rescan, so holding one would go stale the moment the user switches apps.

**Section sources**
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)

### External Scanners

All six scanners follow the same contract: a `scan(homeDirectory:fileManager:) -> [ConfigBinding]` entry point that locates the config file and delegates parsing to a pure function. This split makes parsers testable with fixtures instead of a real home directory.

| Scanner | Config format | Notable filtering rule |
| --- | --- | --- |
| Karabiner | JSON `profiles[].complex_modifications.rules[].manipulators` | Only rules with a mandatory modifier; bare-key remaps are skipped |
| Skhd | Text `skhdrc` | Mode blocks (`::` and `mode < ...`) skipped; line without ` - ` skipped |
| Keyboard Maestro | Plist `MacroGroups[].Macros[].Triggers` | Disabled groups/macros skipped; only `HotKey` trigger type |
| BetterTouchTool | SQLite `ZBTTBASEENTITY.ZACTIONDATA` | Read-only open; `BTTEnabled` flags; app-scoped triggers excluded |
| Hammerspoon | Lua `init.lua` | Variables skipped; only literal arguments resolved |
| Alfred | Per-workflow `info.plist` | `disabled` workflows skipped; empty `hotstring` skips unconfigured triggers |

`ConfigFileScanner.bindings(for:homeDirectory:)` is the dispatch table; `ConfigScanResult` aggregates per-tool counts plus unreadable tools.

**Section sources**
- [KarabinerScanner.swift](file://Kaname/Core/Pure/KarabinerScanner.swift)
- [SkhdScanner.swift](file://Kaname/Core/Pure/SkhdScanner.swift)
- [KeyboardMaestroScanner.swift](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift)
- [BetterTouchToolScanner.swift](file://Kaname/Core/Pure/BetterTouchToolScanner.swift)
- [HammerspoonScanner.swift](file://Kaname/Core/Pure/HammerspoonScanner.swift)
- [AlfredScanner.swift](file://Kaname/Core/Pure/AlfredScanner.swift)
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)

### ComboLookup

`ComboLookup` answers "what uses this combo?" directly, rather than requiring the user to hunt through a conflict list. Its strict parser requires at least one modifier and exactly one key token, so a bare word like `safari` falls through as plain text search rather than a phantom combo. Lookup deduplicates by binding id in input order, so a caller handing the same row twice sees it once.

The search palette integration lives in `ComboLookupBanner`: if the answer is `.free`, it shows a checkmark icon and a "free" headline; if claimed by one owner, it names the owner; if owned by multiple, it names the count of distinct printed lines (the banner itself handles de-duplication of repeated sources). Named ownership is only rendered when there are three or fewer distinct items; longer lists belong in the results below the banner.

**Section sources**
- [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift)
- [ComboLookupBanner.swift](file://Kaname/UI/Overlay/ComboLookupBanner.swift)

### Live Test Coordination

`LiveTestCoordinator` is the single orchestrator. On `start(for:)` it dismisses any panel, calls `tester.start(for:)`, and writes the tester's state into `state.liveTestState`. The coordinator is also responsible for polling: `startCountdown()` launches a task that sleeps 500 ms and pulls the tester's current state whenever it changes. The tester owns the timing and mutates its own state, so published state must be polled rather than pushed.

`verdict(for:)` asks the tester for a `LiveTestVerdict` given the catalog items plus external bindings, passing an `ownerNameForBundleID` closure. `chord` reports which combo the tester is busy with, so a row knows whether its countdown belongs to it.

**Section sources**
- [LiveTestCoordinator.swift](file://Kaname/Core/Engine/LiveTestCoordinator.swift)

## Architecture Overview

```mermaid
sequenceDiagram
    participant User as "User"
    participant Settings as "Settings → Conflicts"
    participant Center as "ConflictCenter"
    participant Loader as "CatalogLoader"
    participant Detector as "ConflictDetector"
    participant Verdict as "LayerVerdict"
    participant Cache as "ConflictCache"

    User->>Settings: Open Conflicts page
    Settings->>Center: prepare()
    Center->>Cache: loadCached()
    alt cache present and schema matches
        Cache-->>Center: payload.conflicts
        Center->>Settings: crossAppConflicts populated
    else cache absent or stale
        Center->>Loader: load(app, query) per running app
        Loader-->>Center: [BindingItem], ScanState
        Center->>Detector: detectConflicts(in:items, externals:)
        Detector->>Verdict: evaluate(items)
        Verdict-->>Detector: LayerVerdict
        Detector-->>Center: [BindingConflict]
        Center->>Cache: save(conflicts, scannedAt)
        Center->>Settings: crossAppConflicts
    end
```

**Diagram sources**
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift)

## Detailed Component Analysis

### The Full Detection Flow

```mermaid
flowchart TD
    Start(["ConflictCenter.rescan()"]) --> Gather["Collect externalBindings = state.systemBindings + state.configBindings"]
    Gather --> AppLoop{"More running apps?"}
    AppLoop -->|No| Publish["publishIfDue(builder.sorted())"]
    AppLoop -->|Yes| Catalog["catalogItems(for:app) via CatalogLoader"]
    Catalog --> Detect["detectConflicts(in:items, externals:externals)"]
    Detect --> Builder["CrossAppConflictBuilder.addGlobal(...) / add(...)"]
    Builder --> AppLoop
    Publish --> Outcome{"Scan outcome"}
    Outcome -->|complete| Save["ConflictCache.save(conflicts, scannedAt)"]
    Outcome -->|partial| Write["Write findings without saving"]
    Outcome -->|failed| Clear["Clear crossAppConflicts"]
    Save --> End(["Page displays conflicts"])
    Write --> End
    Clear --> End
```

**Diagram sources**
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift)

### Classification Decision Logic

The decision path for a grouped combo runs through `ConflictCategory.classify(items)`:

1. Classify every item into a `ShortcutLayer`.
2. Count how many are always-on (i.e., not `.menuItem`).
3. If zero always-on bindings exist, return `.menuOrder`.
4. Split always-on into `systemCount` (`.isSystemLayer`) and `toolCount` (always-on minus system).
5. If exactly one always-on binding exists, return `.systemShadow` or `.toolShadow` depending on `systemCount`.
6. If all always-on bindings come from one tool (`tools.count == alwaysOn.count && Set(tools).count == 1`), return `.toolSelfOverlap`.
7. If `toolCount == 0`, return `.systemVsSystem`.
8. If `systemCount == 0`, return `.toolVsTool`.
9. Otherwise return `.systemVsTool`.

Consequently:

| Always-on sides | Resulting category | Fix location |
| --- | --- | --- |
| None | `.menuOrder` | System Settings → Keyboard → Shortcuts (menu order) |
| One, system | `.systemShadow` | System Settings → Keyboard → Shortcuts |
| One, tool | `.toolShadow` | That tool's configuration |
| One tool, two rules | `.toolSelfOverlap` | That tool's configuration |
| Two, both system | `.systemVsSystem` | System Settings → Keyboard → Shortcuts |
| Two, both tool | `.toolVsTool` | Each tool's configuration |
| One system + one tool | `.systemVsTool` | Both System Settings and the tool's configuration |

### Classification Decision Table with Examples

| Example inputs | `ConflictCategory` | `LayerVerdict` | Interpretation |
| --- | --- | --- | --- |
| Menu item in Safari + menu item in Chrome for ⌘⇧4 | `.menuOrder` | `.menuOrder` | Frontmost app wins; no action needed |
| macOS screenshot shortcut + app menu item | `.systemShadow` | `.winner(menuItem)` or `.tied` | macOS shadows the menu item; fix in System Settings |
| Karabiner rule + app menu item | `.toolShadow` | `.winner(karabiner)` | Karabiner intercepts before the app menu; fix in Karabiner |
| Same Karabiner rule duplicated | `.toolSelfOverlap` | `.tied(two karabiner ids, layer.eventTap)` | One of Karabiner's own rules is dead; fix inside Karabiner |
| Two macOS symbolic hotkeys | `.systemVsSystem` | `.tied(two system ids, layer.system)` | Rare but real; untangle in System Settings |
| skhd rule + BTT rule | `.toolVsTool` | `.tied(two tool ids, layer.eventTap)` | Registration order decides; watch a real press |
| System symbolic + skhd rule | `.systemVsTool` | `.tied(system + skhd ids, layers mixed)` | Bites in every app; fix on both sides |
| Two BTT rules for the same combo | `.toolSelfOverlap` | `.tied(two BTT ids, layer.eventTap)` | Inside BTT config; one rule shadowed by another |
| Menu item + system symbolic (no other side) | `.systemShadow` | depends | macOS wins the menu item; see `systemVsSystem` column for ordering notes |
| Three tools, one layer | `.toolVsTool` | `.tied(all ids, layer.eventTap)` | Registration order decides among all |

Note that `LayerVerdict.winner` requires a single contender at the lowest layer. When two bindings share `.eventTap` (both are CGEvent taps, as with skhd and BetterTouchTool), the verdict is `.tied` and registration order is the real tiebreaker.

**Section sources**
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [ShortcutLayer.swift](file://Kaname/Core/Pure/ShortcutLayer.swift)

### ConflictCenter Scanning Lifecycle

`ConflictCenter` is `@MainActor`. It keeps `state.systemBindings + state.configBindings` available as `externalBindings`, reads the cached payload via `loadCached()`, and offers `prepare()` (cache-first, scan if empty) and `rescan()` (always scan). `rescan()`:

- Cancels any existing refresh task.
- Filters out the own process from running apps.
- Sets scanning state, resets counters, and clears `lastPublish`.
- Runs a background `Task` that first adds a "global" conflict block built from `[]` items plus externals, then iterates every running app, loading its catalog and appending per-app conflicts with `keepingAppsOnly: true`.
- Publishes at most once per second via `publishIfDue(_:)`, throttling redraws.
- On completion, writes the conflict list to `ConflictCache` only for a fully successful scan, sets `crossAppScannedAt`, updates failed-app counts, resets owner filters if the current owner disappeared, and logs a diagnostic.

`recompute(items:)` is the companion used after a catalog change; it feeds `state.items` plus `externalBindings` into `ConflictDetector.conflicts(in:external:)` and rebuilds `state.conflictIDs`.

**Section sources**
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)

### Persistence in ConflictCache

`ConflictCache` stores only `chordKey` and `items` per finding, because `category` and `verdict` are derived state. `currentVersion` is a schema guard: on load, payloads with a mismatched `schemaVersion` are ignored rather than deserialized incorrectly. `save(_:at:)` is invoked from `ConflictCenter.rescan()` on completion.

**Section sources**
- [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift)

### CatalogCoordinator Control Over External Sources

`CatalogCoordinator` owns the generation counters and stale-result guards that make slow scans harmless. Key behaviors:

- `reload(force:preserveOnEmpty:)` increments `state.catalogGeneration`, loads a snapshot via `CatalogLoader.load(app:query:)`, and early-returns if previewing or if a newer generation has already superseded it.
- If the new catalog is empty but the previous one was non-empty, it keeps the previous catalog instead of blanking the panel (`CatalogPublishPolicy.keepsPrevious(...)`).
- After publishing, it calls `recomputeConflicts(snapshot.items)`, clears `state.searchCorpus` and `state.panelFilterCorpus`, and publishes input state plus rebuilds the panel and search.
- `evaluateExclusion()` marks `state.isFrontAppExcluded` from `state.settings.excludedBundleIDs`; when true, it dismisses the panel.
- `clearForIdentityChange()` wipes catalog, size, scan state, ordered hits, search corpus, **conflicts**, and `conflictIDs` — important after a process identity change.
- `invalidateAll()` is documented as wiping every cached scan in memory and on disk, called after a settings reset where fingerprints alone cannot be trusted.

External-source participation flows through `ConfigFileScanner.scan(homeDirectory:tools:)`, which defaults to `ConfigTool.allCases`. Disabling a tool removes it from `tools`, so its bindings never enter `externalBindings` and therefore never participate in conflict resolution.

**Section sources**
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)

### ComboLookup Integration with the Search Palette

The palette asks `ComboLookup.answer(forQuery:in:)`. If the query parses into a chord, it returns `.claimed(chord, owners:)` or `.free(chord)`. The banner renders accordingly:

- Free → checkmark icon, secondary text color, headline from `comboLookupFree`.
- Claimed by one → headline formatted with the owner name via `engine.displayOwner(of:)`.
- Claimed by many → headline counts *distinct* printed lines (de-duplicated by owner + title), because the same source can be reported twice for the same chord.
- Owners are listed individually only when there are three or fewer; beyond that, details belong in the results below the banner.

**Section sources**
- [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift)
- [ComboLookupBanner.swift](file://Kaname/UI/Overlay/ComboLookupBanner.swift)

### Live Shortcut Test

```mermaid
sequenceDiagram
    participant Row as "Conflict row"
    participant LC as "LiveTestCoordinator"
    participant ST as "ShortcutTester"
    participant Engine as "EngineState"
    participant OS as "macOS Event Chain"

    Row->>LC: start(for: chord)
    LC->>ST: start(for: chord)
    ST->>OS: installTaps() (head + tail, listen-only)
    ST->>Engine: state.liveTestState = testing
    Loop while listening
        ST->>OS: observeAtHead(chord)
        OS-->>ST: head tap fires
        ST->>Engine: machine.tick(remaining)
        ST->>OS: observeAtTail(chord)
    end
    ST->>ST: settle() after settleNanoseconds
    ST->>LC: machine.state updated
    Row->>LC: verdict(for: chord)
    LC->>ST: verdict(for:items:)
    ST-->>LC: LiveTestVerdict
    LC-->>Row: verdict displayed
```

**Diagram sources**
- [LiveTestCoordinator.swift](file://Kaname/Core/Engine/LiveTestCoordinator.swift)
- [ShortcutTester.swift](file://Kaname/Core/Input/ShortcutTester.swift)

`LiveTestObservation` captures the actual pressed chord, whether it reached the tail, the activated app name/bundle ID, and the frontmost app at arrival time. `LiveTestVerdict` branches on that observation against the expected chord:

| Observation outcome | `LiveTestVerdict` | Tone |
| --- | --- | --- |
| No observation | `.nothingSeen` | `.inconclusive` |
| Chord rewritten (expected ≠ observed) | `.rewritten(expected, observed)` | `.informative` |
| Did not reach tail | `.swallowedByTap(candidates:)` | `.confirmed` if exactly one candidate, else `.informative` |
| App activated and matches a known owner | `.reachedApp(itemID, ownerName, cameToFront:)` | `.confirmed` if came to front, else `.informative` |
| App activated but unregistered | `.unregisteredApp(name:)` | `.informative` |
| Survived taps and matched a menu item | `.reachedApp(...)` with `cameToFront: false` | `.informative` |
| Survived taps with no match | `.survivedUnclaimed(ruledOut:)` | `.inconclusive` |

`TapHealth` manages re-enabling a disabled event tap. The policy is deliberately conservative: `backoff` contains a single zero-second delay, meaning one re-enable attempt is the entire budget. After `giveUpAfter` disables (backoff length + 1) with no sustained service, recovery stops. `recordEvent` only resets the disable counter if the tap has been serving longer than `recoveryWindow` (60 seconds); events during the recovery window are dismissed as trickle rather than proof of health. `TapDiagnostics` records `attempt`, `trusted`, `enabled`, `stoodForMilliseconds`, and the chosen recovery, producing a single deterministic log line.

**Section sources**
- [LiveTestVerdict.swift](file://Kaname/Core/Pure/LiveTestVerdict.swift)
- [TapHealth.swift](file://Kaname/Core/Pure/TapHealth.swift)
- [TapDiagnostics.swift](file://Kaname/Core/Pure/TapDiagnostics.swift)

## Dependency Analysis

```mermaid
classDiagram
    class ConflictCenter {
        +EngineState state
        +CatalogLoader catalogLoader
        +Function ownerName
        +loadCached()
        +prepare()
        +rescan()
        +recompute(items)
        +resetOwnerFilterIfGone()
        +ownerOptions
    }

    class ConflictDetector {
        +static conflicts(in, external)
        +static classify(items) ConflictCategory
    }

    class LayerVerdict {
        +static evaluate(items) LayerVerdict?
        +winningItemID String?
        +layer ShortcutLayer?
    }

    class ConflictCategory {
        +static classify(items) ConflictCategory
        +labelKey L10nKey
        +explanationKey L10nKey
        +isRealConflict Bool
        +isAlwaysOnPair Bool
    }

    class ConflictCache {
        +static load() ConflictCachePayload?
        +static save(conflicts, at)
        +static fileURL URL
    }

    class ComboLookup {
        +static answer(forQuery, in) Answer?
        +static owners(of, in) [BindingItem]
    }

    class LiveTestCoordinator {
        +start(for chord)
        +cancel()
        +verdict(for chord) LiveTestVerdict?
        +chord KeyChord?
        +startCountdown()
    }

    class ShortcutTester {
        +start(for chord)
        +cancel()
        +verdict(for, items, ownerNameForBundleID) LiveTestVerdict?
        +testedChord KeyChord?
        +state ShortcutTestState
    }

    class ShortcutLayer {
        +static classify(item) ShortcutLayer
        +isAlwaysOn Bool
        +isSystemLayer Bool
    }

    class ConfigFileScanner {
        +static scan(homeDirectory, tools) ConfigScanResult
        +static bindings(for tool, homeDirectory) [ConfigBinding]
    }

    ConflictCenter --> ConflictDetector : "uses"
    ConflictDetector --> ConflictCategory : "classifies"
    ConflictDetector --> LayerVerdict : "resolves"
    LayerVerdict --> ShortcutLayer : "ranks"
    ConflictCenter --> ConflictCache : "persists"
    ConfigFileScanner --> ConflictDetector : "feeds external bindings"
    LiveTestCoordinator --> ShortcutTester : "orchestrates"
    LiveTestCoordinator --> ConflictDetector : "uses items for verdict"
```

**Diagram sources**
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)
- [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift)
- [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift)
- [LiveTestCoordinator.swift](file://Kaname/Core/Engine/LiveTestCoordinator.swift)
- [ShortcutTester.swift](file://Kaname/Core/Input/ShortcutTester.swift)
- [ShortcutLayer.swift](file://Kaname/Core/Pure/ShortcutLayer.swift)
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)

The coupling is intentionally shallow. `ConflictDetector`, `LayerVerdict`, `ConflictCategory`, and `ShortcutLayer` have no dependencies on I/O or UI, making them directly unit-testable. `ConflictCenter` and `LiveTestCoordinator` depend on `EngineState` only — they produce values rather than holding them.

**Section sources**
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [ConflictDetector.swift](file://Kaname/Core/Pure/ConflictDetector.swift)

## Performance Considerations

Several deliberate optimizations shape the pipeline's performance:

- **Throttled publication.** `publishIfDue(_:)` publishes at most once per second. Sixteen redraws of a few hundred cards would stall the UI far more than waiting one second; the first is detached from the main thread, the second is throttled.
- **Background conflict computation.** `detectConflicts(in:externals:)` runs in an `await Task.detached(priority: .utility)`, so building a 2,500-item catalog is off the main thread while grouping it remains on the main thread — and neither redrawing a findings list is cheap.
- **Single-scan persistence.** The expensive part is walking every running app's menu bar. `ConflictCache.save(_:_:)` writes once; subsequent opens read one small JSON file, turning a potentially slow page into an instant one.
- **Stale-generation suppression.** `CatalogCoordinator.reload(force:preserveOnEmpty:)` compares `generation` against `state.catalogGeneration` and drops any scan whose request is no longer newest, preventing a slow previous scan from clobbering a fresh result.
- **Backoff-restricted re-enable.** `TapHealth.giveUpAfter` equals `backoff.count + 1`. After the single allowed re-enable fails, the tap is torn down rather than retried, avoiding indefinite stalls.
- **One-row de-duplication.** `ComboLookup.owners(of:in:)` deduplicates by binding id in input order; callers may hand the same row in twice (palette asks with its own list plus external sources, and the unscoped list already contains system and tool rows).
- **Size-gated scanning.** `BetterTouchToolScanner.scan` refuses anything larger than `ConfigFileScanner.maxConfigBytes` (50 MiB) before opening the store; oversized configs are treated as unreadable rather than allocating memory for them.

[No sources needed since this section provides general guidance based on verified implementation behavior]

## Troubleshooting Guide

### False Positives

A "false positive" in the conflict pipeline usually means a category was assigned to bindings that do not actually collide at runtime. Common causes and remedies:

- **Menu-order collisions misreported as conflicts.** `.menuOrder` carries `isRealConflict = false`, so it appears only as explanatory context. Verify that the owning app's menu bar is visible; if the app has no exposed menu bar, `CatalogCoordinator.reload` logs `no menu bar exposed and built-in catalog is off: the panel will be empty (bundle=...)`.
- **App-scoped BTT triggers masquerading as always-on.** `BetterTouchToolScanner.bindings(from rows:)` walks the parent chain and excludes any scope that is not `BT.G`. Confirm the container resolution succeeds; a broken parent chain keeps the row (global assumption), which is intentional because most BTT shortcuts are global.
- **Hammerspoon variables not resolved.** Any bind whose modifiers or key come from a variable is skipped, because a half-resolved modifier set would claim a conflict for a combo that is not being pressed. Check that the `hs.hotkey.bind(...)` arguments are literals.
- **Skhd mode bindings.** Lines containing `::` or ` < ` are skipped entirely, because a mode binding only fires after another key armed it. Listing it as always-on would be wrong.

### Missing Owners

When a combo looks like a free combo in the conflict list but behaves differently:

- **Check `ComboLookup` directly.** A combo with a single owner does not appear in the conflict list at all — that is by construction. Ask `ComboLookup.answer(forQuery:in:)` instead; the banner returns `.free` or `.claimed`, so a silent list does not mean "nobody wants this."
- **Verify the scan source.** `ConflictCenter.recompute(items:)` merges `state.catalog.items` with `externalBindings()`. If the external tool's config changed on disk but the catalog was not rescanned, `configBindings` will not include the new rule. Call `ConflictCenter.prepare()` or `rescan()` again.
- **Confirm the config file path.** All scanners use `ConfigFileScanner.firstExistingPath(...)` against their tool's declared relative search paths. A relocated bundle (as Alfred supports via `prefs.json`'s `current`) is handled by `AlfredScanner.workflowsDirectory(homeDirectory:fileManager:)` following the pointer first.

### Stale Caches After Reinstalling Tools

Reinstalling Karabiner, skhd, BTT, Hammerspoon, or Alfred leaves `conflicts-cache.json` behind with outdated chords. Resolution steps:

1. **Force a fresh scan.** `ConflictCenter.prepare()` calls `loadCached()` and then only scans if `state.crossAppConflicts.isEmpty`. If the stale payload survives, call `rescan()` explicitly; it cancels any in-flight task and rebuilds from scratch.
2. **Invalidate persisted state after settings reset.** `CatalogCoordinator.invalidateAll()` is the documented wipe of every cached scan in memory and on disk, used after a settings reset where fingerprints alone cannot be trusted to catch everything that changed.
3. **Watch the version guard.** `ConflictCache.currentVersion` is compared against `schemaVersion` on load; a mismatch returns `nil` and is treated as "nothing cached". If the cache is being silently ignored, verify the schema version matches the running build.
4. **Check scan outcome diagnostics.** `ConflictCenter.rescan()` logs `cross-app scan: N findings across M app(s)`. If `failures > 0`, some apps returned `.permissionDenied`; those do not contribute rows and the page should be understood as partial.
5. **Inspect the live test.** If the detected winner disagrees with reality, run the live test. A `.rewritten(expected, observed)` verdict means the key was rewritten below the event-tap layer. A `.nothingSeen` verdict means the listen window closed without a keypress — confirm the tester was active and focus was restored to the intended app via `stepAside()`.

**Section sources**
- [ConflictCache.swift](file://Kaname/Core/Services/ConflictCache.swift)
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [ComboLookup.swift](file://Kaname/Core/Pure/ComboLookup.swift)
- [AlfredScanner.swift](file://Kaname/Core/Pure/AlfredScanner.swift)

## Conclusion

The Kaname conflict pipeline is layered so that deterministic classification stays far from I/O: `ShortcutLayer` ranks, `ConflictCategory` names the pairing (not the severity), and `LayerVerdict` guesses the winner with explicit handling for the tie case where registration order rules. `ConflictCenter` coordinates scanning per running application plus six external scanners, throttles presentation, and persists a version-guarded cache under `conflicts-cache.json`. `ComboLookup` supplies the missing single-owner signal directly in the search palette, and `LiveTestCoordinator` + `ShortcutTester` provide the ground-truth complement — a live-observed verdict that supersedes the config-file guess wherever it can speak. Together these pieces let a user go from "this shortcut does not work" to a specific fix location, with a live test that names confidence rather than pretending certainty.

[No sources needed since this section summarizes without analyzing specific files]