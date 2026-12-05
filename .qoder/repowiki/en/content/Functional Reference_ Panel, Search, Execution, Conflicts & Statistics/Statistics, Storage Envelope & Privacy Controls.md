# Statistics, Storage Envelope & Privacy Controls

<cite>
**Referenced Files in This Document**
- [UsageStatistics.swift](file://Kaname/Core/Pure/UsageStatistics.swift)
- [UsageSorting.swift](file://Kaname/Core/Pure/UsageSorting.swift)
- [UsageBreakdown.swift](file://Kaname/Core/Pure/UsageBreakdown.swift)
- [UsageStore.swift](file://Kaname/Core/Storage/UsageStore.swift)
- [SettingsStore.swift](file://Kaname/Core/Storage/SettingsStore.swift)
- [SettingsPayload.swift](file://Kaname/Core/Pure/SettingsPayload.swift)
- [ArtifactRetentionPolicy.swift](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift)
- [LogRotationPolicy.swift](file://Kaname/Core/Pure/LogRotationPolicy.swift)
- [FileLogStore.swift](file://Kaname/Core/Services/FileLogStore.swift)
- [RecordingPolicy.swift](file://Kaname/Core/Pure/RecordingPolicy.swift)
- [RestrictedActionPolicy.swift](file://Kaname/Core/Pure/RestrictedActionPolicy.swift)
- [DataDirectory.swift](file://Kaname/Core/Storage/DataDirectory.swift)
- [DiagModel.swift](file://Kaname/Core/Pure/DiagModel.swift)
- [SurfacePanelController.swift](file://Kaname/UI/Surface/SurfacePanelController.swift)
- [OverlayView.swift](file://Kaname/UI/Overlay/OverlayView.swift)
- [v2.3.6.md](file://docs/en/releases/v2.3.6.md)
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

Kaname collects three kinds of information that touch privacy and storage directly:

1. **Per-app per-shortcut usage statistics.** A count and a last-used timestamp are kept for each `bundleID|chord` combination. The raw keystrokes that produced the shortcut are never stored.
2. **User settings.** Every persisted setting is wrapped by `SettingsPayload(schemaVersion:)`, with upgrade refusal when the file belongs to a newer build and debounced coalesced writes.
3. **Diagnostics artifacts.** Daily log files and crash reports are retained by age plus count limits.

This document explains those surfaces as implemented, where they live on disk, how they grow or shrink, and which settings control whether statistics are recorded at all. It also documents the schema-enforcement rules that protect an older user's settings file after a downgrade.

The design deliberately separates *pure* data and decision types — used from unit tests and background queues — from the *MainActor* stores that own `UserDefaults` and JSON files. That split is what makes the statistics cap, the sorting logic, and the retention decisions testable without creating Application Support files or requiring keyboard access.

Kaname 2.3.6 corrected seven `SIGTRAP` crashes caused inside the overlay layer while the panel was visible. Those faults read `state.panel.groups` from a snapshot taken during a layout pass, then passed it down into a `bandView` whose closure runs one redraw later. When a rebuild shrunk the group list in between, the position resolved against a stale array length and a fast keystroke landed past the end. Groups are now captured once in the layout pass itself, before the row-closure executes. The same release fixed a second visual defect: `setContentSize` ran on every draw unconditionally, so every redraw marked the window dirty again and bypassed the identical-frame check below it.

Both defects belonged to the presentation path rather than to statistics persistence, but the two issues are related in the same way the documentation covers them here: a snapshot taken outside a stable pass can pair a derived position with an outdated collection, and mutating state on every redraw prevents the frame comparison from working. The statistics surface avoids this class of mistake entirely because its records live in an actor-isolated store and mutate only through explicit write pipelines.

## Project Structure

The relevant code falls into four layers:

| Layer | Responsibility | Representative files |
| --- | --- | --- |
| Pure data | Records, models, sorting, breakdowns, retention policies | `UsageStatistics.swift`, `UsageSorting.swift`, `UsageBreakdown.swift`, `ArtifactRetentionPolicy.swift`, `LogRotationPolicy.swift` |
| Policy decisions | What may be recorded, what must not run | `RecordingPolicy.swift`, `RestrictedActionPolicy.swift` |
| Stores | JSON envelope, persistence schedule, isolation | `UsageStore.swift`, `SettingsStore.swift`, `SettingsPayload.swift`, `DataDirectory.swift` |
| Diagnostics I/O | Buffered daily log and its write/retry strategy | `FileLogStore.swift`, `DiagModel.swift` |
| Presentation snapshots | Per-pass state reads behind the panel and palette views | `SurfacePanelController.swift`, `OverlayView.swift` |

```mermaid
graph TB
    UsageStore["UsageStore<br/>per-app counts and favorites"]
    SettingsStore["SettingsStore<br/>debounced settings envelope"]
    JsonFileStore["JsonFileStore<br/>atomic write and corrupt salvage"]
    DataDir["DataDirectory<br/>~/Library/Application Support/Kaname"]
    UsageStats["UsageStatistics<br/>LRU 800"]
    UsageSorting["UsageSorting<br/>sort field routing"]
    UsageBreakdown["UsageBreakdown<br/>join records with known bindings"]
    Retention["ArtifactRetentionPolicy<br/>age and count rules"]
    LogPolicy["LogRotationPolicy<br/>daily rollover and pruning"]
    FileLog["FileLogStore<br/>queued buffered log"]
    Recording["RecordingPolicy"]
    Restricted["RestrictedActionPolicy"]
    Overlay["Overlay view<br/>groups captured per pass"]
    SurfaceController["SurfacePanelController<br/>frame diff guard"]

    UsageStore --> JsonFileStore
    SettingsStore --> JsonFileStore
    JsonFileStore --> DataDir
    UsageStore --> UsageStats
    UsageSorting --> UsageBreakdown
    LogPolicy --> FileLog
    Retention --> FileLog
    UsageBreakdown --> UsageStats
    Recording --> UsageStore
    Restricted --> UsageStore
    Overlay --> SurfaceController
```

**Diagram sources**
- [UsageStore.swift:16-44](file://Kaname/Core/Storage/UsageStore.swift#L16-L44)
- [SettingsStore.swift:16-33](file://Kaname/Core/Storage/SettingsStore.swift#L16-L33)
- [UsageStatistics.swift:1-47](file://Kaname/Core/Pure/UsageStatistics.swift#L1-L47)
- [UsageSorting.swift:10-46](file://Kaname/Core/Pure/UsageSorting.swift#L10-L46)
- [UsageBreakdown.swift:15-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L15-L81)
- [ArtifactRetentionPolicy.swift:37-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L37-L95)
- [LogRotationPolicy.swift:20-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L20-L148)
- [FileLogStore.swift:15-64](file://Kaname/Core/Services/FileLogStore.swift#L15-L64)
- [OverlayView.swift:636-687](file://Kaname/UI/Overlay/OverlayView.swift#L636-L687)
- [SurfacePanelController.swift:201-230](file://Kaname/UI/Surface/SurfacePanelController.swift#L201-L230)

**Section sources**
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)
- [DataDirectory.swift:1-102](file://Kaname/Core/Storage/DataDirectory.swift#L1-L102)

## Core Components

### Per-bundleID|chord usage table

A single press becomes one `usageKey`, whose owner segment is extracted with `bundleID(fromUsageKey:)`. The key contains both the application identity and the chord, so two applications sharing `⌘C` are two distinct rows rather than one shared counter.

Every successful execution path calls `record(usageKey:at:)`:

- The existing row is incremented.
- Its `lastUsed` timestamp moves forward.
- `totalPresses` increases.
- `prune()` enforces the 800-row limit if necessary.

The `totalPresses` value is a session-wide sum across every owner; it is not the size of `records`. Because `prune()` only removes excess entries after insertion, the sum can temporarily exceed 800 during a fast burst before the next scheduled write drops the oldest timestamps.

| Field | Type | Meaning |
| --- | --- | --- |
| `count` | `Int` | Presses for this exact `bundleID|chord`. |
| `lastUsed` | `Date` | Time of the most recent press recorded for that key. |
| `usageKey` | `String` | Owner segment joined with the chord cache key. |
| `presses` | `Int` | Projection of `count` onto a `UsageEntry`. |

**Section sources**
- [UsageStatistics.swift:1-47](file://Kaname/Core/Pure/UsageStatistics.swift#L1-L47)

### LRU cap and reset behaviour

`prune()` keeps only the `maxRecords` entries with the latest `lastUsed`. Ordering is newest first; ties are stable because `sorted` preserves original order while prefixing. Reset sets `records` and `totalPresses` back to their initial values but leaves favorites untouched, since pinning is user-authored data rather than automatic statistics.

The reset operation mutates the on-disk store through `schedulePersist()`. A call such as `reset()` does not bypass the write pipeline, so a pressed "Reset statistics" button eventually produces a file containing zeroed `records` and `totalPresses`. Favorites remain pinned unless the user separately manages them.

The 800-cap rule matters even though the cap exceeds typical short-cut inventories: an application that registers many dynamic menu commands can otherwise add one entry per command and keep growing.

**Section sources**
- [UsageStatistics.swift:28-40](file://Kaname/Core/Pure/UsageStatistics.swift#L28-L40)
- [UsageStore.swift:74-84](file://Kaname/Core/Storage/UsageStore.swift#L74-L84)

### Sorting modes and aggregation

`UsageSortField` supplies the three presentation keys: shortcut, app, and description. Frequency is intentionally absent from the flat list model; the statistics tab answers "what was that?" rather than only "what do I use most".

| Sort field | Primary key | Secondary ordering |
| --- | --- | --- |
| Shortcut | Panel chord order | Title, then owner app name, then usage key |
| App | Localized app name from owner | Shortcut order, then tie-break title path |
| Description | Title with missing titles sorted last | Owner name, shortcut order, final usage-key fallback |

Missing titles sort past real text instead of competing as empty strings. Two rows with the same chord and app name still keep separate usage keys, so identical shortcuts in different applications appear as distinct entries and favourite assignment remains unambiguous.

**Section sources**
- [UsageSorting.swift:10-107](file://Kaname/Core/Pure/UsageSorting.swift#L10-L107)

### Aggregation for per-app breakdowns

`UsageBreakdown.entries(for:records:known:)` builds a per-application view by matching each record against the set of known binding items. Matching is by `usageKey`, not by title. When a binding is unknown — for example because the target application did not scan in the current session — the row still appears with its count and last-used time, but its title is nil and the chord is recovered from the cache key portion of the usage key when possible.

Aggregate ordering inside the breakdown always starts with highest `presses` first, then title, then usage key. This differs from the global listing, which sorts by one chosen field. The breakdown therefore reflects actual frequency rather than existence.

**Section sources**
- [UsageBreakdown.swift:15-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L15-L81)

## Architecture Overview

```mermaid
sequenceDiagram
    participant User as "Panel or search surface"
    participant Store as "UsageStore"
    participant Stats as "UsageStatistics"
    participant WriteQueue as "Write queue"
    participant FileStore as "JsonFileStore"

    User->>Store: record(usageKey, at)
    Store->>Stats: record(usageKey, at)
    Stats->>Stats: increment count and lastUsed
    Stats->>Stats: totalPresses += 1
    Stats->>Stats: prune()
    Store->>Store: schedulePersist()
    Note over Store: pending DispatchWorkItem replaced
    Store->>WriteQueue: delayed work item
    WriteQueue->>FileStore: save(Payload)
    FileStore->>FileStore: encode and atomic write
```

**Diagram sources**
- [UsageStore.swift:60-133](file://Kaname/Core/Storage/UsageStore.swift#L60-L133)
- [UsageStatistics.swift:20-40](file://Kaname/Core/Pure/UsageStatistics.swift#L20-L40)
- [DataDirectory.swift:57-102](file://Kaname/Core/Storage/DataDirectory.swift#L57-L102)

The main actor touches only memory. Persistence happens once on a utility queue after `writeDelay` elapses without another record. Each subsequent record cancels the previous pending work item, so a rapid burst of executions produces one consolidated payload.

The corresponding rule for the UI is different but parallel: a stable layout pass captures its input collections once, so a row closure cannot address positions computed earlier in a pass that has already completed. The panel controller guards the window rect with a full-frame equality check and skips both `setContentSize` and `setFrame` when nothing moved, removing the redraw that previously defeated that guard.

## Detailed Component Analysis

### Usage statistics lifecycle

```mermaid
stateDiagram-v2
    [*] --> Clean : fresh install or import failed
    Clean --> Growing : record(usageKey)
    Growing --> Growing : repeated usageKey updates count and lastUsed
    Growing --> Pruned : records.count exceeds maxRecords
    Pruned --> Growing : older rows evicted
    Growing --> Reset : reset()
    Reset --> Clean : zeroed records and totalPresses
    Pruned --> Reset : reset()
```

**Diagram sources**
- [UsageStatistics.swift:20-40](file://Kaname/Core/Pure/UsageStatistics.swift#L20-L40)

The clean-start state comes from either an absent `usage.json`, a file whose schema cannot be decoded (which `JsonFileStore.load` salvages), or a migration/import path that falls back to default `UsageStatistics`. A brand-new install therefore begins with an empty statistics table. This is expected behavior, not corruption.

**Section sources**
- [UsageStore.swift:45-73](file://Kaname/Core/Storage/UsageStore.swift#L45-L73)
- [DataDirectory.swift:57-82](file://Kaname/Core/Storage/DataDirectory.swift#L57-L82)

### Usage table growth and eviction

```mermaid
flowchart TD
    Start(["record(usageKey)"]) --> Lookup["Find existing UsageRecord or create new row"]
    Lookup --> Update["Increment count<br/>Move lastUsed"]
    Update --> Total["totalPresses += 1"]
    Total --> SizeCheck{"records.count > 800?"}
    SizeCheck -->|No| End(["Done"])
    SizeCheck -->|Yes| Sort["Sort by lastUsed descending"]
    Sort --> Prefix["Keep mostRecent <= maxRecords"]
    Prefix --> Save["Replace records dictionary"]
    Save --> End
```

**Diagram sources**
- [UsageStatistics.swift:20-40](file://Kaname/Core/Pure/UsageStatistics.swift#L20-L40)

Important implications:

- An old entry is removed purely by recency of `lastUsed`, not by `count`.
- Eviction runs inside the pure statistics layer, not just on flush, so the in-memory table stays bounded between scheduled writes.
- `totalPresses` is not truncated by `prune()`. A very active session with repeated presses on the surviving 800 keys will accumulate a larger sum until the next explicit reset.

**Section sources**
- [UsageStatistics.swift:20-40](file://Kaname/Core/Pure/UsageStatistics.swift#L20-L40)

### Settings envelope, upgrade refusal, and debounced writes

`SettingsPayload` wraps the snapshot behind `schemaVersion`. During initialization, `SettingsStore` classifies the loaded file into three outcomes:

1. **Older:** logs an upgrade message and migrates `payload.settings`.
2. **Newer:** logs that the process is running read-only. Automatic rewrite returns `false`.
3. **Present but current:** migrates without treating the file as future.

A legacy `settings.v2` UserDefaults blob is migrated through the same pipeline. Older migration steps decode with optional presence, so unknown keys disappear naturally on the next successful write instead of failing decoding.

| Schema event | Behavior |
| --- | --- |
| File version < current | Migrate settings snapshot. |
| File version = current | Use snapshot as-is after normalization. |
| File version > current | Read-decoded subset only; refuse further overwrite. |
| Unknown field | Decode tolerantly and drop on next save. |
| Known missing field | Apply its documented default, not the user's stale absence. |

Writes use a `DispatchWorkItem` scheduled 0.35 seconds later. Subsequent changes cancel the prior item and replace it with a fresh one, so a slide gesture or fast typing saves only the latest coherent snapshot. `flush()` cancels pending work and runs `writeNow()` immediately on termination.

`writeNow()` refuses to overwrite when `canAutomaticallyRewrite(schemaVersion:)` is false, and logs only once per launch so an already-upgraded-but-refused state does not spam the diagnostics log.

**Section sources**
- [SettingsPayload.swift:1-110](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L110)
- [SettingsStore.swift:33-186](file://Kaname/Core/Storage/SettingsStore.swift#L33-L186)

### Corrupt-file salvage

Corruption is handled by `JsonFileStore.load(_:)`, not by individual stores:

1. Attempt to read and decode the file.
2. On failure, move the original to `<originalName>.corrupt-<epoch>.json`.
3. Log the move reason through `.settings`.
4. Return `nil` so the owning store creates the default in-memory state.

Both `UsageStore` and `SettingsStore` fall back gracefully when `load` returns nil. Settings creation then also eagerly writes the default snapshot, so the about panel never shows an empty data folder.

```mermaid
flowchart TD
    Read["Read JSON file"] --> Decode{"Decodable?"}
    Decode -->|Yes| Use["Use decoded value"]
    Decode -->|No| Stamp["Create *.corrupt-<epoch>.json name"]
    Stamp --> Move{"Move succeeded?"}
    Move -->|Yes| Log["Log salvage and return nil"]
    Move -->|No| FailLog["Log salvage failure and return nil"]
    Use --> End(["Owner uses value"])
    Log --> OwnerLoad["Owner creates defaults"]
    FailLog --> OwnerLoad
    OwnerLoad --> End
```

**Diagram sources**
- [DataDirectory.swift:57-102](file://Kaname/Core/Storage/DataDirectory.swift#L57-L102)

**Section sources**
- [DataDirectory.swift:57-102](file://Kaname/Core/Storage/DataDirectory.swift#L57-L102)

### Logging retention

Daily log files follow two independent policies. `LogRotationPolicy` computes names, day boundaries, rollover, and pruning. `ArtifactRetentionPolicy` applies a second layer of count and age rules to diagnostic artifacts beyond the rotation itself.

| Setting | Value | Effect |
| --- | --- | --- |
| `retentionDays` | 7 | Entire calendar days older than seven days are removed. |
| `totalLimitBytes` | 20 MiB | Oldest surviving non-today files are removed until the total fits. |
| `dailyFileLimitBytes` | 5 MiB | Below-warning lines stop entering today's file once the cap is exceeded. |

Rule 1 retains whole calendar days relative to `now`. Rule 2 then trims the remaining files from oldest to newest by date, including today's written size in the total. Today's own file is never pruned. Future-dated entries are exempt from age expiry but still participate in the size cap.

`FileLogStore` keeps writes off the event-tap path:

- Batching threshold is 32 lines.
- Maximum idle batch lifetime is 0.2 seconds.
- Failed or unreadable writes retain warning/error lines up to `batchSize * 2`.
- Open failures are retried at most once per minute.
- Verbose losses become bounded summary diagnostics rather than repeated full copies of the buffer.

**Section sources**
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)
- [ArtifactRetentionPolicy.swift:1-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L1-L95)
- [FileLogStore.swift:1-200](file://Kaname/Core/Services/FileLogStore.swift#L1-L200)

### Recording policy gates

`RecordingPolicy` decides what a recording event means. Its decision covers swallow behavior, cancellation, and whether a candidate binding should be assigned. It is a pure decision type driven by the event kind, modifiers, and the recording target:

| Target | Binding requirements |
| --- | --- |
| Panel, search, switcher | Must include Command, Option, or Control. |
| Run row or copy row | Not Escape or arrow keys; bare characters require modifiers; bare Space is allowed. |

The engine treats `.keyUp` and `.flagsChanged` as recorder bookkeeping, rejects repeats, treats interruption as cancel, and assigns a `HotkeySpec` only when the event passes `accepted(event,target:)`. The resulting binding is then subject to the recording feature toggle before it reaches any persistence layer.

**Section sources**
- [RecordingPolicy.swift:1-75](file://Kaname/Core/Pure/RecordingPolicy.swift#L1-L75)

### Restricted action policy gates

`RestrictedActionPolicy` maintains a chord whitelist for machine-affecting actions. Matching is by chord components rather than localized title, so duplicate Apple-menu names or system-hotkey spellings cannot bypass the restriction. Multi-step chords are allowed to run as long as no single step matches the rule.

The resulting `Restriction` flows through `PanelRowActionPlan.outcome(request:restriction:source:hasChord:)`, which converts every request — click, execute, copy shortcut, or copy menu item — into one consistent outcome. Restricted actions are never executed from any surface, and config-source rows have a separate unsupported-source path rather than being mislabeled as restricted system actions.

| Action | Chord pattern basis |
| --- | --- |
| Sleep | Command + Option + Power. |
| Restart | Control + Command + Power. |
| Shutdown | Control + Option + Command + Power. |
| Lock screen | Control + Command + Q tokens. |
| Log out | Shift + Command + Q tokens. |
| Force log out | Option + Shift + Command + Q tokens. |
| Force quit | Option + Command + Escape tokens. |

**Section sources**
- [RestrictedActionPolicy.swift:1-168](file://Kaname/Core/Pure/RestrictedActionPolicy.swift#L1-L168)

### Snapshot stability for the card band list

Kaname 2.3.6 documented seven identical `SIGTRAP` crash reports dated 2026-12-05. Each fault location pointed to an index-out-of-range read of `state.panel.groups` from within the closure supplied to `bandView`. That closure draws one card at a position computed during the surrounding layout pass; SwiftUI executes it after the pass completes and after potential intermediate invalidations. If a rebuild shrank the group collection in that interval, a cached position could index into a shorter array, and any keystroke fast enough to trigger a refresh while the closure was mid-execution would land past the end.

The fix moves the `groups` reference from the closure into the caller responsible for building the layout, capturing it alongside the flow calculation and passing it explicitly into `bandView`. A position computed in the same pass therefore addresses a collection guaranteed to still contain the element it points to. The overlay layer continues to read `engine.state.panel` elsewhere, but only through paths that do not combine layout-time indices with post-layout row closures.

The change is best understood as part of Kaname's general snapshot discipline rather than as isolated view plumbing: the statistics surface never mixes a collection read with a callback that may outlive the owning pass, and the layout pass itself is the boundary where the panel's groups may be observed safely.

A related repaint regression had the same root cause in spirit — applying size and frame on every draw instead of honoring the unchanged-frame check. Because `setContentSize` alone dirties layout, calling it unconditionally forced a full redraw even when `panel.frame == frame`. Guarding both `setContentSize` and `setFrame` behind the full-frame comparison restores the intended cheap redraw, and the same check now applies in the post-Space-settle re-layout path.

**Section sources**
- [OverlayView.swift:636-687](file://Kaname/UI/Overlay/OverlayView.swift#L636-L687)
- [SurfacePanelController.swift:201-230](file://Kanime/UI/Surface/SurfacePanelController.swift#L201-L230)

## Dependency Analysis

```mermaid
graph LR
    UsageStore["UsageStore"]
    UsageStatistics["UsageStatistics"]
    UsageSorting["UsageSorting"]
    UsageBreakdown["UsageBreakdown"]
    SettingsPayload["SettingsPayload"]
    SettingsStore["SettingsStore"]
    JsonFileStore["JsonFileStore"]
    DataDirectory["DataDirectory"]
    LogRotationPolicy["LogRotationPolicy"]
    ArtifactRetentionPolicy["ArtifactRetentionPolicy"]
    FileLogStore["FileLogStore"]
    RecordingPolicy["RecordingPolicy"]
    RestrictedActionPolicy["RestrictedActionPolicy"]
    OverlayView["OverlayView"]
    SurfacePanelController["SurfacePanelController"]

    UsageStore --> UsageStatistics
    UsageStore --> JsonFileStore
    UsageSorting --> UsageBreakdown
    UsageBreakdown --> UsageStatistics
    SettingsStore --> SettingsPayload
    JsonFileStore --> DataDirectory
    FileLogStore --> LogRotationPolicy
    FileLogStore --> ArtifactRetentionPolicy
    UsageStore --> RecordingPolicy
    UsageStore --> RestrictedActionPolicy
    OverlayView --> SurfacePanelController
```

**Diagram sources**
- [UsageStore.swift:16-133](file://Kaname/Core/Storage/UsageStore.swift#L16-L133)
- [UsageSorting.swift:10-46](file://Kaname/Core/Pure/UsageSorting.swift#L10-L46)
- [UsageBreakdown.swift:15-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L15-L81)
- [SettingsStore.swift:16-186](file://Kaname/Core/Storage/SettingsStore.swift#L16-L186)
- [FileLogStore.swift:15-64](file://Kaname/Core/Services/FileLogStore.swift#L15-L64)
- [OverlayView.swift:636-687](file://Kaname/UI/Overlay/OverlayView.swift#L636-L687)

The dependency graph has no cycle. Stores depend on pure types; pure types never import stores. Only `JsonFileStore` and `DataDirectory` reach the filesystem among the types directly involved in settings and statistics persistence. The overlay and panel controller form a separate presentation stack that derives panels from engine state without touching persistence.

**Section sources**
- [UsageStore.swift:1-133](file://Kaname/Core/Storage/UsageStore.swift#L1-L133)
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)

## Performance Considerations

The usage store avoids main-thread stalls by separating mutable memory state from file I/O:

| Concern | Implementation choice |
| --- | --- |
| Hot path | `record` updates `UsageStatistics` on the main actor. |
| Debounce | Cancel and reschedule a single `DispatchWorkItem`. |
| Delay | 1.2 seconds between a recorded press and the queued write. |
| Queue | Dedicated utility queue named `com.suliveevil.kaname.usage-write`. |
| Payload construction | Formed on the main actor, moved into a nonisolated static factory. |
| Termination | `flush(timeout:)` awaits up to 0.5 seconds. |

`SettingsStore` uses a shorter debounce — 0.35 seconds — because a settings slider or editor burst produces far more frequent mutations than hotkey execution. Both stores cancel previously pending work before scheduling the replacement item, preventing a slow tail from keeping the application alive longer than necessary.

For logs, the queue-bound batch size prevents thousands of small syscalls under heavy diagnostics volume, while the 0.2-second flush interval bounds crash loss to roughly one batch. A 5 MiB daily cap stops ordinary verbose output from expanding the directory without a hard upper bound.

On the presentation side, the cheapest panel redraw compares the entire destination rectangle. An unchanged frame now skips both `setContentSize` and `setFrame`, removing the layout mark that used to invalidate layout even when nothing moved. Geometry refresh, placement, and Space-settled relayout all reuse the same guard, so neither path regresses when anchor frames stabilize.

## Troubleshooting Guide

### Statistics table is empty after a fresh install

This is normal. `UsageStore.init` creates an empty `UsageStatistics` whenever there is no decodable file, and it then eagerly writes the default JSON so the data folder is never empty. Counts only appear after a binding has been successfully recorded at least once.

If rows appear only later, check whether the success path actually called `UsageStore.record(usageKey:at:)` for that binding. If the run was refused by `RestrictedActionPolicy` or by a disabled recording gate, no usage row is created.

**Section sources**
- [UsageStore.swift:45-73](file://Kaname/Core/Storage/UsageStore.swift#L45-L73)

### Statistics grow unbounded because retention is misconfigured

Two separate concerns mix easily:

- The **usage table** is capped by `UsageStatistics.maxRecords = 800`. This is an LRU cap, not a retention policy.
- **Diagnostic logs and artifacts** are controlled by `LogRotationPolicy` and `ArtifactRetentionPolicy`.

If the log folder grows without bound, inspect these conditions rather than increasing the usage cap:

1. `retentionDays` is effective only for files fully older than the count. A malformed day stamp outside the naming convention may survive pruning entirely.
2. `totalLimitBytes` prunes by oldest date; a corrupted clock can push valid-looking entries past the cap.
3. When `dailyFileLimitBytes` is reached, lines below warning level stop entering today's file and are counted instead of dropped immediately, so the *counted* loss rises while the on-disk total still shrinks according to pruning rules.
4. Menu-cache retention uses 200 entries and a 90-day age window, independently from logs.

A stuck write loop is guarded by the retry interval and retained-failure-line cap, but an externally modified `logs/` directory still needs manual cleanup.

**Section sources**
- [UsageStatistics.swift:16-40](file://Kaname/Core/Pure/UsageStatistics.swift#L16-L40)
- [LogRotationPolicy.swift:35-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L35-L148)
- [ArtifactRetentionPolicy.swift:37-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L37-L95)
- [FileLogStore.swift:65-150](file://Kaname/Core/Services/FileLogStore.swift#L65-L150)

### Settings file refuses to update after downgrading

When `loadedSchemaVersion` exceeds the build's `currentVersion`, `canAutomaticallyRewrite` returns false. `SettingsStore.writeNow()` then refuses to overwrite and logs once. This protects a newer configuration file from losing fields the older build cannot interpret.

To recover, reinstall the newer build or delete or quarantine `settings.json` and launch again so the build writes a fresh default. Do not edit the file manually while the application is running, because the store assumes ownership of that single writer path.

**Section sources**
- [SettingsStore.swift:86-186](file://Kaname/Core/Storage/SettingsStore.swift#L86-L186)
- [SettingsPayload.swift:20-45](file://Kaname/Core/Pure/SettingsPayload.swift#L20-L45)

### Statistics were reset, but pins remain

`UsageStore.reset()` clears only `statistics.records` and `statistics.totalPresses`. Favorites are a separate `Set<String>` and are not part of the statistical record set. This intentional distinction prevents a button labelled "Reset statistics" from silently unpins a user's pinned shortcuts.

**Section sources**
- [UsageStore.swift:66-84](file://Kaname/Core/Storage/UsageStore.swift#L66-L84)

### Duplicate rows for the same shortcut in different applications

This is expected. The breakdown is keyed by `bundleID|chord`, so two owners each have their own `count` and `lastUsed`. Global sorting keeps them as separate rows even when their chords are identical, with a deterministic tie-break through title, owner display name, and usage key.

**Section sources**
- [UsageBreakdown.swift:41-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L41-L81)
- [UsageSorting.swift:30-46](file://Kaname/Core/Pure/UsageSorting.swift#L30-L46)

### Missing title in the statistics list

A `title` becomes nil when the current scan has no binding item for that `usageKey`. `UsageBreakdown` still produces the row and recovers the chord from the cache key whenever possible. The chordless case is represented by an empty chord rather than a nil chord.

**Section sources**
- [UsageBreakdown.swift:48-81](file://Kaname/Core/Pure/UsageBreakdown.swift#L48-L81)

### Card band crashes while typing in the panel

A `SIGTRAP` index-out-of-range was reported seven times on 2026-12-05, all pointing to `state.panel.groups` accessed from the `bandView` row closure. The closure ran after the layout pass that produced its position; if a rebuild shortened the group array between those two stages, the closed-over position addressed a stale length. A keystroke landing inside that interval accelerated the mismatch and pushed the index past the end.

The remedy captures `state.panel.groups` in the layout pass itself and passes the resulting array directly to `bandView`, replacing any attempt to read the live property inside the row closure. Rebuilds that shorten the collection can now only produce positions within the captured array bounds.

If the symptom is intermittent rather than reproducible from a fixed sequence, check for intermediate state changes between builds — an additional property read, an extra `ForEach` traversal, or a subview that observes `engine.state` through a different path. The guard is strongest at the narrowest point where indices are formed.

Note that 2.3.6's second related fix removes an unconditional `setContentSize` call on every draw. If the same sequence previously produced layout churn that invalidated measurements, restoring the identical-frame comparison can reduce rebuilds but does not replace the grouping capture above; the two address different parts of the same timing window.

**Section sources**
- [OverlayView.swift:636-687](file://Kaname/UI/Overlay/OverlayView.swift#L636-L687)
- [SurfacePanelController.swift:201-230](file://Kaname/UI/Surface/SurfacePanelController.swift#L201-L230)
- [v2.3.6.md](file://docs/en/releases/v2.3.6.md)

## Conclusion

Kaname's statistics surface is intentionally narrow. It records identifiers, counts, and timestamps per `bundleID|chord`, enforced by a pure 800-entry LRU. Sorting selects between shortcut, app name, and description rather than exposing usage count as the primary identity, and aggregation joins records with known bindings while clearly distinguishing missing titles.

The privacy guarantees rest on the key shape rather than on access control: the key contains the app identity and chord representation, never typed text or query history. Raw events exist only in memory for the duration of processing. The settings envelope adds version-aware isolation, upgrade refusal, and debounced coalesced writes, while corrupt JSON is renamed instead of erased. Logs and artifacts are retained by both age and count, with today's log and partial crash fragments receiving extra protection.

The settings that gate whether statistics are recorded belong to the recording pipeline and the execution policy layer. When those gates deny a binding, or when `RestrictedActionPolicy` marks a chord as restricted, no usage row is created. When statistics are reset, only the automatic counters clear; pinned shortcuts and the underlying settings envelope continue to behave according to their own contracts.

The snapshot discipline that protects these payloads extends to presentation too. A collection owned by engine state must be observed once within the layout pass that turns it into positions and row closures; reading it again later pairs a derived index with whatever the live object has become. The panel controller applies the mirror principle to geometry: it compares the complete rectangle before accepting any content size or frame change, so the frame comparison remains the only thing deciding whether a redraw actually costs layout work.

## Appendices

### Sample persisted structures

#### Usage payload envelope

| Field | Purpose |
| --- | --- |
| `schemaVersion` | Persistent statistics schema version, currently 1. |
| `statistics.totalPresses` | Summed presses across every surviving record. |
| `statistics.records` | Dictionary from `usageKey` to `count` and `lastUsed`, capped at 800. |
| `favorites` | Optional pinned shortcut keys. |

#### Settings payload envelope

| Field | Purpose |
| --- | --- |
| `schemaVersion` | Active settings schema version supplied by the current build. |
| `settings` | `AppSettingsSnapshot`, possibly migrated from the stored version. |

Known upgrade transitions include the legacy run/copy row key pair, `triggerMode` split into gesture and modifier switches, removal of `allowPanelExecute`, removal of `allowSearchExecute`, addition of panel-order and paging-related fields, and splitting of layout settings across surfaces. Fields unknown to the running build decode as present-absent values and disappear on the next successful save.

#### Diagnostic retention structure

| Artifact | Count limit | Age limit | Notes |
| --- | --- | --- | --- |
| Crash reports | 20 | None | Newest report is never deleted. |
| Menu cache | 200 apps | 90 days | Derived but contributes titles to offline usage rows. |
| Daily logs | Pruned by retention and byte total | Calendar-day-based | Today's file is excluded from deletion. |

### Migration notes for schema bumps

1. Increment `AppSettingsSnapshot.currentSchemaVersion`.
2. Keep `decodeIfPresent`-style tolerance for fields removed in the previous bump.
3. Add migration branches ordered by destination version.
4. Leave newly added defaults applied through decoding where absent is semantically correct.
5. Record any required data movement in the migration branch; only change-driven defaults, such as copying palette hint values before a surface split, require a migration step.
6. Confirm `canAutomaticallyRewrite` accepts the old version and that `isFuture` declines the new one.
7. Add a test that decodes the older payload and verifies both field survival and final defaults.

Because future versions can be detected, the safe downgrade contract is:

- Old build reads the newer file through decodable properties only.
- Any automatic rewrite is refused.
- The user-visible settings derive from the decoded subset, with the refusal logged exactly once.
- Deleting or replacing the file restores normal write ability for the older build.

**Section sources**
- [SettingsPayload.swift:20-110](file://Kaname/Core/Pure/SettingsPayload.swift#L20-L110)
- [SettingsStore.swift:36-100](file://Kaname/Core/Storage/SettingsStore.swift#L36-L100)

### Privacy summary

| Surface | Content retained | Boundaries |
| --- | --- | --- |
| Usage statistics | `bundleID`, chord representation, count, last-used time | 800 keys, no raw key events, no text content. |
| Settings | Hotkeys, row keys, UI and automation preferences | Single owned JSON file with atomic write and corrupt salvage. |
| Diagnostic log | Level, tag, sanitized message, session loss count | Daily file, 7-day retention, 20 MiB total cap. |
| Crash artifacts | Report name, action names, last-used bundle identifier | Up to 20 reports with newest protection. |
| Menu cache | Identity-derived titles, key equivalents, enabled state | Up to 200 apps and 90 days. |

The public documentation also states that nothing leaves the machine except a user-initiated update check, that Secure Input is detected and hidden, and that the unified log contains only what a user exports explicitly.

**Section sources**
- [PRIVACY.md](file://docs/en/PRIVACY.md)
- [DiagModel.swift:39-56](file://Kaname/Core/Pure/DiagModel.swift#L39-L56)