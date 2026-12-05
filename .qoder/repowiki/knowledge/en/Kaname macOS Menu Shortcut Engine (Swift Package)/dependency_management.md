## Dependency System Overview

Kaname's core library (`KanameCore`) is declared as a **Swift Package** with its manifest at the repository root `Package.swift`. The AppKit application targets are built through `Kaname.xcodeproj/project.pbxproj`; there is no top-level SwiftPM manifest that also declares the App target, so the app layer depends on the pure core only via Xcode project linkage.

There are **no third-party runtime dependencies** — the repo contains no `Package.resolved` file and no lockfile of any kind, meaning every dependency is pinned transitively by SwiftPM resolution rather than by a resolved snapshot.

## Top-level Manifest: `Package.swift`

The package defines one product (`KanameCore`) backed by a single target whose source path is `Kaname/Core/Pure`. Notable policy details embedded in the manifest:

- `swift-tools-version: 6.0`, platform `.macOS(.v14)`.
- The `KanameCore` target enables `.swiftLanguageMode(.v6)` and `.enableExperimentalFeature("StrictConcurrency")` — the manifest comment documents this as an invariant: a new non-`Sendable` decision type fails in this target before it can reach a tap callback.
- A test target `KanameCoreTests` under `Tests/KanameCoreTests` depends only on `KanameCore`.
- There are **no external package dependencies** listed; only the internal target and its test target are present.

## Xcode Project Linkage

The AppKit application target and its sibling targets live inside `Kaname.xcodeproj/project.pbxproj`. This project file is the single place where the Core targets are linked into the runnable app; it therefore implicitly constrains which Core files are compiled against AppKit/UI frameworks versus Pure.

## External Tooling / CI

The GitHub Actions workflow `.github/workflows/ci.yml` drives build + test execution but does not install additional language package managers beyond what the macOS runner provides. It exercises both Debug and Release builds across `macos-15` (oldest supported toolchain) and `macos-26` (newest stable), plus `swift test` coverage gated on a 70% floor for `Core/Pure`.

Distribution tooling references Homebrew (`Distribution/kaname.rb`), which declares a recipe for publishing Kaname as a formula — this is a downstream consumer channel, not a build-time dependency declaration.

## Key Files

| File | Role |
|------|------|
| `Package.swift` | Sole SwiftPM manifest declaring the `KanameCore` library product and its Swift 6 strict-concurrency settings |
| `Kaname.xcodeproj/project.pbxproj` | Xcode project binding AppKit targets to the Core sources |
| `.github/workflows/ci.yml` | CI pipeline entry point exercising both toolchain extremes |
| `Distribution/kaname.rb` | Homebrew cask/template consumed during distribution |
| `scripts/build_release.sh` | Build/release harness invoked by CI |
| `scripts/publish_release.sh` | Publishes a release and reads the release body from `docs/en/releases/<version>.md` |

## Conventions & Constraints Observed

- All shared engine logic is placed under `Kaname/Core/Pure` so that it can be published and depended upon as a standalone Swift Package named `KanameCore`, with zero external runtime dependencies.
- Swift 6 strict concurrency is required in the pure target: the `Package.swift` manifest enforces `.swiftLanguageMode(.v6)` and `.enableExperimentalFeature("StrictConcurrency")` for `KanameCore`, making it the compile boundary that rejects non-`Sendable` decisions early.
- Dependency versions are **not** locked (no `Package.resolved`): the sole pinning surface is the swift-tools-version constraint in `Package.swift`. Any version resolution happens outside this repository. No private registry or `swift-tools-version` override block is configured.
- Tests depend only on `KanameCore`; they do not introduce additional packages.