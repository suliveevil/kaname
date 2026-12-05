# STATUS

[English](STATUS.md) · [中文](../zh-CN/STATUS.md)

As of **2026-12-05** (Asia/Shanghai).

**Stale means void: this file records only what was true when it was written.** Before taking over,
run `git log -1` and `swift test --disable-sandbox`, then repeat the relevant checks under "Last
verification". Where current output differs from this file, current output wins; update this file
before relying on it. `scripts/check_status_freshness.py` watches it in CI: the lint job fails when
the recorded HEAD falls more than 10 commits behind, or the "as of" date is more than 14 days old.

## Current code state

- Code HEAD: `v2.3.7`. This file is inside the commit it describes, so it cannot carry that
  commit's own hash and records the tag instead; the 23 commits after `v2.3.6` are squashed into
  this one.
- The Xcode project version is **2.3.7 (build 237)**. `scripts/Info.plist` deliberately carries no
  version number; Xcode generates both keys.
- Local tags: `v2.1.0`, `v2.3.0`–`v2.3.7`.
- `/Applications/Kaname.app` is **2.3.6 (236)** with `KanameCommit=fbe41b0` until the tag exists;
  the `v2.3.7` build is installed and smoke-tested by `scripts/install.sh` after publishing.
- Data directories follow P0-3: caches in `~/Library/Caches/com.suliveevil.kaname/`, logs and crash
  reports in `~/Library/Logs/com.suliveevil.kaname/`, Application Support keeps only
  `settings.json`, `usage.json` and `backups/`, and the signing credentials live in
  `~/.config/kaname/signing/`.
- Settings schema **13**; `usage.json` schema **1**; menu-cache schema **6**.

## Last verification

These results come from checks actually run on the `v2.3.7` working tree on 2026-12-05.

| Check | Result |
| --- | --- |
| `swift test --disable-sandbox` | **1084 tests, 0 failures** |
| `swift test --disable-sandbox --enable-code-coverage` plus `llvm-cov export` (CI's own command, excluding `Tests/`) | `Core/Pure` line coverage **92.94%** (functions 89.03%, regions 86.95%); the CI threshold is 70% |
| `KANAME_OUT=… ./scripts/build_swiftc.sh Debug` | Succeeded, no `error:` in the log; the bundle reports 2.3.7 (237) and carries `en.lproj` and `zh-Hans.lproj` with 382 keys each |
| `./scripts/build_release.sh` | Succeeded: xcodebuild Release (universal: x86_64 + arm64), `Kaname-2.3.7.dmg` with its sha256, and `codesign --verify --strict` passes; publishing rebuilds it against `v2.3.7`'s HEAD |
| `python3 scripts/code-metrics.py . --check` | `no ratcheted metric got worse` |
| `python3 scripts/check_try_optional.py .` | 19 `try?` sites in 10 files, all allowlisted |
| `python3 scripts/check_pure_layering.py . --check` | 138 crossing file pairs, none above the baseline |
| Karabiner panel signal (Karabiner-Elements 17.0.0) | Quitting wrote `kaname_panel: 0` successfully; the `not sent` warning is gone from the log |
| `python3 scripts/check_status_freshness.py .` | Records `v2.3.7` dated 2026-12-05, both within the thresholds |

## Remaining validation and design items

1. **Interactive acceptance.** VoiceOver, a real second instance, cross-Space pointer behaviour and
   real AX/injection races still require interactive validation on a running installation.
2. **Event-tap recovery.** The recovery backoff remains configured as `[0]`; changing it is a design
   decision that needs its own runtime verification.
3. **Main-thread watchdog.** While the main thread is wedged the event tap stays active, keeps
   swallowing global hotkeys the engine never receives, and the disable notification cannot be
   delivered either. The fix needs real wedge injection before anything is changed.

## Environment and operating boundaries

- Tests inside the sandbox use `swift test --disable-sandbox`; without it, the run can fail
  immediately with `sandbox_apply: Operation not permitted`.
- `xcodebuild` can hit environmental failures in a nested sandbox. Use `error:` in fallback-build
  output and an outside-sandbox result to distinguish them from source failures.
- `swift test` compiles only `Core/Pure`: a green run does not mean the app compiles, and does not
  mean Engine/AX/UI are verified.
- Change history and user-visible changes live in `CHANGELOG.md`; per-release notes are
  `docs/*/releases/vX.Y.Z.md`. `docs/*/RELEASES.md` is the product description and upgrade
  notes — it holds no per-version entries.
