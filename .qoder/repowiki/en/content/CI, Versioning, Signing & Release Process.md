# CI, Versioning, Signing & Release Process

<cite>
**Referenced Files in This Document**
- [ci.yml](file://.github/workflows/ci.yml)
- [build_release.sh](file://scripts/build_release.sh)
- [build_swiftc.sh](file://scripts/build_swiftc.sh)
- [setup_signing.sh](file://scripts/setup_signing.sh)
- [stamp_commit.sh](file://scripts/stamp_commit.sh)
- [backup_app.sh](file://scripts/backup_app.sh)
- [verify_usage_store_isolation.sh](file://scripts/verify_usage_store_isolation.sh)
- [publish_release.sh](file://scripts/publish_release.sh)
- [install.sh](file://scripts/install.sh)
- [kaname.rb](file://Distribution/kaname.rb)
- [Package.swift](file://Package.swift)
- [RELEASING.md](file://docs/en/RELEASING.md)
- [RELEASES.md](file://docs/en/RELEASES.md)
- [v2.3.5.md](file://docs/en/releases/v2.3.5.md)
- [code-metrics.py](file://scripts/code-metrics.py)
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
This document describes the release engineering procedure that keeps Kaname's macOS builds verifiable, signable, and consistent across toolchains. It ties together GitHub Actions (`ci.yml`), the packaging and signing scripts under `scripts/`, the Homebrew cask template in `Distribution/`, version bump discipline, and the requirement that documentation advances in English–Chinese pairs.

The central policy is: a release must pass dual toolchain verification, warning-as-error builds in both Debug and Release, unit tests, DMG self-checks, and a 70% Core/Pure line-coverage gate before any artifact leaves the tree. Every build path produces the same version source of truth (Xcode project file), stamps its commit into the bundle, preserves TCC consistency through a stable identity keychain, and never ships an ad-hoc build.

## Project Structure
Release-engineering artifacts are deliberately split so each script has one responsibility and can be re-run or replaced without touching others.

```mermaid
graph TB
    subgraph "CI Gate"
        CI[".github/workflows/ci.yml"]
    end

    subgraph "Build & Package"
        BR["scripts/build_release.sh"]
        BS["scripts/build_swiftc.sh"]
        SC["scripts/setup_signing.sh"]
        ST["scripts/stamp_commit.sh"]
    end

    subgraph "Publish"
        PR["scripts/publish_release.sh"]
        RB["Distribution/kaname.rb"]
    end

    subgraph "Safety"
        BA["scripts/backup_app.sh"]
        VI["scripts/verify_usage_store_isolation.sh"]
        IS["scripts/install.sh"]
    end

    CI --> BR
    BR --> BS
    BR --> SC
    BR --> ST
    PR --> BR
    PR --> RB
    PR --> ST
    IS --> BA
    IS --> BR
    VI --> BR
```

**Diagram sources**
- [ci.yml:1-118](file://.github/workflows/ci.yml#L1-L118)
- [build_release.sh:1-200](file://scripts/build_release.sh#L1-L200)
- [build_swiftc.sh:1-188](file://scripts/build_swiftc.sh#L1-L188)
- [publish_release.sh:1-160](file://scripts/publish_release.sh#L1-L160)

**Section sources**
- [ci.yml:1-118](file://.github/workflows/ci.yml#L1-L118)
- [build_release.sh:1-200](file://scripts/build_release.sh#L1-L200)
- [publish_release.sh:1-160](file://scripts/publish_release.sh#L1-L160)

## Core Components
| Component | Role | Key Behaviour |
| --- | --- | --- |
| `ci.yml` | Dual-toolchain gate | Runs on `macos-15` and `macos-26`, Debug + Release with `SWIFT_TREAT_WARNINGS_AS_ERRORS=YES`, `swift test`, DMG packaging self-check on `macos-15`, and Core/Pure coverage >= 70%. |
| `scripts/build_release.sh` | Primary packaging entry | Reads `MARKETING_VERSION`, builds Release `.app`, verifies built-vs-project version, strips stale icons, stamps the commit, codesigns, optional notarization + stapling, then creates a signed UDZO DMG plus `.sha256`. Falls back to `build_swiftc.sh` when the Xcode build system cannot run. |
| `scripts/build_swiftc.sh` | Fallback compiler path | Compiles the same `.swift` sources with `swiftc` using explicit macro plugin libraries, refuses to ship without the sdef, writes version from `project.pbxproj`, stamps the commit, and signs with the stable local identity or falls back to ad-hoc. |
| `scripts/setup_signing.sh` | Stable identity setup | Creates a dedicated keychain at `~/Library/Keychains/kaname-signing.keychain-db`, a 600-passphrase file at `~/.config/kaname/signing/keychain-pass`, and a `Kaname Local` self-signed certificate whose designated requirement does not change across rebuilds. Migrates legacy credentials out of `Application Support`. |
| `scripts/stamp_commit.sh` | About-page provenance | Writes `KanameCommit` (short sha, `-dirty` for unclean trees) into Info.plist before signing; editing the plist after signing would invalidate the signature. |
| `scripts/backup_app.sh` | Atomic install safety | Stages the backup as `.partial`, verifies it with `codesign --strict`, renames atomically, prunes older backups beyond `KANAME_BACKUP_KEEP` (default 5). Names include date, short commit, and identity kind (`local`/`adhoc`/`devid`). |
| `scripts/verify_usage_store_isolation.sh` | Data-race regression guard | Compiles the real `JsonFileStore` with the app's MainActor default isolation and executes a background write, failing if a data race is reported or if the read-back payload differs. |
| `scripts/publish_release.sh` | Release publishing | Rebuilds when the DMG stamp does not match current HEAD, generates notes unless `docs/en/releases/<tag>.md` exists, pins tag to HEAD, uploads the DMG and `.sha256` sidecar, renders `Distribution/kaname.rb` into `build/kaname.rb`, and optionally pushes the tap commit. |
| `scripts/install.sh` | User-facing installer | Builds or stages the app, rejects ad-hoc signatures, backs up the prior install, swaps atomically, and prints rollback steps. |
| `Distribution/kaname.rb` | Homebrew cask template | Declares version/sha256 placeholders filled by the publish script, requires arm64 Sonoma, and documents that first launch is blocked until approved. Template-only block is stripped during rendering. |
| `Package.swift` | Pure target definition | Exposes `KanameCore` from `Kaname/Core/Pure` with Swift 6 language mode and strict concurrency enabled, matching the compiler flags used by CI and the fallback build. |

**Section sources**
- [ci.yml:1-118](file://.github/workflows/ci.yml#L1-L118)
- [build_release.sh:1-200](file://scripts/build_release.sh#L1-L200)
- [build_swiftc.sh:1-188](file://scripts/build_swiftc.sh#L1-L188)
- [setup_signing.sh:1-101](file://scripts/setup_signing.sh#L1-L101)
- [stamp_commit.sh:1-30](file://scripts/stamp_commit.sh#L1-L30)
- [backup_app.sh:1-135](file://scripts/backup_app.sh#L1-L135)
- [verify_usage_store_isolation.sh:1-109](file://scripts/verify_usage_store_isolation.sh#L1-L109)
- [publish_release.sh:1-160](file://scripts/publish_release.sh#L1-L160)
- [install.sh:1-156](file://scripts/install.sh#L1-L156)
- [kaname.rb:1-66](file://Distribution/kaname.rb#L1-L66)
- [Package.swift:1-28](file://Package.swift#L1-L28)

## Architecture Overview
The release pipeline is a chain where each stage gates the next: source version is bumped, warnings fail the job, tests cover logic, the DMG proves packaging works, coverage stays above the floor, then publishing checks its own stamp before creating a tag and pushing assets.

```mermaid
sequenceDiagram
    participant Dev as "Developer"
    participant CI as "GitHub Actions ci.yml"
    participant Build as "build_release.sh"
    participant Fallback as "build_swiftc.sh"
    participant Sign as "setup_signing.sh"
    participant Stamp as "stamp_commit.sh"
    participant Publish as "publish_release.sh"
    participant Hub as "GitHub Releases"
    participant Tap as "Homebrew tap"

    Dev->>CI: push / PR / workflow_dispatch
    CI->>CI: xcodebuild Debug SWIFT_TREAT_WARNINGS_AS_ERRORS=YES
    CI->>CI: xcodebuild Release SWIFT_TREAT_WARNINGS_AS_ERRORS=YES
    CI->>CI: swift test
    CI->>Build: verify packaging (DMG only on macos-15)
    Build->>Stamp: stamp commit into Info.plist
    Build->>Sign: find Kaname Local identity
    Build->>Build: codesign app, optional notarytool + stapler
    Build->>Build: hdiutil UDZO DMG + .sha256
    CI->>CI: llvm-cov report Core/Pure >= 70%
    CI-->>Dev: pass / fail per-os matrix leg
    Dev->>Publish: ./scripts/publish_release.sh
    Publish->>Build: rebuild if build/.release-stamp != HEAD
    Publish->>Hub: gh release create DMG + sha256
    Publish->>Tap: render Distribution/kaname.rb, copy Casks/kaname.rb, commit/push
```

**Diagram sources**
- [ci.yml:1-118](file://.github/workflows/ci.yml#L1-L118)
- [build_release.sh:1-200](file://scripts/build_release.sh#L1-L200)
- [build_swiftc.sh:1-188](file://scripts/build_swiftc.sh#L1-L188)
- [publish_release.sh:1-160](file://scripts/publish_release.sh#L1-L160)
- [stamp_commit.sh:1-30](file://scripts/stamp_commit.sh#L1-L30)
- [setup_signing.sh:1-101](file://scripts/setup_signing.sh#L1-L101)

## Detailed Component Analysis

### GitHub Actions CI Gate
`ci.yml` defines a single `build-and-test` job with `fail-fast: false`, meaning each OS reports independently so a regression on one toolchain is visible rather than swallowed by cancellation of the other. The matrix spans `macos-15` (oldest supported toolchain) and `macos-26` (newest stable), because toolchain-only failures sit exactly in that gap — historically v2.2.0-only type-check timeouts on 16.4 and actor-isolation warnings only on 26+.

Each leg performs:
1. Checkout and `xcodebuild -version` / `swift --version` diagnostic output.
2. Debug build with `CODE_SIGNING_ALLOWED=NO` and `SWIFT_TREAT_WARNINGS_AS_ERRORS=YES`, with error summary captured via `::error`.
3. Release build with the same warning flag, capturing the last 40 lines; `pipefail` prevents a hidden failure behind `tail`.
4. `swift test`.
5. DMG packaging self-check only on `macos-15`: runs `./scripts/build_release.sh` and validates the produced checksum against `build/Kaname-*.dmg.sha256`. This catches broken packaging at CI time instead of at publish.
6. Coverage gate: runs `swift test --enable-code-coverage`, locates the `.xctest` bundle, resolves the executable inside it, and runs `llvm-cov report` excluding `Tests/`. Percent is extracted from the JSON export format (robust against column drift) and compared against 70%. A drop below the floor fails the job rather than emitting a warning.

The 70% floor applies specifically to `Core/Pure`, which is the only target with a test runner and therefore the only layer whose coverage is meaningful.

```mermaid
flowchart TD
    Start(["CI job starts"]) --> Matrix["Matrix: macos-15, macos-26"]
    Matrix --> CheckOut["Checkout repository"]
    CheckOut --> Toolchain["Show xcodebuild / swift versions"]
    Toolchain --> Debug["xcodebuild Debug<br/>SWIFT_TREAT_WARNINGS_AS_ERRORS=YES<br/>CODE_SIGNING_ALLOWED=NO"]
    Debug --> DebugOK{"Build succeeded?"}
    DebugOK -->|No| DebugFail["Extract error summary, raise ::error, exit non-zero"]
    DebugOK -->|Yes| Release["xcodebuild Release<br/>SWIFT_TREAT_WARNINGS_AS_ERRORS=YES"]
    Release --> Tests["swift test"]
    Tests --> DmgCheck{"matrix.os == 'macos-15'?"}
    DmgCheck -->|Yes| RunBuildRelease["./scripts/build_release.sh"]
    RunBuildRelease --> ShaCheck["shasum -a 256 -c build/Kaname-*.dmg.sha256"]
    DmgCheck -->|No| Coverage
    ShaCheck --> Coverage["swift test --enable-code-coverage"]
    Coverage --> Report["llvm-cov report excluding Tests/"]
    Report --> Threshold{"lines percent >= 70?"}
    Threshold -->|No| CoverageFail["::error title=coverage... exit 1"]
    Threshold -->|Yes| Done(["Job passes"])
    DebugFail --> Done
    CoverageFail --> Done
```

**Diagram sources**
- [ci.yml:1-118](file://.github/workflows/ci.yml#L1-L118)

**Section sources**
- [ci.yml:1-118](file://.github/workflows/ci.yml#L1-L118)

### Packaging Script: `build_release.sh`
`build_release.sh` is the single authoritative packaging entry. Its responsibilities, in order:

- Locate root directory, require `xcodebuild`, and fall back `DEVELOPER_DIR` to `/Applications/Xcode.app` then `/Applications/Xcode-beta.app` when `xcodebuild -version` fails in an unusual state (command-line-tools path).
- Read `MARKETING_VERSION` from `project.pbxproj`; derive `build/DerivedData`, the Release `.app`, and the expected DMG name.
- Probe `sandbox-exec`. If unavailable (macOS 27.3 rejects nested sandbox), append `-disable-sandbox` so the Swift macro plugin subprocess can start. The project sets no custom `OTHER_SWIFT_FLAGS`, so the command-line value merges cleanly.
- Attempt the standard `xcodebuild` path. On failure, emit a human-readable message and invoke the fallback path described below. After a successful fallback, mirror the manual `.app` into the DerivedData product path so later steps and `install.sh` read a consistent location.
- Verify the built bundle's `CFBundleShortVersionString` against the project's `MARKETING_VERSION`; mismatch aborts immediately to avoid producing a `Kaname-.dmg` or a release tag pointing at a different binary.
- Prune stale `.icns` resources from `Resources`, keeping only the icon declared in the built plist. This must run before stamping and signing, otherwise the old icon would be covered by the signature.
- Stamp the commit with `stamp_commit.sh`.
- Delete leftover `.cstemp` files left by interrupted `codesign` calls (they break subsequent `codesign --verify`).
- Resolve the signing identity in priority order: `KANAME_SIGN_IDENTITY` env, then `codesigning` identities in the login keychain, then the dedicated `kaname-signing.keychain-db` keychain (the `Kaname Local` identity). Unlock the keychain using the passphrase file at `~/.config/kaname/signing/keychain-pass`, also reading the legacy location until migration runs.
- With `Kaname Local` identity, sign runtime-enabled but skip Apple timestamp services (offline builds must succeed); with Developer ID, sign with `--timestamp`. Ad-hoc fallback prints a warning.
- Strictly verify the signed app with `codesign --verify --strict --verbose=2`.
- Optional notarization: zip the app, submit with `notarytool` keyed on `KANAME_NOTARY_PROFILE`, staple the result, then deep-verify again.
- DMG creation: copies the app into a staging folder, adds an `/Applications` symlink, removes any existing DMG, and creates a UDZO archive named `Kaname-<VERSION>.dmg`. It then computes and persists the SHA-256 into `build/Kaname-<VERSION>.dmg.sha256`.

A released DMG carries its own checksum, and `ci.yml` on `macos-15` checks it, so a broken packaging path cannot escape into production.

**Section sources**
- [build_release.sh:1-200](file://scripts/build_release.sh#L1-L200)

### Fallback Compiler Path: `build_swiftc.sh`
When the Xcode build system refuses to compile (notably when `sandbox-exec` denies nested sandboxing), `build_swiftc.sh` compiles directly with `swiftc`. It:

- Requires an Xcode developer directory; errors as "no Xcode developer directory" rather than an opaque `swiftc: No such file or directory`, since Command Line Tools lack `libSwiftUIMacros`.
- Selects the template `Info.plist` from `$ROOT/scripts/Info.plist` first, falling back to an installed app's plist. A previously-installed template used to make the build depend on its own output; that coupling is removed by preferring the repo copy.
- Sets optimization flags: `-Onone -g` for Debug, `-O -whole-module-optimization` for Release.
- Invokes `swiftc` with the exact concurrency settings the project uses: `-default-isolation MainActor`, `-strict-concurrency=complete`, and the three upcoming features (`NonisolatedNonsendingByDefault`, `MemberImportVisibility`, `InferIsolatedConformances`), explicitly loading `libSwiftUIMacros.dylib`, `libSwiftMacros.dylib`, and `libObservationMacros.dylib` so macros expand without the plugin server.
- Copies `Kaname.sdef` into the bundle's Resources; refuses to build without it because AppleScript registration would be unusable.
- Overwrites `CFBundleShortVersionString` / `CFBundleVersion` from `project.pbxproj` rather than trusting the template, eliminating the class of bug where the fallback bundle advertised an older release version than the About page.
- Compiles the icon through `actool` when the `.icon` catalog and asset catalog are present, generating a unified `Assets.car` for both the app icon and the `MenuBarIcon`. A failed actool is only a warning, not a fatal error.
- Calls `stamp_commit.sh` before signing, so the commit is embedded early.
- Signs with `Kaname Local` when available in the dedicated keychain; otherwise ad-hoc. An ad-hoc build prints guidance and must not be installed into `/Applications`.
- Performs a strict verification at the end.

Because both paths compile the same sources with the same language and concurrency settings, they report the same diagnostics and remain warning-free. The Xcode path produces a universal binary; the fallback path targets arm64 only.

**Section sources**
- [build_swiftc.sh:1-188](file://scripts/build_swiftc.sh#L1-L188)

### Signing: `setup_signing.sh`
The stable local identity is the linchpin of TCC consistency. `setup_signing.sh`:

- Uses `Kaname Local` by default (`KANAME_SIGNING_NAME`).
- Resolves credential locations: passphrase file at `${XDG_CONFIG_HOME:-$HOME/.config}/kaname/signing/keychain-pass`, keychain at `~/Library/Keychains/kaname-signing.keychain-db`.
- Migrates legacy credentials out of `~/Library/Application Support/Kaname/signing/` (moved by a future `--zap`) while preserving the new location, so build scripts continue working during the transition window.
- Refuses to proceed if an identity with the same name already exists outside the dedicated keychain, directing the user to follow the documented move steps instead of creating a duplicate certificate.
- Generates a random base64 passphrase (or reads the existing one), creates the keychain if absent, sets a 12-hour auto-lock (`-t 43200`), and unlocks it with the passphrase file. The passphrase file is written with mode `600` and must never be committed.
- Generates an RSA-2048 self-signed certificate valid for 3650 days with `digitalSignature` and `codeSigning` extensions, imports both the certificate and private key, configures the key partition list for `apple-tool:,apple:,codesign:`, and marks the cert trusted if possible.
- Appends the dedicated keychain to the user search list rather than replacing it, so the previous (rollback) keychain stays usable until old backups age out.

The designated requirement (`identifier com.suliveevil.kaname and certificate root = …`) does not change between rebuilds, so the Accessibility grant survives every rebuild on the same machine and keychain.

**Section sources**
- [setup_signing.sh:1-101](file://scripts/setup_signing.sh#L1-L101)

### Commit Stamping: `stamp_commit.sh`
`stamp_commit.sh` receives a `.app` bundle path and writes `KanameCommit` into its Info.plist. Before modifying the plist it clears the old value, computes the short sha from the repository root, and appends `-dirty` if either the working tree or staged area has changes. Calling it before `codesign` is mandatory: editing a signed bundle's plist invalidates the signature and causes launch failures under strict verification.

**Section sources**
- [stamp_commit.sh:1-30](file://scripts/stamp_commit.sh#L1-L30)

### Backup & Rollback: `backup_app.sh`
`backup_app.sh` protects against a failed install leaving the user without a working app. It:

- Validates the input path and asserts `KANAME_BACKUP_KEEP` is a positive integer.
- Derives a backup filename including a UTC timestamp, the commit stored in the bundle (`KanameCommit`), and the identity kind derived from `codesign -dvvv` (`devid` for `Developer ID Application`, `local` for `Kaname Local`, `adhoc` otherwise).
- Avoids collisions within the same second by appending `-2`.
- Enumerates backups under the backup root (defaults to `~/Library/Application Support/Kaname/backups`), sorts them lexicographically (which is chronological by prefix), and computes how many oldest ones should be pruned once the new one is added.
- In dry-run mode (`KANAME_DRY_RUN=1`), prints the would-be destination, keep count, root, and prune plan without writing anything.
- Performs an atomic rename from `.partial` to the final name only after `codesign --verify --strict` succeeds on the copied content; on failure the partial is deleted and the script exits non-zero so nothing is kept.
- Prunes backups exceeding the retention limit, printing each removal to stderr and returning the kept path on stdout.

Backups must live outside `/Applications` because LaunchServices registers every copy under the same bundle identifier and an ad-hoc copy obtains its own TCC identity.

**Section sources**
- [backup_app.sh:1-135](file://scripts/backup_app.sh#L1-L135)

### Usage Store Isolation Verification: `verify_usage_store_isolation.sh`
Usage statistics are written off the main actor by a utility queue worker. Because `JsonFileStore` inherits the app's `-default-isolation MainActor` setting, an unannotated store created on the main thread becomes MainActor-isolated, and running a method from the background worker triggers Swift's runtime executor check (EXC_BREAKPOINT). The guard:

- Locates `swiftc` via the configured `KANAME_XCODE`, then copies `DataDirectory.swift` and `DiagModel.swift` into a temp directory alongside a minimal stub `Diag` enum and a `main.swift` that instantiates `JsonFileStore`, creates a work item in a nonisolated context mirroring `UsageStore.makeWriteItem`, schedules it on `com.suliveevil.kaname.usage-write` with a 50 ms delay, and waits on a semaphore.
- Loads and saves a `SamplePayload` over that background write, asserting round-trip equality and timing out after five seconds.
- Compiles with the app's exact settings: `-O -warnings-as-errors`, `-default-isolation MainActor`, `-Xfrontend -strict-concurrency=complete`, plus the three upcoming features. A regression surfaces as either a compiler warning (fatalised by `-warnings-as-errors`) or a runtime "data race detected" line.

**Section sources**
- [verify_usage_store_isolation.sh:1-109](file://scripts/verify_usage_store_isolation.sh#L1-L109)

### Publishing: `publish_release.sh`
`publish_release.sh` is the point of no return. It:

- Reads `MARKETING_VERSION` and forms `<tag>` `v<version>`, the expected DMG path `build/Kaname-<VERSION>.dmg`, and the hand-written notes path `docs/en/releases/<tag>.md`.
- Verifies `gh auth status`; without authentication it exits with the `gh auth login` instruction.
- Checks `build/.release-stamp` against `<version> <HEAD>`. If the DMG is missing or stale — i.e. an unchanged version after a fix would otherwise publish the previous build — it rebuilds via `build_release.sh`. A stamped-but-different HEAD warns that the DMG may contain uncommitted code.
- Generates notes on demand by diffing commits since the previous tag; the current tag may already point at HEAD on a retry, in which case it describes the parent so generated notes still cover this release rather than being empty.
- Refuses to tag or publish if a local tag already points elsewhere than HEAD, requiring deliberate recreation.
- Pushes the tag, trying HTTPS origin first then falling back to SSH.
- Creates the release with `gh release create`, pinning `--repo suliveevil/kaname` so a Voltline remote on the clone does not land releases in the wrong repository. It uploads the DMG, then separately uploads `Kaname-<version>.dmg.sha256` — the sidecar README instructs users to verify against. Supports `--prerelease`.
- Renders `Distribution/kaname.rb` into `build/kaname.rb`, substituting `__VERSION__` and `__SHA256__` and stripping the `TEMPLATE-ONLY-BEGIN`/`TEMPLATE-ONLY-END` block. It validates that both replacements were consumed and the template block was stripped, guarding against placeholder leakage.
- If `KANAME_TAP_DIR` points at a git checkout of `suliveevil/homebrew-tap`, copies the rendered cask to `Casks/kaname.rb`, commits `kaname <version>`, and pushes. Without it, prints the exact commands needed to update the tap manually. The comment in the script explains why the tap commit must come *after* the release assets exist: pushing first makes every `brew install` a 404 until the asset lands.

**Section sources**
- [publish_release.sh:1-160](file://scripts/publish_release.sh#L1-L160)

### Installer: `install.sh`
`install.sh` is the convenience path for developers and reviewers. It:

- Accepts `KANAME_INSTALL_PATH` (default `/Applications/Kaname.app`), validating it ends in `.app` and refusing obvious traps like `/`. 
- Either builds via `build_release.sh` (with `KANAME_SKIP_DMG=1`) or, when `SANDBOX` failures occur, falls back to `build_swiftc.sh Release`. `KANAME_SKIP_BUILD=1` installs a prebuilt `build/manual/Kaname.app` instead.
- Stops running instances by bundle identifier (`com.suliveevil.kaname`), polling `pgrep` with a timeout, and terminating only if still alive — avoiding `pkill -f` which matches any process containing the path, such as a build copy.
- Stages the app at `DEST.new`, strictly verifies its signature, and rejects it outright if the signature authority is neither `Kaname Local` nor `Developer ID Application`. The rejection message instructs the user to run `setup_signing.sh`.
- Backs up the previously installed bundle via `backup_app.sh`, then atomically moves the stage into place. On move failure, restores the backup.
- Refreshes LaunchServices registration and launches the app, printing confirmation that the stable identity preserves the Accessibility grant and the exact rollback steps for the just-installed build.

**Section sources**
- [install.sh:1-156](file://scripts/install.sh#L1-L156)

### Homebrew Cask: `Distribution/kaname.rb`
`Distribution/kaname.rb` is a cask *template*. Its `version` and `sha256` fields contain placeholders filled by the publish script; the template-only comment block between markers is stripped during rendering, so the published cask contains no internal commentary. It declares:

- `url` resolving to `https://github.com/suliveevil/kaname/releases/download/v#{version}/Kaname-#{version}.dmg`, mirroring `build_release.sh`'s naming convention exactly.
- `depends_on macos: :sonoma` matching `LSMinimumSystemVersion` in `scripts/Info.plist`, and `depends_on arch: :arm64` reflecting the supported configuration. The comment records that the DMG is universal but Intel is deliberately untested.
- `livecheck` strategy `:github_latest`, `app "Kaname.app"`, quit/login-item uninstall entries, and caveats explaining that the local certificate means first launch is blocked and must be approved in System Settings → Privacy & Security. The `zap` stanza lists the application support, caches, logs, preferences, and saved state directories — deliberately *excluding* the signing passphrase, which belongs to the keychain.

**Section sources**
- [kaname.rb:1-66](file://Distribution/kaname.rb#L1-L66)

### Version Bump Discipline and Documentation Pairing
Two rules govern version evolution:

1. **Single source of truth.** Set `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `Kaname.xcodeproj/project.pbxproj`, and ensure the corresponding entry exists under `[Unreleased]` in `CHANGELOG.md`. Both build paths consume the project file: Xcode reads it directly, and `build_swiftc.sh` overwrites the plist values from it — the reverse direction does not happen, so bumping only the plist produced a fallback build advertising the previous release.
2. **Docs advance in pairs.** `docs/en/RELEASES.md` cross-links `docs/zh-CN/RELEASES.md`, and every per-release note under `docs/en/releases/<tag>.md` includes a `Chinese(...)` link referencing `../../zh-CN/releases/<tag>.md`. When adding prose about user-facing behaviour changes, copy the engine description from the source rather than from previous notes; do not leave English text without the Chinese counterpart.

Release notes live in two places: the merged narrative in `docs/en/RELEASES.md` (and its Chinese twin) plus optional hand-written per-release bodies at `docs/en/releases/<tag>.md` and `docs/zh-CN/releases/<tag>.md`. Hand-written bodies win over the commit-derived body during publishing.

**Section sources**
- [RELEASING.md:1-200](file://docs/en/RELEASING.md#L1-L200)
- [RELEASES.md:1-181](file://docs/en/RELEASES.md#L1-L181)
- [v2.3.5.md:1-78](file://docs/en/releases/v2.3.5.md#L1-L78)
- [kaname.rb:1-66](file://Distribution/kaname.rb#L1-L66)

### Why Ad-Hoc Builds Must Never Ship
Ad-hoc signing embeds a cdhash that changes on every compile. macOS therefore treats each ad-hoc rebuild as a brand-new application and prompts for permissions again, piling stale entries in System Settings under Input Monitoring and Accessibility. `install.sh` actively rejects ad-hoc binaries from entering `/Applications`, and `backup_app.sh` labels backups with `adhoc` precisely so that restoring one asks for permission again rather than silently granting something to the wrong identity. A DMG built ad-hoc also cannot be submitted to notarytool, so it will be quarantined for every user. The only correct use is temporary verification in a disposable directory; shipping it breaks TCC consistency and hides the fact that the distributed artifact will not behave like the checked-in build.

**Section sources**
- [install.sh:1-156](file://scripts/install.sh#L1-L156)
- [backup_app.sh:1-135](file://scripts/backup_app.sh#L1-L135)
- [build_release.sh:1-200](file://scripts/build_release.sh#L1-L200)

## Dependency Analysis

```mermaid
graph LR
    PBX["project.pbxproj"] --> BR["build_release.sh"]
    PBX --> BS["build_swiftc.sh"]
    PBX --> IS["install.sh"]
    BR --> ST["stamp_commit.sh"]
    BR --> SC["setup_signing.sh"]
    BS --> ST
    BS --> SC
    BR --> DMG["build/Kaname-*.dmg + .sha256"]
    PR["publish_release.sh"] --> DMG
    PR --> RB["Distribution/kaname.rb"]
    PR --> STAMP["build/.release-stamp"]
    CI["ci.yml"] --> BR
    CI --> TEST["swift test"]
    CI --> COV["llvm-cov report"]
    IS --> BA["backup_app.sh"]
```

**Diagram sources**
- [ci.yml:1-118](file://.github/workflows/ci.yml#L1-L118)
- [build_release.sh:1-200](file://scripts/build_release.sh#L1-L200)
- [build_swiftc.sh:1-188](file://scripts/build_swiftc.sh#L1-L188)
- [publish_release.sh:1-160](file://scripts/publish_release.sh#L1-L160)

Coupling is intentionally shallow: `build_release.sh` orchestrates the build, stamping, signing, and DMG steps but delegates credential management to `setup_signing.sh` and identity lookups to `security`. `publish_release.sh` depends only on the artefacts produced by `build_release.sh` plus the cask template. The only shared mutable inputs are `project.pbxproj` (version source), `build/.release-stamp` (provenance), and `build/Kaname-*.dmg{,.sha256}` (artefacts). Circular dependencies are avoided by having the installer and publisher both call the packaging script rather than sharing internals.

**Section sources**
- [build_release.sh:1-200](file://scripts/build_release.sh#L1-L200)
- [publish_release.sh:1-160](file://scripts/publish_release.sh#L1-L160)
- [build_swiftc.sh:1-188](file://scripts/build_swiftc.sh#L1-L188)

## Performance Considerations
- CI runs the full suite twice per change (two hosts × debug + release × tests) with a 30-minute per-leg timeout. `fail-fast: false` means both legs always complete so the failure signal is attributable to the correct toolchain.
- The DMG check is pinned to `macos-15` only, halving packaging work in CI while still exercising the path on the oldest supported toolchain.
- Coverage is computed once per job against the most expensive test bundle found under `swift build --show-bin-path`, and the JSON export form is used deliberately so `llvm-cov` column churn does not destabilize the threshold calculation.
- `build_release.sh` is incremental through `xcodebuild` but aggressively prunes stale `.icns` files and leftover `.cstemp` artifacts to prevent silent degradation across repeated runs.
- The fallback `swiftc` path avoids the Swift macro plugin server entirely, trading a universal binary for a faster, arm64-only compilation on hosts where `sandbox-exec` is rejected.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide
| Symptom | Likely Cause | Resolution |
| --- | --- | --- |
| `xcodebuild requires full Xcode (Command Line Tools are not enough)` | `DEVELOPER_DIR` points at Command Line Tools | Run `sudo xcode-select -s /Applications/Xcode.app`; `build_release.sh` will try Xcode and Xcode-beta automatically when `xcodebuild -version` fails. |
| `sandbox-exec: sandbox_apply: Operation not permitted` (during macro expansion) | Host does not allow nested sandboxing | `build_release.sh` detects this and appends `-disable-sandbox`; if the Xcode build still fails, the script falls back to `build_swiftc.sh`. |
| `macro implementation could not be found … produced malformed response` | Macro plugin server sandbox exited without answering | Caused by the same condition above; `-disable-sandbox` lets the host supply the required subprocesses. |
| `MARKETING_VERSION (...) does not match the built bundle (...)` | Version bumped in only one place | Bump both `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.pbxproj`; the DMG step refuses to continue until they agree. |
| `error: Kaname.sdef missing` | Resource phase missing in a raw build | Ensure `Kaname/Kaname.sdef` exists; `build_swiftc.sh` refuses to ship without it. |
| `error: the staged build is ad-hoc signed; refusing to install it.` | Missing or misplaced identity | Run `./scripts/setup_signing.sh` once, then rebuild; see the signing section for passphrase permissions. |
| `error: ... no swiftc under $X` | `KANAME_XCODE` points at an incomplete installation | Point `KANAME_XCODE` at a full Xcode.app, not Command Line Tools. |
| `evidence invalid or unsupported format for signature` after interrupting signing | Leftover `.cstemp` file from a prior `codesign` | Deleted automatically by `build_release.sh`; if still present, `find "$APP" -name '*.cstemp' -print -delete`. |
| `spctl -a ... fails` for local builds | Expected for `Kaname Local` identity — it is not notarized | Use `codesign -dv` and `codesign --verify` instead; mark releases local rather than forcing notarization. |
| `lipo -info ...` shows arm64 only | Fallback `swiftc` path selected | Only the Xcode path produces a universal binary; resolve the sandbox issue so the Xcode path succeeds. |
| Tag mismatch during publish | Tag already exists pointing elsewhere | Recreate the tag deliberately; `publish_release.sh` refuses to overwrite. |
| `gh: Could not resolve host` | Missing SSH credential helper | The script tries HTTPS first and falls back to `git@github.com:suliveevil/kaname.git`. |
| Cask audit fails | Placeholder not substituted or template block leaked | Both are caught as hard errors in the render step; inspect `build/kaname.rb` and confirm `_VERSION_` and `_SHA256_` are gone. |
| Backup pruned too aggressively | `KANAME_BACKUP_KEEP` set low | Raise the variable; defaults keep the five newest. |
| TCC grants disappear after reinstall | Identity changed (second certificate created) | Use `scripts/setup_signing.sh`; it refuses to create a duplicate identity and migrates legacy credentials instead. |
| Homebrew cask points at 404 | Tap pushed before assets landed | The script requires the `.sha256` sidecar and comments explain ordering; push the tap *after* the release assets exist. |

**Section sources**
- [build_release.sh:1-200](file://scripts/build_release.sh#L1-L200)
- [build_swiftc.sh:1-188](file://scripts/build_swiftc.sh#L1-L188)
- [setup_signing.sh:1-101](file://scripts/setup_signing.sh#L1-L101)
- [publish_release.sh:1-160](file://scripts/publish_release.sh#L1-L160)
- [install.sh:1-156](file://scripts/install.sh#L1-L156)
- [backup_app.sh:1-135](file://scripts/backup_app.sh#L1-L135)

## Conclusion
The release process is designed so that a broken build, a misaligned version, an unsigned app, or a DMG that does not match its checksum all fail *before* a tag or asset ever touches the internet. Dual toolchain verification and warning-as-error flags catch regressions at the boundary of supported toolchains; the 70% Core/Pure coverage gate ensures the pure layer — the only one with a test runner — cannot silently lose protection. The stable `Kaname Local` keychain, backed by a 600-passphrase file, is what keeps the Accessibility grant alive across rebuilds, while the `-dirty` commit stamp, the `.release-stamp` provenance marker, and the `KanameCommit` Info.plist field guarantee that any shipped binary can be traced back to exactly one tree. Ad-hoc builds have a narrowly scoped, verified-only role and are actively blocked from installation and distribution.

## Appendices

### Pre-Release Checklist
- [ ] `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` set in `Kaname.xcodeproj/project.pbxproj`.
- [ ] `CHANGELOG.md` has entries under `[Unreleased]` for the upcoming version.
- [ ] `docs/en/RELEASES.md` and `docs/zh-CN/RELEASES.md` advance together; per-release pair `docs/en/releases/<tag>.md` ↔ `docs/zh-CN/releases/<tag>.md` exists when prose is needed.
- [ ] `./scripts/setup_signing.sh` has run and the identity appears in `~/Library/Keychains/kaname-signing.keychain-db` (`Kaname Local`).
- [ ] Passphrase file at `~/.config/kaname/signing/keychain-pass` exists and has mode `600`; the `signing/` directory has mode `700`.
- [ ] `swift test` and `swift test --disable-sandbox` pass.
- [ ] `scripts/verify_usage_store_isolation.sh` passes (no data race, clean compile).
- [ ] `./scripts/build_release.sh` produces a signed `.app`, a signed UDZO DMG, and `build/Kaname-<version>.dmg.sha256`.
- [ ] `codesign -dv --verbose=4` and `codesign --verify --strict` pass on the built `.app`.
- [ ] `lipo -info` confirms the intended architectures.
- [ ] For non-local releases: `spctl -a -vv` passes (Developer ID) and `xcrun stapler validate` passes (notarized).
- [ ] `./scripts/install.sh` installs, signs with a stable identity, and the smoke checklist (trigger panel, narrow with ⌘, run menu item, copy menu item, open palette with `/`, switch scope, export Markdown, search+Return, open Settings, inspect Statistics and Conflicts tabs) passes.
- [ ] `gh auth status` is authenticated.

### Post-Release Verification
- [ ] `gh release view <tag>` shows the DMG and `Kaname-<version>.dmg.sha256` sidecar.
- [ ] Users can verify with `shasum -a 256 -c Kaname-<version>.dmg.sha256`.
- [ ] `brew audit --cask --strict suliveevil/tap/kaname` passes.
- [ ] `brew info --cask suliveevil/tap/kaname` reflects the new version.
- [ ] First launch approval prompt resolves; the Accessibility grant is remembered on rebuild.
- [ ] `brew upgrade --cask kaname` downloads the fresh copy without a 404.

### Rollback Steps
- [ ] Quit the app: `osascript -e 'tell application id "com.suliveevil.kaname" to quit'; sleep 2`.
- [ ] Copy the latest backup into place:
  ```sh
  rm -rf /Applications/Kaname.app.new && ditto "<backup.app>" /Applications/Kaname.app.new
  rm -rf /Applications/Kaname.app && mv /Applications/Kaname.app.new /Applications/Kaname.app
  open /Applications/Kaname.app
  ```
- [ ] Confirm the restored build with `/usr/libexec/PlistBuddy -c "Print :KanameCommit" /Applications/Kaname.app/Contents/Info.plist`.
- [ ] Backups older than `KANAME_BACKUP_KEEP` are managed by `scripts/backup_app.sh` pruning; adjust with `KANAME_BACKUP_KEEP=N`.
- [ ] To roll back the pre-rename app: quit `com.suliveevil.kaname`, remove `/Applications/Kaname.app` first (so two event taps cannot run concurrently), and copy the `KagiPeek-*.app` backup from `~/Library/Application Support/Kaname/backups/` to `/Applications/KagiPeek.app`, launching it with `com.voltline.kagipeek`.
- [ ] A bad release should be withdrawn by deleting the GitHub release and marking the tag withdrawn; the DMG is immutable, so publish a new patch version instead of replacing the asset.

[No sources needed since this section summarizes procedural steps without analyzing specific files]