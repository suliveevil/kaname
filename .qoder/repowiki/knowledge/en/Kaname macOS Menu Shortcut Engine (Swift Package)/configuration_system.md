## What is used

Kaname does not use a centralized configuration framework. Runtime configuration is assembled from four lightweight, hand-built mechanisms:

1. **`SettingsStore`** — single MainActor writer that loads, migrates, and persistently writes `settings.json` under `~/Library/Application Support/Kaname/`. It publishes an `AppSettingsSnapshot` via `@Published`.
2. **`JsonFileStore`** (in `DataDirectory.swift`) — a small, `nonisolated` / `Sendable` helper that encodes/decodes JSON with `.atomic` write options, keeping corrupt payloads in place as `*.corrupt-<timestamp>.json` so decoding failures never silently erase user data.
3. **`AppSettingsSnapshot`** + **`SettingsMigrator`** + **`SettingsPayload`** — schema-enveloped model (`schemaVersion` field, `currentSchemaVersion = 13`). Old files are upgraded; files tagged with a newer schema than the running binary are opened read-only (a downgrade guard).
4. **Third-party config scanning** — `ConfigFileScanner` reads shortcut definitions out of external tool config files at runtime (Karabiner, skhd, BetterTouchTool, Hammerspoon, Alfred, Keyboard Maestro) and merges them into the same binding model as the menu-catalog catalog.

Legacy defaults still exist in `UserDefaults` (key `settings.v2`, plus `usage.v2`) but they are only consumed on first launch for import/migration; all new writes go through the file store.

## Key files

| File | Role |
|---|---|
| `Kaname/Core/Storage/SettingsStore.swift` | Single-writer settings facade, persistence debounce (0.35 s), preview session isolation, login-item sync, reset-to-defaults |
| `Kaname/Core/Storage/DataDirectory.swift` | Application Support path resolution + `JsonFileStore` |
| `Kaname/Core/Pure/AppSettingsModel.swift` | All setting value types (`HotkeySpec`, `KeyPosition`, `RowAction`, `TriggerGesture`, `TriggerKey`, `MenuCachePolicy`, `EnginePolicy`, …) and `AppSettingsSnapshot.currentSchemaVersion = 13` |
| `Kaname/Core/Pure/SettingsPayload.swift` | Envelope type wrapping `schemaVersion` + snapshot, plus `isOutdated` / `isFuture` predicates |
| `Kaname/Core/Pure/ConfigFileScanner.swift` | Unified scanner dispatching per-`ConfigTool` parsers into `ConfigScanResult` (with `unreadable` set) |
| `Kaname/Core/Pure/ConfigTool.swift` | `ConfigTool` enum listing supported third-party tools, their config filenames, and conflict-detection category |
| `scripts/verify_usage_store_isolation.sh` | Builds `JsonFileStore` under the app's `SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor` flag to assert it compiles without traps on background queues |
| `docs/en/observability-architecture.md` | Documents `diagnosticsEnabled` / `verboseDiagnostics` fields added alongside `currentSchemaVersion = 8` (the doc is slightly stale vs. current 13) |
| `docs/en/releases/v2.3.6.md` | Release notes documenting the layout/panel-width migration surfaces that the schema bump adds via SettingsMigrator step < 13 |
| `Kaname/UI/Overlay/OverlayView.swift` | `OverlayPanelContentView` now captures `state.panel.groups` before `ForEach` and passes it to `bandView` together with a solved `PanelPageFlow.Layout`, so every row comes from one flow result rather than recomputing per band |
| `Kaname/UI/Surface/SurfacePanelController.swift` | `panelSize(for:settings:screen:)` derives height from `OverlayMetrics.size(for:settings:width:)` and `OverlayPlacement.coveredHeight(...)` so each page's band count drives the window height instead of using the previous fixed-height path |

## Architecture and conventions

### Layering

The codebase deliberately separates what a setting *is* from how it is written:

- Pure value types live in `Core/Pure` (no AppKit / OS calls, `Sendable`, mostly `nonisolated`). This means engine code, tests, and services can hold snapshots without touching `UserDefaults` or `FileManager`.
- The IO layer lives only in `Core/Storage` (`SettingsStore`, `UsageStore`, `JsonFileStore`, `DataDirectory`). Tests construct stores with a temporary directory argument instead of editing `~/Library/Application Support/Kaname/`.
- The application surface (`App`, `UI/`) owns no mutable state itself; it observes `SettingsStore.settings` bindings and pushes edits back through the store.

### Data layout

`~/Library/Application Support/Kaname/` holds, as plain JSON:

- `settings.json` — persistent application preferences (including recorded hotkeys and row keys).
- `usage.json` — usage statistics.
- `conflicts-cache.json` — last cross-app conflict scan (skips re-scan when opening the conflicts panel).
- `menu-cache/` — accessibility menu-scrape cache, valid ~10 min.
- `logs/` and `crash/` — diagnostic logs and recent crash reports.

Both `settings.json` and `usage.json` use atomic writes. Corrupt files are renamed rather than deleted. The README.zh-CN and docs enumerate these locations explicitly.

### Versioning strategy

Every persisted payload carries a `schemaVersion` inside `SettingsPayload`. On load:

