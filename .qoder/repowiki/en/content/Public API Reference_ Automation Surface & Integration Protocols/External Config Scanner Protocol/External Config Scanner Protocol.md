# External Config Scanner Protocol

<cite>
**Referenced Files in This Document**
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)
- [KarabinerScanner.swift](file://Kaname/Core/Pure/KarabinerScanner.swift)
- [SkhdScanner.swift](file://Kaname/Core/Pure/SkhdScanner.swift)
- [KeyboardMaestroScanner.swift](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift)
- [BetterTouchToolScanner.swift](file://Kaname/Core/Pure/BetterTouchToolScanner.swift)
- [HammerspoonScanner.swift](file://Kaname/Core/Pure/HammerspoonScanner.swift)
- [AlfredScanner.swift](file://Kaname/Core/Pure/AlfredScanner.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
- [ConfigTool.swift](file://Kaname/Core/Pure/ConfigTool.swift)
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [KeyMapper.swift](file://Kaname/Core/Pure/KeyMapper.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [ConfigScannerTests.swift](file://Tests/KanameCoreTests/ConfigScannerTests.swift)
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

The External Config Scanner Protocol is a read-only discovery layer that extracts shortcut definitions from third-party macOS keyboard tools which keep their mappings in configuration files rather than in application menus. These tools — Karabiner-Elements, skhd, Keyboard Maestro, BetterTouchTool, Hammerspoon, and Alfred — install at the very bottom of the input event stack (driver or event-tap layer), meaning they can intercept a keypress before any app's menu bar ever observes it. Because of this, a conflict report that only inspects menus cannot answer the question "will ⌘⇧4 actually reach Safari?" — the scanner protocol exists so Kaname can include those always-on bindings in its cross-application conflict analysis.

The protocol is deliberately thin and pure: every scanner exposes exactly one parse surface that accepts text, decoded data, or a property list and returns `ConfigBinding` values. File discovery lives in a shared helper so each parser can be tested with an in-memory fixture instead of touching a real user `~/.config`. The resulting `ConfigBinding` objects are then converted into `BindingItem` rows that carry the tool identity, source, and layer information needed for conflict detection and display.

**Section sources**
- [ConfigFileScanner.swift:1-60](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L60)
- [ConfigTool.swift:1-30](file://Kaname/Core/Pure/ConfigTool.swift#L1-L30)

## Project Structure

The scanner implementation is organised as a family of parallel types centred on a single orchestrator enum and a handful of shared value types.

```mermaid
graph TB
    subgraph "Protocol Core"
        CFS["ConfigFileScanner"]
        CB["ConfigBinding"]
        CSR["ConfigScanResult"]
        CT["ConfigTool"]
    end

    subgraph "Scanners"
        KARS["KarabinerScanner"]
        SKHD["SkhdScanner"]
        KM["KeyboardMaestroScanner"]
        BTT["BetterTouchToolScanner"]
        HS["HammerspoonScanner"]
        ALF["AlfredScanner"]
    end

    subgraph "Models Consumed"
        BI["BindingItem"]
        KC["KeyChord / KeyToken"]
        CM["CarbonModifierMask"]
        KMA["KeyMapper"]
    end

    subgraph "Consumers"
        CE["ConfictCenter.externalBindings"]
        SE["ShortcutEngine"]
        ES["EngineState.configBindings"]
    end

    CFS --> KARS
    CFS --> SKHD
    CFS --> KM
    CFS --> BTT
    CFS --> HS
    CFS --> ALF
    KARS --> CB
    SKHD --> CB
    KM --> CB
    BTT --> CB
    HS --> CB
    ALF --> CB
    CFS --> BI
    CB --> KC
    KM --> KMA
    BTT --> KMA
    ALF --> KMA
    BI --> CT
    ES --> SE
    CE --> ES
```

**Diagram sources**
- [ConfigFileScanner.swift:60-120](file://Kaname/Core/Pure/ConfigFileScanner.swift#L60-L120)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [BindingItem.swift:1-40](file://Kaname/Core/Pure/BindingItem.swift#L1-L40)

The orchestrator (`ConfigFileScanner`) holds the shared constants such as the maximum config file size (`50 MB`) and the unified function-key name table, routes each tool to its dedicated scanner through `bindings(for:)`, converts parsed bindings into `BindingItem` rows, and exposes the common file-access primitives (`firstExistingPath`, `readData`, `readText`, `scanTextConfig`). Each scanner follows the same two-method shape: a `scan(homeDirectory:fileManager:)` entry point that finds the file and delegates to a pure `bindings(from:)` parse method.

**Section sources**
- [ConfigFileScanner.swift:60-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L60-L200)

## Core Components

### ConfigBinding — the emitted row contract

`ConfigBinding` is the only thing scanners produce. It carries exactly two fields:

| Field | Type | Meaning |
| --- | --- | --- |
| `chord` | `KeyChord` | Normalised shortcut — modifier set plus named key token |
| `title` | `String` | Human-facing label used as the row heading |

This minimal shape keeps parsers free of identity generation, usage keys and localisation rules, so a parser test can assert on a chord and a label without constructing a full model.

### ConfigScanResult — the scan report

| Field | Type | Meaning |
| --- | --- | --- |
| `items` | `[BindingItem]` | All shortcuts produced by every scanner |
| `counts` | `[ConfigTool: Int]` | Number of shortcuts each tool contributed, including tools returning zero |
| `unreadable` | `Set<ConfigTool>` | Tools whose file existed but could not be read or parsed |
| `scannedAt` | `Date` | When the scan completed |
| `totalCount` | `Int` | Derived count of `items` |

### BindingItem — the consumed row format

Each `ConfigBinding` is wrapped into a `BindingItem` by `ConfigFileScanner.item(_:tool:)`. For config-file sources the group is set to the tool's display name (e.g. `"Karabiner-Elements"`), `source` is `.configFile`, `appBundleID` is `nil`, and `configTool` records which tool produced the row.

| Field | Value for config sources | Notes |
| --- | --- | --- |
| `id` | Built from owner `\|` chord cache key `\|` group `\|` source `\|` title `\|` axPath | Unique per (chord, group, title, source, app); owner namespace is the `ConfigTool.rawValue` |
| `chord` | Resolved from the binding | Normalised `KeyChord` |
| `title` | Cleaned via `DescriptionCleaner.clean` | Already sanitised for display |
| `group` | `[tool.displayName]` | One-element array naming the source tool |
| `isEnabled` | `true` | Always enabled once scanned |
| `source` | `.configFile` | Distinguishes from menu, system, builtIn, user |
| `appBundleID` | `nil` | Config tools have no owning bundle |
| `axPath` | `nil` | No Accessibility path |
| `configTool` | The `ConfigTool` enum value | Drives both layer classification and id namespace |
| `usageKey` | Owner `\|` chord cache key | Separates system and config tools into their own namespace |

### ConfigTool layers

Each tool declares which event-stack layer it hooks, which determines how conflicts are categorised:

| Tool | Layer | Relative search paths |
| --- | --- | --- |
| `karabiner` | `.driver` | `.config/karabiner/karabiner.json` |
| `skhd` | `.eventTap` | `.config/skhd/skhdrc`, `.skhdrc` |
| `keyboardMaestro` | `.eventTap` | `Library/Application Support/Keyboard Maestro/Keyboard Maestro Macros.plist` |
| `betterTouchTool` | `.eventTap` | `Library/Application Support/BetterTouchTool` |
| `hammerspoon` | `.globalHotKey` | `.hammerspoon/init.lua` |
| `alfred` | `.globalHotKey` | `Library/Application Support/Alfred/Alfred.alfredpreferences`, `Library/Preferences/com.runningwithcrayons.Alfred-Preferences-3/Alfred.alfredpreferences`, `Documents/Alfred.alfredpreferences` |

**Section sources**
- [ConfigFileScanner.swift:1-40](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L40)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)

## Architecture Overview

```mermaid
sequenceDiagram
    participant Caller as "Caller"
    participant Orchestrator as "ConfigFileScanner"
    participant Parser as "Per-tool Scanner"
    participant ItemMaker as "ConfigFileScanner.item"
    participant State as "EngineState.configBindings"
    participant CC as "ConflictCenter"

    Caller->>Orchestrator: scan(homeDirectory:, tools:)
    loop for each ConfigTool
        Orchestrator->>Parser: scan(homeDirectory:, fileManager:)
        Parser->>Parser: find path via relativeSearchPaths
        Parser->>Parser: read file (size capped at 50 MB)
        Parser->>Parser: parse -> [ConfigBinding]
        Parser-->>Orchestrator: [ConfigBinding]
        Orchestrator->>ItemMaker: item(binding, tool:)
        ItemMaker-->>Orchestrator: BindingItem
    end
    Orchestrator-->>State: items + counts + unreadable
    CC->>State: read configBindings
    CC->>CC: externalBindings = systemBindings + configBindings
    CC->>CC: ConflictDetector.conflicts(in:..., external:externalBindings)
```

**Diagram sources**
- [ConfigFileScanner.swift:60-120](file://Kaname/Core/Pure/ConfigFileScanner.swift#L60-L120)
- [ConflictCenter.swift:40-60](file://Kaname/Core/Engine/ConflictCenter.swift#L40-L60)
- [ConflictCenter.swift:100-160](file://Kaname/Core/Engine/ConflictCenter.swift#L100-L160)

The flow is: the orchestrator iterates tools, each scanner resolves its config location, reads it with a hard size cap, parses into `ConfigBinding`, wraps into `BindingItem`, and the results accumulate into `EngineState.configBindings`. `ConflictCenter.externalBindings` combines those with system bindings and feeds them into `ConflictDetector.conflicts`, which classifies clashes into categories such as `.systemVsTool` and `.toolVsTool`.

**Section sources**
- [ConflictCenter.swift:40-60](file://Kaname/Core/Engine/ConflictCenter.swift#L40-L60)
- [ConflictCenter.swift:100-160](file://Kaname/Core/Engine/ConflictCenter.swift#L100-L160)

## Detailed Component Analysis

### Karabiner Scanner — XML/JSON mappings

Karabiner stores complex modifications in a JSON document under `karabiner.json`. Only `complex_modifications.rules` entries are treated as shortcuts; simple modifications that remap one key to another (for example `caps_lock` → `escape`) are ignored because they are not chords anyone presses. A manipulator must declare at least one *mandatory* modifier — a bare `a` rule fires on every press of that key and would falsely claim conflicts with every menu item bound to that letter, so it is skipped entirely.

| Aspect | Behaviour |
| --- | --- |
| Input | JSON data containing `profiles[].selected` and `complex_modifications.rules[].manipulators[]` |
| Profile selection | First profile marked `selected == true`, otherwise the first profile |
| Modifier normalisation | `command`/`left_command`/`right_command` → `.command`, plus shift, option, control variants |
| Token mapping | `return_or_enter` → `return`, `delete_or_backspace` → `delete`, `delete_forward` → `fdelete`, `open_bracket` → `[`, arrows → arrow tokens, and the function-key row |
| Title | Rule `description`, falling back to the manipulator `description`, or `"Karabiner rule"` |
| Shortcut exclusion | Rules with an empty mandatory modifier list are dropped |

Example output against a representative config:

| Source key | Normalised chord | Emitted title |
| --- | --- | --- |
| `key_code: "t"` with mandatory modifiers `[command, shift]` | `⌘⇧T` | `Launch Terminal` |
| `key_code: "f5"` with mandatory modifiers `[control]` | `⌃F5` | `Rule description` |
| `key_code: "caps_lock"` with no mandatory modifiers | *(none)* | *(row not emitted)* |

**Section sources**
- [KarabinerScanner.swift:1-107](file://Kaname/Core/Pure/KarabinerScanner.swift#L1-L107)
- [ConfigScannerTests.swift:14-75](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L14-L75)

### SKHD Scanner — `skhdrc` lines

skhd's config uses one line per binding: `modifier - key : command`. The split happens on the *last* occurrence of ` - ` because a key itself may contain a dash; a line without the separator is a bare key binding and is skipped. Mode declarations (containing `::` or ` < `) are also skipped because they only fire after another key armed a mode, so listing them as always-on conflicts would be incorrect.

| Aspect | Behaviour |
| --- | --- |
| Input | UTF-8 text of `skhdrc` |
| Line filtering | Empty lines, `#` comments, `::` declarations, `< ` mode blocks are skipped |
| Shortcut delimiter | Last occurrence of ` - ` splits modifiers from the key |
| Modifier shorthand expansion | `hyper` → command+option+shift+control; `meh` → option+shift+control |
| Modifier aliases | `cmd` → command; `alt`/`opt` → option; `ctrl` → control |
| Token mapping | `return`, `escape`→`esc`, `delete`, `tab`, `space`, arrows, page/home/end and the function-key row |
| Title | Command part; default `"skhd"` when empty |
| Shortcut exclusion | Bare keys without a modifier are rejected |

Example output against a representative config:

| Input line | Normalised chord | Emitted title |
| --- | --- | --- |
| `cmd + shift - 4 : ~/bin/shot.sh` | `⌘⇧4` | `~/bin/shot.sh` |
| `hyper - a : echo hi` | `⌥⌃⌘⇧A` | `echo hi` |
| `mode focus < cmd - b : ...` | *(none)* | *(skipped — mode block)* |
| `cmd - a : commented out` | *(none)* | *(skipped — comment)* |

**Section sources**
- [SkhdScanner.swift:1-87](file://Kaname/Core/Pure/SkhdScanner.swift#L1-L87)
- [ConfigScannerTests.swift:77-107](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L77-L107)

### Keyboard Maestro Scanner — plist macro library

Keyboard Maestro's macro library is stored in `Keyboard Maestro Macros.plist`. Hot-key triggers are identified by `MacroTriggerType == "HotKey"`, carrying a macOS virtual `KeyCode` and a Carbon-masked `Modifiers` field. Disabled groups and macros are skipped because Keyboard Maestro only registers the hot key while both the macro and its group are active. Group-targeted macros still count: their hot keys register globally whenever that app runs.

| Aspect | Behaviour |
| --- | --- |
| Input | Property list (dictionary with `MacroGroups`, or a bare array for `.kmmacros` exports) |
| Enable filtering | Groups and macros with `IsActive == false` are skipped |
| Key mapping | Virtual key code mapped through `KeyMapper.token(forKeyCode:)` |
| Modifier decoding | Carbon mask decoded via `CarbonModifierMask.modifierSet(fromCarbonMask:)` |
| Title | `"groupName › macroName"` when a group name is present |
| Shortcut exclusion | Non-`HotKey` trigger types and out-of-range key codes |

Example output against a representative plist:

| Macro | KeyCode | Modifiers | Normalised chord | Emitted title |
| --- | --- | --- | --- | --- |
| `Open Notes` | 8 (`c`) | `256 + 512` | `⌘⇧C` | `Everyday › Open Notes` |
| Inactive macro | — | — | *(none)* | *(skipped)* |
| Typed string trigger | 8 | 256 | *(none)* | *(skipped — not HotKey)* |

**Section sources**
- [KeyboardMaestroScanner.swift:1-74](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L1-L74)
- [ConfigScannerTests.swift:109-149](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L109-L149)

### BetterTouchTool Scanner — SQLite store

BTT persists everything in a Core Data SQLite database whose filename varies per version (e.g. `btt_data_store.version_3_386_build_1609`), so the newest file is discovered by globbing the BTT directory rather than being hardcoded. Every trigger row in `ZBTTBASEENTITY` carries a JSON blob in `ZACTIONDATA` using the documented `BTT*` field names — that JSON is the source of truth. The store is opened read-only so a running BTT is never interfered with and no WAL checkpoint is forced.

| Aspect | Behaviour |
| --- | --- |
| Store discovery | Newest modified file starting with `btt_data_store.version_` or equal to `btt_data_store.v2`, skipping `-shm`/`-wal` sidecars |
| Query | `SELECT Z_PK, ZPARENT, ZACTIONDATA FROM ZBTTBASEENTITY WHERE ZACTIONDATA IS NOT NULL` |
| Trigger type filter | `BTTTriggerClass == "BTTTriggerTypeKeyboardShortcut"` |
| Enable filter | Both `BTTEnabled` and `BTTEnabled2` must not be `0`; absence means on |
| App scoping | Parent chain walked up to 32 hops looking for `BTTAppBundleIdentifier`; only global container `BT.G` or unknown parent survive |
| Key resolution | `BTTShortcutKeyCode` mapped via `KeyMapper`, or `BTTLayoutIndependentChar` mapped directly |
| Modifier decoding | `BTTShortcutModifierKeys` decoded via `CarbonModifierMask.modifierSet(fromCocoaRawValue:)` |
| Title priority | `BTTTriggerTypeDescription` → `BTTGestureNotes` → `BTTPredefinedActionName` → `"BetterTouchTool trigger"` |

Example output against a representative store snapshot:

| Row JSON fields | Normalised chord | Emitted title |
| --- | --- | --- |
| `BTTShortcutKeyCode: 8`, `BTTShortcutModifierKeys: cmd+shift` | `⌘⇧C` | `Screenshot` |
| Scoped to `com.apple.Safari` | *(none)* | *(skipped — app-scoped)* |
| `BTTEnabled2: 0` | *(none)* | *(skipped — disabled)* |
| `BTTLayoutIndependentChar: "SPACE"` | `space` | *(fallback title)* |

```mermaid
flowchart TD
    Start(["scan(homeDirectory)"]) --> FindStore["Find newest BTT store file"]
    FindStore --> HasStore{"Store found?"}
    HasStore -->|No| Empty(["Return []"])
    HasStore -->|Yes| SizeCheck{"Size <= maxConfigBytes?"}
    SizeCheck -->|No| Empty
    SizeCheck -->|Yes| OpenDB["sqlite3_open_v2 READONLY"]
    OpenDB --> Prepare["Prepare ZACTIONDATA query"]
    Prepare --> Prepared{"Prepared OK?"}
    Prepared -->|No| CloseDB["Close DB"] --> Empty
    Prepared -->|Yes| LoopRows["Step through ZBTTBASEENTITY rows"]
    LoopRows --> ParseJson["Parse JSON blob"]
    ParseJson --> FilterType{"TriggerClass is KeyboardShortcut?"}
    FilterType -->|No| LoopRows
    FilterType -->|Yes| CheckEnabled{"Both enabled flags != 0?"}
    CheckEnabled -->|No| LoopRows
    CheckEnabled -->|Yes| ResolveKey["Resolve key code or layout-independent char"]
    ResolveKey --> Resolved{"Resolved?"}
    Resolved -->|No| LoopRows
    Resolved -->|Yes| ScopeCheck["Walk parent chain for bundle ID"]
    ScopeCheck --> IsGlobal{"Parent is BT.G or unresolved?"}
    IsGlobal -->|No| LoopRows
    IsGlobal -->|Yes| Emit["Emit ConfigBinding"]
    Emit --> LoopRows
    LoopRows --> Done(["Return bindings"])
```

**Diagram sources**
- [BetterTouchToolScanner.swift:40-120](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L40-L120)

**Section sources**
- [BetterTouchToolScanner.swift:1-184](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L1-L184)
- [ConfigScannerTests.swift:232-273](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L232-L273)

### Hammerspoon Scanner — Lua `init.lua`

Hammerspoon's configuration is plain Lua source, so there is no parsing API — the scanner must locate every `hs.hotkey.bind(...)` call and resolve arguments that are literals. Bindings whose modifiers or key come from a variable (such as `local hyper = {"cmd", "alt"}`) are skipped rather than guessed at, because a half-resolved modifier set would understate the combo. Only `init.lua` is read; binds inside `require`d modules are out of reach of a parser that does not run Lua.

| Aspect | Behaviour |
| --- | --- |
| Input | UTF-8 text of `init.lua` |
| Comment handling | `-- line` and `--[[ long ]]` comments stripped; string contents tracked so embedded `--` is not treated as a comment |
| Call matching | Substring search for `hs.hotkey.bind` followed by balanced argument list parsing |
| Modifier argument forms | Literal table `{"cmd", "shift"}` including empty `{}`, or literal string `"cmd-alt"` |
| Modifier token parsing | Substring-based match for `cmd/command/⌘`, `shift/⇧`, `alt/option/opt/⌥`, `ctrl/control/⌃`; `fn` deliberately excluded |
| Key argument forms | Literal string resolved through Hammerspoon's key table, or bare integer raw key code |
| Token mapping | `return/enter` → `return`, `escape/esc` → `esc`, `pad.*` keypad keys, function-key row |
| Title | Third argument message if a non-empty literal, otherwise `"Hammerspoon hotkey"` |
| Shortcut exclusion | Any identifier left outside quotes in the modifier table causes the whole bind to be dropped |

Example output against a representative `init.lua`:

| Source call | Normalised chord | Emitted title |
| --- | --- | --- |
| `hs.hotkey.bind({"cmd", "shift"}, "4", "Screenshot", ...)` | `⌘⇧4` | `Screenshot` |
| `hs.hotkey.bind({"cmd"}, "1", ...)` | `⌘1` | *(third arg is nil → "Hammerspoon hotkey")* |
| `hs.hotkey.bind({hyper, "shift"}, "4", ...)` | *(none)* | *(dropped — unresolvable identifier)* |
| `hs.hotkey.bind("cmd-alt", "t", ...)` | `⌘⌥T` | `"Hammerspoon hotkey"` |

**Section sources**
- [HammerspoonScanner.swift:1-200](file://Kaname/Core/Pure/HammerspoonScanner.swift#L1-L200)
- [ConfigScannerTests.swift:151-191](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L151-L191)

### Alfred Scanner — workflow bundles

Alfred workflows live in folders inside the `Alfred.alfredpreferences` bundle, each with an `info.plist` describing its objects. A hot key trigger is the object whose `type == "alfred.workflow.trigger.hotkey"`; its `config` carries a macOS virtual keycode in `hotkey` and a Cocoa-style bitmask in `hotmod`.

Two deliberate exclusions are worth noting: a workflow disabled in Alfred never registers its hot keys and is dropped entirely; and a trigger that has not been assigned a shortcut stores `hotkey`/`hotmod` as `0` with an empty `hotstring` — the non-empty `hotstring` is the reliable "actually bound" signal, preventing an unconfigured trigger from masquerading as a bare `"A"` conflict. Powerpack users often sync preferences to Dropbox or iCloud, so `prefs.json`'s `current` pointer is followed first.

| Aspect | Behaviour |
| --- | --- |
| Workflow bundle discovery | Follow `prefs.json["current"]` expanding tilde, then `Library/Application Support/Alfred/Alfred.alfredpreferences/workflows`, then each tool-relative path joined with `workflows` |
| Per-workflow filtering | `disabled != true` |
| Name fallback | `name` → `bundleid` → `"Alfred workflow"` |
| Trigger filtering | `type == "alfred.workflow.trigger.hotkey"` and non-empty `hotstring` |
| Key mapping | `hotkey` int mapped via `KeyMapper.token(forKeyCode:)` |
| Modifier decoding | `hotmod` decoded via `CarbonModifierMask.modifierSet(fromCocoaRawValue:)` |
| Title | Workflow name (as described above) |

Example output against a representative workflow:

| Workflow config | Normalised chord | Emitted title |
| --- | --- | --- |
| `hotkey: 8`, `hotmod: 1048576`, `hotstring: "⌘C"`, name `"Clipboard"` | `⌘C` | `Clipboard` |
| `hotkey: 0`, `hotmod: 0`, `hotstring: ""` | *(none)* | *(skipped — unassigned)* |
| `disabled: true` | *(none)* | *(skipped — workflow disabled)* |

**Section sources**
- [AlfredScanner.swift:1-97](file://Kaname/Core/Pure/AlfredScanner.swift#L1-L97)
- [ConfigScannerTests.swift:193-231](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L193-L231)

### Key Normalisation Summary

All scanners converge on a small set of normalisation surfaces, which keeps the rest of the system free of per-tool spelling differences.

| Surface | Purpose | Location |
| --- | --- | --- |
| Function-key names | Unified f1–f20 spellings shared across scanners | `ConfigFileScanner.functionKeyNames` |
| Single-character tokens | Lowercased ASCII letters, digits and punctuation | `ConfigFileScanner.characterKeyMap` |
| Named key tables | Tool-specific mappings (Karabiner underscores, skhd shorthands) | Each scanner's `namedKeyMap` |
| Virtual key code → token | Layout-independent physical key identity | `KeyMapper.token(forKeyCode:)` |
| Carbon/Cocoa modifier masks | Decoding native modifier bitfields | `CarbonModifierMask` helpers |
| Description cleaning | Display-safe title sanitisation | `DescriptionCleaner.clean` |

Because `KeyToken` lowercases its raw value and `KeyChord` exposes a stable `cacheKey`, conflicts are matched purely on canonical form regardless of whether the original source wrote `CMD`, `Cmd` or `cmd`.

**Section sources**
- [ConfigFileScanner.swift:160-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L160-L200)
- [KeyMapper.swift:1-121](file://Kaname/Core/Pure/KeyMapper.swift#L1-L121)

## Dependency Analysis

```mermaid
classDiagram
    class ConfigFileScanner {
        +maxConfigBytes
        +functionKeyNames
        +scan(homeDirectory, tools) ConfigScanResult
        +bindings(tool, homeDirectory) [ConfigBinding]
        +item(binding, tool) BindingItem
        +firstExistingPath(candidates, homeDirectory) String?
        +readData(atPath, limit) Data?
        +readText(atPath, limit) String?
        +scanTextConfig(searchPaths, homeDirectory, parse) [ConfigBinding]
        +propertyList(data) Any?
        +jsonObject(data) [String:Any]?
        +token(forCharacter) KeyToken?
    }

    class KarabinerScanner {
        +scan(homeDirectory, fileManager) [ConfigBinding]
        +bindings(fromJSON) [ConfigBinding]
        +modifiers(name) ModifierSet
        +token(name) KeyToken?
    }

    class SkhdScanner {
        +scan(homeDirectory, fileManager) [ConfigBinding]
        +bindings(from) [ConfigBinding]
        +modifiers(text) ModifierSet
        +token(name) KeyToken?
    }

    class KeyboardMaestroScanner {
        +scan(homeDirectory, fileManager) [ConfigBinding]
        +bindings(fromPlist) [ConfigBinding]
    }

    class BetterTouchToolScanner {
        +scan(homeDirectory, fileManager) [ConfigBinding]
        +newestStorePath(homeDirectory, fileManager) String?
        +fetchRows(path) [Row]
        +bindings(rows) [ConfigBinding]
        +containerBundleID(pk, jsonByPK, parentByPK) String?
        +token(char) KeyToken?
    }

    class HammerspoonScanner {
        +scan(homeDirectory, fileManager) [ConfigBinding]
        +bindings(from) [ConfigBinding]
        +binding(arguments) ConfigBinding?
        +modifiers(raw) ModifierSet?
        +token(raw) KeyToken?
        +stripComments(source) String
    }

    class AlfredScanner {
        +scan(homeDirectory, fileManager) [ConfigBinding]
        +workflowsDirectory(homeDirectory, fileManager) String?
        +bindings(workflow) [ConfigBinding]
    }

    class ConfigTool {
        <<enum>>
        +displayName
        +layer
        +relativeSearchPaths
    }

    class BindingItem {
        +id
        +chord
        +title
        +group
        +source
        +configTool
        +usageKey
    }

    ConfigFileScanner --> KarabinerScanner : "delegates scan"
    ConfigFileScanner --> SkhdScanner : "delegates scan"
    ConfigFileScanner --> KeyboardMaestroScanner : "delegates scan"
    ConfigFileScanner --> BetterTouchToolScanner : "delegates scan"
    ConfigFileScanner --> HammerspoonScanner : "delegates scan"
    ConfigFileScanner --> AlfredScanner : "delegates scan"
    ConfigFileScanner --> ConfigTool : "uses relativeSearchPaths"
    ConfigFileScanner --> BindingItem : "produces"
    KarabinerScanner --> BindingItem : "via ConfigFileScanner.item"
    SkhdScanner --> BindingItem : "via ConfigFileScanner.item"
    KeyboardMaestroScanner --> BindingItem : "via ConfigFileScanner.item"
    BetterTouchToolScanner --> BindingItem : "via ConfigFileScanner.item"
    HammerspoonScanner --> BindingItem : "via ConfigFileScanner.item"
    AlfredScanner --> BindingItem : "via ConfigFileScanner.item"
```

**Diagram sources**
- [ConfigFileScanner.swift:60-160](file://Kaname/Core/Pure/ConfigFileScanner.swift#L60-L160)
- [KarabinerScanner.swift:10-40](file://Kaname/Core/Pure/KarabinerScanner.swift#L10-L40)
- [SkhdScanner.swift:10-40](file://Kaname/Core/Pure/SkhdScanner.swift#L10-L40)
- [KeyboardMaestroScanner.swift:10-30](file://Kaname/Core/Pure/KeyboardMaestroScanner.swift#L10-L30)
- [BetterTouchToolScanner.swift:25-50](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L25-L50)
- [HammerspoonScanner.swift:20-60](file://Kaname/Core/Pure/HammerspoonScanner.swift#L20-L60)
- [AlfredScanner.swift:20-50](file://Kaname/Core/Pure/AlfredScanner.swift#L20-L50)

The scanner family is intentionally decoupled from consumers. `ConfigFileScanner` owns all I/O and produces `ConfigBinding` values; `BindingItem` construction is centralised in `ConfigFileScanner.item`, so every config-source row shares identical group, source, and ownership semantics. Consumers touch `EngineState.configBindings` and feed them into `ConflictCenter.externalBindings`.

**Section sources**
- [ConfigFileScanner.swift:60-120](file://Kaname/Core/Pure/ConfigFileScanner.swift#L60-L120)
- [BindingItem.swift:30-80](file://Kaname/Core/Pure/BindingItem.swift#L30-L80)

## Performance Considerations

The protocol includes several deliberate safeguards against unbounded cost during scanning.

- **Memory ceiling**: `ConfigFileScanner.maxConfigBytes` is `50 MB`. `readData` rejects anything larger before reading, and `BetterTouchTool.scan` repeats the check on the discovered store path. A corrupted symlink pointing somewhere enormous therefore cannot allocate unbounded memory.
- **SQLite read-only access**: BTT's store is opened with `SQLITE_OPEN_READONLY`, so no WAL checkpoint or write lock is ever requested from a running process.
- **Statement finalisation**: Database handles and prepared statements are always released via `defer` blocks, so failures between open and step do not leak descriptors.
- **Parent-chain hop limit**: BTT walks the `ZPARENT` chain at most 32 hops, guarding against cycles.
- **Throttled publishes**: `ConflictCenter.publishIfDue` limits redrawing of the findings list to one publish per second, avoiding stalls while the AX walk and grouping of large catalogs complete.
- **Background scan**: Cross-app conflict detection runs off the main actor in utility-priority detached tasks.

The cost model is O(total config bytes) for I/O and roughly linear in the number of rows or lines parsed per tool. Because the result sets are small, the dominant cost is usually the disk reads themselves.

[No sources needed since this section provides general guidance based on patterns visible across the referenced files]

## Troubleshooting Guide

Common scanner behaviour and where to look when a tool appears to be missing.

| Symptom | Likely cause | Where to inspect |
| --- | --- | --- |
| A tool reports zero bindings even though it is installed | Config file not present at any of the declared `relativeSearchPaths`, or the file exceeds `maxConfigBytes` | `ConfigFileScanner.firstExistingPath` and `readData` |
| BTT shortcuts are not shown | Store filename changed in a newer BTT version and none matched the prefix filter, or the schema no longer has `ZACTIONDATA` | `newestStorePath` glob and the `sqlite3_prepare_v2` return path |
| Alfred shortcuts are not shown | Preference bundle is synced to Dropbox/iCloud and `prefs.json["current"]` does not expand, or the workflow is `disabled` | `workflowsDirectory` candidate list and `disabled` check |
| Karabiner rules silently disappear | The manipulator has no mandatory modifier (bare key remap) | `mandatoryModifiers` returning `nil` when the list is empty |
| Alfred triggers show as a bare letter conflict | Unconfigured trigger stored `hotkey`/`hotmod` as `0` with an empty `hotstring` — filtered out precisely to avoid this | `nonEmpty(config["hotstring"])` guard |
| Hammerspoon binds are dropped entirely | A literal table contains an identifier that cannot be resolved | `modifiers(fromModsArgument)` returning `nil` when residual alphanumeric characters remain |
| SKHD mode bindings appear as always-on conflicts | They were filtered because the line contains `::` or ` < ` | `bindings` comment/mode skip logic |
| Permission error reading a directory | The BTT or Alfred parent directory is not readable; `contentsOfDirectory` failure is swallowed and treated as no store | `newestStorePath` and `workflowsDirectory` use `try?` |

To reproduce a scanner failure in isolation, pass a synthetic home directory created under a temporary directory rather than relying on the real user home. The test harness demonstrates this pattern with `NSTemporaryDirectory()` and a generated suffix.

**Section sources**
- [ConfigFileScanner.swift:120-160](file://Kaname/Core/Pure/ConfigFileScanner.swift#L120-L160)
- [BetterTouchToolScanner.swift:50-90](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L50-L90)
- [AlfredScanner.swift:35-70](file://Kaname/Core/Pure/AlfredScanner.swift#L35-L70)
- [KarabinerScanner.swift:55-70](file://Kaname/Core/Pure/KarabinerScanner.swift#L55-L70)
- [SkhdScanner.swift:30-50](file://Kaname/Core/Pure/SkhdScanner.swift#L30-L50)
- [ConfigScannerTests.swift:275-293](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L275-L293)

## Conclusion

The External Config Scanner Protocol is a uniform read-only interface over six heterogeneous third-party keyboard tools. Every scanner produces the same two-field `ConfigBinding` shape, uses the same shared file-discovery and size-capping infrastructure, and converts into `BindingItem` rows carrying a consistent source, group, and tool ownership identity. That consistency is what allows `ConflictCenter.externalBindings` to merge config bindings alongside system hotkeys and run a single conflict classifier that can distinguish `.systemShadow`, `.systemVsTool` and `.toolVsTool` categories, giving users actionable fix directions instead of vague severity labels.

The protocol's design principles — one parse method per scanner, no model coupling, bounded I/O, and explicit exclusion of ambiguous inputs — make it straightforward to add new tools while keeping the existing behaviour deterministic and testable.

[No sources needed since this section summarizes without analyzing specific files]

## Appendices

### Adding a New Scanner

Follow the established pattern exactly, which keeps the orchestrator and tests happy with no other changes beyond four places.

1. **Declare the tool** in `ConfigTool` with a `displayName`, a `layer`, and a `relativeSearchPaths` entry. The `layer` decides conflict ranking and must reflect where the tool actually hooks the keyboard (`.driver`, `.eventTap` or `.globalHotKey`).
2. **Create the scanner type** in its own `*.swift` file following the convention:
   - a `scan(homeDirectory:fileManager:)` entry point that calls `ConfigFileScanner.firstExistingPath`, `readData`/`readText` and delegates to a pure parse method;
   - a pure `bindings(from:)` method accepting text, data or a decoded plist and returning `[ConfigBinding]`;
   - private helpers for modifier decoding and key-token mapping, reusing `ConfigFileScanner.functionKeyNames`, `characterKeyMap` and `KeyMapper.token(forKeyCode:)` where applicable.
3. **Register the dispatch case** in `ConfigFileScanner.bindings(for:homeDirectory:)` so the orchestrator calls it.
4. **Add tests** that feed fixtures directly into the `bindings(from:)` method — never against a real config directory. Mirror the existing coverage shape: one positive parse, one negative path for disabled/unbound entries, and one assertion that the produced `BindingItem` carries the correct `configTool`, `source` and `group`.

The shared infrastructure you can rely on:

| Helper | Purpose |
| --- | --- |
| `scanTextConfig(searchPaths:homeDirectory:fileManager:parse:)` | Path resolution + read + parse in one call for text-based configs |
| `propertyList(from:)` | Property list decode that tolerates non-plist content |
| `jsonObject(from:)` | JSON decode returning optional dictionary |
| `token(forCharacter:)` | Single-character lowercased mapping |
| `functionKeyNames` | Shared f1–f20 table |
| `maxConfigBytes` | Reusable `50 MB` ceiling |

```mermaid
flowchart TD
    Start(["New scanner request"]) --> Declare["Declare ConfigTool entry"]
    Declare --> Scanner["Create Scanner enum with scan + pure bindings"]
    Scanner --> Helpers["Reuse functionKeyNames, characterKeyMap, KeyMapper"]
    Helpers --> Register["Add case to ConfigFileScanner.bindings"]
    Register --> Tests["Add fixture-driven tests"]
    Tests --> Verified{"All cases covered?"}
    Verified -->|No| Tests
    Verified -->|Yes| Done(["Scanner ready"])
```

**Diagram sources**
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [ConfigFileScanner.swift:60-160](file://Kaname/Core/Pure/ConfigFileScanner.swift#L60-L160)
- [ConfigScannerTests.swift:275-314](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L275-L314)

### Known Limitations

- **File location detection is heuristic.** Each tool only has a fixed list of candidate paths; a tool installed somewhere unusual simply yields no bindings. Tools such as Alfred additionally support an alternate search through `prefs.json["current"]`, but that is conditional and depends on a writable copy.
- **Unsupported file versions.** Schema drift is tolerated rather than surfaced: BTT stores skip a row when `ZACTIONDATA` cannot be read, and a missing table or column in the query results in an empty result set rather than an error. Similarly, BTT's older `btt_data_store.v2` file is accepted only by its explicit equality check. A brand-new BTT layout without `ZACTIONDATA` is silently treated as unsupported rather than reported.
- **Missing permission to read directories.** Scanners catch `contentsOfDirectory` and `attributesOfItem` failures with `try?` and treat them as "nothing found". Users seeing an empty panel should verify they have read access to `Library/Application Support/<tool>` and similar locations.
- **Ambiguous inputs are dropped, not reported.** Karabiner bare-key remaps, SKHD bare keys, Hammerspoon unresolvable identifier arrays and Alfred unconfigured triggers are all silently skipped. Nothing in `ConfigScanResult.unreadable` distinguishes "file absent" from "file present but malformed", and neither case currently populates `unreadable`.
- **Lua parsing is conservative.** `HammerspoonScanner` does not execute or load required modules, so bindings defined in `require`d files are invisible. Likewise, any modifier value supplied as a variable reference is dropped rather than approximated.
- **BTT parent chain walks only 32 hops.** A deeply nested container chain is treated as unresolved scope and kept as a global shortcut, which is a best-effort safety choice rather than a precise app-scoping result.
- **Bare-character normalization assumes ASCII.** `characterKeyMap` covers lowercase ASCII letters, digits and a fixed punctuation set; Unicode characters fall through to `KeyMapper.normalize`, which rejects C0-control characters and the private-use range.

**Section sources**
- [ConfigFileScanner.swift:120-160](file://Kaname/Core/Pure/ConfigFileScanner.swift#L120-L160)
- [BetterTouchToolScanner.swift:50-120](file://Kaname/Core/Pure/BetterTouchToolScanner.swift#L50-L120)
- [AlfredScanner.swift:35-70](file://Kaname/Core/Pure/AlfredScanner.swift#L35-L70)
- [KarabinerScanner.swift:50-75](file://Kaname/Core/Pure/KarabinerScanner.swift#L50-L75)
- [HammerspoonScanner.swift:80-140](file://Kaname/Core/Pure/HammerspoonScanner.swift#L80-L140)