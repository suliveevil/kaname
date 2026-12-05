# Karabiner Bridge Protocol

<cite>
**Referenced Files in This Document**
- [KarabinerPanelSignal.swift](file://Kaname/Core/Pure/KarabinerPanelSignal.swift)
- [KarabinerBridge.swift](file://Kaname/Core/Services/KarabinerBridge.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [KarabinerPanelSignalTests.swift](file://Tests/KanameCoreTests/KarabinerPanelSignalTests.swift)
</cite>

## Table of Contents
1. [Introduction](#introduction)
2. [Protocol Summary](#protocol-summary)
3. [Command Format and Exit Behavior](#command-format-and-exit-behavior)
4. [Signal Model](#signal-model)
5. [How Kaname Subscribes and Processes Signals](#how-kaname-subscribes-and-processes-signals)
6. [Timeout and Termination Rules](#timeout-and-termination-rules)
7. [When karabiner_cli Is Missing or Not Executable](#when-karabiner_cli-is-missing-or-not-executable)
8. [Sample Karabiner Rule Configuration](#sample-karabiner-rule-configuration)
9. [Version Compatibility Notes](#version-compatibility-notes)
10. [Failure Modes and Troubleshooting](#failure-modes-and-troubleshooting)
11. [Internal Component Reference](#internal-component-reference)

## Introduction

Kaname coordinates with Karabiner-Elements by writing a single global variable named `kaname_panel`. The value tells Karabiner whether a Kaname panel is currently visible:

| `karame_panel` | Meaning |
|---|---|
| `1` | A panel is on screen and user input should be suppressed. |
| `0` | No panel is on screen; normal key rules must apply again. |

The bridge does not drive visibility itself. It only owns the transport channel that keeps this variable consistent with two inputs:

- Whether a Kaname panel is visible.
- Whether the user has enabled the Kaname-to-Karabiner signal in their app settings.

A hand-written Karabiner rule tests the variable and adjusts its own behavior accordingly. The most common pattern is to suppress the trigger rule while the panel is open so that keystrokes reach the panel instead of being reinterpreted as the trigger shortcut.

This document describes the protocol contract — command format, payload, exit codes, timeout, child termination, missing CLI behavior, and version assumptions — plus how the Swift code inside Kaname participates.

**Section sources**
- [KarabinerPanelSignal.swift:1-40](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L1-L40)

## Protocol Summary

| Aspect | Value or contract |
|---|---|
| Channel name | Karabiner-Elements user variable `kaname_panel`. |
| Writer | Kaname, via a child process running `karabiner_cli`. |
| Reader | Any Karabiner rule evaluated against `variable_unless` or `variable_if`. |
| Payload type | One JSON object containing the variable name and an integer `0` or `1`. |
| Invocation cost | At most one `karabiner_cli` per distinct desired state change. Repeated calls for the same state are coalesced. |
| Default caller path | `/Library/Application Support/org.pqrs/Karabiner-Elements/bin/karabiner_cli`. |
| Test-path override | `KANAME_KARABINER_CLI`, intended only for tests. |
| Command-line argument | `--set-variables` followed by the JSON payload. |
| Expected success exit code | `0`. |
| Timeout | 0.8 seconds per invocation. |
| Child behavior on timeout | `terminate()` is requested. |
| Nonzero exit | Reported once as a warning and treated as a failed write. |
| Missing or non-executable CLI | The bridge reports once and skips the write. |
| First-run guarantee | The first publish always attempts to write because the bridge has not yet observed what the variable currently holds. |

**Section sources**
- [KarabinerBridge.swift:22-42](file://Kaname/Core/Services/KarabinerBridge.swift#L22-L42)
- [KarabinerBridge.swift:75-103](file://Kaname/Core/Services/KarabinerBridge.swift#L75-L103)
- [KarabinerBridge.swift:105-171](file://Kaname/Core/Services/KarabinerBridge.swift#L105-L171)

## Command Format and Exit Behavior

### Command Structure

The bridge executes the CLI with exactly two arguments:

```text
karabiner_cli --set-variables "{\"kaname_panel\":VALUE}"
```

Where `VALUE` is either `1` or `0`. The bridge constructs the JSON through `KarabinerPanelSignal.payload(panelIsVisible:)`:

| Panel state | Desired variable | Produced JSON object |
|---|---|---|
| Visible and signal enabled | `1` | `{ "kaname_panel": 1 }` |
| Visible but signal disabled | `0` | `{ "kaname_panel": 0 }` |
| Hidden and signal enabled | `0` | `{ "kaname_panel": 0 }` |
| Hidden and signal disabled | `0` | `{ "kaname_panel": 0 }` |

The payload is intentionally small and stable. Its only purpose is to match what a hand-written Karabiner rule expects.

### Expected Exit Codes

| Situation | Exit status | Bridge response |
|---|---|---|
| Karabiner daemon accepts the variable | `0` | Write is recorded and future duplicates are skipped until the desired value changes again. |
| Command cannot start | Non-zero | Once-reported failure reason and no change to `lastWritten`. |
| Daemon rejects the variable | Non-zero | Once-reported failure reason and no change to `lastWritten`. |
| Process exits after the timeout | N/A | Child is terminated; write is reported as failed. |
| Variable already equals the desired value | Either | Write is completely skipped. |

### Coalescing Rule

The bridge stores `desired` independently of `lastWritten`. A drain is scheduled immediately, but subsequent calls during the same drain interval do not schedule another background work item. Only when the newly computed desired value differs from `lastWritten` does the bridge actually start `karabiner_cli`.

This design means that opening and closing the panel repeatedly within the drain window costs at most one CLI execution per distinct desired state rather than one per call.

```mermaid
flowchart TD
    Start["publish called"] --> Compute["Compute desired value"]
    Compute --> Schedule{"Drain already scheduled?"}
    Schedule -->|Yes| Return["Return immediately"]
    Schedule -->|No| Mark["Mark drain scheduled"]
    Mark --> Queue["Enqueue drain() on utility queue"]
    Queue --> Compare["Compare desired with lastWritten"]
    Compare --> Equal{"Equal?"}
    Equal -->|Yes| Skip["Skip CLI invocation"]
    Equal -->|No| Available{"CLI executable?"}
    Available -->|No| Report["Report failure once"]
    Available -->|Yes| Spawn["Spawn karabiner_cli"]
    Spawn --> Run{"Exited within timeout?"}
    Run -->|No| Terminate["Call terminate()"]
    Run -->|Yes| Code{"Exit code zero?"}
    Code -->|No| Fail["Report failure once"]
    Code -->|Yes| Update["Update lastWritten"]
    Terminate --> Fail
    Fail --> End["Write failed"]
    Skip --> End
    Update --> End
    Report --> End
```

**Diagram sources**
- [KarabinerBridge.swift:75-103](file://Kaname/Core/Services/KarabinerBridge.swift#L75-L103)
- [KarabinerBridge.swift:105-171](file://Kaname/Core/Services/KarabinerBridge.swift#L105-L171)

**Section sources**
- [KarabinerBridge.swift:75-103](file://Kaname/Core/Services/KarabinerBridge.swift#L75-L103)
- [KarabinerBridge.swift:105-171](file://Kaname/Core/Services/KarabinerBridge.swift#L105-L171)
- [KarabinerPanelSignal.swift:19-25](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L19-L25)

## Signal Model

`KarabinerPanelSignal` models the *meaning* of the message. It deliberately contains no networking or process logic.

### Static Contract

| Member | Type | Purpose |
|---|---|---|
| `variableName` | `String` | Literal Karabiner variable name used by hand-written rules. |
| `payload(panelIsVisible:)` | `String` | Builds the one-variable JSON sent to `--set-variables`. |
| `desiredState(panelIsVisible:isEnabled:)` | `(Bool, Bool) -> Bool` | Computes whether the variable should read `1`. |

The variable name is a plain word without dots or prefixes because Karabiner matches names literally and a hand-written rule can easily misconfigure anything longer than the minimal form.

### Semantic Meaning

| Input pair | Output boolean | Resulting variable | Rationale |
|---|---|---|---|
| Panel visible, switch enabled | `true` | `1` | Tell Karabiner to suppress trigger rules while the user is navigating the panel. |
| Panel visible, switch disabled | `false` | `0` | User opted out of integration; rules must keep running. |
| Panel hidden, switch enabled | `false` | `0` | Nothing is suppressing user input. |
| Panel hidden, switch disabled | `false` | `0` | Same result, different policy. |

An important invariant is that **off always means `0`**. If the switch were turned off while the panel remained visible, leaving `1` behind would keep suppressing the user's Karabiner trigger rule until the next application launch. Tests assert all four combinations rather than only the positive case.

```mermaid
stateDiagram-v2
    [*] --> Unknown
    Unknown --> WritingOne : "panel visible AND switch enabled"
    Unknown --> WritingZero : "any other combination"
    WritingOne --> WrittenOne : "CLI exited with code 0"
    WritingOne --> Failed : "timeout, non-zero exit, or start error"
    WritingZero --> WrittenZero : "CLI exited with code 0"
    WritingZero --> Failed : "timeout, non-zero exit, or start error"
    WrittenOne --> Unknown : "next state change"
    WrittenZero --> Unknown : "next state change"
    Failed --> Unknown : "retry on next desired-state change"
```

**Diagram sources**
- [KarabinerPanelSignal.swift:27-39](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L27-L39)
- [KarabinerBridge.swift:105-127](file://Kaname/Core/Services/KarabinerBridge.swift#L105-L127)

**Section sources**
- [KarabinerPanelSignal.swift:19-39](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L19-L39)
- [KarabinerPanelSignalTests.swift:21-42](file://Tests/KanameCoreTests/KarabinerPanelSignalTests.swift#L21-L42)

## How Kaname Subscribes and Processes Signals

Kaname does not receive live signals from Karabiner. Instead it drives the variable and lets Karabiner read it reactively. `ShortcutEngine` therefore acts as the publisher rather than a subscriber.

### Publishing Entry Point

`signalKarabiner()` reads the current panel visibility and the `karabinerPanelSignalEnabled` setting and forwards them to `KarabinerBridge.publish`. The engine calls this statement from every relevant lifecycle path instead of firing one event per surface. That lets the bridge compare against `lastWritten` and skip redundant work.

The bridge then computes the desired boolean value, marks a single drain task if none exists, and eventually spawns `karabiner_cli` with the matching JSON payload.

### Clear Path on Exit

`clearAndWait()` is the explicit shutdown path. It sets the desired value to `false` and synchronously drains once on the bridge queue. Unlike ordinary publishing, this method does not schedule another drain behind the synchronous one.

That distinction matters: publishing once and awaiting synchronously would create a second queued drain, causing the timeout penalty twice on a wedged CLI. During application teardown, a stuck child should pay the timeout at most once.

### Availability Gate

Before spawning any process, the bridge checks whether its configured CLI path is an executable file. If it is not, the drain returns without starting a child and records one failure reason.

```mermaid
sequenceDiagram
    participant Engine as "ShortcutEngine"
    participant Bridge as "KarabinerBridge"
    participant Queue as "Utility Dispatch Queue"
    participant CLI as "karabiner_cli"
    participant Daemon as "Karabiner Daemon"

    Engine->>Bridge: publish(panelIsVisible, isEnabled)
    Bridge->>Bridge: compute desired boolean
    alt No drain scheduled
        Bridge->>Queue: enqueue drain()
        Note over Bridge: duplicate publishes wait for the same drain
    end

    Queue->>Bridge: drain()
    Bridge->>Bridge: compare desired with lastWritten
    alt Already correct
        Bridge-->>Engine: no operation
    else Value differs
        Bridge->>Bridge: check isExecutable(cliPath)
        alt File present and executable
            Bridge->>CLI: exec "--set-variables" JSON
            CLI->>Daemon: send variable update
            Daemon-->>CLI: accept or reject
            CLI-->>Bridge: exit with status
        else File missing or not executable
            Bridge-->>Engine: record one failure, return
        end

        alt Exit success
            Bridge->>Bridge: set lastWritten = desired
        else Exit failure or timeout
            Bridge->>CLI: terminate() on timeout
            Bridge-->>Engine: report failure once
        end
    end
```

**Diagram sources**
- [ShortcutEngine.swift:43](file://Kaname/Core/Engine/ShortcutEngine.swift#L43)
- [ShortcutEngine.swift:1456-1462](file://Kaname/Core/Engine/ShortcutEngine.swift#L1456-L1462)
- [KarabinerBridge.swift:75-171](file://Kaname/Core/Services/KarabinerBridge.swift#L75-L171)

**Section sources**
- [ShortcutEngine.swift:43](file://Kaname/Core/Engine/ShortcutEngine.swift#L43)
- [ShortcutEngine.swift:1456-1462](file://Kaname/Core/Engine/ShortcutEngine.swift#L1456-L1462)
- [KarabinerBridge.swift:63-103](file://Kaname/Core/Services/KarabinerBridge.swift#L63-L103)

## Timeout and Termination Rules

### Bounded Wait

Every successful spawn waits on the child through a `DispatchSemaphore`. The wait duration is fixed at `writeTimeout`, which is currently `0.8` seconds.

The wait uses `wait(timeout:)`, not a sleep loop. When the child terminates on its own, the semaphore is signaled immediately. The timer is only consulted when the child does not exit promptly.

### Why the Timeout Matters

`karabiner_cli` communicates with Karabiner's local daemon over a Unix socket. If that daemon is wedged or deadlocked, the process can hang indefinitely. Before this became bounded, the termination path had no bound, and queued flush operations could never complete because they were waiting on an asynchronous call that never finished.

### Termination Behavior

If the semaphore times out:

1. The bridge calls `terminate()` on the process.
2. The bridge reports the failure once, including the expected payload.
3. `lastWritten` is not updated.
4. The write is reported as failed.
5. The next meaningful state change will retry.

`terminate()` sends a request. On systems where the child ignores it, there is intentionally no second synchronous wait. Adding one would reintroduce the unbounded wait the comment explicitly avoids.

### Output Handling

Both standard output and standard error are redirected to the null device. Reading stdout through a pipe can block the child when the buffer fills, which would interfere with the timeout. Since nothing consumes the output anyway, discarding it is both simpler and more reliable under the bounded wait.

```mermaid
flowchart TD
    Start["spawn succeeded"] --> Handler["attach terminationHandler"]
    Handler --> Run["run child process"]
    Run --> Wait["wait with writeTimeout"]
    Wait --> Success{"Child returned before timeout?"}
    Success -->|Yes| CheckCode{"exitStatus == 0?"}
    Success -->|No| Stop["process.terminate()"]
    Stop --> Report["report failure once"]
    CheckCode -->|Yes| Commit["update lastWritten"]
    CheckCode -->|No| Report
    Report --> Retry["next desired-state change may retry"]
    Commit --> Idle["bridge stays silent"]
```

**Diagram sources**
- [KarabinerBridge.swift:28-42](file://Kaname/Core/Services/KarabinerBridge.swift#L28-L42)
- [KarabinerBridge.swift:129-171](file://Kaname/Core/Services/KarabinerBridge.swift#L129-L171)

**Section sources**
- [KarabinerBridge.swift:28-42](file://Kaname/Core/Services/KarabinerBridge.swift#L28-L42)
- [KarabinerBridge.swift:129-171](file://Kaname/Core/Services/KarabinerBridge.swift#L129-L171)

## When karabiner_cli Is Missing or Not Executable

There are three distinct failure points:

| Condition | Detection point | Consequence |
|---|---|---|
| CLI binary absent from the known installation path | `isAvailable` | Drain returns early; failure logged once. |
| Present but not executable | `isExecutableFile(atPath:)` | Same as missing. |
| Environment override points to a nonexistent path | `defaultCLIPath` overrides bundled default | The override path is used even if the default path is valid. |

The environment variable `KANAME_KARABINER_CLI` takes precedence over the built-in default path and is documented as a testing mechanism, not a user preference. In tests it can be pointed at a fake CLI whose only job is to simulate a hang so the timeout contract can be verified.

### Default Location

By default Kaname expects the CLI at:

```text
/Library/Application Support/org.pqrs/Karabiner-Elements/bin/karabiner_cli
```

This location is derived from where Karabiner-Elements installs the tool, not from the system `PATH`. The documentation objective asks about the situation when `karabiner_cli` is missing from `PATH`; the implementation is stricter than a plain shell search would be: presence in `PATH` alone does not help Kaname find it unless the override is also configured.

### Presence Probe

`KarabinerBridge.isInstalled` repeats the same executable-file test that `drain()` uses internally. Both depend only on the active `cliPath`, so they agree on availability.

```mermaid
flowchart TD
    Publish["publish(requested state)"] --> Coalesce["coalesce into drain()"]
    Coalesce --> Known{"lastWritten == desired?"}
    Known -->|Yes| Done["return without process I/O"]
    Known -->|No| Exists{"executable at cliPath?"}
    Exists -->|No| LogOnce["log Karabiner panel signal not sent"]
    Exists -->|Yes| Exec["exec karabiner_cli"]
    Exec --> Success{"exit 0 within timeout?"}
    Success -->|No| Terminate["terminate and log once"]
    Success -->|Yes| Save["save lastWritten"]
```

**Diagram sources**
- [KarabinerBridge.swift:44-62](file://Kaname/Core/Services/KarabinerBridge.swift#L44-L62)
- [KarabinerBridge.swift:105-127](file://Kaname/Core/Services/KarabinerBridge.swift#L105-L127)

**Section sources**
- [KarabinerBridge.swift:44-62](file://Kaname/Core/Services/KarabinerBridge.swift#L44-L62)
- [KarabinerBridge.swift:105-127](file://Kaname/Core/Services/KarabinerBridge.swift#L105-L127)
- [KarabinerBridge.swift:129-171](file://Kaname/Core/Services/KarabinerBridge.swift#L129-L171)

## Sample Karabiner Rule Configuration

To consume the bridge variable, a Karabiner rule should guard itself on `kaname_panel`. The typical goal is to stop a trigger rule from interfering with panel navigation while the panel is up.

The essential pieces are:

1. A unique device or condition grouping so the rule does not affect unrelated keys.
2. A trigger such as a lone modifier press.
3. A `to_if_alone` action that produces the shortcut the user selected.
4. A `conditions` array containing a literal match on `type`, `name`, and `value`.

For example, the rule family should contain something equivalent to:

```json
{
  "description": "Open Kaname with left_command when no Kaname panel is visible",
  "manipulators": [
    {
      "type": "modifier_variant",
      "from": {
        "key_code": "left_command",
        "modifiers": { "optional": ["any"] }
      },
      "to_if_alone": [
        { "key_code": "f5" }
      ],
      "conditions": [
        {
          "type": "variable_unless",
          "name": "kaname_panel",
          "value": 1
        }
      ]
    }
  ]
}
```

### Key Points About This Example

| Requirement | Reason |
|---|---|
| `"name": "kaname_panel"` | Exactly the value of `KarabinerPanelSignal.variableName`. |
| `"value": 1` | Matches the on-panel state produced by `payload(panelIsVisible:)`. |
| `"type": "variable_unless"` | Keeps the rule active only when the variable is *not* `1`. |
| Plain string variable name | Avoids dotted or prefixed variants that a copied rule could misread. |

Alternatively, users can build the inverse logic using `"type": "variable_if"` combined with `value: 0`. Both approaches rely on the exact variable name and the `0`/`1` semantics described earlier.

### Version-Specific Guidance

The repository documents Karabiner-Elements rule schemas and release notes separately from this protocol. The variable name and `0`/`1` values here are part of Kaname's own compatibility surface, while Karabiner's parser behavior belongs to Karabiner-Elements versions.

Always confirm that:

- The installed Karabiner-Elements version still supports `variable_unless` and `variable_if` with `value`.
- Rule schema version migration did not rename or drop variable conditions.
- The rule is placed where it applies to the intended devices and modifiers.

**Section sources**
- [KarabinerPanelSignal.swift:21-25](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L21-L25)
- [KarabinerPanelSignalTests.swift:13-36](file://Tests/KanameCoreTests/KarabinerPanelSignalTests.swift#L13-L36)

## Version Compatibility Notes

| Concern | Contract |
|---|---|
| Variable name | Fixed to `kaname_panel`. A breaking change here would invalidate every hand-written rule. |
| Integer values | Restricted to `0` and `1`. |
| CLI command line | Exactly `--set-variables` followed by one JSON object. |
| Installation path | The hard-coded Karabiner-Elements support directory, unless overridden for tests. |
| Switch persistence | Enabled by default for older settings files without the field, so existing users keep control unless they opt out. |
| Runtime probe | Deterministic based on the executable flag; no parsing of configuration. |

Because a Karabiner rule copies the variable name verbatim, Kaname treats the name as part of a public contract. The unit test asserts that `variableName` remains a bare lowercase identifier rather than allowing accidental prefixing or dot-separated forms.

Settings round-trip tests additionally confirm that disabling the signal is persisted correctly across save and reload, so the user's choice does not silently revert to the default on the next launch.

**Section sources**
- [KarabinerPanelSignalTests.swift:13-61](file://Tests/KanameCoreTests/KarabinerPanelSignalTests.swift#L13-L61)
- [KarabinerBridge.swift:44-62](file://Kaname/Core/Services/KarabinerBridge.swift#L44-L62)

## Failure Modes and Troubleshooting

### Bridge Times Out Because the Shell Command Hangs

This is the primary runtime hazard. `karabiner_cli` talks to a local daemon and can remain blocked if that daemon becomes unresponsive.

| Symptom | Likely cause | Resolution |
|---|---|---|
| Panel opens, but trigger shortcuts still arrive | Karabiner CLI did not set `kaname_panel` to `1`. | Restart Karabiner-Elements and verify `karabiner_cli` starts cleanly. |
| Trigger is permanently suppressed after quitting Kaname | `lastWritten` may still hold `true` from a prior run and `clearAndWait()` did not finish. | Restart Kaname so it can issue a final `0` on the main exit path. |
| Bridge logs a warning about failing to exit | CLI did not terminate within `0.8` seconds. | Restart Karabiner-Elements; avoid launching Kaname before the Karabiner daemon is fully initialized. |
| Bridge logs a non-zero status | The CLI rejected the variable or encountered an internal error. | Inspect the first occurrence of the warning and ensure Karabiner-Elements is running with a usable profile. |
| Bridge logs that `karabiner_cli` was not found | CLI path does not exist or lacks the executable bit. | Verify the installation or use the appropriate Karabiner-Elements package. |
| Bridge logs a spawn error | The executable could not be interpreted by macOS, for example due to signature issues. | Reinstall Karabiner-Elements and inspect the exact localized error text. |

### Important Behavior Differences Between Success Paths

The bridge tracks three independent concerns:

1. **Desired state** — what the panel currently asks for.
2. **Last written value** — the value believed to have reached Karabiner successfully.
3. **Availability** — whether the CLI can be started at all.

A failed write never updates `lastWritten`. Consequently, if a write fails repeatedly, the next legitimate state change will attempt again rather than assuming the variable is already correct. A stale UI state or crash can leave the bridge believing one value while Karabiner holds another; the bridge cannot observe the remote variable, so the next state transition serves as the implicit reconciliation point.

### Diagnostics Shape

Failures are intentionally quiet:

- Every distinct failure reason is recorded at most once.
- Repeated toggles while unavailable do not flood logs.
- The initial warning includes enough context to identify both the failed payload and the underlying reason.
- After the first failure, the bridge continues participating normally on subsequent transitions.

This is deliberate. The panel workflow must not stall or pop alerts simply because a third-party CLI is temporarily busy or absent. The failure becomes actionable when a user observes panel behavior deviating from expectations, not while typing inside the panel.

```mermaid
stateDiagram-v2
    [*] --> Silent
    Silent --> Draining : "desired != lastWritten"
    Draining --> Available : "CLI executable"
    Draining --> Silent : "already correct"
    Available --> WroteOne : "exit 0 and desired is true"
    Available --> WroteZero : "exit 0 and desired is false"
    Available --> Silent : "non-zero exit"
    Available --> Silent : "startup failure"
    WroteOne --> Silent
    WroteZero --> Silent
    Silent --> Draining : "next changed state"
```

**Diagram sources**
- [KarabinerBridge.swift:105-171](file://Kaname/Core/Services/KarabinerBridge.swift#L105-L171)

**Section sources**
- [KarabinerBridge.swift:28-42](file://Kaname/Core/Services/KarabinerBridge.swift#L28-L42)
- [KarabinerBridge.swift:129-171](file://Kaname/Core/Services/KarabinerBridge.swift#L129-L171)

## Internal Component Reference

### Class Relationships

```mermaid
classDiagram
    class KarabinerPanelSignal {
        +static string variableName
        +static payload(panelIsVisible) string
        +static desiredState(panelIsVisible, isEnabled) bool
    }

    class KarabinerBridge {
        +static string defaultCLIPath
        +static double writeTimeout
        +static bool isInstalled
        +publish(panelIsVisible, isEnabled) void
        +clearAndWait() void
        -drain() void
        -isAvailable bool
        -write(value) bool
        -reportFailureOnce(reason) void
        -desired bool
        -lastWritten bool?
        -isDrainScheduled bool
        -hasReportedFailure bool
    }

    class ShortcutEngine {
        -karabiner KarabinerBridge
        -signalKarabiner() void
    }

    ShortcutEngine --> KarabinerBridge : "creates and publishes"
    KarabinerBridge --> KarabinerPanelSignal : "consumes"
```

**Diagram sources**
- [KarabinerPanelSignal.swift:19-39](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L19-L39)
- [KarabinerBridge.swift:44-171](file://Kaname/Core/Services/KarabinerBridge.swift#L44-L171)
- [ShortcutEngine.swift:43](file://Kaname/Core/Engine/ShortcutEngine.swift#L43)
- [ShortcutEngine.swift:1456-1462](file://Kaname/Core/Engine/ShortcutEngine.swift#L1456-L1462)

### Module Responsibilities

| Component | Responsibility | Boundary |
|---|---|---|
| `KarabinerPanelSignal` | Defines the variable name, payload shape, and desired-value decision. | Pure and UI-free; only data and decision logic. |
| `KarabinerBridge` | Coordinates process execution, timeout, coalescing, and failure reporting. | External transport; must not interrupt UI rendering. |
| `ShortcutEngine` | Supplies the authoritative panel-visible and switch-enabled state. | Publisher; aggregates multiple lifecycle paths into one signal call. |
| Tests | Validate payload shape, the plain-word variable name, all four desired-state combinations, and settings round-trip behavior. | Do not instantiate the full bridge process loop. |

### Recommended Verification Checklist

Before deploying a new Karabiner rule or modifying the protocol:

1. Confirm the rule uses `"kaname_panel"` exactly.
2. Confirm the rule tests for `1` while expecting `0` when the panel is closed.
3. Launch Karabiner-Elements before launching Kaname when diagnosing hangs.
4. Verify the bridge warning appears only once per application lifetime for a given failure reason.
5. Ensure turning off the switch produces a `0` even if the panel is still visible.
6. Confirm that saving and reloading settings preserves the switch position.
7. Check the non-zero exit path independently of the timeout path.
8. For reproduction-only cases, configure `KANAME_KARABINER_CLI` rather than editing the application default path.

**Section sources**
- [KarabinerPanelSignalTests.swift:13-61](file://Tests/KanameCoreTests/KarabinerPanelSignalTests.swift#L13-L61)
- [KarabinerBridge.swift:44-171](file://Kaname/Core/Services/KarabinerBridge.swift#L44-L171)
- [ShortcutEngine.swift:1456-1462](file://Kaname/Core/Engine/ShortcutEngine.swift#L1456-L1462)