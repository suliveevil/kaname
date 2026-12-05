# Common Pitfalls, Edge Cases and Diagnostics

<cite>
**Referenced Files in This Document**
- [Troubleshooting.md](file://docs/en/TROUBLESHOOTING.md)
- [Permissions.md](file://docs/en/PERMISSIONS.md)
- [FAQ.md](file://docs/en/FAQ.md)
- [TapHealth.swift](file://Kaname/Core/Pure/TapHealth.swift)
- [TapDiagnostics.swift](file://Kaname/Core/Pure/TapDiagnostics.swift)
- [DiagnosticsReportBuilder.swift](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift)
- [DiagnosticsRedactor.swift](file://Kaname/Core/Pure/DiagnosticsRedactor.swift)
- [LogRotationPolicy.swift](file://Kaname/Core/Pure/LogRotationPolicy.swift)
- [LogLevelFilter.swift](file://Kaname/Core/Pure/LogLevelFilter.swift)
- [KeyboardMonitor.swift](file://Kaname/Core/Input/KeyboardMonitor.swift)
- [PopupGate.swift](file://Kaname/Core/Input/PopupGate.swift)
- [PendingModifiers.swift](file://Kaname/Core/Pure/PendingModifiers.swift)
- [LatchedTicks.swift](file://Kaname/Core/Pure/LatchedTicks.swift)
- [PanelTriggerAudit.swift](file://Kaname/Core/Pure/PanelTriggerAudit.swift)
- [KarabinerPanelSignal.swift](file://Kaname/Core/Pure/KarabinerPanelSignal.swift)
- [LiveTestCoordinator.swift](file://Kaname/Core/Engine/LiveTestCoordinator.swift)
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [CrashReporter.swift](file://Kaname/Core/Services/CrashReporter.swift)
- [Diag.swift](file://Kaname/Core/Services/Diag.swift)
- [DiagnosticsExporter.swift](file://Kaname/Core/Services/DiagnosticsExporter.swift)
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
10. [Appendices](#appendices)

## Introduction

This chapter is the practical end of the trigger subsystem's diagnostic surface. It groups failure modes by what the user observes, then explains the runtime state that produced each outcome and the exact steps required to confirm or fix it. The material assumes the general Troubleshooting guide describes where logs live; this document focuses on the trigger layer: event tapping, Accessibility access, panel opening, modifier holding, Karabiner ordering, and crashes caught by CrashReporter.

The relevant diagnostics are split into three layers:

| Layer | Responsibility | Primary file path |
|---|---|---|
| Capture | Session-level key tap, swallow rules, health, and teardown decisions | `KeyboardMonitor` |
| Runtime probe | Health state recovery policy and human-readable tap diagnostics | `TapHealth`, `TapDiagnostics` |
| Evidence | File log rotation, JSON report assembly, redaction, exporter metadata, and crash reports | `FileLogStore`, `LogRotationPolicy`, `DiagnosticsReportBuilder`, `DiagnosticsRedactor`, `DiagnosticsExporter`, `CrashReporter` |

The central design rule across all three is cheap capture plus complete but bounded evidence. The tap callback never performs blocking work. Logging is an asynchronous enqueue followed by batched disk writes. A report is assembled from pure inputs, sanitized once at its boundary, and only attached when the user chooses.

## Project Structure

```mermaid
graph TB
    User["User keys"] --> Tap["Session event tap<br/>KeyboardMonitor"]
    Tap --> Monitor["Tap thread<br/>health + watchdog + mailbox"]
    Monitor --> Engine["Panel session / search / conflict surfaces"]
    Engine --> Output["UI state changes"]
    Tap --> Log["Diag facade"]
    Log --> File["Daily rolling log files"]
    Tap --> Crash["CrashReporter sentinel + fragment"]
    Exporter["DiagnosticsExporter"] --> Archive["User-selected zip"]
    ReportBuilder["DiagnosticsReportBuilder"] --> Redactor["DiagnosticsRedactor"]
    File --> Archive
    Crash --> Archive
```

**Diagram sources**
- [KeyboardMonitor.swift](file://Kaname/Core/Input/KeyboardMonitor.swift)
- [Diag.swift](file://Kaname/Core/Services/Diag.swift)
- [FileLogStore.swift](file://Kaname/Core/Services/FileLogStore.swift)
- [DiagnosticsExporter.swift](file://Kaname/Core/Services/DiagnosticsExporter.swift)
- [DiagnosticsReportBuilder.swift](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift)
- [DiagnosticsRedactor.swift](file://Kaname/Core/Pure/DiagnosticsRedactor.swift)
- [CrashReporter.swift](file://Kaname/Core/Services/CrashReporter.swift)

The architecture deliberately keeps the public diagnostic API free of AppKit and shared engine mutation. `DiagnosticsReportBuilder.Input` is a parameter object with every value supplied by the caller. `AppSettingsSnapshot` carries the settings without reading them during construction. `DeviceInfo` supplies build and machine facts without owning shared state. This makes the report testable without a running AppKit session and prevents enrichment failures from hiding inside engine code.

**Section sources**
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [Diag.swift:1-200](file://Kaname/Core/Services/Diag.swift#L1-L200)
- [Permissions.md](file://docs/en/PERMISSIONS.md)

## Core Components

### KeyboardMonitor

`KeyboardMonitor` owns the active session-level tap. Its most important behavioral guarantee for users is that the run-loop source is scheduled on its own thread rather than the main run loop. When the callback lives on the main thread and something there wedges, macOS keeps the disabled tap in front of a callback that cannot run; every subsequent input waits for the tap timeout instead of being delivered immediately. Moving the callback off main isolates that wedge from the physical input stream and makes the failure visible as delay rather than apparent silence.

The monitor also owns:

- Swallow rules that consume global hotkeys and panel navigation while their scope is open.
- Modifier key codes held during a gesture.
- A captured-key set for the current panel.
- The `InputMailbox`, which batches events so a 30-second main-thread stall does not accumulate thousands of posts.
- The `TapHealth` instance that decides whether to re-enable a system-disabled tap.
- A watchdog that measures whether events actually flow through the tap.

**Section sources**
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L200)

### TapHealth

`TapHealth` answers one question per episode: *how long has the tap been serving events since its last disable?* Its two counters matter directly to the conflicts tab and manual tap testing:

- `consecutiveDisables` increases on every reported disable until `giveUpAfter` turns it into teardown.
- `lastDisableAt` defines the recovery window. Only events arriving more than 60 seconds after the last disable count as proof that the tap recovered.

A zero backoff is intentional. Re-enabling before confirming that events can pass was measured to freeze macOS 27 for tens of seconds, because the block sits in the delivery pipeline, not in CPU use. One attempted re-enable covers an accidental temporary disable; any second disable signals that the new tap cannot serve and should be removed instead of installed again.

**Section sources**
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)

### TapDiagnostics

`TapDiagnostics` converts a disable into a testable diagnostic line. Its fields are not decorative:

| Field | Meaning |
|---|---|
| `trigger` | Why the disable was noticed — timeout, or the system disabling input because secure input began. |
| `attempt` | Which disable in the current episode this is. |
| `trusted` | Whether Kaname still believes it holds Accessibility. |
| `enabled` | What macOS currently reports for the same tap. |
| `stoodForMilliseconds` | How long the tap survived since the most recent enable. |
| `recovery` | `reEnable` or `tearDown`. |

The only way to distinguish a stale local tap from a system-wide refusal is disagreement between `trusted` and `enabled`. If both are true and events never reached the callback, the problem is delivery, not just permissions.

**Section sources**
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)

### KarabinerPanelSignal

`KarabinerPanelSignal` owns only the variable name and its desired payload. Writing happens elsewhere; the type's job is making sure the rule writer sees exactly what Karabiner expects. Its constant name must stay a single identifier, because Karabiner matches variables literally. The desired state is false whenever the setting itself is off, even if the panel is visible, so a disabled toggle does not leave a permanent suppression behind.

**Section sources**
- [KarabinerPanelSignal.swift:1-40](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L1-L40)

### LiveTestCoordinator

The conflicts page's "test this shortcut" flow is driven by polling, not by push. `ShortcutTester` owns timing and internal mutations; `LiveTestCoordinator` runs a 500-millisecond poll task and pulls updated state only when it changes. That polling is why the class needs a background task at all, and why the published state always reflects the tester's current snapshot rather than a stale copy.

**Section sources**
- [LiveTestCoordinator.swift:1-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L1-L77)

## Architecture Overview

```mermaid
sequenceDiagram
    participant System as "macOS Event Stream"
    participant Tap as "KeyboardMonitor tap"
    participant Thread as "Tap run loop"
    participant Mailbox as "InputMailbox"
    participant Surface as "Panel session / search"
    participant Probe as "TapHealth + TapDiagnostics"
    participant Sink as "FileLogStore"

    System->>Tap: Global key press
    Tap->>Thread: Callback on dedicated tap thread
    Thread->>Probe: recordEvent()
    Thread->>Mailbox: Enqueue KeyEvent
    Thread->>Surface: onEvent(KeyEvent)
    Surface->>Sink: Diag write (enqueue only)
    Sink-->>System: Normal delivery continues
```

**Diagram sources**
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L200)
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [FileLogStore.swift:1-200](file://Kaname/Core/Services/FileLogStore.swift#L1-L200)

The event-tap callback must remain small. It updates health, enqueues a `KeyEvent`, and lets the engine decide what the panel should show next. All heavy work — catalog scanning, AX tree reads, layout, drawing — stays off the tap thread and off the direct callback path.

## Detailed Component Analysis

### Accessibility permission denied

**Observable symptom.** No panel opens. No menu scan completes. The Permissions surface marks accessibility as unavailable or shows a guidance entry rather than showing scanned menus. A failed key tap may log, depending on whether the install attempt returned before the first meaningful log line.

**Root cause category.** TCC grant mismatch, revoked grant, or missing Input Monitoring on a system version that gates key delivery separately.

**Step-by-step fix.**

1. Open **Settings → Permissions**. Both Accessibility and Input Monitoring appear there regardless of OS behavior.
2. Confirm the switch is actually enabled in System Settings. A ticked checkbox under a stale code signature does not apply to a newer identity.
3. If Accessibility already appears granted, add Input Monitoring. On some versions it is the gate for key delivery; on others it is only advisory.
4. Relaunch Kaname. `KeyboardMonitor` installs the `.cgSessionEventTap` only after the tap is requested, and reports failure rather than continuing silently.
5. Check `[perm] accessibility` and `[tap]` lines. The former records grant status; the latter distinguishes `event tap installed` from installation failure.

Cross-reference:
- Permission mechanics and TCC identity are documented in [Permissions.md](file://docs/en/PERMISSIONS.md).
- The full "panel never appears" checklist is in [Troubleshooting.md](file://docs/en/TROUBLESHOOTING.md).

```mermaid
flowchart TD
    Start(["Hold trigger key"]) --> HasPerm{"Accessibility granted?"}
    HasPerm -->|"No"| ShowPerm["Show permission guidance"]
    HasPerm -->|"Yes"| InstallTap["Install .cgSessionEventTap"]
    InstallTap --> Installed{"Tap installed?"}
    Installed -->|"No"| ReportFail["Log tap failure"]
    Installed -->|"Yes"| AcceptEvents["Begin accepting key events"]
    AcceptEvents --> PanelReady["Panel can open when trigger conditions hold"]
```

**Diagram sources**
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L200)
- [Permissions.md](file://docs/en/PERMISSIONS.md)

**Section sources**
- [Permissions.md:1-147](file://docs/en/PERMISSIONS.md#L1-L147)
- [Troubleshooting.md:1-200](file://docs/en/TROUBLESHOOTING.md#L1-L200)

### macOS dictionary and dictionary-services hotkeys competing with the capture key

**Observable symptom.** Pressing the trigger key triggers a built-in Mac action such as search, Spotlight, Mission Control, or dictionary lookup instead of opening Kaname. The panel either does not appear, opens momentarily, or receives an unexpected narrow event.

**Root cause category.** Another binding — usually an enabled macOS system shortcut — wins at the OS level. Kaname reports conflicts but cannot change which side of the collision macOS selects.

**Step-by-step fix.**

1. Open **Settings → Conflicts** and identify a system hotkey claiming the trigger combination.
2. Compare it against the list under **System hotkeys**. macOS does not publish names for all assignments, so the description column can be empty.
3. Change or disable the competing shortcut in **System Settings → Keyboard → Keyboard Shortcuts**. Kaname never edits these bindings.
4. If the row originates from a configuration scanner rather than macOS, note its owner and bind the equivalent in the external tool.
5. Attach the diagnostics archive if the conflict does not match expectations, and check the `systemHotkeys` field in the embedded settings summary.

Cross-reference:
- Conflict semantics and winners are explained in [Troubleshooting.md](file://docs/en/TROUBLESHOOTING.md).
- A detailed Karabiner-style explanation of how another keyboard layer intercepts the key before Kaname exists in [FAQ.md](file://docs/en/FAQ.md).

**Section sources**
- [Troubleshooting.md:1-200](file://docs/en/TROUBLESHOOTING.md#L1-L200)
- [FAQ.md:1-166](file://docs/en/FAQ.md#L1-L166)

### Karabiner reordering steals the modifier

**Observable symptom.** While the panel is open, the trigger key no longer narrows the list. Instead the application behaves as though the user pressed the Karabiner rule's result — often switching input methods or executing a lone command — because Karabiner posted a rewritten event below Kaname's tap.

**Root cause category.** Karabiner sits beneath the session event tap. It rewrites at the driver/virtual-keyboard layer, so Kaname can only see what comes out. A rule on the trigger key fires while the panel is open and replaces the bare modifier with its intended output.

**Step-by-step fix.**

1. Keep **Tell Karabiner when the panel is open** enabled. Kaname writes `kaname_panel=1` while the panel is up and `0` when it closes or quits.
2. Add the `variable_unless` condition to the Karabiner rule that targets the trigger key. Use `variable_unless`, not `variable_if`; the latter would keep the rule on exactly while the panel is open.
3. Save the Karabiner config. It reloads the variable live; neither app needs restarting.
4. Verify from **[Settings → Trigger → Tell Karabiner when the panel is open](file://Kaname/Core/Pure/KarabinerPanelSignal.swift)** that the variable's desired state flips alongside the panel visibility.
5. If the write fails because the CLI is missing, the switch silently becomes inert — check the log and install Karabiner-Elements, or keep the panel open while testing.

Cross-reference: The full JSON shape and decision reasoning are in [FAQ.md](file://docs/en/FAQ.md).

**Section sources**
- [KarabinerPanelSignal.swift:1-40](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L1-L40)
- [FAQ.md:1-166](file://docs/en/FAQ.md#L1-L166)

### Rapid release inside the hold window produces no panel

**Observable symptom.** Holding the trigger key too briefly releases the panel's hold timer before a scan begins. Nothing opens and nothing dramatic is logged.

**Root cause category.** The hold gesture requires the trigger modifier to remain down past the configured delay. Every `flagsChanged` updates the pending modifier set, but the panel decision checks whether the hold threshold has elapsed before starting a scan.

**Step-by-step fix.**

1. Confirm the actual hold delay. The default is 0.5 seconds, adjustable in the trigger section.
2. Confirm the physical side you pressed. `leftCommand`, `rightCommand`, `leftOption`, `rightOption`, and `anyModifier` each map to different key codes; pressing the opposite command side from the default does not activate the hold gesture.
3. Avoid releasing the key before the visual hold indicator settles.
4. If a popup is open, `PopupGate` refuses the panel so the user does not cover the thing they are deciding between. Popups include Dock menus above `CGWindowLevelForKey(.popUpMenuWindow)` and dialogs read from the frontmost app's AX windows.
5. Check `[scan]` for `state=noMenus` versus a successful catalog load. A fast release looks like "nothing happened"; a blocked popup looks like a deliberate refusal.

```mermaid
flowchart TD
    Press(["Modifier key down"]) --> Record["Record held modifier"]
    Record --> HoldCheck{"Held longer than holdDelay?"}
    HoldCheck -->|"No"| Release(["Release passes through normal key path"])
    HoldCheck -->|"Yes"| PopupCheck{"Popup present?"}
    PopupCheck -->|"Yes"| Skip(["Skip panel — user is deciding in another UI"])
    PopupCheck -->|"No"| Scan["Start accessibility catalog scan"]
    Scan --> Open(["Open panel"])
```

**Diagram sources**
- [PendingModifiers.swift:1-41](file://Kaname/Core/Pure/PendingModifiers.swift#L1-L41)
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-89)

**Section sources**
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-89)
- [PendingModifiers.swift:1-41](file://Kaname/Core/Pure/PendingModifiers.swift#L1-41)

### Modifier-only releases while the panel is up

**Observable symptom.** Releasing a modifier while the panel is open does not close the panel unexpectedly, but the title bar's modifier chip may not drop in expected order, or `⌫` may undo an unintended modifier.

**Root cause category.** Modifiers arrive in arbitrary relative order. The stored modifier set is sufficient for matching but does not answer which one arrived last, and a backspace must pop the last tick rather than whichever one sorts last lexicographically.

**Step-by-step fix.**

1. Treat the title bar chips as an ordered latching history. Tapping a modifier twice removes the most recently latched modifier.
2. Use `⌫` to pop the last tick. If no tick is recorded, `popping` returns nil and the key falls through to its other meaning — normally moving up one chord level.
3. Remember that Shift in `held` is deliberately ignored by `effective`. A physically held Shift capitalizes typing and is not treated as an explicit narrowing decision, whereas a clicked Shift is explicit.
4. If chords feel unordered, compare the stored modifier sequence against the physical `flagsChanged` order used for composition. Narrowing reads `held` plus `latched`, but chord assembly uses physical modifiers combined with `latched`.

Cross-reference: The distinction between narrowing and chord-building is part of why latches and held state live together but separate.

**Section sources**
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-45)
- [PendingModifiers.swift:1-41](file://Kaname/Core/Pure/PendingModifiers.swift#L1-41)

### Crashes under global event tapping

**Observable symptom.** The app disappears. The next launch may say the previous session ended unexpectedly. A JSON crash report appears in the crash folder. The unified log contains `[crash]` entries, while the file log may stop writing entirely if disk access fails.

**Root cause category.** A signal or uncaught exception during tap operation, AX inspection, or settings I/O. The reporter must operate from threads that may be inside a fault handler and must not assume the main actor exists.

**Step-by-step fix.**

1. Run `log show --predicate 'subsystem == "com.suliveevil.kaname"'` and filter for `[crash]` and `[exit]`. Clean exits write `clean exit`; unexpected stops point to the crash file.
2. Inspect `~/Library/Application Support/Kaname/crash/` for the latest `kaname-crash-*.json`.
3. Check `~/Library/Application Support/Kaname/logs/session.active`. Its absence on the next launch is how the app distinguishes a genuine crash from force quit or power loss.
4. Attach the exported diagnostics zip. The launcher-side log tail and recent actions are included only if they could be written.
5. If the crash is repeatable and happens within a minute of launch, reproduce it with verbose logging disabled first, because the additional IO can shift timing enough to hide a strict race.

**Section sources**
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-200)
- [Troubleshooting.md:1-200](file://docs/en/TROUBLESHOOTING.md#L1-L200)

## Dependency Analysis

```mermaid
graph LR
    Keyboard["KeyboardMonitor"] --> TapHealth["TapHealth"]
    Keyboard --> TapDiag["TapDiagnostics"]
    Keyboard --> Log["Diag"]
    Log --> LevelFilter["LogLevelFilter"]
    Log --> File["FileLogStore"]
    Log --> Unified["os.Logger"]
    File --> Rotation["LogRotationPolicy"]
    Builder["DiagnosticsReportBuilder"] --> Redactor["DiagnosticsRedactor"]
    Redactor --> Sanitizer["Sanitizer"]
    Exporter["DiagnosticsExporter"] --> Builder
    Exporter --> DeviceInfo["DeviceInfo"]
    Reporter["CrashReporter"] --> ActionRecorder["ActionRecorder"]
```

**Diagram sources**
- [KeyboardMonitor.swift:1-200](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-200)
- [Diag.swift:1-200](file://Kaname/Core/Services/Diag.swift#L1-200)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-85)
- [DiagnosticsExporter.swift:1-200](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-200)
- [FileLogStore.swift:1-200](file://Kaname/Core/Services/FileLogStore.swift#L1-200)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-148)

Key dependency properties:

- `Diag` is nonisolated because the tap thread calls it from its callback. Main-actor hops across the event path would defeat the dedicated-tap optimization.
- `LogLevelFilter` acts before message evaluation, so a debug line costs a comparison instead of string construction when verbose logging is off.
- `FileLogStore.enqueue` is asynchronous even from the main thread; disk I/O never enters the key path.
- `LogRotationPolicy.fileName` encodes only calendar year, month, and day, keeping format decisions out of `DateFormatter` caching.
- `DiagnosticsReportBuilder` takes everything it needs as `Input`; it has no reference to `NSApp`, `EngineState`, stores, or the shared mutable state it did not create.

**Section sources**
- [LogLevelFilter.swift:1-18](file://Kaname/Core/Pure/LogLevelFilter.swift#L1-18)
- [FileLogStore.swift:1-200](file://Kaname/Core/Services/FileLogStore.swift#L1-200)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-148)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-134)

## Performance Considerations

### Keep the event-tap callback cheap

The tap callback is on a dedicated thread, which isolates main-thread stalls. It is not exempt from cost, however. A synchronous log build, repeated AX queries, or repeated network calls inside the callback convert "slow panel" into "stalls in the input stream". Current design choices that matter here:

| Choice | Benefit |
|---|---|
| Dedicated tap run loop | Main-thread stalls do not prevent the callback from running. |
| Published `ComposedSwallowState` | The callback reads a snapshot instead of synchronously touching the main actor. |
| `InputMailbox` | One drain hop per burst instead of one `DispatchQueue.main.async` per event. |
| `Diag.write` with autoclosure | Message computation happens only after level gating. |
| `FileLogStore.enqueue` on a serial queue | Disk serialization is never part of the event path. |

### Debounce settings writes

Settings changes travel through the engine to `Diag.applySettings`, which then toggles `enabled` and `verbose`. Because those flags control whether the entire logging infrastructure allocates and formats messages, frequent rapid changes can produce disproportionate work. The usual debouncing contract is: mutate the setting model once, persist asynchronously, and let the next effective snapshot configure the logger. The conflicts page applies the same discipline to UI redrawing by throttling publishes to once per second while a cross-app scan is filling its results.

### Avoid redundant scans while the panel is open

- Menu scans are cached per app for roughly 20 seconds; changing apps, quitting apps, or changing catalog settings forces refreshes by design.
- `PopupGate` avoids opening over a popup or swallowing a modifier that a popup relies on; it uses CG window layer information for menu popups and AX role/subrole checks for sheets and dialogs.
- `PanelTriggerAudit` evaluates reachability over every item in the catalog rather than only the visible page. Audits must be pure and fast because they simulate routing decisions without performing I/O.
- Cross-app conflict detection loads the disk cache first and rescan only if none is available. During a background scan, main-thread publishes are limited to one per second.

**Section sources**
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-89)
- [PanelTriggerAudit.swift:1-200](file://Kaname/Core/Pure/PanelTriggerAudit.swift#L1-200)
- [ConflictCenter.swift:1-200](file://Kaname/Core/Engine/ConflictCenter.swift#L1-200)
- [Diag.swift:1-200](file://Kaname/Core/Services/Diag.swift#L1-200)
- [FileLogStore.swift:1-200](file://Kaname/Core/Services/FileLogStore.swift#L1-200)

## Troubleshooting Guide

### Fast confirmation order

1. Is the trigger switch actually on? **Modifier gesture** and **Global hotkeys** are independent. Both off is a deliberate pause state.
2. Does **Settings → Permissions** show Accessibility? Without it, the key tap cannot be created.
3. Is the app excluded in **General → Excluded apps**? `UsageStore` and `ShortcutEngine` are not listed there by design.
4. Is the front app password-screened? Secure input hides the panel by design; click into an ordinary window.
5. Is the Status row in **Diagnostics** showing that the listener is active?
6. For Karabiner users, verify the `variable_unless` condition exists and is tested against `kaname_panel`.

### Symptom-to-diagnostic mapping

| Symptom | Where to look | What a positive line means |
|---|---|---|
| No panel at all | `[tap]` | `event tap installed` indicates success; `disabled by the system` means macOS withdrew the tap, and the health layer decides whether to re-arm it. |
| Shortcuts dead after a password screen | `[perm] secure input` | Key events are hidden while secure input is active. This is expected macOS behavior, not a Kaname defect. |
| "It worked yesterday" | `[perm] accessibility` | TCC usually revokes Accessibility when the code signature changes. |
| Empty panel or "built-in" | `[scan]` | Distinguish `state=noMenus` from `state=permissionDenied`, truncated catalogs, and unreadable menu bars caused by fullscreen or auto-hide. |
| Karabiner interference | `[settings]` | A Karabiner variable write failure is logged once, plus the CLI-presence decision. |
| Crash suspicion | `[crash]` plus crash JSON | Includes version, macOS version, model, foreground state, last 30 actions, and the day's log tail. |

### Interpreting TapDiagnostics output

When investigating a frozen or dead tap, start with the `TapDiagnostics` line rather than the surrounding stack trace. Read it as:

1. Which disable attempt was this?
2. Was the process still trusted?
3. Did macOS agree that the tap was enabled?
4. Did the tap survive long enough after enabling for events to reach the callback?
5. Did the health layer choose re-enable or teardown?

If `attempt` stayed at `1` repeatedly, the configured backoff was never consumed — a strong hint that a higher-level bug is causing repeated disables faster than recovery can progress.

**Section sources**
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-57)
- [Troubleshooting.md:1-200](file://docs/en/TROUBLESHOOTING.md#L1-200)

### Producing and interpreting the diagnostics zip

Use the export function under **Settings → General → Diagnostics → Export diagnostics archive…**, or run the app with `KANAME_EXPORT_DIAGNOSTICS` pointing to a destination when the UI itself is suspect.

The archive contains:

| Item | Purpose |
|---|---|
| Structured daily log files | Searchable timeline covering the tap installation path, catalog state, settings changes, and exports. |
| Crash JSON | Version, macOS, model, front state, recent actions, and the relevant log tail. |
| `session-info.json` | Build, uptime, locale, accessibility grants, diagnostics switches, settings summary, and copies errors. |
| Redacted payload | Window titles and settings paths replaced by `~`, with `redactedFields` naming changed values. |

Interpretation priorities:

1. Read `session-info.json` first. If `accessibilityGranted` disagrees with what the user claims, inspect `sanitizerFailedPatterns`; an empty array is the only acceptable value.
2. Confirm `diagnosticsEnabled` and `verboseEnabled` match the user's reproduction steps. Missing context is frequently a logging-setting mismatch, not missing logs.
3. Look for `logLinesDropped` in the manifest. Zero is normal; a nonzero value means the attached log has holes around the reported time.
4. Search `logs/` for `[tap]` and `[scan]`. These categories carry the actual permission, tap-installation, and catalog outcomes.
5. Do not upload the archive publicly unless sensitive content has been reviewed. Only the exporter is involved in bundle creation; no network call is made.

```mermaid
sequenceDiagram
    participant User as "User or CI"
    participant Exporter as "DiagnosticsExporter"
    participant Logs as "Logs folder"
    participant Crash as "Crash folder"
    participant Report as "JSON report"
    participant Zip as "User zip"

    User->>Exporter: export(destination, settings)
    Exporter->>Logs: Copy eligible files
    Exporter->>Crash: Copy crash artifacts
    Exporter->>Report: Assemble DiagnosticsReportBuilder.Input
    Report->>Report: Encode settings if possible
    Report->>Exporter: Pass sanitized payload
    Exporter->>Exporter: Write session-info.json
    Exporter->>Zip: Bundle logs, crash, and manifest
```

**Diagram sources**
- [DiagnosticsExporter.swift:1-200](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-200)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-134)

**Section sources**
- [DiagnosticsExporter.swift:1-200](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-200)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-134)

### Controls affecting output size

| Setting | Effect | Default or constraint |
|---|---|---|
| `Diagnostics → Enable diagnostics` | Enables the entire log sink and crash artifact collection. | Off by default. |
| `Diagnostics → Include verbose detail` | Allows debug and verbose lines. | Off by default; high-frequency success rows otherwise skip the file entirely. |
| Daily retention | Prunes files older than seven days. | Seven days. |
| Total cap | Prunes oldest files beyond the total limit. | 20 MB across all files. |
| Daily cap | A single day's file above the limit degrades to warnings and errors. | 5 MB. |
| Retention failure retry | Prevents repeated open attempts during storage problems. | One attempt per minute. |
| Batch flush interval | Batches up to 32 lines before writing. | 0.2 seconds. |

Important consequences:

- Failures at `I`, `W`, and `E` levels are never suppressed by the verbose switch. A silent log exactly when something fails is worse than noise.
- A daily file exceeding 5 MB stops accepting lower-level lines but continues to retain warning and error lines up to a bounded retry buffer.
- A failed write drops the outstanding batch except retained warnings; repeated failures generate one deduplicated summary line instead of one per batch.
- `droppedLineCount` counts the whole session's losses, so a healthy archive has no `logLinesDropped` entry while a degraded one names the quantity.
- The retention prune never deletes today's file; dropping a file currently being written would orphan the handle rather than stop the writer.
- Future-dated log files age negatively by rule 1 but still count toward the total limit, preventing a misconfigured clock from growing the folder indefinitely.

**Section sources**
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-148)
- [LogLevelFilter.swift:1-18](file://Kaname/Core/Pure/LogLevelFilter.swift#L1-18)
- [FileLogStore.swift:1-200](file://Kaname/Core/Services/FileLogStore.swift#L1-200)

### Diagnosing conflicts that only appear intermittently

Conflicts are computed lazily. Opening the Conflicts page loads the saved scan from disk, and only rescans when no valid cache exists. During a scan:

1. Each app's catalog is loaded independently and appended to a builder.
2. Per-app permission denials increment `failedAppCount`.
3. Findings are published at most once per second while the fill is in progress.
4. Results are cached when the scan completes successfully.
5. A finished failure clears previously cached findings rather than returning stale data.

If the Conflicts tab is slow, check whether `isScanningCrossApp` remains true. If it is permanently true, the background task was cancelled but left the flag unset; that is a lifecycle cleanup issue rather than a genuine conflict. If the page is instantly empty but the user believes a clash exists, force `rescan()` only after clearing the cache, because repeated user clicks can restart the scan unnecessarily.

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> LoadingCached : prepare()
    LoadingCached --> Complete : cache present
    LoadingCached --> Scanning : no cache
    Scanning --> Publishing : catalog item resolved
    Publishing --> Scanning : more apps
    Publishing --> Complete : final state published
    Scanning --> Cancelled : user dismissed page
    Cancelled --> Idle
    Complete --> Idle : settings change or forced rescan
```

**Diagram sources**
- [ConflictCenter.swift:1-200](file://Kaname/Core/Engine/ConflictCenter.swift#L1-200)

**Section sources**
- [ConflictCenter.swift:1-200](file://Kaname/Core/Engine/ConflictCenter.swift#L1-200)

### Known edge cases and their boundaries

| Case | Boundary | Recommendation |
|---|---|---|
| Tap disabled by system but accessibility still believed granted | `trusted` true, `enabled` false | Treat as a stale tap; wait for the recovery window, then teardown on the second disable. |
| Main thread wedged before the tap callback ran | Health counter sees only the disable notification | Let the tap watchdog treat the missed ping as detachment rather than trying to re-enable a dead callback. |
| Rapid successive disables | Backoff index exhausted | Tear down instead of repeating a disabled tap in front of the input stream. |
| Popup open over the front app | PopupGate window-layer check | Refuse the panel, and preserve the modifier if a Dock-style popup requires Option. |
| Chord composed from taps and held modifiers | Pending vs latched state | Narrowing merges effective modifiers; chord building uses physical modifiers with the latched set. |
| Row with no shortcut | PanelTriggerAudit activation path | Green if a clickable element exists; yellow only if the chord route is blocked while activation is fine. |
| Crash with no clean sentinel | Lifecycle sweep | Treat as unexpected exit and assemble the best available fragment and action mirror. |

**Section sources**
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-85)
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-89)
- [PendingModifiers.swift:1-41](file://Kaname/Core/Pure/PendingModifiers.swift#L1-41)
- [LatchedTicks.swift:1-45](file://Kaname/Core/Pure/LatchedTicks.swift#L1-45)
- [PanelTriggerAudit.swift:1-200](file://Kaname/Core/Pure/PanelTriggerAudit.swift#L1-200)
- [CrashReporter.swift:1-200](file://Kaname/Core/Services/CrashReporter.swift#L1-200)

## Conclusion

The trigger subsystem's reliability depends on a simple contract: the event-tap callback observes and enqueues; the panel session interprets; the diagnostics layer records structure without mutating the running engine; and every expensive or I/O step leaves the input path. Most user-facing trigger failures fall into five root causes: denied or mismatched Accessibility permissions, another binding winning the OS-level collision, Karabiner rewriting the trigger key below the session tap, a release occurring before the hold threshold, or a disable cycle the health layer correctly refuses to keep retrialng forever.

When documenting or triaging these, use the observable symptom to select the category, then consult the correct probe:

- Tap presence and ownership → `TapDiagnostics.line` and `[tap]`.
- Grant state and rejection → `[perm]` and **Settings → Permissions**.
- Catalog content → `[scan]` and the `scanState` value in the JSON report.
- External conflict ownership → the Conflicts page and its backed-up `bindings.json`-adjacent cache.
- Final attachment → the exporter's zip plus `session-info.json`, verified for empty `sanitizerFailedPatterns`, non-zero-only `logLinesDropped`, and matching `diagnosticsEnabled`/`verboseEnabled` flags.

## Appendices

### Quick verification table

| Question | Confirmation |
|---|---|
| Is the tap alive? | `[tap] event tap installed` and the Diagnostics Status row reports listening. |
| Is accessibility applied? | Permissions view shows granted, and `hasAccessibility` in the exported report is true. |
| Is Karabiner interfering? | The Karabiner variable write succeeded and the rule contains `variable_unless kaname_panel = 1`. |
| Did the panel fail before scanning? | The hold delay and trigger key match the physical side pressed. |
| Did a macOS shortcut win? | The conflicting system binding appears under **System hotkeys** in the Conflicts page. |
| Should the report be trusted? | `sanitizerFailedPatterns` is empty and `logLinesDropped` is absent or zero. |
| Was the crash recoverable? | A crash JSON file exists and the log contains a corresponding `[crash]` entry. |

[No sources needed since this appendix summarizes sections already cited above]