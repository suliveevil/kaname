# Diagnostics Output Schema

<cite>
**Referenced Files in This Document**
- [DiagModel.swift](file://Kaname/Core/Pure/DiagModel.swift)
- [DiagnosticsRedactor.swift](file://Kaname/Core/Pure/DiagnosticsRedactor.swift)
- [DiagnosticsReportBuilder.swift](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift)
- [DiagnosticsExporter.swift](file://Kaname/Core/Services/DiagnosticsExporter.swift)
- [CrashLogFormatter.swift](file://Kaname/Core/Pure/CrashLogFormatter.swift)
- [Sanitizer.swift](file://Kaname/Core/Pure/Sanitizer.swift)
- [ScanState.swift](file://Kaname/Core/Pure/ScanState.swift)
- [EnginePhase.swift](file://Kaname/Core/Pure/EnginePhase.swift)
- [Diag.swift](file://Kaname/Core/Services/Diag.swift)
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

This document describes the **diagnostics export interface** produced by the application and consumed by an external recipient (a developer or a support channel). Two cooperating subsystems are involved:

- `DiagnosticsReportBuilder` assembles a single JSON **report** containing application state, engine status, version metadata, scanner status, conflict counts, and captured window titles. The report is redacted through `DiagnosticsRedactor` before any bytes leave the process.
- `DiagnosticsExporter` bundles the logs folder, the crash folder, and a machine-readable manifest (`session-info.json`) into one `.zip` archive that the user may attach to a bug report.

Additionally, `CrashLogFormatter` produces the durable crash report format that accompanies the zip when a crash occurred.

The design intent is privacy-preserving: the report is the log's sibling, not a second channel with its own rules, and everything that leaves goes through `DiagnosticsRedactor` exactly once at the boundary where the payload becomes a file.

## Project Structure

The diagnostics output path spans three layers:

```mermaid
graph TB
    subgraph "Pure domain"
        DRB["DiagnosticsReportBuilder<br/>assembles JSON payload"]
        DM["DiagModel<br/>ActionRecord / DiagLevel / DiagTag"]
        DR["DiagnosticsRedactor<br/>redacts + serializes"]
        SF["Sanitizer<br/>regex redaction rules"]
        CLF["CrashLogFormatter<br/>CrashContext / CrashReport"]
        SS["ScanState<br/>diagnosticCode mapping"]
        EP["EnginePhase<br/>idle / armed / active"]
    end

    subgraph "Service layer"
        DE["DiagnosticsExporter<br/>zip bundle + session-info.json"]
        DIAG["Diag<br/>unified log + file sink"]
    end

    DM --> DRB
    SS --> DRB
    EP --> DE
    SF --> DR
    DR --> DRB
    DRB --> DE
    CLF --> DE
    DIAG --> DE
```

**Diagram sources**
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [DiagnosticsExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [ScanState.swift:1-36](file://Kaname/Core/Pure/ScanState.swift#L1-L36)
- [EnginePhase.swift:1-16](file://Kaname/Core/Pure/EnginePhase.swift#L1-L16)
- [Diag.swift:1-201](file://Kaname/Core/Services/Diag.swift#L1-L201)

**Section sources**
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)

## Core Components

### DiagnosticsReportBuilder — the JSON report schema

`DiagnosticsReportBuilder.report(_:)` builds a `[String: Any]` payload from `Input`, then passes it to `DiagnosticsRedactor.jsonData(homePrefix:)`. The resulting object is pretty-printed and key-sorted. Every top-level key below is documented; keys whose values are omitted entirely are noted.

| Key | Type | Source | Notes |
| --- | --- | --- | --- |
| `generatedAt` | string | ISO 8601 formatted `generatedAt` date | Pinning this date makes the report deterministic for tests. |
| `version` | string | `AppVersion.display(shortVersion:, commit:)` | Derived from `CFBundleShortVersionString` and `KanameCommit`. |
| `build` | string | `CFBundleVersion` | Falls back to `"?"` when absent. |
| `bundleID` | string | Bundle identifier | Falls back to `"?"`. |
| `bundlePath` | string | `bundle.bundlePath` | Absolute path on disk. |
| `macOS` | string | `ProcessInfo.processInfo.operatingSystemVersionString` | Human-readable OS line. |
| `schemaVersion` | int | `AppSettingsSnapshot.currentSchemaVersion` | Enables readers to reject unknown formats. |
| `sanitizerFailedPatterns` | array of string | `Sanitizer.failedPatterns` | Empty is the only acceptable value. |
| `hasAccessibility` | bool | Input flag | Accessibility entitlement granted. |
| `hasInputMonitoring` | bool | Input flag | Input monitoring entitlement granted. |
| `isListening` | bool | Input flag | Event tap is currently running. |
| `catalogSize` | int | Input | Number of commands in the loaded catalog. |
| `frontmost` | string | Input | Title of the frontmost app. |
| `frontmostBundleID` | string | Input | Bundle identifier of the frontmost app. |
| `usedBuiltInCatalog` | bool | Input | Whether the built-in catalog was used. |
| `panelSelectionIndex` | int | Input | Index of the selected row (for "Return did nothing"). |
| `panelRowCount` | int | Input | Total rows available. |
| `prefix` | string | Input | Text the panel was matching against. |
| `scanDuration` | double | Input | Scan duration in seconds. |
| `scanState` | string | `ScanState.diagnosticCode` | One of `ok`, `noMenus`, `menuBarUnavailable`, `permissionDenied`. |
| `conflicts` | int | Input | Count of detected conflicts. |
| `systemHotkeys` | int | Input | Count of system bindings. |
| `usageTracked` | int | Input | Tracked entries. |
| `usageTotalPresses` | int | Input | Total presses recorded. |
| `favorites` | int | Input | Favorite count. |
| `dataFolder` | string | Input | Application data directory path (redacted via `~`). |
| `windowTitles` | array of string | Input | Captured window titles; each entry passes sanitization. |
| `logCommand` | string | Computed | A `log show` predicate pointing at the app subsystem. |

Conditional fields (absent when there is nothing to explain):

| Key | Type | Condition | Notes |
| --- | --- | --- | --- |
| `crashRecoveryErrors` | array of string | Non-empty input array | Fragments the launch-time sweep could not complete. |
| `actionMirrorError` | string | Non-nil input | Why the recent-actions mirror could not be written. |
| `logLinesDropped` | int | Input > 0 | Lines dropped at the daily cap; zero means normal. |
| `settings` | object | Encodable successfully | Full `AppSettingsSnapshot` serialized then decoded as a plain dictionary. |
| `settingsError` | string | Encoding failed | Enrichment, not a requirement; keeps a broken encoder visible. |
| `redactedFields` | array of string | Any rule matched | Dotted paths of every field the rules changed. |

**Section sources**
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [ScanState.swift:1-36](file://Kaname/Core/Pure/ScanState.swift#L1-L36)

### DiagnosticsRedactor — what is redacted and what remains visible

`DiagnosticsRedactor.redact(_:homePrefix:)` walks the entire payload tree once. It applies two transformations:

1. **Per-string redaction** via `Sanitizer.redact(_:)` — see the Sanitizer table below.
2. **Home-prefix replacement** — every occurrence of the supplied home directory is replaced with `~`.

Every field whose value changed during the walk is recorded under a dotted path. If the changed set is non-empty, the result includes a `redactedFields` array sorted alphabetically. If nothing changed, the key is omitted so the reader can tell "the title was removed before you got it" apart from "the app really had no title".

**Important design note:** the home-directory prefix replacement is *deliberately not counted* as a redaction. Every report from every user contains a home directory, so naming `dataFolder` every time would turn the field into noise and hide the case that matters; `~` speaks for itself.

What remains visible: numeric types, booleans, and null values are left untouched because they carry no text. Dictionary keys themselves are never walked — only values — which is also why a field named `token` cannot break the JSON serialization.

### Sanitizer — the concrete redaction rules

| # | Pattern family | What matches | Replacement |
| --- | --- | --- | --- |
| 1 | Sensitive URL query keys | `?api_key=…`, `&token=…`, `&client_secret=…`, `&password=…`, `&auth*=…`, etc. | Value → `<redacted>` |
| 2 | Arbitrary URL query segment | Any other `?...=...` segment requiring `=` | `?<query>` |
| 3 | Bearer / Basic credentials | `Bearer <8+ chars>`, `Basic <8+ chars>` | Scheme + `<redacted>` |
| 4 | Bare key=value / key: value | `api_key = ...`, `access_token : ...`, `credential=...` | Value → `<redacted>` |
| 5 | E-mail addresses | Standard email shape | `<email>` |
| 6 | Long hex strings | Hex digests of 32+ characters | `<hex>` |
| 7 | Long base64 blobs | Base64 sequences of 40+ characters | `<b64>` |

Control characters below `0x20` (except tab) and `0x7F` are normalized to spaces via `stripControlCharacters`, so a message can never smuggle a newline into a log line. Rule compilation failures are reported through `Sanitizer.failedPatterns`; an empty array is the expected invariant.

**Section sources**
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)

### CrashLogFormatter — crash report structure

`CrashLogFormatter` operates on two models.

**CrashContext** — facts gathered at the moment of the crash, or reconstructed at the next launch for signal handlers. It carries `kind` (`"nsexception"` or `"signal"`), exception name/reason, signal number, timestamp, version/build/machine identifiers, whether the app was active, and the ring-buffer of recent actions.

**CrashReport** — the durable JSON payload, versioned via `currentFormat` (currently `1`). Keys include `format`, `kind`, `exceptionName`, `exceptionReason`, `signalNumber`, `signalName` (mapped from the raw signal using `signalName(_:)` — e.g. `SIGABRT`, `SIGSEGV`, `SIGBUS`, `SIGILL`, `SIGFPE`, `SIGTRAP`, or `SIG<n>` for unknown signals), `occurredAt` (epoch seconds, UTC), `appVersion`, `appBuild`, `macOSVersion`, `modelIdentifier`, `isAppActive`, `recentActions`, `recentActionsError`, `callStack` (available only on the NSException path), `logTail` (tail of the day's log file, added when the report is completed at the next launch), and `logTailError` (why the tail was unavailable).

`render(_:)` returns pretty-printed, key-sorted JSON; dates are epoch seconds so no date-format ambiguity exists. When serialization fails, `render` falls back to a valid JSON error object rather than an empty object, so a reader never misinterprets "no info" as "clean crash".

**Section sources**
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

### EnginePhase — panel session phase

`EnginePhase` is a simple equatable enum with three states: `idle` (no panel, keys pass through), `armed` (trigger held long enough, waiting for the panel to open), and `active` (the panel owns the keyboard). It is pure and has no I/O or shared state.

**Section sources**
- [EnginePhase.swift:1-16](file://Kaname/Core/Pure/EnginePhase.swift#L1-L16)

## Architecture Overview

The diagnostics pipeline runs along four distinct phases: build, redact, bundle, and capture-at-crash.

```mermaid
sequenceDiagram
    participant Caller as "Bug-report caller"
    participant Builder as "DiagnosticsReportBuilder"
    participant Redactor as "DiagnosticsRedactor"
    participant Sanitizer as "Sanitizer"
    participant Exporter as "DiagnosticsExporter"
    participant Formatter as "CrashLogFormatter"
    participant Disk as "File system"

    Caller->>Builder: report(Input)
    Builder->>Builder: assemble payload from Input
    Builder->>Redactor: jsonData(payload, homePrefix)
    Redactor->>Redactor: walk(value, path, homePrefix)
    Redactor->>Sanitizer: redact(text)
    Sanitizer-->>Redactor: sanitized string
    Redactor-->>Builder: Outcome with redactedFields
    Builder-->>Caller: JSON Data
    Caller->>Exporter: export(to:, settings:, now:)
    Exporter->>Disk: copy logs folder
    Exporter->>Disk: copy crash folder
    Exporter->>Formatter: makeReport(context, logTail, logTailError)
    Exporter->>Disk: write session-info.json (redacted)
    Exporter->>Disk: ditto(bundle -> destination.zip)
    Disk-->>Caller: Kaname-diagnostics-yyyyMMdd-HHmmss.zip
```

**Diagram sources**
- [DiagnosticsReportBuilder.swift:96-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L96-L134)
- [DiagnosticsRedactor.swift:37-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L37-L85)
- [DiagnosticsExporter.swift:74-156](file://Kaname/Core/Services/DiagnosticsExporter.swift#L74-L156)
- [CrashLogFormatter.swift:63-105](file://Kaname/Core/Pure/CrashLogFormatter.swift#L63-L105)

### Zip archive contents

`DiagnosticsExporter.export(to:settings:now:)` creates a temporary staging directory and writes a `Kaname-diagnostics` folder that is then zipped by `ditto` into `destination`. The default file name is `Kaname-diagnostics-<yyyyMMdd-HHmmss>.zip`.

Inside the archive:

| Entry | Kind | Description |
| --- | --- | --- |
| `logs/` | directory | Copy of `DataDirectory.url(for: "logs")` contents. |
| `crash/` | directory | Copy of `DataDirectory.url(for: "crash")` contents. |
| `session-info.json` | file | Manifest describing what was copied and why anything is missing. |

Excluded sentinel files during copy: `session.active`, `last-actions.json`, and any file ending in `.partial`. These belong to the current session, are fragments the next launch completes, and do not help a report reader.

Each scanned file name is added to the `copied` list (sorted); copies that fail due to locks or permissions are recorded as `(name, reason)` pairs. Either kind of absence surfaces as `logFilesError` / `crashFilesError` in `session-info.json`, while `diagnosis.logFiles` / `diagnosis.crashFiles` hold exactly what the archive actually holds.

**Section sources**
- [DiagnosticsExporter.swift:74-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L74-L268)

## Detailed Component Analysis

### DiagnosticsReportBuilder — class view

```mermaid
classDiagram
    class Input {
        +Date generatedAt
        +AppSettingsSnapshot settings
        +Bool hasAccessibility
        +Bool hasInputMonitoring
        +Bool isListening
        +Int catalogSize
        +String frontmostName
        +String frontmostBundleID
        +Bool usedBuiltInCatalog
        +Int panelSelectionIndex
        +Int panelRowCount
        +String prefixText
        +TimeInterval scanDuration
        +ScanState scanState
        +Int conflictCount
        +Int systemBindingCount
        +Int usageTracked
        +Int usageTotalPresses
        +Int favoriteCount
        +String dataFolderPath
        +[String] windowTitles
        +[String] crashRecoveryErrors
        +String actionMirrorError
        +Int logLinesDropped
        +String homePrefix
    }

    class DiagnosticsReportBuilder {
        +report(input) Data
    }

    class DiagnosticsRedactor {
        +redact(payload, homePrefix) Outcome
        +jsonData(payload, homePrefix) Data
    }

    class Sanitizer {
        +prepare(message, homePrefix) String
        +redact(line) String
        +failedPatterns() [String]
    }

    DiagnosticsReportBuilder --> Input : "consumes"
    DiagnosticsReportBuilder --> DiagnosticsRedactor : "delegates"
    DiagnosticsRedactor --> Sanitizer : "uses"
```

**Diagram sources**
- [DiagnosticsReportBuilder.swift:34-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L34-L134)
- [DiagnosticsRedactor.swift:37-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L37-L85)
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)

### DiagnosticsRedactor — walk algorithm

```mermaid
flowchart TD
    Start(["walk(value, path, homePrefix, changed)"]) --> IsString{"Is String?"}
    IsString -->|Yes| Sanitize["Apply Sanitizer.redact(text)"]
    Sanitize --> Changed{"Value changed?"}
    Changed -->|Yes| Record["changed.insert(path.isEmpty ? '?' : path)"]
    Changed -->|No| Skip["Leave key unnamed"]
    Record --> HasHome{"homePrefix provided?"}
    Skip --> HasHome
    HasHome -->|Yes| Tilde["Replace homePrefix with '~'"]
    HasHome -->|No| ReturnStr["Return sanitized string"]
    Tilde --> ReturnStr
    IsString -->|No| IsDict{"Is [String: Any]?"}
    IsDict -->|Yes| IterateKeys["For each key, build childPath"]
    IterateKeys --> RecurseDict["recurse walk(child, childPath)"]
    IsDict -->|No| IsArray{"Is [Any]?"}
    IsArray -->|Yes| MapArray["map over elements at same path"]
    IsArray -->|No| Primitives["Return numbers/booleans/null unchanged"]
    RecurseDict --> End(["Return assembled dict"])
    MapArray --> End
    Primitives --> End
```

**Diagram sources**
- [DiagnosticsRedactor.swift:48-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L48-L85)

### DiagnosticsExporter — copy flow per file

```mermaid
flowchart TD
    Start(["export(to, settings, now)"]) --> Stage["Create temp staging dir + Kaname-diagnostics"]
    Stage --> Logs["copyContents(logs -> logs/)"]
    Logs --> Crash["copyContents(crash -> crash/)"]
    Crash --> Info["Build SessionInfo"]
    Info --> Encode["JSONEncoder.prettyPrinted.sortedKeys"]
    Encode --> Check{"Could decode back to [String:Any]?"}
    Check -->|No| FailThrow["Throw ExportError.manifestFailed"]
    Check -->|Yes| RedactManifest["DiagnosticsRedactor.jsonData(fields, homePrefix: ~)"]
    RedactManifest --> WriteSession["Write session-info.json atomic"]
    WriteSession --> Ditto["runDitto(bundle -> destination)"]
    Ditto --> Cleanup["defer removeItem(staging)"]
    Cleanup --> End(["Archive ready"])
    FailThrow --> End
```

**Diagram sources**
- [DiagnosticsExporter.swift:74-156](file://Kaname/Core/Services/DiagnosticsExporter.swift#L74-L156)
- [DiagnosticsExporter.swift:200-230](file://Kaname/Core/Services/DiagnosticsExporter.swift#L200-L230)

### CrashLogFormatter — parsing the minimal fragment

A signal handler cannot safely use the heap or most Foundation APIs. Instead it writes a small one-key-per-line fragment containing `ver`, `os`, `model`, `pid`, `sig`, `time`, and optionally `build`. `parsePartial(_:)` splits on newlines, splits each line on the first `=` (so values such as `os=Version 15.1 (Build 24B83)` are handled correctly), and validates all required fields before returning a `PartialCrashInfo`.

```mermaid
sequenceDiagram
    participant Signal as "Signal handler"
    participant Fragment as ".partial file"
    participant Parser as "CrashLogFormatter.parsePartial"
    participant Report as "CrashLogFormatter.makeReport"
    participant Disk as "Disk"

    Signal->>Fragment: write key=value lines
    Signal-->>Fragment: return
    Note over Signal: May only call write()
    Parser->>Fragment: read raw text at next launch
    Parser->>Parser: split on newline, split on first '='
    Parser->>Parser: validate ver/os/model/pid/sig/time
    Parser-->>Report: PartialCrashInfo?
    Report->>Report: map signalNumber -> signalName
    Report->>Report: attach logTail (readable at next launch)
    Report-->>Disk: render(CrashReport)
```

**Diagram sources**
- [CrashLogFormatter.swift:108-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L108-L172)

**Section sources**
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

## Dependency Analysis

```mermaid
graph LR
    DM["DiagModel"] --> DRB["DiagnosticsReportBuilder"]
    SS["ScanState"] --> DRB
    SAN["Sanitizer"] --> DR["DiagnosticsRedactor"]
    DR --> DRB
    DRB --> DE["DiagnosticsExporter"]
    CLF["CrashLogFormatter"] --> DE
    DIAG["Diag"] --> DE
    DF["DataDirectory"] --> DE
    PC["PermissionCenter"] --> DE
    AR["ActionRecorder"] --> DE
```

**Diagram sources**
- [DiagModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [DiagnosticsExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

Key dependency observations:

- **Purity boundary**: `DiagnosticsReportBuilder` depends only on its own `Input` struct, `AppVersion`, `ISO8601DateFormatter`, `Bundle.main.infoDictionary`, `Sanitizer.failedPatterns`, and `DiagnosticsRedactor`. It does not reference `NSApp`, `EngineState`, or any store.
- **Thread affinity**: Both `DiagnosticsRedactor` and `CrashLogFormatter` are `nonisolated`, because they run on background queues (`DiagnosticsExporter.export` is explicitly backgrounded) and, in the crash path, from within an exception/signal handler.
- **Single redaction boundary**: `Sanitizer` is used by `DiagnosticsRedactor`; `DiagnosticsReportBuilder` never calls it directly. The same property holds for the file log via `FileLogStore`, giving one place where redaction rules must be maintained.

**Section sources**
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [Diag.swift:1-201](file://Kaname/Core/Services/Diag.swift#L1-L201)

## Performance Considerations

Several properties of the implementation matter to anyone reasoning about volume:

- **One-pass redaction.** `DiagnosticsRedactor.walk` traverses the payload exactly once and records changed paths into a set. Cost grows linearly with the total size of the payload and the sum of lengths of all string values, with no nested recursion cost beyond the payload tree depth.
- **Idempotent sanitizer.** `Sanitizer.redact(_:)` is explicitly documented as idempotent: an already-redacted line survives a second pass because the markers (`<redacted>`, `<email>`, `<hex>`, `<b64>`) do not re-match any rule. This permits repeated passes without changing results.
- **Compiled rules, one initialisation.** Regex compilation happens once in `Sanitizer.compilation`. A malformed pattern degrades to "one rule skipped" plus an entry in `failedPatterns` rather than crashing the app on the first log line — a crucial safety choice inside the logger.
- **Clamping long text.** `Sanitizer.clamp(_:_:)` truncates strings with an ellipsis, protecting log lines from arbitrarily long menu item titles. A zero or negative budget returns an empty string instead of trapping.
- **Autoclosure level gates.** In `Diag.write(level:tag:message:)`, the message closure is evaluated only after the level filter passes, so a disabled debug line costs one comparison, not a full string build.
- **Volume control.** The diagnostics system has multiple independent sinks with different volume profiles: the unified log (developer-only, unlimited, admin-restricted on disk) and the file log (user-exportable, subject to `FileLogStore` rotation/daily caps, surfaced via `logLinesDropped`). Understanding this distinction is important when judging "how much was logged", because the two channels can legitimately differ — a line reaching the unified log can still be dropped from the exported file.

**Section sources**
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [Diag.swift:100-140](file://Kaname/Core/Services/Diag.swift#L100-L140)
- [DiagnosticsRedactor.swift:37-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L37-L85)

## Troubleshooting Guide

When a submitted report does not contain what you expect, check these conditions first. They are the ones the code makes explicit.

| Symptom | Where to look | Likely cause |
| --- | --- | --- |
| `sanitizerFailedPatterns` is non-empty | Report root, archive manifest | A regex pattern did not compile. A log line reached disk without the corresponding redaction applied. Treat as a real failure — `Sanitizer` documents empty as the only acceptable value. |
| A window title is missing but `frontmost` is present | `redactedFields` in report | The title contained something matched by a sanitizer rule; the change is recorded, so the reader can confirm it was redacted rather than absent. |
| `dataFolder` shows `~` instead of a path | Report root | Deliberate: home-prefix replacement is excluded from `redactedFields` so the constant `~` does not drown out genuinely changed fields. |
| `settings` absent but no error | Report root | Settings encoding succeeded but produced a type `JSONSerialization` could not represent. If `settings` is present and looks wrong, inspect `redactedFields`. |
| `settingsError` present | Report root | `AppSettingsSnapshot` encoding threw. The report is still useful without it. |
| `logLinesDropped` > 0 | Report root | The daily cap or a write failure caused the attached log to have holes. Read the attachment with that caution. |
| `crashRecoveryErrors` present | Report root | Crash fragments were left behind by a previous launch that could not complete recovery. |
| `actionMirrorError` present | Report root | The recent-actions mirror could not be written; the crash report's `recentActions` will be empty. |
| Archive claims `logs` was incomplete | `session-info.json` `logFilesError` | The source folder could not be listed or created, or individual files failed to copy. Each skip has `(name, reason)`. |
| Archive claims `crash` was incomplete | `session-info.json` `crashFilesError` | Same pattern as above for the crash folder. |
| Crash report contains `{ "error": "..." }` | Crash file | Serialization failed entirely. The fallback object parses and says why, instead of hiding the failure behind an empty object. |
| `signalName` reads `SIG10` | Crash report | An installed signal handler used a signal not in the known set; the formatter falls back to `SIG<n>`. |

**Section sources**
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [DiagnosticsExporter.swift:74-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L74-L268)
- [CrashLogFormatter.swift:63-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L63-L172)
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)

## Conclusion

The diagnostics output surface has four contract points a client should know about:

1. **The report JSON** — stable keys, optional partial-success fields, epoch-second timestamps, and a `schemaVersion` that allows forward/backward compatibility checks. `settingsError` and `settings` are independent: presence of one does not imply absence of the other unless encoding failed.
2. **The redaction model** — `redactedFields` names every changed dotted path, including `?` for bare top-level values, while home-directory substitution stays silent because it is universal rather than exceptional.
3. **The archive** — `logs/`, `crash/`, and `session-info.json`, with sentinel fragments excluded and every copy outcome instrumented through `logFiles`/`crashFiles` plus their paired error fields.
4. **The crash report** — versioned `format`, epoch seconds for time, `signalName` mapping, and a guaranteed-parseable error object when rendering fails.

The strongest guarantee in the design is that nothing is ever uploaded — `DiagnosticsExporter` performs only filesystem operations and `ditto`, and the only thing a user receives is a file they chose to share.

## Appendices

### Client-side parsing example (JavaScript)

The following illustrates how a client would consume the two artifacts described here. It references the schema documented above; it is illustrative rather than taken from repository code.

```js
async function loadReport(url) {
  const zip = await JSZip.loadAsync(await fetch(url).then(r => r.arrayBuffer()));
  const meta = JSON.parse(zip.file('session-info.json')._data.content);
  // Per-file sizes are NOT present in the artifact: only file NAMES
  // live in session-info.json.logFiles / .crashFiles. File sizes
  // must be measured by extracting each entry locally.

  for (const log of meta.logFiles) {
    const entry = zip.file(`logs/${log}`);
    const sizeBytes = entry._data.compressedSize; // length of stored bytes
    console.log(log, sizeBytes);
  }
}
```

Key constraints a client must handle:

- `logFiles` and `crashFiles` contain **file names only**, not sizes. Size information requires reading each archive member.
- `session-info.json` is always present (the exporter throws if the manifest cannot be produced as a dictionary).
- `sanitizerFailedPatterns` should be treated as a hard error indicator: if it is non-empty, some log lines may have reached disk without redaction.
- `schemaVersion` allows the client to reject reports older than the supported format.
- `format` on a crash report enables the same kind of refusal logic.
- Optional fields (`crashRecoveryErrors`, `actionMirrorError`, `logLinesDropped`, `settingsError`, `redactedFields`) may be absent — clients must guard on existence, not on falsy values (`logLinesDropped` and `conflicts` are legitimate integers and must be distinguished from omission).
- Timestamps are epoch seconds; no date-format guessing is needed.

**Section sources**
- [DiagnosticsExporter.swift:74-156](file://Kaname/Core/Services/DiagnosticsExporter.swift#L74-L156)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)