# BetterTouchTool Scanner

<cite>
**Referenced Files in This Document**
- [BetterTouchToolScanner.swift](file://Kaname/Core/Pure/BetterTouchToolScanner.swift)
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)
- [ConfigTool.swift](file://Kaname/Core/Pure/ConfigTool.swift)
- [KeyMapper.swift](file://Kaname/Core/Pure/KeyMapper.swift)
- [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
- [ConfigScannerTests.swift](file://Tests/KanameCoreTests/ConfigScannerTests.swift)
</cite>

## Table of Contents

1. Introduction
2. Project Structure
3. Core Components
4. Architecture Overview
5. Detailed Component Analysis
6. Dependency Analysis
7. Performance Considerations
8. Troubleshooting Guide
9. Conclusion

## Introduction

The BetterTouchTool scanner is a read-only configuration importer that translates keyboard shortcuts defined in BetterTouchTool's data store into Kaname's normalized shortcut representation. It does not modify BetterTouchTool, launch it, or register global keys itself. Its job is to find the latest supported store file, open it read-only through SQLite, extract the JSON payload of trigger rows, and convert each enabled global keyboard shortcut into a `ConfigBinding` that later becomes a `BindingItem`.

A key design point is that the implementation follows what the documentated `BTT*` fields say rather than trying to interpret every Core Data column. The Core Data filename changes across BetterTouchTool versions, so the scanner picks the newest matching database by directory listing and modification time instead of hardcoding it. Only rows whose JSON declares the proper keyboard-shortcut trigger class are considered, and only those that are explicitly enabled and resolve to the global container are included. Application-scoped triggers are skipped so they cannot appear as always-on conflicts with system or menu commands.

This document explains file discovery, trigger filtering, keycode translation, modifier decoding, title selection, and how the result enters Kaname's conflict analysis. It also notes the actual limitations: app-scoped entries are excluded, unrecognized layouts are dropped, and the schema is assumed but not formally validated.

## Project Structure

The scanner lives inside the platform-independent Swift core alongside other third-party tool scanners. Related files have separate responsibilities:

| File | Responsibility |
|---|---|
| `BetterTouchToolScanner.swift` | Finds the store, opens the SQLite database, parses trigger JSON, resolves keys and modifiers, and emits `ConfigBinding` values. |
| `ConfigTool.swift` | Declares the better-touch-tool case, its display name, layer, and search path `Library/Application Support/BetterTouchTool`. |
| `ConfigFileScanner.swift` | Provides `firstExistingPath`, memory limits, JSON decoding helpers, and the dispatch table that routes `.betterTouchTool` to this scanner. |
| `KeyMapper.swift` | Maps macOS virtual key codes to stable tokens such as `space`, `return`, `esc`, `f1`–`f20`, arrows, and digits. |
| `KeyChord.swift` | Supplies `ModifierSet` and `KeyToken`, which are combined into the chord produced by the scanner. |
| `BindingItem.swift` | Defines the final model carrying chord, title, source, tool identity, usage key, and ID. |
| `ConfigScannerTests.swift` | Contains tests for basic parsing, scope filtering, disabled-trigger handling, and layout-independent characters. |

```mermaid
graph TB
    ConfigTool["ConfigTool"]
    ConfigFileScanner["ConfigFileScanner"]
    Scanner["BetterTouchToolScanner"]
    SQLite["BetterTouchTool btt_data_store"]
    KeyMapper["KeyMapper"]
    Chord["KeyChord"]
    Binding["BindingItem"]

    ConfigTool --> ConfigFileScanner
    ConfigFileScanner --> Scanner
    Scanner --> SQLite
    Scanner --> KeyMapper
    Scanner --> Chord
    ConfigFileScanner --> Binding
    Scanner --> Binding
```

**Diagram sources**
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)
- [KeyMapper.swift:1-121](file://Kaname/Core/Pure/KeyMapper.swift#L1-L121)
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)

**Section sources**
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)

## Core Components

### BetterTouchToolScanner

`BetterTouchToolScanner` is a nonisolated value-oriented enum. It exposes three entry points used by callers outside the scanner:

- `newestStorePath(homeDirectory:fileManager:)` returns the newest candidate store under the application-support directory.
- `fetchRows(fromStoreAt:)` opens one store read-only and returns parsed `Row` values containing primary key, parent reference, and raw JSON blob.
- `bindings(from:)` filters rows and converts them into `ConfigBinding` objects.
- `token(forLayoutIndependentChar:)` normalizes layout-independent names to stable tokens.

The `Row` struct holds only `pk`, `parent`, and `json`. Keeping the database row as a plain data type means the parsing stage can be tested without an active file system or running BetterTouchTool instance.

| Method | Input | Output | Important behavior |
|---|---|---|---|
| `scan` | Home directory and file manager | `[ConfigBinding]` | Resolves store path, enforces size limit, delegates to `fetchRows` and `bindings`. |
| `newestStorePath` | Home directory and file manager | Optional path | Selects the newest `btt_data_store.version_*` or `btt_data_store.v2`, excluding `-shm` and `-wal` sidecars. |
| `fetchRows` | Store path | Array of `Row` | Runs a single `SELECT` on `ZBTTBASEENTITY`, skipping NULL `ZACTIONDATA`. |
| `bindings` | Parsed rows | `[ConfigBinding]` | Filters trigger class, enable flags, global scope, key code, and modifiers. |
| `containerBundleID` | Row PK plus indexes | Optional bundle ID | Walks at most 32 parents looking for `BTTAppBundleIdentifier`; treats missing resolution as global. |
| `token` | Layout-independent character string | `KeyToken?` | Normalizes named keys such as space, return, tab, escape, and delete; otherwise requires a single printable character. |

### ConfigBinding

A `ConfigBinding` is the lightweight output produced by all config scanners. It carries only:

| Field | Purpose |
|---|---|
| `chord` | Modifier set plus resolved token. |
| `title` | Display label derived from BetterTouchTool field names. |

It deliberately excludes `BindingItem` identity rules so scanner tests can assert on chords without building the full UI-facing model.

### Entry conversion

`ConfigFileScanner.item(_:tool:)` wraps each binding in a `BindingItem`:

- `group` is set to the BetterTouchTool display name because the scanner has no menu path.
- `source` is `.configFile`.
- `isEnabled` is `true`; scanning never marks external config bindings disabled.
- `appBundleID` is `nil` because app scoping was already handled before emission.
- `configTool` identifies BetterTouchTool in conflict reports and UI cards.

**Section sources**
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)

## Architecture Overview

The scanner participates in the broader third-party configuration pipeline. `ConfigTool.betterTouchTool` supplies the relative search path. `ConfigFileScanner.bindings(for:homeDirectory:)` selects the `betterTouchTool` branch. `ConfigScanResult` collects per-tool counts and items, while `ShortcutLayer.eventTap` records that BetterTouchTool operates below the application menu and at the same event-capture layer as skhd and Keyboard Maestro.

```mermaid
flowchart TD
    Start(["ConfigFileScanner.scan"]) --> Route{"Tool is<br/>betterTouchTool?"}
    Route -->|"No"| NextTool["Read next configured tool"]
    Route -->|"Yes"| Search["Search Library/Application Support/BetterTouchTool"]
    Search --> Latest["Pick newest<br/>btt_data_store"]
    Latest --> Size{"Within memory limit?"}
    Size -->|"No"| Empty["Return empty list"]
    Size -->|"Yes"| Open["Open store SQLITE_OPEN_READONLY"]
    Open --> Query["Select Z_PK, ZPARENT,<br/>ZACTIONDATA where blob is present"]
    Query --> BuildIndexes["Index rows by PK"]
    BuildIndexes --> Loop{"Next row"}
    Loop -->|"Trigger class matches"| Enabled{"Both enabled flags<br/>are not zero?"}
    Enabled -->|"No"| Loop
    Enabled -->|"Yes"| Scope{"Container is BT.G<br/>or unresolved?"}
    Scope -->|"No"| Loop
    Scope -->|"Yes"| Key{"Code maps<br/>or layout char maps?"}
    Key -->|"No"| Loop
    Key -->|"Yes"| Modifiers{"Raw modifier mask valid?"}
    Modifiers -->|"No"| Loop
    Modifiers -->|"Yes"| Emit["Append ConfigBinding"]
    Loop -->|"End"| Return(["Return bindings"])
    NextTool --> Return
```

**Diagram sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)

