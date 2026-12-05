# Karabiner Bridge: kaname_panel Variable

<cite>
**Referenced Files in This Document**
- [KarabinerPanelSignal.swift](file://Kaname/Core/Pure/KarabinerPanelSignal.swift)
- [KarabinerBridge.swift](file://Kaname/Core/Services/KarabinerBridge.swift)
- [Diag.swift](file://Kaname/Core/Services/Diag.swift)
- [KarabinerPanelSignalTests.swift](file://Tests/KanameCoreTests/KarabinerPanelSignalTests.swift)
</cite>

## Table of Contents
1. Introduction
2. Project Structure
3. Core Components
4. Architecture Overview
5. Detailed Component Analysis
6. Dependency Analysis
7. Performance Considerations
8. Troubleshooting Guide
9. Conclusion

## Introduction
This document describes the Kaname-to-Karabiner Elements bridge that shares panel visibility through a single Karabiner variable named `kaname_panel`. Its purpose is simple but critical: while Kaname’s panel is open, it tells Karabiner to stop interfering with keys so that user-defined rules can apply exactly as intended.

The documentation covers:
- The exact command Kaname runs: `karabiner_cli --set-variables` with a JSON key/value pair for `kaname_panel`.
- Where `karabiner_cli` is found and how an environment override changes that location.
- Timeout and lifecycle guarantees for every external process invocation.
- How callers publish a desired panel state and what happens when the tool is missing or unresponsive.
- Practical troubleshooting steps and diagnostic evidence.

Because this layer only talks to another executable, the design keeps failure quiet and bounded. A missing or wedged Karabiner should not freeze, block the UI thread, or repeat the same complaint on every panel toggle.

## Project Structure
Two modules participate directly in this protocol:

| Layer | File | Responsibility |
| --- | --- | --- |
| Protocol and payload | [KarabinerPanelSignal.swift](file://Kaname/Core/Pure/KarabinerPanelSignal.swift) | Declares the variable name, encodes the `--set-variables` payload, and computes whether the variable should be 1 right now. |
| Transport and lifecycle | [KarabinerBridge.swift](file://Kaname/Core/Services/KarabinerBridge.swift) | Finds `karabiner_cli`, spawns it once per coalesced state change, enforces the timeout, updates recorded state, and logs first failures. |
| Diagnostics | [Diag.swift](file://Kaname/Core/Services/Diag.swift) | Unified warning/error sink used by the bridge whenever writing the variable fails. |
| Contract tests | [KarabinerPanelSignalTests.swift](file://Tests/KanameCoreTests/KarabinerPanelSignalTests.swift) | Asserts the payload shape, the variable name, and the decision logic for when the variable must be zero. |

```mermaid
graph TB
    Caller["Caller publishes panelIsVisible and isEnabled"]
    Signal["KarabinerPanelSignal<br/>variableName + payload(desiredState)"]
    Bridge["KarabinerBridge<br/>publish / clearAndWait / drain / write"]
    CLI["karabiner_cli<br/>--set-variables {json}"]
    Diag["Diag.warning(.settings,<br/>'Karabiner panel signal not sent: ...')"]

    Caller --> Signal
    Caller --> Bridge
    Bridge --> Signal
    Bridge --> CLI
    Bridge --> Diag
```

**Diagram sources**
- [KarabinerPanelSignal.swift:1-40](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L1-L40)
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)
- [Diag.swift:1-200](file://Kaname/Core/Services/Diag.swift#L1-L200)

**Section sources**
- [KarabinerPanelSignal.swift:1-40](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L1-L40)
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)

## Core Components

### KarabinerPanelSignal
`KarabinerPanelSignal` is the protocol definition rather than a network protocol. It owns three things:

1. The variable name exposed to Karabiner rules.
2. The JSON payload written by `--set-variables`.
3. The boolean decision for whether the variable should hold `1` at this moment.

#### Public surface
| Member | Kind | Meaning |
| --- | --- | --- |
| `KarabinerPanelSignal.variableName` | static constant | The literal string `kaname_panel`. Must remain a plain word because Karabiner matches rule variables literally. |
| `KarabinerPanelSignal.payload(panelIsVisible: Bool) -> String` | static function | Encodes `{ "kaname_panel": value }`, where `value` is `1` if visible, otherwise `0`. |
| `KarabinerPanelSignal.desiredState(panelIsVisible: Bool, isEnabled: Bool) -> Bool` | static function | Returns `true` only when the panel is visible **and** the user-facing setting enabling this signal is also enabled. |

#### Semantics worth keeping explicit
- `panelIsVisible = true` means “the panel is shown.”
- `isEnabled` controls whether Karabiner should listen at all; when disabled, the desired value is always `false`, which becomes the integer `0`.
- If the desired state equals the last known good written value, no further process is spawned.

```mermaid
flowchart TD
    Start(["desiredState(panelIsVisible, isEnabled)"])
    Visible{"panelIsVisible?"}
    Enabled{"isEnabled?"}
    One["Return true"]
    Zero["Return false"]

    Start --> Visible
    Visible -->|No| Zero
    Visible -->|Yes| Enabled
    Enabled -->|Yes| One
    Enabled -->|No| Zero
```

**Diagram sources**
- [KarabinerPanelSignal.swift:32-38](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L32-L38)

**Section sources**
- [KarabinerPanelSignal.swift:1-40](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L1-L40)

### KarabinerBridge
`KarabinerBridge` is the transport. Its contract with callers is intentionally small and resilient:

#### Public surface
| Member | Kind | Return type | Behavior and guarantees |
| --- | --- | --- | --- |
| `KarabinerBridge.defaultCLIPath` | static property | `String` | Resolves the canonical CLI path unless the `KANAME_KARABINER_CLI` environment variable provides a non-empty override. |
| `KarabinerBridge.writeTimeout` | static constant | `TimeInterval` | The maximum time Kaname waits for the child process to exit after starting it. |
| `KarabinerBridge.isInstalled` | static property | `Bool` | `true` only if the resolved CLI exists and is executable at that path. |
| `publish(panelIsVisible:, isEnabled:)` | instance method | none | Computes the desired state, records it, and schedules one background drain. Multiple calls before the drain are coalesced into a single `karabiner_cli` invocation. |
| `clearAndWait()` | instance method | none | Forces the desired state to hidden and synchronously drains once. Used during app shutdown so a final `0` reaches Karabiner before the process ends. |

#### Private behavior
| Member | Kind | Purpose |
| --- | --- | --- |
| `drain()` | private method | Reads the latest desired state, skips if identical to `lastWritten`, checks availability, writes, then updates `lastWritten`. |
| `write(_:)` | private method | Spawns `karabiner_cli`, passes `--set-variables` and the JSON payload, bounds the wait with `writeTimeout`, terminates on timeout, and checks termination status. |
| `reportFailureOnce(_:)` | private method | Emits a single `Diag.warning(.settings, ...)` per process lifetime for any failure category. Subsequent failures are silent. |

#### Process lifecycle
1. `publish` records the newest state and may start a single asynchronous drain.
2. `drain` decides whether the variable actually needs changing.
3. `write` executes the command and returns `true` only if the child exited cleanly within the timeout.
4. On success, `lastWritten` becomes the desired value; on any failure, `lastWritten` stays unchanged so the next attempt retries the correct new value.
5. `clearAndWait` sets the desired value to hidden and waits once on the bridge queue, avoiding a double timeout cost for a wedged child.

```mermaid
sequenceDiagram
    participant Owner as "Panel owner"
    participant Bridge as "KarabinerBridge"
    participant Queue as "Background drain queue"
    participant CLI as "karabiner_cli"
    participant Diag as "Diag"

    Owner->>Bridge: "publish(panelIsVisible, isEnabled)"
    Bridge->>Bridge: "compute desiredState()"
    Bridge->>Queue: "schedule drain()"
    Queue->>Bridge: "drain()"
    Bridge->>Bridge: "compare with lastWritten"
    alt "already equal"
        Bridge-->>Owner: "no command"
    else "executable missing or different"
        Bridge->>CLI: "spawn --set-variables json"
        CLI-->>Bridge: "exit status or timeout"
        alt "exit 0"
            Bridge->>Bridge: "update lastWritten"
        else "timeout or nonzero status"
            Bridge->>Diag: "warning: Karabiner panel signal not sent: ..."
        end
    end
```

**Diagram sources**
- [KarabinerBridge.swift:72-171](file://Kaname/Core/Services/KarabinerBridge.swift#L72-L171)

**Section sources**
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)

### Diagnostic integration
All bridge failures reach diagnostics through `Diag.warning(.settings, ...)`. The message starts with `"Karabiner panel signal not sent:"` followed by the specific reason:

- Missing or nonexecutable CLI at the computed path.
- Failure to launch the process.
- Process did not exit within `writeTimeout`.
- Nonzero termination status from `karabiner_cli`.

The first failure in a process lifetime produces this line; later failures use the already-reported flag and add nothing new. Log level filtering and mirroring come from `Diag`, whose write path guards against blocking the caller by building messages only after a fast enabled check.

**Section sources**
- [KarabinerBridge.swift:147-176](file://Kaname/Core/Services/KarabinerBridge.swift#L147-L176)
- [Diag.swift:60-147](file://Kaname/Core/Services/Diag.swift#L60-L147)

## Architecture Overview
The bridge sits between Kaname’s panel ownership and Karabiner’s rule evaluation.

```mermaid
classDiagram
    class KarabinerPanelSignal {
        <<nonisolated enum>>
        +string variableName
        +payload(panelIsVisible) String
        +desiredState(panelIsVisible, isEnabled) Bool
    }

    class KarabinerBridge {
        -string cliPath
        -bool? lastWritten
        -bool desired
        -bool isDrainScheduled
        -bool hasReportedFailure
        +defaultCLIPath() String
        +writeTimeout() TimeInterval
        +isInstalled() Bool
        +publish(panelIsVisible, isEnabled) void
        +clearAndWait() void
        -drain() void
        -isAvailable() Bool
        -write(value) Bool
        -reportFailureOnce(reason) void
    }

    class Diag {
        <<nonisolated enum>>
        +configure(...)
        +warning(tag, message)
    }

    KarabinerBridge --> KarabinerPanelSignal : "uses variableName and payload"
    KarabinerBridge --> Diag : "logs first failure"
```

**Diagram sources**
- [KarabinerPanelSignal.swift:22-38](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L22-L38)
- [KarabinerBridge.swift:21-176](file://Kaname/Core/Services/KarabinerBridge.swift#L21-L176)
- [Diag.swift:41-147](file://Kaname/Core/Services/Diag.swift#L41-L147)

## Detailed Component Analysis

### Command specification: karabiner_cli --set-variables
Kaname does not call Karabiner’s socket API directly. Instead, it launches a child process:

- Executable path: resolved by `KarabinerBridge.defaultCLIPath`.
- Arguments:
  1. `--set-variables`
  2. A compact JSON object containing one key, the value of `KarabinerPanelSignal.variableName`, and a single integer value.
- JSON value semantics:
  - `1` → the panel is considered visible and Karabiner rules guarded by the `kaname_panel` condition should observe the panel as open.
  - `0` → the panel is hidden. When `isEnabled` is `false`, the desired value is forced to `0` even if the panel is open.

The executable discovery order is:

1. Read `KANAME_KARABINER_CLI` from the current process environment.
2. If present and nonempty, use it.
3. Otherwise use the standard default path under `/Library/Application Support/org.pqrs/Karabiner-Elements/bin/karabiner_cli`.

Note that `isInstalled` performs the same executability check against that resolved path, so feature-aware surfaces can gate themselves consistently with the transport.

**Section sources**
- [KarabinerBridge.swift:22-39](file://Kaname/Core/Services/KarabinerBridge.swift#L22-L39)
- [KarabinerBridge.swift:66-70](file://Kaname/Core/Services/KarabinerBridge.swift#L66-L70)
- [KarabinerPanelSignal.swift:26-33](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L26-L33)

### Timeout and lifecycle guarantees
| Scenario | Observed behavior |
| --- | --- |
| Successful write | Child exits with status `0`; `lastWritten` becomes the desired value. |
| Missing CLI | `isAvailable` is false. `drain` skips the spawn and emits one diagnostic warning. No retry is scheduled until the next `publish` or `clearAndWait`. |
| Launch fails | `process.run()` throws; the bridge logs the diagnostic and returns without mutating state. |
| Child hangs | `finished.wait(timeout: .now() + writeTimeout)` does not succeed. The process is terminated once, and the failure is reported; the method returns `false`. |
| Nonzero exit | Termination status is non-zero; the bridge logs and returns `false`. |
| App shutdown | `clearAndWait()` forces the desired state to hidden and drains synchronously once, ensuring a synchronous final write opportunity before the process terminates. |

Key constraints derived from these rules:

- There is exactly one `write` per `drain`, so coalescing repeated panel toggles prevents multiple expensive external invocations.
- The maximum synchronous wait is `writeTimeout`, which defaults to `0.8` seconds.
- After a timeout, Kaname does not repeatedly wait again on the same queued drain; it reports one failure and lets the next requested state cause another attempt.
- The terminal quit path deliberately avoids “drain twice” behavior, so a wedged CLI costs one bounded timeout rather than two.

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Draining : "publish changes desired state"
    Draining --> Skipped : "lastWritten equals desired"
    Draining --> Available : "CLI file is executable"
    Draining --> SilentSkip : "CLI file not executable"
    Available --> Written : "exit 0 within writeTimeout"
    Available --> Failed : "timeout, launch error, or nonzero status"
    Written --> Idle : "update lastWritten"
    Failed --> Idle : "record one diagnostic warning"
    SilentSkip --> Idle : "do not update lastWritten"
```

**Diagram sources**
- [KarabinerBridge.swift:72-146](file://Kaname/Core/Services/KarabinerBridge.swift#L72-L146)

**Section sources**
- [KarabinerBridge.swift:40-64](file://Kaname/Core/Services/KarabinerBridge.swift#L40-L64)
- [KarabinerBridge.swift:114-176](file://Kaname/Core/Services/KarabinerBridge.swift#L114-L176)

### Observable state and propagation model
`KarabinerPanelSignal` itself is not an event stream or an observable type. It is a pure value contract describing both what Kaname wants to send and whether the sending should occur.

Callers treat it as follows:

1. Compute `KarabinerPanelSignal.desiredState(panelIsVisible, isEnabled)`.
2. Call `KarabinerBridge.publish(...)`.
3. On teardown, call `KarabinerBridge.clearAndWait()`.
4. Observe changes internally through the normal Kaname UI binding; the bridge is fire-and-forget once its own work is scheduled.

There is no public getter for the live variable observed by Karabiner. `lastWritten` is private and represents what Kaname last confirmed, not what Karabiner currently believes. This is intentional: a force quit can leave a stale value, and Kaname cannot inspect it without running the very external tool that may be unavailable. Tests assert that off always means zero, which protects against leaving a stale `1` behind when the feature is disabled.

If Kaname consumers need to render “available,” they should ask `KarabinerBridge.isInstalled`. If they need to retrigger, they must schedule another `publish`; there is no automatic retry loop beyond the next successful request.

**Section sources**
- [KarabinerPanelSignal.swift:22-38](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L22-L38)
- [KarabinerBridge.swift:41-71](file://Kaname/Core/Services/KarabinerBridge.swift#L41-L71)
- [KarabinerPanelSignalTests.swift:15-44](file://Tests/KanameCoreTests/KarabinerPanelSignalTests.swift#L15-L44)

### Testable contract
The test suite confirms the parts of the bridge worth pinning down without spawning real processes:

- `payload(true)` and `payload(false)` are distinct and parse into a dictionary containing `kaname_panel` mapped to either `1` or `0`.
- `variableName` remains exactly `kaname_panel`.
- Only the case where the panel is visible **and** enabled yields true; all other combinations yield false.

These assertions protect hand-written Karabiner rules from silently receiving malformed or misnamed variables.

**Section sources**
- [KarabinerPanelSignalTests.swift:1-61](file://Tests/KanameCoreTests/KarabinerPanelSignalTests.swift#L1-L61)

## Dependency Analysis
Internal coupling centers on one clean boundary: the bridge depends on the signal contract, while diagnostics are reached only through a single static façade.

```mermaid
graph LR
    PanelUI["Panel owner and UI bindings"]
    Signal["KarabinerPanelSignal"]
    Bridge["KarabinerBridge"]
    CLI["karabiner_cli"]
    Diag["Diag"]

    PanelUI --> Bridge
    PanelUI --> Signal
    Bridge --> Signal
    Bridge --> CLI
    Bridge --> Diag
```

**Diagram sources**
- [KarabinerPanelSignal.swift:1-40](file://Kaname/Core/Pure/KarabinerPanelSignal.swift#L1-L40)
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)
- [Diag.swift:1-200](file://Kaname/Core/Services/Diag.swift#L1-L200)

Coupling notes:

- `KarabinerBridge` knows about `KarabinerPanelSignal` exclusively for `variableName` and `payload(...)`. There is no reverse dependency, which keeps the pure layer portable.
- The only mutable shared field relevant to callers is `lastWritten`, owned entirely inside `KarabinerBridge`. Callers should not read or mutate internal bridge state.
- No direct dependency on a particular Karabiner release version appears in this code. Compatibility relies on the CLI accepting the documented `--set-variables` syntax and honoring the `kaname_panel` variable name.
- Because diagnostics degrade gracefully and never throw, logging cannot propagate errors upward to the panel UI thread.

**Section sources**
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)

## Performance Considerations
- Each `publish` schedules at most one drain operation. Repeated toggles coalesce; a busy user cannot cause linearly growing numbers of child processes.
- The drain runs on a dedicated `.utility` quality dispatch queue, so panel drawing and input handling do not block waiting for I/O or a slow external process.
- `drain` short-circuits when the desired value equals `lastWritten`, avoiding redundant process creation entirely.
- The synchronous `clearAndWait` call has one worst-case bound equal to `writeTimeout`, not a second timeout plus an unbounded termination wait.
- All output from `karabiner_cli` is discarded by redirecting standard output and standard error to null devices. This prevents pipe buffering stalls from a blocked reader.
- Timeouts are tight: `writeTimeout` is `0.8` seconds, matching the project’s philosophy that a quit must never be held hostage by another process.

For developers adding work around this bridge:
- Prefer publishing a new state rather than polling the bridge.
- Do not wrap UI work in another `queue.sync` around `publish`, because that defeats the coalescing and async boundary.
- Use `KarabinerBridge.isInstalled` only for UI hints; its result reflects the filesystem check used by the same transport.

## Troubleshooting Guide

### Common failures and their observable outcomes

| Symptom | Likely cause | Evidence in logs or diagnostics | What Kaname does |
| --- | --- | --- | --- |
| Panel narrow behavior does not change when expected | Karabiner Elements is not installed | First diagnostic warns that the CLI was not found at the computed path | Keeps trying quietly on the next publish; does not interrupt the panel |
| Panel works, but rules still trigger | `kaname_panel` never became `1` | Warning includes the payload and the path checked for executability | Leaves `lastWritten` unset so the next change will retry |
| Terminal hang on quit | `karabiner_cli` or Karabiner daemon is wedged | Warning mentions “did not exit within …s” along with the payload | Terminates the child once and returns immediately |
| Command rejected by the OS | Wrong path, permission issue, or incompatible CLI binary | Warning names the reason given by the failed launch | Logs diagnostic and skips updating `lastWritten` |
| Nonzero CLI exit | Version incompatibility or unexpected argument format | Warning includes the numeric termination status and the payload | Treats the write as failed and retries on next requested change |
| Stale `1` after a crash or force quit | External process never returned control | Not reflected in `lastWritten`; no Kaname-side read exists | The next successful write restores the correct value; disabling the switch guarantees a desired state of `0` |

### Diagnosis checklist
1. Confirm the presence of the CLI at the default path, or verify `KANAME_KARABINER_CLI` resolves to an executable.
2. Ensure the file is actually executable. `KarabinerBridge.isInstalled` uses the same check the bridge applies internally.
3. Check the unified log for warnings beginning with `"Karabiner panel signal not sent:"`. The full warning text contains:
   - Whether the path existed.
   - The launch error description, if launching failed.
   - How many seconds elapsed before termination, if a timeout occurred.
   - The complete JSON payload and terminal status when the child exited unsuccessfully.
4. Verify that `karabiner_cli` accepts `--set-variables` and the current payload structure. A version change in Karabiner Elements can introduce compatibility differences without changing Kaname’s code.
5. If the variable appears stale after a crash, disable the bridge option and re-enable it if necessary; `desiredState` guarantees a `0` whenever the feature is off.

### Client-side guidance for Swift consumers
While this repository documents Kaname’s own side of the contract, consumers following the same protocol should structure their code as follows conceptually:

#### Publish a visibility change
- Compute `KarabinerPanelSignal.desiredState(panelIsVisible: isEnabled:)`.
- Call `publish(panelIsVisible:panelIsVisible, isEnabled:isEnabled)`.
- On application termination, call `clearAndWait()` once, instead of scheduling another asynchronous publish.
- Avoid catching exceptions from `publish`; the implementation is designed not to throw and to route all problems into a single warning.

#### Observe current behavior
- There is no synchronous or asynchronous observable of Karabiner’s live variable. Use `KarabinerBridge.isInstalled` to inform the UI whether Kaname expects to reach Karabiner at all.
- Remember that `publish` only requests a change; it does not deliver a completion callback confirming what Karabiner observed. Retries happen implicitly through subsequent publishes.

#### Handle unavailable-tool cases
- Assume the write may have failed and keep the panel usable.
- Do not block the UI thread waiting for diagnostics or confirmation.
- Show informational UI only when a genuinely actionable situation arises — for example, a settings screen telling the user that Karabiner Elements could not be found.
- Attach diagnostics to bug reports so the first recorded `"Karabiner panel signal not sent:"` line identifies the observed outcome: missing CLI, launch failure, timeout duration, termination status, and payload.

**Section sources**
- [KarabinerBridge.swift:41-71](file://Kaname/Core/Services/KarabinerBridge.swift#L41-L71)
- [KarabinerBridge.swift:114-176](file://Kaname/Core/Services/KarabinerBridge.swift#L114-L176)
- [Diag.swift:96-147](file://Kaname/Core/Services/Diag.swift#L96-L147)

## Conclusion
The Kaname–Karabiner Elements bridge is intentionally small and opinionated. `KarabinerPanelSignal` declares the contract: the `kaname_panel` variable and the meaning of `1` versus `0`. `KarabinerBridge` owns everything else: finding `karabiner_cli`, issuing a single coalesced `--set-variables` write, bounding the wait, terminating hung children, recording the last known write, and emitting exactly one diagnostic warning per lifetime.

Its most important promise is reliability, not guaranteed delivery: the panel must remain responsive, quitting must complete, and a missing Karabiner installation must be observable through diagnostics rather than visible as a panel freeze. Callers should publish desired state transitions, avoid synchronous dependencies on the bridge, and rely on `isInstalled` only for UI cues. When something goes wrong, the answer begins with the first `Karabiner panel signal not sent:` warning, which carries the path, error reason, timeout duration, termination status, and payload needed to distinguish a missing tool, an incompatible CLI release, a wedged daemon, and a stale variable left behind by a crash.