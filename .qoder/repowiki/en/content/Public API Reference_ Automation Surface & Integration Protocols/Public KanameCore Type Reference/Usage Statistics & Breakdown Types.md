# Usage Statistics & Breakdown Types

<cite>
**Referenced Files in This Document **
- [UsageStatistics.swift](file://Kaname/Core/Pure/UsageStatistics.swift)
- [UsageBreakdown.swift](file://Kaname/Core/Pure/UsageBreakdown.swift)
- [UsageSorting.swift](file://Kaname/Core/Pure/UsageSorting.swift)
- [UsageStore.swift](file://Kaname/Core/Storage/UsageStore.swift)
- [RowRunner.swift](file://Kaname/Core/Engine/RowRunner.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [PanelSession.swift](file://Kaname/Core/Engine/PanelSession.swift)
- [UsageStatisticsTests.swift](file://Tests/KanameCoreTests/UsageStatisticsTests.swift)
- [UsageBreakdownTests.swift](file://Tests/KanameCoreTests/UsageBreakdownTests.swift)
- [UsageSortingTests.swift](file://Tests/KanameCoreTests/UsageSortingTests.swift)
- [PRIVACY.md](file://docs/en/PRIVACY.md)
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

The usage statistics domain models how often each shortcut or menu command is used and displays that information without touching storage. `UsageRecord` and `UsageStatistics` keep only identifiers, counts, and timestamps: no raw key events, no typed characters, and no document content are persisted. A fixed LRU cap of 800 records prevents unbounded growth while preserving the keys a user actually touches.

`UsageBreakdown` turns those stored records into `UsageEntry` rows for the Settings statistics tab. It joins per-app records with known bindings from the scan so a row can show title and chord; when an app has not been scanned in the current session, the count stays available but the title remains missing. `UsageSorting` orders every flat row by shortcut, app, description, recency, and final tie-break keys.

## Project Structure

```mermaid
graph TB
    Store["UsageStore<br/>per-user persistence"]
    Stats["UsageStatistics<br/>totalPresses + records"]
    Record["UsageRecord<br/>count + lastUsed"]
    Breakdown["UsageBreakdown<br/>records → UsageEntry"]
    Sorting["UsageSorting<br/>flat row ordering"]
    Runner["RowRunner / PanelSession<br/>call sites"]
    Privacy["PRIVACY.md<br/>data contract"]

    Stats --> Record
    Breakdown --> Stats
    Sorting --> Breakdown
    Store --> Stats
    Runner --> Store
    Privacy --> Store
    Privacy --> Stats
```

**Diagram sources **
- [UsageStatistics.swift:1-47](file://Kaname/Core/Pure/UsageStatistics.swift#L1-L47)
- [UsageBreakdown.swift:1-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L1-L81)
- [UsageSorting.swift:1-107](file://Kaname/Core/Pure/UsageSorting.swift#L1-L107)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [RowRunner.swift:254-327](file://Kaname/Core/Engine/RowRunner.swift#L254-L327)
- [PRIVACY.md:56-67](file://docs/en/PRIVACY.md#L56-L67)

`UsageStatistics` is intentionally free of storage dependencies. Its public surface is small enough to instantiate directly in unit tests while still describing the exact shape of what `UsageStore` later persists. The three layers below have separate responsibilities:

| Layer | Responsibility | Input | Output |
| --- | --- | --- | --- |
| Persistence | Load, schedule background writes, decode schema version | File on disk | `@Published` `statistics` |
| Key frequency model | Increment presses, update timestamps, enforce the LRU cap | `bundleID \| chord` string | Mutable `records` and `totalPresses` |
| Presentation | Build visible rows, recover chords, sort per column | Records plus known bindings | `UsageEntry` list |

**Section sources**
- [UsageStatistics.swift:1-47](file://Kaname/Core/Pure/UsageStatistics.swift#L1-L47)
- [UsageStore.swift:1-45](file://Kaname/Core/Storage/UsageStore.swift#L1-L45)
- [UsageBreakdown.swift:1-24](file://Kaname/Core/Pure/UsageBreakdown.swift#L1-L24)
- [PRIVACY.md:56-67](file://docs/en/PRIVACY.md#L56-L67)

## Core Components

### `UsageRecord(count: Int, lastUsed: Date)`

A single aggregate entry for one `usageKey`. Its fields describe how often a specific bundle–chord pair was exercised and when it was last touched.

| Field | Purpose | Complexity |
| --- | --- | --- |
| `count` | Accumulates presses for one usage key | Constant lookup and increment |
| `lastUsed` | Monotonic recency timestamp used for LRU ordering | Constant read and write |
| `Codable`, `Hashable`, `Sendable` | Supports JSON round-trip and concurrency boundaries | No additional computation cost at read/write time |

The record never contains a key event. Its identity is fully described by its enclosing dictionary key.

**Section sources**
- [UsageStatistics.swift:3-6](file://Kaname/Core/Pure/UsageStatistics.swift#L3-L6)
- [UsageStatisticsTests.swift:7-15](file://Tests/KanameCoreTests/UsageStatisticsTests.swift#L7-L15)

### `UsageStatistics(totalPresses: Int, records: [String: UsageRecord])`

This is the central key-frequency model:

- `totalPresses` is the global press counter across all usage keys.
- `records` maps each `bundleID|chord` string to a `UsageRecord`.
- `maxRecords = 800` is the hard cap enforced after every mutation.
- The struct is `nonisolated` and `Sendable`, so it can be built on the main actor and written from a utility dispatch queue.

#### Public API

| Method | Behavior | Mutation | Notes |
| --- | --- | --- | --- |
| `record(usageKey:at:)` | Increments existing count or creates a new record, updates `lastUsed`, increments `totalPresses`, then enforces the cap | Yes | Uses the supplied `Date`; defaults to now |
| `reset()` | Replaces `records` with an empty dictionary and clears `totalPresses` | Yes | Callers retain this as “press counters cleared”, not favorites removed |
| `prune()` | Sorts descending by `lastUsed` and keeps the most recent 800 entries | Yes | Returns early when under the cap |
| `record(for:)` | Lookup without mutation | No | Returns `nil` when the key is absent |
| `bundleID(fromUsageKey:)` | Extracts everything before the first separator | No | Returns `"*"` when splitting produces no fragment |

`prune()` sorts the dictionary entries once and rebuilds the dictionary through `Dictionary(uniqueKeysWithValues:)`. When the key count exceeds the cap, the least recently used entries are discarded.

```mermaid
flowchart TD
    Start(["Call record(usageKey, at)"]) --> Lookup["Look up existing UsageRecord"]
    Lookup --> Update["Increment count<br/>Update lastUsed"]
    Update --> Increment["Increment totalPresses"]
    Increment --> CheckCap{"records.count > 800?"}
    CheckCap -->|No| Done(["Return"])
    CheckCap -->|Yes| Sort["Sort records by lastUsed descending"]
    Sort --> Prefix["Keep prefix(maxRecords)"]
    Prefix --> Rebuild["Rebuild records dictionary"]
    Rebuild --> Done
```

**Diagram sources **
- [UsageStatistics.swift:14-39](file://Kaname/Core/Pure/UsageStatistics.swift#L14-L39)

#### Test-backed behaviors

- Recording the same `usageKey` twice doubles `count` and advances `lastUsed` to the newer date while also increasing `totalPresses`.
- `reset()` makes `records` empty and sets `totalPresses` to zero.
- Inserting more than 800 keys leaves exactly 800 records and removes older ones.
- A full `JSONEncoder`/`JSONDecoder` round trip produces an equal value.

These properties make the structure suitable for pure testing with deterministic dates instead of real-time clocks.

**Section sources**
- [UsageStatistics.swift:8-47](file://Kaname/Core/Pure/UsageStatistics.swift#L8-L47)
- [UsageStatisticsTests.swift:1-42](file://Tests/KanameCoreTests/UsageStatisticsTests.swift#L1-L42)

### `UsageBreakdown`

`UsageBreakdown` answers the question “what should the statistics tab render?” using only three inputs:

1. `bundleID`: the owner bucket shown by `bundleID(fromUsageKey:)`.
2. `records`: raw usage data.
3. `known`: scanning results whose `usageKey` values can be matched against stored keys.

#### `UsageEntry(id: usageKey, title, chord, presses, lastUsed)`

| Property | Meaning | Edge case |
| --- | --- | --- |
| `usageKey` | Stable identifier containing the owner and chord segment | Always present |
| `title` | Human-readable command name from the latest scan | `nil` when the owner was not scanned in this session |
| `chord` | Recovered shortcut if the stored segment is parseable | `nil` for non-chord path segments |
| `presses` | Stored `UsageRecord.count` | Real even when `title` is missing |
| `lastUsed` | Most recent recorded use | Used to derive recency where needed |
| `isShortcutless` | Convenience check for `chord == nil` or empty chord | Helps UI distinguish shortcut commands from menu-path commands |
| `id` | `usageKey` itself | Enables SwiftUI identity |

The breakdown is deliberately split from storage because the join can fail honestly: a pressed command may exist in history but not in the live scan. Missing titles are displayed as missing rather than being replaced by invented text.

#### Flat and filtered entry construction

| Overload | Scope | Filter behavior |
| --- | --- | --- |
| `entries(for:records:known:)` | One bundle | Skips any record whose owner does not equal `bundleID` |
| `entries(records:known:)` | All bundles | Keeps every record regardless of owner |
| `joined(records:known:owner:)` | Shared implementation | Builds lookup tables, recovers chords, sorts |

After building entries, the flat output sorts:

1. Highest `presses` first.
2. Then alphabetical `title`, falling back to an empty string when missing.
3. Finally the raw `usageKey`.

This ordering answers the practical question “what do I actually use” rather than listing items alphabetically by command name. Chords are recovered from the second part of the `usageKey`; path-style keys remain chordless.

```mermaid
flowchart TD
    Start(["records + known + optional owner"]) --> BuildLookup["Build key → BindingItem lookup"]
    BuildLookup --> Iterate["Iterate records"]
    Iterate --> OwnerCheck{"Owner matches requested bundle?"}
    OwnerCheck -->|No| Skip["Skip record"]
    OwnerCheck -->|Yes| Split["Split key at first separator"]
    Split --> Recovery["Try binding lookup first, then chord cache recovery"]
    Recovery --> Entry["Create UsageEntry with real presses"]
    Entry --> Collect["Collect matching entries"]
    Collect --> Sort["Sort by presses descending, title ascending, usageKey ascending"]
    Sort --> End(["Returned UsageEntry list"])
```

**Diagram sources **
- [UsageBreakdown.swift:25-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L25-L81)

#### Example outputs for the settings statistics tab

Filtered breakdown for one bundle:

| usageKey | title | chord | presses | lastUsed |
| --- | --- | --- | --- | --- |
| `com.example.Editor|\u{1f48e}:c` | Copy | Command-C | 7 | recent |
| `com.example.Other|\u{1f48e}:v` | Paste | Command-V | 9 | recent |
| `com.example.Editor|\u{1f48e}:x` | Cut | Command-X | 5 | recent |

All-bundle flat breakdown:

| usageKey | title | chord | presses | lastUsed |
| --- | --- | --- | --- | --- |
| `com.example.Other|\u{1f48e}:v` | Paste | Command-V | 9 | recent |
| `com.example.Editor|\u{1f48e}:x` | Cut | Command-X | 5 | recent |
| `com.example.Editor|\u{1f48e}:c` | Copy | Command-C | 7 | recent |
| `com.example.Ghost|...` | nil | recovered chord | 3 | recent |
| `com.example.Editor|path:0,1,3` | nil | nil | 4 | recent |

When the owning application is not present in `known`, the row still appears with its true press count and a recovered chord, but its title remains `nil`.

**Section sources**
- [UsageBreakdown.swift:1-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L1-L81)
- [UsageBreakdownTests.swift:1-131](file://Tests/KanameCoreTests/UsageBreakdownTests.swift#L1-L131)

### `UsageSorting`

`UsageSorting` does not mutate statistics. It receives a fully built `[UsageEntry]` and returns a reordered copy based on `UsageSortField`:

| Field | Primary sort | Secondary tie-breaks |
| --- | --- | --- |
| `.shortcut` | Keyboard layout order via `PanelOrdering.compare` | Title, app name, `usageKey` |
| `.app` | Application display name | Shortcut order, then title and `usageKey` |
| `.description` | Localized command title, missing titles sorted last | App name, shortcut order, `usageKey` |

Missing titles use the Unicode replacement character so they always sort after readable strings instead of sorting ahead of them as blank titles would. Duplicate shortcuts owned by different apps stay as distinct rows because merging them would also obscure the favorite key, which is the full `usageKey`.

```mermaid
flowchart TD
    Start(["entries + field + appName"]) --> Switch{"field"}
    Switch -->|shortcut| Shortcut["Compare chord positions"]
    Shortcut --> ShortcutTie{"Chords equal?"}
    ShortcutTie -->|No| Result1["Return ordering"]
    ShortcutTie -->|Yes| Tie1["Title → app → usageKey"]
    Switch -->|app| App["Compare app names"]
    App --> AppTie{"Apps equal?"}
    AppTie -->|No| Result2["Return ordering"]
    AppTie -->|Yes| Shortcut
    Switch -->|description| Desc["Compare localized titles"]
    Desc --> DescTie{"Titles equal?"}
    DescTie -->|No| Result3["Return ordering"]
    DescTie -->|Yes| App
```

**Diagram sources **
- [UsageSorting.swift:8-107](file://Kaname/Core/Pure/UsageSorting.swift#L8-L107)

**Section sources**
- [UsageSorting.swift:1-107](file://Kaname/Core/Pure/UsageSorting.swift#L1-L107)
- [UsageSortingTests.swift:1-64](file://Tests/KanameCoreTests/UsageSortingTests.swift#L1-L64)

## Architecture Overview

```mermaid
sequenceDiagram
    participant User as "User"
    participant Runner as "RowRunner"
    participant Engine as "ShortcutEngine"
    participant Store as "UsageStore"
    participant Model as "UsageStatistics"
    participant Display as "Settings View"
    participant Breakdown as "UsageBreakdown"
    participant Sorting as "UsageSorting"

    User->>Runner: "Run command row"
    Runner->>Store: "record(usageKey, at)"
    Store->>Model: "record(usageKey, at)"
    Model->>Model: "Increment count, lastUsed, totalPresses"
    Model->>Model: "prune() past maxRecords = 800"
    Store-->>Runner: "schedulePersist()"
    User->>Display: "Open Settings → Statistics"
    Display->>Store: "Read statistics.records"
    Display->>Breakdown: "entries(for: or all, records, known)"
    Breakdown-->>Display: "[UsageEntry]"
    Display->>Sorting: "entries(_, by: .shortcuts/.app/.description)"
    Sorting-->>Display: "Ordered UsageEntry list"
```

**Diagram sources **
- [RowRunner.swift:254-327](file://Kaname/Core/Engine/RowRunner.swift#L254-L327)
- [UsageStore.swift:60-101](file://Kaname/Core/Storage/UsageStore.swift#L60-L101)
- [UsageStatistics.swift:14-39](file://Kaname/Core/Pure/UsageStatistics.swift#L14-L39)
- [UsageBreakdown.swift:25-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L25-L81)
- [UsageSorting.swift:35-62](file://Kaname/Core/Pure/UsageSorting.swift#L35-L62)

## Detailed Component Analysis

### UsageRecord

`UsageRecord` is a minimal mutable value type inside an immutable-looking aggregate view. It exposes two stored properties and derives equality and hashing from them. Because it is embedded in `[String: UsageRecord]`, its identity is the surrounding key.

| Concern | Implementation approach | Trade-off |
| --- | --- | --- |
| Equality | Derived from `count` and `lastUsed` | Useful for encoding comparisons |
| Hash | Derived from stored properties | Consistent with equality |
| Sendability | Explicit `Sendable` conformance | Allows construction off the main actor |
| Storage contract | Never stores key events | Only identifiers survive serialization |

The record is designed to be copied during `record(usageKey:at:)` rather than mutated through a shared reference, keeping ownership predictable inside `UsageStatistics`.

```mermaid
classDiagram
    class UsageRecord {
        +Int count
        +Date lastUsed
    }

    class UsageStatistics {
        +static Int maxRecords
        +Int totalPresses
        +Dictionary~String, UsageRecord~ records
        +mutating record(usageKey, at) void
        +mutating reset() void
        +mutating prune() void
        +record(for) UsageRecord?
        +static bundleID(fromUsageKey) String
    }

    UsageStatistics --> UsageRecord : "stores many"
```

**Diagram sources **
- [UsageStatistics.swift:3-47](file://Kaname/Core/Pure/UsageStatistics.swift#L3-L47)

**Section sources**
- [UsageStatistics.swift:3-6](file://Kaname/Core/Pure/UsageStatistics.swift#L3-L6)
- [UsageStatisticsTests.swift:7-15](file://Tests/KanameCoreTests/UsageStatisticsTests.swift#L7-L15)

### UsageStatistics mutating operations

#### `record(usageKey: String, at date: Date = Date())`

The method normalizes repeated presses for the same key and tracks absolute activity through `totalPresses`. After updating state, `prune()` runs so callers do not need to manage the 800-entry cap themselves.

Complexity profile for one call:

| Operation | Worst-case cost | Typical cost |
| --- | --- | --- |
| Dictionary lookup | `O(k)` | `O(1)` where `k` is the number of collisions under a unique-key hash table assumption |
| Prune | `O(n log n)` when `n > 800` | `O(1)` under the cap |
| Total under cap | `O(1)` | Dominant cost is dictionary write |

Prune becomes logarithmic only when the cap is exceeded. Keeping the cap bounded means the common hot path remains essentially constant.

**Section sources**
- [UsageStatistics.swift:14-23](file://Kaname/Core/Pure/UsageStatistics.swift#L14-L23)

#### `reset()`

`reset()` replaces both stored collections and the global counter. In `UsageStore.reset()` the same operation is exposed as “Reset statistics,” which explicitly avoids clearing user-authored favorites because pins and press counts are separate concerns.

| State before | State after |
| --- | --- |
| Arbitrary `totalPresses` | `0` |
| Up to 800 records | Empty dictionary |
| Pending background write queued | Same pending payload reflects the emptied state |

**Section sources**
- [UsageStatistics.swift:25-28](file://Kaname/Core/Pure/UsageStatistics.swift#L25-L28)
- [UsageStore.swift:90-94](file://Kaname/Core/Storage/UsageStore.swift#L90-L94)
- [UsageStatisticsTests.swift:17-22](file://Tests/KanameCoreTests/UsageStatisticsTests.swift#L17-L22)

#### `prune()`

LRU eviction compares `lastUsed` strictly descending. After sorting, `prefix(Self.maxRecords)` selects the newest 800 records and `uniqueKeysWithValues:` builds a stable dictionary again.

```mermaid
stateDiagram-v2
    [*] --> UnderCap : "Insertion"
    UnderCap --> UnderCap : "record below 800"
    UnderCap --> Exceeded : "record beyond 800"
    Exceeded --> Sorted : "Sort by lastUsed descending"
    Sorted --> Capped : "Take prefix(800)"
    Capped --> UnderCap : "Write reduced records"
```

**Diagram sources **
- [UsageStatistics.swift:31-39](file://Kaname/Core/Pure/UsageStatistics.swift#L31-L39)

**Section sources**
- [UsageStatistics.swift:31-39](file://Kaname/Core/Pure/UsageStatistics.swift#L31-L39)
- [UsageStatisticsTests.swift:24-34](file://Tests/KanameCoreTests/UsageStatisticsTests.swift#L24-L34)

#### `record(for: String)`

This read-only accessor hides the underlying dictionary entirely from callers. It returns an optional because the usage domain deliberately allows unknown keys during scanning transitions and when an app has not yet run.

**Section sources**
- [UsageStatistics.swift:41-43](file://Kaname/Core/Pure/UsageStatistics.swift#L41-L43)
- [UsageStatisticsTests.swift:11-14](file://Tests/KanameCoreTests/UsageStatisticsTests.swift#L11-L14)

#### `static bundleID(fromUsageKey:)`

It splits on the pipe separator with `maxSplits: 1` so multi-segment bundle identifiers are preserved intact. If splitting fails, the caller receives the stable sentinel `"*"`, which makes the fallback path testable and deterministic.

| Input | Output | Reason |
| --- | --- | --- |
| `"com.app.Name|\u{1f48e}:c"` | `"com.app.Name"` | Normal owner extraction |
| `"*|c"` | `"*"` | Fallback owner retained |
| Empty or malformed input with no leading segment | `"*"` | Safe default for the statistics page |
| Bundle containing the separator | First fragment only | Matches other split-based code paths |

**Section sources**
- [UsageStatistics.swift:45-47](file://Kaname/Core/Pure/UsageStatistics.swift#L45-L47)
- [UsageBreakdown.swift:60-67](file://Kaname/Core/Pure/UsageBreakdown.swift#L60-L67)

### UsageBreakdown aggregation

`UsageBreakdown` performs no I/O. It consumes three plain Swift arguments and returns a plain array. Its two static factories differ only in whether they filter by owner before joining.

Join rules:

1. Known bindings are indexed by their `usageKey`.
2. Every matching record becomes an entry.
3. Unknown keys produce `title = nil`.
4. Chord recovery falls back to parsing the cached chord segment.
5. Path segments such as `path:0,1,3` leave `chord` nil.
6. Entries are sorted by presses first, which makes frequent commands visible before rare ones.

This design matches the privacy commitment: the statistics file stores only owners and chords, while human-facing titles come fresh from the scan.

**Section sources**
- [UsageBreakdown.swift:1-24](file://Kaname/Core/Pure/UsageBreakdown.swift#L1-L24)
- [UsageBreakdown.swift:41-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L41-L81)
- [UsageBreakdownTests.swift:22-55](file://Tests/KanameCoreTests/UsageBreakdownTests.swift#L22-L55)

### UsageSorting comparison strategy

Unlike `UsageBreakdown`, `UsageSorting` works on already materialized rows. Its `UsageSortField` uses a backward-compatible decoder defaulting to `.shortcut`, so a saved preference from a future build degrades gracefully instead of corrupting the settings file.

Comparison priorities:

| Column | First comparison | Final fallback |
| --- | --- | --- |
| Shortcut | Keyboard-layout position | Title → app name → `usageKey` |
| App | Display name | Shortcut position → title → `usageKey` |
| Description | Localized title | App name → shortcut position → `usageKey` |

Rows with missing titles sort last under `.description`, which keeps incomplete rows out of the top of a “by command” list. Rows sharing a chord in two different applications remain separate rows under `.shortcut` ordering because the favorite relationship depends on the complete `usageKey`.

**Section sources**
- [UsageSorting.swift:1-17](file://Kaname/Core/Pure/UsageSorting.swift#L1-L17)
- [UsageSorting.swift:35-62](file://Kaname/Core/Pure/UsageSorting.swift#L35-L62)
- [UsageSorting.swift:64-107](file://Kaname/Core/Pure/UsageSorting.swift#L64-L107)
- [UsageSortingTests.swift:28-64](file://Tests/KanameCoreTests/UsageSortingTests.swift#L28-L64)

## Dependency Analysis

```mermaid
graph LR
    UsageStatistics["UsageStatistics"]
    UsageRecord["UsageRecord"]
    UsageBreakdown["UsageBreakdown"]
    UsageSorting["UsageSorting"]
    UsageStore["UsageStore"]
    RowRunner["RowRunner"]
    PanelSession["PanelSession"]
    ShortcutEngine["ShortcutEngine"]

    UsageStatistics --> UsageRecord
    UsageBreakdown --> UsageStatistics
    UsageSorting --> UsageBreakdown
    UsageStore --> UsageStatistics
    RowRunner --> UsageStore
    PanelSession --> UsageStore
    ShortcutEngine --> UsageStore
```

**Diagram sources **
- [UsageStatistics.swift:1-47](file://Kaname/Core/Pure/UsageStatistics.swift#L1-L47)
- [UsageBreakdown.swift:1-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L1-L81)
- [UsageSorting.swift:1-107](file://Kaname/Core/Pure/UsageSorting.swift#L1-L107)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [RowRunner.swift:254-327](file://Kaname/Core/Engine/RowRunner.swift#L254-L327)
- [PanelSession.swift:1082](file://Kaname/Core/Engine/PanelSession.swift#L1082)
- [ShortcutEngine.swift:2003](file://Kaname/Core/Engine/ShortcutEngine.swift#L2003)

Direct relationships:

| Consumer | Produces | Kind of dependency |
| --- | --- | --- |
| `UsageStore` | `UsageStatistics` | Owns and mutates |
| `RowRunner` | `UsageStore.record(...)` | Main call site |
| `PanelSession` | `UsageStore.record(...)` | Run confirmation call site |
| `ShortcutEngine` | `UsageStore.record(...)` and `reset()` | Global controls and diagnostics |
| `UsageBreakdown` | — | Reads `UsageRecord` and calls `bundleID(fromUsageKey:)` |
| `UsageSorting` | — | Orders `UsageEntry`, never touches `UsageStatistics` |

There are no cycles between the core statistics types. `UsageBreakdown` reads `UsageStatistics.bundleID(fromUsageKey:)` purely; it does not require `UsageStore` or UI access. The only storage boundary is `UsageStore`.

## Performance Considerations

Hot-path performance matters because running a row can happen multiple times per second.

| Operation | Typical complexity | Bottleneck risk | Mitigation |
| --- | --- | --- | --- |
| `record(usageKey:at:)` under the cap | `O(1)` | None significant | Dictionary write dominates |
| `prune()` above the cap | `O(n log n)` | Sorting 800+ records on every extra insertion | Cap limits worst-case work |
| `reset()` | `O(1)` allocation | Replaces old dictionary | Immediate and cheap |
| `record(for:)` | `O(1)` | None | Direct dictionary lookup |
| `entries(for:records:known:)` | `O(k + n log n)` | `known` lookup plus entry sort | Keyspace is bounded by scanned bindings |
| `entries(_, by:,appName:)` | `O(m log m)` | Sorting flat rows | Row count equals observed usage keys |

Persistence adds negligible CPU cost because `UsageStore` schedules a background write after a delay rather than synchronously blocking the main thread on every press. The scheduled work item is cancelled and rewritten whenever a new mutation occurs, so frequent rapid presses serialize into one durable payload.

```mermaid
flowchart TD
    Press["Multiple rapid run presses"] --> Schedule["Cancel previous work item"]
    Schedule --> Queue["Enqueue DispatchWorkItem on utility queue"]
    Queue --> Delay["Wait writeDelay"]
    Delay --> Write["Single save(Payload)"]
    Write --> Idle["Next press repeats scheduling"]
```

**Diagram sources **
- [UsageStore.swift:96-101](file://Kaname/Core/Storage/UsageStore.swift#L96-L101)
- [UsageStore.swift:109-117](file://Kaname/Core/Storage/UsageStore.swift#L109-L117)
- [UsageStore.swift:124-126](file://Kaname/Core/Storage/UsageStore.swift#L124-L126)

**Section sources**
- [UsageStore.swift:1-45](file://Kaname/Core/Storage/UsageStore.swift#L1-L45)
- [UsageStore.swift:96-126](file://Kaname/Core/Storage/UsageStore.swift#L96-L126)

## Troubleshooting Guide

### Total presses stops increasing

Check whether `record(usageKey:at:)` is reached and whether the supplied key matches the key later looked up. The statistics model distinguishes keys by their whole string form, including the bundle owner. A mismatch produces a separate entry with its own count.

Verify the call sites:

| Location | Trigger condition |
| --- | --- |
| `RowRunner` search path | Search-origin menu-run success |
| `RowRunner` panel replay path | Injection outcome sent |
| `RowRunner` system hotkey path | Before attempting injection |
| `PanelSession` | Panel execution flow |
| `ShortcutEngine` | Global engine interactions |

A failure in `RowRunner`'s injection replay path deliberately does not call `record(...)`, so a blocked or rejected chord will not inflate the statistics.

**Section sources**
- [RowRunner.swift:254-327](file://Kaname/Core/Engine/RowRunner.swift#L254-L327)
- [UsageStatistics.swift:14-23](file://Kaname/Core/Pure/UsageStatistics.swift#L14-L23)

### Prune removes entries earlier than expected

`prune()` uses strict descending `lastUsed` ordering, not `count`. An infrequent key touched recently survives over a frequently used key that hasn’t been used for a long time. If apparent pruning is surprising, inspect the actual `lastUsed` timestamps rather than counting presses.

**Section sources**
- [UsageStatistics.swift:31-39](file://Kaname/Core/Pure/UsageStatistics.swift#L31-L39)
- [UsageStatisticsTests.swift:24-34](file://Tests/KanameCoreTests/UsageStatisticsTests.swift#L24-L34)

### Settings statistics shows “Copy” only once although both apps use ⌘C

This is intentional. Each `bundleID|chord` string is a distinct row. `UsageBreakdown.entries(records:known:)` emits two separate entries, and `UsageSorting` preserves both rows while grouping or reordering them. Merging them would lose the favorite key identity.

**Section sources**
- [UsageBreakdown.swift:41-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L41-L81)
- [UsageBreakdownTests.swift:58-69](file://Tests/KanameCoreTests/UsageBreakdownTests.swift#L58-L69)
- [UsageSortingTests.swift:49-64](file://Tests/KanameCoreTests/UsageSortingTests.swift#L49-L64)

### Reset statistics removes pins too quickly

`UsageStore.reset()` forwards to `UsageStatistics.reset()` and does not touch `favorites`. However, if an unrelated caller mutates favorites directly, the two datasets can drift. Use `toggleFavorite(_:)` and `isFavorite(_:)` to manipulate pin state alongside a statistics reset.

**Section sources**
- [UsageStore.swift:90-94](file://Kaname/Core/Storage/UsageStore.swift#L90-L94)
- [UsageStore.swift:80-88](file://Kaname/Core/Storage/UsageStore.swift#L80-L88)

### Statistics persist but appear wrong after relaunch

The `UsageStore` initializer loads `usage.json` when present, falls back to the legacy `UserDefaults` blob under a named key, and otherwise constructs an empty `UsageStatistics`. Schema versioning applies only to the JSON payload, not to the settings schema. If a file cannot be decoded, the older mechanism prevents an accidental overwrite with an empty statistics state.

**Section sources**
- [UsageStore.swift:37-66](file://Kaname/Core/Storage/UsageStore.swift#L37-L66)
- [PRIVACY.md:64-72](file://docs/en/PRIVACY.md#L64-L72)

## Conclusion

The usage statistics layer provides a compact, test-friendly key frequency model and a safe presentation pipeline:

- `UsageRecord` carries only a count and a timestamp.
- `UsageStatistics` tracks total presses, manages records keyed by bundle ID and chord, resets cleanly, and prunes past 800 entries using last-used recency.
- `UsageBreakdown` converts stored records into `UsageEntry` rows, handles unknown commands honestly, and filters or flattens by bundle.
- `UsageSorting` orders the flat statistics table consistently across shortcut, app, and description columns without merging duplicate shortcuts across applications.
- `UsageStore` owns persistence and scheduling, while the pure domain remains independent of UI and file systems.

Because the model stores identifiers and timestamps rather than key events, the statistics behavior can be verified deterministically in unit tests. Repetitive presses accumulate counts and total presses correctly; the LRU policy drops the oldest recent entries after the configured capacity; and the breakdown/shaping pipeline produces predictable rows for both known and newly seen commands.