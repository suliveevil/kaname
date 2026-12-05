## System Overview

Kaname is a macOS Swift app built with AppKit/SwiftUI plus a pure engine core (Swift Package). Error handling follows a mixed pattern that blends standard Swift error propagation (`throws` + `do/catch`) for recoverable failures with a dedicated low-level crash reporter for unrecoverable crashes, plus a few `fatalError`/`assertionFailure` points.

### Two distinct failure tiers

1. **Recoverable operational errors** — represented by small typed enums conforming to `LocalizedError`, returned via `throws` so callers can present a user-facing message or degrade gracefully.
2. **Crashes** — intercepted by `CrashReporter` (Objective-C `NSSetUncaughtExceptionHandler` + signal handlers) and written as durable JSON reports through `CrashLogFormatter` / `CrashReport`. These are not thrown; they terminate the process.

## Key Files and Patterns

### Typed error enums with localized descriptions

`KeyboardMonitorError` (`Core/Input/KeyboardMonitor.swift`) is the canonical shape:

```swift
enum KeyboardMonitorError: LocalizedError {
    case accessibilityDenied
    case tapCreationFailed
}
```

Each case's `errorDescription` resolves its message through `L10n.string(.errorCode, language: .english)` — English-only at throw sites, because the UI layer owns localization of any displayed text. Similar conventions appear on other per-component error types.

`ExportError` (`Core/Services/DiagnosticsExporter.swift`) follows the same shape with cases `archiveFailed`, `archiveTimedOut`, `manifestFailed`, surfaced from `export(to:)` which `throws` and is documented with explicit `@throws` comments.

`MenuScanCache.CacheMiss` (`Core/AX/MenuScanCache.swift`) is a `String, Error` sentinel enum used where the scanner needs a named "not found" value rather than throwing a rich object.

`RunFailureNotice` (`Core/Pure/RunFailureNotice.swift`) demonstrates the non-error-path alternative: instead of throwing, the engine returns an L10n key describing why a row could not be pressed (menu bar hidden vs ordinary dead end), letting the panel choose between two user messages.

### Throws-based propagation

Thunks that touch the filesystem, IPC, or system APIs return `Data`/optional values and let callers decide. Examples:

- `DiagnosticsRedactor.jsonData(_:homePrefix:)` → `throws -> Data`
- `DiagnosticsReportBuilder.report(_:)` → `throws -> Data`
- `ActionRecorder` writes are wrapped in `do { try … } catch {}` blocks because log loss must never break recording.
- `FileLogStore` and `CrashReporter` perform every file write inside `do/catch` with empty or minimal bodies, so logging itself cannot crash the observed process.

The rule of thumb visible in `Diag.swift` (comment: "Nothing here throws or propagates: a logger that can break the app it observes would be [dangerous]") — diagnostic calls swallow errors rather than forwarding them.

### Crash Reporter (unrecoverable failures)

`Core/Services/CrashReporter.swift` installs both an NSException handler and Mach signal handlers (SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP). On capture:

- A minimal `.partial` fragment is written to disk (no Foundation allocation — only `write()` syscalls).
- At next launch, `CrashLogFormatter.parsePartial(_:)` reconstructs a `PartialCrashInfo`, then `makeReport(context:logTail:logTailError:)` builds a full `CrashReport` (Codable) including version, macOS version, model ID, recent actions, call stack, and tail of the day's log file.
- `render(_:)` pretty-prints with sorted keys; when serialization fails it emits a valid-but-marked JSON payload via the private `unrenderable(_:)` helper instead of crashing the recovery path.

The formatter is deliberately `nonisolated` and runs off the main actor so it works during a crash.

### `fatalError` usage

Only one production call site was found in the app bundle:

- `AppIconDragSource.swift` line 55: `fatalError("init(coder:) is not used")` — intentional assertion that a legacy initializer is unreachable.

No `NSAssertionHandler` override exists elsewhere in the repository.

### Structured failure metadata

Rather than stringly-typed errors everywhere, failing states are modeled as pure structs with semantic meaning:

- `TapHealth` / `TapDiagnostics` (`Core/Pure/TapHealth.swift`, `TapDiagnostics.swift`) accumulate counters (re-enables, watchdog timeouts) that describe *why* the keyboard monitor failed without throwing.
- `CrashRecoveryStatus` (`Core/Pure/CrashRecoveryStatus.swift`) is a persisted record of previous crash fragments.
- `EngineState`, `SentinelState`, and the many `*Gate` types (`TapRecoveryGate`, `InputWatchdog`, `DisabledNoticeGate`) encode failure/recovery state so a caller can inspect cause rather than handle a broad exception.

### Overlay layout stability as a guard against index-out-of-range failures

`OverlayView.swift` guards against a specific runtime failure mode caused by stale reads of `state.panel.groups`: it snapshots the groups array and the solved `PanelPageFlow` before the `ForEach` body executes (`let groups = state.panel.groups` at line 641, computed together with `cards` / `flow` / `columnWidth`), and hands those immutable snapshots into `bandView(band, groups:flow:columnWidth:)`. The accompanying comment documents the invariant: a `ForEach` child closure runs later than the pass that built the band list, so reading `state.panel.groups` lazily could pair a stale `cardIndex` with an array already shrunk by a rebuild, producing an out-of-range crash. `SurfacePanelController.panelSize(for:settings:screen:)` (line 643+) derives height from `OverlayMetrics.size(for: settings: width:)` combined with `OverlayPlacement.coveredHeight(contentHeight: coverHeight: limit:)` so each page's band count drives the window height — this replaces the prior fixed-height path and avoids the old instability where a panel shrank below its covered height.

### Conventions observed

- Errors cross module boundaries via `throws`; SwiftUI UI controllers wrap async operations in `do/catch` (see `SettingsView.swift` around settings reload) and surface failures through HUD notifications or the panel rather than terminating.
- Every `LocalizedError` resolves its message through `L10n` with `.english`; the UI layer is the single place responsible for rendering localized messages to users.
- Logging and diagnostics are fail-safe by design: `Diag`, `FileLogStore`, and `CrashReporter` all catch I/O exceptions with no-op handlers, because these facilities observe the app and must not affect it.
- Crash reporting separates *capture* (signal/exception handler, tiny write) from *assembly* (next launch, full JSON), so neither phase can prevent the other from running.
- Pure engine code avoids throwing for user-visible outcomes — it returns `RunFailureNotice`, optional results, or status enums. Only infrastructure layers (`Storage`, `Services`, `Input` C bridges) throw.

### Enforcement sources

- `Package.swift` pins Swift 6 strict-concurrency mode for the pure engine, which forces `Sendable` hygiene; the comment in `KeyboardMonitor.swift` explicitly documents the `@unchecked Sendable` and `nonisolated` annotations that make the tap thread safe, treating correctness bugs there as hard failures.
- The `Tests/KanameCoreTests` suite contains focused tests for the failure shapes themselves (`CrashLogFormatterTests`, `TapDiagnosticsTests`, `TapHealthTests`, `DiagnosticsRedactorTests`, `RunFailureNoticeTests`, plus `OverlayGeometryTests` / `OverlayMetricsContractTests` covering overlay layout stability), asserting both success and degradation paths rather than just happy paths.
- `CONTRIBUTING.md` and the code-review docs in `docs/en/code-review-*` repeatedly reference these patterns as reviewed behavior; the crash report format is versioned (`CrashReport.currentFormat = 1`) with a reader-side check so an older binary refuses incompatible reports.