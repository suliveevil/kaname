## Overview

Kaname is built and distributed as a native macOS AppKit application using **Xcode (`xcodebuild`) with an `.xcodeproj`**, while the pure engine lives in a top-level **Swift Package `Package.swift`** used for unit tests and static analysis. The build toolchain is driven by scripts under `scripts/`, invoked from CI (`.github/workflows/ci.yml`) and manually by release engineers, producing a signed DMG published to GitHub Releases and a rendered Homebrew cask.

## Key files and packages

- `Package.swift` — declares product `KanameCore` (target path `Kaname/Core/Pure`), the Swift 6 strict-concurrency target and its XCTest runner `KanameCoreTests`. This is the only SPM entry point and is what CI uses via `swift test` / `swift build` for code coverage.
- `Kaname.xcodeproj/project.pbpjproj` — contains the `MARKETING_VERSION` definition that every script reads via `sed`; this is the single source of truth for the version string.
- `.github/workflows/ci.yml` — two-matrix CI job on `macos-15` and `macos-26`, runs Debug + Release `xcodebuild -scheme Kaname`, then `swift test`, then packaging verification and a 70% Core/Pure line-coverage floor via `llvm-cov`.
- `scripts/build_release.sh` — builds Release `.app`, stamps commit into Info.plist, codesigns (Developer ID / local identity / ad-hoc), optionally notarizes with `notarytool`, creates UDZO DMG with a SHA-256 sidecar, and falls back to `scripts/build_swiftc.sh` when macro expansion sandbox fails.
- `scripts/stamp_commit.sh` — writes the short git commit (with `-dirty` suffix when working tree differs from HEAD) into `Info.plist` key `KanameCommit` before signing.
- `scripts/publish_release.sh` — reuses the stamped DMG if it matches current `MARKETING_VERSION` + HEAD, generates or consumes per-release notes under `docs/en/releases/vX.Y.Z.md`, creates/pushes an annotated tag, publishes assets (DMG + `.sha256`) via `gh release`, renders `Distribution/kaname.rb` into `build/kaname.rb`, and optionally pushes to the brew tap via `KANAME_TAP_DIR`.
- `scripts/setup_signing.sh` — creates the stable self-signed `Kaname Local` identity used in `scripts/build_release.sh`.
- `scripts/install.sh`, `scripts/backup_app.sh`, `scripts/generate_icon.py`, `scripts/code-metrics.py` — supporting developer/release utilities consumed by the build/release flow.
- `Distribution/kaname.rb` — templated Homebrew cask (with `__VERSION__` / `__SHA256__` placeholders and a `TEMPLATE-ONLY-BEGIN|END` block stripped during rendering).

## Architecture and conventions

