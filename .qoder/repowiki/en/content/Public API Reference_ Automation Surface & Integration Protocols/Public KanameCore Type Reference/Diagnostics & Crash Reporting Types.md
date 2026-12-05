# Diagnostics & Crash Reporting Types

<cite>
**Referenced Files in This Document**
- [DiagModel.swift](file://Kaname/Core/Pure/DiagModel.swift)
- [DiagnosticsReportBuilder.swift](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift)
- [DiagnosticsRedactor.swift](file://Kaname/Core/Pure/DiagnosticsRedactor.swift)
- [CrashLogFormatter.swift](file://Kaname/Core/Pure/CrashLogFormatter.swift)
- [Sanitizer.swift](file://Kaname/Core/Pure/Sanitizer.swift)
- [Diag.swift](file://Kaname/Core/Services/Diag.swift)
- [DiagnosticsExporter.swift](file://Kaname/Core/Services/DiagnosticsExporter.swift)
- [DiagnosticsReporter.swift](file://Kaname/Core/Engine/DiagnosticsReporter.swift)
- [CrashReporter.swift](file://Kaname/Core/Services/CrashReporter.swift)
- [DiagnosticsReportBuilderTests.swift](file://Tests/KanameCoreTests/DiagnosticsReportBuilderTests.swift)
- [DiagnosticsRedactorTests.swift](file://Tests/KanameCoreTests/DiagnosticsRedactorTests.swift)
- [CrashLogFormatterTests.swift](file://Tests/KanameCoreTests/CrashLogFormatterTests.swift)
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
This document explains the diagnostic and crash-reporting domain: what values flow through it, how reports are assembled, how secrets and personal data are removed, and how the logging entry point can be swapped without editing call sites.

The domain has two separate output channels with different trust models:
- A unified-log stream used by a developer running `log show` on their own Mac. The file log attached later is produced separately.
- One user-exported report bundle that may travel off the machine, so every path, token-like value and window title passes through one boundary before leaving the process.

Readers who only want to attach a bug report need to know one thing: everything reaches either channel through `Diag`, and anything exported or attached is redacted once, after assembly. Everything else follows from those rules.

[No sources needed since this section summarizes intent without analyzing specific files]

## Project Structure
The domain lives in a small, deliberately separated set of types:

| Responsibility | Location | Key type(s) |
| --- | --- | --- |
| Log levels, tags and recent-action record | Pure layer | `DiagLevel`, `DiagTag`, `ActionRecord` |
| Report composition | Pure layer | `DiagnosticsReportBuilder.Input`, `DiagnosticsReportBuilder.report(_:)` |
| Redaction at the export boundary | Pure layer | `DiagnosticsRedactor.redact(_:homePrefix:)`, `DiagnosticsRedactor.jsonData(_:homePrefix:)` |
| Crash context and serialized report | Pure layer | `CrashContext`, `CrashReport`, `CrashLogFormatter` |
| Sanitization rules | Pure layer | `Sanitizer.prepare(_:homePrefix:)`, `Sanitizer.redact(_:)`, `Sanitizer.failedPatterns` |
| Unified logger façade | Services layer | `Diag` and its private `Logger` mirrors |
| Engine-side report assembly from live state | Engine layer | `DiagnosticsReporter.makeReport()` |
| Zip export and manifest | Services layer | `DiagnosticsExporter.export(to:settings:now:)` |
| Crash signal handling and partial reports | Services layer | `CrashReporter.install()`, `CrashReporter.beginSession()` |

```mermaid
graph TB
    Diag["Diag<br/>logger entry point"] --> DiagnosticsReporter["DiagnosticsReporter<br/>engine-to-pure mapping"]
    DiagnosticsReporter --> Builder["DiagnosticsReportBuilder<br/>assembles Input → JSON"]
    Builder --> Redactor["DiagnosticsRedactor<br/>one recursive pass"]
    Redactor --> Sanitizer["Sanitizer<br/>redaction rules"]
    Exporter["DiagnosticsExporter<br/>zip + session-info.json"] --> Redactor
    CrashReporter["CrashReporter<br/>signal and exception handling"] --> Formatter["CrashLogFormatter<br/>parse + render"]
    Formatter --> ActionRecord["ActionRecord"]
```

**Diagram sources**
- [Diag.swift:1-200](file://Kaname/Core/Services/Diag.swift#L1-L200)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [DiagnosticsExporter.swift:1-200](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L200)
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-L200)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

**Section sources**
- [DiagModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [Diag.swift:1-200](file://Kaname/Core/Services/Diag.swift#L1-L200)
- [DiagnosticsExporter.swift:1-200](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L200)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-L200)

## Core Components
The domain is driven by four pure, mostly nonisolated value transformers and one shared logger façade.

### `DiagLevel` and `DiagTag`
`DiagLevel` is an ordered severity enum with a single-character spelling for the first column of each log line. Its order controls filtering: verbose through error.

`DiagTag` is a string-backed keyword such as `tap`, `scan`, `crash`, `export`. Every tag produces `[tag]` directly, so a grep like `grep scan` matches the same text shown in logs and in code. These are also the keys used to route messages into `scan`, `input`, `storage` and `ui` categories.

`ActionRecord` holds only `ts`, `action` and an optional `target` bundle identifier. It deliberately excludes typed characters, menu titles or filter text.

```mermaid
classDiagram
    class DiagLevel {
        <<enum>>
        +verbose
        +debug
        +info
        +warning
        +error
        +character String
    }

    class DiagTag {
        <<enum>>
        +start
        +perm
        +tap
        +scan
        +inject
        +net
        +run
        +settings
        +ui
        +crash
        +exit
        +export
        +keyword String
    }

    class ActionRecord {
        +TimeInterval ts
        +String action
        +String? target
    }
```

**Diagram sources**
- [DiagModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)

### Logger Entry Point: `Diag`
`Diag` is the single entry point for diagnostics intended to outlive the app. It writes both to the unified log and to the buffered file store chosen at launch.

Key design facts:
- `configure(enabled:verbose:store:)` is called at launch and again when settings change.
- Every level function accepts `@autoclosure () -> String`, so no message is built when filtering rejects it.
- The level check runs before the closure is evaluated.
- A short lock snapshot is taken first, then the message is built, mirrored to `os.Logger` and enqueued to the file store.
- Mirror messages are not redacted; they are kept local for development. Only the file sink goes through sanitization rules.
- Category routing maps multiple tags to `scan`, `input`, `storage` or `ui`.
- `DeviceInfo.summary` supplies build, macOS and model information in startup and crash lines.

Swapping a backend remains a small, intentional surface. `Diag.configure(...)` takes the sink, and `write(level:tag:message:)` calls through to the configured mirror plus `store?.enqueue(...)`. A custom sink only needs to conform to the behavior exposed by the `FileLogStore`-style enqueue method passed at configuration time.

```mermaid
sequenceDiagram
    participant App as "App Code"
    participant Diag as "Diag"
    participant Filter as "LogLevelFilter"
    participant Mirror as "os.Logger mirror"
    participant Store as "FileLogStore queue"

    App->>Diag: info(.tap, message)
    Diag->>Diag: read enabled / verbose / store
    Diag->>Filter: shouldLog(level, verboseEnabled)
    Filter-->>Diag: accept or reject
    alt rejected
        Diag-->>App: return
    else accepted
        Diag->>Mirror: write categorized line
        Diag->>Store: enqueue(level, tag, message)
        Store-->>Diag: queued or dropped
    end
```

**Diagram sources**
- [Diag.swift:1-200](file://Kaname/Core/Services/Diag.swift#L1-L200)

**Section sources**
- [Diag.swift:1-200](file://Kaname/Core/Services/Diag.swift#L1-L200)

## Architecture Overview
Three separate products share the same underlying facts but have very different outputs.

```mermaid
flowchart TD
    Start["Module observes a fact"] --> Log["Diag.<level>(tag, message)"]
    Log --> Sink{"Should file sink receive it?"}
    Sink -->|Yes| Sanitize["Sanitizer.prepare<br/>control chars, home → ~, redact rules"]
    Sink -->|No| Skip["Skip file append"]
    Sanitize --> File["Daily buffered file"]
    Skip --> End

    Fact["Engine-visible state"] --> Assemble["DiagnosticsReportBuilder.report(Input)"]
    Assemble --> Payload["Dictionary payload"]
    Payload --> Redact["DiagnosticsRedactor.walk"]
    Redact --> Rules["Sanitizer.redact per string"]
    Redact --> HomeTilde["Replace homePrefix with ~"]
    HomeTilde --> Fields{"Any field changed?"}
    Fields -->|Yes| Mark["Add sorted redactedFields"]
    Fields -->|No| KeepClean["Leave manifest clean"]
    Mark --> Data["JSON Data, pretty-printed, sorted keys"]
    KeepClean --> Data
    Data --> Attachment["User attaches report"]

    Crash["Crash or fatal signal"] --> Reporter["CrashReporter"]
    Reporter --> Context["CrashContext"]
    Context --> Make["CrashLogFormatter.makeReport"]
    Make --> Render["CrashLogFormatter.render"]
    Render --> CrashFile["Crash JSON next to daily log"]
```

**Diagram sources**
- [Diag.swift:1-200](file://Kaname/Core/Services/Diag.swift#L1-L200)
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-L200)

**Section sources**
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

## Detailed Component Analysis

### `DiagModel`: severity, tags and recent actions
`DiagModel.swift` defines:
- `DiagLevel`: verbose, debug, info, warning, error, with ordering and single-character spelling.
- `DiagTag`: start, perm, tap, scan, inject, net, run, settings, ui, crash, exit, export, with bracketed keyword output.
- `ActionRecord`: timestamp as `TimeInterval`, action name and optional target bundle identifier.

`ActionRecord` intentionally carries nothing about the menu item shown, no typed text and no query. That contract is enforced by documentation in source, by tests that pin `recentActionsError`, and by exporting logic that keeps only names, not content.

```mermaid
stateDiagram-v2
    [*] --> Recorded
    Recorded --> Recorded : "action name changes"
    Recorded --> Dropped : "daily buffer full"
    Dropped --> [*]
```

**Diagram sources**
- [DiagModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)

**Section sources**
- [DiagModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)

### `DiagnosticsReportBuilder.Input` and the report assembly
`DiagnosticsReportBuilder.report(_:)` consumes exactly one `Input`. This is deliberate:
- `generatedAt` is injected so tests can pin timestamps instead of calling `Date()`.
- Values that would require `NSApp`, `Bundle.main` or mutable engine state come as parameters.
- Everything written to disk still passes through `DiagnosticsRedactor`.
- The settings snapshot is included as JSON, but encoding failure becomes `settingsError` rather than throwing.
- Empty partial-failure lists stay absent; only nonempty ones are inserted, mirroring `settingsError` conventions.

#### Value union semantics of `DiagModel.value`
Although there is no Swift type named `value`, the report payload itself behaves as a strongly documented variant over these six kinds of value:

| Variant | Where it appears | Stability guarantee |
| --- | --- | --- |
| `string` | Bundle ID, version strings, macOS release, data folder path, rendered prefix, crash and mirror errors | Stable scalar; paths and secrets go through redaction |
| `int` | `panelSelectionIndex`, `panelRowCount`, `catalogSize`, conflict counts, system hotkey counts, usage totals, favorite count, `logLinesDropped` | Always serializable and stable under sorting |
| `double` | `scanDuration`, timestamp fields in other models | Written as numbers; test input pins values |
| `bool` | `hasAccessibility`, `hasInputMonitoring`, `isListening`, `usedBuiltInCatalog`, `isAppActive` | Present even when false, so absence means something different |
| `array` | `windowTitles`, `crashRecoveryErrors`, `logTail`, `recentActions`, `callStack`, `sanitizerFailedPatterns`, `redactedFields` | Order matters for `redactedFields`; array indices are not part of redaction paths |
| `object` | `settings`, plus nested structures inside it | Nested dictionary values walk recursively; key names are vocabulary, never user secrets |
| `null` | Optional fields when absent in JSON | Optional Swift values omit themselves unless explicitly inserted |

The builder itself returns `Data`, so downstream consumers work with bytes, not views of mutable state. Tests decode that `Data` into `[String: Any]` and assert individual keys, which makes every mapping explicit.

```mermaid
flowchart TD
    Build["Build DiagnosticsReportBuilder.Input"] --> Map["Map Input fields<br/>into dictionary payload"]
    Map --> Settings{"Can encode AppSettingsSnapshot?"}
    Settings -->|Yes| AddSettings["Attach settings object"]
    Settings -->|No| AttachError["Attach settingsError"]
    AddSettings --> Partial{"Any partial failures?"}
    AttachError --> Partial
    Partial -->|Yes| AttachFailures["Attach list or single reason"]
    Partial -->|No| SkipPartial["Omit failure fields"]
    AttachFailures --> Redact["DiagnosticsRedactor.jsonData"]
    SkipPartial --> Redact
    Redact --> Output["Sorted, pretty-printed JSON"]
```

**Diagram sources**
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)

#### Example: minimal log emission followed by report building
A typical support-flow unit looks like this conceptually:

1. Call `Diag.configure(enabled:verbose:store:)` with the active `FileLogStore`.
2. During normal operation, emit findings with `Diag.info(.scan, {...})`, `Diag.debug(.run, {...})`, or `Diag.warning(.export, {...})`.
3. Ask `DiagnosticsReporter.makeReport()` to turn current engine state into diagnostic `Data`.
4. Write that data to a temporary `.json`, or hand it to `DiagnosticsExporter.export(to:settings:now:)` to include it in a zip.

The important implementation detail is that step 3 builds an `Input` from live state and immediately delegates to `DiagnosticsReportBuilder.report(_:)`. No mutable shared state is captured by the pure builder.

**Section sources**
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)

### `DiagnosticsRedactor`: one safe boundary
`DiagnosticsRedactor` is responsible for two things:
- Applying `Sanitizer.redact(_:)` to every string anywhere under the root dictionary or array.
- Replacing the caller-supplied `homePrefix` with `~` in every resulting path.

It tracks *which* dotted paths changed and inserts `redactedFields` only if something was cut. The choice to skip that field when unchanged prevents noise from hiding real anomalies.

Important rules visible in the implementation:
- Only leaf `String` values are scanned. Dictionary keys are project vocabulary and are never treated as secrets.
- Array paths carry the field name, not element index. `[windowTitles]` is enough for a reader to understand that something in the whole array was sanitized.
- Numbers, booleans and nulls are passed through unchanged and cannot be redacted.
- Home-prefix replacement does not populate `redactedFields`, because every user's report would otherwise carry the same noisy field.

```mermaid
flowchart TD
    Root["Root [String: Any]"] --> Deep{"Value kind"}
    Deep -->|String| Sanitize["Sanitizer.redact(text)"]
    Sanitize --> Changed{"Was replaced?"}
    Changed -->|Yes| Record["Append dotted path to changed"]
    Changed -->|No| SkipPath["Leave path unchanged"]
    Record --> Tilde{"homePrefix provided?"}
    SkipPath --> Tilde
    Tilde -->|Yes| Replace["Replace homePrefix with ~"]
    Tilde -->|No| ReturnText["Return cleaned text"]
    Replace --> ReturnText
    Deep -->|Array| WalkEach["Walk elements with parent path"]
    Deep -->|Dictionary| WalkKeys["Walk child values<br/>build childPath = parent.key"]
    Deep -->|Number Bool Null| PassThrough["Return unchanged"]
```

**Diagram sources**
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)

**Section sources**
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [DiagnosticsRedactorTests.swift:1-52](file://Tests/KanameCoreTests/DiagnosticsRedactorTests.swift#L1-L52)

### Sanitization rules and privacy guarantees
`Sanitizer` applies seven ordered rules:

| Rule | Pattern family | Replacement | Why it is conservative |
| --- | --- | --- | --- |
| URL sensitive keys | Query segments whose key resembles `api_key`, `access_token`, `token`, `secret`, `password`, `signature`, `session_id`, `auth` | Secret replaced | Matches common vendor and OAuth forms while keeping `key=` prose intact |
| Other URL query segments | Any `?key=value` segment without special-case protection | `?<query>` | Prevents leaking long trailing URLs and encoded tokens |
| Bearer and Basic credentials | `bearer` or `basic` followed by sufficient-length token | Replaces token | Requires a token-like body length to avoid ordinary words |
| Bare credentials | Named keys followed by `=` or `:` then whitespace-delimited value | Replaces value | Catches structured tokens outside query strings |
| E-mail addresses | Standard e-mail form | `<email>` | Catches invoices, usernames and support replies in window titles or notes |
| Long hex | Hexadecimal sequences of 32 or more characters | `<hex>` | Catches digests, hashes and commit-like identifiers |
| Long base64 | Base64-ish blobs of 40 or more characters | `<b64>` | Catches encoded payloads |

Additionally:
- Control characters below `0x20`, except tab, are replaced with spaces. `stripControlCharacters(_:)` guarantees one logical line stays one logical line.
- The home directory supplied by the caller is replaced with `~` before rules are applied.
- Patterns are compiled once; any malformed pattern survives into `Sanitizer.failedPatterns`.
- A failed pattern is reported in three places: the in-app report (`sanitizerFailedPatterns`), the exported archive manifest (`session-info.sanitizerFailedPatterns`) and the diagnostic log. Nothing silently continues unredacted.

#### Privacy guarantees
- The in-memory scanner and key tap do not write documents or clipboard contents.
- Config scanning opens files read-only and stores only chord, title and owning tool metadata; it does not copy config files.
- Usage tracking stores composite identifiers and counts, not raw events.
- The file log and the exported diagnostics remain on the machine until the user explicitly exports a zip.
- `ActionRecord` contains only action name and target bundle identifier; it does not include menu titles or typed text.
- Crash reports contain the same limited recent-actions shape.
- The application never uploads telemetry or crash reports on its own; export produces a local zip.

These guarantees are described in the Privacy chapter and implemented across the scanner, storage, logger and reporter modules.

**Section sources**
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [PRIVACY.md:1-117](file://docs/en/PRIVACY.md#L1-L117)

### Crash reporting pipeline
Crash reporting must satisfy a strict constraint: a POSIX signal handler can call only async-signal-safe functions. The implementation therefore splits work into two clearly separated paths.

- **NSException path.** The runtime still allows heap access, so a live handler writes exception name, reason, call stack and recent actions directly.
- **Fatal signal path.** The handler precomputes the fragment file path, pre-encoded signal texts and a compact context line. On the signal, it opens the partial fragment, writes the signal and timestamp, then re-raises. System crash dumps carry stacks; the next launch completes the human-readable report using the partial fragment, recent actions and the day's log tail.

`CrashLogFormatter` owns parsing and rendering:
- `signalName(_:)` maps the handled signals to symbolic names.
- `makeReport(context:logTail:logTailError:)` copies the durable context into a format-versioned `CrashReport`.
- `render(_:)` produces stable JSON for diffs and for attachment.
- `unrenderable(_:)` returns explicit, parseable error JSON instead of empty `{}`, because `{}` hides the failure.
- `parsePartial(_:)` reads the one-key-per-line fragment. Lines are split safely so an operating-system version containing spaces does not break the parser.

`CrashContext` describes the last known state at crash time. Optional failure reasons keep `recentActions` and `logTail` distinguishable between “nothing happened” and “we could not read what happened.”

```mermaid
sequenceDiagram
    participant OS as "macOS"
    participant Handler as "Signal handler"
    participant Reporter as "CrashReporter"
    participant Formatter as "CrashLogFormatter"
    participant NextLaunch as "Next application launch"

    OS->>Handler: SIGSEGV / SIGABRT / ...
    Handler->>Handler: open partial fragment
    Handler->>Handler: write sig and time
    OS-->>Reporter: crash dump
    Note over Handler: Must remain async-signal-safe

    NextLaunch->>Reporter: beginSession()
    Reporter->>Reporter: completePartialReports()
    Reporter->>Formatter: parsePartial(raw fragment)
    alt valid fragment
        Formatter-->>Reporter: PartialCrashInfo
        Reporter->>Formatter: makeReport(context, logTail, logTailError)
        Formatter->>Formatter: render()
        Formatter-->>NextLaunch: CrashReport JSON
    else damaged or missing
        Reporter->>Reporter: publish unrecovered status
    end
```

**Diagram sources**
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-L200)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

**Section sources**
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-L200)
- [CrashLogFormatterTests.swift:1-133](file://Tests/KanameCoreTests/CrashLogFormatterTests.swift#L1-L133)

### Export: zipping diagnostics and redacting the manifest
`DiagnosticsExporter` builds a timestamped zip. For each copy attempt it records:
- The files actually copied.
- Each file skipped with a reason.
- Whether the destination or source could be listed.
- A note suitable for `session-info.json`.

Before writing `session-info.json`, it converts the `SessionInfo` struct to a generic dictionary and passes it through `DiagnosticsRedactor.jsonData(homePrefix: NSHomeDirectory())`. File names and error notes can contain paths, so they belong behind the same boundary as the rest of the payload.

Sentinel files such as `session.active`, unfinished `*.partial` fragments and `last-actions.json` are excluded from the archive. Those facts travel through `CrashReporter.recoveryStatus.messages` and the action mirror, which are already part of the report and the crash path.

```mermaid
flowchart TD
    CopyLogs["Copy logs folder"] --> LogsResult{"Readable?"}
    CopyLogsResult{"Readable?"}
    CopyLogsResult -->|No| LogNote["Set logFilesError note"]
    CopyLogsResult -->|Yes| IncludeLogs["Append copied file names"]
    CopyCrashes["Copy crash folder"] --> CrashResult{"Readable?"}
    CrashResult -->|No| CrashNote["Set crashFilesError note"]
    CrashResult -->|Yes| IncludeCrashes["Append copied file names"]
    IncludeLogs --> Manifest["Build SessionInfo"]
    IncludeCrashes --> Manifest
    LogNote --> Manifest
    CrashNote --> Manifest
    Manifest --> Encode["Pretty-print, sorted-keys JSON"]
    Encode --> RedactManifest["DiagnosticsRedactor.jsonData with homePrefix"]
    RedactManifest --> Archive["Create Kame-diagnostics-YYYYMMDD-HHMMSS.zip"]
```

**Diagram sources**
- [DiagnosticsExporter.swift:1-200](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L200)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)

**Section sources**
- [DiagnosticsExporter.swift:1-200](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L200)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)

## Dependency Analysis
The pure layer has no dependencies on `AppKit`, mutable app state or the network. Dependents are concentrated in the engine and services layers.

```mermaid
graph TB
    Sanitizer["Sanitizer"]
    ActionRecord["ActionRecord"]
    Redactor["DiagnosticsRedactor"]
    Builder["DiagnosticsReportBuilder"]
    Reporter["DiagnosticsReporter"]
    Exporter["DiagnosticsExporter"]
    Diag["Diag"]
    Formatter["CrashLogFormatter"]
    CrashReporter["CrashReporter"]

    Sanitizer --> Redactor
    ActionRecord --> Formatter
    Redactor --> Builder
    Redactor --> Exporter
    Builder --> Reporter
    Exporter --> Redactor
    Formatter --> ActionRecord
    CrashReporter --> Diag
    CrashReporter --> Formatter
```

**Diagram sources**
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)
- [DiagnosticsExporter.swift:1-200](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L200)
- [Diag.swift:1-200](file://Kaname/Core/Services/Diag.swift#L1-L200)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-L200)

There are no circular imports among the five core files analyzed here. The main coupling is one-directional:

- `DiagnosticsRedactor` depends only on `Sanitizer`.
- `DiagnosticsReportBuilder` depends only on `DiagnosticsRedactor`, `AppVersion`, `AppSettingsSnapshot`, `ScanState.diagnosticCode` and `Sanitizer.failedPatterns`.
- `DiagnosticsReporter` depends on `DiagnosticsReportBuilder` and live engine state.
- `DiagnosticsExporter` depends on `DiagnosticsRedactor`, `Sanitizer`, `DeviceInformation`, `PermissionCenter` and `CrashReporter.recoveryStatus`.
- `CrashLogFormatter` is consumed by `CrashReporter`.
- `Diag` owns category routing and mirrors to `os.Logger` and the file store, but has no dependency back on redactors.

**Section sources**
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)
- [DiagnosticsExporter.swift:1-200](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L200)
- [Diag.swift:1-200](file://Kaname/Core/Services/Diag.swift#L1-L200)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-L200)

## Performance Considerations
- `Diag` evaluates the message closure only after accepting the level gate, avoiding string construction on hot paths such as the event-tap loop.
- The level, verbosity flag and file sink are read once from a locked `State` reference; formatting and I/O happen after the lock is released.
- `Sanitizer` compiles its regular expressions once and caches them, so repeated redaction does not pay compilation cost.
- `Sanitizer.redact(_:)` recomputes `NSRange` per rule because every match replaces text; this is unavoidable but bounded by the fixed rule table.
- `DiagnosticsRedactor.walk(_:)` visits every string once. Dictionary keys and non-string scalars are ignored early. Arrays are mapped without indexing details, so path output stays constant in size.
- JSON output uses pretty printing and sorted keys. Sorting adds `O(n log n)` where `n` is the number of top-level and immediate nested fields; the structure is small and deterministic, so it is predictable during diagnostics.
- `DiagnosticsExporter.copyContents(of:into:)` sorts copied file names for stable archives and skips sentinel files before touching the filesystem.
- Crash formatting prefers epoch `TimeInterval` values. Rendering avoids date encoders entirely, which also avoids formatter configuration drift.

[No sources needed since this section generalizes implementation observations]

## Troubleshooting Guide

### A report shows a secret or full home path
Verify the following checklist:

1. Is the output produced by `DiagnosticsReportBuilder.report(_:)` or `DiagnosticsRedactor.jsonData(_:homePrefix:)`? If it bypasses `DiagnosticsRedactor`, paths and secrets will reach the file.
2. Was `homePrefix` passed when assembling the report? Without it, `~` substitution is skipped.
3. Is the affected value a non-string type? Numbers, booleans and nulls are intentionally left alone.
4. Did `sanitizerFailedPatterns` appear? If nonempty, one or more rules were disabled at compile time.
5. Look at `redactedFields`. Its presence proves that at least one string was changed; its absence means no rule matched.

For log lines that look intact but reach disk unexpectedly, remember that `mirror` intentionally writes the raw line to the unified log. Only the file sink receives sanitization.

### A report says settings were dropped
Check `settingsError`. An encoder failure is attached to the payload as a readable reason instead of failing the whole report, so a partially useful report is still generated.

### A crash report has no stack
Signals rely on the system crash dump for call stacks. Only NSException crashes include `callStack`. Also verify whether `callStack` is present at all rather than assuming it was truncated.

### Recent actions are empty
Empty is acceptable. Check `recentActionsError` to distinguish “no recent actions” from “the mirror could not be read”. Similarly, check `logTailError` when the log tail is absent even though the log file existed.

### Tests flake on timestamps or bundle IDs
Use `DiagramsReportBuilder.Input(generatedAt:)` instead of `Date()`. Confirm that `bundleID`, `version`, `build` and `macOS` expectations are derived from `Bundle.main` or pinned fixtures, matching the assertions used in the report-builder tests.

**Section sources**
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [Sanitizer.swift:1-156](file://Kaname/Core/Pure/Sanitizer.swift#L1-L156)
- [Diag.swift:1-200](file://Kaname/Core/Services/Diag.swift#L1-L200)
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

## Conclusion
The diagnostic domain separates cleanly into three concerns:

1. **Recording.** `Diag` collects tagged, leveled findings in memory and on disk with a strict level gate and no exceptions thrown from logging.
2. **Assembly.** `DiagnosticsReportBuilder` turns one immutable `Input` into a deterministic JSON payload. Builders and redactors produce values, not side effects, which is why they can be tested without a running app.
3. **Redaction and export.** `DiagnosticsRedactor` performs a single recursive pass over the assembled payload, names the changed fields, replaces the home directory with `~`, and hands stable JSON to `DiagnosticsExporter` for local zipping.

Crash reporting respects the constraints of signal handlers by keeping the fragment tiny and doing reconstruction on the next launch. `CrashLogFormatter` parses the minimal fragment, renders a stable JSON report and refuses damage gracefully.

For maintainers, the most valuable property is determinism: given the same `Input` and home prefix, the report is repeatable. For security review, the most important invariant is that there is one named boundary before any payload leaves the process, and every field that a rule changed is announced in `redactedFields`.

[No sources needed since this section summarizes without analyzing additional files]