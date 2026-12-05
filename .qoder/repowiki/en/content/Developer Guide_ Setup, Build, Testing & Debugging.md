# Developer Guide: Setup, Build, Testing & Debugging

<cite>
**Referenced Files in This Document **
- [Package.swift](file://Package.swift)
- [AGENTS.md](file://AGENTS.md)
- [README.md](file://README.md)
- [scripts/build_release.sh](file://scripts/build_release.sh)
- [scripts/build_swiftc.sh](file://scripts/build_swiftc.sh)
- [scripts/install.sh](file://scripts/install.sh)
- [scripts/stamp_commit.sh](file://scripts/stamp_commit.sh)
- [scripts/code-metrics.py](file://scripts/code-metrics.py)
- [scripts/Info.plist](file://scripts/Info.plist)
- [.github/workflows/ci.yml](file://.github/workflows/ci.yml)
- [Kaname/App/PreviewScenarios.swift](file://Kaname/App/PreviewScenarios.swift)
- [Kaname/Core/Pure/AppVersion.swift](file://Kaname/Core/Pure/AppVersion.swift)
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

This document is a developer-focused guide for the Kaname macOS menu-bar shortcut browser. It covers local environment preparation (Swift Tools 6.0, macOS 14+ toolchain, Xcode project or `swift test --disable-sandbox`), the three-path build chain (`xcodebuild` Release via `scripts/build_release.sh`, `swiftc` fallback via `scripts/build_swiftc.sh`, plus `SKIP` env vars), signing assumptions checked by `install.sh`, the supporting roles of `stamp_commit.sh` and `code-metrics.py`, and the generated `Info.plist`. It also documents the `AGENTS.md` worktree topology, commit-prefix conventions, the changelog rule, the test layout under `Tests/KanameCoreTests/`, the 70% coverage gate on `Core/Pure`, and why `--disable-sandbox` is mandatory.

See the dedicated Test Strategy document and CI/Release Process document for full detail.

## Project Structure

At a high level the repository splits into four concerns:

- **Source tree**: `Kaname/Core/Pure` (SwiftPM product, tested, Foundation-only), `Kaname/Core/AX`, `Kaname/Core/Engine`, `Kaname/Core/Services`, `Kaname/Core/Storage`, `Kaname/UI`, and `Kaname/App`.
- **Package manifest**: `Package.swift` defines `KanameCore`, maps it to `Kaname/Core/Pure`, enforces Swift 6 language mode with strict concurrency, and wires up `Tests/KanameCoreTests`.
- **Build + release scripts**: `scripts/build_release.sh`, `scripts/build_swiftc.sh`, `scripts/install.sh`, `scripts/stamp_commit.sh`, `scripts/code-metrics.py`, `scripts/Info.plist`.
- **Test + CI**: `Tests/KanameCoreTests/*.swift`, `.github/workflows/ci.yml`.

```mermaid
graph TB
    subgraph "Source"
        Pure["Kaname/Core/Pure<br/>Foundation-only"]
        AX["Kaname/Core/AX"]
        Engine["Kaname/Core/Engine"]
        UI["Kaname/UI"]
        App["Kaname/App"]
    end
    subgraph "Packages"
        Pkg["Package.swift"]
        Xproj["Kaname.xcodeproj/project.pbxproj"]
    end
    subgraph "Scripts"
        BR["scripts/build_release.sh"]
        BSC["scripts/build_swiftc.sh"]
        INST["scripts/install.sh"]
        STAMP["scripts/stamp_commit.sh"]
        METRICS["scripts/code-metrics.py"]
        PLIST["scripts/Info.plist"]
    end
    subgraph "Tests / CI"
        CoreTests["Tests/KanameCoreTests"]
        CI[".github/workflows/ci.yml"]
    end
    Pkg --> Pure
    Pkg --> CoreTests
    BR --> Pure
    BR --> AX
    BR --> Engine
    BR --> UI
    BR --> App
    BR --> STAMP
    BR --> PLIST
    BSC --> Pure
    BSC --> AX
    BSC --> Engine
    BSC --> UI
    BSC --> App
    BSC --> PLIST
    BSC --> STAMP
    INST --> BR
    INST --> BSC
    STAMP --> PLIST
    CI --> Pkg
    CI --> BR
    CoreTests --> Pure
    METRICS --> Pure
```

**Diagram sources **
- [Package.swift:1-28](file://Package.swift#L1-L28)
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)
- [scripts/build_swiftc.sh:1-183](file://scripts/build_swiftc.sh#L1-L183)
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)

**Section sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)
- [AGENTS.md:13-20](file://AGENTS.md#L13-L20)
- [scripts/Info.plist:1-71](file://scripts/Info.plist#L1-L71)

## Core Components

### Swift Tools and Toolchain Requirements

The package manifest declares `// swift-tools-version: 6.0` and the platform target as `.macOS(.v14)`. The Xcode project mirrors the same language-level settings: Swift 6.0, `SWIFT_STRICT_CONCURRENCY = complete`, `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, and `SWIFT_APPROACHABLE_CONCURRENCY = YES`. The two build paths must agree on these flags; a change needs Xcode targets (Debug and Release), `scripts/build_swiftc.sh`, and `Package.swift`.

A local development setup therefore needs:

- macOS 14+ (the declared minimum deployment).
- A full Xcode install — Command Line Tools are not enough because they ship without `libSwiftUIMacros`, so every `@State` in the UI fails to expand. The `build_swiftc.sh` script resolves `$KANAME_XCODE` against `/Applications/Xcode-beta.app` or `/Applications/Xcode.app`; `build_release.sh` probes `xcodebuild -version`, then falls back to `DEVELOPER_DIR` set to an installed Xcode if the default toolchain only points at Command Line Tools.

**Section sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)
- [scripts/build_swiftc.sh:1-183](file://scripts/build_swiftc.sh#L1-L183)
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)

### The Three-Path Build Chain

There are three entry points, all funneling into one canonical location: `$DERIVED/Build/Products/Release/Kaname.app` for the `xcodebuild` path and `$ROOT/build/manual/Kaname.app` for the `swiftc` fallback.

| Path | Entry point | What it does | Where output lands |
| --- | --- | --- | --- |
| 1 | `./scripts/build_release.sh` | Probes `sandbox-exec`; on failure passes `OTHER_SWIFT_FLAGS=-disable-sandbox` to `xcodebuild`. | `$DERIVED/.../Release/Kaname.app` |
| 2 | `./scripts/build_swiftc.sh Release` | Compiles with `swiftc`, loads SwiftUI/Swift/Observation macros explicitly, no plugin server. | `build/manual/Kaname.app` |
| 3 | `./scripts/install.sh` | Runs 1, falls back to 2 when `xcodebuild` fails; verifies signature; backs up prior bundle; swaps atomically. | Installs to `/Applications/Kaname.app` |

Environment variables that control behavior:

| Variable | Default | Effect |
| --- | --- | --- |
| `KANAME_SKIP_BUILD` | `0` | Skip the build step entirely and install from `build/manual/Kaname.app`. |
| `KANAME_SKIP_DMG` | `0` | Skip DMG packaging after signing. |
| `KANAME_INSTALL_PATH` | `/Applications/Kaname.app` | Target directory for installation (must end in `.app`). |
| `KANAME_SIGN_IDENTITY` | empty | Explicit code-signing identity; otherwise auto-discovered. |
| `KANAME_NOTARY_PROFILE` | empty | Notary tool keychain profile used for notarization. |
| `KANAME_SIGNING_KEYCHAIN` | `~/Library/Keychains/kaname-signing.keychain-db` | Keychain containing the stable local identity. |
| `KANAME_SIGN_PASS_FILE` | `~/Library/Application Support/Kaname/signing/keychain-pass` | Passphrase file for the keychain (mode 600). |
| `KANAME_OUT` | `$ROOT/build/manual` | Output directory for the `swiftc` fallback. |
| `KANAME_PLIST_SOURCE` | empty | Override the `Info.plist` template source. |
| `KANAME_XCODE` | `/Applications/Xcode-beta.app/Contents/Developer` | Toolchain root for `build_swiftc.sh`. |

**Section sources**
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)
- [scripts/build_swiftc.sh:1-183](file://scripts/build_swiftc.sh#L1-L183)
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)

### Signing Assumptions Checked by `install.sh`

`install.sh` refuses ad-hoc builds before installing anything. It runs `codesign -dvvv` on the staged bundle and accepts only entries whose `Authority=` contains either `Kaname Local` or `Developer ID Application`. Anything else — including `-` signed with `codesign --sign -` — is rejected with an explicit error message pointing at `scripts/setup_signing.sh`. The reasoning is precise: an ad-hoc build changes its cdhash on every compile, so macOS treats each rebuild as a new app, re-asks for Accessibility/Input Monitoring, and piles up stale rows in System Settings.

The signing pipeline itself:

1. Unlock the dedicated keychain using the passphrase file (non-interactive).
2. Look for `KANAME_SIGN_IDENTITY`; otherwise search the login keychain.
3. If still missing and the dedicated keychain file exists, look inside it for the `Kaname Local` identity and bind `SIGN_KEYCHAIN` to it.
4. For `Kaname Local` identities, sign with `--options runtime` but **no timestamp**, because offline builds would otherwise fail at the last step. Developer ID builds use `--timestamp`.
5. Verify with `codesign --verify --strict --verbose=2`.
6. If `KANAME_NOTARY_PROFILE` is set, zip, submit via `notarytool`, staple, and verify again with `--deep --strict`.

Ad-hoc signing is still possible — it prints a warning that such binaries are verification-only and must never be installed.

**Section sources**
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)
- [scripts/build_swiftc.sh:1-183](file://scripts/build_swiftc.sh#L1-L183)

### Roles of `stamp_commit.sh` and `code-metrics.py`

`stamp_commit.sh` writes the short git commit into the bundle's `Info.plist` under the `KanameCommit` key, so the About page can show something like `v2.3.0 (dbafe89)`. Two details matter:

- It must run **before** any `codesign`: editing `Info.plist` after signing invalidates the signature and the app fails strict verification on next launch.
- It detects an uncommitted working tree or staged diff and suffixes the hash with `-dirty` rather than silently claiming the HEAD commit.

`code-metrics.py` is a single-file metrics reporter used during code review. Given a root argument it scans `Kaname/**/*.swift` and `Tests/**/*.swift` (and separately `Kaname/Core/**/*.swift`) and prints:

- file counts and line counts per tree,
- functions longer than 80 lines,
- the maximum file,
- duplicates across `Core` for N-line meaningful blocks (default 5),
- keyword searches for `try?`, `try!`, `MainActor.assumeIsolated`, `@unchecked Sendable`, `nonisolated(unsafe)`, `unsafeBitCast`, `unsafeDowncast`, `ObservableObject`, `@Observable`, `.contentShape`, `.frame(width|height`, `lock()`, `unlock()`.

Comments are stripped first via a triple-quote, double-slash, and block-comment aware scanner, so raw source sizes cannot dominate the table.

**Section sources**
- [scripts/stamp_commit.sh:1-30](file://scripts/stamp_commit.sh#L1-L30)
- [scripts/code-metrics.py:1-107](file://scripts/code-metrics.py#L1-L107)
- [Kaname/Core/Pure/AppVersion.swift:1-56](file://Kaname/Core/Pure/AppVersion.swift#L1-L56)

### The Generated `Info.plist`

`scripts/Info.plist` is the single `Info.plist` source for both build paths. Key design decisions:

- It deliberately omits `CFBundleShortVersionString` and `CFBundleVersion` — those come from `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in the project file. One source of truth for the version instead of two that drift apart.
- It sets `CFBundleIconFile` and `CFBundleIconName` to `Kaname`, matching what the icons compiler produces.
- It registers the `kaname://` URL scheme via `CFBundleURLTypes`.
- It enables Cocoa scripting through `NSAppleScriptEnabled` and `OSAScriptingDefinition` pointing at `Kaname.sdef`.
- It sets `LSUIElement = true` (menu bar agent), `LSMinimumSystemVersion = 14.0`, and `LSApplicationCategoryType = public.app-category.utilities`.
- Xcode sets `INFOPLIST_FILE` to this file while keeping `GENERATE_INFOPLIST_FILE = YES`, because only generated merging supports arrays such as `CFBundleURLTypes` (scalar `INFOPLIST_KEY_*` values cannot). The file lives under `scripts/` precisely so it does not get copied into Resources alongside the synchronized `Kaname/` group, which would produce a "Multiple commands produce Info.plist" conflict.

Both build paths stamp this file afterwards: `build_swiftc.sh` injects `CFBundleShortVersionString` and `CFBundleVersion` from the project file with PlistBuddy (Add or Set depending on whether the key already exists), and both call `stamp_commit.sh` to add `KanameCommit`.

**Section sources**
- [scripts/Info.plist:1-71](file://scripts/Info.plist#L1-L71)
- [scripts/build_swiftc.sh:1-183](file://scripts/build_swiftc.sh#L1-L183)
- [scripts/stamp_commit.sh:1-30](file://scripts/stamp_commit.sh#L1-L30)

## Architecture Overview

The build and install flow has a clear stage-gate shape: build → verify signature → backup prior bundle → swap → relaunch. The `xcodebuild` path gates on a successful `sandbox-exec` probe; when the sandbox is unavailable it disables macro-subprocess sandboxing before failing over to `swiftc`, which never starts a plugin server at all.

```mermaid
flowchart TD
    Start(["scripts/install.sh"]) --> ReadEnv["Read KANAME_SKIP_BUILD / KANAME_INSTALL_PATH"]
    ReadEnv --> SkipCheck{"KANAME_SKIP_BUILD?"}
    SkipCheck -->|"Yes"| ManualApp["Use build/manual/Kaname.app"]
    SkipCheck -->|"No"| BuildRel["scripts/build_release.sh"]
    ManualApp --> Stage["Stage .new under destination"]
    BuildRel --> SBoxProbe["sandbox-exec probe"]
    SBoxProbe --> SandOk{"sandbox-exec ok?"}
    SandOk -->|"Yes"| XCBuild["xcodebuild Release"]
    SandOk -->|"No"| DisableSB["OTHER_SWIFT_FLAGS=-disable-sandbox"]
    DisableSB --> XCBuild
    XCBuild --> XCOK{"xcodebuild succeeded?"}
    XCOK -->|"No"| Swiftc["scripts/build_swiftc.sh Release"]
    Swiftc --> FallbackCopy["Mirror bundle into canonical APP path"]
    XCOK -->|"Yes"| Stamp["scripts/stamp_commit.sh"]
    FallbackCopy --> Stamp
    Stamp --> Sign["codesign (Kanime Local / Developer ID)"]
    Sign --> Verify["codesign --verify --strict"]
    Verify --> Notarize{"Notary profile set?"}
    Notarize -->|"Yes"| Submit["notarytool submit + staple"]
    Notarize -->|"No"| DmgCheck
    Submit --> DmgCheck{"SANAME_SKIP_DMG?"}
    DmgCheck -->|"No"| Package["hdiutil create UDZO DMG"]
    DmgCheck -->|"Yes"| VerifyStage
    Package --> VerifyStage["codesign -dvvv staged copy"]
    VerifyStage --> AuthCheck{"Authority Kaname Local or Dev ID?"}
    AuthCheck -->|"No"| Refuse["Refuse: ad-hoc signed"]
    AuthCheck -->|"Yes"| Backup["backup_app.sh (5 most recent)"]
    Backup --> Swap["mv .new -> destination"]
    Swap --> LSReg["lsregister destination"]
    LSReg --> Open["open destination"]
    Refuse --> End(["Exit 1"])
    Open --> End2(["Done"])
```

**Diagram sources **
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)
- [scripts/build_swiftc.sh:1-183](file://scripts/build_swiftc.sh#L1-L183)
- [scripts/stamp_commit.sh:1-30](file://scripts/stamp_commit.sh#L1-L30)

## Detailed Component Analysis

### The Worktop Topology in `AGENTS.md`

The repository is organized around one integration worktree on `main` plus one detached worktree per agent, each paired with exactly one branch. The top-level worktree stays on `main` and is reserved for integration, review, and release; agents do not operate there.

Rules:

- **1 agent = 1 worktree = 1 branch.** Even read-only investigation opens a `--detach` worktree.
- worktrees share refs, the object database, remote tracking branches, and `refs/stash`; they keep private `HEAD`, index, and working-tree files.
- The same branch cannot be checked out in two worktrees simultaneously — do not use `--force` to bypass this.
- Cross-line collaboration goes only through `commit → integrator merges`; do not use `stash` or uncommitted files.

Agent hard boundaries written verbatim into every agent's prompt:

- Read/write only within their own worktree; do not reference absolute paths under the top-level worktree.
- Never `checkout`, `merge`, or `rebase main`; never `push`; never run `scripts/install.sh`.
- Do not modify `/Applications`, backup directories, or signing keychains.
- Each worktree keeps its own `build/` and `DerivedData/`; sharing incremental build artifacts leaks old resources such as `AppIcon.icns` into the packaged bundle.
- `AGENTS.md`, `scripts/`, icon resources, and CI are shared contracts modified only on the top-level worktree. After `main` advances, rebase your own agent branch onto the latest `main` (do not modify `main` itself).
- Run only `swift test --disable-sandbox` and local builds; cut tasks by layer (`Core/Pure`, `Core/AX`, `Core/Engine`) and keep branches short-lived with small commits.

Integration order performed by a single person, in sequence: **① tests → ② merge → ③ cleanup → ④ reinstall**. Steps ③ and ② belong to the same round; a leftover worktree will hold the branch name and `git worktree list` stops reflecting real work. Step ④ runs only when the merge contained code changes; pure documentation/configuration changes skip reinstall.

```mermaid
flowchart LR
    Main["Top-level worktree<br/>branch main"] --- WT1["Detached worktree<br/>agent/topic"]
    WT1 --> WT1H["Private HEAD + index<br/>plus work-tree files"]
    WT1 -.->|"shared refs / objects / remotes / stash"| Main
    Main -.->|"share"<br/>AGENTS.md / scripts / CI"| WT1
```

**Diagram sources **
- [AGENTS.md:35-117](file://AGENTS.md#L35-L117)

**Section sources**
- [AGENTS.md:35-117](file://AGENTS.md#L35-L117)

### Commit Prefix Conventions and the Changelog Rule

Commit messages use a type prefix: `feat:`, `fix:`, `docs:`, `test:`, `chore:`. The body explains what changed and why. User-visible changes land in `CHANGELOG.md` in the same commit, appended into the `## [Unreleased]` section — if that section already exists, append to it; otherwise create it. Release notes are generated from the commit history.

**Section sources**
- [AGENTS.md:105-113](file://AGENTS.md#L105-L113)

### Test Layout Under `Tests/KanameCoreTests/`

All pure-logic unit tests live directly under `Tests/KanameCoreTests/`, one test class per production file. There is no further nesting by subsystem. Each mapping pair corresponds to a single `*.swift` in `Kaname/Core/Pure` — for example `ComboLookupTests.swift` → `ComboLookup.swift`, `PanelPlacementTests.swift` → `PanelPlacement.swift`, `SearchSessionResetTests.swift` → `SearchSession.swift`, and so on. Tests import only `Foundation`; the module boundary means AppKit, SwiftUI, and `NSWorkspace` are unreachable by construction.

This is why `Package.swift` declares the target path as `Kaname/Core/Pure` and the test target path as `Tests/KanameCoreTests` — everything else is outside both trees and compiles only through the Xcode target.

```mermaid
graph LR
    PureFiles["Kaname/Core/Pure<br/>(Foundation-only)"] --> TestDir["Tests/KanameCoreTests/<br/>one file per type"]
    TestDir --> TestRunner["swift test (XCTest)"]
    PureFiles --> Module["KanameCore library"]
```

**Diagram sources **
- [Package.swift:1-28](file://Package.swift#L1-L28)

**Section sources**
- [Package.swift:1-28](file://Package.swift#L1-L28)

### The 70% Coverage Gate on `Core/Pure`

CI runs coverage on a dedicated leg and reports only `Core/Pure` coverage. The logic:

1. Run `swift test --enable-code-coverage`.
2. Locate the `.xctest` bundle under `swift build --show-bin-path`.
3. Resolve the expected profile at `<bin>/codecov/default.profdata`.
4. Run `xcrun llvm-cov report <test-binary> -instr-profile "$PROFILE" -ignore-filename-regex 'Tests/'` and also export JSON so the `lines.totals.percent` field is stable across column additions.
5. Exit with a non-zero status if the percentage is below 70%.

The gate was hardened as part of the v2.3.0 refactor precisely because the pure code is the only target with a test runner — a drop below the floor must fail the job rather than warn.

**Section sources**
- [.github/workflows/ci.yml:1-118](file://.github/workflows/ci.yml#L1-L118)

### Why `--disable-sandbox` Is Mandatory

Without `--disable-sandbox`, `swift test` raises `sandbox_apply: Operation not permitted` and fails immediately. It is not a slow wait. The cause is that the Xcode build system wraps each compilation in `sandbox-exec`; nested sandboxing is denied in this environment. On macOS 27.3 the host itself returns `sandbox_apply: Operation not permitted`, so even the macro expansion subprocess cannot start, and `xcodebuild` surfaces a misleading "macro implementation could not be found … produced malformed response" while the toolchain's macro libraries are actually intact.

Consequences of forgetting the flag:

- `swift test` fails at once.
- The coverage leg of CI also uses `swift test --enable-code-coverage` without the flag, so it fails identically there unless the host supplies a working sandbox.

Always run `swift test --disable-sandbox`. CI is the final gate and currently executes `swift test` without the flag because its runners provide a usable sandbox; locally you must supply it explicitly.

**Section sources**
- [AGENTS.md:27-34](file://AGENTS.md#L27-L34)
- [scripts/build_release.sh:40-66](file://scripts/build_release.sh#L40-L66)
- [scripts/build_swiftc.sh:1-183](file://scripts/build_swiftc.sh#L1-L183)
- [README.md:369](file://README.md#L369)

### PreviewScenarios and Screenshot Consistency

`Kaname/App/PreviewScenarios.swift` is a screenshot fixture driven by the `KANAME_PREVIEW` environment variable. It drives the app into named states, waits for them to settle, and writes PNGs plus window frames to `/tmp/kaname-shots`. Because it is a fixture, not engine logic, it lives in `App/` rather than next to the engine — `Core/` must not know about AppKit or SwiftUI types. It is deliberately not gated behind `#if DEBUG`, because screenshots are captured from the installed Release build, which is what users have.

The fixture pins language and layout overrides in-memory (`settingsStore.beginPreviewSession()` plus `localization.update(preference: .english)`), so a preview run never leaves English-language strings in `settings.json`. It knows which settings tab each mode should open and which modes require a taller preview window, so screenshots capture fully laid-out content. Re-capture all screenshots from an installed `2.3.4` build against the same fixture commit to keep the panel images consistent.

```mermaid
sequenceDiagram
    participant Dev as "Developer"
    participant App as "Kaname (Release)"
    participant Fixture as "PreviewScenarios"
    participant Store as "SettingsStore"
    participant FS as "/tmp/kaname-shots"

    Dev->>App: launch with KANAME_PREVIEW=<mode>
    App->>Fixture: detect mode and settings tab
    Fixture->>Store: beginPreviewSession()
    Fixture->>Store: pin english locale and layout
    Fixture->>App: build window and views
    Fixture->>App: wait for settle
    Fixture->>FS: write PNGs and frame metadata
    Fixture-->>Dev: ready for review
```

**Diagram sources **
- [Kaname/App/PreviewScenarios.swift:1-80](file://Kaname/App/PreviewScenarios.swift#L1-L80)

**Section sources**
- [Kaname/App/PreviewScenarios.swift:1-80](file://Kaname/App/PreviewScenarios.swift#L1-L80)
- [README.md:26](file://README.md#L26)

## Dependency Analysis

The dependency relationships between the build and support scripts form a strict one-way chain. Nothing depends on `scripts/Info.plist` at runtime beyond `PlistBuddy` edits during the build; `stamp_commit.sh` depends on `git` in the repository root; `code-metrics.py` depends only on standard library modules.

```mermaid
graph TB
    Install["scripts/install.sh"]
    BR["scripts/build_release.sh"]
    BSC["scripts/build_swiftc.sh"]
    Stamp["scripts/stamp_commit.sh"]
    Plist["scripts/Info.plist"]
    Metrics["scripts/code-metrics.py"]
    CI[".github/workflows/ci.yml"]

    Install --> BR
    Install --> BSC
    BR --> Stamp
    BR --> Plist
    BSC --> Stamp
    BSC --> Plist
    Stamp --> Plist
    CI --> BR
    CI --> BR
    Metrics -->|"reviews"| Pure["Core/Pure"]
```

**Diagram sources **
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)
- [scripts/build_swiftc.sh:1-183](file://scripts/build_swiftc.sh#L1-L183)
- [scripts/stamp_commit.sh:1-30](file://scripts/stamp_commit.sh#L1-L30)

**Section sources**
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)
- [scripts/build_swiftc.sh:1-183](file://scripts/build_swiftc.sh#L1-L183)

## Performance Considerations

For day-to-day local iteration:

- Keep `build/` and `DerivedData/` isolated per worktree. Sharing incremental builds carries forward stale `.icns` and other resources into the bundle.
- Prefer layer-by-layer task cuts (`Core/Pure`, `Core/AX`, `Core/Engine`) so each agent runs a small, fast subset of tests.
- When diagnosing a macro-expansion failure, prefer `scripts/build_swiftc.sh Release`, which sidesteps the plugin server entirely; it compiles arm64 only, so it does not produce the universal binary the published DMG expects, but it is sufficient for verifying the source.
- When reviewing churn, run `scripts/code-metrics.py` on a clean root rather than eyeballing diffs; the comment-stripping scanner avoids inflating numbers from comments and the `>` 80-line function table quickly identifies candidates for refactoring.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide

| Symptom | Likely cause | Resolution |
| --- | --- | --- |
| `swift test` fails immediately with `sandbox_apply: Operation not permitted` | Host denies nested sandbox creation; running inside a sandbox. | Always pass `--disable-sandbox`. CI relies on its runners providing a usable sandbox. |
| `xcodebuild` fails with "macro implementation could not be found … produced malformed response" | Swift 6.4 macro plugin subprocess started under `sandbox-exec`; on macOS 27.3 the host rejects the call. | Let `scripts/build_release.sh` probe `sandbox-exec` and pass `OTHER_SWIFT_FLAGS=-disable-sandbox`, or run `scripts/build_swiftc.sh Release`, which loads macros explicitly and never starts a plugin server. |
| Ad-hoc build refuses to install | `install.sh` inspects `codesign -dvvv` output and requires Authority `Kaname Local` or `Developer ID Application`. | Use `scripts/setup_signing.sh` once, then rebuild with a stable identity. Ad-hoc binaries are verification-only. |
| TCC prompts repeat after rebuild | Build had an ad-hoc signature; every compile yields a different cdhash, so macOS treats it as a new app. | Stop using ad-hoc for `/Applications`; use a stable identity so the designated requirement (`identifier com.suliveevil.kaname and certificate root = H<cert>`) does not change. |
| Stale rows in System Settings → Input Monitoring | More than one `.app` registered under the same bundle id from a half-successful install. | `install.sh` stages next to the target, verifies, backs up the prior bundle, removes it, then swaps with `mv`. Only run it once at a time. |
| DMG checksum mismatch in CI | Packaging path regressed downstream of a successful build. | Rerun `./scripts/build_release.sh` on `macos-15` and confirm `shasum -a 256 -c build/Kaname-*.dmg.sha256`. |
| Coverage job fails with "coverage artefacts not found" | `swift test --enable-code-coverage` did not emit `.xctest` or `.profdata`. | Confirm the command completes successfully and `swift build --show-bin-path` points at the right bin directory. |
| Coverage fails below 70% | `Core/Pure` lines dropped below the gate. | Add or extend tests in `Tests/KanameCoreTests/`; the pure layer is the only target with a test runner. |
| Old `.cstemp` inside bundle breaks verification | An interrupted `codesign` left a temp file. | Both `build_release.sh` and `build_swiftc.sh` delete it before verify; re-run the failing step. |

**Section sources**
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)
- [scripts/build_swiftc.sh:1-183](file://scripts/build_swiftc.sh#L1-L183)
- [scripts/stamp_commit.sh:1-30](file://scripts/stamp_commit.sh#L1-L30)
- [.github/workflows/ci.yml:1-118](file://.github/workflows/ci.yml#L1-L118)

## Conclusion

Kaname's development workflow rests on a small number of well-scoped rules. Prepare a full Xcode toolchain on macOS 14+, run `swift test --disable-sandbox` for every test invocation, and use `scripts/build_release.sh` as the primary build, with `scripts/build_swiftc.sh Release` as a guaranteed fallback that sidesteps the Swift macro plugin server. `install.sh` enforces a stable signing policy so TCC grants survive rebuilds and do not multiply stale rows. `stamp_commit.sh` pins the building revision into `Info.plist` before signing, and `code-metrics.py` gives reviewers a single deterministic measurement surface. `AGENTS.md` fixes the worktree topology, commit prefixes, and the changelog rule so contributors never diverge. The 70% coverage gate on `Core/Pure` keeps the pure layer — the only target with a test runner — accountable, and `--disable-sandbox` remains the mandatory local switch. For exhaustive procedures, consult the Test Strategy and CI/Release Process documents.

[No sources needed since this section summarizes without analyzing specific files]

## Appendices

### A. Recommended Local Workflow, Step by Step

1. Ensure a full Xcode is pointed at by `xcode-select`.
2. Create a detached worktree on a fresh branch for the agent session.
3. Run `swift test --disable-sandbox` and make sure it passes.
4. If the Xcode build fails with a macro-related error, run `scripts/build_swiftc.sh Release` to isolate whether the problem is in the sandbox/probe path.
5. Run `./scripts/install.sh` once, in the foreground, outside a sandbox; it skips the build when `KANAME_SKIP_BUILD=1` is set.
6. Re-capture screenshots with `KANAME_PREVIEW=<mode>` against an installed Release build and compare the outputs under `/tmp/kaname-shots`.

**Section sources**
- [AGENTS.md:35-117](file://AGENTS.md#L35-L117)
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)
- [scripts/build_swiftc.sh:1-183](file://scripts/build_swiftc.sh#L1-L183)
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)
- [Kaname/App/PreviewScenarios.swift:1-80](file://Kaname/App/PreviewScenarios.swift#L1-L80)