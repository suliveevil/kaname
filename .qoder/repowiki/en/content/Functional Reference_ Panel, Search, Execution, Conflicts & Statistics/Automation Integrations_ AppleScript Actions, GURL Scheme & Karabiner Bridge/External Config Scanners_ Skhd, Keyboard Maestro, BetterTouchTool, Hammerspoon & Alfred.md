# External Config Scanners: Skhd, Keyboard Maestro, BetterTouchTool, Hammerspoon & Alfred

<cite>
**Referenced Files in This Document**   
- [SkhdScanner.swift](file://Kaname/Core/Pure/SkhdScanner.swift)
- [KeyboardMaestroScanner.swift](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift)
- [BetterTouchToolScanner.swift](file://Kaname/Core/Pure/BetterTouchToolScanner.swift)
- [HammerspoonScanner.swift](file://Kaname/Core/Pure/HammerspoonScanner.swift)
- [AlfredScanner.swift](file://Kaname/Core/Pure/AlfredScanner.swift)
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)
- [ConfigTool.swift](file://Kaname/Core/Pure/ConfigTool.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [DiagModel.swift](file://Kaname/Core/Pure/DiagModel.swift)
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
This document describes the read-only external configuration scanners that populate Kaname's tools section. Each scanner probes a third-party tool's configuration files under the user's home directory, converts the resulting shortcut entries into `ConfigBinding` rows, and eventually becomes `BindingItem`s owned by their `ConfigTool`. The five scanners covered here are:

- `SkhdScanner`: parses skhd's key binding file.
- `KeyboardMaestroScanner`: reads Keyboard Maestro macro lists.
- `BetterTouchToolScanner`: opens BTT's Core Data SQLite store.
- `HammerspoonScanner`: scans Lua source for `hs.hotkey.bind(...)` calls.
- `AlfredScanner`: enumerates workflow definition property lists.

The documentation also explains how each scanner resolves paths relative to the home directory, which parse rules apply, how failures remain silent while still contributing to the conflicts tab, what happens when the user toggles config scanning off, and how these synchronous scans are safely called from the UI thread.

## Project Structure
These scanners live alongside other pure parsing helpers under the core model layer. A typical flow is:

1. `ConfigTool` supplies per-tool display names, layers, and candidate search paths relative to the home directory.
2. `ConfigFileScanner` locates the first existing path, enforces size limits, decodes data safely, and routes each tool to its dedicated scanner.
3. Scanner-specific `scan(homeDirectory:fileManager:)` resolves the file, then delegates text or parsed-data parsing to a closure or static function.
4. Parsers emit `ConfigBinding` objects that `ConfigFileScanner.item(_:tool:)` wraps into a tool-scoped `BindingItem`.
5. `CatalogCoordinator` builds and applies the scan result, recomputing conflicts without ever raising through the scanner boundary.

```mermaid
graph TB
    settings["AppSettingsSnapshot<br/>scanConfigFiles"]
    engine["ShortcutEngine.scanConfigFiles()"]
    coordinator["CatalogCoordinator.scanConfigFiles()"]
    scanner_hub["ConfigFileScanner"]
    skhd["SkhdScanner"]
    kbm["KeyboardMaestroScanner"]
    btt["BetterTouchToolScanner"]
    hs["HammerspoonScanner"]
    alf["AlfredScanner"]
    bindings["[ConfigBinding]"]
    items["[BindingItem] (source = configFile)"]

    settings --> engine --> coordinator --> scanner_hub
    scanner_hub --> skhd
    scanner_hub --> kbm
    scanner_hub --> btt
    scanner_hub --> hs
    scanner_hub --> alf
    skhd --> bindings
    kbm --> bindings
    btt --> bindings
    hs --> bindings
    alf --> bindings
    bindings --> items
```

**Diagram sources**
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [ConfigFileScanner.swift:48-111](file://Kaname/Core/Pure/ConfigFileScanner.swift#L48-L111)
- [SkhdScanner.swift:1-87](file://Kaname/Core/Pure/SkhdScanner.swift#L1-L87)
- [KeyboardMaestroScanner.swift:1-74](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L1-L74)
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)
- [HammerspoonScanner.swift:1-200](file://Kaname/Core/Pure/HammerspoonScanner.swift#L1-L200)
- [AlfredScanner.swift:1-97](file://Kaname/Core/Pure/AlfredScanner.swift#L1-L97)
- [CatalogCoordinator.swift:269-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L269-L308)

**Section sources**
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [ConfigFileScanner.swift:1-111](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L111)
- [CatalogCoordinator.swift:269-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L269-L308)

## Core Components
Three types form the public contract around these scanners:

| Type | Purpose | Key responsibilities |
|---|---|---|
| `ConfigTool` | Names third-party tools, their on-disk locations, and the event-stack layer they hook. | Provides `displayName`, `layer`, and `relativeSearchPaths` used by file discovery. |
| `ConfigBinding` | Immutable scanner output before UI identity and statistics are applied. | Carries a `KeyChord` and a human-friendly title with no menu path or bundle owner. |
| `BindingItem` | Stable catalogue entry. | Adds unique identity, usage key, display grouping, `configTool` ownership, and source information. |

`ConfigFileScanner` is the shared infrastructure: it finds the first existing path, rejects oversized files, decodes plist and JSON payloads defensively, exposes reusable character/key name tables, and converts a `ConfigBinding` into a tool-owned `BindingItem`.

`CatalogCoordinator` owns when and how the scans run. It cancels earlier work, advances an incrementing generation counter, executes the heavy `ConfigFileScanner.scan()` off the main actor, and only publishes the newest successful result.

**Section sources**
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [ConfigFileScanner.swift:1-111](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L111)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [CatalogCoordinator.swift:269-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L269-L308)

## Architecture Overview
The following sequence diagram shows how a setting change triggers a new config-file catalogue build.

```mermaid
sequenceDiagram
    participant User as "User"
    participant Settings as "SettingsView"
    participant Engine as "ShortcutEngine"
    participant Coordinator as "CatalogCoordinator"
    participant Hub as "ConfigFileScanner"
    participant Scanner as "Tool Scanner"
    participant State as "EngineState"

    User->>Settings: Toggle or press Rescan
    Settings->>Engine: scanConfigFiles()
    Engine->>Coordinator: catalogCoordinator.scanConfigFiles()
    Coordinator->>Coordinator: Cancel previous task and advance generation
    Coordinator->>Hub: Task.detached(ConfigFileScanner.scan())
    Hub->>Scanner: Scan enabled tools
    Scanner-->>Hub: [ConfigBinding]
    Hub-->>Coordinator: ConfigScanResult {items, counts}
    Coordinator->>State: Write configScan / configBindings
    Coordinator->>Coordinator: Recompute conflicts, refresh corpus
```

**Diagram sources**
- [AppSettingsModel.swift:230-234](file://Kaname/Core/Pure/AppSettingsModel.swift#L230-L234)
- [ShortcutEngine.swift:1836-1841](file://Kaname/Core/Engine/ShortcutEngine.swift#L1836-L1841)
- [CatalogCoordinator.swift:272-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L272-L308)

## Detailed Component Analysis

### SkhdScanner
Skhd binds modifiers and keys using lines such as modifier groups followed by `" - "` and a command. Mode declarations and bindings without an explicit modifier set are ignored because they either do not fire immediately or cannot be represented as a plain shortcut chord.

**Locations probed**
- `.config/skhd/skhdrc`
- `.skhdrc`

Both are resolved relative to the user's home directory through `ConfigTool.skhd.relativeSearchPaths` and the shared `firstExistingPath` helper.

**Parsing behaviour**
Each non-empty, non-comment line is split at the final `" - "` between modifiers and key; everything after the first colon becomes the command title. Keys are normalized through skhd's own name table and shared single-character lookup. Modifier tokens include skhd's `hyper` and `meh` shorthands but deliberately do not accept arbitrary extra tokens — an unrecognizable token causes the whole line to be skipped rather than emitting a partially resolved binding.

**Emitted payload shape**
A successful line produces one `ConfigBinding` with:
- `chord`: `.combo(modifiers, keyToken)`
- `title`: the trimmed command portion, or `"skhd"` if the command field is empty.

No app bundle ID, group path, or tool identifier lives on `ConfigBinding`; those are added later by `ConfigFileScanner.item(_:tool:)`, where `group` becomes `[tool.displayName]` and `configTool` becomes `ConfigTool.skhd`.

**Failure handling**
- If neither search path exists, `scanTextConfig` returns `[]`.
- Lines that cannot be split, lack a key token, or resolve to zero modifiers are silently skipped.
- No error propagates outward: the scanner never raises, so malformed configuration degrades to missing bindings instead of breaking the conflicts tab.

**Sample diagnostic observation**
Because scan results are aggregated, a working skhd installation normally contributes to the informational config scan line showing the total number of imported shortcuts. Individual failures log only when visible conditions are surfaced elsewhere; ordinary skip logic is quiet by design.

```mermaid
flowchart TD
    Start(["SkhdScanner.bindings(from:)"])
    NextLine["Read next non-empty, non-comment line"]
    HasColon{"Contains ':'?"}
    SplitHotkey{"Contains ' - '?"}
    HasModifiers{"Parsed modifiers are non-empty?"}
    Emit["Append ConfigBinding(chord, title)"]
    Skip["Skip line"]
    Done(["Return bindings"])

    Start --> NextLine
    NextLine --> HasColon
    HasColon -->|No| Skip --> NextLine
    HasColon -->|Yes| SplitHotkey
    SplitHotkey -->|No| Skip --> NextLine
    SplitHotkey -->|Yes| HasModifiers
    HasModifiers -->|No| Skip --> NextLine
    HasModifiers -->|Yes| Emit --> NextLine
    NextLine --> Done
```

**Diagram sources**
- [SkhdScanner.swift:19-63](file://Kaname/Core/Pure/SkhdScanner.swift#L19-L63)

**Section sources**
- [SkhdScanner.swift:1-87](file://Kaname/Core/Pure/SkhdScanner.swift#L1-L87)
- [ConfigFileScanner.swift:109-111](file://Kaname/Core/Pure/ConfigFileScanner.swift#L109-L111)

### KeyboardMaestroScanner
This scanner walks Keyboard Maestro's `Keyboard Maestro Macros.plist`, including both the normal application bundle shape and exported `.kmmacros` arrays. Only macros whose group and macro row report active state are included, because inactive entries are not registered by the host application.

**Locations probed**
- `Library/Application Support/Keyboard Maestro/Keyboard Maestro Macros.plist`

**Locations resolution**
`firstExistingPath` evaluates this absolute-looking path against the home directory. A missing list simply returns an empty array rather than raising.

**Parsing behaviour**
For every group and macro that is still active, the trigger list is inspected. Only triggers whose type equals `HotKey` and whose keycode fits within a 16-bit range become keys. Modifiers come from a Carbon bit mask using `CarbonModifierMask.modifierSet(fromCarbonMask:)`. Titles join the group and macro name with a separator unless the group name is missing, in which case the macro name alone is used.

**Emitted payload shape**
Each enabled hot-key trigger emits:
- `chord`: `.combo(Carbon modifiers, mapped keyToken)`
- `title`: group → macro name pairing, falling back to the macro name.

**Failure handling**
- Absent plist → `scan` returns early with `[]`.
- Unreadable or unparsable data → `propertyList` returns `nil`, and `scan` returns `[]`.
- Group, macro, or trigger fields that are absent or inactive are ignored per-entry.
- Invalid key codes cause the trigger to be skipped, not rethrown.

```mermaid
flowchart TD
    Start(["scan()"])
    Found{"plist path found?"}
    ReadData{"Readable and < limit?"}
    Decode{"Valid property list?"}
    Groups["Walk MacroGroups or top-level array"]
    GroupActive{"Group active?"}
    MacroActive{"Macro active?"}
    Trigger{"Trigger type HotKey<br/>and valid key code?"}
    Emit["Append ConfigBinding with group › macro title"]
    End(["Return bindings"])

    Start --> Found
    Found -->|No| End
    Found -->|Yes| ReadData
    ReadData -->|No| End
    ReadData -->|Yes| Decode
    Decode -->|No| End
    Decode -->|Yes| Groups
    Groups --> GroupActive
    GroupActive -->|No| Groups
    GroupActive -->|Yes| MacroActive
    MacroActive -->|No| Groups
    MacroActive -->|Yes| Trigger
    Trigger -->|No| Groups
    Trigger -->|Yes| Emit --> Groups
    Emit --> End
```

**Diagram sources**
- [KeyboardMaestroScanner.swift:19-74](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L19-L74)
- [ConfigFileScanner.swift:121-124](file://Kaname/Core/Pure/ConfigFileScanner.swift#L121-L124)

**Section sources**
- [KeyboardMaestroScanner.swift:1-74](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L1-L74)
- [ConfigFileScanner.swift:121-144](file://Kaname/Core/Pure/ConfigFileScanner.swift#L121-L144)

### BetterTouchToolScanner
BTT stores configuration in a versioned Core Data SQLite file inside its Application Support directory. Rather than hardcoding the version-suffixed filename, the scanner selects the newest candidate and reads only rows containing action data.

**Locations probed**
- The newest matching file under `Library/Application Support/BetterTouchTool`, where the name starts with `btt_data_store.version_` or equals `btt_data_store.v2`.
- Sidecar files ending in `-shm` or `-wal` are excluded.
- Backup copies are excluded by the same prefix filter.

**Store opening rules**
The database is opened with `SQLITE_OPEN_READONLY`. On failure, `fetchRows` closes the handle and returns an empty row list. If preparation fails — which may happen because BTT's schema changes across versions — parsing stops and `[]` is returned. These branches treat unknown or inaccessible stores as “no bindings” rather than user-facing errors.

**Size gate**
Before opening the store, the scan checks the file's reported size. Larger than `ConfigFileScanner.maxConfigBytes` means the scan returns `[]` without allocating the file contents. This protects against corrupted files or symlinks pointing at large volumes.

**Parsing behaviour**
All eligible rows are collected into dictionaries keyed by primary key, including parent references. The `bindings(from:)` stage filters to keyboard-shortcut triggers and requires at least one enabled flag to be non-zero. App-scoped triggers are skipped unless the ancestor chain resolves to BTT's global container. Two key representation strategies are supported: numeric key codes fall back to layout-independent characters when the raw code is negative.

**Emitted payload shape**
Each accepted row yields:
- `chord`: `.combo(resolved modifiers, resolved keyToken)`
- `title`: preferred trigger description, then gesture notes, then predefined action name, then a `BetterTouchTool trigger` fallback.

**Failure handling**
- No store found → `[]`.
- Oversized store → `[]`.
- SQLite open/prepared step failure → `[]`.
- Missing action blob or unparseable JSON → row skipped.
- Cycles in parent chains are capped at 32 hops.

```mermaid
flowchart TD
    Start(["scan()"])
    Store{"Newest store found?"}
    Size{"Within maxConfigBytes?"}
    Open{"sqlite3_open_v2 succeeds?"}
    Prepare{"SELECT prepares?"}
    Rows["Collect Z_PK, ZPARENT, ZACTIONDATA"]
    Parse{"Keyboard shortcut<br/>enabled and resolvable?"}
    Emit["Append ConfigBinding"]
    End(["Return bindings"])

    Start --> Store
    Store -->|No| End
    Store -->|Yes| Size
    Size -->|No| End
    Size -->|Yes| Open
    Open -->|No| End
    Open -->|Yes| Prepare
    Prepare -->|No| End
    Prepare -->|Yes| Rows
    Rows --> Parse
    Parse -->|No| Rows
    Parse -->|Yes| Emit --> Rows
    Emit --> End
```

**Diagram sources**
- [BetterTouchToolScanner.swift:39-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L39-L184)

**Section sources**
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)
- [ConfigFileScanner.swift:145-161](file://Kaname/Core/Pure/ConfigFileScanner.swift#L145-L161)

### HammerspoonScanner
There is no runtime API for reading Hammerspoon's active bindings, so the scanner treats `init.lua` as plain source text. It does not evaluate Lua; only literal arguments to `hs.hotkey.bind(...)` are accepted. Variables are deliberately rejected because half-resolved modifier sets would create false conflicts.

**Locations probed**
- `.hammerspoon/init.lua`

**Comment and string safety**
Comments are stripped before searching, but string boundaries are preserved so a `--` inside quoted text is not mistaken for a comment start. Long bracket comments are matched by level, and unclosed long comments terminate the remaining source rather than producing malformed matches.

**Argument recognition**
Parentheses nesting depth is tracked so commas and sub-tables inside arguments do not split them incorrectly. If no closing parenthesis can be found, the cursor advances past the matched call and keeps scanning.

**Parsing behaviour**
- Modifier argument may be an inline table of strings or a string naming combined modifiers; anything else is treated as non-literal and the call is skipped.
- Key argument may be a literal key name or a raw integer keycode.
- The optional third argument, when it is a clean literal, is used as the title because Hammerspoon uses it for its status message.
- Function keys and common named keys use the scanner's local map merged with the shared function key table.

**Emitted payload shape**
Each recognized call emits:
- `chord`: `.combo(literal-modifiers, literal-or-int key)`
- `title`: literal message if available, otherwise `"Hammerspoon hotkey"`.

**Failure handling**
- Missing `init.lua` → `[]`.
- Comment stripping or argument parsing that fails for a call → that call is skipped.
- Non-literal values cause the individual bind to be dropped, not the whole scan.

```mermaid
flowchart TD
    Source["Strip Lua comments while preserving strings"]
    Find["Find 'hs.hotkey.bind'"]
    Parens{"Open parenthesis after needle?"}
    Args{"Balanced parentheses with arguments?"}
    Mods{"Modifier argument is literal?"}
    Key{"Key argument is literal string or safe integer?"}
    Title{"Third argument is a literal string?"}
    Emit["Append ConfigBinding with chord and title"]
    Advance["Advance index past close paren"]
    End(["Return bindings"])

    Source --> Find
    Find --> Parens
    Parens -->|No| Advance
    Parens -->|Yes| Args
    Args -->|No| Advance
    Args -->|Yes| Mods
    Mods -->|No| Advance
    Mods -->|Yes| Key
    Key -->|No| Advance
    Key -->|Yes| Title
    Title --> Emit --> Advance
    Advance --> Find
    Find --> End
```

**Diagram sources**
- [HammerspoonScanner.swift:23-121](file://Kaname/Core/Pure/HammerspoonScanner.swift#L23-L121)
- [HammerspoonScanner.swift:201-346](file://Kaname/Core/Pure/HammerspoonScanner.swift#L201-L346)

**Section sources**
- [HammerspoonScanner.swift:1-346](file://Kaname/Core/Pure/HammerspoonScanner.swift#L1-L346)
- [ConfigFileScanner.swift:145-161](file://Kaname/Core/Pure/ConfigFileScanner.swift#L145-L161)

### AlfredScanner
Alfred records workflow definitions as `info.plist` documents inside the workflows directory. A powerpack-synced preferences folder may therefore live outside the default location; the scanner follows the `prefs.json` pointer first.

**Discovery order**
1. `Library/Application Support/Alfred/prefs.json` → `current` path expanded via tilde expansion, with `workflows` appended.
2. Default bundle at `Library/Application Support/Alfred/Alfred.alfredpreferences/workflows`.
3. Additional candidates supplied by `ConfigTool.alfred.relativeSearchPaths`, resolved below the home directory.

The first real directory wins.

**Workflow filtering**
Disabled workflows are skipped entirely. Within a workflow's `objects` array, only objects with trigger type `alfred.workflow.trigger.hotkey` are examined. A trigger is considered bound only when `hotstring` is present and non-empty; a raw `hotkey` value of zero with an empty `hotstring` is intentionally ignored. Key codes must fit within a 16-bit range.

**Emitted payload shape**
Each accepted trigger emits:
- `chord`: `.combo(Cocoa-modifier mask, mapped keyToken)`
- `title`: the workflow's non-empty `name`, falling back to `bundleid`, otherwise `"Alfred workflow"`.

**Failure handling**
- No reachable workflows directory → `[]`.
- Per-workflow plist read failure or invalid property list → workflow skipped.
- Missing or disabled workflow → skipped.
- Invalid trigger type, key range, or modifier value → that trigger is skipped.

**Section sources**
- [AlfredScanner.swift:1-97](file://Kaname/Core/Pure/AlfredScanner.swift#L1-L97)
- [ConfigTool.swift:56-69](file://Kaname/Core/Pure/ConfigTool.swift#L56-L69)

### Shared Scanner Contract
Every scanner exposes the same interface that drives the unified catalogue build:

| Requirement | Behaviour |
|---|---|
| Entry point | `scan(homeDirectory: URL, fileManager: FileManager) -> [ConfigBinding]` |
| Pure parsing | Separate parse function accepts text, data, or decoded content so tests can avoid disk access. |
| Failure semantics | Return an empty array on missing, unreadable, or malformed input. Never raise. |
| Home-directory resolution | Relative paths are appended to `homeDirectory`; absolute-looking candidate paths are still resolved consistently through `firstExistingPath`. |
| Output ownership | `ConfigFileScanner.item(_:tool:)` assigns `source = .configFile`, `group = [tool.displayName]`, `appBundleID = nil`, and the owning `configTool`. |
| Main-thread expectation | Each scanner is synchronous. Heavy work is launched through `Task.detached(priority: .utility)` inside `CatalogCoordinator.scanConfigFiles()`, with stale-generation guards ensuring only the latest request publishes. |

The `ConfigBinding` value itself carries only `chord` and `title`. Identity, statistics, panel grouping, and tool ownership belong to `BindingItem`, produced downstream.

```mermaid
classDiagram
    class ConfigTool {
        +displayName : String
        +layer : ShortcutLayer
        +relativeSearchPaths : [String]
    }

    class ConfigBinding {
        +chord : KeyChord
        +title : String
    }

    class BindingItem {
        +id : String
        +chord : KeyChord
        +title : String
        +group : [String]
        +isEnabled : Bool
        +source : BindingSource
        +appBundleID : String?
        +axPath : String?
        +configTool : ConfigTool?
        +usageKey : String
    }

    class ConfigFileScanner {
        +scan(...) : ConfigScanResult
        +item(binding, tool) : BindingItem
        +firstExistingPath(...)
        +readData(atPath, limit)
        +scanTextConfig(searchPaths, homeDirectory, parse)
    }

    class CatalogCoordinator {
        +scanConfigFiles()
        +applyConfigScan(result)
    }

    class SkhdScanner {
        +scan(homeDirectory, fileManager) : [ConfigBinding]
        +bindings(text) : [ConfigBinding]
    }

    ConfigFileScanner --> ConfigTool : "routes by tool"
    ConfigFileScanner --> ConfigBinding : "produces"
    ConfigFileScanner --> BindingItem : "wraps"
    CatalogCoordinator --> ConfigFileScanner : "invokes"
    SkhdScanner --> ConfigBinding : "emits"
```

**Diagram sources**
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [ConfigFileScanner.swift:1-144](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L144)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [CatalogCoordinator.swift:269-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L269-L308)
- [SkhdScanner.swift:19-87](file://Kaname/Core/Pure/SkhdScanner.swift#L19-L87)

**Section sources**
- [ConfigFileScanner.swift:1-144](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L144)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [CatalogCoordinator.swift:269-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L269-L308)

## Dependency Analysis
Scanner dependencies are intentionally shallow. Tool-specific scanners depend on:

- `ConfigTool.relativeSearchPaths` for candidate locations.
- `ConfigFileScanner.firstExistingPath`, `readData`, `propertyList`, `jsonObject`, `token(forCharacter:)`, and shared function-key names.
- `KeyMapper.token(forKeyCode:)` for macOS virtual key codes.
- `CarbonModifierMask` for Carbon and Cocoa modifier masks.

They do not import UI types, the active Accessibility catalog, or any process-snapshot service. This makes scanner tests independent of menu-bar state.

`ConfigTool.layer` determines whether a tool's shortcuts appear below system hotkeys. Skhd, BetterTouchTool, and Keyboard Maestro are treated as event-tap layer tools; Hammerspoon and Alfred are treated as global hot-key-layer tools. Karabiner is driver layer; this comparison is not needed for the five scanners in scope here, but it affects conflict grouping.

```mermaid
graph LR
    Skhd["SkhdScanner"] --> CF["ConfigFileScanner"]
    KBM["KeyboardMaestroScanner"] --> CF
    BTT["BetterTouchToolScanner"] --> CF
    HS["HammerspoonScanner"] --> CF
    Alf["AlfredScanner"] --> CF
    CF --> CT["ConfigTool"]
    CF --> KM["KeyMapper"]
    CF --> CM["CarbonModifierMask"]
    Catalog["CatalogCoordinator"] --> CF
```

**Diagram sources**
- [ConfigFileScanner.swift:48-144](file://Kaname/Core/Pure/ConfigFileScanner.swift#L48-L144)
- [ConfigTool.swift:30-69](file://Kaname/Core/Pure/ConfigTool.swift#L30-L69)
- [CatalogCoordinator.swift:269-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L269-L308)

**Section sources**
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [ConfigFileScanner.swift:48-226](file://Kaname/Core/Pure/ConfigFileScanner.swift#L48-L226)
- [CatalogCoordinator.swift:269-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L269-L308)

## Performance Considerations
Several safeguards keep large or misbehaving configuration files from blocking the UI:

| Protection | Where | Effect |
|---|---|---|
| Maximum readable size | `ConfigFileScanner.maxConfigBytes` | `readData` and `AlfredScanner` return `nil` without loading beyond ~50 MB. |
| Store-size gate | `BetterTouchToolScanner.scan` | The newest store is skipped entirely before allocation if attributes indicate it exceeds the limit. |
| Read-only database access | `BetterTouchToolScanner.fetchRows` | `SQLITE_OPEN_READONLY` prevents WAL checkpointing and avoids disturbing a running BTT instance. |
| Parent-chain hop cap | `BetterTouchToolScanner.containerBundleID` | Stops after 32 hops to avoid cycles. |
| Stale-task cancellation | `CatalogCoordinator.scanConfigFiles` | Cancels the previous background task, increments generation, and discards results once newer work is published. |
| Background execution | `Task.detached(priority: .utility)` | Heavy enumeration and SQLite access does not run on the main actor. |
| Per-callguard validation | Every scanner | Invalid state short-circuits to `[]` instead of looping or throwing. |

Because scanning is triggered explicitly rather than on every app switch, six small files or one moderately large plist are read on demand. The catalogue builder also invalidates search and filter corpora on completion, preventing stale indexes from accumulating.

**Section sources**
- [ConfigFileScanner.swift:45-161](file://Kaname/Core/Pure/ConfigFileScanner.swift#L45-L161)
- [BetterTouchToolScanner.swift:39-118](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L39-L118)
- [AlfredScanner.swift:46-68](file://Kaname/Core/Pure/AlfredScanner.swift#L46-L68)
- [CatalogCoordinator.swift:272-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L272-L308)

## Troubleshooting Guide

### Verify which file was actually read
Use the scanner's discovery path before interpreting the emitted rows:

1. Confirm the expected `ConfigTool` relative path for the tool.
2. Ask `firstExistingPath` or inspect the same home-directory resolution manually.
3. For Alfred, check `prefs.json` `current` because it can redirect the bundle elsewhere.
4. For BTT, confirm the newest non-sidecar store name.
5. For Hammerspoon and skhd, confirm that the exact `.hammerspoon/init.lua` or skhd config exists at the searched location.

### Check the toggle and rebuild pipeline
If bindings disappear unexpectedly:

1. Ensure `AppSettingsSnapshot.scanConfigFiles` is true.
2. Press the **Rescan** button, which calls `engine.scanConfigFiles()`.
3. Verify that `CatalogCoordinator.scanConfigFiles` canceled the previous task and advanced `state.configScanGeneration`.
4. Confirm `applyConfigScan` wrote `state.configScan` and `state.configBindings`, then recomputed conflicts and refreshed search.
5. When the setting changes, `ShortcutEngine` detects the delta and automatically rescans again.

### Diagnose silent parser decisions
Skhd, Hammerspoon, Keyboard Maestro, Alfred, and BTT all convert individual invalid lines or objects to skips. To determine why a binding is absent:

- Look for malformed syntax around the offending line in skhd or Hammerspoon configurations.
- Check whether a Keyboard Maestro macro or group is inactive.
- Inspect whether an Alfred workflow has `disabled == true` or has no meaningful `hotstring`.
- Confirm whether a BTT trigger's enabled flags are zero, its scope resolves away from the global container, or its keycode/character cannot be mapped.
- Verify that a Hammerspoon modifier or key argument is truly a literal; identifiers stored in variables will be skipped.

### Confirm diagnostic signals
Configuration scan completion is logged through `Diag.info(.scan, ...)` with the total imported shortcut count. Diagnostic logs use the tagged format shown in `DiagModel`, so searches can be filtered by tag. Because ordinary parse skips return empty arrays or omit rows, there is usually no warning line solely for a missing file; absence is reflected in the scanned totals.

```mermaid
flowchart TD
    Symptom["Missing or unexpected tool bindings"]
    Toggle{"scanConfigFiles enabled?"}
    Rebuild{"Run config scan rebuild?"}
    Path{"Correct file discovered?"}
    Parse{"Line or object meets acceptance rules?"}
    Result["Binding appears in config tool section"]
    Debug["Log totals and verify generated ConfigBinding"]

    Symptom --> Toggle
    Toggle -->|No| Rebuild
    Toggle -->|Yes| Rebuild
    Rebuild -->|No| Toggle
    Rebuild -->|Yes| Path
    Path -->|No| Debug
    Path -->|Yes| Parse
    Parse -->|No| Debug
    Parse -->|Yes| Result
```

**Diagram sources**
- [AppSettingsModel.swift:230-234](file://Kaname/Core/Pure/AppSettingsModel.swift#L230-L234)
- [ShortcutEngine.swift:1836-1841](file://Kaname/Core/Engine/ShortcutEngine.swift#L1836-L1841)
- [CatalogCoordinator.swift:272-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L272-L308)
- [DiagModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)

**Section sources**
- [ShortcutEngine.swift:1836-1841](file://Kaname/Core/Engine/ShortcutEngine.swift#L1836-L1841)
- [CatalogCoordinator.swift:272-308](file://Kaname/Core/Engine/CatalogCoordinator.swift#L272-L308)
- [DiagModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)

## Conclusion
The five external config scanners share a disciplined separation between file discovery, defensive reading, and pure parsing. They probe well-known locations under the home directory, translate tool-specific formats into a uniform `ConfigBinding` chord-and-title pair, and let `ConfigFileScanner` and `CatalogCoordinator` enforce size limits, background scheduling, and staleness guarantees. Their refusal to raise on absent or malformed input is deliberate: the scanners feed the conflicts and tools surfaces, where silence on unreadable configuration is safer than crashing the panel.

A user-facing rebuild is cheap compared with full menu scanning, but it remains bounded by the configured maximum file sizes and by per-call guards. Disabling `scanConfigFiles` turns off every tool's file read while keeping the rest of Kaname intact; changing the toggle automatically resubmits the scan and replaces any previous results only when that result is still current.