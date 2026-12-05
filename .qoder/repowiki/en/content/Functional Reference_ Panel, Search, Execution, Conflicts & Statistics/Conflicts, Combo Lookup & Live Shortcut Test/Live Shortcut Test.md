# Live Shortcut Test

<cite>
**Referenced Files in This Document**
- [LiveTestCoordinator.swift](file://Kaname/Core/Engine/LiveTestCoordinator.swift)
- [ShortcutTester.swift](file://Kaname/Core/Input/ShortcutTester.swift)
- [ShortcutTestSession.swift](file://Kaname/Core/Pure/ShortcutTestSession.swift)
- [LiveTestVerdict.swift](file://Kaname/Core/Pure/LiveTestVerdict.swift)
- [TapHealth.swift](file://Kaname/Core/Pure/TapHealth.swift)
- [TapDiagnostics.swift](file://Kaname/Core/Pure/TapDiagnostics.swift)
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
The live shortcut test feature answers the question that configuration-only analysis cannot: does pressing a chord actually do what the user expects, right now? It installs two passive event taps around the macOS input chain, waits for one key press, records whether the tap survived to its end and whether anything came to the foreground, and then renders a plain-language verdict against the known bindings. Because it observes real system behavior rather than inferring it from scan data, it is designed as the trusted complement to static conflict analysis — and explicitly acknowledges what it cannot prove.

## Project Structure
The live test spans three responsibilities:

| Responsibility | Owner | Notes |
|---|---|---|
| UI orchestration and polling | `LiveTestCoordinator` | Keeps only the published state reference and polls `ShortcutTester`. |
| Event-tap lifecycle | `ShortcutTester` | Installs two listen-only taps, handles macOS disabling, and runs timeouts. |
| State machine and interpretation | `ShortcutTestSession` | Decides when events count and produces the observation. |
| Verdict decision | `LiveTestVerdict` | Converts an observation into confirmed, informative, or inconclusive output. |
| Tap failure recovery accounting | `TapHealth` | Tracks disable/re-enable attempts and decides when a tap is unrevivable. |
| User-facing diagnostic text | `TapDiagnostics` | Formats attempt history and recovery decision for logs and diagnostics. |

```mermaid
graph TB
    Coordinator["LiveTestCoordinator"]
    Tester["ShortcutTester"]
    Session["ShortcutTestSession"]
    Verdict["LiveTestVerdict"]
    Health["TapHealth"]
    Diagnostics["TapDiagnostics"]

    Coordinator --> Tester
    Coordinator --> Verdict
    Tester --> Session
    Session --> Verdict
    Tester --> Diagnostics
    Tester --> Health
```

**Diagram sources**
- [LiveTestCoordinator.swift:1-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L1-L77)
- [ShortcutTester.swift:1-345](file://Kaname/Core/Input/ShortcutTester.swift#L1-L345)
- [ShortcutTestSession.swift:1-211](file://Kaname/Core/Pure/ShortcutTestSession.swift#L1-L211)
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)

**Section sources**
- [LiveTestCoordinator.swift:1-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L1-L77)
- [ShortcutTester.swift:1-345](file://Kaname/Core/Input/ShortcutTester.swift#L1-L345)
- [ShortcutTestSession.swift:1-211](file://Kaname/Core/Pure/ShortcutTestSession.swift#L1-L211)
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)

## Core Components

### LiveTestCoordinator
`LiveTestCoordinator` is the only main-actor surface used by the engine to run a test. Its role is deliberate and narrow:

- Dismiss any previous panel before starting.
- Forward the target chord to `ShortcutTester`.
- Keep a single reference to the tester’s published state.
- Reconcile state changes through `startCountdown`, which sleeps 500 ms repeatedly and copies newer state across instead of relying on callbacks.
- Resolve the verdict through `verdict(for:)`, combining catalog items, external bindings, and an owner-name lookup.

The coordinator never holds tap objects, run-loop sources, timers, or activation observers. It owns session ownership through the current `state.liveTestState`, but delegates all timing and cancellation to `ShortcutTester`. Cancellation simply forwards to the tester, which tears down its own countdown, settlement task, workspace observer, and taps.

This design makes the test deterministic with respect to its inputs: the pure session can be unit-tested without AppKit, while the coordinator only binds platform services to that decision layer.

**Section sources**
- [LiveTestCoordinator.swift:1-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L1-L77)

### ShortcutTester
`ShortcutTester` owns the operating-system half of a test:

1. `start(for:)` resets state, creates the head and tail event taps, notifies listeners, steps the app aside, begins the countdown, and reports listening through diagnostics.
2. Two `listenOnly` taps are installed at `headInsertEventTap` and `tailAppendEventTap`, each draining through a Common Mode main-run-loop source. Returning the original event makes both taps read-only during measurement.
3. The head callback filters autorepeat events, resolves the key token, rebuilds the chord from modifiers, and routes modifier chords into the session. A bare key is ignored because it cannot act as a Kaname shortcut.
4. Both taps call back through `MainActor.assumeIsolated`, so they update `ShortcutTestSession` directly.
5. Timeouts come from `startCountdown`, which ticks remaining seconds, calls `settle()` when the window expires, and cancels its own work if the session finishes first.
6. When a press arrives at the head, the countdown is cancelled and replaced by a settle task that waits `settleNanoseconds`. That window allows the tail tap to observe survival and lets an application activate.
7. If macOS disables a tap due to timeout or user input, `reenableTaps()` retries once. On a second disable the taps are removed and the normal timeout completes the test.
8. `cancel()` removes every resource and returns the process to its previous frontmost application.

The class deliberately keeps timing and mutable machine state together with the tap infrastructure, because the OS callback contract requires them. Interpretation remains in `ShortcutTestSession`.

**Section sources**
- [ShortcutTester.swift:1-345](file://Kaname/Core/Input/ShortcutTester.swift#L1-L345)

### ShortcutTestSession
`ShortcutTestSession` is the transient record of one attempt. It tracks:

- `testedChord`: the chord the listener belongs to.
- `expectedChord`: the combo still being listened for.
- `pendingPress`: the candidate event, including chord, frontmost app, survival status, and any later activation.
- `earlyTail`: a tail sighting buffered until the matching head event.
- `state`: `idle`, `unavailable`, `listening(secondsRemaining:)`, or `finished(observation?)`.

Key transitions:

| Trigger | Behavior |
|---|---|
| `begin(chord:permissionGranted:)` | Stores the tested chord, clears pending state, reports unavailable without accessibility, otherwise starts `listening`. |
| `keyAtHead(...)` | Requires a modifier chord, no existing press, and pairs with an early tail within `tailPairingNanoseconds`. |
| `keyAtTail(...)` | Records survival if the chord matches a pending press; otherwise buffers for the next head sighting. |
| `appActivated(...)` | Ignores activations before the press, identical bundles, or the app already frontmost. |
| `tick(remaining:)` | Finishes without an observation when the counter reaches zero. |
| `settle()` | Turns the best available press into `LiveTestObservation`. |
| `verdict(for:items:ownerNameForBundleID:)` | Produces `LiveTestVerdict` only when the finished test and expected chord match. |

Because the session exposes a public state value and mutating entry points, it can be exercised fully without real keyboard input.

**Section sources**
- [ShortcutTestSession.swift:1-211](file://Kaname/Core/Pure/ShortcutTestSession.swift#L1-L211)

### LiveTestVerdict
`LiveTestVerdict` converts one observation into user-facing meaning:

- **Confirmed**: exactly one swallowing candidate, or an app reached through activation.
- **Informative**: multiple swallowing candidates, a non-focusing activation, an unregistered responder, or a rewrite.
- **Inconclusive**: nothing seen, or the key survived every event tap with no visible action.

Decision order inside the evaluator is important:

1. No observation → `nothingSeen`.
2. Chord mismatch → `rewritten(expected, observed)`.
3. Head did not reach the tail → `swallowedByTap(candidates:)`.
4. Something activated → match to a catalog item, preferring the earliest hook, producing `reachedApp`; otherwise `unregisteredApp`.
5. Nothing activated → try the app already frontmost as a menu shortcut; otherwise `survivedUnclaimed(ruledOut:)`.

The verifier uses the cache key, not string form, so ordering differences in modifiers or layout do not create spurious rewrites. Only `.reachedApp` produces `confirmedItemID`, allowing one row to be marked confidently.

**Section sources**
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)

### TapHealth and TapDiagnostics
These types model how the framework reacts when macOS disables a live test tap.

- `TapHealth.recordDisable(trusted:now:)` increments a disable counter, applies `backoff`, and either requests one re-enable or gives up. Access loss ends recovery immediately.
- `TapHealth.recoveryWindow` treats events arriving too soon as continuation of a stalled stream, not proof that the tap callback runs.
- `TapHealth.reset()` clears history after a successful new installation.
- `TapDiagnostics` formats the trigger, attempt number, trust view, system enabled view, service duration, and recovery decision.

A stable freeze usually appears as repeated disable attempts never reaching the backoff budget, whereas an isolated hiccup recovers through the single permitted re-enable.

**Section sources**
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)

## Architecture Overview
The end-to-end flow separates coordination, platform service, machine logic, and presentation decisions.

```mermaid
sequenceDiagram
    participant UI as "UI Caller"
    participant Coordinator as "LiveTestCoordinator"
    participant Tester as "ShortcutTester"
    participant System as "macOS Event Tap"
    participant Session as "ShortcutTestSession"
    participant Verdict as "LiveTestVerdict"

    UI->>Coordinator: start(for chord)
    Coordinator->>Tester: start(for chord)
    Tester->>System: install head and tail listen-only taps
    Tester->>Session: begin(chord, permissionGranted)
    Session-->>Tester: .listening
    Note over Tester,System: Listen window counts down
    System-->>Tester: keyDown at head
    Tester->>Session: keyAtHead(chord, hasModifier, frontmost)
    System-->>Tester: keyDown at tail (if passed chain)
    Tester->>Session: keyAtTail(chord)
    Tester->>Session: settle()
    UI->>Coordinator: poll state
    Coordinator->>Tester: state
    UI->>Coordinator: verdict(for chord)
    Coordinator->>Tester: verdict(...)
    Tester->>Session: verdict(...)
    Session->>Verdict: evaluate(observation, items, lookup)
    Verdict-->>Coordinator: LiveTestVerdict
    UI->>Coordinator: dismiss / cancel
    Coordinator->>Tester: cancel()
    Tester->>System: remove taps
    Tester->>Session: cancel()
```

**Diagram sources**
- [LiveTestCoordinator.swift:45-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L45-L77)
- [ShortcutTester.swift:85-210](file://Kaname/Core/Input/ShortcutTester.swift#L85-L210)
- [ShortcutTestSession.swift:105-200](file://Kaname/Core/Pure/ShortcutTestSession.swift#L105-L200)
- [LiveTestVerdict.swift:80-160](file://Kaname/Core/Pure/LiveTestVerdict.swift#L80-L160)

## Detailed Component Analysis

### Coordinator ownership of session lifecycle
`LiveTestCoordinator.start(for:)` performs the entry transition:

1. Dismiss stale panel content.
2. Ask `ShortcutTester` to install taps and open the session.
3. Publish the initial state so the UI shows a countdown instead of a blank test area.

`cancel()` propagates cancellation through the tester, ensuring the countdown, settlement task, activation observer, and both event taps are released. No orphaned tap survives a cancelled test.

The coordinator also drives UI reconciliation. Every polling loop reads `tester.state` and assigns `state.liveTestState = ...` only when the value changed. This avoids unnecessary view updates while preserving the fact that polling is the coordinator’s only background-like responsibility under Main Actor constraints.

**Section sources**
- [LiveTestCoordinator.swift:45-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L45-L77)

### How the two listen-only taps cooperate
A single tap cannot answer whether another tool claimed a key. The implementation therefore installs:

- A head tap at the beginning of the chain.
- A tail tap at the end of the chain.

If the head sees the chord but the tail does not, something between the two consumed the event. Both taps return the original event, so they add no latency and cannot change behavior mid-test. Autorelease and repeat key-down events are filtered before the chord is reconstructed.

```mermaid
flowchart TD
    Start(["Key Down Arrives"]) --> Head["Head Tap Sees Event"]
    Head --> Pass{"Autorepeat<br/>or No Token?"}
    Pass -->|Yes| Return1["Return Original Event"]
    Pass -->|No| Build["Rebuild KeyChord From Modifiers"]
    Build --> Modifier{"Has Modifier?"}
    Modifier -->|No| Return2["Return Original Event"]
    Modifier -->|Yes| SessionHead["ShortcutTestSession.keyAtHead"]
    Tail["Tail Tap Sees Event"] --> TailCheck{"Matches Pending Press?"}
    TailCheck -->|No| Buffer["Buffer Early Tail"]
    TailCheck -->|Yes| SetReached["Mark Reached Tail"]
    Timer["Listen Window Tick"] --> FinishNil["Finish Without Observation"]
    Settle["Settle Window Closes"] --> Observe["Create LiveTestObservation"]
```

**Diagram sources**
- [ShortcutTester.swift:230-345](file://Kaname/Core/Input/ShortcutTester.swift#L230-L345)
- [ShortcutTestSession.swift:120-175](file://Kaname/Core/Pure/ShortcutTestSession.swift#L120-L175)

### Verdict evaluation path
The evaluator follows a strict precedence:

1. **No observation** → `nothingSeen`.
2. **Observed chord differs** → `rewritten`.
3. **Tail was never reached** → `swallowedByTap` with event-tap-layer candidates.
4. **Activation occurred** → prefer matching binding, using the earliest-scanning layer among equal matches; otherwise `unregisteredApp`.
5. **Front app unchanged** → treat the frontmost app as a potential menu shortcut target.
6. **Nothing matched** → `survivedUnclaimed` listing tools ruled out.

Edge cases worth noting:

- A tapped command whose effective bundle does not match the expected chord becomes `rewritten`, not `swallowedByTap` and not `reachedApp`.
- A tap swallowed by a different listener outside the scanned event-tap layer cannot name that listener; the result remains swallow-focused even though the actual cause may be a macOS global shortcut.
- A silent activation belonging to an unregistered app yields `unregisteredApp`, not `nothingSeen`.
- A menu-item shortcut may never bring a window to the front; the evaluator falls back to the frontmost app observed at the time of the key.
- An activation that predates the press, originates from the same bundle, or duplicates the currently frontmost app is ignored.

#### Confirmed-but-not-executed guidance
`confirmedItemID` is present only for `reachedApp`. Rows carrying that identifier should guide the user toward the conflict tab when the binding is unexpected, since the live test proves the event arrived at a real owner even if the action did not complete as desired.

**Section sources**
- [LiveTestVerdict.swift:80-160](file://Kaname/Core/Pure/LiveTestVerdict.swift#L80-L160)
- [LiveTestVerdict.swift:160-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L160-L269)

### Complete walk-through of one test
The following sequence assumes the user presses the chord within the listen window and that the event-tap subsystem is healthy.

| Step | System state | Observable consequence |
|---|---|---|
| 1 | Coordinator asks tester to start | Panel is dismissed; taps are installed; session enters `listening`. |
| 2 | Countdown begins | UI shows `15` seconds and decreases. |
| 3 | User presses the chord | Head observer receives the modified key. |
| 4 | Head handler checks validity | Autorepeats and bare keys are rejected. |
| 5 | Head observes a valid chord | A pending press opens the settle window. |
| 6 | Tail observer may run | Survival is recorded if the chord passes all listeners. |
| 7 | App activates | Activation is captured if it follows the press and differs from the prior frontmost app. |
| 8 | Settle window closes | Observation becomes the test result. |
| 9 | Verdict evaluation | Observer data plus catalog produce the final verdict. |
| 10 | User dismisses | Taps, tasks, and workspace observation are torn down. |
| 11 | Result stays available | `LiveTestCoordinator.verdict(for:)` returns the verdict for the tested chord. |
| 12 | New test starts | Prior state is reset and the cycle repeats. |

If no press occurs, step 5 is skipped; the countdown reaches zero and finishes with a `nil` observation. The resulting verdict is `nothingSeen`, which is `inconclusive`.

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Listening : "begin"
    Listening --> Listening : "tick"
    Listening --> Finished : "press observed<br/>then settle"
    Listening --> Finished : "window expired"
    Finished --> Idle : "cancel or new test"
```

**Diagram sources**
- [ShortcutTestSession.swift:38-120](file://Kaname/Core/Pure/ShortcutTestSession.swift#L38-L120)
- [ShortcutTester.swift:120-210](file://Kaname/Core/Input/ShortcutTester.swift#L120-L210)

## Dependency Analysis
The components form a layered pipeline with one important reverse dependency: evaluation needs both an observation and binding metadata.

```mermaid
graph LR
    BindingItem["BindingItem<br/>catalog + external bindings"]
    EngineState["EngineState"]
    Coordinator["LiveTestCoordinator"]
    Tester["ShortcutTester"]
    Session["ShortcutTestSession"]
    Observation["LiveTestObservation"]
    Verdict["LiveTestVerdict"]
    Health["TapHealth"]
    Diagnostics["TapDiagnostics"]

    BindingItem --> Verdict
    EngineState --> Coordinator
    Coordinator --> Tester
    Coordinator --> Verdict
    Tester --> Session
    Tester --> Health
    Tester --> Diagnostics
    Session --> Observation
    Observation --> Verdict
```

**Diagram sources**
- [LiveTestCoordinator.swift:45-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L45-L77)
- [ShortcutTester.swift:1-345](file://Kaname/Core/Input/ShortcutTester.swift#L1-L345)
- [ShortcutTestSession.swift:1-211](file://Kaname/Core/Pure/ShortcutTestSession.swift#L1-L211)
- [LiveTestVerdict.swift:1-269](file://Kaname/Core/Pure/LiveTestVerdict.swift#L1-L269)
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)

There is no direct coupling from `LiveTestVerdict` to SwiftUI or AppKit, so its tone, headline, summary, and argument rules can be validated without the UI. Coordination couples the coordinator to the current engine state, and resolution requires fresh bindings every time because the catalog can change between start and verdict queries.

**Section sources**
- [LiveTestCoordinator.swift:45-77](file://Kaname/Core/Engine/LiveTestCoordinator.swift#L45-L77)
- [ShortcutTestSession.swift:175-211](file://Kaname/Core/Pure/ShortcutTestSession.swift#L175-L211)

## Performance Considerations
- Polling interval is fixed at 500 ms. View updates occur only on state changes, minimizing redraw cost.
- The listen window is 15 seconds, and the settle window is 600 ms. These values keep user feedback immediate while giving applications time to activate.
- Head and tail taps return the original event, adding no keystroke processing overhead.
- The head callback rejects autorepeat events and unmapped keys quickly.
- Tap re-enable retries are limited to one. A permanently failing tap is removed rather than busy-waiting.
- `TapHealth.backoff` uses a single zero-delay allowance followed by teardown. Aggressive retry loops have been proven to stall the input stream without showing CPU usage.
- Verdict calculation filters bindings to `eventTap` layers for candidate reporting, then performs a minimal matching pass. For extremely large catalogs this is linear in the relevant subset rather than the full binding tree.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide

### Taps swallowed by Kaname itself
During measurement, Kaname must not intercept the chord it is testing. `start(for:)` informs the surrounding engine that listening is active, allowing it to suspend its own swallowing behavior. If a row still disappears under this row, confirm that the test row is not itself bound to the same chord in a way that could claim the event ahead of the passive tap.

Common symptom: the UI counts down normally, but nothing reaches `keyAtTail`.
Likely causes:
- The target row’s own binding is higher priority.
- Another extension layer installed above the head tap.
- Accessibility access lost while listening.

Verification approach: check that `reachedTail` is false while `pendingPress` became visible, and that the verdict is `swallowedByTap` rather than `nothingSeen`.

**Section sources**
- [ShortcutTester.swift:85-120](file://Kaname/Core/Input/ShortcutTester.swift#L85-L120)
- [LiveTestVerdict.swift:80-120](file://Kaname/Core/Pure/LiveTestVerdict.swift#L80-L120)

### Taps lost to another application or modal panel
If the tail observer never fires, the most likely explanation is an external consumer placed between the two taps. The verdict names event-tap-layer candidates when applicable; otherwise the chain ended somewhere macOS cannot reveal to the tester.

A modal panel or secure-input switch can cause `tapDisabledByUserInput`. `reenableTaps()` retries once and then removes the taps. In those cases the test finishes on its timer and reports the honest result rather than hanging forever.

Checklist:
- Try the chord in the foreground application where it should behave.
- Close modals and temporary panels.
- Look for a second application claiming the same combination.
- Inspect `TapDiagnostics.attempt` and `recovery` for a pattern of repeated timeouts.

**Section sources**
- [ShortcutTester.swift:200-345](file://Kaname/Core/Input/ShortcutTester.swift#L200-L345)
- [TapHealth.swift:1-85](file://Kaname/Core/Pure/TapHealth.swift#L1-L85)
- [TapDiagnostics.swift:1-57](file://Kaname/Core/Pure/TapDiagnostics.swift#L1-L57)

### Permission changes breaking the global event tap
Permission loss is modeled as `.unavailable` before the test ever installs taps. `begin(chord:permissionGranted:)` uses the permission result to decide whether to enter the listening state at all. If accessibility is revoked during the test, the tap enable call would no longer serve the tap; `TapHealth.recordDisable(trusted:)` therefore returns `.tearDown` when the process considers itself untrusted.

Symptoms include:
- Immediate `.unavailable` instead of a countdown.
- `trusted=false` paired with `recovery.giving up` in diagnostics.
- A sudden disappearance of the test window.

Fix priorities: restore accessibility access, relaunch if necessary, then restart the test.

**Section sources**
- [ShortcutTestSession.swift:80-110](file://Kaname/Core/Pure/ShortcutTestSession.swift#L80-L110)
- [TapHealth.swift:60-85](file://Kaname/Core/Pure/TapHealth.swift#L60-L85)

### Karabiner variable interference during evaluation
The verifier compares chords by cache key and uses modifier sets rather than raw strings. However, a Karabiner remapping can transform the physical chord into a different chord below the system hotkey layer. When the observed chord differs from the expected chord, the result is `rewritten`.

Diagnosis steps:
- Record `summarySecondArgument`, which is the expected display form.
- Record the observed chord from the observation.
- Confirm whether a Karabiner rule, variable, or simulator is active.
- Remember that `rewritten` is `informative`; it tells you that the chord leaving the key hardware differed from what the test requested.

**Section sources**
- [LiveTestVerdict.swift:90-115](file://Kaname/Core/Pure/LiveTestVerdict.swift#L90-L115)
- [LiveTestVerdict.swift:200-240](file://Kaname/Core/Pure/LiveTestVerdict.swift#L200-L240)

### Tests that time out instead of resolving
Two independent timeouts exist:

| Timeout | Purpose | Effect |
|---|---|---|
| Listen window | Maximum duration to wait for any chord press | Completes without an observation. |
| Settle window | Wait for tail survival and application activation | Replaces the countdown and captures the final observation. |

If the countdown runs out without observing the expected press, the verdict is `nothingSeen` and `tone` is `inconclusive`. Before treating this as a bug:

1. Ensure the target application is reachable from Kaname.
2. Confirm that the pressed key includes the expected modifiers.
3. Verify that no other global shortcut intercepted it before Kaname’s head tap.
4. Check diagnostics for continuous tap timeouts indicating a disabled tap.

If the window closed with an observation but the user believes nothing executed, the result is likely `reachedApp`, possibly with `cameToFront == false`. That indicates the frontmost application handled the event, often through a menu path.

**Section sources**
- [ShortcutTester.swift:120-175](file://Kaname/Core/Input/ShortcutTester.swift#L120-L175)
- [ShortcutTestSession.swift:105-120](file://Kaname/Core/Pure/ShortcutTestSession.swift#L105-L120)
- [LiveTestVerdict.swift:115-160](file://Kaname/Core/Pure/LiveTestVerdict.swift#L115-L160)

### Relationship to conflict analysis results
Live testing and conflict analysis are complementary:

| Dimension | Conflict analysis | Live shortcut test |
|---|---|---|
| Basis | Static catalog and configuration | Real keypress and system response |
| Confidence | Predictive and sometimes approximate | Empirical but subject to observer limits |
| Failure mode | Misses behavior introduced dynamically or hidden behind activation | Cannot see what happens after the OS consumes an event silently |
| Preferred outcome | Fast filtering of suspicious bindings | Ground truth for ambiguous rows |

When live testing shows a confirmed or informative match, it strengthens the corresponding conflict-row diagnosis. When it reports `nothingSeen` or `inconclusive`, the static analyzer may still detect real overlap; users should read both reports and treat the live result as evidence about runtime behavior, not as a replacement for the conflict tab.

A `confirmedItemID` ties the live result to one binding. Presenting that row as a link to the conflicting entry helps users verify ownership directly, especially when the app activated but did not perform their intended action.

**Section sources**
- [LiveTestVerdict.swift:160-240](file://Kaname/Core/Pure/LiveTestVerdict.swift#L160-L240)

## Conclusion
The live shortcut test isolates one essential problem: proving what a physical chord did at runtime. It does this through two passive taps, a simple state machine, and a conservative verdict model that clearly distinguishes confirmation from information and silence from uncertainty. Its safest failure modes are explicit — availability errors, rewritten chords, swallowed keys, unobserved survival, and timeouts — rather than pretending more certainty than the input subsystem can supply.

For users, the practical workflow is short: start the test, press the chord, read the verdict, examine diagnostics when needed, and move to the conflict tab when a binding matched unexpectedly. For maintainers, the split between `ShortcutTester`, `ShortcutTestSession`, and `LiveTestVerdict` keeps operating-system obligations in one place, keeps evaluation free of AppKit, and leaves the UI to present clear consequences rather than low-level observations.

[No sources needed since this section summarizes without analyzing specific files]

## Appendices

### Field reference: LiveTestObservation
| Field | Meaning |
|---|---|
| `chord` | The combo that actually arrived; may differ from the tested chord. |
| `reachedTail` | Whether the event passed past all other event-tap consumers. |
| `activatedAppName` | Application that came forward after the press. |
| `activatedBundleID` | Bundle identifier of the activating application. |
| `frontmostAppName` | Application already in focus when the press arrived. |
| `frontmostBundleID` | Bundle identifier of that application. |

### Field reference: TapDiagnostics
| Field | Meaning |
|---|---|
| `trigger` | `timeout` or `user input`. |
| `attempt` | Number of this disable in the current episode. |
| `trusted` | Process view of accessibility authority. |
| `enabled` | System view of the tap. |
| `stoodForMilliseconds` | Lifetime of the last enabled tap. |
| `recovery` | `reEnable(after:)` or `tearDown`. |
| `detail` | Measured fields only. |
| `line` | Detail plus recovery description. |

### Verdict quick-decision guide
| Observed pattern | Verdict | Tone |
|---|---|---|
| One swallow candidate | `swallowedByTap([one])` | Confirmed |
| Multiple swallow candidates | `swallowedByTap([...])` | Informative |
| App activated and registered | `reachedApp(id, name, cameToFront: true)` | Confirmed |
| Menu shortcut match without focus change | `reachedApp(id, name, cameToFront: false)` | Informative |
| Unknown app activated | `unregisteredApp(name:)` | Informative |
| Chord rewrite | `rewritten(expected, observed)` | Informative |
| Key survived, nothing visible | `survivedUnclaimed(ruledOut:)` | Inconclusive |
| No press before window closed | `nothingSeen` | Inconclusive |