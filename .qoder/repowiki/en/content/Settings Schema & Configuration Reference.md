# Settings Schema & Configuration Reference

<cite>
**Referenced Files in This Document**
- [SettingsPayload.swift](file://Kaname/Core/Pure/SettingsPayload.swift)
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [SettingsStore.swift](file://Kaname/Core/Storage/SettingsStore.swift)
- [SettingsPaneProbe.swift](file://Kaname/Core/Pure/SettingsPaneProbe.swift)
- [SettingsSidebarMetrics.swift](file://Kaname/Core/Pure/SettingsSidebarMetrics.swift)
- [NumericSettingInput.swift](file://Kaname/Core/Pure/NumericSettingInput.swift)
- [SearchSortOrder.swift](file://Kaname/Core/Pure/SearchSortOrder.swift)
- [SurfacePanelController.swift](file://Kaname/UI/Surface/SurfacePanelController.swift)
- [OverlayView.swift](file://Kaname/UI/Overlay/OverlayView.swift)
- [L10n.swift](file://Kaname/Core/Pure/L10n.swift)
- [DiagnosticsExporter.swift](file://Kaname/Core/Services/DiagnosticsExporter.swift)
- [SearchSession.swift](file://Kaname/Core/Engine/SearchSession.swift)
- [SettingsView.swift](file://Kaname/UI/Settings/SettingsView.swift)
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

This document is the authoritative reference for every configuration setting exposed through Kaname's seven Settings tabs: General, Trigger, Appearance, Statistics, Conflicts, Permissions and About/Diagnostics. It covers display names and localized labels, category grouping, default values, behavioural effect, persistence location, validation and migration rules, and the runtime probes that depend on each key.

It also documents the `SettingsPayload` envelope, the schema-version upgrade path through version 13, the refusal rule that prevents an older build from overwriting a file written by a newer build, the debounced write cycle implemented with a single `DispatchWorkItem`, and the corruption salvage strategy used by the JSON store. Cross-references are included to the Privacy and Storage Model, as well as the Troubleshooting guide for known-invalid-state recovery.

## Project Structure

The settings system is split between three layers:

| Layer | Responsibility | Primary files |
|---|---|---|
| Pure model | Value types, enums, defaults, validation ranges, normalization and migration | `AppSettingsModel.swift`, `SettingsPayload.swift` |
| Persistence | File loading, schema detection, debounced coalesced writes, future-file refusal | `SettingsStore.swift` |
| User interface | Seven sidebar tabs, bindings, hotkey capture, numeric validators | `SettingsView.swift` |

```mermaid
graph TB
    User["User editing a field"] --> View["SettingsView<br/>seven tab sections"]
    View --> Store["SettingsStore<br/>MainActor observable"]
    Store --> Snapshot["AppSettingsSnapshot<br/>normalized snapshot"]
    Snapshot --> Migration["SettingsMigrator<br/>schema-version steps"]
    Store --> File["JsonFileStore<br/>settings.json"]
    View --> Probe["SettingsPaneProbe<br/>sidebar width probe"]
    View --> Metrics["SettingsSidebarMetrics<br/>fixed column width"]
    View --> Numeric["NumericSettingInput<br/>validated integer entry"]
    Snapshot --> Diagnostics["Change tracking via Mirror-based diff"]
```

## Core Components

### SettingsPayload — the on-disk envelope

`SettingsPayload` is the only form written to disk. It carries two fields:

| Field | Type | Default | Effect |
|---|---|---|---|
| `schemaVersion` | `Int` | Provided by the writer; starts at `1` for the old preference-blob import path | Tells the reader which migration steps apply and whether the file is from a newer or older build. |
| `settings` | `AppSettingsSnapshot` | Constructed from properties set during decoding | The actual user configuration. |

Every property of `AppSettingsSnapshot` decodes with `decodeIfPresent`, so a missing key silently falls back to its default instead of failing the file. Unknown keys are ignored and disappear on the next save. There is currently no explicit rewrite step for a purely additive change; only value-changing migrations require one.

**Section sources**
- [SettingsPayload.swift:1-110](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L110)
- [AppSettingsModel.swift:295-390](file://Kaname/Core/Pure/AppSettingsModel.swift#L295-L390)

### AppSettingsSnapshot — the canonical in-memory model

`AppSettingsSnapshot` is `Codable`, `Equatable` and `Sendable`. Its stored properties cover all seven pages. Two properties are read-only from the perspective of the current encoding path: `triggerMode` is decoded once by the migrator and then deliberately excluded from `CodingKeys`, so it never survives a save.

The snapshot exposes:

- `currentSchemaVersion = 13`, the version of the struct's own field layout.
- `describedFields`, an explicitly maintained list of every persisted field name. Tests assert this set matches the stored properties, so adding a field fails until both locations are updated.
- `changedFieldNames(from:)`, a `Mirror`-driven diff that reports every changed stored property by name.
- `normalized()`, which clamps typed values into closed ranges, rounds `holdDelay`, trims blank bundle identifiers and calls `IgnoredCommands.normalized`.

Two top-level regions group the hint-panel (cheat sheet) fields from the search-palette fields, with a third region holding behaviour shared by both surfaces. The separation matters because the hint panel supports a per-column card grid while the search palette is always one column of cards, and because a person treating one surface as a reference card and the other as a lookup table wants independent key styles and orders. `columnCount` lives with the hint panel only, because the palette has no column concept regardless of window width.

**Section sources**
- [AppSettingsModel.swift:180-443](file://Kaname/Core/Pure/AppSettingsModel.swift#L180-L443)

### SettingsStore — persistence, debounce and refusal

`SettingsStore` is the single writer of `Application Support/Kaname/settings.json`. It publishes `settings` on the main actor and coordinates four concerns:

1. Load order reads the file first, then falls back to the legacy 2.0 `UserDefaults` blob, then creates a fresh default snapshot.
2. It records the loaded `schemaVersion`; if it is lower than the current version, the payload is migrated. If it is higher, the process continues in read-only mode and refuses automatic rewrites.
3. On every mutation, `schedulePersist()` cancels any outstanding work item, schedules a new `DispatchWorkItem` after `writeDelay = 0.35 s`, and executes exactly one `writeNow()` call per burst.
4. `flush()` cancels the pending work item and writes immediately, which is what termination uses.

A preview-session flag prevents any intermediate measurement from reaching the user's file, including the English-layout override left behind by screenshot automation.

The corruption salvage strategy lives in the JSON store. Each load is wrapped so a partially written trailing byte sequence cannot poison the live snapshot; the file is then atomically replaced. A successful atomic write clears any stale backup created when a prior operation failed mid-copy. The failure case renames the half-written payload to `*.corrupt-*` rather than deleting it, leaving recoverable bytes outside the active filename while still allowing the app to continue with the last clean file.

**Section sources**
- [SettingsStore.swift:1-186](file://Kaname/Core/Storage/SettingsStore.swift#L1-L186)

## Architecture Overview

```mermaid
classDiagram
    class SettingsPayload {
        +Int schemaVersion
        +AppSettingsSnapshot settings
    }

    class SettingsMigrator {
        +Int currentVersion
        +isOutdated(payload) Bool
        +canAutomaticallyRewrite(schemaVersion) Bool
        +isFuture(payload) Bool
        +migrate(payload) AppSettingsSnapshot
    }

    class AppSettingsSnapshot {
        +Bool modifierTriggerEnabled
        +Bool hotkeyTriggerEnabled
        +TriggerGesture triggerGesture
        +TriggerKey triggerKey
        +Double holdDelay
        +HotkeySpec panelHotkey
        +HotkeySpec searchHotkey
        +HotkeySpec switchHotkey
        +PanelPlacement panelPlacement
        +Double fixedPanelWidth
        +Double fixedPanelHeight
        +KeyFormatter.Style keyStyle
        +KeyPosition keyPosition
        +PanelSortOrder panelOrder
        +Int columnCount
        +SearchPlacement searchPlacement
        +KeyFormatter.Style searchKeyStyle
        +KeyPosition searchKeyPosition
        +SearchSortOrder searchOrder
        +Bool showExecutedHUD
        +Bool autoAuditUnreachableShortcuts
        +Int maxItemsPerPage
        +Int maxDescriptionLength
        +Bool showDisabledItems
        +Bool includeBuiltInCatalog
        +Bool showAppleMenu
        +UsageSortField usageSortField
        +AppLanguage language
        +[String] excludedBundleIDs
        +Bool launchAtLogin
        +[IgnoredCommand] ignoredCommands
        +PanelTheme panelTheme
        +Bool pinFavoritesToTop
        +Bool favoritesCanBeFiltered
        +HotkeySpec runRowKey
        +HotkeySpec copyRowKey
        +Set~PagingPair~ pagingPairs
        +Bool scanConfigFiles
        +Bool showConfigToolsInPanel
        +Bool karabinerPanelSignalEnabled
        +Bool diagnosticsEnabled
        +Bool verboseDiagnostics
        +Bool showDockIcon
        +normalized() AppSettingsSnapshot
        +changedFieldNames(from) [String]
    }

    class SettingsStore {
        +AppSettingsSnapshot settings
        +String launchAtLoginMessage
        -DispatchWorkItem pendingWrite
        -Int loadedSchemaVersion
        -Bool loggedFutureWriteRefusal
        -Boolean isPreviewSession
        +resetToDefaults()
        +beginPreviewSession()
        +endPreviewSession()
        +syncLaunchAtLoginIfNeeded()
        +setLaunchAtLogin(enabled)
        +flush()
    }

    SettingsPayload --> AppSettingsSnapshot : "carries"
    SettingsStore --> SettingsPayload : "writes"
    SettingsStore --> AppSettingsSnapshot : "publishes and normalizes"
    SettingsMigrator --> AppSettingsSnapshot : "upgrades"
```

## Detailed Component Analysis

### Schema-version upgrade path

Version 13 is the current build target. The following table summarizes every upgrade boundary. Only value-changing or meaning-changing boundaries receive an explicit block; purely additive keys use the tolerant decoder.

| From | To | Key added or removed | Migration behaviour |
|---|---|---|---|
| Any | 3 | Removed `allowPanelExecute` | Ignored by `decodeIfPresent`. |
| 2 | 3 | Removed `allowSearchExecute` | Ignored by `decodeIfPresent`. |
| 3 | 4 | Changed row-key defaults | The exact untouched pair `(↩)` / `(⌘↩)` becomes `(Space)` / `(↩)`. One half of a custom pair stays unchanged. |
| 4 | 5 | Split `triggerMode` into `modifierTriggerEnabled`, `hotkeyTriggerEnabled`, `triggerGesture`, `triggerKey` | Legacy enum maps directly to gesture and side. `disabled` turns everything off; `hotkey` keeps global hotkeys live but disables the gesture. `legacy.triggerMode` is cleared before normalization. |
| 5 | 6 | Added `panelOrder` | Tolerant decode yields `.byModifier`. No block needed. |
| 6 | 7 | Removed `doubleTapWindow` | Old value is dropped; double-tap now follows the system double-click speed. |
| 7 | 8 | Added `pagingPairs` | Decoded tolerantly; unknown members are dropped without resetting the entire file. |
| 8 | 9 | Added `showConfigToolsInPanel` | Explicitly pinned to `false` for older installs because earlier builds drew tool cards unconditionally. |
| 9 | 10 | Added `usageSortField` | Defaults to shortcut order. |
| 10 | 11 | Added `karabinerPanelSignalEnabled` | Defaults to `true`, keeping Karabiner-bound triggers usable. |
| 11 | 12 | Added `autoAuditUnreachableShortcuts` | Defaults to `true`. |
| 12 | 13 | Split layout across hint panel and search palette | Adds `searchPlacement`, `searchKeyStyle`, `searchKeyPosition`, `searchOrder`. The palette inherits the installed hint-panel key style and key position; placement and order need no copy because their defaults match the previous palette behaviour. `triggerMode` is nulled before normalization on every migration. |

The refusal rule applies whenever `loadedSchemaVersion > currentVersion`. In that state the store logs a diagnostic error, sets `loggedFutureWriteRefusal` so the message is emitted once per process, and returns early from `writeNow()`. The UI may still render the file using whatever keys it understands, giving the user partial visibility while downgrading safely.

```mermaid
flowchart TD
    Start(["SettingsStore.init"]) --> Load["Load settings.json"]
    Load --> Loaded{"Load succeeded?"}
    Loaded -->|No| Legacy{"Legacy UserDefaults blob?"}
    Loaded -->|Yes| Version["Read schemaVersion"]
    Version --> Older{"schemaVersion < currentVersion?"}
    Older -->|Yes| Migrate["Run migration blocks in ascending order"]
    Older -->|No| Future{"schemaVersion > currentVersion?"}
    Migrate --> Normalized["settings.normalized()"]
    Future --> ReadOnly["Continue in read-only mode"]
    Legacy --> Fallback["Decode preference blob as schema 1"]
    Fallback --> NormalizeLegacy["Migrate through the same blocks"]
    Normalized --> WriteNow["Eager writeNow() for fresh file"]
    NormalizeLegacy --> WriteNow
    WriteNow --> End(["Initialised"])
    ReadOnly --> End
```

**Section sources**
- [SettingsPayload.swift:32-110](file://Kaname/Core/Pure/SettingsPayload.swift#L32-L110)
- [SettingsStore.swift:50-104](file://Kaname/Core/Storage/SettingsStore.swift#L50-L104)

### Settings tab layout and field mapping

The seven sidebar entries come from `SettingsTab.allCases`: `general`, `trigger`, `appearance`, `statistics`, `conflicts`, `permissions` and `about`. Each section binds directly to a published property on `store.settings`, except the two conflict filters, which bind to `EngineState`.

| Tab | Section | Display label | Persisted field | Category | Default | Validation |
|---|---|---|---|---|---|---|
| General | Language | Language (`appearanceLanguage`) | `language` | Behaviour | `.system` | Enum pick-list; no raw text. |
| General | Launch at login | Launch at login (`generalLaunchAtLogin`) | `launchAtLogin` | Presence | `false` | Boolean. System registration is attempted separately and reported through `launchAtLoginMessage`. |
| General | Execute HUD | Executed-command HUD (`rankingHUD`) | `showExecutedHUD` | Diagnostics surface | `true` | Boolean. |
| General | Unreachable audit | Auto-audit unreachable shortcuts (`settingsAutoAuditUnreachable`) | `autoAuditUnreachableShortcuts` | Diagnostics surface | `true` | Boolean. When off, execution-status dots and the per-rebuild check are skipped. |
| General | Dock icon | Show Dock icon (`generalShowDockIcon`) | `showDockIcon` | Presence | `false` | Boolean. |
| General | Row action | Execute row (`rowActionExecute`) | `runRowKey` | Input binding | `(Space)` | `HotkeySpec?`; recorded input must survive chord entry. |
| General | Row action | Copy row (`rowActionCopy`) | `copyRowKey` | Input binding | `(↩)` | `HotkeySpec?`; same recording constraints. |
| General | Row action | Paging pairs (`rowActionPagingTitle`) | `pagingPairs` | Input binding | `{.semicolonQuote}` | Set over checkboxes; arrows are implicit and never encoded in the pair set. |
| General | Excluded apps | Excluded applications (`generalExcludedApps`) | `excludedBundleIDs` | Scope | `[]` | Trimmed and empties filtered during `normalized()`. |
| General | Excluded apps | Add application (`generalAddApp`) | Same array | Runtime operation | — | Opens AppleScript-driven file picker. |
| General | Excluded apps | Remove application (`generalRemoveApp`) | Same array | Runtime operation | — | Requires a selected row. |
| General | Ignored commands | Ignored menu items (`generalIgnoredCommands`) | `ignoredCommands` | Matching scope | `[]` | Normalized through `IgnoredCommands.normalized()`. |
| General | Catalog inclusion | Include built-in catalog (`rankingIncludeBuiltIn`) | `includeBuiltInCatalog` | Source filter | `true` | Boolean. |
| General | Apple menu | Show Apple menu (`generalShowAppleMenu`) | `showAppleMenu` | Source filter | `false` | Boolean. |
| Trigger | Gesture | Trigger gesture (`triggerGesture`) | `triggerGesture` | Input | `.hold` | Picker over `.hold` and `.doubleTap`. |
| Trigger | Gesture | Trigger key (`triggerKey`) | `triggerKey` | Input | `.rightCommand` | Enum over six physical options. |
| Trigger | Gesture | Hold delay (`triggerHoldDelay`) | `holdDelay` | Input timing | `0.5` | Clamped to `0.3...0.9` and rounded to one decimal place. |
| Trigger | Global hotkey | Panel hotkey (`triggerPanelHotkey`) | `panelHotkey` | Input | `(⌃⌥⌘K)` | `HotkeySpec?`. |
| Trigger | Global hotkey | Search hotkey (`triggerSearchHotkey`) | `searchHotkey` | Input | `(⌃⌥⌘F)` | `HotkeySpec?`. |
| Trigger | Global hotkey | Switch hotkey (`triggerSwitchHotkey`) | `switchHotkey` | Input | `(⌃⌥⌘S)` | `HotkeySpec?`. |
| Trigger | Accessibility note | Enable accessibility (`triggerEnableAccessibility`) | None directly; affects recorder permissions | Guidance | — | Permission-aware warning shown above recordings. |
| Trigger | Recording | Record action (`triggerRecording`) | None directly; drives `ActionRecorder` session | Guidance | — | Uses `ShortcutEngine` recording helpers rather than persisting itself. |
| Trigger | Karabiner integration | Karabiner panel signal (`triggerKarabinerSignal`) | `karabinerPanelSignalEnabled` | Integration | `true` | Boolean. Writes Karabiner's panel variable when on. |
| Appearance | Theme | Theme (`appearanceTheme`) | `panelTheme` | Presentation | `.system` | Enum pick-list. |
| Appearance | Hint panel | Columns (`appearanceColumns`) | `columnCount` | Layout | `2` | Clamped to `1...3`. Palette ignores it because it always renders one card column. |
| Appearance | Shared | Max items per group (`appearanceMaxItems`) | `maxItemsPerPage` | Layout | `24` | Clamped to `6...60`. |
| Appearance | Shared | Max description length (`appearanceMaxDescription`) | `maxDescriptionLength` | Layout | `30` | Clamped to `8...80`. |
| Appearance | Shared | Show disabled items (`appearanceShowDisabled`) | `showDisabledItems` | Presentation | `true` | Boolean. |
| Appearance | Hint panel | Key style (`appearanceKeyStyle`) | `keyStyle` | Presentation | `.symbols` | Enum pick-list. |
| Appearance | Hint panel | Key position (`appearanceKeyPosition`) | `keyPosition` | Presentation | `.right` | Enum over `left` / `right`. |
| Appearance | Hint panel | Panel order (`appearancePanelOrder`) | `panelOrder` | Presentation | `.byModifier` | Enum pick-list. |
| Appearance | Hint panel | Placement (`appearancePlacement`) | `panelPlacement` | Geometry | `.coverWindow` | Enum pick-list; round-trip tested. |
| Appearance | Hint panel | Fixed width (`appearanceFixedWidth`) | `fixedPanelWidth` | Geometry | `720` | Clamped to `320...4000`. |
| Appearance | Hint panel | Fixed height (`appearanceFixedHeight`) | `fixedPanelHeight` | Geometry | `620` | Clamped to `240...3000`. |
| Appearance | Search palette | Key style (`appearanceKeyStyle`) | `searchKeyStyle` | Presentation | `.symbols` | Inherits from hint panel on v12→v13 migration. |
| Appearance | Search palette | Key position (`appearanceKeyPosition`) | `searchKeyPosition` | Presentation | `.right` | Inherits from hint panel on v12→v13 migration. |
| Appearance | Search palette | Panel order (`appearancePanelOrder`) | `searchOrder` | Presentation | `.byRelevance` | Palette ranking unless overridden. |
| Appearance | Search palette | Placement (`appearancePlacement`) | `searchPlacement` | Geometry | `.coverWindow` | Matches palette's original behaviour. |
| Appearance | Favorites | Pin favourites to top (`favoritesPinTop`) | `pinFavoritesToTop` | Ordering | `true` | Boolean. |
| Appearance | Favorites | Favourites can be filtered (`favoritesFilterable`) | `favoritesCanBeFiltered` | Filtering | `false` | Boolean. |
| Statistics | Ranking | Usage sorting mode (`statisticsTitle`) | `usageSortField` | Reporting | `.shortcut` | Enum pick-list; affects only usage reporting. |
| Statistics | Per-chord records | Reset usage data (`statsSection`) | None directly; resets `UsageStore` | Runtime operation | — | Clears persisted counts without modifying `AppSettingsSnapshot`. |
| Conflicts | Filter | Config-source toggle | Engine `scanConfigFiles` read path; owner depends on config scanners | Filtering | Determined by engine state | Category filter is local state; the actual config-scan toggle is surfaced under Configuration Tools in the relevant page. |
| Conflicts | Filter | Owner filter | Engine `ConflictOwnerFilter` | Filtering | Local state | Changes redraw without touching the settings file. |
| Conflicts | Panel view | Show panel cards | Derived from `showConfigToolsInPanel` | Presentation | `false` | Boolean; also governs palette's unscoped third source. |
| Permissions | Grant flow | Guided permission grant | None directly; opens system privacy sheet | Guidance | — | Read-only relative to settings JSON. |
| About | Data folder | Open data folder (`aboutDataFolder`) | None | Diagnostic aid | — | Finder action. |
| About | Diagnostics | Diagnostics log (`diagnosticsEnable`) | `diagnosticsEnabled` | Logging | `true` | Boolean. |
| About | Diagnostics | Verbose logging (`diagnosticsVerbose`) | `verboseDiagnostics` | Logging | `false` | High-frequency levels stay off. |
| About | Repository | Repository and licence links | None | Information | — | Browser actions. |

#### General tab detail

General groups behaviour controls, row-action bindings, excluded applications, ignored menu items and catalogue scope. The collapsed Diagnostics group contains only `diagnosticsEnabled` and `verboseDiagnostics`; it opens on demand rather than claiming a sidebar slot. The documentation objective's mention of a collapsed Diagnostics grouping corresponds to this embedded section, not an independent sidebar row.

The excluded-apps list accepts applications through a file picker and stores their bundle identifier string. During `normalized()`, surrounding whitespace and newline characters are stripped and empty entries are removed, so manual edits cannot leave garbage in the array.

Ignored commands support a legacy format consisting of plain strings. The decoder recognizes both `[IgnoredCommand]` and the obsolete `[String]` shape and converts the latter into entries whose app identifier is absent — preserving global matching semantics rather than dropping them.

#### Trigger tab detail

The Trigger tab expresses three independent activation paths:

- The modifier gesture, governed by `triggerGesture` and `triggerKey`, with optional timing through `holdDelay`.
- The three global hotkeys, independently switchable through `hotkeyTriggerEnabled` versus `modifierTriggerEnabled`. Both enabled is valid; neither enabled is a pause state.
- The swallowing and capture rules implemented by the hotkey spec plus the input-layer swallow table rather than a single boolean. There is no separate `swallowEnabled` field: whether a press is consumed depends on the captured key-code pairing computed at runtime.

`HyperEscape` is a separate pure type in the same module. It represents the escape-to-Hyper behaviour applied to certain trigger inputs and does not correspond to one of the seven settings keys.

#### Appearance tab detail

Appearance deliberately separates the hint panel from the search palette. The columns count is present only on the hint panel, because the palette is always rendered as one column of cards regardless of window width.

Maximum items and description length are shared through `maxItemsPerPage` and `maxDescriptionLength` and affect both surfaces. Numeric fields are validated through `NumericSettingInput.value(from:in:)`, which converts full-width digits produced by pinyin-mode IMEs into ASCII, trims whitespace and rejects non-integers, decimals, signs, spaces within numbers and out-of-range values. Rejecting input preserves the previously committed value rather than writing an invalid snapshot.

The numeric validator is used by `maxItemsPerPage` and `maxDescriptionLength`; the geometry fields clamp instead of reject, because they are edited from controlled pickers rather than free-form text boxes.

The search palette's placement and ordering were formerly inherited from the hint panel's `panelPlacement` and `panelOrder` values. Version 13 split those off into `searchPlacement` and `searchOrder`, so a file written by v13 or later stores its own choices. The palette's placement default (`coverWindow`) is identical to the old inheritance behaviour, and `byRelevance` is the effective default order because palette results are ranked rather than grouped. On an install upgraded from v12, `searchKeyStyle` and `searchKeyPosition` are copied from `keyStyle` and `keyPosition` so that a user who had chosen words glyphs for the cheat sheet does not wake up to a symbols palette. A second run of the migration sees the copied values and leaves them intact.

`SearchSortOrder` exposes `.byRelevance` specifically for the palette, since the palette ranks results internally. `surfacePanelController` resolves the panel geometry from `searchPlacement` on the search side, while `OverlayView` passes `searchKeyStyle` and `searchKeyPosition` into each card's keycap renderer. `SearchSession` also seeds the search corpus key with `searchKeyStyle.rawValue`, so switching key styles forces a corpus rebuild rather than returning cached results built against a different glyph rendering. The same style travels through `refuseRestricted` and `displayName`, guaranteeing that the clipboard output and the toast/error text match the palette's displayed glyphs.

#### Statistics tab detail

Statistics exposes the usage-sort field and the reset operation. `usageSortField` is purely presentational and has no effect on command scanning or execution. Resetting does not mutate `AppSettingsSnapshot`; it targets the separate usage store, so the settings file itself remains stable across a reset.

#### Conflicts tab detail

Two elements of the objectives prompt deserve precise wording. The ownership and category filters are live queries over `EngineState` and do not appear as named fields in `SettingsPayload`. The configuration-source control that affects what the conflict analysis can discover is `scanConfigFiles`, which gates the third-party config scanners entirely. Disabling it is equivalent to declaring that no external configuration file may ever be opened.

Panel-tool-card visibility is `showConfigToolsInPanel`, defaulting to `false` because a cheat sheet should open on the active application's commands rather than behind tool cards. Note that scanning and conflict discovery remain wired to the scanner layer even while the panel cards are hidden.

#### Permissions tab detail

The Permissions tab shows the current macOS entitlement status and provides a guided sheet to request a missing permission such as Accessibility, Screen Recording or Automation. These grants are managed by the operating system and the permission centre service, not by the settings payload.

#### About/Diagnostics detail

About is mainly informational. It offers the repository link, license text, an opener for `~/Library/Application Support/Kaname`, and the diagnostics toggles. Diagnostics output goes to `~/Library/Logs/com.suliveevil.kaname` when enabled; verbose lines are opt-in because they include high-frequency tracing. The export routine serializes the palette placement, key style, key position and order alongside the hint-panel equivalents, so a bug report containing both surfaces captures the full divergence between them.

#### Settings-related runtime probes

Three small modules expose settings-dependent behaviour without being settings themselves.

`SettingsPaneProbe.sidebarWidth(fromSplitFrame:)` parses a saved `NSSplitView` frame row containing `x, y, width, height, NO, NO`. If the string is absent, malformed or has a non-positive width, it returns `nil` and the caller centres the guidance panel against the whole window. It exists so the drag helper can respect the measured width of System Settings' Preferences sidebar without requesting Screen Recording or Accessibility permissions.

`SettingsSidebarMetrics` owns the math behind the settings window sidebar. It composes the symbol box, the `Label` spacing, the list inset twice and selection slack, and caps the result against a `minimumWidth` of `150` points. The minimum guards languages where every label is very short; otherwise the widest measured label wins. `SettingsSidebar.width(for:)` measures those labels with the exact `.body` font used by the list and returns the final metric.

`NumericSettingInput` provides `value(from:in:)`, the validator used by the appearance page's integer fields.

```mermaid
flowchart TD
    Typed["Typed draft"] --> Fold["Fullwidth to halfwidth"]
    Fold --> Trim["Strip whitespace and newline"]
    Trim --> Empty{"Empty?"}
    Empty -->|Yes| KeepOld["Reject and keep existing value"]
    Empty -->|No| AllASCII{"All ASCII digit characters?"}
    AllASCII -->|No| KeepOld
    AllASCII -->|Yes| Parse["Int(draft)"]
    Parse --> Parsed{"Parsed successfully?"}
    Parsed -->|No| KeepOld
    Parsed -->|Yes| Range{"Inside ClosedRange<Int>?"}
    Range -->|No| KeepOld
    Range -->|Yes| Accept["Return parsed integer"]
```

**Section sources**
- [SettingsView.swift:134-230](file://Kaname/UI/Settings/SettingsView.swift#L134-L230)
- [SettingsView.swift:433-820](file://Kaname/UI/Settings/SettingsView.swift#L433-L820)
- [SettingsView.swift:936-1225](file://Kaname/UI/Settings/SettingsView.swift#L936-L1225)
- [SettingsView.swift:1380-1650](file://Kaname/UI/Settings/SettingsView.swift#L1380-L1650)
- [SettingsPaneProbe.swift:1-32](file://Kaname/Core/Pure/SettingsPaneProbe.swift#L1-L32)
- [SettingsSidebarMetrics.swift:1-37](file://Kaname/Core/Pure/SettingsSidebarMetrics.swift#L1-L37)
- [NumericSettingInput.swift:1-22](file://Kaname/Core/Pure/NumericSettingInput.swift#L1-L22)

### Debounced 0.35-second write cycle

Changes propagate through the main actor like this:

```mermaid
sequenceDiagram
    participant User as "User"
    participant View as "SettingsView"
    participant Store as "SettingsStore"
    participant Work as "DispatchWorkItem"
    participant File as "JsonFileStore"

    User->>View: Edit field
    View->>Store: store.settings = newValue
    Store->>Store: didSet compares snapshot
    Store->>Store: schedulePersist()
    Store->>Work: cancel()
    Store->>Work: schedule new DispatchWorkItem
    Work-->>Store: scheduled
    Store-->>View: Published value delivered
    Note over Store,Work: Up to 0.35 seconds elapse
    Work->>Store: MainActor.execute writeNow()
    Store->>Store: cancel() again, nil pendingWrite
    Store->>Store: canAutomaticallyRewrite(loadedSchemaVersion)
    alt Newer-than-built
        Store->>Store: Log once and return
        Store-->>File: Not written
    else Known or older schema
        Store->>File: Save SettingsPayload
    end
```

Because the setter ignores equal snapshots, a rapid slider move produces no redundant work beyond the scheduled write. Because `writeNow()` captures the latest published `settings`, a crash loses at most one gesture worth of changes. Termination calls `flush()`, which cancels the pending work item and writes synchronously, guaranteeing the final state reaches disk instead of disappearing when the timer never fires.

The single-work-item invariant is preserved by cancelling the previous item before scheduling a replacement. This matters specifically for numeric input, where the field updates frequently while the user types.

**Section sources**
- [SettingsStore.swift:26-104](file://Kaname/Core/Storage/SettingsStore.swift#L26-L104)
- [SettingsStore.swift:104-186](file://Kaname/Core/Storage/SettingsStore.swift#L104-L186)

### Persistence location and summary table

| Setting | Display | Schema key | Type | Default | Category |
|---|---|---|---|---|---|
| Language | Language | `language` | `AppLanguage` | `.system` | General |
| Launch at login | Launch at login | `launchAtLogin` | `Bool` | `false` | General |
| Executed-command HUD | Executed-command HUD | `showExecutedHUD` | `Bool` | `true` | General |
| Unreachable audit | Auto-audit unreachable shortcuts | `autoAuditUnreachableShortcuts` | `Bool` | `true` | General |
| Dock icon | Show Dock icon | `showDockIcon` | `Bool` | `false` | General |
| Execute row | Execute row | `runRowKey` | `HotkeySpec?` | `(Space)` | General |
| Copy row | Copy row | `copyRowKey` | `HotkeySpec?` | `(↩)` | General |
| Paging pairs | Paging pairs | `pagingPairs` | `Set<PagingPair>` | `{.semicolonQuote}` | General |
| Excluded applications | Excluded applications | `excludedBundleIDs` | `[String]` | `[]` | General |
| Ignored menu items | Ignored menu items | `ignoredCommands` | `[IgnoredCommand]` | `[]` | General |
| Built-in catalog | Include built-in catalog | `includeBuiltInCatalog` | `Bool` | `true` | General |
| Apple menu | Show Apple menu | `showAppleMenu` | `Bool` | `false` | General |
| Trigger gesture | Trigger gesture | `triggerGesture` | `TriggerGesture` | `.hold` | Trigger |
| Trigger key | Trigger key | `triggerKey` | `TriggerKey` | `.rightCommand` | Trigger |
| Hold delay | Hold delay | `holdDelay` | `Double` | `0.5` | Trigger |
| Modifier gesture | Modifier gesture | `modifierTriggerEnabled` | `Bool` | `true` | Trigger |
| Hotkey trigger | Hotkey trigger | `hotkeyTriggerEnabled` | `Bool` | `true` | Trigger |
| Panel hotkey | Panel hotkey | `panelHotkey` | `HotkeySpec?` | `(⌃⌥⌘K)` | Trigger |
| Search hotkey | Search hotkey | `searchHotkey` | `HotkeySpec?` | `(⌃⌥⌘F)` | Trigger |
| Switch hotkey | Switch hotkey | `switchHotkey` | `HotkeySpec?` | `(⌃⌥⌘S)` | Trigger |
| Karabiner signal | Karabiner panel signal | `karabinerPanelSignalEnabled` | `Bool` | `true` | Trigger |
| Theme | Theme | `panelTheme` | `PanelTheme` | `.system` | Appearance |
| Columns | Columns | `columnCount` | `Int` | `2` | Appearance |
| Max items | Max items per group | `maxItemsPerPage` | `Int` | `24` | Appearance |
| Description length | Max description length | `maxDescriptionLength` | `Int` | `30` | Appearance |
| Show disabled | Show disabled items | `showDisabledItems` | `Bool` | `true` | Appearance |
| Key style | Key style | `keyStyle` | `KeyFormatter.Style` | `.symbols` | Appearance |
| Key position | Key position | `keyPosition` | `KeyPosition` | `.right` | Appearance |
| Panel order | Panel order | `panelOrder` | `PanelSortOrder` | `.byModifier` | Appearance |
| Placement | Placement | `panelPlacement` | `PanelPlacement` | `.coverWindow` | Appearance |
| Fixed width | Fixed width | `fixedPanelWidth` | `Double` | `720` | Appearance |
| Fixed height | Fixed height | `fixedPanelHeight` | `Double` | `620` | Appearance |
| Search key style | Key style | `searchKeyStyle` | `KeyFormatter.Style` | `.symbols` | Appearance |
| Search key position | Key position | `searchKeyPosition` | `KeyPosition` | `.right` | Appearance |
| Search panel order | Panel order | `searchOrder` | `SearchSortOrder` | `.byRelevance` | Appearance |
| Search placement | Placement | `searchPlacement` | `SearchPlacement` | `.coverWindow` | Appearance |
| Pin favourites | Pin favourites to top | `pinFavoritesToTop` | `Bool` | `true` | Appearance |
| Filterable favourites | Favourites can be filtered | `favoritesCanBeFiltered` | `Bool` | `false` | Appearance |
| Usage sort | Usage sorting mode | `usageSortField` | `UsageSortField` | `.shortcut` | Statistics |
| Configuration tools | Configuration-tools source | `scanConfigFiles` | `Bool` | `true` | Conflicts |
| Panel tool cards | Tool-card visibility | `showConfigToolsInPanel` | `Bool` | `false` | Conflicts |
| Diagnostics | Diagnostics log | `diagnosticsEnabled` | `Bool` | `true` | About |
| Verbose diagnostics | Verbose logging | `verboseDiagnostics` | `Bool` | `false` | About |

`triggerMode` is listed in `describedFields` so a diff reports the old field name when it is present, but it is excluded from `CodingKeys` and therefore disappears from every subsequent encode. That makes it a migration-only legacy key.

**Section sources**
- [AppSettingsModel.swift:180-564](file://Kaname/Core/Pure/AppSettingsModel.swift#L180-L564)
- [SettingsView.swift:433-820](file://Kaname/UI/Settings/SettingsView.swift#L433-L820)
- [DiagnosticsExporter.swift:215-218](file://Kaname/Core/Services/DiagnosticsExporter.swift#L215-L218)

### Validation and normalization summary

| Setting | Failure mode | Recovery |
|---|---|---|
| `holdDelay` | Falls outside `0.3...0.9` | Clamped, then rounded to one decimal place. |
| `fixedPanelWidth` | Outside `320...4000` | Clamped. |
| `fixedPanelHeight` | Outside `240...3000` | Clamped. |
| `columnCount` | Outside `1...3` | Clamped. |
| `maxItemsPerPage` | Outside `6...60` | Clamped. |
| `maxDescriptionLength` | Outside `8...80` | Clamped. |
| `excludedBundleIDs` | Blank entries | Trimming and filtering removes them. |
| `ignoredCommands` | Legacy string list | Converted to `[IgnoredCommand(title:,appBundleID:nil)]`. |
| Numeric draft fields | Non-digit, decimal, sign, space, overflow | Return `nil` and retain previous value. |
| Future schema version | `loadedSchemaVersion > currentVersion` | Write refused; file preserved. |
| Half-written payload | Corrupted bytes appended | Atomic replacement isolates the corrupt tail under `*.corrupt-*`. |

**Section sources**
- [AppSettingsModel.swift:428-564](file://Kaname/Core/Pure/AppSettingsModel.swift#L428-L564)
- [NumericSettingInput.swift:1-22](file://Kaname/Core/Pure/NumericSettingInput.swift#L1-L22)

## Dependency Analysis

Settings dependents fall into four groups.

```mermaid
graph LR
    Snapshot["AppSettingsSnapshot"] --> Engine["ShortcutEngine"]
    Snapshot --> Engine --> State["EngineState"]
    Snapshot --> Panel["Panel presentation model"]
    Snapshot --> Conflict["Conflict analysis"]
    Snapshot --> Scanner["Third-party config scanner gate"]
    Snapshot --> Dirs["Diagnostics and log routing"]
    Snapshot --> Export["DiagnosticsExporter"]
    Snapshot --> Surface["SurfacePanelController"]
    Snapshot --> Overlay["OverlayView"]
    Store["SettingsStore"] --> Snapshot
    View["SettingsView"] --> Store
```

**Diagram sources**
- [AppSettingsModel.swift:428-564](file://Kaname/Core/Pure/AppSettingsModel.swift#L428-L564)
- [SettingsStore.swift:26-186](file://Kaname/Core/Storage/SettingsStore.swift#L26-L186)
- [SurfacePanelController.swift:411](file://Kaname/UI/Surface/SurfacePanelController.swift#L411)
- [OverlayView.swift:1440-1446](file://Kaname/UI/Overlay/OverlayView.swift#L1440-L1446)
- [DiagnosticsExporter.swift:215-218](file://Kaname/Core/Services/DiagnosticsExporter.swift#L215-L218)

### Coupling notes

- **Behavioral coupling.** The hint panel and search palette share `maxItemsPerPage`, `maxDescriptionLength`, `showDisabledItems`, `includeBuiltInCatalog`, `showAppleMenu`, `usageSortField` and `panelTheme`. They diverge on placement, key style, key position and ordering. Adding one more shared field requires updating both blocks plus the corresponding test assertion.
- **Migration coupling.** Every migration block assumes `payload.schemaVersion` is strictly increasing. A duplicate or out-of-order condition would bypass intended sanitization and should be caught by `V21SettingsDefaultsTests` or `SettingsDefaultsTests`.
- **Diff coupling.** `describedFields` and `changedFieldNames(from:)` are maintained together. Adding a property without both updates degrades bug reports that rely on the `changed:` line.
- **Layout coupling.** The settings window hard-minimum width of `720` includes the computed sidebar. The detail area must accommodate the longest English permission row without clipping, which is why the sidebar width is measured per localization rather than picked arbitrarily.
- **Scan coupling.** `scanConfigFiles` does not merely hide tool cards: it gates the third-party config scanner. `showConfigToolsInPanel` additionally controls whether the palette's unscoped third source is drawn. Disabling scanning is the stricter and safer option for locked-down systems.
- **Key-style propagation coupling.** `SearchSession.refreshSearch` inserts `state.settings.searchKeyStyle.rawValue` into the corpus key, so changing the palette key style rebuilds the index. The same style flows into `refuseRestricted` and `displayName` so the clipboard output, toast text and rendered chord stay consistent with what the palette displays. Without this coupling, switching a palette to words glyphs would still paste and report symbols.
- **Probe independence.** `SettingsPaneProbe` reads only public preference-parsing logic and intentionally avoids asking for Screen Recording or Accessibility. This keeps the drag assistant from expanding the app's permission surface.

**Section sources**
- [AppSettingsModel.swift:428-564](file://Kaname/Core/Pure/AppSettingsModel.swift#L428-L564)
- [SettingsPaneProbe.swift:1-32](file://Kaname/Core/Pure/SettingsPaneProbe.swift#L1-L32)
- [SettingsView.swift:104-160](file://Kaname/UI/Settings/SettingsView.swift#L104-L160)
- [SearchSession.swift:198-354](file://Kaname/Core/Engine/SearchSession.swift#L198-L354)

## Performance Considerations

The design makes several deliberate trade-offs.

| Choice | Cost | Benefit |
|---|---|---|
| Debounce window of `0.35 s` | Last unsaved gesture may be lost on crash | Bursty UI activity compresses into one atomic file write. |
| Single `DispatchWorkItem` | One queued operation at a time | Race-free overwrite avoidance and cancellation-safe rescheduling. |
| Snapshot equality guard | Duplicate mutations are ignored | A repeated assignment never schedules a write. |
| Eager initial write | Small upfront I/O | Removes an empty-data-folder edge case and causes deleted fields to drop on disk after upgrade. |
| Full `Mirror` diff | Allocates a dictionary per comparison | Avoids forgetting newly added fields and keeps `changed:` useful for bug reports. |
| Disabled audit | Saves per-rebuild diagnostics | Turns off expensive reachability work when `autoAuditUnreachableShortcuts` is false. |
| Hidden panel metrics | Avoids recomputation of `keyStyle` and related rendering choices | Keeps the panel grid consistent between runs. |
| Integer validation rejection | Caller retains previous value | No invalid value can enter the normalized snapshot. |
| Clamping instead of rejecting geometry | May surprise an editor with a corrected number | Prevents impossible window dimensions from breaking panel layout. |
| Ordered paging-pair encode | Slightly less flexible iteration | Stable diff output across saves. |
| Corpus-key style component | Rebuilds search index on style switch | Prevents cached results from referencing a glyph style the palette no longer displays. |

The largest ongoing cost associated with settings is the unreachable-shortcut audit. It rebuilds execution-path information once per catalog rebuild and reports visible rows that cannot be triggered. Users who want maximum responsiveness can turn it off; users who want safety keep the default.

**Section sources**
- [SettingsStore.swift:26-104](file://Kaname/Core/Storage/SettingsStore.swift#L26-L104)
- [AppSettingsModel.swift:520-564](file://Kaname/Core/Pure/AppSettingsModel.swift#L520-L564)

## Troubleshooting Guide

### Settings file is newer than the installed build

The app logs:

```
settings.json is schema N, newer than M; running read-only
```

and refuses to rewrite the file. This happens automatically when a newer build wrote the payload and the user later launched an older build. Behaviour affected:

1. The file remains readable. Keys the old build knows about still appear in settings.
2. Any edit made through the UI is held in memory only until `flush()` is called on exit. Because `writeNow()` checks `canAutomaticallyRewrite(loadedSchemaVersion)`, the older build will not downgrade the file.
3. Upgrade to the build that created the file before attempting another write.

Verify with `cat ~/Library/Application\ Support/Kaname/settings.json` and compare the leading `schemaVersion` against the build's `AppSettingsSnapshot.currentSchemaVersion`.

### Half-written or corrupt settings file

The JSON store treats a corrupted load as a bad snapshot rather than trusting the trailing bytes. If corruption occurred during a previous write, the store's atomic write path isolates the damaged content under a `*.corrupt-*` filename instead of replacing the active file. Recover the last good settings by restoring that backup, then clear or replace the corrupted file.

### A numeric field shows its old value after typing

`NumericSettingInput` deliberately returns `nil` for anything that is not a bare integer inside the allowed range. The UI interprets that as "do not change the saved value". Retype without punctuation, units, signs, spaces or decimals, and confirm the value lies inside the stated range.

### A migrated setting appears wrong

Migration distinguishes untouched defaults from explicit user choices. Examples:

- The row-key migration moves only the exact previous `(↩)` / `(⌘↩)` pair. Changing one key on its own means the user chose something intentional, so the other key is not rewritten either.
- The v9 config-tool migration forces `showConfigToolsInPanel` to `false` because earlier versions showed tool cards unconditionally. The unrelated `scanConfigFiles` choice is preserved exactly.
- The v5 trigger migration maps `holdModifiers` and `doubleTapCommand` to `anyModifier` so people who relied on either side of the modifier keys do not lose access.
- A v13 install copies the hint panel's key style and key position into the palette; the newer palette-specific values already chosen by the user are unaffected by a second run.
- The v13 migration always nulls `triggerMode` on the way through, so a pre-v5 file stops carrying the obsolete key in its next save.

After any migration, the settings file is rewritten once and drops keys that the current struct no longer declares.

### Change-tracking reports no changed fields

`changedFieldNames(from:)` mirrors stored properties by label. If a new setting is added only to the struct and not to `describedFields`, `changedFieldNames` will still report it, but the explicit `changed:` line printed by the diff machinery expects parity. Tests enforce this contract; a drift causes a test failure rather than silent degradation. Verify both locations when diagnosing a mismatch.

### Launch-at-login says it is off but the login item remains registered

`resetToDefaults()` calls `applyLaunchAtLogin(false)` only when the persisted flag is true. Manual 1.x → 2.x installs may have left the flag unset while the system entry stayed registered. Use `syncLaunchAtLoginIfNeeded()` to re-resolve the system state against the persisted flag, and read `launchAtLoginMessage` after `setLaunchAtLogin(_:)` for the underlying `SMAppService` error.

### Panel overlay is misaligned after moving System Settings

`SettingsPaneProbe` returns `nil` whenever the split-frame metadata is unavailable or malformed, causing the guidance panel to centre on the window instead of guessing a sidebar coordinate. If alignment looks wrong, verify that the saved split frame still has a positive width at index `2`, and treat a missing entry as an expected fallback rather than a defect.

### Configuration tools appear even though `showConfigToolsInPanel` is false

That switch controls panel rendering. Scanning and conflict discovery remain connected to the scanner layer, so findings may still arrive. Hide them by turning off `scanConfigFiles` to stop third-party config files from being opened at all.

### Keyboard interaction changed after editing `settings.json` manually

Manual edits are subject to `normalized()`. Values outside declared ranges are clamped, `holdDelay` is rounded, and blank identifiers are removed. If a manual edit produced unexpected behaviour, inspect the normalized form rather than the raw file — the two are designed to disagree after clamping.

### Permission or recording buttons behave differently than expected

The Trigger tab's accessibility note and recording controls drive runtime permission checks rather than persisting state. The Permissions tab requests system access through the standard privacy sheet, and the result is observed through the app's permission centre. A missing permission shows a guidance message; granting it does not create a new settings key.

### About/Diagnostics log is empty

Check both `diagnosticsEnabled` and `verboseDiagnostics`. Without the former, no log file is written. Without the latter, only the default level is recorded; verbose debugging is excluded because it contains high-frequency tracing. Collect logs from `~/Library/Logs/com.suliveevil.kaname` and export them from the About page rather than attaching the full directory.

### Search palette glyphs look inconsistent with the clipboard or toast text

Since v13, the palette has its own `searchKeyStyle`, independent of `keyStyle`. If a palette switched to words glyphs but exported symbols, check the `searchKeyStyle` value rather than `keyStyle`. The value flows into `OverlayView`'s card renderer, `SearchSession.corpusKey`, `refuseRestricted` and `displayName`; a mismatch here indicates the palette setting was overwritten by something outside the Settings UI. Exporting diagnostics from the About page prints `searchKeyStyle`, `searchKeyPosition`, `searchPlacement` and `searchOrder` alongside the corresponding hint-panel keys, which makes the divergence explicit in a bug report.

**Section sources**
- [SettingsStore.swift:50-186](file://Kaname/Core/Storage/SettingsStore.swift#L50-L186)
- [SettingsPayload.swift:32-110](file://Kaname/Core/Pure/SettingsPayload.swift#L32-L110)
- [NumericSettingInput.swift:1-22](file://Kaname/Core/Pure/NumericSettingInput.swift#L1-L22)
- [AppSettingsModel.swift:428-564](file://Kaname/Core/Pure/AppSettingsModel.swift#L428-L564)
- [SettingsPaneProbe.swift:1-32](file://Kaname/Core/Pure/SettingsPaneProbe.swift#L1-L32)
- [DiagnosticsExporter.swift:215-218](file://Kaname/Core/Services/DiagnosticsExporter.swift#L215-L218)

## Conclusion

Kaname's settings system is intentionally small and defensive. One Codable envelope wraps thirteen schema versions; one normalized snapshot owns the defaults; one main-actor store provides exactly one debounced writer; and one diff subsystem keeps bug reports grounded in the field that actually changed.

Version 13 splits the layout configuration from a single hint-panel block into hint panel and search palette. `panelPlacement`, `panelOrder`, `keyStyle` and `keyPosition` remain with the hint panel, while `searchPlacement`, `searchOrder`, `searchKeyStyle` and `searchKeyPosition` carry palette-specific choices. Two of the four inherit the previously shared defaults and do not require a migration step; the other two copy the hint panel's stored values so a palette configured as a reference card remembers its own glyphs and key positions after upgrade. Adding one more paired field requires updating only these two blocks plus the corresponding tests, because the shared behaviour lives in the `maxItemsPerPage`/`maxDescriptionLength` block instead.

The most important operational rules are:

1. Missing settings become defaults; unknown keys disappear on the next safe save.
2. Every persistent numeric field is either rejected at the text field or clamped into a closed range.
3. `holdDelay` is rounded to one decimal place after clamping, so floating-point tails never reach `settings.json`.
4. The 0.35-second write window coalesces bursts while keeping crash loss bounded to one gesture.
5. A file written by a newer build is read but never overwritten, protecting forward-compatibility metadata across downgrades.
6. Corruption is isolated through atomic replacement and `*.corrupt-*` salvage rather than deleted silently.
7. Fields are grouped so that shared behaviour—most notably per-group row limits and catalogue filters—remains synchronized between the hint panel and the search palette.
8. Palette key style is propagated consistently into the corpus index, clipboard output, toast text and refusal notices, so the two surfaces stay visually coherent even when styled differently.

The schema-version comment block in `AppSettingsSnapshot` and the test suite together form the migration contract. Adding a field requires adding it to `describedFields`, the encoder, the decoder, and the relevant verification tests; changing an existing default requires a migration block when a real user value could be mistaken for an untouched default.

For related storage behaviour, consult the Privacy and Storage Model for how usage data, logs and the `Application Support` directory are isolated. For state recovery, use the Troubleshooting guidance covering future-schema reads, corrupt payloads, stale migration state and invalid user input.