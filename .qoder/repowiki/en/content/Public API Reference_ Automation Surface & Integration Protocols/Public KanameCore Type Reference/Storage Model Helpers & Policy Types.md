# Storage Model Helpers & Policy Types

<cite>
**Referenced Files in This Document**
- [SemanticVersion.swift](file://Kaname/Core/Pure/SemanticVersion.swift)
- [ArtifactRetentionPolicy.swift](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift)
- [LogRotationPolicy.swift](file://Kaname/Core/Pure/LogRotationPolicy.swift)
- [LogTailResult.swift](file://Kaname/Core/Pure/LogTailResult.swift)
- [LogLevelFilter.swift](file://Kaname/Core/Pure/LogLevelFilter.swift)
- [RingBuffer.swift](file://Kaname/Core/Pure/RingBuffer.swift)
- [EnginePolicy.swift](file://Kaname/Core/Pure/EnginePolicy.swift)
- [EnginePhase.swift](file://Kaname/Core/Pure/EnginePhase.swift)
- [DiagModel.swift](file://Kaname/Core/Pure/DiagModel.swift)
- [OverlayMetrics.swift](file://Kaname/Core/Pure/OverlayMetrics.swift)
- [KeyFormatter.swift](file://Kaname/Core/Pure/KeyFormatter.swift)
- [AppVersion.swift](file://Kaname/Core/Pure/AppVersion.swift)
- [UpdateChecker.swift](file://Kaname/Core/Services/UpdateChecker.swift)
- [FileLogStore.swift](file://Kaname/Core/Services/FileLogStore.swift)
- [RingBufferTests.swift](file://Tests/KanameCoreTests/RingBufferTests.swift)
- [SemanticVersionTests.swift](file://Tests/KanameCoreTests/SemanticVersionTests.swift)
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

This document describes the miscellaneous helper, policy and model types that underpin storage, diagnostics and metrics across the Kaname engine. These types live primarily in `Kaname/Core/Pure` (pure logic with no AppKit or SwiftUI coupling) and are consumed by services such as `UpdateChecker` and `FileLogStore`, whose public APIs drive storage retention, log rotation and crash-report tails.

The focus of this document is on:

- **`SemanticVersion`** — minimal semantic version parsing and comparison used by update checks and migration refusal.
- **Retention and rotation policies** — `ArtifactRetentionPolicy`, `LogRotationPolicy`, `LogLevelFilter` and `LogTailResult`.
- **Concurrent history storage** — `RingBuffer<T>`.
- **Lifecycle and diagnostic models** — `EnginePhase`, `EnginePolicy` (row eligibility, conflict scan state, search load state), `DiagModel` (levels, tags, action records).
- **UI metrics and formatting** — `OverlayMetrics`, `KeyFormatter` and `AppVersion`.

These types are deliberately small, pure where possible, and explicitly designed for thread safety or zero shared mutable state.

## Project Structure

All documented types reside in a single flat directory of "pure" value types, which keeps them easy to test without app lifecycle plumbing:

```mermaid
graph TB
    subgraph "Core/Pure - Pure Value Types"
        SV["SemanticVersion"]
        ARP["ArtifactRetentionPolicy<br/>RetentionCandidate"]
        LRP["LogRotationPolicy<br/>LogFileEntry"]
        LTF["LogLevelFilter"]
        LTR["LogTailResult"]
        RB["RingBuffer&lt;T&gt;"]
        EP["EnginePhase"]
        POL["EnginePolicy<br/>RowEligibility / ConflictScanState / SearchLoadState"]
        DM["DiagModel<br/>DiagLevel / DiagTag / ActionRecord"]
        OM["OverlayMetrics"]
        KF["KeyFormatter"]
        AV["AppVersion"]
    end

    subgraph "Core/Services - Consumers"
        UC["UpdateChecker"]
        FLS["FileLogStore"]
    end

    SV --> UC
    LRP --> FLS
    LTR --> FLS
    LTF --> FLS
    DM --> FLS
    ARP --> FLS
```

**Diagram sources**
- [SemanticVersion.swift:1-32](file://Kaname/Core/Pure/SemanticVersion.swift#L1-L32)
- [ArtifactRetentionPolicy.swift:1-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L1-L95)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)
- [LogLevelFilter.swift:1-18](file://Kaname/Core/Pure/LogLevelFilter.swift#L1-L18)
- [LogTailResult.swift:1-29](file://Kaname/Core/Pure/LogTailResult.swift#L1-L29)
- [RingBuffer.swift:1-52](file://Kaname/Core/Pure/RingBuffer.swift#L1-L52)
- [EnginePolicy.swift:1-34](file://Kaname/Core/Pure/EnginePolicy.swift#L1-L34)
- [EnginePhase.swift:1-16](file://Kaname/Core/Pure/EnginePhase.swift#L1-L16)
- [DiagModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)
- [OverlayMetrics.swift:1-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L1-L164)
- [KeyFormatter.swift:1-146](file://Kaname/Core/Pure/KeyFormatter.swift#L1-L146)
- [AppVersion.swift:1-56](file://Kaname/Core/Pure/AppVersion.swift#L1-L56)
- [UpdateChecker.swift:1-111](file://Kaname/Core/Services/UpdateChecker.swift#L1-L111)
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)

**Section sources**
- [SemanticVersion.swift:1-32](file://Kaname/Core/Pure/SemanticVersion.swift#L1-L32)
- [ArtifactRetentionPolicy.swift:1-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L1-L95)

## Core Components

| Type | Kind | Primary Role | Thread Safety |
| --- | --- | --- | --- |
| `SemanticVersion` | struct | Parse and compare `major.minor.patch` versions | `Sendable`, `nonisolated` |
| `RetentionCandidate` | struct | One file considered by artifact retention | `Sendable`, `nonisolated` |
| `ArtifactRetentionPolicy` | struct | Decide which artifacts to delete | `Sendable`, `nonisolated` |
| `LogFileEntry` | struct | One day-named log file on disk | `Sendable`, `nonisolated` |
| `LogRotationPolicy` | enum | Daily roll, prune, size cap for logs | `nonisolated`, pure |
| `LogTailResult` | enum | Result of reading a log tail | `Sendable`, `nonisolated` |
| `LogLevelFilter` | enum | Gate structured log levels against thresholds | `nonisolated`, pure |
| `RingBuffer<T>` | final class | Fixed-capacity rolling history | NSLock-guarded, concurrent-safe |
| `EnginePhase` | enum | Engine lifecycle stage | `Sendable`, `nonisolated` |
| `EnginePolicy` | enum container | Row eligibility, conflict/search states | `nonisolated` |
| `DiagLevel` | enum | Diagnostic log level ordered verbose→error | `Sendable`, `nonisolated` |
| `DiagTag` | enum | Grep keyword per log line | `Sendable`, `nonisolated` |
| `ActionRecord` | struct | Recent user action in ring buffer reports | `Sendable`, Codable |
| `OverlayMetrics` | enum | Panel geometry constants and sizing math | `nonisolated`, pure |
| `KeyFormatter` | enum container | Human-readable chord labels | `nonisolated`, pure |
| `AppVersion` | enum container | Bundled marketing + commit display | `nonisolated`, pure |

**Section sources**
- [SemanticVersion.swift:1-32](file://Kaname/Core/Pure/SemanticVersion.swift#L1-L32)
- [EnginePhase.swift:1-16](file://Kaname/Core/Pure/EnginePhase.swift#L1-L16)
- [EnginePolicy.swift:1-34](file://Kaname/Core/Pure/EnginePolicy.swift#L1-L34)
- [DiagModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)
- [OverlayMetrics.swift:1-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L1-L164)
- [KeyFormatter.swift:1-146](file://Kaname/Core/Pure/KeyFormatter.swift#L1-L146)
- [AppVersion.swift:1-56](file://Kaname/Core/Pure/AppVersion.swift#L1-L56)

## Architecture Overview

The components split naturally into three cooperating layers:

1. **Policies (pure)** — `SemanticVersion`, `ArtifactRetentionPolicy`, `LogRotationPolicy`, `LogLevelFilter`. They accept inputs (strings, dates, lists) and return decisions. They own no files and never mutate shared state.
2. **Storage and concurrency helpers** — `RingBuffer<T>` provides concurrent fixed-size history; `FileLogStore` owns the serial queue, batching, rolling and pruning, using the policies above.
3. **Diagnostics and UI models** — `DiagLevel`, `DiagTag`, `ActionRecord` describe what gets logged; `OverlayMetrics` and `KeyFormatter` shape UI presentation; `EnginePhase` describes lifecycle; `AppVersion` produces the single authoritative version string.

```mermaid
sequenceDiagram
    participant Caller as "Caller (Main / event-tap)"
    participant FLS as "FileLogStore"
    participant Policy as "LogRotationPolicy"
    participant FS as "File System"
    participant Tail as "tail()"

    Caller->>FLS: enqueue(level, tag, message)
    FLS->>FLS: prepareIfNeeded(now)
    FLS->>FLS: append() into pending batch
    FLS->>FLS: flush() on schedule
    Note over FLS: Batch flush every 0.2 s or at batchSize
    Tail->>FLS: tail(of: Date, lines: Int)
    FLS->>FS: read today's log file
    FS-->>FLS: UTF-8 data
    FLS->>FLS: suffix(count).map(String.init)
    FLS-->>Tail: LogTailResult.lines
```

**Diagram sources**
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)

**Section sources**
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)

## Detailed Component Analysis

### SemanticVersion

`SemanticVersion` is a minimal semver used by the update checker and migration logic. It implements `Comparable`, `Equatable` and `CustomStringConvertible`, with a `nonisolated` isolation so it can be passed between threads freely.

**Parsing rules**

- Whitespace and newlines are trimmed.
- A leading `v` or `V` prefix is stripped.
- Anything after the first `-` (pre-release) is dropped.
- Anything after the first `+` (build metadata) is dropped.
- Parts are split on `.`; `major` is required, `minor` and `patch` default to `0`.
- Non-numeric parts result in `nil` (parse failure).

Valid examples include `v1.2.0` → `1.2.0`, `2` → `2.0.0`, and `1.2.3-beta.1` → `1.2.3`. The invalid input `latest` parses to `nil`.

**Comparison**

Less-than compares `(major, minor, patch)` tuples lexicographically. Two versions equal when their tuple components match, regardless of original casing or pre-release suffix.

**Construction example path**: parse from a GitHub release tag via `UpdateChecker.handle`.

**Performance note**: Parsing happens once per check, not per row — the update check constructs one instance for the remote tag and one for the current version before comparing.

```mermaid
flowchart TD
    Start(["init?(raw)"]) --> Trim["Trim whitespace/newlines"]
    Trim --> StripV{"Starts with v/V?"}
    StripV -->|Yes| DropV["Remove first character"]
    StripV -->|No| PreRelease
    DropV --> PreRelease{"Contains '-'?"}
    PreRelease -->|Yes| TruncatePre["Split on '-', keep first part"]
    PreRelease -->|No| BuildMeta
    TruncatePre --> BuildMeta{"Contains '+'?"}
    BuildMeta -->|Yes| TruncateBuild["Split on '+', keep first part"]
    BuildMeta -->|No| Split
    TruncateBuild --> Split["Split on '.'"]
    Split --> MajorOK{"First part is Int?"}
    MajorOK -->|No| Fail(["return nil"])
    MajorOK -->|Yes| MinorPatch["minor = parts[1] ?? 0<br/>patch = parts[2] ?? 0"]
    MinorPatch --> Construct["Call init(major:minor:patch:)"]
    Construct --> Done(["SemanticVersion"])
```

**Diagram sources**
- [SemanticVersion.swift:1-32](file://Kaname/Core/Pure/SemanticVersion.swift#L1-L32)
- [SemanticVersionTests.swift:1-19](file://Tests/KanameCoreTests/SemanticVersionTests.swift#L1-L19)

**Section sources**
- [SemanticVersion.swift:1-32](file://Kaname/Core/Pure/SemanticVersion.swift#L1-L32)
- [SemanticVersionTests.swift:1-19](file://Tests/KanameCoreTests/SemanticVersionTests.swift#L1-L19)

### ArtifactRetentionPolicy and RetentionCandidate

`ArtifactRetentionPolicy` decides which crash reports and menu-cache entries are too old or too many. It operates on `RetentionCandidate` values carrying a filename, modification time and a partial-flag.

Two independent windows are applied together:

1. **Age rule** — an entry older than `maximumAge` is deleted.
2. **Count rule** — after age filtering, only the `keepMostRecent` newest entries survive.

Two entries are never deleted: partial fragments (`isPartial == true`) and the single newest non-partial entry (the "newest exception"). Count-based retention bounds growth; age-based retention removes folders full of stale entries that never reached the count limit.

**Built-in presets**

| Preset | `keepMostRecent` | `maximumAge` | Rationale |
| --- | --- | --- | --- |
| `crashReports` | 20 | `nil` (disabled) | 20 reports capture recurring patterns across days and updates; each carries a recent-action list and a 200-line log tail. No age rule so last-year bugs remain visible. |
| `menuCache` | 200 | 90 days | 200 apps covers 150–300-power users; entries are tens of kilobytes, capping the folder at tens of megabytes. |

**Construction example path**: access the static `crashReports` or `menuCache` presets, then call `artifactsToDelete(entries:now:)`.

```mermaid
flowchart TD
    Start(["artifactsToDelete(entries, now)"]) --> Keep["keep = max(1, keepMostRecent)"]
    Keep --> FilterPartial["deletable = filter { !isPartial }"]
    FilterPartial --> EmptyCheck{"deletable empty?"}
    EmptyCheck -->|Yes| ReturnEmpty(["return []"])
    EmptyCheck -->|No| Sort["Sort newest-first<br/>name as tie-break"]
    Sort --> Loop["Iterate index 0..N-1"]
    Loop --> NewestSkip{"index == 0?"}
    NewestSkip -->|Yes| Skip["Never delete newest"]
    Skip --> Next
    NewestSkip -->|No| TooOld{"tooOld?<br/>age > maximumAge"}
    TooOld -->|Yes| Doomed["append to doomed"]
    TooOld -->|No| BoundCheck{"index >= keep?"}
    BoundCheck -->|Yes| Doomed
    BoundCheck -->|No| Next["continue"]
    Doomed --> Next["next entry"]
    Next --> End(["return doomed"])
    ReturnEmpty --> End
```

**Diagram sources**
- [ArtifactRetentionPolicy.swift:1-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L1-L95)

**Section sources**
- [ArtifactRetentionPolicy.swift:1-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L1-L95)

### LogRotationPolicy and LogFileEntry

`LogRotationPolicy` drives daily-file rotation, retention and size caps. Each file name *is* its day (`kaname-YYYY-MM-DD.log`), parsed from the name rather than stored separately.

**Constants**

| Constant | Value | Meaning |
| --- | --- | --- |
| `filePrefix` | `"kaname-"` | File name prefix |
| `fileExtension` | `"log"` | File name extension |
| `retentionDays` | 7 | Days before pruned |
| `totalLimitBytes` | 20 MB | Total cap across all log files |
| `dailyFileLimitBytes` | 5 MB | Daily file size above which lower levels are dropped |

**Name helpers**

- `dayStamp(for:date:timeZone:)` — `yyyy-MM-dd` built from integers, avoiding a `DateFormatter`.
- `date(fromDayStamp:timeZone:)` — round-trips a stamp through `Calendar`; `2026-02-30` correctly fails because it does not name a real day.
- `fileName(for:date:timeZone:)` — `kaname-YYYY-MM-DD.log`.
- `date(fromFileName:timeZone:)` — decodes a log file name, or `nil` if the pattern does not match.
- `shouldRollover(currentFileName:now:timeZone:)` — `true` when the current day has changed.

**Pruning**

`filesToPrune(entries:totalLimit:retentionDays:timeZone:now:)` applies two rules in order:

1. **Retention** — a file whose day is `retentionDays` or more before `now`'s day goes. Today's file is never a candidate.
2. **Size** — while the byte total (including today's file) exceeds `totalLimit`, the oldest remaining file goes.

A future-dated file is not expired by rule 1 but still counts toward the size cap, preventing runaway clocks from growing the folder.

**Construction example path**: obtain today's file name via `fileName(for:now:timeZone:)`, then `filesToPrune(entries:totalLimit:retentionDays:timeZone:now:)`.

```mermaid
flowchart TD
    Start(["filesToPrune(entries,...)"]) --> Today["todayName = fileName(for:now)"]
    Today --> Candidates["candidates = entries - today's file"]
    Candidates --> AgeRule["Filter survivors where age < retentionDays"]
    AgeRule --> Expired["expired = candidates - survivors"]
    Expired --> Sort["survivors sorted oldest-first"]
    Sort --> SizeLoop["while runningTotal > totalLimit"]
    SizeLoop --> RemoveOldest["removeFirst(), append oversized"]
    RemoveOldest --> SizeLoop
    SizeLoop --> Done(["return expired + oversized"])
```

**Diagram sources**
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)

**Section sources**
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)

### LogLevelFilter

`LogLevelFilter` is the gate for the file log. Its default behavior lets `error`, `warning` and `info` through, while `debug` and `verbose` require `verboseEnabled == true`. The design intent is explicit: failures are always `I/W/E` and never depend on any switch — a log that goes quiet exactly when things break would be worse than no log.

| `DiagLevel` | `verboseEnabled = false` | `verboseEnabled = true` |
| --- | --- | --- |
| `.error` | logged | logged |
| `.warning` | logged | logged |
| `.info` | logged | logged |
| `.debug` | filtered | logged |
| `.verbose` | filtered | logged |

**Section sources**
- [LogLevelFilter.swift:1-18](file://Kaname/Core/Pure/LogLevelFilter.swift#L1-L18)

### LogTailResult

`LogTailResult` distinguishes three outcomes of trying to read the last lines of a log file:

| Case | `lines` | `error` | Meaning |
| --- | --- | --- | --- |
| `.lines([String])` | Last `count` lines, possibly empty | `nil` | File was read successfully |
| `.missing` | `[]` | `nil` | No file for that day — normal, not an error |
| `.unreadable(String)` | `[]` | Reason string | File exists (or should) but could not be decoded |

The distinction matters because a caller previously could not tell a day with no log file from a file that existed but could not be read; both had looked like an empty array, which silently removed context from every subsequent crash report.

**Section sources**
- [LogTailResult.swift:1-29](file://Kaname/Core/Pure/LogTailResult.swift#L1-L29)

### RingBuffer

`RingBuffer<T>` is a fixed-capacity, thread-safe rolling buffer backed by a plain array plus an `NSLock`. Capacity must be positive; a precondition asserts this at construction.

**API surface**

| Member | Signature | Complexity | Behavior |
| --- | --- | --- | --- |
| `capacity` | `let` | O(1) | Read-only capacity |
| `count` | `var` getter | O(1) | Current number of entries |
| `isFull` | `var` getter | O(1) | Whether `items.count == capacity` |
| `append(_:)` | func | Amortized O(1) | Silently drops the oldest entry when full |
| `snapshot()` | func | O(n) | All entries, oldest first |
| `removeAll()` | func | O(n) | Empties the buffer |

Every mutating method locks before touching `items`, so concurrent producers and consumers (MainActor engine, event-tap callback, background scan queue) cannot interleave inconsistent reads/writes. Because the default capacity in usage is small (30 user actions), the `O(n)` snapshot cost is negligible.

**Construction example path**: `RingBuffer<ActionRecord>(capacity: 30)`, then `append(...)`, `snapshot()`, `count`, `isFull`, `removeAll()`.

```mermaid
classDiagram
    class RingBuffer~T~ {
        +Int capacity
        -[T] items
        -NSLock lock
        +init(capacity: Int)
        +Int count
        +Bool isFull
        +void append(T)
        +[T] snapshot()
        +void removeAll()
    }
```

**Diagram sources**
- [RingBuffer.swift:1-52](file://Kaname/Core/Pure/RingBuffer.swift#L1-L52)

**Section sources**
- [RingBuffer.swift:1-52](file://Kaname/Core/Pure/RingBuffer.swift#L1-L52)
- [RingBufferTests.swift:1-43](file://Tests/KanameCoreTests/RingBufferTests.swift#L1-L43)

### EnginePolicy and EnginePhase

`EnginePhase` describes where the panel session is:

| Case | Meaning |
| --- | --- |
| `.idle` | No panel, keys pass through |
| `.armed` | Trigger held long enough, waiting for the panel to open |
| `.active` | Panel or search palette owns the keyboard |

`EnginePolicy` groups three distinct cross-cutting enums:

- `RowEligibility` — currently delegates to `isEnabled`; shared so a disabled menu item cannot execute from another surface after being blocked.
- `ConflictScanState` — `idle`, `scanning`, `complete`, `partial(failed:)`, `failed`. `finished(successes:failures:)` returns `.failed` when no successes occurred despite failures, `.partial(...)` when some scans failed, otherwise `.complete`.
- `SearchLoadState` — `idle`, `loading`, `ready`, `permissionDenied`, `failed`, describing why the search palette has or lacks results.

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> armed : trigger held
    armed --> active : panel opens
    active --> idle : panel dismissed
    armed --> idle : timeout
```

**Diagram sources**
- [EnginePhase.swift:1-16](file://Kaname/Core/Pure/EnginePhase.swift#L1-L16)

**Section sources**
- [EnginePhase.swift:1-16](file://Kaname/Core/Pure/EnginePhase.swift#L1-L16)
- [EnginePolicy.swift:1-34](file://Kaname/Core/Pure/EnginePolicy.swift#L1-L34)

### DiagModel

`DiagModel` defines the building blocks of structured logging:

- **`DiagLevel`** — `Int` raw-value enum ordered verbose→error: `verbose=0`, `debug=1`, `info=2`, `warning=3`, `error=4`. Implements `CaseIterable` and `Comparable`.
- **`character`** — single-character spelling in the log line: `V`, `D`, `I`, `W`, `E`.
- **`DiagTag`** — grep keyword per log line: `start`, `perm`, `tap`, `scan`, `inject`, `net`, `run`, `settings`, `ui`, `crash`, `exit`, `export`. The raw value *is* the keyword so bracketed searches align with cases.
- **`keyword`** — `[tap]`-style label derived from the raw value.
- **`ActionRecord`** — Codable record of a recent user action, containing `ts` (seconds since 1970, a `TimeInterval`), `action` (what the action was) and `target` (bundle identifier, `nil` for app-global actions). Notably, sensitive content (menu item text, typed characters, filter text) is deliberately excluded.

JSON encoding samples follow from these Codable and `RawRepresentable` choices:

| Type | JSON shape |
| --- | --- |
| `DiagLevel.verbose` | `0` |
| `DiagTag.tap` | `"tap"` |
| `DiagTag.keyword` | `"[tap]"` |
| `ActionRecord` | `{"ts": 1732293322.123, "action": "...", "target": "com.example.app"}` |

**Section sources**
- [DiagModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)

### OverlayMetrics

`OverlayMetrics` holds the layout constants and geometry math shared between the panel controller and the SwiftUI view, deliberately free of AppKit and SwiftUI so tests can assert sizes directly.

**Layout constants**

| Constant | Value | Purpose |
| --- | --- | --- |
| `columnWidth` | 248 | Column width |
| `rowHeight` | 30 | Row height |
| `padding` | 16 | Outer margin |
| `groupHeaderHeight` | 24 | Section header |
| `cardHorizontalInset` | 6 | Card horizontal inset |
| `cardVerticalInset` | 4 | Card vertical inset |
| `cardGap` | 10 | Gap between cards |
| `cardRuleHeight` | 1 | Hairline under card title strip |
| `maxPanelHeight` | 720 | Maximum panel height |
| `minPanelHeight` | 190 | Minimum panel height |
| `headerHeight` | 54 | Title bar |
| `footerHeight` | 32 | Footer |
| `ruleHeight` | 1 | Rule height |
| `contentTopPadding` | 8 | List padding top |
| `contentBottomPadding` | 10 | List padding bottom |
| `chromeHeight` | computed | Header + rule + footer + list padding |
| `denseColumnStride` | 300 | Grid stride for screen-filling pages |
| `screenVerticalReserve` | 150 | Space kept by the screen |
| `columnSpacing` | 18 | Gap between adjacent grid columns |

**Sizing functions**

| Function | Purpose |
| --- | --- |
| `fillScreenPageSize(visibleFrame:maxItemsPerPage:)` | Rows per page when panel fills the screen |
| `rowsPerColumn(panelHeight:cardCount:headingCount:)` | Rows one column can show after chrome, gaps, card insets |
| `fittedPageSize(maxItemsPerPage:columns:panelHeight:cardCount:headingCount:)` | Rows a page may hold (user setting upper bound vs. geometry) |
| `columns(forWidth:)` | Columns at cheat-sheet density, capped at four |
| `size(for state:settings:)` | Panel `CGSize` from settings column count |
| `size(for state:settings:width:)` | Panel `CGSize` from supplied width |

```mermaid
flowchart TD
    Start(["size(for state, settings)"]) --> Columns["columns = max(1, min(settings.columnCount, 4))"]
    Columns --> Width["width = columns * columnWidth + gaps + padding*2"]
    Width --> PageCards["pageCards = state.groups mapped to PanelPageFlow.Card"]
    PageCards --> Content["content = max(stacked fitted height, budget fitted height)"]
    Content --> Clamp["height = clamp(minPanelHeight, content, maxPanelHeight)"]
    Clamp --> Return(["CGSize(width: max(width, 300), height)"])
```

**Diagram sources**
- [OverlayMetrics.swift:1-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L1-L164)

**Section sources**
- [OverlayMetrics.swift:1-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L1-L164)

### KeyFormatter

`KeyFormatter` renders chords the way macOS does: `⌃⌥⇧⌘` ordering, no separators, e.g. `⇧⌘3`. It is `nonisolated` and stateless, callable from nonisolated scanners and verdicts.

**Style**

| Style | Modifiers | Separators | Label for non-letter tokens |
| --- | --- | --- | --- |
| `.symbols` | `⌃ ⌥ ⇧ ⌘ 🌐` | none (chord strokes separated by space) | Uppercased letter, or `F1`…`F20` |
| `.words` | `control option shift command fn` | ` + ` between modifiers, `, ` between strokes | Lowercase-ish names (`escape`, `delete`) or uppercased letter |

**API summary**

| Member | Purpose |
| --- | --- |
| `render(_:style:)` | Full chord as joined text |
| `render(step:style:)` | One step as joined text |
| `segments(for:style:)` | Segmented form (modifiers, key, separator) for per-glyph highlighting |
| `symbol(for:)` | Symbol glyph for a modifier set |
| `word(for:)` | Word form for a modifier set |
| `label(for:style:)` | Human-readable label for a key token |
| `breadcrumb(for:style:)` | Compact segments used in breadcrumbs |
| `noShortcutPlaceholder` | `"—"` placeholder |

**Encoding sample**: `KeyChord` → `"⌘K"` (symbols) or `"command K"` (words); special keys map as shown in the source.

**Section sources**
- [KeyFormatter.swift:1-146](file://Kaname/Core/Pure/KeyFormatter.swift#L1-L146)

### AppVersion

`AppVersion` centralises the single authoritative version display. A build is identified by its source commit rather than a monotonic build number; `scripts/stamp_commit.sh` writes the short commit into `Info.plist` as `KamakCommit`. A build lacking that key shows `unknown` instead of falling back to `CFBundleVersion`, which is precisely the problem this type exists to avoid.

- `shortCommitLength` — 7 characters.
- `display(shortVersion:commit:)` — `v<marketing> (<hash>)`, e.g. `v2.3.0 (66e5582)` or `v2.3.4 (fe9e2c0-dirty)`.
- `shortCommit(_:)` — truncates the leading hex portion to seven characters while preserving a trailing `-dirty` marker so the About tab and diagnostics report name consistent commits.

The `Bundle.kanameVersionDisplay` extension reads the Info dictionary once, so the About tab, launch log, diagnostics export and crash report cannot drift apart.

**Section sources**
- [AppVersion.swift:1-56](file://Kaname/Core/Pure/AppVersion.swift#L1-L56)

### UpdateChecker integration

`UpdateChecker` is the consumer that demonstrates `SemanticVersion` in practice. Its `handle(data:response:error:currentVersion:elapsed:)` builds a `SemanticVersion` from the remote `tag_name` and from the local `currentVersion`, logs a warning on parse failure, then branches on `latest > current`:

- Greater → `state = .available(tag, url)`.
- Otherwise → `state = .upToDate(currentVersion)`.

A newer remote version compared equal to the running version does not prompt, so a build pinned to an exact tag stays reported as up to date.

```mermaid
sequenceDiagram
    participant UC as "UpdateChecker"
    participant SV as "SemanticVersion"
    participant Diag as "Diag"

    UC->>SV: SemanticVersion(tag)
    alt tag not valid semver
        SV-->>UC: nil
        UC->>Diag: warning("update-check failed reason=parse")
        UC-->>UC: state = .failed
    else valid semver
        SV-->>UC: latest
        UC->>SV: SemanticVersion(currentVersion)
        alt currentVersion not valid
            SV-->>UC: nil
            UC->>Diag: warning("update-check failed reason=parse")
            UC-->>UC: state = .failed
        else valid current
            SV-->>UC: current
            UC->>UC: latest > current ?
            alt true
                UC-->>UC: state = .available(tag, url)
            else
                UC-->>UC: state = .upToDate(currentVersion)
            end
        end
    end
```

**Diagram sources**
- [UpdateChecker.swift:1-111](file://Kaname/Core/Services/UpdateChecker.swift#L1-L111)
- [SemanticVersion.swift:1-32](file://Kaname/Core/Pure/SemanticVersion.swift#L1-L32)

**Section sources**
- [UpdateChecker.swift:1-111](file://Kaname/Core/Services/UpdateChecker.swift#L1-L111)

## Dependency Analysis

The dependency graph below shows how the pure policies feed the services that actually touch the file system.

```mermaid
graph LR
    SV["SemanticVersion"] --> UC["UpdateChecker"]
    LRF["DiagLevel / DiagTag / ActionRecord"] --> FLS["FileLogStore"]
    LF["LogLevelFilter"] --> FLS
    LTP["LogRotationPolicy / LogFileEntry"] --> FLS
    LTR["LogTailResult"] --> FLS
    ARP["ArtifactRetentionPolicy / RetentionCandidate"] --> FLS
    RB["RingBuffer&lt;T&gt;"] --> DM["ActionRecord"]
    DM --> FLS
    OM["OverlayMetrics"] --> UI["Panel Controller / SwiftUI"]
    KF["KeyFormatter"] --> UI
    AV["AppVersion"] --> UI
    EP["EnginePhase"] --> UI
```

**Diagram sources**
- [SemanticVersion.swift:1-32](file://Kaname/Core/Pure/SemanticVersion.swift#L1-L32)
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)
- [UpdateChecker.swift:1-111](file://Kaname/Core/Services/UpdateChecker.swift#L1-L111)
- [OverlayMetrics.swift:1-164](file://Kaname/Core/Pure/OverlayMetrics.swift#L1-L164)
- [KeyFormatter.swift:1-146](file://Kaname/Core/Pure/KeyFormatter.swift#L1-L146)
- [RingBuffer.swift:1-52](file://Kaname/Core/Pure/RingBuffer.swift#L1-L52)

Key coupling observations:

- `FileLogStore` depends on `LogRotationPolicy` for naming, rollover decisions, decoding and pruning, and on `LogTailResult` as its public tail API. It also owns a `DateFormatter` instance, making it not pure; this is intentional because file I/O is side-effecting by nature.
- `UpdateChecker` depends on `SemanticVersion` purely for comparison; the version comparison is what guards upgrade prompts and the same type is expected to guard migration refusal when on-disk schema is newer than running.
- `RingBuffer<T>` is generic and owned by callers; the only concrete payload used is `ActionRecord`, which itself depends on `DiagModel` for its timestamp and label fields.
- `OverlayMetrics` and `KeyFormatter` are leaf dependencies — they are consumed by presentation layers but do not depend on diagnostics storage.

**Section sources**
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)
- [UpdateChecker.swift:1-111](file://Kaname/Core/Services/UpdateChecker.swift#L1-L111)

## Performance Considerations

- **`RingBuffer.append` is amortized O(1).** When the buffer is full it removes the first element and appends the new one; the dominant constant factor is the `removeFirst()` on a small array. The default usage (30 entries) makes even the `O(n)` `snapshot()` negligible.
- **`SemanticVersion` is parsed once per launch/check.** In `UpdateChecker.handle` a single `SemanticVersion` is constructed for the remote tag and one for the current version before the comparison. There is no repeated re-parsing during iteration.
- **`LogRotationPolicy.dayStamp` avoids `DateFormatter`.** Building the stamp from integer year/month/day parts sidesteps a cached formatter that would have introduced shared mutable state and a lock inside a type that lives under `Core/Pure`.
- **File log batches reduce syscalls.** `FileLogStore` accumulates up to `batchSize = 32` lines and flushes every `flushInterval = 0.2` s, keeping the latency of a write from dominating the event-tap path.
- **Retention and pruning are bounded by input count.** `ArtifactRetentionPolicy.artifactsToDelete` sorts the deletable slice once and scans linearly; the sort dominates at O(k log k) for k deletable candidates. `LogRotationPolicy.filesToPrune` performs one additional sort of survivors.
- **Crash log tail reads are bounded by `count` (default 200).** `tail(of:lines:)` takes the suffix rather than scanning backwards, and rejects non-UTF-8 input immediately with an `unreadable` result instead of returning an empty array.
- **Open retries are rate-limited.** Failed file opens retry at most once per minute, so a read-only folder cannot become an I/O storm.

## Troubleshooting Guide

**`SemanticVersion` parses to `nil` unexpectedly.**

Verify the input is not a pre-release/build-suffixed string beyond the first `-` or `+`, and that the first segment is numeric. Inputs such as `latest` fail by design. Check `UpdateChecker.handle` — any parse failure sets the state to `.failed` rather than prompting.

**Migration refuses because on-disk is newer than running.**

Because `SemanticVersion` compares tuples lexicographically, a higher major or minor component on disk indicates a newer schema. Ensure the running build's version string matches the bundle's marketing version; a mismatch causes the on-disk check to report "newer" even though the binary was freshly built.

**Artifact retention deletes everything.**

If `keepMostRecent` is zero or negative it is treated as `1`, which is the intended invariant ("keep the newest"). If the folder becomes effectively empty after the newest-entry exception, verify there are no partial fragments skewing the input and that the caller is passing actual entries.

**Log rotation leaves too many files or not enough.**

Confirm `retentionDays` (default 7) and `totalLimitBytes` (default 20 MB) are unchanged from defaults. Remember that the size rule applies *after* retention and includes today's file in the running total; a future-dated file is never expired by retention but still counts toward the cap.

**Log tail appears empty in crash reports.**

Read the `LogTailResult` case, not just `lines`:

- `.missing` means no log file for that day — normal for fresh sessions.
- `.unreadable(reason)` means the file exists but is not valid UTF-8 or could not be read — inspect `error`.
- `.lines([])` means the file existed and was readable but contained fewer than `count` lines.

**Log stops writing when the folder is read-only.**

`FileLogStore` logs one warning per retry window instead of spamming, and retains warning/error lines (bounded by `retainedFailureLines = batchSize * 2`) so the explanation survives the outage. Check the `droppedLineCount` property on the diagnostics path to confirm the store detected an unwritable file.

**Diagnostic output is too quiet.**

The file log defaults to info-and-above. To capture debug and verbose, set `verboseEnabled` to `true` before calling the logger. Failures remain visible regardless, since `error`/`warning`/`info` are always allowed.

**RingBuffer contents look out of order.**

Append preserves insertion order and overwrites the oldest entry. Callsites expect the oldest-surviving entry to be the earliest in the returned array; the contract is exercised by `RingBufferTests.testWrapOverwritesOldest`.

**Section sources**
- [SemanticVersion.swift:1-32](file://Kaname/Core/Pure/SemanticVersion.swift#L1-L32)
- [ArtifactRetentionPolicy.swift:1-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L1-L95)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)
- [LogTailResult.swift:1-29](file://Kaname/Core/Pure/LogTailResult.swift#L1-L29)
- [LogLevelFilter.swift:1-18](file://Kaname/Core/Pure/LogLevelFilter.swift#L1-L18)
- [RingBuffer.swift:1-52](file://Kaname/Core/Pure/RingBuffer.swift#L1-L52)
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)
- [UpdateChecker.swift:1-111](file://Kaname/Core/Services/UpdateChecker.swift#L1-L111)

## Conclusion

The documented types form a thin, testable foundation beneath Kaname's storage, diagnostics and metrics layer. Policies (`SemanticVersion`, `ArtifactRetentionPolicy`, `LogRotationPolicy`, `LogLevelFilter`) answer narrow questions with no side effects, while `RingBuffer<T>` provides the only concurrent mutable primitive needed for recent-history reporting. Together they let `FileLogStore` and `UpdateChecker` make durable decisions about disk growth, version freshness and diagnostic visibility — all expressible in concise assertions against value types rather than filesystem probes.