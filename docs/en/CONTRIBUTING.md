# Contributing

[English](CONTRIBUTING.md) · [中文](../zh-CN/CONTRIBUTING.md)


## Build environment

- macOS 14 or later, full **Xcode** (Command Line Tools alone cannot expand the SwiftUI
  macros).
- No third-party dependencies; there is nothing to install or pin.

```sh
xcodebuild -project Kaname.xcodeproj -scheme Kaname -configuration Debug \
  -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build

swift test        # pure-logic suite (KanameCore)
```

If your environment cannot create nested sandboxes — the symptom is
`sandbox-exec: sandbox_apply: Operation not permitted` in both commands — use:

```sh
swift test --disable-sandbox
./scripts/build_swiftc.sh Debug     # same sources, compiled with swiftc
```

`swiftc` needs the macro plugins loaded explicitly, which is what `build_swiftc.sh` does:

```sh
swiftc … -load-plugin-library "$PLUG/libSwiftUIMacros.dylib" \
        -load-plugin-library "$PLUG/libSwiftMacros.dylib" \
        -load-plugin-library "$PLUG/libObservationMacros.dylib"
```

## Where code goes

| Layer | Path | Rules |
| --- | --- | --- |
| Pure logic | `Kaname/Core/Pure` | Foundation only — no AppKit, no SwiftUI, no `NSWorkspace`. Compiled twice: into the app and into the `KanameCore` SwiftPM target that `swift test` runs. |
| AX | `Kaname/Core/AX` | Accessibility and `NSWorkspace` access. |
| Input | `Kaname/Core/Input` | The event tap, injection, and the AppKit→pure bridges. |
| Storage | `Kaname/Core/Storage` | The only code that touches disk. |
| Engine | `Kaname/Core/Engine` | `ShortcutEngine` wires the layers together. |
| UI | `Kaname/UI` | SwiftUI views and `NSWindow` controllers. |

If a decision can be expressed without AppKit, put it in `Core/Pure` and test it there. The
row contract, list selection, the panel row builder and the header layout all moved there for
that reason; `ShortcutEngine` is large enough already.

Inside `Core/Pure` the files are grouped by responsibility: `Keys/` (chords, key events, tap
and injection decisions), `Panel/` (panel and overlay layout, rows, filters, session state),
`Search/` (index, query, palette layout, Markdown export), `Config/` (settings model,
config-file scanners, catalogs) and `Support/` (diagnostics, logging, versions, session
plumbing), with `Resources/` holding `Localizable.xcstrings`. **A new file belongs in one of
those directories** — `scripts/check_pure_layering.py` rejects a file left at the root.

The five directories share one module, so the compiler does not stop a file under `Keys/`
from reaching for a type under `Search/`. The direction is pinned by that script's baseline
instead: it counts the **file pairs** where a file in one directory references a type in
another, the count may only go down, and one new pair fails CI. After lowering a number, run
`python3 scripts/check_pure_layering.py . --update-baseline` in the same commit.

## Adding or removing a setting

The key list has one copy: `Core/Pure/Config/SettingsKey.swift`, which *is* `CodingKeys`. To add
a key:

1. A case in `SettingsKey`, the property with its default on `AppSettingsSnapshot`, and one line
   each in `init(from:)` and `encode(to:)`. `SettingsPersistenceContractTests` names the step you
   missed: a property with no key, an encoded key set that does not match, or a value that does
   not survive a round trip.
2. `UI/Settings/SettingsView.swift` — the control, on the tab it belongs to.
3. A case in `L10nKey` plus the label in **both** languages in `Localizable.xcstrings`.
   `LocalizationTests` proves the two sides match.
4. The configuration table in `README.md` and `README.zh-CN.md`, and the same page under
   `docs/en/` and `docs/zh-CN/`: both halves of a pair in the same commit.
5. `CHANGELOG.md` — one line under `## [Unreleased]`, in the user's terms, not the type's.

Steps 2 to 4 are judgment: where the control goes, what the label says, how the docs explain it.
Steps 1 and 5 are now held by types and tests instead of memory.

**Removing** a key needs no migration step: `init(from:)` only decodes known keys, so an old
payload decodes and the key disappears on the next save. Bump
`AppSettingsSnapshot.currentSchemaVersion`, add the removal to `SettingsMigrator`'s comment, and
add a test that an old payload still decodes and re-encodes without the key.

Editing a behaviour that the documentation describes? Change the code comment in the same
commit. Three separate comments said "the trigger keys are not a prefix" while the code pushed
them onto the prefix — and the documentation had been written from the comments.

