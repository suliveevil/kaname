# Karabiner Scanner

<cite>
**Referenced Files in This Document**
- [KarabinerScanner.swift](file://Kaname/Core/Pure/KarabinerScanner.swift)
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)
- [ConfigTool.swift](file://Kaname/Core/Pure/ConfigTool.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
- [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift)
- [KarabinerBridge.swift](file://Kaname/Core/Services/KarabinerBridge.swift)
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
The Karabiner scanner converts Karabiner-Elements configuration into Kaname's internal shortcut representation. Its responsibilities are narrow and deliberately strict:

- Locate the active `~/.config/karabiner/karabiner.json`.
- Parse its `profiles > complex_modifications > rules > manipulators` tree.
- Treat only **complex modifications** with a mandatory modifier as shortcuts.
- Translate Karabiner key names and modifiers to Kaname's chord model.
- Produce one `ConfigBinding` per accepted rule, which becomes a row owned by the `Karabiner-Elements` config source.

It does not scan versioned profile backups, `simple_modifications`, virtual-modifier definitions, or device keyboard mappings. Those parts of Karabiner's file either remap keys without forming user-pressed chords or are ignored on purpose by the current implementation.

## Project Structure
The Karabiner path touches four files plus one shared contract:

| Role | File | Responsibility |
|---|---|---|
| Scanner entry point | [`KarabinerScanner.swift`](file://Kaname/Core/Pure/KarabinerScanner.swift) | Locates the file, parses profiles and rules, emits bindings. |
| Shared scanning utilities | [`ConfigFileScanner.swift`](file://Kaname/Core/Pure/ConfigFileScanner.swift) | File discovery, JSON decoding, property list helpers, common token tables. |
| Source identity | [`ConfigTool.swift`](file://Kaname/Core/Pure/ConfigTool.swift) | Declares the Karabiner tool and its home-relative search path. |
| Row contract | [`BindingItem.swift`](file://Kaname/Core/Pure/BindingItem.swift) | The final row shown in Kaname; carries chord, title, group, and source metadata. |
| Chord model | [`KeyChord.swift`](file://Kaname/Core/Pure/KeyChord.swift) | `ModifierSet`, `KeyToken`, `KeyStep`, ordering, and equality used by every scanner. |
| Optional integration | [`KarabinerBridge.swift`](file://Kaname/Core/Services/KarabinerBridge.swift) | Synchronizes the panel signal with Karabiner when installed; unrelated to scanning. |

```mermaid
graph TB
    ConfigTool["ConfigTool<br/>karabiner path"] --> ConfigFileScanner["ConfigFileScanner<br/>find + read + JSON decode"]
    ConfigFileScanner --> KarabinerScanner["KarabinerScanner<br/>profiles → rules → manipulators"]
    KarabinerScanner --> KeyChord["KeyChord<br/>ModifierSet + KeyToken"]
    KarabinerScanner --> BindingItem["BindingItem<br/>row contract"]
    ConfigFileScanner --> BindingItem
```

**Diagram sources**
- [ConfigTool.swift:51-62](file://Kaname/Core/Pure/ConfigTool.swift#L51-L62)
- [ConfigFileScanner.swift:71-74](file://Kaname/Core/Pure/ConfigFileScanner.swift#L71-L74)
- [KarabinerScanner.swift:12-47](file://Kaname/Core/Pure/KarabinerScanner.swift#L12-L47)
- [BindingItem.swift:17-70](file://Kaname/Core/Pure/BindingItem.swift#L17-L70)
- [KeyChord.swift:6-67](file://Kaname/Core/Pure/KeyChord.swift#L6-L67)

**Section sources**
- [KarabinerScanner.swift:1-107](file://Kaname/Core/Pure/KarabinerScanner.swift#L1-L107)
- [ConfigFileScanner.swift:1-80](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L80)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)

## Core Components

### KarabinerScanner
`KarabinerScanner` is a nonisolated value-oriented utility. It exposes:

- `scan(homeDirectory:fileManager:)` — resolves the first existing Karabiner profile path, reads it, and delegates parsing.
- `bindings(fromJSON:)` — walks profiles, selects the active profile, then converts each valid manipulator into a `ConfigBinding`.
- `mandatoryModifiers(in:)` — extracts modifier names from `from.modifiers.mandatory`. An empty result means the rule is a bare-key remap and must be skipped.
- `modifiers(forKarabinerModifier:)` — maps Karabiner modifier strings such as `left_shift` or `right_command` to `ModifierSet` values.
- `token(forKarabinerKey:)` — normalizes Karabiner key names to Kaname tokens via an explicit mapping plus fallback character resolution.
- `title(for:fallback:)` — produces a readable row label even when the rule lacks a description.

Only rules whose `from.key_code` can become a `KeyToken` **and** whose mandatory modifier set is nonempty participate in conflict classification.

**Section sources**
- [KarabinerScanner.swift:12-107](file://Kaname/Core/Pure/KarabinerScanner.swift#L12-L107)

### ConfigFileScanner
`ConfigFileScanner` owns:

- Per-tool dispatch, including `.karabiner`.
- `firstExistingPath(candidates:homeDirectory:fileManager:)`, which tests candidates against the user's home directory.
- `readData(atPath:limit:fileManager:)`, which refuses oversized files before allocating them.
- `jsonObject(from:)` and `propertyList(from:)`, the JSON and property-list decoders used across scanners.

This is where the Karabiner path is located and where the JSON payload becomes `[String: Any]` for the scanner to inspect.

**Section sources**
- [ConfigFileScanner.swift:66-96](file://Kaname/Core/Pure/ConfigFileScanner.swift#L66-L96)
- [ConfigFileScanner.swift:131-172](file://Kaname/Core/Pure/ConfigFileScanner.swift#L131-L172)

### ConfigTool
`ConfigTool.karabiner` defines:

- Display name: `Karabiner-Elements`.
- Hook layer: `.driver`, meaning Karabiner binds at the lowest level of the event stack.
- Relative search paths: `[".config/karabiner/karabiner.json"]`.

That last value is the only profile location scanned by the Karabiner path. No additional `confirms/` directories or versioned subpaths are searched by the scanner itself.

**Section sources**
- [ConfigTool.swift:12-24](file://Kaname/Core/Pure/ConfigTool.swift#L12-L24)
- [ConfigTool.swift:51-62](file://Kaname/Core/Pure/ConfigTool.swift#L51-L62)

### BindingItem
A raw `ConfigBinding` contains only `chord` and `title`, keeping scanners free from ID generation and display normalization. `ConfigFileScanner.item(_:tool:)` wraps it in a `BindingItem` that belongs to a config source. For Karabiner rows:

| Contract field | Karabiner origin | Notes |
|---|---|---|
| `id` | Tool, chord, group, title, AX path | Prefixes with the tool ID so identical chords from different tools do not merge. |
| `chord` | Mandatory modifiers + `to_if_alone` token | `from.key_code` becomes the key step. |
| `title` | Rule `description`; otherwise manipulator-level `description`; otherwise `"Karabiner rule"` | Does not derive `menuTitle` or `sourcePath` here. |
| `group` | `Karabiner-Elements` | Tool name is the visible category heading. |
| `source` | `.configFile` | Distinguishes config-source rows from menu-bar and system rows. |
| `appBundleID` | None | Config rules have no owning app bundle. |
| `configTool` | `.karabiner` | Determines layer, grouping, id prefix, and usage namespace. |
| `isEnabled` | Always `true` | The active profile is selected during scanning; enable state is not carried by individual items. |
| `usageKey` | Chord cache key plus owner | Keeps Karabiner statistics independent of apps. |

**Section sources**
- [ConfigFileScanner.swift:12-26](file://Kaname/Core/Pure/ConfigFileScanner.swift#L12-L26)
- [ConfigFileScanner.swift:98-122](file://Kaname/Core/Pure/ConfigFileScanner.swift#L98-L122)
- [BindingItem.swift:17-128](file://Kaname/Core/Pure/BindingItem.swift#L17-L128)

### KeyChord
Modifier sets use macOS convention order: Control, Option, Shift, Command. This makes both comparison and rendering stable regardless of how Karabiner listed them. Single-character tokens fall through to shared ANSI mappings; named keys use an explicit table. A `KeyStep` records modifiers plus an optional completing key, allowing the same type to represent partial modifier-only prefixes too.

**Section sources**
- [KeyChord.swift:6-67](file://Kaname/Core/Pure/KeyChord.swift#L6-L67)
- [KeyChord.swift:134-200](file://Kaname/Core/Pure/KeyChord.swift#L134-L200)

## Architecture Overview
The Karabiner scan flows from a home-directory-relative candidate list through generic file access into a pure parser. The bridge is separate: it writes a variable back to Karabiner only when the executable exists, and its missing binary does not fail scanning.

```mermaid
sequenceDiagram
    participant Caller as "ConfigFileScanner"
    participant Finder as "ConfigFileScanner.firstExistingPath"
    participant File as "FileManager"
    participant Parser as "KarabinerScanner.bindings"
    participant Model as "KeyChord"
    participant Row as "BindingItem"

    Caller->>Finder: Find "~/.config/karabiner/karabiner.json"
    Finder->>File: fileExists(path)
    File-->>Finder: true or false
    Finder-->>Caller: first existing path or nil
    alt path available
        Caller->>Caller: readData(atPath:)
        Caller->>Parser: jsonObject(data)
        Parser->>Parser: select selected profile
        Parser->>Model: build ModifierSet + KeyToken
        Parser->>Row: create ConfigBinding
        Parser-->>Caller: binding array
    else missing file
        Caller-->>Caller: return empty array
    end
```

**Diagram sources**
- [ConfigFileScanner.swift:131-172](file://Kaname/Core/Pure/ConfigFileScanner.swift#L131-L172)
- [KarabinerScanner.swift:18-47](file://Kaname/Core/Pure/KarabinerScanner.swift#L18-L47)

### What is and isn't scanned
| Karabiner concept | Scanned? | Reason |
|---|---|---|
| `profiles[].selected[]...` | Yes | Selects one profile, falling back to the first profile when none is marked. |
| `complex_modifications.rules.manipulators` | Yes | The sole shortcut surface. |
| `simple_modifications` | No | These remap one key to another without a user-pressed chord. |
| `virtual_modifiers` | No | Virtual modifier definitions are not shortcut entries. |
| `profiles[].devices[].keyboards` | No | Device mapping data is not transformed by this scanner. |
| `confirms/` versioned backup profiles | No | Only the single canonical `karabiner.json` under `~/.config/karabiner/` is searched. |
| Disabled devices or disabled profiles | Partially | Only the selected profile participates; individual device toggles inside the chosen profile are not explicitly filtered. |

## Detailed Component Analysis

### Profile selection and rule traversal
Profile selection prefers `profiles[i]["selected"] == true`. When hand-editing removes that flag entirely, the scanner falls back to `profiles.first`, rather than returning nothing. Every rule must contain `manipulators`, and every manipulator must provide `from.key_code` resolvable by `token(forKarabinerKey:)`. Rules failing these checks are silently skipped.

```mermaid
flowchart TD
    Start(["Start bindings"]) --> Profiles{"profiles present?"}
    Profiles -->|No| Empty(["Return []"])
    Profiles -->|Yes| Selected["Pick selected profile or first"]
    Selected --> Complex{"Has complex_modifications"}
    Complex -->|No| Empty
    Complex --> Rules{"Has rules and manipulators?"}
    Rules -->|No| Empty
    Rules --> EachRule["Visit each manipulator"]
    EachRule --> FromKey{"Has from.key_code?"}
    FromKey -->|No| NextRule["Skip manipulator"]
    FromKey -->|Yes| Token["Resolve token"]
    Token --> Unknown{"Named or single character?"}
    Unknown -->|No| NextRule
    Unknown -->|Yes| Modifiers{"Mandatory modifiers exist?"}
    Modifiers -->|No| NextRule
    Modifiers -->|Yes| Emit["Append ConfigBinding"]
    Emit --> More{"More manipulators?"}
    More -->|Yes| EachRule
    More -->|No| Result(["Return bindings"])
    NextRule --> More
```

**Diagram sources**
- [KarabinerScanner.swift:24-47](file://Kaname/Core/Pure/KarabinerScanner.swift#L24-L47)
- [KarabinerScanner.swift:49-97](file://Kaname/Core/Pure/KarabinerScanner.swift#L49-L97)

### Modifier translation
Karabiner stores modifiers independently of the key step. Both `command` and its side variants collapse to `.command`; similarly for shift, option, and control. Unrecognized modifier names contribute nothing instead of raising an error. This means the caller sees exactly the modifiers the parser understands; there is no hidden “unknown” flag, but also no failure. If the only information a profile carries is an unknown modifier prefix, the mandatory set may shrink or become empty, causing the rule to be treated as incomplete or rejected as a bare-key remap.

```mermaid
flowchart LR
    Raw["Karabiner modifier name"] --> Switch{"Known modifier?"}
    Switch -->|"command / left_command / right_command"| Cmd["ModifierSet.command"]
    Switch -->|"shift / left_shift / right_shift"| Shift["ModifierSet.shift"]
    Switch -->|"option / left_option / right_option"| Opt["ModifierSet.option"]
    Switch -->|"control / left_control / right_control"| Ctrl["ModifierSet.control"]
    Switch -->|"anything else"| None["No modifiers contributed"]
    Cmd --> Merge["Union into ModifierSet"]
    Shift --> Merge
    Opt --> Merge
    Ctrl --> Merge
    None --> Merge
```

**Diagram sources**
- [KarabinerScanner.swift:73-85](file://Kaname/Core/Pure/KarabinerScanner.swift#L73-L85)
- [KeyChord.swift:6-67](file://Kaname/Core/Pure/KeyChord.swift#L6-L67)

### Key translation
Karabiner's underscored identifiers are normalized through two stages. A lookup table covers common cases such as `return_or_enter`, arrows, `escape`, bracket keys, and punctuation. Fallback handling accepts a single lowercase ASCII character when no named table match exists. Function key naming is centralized in `ConfigFileScanner.functionKeyNames`, merged with Karabiner's own named map.

| Karabiner spelling | Kaname token |
|---|---|
| `return_or_enter` | `return` |
| `delete_or_backspace` | `delete` |
| `delete_forward` | `fdelete` |
| `grave_accent_and_tilde` | `` ` `` |
| `left_arrow` / `right_arrow` / `down_arrow` / `up_arrow` | `left` / `right` / `down` / `up` |
| `page_up` / `page_down` | `pageup` / `pagedown` |
| `open_bracket` / `close_bracket` | `[` / `]` |
| Backslash, semicolon, quote, comma, period, slash | Their own characters |
| Single character like `t` | Lowercase letter token |
| Function keys such as `f5` | `f5` |

Any other multi-character Karabiner name without a table entry fails to resolve, and that manipulator is skipped rather than emitting a malformed chord.

**Section sources**
- [KarabinerScanner.swift:87-107](file://Kaname/Core/Pure/KarabinerScanner.swift#L87-L107)
- [ConfigFileScanner.swift:42-56](file://Kaname/Core/Pure/ConfigFileScanner.swift#L42-L56)

### Example input and resulting bindings
The test suite demonstrates a minimal accepted case: one selected profile with one manipulator bound to `command + t`. The expected output is a single `ConfigBinding` carrying:

- Chord: command, shift, or whichever mandatory modifier set the fixture supplies, combined with a `KeyToken("t")`.
- Title: the rule's `description`.
- Group: `["Karabiner-Elements"]`.
- Source: `.configFile`.
- ID and usage key: prefixed by `karabiner` so duplicates do not merge with other tools.

The corresponding fixture lives under the Karabiner test section, and the assertions confirm binding count, composed chord, and row title.

**Section sources**
- [ConfigScannerTests.swift:24-47](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L24-L47)
- [ConfigScannerTests.swift:48-60](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L48-L60)
- [ConfigScannerTests.swift:296-314](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L296-L314)

### Field mapping caveats
The documentation objective refers to several fields by their presentation-layer names, but the implementation uses slightly different contract names. Readers should align terminology carefully.

| Objective term | Implemented field | Mapping behavior |
|---|---|---|
| `commandKey` | `chord.steps[0].key` | The completed non-modifier step comes from `from.key_code` through `token(forKarabinerKey:)`. Modifiers live on `steps[0].modifiers`. |
| `chord` | `chord` | Built from `mandatory modifiers ∪ key token`. Unresolved modifier names add nothing. |
| `menuTitle` | `title` | Takes the rule description, then the manipulator description, then `"Karabiner rule"`. Not the device label or `to` payload. |
| `sourcePath` | `item.id` and `group` | The group is `["Karabiner-Elements"]`; the stable owner prefix is `karabiner`. Neither field points to `karabiner.json`. |

For `commandKey`, `chord`, and `menuTitle`, the actual implementation holds all three values on the parsed `ConfigBinding` and later on the wrapped `BindingItem`:

- `commandKey` corresponds to the `KeyToken` produced from `from.key_code`.
- `chord` is the composed `KeyChord` of mandatory modifiers and that token.
- `menuTitle` is `BindingItem.title`, filled from rule descriptions with a hard-coded fallback.
- `sourcePath` has no dedicated property in `ConfigBinding`; its logical equivalent is the config-tool identity plus file location handled externally by `ConfigTool.relativeSearchPaths` and `ConfigFileScanner` file access.

If a downstream caller needs `sourcePath`, it must be derived from `BindingItem.configTool?.rawValue`, `BindingItem.group`, or the originating profile file path — not from any property already exposed by the binding structs.

**Section sources**
- [KarabinerScanner.swift:35-46](file://Kaname/Core/Pure/KarabinerScanner.swift#L35-L46)
- [KarabinerScanner.swift:61-71](file://Kaname/Core/Pure/KarabinerScanner.swift#L61-L71)
- [ConfigFileScanner.swift:98-122](file://Kaname/Core/Pure/ConfigFileScanner.swift#L98-L122)
- [BindingItem.swift:33-52](file://Kaname/Core/Pure/BindingItem.swift#L33-L52)

## Dependency Analysis
Scanning depends on shared infrastructure, but the Karabiner module remains mostly pure: it imports Foundation, references `ConfigTool`, `ConfigFileScanner`, `KeyChord`, and `BindingItem`. There is no I/O or UI work inside the scanner beyond what those collaborators expose.

```mermaid
classDiagram
    class ConfigTool {
        +displayName : String
        +layer : ShortcutLayer
        +relativeSearchPaths : String[]
    }

    class ConfigFileScanner {
        +bindings(for:tool:homeDirectory:)
        +firstExistingPath(...)
        +readData(atPath:limit:fileManager:)
        +jsonObject(from:)
        +propertyList(from:)
    }

    class KarabinerScanner {
        +scan(homeDirectory:fileManager:)
        +bindings(fromJSON:)
        -mandatoryModifiers(in:)
        +modifiers(forKarabinerModifier:)
        +token(forKarabinerKey:)
    }

    class KeyChord {
        +ModifierSet
        +KeyToken
        +KeyStep
    }

    class BindingItem {
        +chord : KeyChord
        +title : String
        +group : String[]
        +source : BindingSource
        +configTool : ConfigTool?
    }

    KarabinerScanner --> ConfigFileScanner : "finds and decodes JSON"
    KarabinerScanner --> ConfigTool : "search paths"
    KarabinerScanner --> KeyChord : "creates chords"
    KarabinerScanner --> BindingItem : "consumes row contract"
```

**Diagram sources**
- [ConfigTool.swift:12-62](file://Kaname/Core/Pure/ConfigTool.swift#L12-L62)
- [ConfigFileScanner.swift:66-172](file://Kaname/Core/Pure/ConfigFileScanner.swift#L66-L172)
- [KarabinerScanner.swift:12-107](file://Kaname/Core/Pure/KarabinerScanner.swift#L12-L107)
- [KeyChord.swift:6-200](file://Kaname/Core/Pure/KeyChord.swift#L6-L200)
- [BindingItem.swift:17-128](file://Kaname/Core/Pure/BindingItem.swift#L17-L128)

**Section sources**
- [KarabinerScanner.swift:1-13](file://Kaname/Core/Pure/KarabinerScanner.swift#L1-L13)
- [ConfigFileScanner.swift:1-26](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L26)

## Performance Considerations
- **Single profile.** Only one profile contributes bindings, so complexity grows linearly with the number of rules and manipulators inside that profile.
- **Hard memory guard.** Configuration data larger than 50 MB is refused before allocation, protecting against corrupted or symlinked inputs.
- **Fast decoder fallback.** JSON decoding is attempted once; failures produce an empty result rather than repeated retries.
- **Bridge timeout.** Karabiner-related CLI calls outside the scanner are bounded at 0.8 seconds and never block the UI thread.
- **Unbounded wait prevented.** The bridge terminates a wedged child process instead of waiting indefinitely, protecting flushes behind it.

**Section sources**
- [ConfigFileScanner.swift:37-39](file://Kaname/Core/Pure/ConfigFileScanner.swift#L37-L39)
- [ConfigFileScanner.swift:131-145](file://Kaname/Core/Pure/ConfigFileScanner.swift#L131-L145)
- [KarabinerBridge.swift:31-35](file://Kaname/Core/Services/KarabinerBridge.swift#L31-L35)
- [KarabinerBridge.swift:42-62](file://Kaname/Core/Services/KarabinerBridge.swift#L42-L62)

## Troubleshooting Guide

| Symptom | Likely cause | Where to look |
|---|---|---|
| No Karabiner rows at all | `karabiner.json` absent, JSON unreadable, or profile has no valid manipulators | File discovery and `bindings(fromJSON:)` return `[]`. |
| `Caps Lock` → `Escape` appears as a shortcut conflict | Would appear only if `simple_modifications` were scanned; current behavior intentionally skips it because it has no mandatory modifier chain. | Skipped by `mandatoryModifiers(in:)`. |
| Rule with only `command` fires everywhere as a bare key | Correct: an explicit modifier array containing only a key, with no mandatory list, yields an empty modifier set and is rejected. | See the bare-key remap test. |
| Named key such as `grave_accent_and_tilde` disappears | Not yet present in `namedKeyMap` or function-key table; fallthrough requires exactly one character. | `token(forKarabinerKey:)`. |
| Unknown modifier name silently drops the rule | `modifiers(forKarabinerModifier:)` returns an empty set for unrecognized names; the rule may become a bare-key remap. | Modifier switch statement. |
| Versioned `confirms/` profile is ignored | The search path is `~/.config/karabiner/karabiner.json`; versioned profiles are not enumerated by this scanner. | `ConfigTool.relativeSearchPaths`. |
| Panel signal is not synchronized | Karabiner CLI missing, execution failed, or timed out. Scanning itself is unaffected. | `KarabinerBridge.isAvailable`, `write(_:)`. |

**Section sources**
- [KarabinerScanner.swift:49-97](file://Kaname/Core/Pure/KarabinerScanner.swift#L49-L97)
- [ConfigScannerTests.swift:48-60](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L48-L60)
- [ConfigTool.swift:51-62](file://Kaname/Core/Pure/ConfigTool.swift#L51-L62)
- [KarabinerBridge.swift:67-80](file://Kaname/Core/Services/KarabinerBridge.swift#L67-L80)
- [KarabinerBridge.swift:107-160](file://Kaname/Core/Services/KarabinerBridge.swift#L107-L160)

## Conclusion
The Karabiner scanner is a focused importer for `complex_modifications` shortcuts. It reads one home-relative profile path, translates Karabiner-specific names into Kaname's chord model, and emits one conservative `ConfigBinding` per manipulator that actually represents a user-pressed combination. Shortcuts lacking mandatory modifiers are excluded, unknown modifiers simply do not contribute, and unsupported Karabiner structures — `simple_modifications`, virtual modifiers, device keyboards, and versioned `confirms/` profiles — are not part of the emitted bindings. Downstream code that needs display labels, source paths, or per-command ownership should rely on `BindingItem.title`, `BindingItem.configTool`, and `BindingItem.source`, rather than assuming fields named `commandKey`, `menuTitle`, or `sourcePath` exist directly in the binding structs.