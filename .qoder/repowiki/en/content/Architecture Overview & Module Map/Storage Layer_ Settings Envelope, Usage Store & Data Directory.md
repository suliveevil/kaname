# Storage Layer: Settings Envelope, Usage Store & Data Directory

<cite>
**Referenced Files in This Document **
- [SettingsPayload.swift](file://Kaname/Core/Pure/SettingsPayload.swift)
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [DataDirectory.swift](file://Kaname/Core/Storage/DataDirectory.swift)
- [SettingsStore.swift](file://Kaname/Core/Storage/SettingsStore.swift)
- [UsageStore.swift](file://Kaname/Core/Storage/UsageStore.swift)
- [UsageStatistics.swift](file://Kaname/Core/Pure/UsageStatistics.swift)
- [UsageBreakdown.swift](file://Kaname/Core/Pure/UsageBreakdown.swift)
- [UsageSorting.swift](file://Kaname/Core/Pure/UsageSorting.swift)
- [ArtifactRetentionPolicy.swift](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift)
- [LogRotationPolicy.swift](file://Kaname/Core/Pure/LogRotationPolicy.swift)
- [FileLogStore.swift](file://Kaname/Core/Services/FileLogStore.swift)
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

This document describes Kaname's durable user state and per-app usage model. The running build reads and writes two primary JSON files under the user's `~/Library/Application Support/Kaname` directory: `settings.json`, which is wrapped in a versioned `SettingsPayload` envelope, and `usage.json`, which carries per-shortcut press counts plus pinned favorites. A third subsystem—daily log rotation and retention—consumes separate policies to bound crash reports, menu cache entries, and file logs.

The storage design separates three concerns:

| Concern | Model | On-disk file | Primary writer | Upgrade policy |
|---|---|---:|---|---|
| User settings | `AppSettingsSnapshot` | `settings.json` | `SettingsStore` | Read-only when on-disk schema exceeds current schema; otherwise coalesced and rewritten atomically |
| Press statistics and favorites | `UsageStatistics` with nested `Payload` | `usage.json` | `UsageStore` | Bounded by an independent schema version; LRU-pruned after recording |
| Logs, cache artifacts, and crash fragments | `LogFileEntry`, `RetentionCandidate`, `LogRotationPolicy` | Per-day `kaname-YYYY-MM-DD.log`, cache, and crash files | `FileLogStore` and consumers | Daily rollover, age retention, total size cap |

Every writable setting field has a default value, and every persistence path either tolerates missing keys or upgrades before writing. Corruption is preserved beside its original rather than discarded.

**Section sources**
- [DataDirectory.swift:1-102](file://Kaname/Core/Storage/DataDirectory.swift#L1-L102)
- [SettingsPayload.swift:1-110](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L110)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)

## Project Structure

The relevant files form a small layered surface:

- **Pure models**: `SettingsPayload`, `AppSettingsSnapshot`, `UsageStatistics`, `UsageRecord`, `UsageEntry`, `UsageSorting`, `UsageSortField`, `UsageBreakdown`, `ArtifactRetentionPolicy`, `LogRotationPolicy`.
- **State holders**: `SettingsStore` and `UsageStore`, both `@MainActor ObservableObject` instances.
- **Persistence primitives**: `DataDirectory` resolves per-user paths; `JsonFileStore` performs safe decode/encode.
- **Log consumer**: `FileLogStore` owns daily rolling files and invokes `LogRotationPolicy` without touching the UI layer.

```mermaid
graph TB
    subgraph "Pure Models"
        SettingsModel["AppSettingsSnapshot"]
        SettingsPayloadType["SettingsPayload"]
        UsageStats["UsageStatistics"]
        Breakdown["UsageBreakdown"]
        Sorting["UsageSorting"]
        Retention["ArtifactRetentionPolicy"]
        Rotation["LogRotationPolicy"]
    end

    subgraph "State Holders"
        SettingsStoreNode["SettingsStore"]
        UsageStoreNode["UsageStore"]
    end

    subgraph "Persistence"
        DataDir["DataDirectory"]
        JsonStore["JsonFileStore"]
        LogStore["FileLogStore"]
    end

    SettingsStoreNode --> SettingsPayloadType
    SettingsStoreNode --> SettingsModel
    SettingsStoreNode --> JsonStore
    UsageStoreNode --> UsageStats
    UsageStoreNode --> JsonStore
    LogStore --> Rotation
    LogStore --> DataDir
    JsonStore --> DataDir
    Breakdown --> UsageStats
    Sorting --> Breakdown
    Retention -.consumed by.-> LogStore
```

**Diagram sources **
- [SettingsPayload.swift:1-110](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L110)
- [AppSettingsModel.swift:201-443](file://Kaname/Core/Pure/AppSettingsModel.swift#L201-L443)
- [DataDirectory.swift:1-102](file://Kaname/Core/Storage/DataDirectory.swift#L1-L102)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [UsageStatistics.swift:1-47](file://Kaname/Core/Pure/UsageStatistics.swift#L1-L47)
- [UsageBreakdown.swift:1-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L1-L81)
- [UsageSorting.swift:1-107](file://Kaname/Core/Pure/UsageSorting.swift#L1-L107)
- [ArtifactRetentionPolicy.swift:1-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L1-L95)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)

**Section sources**
- [DataDirectory.swift:1-102](file://Kaname/Core/Storage/DataDirectory.swift#L1-L102)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)

## Core Components

### Settings Envelope and Schema Evolution

Every `settings.json` payload begins with `schemaVersion` followed by the snapshot fields. This allows older builds to identify themselves and newer builds to know whether they must treat the file as read-only.

Current schema evolution rules:

| Version change | Field behavior | Migration step required |
|---|---|---:|
| 2 | Removes `allowPanelExecute` | No — unknown key is dropped |
| 3 | Removes `allowSearchExecute` | No — unknown key is dropped |
| 4 | Moves row-default bindings from Return to Space and Return | Yes — only the exact legacy pair upgrades |
| 5 | Splits `triggerMode` into gesture, trigger key, and two switches | Yes — old values map to v5 semantics |
| 6 | Adds `panelOrder` | No — existing default already matched |
| 7 | Removes `doubleTapWindow` | Yes — field is cleared so it disappears on next save |
| 8 | Adds `pagingPairs` | No — missing default applies; unknown members are dropped |
| 9 | Adds `showConfigToolsInPanel` | Yes — forced to false for older payloads |
| 10 | Adds `usageSortField` | No — default shortcut ordering applies |
| 11 | Adds `karabinerPanelSignalEnabled` | No — defaults keep Karabiner-bound triggers usable |
| 12 | Adds `autoAuditUnreachableShortcuts` | No — new audit switch defaults to enabled |
| 13 | Splits layout fields across hint panel and search palette | Yes — copies key style and key position into palette defaults |

A future snapshot sets `loadedSchemaVersion` at load time. If that version exceeds `AppSettingsSnapshot.currentSchemaVersion`, `canAutomaticallyRewrite` returns false and `writeNow()` refuses to overwrite the file. The refusal is logged once and stored settings remain editable only in memory until the process exits.

```mermaid
flowchart TD
    Start(["Load settings.json"]) --> HasFile{"Envelope present?"}
    HasFile -->|No| UseDefaultsOrV2Blob["Use defaults,<br/>or import UserDefaults 2.0 blob"]
    HasFile -->|Yes| CompareVersions{"schemaVersion ≤ currentVersion?"}
    CompareVersions -->|Future| LoadReadOnly["Load as read-only.<br/>Refuse all subsequent saves."]
    CompareVersions -->|Compatible or Older| RunMigrate["Run migration steps up<br/>to the stored version"]
    RunMigrate --> Normalize["Apply normalized()"]
    Normalize --> Ready(["Ready for mutation"])
    UseDefaultsOrV2Blob --> Ready
    LoadReadOnly --> PendingMutation["Mutation schedules a write"]
    PendingMutation --> RefuseWrite{"Can automatically rewrite?"}
    RefuseWrite -->|No| DropWrite["Cancel work item and return."]
    RefuseWrite -->|Yes| AtomicSave["Encode SettingsPayload and write atomically"]
```

**Diagram sources **
- [SettingsPayload.swift:10-110](file://Kaname/Core/Pure/SettingsPayload.swift#L10-L110)
- [SettingsStore.swift:44-108](file://Kaname/Core/Storage/SettingsStore.swift#L44-L108)
- [SettingsStore.swift:143-167](file://Kaname/Core/Storage/SettingsStore.swift#L143-L167)

#### Why `SettingsPayload(schemaVersion:)` wraps every blob

Wrapping means Kaname can answer three questions before decoding application fields:

1. **Was this written by an older build?** → `isOutdated(payload)` compares `payload.schemaVersion` with `currentVersion`.
2. **Is this too new to safely rewrite?** → `isFuture(payload)` uses `schemaVersion > currentVersion`.
3. **Where should the next incompatibility be handled?** → The stored version identifies the boundary where `SettingsMigrator.migrate(_:)` should insert a step.

Because `decodeIfPresent` falls back to each property's default, adding a field does not require changing previously saved files. Deletions remove the key silently, and the only non-additive changes so far are documented migrations.

**Section sources**
- [SettingsPayload.swift:1-110](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L110)

### AppSettingsModel Fields

`AppSettingsSnapshot` is a `nonisolated Codable` struct. Missing keys use property defaults, and `normalize()` clamps typed numeric ranges.

| Group | Field | Default | Valid range / behavior | Effect |
|---|---|---|---|---|
| Trigger control | `modifierTriggerEnabled` | `true` | Boolean | Allows modifier-gesture triggering |
| Trigger control | `hotkeyTriggerEnabled` | `true` | Boolean | Enables global hotkeys while remaining independent of gesture state |
| Trigger control | `triggerGesture` | `.hold` | `.hold` or `.doubleTap` | Selects how the modifier trigger fires |
| Trigger control | `triggerKey` | `.rightCommand` | One physical modifier or any modifier | Selects the trigger side; `.anyModifier` excludes Shift alone |
| Trigger timing | `holdDelay` | `0.5` seconds | Double delay between modifier press and action | Controls gesture patience |
| Hotkeys | `panelHotkey` | ⌃⌥⌘K | Must carry one of ⌃, ⌥, or ⌘ | Opens the hint panel |
| Hotkeys | `searchHotkey` | ⌃⌥⌘F | Must carry one of ⌃, ⌥, or ⌘ | Opens the search palette |
| Hotkeys | `switchHotkey` | ⌃⌥⌘S | Must carry one of ⌃, ⌥, or ⌘ | Toggles engine state |
| Hint panel placement | `panelPlacement` | `.coverWindow` | Placement policy | Positions the cheat sheet |
| Panel geometry | `fixedPanelWidth` | `720` | Double width | Fixed-width panel mode |
| Panel geometry | `fixedPanelHeight` | `620` | Double height | Fixed-height panel mode |
| Hint panel key display | `keyStyle` | `.symbols` | Key formatter style | How shortcut modifiers render |
| Hint panel key position | `keyPosition` | `.right` | `.left` or `.right` | Where key symbols appear |
| Hint panel grouping | `panelOrder` | `.byModifier` | Sort order override | Reorders panels without rescanning |
| Hint panel columns | `columnCount` | `2` | Integer; no palette counterpart because the palette is single-column | Rows per hint-group card |
| Palette placement | `searchPlacement` | `.coverWindow` | Search palette placement | Positioning for the search overlay |
| Palette key display | `searchKeyStyle` | `.symbols` | Same style space as the hint panel | Inherited from the hint panel during v13+ migration |
| Palette key position | `searchKeyPosition` | `.right` | Same positional space as the hint panel | Also inherited by the v13 migration |
| Palette ranking | `searchOrder` | `.byRelevance` | Search sort order | Keeps internal ranking unless overridden |
| Visibility | `maxItemsPerPage` | `24` | `6...60` via `normalized()` | Page size for both surfaces |
| Description length | `maxDescriptionLength` | `30` | `8...80` via `normalized()` | Cuts lengthy row descriptions |
| Filtering | `showDisabledItems` | `true` | Boolean | Shows rows disabled elsewhere |
| Catalog inclusion | `includeBuiltInCatalog` | `true` | Boolean | Includes built-in actions |
| System menus | `showAppleMenu` | `false` | Boolean | Opt-in Apple menu scanning |
| Statistics sorting | `usageSortField` | `.shortcut` | Shortcut, app, description; unknown decodes as shortcut | Persistence-backed preference for the statistics tab |
| Language | `language` | `.system` | App language policy | Localization source |
| Scope exclusion | `excludedBundleIDs` | Empty array | Bundle identifiers | Excludes matching apps from catalogs and statistics |
| Launch integration | `launchAtLogin` | `false` | Boolean | Synced with `SMAppService` and persisted |
| Command exclusions | `ignoredCommands` | Empty array | `IgnoredCommand` list | Legacy title strings migrate to command exclusions |
| Theme | `panelTheme` | `.system` | Theme policy | Drives panel appearance |
| Favorites arrangement | `pinFavoritesToTop` | `true` | Boolean | Pins favorite rows above search results |
| Favorites filtering | `favoritesCanBeFiltered` | `false` | Boolean | Controls whether favorites participate in filters |
| Row behavior keys | `runRowKey` | Space | Executed binding | Runs a selected row |
| Row behavior keys | `copyRowKey` | Return | Copy binding | Copies row text without closing the surface |
| Pagination | `pagingPairs` | `{ .semicolonQuote }` | Set of paging punctuation; unknown members drop silently | Additional page navigation pairs alongside arrow keys |
| External config | `scanConfigFiles` | `true` | Boolean | Disables scanning outside Kaname's data folder when off |
| Karabiner signal | `karabinerPanelSignalEnabled` | `true` | Boolean | Tells Karabiner-Elements to stand down while the panel is open |
| Tool cards | `showConfigToolsInPanel` | `false` | Boolean | Hides third-party tool cards by default |
| Diagnostics | `diagnosticsEnabled` | `true` | Boolean | Writes logs to `Application Support/Kaname/logs` |
| Diagnostics verbosity | `verboseDiagnostics` | `false` | Boolean | Includes high-frequency debug and verbose lines |
| Dock presence | `showDockIcon` | `false` | Boolean | Adds a second entry point into settings |
| Auditing | `autoAuditUnreachableShortcuts` | `true` | Boolean | Shows status dots for rows whose chord cannot reach them |

The legacy `triggerMode` field is decoded but deliberately absent from the encoder's `CodingKeys`, so it disappears from the rewritten file.

**Section sources**
- [AppSettingsModel.swift:1-564](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L564)

### Debounced Write Path

A mutation to the `@Published settings` property calls `schedulePersist()` only when the object is not loading and the value changed. Coalescing works through a retained `DispatchWorkItem`:

1. The current pending work item is cancelled.
2. A new work item encloses the actual write on the main actor.
3. `DispatchQueue.main.asyncAfter` runs it after approximately `0.35` seconds.
4. Sliding edits replace the previous work item, producing exactly one atomic write of the latest state.

On shutdown, `flush()` cancels the timer and calls `writeNow()` synchronously so a user's edit does not disappear when quitting the app.

The write itself checks whether the loaded schema is still forward-compatible. If the disk file was created by a newer build, the write is silently cancelled after one error log entry. Otherwise the store re-encodes `AppSettingsSnapshot.currentSchemaVersion` with the current snapshot.

```mermaid
sequenceDiagram
    participant UI as "Settings UI"
    participant Store as "SettingsStore"
    participant Timer as "DispatchWorkItem"
    participant Writer as "writeNow()"
    participant Disk as "JsonFileStore.save()"

    UI->>Store: "settings = newValue"
    Store->>Store: "didSet skips equal value and loading state"
    Store->>Timer: "schedulePersist() replaces pending item"
    Note over Timer: "~0.35 s coalesce window"
    Timer->>Writer: "MainActor assumeIsolated callback"
    Writer->>Writer: "Check loadedSchemaVersion compatibility"
    alt "File is from a newer build"
        Writer-->>UI: "Cancel write and log refusal"
    else "Compatible or older"
        Writer->>Disk: "Atomic SettingsPayload encode"
        Disk-->>Writer: "Write complete or encoded failure"
    end
```

**Diagram sources **
- [SettingsStore.swift:22-31](file://Kaname/Core/Storage/SettingsStore.swift#L22-L31)
- [SettingsStore.swift:135-167](file://Kaname/Core/Storage/SettingsStore.swift#L135-L167)

**Section sources**
- [SettingsStore.swift:22-108](file://Kaname/Core/Storage/SettingsStore.swift#L22-L108)
- [SettingsStore.swift:135-186](file://Kaname/Core/Storage/SettingsStore.swift#L135-L186)

### DataDirectory and JsonFileStore

`DataDirectory` computes paths without mutable state and is marked `nonisolated` so it may be used from logging, testing, and the main thread simultaneously. Its base URL comes from `.applicationSupportDirectory`; if that lookup fails, it falls back to the user's `Library/Application Support` directory under the home folder. All Kaname files live under that base inside the folder named `Kaname`.

`JsonFileStore` adds atomic encoding and corruption recovery:

| Operation | Behavior |
|---|---|
| `load(_:_)` | Reads the whole file and decodes it; returns `nil` when unreadable |
| Decode failure | Moves the file to `*.corrupt-<unix-timestamp>.json` beside the original |
| Move failure | Logs both the decode and move errors instead of discarding data |
| `save(_:)` | Creates parent directories and writes with `[.atomic]` |
| Encode or write failure | Logs the error; the previous valid file remains unchanged |

The corrupt-file name includes the decimal timestamp so multiple failures do not overwrite each other's backup.

```mermaid
flowchart TD
    Read(["JsonFileStore.load(type:)"]) --> HasData{"File readable?"}
    HasData -->|No| ReturnNil["Return nil"]
    HasData -->|Yes| AttemptDecode{"JSON decodable?"}
    AttemptDecode -->|Yes| ReturnDecoded["Return decoded value"]
    AttemptDecode -->|No| GenerateCorrupt["Create corrupt-* timestamp path"]
    GenerateCorrupt --> Move{"Move succeeds?"}
    Move -->|Yes| ReportCorrupt["Report decode and rename in diagnostics"]
    Move -->|No| ReportBoth["Report decode and move failure"]
    ReturnDecoded --> End(["Caller receives value"])
    ReturnNil --> End
    ReportCorrupt --> End
    ReportBoth --> End
```

**Diagram sources **
- [DataDirectory.swift:22-102](file://Kaname/Core/Storage/DataDirectory.swift#L22-L102)

**Section sources**
- [DataDirectory.swift:1-102](file://Kaname/Core/Storage/DataDirectory.swift#L1-L102)

### UsageStore and LRU Pruning

`UsageStore` is a main-actor observable holder for `UsageStatistics` and a set of pinned shortcuts. Both are serialized together into a separate `Payload` carrying schema version `1`.

Recording a usage hit mutates in-memory statistics immediately and schedules a background write:

1. `record(usageKey:at:)` updates `statistics`, then calls `schedulePersist()`.
2. `makePayload()` pins the snapshot and version.
3. The background `writeQueue` executes `store.save(payload)` after about `1.2` seconds.
4. Rapid recordings cancel the previous pending work item, so only one write survives.

The backing dictionary stores one record per `bundleID|chord` string. Every recording invokes `prune()`, which keeps at most `maxRecords = 800` entries sorted newest-last-used-first.

Statistics and favorites survive Application Support reinstalls because their keys embed owner identity rather than just keyboard input. The reset operation clears counts only; favorites persist because the button is labeled specifically as resetting statistics.

```mermaid
classDiagram
    class UsageStore {
        +ObservableObject statistics : UsageStatistics
        +ObservableObject favorites : Set~String~
        +records : Dictionary~String, UsageRecord~
        +totalPresses : Int
        +trackedCount : Int
        +record(usageKey, date) void
        +isFavorite(usageKey) Bool
        +toggleFavorite(usageKey) void
        +reset() void
        +flush(timeout) void
    }

    class Payload {
        +Int schemaVersion
        +UsageStatistics statistics
        +Set~String~ favorites
    }

    class UsageStatistics {
        +Int totalPresses
        +Dictionary~String, UsageRecord~ records
        +record(usageKey, date) void
        +reset() void
        +prune() void
    }

    class UsageRecord {
        +Int count
        +Date lastUsed
    }

    UsageStore --> Payload : "builds for write"
    Payload --> UsageStatistics : "serializes"
    UsageStatistics --> UsageRecord : "maps by bundleID\\|chord"
```

**Diagram sources **
- [UsageStore.swift:17-133](file://Kaname/Core/Storage/UsageStore.swift#L17-L133)
- [UsageStatistics.swift:1-47](file://Kaname/Core/Pure/UsageStatistics.swift#L1-L47)

#### Sample usage.json structure

| Level | Property | Purpose |
|---|---|---|
| Payload root | `schemaVersion` | Independent from the settings schema; prevents a settings migration from claiming the statistics file changed |
| Payload root | `statistics.totalPresses` | Monotonic counter used by aggregate views |
| Payload root | `statistics.records` | Keys of `bundleID|chord` mapped to count and last-used timestamp |
| Payload root | `favorites` | Optional set of pinned usage keys; nullable for compatibility |

**Section sources**
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [UsageStatistics.swift:1-47](file://Kaname/Core/Pure/UsageStatistics.swift#L1-L47)

### UsageStatistics, UsageBreakdown, and UsageSorting

**`UsageStatistics`** keeps only identifiers, counts, and timestamps. Its `record(usageKey:at:)` increments the record, advances `lastUsed`, increments `totalPresses`, then prunes anything beyond 800 entries. `bundleID(fromUsageKey:)` splits on the first pipe so owners such as `com.example.app|chord` resolve even when the rest of the key contains pipes.

**`UsageBreakdown`** converts raw records into visible rows by joining against scanned bindings. Its important guarantees:

| Guarantee | Reason |
|---|---|
| A missing title becomes `nil` | The command may not have been scanned yet |
| Unknown chords fall back to a constructed key | The view must still show presses even without a full binding |
| Rows are never merged across bundle IDs | Two apps sharing the same chord are distinct presses |
| Results are sorted most-pressed first | The page answers what the user actually uses |

**`UsageSorting`** adds a stable user-facing order. It is deliberately frequency-agnostic for the flat list because the statistics table is a reference table, and the count column should not need to be the active sort. Its three fields answer different questions:

| `UsageSortField` | Tie-break strategy |
|---|---|
| `.shortcut` | Panel chord order, then localizable description, then owner, then usage key |
| `.app` | Localized app name, then chord order, then description |
| `.description` | Description ignoring nil titles by sorting them last, then app name, then chord order, then usage key |

Unknown enum values decode to `.shortcut` instead of failing the settings file.

```mermaid
flowchart LR
    RawRecords["records:<br/>bundleID\\|chord → count, lastUsed"] --> Join["UsageBreakdown.joined()<br/>match BindingItem.usageKey"]
    Join --> BaseEntries["UsageEntry:<br/>usageKey, title?, chord?, presses, lastUsed"]
    BaseEntries --> Sort["UsageSorting.entries(by:)"]
    Sort --> Shortcut["By shortcut order"]
    Sort --> App["By localized app name"]
    Sort --> Desc["By description, unknown last"]
    Shortcut --> StyledTable["Sorted statistics rows"]
    App --> StyledTable
    Desc --> StyledTable
```

**Diagram sources **
- [UsageBreakdown.swift:1-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L1-L81)
- [UsageSorting.swift:1-107](file://Kaname/Core/Pure/UsageSorting.swift#L1-L107)

**Section sources**
- [UsageStatistics.swift:1-47](file://Kaname/Core/Pure/UsageStatistics.swift#L1-L47)
- [UsageBreakdown.swift:1-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L1-L81)
- [UsageSorting.swift:1-107](file://Kaname/Core/Pure/UsageSorting.swift#L1-L107)

### ArtifactRetentionPolicy and LogRotationPolicy

**`ArtifactRetentionPolicy`** decides deletions independently of the filesystem. It applies two rules after sorting newest-first:

| Rule | Policy |
|---|---|
| Age | Delete entries older than `maximumAge` |
| Count | Keep at most `keepMostRecent` newest non-partial entries |

Two exceptions protect evidence quality:

- Partial crash fragments are never deleted because they are still active session evidence.
- The newest non-partial entry is never deleted, even when older than `maximumAge`, so a rarely repeating crash report is not lost simply because the calendar moved.

The two configured consumers are:

| Consumer | Keep count | Maximum age | Rationale |
|---|---|---|---|
| Crash reports | 20 | Disabled | Recent crashes recur within a short window; keeping 20 shows patterns across days and updates |
| Menu cache | 200 | ~90 days | Covers typical macOS application installs and avoids frequent rescans |

Name equality breaks ties deterministically, so files written in the same second produce predictable deletion orders regardless of directory enumeration.

**`LogRotationPolicy`** names every daily file `kaname-YYYY-MM-DD.log`. The day comes from the machine's calendar day, so users see true daily rolls without timezone formatting logic leaking into shared state.

| Setting | Value | Effect |
|---|---:|---|
| `retentionDays` | `7` | Deletes logs dated 7 or more days before today |
| `totalLimitBytes` | 20 MiB | Trims oldest remaining files when the total exceeds the limit |
| `dailyFileLimitBytes` | 5 MiB | A single day's log degrades to warnings-and-errors above this size |
| File naming | `kaname-YYYY-MM-DD.log` | Calendar day embedded directly in the filename |

Pruning always skips today's file so the writer's handle stays consistent. Expired files are removed first, then oldest surviving files are dropped while the total including today's file remains above `totalLimitBytes`.

```mermaid
flowchart TD
    Scan(["Scan log files"]) --> Parse["Parse kaname-YYYY-MM-DD.log names"]
    Parse --> Split["Separate today's file from candidates"]
    Split --> Retention["Rule 1: keep days < retentionDays"]
    Retention --> Candidates["Remaining expired + survivors"]
    Candidates --> SizeCap{"Running total exceeds<br/>totalLimitBytes?"}
    SizeCap -->|Yes| DropOldest["Drop oldest survivor"]
    SizeCap -->|No| Collect["Collect expired and oversized entries"]
    DropOldest --> SizeCap
    Collect --> Delete["Remove collected filenames"]
    Delete --> End(["Deletion candidates returned"])
```

**Diagram sources **
- [ArtifactRetentionPolicy.swift:25-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L25-L95)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)

**Section sources**
- [ArtifactRetentionPolicy.swift:1-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L1-L95)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)
- [FileLogStore.swift:176-301](file://Kaname/Core/Services/FileLogStore.swift#L176-L301)

## Architecture Overview

The following diagram maps the four main responsibilities that make up the storage layer.

```mermaid
graph TB
    subgraph "Settings Layer"
        SP["SettingsPayload(schemaVersion, settings)"]
        AM["AppSettingsSnapshot"]
        SS["SettingsStore"]
    end

    subgraph "Usage Layer"
        US["UsageStore"]
        UT["UsageStatistics"]
        UB["UsageBreakdown"]
        UU["UsageSorting"]
    end

    subgraph "Data Layer"
        DD["DataDirectory"]
        JS["JsonFileStore"]
        FLS["FileLogStore"]
        LRP["LogRotationPolicy"]
        ARP["ArtifactRetentionPolicy"]
    end

    SS --> SP
    SP --> AM
    SS --> JS
    US --> UT
    UB --> UT
    UU --> UB
    FLS --> LRP
    FLS --> ARP
    JS --> DD
    FLS --> DD
```

**Diagram sources **
- [SettingsPayload.swift:1-110](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L110)
- [AppSettingsModel.swift:201-443](file://Kaname/Core/Pure/AppSettingsModel.swift#L201-L443)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [UsageStatistics.swift:1-47](file://Kaname/Core/Pure/UsageStatistics.swift#L1-L47)
- [UsageBreakdown.swift:1-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L1-L81)
- [UsageSorting.swift:1-107](file://Kaname/Core/Pure/UsageSorting.swift#L1-L107)
- [DataDirectory.swift:1-102](file://Kaname/Core/Storage/DataDirectory.swift#L1-L102)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)
- [ArtifactRetentionPolicy.swift:1-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L1-L95)
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)

## Detailed Component Analysis

### Entity Relationship of Storage Models

The following entity-style view focuses on stored entities rather than transient types such as `LogTailResult`:

| Entity | Identifier | Relationships | Notes |
|---|---|---|---|
| Settings envelope | `schemaVersion` | Holds exactly one `AppSettingsSnapshot` | Current version is `13` |
| Application settings | None; identity is by process scope | Owning `SettingsPayload` | Every field is optional on read |
| Usage record | `usageKey = bundleID\|chord` | Owned by `UsageStatistics.records` | Max 800 entries |
| Favorite usage key | Same `usageKey` shape | Stored separately in `UsageStore.favorites` | Not cleared by statistics reset |
| Retention candidate | Filename + modification time | Consumed by retention policy | Partial crash fragments protected |
| Log file entry | Filename + parsed day | Consumed by rotation policy | Today's file excluded from pruning |

```mermaid
erDiagram
    SETTINGS_PAYLOAD {
        int schema_version PK
    }
    APP_SETTINGS {
        boolean modifier_trigger_enabled
        boolean hotkey_trigger_enabled
        boolean scan_config_files
        boolean diagnostics_enabled
        integer max_items_per_page
        integer max_description_length
    }
    USAGE_RECORD {
        string usage_key PK
        integer count
        date last_used
    }
    USAGE_STATISTICS {
        integer total_presses
    }
    FAVORITE {
        string usage_key PK
    }
    RETENTION_CANDIDATE {
        string name PK
        datetime modified_at
        boolean is_partial
    }
    LOG_FILE_ENTRY {
        string name PK
        datetime date
        integer size
    }

    SETTINGS_PAYLOAD ||--|| APP_SETTINGS : "wraps"
    USAGE_STATISTICS ||--o{ USAGE_RECORD : "contains"
    USAGE_STATISTICS ||--o{ FAVORITE : "tracks"
    RETENTION_CANDIDATE ||..|| USAGE_STATISTICS : "bounded lifetime"
    LOG_FILE_ENTRY ||..|| USAGE_STATISTICS : "per-session tail"
```

**Diagram sources **
- [SettingsPayload.swift:1-110](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L110)
- [AppSettingsModel.swift:201-443](file://Kaname/Core/Pure/AppSettingsModel.swift#L201-L443)
- [UsageStatistics.swift:1-47](file://Kaname/Core/Pure/UsageStatistics.swift#L1-L47)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [ArtifactRetentionPolicy.swift:1-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L1-L95)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)

### Sample Serialized Payloads

These examples describe structure and field names rather than literal file content.

**settings.json, compatible older build:**

| Property | Example meaning |
|---|---|
| `schemaVersion` | A version lower than `13` |
| `settings.modifierTriggerEnabled` | Gesture trigger enabled |
| `settings.hotkeyTriggerEnabled` | Global hotkeys enabled |
| `settings.triggerGesture` | `.hold` or `.doubleTap` |
| `settings.triggerKey` | Physical modifier choice |
| `settings.scanConfigFiles` | Third-party config scanner control |
| `settings.diagnosticsEnabled` | File log enabled |
| `settings.maxItemsPerPage` | Page size inside the validated range |
| `settings.maxDescriptionLength` | Description truncation length |
| `settings.excludedBundleIDs` | List of bundle identifiers |
| `settings.ignoredCommands` | `IgnoredCommand` array |
| `settings.panelTheme` | Theme selection |
| `settings.runRowKey` | Execute binding |
| `settings.copyRowKey` | Copy binding |
| `settings.usageSortField` | Persistent statistics sort field |
| `settings.language` | Language selection |

**usage.json:**

| Property | Meaning |
|---|---|
| `schemaVersion` | `1`, separated from the settings schema |
| `statistics.totalPresses` | Total recorded activations |
| `statistics.records.bundleID\|chord.count` | Activation count |
| `statistics.records.bundleID\|chord.lastUsed` | Most recent activation date |
| `favorites[bundleID\|chord]` | Pinned entries |

### Migration Paths

| Source state | Destination state | Mechanism |
|---|---|---|
| 1.x UserDefaults preferences | `settings.json` with schema envelope | Imported on first launch; `triggerMode` is migrated, not preserved |
| 2.0 `UserDefaults` settings blob | Migrated snapshot, schema `1` | `SettingsPayload` wrapper supplies the missing envelope |
| Pre-v5 `triggerMode` | Separate switches and gesture/key configuration | Exact legacy behavior mapping in `SettingsMigrator.migrate(_:)` |
| Pre-v4 row defaults | Space and Return defaults | Only the exact shipped legacy pair changes |
| Pre-v9 `showConfigToolsInPanel` | Explicitly `false` | Old behavior was unconditional UI drawing |
| Pre-v13 hint-key settings | Copied into palette defaults | Only pre-split files take this branch |
| Hand-edited integer out of range | Clamped value | `AppSettingsSnapshot.normalized()` applies validation |
| Future settings file | Loaded snapshot only | No automatic write occurs |

**Section sources**
- [SettingsPayload.swift:10-110](file://Kaname/Core/Pure/SettingsPayload.swift#L10-L110)
- [SettingsStore.swift:44-108](file://Kaname/Core/Storage/SettingsStore.swift#L44-L108)
- [AppSettingsModel.swift:340-443](file://Kaname/Core/Pure/AppSettingsModel.swift#L340-L443)

## Dependency Analysis

The storage layer is intentionally shallow: pure models depend only on Foundation types and small enums, while services own filesystem access.

```mermaid
graph TD
    SettingsPayload --> AppSettingsSnapshot
    AppSettingsSnapshot --> UsageSortField
    SettingsStore --> SettingsPayload
    SettingsStore --> AppSettingsSnapshot
    SettingsStore --> DataDirectory
    SettingsStore --> JsonFileStore
    UsageStore --> UsageStatistics
    UsageStore --> JsonFileStore
    UsageBreakdown --> UsageStatistics
    UsageSorting --> UsageBreakdown
    UsageSorting --> PanelOrdering
    FileLogStore --> LogRotationPolicy
    FileLogStore --> DataDirectory
    FileLogStore --> ArtifactRetentionPolicy
    JsonFileStore --> DataDirectory
```

**Diagram sources **
- [SettingsPayload.swift:1-110](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L110)
- [AppSettingsModel.swift:201-443](file://Kaname/Core/Pure/AppSettingsModel.swift#L201-L443)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [UsageBreakdown.swift:1-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L1-L81)
- [UsageSorting.swift:1-107](file://Kaname/Core/Pure/UsageSorting.swift#L1-L107)
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)
- [ArtifactRetentionPolicy.swift:1-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L1-L95)
- [DataDirectory.swift:1-102](file://Kaname/Core/Storage/DataDirectory.swift#L1-L102)

There are no circular imports among the core storage components. Dependencies flow outward from pure models toward services. `PanelOrdering` participates only in comparison, not in persistence, which keeps the statistics sorter deterministic and fast.

**Section sources**
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [UsageSorting.swift:74-107](file://Kaname/Core/Pure/UsageSorting.swift#L74-L107)
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)

## Performance Considerations

| Operation | Bottleneck prevention | Cost model |
|---|---|---|
| Settings mutation | 0.35 s debounce on the main actor | One JSON encode plus one atomic write per burst |
| Usage recording | Immediate in-memory update plus deferred background write | Main-thread hit cost is dictionary mutation |
| Usage write | 1.2 s background queue debouncing | Whole-file JSON write bounded by history prune |
| Usage pruning | Newest-last-used sort limited to `maxRecords` | Worst case O(n log n), bounded at 800 entries |
| Logging enqueue | Private serial queue with batching of 32 lines and 0.2 s flush interval | Main thread only enqueues; file I/O never touches the event loop |
| Large log day | Below-warning line suppression | Prevents a runaway day from blocking further events |
| Daily log pruning | Date-based filter, then oldest-first size reduction | Operates only on directory entries, not log lines |
| Artifact pruning | Deterministic sort by modification time and filename | Names-only calculation; filesystem caller owns IO |

The longest background timeout is the usage-store flush with a bounded `DispatchGroup.wait`, deliberately reported rather than swallowed so termination does not stall indefinitely.

[No sources needed since this section aggregates earlier findings]

## Troubleshooting Guide

### Corrupt `settings.json`

**Symptoms:**
- The app starts with defaults.
- A file named `settings-<corrupt-timestamp>.json` appears beside the original.
- The diagnostics log mentions a decode error and the backup location.

**Cause:** The stored bytes failed JSON decoding, possibly after a partial write or hand editing.

**Resolution path:**
1. Do not delete the corrupt copy immediately; it is the only copy of the user's settings.
2. Read the diagnostics message for the renamed filename.
3. Inspect the backup in `~/Library/Application Support/Kaname`.
4. Replace the current `settings.json` with a restored copy if available, or allow Kaname to regenerate defaults after confirming the backup contents.

**Design note:** Because `load(_:_)` moves rather than deletes on decode failure, another app crash cannot silently destroy a second copy of the same broken file.

**Section sources**
- [DataDirectory.swift:55-90](file://Kaname/Core/Storage/DataDirectory.swift#L55-L90)

### Settings Revert After Quitting

**Symptom:** A newly changed setting disappears after a normal quit.

**Likely cause:** The on-disk file came from a newer build, so `canAutomaticallyRewrite` rejects further writes.

**Diagnosis:** Look for a read-only run warning mentioning the disk schema version followed by the refusal message.

**Resolution:**
1. Update to the build that produced the on-disk file, or
2. Back up `settings.json`, then let the newer build create fresh defaults and compare manually.
3. Do not force-write the older settings onto a newer schema format.

**Section sources**
- [SettingsStore.swift:44-108](file://Kaname/Core/Storage/SettingsStore.swift#L44-L108)
- [SettingsStore.swift:143-167](file://Kaname/Core/Storage/SettingsStore.swift#L143-L167)
- [SettingsPayload.swift:20-45](file://Kaname/Core/Pure/SettingsPayload.swift#L20-L45)

### Stale or Missing Usage Records

**Symptom:** The statistics tab shows fewer records than expected, or counts appear zero.

**Possible causes:**

| Cause | Behavior |
|---|---|
| More than 800 unique keys exist | Oldest last-used keys are evicted |
| The app was uninstalled or reinstalled with a different bundle ID | Ownership prefix changes; prior keys appear unrelated |
| Quit did not finish flushing | Last edits past the timeout are lost |
| The statistics file decodes partially | `JsonFileStore` preserves the corrupt backup |

**Resolution path:**
1. Check the 800-entry cap when troubleshooting an unusually large history.
2. Confirm the owning bundle ID matches the expected application identifier.
3. Use the diagnostics message reporting incomplete flush completion if shutdown cut off a background write.
4. Restore `usage-<timestamp>.json` only if its ownership prefixes match currently installed applications.

**Section sources**
- [UsageStore.swift:66-110](file://Kaname/Core/Storage/UsageStore.swift#L66-L110)
- [UsageStatistics.swift:10-47](file://Kaname/Core/Pure/UsageStatistics.swift#L10-L47)
- [DataDirectory.swift:55-90](file://Kaname/Core/Storage/DataDirectory.swift#L55-L90)

### Log Gaps and Full Disk Conditions

**Symptom:** The last log day ends abruptly, or the About/crash reporter shows a missing tail.

**Behavior breakdown:**

| Condition | Observed result |
|---|---|
| Day exceeds 5 MiB | Only warnings and errors continue |
| Disk write fails | Warning and error lines are retained briefly; less important lines are counted |
| Folder becomes unreadable | Open attempts retry once per minute |
| Tail requested for a missing day | Returns a missing indicator instead of an empty array |

**Resolution path:**
1. Read the diagnostics summary line reporting how many lines were dropped.
2. Verify that `~/Library/Application Support/Kanime/logs` exists and is writable.
3. Check whether the requested day file matches `kaname-YYYY-MM-DD.log`.
4. Reduce verbose logging when investigating disk saturation, since those levels are already filtered by the daily-size rule.

**Section sources**
- [FileLogStore.swift:70-160](file://Kaname/Core/Services/FileLogStore.swift#L70-L160)
- [FileLogStore.swift:161-220](file://Kaname/Core/Services/FileLogStore.swift#L161-L220)
- [FileLogStore.swift:232-301](file://Kaname/Core/Services/FileLogStore.swift#L232-L301)
- [LogRotationPolicy.swift:74-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L74-L148)

## Conclusion

Kaname's storage layer protects user configuration through five overlapping safeguards:

1. A versioned `SettingsPayload` envelope makes schema age explicit.
2. Additive and carefully listed migrations preserve meaningful decisions while allowing obsolete fields to disappear cleanly.
3. A newer-on-disk schema puts the store into read-only mode so downgrades cannot overwrite newer user data.
4. Debounced main-actor scheduling and atomic JSON writes prevent race conditions between rapid UI edits.
5. Corruption renames the unreadable file instead of erasing it, while an LRU cap, daily log rotation, and dual retention rules bound growth in usage history and diagnostics.

The design deliberately isolates immutable decisions from filesystem mutation. Pure policies decide *what* should remain; services decide *when*, and callers retain responsibility for handling the resulting outcomes rather than treating persistence as infallible.

[No sources needed since this section summarizes without analyzing specific files]