## Tests

- `swift test` must pass. It is pure-logic only.
- New pure logic needs a test; new AppKit code needs a note in the pull request describing how
  you checked it by hand.
- `Tests/KanameCoreTests` is the only test target. There is no UI test target, so anything you
  cannot reach from `KanameCore` is untested by definition — another reason to keep decisions
  out of the views.

### Source guards

The `lint` job runs the source guards under `scripts/` over the tree before any build starts,
so a violation costs seconds on Linux rather than a 30-minute macOS build. Each guard reads its
own baseline or allowlist; when a refactor legitimately lowers a number, record it with the
guard's `--update-baseline` in the same commit.

- **`scripts/check_try_optional.py .`** — every `try?` left under `Kaname/` must appear in
  `scripts/try-optional-allowlist.txt` with the reason it stays. A `try?` turns a failure into a
  nil, and a nil that means "absent" reads exactly like a nil that means "broken". Write
  `do`/`catch` and log through `Diag` instead; if a site genuinely cannot log, add it to the
  allowlist in the same commit. `try? await Task.sleep(...)` needs no entry.
- **`scripts/code-metrics.py . --check`** — the numbers in
  `scripts/code-metrics-baseline.json` (functions longer than 80 lines, duplicated 5-line
  blocks in `Core/`, `try!`, `MainActor.assumeIsolated`, `@unchecked Sendable`,
  `nonisolated(unsafe)`, `unsafeDowncast`) may only go down. When a refactor lowers one, run
  `python3 scripts/code-metrics.py . --update-baseline` and commit the new file; raising one
  is a decision, so it belongs in the commit message.
- `python3 scripts/code-metrics.py .` prints the whole table, and
  `python3 scripts/code-metrics.py . --json` prints it as JSON.
- **`scripts/check_status_freshness.py .`** — `AGENTS.md` tells anyone to read
  `docs/*/STATUS.md` before deciding whether something is verified, so a STATUS that has quietly
  aged into fiction is worse than none. The script requires both language files to record the
  same HEAD and date, that commit to still exist, no more than 10 commits of drift and no more
  than 14 days of age. `main` uses those thresholds; a pull request is measured against its own
  checkout, which may legitimately lag, so it runs with `--max-commits 30 --max-days 30`. When a
  change makes STATUS wrong, update it in the same commit.
- **`scripts/check_pure_layering.py . --check`** — files outside the five Pure groups fail;
  cross-group reference pairs may only go down against the baseline.
- **`scripts/check_pure_ui_imports.py .`** — Pure must not import AppKit/SwiftUI/Cocoa or
  reference `NSWorkspace`.
- **`scripts/check_print_logging.py .`** — every bare `print(` bypassing `Diag` must appear
  in `scripts/print-allowlist.txt` with its reason.
- **`scripts/check_doc_pairs.py .`** — every `docs/en` markdown has its `docs/zh-CN` sibling,
  and vice versa.
- **`scripts/check_concurrency_settings.py .`** — Swift 6 / complete strict concurrency /
  MainActor isolation agree across `Package.swift`, `build_swiftc.sh` and the Xcode target.

## Style

- Swift 6 language mode, macOS 14 deployment target, no dependencies. The app target sets
  `SWIFT_VERSION = 6.0`, `SWIFT_STRICT_CONCURRENCY = complete` and
  `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`; `Package.swift` compiles `KanameCore` in
  Swift 6 mode with `StrictConcurrency`. So a new type is main-actor-isolated unless it says
  `nonisolated` — that keyword is a contract, not decoration: it is how `Diag`,
  `CrashReporter`, `KeyboardMonitor` and the `Core/Pure` types are allowed to be called from
  the event-tap thread or a crash handler.
- Comments explain **why**. A comment that restates the code is noise; a comment that says
  "this looks wrong but is deliberate because X" is the valuable kind.
- Log through `Diag`, never `print`. One call writes both sinks:
  `Diag.info(.tap, "event tap installed")`, `Diag.error(.inject, "…")`, `Diag.debug(.scan, "…")`.
  The tag is a `DiagTag`: `start`, `perm`, `tap`, `scan`, `inject`, `net`, `run`, `settings`,
  `ui`, `crash`, `exit`, `export`. Methods are `verbose` / `debug` / `info` / `warning` /
  `error`, plus `Diag.action(_:target:)` for the crash report's action ring. Note that
  `Diag` is the *only* façade — a second one (`AppLog`) existed once and produced lines that
  never reached the file; do not reintroduce one. A failure that says nothing is the bug
  report you cannot answer.
