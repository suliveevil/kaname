## Overview

Kaname logs through a single, process-wide façade — the `nonisolated enum Diag` in `Core/Services/Diag.swift` — that fans out every diagnostic line to **two sinks**:

1. **Apple Unified Log (`os.Logger`)** — four subsystem/category-scoped `Logger`s (`scan`, `input`, `storage`, `ui`) written via the private `mirror(_:tag:text:)`. The subsystem is `<Bundle.main.bundleIdentifier ?? "com.suliveevil.kaname">`; queries look like `log show --predicate 'subsystem == "com.suliveevil.kaname"'` (documented in the `Diag` doc comment). Level mapping: `.verbose`/`.debug` → `logger.debug(...)`, `.info` → `logger.info(...)`, `.warning` → `logger.notice(...)`, `.error` → `logger.error(...)`. This sink carries the full resolution during development and is *deliberately not redacted*.
2. **Daily-rotating on-disk file log** — a single instance of `FileLogStore` (singleton `static let shared`). Lines go through `Sanitizer.prepare(message, homePrefix:)` before touching disk, and the file is the artifact exported by `DiagnosticsExporter` so it can be attached to a bug report after a crash. This sink is the one subject to rotation, retention and size caps.

Because both sinks share one level gate, calling sites always go through `Diag.verbose/debug/info/warning/error(_:_:)` — never straight at `os.Logger`. The doc comments record this as an explicit rule: two separate façades used to exist and call sites would miss the file sink entirely, so the unified facade is now mandatory.

## Architecture & Conventions

### Entry point and levels

`Diag` exposes five logging methods plus one special action recorder method:

```swift
static func verbose(_ tag: DiagTag, _ message: @autoclosure () -> String)
static func debug(_ tag: DiagTag, _ message: @autoclosure () -> String)
static func info(_ tag: DiagTag, _ message: @autoclosure () -> String)
static func warning(_ tag: DiagTag, _ message: @autoclosure () -> String)
static func error(_ tag: DiagTag, _ message: @autoclosure () -> String)
static func action(_ name: String, target: String? = nil)
```

Message construction is wrapped in `@autoclosure`; the string is only built when the level actually passes the filter, so high-frequency paths (event tap, row runs) cost one comparison per call when logging is off.

Levels are modeled by `DiagLevel` (`.verbose < .debug < .info < .warning < .error`) and categories by `DiagTag`, whose accepted keywords — `start`, `perm`, `tap`, `scan`, `inject`, `net`, `run`, `settings`, `ui`, `crash`, `exit`, `export` — are declared once.

### Thread model

`Diag` is `nonisolated` because it is called from the main-thread event-tap callback and from crash handlers. Shared mutable state (the three switches and optional store) lives inside a `private final class State` with an `NSLock` and a single `withLock(_:)` helper; the state reference itself is a `static let` stored in an immutable box so Swift 6 accepts the type without `nonisolated(unsafe)`.

The file sink does its work on a private serial queue `DispatchQueue(label: "com.suliveevil.kaname.diag.file", qos: .utility)`, so enqueueing is always fire-and-forget and no diagnostics code can stall a key press behind a disk seek.

### Settings-driven control

Logging behavior is configured exactly once at launch and reconfigured whenever settings change:

```swift
static func configure(enabled: Bool, verbose: Bool, store: FileLogStore = .shared)
static func applySettings(_ settings: AppSettingsSnapshot)
```

`AppSettingsSnapshot.diagnosticsEnabled` / `diagnosticsVerbose` are wired to `Diap.configure`. The enabled flag short-circuits early; `LogLevelFilter.shouldLog(level:verboseEnabled:)` then applies the second gate.

### LogLevelFilter convention

All five levels are documented in `Core/Pure/LogLevelFilter.swift`:

- `.error`, `.warning`, `.info` → always written (to both sinks).
- `.debug`, `.verbose` → written only when `verboseEnabled` is true.

The file-store doc comment states the rationale descriptively: failures must always appear, otherwise the log goes quiet exactly when things break.

### Line format and tags

Each persisted line is formatted as:

`yyyy-MM-dd HH:mm:ss.SSS \u003Clevel-char\u003E [tag] message`

where the level character is `V D I W E` corresponding to `DiagLevel`, the tag is `DiagTag.keyword`, and the time zone comes from the initializer (default `.current`). A `LineFormatter` uses `en_US_POSIX` locale and is reset per day when the date rolls over.

### File store rotation, retention and safety