- **Dual build surfaces**: the AppKit app is always compiled through Xcode (`xcodebuild -project Kaname.xcodeproj -scheme Kaname`). The Swift Package is a *separate surface* used exclusively for `swift test`, code coverage, and strict-concurrency validation; it does not produce the shipped binary.
- **Version source of truth**: `MARKETING_VERSION` inside `project.pbpjproj` is parsed at script runtime, then validated against `CFBundleShortVersionString` read from the baked Info.plist — any drift fails the build. The same value names the DMG and the GH tag (`v${VERSION}`).
- **Signing chain**: identity resolution prefers `$KANAME_SIGN_IDENTITY`, otherwise the Developer ID identity, otherwise the stable self-signed `Kaname Local` key (from `KANAME_SIGNING_KEYCHAIN`), otherwise `codesign --sign -` ad-hoc. Developer-ID builds use Apple timestamp service; local/self-signed builds skip it for offline capability. Both app and DMG are signed with the same identity; optional `notarytool` submit + `stapler staple` is gated on `$KANAME_NOTARY_PROFILE`.
- **Commit provenance**: the About page reads `KanameCommit` from Info.plist. Scripts stamp it *before* any `codesign` invocation; editing after signing invalidates the signature, which is why `stamp_commit.sh` has an explicit ordering comment and deletes stale `*.cstemp` files between steps.
- **Fallback compilation path**: `build_release.sh` probes `sandbox-exec`; when unavailable it passes `-disable-sandbox` via `OTHER_SWIFT_FLAGS`. If `xcodebuild` still fails, it delegates to `scripts/build_swiftc.sh`, copies the resulting bundle into the canonical `$APP` path so later steps do not notice the difference (via `ditto` of `build/manual/Kaname.app` onto `build/DerivedData/.../Release/Kaname.app`).
- **Icon pruning**: before stamping and signing, `build_release.sh` reads `CFBundleIconFile` / `CFBundleIconName` from the built Info.plist and deletes every other `.icns` resource, guarding against stale icons carried forward by incremental Xcode builds.
- **DMG-side integrity**: the package step writes `build/Kaname-*.dmg.sha256`; CI verifies it (`shasum -a 256 -c build/Kaname-*.dmg.sha256`) on `macos-15` so a broken packaging path fails in CI rather than at publish time.
- **Publish guard**: `publish_release.sh` refuses to publish unless `build/.release-stamp` records both the version and HEAD commit matching the DMG, and unless the tag either does not exist or already points exactly at HEAD — otherwise it errors rather than overwriting.
- **Coverage hard gate**: CI computes Core/Pure-only coverage (`-ignore-filename-regex 'Tests/'`) and fails the job below 70%, enforced via `llvm-cov export` JSON output piped through Python to compare the `totals.lines.percent` field.
- **CI matrix strategy**: `fail-fast: false` means each leg reports independently — one leg's failure says which toolchain regressed without cancelling the sibling.
- **Per-release body file fallback**: when a `docs/en/releases/vX.Y.Z.md` exists, `publish_release.sh` uses it verbatim as the GitHub release body instead of generating one from commits; the file under `docs/zh-CN/releases/v2.3.6.md` provides the parallel Chinese text shown alongside the English one. This allows hand-written bodies for a release while keeping generated notes for unreleased versions.

## Conventions and constraints (verified)

- CI must succeed on two OS runners, `macos-15` (oldest supported toolchain: Xcode 16.4 / Swift 6.1) and `macos-26`; `fail-fast: false` means each leg reports independently (`ci.yml` strategy matrix).
- All CI and release scripts set `set -euo pipefail`; `build_release.sh` additionally exits non-zero from `xcodebuild` and validates the produced version string.
- Warning-as-error mode is enabled for CI: `SWIFT_TREAT_WARNINGS_AS_ERRORS=YES` is passed to both Debug and Release `xcodebuild` invocations.
- The `KanameCore` SPM target is compiled with Swift language mode 6 and `StrictConcurrency` enabled — this is where new non-`Sendable` decision types fail early, per the `Package.swift` comment describing the migration boundary.
- Code-signing identities and passphrases live outside the repository (`$KANAME_SIGN_IDENTITY`, `$KANAME_SIGNING_KEYCHAIN`, `$KANAME_SIGNING_PASS_FILE`, `$KANAME_NOTARY_PROFILE`); the script explicitly warns that passphrase files are read but never printed or committed.
- The generated cask at `build/kaname.rb` must never contain unresolved `__VERSION__` / `__SHA256__` or `TEMPLATE-ONLY-*` markers — `publish_release.sh` exits with an error if they remain after `sed` rendering.
- A release tag must point at HEAD at publish time; a mismatch aborts with guidance to recreate the tag deliberately.
- The `install.sh` fallback path expects the app bundle at the same `$APP` location the Xcode build path produces, which is why the swiftc fallback mirrors the bundle via `ditto`.
- Release notes are authored in `docs/en/releases/vX.Y.Z.md` (plus a parallel `docs/zh-CN/releases/vX.Y.Z.md`); their presence selects the hand-written body path in `publish_release.sh`, so adding a file in `docs/en/releases/` is how a release gets a custom release-body instead of auto-generated commit summaries.