- British spelling in prose ("behaviour", "favourite") — the code and identifiers are English,
  and this is only about consistency in the docs.

## Parallel agents and worktrees

Several people and several coding agents (WorkBuddy, Claude Code, Codex, …) work on this
repository at the same time. **The authoritative rule is
[AGENTS.md](../../AGENTS.md) → git（多 agent 协作）**; this section explains the reasoning and the
cases where the rule is not worth its cost.

What actually collides is not "the same file" but the single `HEAD`, single index and single
uncommitted-changes area of a shared working tree. A linked worktree shares refs, the object
database, remote-tracking refs and `refs/stash`, but keeps its own `HEAD`, index and files. That
gives two consequences worth remembering:

- Git refuses to check out the same branch in two worktrees. Treat that as a guard, not an
  obstacle — `--force` would put two agents back onto one shared `HEAD`.
- `stash` is **shared**. One agent's `stash` can be popped by another. Move work between lines
  only by committing and letting the integrator merge; never by leaving uncommitted files around.

The main working tree stays on `main` and does integration, review and release only. Pair the
two concepts — `branch` gives history a parallel line, `worktree` gives that line its own desk:

```sh
# Integrator, in the main working tree
git worktree add -b agent/pure-search ../kp-pure-search main
git worktree lock ../kp-pure-search --reason "agent A session"
git worktree list

# After tests pass: merge (step 2), then clean up immediately (step 3).
# Step 4 — ./scripts/install.sh — comes *after* cleanup, and only for code changes.
git merge --ff-only agent/pure-search       # --no-ff if main has moved on
git worktree unlock ../kp-pure-search
git worktree remove ../kp-pure-search       # refuses if uncommitted files remain
git branch -d agent/pure-search             # -d, never -D
git worktree prune
```

Write each agent's absolute worktree path into that agent's own configuration or prompt. Their
sessions, task lists and context are not shared, and each may run git commands itself, so a
verbal "please stay in your directory" is not a boundary. The same applies to global side
effects: `scripts/install.sh` writes `/Applications`, rotates backups under
`~/Library/Application Support/Kaname/backups/` and reads the signing keychain. Three agents
installing at once overwrite the same app on the same machine — worktrees cannot isolate that.
**One integrator, one install, run outside the sandbox.** Keep `build/` and `DerivedData/` per
worktree too: an incremental build once carried a stale `AppIcon.icns` into `/Applications`.

Treat `AGENTS.md`, `scripts/`, icon assets and CI as shared contracts: edit them in the main
working tree, then have other worktrees `rebase main`. Split work by layer
(`Core/Pure`, `Core/AX`, `Core/Engine`), keep branches short-lived, merge often.

This is not worth it for a single agent, a serial one-line change, or read-only research —
branch switching is enough there, though a detached read-only worktree is still a clean way to
inspect logs without touching the shared tree. Every worktree rebuilds its caches (this project
has thousands of `.pcm` files under `build/`), so **3–5 parallel worktrees** is the practical
ceiling; beyond that the merge cost outweighs the parallelism.

## Commits and releasing

Work is branched and merged as described above and in
[AGENTS.md](../../AGENTS.md): a fresh worktree + branch off `main` for every change, merged back by
the integrator once `swift test --disable-sandbox` is green, with the worktree removed
afterwards. Nothing is committed to `main` directly in the main working tree. Reinstall via
`./scripts/install.sh` only when the merge contains **code** changes — documentation-only merges
do not make the installed binary older.

Commit messages: a `type:` prefix (`feat:`, `fix:`, `docs:`, `test:`, `chore:`) and a body that
says what changed and why. Update `CHANGELOG.md` under `[Unreleased]` in the same commit as the
change — see [RELEASING.md](RELEASING.md) for the release steps.

## Reporting bugs

Include the version (**Settings → About**), macOS version, and a diagnostics export from
**Settings → General → Diagnostics** — *Export diagnostics archive…* writes a `.zip` of the log and crash
folders, *Export diagnostics report…* writes a single `.json` snapshot. Both live in the folded
Diagnostics group at the end of General; the About tab has no export button. The archive contains permissions, the
listener state, the last scan result, your settings, and the command that prints the matching
log lines — no documents, no typed text, and nothing is uploaded. `KANAME_EXPORT_DIAGNOSTICS=<path>`
does the same from a terminal when the window is the broken part.
