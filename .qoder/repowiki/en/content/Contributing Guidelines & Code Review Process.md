# Contributing Guidelines & Code Review Process

<cite>
**Referenced Files in This Document**
- [AGENTS.md](file://AGENTS.md)
- [Package.swift](file://Package.swift)
- [.github/workflows/ci.yml](file://.github/workflows/ci.yml)
- [CONTRIBUTING (en)](file://docs/en/CONTRIBUTING.md)
- [CONTRIBUTING (zh-CN)](file://docs/zh-CN/CONTRIBUTING.md)
- [ARCHITECTURE](file://docs/en/ARCHITECTURE.md)
- [Audit Fixes 2026-10-24 TDD](file://docs/en/audit-fixes-2026-10-24.tdd.md)
- [Code Review 2026-11-02](file://docs/en/code-review-2026-11-02.md)
- [Code Review Round Two 2026-11-02](file://docs/en/code-review-2026-11-02-round2.md)
- [Code Review Round Four 2026-11-03](file://docs/en/code-review-2026-11-03.md)
- [RELEASING](file://docs/en/RELEASING.md)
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
These instructions tell contributors how a change should travel through this repository without breaking the build, the reviews, or the bilingual documentation. The short version:

- `Kaname/Core/Pure` holds Foundation-only decision logic that is compiled into both the app and the SwiftPM target used by `Tests/KanameCoreTests`.
- App-specific code belongs in the Xcode target under `App`, `UI`, and the remaining `Core` subdirectories.
- Every documentation page has an English twin under `docs/en`; its Simplified Chinese twin lives under `docs/zh-CN`. Changing one side requires changing the other side in the same commit.
- Tests run under SwiftPM, not inside Xcode’s UI-test harness; coverage is measured against `Core/Pure`.
- One person integrates changes into `main`. Contributors work in their own worktree and branch.

The remainder of this document converts those rules into checklists, maps the review notes to concrete commit behaviour, and documents the four workflows requested in the objective.

## Project Structure
Use the table below as your destination map rather than treating `Kaname` as one folder.

| Layer | Path | Authoring rule |
| --- | --- | --- |
| Pure decision logic | `Kaname/Core/Pure` | Foundation only. No AppKit, SwiftUI, or `NSWorkspace`. Compiled twice: app and `KanameCore`. |
| Accessibility | `Kaname/Core/AX` | `NSWorkspace`, menu scanning, permissions. |
| Input pipeline | `Kaname/Core/Input` | Event tap, injection, event→pure bridge. |
| Persistence | `Kaname/Core/Storage` | Only disk-writing code. |
| Engine wiring | `Kaname/Core/Engine` | Orchestrates ports, sessions, scanners, and policy. |
| User interface | `Kaname/UI` | SwiftUI views and window controllers. |
| Application entry | `Kaname/App` | Lifecycle, preview scenarios, automation helpers. |
| Tests | `Tests/KanameCoreTests` | One XCTest target for `Core/Pure`. |
| Documentation | `docs/en` / `docs/zh-CN` | Paired pages. Release notes live in each language’s `releases/` folder plus the versioned entry referenced by `RELEASES.md`. |

```mermaid
graph TB
    subgraph "SwiftPM + tests"
        Pure["Core/Pure"]
        Tests["KanameCoreTests"]
    end

    subgraph "Xcode app target"
        AX["Core/AX"]
        Input["Core/Input"]
        Storage["Core/Storage"]
        Engine["Core/Engine"]
        Services["Core/Services"]
        UI["UI"]
        App["App"]
    end

    Tests --> Pure
    AX --> Pure
    Input --> Pure
    Storage --> Pure
    Engine --> Pure
    Services --> Pure
    UI --> Pure
    App --> AX
    App --> Input
    App --> Storage
    App --> Engine
```

**Diagram sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)
- [ARCHITECTURE:60-150](file://docs/en/ARCHITECTURE.md#L60-L150)

**Section sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)
- [CONTRIBUTING (en):24-41](file://docs/en/CONTRIBUTING.md#L24-L41)
- [CONTRIBUTING (zh-CN):24-41](file://docs/zh-CN/CONTRIBUTING.md#L24-L41)
- [ARCHITECTURE:60-150](file://docs/en/ARCHITECTURE.md#L60-L150)

## Core Components
Three components are directly relevant to contributor work:

1. **Pure layer (`Kaname/Core/Pure`)**
   - Decision types, parsers, policies, formatters, panel layout math, scanner models, search/index state, version handling, diagnostics model, and logging schema.
   - Its boundary is enforced by Swift 6 mode plus strict concurrency settings. It cannot import app or UI files.

2. **Test target (`KanameCoreTests`)**
   - Every file named `*Tests.swift` belongs here when it exercises pure logic.
   - New behaviour needs new tests unless the change is genuinely AppKit-only and documented by hand in the request.
   - CI runs the test target with code coverage enabled.

3. **Bilingual documentation**
   - A user-facing doc under `docs/en` has a matching path under `docs/zh-CN`.
   - `README.md` and `README.zh-CN.md` are also pairs.
   - Change only one copy in the source tree unless you are editing both paths in the same commit.

```mermaid
flowchart TD
    Change["Contributor changes one side"]
    CheckPair{"Is the other side unchanged?"}
    CheckPair -->|"No"| CommitBoth["Update pair in same commit"]
    CheckPair -->|"Yes"| AddOther["Add missing twin before proceeding"]
    CommitBoth --> Validate["Run local checks"]
    AddOther --> Validate
```

[No diagram sources required because this workflow generalises the documented pairing rule rather than mapping a single function call.]

**Section sources**
- [CONTRIBUTING (en):24-41](file://docs/en/CONTRIBUTING.md#L24-L41)
- [CONTRIBUTING (en):42-85](file://docs/en/CONTRIBUTING.md#L42-L85)
- [CONTRIBUTING (zh-CN):42-85](file://docs/zh-CN/CONTRIBUTING.md#L42-L85)
- [AGENTS.md:1-20](file://AGENTS.md#L1-L20)

## Architecture Overview
The reviewer notes treat `Core/Pure` as the system’s testable centre. Anything the type system or unit tests cannot reach will not be observed automatically.

```mermaid
sequenceDiagram
    participant Contributor as "Contributor"
    participant Worktree as "Agent worktree"
    participant Test as "swift test"
    participant CI as "GitHub Actions"
    participant Integrator as "Integrator on main"

    Contributor->>Worktree: Create agent/<topic> branch
    Contributor->>Test: swift test --disable-sandbox
    Test-->>Contributor: Green or failures
    Contributor->>Worktree: Commit code and tests
    Contributor->>Integrator: Submit for integration
    Integrator->>Test: Run full suite on main
    Integrator->>CI: Push or merge main
    CI->>Test: Debug, Release, DMG, Coverage ≥ 70%
    CI-->>Integrator: Pass or failure per toolchain
```

**Diagram sources**
- [AGENTS.md:41-105](file://AGENTS.md#L41-L105)
- [.github/workflows/ci.yml:1-118](file://.github/workflows/ci.yml#L1-L118)

**Section sources**
- [ARCHITECTURE:44-52](file://docs/en/ARCHITECTURE.md#L44-L52)
- [.github/workflows/ci.yml:79-118](file://.github/workflows/ci.yml#L79-L118)

## Detailed Component Analysis

### Repository layout conventions checklist
- [ ] Put Foundation-only decisions in `Kaname/Core/Pure`.
- [ ] Do not add AppKit, SwiftUI, or `NSWorkspace` to a Pure file.
- [ ] Put App lifecycle, windows, previews, and presentation wiring in `App` or `UI`.
- [ ] Keep scanner input bridges in `Core/AX` and `Core/Input`, not in `Core/Pure`.
- [ ] Disk writes stay in `Core/Storage`.
- [ ] Keep comments explaining why, not what.
- [ ] Use `Diag` tags rather than console output.
- [ ] Keep branches short-lived and split by layer.

**Section sources**
- [Package.swift:10-26](file://Package.swift#L10-L26)
- [CONTRIBUTING (en):42-85](file://docs/en/CONTRIBUTING.md#L42-L85)
- [CONTRIBUTING (zh-CN):42-85](file://docs/zh-CN/CONTRIBUTING.md#L42-L85)

### AGENTS.md worktree protocol
The worktree protocol exists because several people and several coding agents share one repository. Shared git state collides even when different files are edited; separate worktrees do not.

```mermaid
flowchart TD
    Start["Integration starts from main"]
    AddWorktree["git worktree add -b agent/topic ../kp-topic main"]
    Lock["git worktree lock --reason agent session"]
    AgentEdit["Agent edits only its worktree and branch"]
    AgentTest["Run swift test --disable-sandbox locally"]
    Integrate["Integrator merges agent/topic onto main"]
    Cleanup["Unlock, remove worktree, delete branch, prune"]
    Install["Install app if code changed"]

    Start --> AddWorktree --> Lock --> AgentEdit --> AgentTest --> Integrate --> Cleanup --> Install
```

**Diagram sources**
- [AGENTS.md:41-105](file://AGENTS.md#L41-L105)

**Section sources**
- [AGENTS.md:41-105](file://AGENTS.md#L41-L105)
- [CONTRIBUTING (en):86-150](file://docs/en/CONTRIBUTING.md#L86-L150)
- [CONTRIBUTING (zh-CN):86-150](file://docs/zh-CN/CONTRIBUTING.md#L86-L150)

### Commit message and CHANGELOG discipline
- Prefix every commit with exactly one of: `feat:`, `fix:`, `docs:`, `test:`, `chore:`.
- Write a body that says what changed and why.
- User-visible changes go into `CHANGELOG.md` under `[Unreleased]` in the same commit.
- When `[Unreleased]` already exists, append; when it does not, create it.
- Do not push release notes separately from the change they describe.
- Release notes themselves are later derived from commit history during the release process.

**Section sources**
- [AGENTS.md:90-105](file://AGENTS.md#L90-L105)
- [CONTRIBUTING (en):150-166](file://docs/en/CONTRIBUTING.md#L150-L166)
- [CONTRIBUTING (zh-CN):138-150](file://docs/zh-CN/CONTRIBUTING.md#L138-L150)

### Bilingual docs and comment updates
This rule covers two independent obligations.

**Rule 1 — Docs come in pairs.** Edit the English and Simplified Chinese copies together.

Checklist for any user-visible documentation change:
- [ ] Identify the English page under `docs/en`.
- [ ] Locate the matching Simplified Chinese page under `docs/zh-CN`.
- [ ] Confirm the filenames and subdirectory paths match.
- [ ] Update both pages in the same commit.
- [ ] Include `README.md` and `README.zh-CN.md` when the top-level configuration or feature description changes.
- [ ] Do not rely on automated translation.

**Rule 2 — Comments follow behaviour.** A comment describing behaviour must be updated with the same commit as the behaviour.

Checklist for behaviour-changing source edits:
- [ ] Find every docstring or inline comment describing that decision.
- [ ] Move incorrect wording out of the way first; do not leave it until “later”.
- [ ] If a public method’s documented contract changes, update its declaration comment too.
- [ ] Treat a stale comment as a failing test, not a style issue.

**Section sources**
- [CONTRIBUTING (en):42-85](file://docs/en/CONTRIBUTING.md#L42-L85)
- [CONTRIBUTING (zh-CN):42-85](file://docs/zh-CN/CONTRIBUTING.md#L42-L85)
- [AGENTS.md:110-123](file://AGENTS.md#L110-L123)

### Review cadence and feedback loop
Three documents show one continuing cycle rather than separate events:

| Document | Role | How it feeds commits and tests |
| --- | --- | --- |
| `audit-fixes-2026-10-24.tdd.md` | First evidence-based round | Each closed finding became a testable journey; red/green tables record baseline failures, focused fixes, final 431-pass suite, 82.73% coverage, and explicitly admitted gaps. |
| `code-review-2026-11-02.md` | Structural diagnosis | Declared dependency inversion, 31 runtime isolation assertions, and an unbounded queue as P0 issues; listed baseline metrics. |
| `code-review-2026-11-02-round2.md` | Re-measurement | Disproved some earlier ✅ marks, confirmed P0-2/3, exposed leftover AppKit references, removed a global formatter cache, and expanded the metric convention to verify numbers instead of trusting labels. |
| `code-review-2026-11-03.md` | Final clean-up round | Duplicated ordering comparator, duplicated scan skeleton, and keyboard routing were extracted into pure modules, backed by 11 new tests, leaving cross-file duplicates at two. |

A review cycle therefore returns to the working tree as three things: a narrowed definition of done, new measurable baselines, and behaviour-preserving refactors with tests.

```mermaid
flowchart LR
    Audit["Findings<br/>audit-fixes-2026-10-24.tdd.md"]
    RoundOne["Round one<br/>code-review-2026-11-02.md"]
    RoundTwo["Re-review<br/>code-review-2026-11-02-round2.md"]
    RoundFour["Final round<br/>code-review-2026-11-03.md"]
    Commits["Targeted commits<br/>tests + small refactor"]
    Metrics["Updated metrics<br/>and acceptance checks"]

    Audit --> Commits
    RoundOne --> RoundTwo
    RoundTwo --> Metrics
    Metrics --> RoundFour
    RoundFour --> Commits
    Commits --> RoundTwo
```

**Diagram sources**
- [Audit Fixes 2026-10-24 TDD:1-62](file://docs/en/audit-fixes-2026-10-24.tdd.md#L1-L62)
- [Code Review 2026-11-02:1-20](file://docs/en/code-review-2026-11-02.md#L1-L20)
- [Code Review Round Two 2026-11-02:1-50](file://docs/en/code-review-2026-11-02-round2.md#L1-L50)
- [Code Review Round Four 2026-11-03:1-30](file://docs/en/code-review-2026-11-03.md#L1-L30)

**Section sources**
- [Audit Fixes 2026-10-24 TDD:8-62](file://docs/en/audit-fixes-2026-10-24.tdd.md#L8-L62)
- [Code Review 2026-11-02:20-60](file://docs/en/code-review-2026-11-02.md#L20-L60)
- [Code Review Round Two 2026-11-02:10-60](file://docs/en/code-review-2026-11-02-round2.md#L10-L60)
- [Code Review Round Four 2026-11-03:30-45](file://docs/en/code-review-2026-11-03.md#L30-L45)

### Workflow: add a new pure module
Add it where it can be compiled twice: once into the app, once into `KanameCore`.

Checklist:
- [ ] Create the file under `Kaname/Core/Pure` using existing `enum`, `struct`, and value-type conventions.
- [ ] Import only `Foundation`.
- [ ] Keep mutable state off the pure module; prefer immutable inputs and explicit return values.
- [ ] Add the corresponding XCTest case under `Tests/KanameCoreTests`.
- [ ] Update the module’s documentation comment if it affects nearby consumers.
- [ ] Keep it free of AppKit symbols so `Core` still compiles independently.
- [ ] Log through `Diag` with a tag such as `.scan`, `.settings`, or `.ui`, not through `print`.
- [ ] Add a test for the failure path, not just the success case.

```mermaid
flowchart TD
    Idea["New pure decision"]
    File["Create file in Core/Pure"]
    Contract["Declare nonisolated pure API"]
    Test["Write dedicated test"]
    Consumer["Use from AX / Engine / UI"]
    Diagnostics["Route logging through Diag"]
    Verify["swift test --disable-sandbox passes"]

    Idea --> File --> Contract --> Test --> Consumer
    Consumer --> Diagnostics --> Verify
```

**Section sources**
- [Package.swift:10-26](file://Package.swift#L10-L26)
- [CONTRIBUTING (en):42-85](file://docs/en/CONTRIBUTING.md#L42-L85)
- [CONTRIBUTING (zh-CN):42-85](file://docs/zh-CN/CONTRIBUTING.md#L42-L85)

### Workflow: change a setting key across its six usages
The project records this explicitly as the most common cause of drift between documentation, defaults, migration data, and tests.

Required locations:
1. `Kaname/Core/Pure/AppSettingsModel.swift` — property, default value, `CodingKeys`, and one `decodeIfPresent` line.
2. `Kaname/UI/Settings/SettingsView.swift` — the control on its correct tab.
3. `Kaname/Core/Pure/L10n.swift` — the label in **both** languages.
4. README and localized docs — the configuration table in both languages, plus `docs/en`/`docs/zh-CN` versions of the same page.
5. `Tests/KanameCoreTests` — a default-value assertion, plus a decode test if existing `settings.json` may be affected.
6. `CHANGELOG.md` — one user-facing line under `[Unreleased]`.

Special cases:
- **Removing a key:** no data migration is needed because `init(from:)` ignores unknown keys; bump the schema version, record the removal in the migrator comment, and test that old payloads decode and re-encode without the key.
- **Changing behaviour described by documentation:** update the behaviour comment in the same commit.
- **Change also affects compilation flags:** touch the Xcode target’s Debug and Release build settings, `scripts/build_swiftc.sh`, and `Package.swift`.

Checklist:
- [ ] Verify all six locations are present.
- [ ] Leave a `CodingKeys` decoder compatible with the previous schema if older users may have a saved file.
- [ ] Add default-value and decode/re-encode tests.
- [ ] Update comments describing the old semantics.
- [ ] Update both documentation languages.
- [ ] Add one CHANGELOG line in user terms.

**Section sources**
- [CONTRIBUTING (en):42-85](file://docs/en/CONTRIBUTING.md#L42-L85)
- [CONTRIBUTING (zh-CN):42-85](file://docs/zh-CN/CONTRIBUTING.md#L42-L85)

### Workflow: add a new scanner under Core/Pure
Existing text-config scanners follow the same shape: find the expected file, read it, hand it to a parser, and degrade to an empty result rather than throwing.

Checklist:
- [ ] Implement scanner input in the appropriate layer; keep parsing logic in `Core/Pure`.
- [ ] Prefer the shared `ConfigFileScanner.scanTextConfig` template if the scanner reads plain text.
- [ ] Pass the correct relative search path and parse closure.
- [ ] Preserve the invariant that a missing or unreadable config produces an empty collection instead of a crash.
- [ ] Add behaviour tests for recognised, partially malformed, and empty inputs.
- [ ] Avoid creating another long function; extract helper functions when the parser exceeds reasonable length.
- [ ] Add diagnostics through `Diag` for found, missing, and malformed files.
- [ ] If the scanner introduces a new user-visible config file or search scope, update the six-settings-style documentation set and CHANGELOG.

```mermaid
flowchart TD
    Start(["Scan entry"])
    Paths["Resolve preferred search path"]
    Exists{"Expected file exists?"}
    Exists -->|"No"| Empty["Return empty collection"]
    Exists -->|"Yes"| Read["Read as text"]
    Read --> Parse{"Parse succeeds?"}
    Parse -->|"No"| Empty
    Parse -->|"Yes"| Yield["Yield parsed bindings"]
    Empty --> End(["End"])
    Yield --> End
```

**Diagram sources**
- [CONTRIBUTING (en):42-85](file://docs/en/CONTRIBUTING.md#L42-L85)
- [Code Review Round Four 2026-11-03:60-105](file://docs/en/code-review-2026-11-03.md#L60-L105)

**Section sources**
- [Code Review Round Four 2026-11-03:85-120](file://docs/en/code-review-2026-11-03.md#L85-L120)
- [CONTRIBUTING (en):42-85](file://docs/en/CONTRIBUTING.md#L42-L85)

### Workflow: add tests for new behaviour
Tests are the primary contract for pure logic. CI treats coverage below the floor as a job failure, not a warning.

Before writing tests:
- [ ] Confirm the behaviour can be expressed as inputs and outputs in `Core/Pure`.
- [ ] Identify existing related tests that should stay passing.
- [ ] Decide which case is the regression guard and which is the normal path.
- [ ] Make failure observable: a dead-end failure that prints nothing is the bug report reviewers cannot answer.

After writing tests:
- [ ] Run `swift test --disable-sandbox`.
- [ ] Run code-coverage reports locally if the CI coverage floor is near your threshold.
- [ ] Confirm the suite still includes only reachable pure behaviour, with hand-tested AppKit steps noted in the pull request.
- [ ] Remember that only `KanameCoreTests` executes under SwiftPM; there is no separate UI-test target.

**Section sources**
- [CONTRIBUTING (en):86-99](file://docs/en/CONTRIBUTING.md#L86-L99)
- [.github/workflows/ci.yml:79-118](file://.github/workflows/ci.yml#L79-L118)

### Coverage expectations
Coverage applies to `Core/Pure`. CI uses instruction profiling and filters out `Tests/` from the reported coverage.

Checklist:
- [ ] Enable coverage through the same command chain CI uses.
- [ ] Inspect binary and profile existence before relying on totals.
- [ ] Expect the total `Core/Pure` line coverage to remain at or above 70%.
- [ ] Fail early when coverage artefacts are missing rather than reporting a misleading percentage.
- [ ] Add targeted tests for the newly added decision logic, not only existing happy paths.

Note: the audit fix round recorded 82.73% after adding state-machine, decoding, caching, and panel-budget guarantees. Use that round’s `RED → GREEN` habit rather than trying to raise a number with irrelevant tests.

**Section sources**
- [.github/workflows/ci.yml:79-118](file://.github/workflows/ci.yml#L79-L118)
- [Audit Fixes 2026-10-24 TDD:38-62](file://docs/en/audit-fixes-2026-10-24.tdd.md#L38-L62)

### No-print rule: all logging through Diag
The façade rule is stronger than a style preference. `Diag` writes both sinks and carries tags that make logs searchable. `Diag` is the only supported facade; reintroducing a second logger produced lines that never reached the file.

Log-through checklist:
- [ ] Choose the nearest valid `DiagTag`: `start`, `perm`, `tap`, `scan`, `inject`, `net`, `run`, `settings`, `ui`, `crash`, `exit`, or `export`.
- [ ] Choose verbosity: `verbose`, `debug`, `info`, `warning`, or `error`.
- [ ] Use `Diag.action(_:target:)` for action-ring entries recorded for crash reports.
- [ ] Record enough context to answer “where was this emitted” without printing variable snapshots through `print`.
- [ ] Never route diagnostic output through a second façade.
- [ ] Keep sensitive data out of logs and diagnostics exports.

**Section sources**
- [CONTRIBUTING (en):100-125](file://docs/en/CONTRIBUTING.md#L100-L125)
- [CONTRIBUTING (zh-CN):100-125](file://docs/zh-CN/CONTRIBUTING.md#L100-L125)

### Branching, rebasing, and the integration-only workflow
Only the integrator pushes and installs on `main`. Contributors own one branch in one worktree.

Daily contributor flow:
- [ ] Open a worktree off `main`.
- [ ] Start a branch named `agent/<topic>`.
- [ ] Write the worktree’s absolute path into the agent’s own configuration.
- [ ] Limit yourself to the files owned by that branch.
- [ ] Do not checkout, merge, rebase, or push `main`.
- [ ] Do not use `stash` to move work between contributors.
- [ ] Keep builds and caches per worktree.

After tests pass:
- [ ] Request integration.
- [ ] Do not force-push into place of a clean rebase.
- [ ] Rebase your branch onto the latest `main` when the main tree moves.
- [ ] Accept that the integrator chooses fast-forward or no-fast-forward merging.

Integrator-only checklist:
- [ ] Run `swift test --disable-sandbox`.
- [ ] Merge `agent/<topic>` into `main`.
- [ ] Confirm no uncommitted or unmerged content remains in the agent worktree.
- [ ] Unlock and remove the worktree.
- [ ] Delete the branch with `-d`, never `-D`.
- [ ] Prune orphaned worktrees.
- [ ] Install only when code actually changed.

```mermaid
stateDiagram-v2
    [*] --> BranchOpen
    BranchOpen --> Testing : "write commit(s)"
    Testing --> ReadyForMerge : "swift test green"
    ReadyForMerge --> Rebased : "main advanced"
    Rebased --> ReadyForMerge
    ReadyForMerge --> Integrated : "integrator merges"
    Integrated --> Cleaned : "unlock and remove worktree"
    Cleaned --> Installed : "code changed"
    Cleaned --> Finished : "documentation only"
    Installed --> Finished
    Finished --> [*]
```

**Diagram sources**
- [AGENTS.md:41-105](file://AGENTS.md#L41-L105)
- [CONTRIBUTING (en):86-150](file://docs/en/CONTRIBUTING.md#L86-L150)

**Section sources**
- [AGENTS.md:41-105](file://AGENTS.md#L41-L105)
- [CONTRIBUTING (en):86-150](file://docs/en/CONTRIBUTING.md#L86-L150)
- [CONTRIBUTING (zh-CN):86-150](file://docs/zh-CN/CONTRIBUTING.md#L86-L150)

### Practical pre-merge checklist
Run this before requesting integration.

- [ ] `Core/Pure` compiles under Swift 6 with strict concurrency.
- [ ] `swift test --disable-sandbox` passes with no skipped cases.
- [ ] New pure behaviour has tests in `KanameCoreTests`.
- [ ] Pure-line coverage did not fall below 70%.
- [ ] All user-facing documentation pages changed in both languages.
- [ ] Source comments describing changed behaviour were updated in the same commit.
- [ ] No `print` calls replaced the intended `Diag` emission.
- [ ] Settings changes touch all six required locations.
- [ ] `CHANGELOG.md` contains a `[Unreleased]` entry for user-visible changes.
- [ ] Build parameter changes appear in the Xcode target, `build_swiftc.sh`, and `Package.swift`.
- [ ] Worktree and branch ownership are clear and cleanup-ready for the integrator.

**Section sources**
- [AGENTS.md:41-105](file://AGENTS.md#L41-L105)
- [.github/workflows/ci.yml:20-118](file://.github/workflows/ci.yml#L20-L118)
- [CONTRIBUTING (en):42-166](file://docs/en/CONTRIBUTING.md#L42-L166)

## Dependency Analysis
The strongest constraint in this codebase is directionality. After the 2026-11-02 round, `Core/` depends on port protocols rather than UI classes, and the app composition root supplies concrete controllers. Tests depend only on `KanameCore`.

```mermaid
graph TB
    Tests["KanameCoreTests"]
    Pure["Core/Pure"]
    Ports["Core/Ports PresentationPorts"]
    Engine["Core/Engine"]
    AX["Core/AX"]
    Input["Core/Input"]
    Storage["Core/Storage"]
    UI["UI"]
    App["App"]

    Tests --> Pure
    Engine --> Ports
    Engine --> Pure
    AX --> Pure
    Input --> Pure
    Storage --> Pure
    UI --> Pure
    App --> AX
    App --> Input
    App --> Storage
    App --> Engine
    App --> Pure
```

**Diagram sources**
- [Package.swift:10-26](file://Package.swift#L10-L26)
- [ARCHITECTURE:60-150](file://docs/en/ARCHITECTURE.md#L60-L150)
- [Code Review Round Four 2026-11-03:30-55](file://docs/en/code-review-2026-11-03.md#L30-L55)

**Section sources**
- [Package.swift:10-26](file://Package.swift#L10-L26)
- [Code Review 2026-11-02:60-120](file://docs/en/code-review-2026-11-02.md#L60-L120)
- [Code Review Round Two 2026-11-02:140-170](file://docs/en/code-review-2026-11-02-round2.md#L140-L170)

## Performance Considerations
Keep these constraints in mind while committing:

- Panel width grows from the 90th percentile of row widths and stays within the header layout thresholds. Do not hard-code a width that conflicts with those constants.
- Title changes trigger debounce of 280 ms and avoid repainting unless geometry changes by more than 12 pt.
- Panel column filling uses the shared page flow so row placement and visible page height stay consistent.
- Input coalescing is bounded; do not replace it with another unbounded main-thread queue.
- Per-app catalog caches include identity and permission state, so changes to either must invalidate the right cache entry rather than clearing everything unnecessarily.
- `Core/Pure` must stay free of unmanaged global mutable state. A cached object with a private lock still breaks the purity contract unless it is deliberately modeled as process-scoped state.

[No section sources because this guidance summarizes behavioural properties from architecture and review notes rather than quoting one file.]

## Troubleshooting Guide
- `sandbox-exec: sandbox_apply: Operation not permitted` means nested sandboxes cannot start in this environment. Add `--disable-sandbox` to `swift test`.
- Macro plugin failures under some Xcode beta versions do not always mean broken sources. Run the swiftc fallback build script to distinguish a macro server problem from real source errors.
- CI builds with warnings treated as errors. Fix warnings as part of the same commit, not as cleanup.
- CI fails the whole job when pure coverage drops below 70%. Reproduce it locally with code coverage rather than assuming the number moved elsewhere.
- A silent failure is a rejected bug report. Replace hidden error swallowing with a tagged diagnostic or a guarded result.
- If an installed app becomes incompatible after development, reinstall only from `scripts/install.sh`. Backups belong under `~/Library/Application Support/Kaname/backups/`, not `/Applications`.
- Signing artifacts must not be committed. The keychain, passphrase files, and `.p12` backup are excluded by design.

**Section sources**
- [CONTRIBUTING (en):14-23](file://docs/en/CONTRIBUTING.md#L14-L23)
- [AGENTS.md:1-20](file://AGENTS.md#L1-L20)
- [RELEASING:1-50](file://docs/en/RELEASING.md#L1-L50)
- [.github/workflows/ci.yml:20-78](file://.github/workflows/ci.yml#L20-L78)

## Conclusion
Contribution quality in this repository is decided by four contracts:

1. Pure decisions belong under `Core/Pure`, depend only on Foundation, and are exercised by `KanameCoreTests`.
2. Every user-facing documentation change happens in both languages in one commit.
3. Behaviour changes require updated behaviour comments, tests, and CHANGELOG entries in the same commit.
4. Integration is a single-person sequence: test, merge, clean up, then install.

The review documents show how that expectation evolved. An audit gave behaviour-driven RED/GREEN evidence; the November rounds converted structural defects, global mutability, and test blind spots into narrow, verified refactors and clearer metrics. A contributor’s job is to turn each requirement into a checked item, not a prose paragraph.