`FileLogStore` owns all mutable state on its queue. Key conventions observed across the type and its collaborators (`LogRotationPolicy`, `LogLevelFilter`, `Sanitizer`):

- **Batched appends**: `batchSize = 32` lines or `flushInterval = 0.2 s`, whichever comes first; `flush()` joins and writes `pending`.
- **Daily rotation**: file name pattern `kaname-YYYY-MM-DD.log` (prefix/fileExtension in `LogRotationPolicy`). Rotation decision uses `Calendar` on the configured `TimeZone` rather than `DateFormatter`, keeping `LogRotationPolicy` pure and `Sendable` — explicitly documented as the reason the formatter stayed out of `Core/Pure`.
- **Per-day soft cap**: when a single day's file exceeds `dailyFileLimitBytes` (5 MB), `.info` lines above that threshold are silently dropped but warnings/errors survive (bounded by `retainedFailureLines = batchSize * 2`). A summary line explains the drop.
- **Retention + total cap**: `LogRotationPolicy.filesToPrune(entries:totalLimit:retentionDays:timeZone:now:)` deletes files older than `retentionDays` (7 days default) and prunes oldest survivors until total bytes ≤ `totalLimitBytes` (20 MB default). Today's own file is never a deletion candidate.
- **Failure is a no-op**: if writing fails, the handle is abandoned, `prepareIfNeeded` is retried at most once per minute (`openRetryInterval = 60 s`), and dropped counts are surfaced via `droppedLineCountTotal` so a diagnostics report can mark the log incomplete. The type-level contract is stated plainly in its doc comment.
- **Synchronous flush on exit**: `flushNow(timeout: 0.5 s)` drains pending lines on process termination using a semaphore so debounced writes don't wait forever.
- **Thread-safety claim**: the entire type is documented as safe to share because every property is touched only from the private queue; `Sendable` conformance is described as load-bearing under Swift 6 global-mutable-state rules rather than decorative.

### Structured fields vs plain text

This is **not structured JSON logging**. Every message is a single human-readable line. The closest thing to structuring is the `DiagTag.keyword` prefix that lets `log show` predicates group lines by concern, and the `Sanitizer` pass that scrubs home directories and other content before the file sink. There is no typed field dictionary emitted per line; tests validate `CrashLogFormatter` as a black-box formatter, and `DiagModel` / `DiagnosticsReportBuilder` assemble reports from collected artifacts rather than parsed log records.

### Sanitization boundary

Every file-log message passes through `Sanitizer.prepare(message, homePrefix:)`, which strips control characters, replaces the user's home directory with `~`, and applies an ordered table of regex rules (URL query keys/tokens, bearer/basic credentials, e-mail addresses, long hex/base64 blobs). Redaction markers use `<redacted>`, `<email>`, `<hex>`, `<b64>` tokens so sanitization is itself legible inside the report.

### Where to log

Call sites follow the pattern `Diag.<level>(.tag, "…")`: launch/engine bootstrap uses `.start`, accessibility/menu scanning uses `.scan`, the event tap/injection path uses `.tap`/`.inject`, persistence uses `.settings`, UI/window/panel logic uses `.ui`, crash handling uses `.crash`, and diagnostics export uses `.export`.

## Key Files

- `Kaname/Core/Services/Diag.swift` — unified façade, `DiagLevel`, `DiagTag`-based mirror routing to four `os.Logger` instances, `configure`/`applySettings`, thread-safe `State`, `DeviceInfo`.
- `Kaname/Core/Services/FileLogStore.swift` — daily-rolling batched write, retention/pruning coordination, `flushNow`, failure/no-op contract.
- `Kaname/Core/Pure/LogRotationPolicy.swift` — `kaname-YYYY-MM-DD.log` naming, `filesToPrune`, `dailyFileLimitBytes`, `retentionDays`, `totalLimitBytes`.
- `Kaname/Core/Pure/LogLevelFilter.swift` — `shouldLog(level:verboseEnabled:)` gate enforcing "warnings and above always land".
- `Kaname/Core/Pure/Sanitizer.swift` — redaction table, control-character stripping, `homePrefix` replacement; exposed via `failedPatterns`.
- `Kaname/Core/Services/DiagnosticsExporter.swift` — zips logs/crash folders into an archive plus `session-info.json`; surfaces `logFilesError`/`crashFilesError`/`logLinesDropped`.
- `Kaname/Core/Pure/CrashLogFormatter.swift` — `CrashContext`/`CrashReport` structs, signal-name mapping, `render`/`parsePartial` for the signal handler fragment.