**Section sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)

## Detailed Component Analysis

### File discovery

`newestStorePath` uses `ConfigTool.betterTouchTool.relativeSearchPaths`, which is `Library/Application Support/BetterTouchTool`. That path is joined against the home directory through `ConfigFileScanner.firstExistingPath`. If the directory does not exist, `scan` returns an empty array immediately.

The selector allows two store-name shapes:

- Any filename beginning with `btt_data_store.version_`.
- The legacy name `btt_data_store.v2`.

It rejects `* -shm` and `* -wal` entries because those are SQLite journaling siblings rather than usable stores. Candidates are mapped to full paths and compared by modification date; ties are broken by the order returned by `contentsOfDirectory`. No backup-copy policy is implemented beyond this name and timestamp rule.

| Condition | Result |
|---|---|
| Search directory missing | Returns nil and `scan` returns `[]`. |
| Directory unreadable | Returns nil and `scan` returns `[]`. |
| No matching filenames | `max` over an empty sequence returns nil. |
| All candidates are `-shm` / `-wal` | Filtered out before selection. |
| Store larger than `maxConfigBytes` | `scan` short-circuits before querying. |

**Section sources**
- [BetterTouchToolScanner.swift:39-74](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L39-L74)
- [ConfigFileScanner.swift:110-140](file://Kaname/Core/Pure/ConfigFileScanner.swift#L110-L140)
- [ConfigTool.swift:46-69](file://Kaname/Core/Pure/ConfigTool.swift#L46-L69)

### Database access

`fetchRows` opens the selected path with `SQLITE_OPEN_READONLY`. A connection failure returns an empty array after closing any handle held up to the failure point. A failed `sqlite3_prepare_v2` also returns `[]`. The comment in the source makes the stability rationale explicit: if BetterTouchTool adds, removes, or renames a Core Data table or column, the version we do not understand is treated as “no known layout” rather than a user-visible error.

The query retrieves three columns from `ZBTTBASEENTITY`:

| Column | Use |
|---|---|
| `Z_PK` | Primary-key index for JSON lookup and parent-chain traversal. |
| `ZPARENT` | Optional parent identifier used to walk toward the app container. |
| `ZACTIONDATA` | Raw JSON blob holding the documented `BTT*` fields. |

Only rows whose blob is not NULL are considered. NULL blobs produce no `Row`, which avoids allocating empty data for unusable metadata rows.

```mermaid
sequenceDiagram
    participant Caller as "ConfigFileScanner"
    participant Scanner as "BetterTouchToolScanner"
    participant Store as "SQLite Store"

    Caller->>Scanner: fetchRows(storePath)
    Scanner->>Store: sqlite3_open_v2 with SQLITE_OPEN_READONLY
    alt Store open succeeds
        Store->>Scanner: SQLITE_OK
        Scanner->>Store: prepare SELECT from ZBTTBASEENTITY
        loop For every row
            Store->>Scanner: SQLITE_ROW
            Scanner->>Scanner: Read pk, parent, raw blob
        end
        Store->>Scanner: SQLITE_DONE
    else Store open fails
        Store->>Scanner: non-zero status
    end
    Store->>Scanner: Close database
    Scanner-->>Caller: Rows or empty array
```

**Diagram sources**
- [BetterTouchToolScanner.swift:76-113](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L76-L113)

**Section sources**
- [BetterTouchToolScanner.swift:76-113](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L76-L113)

### Trigger classification

The filter chain applied by `bindings(from:)` is:

1. Deserialize the blob through `ConfigFileScanner.jsonObject(from:)`; malformed JSON is skipped.
2. Require `BTTTriggerClass == "BTTTriggerTypeKeyboardShortcut"`.
3. Skip rows where `BTTEnabled == 0`.
4. Skip rows where `BTTEnabled2 == 0`.
5. Compute the container bundle ID through the parent chain.
6. Skip the row unless the container is `BT.G` or could not be resolved at all.
7. Resolve either a numeric key code or a layout-independent character.
8. Require `BTTShortcutModifierKeys` to be a nonnegative integer.
9. Convert the Cocoa modifier mask to a `ModifierSet`.
10. Append a `ConfigBinding`.

The global-scope decision deserves emphasis. `containerBundleID(of:jsonByPK:parentByPK:)` walks up to 32 parents looking for `BTTAppBundleIdentifier`. If walking terminates before finding an app container, it returns `nil`. The caller then includes the trigger when the resolved scope is neither non-nil nor `BT.G`. Because most BetterTouchTool keyboard shortcuts are intended globally, leaving an unscoped trigger as global is intentional rather than a bug; removing it would hide the majority of useful shortcuts.

```mermaid
flowchart TD
    Blob["Blob"] --> Parse{"Valid<br/>JSON object?"}
    Parse -->|"No"| Drop1["Skip row"]
    Parse -->|"Yes"| Type{"BTTTriggerClass<br/>is KeyboardShortcut?"}
    Type -->|"No"| Drop1
    Type -->|"Yes"| Enabled1{"BTTEnabled is not<br/>zero?"}
    Enabled1 -->|"No"| Drop1
    Enabled1 -->|"Yes"| Enabled2{"BTTEnabled2 is not<br/>zero?"}
    Enabled2 -->|"No"| Drop1
    Enabled2 -->|"Yes"| Scope["Resolve container bundle ID"]
    Scope --> AppScope{"Is container BT.G<br/>or unresolved?"}
    AppScope -->|"No"| Drop2["Skip app-scoped trigger"]
    AppScope -->|"Yes"| Key["Resolve key token"]
    Key --> KeyValid{"Resolved?"}
    KeyValid -->|"No"| Drop1
    KeyValid -->|"Yes"| Mods{"BTTShortcutModifierKeys<br/>nonnegative?"}
    Mods -->|"No"| Drop1
    Mods -->|"Yes"| Bind["Create ConfigBinding"]
```

**Diagram sources**
- [BetterTouchToolScanner.swift:116-176](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L116-L176)

**Section sources**
- [BetterTouchToolScanner.swift:116-176](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L116-L176)

### Keycode and token mapping

BetterTouchTool encodes most keys as a numerical virtual key code. The scanner reads `BTTShortcutKeyCode` as an `Int`, clamps it conceptually between `0` and `UInt16.max`, and calls `KeyMapper.token(forKeyCode:)`. The mapper contains macOS `kVK_*` values for letters, digits, punctuation, whitespace, navigation keys, function keys, keypad keys, and a small misc set. Unknown codes yield `nil` and the trigger is discarded.

For layout-adaptive shortcuts, `BTTShortcutKeyCode` may be `-1`. In that branch the scanner ignores the numeric code and uses `BTTLayoutIndependentChar` instead. That field contains uppercase words for special keys:

| BetterTouchTool value | Produced token |
|---|---|
| `SPACE` | `space` |
| `RETURN` or `ENTER` | `return` |
| `TAB` | `tab` |
| `ESCAPE` or `ESC` | `esc` |
| `DELETE` or `BACKSPACE` | `delete` |
| Single lowercase character | Normalized through `ConfigFileScanner.token(forCharacter:)` |

Multi-character strings other than the recognized names are rejected. This guards against malformed or future-format blobs being accepted blindly.

#### Known limitation about keycodes

The objective refers to `bt_predefined_keycode` as the command-key source. The current implementation uses `BTTShortcutKeyCode`, not a `bt_predefined_keycode` field. Similarly, the documented field map for modifiers differs from the prompt: `bt_ctrl_pressed`, `bt_cmd_pressed`, `bt_shift_pressed`, and `bt_option_pressed` do not appear in the scanner. Instead, modifier state comes from the integer field `BTTShortcutModifierKeys`, interpreted as a Cocoa Carbon-style modifier mask by `CarbonModifierMask.modifierSet(fromCocoaRawValue:)`.

| Objective claim | Actual implementation |
|---|---|
| `commandKey` assembled from four `bt_*_pressed` flags | Modifier flag bitset decoded from `BTTShortcutModifierKeys`. |
| Numeric `bt_predefined_keycode` maps to tokens | `BTTShortcutKeyCode` mapped by `KeyMapper.table`. |
| Layout-independent fallback uses `bt_application_shortcut_target` | Fallback uses `BTTLayoutIndependentChar`. |

Because these fields differ, users reading the old description should prefer the concrete field names shown above.

**Section sources**
- [BetterTouchToolScanner.swift:126-142](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L126-L142)
- [BetterTouchToolScanner.swift:178-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L178-L184)
- [KeyMapper.swift:1-121](file://Kaname/Core/Pure/KeyMapper.swift#L1-L121)
- [ConfigFileScanner.swift:170-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L170-L200)

### Title construction

There is no `commandKey`, `chord`, or `sourcePath` property directly on the emitted binding. The resulting structure contains:

| Result field | Source |
|---|---|
| `chord` | `ModifierSet` from `BTTShortcutModifierKeys` plus the resolved token. |
| `title` | First successful value among `BTTTriggerTypeDescription`, `BTTGestureNotes`, and `BTTPredefinedActionName`, falling back to `"BetterTouchTool trigger"`. |
| `group` | Set by `ConfigFileScanner.item(_:tool:)` to the BetterTouchTool display name. |
| `source` | `.configFile`. |
| `configTool` | `.betterTouchTool`. |
| `appBundleID` | Always `nil`; application scoping was filtered out earlier. |

The objective describes `menuTitle` coming from `bt_assigned_name` or `bt_application_shortcut_target`, and `sourcePath` identifying the BT definition. Those exact keys are not read by the scanner. The closest real equivalents are the three described fallback fields and the originating `ConfigTool` plus `group` carried into `BindingItem`.

The documentation task can still describe the practical outcome:

- The first meaningful BetterTouchTool descriptor becomes the panel and list title.
- Each row appears under the BetterTouchTool card, not under an app menu.
- There is no stored filesystem path attached to a binding. A consumer wanting an attribution can use the tuple formed by `configTool.rawValue`, chord, title, group, and source.

**Section sources**
- [BetterTouchToolScanner.swift:140-147](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L140-L147)
- [ConfigFileScanner.swift:93-108](file://Kaname/Core/Pure/ConfigFileScanner.swift#L93-L108)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)

### Example JSON input and expected output

The test fixtures define compact examples rather than a complete BetterTouchTool export. An enabled global C key looks like this in simplified form:

| Field | Example meaning |
|---|---|
| `BTTTriggerClass` | `BTTTriggerTypeKeyboardShortcut` |
| `BTTEnabled` | `1` |
| `BTTEnabled2` | `1` |
| `BTTShortcutKeyCode` | `8`, the virtual code for the letter `c`. |
| `BTTShortcutModifierKeys` | `1048576 + 131072`, representing command and shift together. |
| `BTTTriggerTypeDescription` | A human-readable trigger description. |

Expected result:

- Chord equals command-plus-shift plus the `c` token.
- Title comes from `BTTTriggerTypeDescription`.
- Group is `BetterTouchTool`.
- Source is `.configFile`.
- `appBundleID` is `nil`.

An app-scoped example has three rows: two child triggers under a container row carrying `BTTAppBundleIdentifier`. When the parent chain reaches that container, the scanner resolves a non-global bundle ID and skips both children. Only a genuine global shortcut remains.

A layout-independent example passes a nonnumeric value and expects normalization:

| Input | Expected token |
|---|---|
| `SPACE` | `space` |
| `a` | `a` |

Two further negative cases are tested:

- Both app-scoped and disabled triggers produce an empty binding list.
- Layout-independent naming must reject arbitrary multi-character strings.

These tests are available under `testBetterTouchToolParsesKeyboardShortcutRows`, `testBetterTouchToolSkipsAppScopedAndDisabledTriggers`, and `testBetterTouchToolLayoutIndependentCharacters`.

**Section sources**
- [ConfigScannerTests.swift:230-277](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L230-L277)
- [BetterTouchToolScanner.swift:126-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L126-L184)

### Relationship diagram

```mermaid
classDiagram
    class BetterTouchToolScanner {
        <<enum>>
        +scan(homeDirectory, fileManager) [ConfigBinding]
        +newestStorePath(homeDirectory, fileManager) String?
        +fetchRows(fromStoreAt) [Row]
        +bindings(from) [ConfigBinding]
        +containerBundleID(of, jsonByPK, parentByPK) String?
        +token(forLayoutIndependentChar) KeyToken?
    }

    class Row {
        +Int64 pk
        +Int64? parent
        +Data json
    }

    class ConfigBinding {
        +KeyChord chord
        +String title
    }

    class KeyMapper {
        <<enum>>
        +token(forKeyCode) KeyToken?
    }

    class ConfigFileScanner {
        <<enum>>
        +firstExistingPath(paths, homeDirectory, fileManager) String?
        +jsonObject(data) [String: Any]?
        +item(binding, tool) BindingItem
    }

    class BindingItem {
        +String id
        +KeyChord chord
        +String title
        +[String] group
        +BindingSource source
        +ConfigTool? configTool
    }

    BetterTouchToolScanner *-- Row : "creates"
    BetterTouchToolScanner --> ConfigBinding : "emits"
    BetterTouchToolScanner --> KeyMapper : "maps keyCode"
    ConfigFileScanner --> BindingItem : "wraps"
    ConfigFileScanner --> ConfigBinding : "consumes"
```

**Diagram sources**
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [KeyMapper.swift:1-121](file://Kaname/Core/Pure/KeyMapper.swift#L1-L121)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)

## Dependency Analysis

| Consumer | Depends on | Why |
|---|---|---|
| `ConfigFileScanner.bindings(for:homeDirectory:)` | `BetterTouchToolScanner.scan` | Routes the better-touch-tool case. |
| `ConfigFileScanner.item(_:_:)` | `BindingItem` | Turns `ConfigBinding` into the unified item. |
| `Bindings.from(...)` | `KeyMapper` | Converts `BTTShortcutKeyCode` into canonical tokens. |
| `Bindings.from(...)` | `ConfigFileScanner.jsonObject(from:)` | Parses `ZACTIONDATA`. |
| `Bindings.from(...)` | `KeyChord` modifier models | Builds the matched chord. |
| Tests | `BetterTouchToolScanner.Row` | Injects JSON blobs without touching disk. |
| Privacy documentation | This scanner | Notes read-only SQLite access. |
| Conflict documentation | This scanner’s result | Treats BetterTouchTool shortcuts as below-menu behavior. |

```mermaid
graph LR
    ScanEntry["ConfigFileScanner"]
    Scanner["BetterTouchToolScanner"]
    Json["ConfigFileScanner.jsonObject"]
    Mapper["KeyMapper"]
    Item["ConfigFileScanner.item"]
    Model["BindingItem"]

    ScanEntry --> Scanner
    Scanner --> Json
    Scanner --> Mapper
    Scanner --> Model
    Item --> Model
```

**Diagram sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)
- [KeyMapper.swift:1-121](file://Kaname/Core/Pure/KeyMapper.swift#L1-L121)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)

**Section sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)
- [KeyMapper.swift:1-121](file://Kaname/Core/Pure/KeyMapper.swift#L1-L121)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)

## Performance Considerations

The scanner uses several low-risk performance decisions:

| Decision | Benefit |
|---|---|
| One prepared statement | Avoids repeated SQL compilation. |
| Read-only SQLite mode | Prevents WAL checkpoint or journal writes. |
| Early empty-directory return | Saves work when BetterTouchTool is absent. |
| Size check before binding conversion | Reuses the shared `maxConfigBytes` guard used by text-based scanners. |
| Prebuilt indexes by PK | Makes two linear passes fast instead of N² nested lookups. |
| Parent-chain hop cap | Bound by 32 iterations regardless of malformed chains. |
| Direct JSON blobs | Skips intermediate Swift Core Data models. |

Memory growth is bounded by three factors:

1. The number of rows with a non-NULL `ZACTIONDATA` blob.
2. The individual blob sizes.
3. The `maxConfigBytes` rejection at entry.

Neither the parent dictionary nor the JSON dictionary grows beyond one entry per qualifying row.

Potential improvements include:

- Returning a streaming or lazy row producer once callers accept it.
- Validating the minimal expected `BTTTriggerClass` key before indexing blobs, reducing wasted storage in extremely corrupted databases.
- Exposing a cache boundary around `fetchRows` if scans become frequent during interactive testing.
- Adding a dedicated unit test for long or cyclic parent chains and very large blobs.

None of these changes would alter current behavior unless the contract around concurrency or caching were deliberately extended.

## Troubleshooting Guide

### No BetterTouchTool bindings are found

Check the following conditions in order:

1. Verify `Library/Application Support/BetterTouchTool` exists under the home directory.
2. Confirm that at least one matching store file is named `btt_data_store.version_*` or `btt_data_store.v2`.
3. Ensure the selected file is not a `-shm` or `-wal` sidecar.
4. Check that the store size does not exceed `maxConfigBytes`.
5. Confirm the database contains `ZBTTBASEENTITY` and `ZACTIONDATA`.
6. Confirm the target trigger's JSON has `BTTTriggerClass == "BTTTriggerTypeKeyboardShortcut"`.
7. Verify `BTTEnabled` and `BTTEnabled2` are not exactly `0`.
8. Verify the trigger resolves to `BT.G` or has an unresolved parent chain.
9. Verify `BTTShortcutKeyCode` is within `0…UInt16.max` and known to `KeyMapper`, or `BTTLayoutIndependentChar` is a recognized name or single character.
10. Verify `BTTShortcutModifierKeys` is present and nonnegative.

### Expected app-scoped shortcut is missing

Application-scoped shortcuts are intentionally excluded. Their parent chain resolves to something other than `BT.G`, so `bindings(from:)` discards them. This prevents an app-specific gesture from competing as a global conflict. If a shortcut must appear, it needs to be configured as global in BetterTouchTool.

### Shortcut title is generic

The scanner takes titles in this priority order:

1. `BTTTriggerTypeDescription`
2. `BTTGestureNotes`
3. `BTTPredefinedActionName`
4. Literal fallback `"BetterTouchTool trigger"`

If none of the first three fields contain a descriptive string, the generic label is used.

### Numeric key produces no binding

A numeric key is ignored when:

- The value is less than zero.
- The value exceeds `UInt16.max`.
- The value has no entry in `KeyMapper.table`.

For a custom action that only changes application state without a physical key, there is usually no valid keycode, so the row is dropped.

### Schema drift warning

The implementation assumes specific column names and specific `BTT*` fields. If BetterTouchTool changes its Core Data schema, the safest outcomes are already built in:

- Missing table or column: `prepare_v2` fails and the whole scan returns an empty array.
- Missing blob column: rows are skipped.
- Unexpected trigger classes: filtered out.
- Unknown key codes: skipped.
- Unknown modifier masks: silently treated as the default `ModifierSet` by the Carbon helper.
- Extra or renamed BTT fields: ignored because only the documented fields are accessed.

Adding formal schema validation could distinguish “unknown format” from “no keyboard triggers”, but that is not currently implemented.

### Field mismatch with older documentation

Reviewers comparing this scanner to a field list mentioning `commandKey`, `bt_predefined_keycode`, `bt_ctrl_pressed`, `bt_cmd_pressed`, `bt_shift_pressed`, `bt_option_pressed`, `menuTitle`, `bt_assigned_name`, `bt_application_shortcut_target`, or `sourcePath` should update their mental model:

| Older name | Current equivalent |
|---|---|
| `commandKey` | Built from `BTTShortcutModifierKeys` and the resolved token. |
| `bt_predefined_keycode` | `BTTShortcutKeyCode`. |
| Modifier flags | Bitwise `BTTShortcutModifierKeys`, not four separate boolean fields. |
| `menuTitle` | `BTTTriggerTypeDescription` → `BTTGestureNotes` → `BTTPredefinedActionName` → fallback. |
| `sourcePath` | Not present. Use `ConfigTool.betterTouchTool` plus chord and title. |
| `chord` source | `BTTShortcutModifierKeys` plus `BTTShortcutKeyCode` or `BTTLayoutIndependentChar`. |

**Section sources**
- [BetterTouchToolScanner.swift:39-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L39-L184)
- [ConfigFileScanner.swift:100-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L100-L200)
- [ConfigScannerTests.swift:230-277](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L230-L277)
- [KeyMapper.swift:1-121](file://Kaname/Core/Pure/KeyMapper.swift#L1-L121)

## Conclusion

The BetterTouchTool scanner extracts enabled global keyboard shortcuts from BetterTouchTool's newest Core Data store using a conservative, mostly tolerant read-only flow. Its main strengths are simplicity, isolation, and predictability:

- File discovery honors versioned filenames and skips journaling siblings.
- Database access never writes and gives up gracefully on unfamiliar schemas.
- Only `BTTTriggerTypeKeyboardShortcut` rows survive, and only global ones.
- Numeric key codes go through a fixed `KeyMapper` table; layout-independent names go through a small normalization switch plus the shared character map.
- Modifier states come from a Cocoa-style integer mask.
- Titles fall back clearly through three BetterTouchTool name fields.
- The output enters the common `ConfigBinding` and `BindingItem` pipeline, where BetterTouchTool is identified as a `configFile` source at the `eventTap` layer.

Known limitations are narrow and intentional. App-scoped shortcuts are excluded. Custom actions without a valid keycode or recognized layout-independent character are dropped. Fields named differently from the original prompt are not read because the scanner follows `BTT*` names instead. Version-related drift degrades to empty results rather than crashes. For a more robust experience in future BetterTouchTool releases, the recommended extensions are explicit schema validation, better diagnostics for “unknown store layout,” optional cached results, and tests covering additional modifier combinations, reserved key codes, and deeply nested parent chains.