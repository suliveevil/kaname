# Settings Envelope & Schema Migration

<cite>
**Referenced Files in This Document**
- [SettingsPayload.swift](file://Kaname/Core/Pure/SettingsPayload.swift)
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [NumericSettingInput.swift](file://Kaname/Core/Pure/NumericSettingInput.swift)
- [SettingsStore.swift](file://Kaname/Core/Storage/SettingsStore.swift)
- [DataDirectory.swift](file://Kaname/Core/Storage/DataDirectory.swift)
- [NumericSettingInputTests.swift](file://Tests/KanameCoreTests/NumericSettingInputTests.swift)
- [SettingsDefaultsTests.swift](file://Tests/KanameCoreTests/SettingsDefaultsTests.swift)
- [V21SettingsDefaultsTests.swift](file://Tests/KanameCoreTests/V21SettingsDefaultsTests.swift)
</cite>

## Table of Contents

1. [Introduction](#introduction)
2. [Envelope Structure and Schema Version Semantics](#envelope-structure-and-schema-version-semantics)
3. [On-Disk JSON Keys by Tab](#on-disk-json-keys-by-tab)
4. [Migration Detection and Upgrade Path](#migration-detection-and-upgrade-path)
5. [Refusing Newer Files](#refusing-newer-files)
6. [Write Coalescing and Atomic Replacement](#write-coalescing-and-atomic-replacement)
7. [Numeric Validation Rules](#numeric-validation-rules)
8. [Corruption Salvage Naming Convention](#corruption-salvage-naming-convention)
9. [Backwards Compatibility and Deprecation Notes](#backwards-compatibility-and-deprecation-notes)
10. [Troubleshooting and Recovery](#troubleshooting-and-recovery)
11. [Conclusion](#conclusion)

## Introduction

`settings.json` is Kaname's durable user configuration file. It is written into `~/Library/Application Support/Kaname` as a JSON envelope containing two top-level entries:

- A monotonically increasing integer schema version.
- The settings record, represented in the codebase by `AppSettingsSnapshot`.

The project intentionally keeps the on-disk format separate from the running object graph so that old configurations survive reinstallations, downgrades, and partial writes. The envelope itself (`SettingsPayload`) is minimal; the behaviour of every setting field belongs to `AppSettingsSnapshot`, its migration helper (`SettingsMigrator`), its normalization pass, and its numeric validation helpers.

This document describes the envelope, the seven visible tabs' fields and defaults, migration history, write semantics, validation rules, and corruption handling. It is written so a reader with limited background can understand what each key means, which values are accepted, and how the app protects an existing configuration when it cannot be decoded or when it comes from a newer build.

**Section sources**
- [SettingsPayload.swift:1-10](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L10)
- [DataDirectory.swift:1-18](file://Kaname/Core/Storage/DataDirectory.swift#L1-L18)
- [SettingsStore.swift:1-15](file://Kaname/Core/Storage/SettingsStore.swift#L1-L15)

## Envelope Structure and Schema Version Semantics

The stored envelope is a nonisolated, `Codable` struct with exactly two properties:

| JSON key | Swift type | Meaning |
|---|---|---|
| `schemaVersion` | integer | Immutable snapshot version used for migration routing and downgrade protection. |
| `settings` | object | The `AppSettingsSnapshot` record written by this build. |

Only one file uses this envelope: `settingsStore.fileStore` opens `settings.json` and decodes it into `SettingsPayload`. The `settings` object is then migrated and assigned to the store's published `settings` property, which drives the rest of the application.

The schema version is significant in three ways:

1. **Upgrade detection.** On load, the store compares the file's version with `AppSettingsSnapshot.currentSchemaVersion`. When the file is older, diagnostic information records that an upgrade occurred.
2. **Migration selection.** `SettingsMigrator.migrate(_:)` examines `payload.schemaVersion` and runs only the steps that apply to versions strictly below their step boundary.
3. **Downgrade protection.** The same comparison decides whether the process is allowed to rewrite the file at all.

A payload whose `schemaVersion` equals the running build is treated as current: no fields are rewritten, and legacy keys have already been removed by previous versions because they are never encoded back into the record.

```mermaid
flowchart TD
    Start["Open settings.json"] --> Read["Decode SettingsPayload"]
    Read --> Decoded{"Decodable?"}
    Decoded -->|No| Corrupt["Rename to corrupt-* timestamp.json"]
    Corrupt --> Defaults["Use AppSettingsSnapshot defaults"]
    Decoded -->|Yes| Compare["Compare schemaVersion"]
    Compare --> Older{"Older than current build?"}
    Older -->|Yes| Migrate["Run applicable migration steps"]
    Older -->|No| Current["Use payload unchanged"]
    Compare --> Future{"Newer than current build?"}
    Future -->|Yes| ReadOnly["Mark loadedSchemaVersion future; refuse automatic rewrite"]
    Future -->|No| Current
    Migrate --> Use["Assign normalized AppSettingsSnapshot"]
    Current --> Use
    Defaults --> Use
```

**Diagram sources**
- [SettingsStore.swift:44-82](file://Kaname/Core/Storage/SettingsStore.swift#L44-L82)
- [SettingsPayload.swift:11-108](file://Kaname/Core/Pure/SettingsPayload.swift#L11-L108)

**Section sources**
- [SettingsPayload.swift:1-14](file://Kaname/Core/Pure/SettingsPayload.swift#L1-L14)
- [SettingsStore.swift:44-82](file://Kaname/Core/Storage/SettingsStore.swift#L44-L82)

## On-Disk JSON Keys by Tab

The following tables list the top-level keys owned by the seven visible Settings tabs, together with default values and validation rules. They are derived from `AppSettingsSnapshot` and its `encode(to:)` implementation rather than reconstructed manually. Only the settings tab is documented here; the other six tabs contribute different subkeys or use the shared numeric/hotkey validation described later.

### General Tab

| JSON key | Type | Default | Valid values / behaviour |
|---|---|---|---|
| `modifierTriggerEnabled` | boolean | `true` | Enables or disables modifier-based triggers. |
| `hotkeyTriggerEnabled` | boolean | `true` | Enables hotkeys while still allowing modifiers when that switch is also enabled. |
| `triggerGesture` | string | `hold` | Gesture mode selected from `TriggerGesture`. |
| `triggerKey` | string | `rightCommand` | Selected trigger key from `TriggerKey`; some cases accept multiple physical keys internally. |
| `holdDelay` | number | `0.5` | Double precision delay clamped through normalization after editing. Numeric input accepts whole numbers only where the surrounding validator supplies an integer range. |
| `panelHotkey` | object | panel default hotkey | Optional `HotkeySpec` with `keyCode` and `modifiers`. Missing keys fall back to defaults. |
| `searchHotkey` | object | search default hotkey | Optional `HotkeySpec` with `keyCode` and `modifiers`. |
| `switchHotkey` | object | switch default hotkey | Optional `HotkeySpec`; the test suite confirms `switchDefault` is the expected default. |
| `showExecutedHUD` | boolean | `true` | Controls the HUD shown after action execution. |
| `autoAuditUnreachableShortcuts` | boolean | `true` | Controls automatic auditing of shortcuts that cannot reach their menu path. |

### Trigger Tab

| JSON key | Type | Default | Valid values / behaviour |
|---|---|---|---|
| `triggerMode` | object | absent | Legacy-only key retained during migration decoding. Never appears in an encoded snapshot. |
| `modifierTriggerEnabled` | boolean | `true` | Also exposed by the General tab; persisted alongside trigger gestures. |
| `hotkeyTriggerEnabled` | boolean | `true` | Also exposed by the General tab; persists independently of gesture state. |
| `triggerGesture` | string | `hold` | Holds, double-tap, or another defined gesture mode. |
| `triggerKey` | string | `rightCommand` | Physical key or special modifier selector used to start the trigger. |

Legacy `triggerMode` values such as `holdModifiers`, `doubleTapCommand`, `hotkey`, and `disabled` are decoded only for backward compatibility. After migration, the corresponding switches and gesture become stable. The test suite verifies that `testReencodedSettingsOmitTriggerMode` leaves no `triggerMode` key behind.

### Appearance Tab

| JSON key | Type | Default | Valid values / behaviour |
|---|---|---|---|
| `panelPlacement` | string | `coverWindow` | Where the search palette is placed; tests confirm this default explicitly. |
| `fixedPanelWidth` | number | `720` | Fixed width; tests assert this value directly. |
| `fixedPanelHeight` | number | `620` | Fixed height for fixed-size layouts. |
| `keyStyle` | string | `symbols` | Style applied to the hint panel's key display. |
| `columnCount` | integer | `2` | Number of columns in the panel. |
| `panelOrder` | string | `byModifier` | Ordering rule for the panel rows. |
| `keyPosition` | string | `right` | Positioning rule for displayed keys. |
| `panelTheme` | string | `system` | Theme chosen for the overlay and panel surfaces. |

For payloads older than schema version 13, the migration copies `keyStyle` and `keyPosition` into the new `searchKeyStyle` and `searchKeyPosition` fields. This prevents an installation that changed those values from producing a palette with unexpected symbols after the layout split.

### Statistics Tab

| JSON key | Type | Default | Valid values / behaviour |
|---|---|---|---|
| `usageSortField` | string | `shortcut` | Sorts usage breakdown by shortcut or another supported sort field. Unknown values fall back to the default. |
| `maxItemsPerPage` | integer | `24` | Maximum results per page. Numeric validators constrain the UI entry; its full range is declared alongside the snapshot. |
| `maxDescriptionLength` | integer | `30` | Maximum visible description length. Its declared range bounds numeric input validation. |
| `excludedBundleIDs` | array | empty array | Bundle identifiers excluded from scanning. |
| `ignoredCommands` | array | empty array | Commands suppressed from normal processing. An earlier representation using title strings is decoded for compatibility and converted before persistence. |

### Conflicts Tab

The conflicts view derives its data from the conflict scanner and cache rather than individual settings keys. Persistence-related keys relevant to conflict behaviour include:

| JSON key | Type | Default | Valid values / behaviour |
|---|---|---|---|
| `includeBuiltInCatalog` | boolean | `true` | Whether built-in catalog items participate in conflict detection and matching. |
| `scanConfigFiles` | boolean | `true` | Whether external configuration files are scanned. Earlier builds assumed scanning was always on, so payloads before v9 receive a true default but retain any explicit value. |
| `exclude`-style entries | — | not present under this name | Conflict analysis reads runtime configuration; there is no single conflict-array key in the settings record. |

### Permissions Tab

Permissions are granted and reported through the permission subsystem rather than as plain booleans in the snapshot. Relevant persistence keys include:

| JSON key | Type | Default | Valid values / behaviour |
|---|---|---|---|
| `launchAtLogin` | boolean | `false` | Request status stored alongside launch-at-login behaviour. Changing this value synchronizes the macOS login item registration. |
| `language` | string | `system` | Preferred interface language. System remains valid even if a locale becomes unavailable. |

### About and Diagnostics Tab

| JSON key | Type | Default | Valid values / behaviour |
|---|---|---|---|
| `diagnosticsEnabled` | boolean | `true` | Enables diagnostic recording. |
| `verboseDiagnostics` | boolean | `false` | Produces more detailed diagnostics when available. |
| `showDockIcon` | boolean | `false` | Controls Dock icon visibility. |
| `pinFavoritesToTop` | boolean | `true` | Pinning preference for favorites. |
| `favoritesCanBeFiltered` | boolean | `false` | Whether favorites remain selectable during filtering. |
| `showDisabledItems` | boolean | `true` | Whether disabled items appear in lists. |
| `showAppleMenu` | boolean | `false` | Whether Apple menu entries participate in catalog operations. |
| `runRowKey` | object | run row default | Hotkey applied to the currently selected result. |
| `copyRowKey` | object | copy row default | Copy-related hotkey. These two keys share migration logic that recognizes their untouched legacy pair. |
| `pagingPairs` | array | semicolon plus quote | Set of paging combinations; unknown set members are ignored, preserving known pairs instead of failing the file. |
| `showConfigToolsInPanel` | boolean | `false` | Controls whether config-tool cards appear in the panel. For payloads before v9, this becomes false rather than retaining a hidden-but-unspecified decision. |

### Derived Behaviours Worth Noting

Several stored values influence output without being directly edited by users:

- `normalized()` rounds floating-point values such as `holdDelay` before persistence. A value written as `0.9000000000000001` is therefore persisted as `0.9`, avoiding trailing binary noise across repeated edits.
- `triggerMode` is intentionally omitted from `encode(to:)`, so once migration has copied its meaning into independent switches, the deprecated key disappears on the next save.
- The snapshot is `Equatable`, which lets the store skip redundant debounced writes when the new value equals the previously published value.

**Section sources**
- [AppSettingsModel.swift:148-470](file://Kaname/Core/Pure/AppSettingsModel.swift#L148-L470)
- [AppSettingsModel.swift:479-500](file://Kaname/Core/Pure/AppSettingsModel.swift#L479-L500)
- [V21SettingsDefaultsTests.swift:1-19](file://Tests/KanameCoreTests/V21SettingsDefaultsTests.swift#L1-L19)

## Migration Detection and Upgrade Path

Migration is performed by `SettingsMigrator`, which is separate from the persistence layer so each version boundary can be reviewed independently. The current version is obtained from `AppSettingsSnapshot.currentSchemaVersion`, currently **13**.

| Boundary | Key change | Migration behaviour |
|---|---|---|
| Pre-4 | Two legacy row-key defaults were in effect simultaneously. | If both keys equal their exact legacy defaults, move them to the current defaults. A custom pair, or only one custom half, is left untouched. |
| Pre-5 | Legacy four-way `triggerMode` is replaced by two enable flags, a gesture, and a trigger key. | `holdModifiers` maps to modifier trigger enabled, hold gesture, and `anyModifier`. `doubleTapCommand` maps similarly but keeps both trigger switches active. `hotkey` and `disabled` turn off the modifier-trigger branch while keeping hotkeys live for `hotkey`. |
| Pre-6 | `panelOrder` did not exist. | Decode falls back to the former effective default. No explicit rewrite is needed. |
| Pre-7 | `doubleTapWindow` was removed. | The value is discarded; window timing now follows system double-click behaviour. |
| Pre-9 | `showConfigToolsInPanel` did not exist. | Old payloads become `false`. Existing `scanConfigFiles` is preserved because the two switches are independent. |
| Pre-13 | Palette layout settings now split between hint and palette surfaces. | `searchKeyStyle` and `searchKeyPosition` inherit the parent key style and position so an existing install does not unintentionally change the palette. |
| All | `triggerMode` is removed from encoding. | The last migration step sets `triggerMode` to `nil`, and `encode(to:)` deliberately omits it. |

Migration returns `settings.normalized()`, so rounding and other structural normalizations happen in one place.

```mermaid
flowchart TD
    Payload["Loaded SettingsPayload"] --> V4{"version < 4"}
    V4 -->|Yes| RowKeys["Move untouched legacy run/copy defaults"]
    V4 -->|No| V5
    RowKeys --> V5{"version < 5"}
    V5 -->|Yes| TriggerSplit["Split triggerMode into switches, gesture, and trigger key"]
    V5 -->|No| V9
    TriggerSplit --> V9{"version < 9"}
    V9 -->|Yes| ConfigTools["Set showConfigToolsInPanel = false if absent"]
    V9 -->|No| V13
    ConfigTools --> V13{"version < 13"}
    V13 -->|Yes| PaletteCopy["Copy keyStyle and keyPosition into search variants"]
    V13 -->|No| ClearLegacy
    PaletteCopy --> ClearLegacy["Clear triggerMode"]
    ClearLegacy --> Normalize["Return normalized snapshot"]
```

**Diagram sources**
- [SettingsPayload.swift:62-108](file://Kaname/Core/Pure/SettingsPayload.swift#L62-L108)

**Section sources**
- [SettingsPayload.swift:15-108](file://Kaname/Core/Pure/SettingsPayload.swift#L15-L108)
- [SettingsDefaultsTests.swift:35-196](file://Tests/KanameCoreTests/SettingsDefaultsTests.swift#L35-L196)

## Refusing Newer Files

When the decoder succeeds but the file claims a schema version greater than `currentSchemaVersion`, the store logs an error message indicating that it is running read-only and stores the detected schema version. The affected object is still exposed in memory so existing panes can render the subset that is understood.

Automatic writes are blocked by `canAutomaticallyRewrite(schemaVersion:)`, which requires the loaded schema version to be less than or equal to the running build. Because the check happens immediately before saving, a newer file survives a downgrade unmodified. Only the first refusal is logged once per process, so repeated failed-write attempts do not flood the diagnostics.

This design exists for a specific reason: a newer build may add fields that an older build does not know about. Rewriting the file would remove those unknown fields silently, making recovery difficult and losing choices made in a later release.

```mermaid
sequenceDiagram
    participant User as "User"
    participant Store as "SettingsStore"
    participant Migrator as "SettingsMigrator"
    participant File as "JsonFileStore"

    User->>Store: Edit any setting
    Store->>Store: schedulePersist()
    Store->>Store: Debounce 0.35 seconds
    Store->>File: Save latest Snapshot
    File-->>Store: encode to memory
    Store->>Migrator: canAutomaticallyRewrite(loadedSchemaVersion)
    Migrator-->>Store: false when file is newer
    Store->>Store: Log error once and return
    Store-->>User: In-memory settings continue changing
```

**Diagram sources**
- [SettingsStore.swift:139-165](file://Kaname/Core/Storage/SettingsStore.swift#L139-L165)
- [SettingsPayload.swift:19-35](file://Kaname/Core/Pure/SettingsPayload.swift#L19-L35)

**Section sources**
- [SettingsStore.swift:28-31](file://Kaname/Core/Storage/SettingsStore.swift#L28-L31)
- [SettingsStore.swift:139-165](file://Kaname/Core/Storage/SettingsStore.swift#L139-L165)
- [SettingsPayload.swift:19-35](file://Kaname/Core/Pure/SettingsPayload.swift#L19-L35)

## Write Coalescing and Atomic Replacement

`SettingsStore` is the single writer of `settings.json`. Every assignment to its published `settings` property calls `schedulePersist()` unless loading is still in progress or the value is equal to its previous value.

Debouncing uses a single `DispatchWorkItem`:

1. A pending write is cancelled whenever a new change arrives.
2. A new work item captures a weak reference to the store.
3. The work item runs on the main actor after `0.35` seconds.
4. Fire time chooses the latest `AppSettingsSnapshot`, preventing older changes from overwriting newer ones.

Because the snapshot is the authoritative source of truth and debouncing only controls *when* it is written, dragging a slider, typing inside an editor, or applying many preferences in succession produces one disk write.

Termination and preview teardown call `flush()`, which cancels any pending item and invokes `writeNow()` immediately. This is important because termination has no guarantee of reaching another debounce cycle.

Writing is rejected when the loaded schema version is newer than the running build. Even a successful JSON encode is refused, because replacing the file is considered destructive for future payloads.

Atomic replacement is handled at a lower level. `JsonFileStore.save` encodes to memory first, creates the directory if necessary, and writes with the `.atomic` option. A failure is logged rather than interpreted as success, so an interrupted or failing process does not leave a partially updated `settings.json`.

```mermaid
sequenceDiagram
    participant UI as "Settings UI"
    participant Store as "SettingsStore"
    participant Queue as "Main queue delayed work"
    participant Store as "SettingsStore"
    participant File as "JsonFileStore"

    UI->>Store: settings = newValue
    Store->>Store: compare with oldValue
    Store->>Queue: schedulePersist()
    Note over Queue: Cancel prior item
    Queue->>Store: writeNow() after 0.35 s
    Store->>Store: reject write if schemaVersion is newer
    Store->>File: save(SettingsPayload)
    File->>File: encode in memory
    File->>File: write settings.json atomically
```

**Diagram sources**
- [SettingsStore.swift:20-24](file://Kaname/Core/Storage/SettingsStore.swift#L20-L24)
- [SettingsStore.swift:139-186](file://Kaname/Core/Storage/SettingsStore.swift#L139-L186)
- [DataDirectory.swift:73-102](file://Kaname/Core/Storage/DataDirectory.swift#L73-L102)

**Section sources**
- [SettingsStore.swift:20-24](file://Kaname/Core/Storage/SettingsStore.swift#L20-L24)
- [SettingsStore.swift:32-33](file://Kaname/Core/Storage/SettingsStore.swift#L32-L33)
- [SettingsStore.swift:95-165](file://Kaname/Core/Storage/SettingsStore.swift#L95-L165)
- [DataDirectory.swift:73-102](file://Kaname/Core/Storage/DataDirectory.swift#L73-L102)

## Numeric Validation Rules

`NumericSettingInput.value(from:in:)` validates draft text before it replaces a numeric setting. It is intentionally conservative: anything that is not a bare whole number within the supplied range is rejected, and the caller retains the existing value.

### Accepted Input

| Input pattern | Result |
|---|---|
| `"24"` | `24` when `24` is inside the given range. |
| Leading or trailing whitespace or newline characters | Trimmed and validated normally. |
| Full-width digits such as `２４` | Converted to ASCII digits and parsed. |
| Exact boundary values | Accepted when they lie within the inclusive range. |

### Rejected Input

| Input pattern | Reason |
|---|---|
| Empty string | Nothing to parse. |
| Whitespace only | Empty after trimming. |
| `"24.0"` | Contains a decimal point; only integers are allowed. |
| Negative values | Fails the ASCII-digit check before range checking. |
| `" +24"` | Signs are not permitted. |
| `"1 2"` | Space inside the digit sequence fails the character check. |
| `"24 pt"` | Non-ASCII-digit characters remain after fullwidth folding. |
| Alphabetic text | Not numbers. |
| Extremely large values | Exceed `Int` capacity and fail parsing. |

Because `holdDelay` is modeled as a `Double`, editors backed by integer-range validation can still rely on this helper for bounded whole-number entries elsewhere in the numeric-setting surface. The numeric validator must therefore be regarded as stricter than general `Double` storage: it enforces both textual purity and membership in a closed integer range.

```mermaid
flowchart TD
    Draft["Draft String"] --> Fold["Convert full-width digits to half-width"]
    Fold --> Trim["Trim whitespace and newlines"]
    Trim --> Empty{"Empty?"}
    Empty -->|Yes| Reject["Reject and keep previous value"]
    Empty -->|No| Digits{"All ASCII digits?"}
    Digits -->|No| Reject
    Digits -->|Yes| Parse["Parse Int"]
    Parse --> Parsed{"Parsed successfully?"}
    Parsed -->|No| Reject
    Parsed -->|Yes| Range{"Inside closed range?"}
    Range -->|No| Reject
    Range -->|Yes| Accept["Accept validated Integer"]
```

**Diagram sources**
- [NumericSettingInput.swift:1-22](file://Kaname/Core/Pure/NumericSettingInput.swift#L1-L22)

**Section sources**
- [NumericSettingInput.swift:1-22](file://Kaname/Core/Pure/NumericSettingInput.swift#L1-L22)
- [NumericSettingInputTests.swift:1-37](file://Tests/KanameCoreTests/NumericSettingInputTests.swift#L1-L37)

## Corruption Salvage Naming Convention

If reading `settings.json` fails during decoding, the file is not deleted. Instead, `JsonFileStore.load` renames it beside the original path with the convention:

```
settings.corrupt-<unix-epoch>.json
```

The timestamp is generated from the current wall-clock interval since the Unix epoch, cast to an integer. The extension stays `.json` so the backup is recognizable as a JSON payload, while the intermediate `corrupt-<timestamp>` segment makes it easy to identify which backup corresponds to a particular load attempt.

The backup is created through `FileManager.moveItem`, not a copy, so the original location disappears and the application starts from `AppSettingsSnapshot()`. Diagnostic errors include both the original file name and the full path of the salvage copy. If the rename itself fails, a second error records the decode exception without discarding either candidate file.

Because the store's initialization is guarded by `isLoading`, the very first `writeNow()` call after loading defaults eagerly creates a fresh `settings.json`. That means a newly salvaged copy survives alongside a newly written default until the user restores it.

```mermaid
flowchart TD
    Read["Read settings.json bytes"] --> Decode["JSONDecoder.decode(SettingsPayload)"]
    Decode --> OK{"Success?"}
    OK -->|Yes| Proceed["Migrate and populate settings"]
    OK -->|No| Stamp["Generate corrupt timestamp"]
    Stamp --> Build["Build settings.corrupt-timestamp.json path"]
    Build --> Move["Move original file to backup"]
    Move --> MoveOK{"Move succeeded?"}
    MoveOK -->|Yes| Backup["Log original and backup paths"]
    MoveOK -->|No| MoveError["Log decode failure without removing source"]
    Backup --> Proceed
    MoveError --> Proceed
```

**Diagram sources**
- [DataDirectory.swift:73-102](file://Kaname/Core/Storage/DataDirectory.swift#L73-L102)

**Section sources**
- [DataDirectory.swift:73-102](file://Kaname/Core/Storage/DataDirectory.swift#L73-L102)
- [SettingsStore.swift:44-82](file://Kaname/Core/Storage/SettingsStore.swift#L44-L82)

## Backwards Compatibility and Deprecation Notes

Tolerant decoding is a deliberate requirement. Every field decodes with optional or fallback behaviour, so a file missing a key obtains its default instead of failing to load. Known historical behaviour includes:

| Deprecated element | Status | Recommended handling |
|---|---|---|
| `triggerMode` | Removed from encoded snapshots | Keep reading it temporarily. Convert to `modifierTriggerEnabled`, `hotkeyTriggerEnabled`, `triggerGesture`, and `triggerKey` during migration, then clear it. |
| `allowPanelExecute` | Removed in v2.1 | Unknown key; ignore during decoding. |
| `allowSearchExecute` | Removed in v2.2 | Unknown key; ignore during decoding. |
| `doubleTapWindow` | Removed before current schema | Ignore; window timing now follows system behaviour. |
| `ignoredCommandTitles` | Replaced by structured `ignoredCommands` | Decode the legacy string list when the newer form is absent. |
| Legacy run-row key pair | Retained as special sentinel values | Migrate only when *both* keys match the exact untouched legacy defaults. |

Two principles govern these decisions:

1. **Adding a field never requires a rewrite.** A missing key yields its default, so old payloads load correctly without migration.
2. **Deleting a field must not destroy an unintended user choice.** Explicitly recorded values should not be overwritten; only truly untouched defaults may move.

The most carefully guarded example is the run/copy key pair. Moving both keys preserves intended behaviour for users who never chose anything. Moving only one half of a mismatched pair would break hand-tuned shortcuts, so the migration requires the exact legacy pair. Similarly, migrating the legacy `triggerMode` only when present avoids treating a modern empty payload as “everything disabled”.

Deprecations should be followed by:

- Leaving the old key readable during a transition period.
- Performing conversion in `migrate(_:)` only when the incoming version predates the target boundary.
- Clearing the deprecated property before returning.
- Removing the key from `CodingKeys` and `encode(to:)` once it is no longer meaningful to persist.
- Adding or updating unit tests that cover the untouched-case, the custom-value case, and the re-encoded absence of the old key.

**Section sources**
- [AppSettingsModel.swift:285-470](file://Kaname/Core/Pure/AppSettingsModel.swift#L285-L470)
- [SettingsPayload.swift:15-108](file://Kaname/Core/Pure/SettingsPayload.swift#L15-L108)
- [SettingsDefaultsTests.swift:35-196](file://Tests/KanameCoreTests/SettingsDefaultsTests.swift#L35-L196)

## Troubleshooting and Recovery

| Symptom | Likely cause | Recommended action |
|---|---|---|
| Application starts with defaults after a malformed edit | `JSONDecoder` threw during load | Inspect `*.corrupt-<timestamp>.json` for recoverable content. |
| New settings disappear after quitting when opened from a newer build | Loaded `schemaVersion` exceeds `currentSchemaVersion` | Do not force-write; open the file in a newer build, verify the unknown fields, then restore it. |
| Redundant writes appear during long edits | Normal debounced behavior coalesced recent edits | None required; the next scheduled write contains the latest state. |
| `triggerMode` reappears unexpectedly | Manual editing bypassed the migration path | Remove the key from the on-disk JSON; the encoder will not reintroduce it. |
| Launch-at-login flag disagrees with macOS system state | Preference and system registration desynchronized | Call the synchronization method; it registers or unregisters only when the persisted state warrants the change. |
| Screenshot harness changes the installed settings | Preview session modified the in-process snapshot and flushed on end | Run the harness with preview lifecycle methods rather than letting normal edits escape to disk. |

Recovery checklist:

1. Confirm which file caused decoding failure using the diagnostic log.
2. Locate `settings.corrupt-<unix-epoch>.json` in the application support directory.
3. Compare the salvage copy with the freshly written defaults.
4. If the salvage copy is usable, restore it under `settings.json`.
5. Restart Kaname and verify the expected schema version and fields.
6. If restoration is impossible, preserve the corrupt backup before deleting it.

**Section sources**
- [SettingsStore.swift:44-82](file://Kaname/Core/Storage/SettingsStore.swift#L44-L82)
- [SettingsStore.swift:84-93](file://Kaname/Core/Storage/SettingsStore.swift#L84-L93)
- [SettingsStore.swift:107-137](file://Kaname/Core/Storage/SettingsStore.swift#L107-L137)
- [DataDirectory.swift:73-102](file://Kaname/Core/Storage/DataDirectory.swift#L73-L102)

## Conclusion

`SettingsPayload(schemaVersion:)` provides a small, explicit boundary around Kaname's evolving configuration format. The integer envelope is what allows three distinct safety guarantees:

1. An older payload can migrate forward without losing known settings.
2. A newer payload can be rendered from its understood subset while remaining immutable to automatic writes.
3. A payload that cannot be decoded is renamed to `settings.corrupt-<unix-epoch>.json` rather than destroyed.

Combined with main-actor debouncing of `0.35` seconds, a single `DispatchWorkItem`, latest-state capture at write time, and atomic `.atomic` file replacement, the store reduces both transient write races and irreversible overwrite risk. Numeric validation adds one more defensive layer by rejecting non-whole-text input and out-of-range values before they reach stored fields.

Future schema evolution should follow the existing pattern: declare a new `currentSchemaVersion`, add fields with safe defaults, convert only clearly defaulted legacy values in a version-gated migration step, clear obsolete keys, and add tests covering untouched, custom, and re-encoded states.