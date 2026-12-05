# Diagnostics, Crash Reporting & Structured Logging

<cite>
**Referenced Files in This Document**
- [Diag.swift](file://Kaname/Core/Services/Diag.swift)
- [DiagModel.swift](file://Kaname/Core/Pure/DiagModel.swift)
- [FileLogStore.swift](file://Kaname/Core/Services/FileLogStore.swift)
- [LogLevelFilter.swift](file://Kaname/Core/Pure/LogLevelFilter.swift)
- [LogRotationPolicy.swift](file://Kaname/Core/Pure/LogRotationPolicy.swift)
- [CrashReporter.swift](file://Kaname/Core/Services/CrashReporter.swift)
- [CrashLogFormatter.swift](file://Kaname/Core/Pure/CrashLogFormatter.swift)
- [DiagnosticsExporter.swift](file://Kaname/Core/Services/DiagnosticsExporter.swift)
- [DiagnosticsReportBuilder.swift](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift)
- [DiagnosticsRedactor.swift](file://Kaname/Core/Pure/DiagnosticsRedactor.swift)
- [DiagnosticsReporter.swift](file://Kaname/Core/Engine/DiagnosticsReporter.swift)
- [Sanitizer.swift](file://Kaname/Core/Pure/Sanitizer.swift)
- [observability-architecture.md](file://docs/en/observability-architecture.md)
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
This document explains how Kaname records diagnostics so they remain useful after the user experiences an incident and can safely be attached to a bug report. The system has two complementary surfaces:
- A single call site façade, `Diag`, routes every structured log through one level filter, one redaction rule set, one rotation policy, and one persistent file sink. That façade also mirrors lines into macOS unified logging for development.
- A crash surface captures exceptions and fatal signals without depending on a running application state, producing minimal fragments at crash time and complete reports the next launch.

The central safety contract is that nothing in the diagnostic pipeline should prevent the observed app from continuing or quitting: diagnostics are failures-only by nature, never control flow. A logger cannot throw out of the hot path, it must degrade to silence. The only thing users export is a zip produced explicitly from Settings → About → Diagnostics, or an auto-created crash report; nothing is uploaded.

## Project Structure
Observability spans five layers:

| Layer | Responsibility | Primary Types |
|---|---|---|
| Instrumentation façade | Single entry point and routing into sinks | `Diag` |
| Level filtering | Default info-plus policy with optional verbose expansion | `LogLevelFilter` |
| Persistence | One serial writer, daily files, batched writes, rotation, retention | `FileLogStore`, `LogRotationPolicy` |
| Redaction | One pass before any data leaves this Mac | `Sanitizer`, `DiagnosticsRedactor` |
| Crashes & exports | Signal-safe capture, next-launch completion, zipped diagnostic artifact | `CrashReporter`, `CrashLogFormatter`, `DiagnosticsExporter`, `DiagnosticsReportBuilder`, `DiagnosticsReporter` |

```mermaid
graph TB
    CallSite["Every component"] --> Diag["Diag façade"]
    Diag --> Filter["LogLevelFilter"]
    Filter --> Unified["os.Logger mirror"]
    Filter --> Store["FileLogStore"]
    Store --> Rotate["LogRotationPolicy"]
    Store --> Sanitize["Sanitizer.prepare"]
    Exporter["DiagnosticsExporter"] --> LogFolder["~/Library/Application Support/Kaname/logs"]
    Exporter --> CrashFolder["~/Library/Application Support/Kaname/crash"]
    Reporter["DiagnosticsReporter"] --> Builder["DiagnosticsReportBuilder"]
    Builder --> Redactor["DiagnosticsRedactor"]
    Redactor --> Sanitize
    CrashReporter["CrashReporter"] --> Formatter["CrashLogFormatter"]
```

**Diagram sources**
- [Diag.swift:20-200](file://Kaname/Core/Services/Diag.swift#L20-L200)
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [DiagnosticsExporte.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-L200)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

**Section sources**
- [Diag.swift:20-200](file://Kaname/Core/Services/Diag.swift#L20-L200)
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)
- [observability-architecture.md:1-200](file://docs/en/observability-architecture.md#L1-L200)

## Core Components
- `Diag` is the single entry point for durable diagnostics. It exposes `verbose/debug/info/warning/error` plus an action recorder, uses a level gate before message evaluation, mirrors into four `os.Logger` categories, and enqueues lines into a shared `FileLogStore`.
- `DiagLevel` orders the levels from most verbose to most severe and supplies the one-character code written to each log line. `DiagTag` supplies grep-friendly keywords such as `[tap]`, `[scan]`, `[settings]`, and `[crash]`.
- `FileLogStore` batches up to 32 lines or 200 ms, owns one writable handle per day, and enforces daily rollover and global retention/size policies. Writes never block the caller.
- `LogLevelFilter` makes `info`/`warning`/`error` always visible while gating `debug` and `verbose` behind the user’s verbose switch.
- `LogRotationPolicy` encodes the day in the file name, decides rollover, and prunes both too-old and oversized files without ever touching the currently open day.
- `Sanitizer` removes or masks query strings, credentials, e-mails, hashes, base64 blobs, control characters, and replaces the home directory with `~`. Failed regexes are tracked as build facts rather than crashes.
- `DiagnosticsRedactor` applies sanitization recursively over JSON metadata and names every field that changed. Empty redacted fields mean “nothing leaked”; non-empty means “the archive was sanitized here”.
- `DiagnosticsReportBuilder` assembles the settings-backed JSON payload and delegates all redaction to `DiagnosticsRedactor`. Its `Input` struct makes the output deterministic and testable.
- `DiagnosticsReporter` is the Engine-layer bridge. It snapshots visible engine state but does not interpret it, then produces the same redacted report format as the exporter.
- `DiagnosticsExporter` collects logs, crash files, recovery notices, dropped-line counts, and permission/state facts into a timestamped `.zip`; it deliberately has no networking.
- `CrashReporter` installs exception and signal handlers, manages the unexpected-exit sentinel, precomputes async-signal-safe fragments, and completes them the next launch.
- `CrashLogFormatter` converts crash context into stable JSON, pretty-prints keys, and builds human-readable error fragments instead of silently returning empty documents.

**Section sources**
- [Diag.swift:20-200](file://Kaname/Core/Services/Diag.swift#L20-L200)
- [DiagModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)
- [LogLevelFilter.swift:1-18](file://Kaname/Core/Pure/LogLevelFilter.swift#L1-L18)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)
- [DiagnosticsExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-L200)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

## Architecture Overview
The observable system is intentionally split between what survives inside a process and what survives across launches.

```mermaid
flowchart TD
    Call["Application code"] --> DiagCall["Diag.level(tag, message)"]
    DiagCall --> Gate{"level enabled?"}
    Gate -->|"No"| Silent["Degrade to silent"]
    Gate -->|"Yes"| Mirror["Write unified os.Logger"]
    Gate --> Enqueue["Enqueue FileLogStore"]
    Enqueue --> Batch["Batch buffer<br/>32 lines or 200 ms"]
    Batch --> RotateCheck{"Day changed<br/>or cap exceeded?"}
    RotateCheck -->|"New day"| Open["Open kaname-YYYY-MM-DD.log"]
    RotateCheck -->|"Same day"| Append["Append to current handle"]
    Open --> Prune["Prune old/expensive files"]
    Append --> Sanitize["Sanitizer.prepare + home prefix → ~"]
    Prune --> Sanitize
    Sanitize --> Disk["Disk write"]
```

**Diagram sources**
- [Diag.swift:95-200](file://Kaname/Core/Services/Diag.swift#L95-L200)
- [FileLogStore.swift:85-301](file://Kaname/Core/Services/FileLogStore.swift#L85-L301)
- [LogRotationPolicy.swift:75-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L75-L148)
- [Sanitizer.swift:85-156](file://Kaname/Core/Pure/Sanitizer.swift#L85-L156)

The exported artifact contains three related pieces:
1. The day’s log files.
2. Completed or recovered crash reports.
3. A `session-info.json` manifest assembled by `DiagnosticsReportBuilder` and sanitized by `DiagnosticsRedactor`, describing version, permissions, scan state, usage summaries, missing files, sanitizer health, dropped lines, and partial recovery notes.

Crash artifacts follow a different route: an NSException writes a full report synchronously during teardown, whereas a fatal signal can only write a minimal key/value fragment. The next launch sweeps leftover fragments, attaches recent actions and the day’s log tail, symbolicates if available, and produces a complete JSON report.

**Section sources**
- [DiagExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-L200)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

## Detailed Component Analysis

### Centralized Logging Surface: `Diag`
`Diag` exists because two previous sinks had divergent behavior at identical call sites. Now every durable diagnostic uses one type, and the private `os.Logger`s become implementation detail. The façade keeps three switches behind a single lock: whether diagnostics are enabled, whether verbose messages are accepted, and the file store used for persistence.

Message evaluation is lazy through an autoclosure: when verbose mode is off, a debug-level call performs only a numeric comparison and returns without building the formatted string. That matters for high-frequency paths such as scanning and input handling.

Four named `Logger`s route by keyword category. Nothing in `Diag` throws. If the file sink fails, the failure becomes either a bounded retained explanation or a dropped-line counter — never an exception that escapes into the keyboard or menu subsystem.

| Aspect | Behavior |
|---|---|
| Level gate | Checks enabled status and `LogLevelFilter` before evaluating the message |
| Development view | Mirrors unchanged lines into `scan`, `input`, `storage`, and `ui` subsystems |
| Production view | Queues a redacted, home-prefix-replaced line into `FileLogStore` |
| Thread model | Nonisolated; internal state is protected by one `NSLock` |
| Telemetry option | `action(_:target:)` records which shortcut ran where, deliberately omitting sensitive payload |

```mermaid
sequenceDiagram
    participant Caller as "Component"
    participant Diag as "Diag"
    participant OS as "os.Logger"
    participant Store as "FileLogStore"
    Caller->>Diag: "info(.tap, ...)"
    Diag->>Diag: "check enabled and LogLevelFilter"
    Diag->>OS: "mirror(level, keyword, text)"
    Diag->>Store: "enqueue(level, tag, message)"
    Store->>Store: "batch until 32 lines or 200 ms"
    Store->>Store: "rotate, prune, sanitize"
    Store-->>Caller: "nonblocking"
```

**Diagram sources**
- [Diag.swift:95-200](file://Kaname/Core/Services/Diag.swift#L95-L200)
- [FileLogStore.swift:85-170](file://Kaname/Core/Services/FileLogStore.swift#L85-L170)
- [LogLevelFilter.swift:1-18](file://Kaname/Core/Pure/LogLevelFilter.swift#L1-L18)

Adding a new backend now means changing `Diag.mirror(_:_:_:)`, not every component. The façade remains the boundary; components stay focused on *what* happened, not *where* it is stored.

**Section sources**
- [Diag.swift:20-200](file://Kaname/Core/Services/Diag.swift#L20-L200)
- [LogLevelFilter.swift:1-18](file://Kaname/Core/Pure/LogLevelFilter.swift#L1-L18)

### Crash Reporting Path
`CrashReporter` models two distinct death paths. An uncaught `NSException` fires before termination while the runtime still works, so it can collect stack symbols, exception details, version facts, and a snapshot of recent actions. A fatal POSIX signal may arrive while heap memory is corrupt, so its handler can only write a minimal fragment containing values computed earlier: version, build, OS, model, pid, signal number, and a timestamp.

At next launch, the sweep finds leftover `.partial` fragments, parses their minimal record, re-reads recent actions if possible, reads the day’s log tail, and produces a complete `CrashReport`. `CrashLogFormatter.signalName(_:)` maps handled signal constants to safe identifiers, and `render(_:)` uses sorted keys and ISO-compatible epoch timestamps so diffs remain stable.

On macOS, symbolication is available only on the `NSException` path because the handler can inspect live frames. The signal path depends entirely on the system’s own crash reporter, and the completed report includes a `callStack` array only when it could be collected. Both paths mark why recent actions may be empty rather than silently pretending nothing happened.

```mermaid
sequenceDiagram
    participant Kernel as "macOS"
    participant Handler as "CrashReporter handler"
    participant Disk as "crash directory"
    participant NextLaunch as "Next Kaname launch"
    participant Formatter as "CrashLogFormatter"
    participant User as "User"

    alt NSException
        Kernel->>Handler: "uncaught exception callback"
        Handler->>Handler: "read version, active app, recent actions"
        Handler->>Disk: "write -exception.json"
        Handler->>Disk: "flush near-end log"
    else Fatal signal
        Kernel->>Handler: "signal handler"
        Handler->>Disk: "open .partial, sig=..., time=..."
        Kernel->>Kernel: "create native crash report"
        NextLaunch->>Disk: "sweep left-over fragments"
        NextLaunch->>Handler: "complete partial report"
        Handler->>Formatter: "makeReport(context, logTail)"
        Formatter-->>NextLaunch: "JSON CrashReport"
    end
    NextLaunch->>User: "report ready for attachment"
```

**Diagram sources**
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-L200)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

Symbolication guidance for macOS support work:
- Prefer reproducing crashes that reach `NSException` first; those include call stacks directly.
- Use the built-in system Crash Reports alongside the generated `.json` to locate frame addresses.
- Resolve framework symbols using the matching build and macOS version recorded in `modelIdentifier`, `macOSVersion`, `appVersion`, and `appBuild`.
- Treat the signal-path `callStack` as absent by default; do not infer stack depth from the presence of a single field.
- Keep bug reports reproducible steps separate from the redacted JSON, since window titles and settings may have already been stripped.

**Section sources**
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-L200)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

### Diagnostics Export Pipeline
`DiagnosticsExporter.export(to:settings:now:)` is the final boundary for everything a user sends elsewhere. It:
1. Creates a staging folder.
2. Copies every file from `logs/` and `crash/` while skipping the session sentinel, last-action mirror, and incomplete `.partial` fragments.
3. Builds `SessionInfo` from device facts, permission center results, settings summary, copied-file lists, dropped-line count, sanitizer health, crash recovery messages, action mirror errors, and per-folder skip notes.
4. Serializes the info as pretty-printed, sorted-key JSON.
5. Runs `DiagnosticsRedactor.jsonData` over the whole map so folder paths and error notes receive the same treatment as the rest of the artifact.
6. Zips the folder using `ditto`.
7. Logs export completeness warnings when a copy failed.

Only the explicit user request creates the archive. There is no network access in this type, and `defaultFileName(now:)` produces a UTC-style timestamped filename such as `Kaname-diagnostics-YYYYMMDD-HHMMSS.zip`.

```mermaid
flowchart TD
    Start["Settings → About → Diagnostics"] --> Bundle["Create staging bundle"]
    Bundle --> CopyLogs["Copy logs/<br/>skip sentinel and .partial"]
    Bundle --> CopyCrash["Copy crash/<br/>skip .partial"]
    Bundle --> BuildInfo["Build SessionInfo"]
    BuildInfo --> Encode["Encode JSON"]
    Encode --> Redact["DiagnosticsRedactor.jsonData"]
    Redact --> WriteManifest["Write session-info.json"]
    CopyLogs --> Zip["ditto bundle → .zip"]
    CopyCrash --> Zip
    WriteManifest --> Zip
    Zip --> Complete["Return ZIP URL"]
```

**Diagram sources**
- [DiagnosticsExporte.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)

#### Redaction Boundary
`DiagnosticsRedactor.walk(_:path:homePrefix:changed:)` descends dictionaries and arrays without walking dictionary keys. Only values matter because keys are internal vocabulary. Top-level redactions are named `?` so a reader sees a masked value even at the report root. Home-directory replacement runs after sanitization and is not counted as a redaction: it is normal metadata, not secret removal.

A successful redaction report has an absent `redactedFields` key. A present array means something suspicious was found — and replaced. Absent `sanitizerFailedPatterns` in generated reports likewise means every pattern compiled. Either non-empty list deserves investigation before attaching the file.

**Section sources**
- [DiagnosticsExporte.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)

### Log Rotation and Retention
Daily rotation is encoded in the filename itself: `kaname-YYYY-MM-DD.log`. `LogRotationPolicy.fileName(for:date:timeZone:)` produces the name; `date(fromFileName(timeZone:))` validates it without trusting malformed dates. A future-dated or fake date cannot create an infinitely long timeline.

Pruning happens in two passes, always excluding today’s file:
- **Retention**: delete files whose calendar day is `retentionDays` or more older than `now`.
- **Total size**: starting from the oldest survivor, delete until total size including the current day’s file is within `totalLimitBytes`.

Defaults keep seven days and allow 20 MB across all logs. When a single day exceeds `dailyFileLimitBytes`, low-priority lines are dropped outright; `warning` and `error` lines survive through a bounded retry mechanism so the log retains evidence of its own failures.

| Policy | Value | Effect |
|---|---:|---|
| `retentionDays` | 7 | Prunes files older than the current day minus N days |
| `totalLimitBytes` | 20 MiB | Removes oldest files beyond the aggregate limit |
| `dailyFileLimitBytes` | 5 MiB | Degrades the current day to `W/E` after overflow |
| `shouldRollover(currentFileName:now:timeZone:)` | Calendar day diff | Switches filenames at local midnight |
| Today protection | Rule enforcement | Never deletes the file being actively appended |

`FileLogStore.openFile(named:)` closes the prior handle, resets size tracking, opens the current day for append, reads existing size, and runs pruning once. A repeated open attempt respects a one-minute backoff so a read-only or full disk does not flood warning lines.

**Section sources**
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)

### How `Diag` Entries Flow into the Export Artifact
The relationship is indirect but intentional. Every `Diag` call eventually reaches `FileLogStore.enqueue`, which writes a sanitized, time-stamped line into the daily log. During an export, the exporter copies the entire `logs/` directory together with `crash/`. The `session-info.json` manifest adds higher-level state that cannot be inferred from raw log lines, including:
- Version, build, machine identity, uptime, locale.
- Accessibility and input-monitoring grants.
- Whether diagnostics and verbose modes were enabled.
- Catalog, panel, conflict, and usage summaries.
- Current window titles and frontmost app identity.
- Crash recovery errors, action mirror errors, and dropped line counts.
- Any `sanitizerFailedPatterns` known at runtime.

Because `Diag.write(_:_:_:)` evaluates the message only after the level gate, cheap debug lines do not inflate archived text unless the user explicitly enabled verbosity. The combined artifact therefore preserves both the sequence of events and the diagnostic context needed to reproduce or diagnose a report.

```mermaid
sequenceDiagram
    participant App as "App component"
    participant Diag as "Diag"
    participant Store as "FileLogStore"
    participant Disk as "logs/"
    participant Exporter as "DiagnosticsExporter"
    participant Report as "DiagnosticsReportBuilder"
    participant Redactor as "DiagnosticsRedactor"

    App->>Diag: "log event"
    Diag->>Store: "enqueue"
    Store->>Disk: "append sanitized line"
    Note over Disk: "Archive later copies everything"
    Exporter->>Disk: "copy log and crash files"
    Exporter->>Report: "request JSON report"
    Report->>Redactor: "sanitize entire payload"
    Redactor-->>Exporter: "session-info.json"
    Exporter-->>Exporter: "zip bundle"
```

**Diagram sources**
- [Diag.swift:95-200](file://Kaname/Core/Services/Diag.swift#L95-L200)
- [FileLogStore.swift:85-301](file://Kaname/Core/Services/FileLogStore.swift#L85-L301)
- [DiagnosticsExporte.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)

### `DiagnosticsReporter` in the Engine Layer
`DiagnosticsReporter` is the main-thread-facing bridge between live engine state and the pure report builder. It does not decide what should appear in a bug report; it snapshots what `EngineState`, `SettingsStore`, `UsageStore`, and the frontmost-app resolver expose. Its responsibilities are:
- Read visibility flags: accessibility and input monitoring.
- Snapshot search and panel metrics.
- Count conflicts, system bindings, tracked usage, presses, and favorites.
- Format the current prefix according to the active key style.
- Read live window titles.
- Forward crash recovery messages, action mirror errors, and dropped line counts.
- Delegate all serialization and redaction to `DiagnosticsReportBuilder`.

By keeping engine-specific interpretation here and the assembly pure, the report builder can be tested with constructed inputs while the Engine layer provides the values. This also guarantees that saving a report does not mutate engine state, because the reporter constructs a fresh `Input` snapshot.

**Section sources**
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)

### Adding a New Diagnostic Metric Without Leaking Secrets
Follow the existing boundaries:
1. Extend the appropriate `DiagLevel` path with `Diag.debug` or `Diag.info`, using a precise `DiagTag`.
2. Do not pass arbitrary user content. Use tags, enum codes, counts, IDs, or short-rendered values.
3. If a metric may contain URLs, tokens, titles, paths, command arguments, or config contents, pass it through `Sanitizer.clamp` and let `FileLogStore.Sanitizer.prepare` perform the final redaction.
4. For JSON diagnostic reports, add the field to `DiagnosticsReportBuilder.Input` and include it in the payload.
5. Let `DiagnosticsRedactor.walk` discover the field; do not manually redact individual fields scattered through the builder.
6. Add tests showing the metric appears, is truncated, matches expected sanitization, and survives a redaction run with empty `redactedFields` when no secret is present.
7. Remember that `sanitizerFailedPatterns` will leak into every generated report if a newly added pattern fails to compile, so treat broken redaction patterns as release-blocking.

**Section sources**
- [DiagModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)

## Dependency Analysis
The observability stack has shallow horizontal dependencies and one critical vertical dependency chain:

```mermaid
graph LR
    Diag["Diag"] --> LogLevelFilter["LogLevelFilter"]
    Diag --> FileLogStore["FileLogStore"]
    FileLogStore --> LogRotationPolicy["LogRotationPolicy"]
    FileLogStore --> Sanitizer["Sanitizer"]
    DiagnosticsExporter["DiagnosticsExporter"] --> FileLogStore
    DiagnosticsExporter --> DeviceInfo["DeviceInfo"]
    DiagnosticsExporter --> Sanitizer
    DiagnosticsReporter["DiagnosticsReporter"] --> DiagnosticsReportBuilder["DiagnosticsReportBuilder"]
    DiagnosticsReportBuilder --> DiagnosticsRedactor["DiagnosticsRedactor"]
    DiagnosticsRedactor --> Sanitizer
    CrashReporter["CrashReporter"] --> CrashLogFormatter["CrashLogFormatter"]
```

**Diagram sources**
- [Diag.swift:20-200](file://Kaname/Core/Services/Diag.swift#L20-L200)
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)
- [DiagnosticsExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-L200)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

Key observations:
- `Diag` introduces no new mutable globals beyond its owned `State`; consumers only call static methods.
- `FileLogStore` is the only persistent write hub for logs; it serializes access itself, so callers can be main-thread or tap-callback concurrent.
- `DiagnosticsRedactor` and `Sanitizer` form the sole exit path for secrets in generated JSON and written lines.
- `DiagnosticsReporter` points downward only; it owns no global configuration.

Potential coupling concerns:
- Because `Diag` is global and `FileLogStore.shared` is also global, unit tests must inject controlled instances where constructors accept them, as `FileLogStore` already supports custom directories, time providers, and time zones.
- `DiagnosticsReportBuilder.Input` must be kept synchronized with `DiagnosticsReporter` and with the exported manifest semantics; adding a metric in one place without the other produces inconsistent reports.

**Section sources**
- [Diag.swift:20-200](file://Kaname/Core/Services/Diag.swift#L20-L200)
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)

## Performance Considerations
- `Diag` message autoclosures prevent string allocation when the level is filtered. High-volume instrumentation should prefer `info` for important but frequent events and `debug` or `verbose` for reconstruction-only details.
- Batching prevents a key press from issuing one `fsync`-adjacent call. The 32-line or 200 ms gate favors throughput during heavy interaction.
- Rotation and pruning run only on day transitions or failed open attempts, not on every enqueue.
- Warning and error lines survive temporary write failures through a bounded retention window, avoiding unbounded buffering during a prolonged outage.
- Large menu item titles and command texts should be clamped before reaching the log; `Sanitizer.clamp` prevents one noisy line from inflating an otherwise healthy report.
- Avoid calling `flushNow` on hot paths. Use it only during termination, crash reporting, or log tail collection where blocking a few hundred milliseconds is acceptable.
- Keep the unified logger channel separate from the file channel when diagnosing performance: unified entries are unaffected by the daily file cap, while the exported zip only holds what `FileLogStore` wrote.

## Troubleshooting Guide

### Missing Logs
Start with these checks:

| Symptom | Likely Cause | What to Inspect |
|---|---|---|
| No daily log file | Application started without writing, or logs were purged immediately after deletion | Confirm `diagnosticsEnabled` in `session-info.json` |
| Log is empty despite errors | `FileLogStore` could not open the folder | Look for a `[settings] could not open the log file` warning in unified logs or console |
| Recent errors present but debug history absent | Verbose logging disabled | Set `verboseDiagnostics = true`; only `V`/`D` lines are gated |
| Debug lines exist in Console.app but not in the file | Default `LogLevelFilter` drops `debug`/`verbose` from the file | Compare unified predicate log with `logs/kaname-*.log` |
| Archive says logs are incomplete | Destination could not be created or source could not be listed | Read `logFilesError` |
| Several files were skipped | Process locked a log or copy failed | Read per-file reasons under `logFilesError` |

To examine unified logs during development, use the subsystem-based predicate rather than tailing the file alone. The mirroring strategy keeps `log show` complete even when the file sink is turned off or rotated.

### Oversized Archives
The archive can grow because:
- A single day exceeds the daily cap while still retaining `warning`/`error` and its explanations.
- A second launch or external tool removed files after rotation, leaving fragmentation that the exporter still copies.
- Verbose logging was enabled for a long run, inflating file volume.

Mitigations:
- Run retention normally: the exporter copies everything present, but `FileLogStore.prune` keeps seven days and respects 20 MB by default.
- Reduce verbosity after reproducing the issue.
- Exclude unrelated large artifacts outside `logs/` and `crash/`; the exporter intentionally copies only those folders.
- Check `logLinesDropped` to confirm that a cap or I/O failure produced holes rather than silently discarding evidence.

### Redactor Gaps
If a report looks clean but a secret is present, investigate systematically:
1. Search `redactedFields` in `session-info.json`. A field is only there if the walker actually changed it.
2. Search `sanitizerFailedPatterns`. Any pattern here was not applied and is reported in both generated and exported reports.
3. Verify the value actually reached a JSON node. Keys are never walked, so a literal key holding a token is a gap that requires adding logic, not just a new sanitizer rule.
4. Check whether the value arrived via `Sanitizer.prepare` or via `DiagnosticsRedactor`. Log lines go through sanitizer at write time; JSON reports go through the recursive walker.
5. Test the exact value against all seven sanitizer rules: query-key detection, generic query segments, bearer/basic credentials, key=value pairs, e-mail addresses, long hex strings, and base64 blobs.

### Symbolic Evidence
When filing a bug:
- Attach the latest `Kaname-diagnostics-*.zip` plus the native system Crash Report if available.
- Include exact reproduction steps and the failing app’s bundle identifier.
- Record `appVersion`, `appBuild`, and `macOSVersion` from the report.
- Separate repro instructions from attachments; the JSON should describe the environment, not serve as executable proof.

**Section sources**
- [FileLogStore.swift:1-301](file://Kaname/Core/Services/FileLogStore.swift#L1-L301)
- [LogLevelFilter.swift:1-18](file://Kaname/Core/Pure/LogLevelFilter.swift#L1-L18)
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [DiagnosticsExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

## Conclusion
Kaname’s observability model is built around three durable constraints:
- One instrumentation façade: every component routes through `Diag`, making a new backend a contained change rather than a repository-wide rewrite.
- One security boundary: both log lines and generated JSON pass through the same sanitization and redaction design. `DiagnosticsRedactor.redactedFields` makes sanitized gaps visible to the report consumer.
- Two crash survival strategies: a lightweight async-signal-safe fragment plus a next-launch completion routine produces usable reports without depending on a healthy process.

For daily diagnosis, use the file log plus unified logs. For bug reports, use the generated zip and native crash reports together. For privacy-sensitive work, verify `redactedFields` and `sanitizerFailedPatterns` before sharing anything.

## Appendices

### File Layout Summary
| Location | Purpose |
|---|---|
| `~/Library/Application Support/Kaname/logs/kaname-YYYY-MM-DD.log` | Redacted, time-stamped structured lines |
| `~/Library/Application Support/Kaname/logs/session.active` | Unexpected-exit sentinel |
| `~/Library/Application Support/Kaname/logs/last-actions.json` | On-disk recent-action mirror |
| `~/Library/Application Support/Kaname/crash/*.partial` | Minimal fragment written by a signal handler |
| `~/Library/Application Support/Kaname/crash/*-exception.json` | Full exception report |
| `~/Library/Application Support/Kaname/crash/*-SIG*.json` | Completed signal report |
| `Kaname-diagnostics-YYYYMMDD-HHMMSS.zip` | User-exported logs, crash files, and `session-info.json` |

**Section sources**
- [observability-architecture.md:1-200](file://docs/en/observability-architecture.md#L1-L200)