- If the version is older than `AppSettingsSnapshot.currentSchemaVersion`, `SettingsMigrator.migrate` transforms it (e.g. the pre-v5 `TriggerMode` string collapses into three v5 fields; steps below 4, 5, 9, and 13 are present in `SettingsPayload.migrate`).
- If the version is *newer*, the store opens read-only and logs an error — a downgrade cannot discard newly added fields the old binary does not understand.
- Adding/removing a field follows a documented path in `docs/en/CONTRIBUTING.md`: bump `currentSchemaVersion`, add a step to `SettingsMigrator`, and update the comment there.

### Default values

Defaults come from two sources and are merged once at construction:

1. `AppSettingsSnapshot()` initializer supplies sensible defaults for every property (e.g. `triggerGesture = .hold`, `triggerKey = .anyModifier`, `menuCachePolicy`, `panelOrder`, `searchSortOrder`).
2. Any key present in the stored JSON overrides it; absent keys remain at default.

There is no global `defaults.plist` / env-var / feature-flag mechanism — the nearest analogue is the `PreviewScenarios` harness, which captures a backup of `settings`, swaps it for in-memory overrides, and discards changes via `endPreviewSession`.

### Reading third-party configs

`ConfigFileScanner.scan(homeDirectory:tools:)` iterates the active `ConfigTool.allCases`. Each scanner is split into a pure `parse(_ text/data/plist)` function and a `scan(homeDirectory:)` finder — this split exists specifically so parser tests run against fixtures rather than a real `~/.config`. A 50 MiB upper bound (`maxConfigBytes`) protects against corrupted files or symlinks to large targets.

### Panel layout ties config reading to geometry

The panel rendering layer keeps its own snapshot-derived measurements separate from the storage layer: `OverlayPanelContentView.content` captures `state.panel.groups` once, maps it into `PanelPageFlow.Card` entries, solves the flow once for the available width/column count, then hands that `flow` into each `bandView` call so rows are laid out from a single solved layout rather than recomputed per band. `SurfacePanelController.panelSize(for:settings:screen:)` uses those same metrics — `OverlayMetrics.size(for:settings:width:)` combined with `OverlayPlacement.coveredHeight(contentHeight:coverHeight:limit:)` — so the number of bands produced by the flow determines the window height instead of following the earlier fixed-height path. Both pieces depend only on `AppSettingsSnapshot` (column count, theme palette, etc.) read from the settings store.

## Conventions and constraints

- **Single writer rule.** The comment on `SettingsStore` states explicitly that it is the *single writer* of `settings.json`; concurrent bursts are coalesced by a 0.35 s `DispatchWorkItem` debounce and each fire reads the latest snapshot to avoid lost updates.
- **Atomic writes, preserve corrupt payloads.** `JsonFileStore.save` uses `.atomic` for writes; `load` renames unreadable JSON to `*.corrupt-<epoch>.json` instead of deleting it, because it "is the only copy of the user's settings". This is enforced behavior, documented both in the source comments and in `README.zh-CN.md`.
- **No UserDefaults mutations after init.** Defaults are only read via an injected `UserDefaults` instance (default `.standard`) during migration; thereafter settings flow through the file store. See `SettingsStore` init.
- **Downgrade → read-only.** When `loadedSchemaVersion` from disk exceeds `AppSettingsSnapshot.currentSchemaVersion`, the store refuses future writes and logs `Diag.error(.settings, ...)`; this is the enforcement mechanism behind the downgrade safety claim.
- **Background access must be nonisolated/Sendable.** `DataDirectory` and `JsonFileStore` are explicitly annotated `nonisolated` and `Sendable` because `SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor` would otherwise trap a `GCD`-backed call (documented in both the `DataDirectory.swift` comment and `scripts/verify_usage_store_isolation.sh`, which literally builds the same type under that compiler setting). The review record in `docs/en/code-review-2026-11-03.md` traces exactly why `JsonFileStore` was rewritten this way.
- **Preview sessions must not leak to disk.** `beginPreviewSession` / `endPreviewSession` back up and restore `settings` and call `flush()`. A prior bug where preview layout writes reached `settings.json` (leaving the app in English) is documented in the `SettingsStore` comment as the reason for this design.
- **Settings resets clear login item state too.** `resetToDefaults` checks `SMAppService.mainApp.status` before toggling the launch-at-login registration, so resetting flags does not leave stale system state. Same applies to `syncLaunchAtLoginIfNeeded`.
- **Field removal requires a migration step.** Per `docs/en/CONTRIBUTING.md`: bump `AppSettingsSnapshot.currentSchemaVersion`, add a removal entry to `SettingsMigrator`'s comment block, and update its comment — the comment is the authoritative list of past removals.
- **Each field name belongs in one place.** E.g. function-key names are declared once in `ConfigFileScanner.functionKeyNames` so "f13" cannot drift across scanners, mirroring the general convention that string spellings live in shared tables rather than being duplicated.
- **Configuration values drive policy types, not branches.** Choices such as `MenuCachePolicy`, `PanelSortOrder`, `OverlayPlacement`, `SearchScopePlan`, `InjectionTargetPolicy`, `RestrictedActionPolicy`, `LogRotationPolicy`, `ArtifactRetentionPolicy`, etc., are typed enums on the snapshot. Engine logic switches on these values instead of checking strings or environment variables.
