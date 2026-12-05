# Alfred Scanner

<cite>
**Referenced Files in This Document**
- [AlfredScanner.swift](file://Kaname/Core/Pure/AlfredScanner.swift)
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)
- [ConfigTool.swift](file://Kaname/Core/Pure/ConfigTool.swift)
- [KeyMapper.swift](file://Kaname/Core/Pure/KeyMapper.swift)
- [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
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

## Introduction

The Alfred scanner is one of several third-party scanners that Kaname uses to discover keyboard shortcuts registered outside the front application menu bar. Instead of reading an application's menus through Accessibility, it reads Alfred's own workflow configuration on disk and emits bindings for every globally registered hotkey trigger.

Its job is deliberately narrow. It finds Alfred's workflow directories, parses each workflow's `info.plist`, walks the `objects` array, and keeps only entries declared as `alfred.workflow.trigger.hotkey`. From those entries it extracts a physical keycode, a Carbon-style modifier mask, and the human-readable shortcut string, then builds a `ConfigBinding` consisting of a chord and a display title. When Alfred is invoked through the shared config-file pipeline, these bindings become `BindingItem` rows under the "Alfred" section.

A useful mental model is a two-stage funnel:

1. **Location stage:** find the workflow directory.
2. **Parsing stage:** read every `info.plist`, keep the enabled workflows, and convert each qualifying trigger into a binding row.

This document describes both stages, maps the plist fields into Kaname types, documents limitations, and relates the scanner to the rest of the scanning pipeline.

## Project Structure

The scanner is implemented as a single nonisolated Swift enum. Its file is small because it depends on three other pure-core modules rather than containing its own filesystem or serialization logic.

```mermaid
graph TB
    subgraph "Kaname Core Pure Layer"
        ConfigFile["ConfigFileScanner"]
        ConfigTool["ConfigTool"]
        Alfred["AlfredScanner"]
        KeyMapper["KeyMapper"]
        KeyChord["KeyChord"]
        Binding["BindingItem"]
    end

    subgraph "On-Disk Alfred Artifacts"
        Plist["Workflow info.plist"]
        Prefs["prefs.json"]
    end

    Plist --> Alfred
    Prefs --> Alfred
    ConfigFile --> ConfigTool
    ConfigFile --> Alfred
    Alfred --> KeyMapper
    Alfred --> KeyChord
    ConfigFile --> Binding
```

**Diagram sources**
- [AlfredScanner.swift:1-97](file://Kaname/Core/Pure/AlfredScanner.swift#L1-L97)
- [ConfigFileScanner.swift:1-226](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L226)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [KeyMapper.swift:1-121](file://Kaname/Core/Pure/KeyMapper.swift#L1-L121)
- [KeyChord.swift:1-420](file://Kaname/Core/Pure/KeyChord.swift#L1-L420)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)

The scanner has almost no responsibilities beyond these four concerns:

| Concern | Responsibility | Implementation location |
| --- | --- | --- |
| Workflow discovery | Locate `workflows` from `prefs.json`, default path, and tool-relative paths | `AlfredScanner.workflowsDirectory` |
| Plist reading | Read and parse `info.plist` with size protection | Shared through `ConfigFileScanner` |
| Trigger filtering | Keep only enabled workflows and assigned hotkey triggers | `AlfredScanner.bindings(fromWorkflow:)` |
| Chord construction | Map keycode and modifier mask to `KeyStep` and `ModifierSet` | `KeyMapper.token(forKeyCode:)` and `CarbonModifierMask` |

**Section sources**
- [AlfredScanner.swift:1-97](file://Kaname/Core/Pure/AlfredScanner.swift#L1-L97)
- [ConfigFileScanner.swift:8-226](file://Kaname/Core/Pure/ConfigFileScanner.swift#L8-L226)

## Core Components

### `AlfredScanner`

`AlfredScanner` is a stateless collection of static methods. It never mutates global state, which makes the scanning step testable without mounting Alfred bundles and safe to call concurrently.

Two public entry points are exposed:

| Entry point | Purpose | Typical caller |
| --- | --- | --- |
| `scan(homeDirectory:fileManager:)` | Find workflow folder and emit `[ConfigBinding]` | `ConfigFileScanner.bindings(for:homeDirectory:)` when the tool is `.alfred` |
| `bindings(fromWorkflow:)` | Parse one decoded `Any` plist and return zero-or-more bindings | Directly tested in `ConfigScannerTests` |
| `workflowsDirectory(homeDirectory:fileManager:)` | Resolve candidates to the first real directory | Internal use by `scan` |

A third, private helper named `nonEmpty(_:)` trims whitespace before treating a value as missing. It is reused for both `name` and `hotstring`, which means trailing spaces do not count as a meaningful identifier or assignment.

**Section sources**
- [AlfredScanner.swift:18-97](file://Kaname/Core/Pure/AlfredScanner.swift#L18-L97)

### `ConfigBinding`

`ConfigBinding` is the scanner's output contract. It contains only:

| Field | Type | Meaning |
| --- | --- | --- |
| `chord` | `KeyChord` | The reconstructed keystroke combination |
| `title` | `String` | The workflow's human-readable name used as the row label |

It deliberately excludes ownership metadata such as source bundle identifier, usage-key computation, or UI identity hash. That separation lets parser tests assert over a chord and title without constructing a full `BindingItem`. The adapter that converts this binding into `BindingItem` attaches `source = .configFile`, group name = `"Alfred"`, and the appropriate `ConfigTool` reference.

**Section sources**
- [ConfigFileScanner.swift:8-14](file://Kaname/Core/Pure/ConfigFileScanner.swift#L8-L14)
- [BindingItem.swift:15-128](file://Kaname/Core/Pure/BindingItem.swift#L15-L128)

### `CarbonModifierMask`

Although named after the older Carbon API, this type also hosts the conversion used by Alfred and BetterTouchTool, whose stored modifier values already follow Cocoa's bit layout rather than Carbon's. The shared placement exists because Keyboard Maestro stores literal Carbon bits while Alfred stores Cocoa bits; the distinction is a decoder detail, not an interface contract.

| Function | Input | Output behavior |
| --- | --- | --- |
| `modifierSet(fromCarbonMask:)` | Carbon bit flags | Command, Shift, Option, Control if the corresponding flag is set |
| `modifierSet(fromCocoaRawValue:)` | `NSEvent.ModifierFlags` raw integer | Same four modifiers using the 20th, 17th, 19th, and 18th bits respectively |

Neither function throws. An unrecognized or zero-modifier input yields an empty modifier set, which is exactly what happens when Alfred records an unassigned hotkey trigger.

**Section sources**
- [ConfigFileScanner.swift:193-226](file://Kaname/Core/Pure/ConfigFileScanner.swift#L193-L226)

### `KeyMapper`

`KeyMapper` is the layout-independent bridge between macOS virtual key codes and stable text tokens. Alfred stores a numeric keycode such as `8` for the `c` key; the mapper turns that into the lowercase string `c` and wraps it in a `KeyToken`.

Key behaviors relevant to the Alfred scanner:

- Physical key code lookup ignores the active keyboard layout.
- Printable characters without Option or Control use the normalized character.
- Navigation, function, keypad, and editing keys resolve through the virtual-key table.
- Values outside `UInt16.max` are rejected silently.

Because Alfred's keycode comes from its internal virtual-key constant, this mapping is necessary even though most human-facing kaname operations deal with layout-dependent user input.

**Section sources**
- [KeyMapper.swift:1-121](file://Kaname/Core/Pure/KeyMapper.swift#L1-L121)

### `KeyChord` and `KeyStep`

`KeyChord.combo(modifiers, token)` creates a single-step binding, which is all Alfred hotkeys are. Internally this becomes a `KeyStep` holding the modifier set, one optional key token, and optional alternate spellings for keyboard-layout robustness.

`KeyChord` also provides a `cacheKey`, which the shared adapter uses to construct stable identifiers and statistics keys. A chord that cannot be represented produces an empty item instead of crashing, preserving the invariant that scanned results can always be serialized.

**Section sources**
- [KeyChord.swift:150-200](file://Kaname/Core/Pure/KeyChord.swift#L150-L200)
- [BindingItem.swift:65-128](file://Kaname/Core/Pure/BindingItem.swift#L65-L128)

## Architecture Overview

The Alfred scanner sits inside the unified config-file pipeline. Callers should think of `AlfredScanner` as one plug-in among six.

```mermaid
sequenceDiagram
    participant Caller as "ConfigFileScanner"
    participant Alfred as "AlfredScanner"
    participant FS as "FileManager"
    participant PList as "PropertyListSerialization"
    participant Token as "KeyMapper"
    participant Adapter as "ConfigFileScanner.item"
    participant Model as "BindingItem"

    Caller->>Alfred: scan(homeDirectory:)
    Alfred->>FS: contentsOfDirectory(workflows)
    alt Directory found
        FS-->>Alfred: workflow names
        loop Each workflow
            Alfred->>FS: fileExists(info.plist)
            Alfred->>PList: decode plist
            PList-->>Alfred: objects dictionary
            Alfred->>Alfred: filters disabled and unassigned
            Alfred->>Token: map hotkey keyCode
            Token-->>Alfred: KeyToken
            Alfred-->>Caller: ConfigBinding items
        end
        Caller->>Adapter: item(binding, tool: .alfred)
        Adapter->>Model: constructed BindingItem
        Model-->>Caller: final row record
    else No directory or invalid plist
        FS-->>Alfred: missing or unreadable
        Alfred-->>Caller: empty list
    end
```

**Diagram sources**
- [AlfredScanner.swift:28-97](file://Kaname/Core/Pure/AlfredScanner.swift#L28-L97)
- [ConfigFileScanner.swift:76-110](file://Kaname/Core/Pure/ConfigFileScanner.swift#L76-L110)
- [BindingItem.swift:35-80](file://Kaname/Core/Pure/BindingItem.swift#L35-L80)

There are two important integration details worth calling out explicitly:

1. `AlfredScanner` returns `ConfigBinding`, not `BindingItem`. The surrounding `ConfigFileScanner.item(_:tool:)` adds ownership metadata.
2. The tool identity for reporting and layer selection comes from `ConfigTool.alfred`, not from the scanned plist. Workflow metadata cannot be trusted as an ID.

## Detailed Component Analysis

### Workflow Directory Discovery

The scanner does not assume a single Alfred installation location. Preference sync users commonly move the `Alfred.alfredpreferences` bundle into Dropbox or iCloud, so the resolution strategy is ordered and defensive.

```mermaid
flowchart TD
    Start(["workflowsDirectory"]) --> Candidate1["Read Library/Application Support/Alfred/prefs.json"]
    Candidate1 --> HasCurrent{"prefs.json<br/>has current?"}
    HasCurrent -->|Yes| ExpandTilde["Expand tilde and append<br/>Alfred.alfredpreferences/workflows"]
    HasCurrent -->|No| Candidate2
    ExpandTilde --> Candidate2["Append default support path/workflows"]
    Candidate2 --> Relative["Append ConfigTool.alfred relative search paths"]
    Relative --> ForEach["Test each candidate"]
    ForEach --> IsDirectory{"Is existing<br/>directory?"}
    IsDirectory -->|Yes| Return["Return first valid path"]
    IsDirectory -->|No| TryMore{"More candidates?"}
    TryMore -->|Yes| ForEach
    TryMore -->|No| Missing(["Return nil"])
    Return --> End(["Candidate accepted"])
```

**Diagram sources**
- [AlfredScanner.swift:53-74](file://Kaname/Core/Pure/AlfredScanner.swift#L53-L74)
- [ConfigTool.swift:45-69](file://Kaname/Core/Pure/ConfigTool.swift#L45-L69)

The candidate order is:

1. `prefs.json[current]`, expanded through `expandingTildeInPath`.
2. `~/Library/Application Support/Alfred/Alfred.alfredpreferences/workflows`.
3. Each path from `ConfigTool.alfred.relativeSearchPaths`, resolved against the home directory.

If none resolves to an existing directory, `scan` returns an empty result array rather than logging or throwing. This matters during first launch or in sandboxed environments where Alfred has not written its preferences yet.

**Section sources**
- [AlfredScanner.swift:53-74](file://Kaname/Core/Pure/AlfredScanner.swift#L53-L74)
- [ConfigTool.swift:53-69](file://Kaname/Core/Pure/ConfigTool.swift#L53-L69)

### Plist Enumeration and Filter Logic

The iteration pattern is intentionally flat. For every directory entry, the scanner:

1. Appends `/info.plist`.
2. Guards on `fileExists`.
3. Reads up to `ConfigFileScanner.maxConfigBytes`.
4. Parses into a top-level dictionary.
5. Delegates to `bindings(fromWorkflow:)`.
6. Concatenates results.

Notably, individual malformed `info.plist` files are skipped rather than aborting the whole scan. This makes partial recovery possible when a third-party workflow has corrupted metadata.

The filter sequence for a single workflow dictionary is:

```mermaid
flowchart TD
    Start(["bindings(fromWorkflow)"]) --> IsDict{"Top level<br/>is dictionary?"}
    IsDict -->|No| Drop(["Return empty"])
    IsDict -->|Yes| Disabled{"disabled == true?"}
    Disabled -->|Yes| Drop
    Disabled -->|No| ResolveName["Use name,<br/>then bundleid,<br/>then fallback label"]
    ResolveName --> Objects{"objects present<br/>and array?"}
    Objects -->|No| Drop
    Objects -->|Yes| IterateObjects["Iterate object entries"]
    IterateObjects --> IsHotkey{"type equals<br/>alfred.workflow.trigger.hotkey?"}
    IsHotkey -->|No| NextObject["Continue to next object"]
    IsHotkey -->|Yes| Config{"config present?"}
    Config -->|No| NextObject
    Config -->|Yes| HotstringNonEmpty{"hotstring non-empty?"}
    HotstringNonEmpty -->|No| NextObject
    HotstringNonEmpty -->|Yes| KeyCodeValid{"hotkey integer<br/>in UInt16 range?"}
    KeyCodeValid -->|No| NextObject
    KeyCodeValid -->|Yes| TokenLookup{"KeyMapper.map<br/>successful?"}
    TokenLookup -->|No| NextObject
    TokenLookup -->|Yes| BuildBinding["Emit ConfigBinding"]
    NextObject --> IterateObjects
    BuildBinding --> IterateObjects
    IterateObjects --> Done(["Return collected bindings"])
```

**Diagram sources**
- [AlfredScanner.swift:76-97](file://Kaname/Core/Pure/AlfredScanner.swift#L76-L97)

The five required conditions act as a safety net:

| Condition | Failure consequence | Rationale |
| --- | --- | --- |
| Object is hotkey trigger | Skipped | Only keyboard shortcuts are relevant |
| `hotstring` absent or empty | Skipped | Empty string means no shortcut has been assigned |
| `hotkey` missing or negative | Skipped | Not a valid keycode |
| `hotkey` exceeds `UInt16.max` | Skipped | Virtual key code overflow protection |
| `KeyMapper.token` fails | Skipped | Unknown keycode cannot form a stable chord |

The most consequential of these is the `hotstring` check. An unassigned hotkey trigger still exists in plist form; it merely has zeros for `hotkey` and `hotmod` plus an empty `hotstring`. If the check were removed, Alfred would surface many phantom conflicts matching a bare letter or number.

**Section sources**
- [AlfredScanner.swift:30-97](file://Kaname/Core/Pure/AlfredScanner.swift#L30-L97)

### Field Mapping Into Bindings

The scanner produces only two bound values per binding. There is no `commandKey`, `chord` token object, `menuTitle`, or `sourcePath` field in the current `ConfigBinding` structure. What actually exists is mapped below.

| Source concept | Actual source field | Reconstructed value | Notes |
| --- | --- | --- | --- |
| Modifier set | `hotmod` | `CarbonModifierMask.modifierSet(fromCocoaRawValue:)` | Stored as Cocoa raw modifier bits |
| Physical key | `hotkey` | `KeyMapper.token(forKeyCode:)` | Numeric macOS keycode |
| Assignment signal | `hotstring` | Required, non-empty | Present only when the trigger has a shortcut |
| Display title | `name` → `bundleid` → `"Alfred workflow"` | Passed as `title` | Fallback prevents a blank label |
| Workflow folder | Resolved via `prefs.json[current]` or standard locations | Not captured | The current scanner discards the root path |

Important clarification about the prompt's terminology:

- **`commandKey` is not emitted.** The scanner does not separate modifiers from the keyword. Modifiers and the token are combined into a single chord in one operation.
- **`chord` is rebuilt, not copied.** The string representation such as `⌘C` is discarded; modifiers and keycode are reconstructed into `ModifierSet` + `KeyToken`.
- **`menuTitle` becomes `title`.** This is the workflow's `name` field. If that is absent, `bundleid` is tried, then a generic `"Alfred workflow"` placeholder.
- **`sourcePath` is not recorded.** Unlike some other scanners, the Alfred scanner does not store the folder root in `ConfigBinding` or `BindingItem`. Ownership is expressed by `BindingSource.configFile` plus `ConfigTool.alfred`.

#### Example Plist Trigger and Resulting Binding

The test fixture represents a practical minimal declaration:

| Element | Value | Purpose |
| --- | --- | --- |
| `name` | `Clipboard` | Row label |
| `objects[0].type` | `alfred.workflow.trigger.hotkey` | Trigger category |
| `objects[0].config.hotkey` | `8` | Physical `c` key |
| `objects[0].config.hotmod` | `1048576` | Command-only mask |
| `objects[0].config.hotstring` | `⌘C` | Proof of assignment |

Expected binding:

| Property | Value |
| --- | --- |
| `chord` | Command + `c` |
| `title` | `Clipboard` |
| source | `ConfigFileScanner.item(..., tool: .alfred)` |
| final layer | `globalHotKey` |
| final section | Tool section labeled `Alfred` |

A second example confirms the disabled-workflow filter:

| Element | Value | Result |
| --- | --- | --- |
| `disabled` | `true` | Workflow dropped entirely |
| same trigger as above | — | Zero bindings emitted |

**Section sources**
- [AlfredScanner.swift:76-97](file://Kaname/Core/Pure/AlfredScanner.swift#L76-L97)
- [ConfigScannerTests.swift:195-225](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L195-L225)
- [ConfigTool.swift:36-42](file://Kaname/Core/Pure/ConfigTool.swift#L36-L42)

### Alfred Keywords With Leading Characters Are Not Special-Cased

The objective mentions that leading characters such as `^`, `?`, `!`, and `-` are stripped before chord construction. In the current implementation, nothing performs that stripping. The scanner does not inspect `hotstring` semantically at all; it treats the field purely as a boolean presence check and then discards its contents.

As a result:

| Scenario | Current behavior |
| --- | --- |
| Keyword appears as plain `c` | Normal chord reconstruction |
| Keyword includes a modifier prefix in `hotstring` | Treated as proof of assignment only; string content ignored |
| Alfred uses a prefix character marker | Not examined by the scanner |
| Placeholder argument token appears in `hotstring` | Not expanded; treated only as assignment evidence |

The intended design goal—ignoring Alfred-specific prefixes and argument markers—is best understood as a parsing boundary decision: the scanner trusts that `hotstring` being non-empty implies the user completed an assignable trigger, but it does not attempt to interpret Alfred's keyword grammar.

**Section sources**
- [AlfredScanner.swift:80-92](file://Kaname/Core/Pure/AlfredScanner.swift#L80-L92)

### How `BindingItem` Is Produced

`AlfredScanner` never constructs `BindingItem` itself. The chain completes through the shared adapter, which supplies tool ownership and normalization rules.

```mermaid
classDiagram
    class AlfredScanner {
        +scan(homeDirectory, fileManager) [ConfigBinding]
        +bindings(fromWorkflow) [ConfigBinding]
        -nonEmpty(value) String?
    }

    class ConfigBinding {
        +KeyChord chord
        +String title
    }

    class ConfigFileScanner {
        +bindings(for, homeDirectory) [ConfigBinding]
        +item(binding, tool) BindingItem
    }

    class BindingItem {
        +String id
        +KeyChord chord
        +String title
        +[String] group
        +Bool isEnabled
        +BindingSource source
        +ConfigTool? configTool
        +String usageKey
    }

    class CarbonModifierMask {
        +modifierSet(fromCarbonMask) ModifierSet
        +modifierSet(fromCocoaRawValue) ModifierSet
    }

    class KeyMapper {
        +token(forKeyCode) KeyToken?
    }

    ConfigFileScanner --> AlfredScanner : "calls scan when tool is alfred"
    ConfigFileScanner --> BindingItem : "builds final row"
    AlfredScanner --> ConfigBinding : "produces"
    AlfredScanner --> CarbonModifierMask : "decodes modifier mask"
    AlfredScanner --> KeyMapper : "maps keycode"
```

**Diagram sources**
- [AlfredScanner.swift:18-97](file://Kaname/Core/Pure/AlfredScanner.swift#L18-L97)
- [ConfigFileScanner.swift:8-14](file://Kaname/Core/Pure/ConfigFileScanner.swift#L8-L14)
- [ConfigFileScanner.swift:102-122](file://Kaname/Core/Pure/ConfigFileScanner.swift#L102-L122)
- [BindingItem.swift:15-128](file://Kaname/Core/Pure/BindingItem.swift#L15-L128)

The final `BindingItem` carries a generated `id` and `usageKey`. Both depend on the chord cache key, source tool, title, group path, and AX path when present. Because Alfred rows have no AX path, their identity falls back on the chord, section, source, cleaned title, and empty AX path segment. This design preserves uniqueness even if multiple identical-named workflows register the same chord.

**Section sources**
- [BindingItem.swift:35-128](file://Kaname/Core/Pure/BindingItem.swift#L35-L128)

## Dependency Analysis

The scanner has shallow outward dependencies and strong inward coupling through well-defined value types.

```mermaid
graph LR
    ConfigFile["ConfigFileScanner"]
    ConfigTool["ConfigTool"]
    Alfred["AlfredScanner"]
    Plist["info.plist / prefs.json"]
    FileMgr["FileManager"]
    Tokens["KeyMapper"]
    Modifiers["CarbonModifierMask"]
    Chord["KeyChord"]
    Item["BindingItem"]

    ConfigTool --> Alfred
    Plist --> Alfred
    FileMgr --> Alfred
    ConfigFile --> ConfigTool
    ConfigFile --> Alfred
    Alfred --> Tokens
    Alfred --> Modifiers
    Alfred --> Chord
    ConfigFile --> Item
    Alfred --> Item
```

**Diagram sources**
- [ConfigFileScanner.swift:1-226](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L226)
- [AlfredScanner.swift:1-97](file://Kaname/Core/Pure/AlfredScanner.swift#L1-L97)

### Coupling Summary

| Dependency | Direction | Risk |
| --- | --- | --- |
| `ConfigFileScanner` | Calls `scan` | Central dispatch; adding a new scanner requires changing neither Alfred's code nor its callers |
| `ConfigTool` | Uses `relativeSearchPaths` and `layer` | Very low; two small value lookups |
| `KeyMapper` | Maps numeric keycode | Stable table lookup |
| `CarbonModifierMask` | Decodes modifier bits | Bit positions are frozen Cocoa constants |
| `KeyChord` | Creates combo chord | Immutable value type |
| `BindingItem` | Consumes binding | Through adapter, not direct import |

There is no circular dependency. The only directionality is: config-file pipeline → scanner → value-type utilities.

**Section sources**
- [ConfigFileScanner.swift:64-122](file://Kaname/Core/Pure/ConfigFileScanner.swift#L64-L122)
- [AlfredScanner.swift:1-97](file://Kaname/Core/Pure/AlfredScanner.swift#L1-L97)

## Performance Considerations

The scanner is designed around bounded work. Several explicit safeguards matter for large Alfred libraries.

| Limit | Value | Protection |
| --- | --- | --- |
| Maximum config file bytes | 50 MiB | Prevents allocating memory for corrupted or symlinked files |
| Plist parsing | One dictionary per workflow | Discarded after binding extraction |
| Loop cost | Proportional to number of workflow directories | No recursion into workflow internals |
| Directory traversal | Single breadth-first listing | Does not recurse into nested folders |
| Dictionary lookup | Exact field matches | Short-circuits early |
| Memory retention | Minimal temporary state | Workflows are processed sequentially |

The dominant scaling factor is the number of workflow folders rather than their internal complexity. Alfred workflows can contain arbitrary script assets, but the scanner deliberately inspects only `info.plist`. This intentional limitation improves performance and keeps external scripting language parsers out of scope.

One subtle efficiency detail: workflow enumeration and plist decoding are wrapped in `try?` and guard patterns so a single unreadable workflow cannot block later workflows. The returned binding array may therefore be smaller than the total number of workflow folders, which is acceptable because unreadable entries carry no recoverable metadata.

**Section sources**
- [ConfigFileScanner.swift:70-110](file://Kaname/Core/Pure/ConfigFileScanner.swift#L70-L110)
- [AlfredScanner.swift:28-52](file://Kaname/Core/Pure/AlfredScanner.swift#L28-L52)

## Troubleshooting Guide

### Alfred Scanning Returns Nothing

Check the discovery order:

1. Whether `prefs.json[current]` expands to a usable directory.
2. Whether the default `Library/Application Support/Alfred` path exists.
3. Whether any `ConfigTool.alfred.relativeSearchPaths` entry matches a mounted preference location.

If Alfred is not running or has never assigned a hotkey, `prefs.json` may still exist but lack `current`. That case degrades gracefully into checking the standard locations.

**Section sources**
- [AlfredScanner.swift:53-74](file://Kaname/Core/Pure/AlfredScanner.swift#L53-L74)

### A Visible Alfred Trigger Is Missing

The most common cause is an unassigned trigger. Alfred keeps the trigger definition even before a shortcut is chosen, storing zeros for `hotkey` and `hotmod` and an empty `hotstring`. The scanner skips this deliberately. Another possibility is that the workflow has `disabled` set to `true`, in which case the entire workflow is ignored regardless of its triggers.

| Symptom | Likely cause | Verification |
| --- | --- | --- |
| Row missing despite configured shortcut | `hotstring` empty | Check workflow trigger's hotstring field |
| Row missing despite visible config | Workflow `disabled == true` | Confirm the workflow toggle state in Alfred |
| Row shows wrong modifier | Corrupted or unusual `hotmod` value | Verify modifier bitmask corresponds to expected combination |
| Row shows wrong key | Unsupported virtual keycode | Confirm `hotkey` maps through `KeyMapper` |

**Section sources**
- [AlfredScanner.swift:76-97](file://Kanime/Core/Pure/AlfredScanner.swift#L76-L97)
- [ConfigScannerTests.swift:195-225](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L195-L225)

### Known Behavior Differences from Objective Description

The following differences should be documented clearly because they affect interpretation of Alfred output.

| Claim in objective | Actual implementation | Practical effect |
| --- | --- | --- |
| `commandKey` is extracted | Modifiers are merged into `ModifierSet`; no separate command-key property | Use the chord's modifiers instead of a standalone command token |
| Leading Alfred keyword characters are stripped | `hotstring` is only checked for presence | The visual keyword spelling does not influence matching |
| `arg` placeholders are expanded | Plist expansion is not performed | Argument placeholders remain invisible unless present in raw metadata |
| `menuTitle` is recorded | Replaced by `title` in `ConfigBinding` | Row labels come from workflow name, not menu path |
| `sourcePath` records workflow root | Not persisted | Folder ownership is implicit in `ConfigTool.alfred` |

These are mostly naming and precision issues rather than bugs. They matter mainly when writing tests, logs, migration scripts, or integrations that expect a richer descriptor record.

**Section sources**
- [AlfredScanner.swift:76-97](file://Kaname/Core/Pure/AlfredScanner.swift#L76-L97)
- [ConfigFileScanner.swift:8-14](file://Kaname/Core/Pure/ConfigFileScanner.swift#L8-L14)

### Limitations Worth Understanding

Three limitations shape what Alfred scanning can reliably report.

#### Dynamic Scripts Inside Workflows Are Not Introspected

A workflow may run AppleScript, Bash, Python, JavaScript, or another executable based on its `actions` configuration. The scanner does not open workflow action scripts, analyze shell arguments, read dynamic variable interpolation, or execute anything. It stops at the plist metadata describing triggers.

Consequences:

- A dynamic script that reacts to clipboard changes, selected text, or application focus does not create additional bindings.
- A workflow exposing dozens actions through one hotkey appears as a single row.
- Script variables are not flattened into chord names.
- Changing a script filename does not change the observed binding.

This is a deliberate trade-off: introspecting arbitrary user scripts would introduce execution risk and broad filesystem access far beyond the narrow task of discovering registered keystrokes.

#### Workflow Identifiers Change When Workflows Are Reinstalled

Kaname uses `BindingSource.configFile` plus `ConfigTool.alfred` as the ownership anchor, not Alfred's internal workflow identifier. Even if a workflow's bundle identifier or name changed across reinstall, its chord remains associated with the Alfred tool section rather than a persistent workspace identity.

Practical effects:

- Renaming a workflow updates its displayed title.
- Reinstalling a workflow does not need special reconciliation code.
- Cross-install conflict detection relies on chords, not bundle IDs.
- Usage statistics aggregate by chord rather than by Alfred workspace UUID.

#### Third-Party Workflows Omit Trigger Metadata

Some workflow authors ship metadata that is incomplete. Possible omissions include:

- Missing `name`, falling back to `bundleid`.
- Missing `objects` entirely.
- `type` strings with different casing or typos.
- `hotkey` outside the supported `UInt16` range.
- `hotstring` left empty even when a developer believes a shortcut is set.

In every documented failure mode, the current implementation chooses omission over crash. This keeps the broader Alfred scan usable even when one workflow is malformed.

**Section sources**
- [AlfredScanner.swift:76-97](file://Kaname/Core/Pure/AlfredScanner.swift#L76-L97)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [BindingItem.swift:15-128](file://Kaname/Core/Pure/BindingItem.swift#L15-L128)

## Conclusion

The Alfred scanner is a focused, defensively typed component of Kaname's third-party-scanning subsystem. Its responsibilities are tightly scoped: locate Alfred's workflow directory, parse `info.plist` dictionaries, filter enabled hotkey triggers, and emit `ConfigBinding` records.

The most important operational facts are:

1. Alfred workflows live under the resolved `workflows` directory derived from `prefs.json[current]`, a standard support path, or `ConfigTool.alfred.relativeSearchPaths`.
2. Only triggers whose `type` equals `alfred.workflow.trigger.hotkey` and whose `hotstring` is non-empty produce bindings.
3. Modifiers come from `hotmod` as a Cocoa modifier mask; the key comes from `hotkey` through `KeyMapper`.
4. The resulting chord is a `ModifierSet` plus a `KeyToken`, not a copy of the original Alfred keyword string.
5. The workflow name becomes the display title; there is no separate `commandKey`, `menuTitle`, or `sourcePath` field.
6. Dynamic scripts and Alfred keyword prefixes are not interpreted.
7. Reinstallation changes do not require ID reconciliation because ownership comes from `ConfigTool.alfred`.
8. Malformed or incomplete workflows fail gracefully rather than blocking other workflows.

For teams extending Kaname's Alfred support, the recommended approach is to add new parsing rules through the existing `ConfigBinding` channel and rely on the shared adapter for ownership metadata, rather than threading filesystem or bundle information through the core binding model.

[No sources needed since this section summarizes without analyzing specific files]