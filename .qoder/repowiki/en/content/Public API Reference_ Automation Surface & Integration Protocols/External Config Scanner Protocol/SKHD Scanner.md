# SKHD Scanner

<cite>
**Referenced Files in This Document**
- [SkhdScanner.swift](file://Kaname/Core/Pure/SkhdScanner.swift)
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)
- [ConfigTool.swift](file://Kaname/Core/Pure/ConfigTool.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
- [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift)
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

The SKHD scanner is a pure parser that reads `skhd`'s configuration file and converts each shortcut definition into a Kaname `BindingItem`. It exists so that Kaname can report which global shortcuts are already claimed by skhd — a tool that hooks the keyboard below an app's menu bar and can swallow key presses before any application ever sees them. Without scanning the config file, Kaname could only say "two things want ⌘⇧4", never "`⌘⇧4` will never reach Safari".

The scanner is deliberately split into two layers: a text-only parsing function that takes a plain string and returns a list of parsed bindings, and a scanning function that locates the file on disk and hands the contents to the parser. That split is what makes the parsers testable against a fixture instead of requiring a real user home directory.

## Project Structure

The SKHD scanner lives inside the `Core/Pure` directory, which groups value-oriented, side-effect-free code together with other config scanners (Karabiner, Keyboard Maestro, Hammerspoon, Alfred). The relevant pieces are:

| File | Responsibility |
| --- | --- |
| [SkhdScanner.swift](file://Kaname/Core/Pure/SkhdScanner.swift) | Parses one `.skhdrc` text document into `ConfigBinding` values |
| [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift) | Shared file discovery, reading, and `ConfigBinding` → `BindingItem` conversion |
| [ConfigTool.swift](file://Kaname/Core/Pure/ConfigTool.swift) | Declares the `skhd` tool, its display name, search paths, and hook layer |
| [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift) | The final binding model consumed by the rest of the app |
| [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift) | Modifiers, keys, chords, and ordering used to represent shortcuts |
| [ConfigScannerTests.swift](file://Tests/KanameCoreTests/ConfigScannerTests.swift) | Tests driving expected scanner behaviour |

```mermaid
graph TB
    subgraph "File Discovery"
        CT["ConfigTool.skhd<br/>relativeSearchPaths"]
        FS["ConfigFileScanner.scanTextConfig"]
    end

    subgraph "Parsing"
        SS["SkhdScanner.bindings(from:)"]
        MOD["SkhdScanner.modifiers(from:)"]
        TOK["SkhdScanner.token(forSkhdKey:)"]
    end

    subgraph "Models"
        CB["ConfigBinding"]
        BI["BindingItem"]
        KC["KeyChord / ModifierSet / KeyToken"]
    end

    CT --> FS
    FS --> SS
    SS --> MOD
    SS --> TOK
    SS --> CB
    CB --> BI
    CB --> KC
```

**Diagram sources**
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [SkhdScanner.swift:1-87](file://Kaname/Core/Pure/SkhdScanner.swift#L1-L87)

**Section sources**
- [SkhdScanner.swift:1-87](file://Kaname/Core/Pure/SkhdScanner.swift#L1-L87)
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)

## Core Components

### SkhdScanner

`SkhdScanner` is a nonisolated enum containing two static entry points:

- `scan(homeDirectory:fileManager:)` — calls `ConfigFileScanner.scanTextConfig` with skhd's candidate search paths, the user's home directory, and the inline `bindings(from:)` parser.
- `bindings(from:)` — the pure parser described in detail below.

Because both the scanner and the shared infrastructure are `nonisolated`, they run without MainActor isolation and can be exercised from tests or background work without coordination.

### ConfigBinding

A `ConfigBinding` is a minimal intermediate value produced by every config scanner. It carries only a `chord` and a `title`, deliberately keeping id, usage-key and localisation rules out of scope so a parser test can assert on a chord and label without building a full model first.

### BindingItem

Once a `ConfigBinding` is produced, `ConfigFileScanner.item(_:tool:)` wraps it into a `BindingItem`. For config-file sources this sets:

- `source = .configFile`
- `group = [tool.displayName]` — the group heading shown in the panel tells the user where the row came from; config bindings have no menu path.
- `appBundleID = nil`
- `configTool` is set so the item knows which third-party tool it belongs to, including its hook layer and display name.

**Section sources**
- [SkhdScanner.swift:1-87](file://Kaname/Core/Pure/SkhdScanner.swift#L1-L87)
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)

## Architecture Overview

The scan lifecycle proceeds through four stages: file discovery, text reading, line-by-line parsing, and model wrapping.

```mermaid
flowchart TD
    Start(["scanTextConfig"]) --> Find["firstExistingPath(candidates,<br/>homeDirectory)"]
    Find --> Exists{"File found?"}
    Exists -->|No| Empty([])
    Exists -->|Yes| Read["readText(atPath,<br/>limit=maxConfigBytes)"]
    Read --> CanRead{"Readable + UTF-8?"}
    CanRead -->|No| Empty([])
    CanRead -->|Yes| Parse["parse(text)<br/>= bindings(from:)"]
    Parse --> Lines{"Iterate lines"}
    Lines --> SkipBlank{"Blank or startsWith '#'?"}
    SkipBlank -->|Yes| NextLine["Skip line"]
    SkipBlank -->|No| CheckMode{"Contains '::'<br/>or ' < '?"}
    CheckMode -->|Yes| NextLine
    CheckMode -->|No| Colon{"Has ':' separator?"}
    Colon -->|No| NextLine
    Colon -->|Yes| Split["Split hotkeyPart<br/>and commandPart"]
    Split --> Dash{"Last ' - ' found?"}
    Dash -->|No| NextLine
    Dash -->|Yes| Token["token(forSkhdKey:)"]
    Token --> Valid{"Named key or single char?"}
    Valid -->|No| NextLine
    Valid -->|Yes| Mods["modifiers(from:)"]
    Mods --> HasMods{"At least one modifier?"}
    HasMods -->|No| NextLine
    HasMods -->|Yes| Append["Append ConfigBinding(chord,title)"]
    NextLine --> End(["Return bindings"])
    Empty --> End
```

**Diagram sources**
- [SkhdScanner.swift:1-87](file://Kaname/Core/Pure/SkhdScanner.swift#L1-L87)
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)

The sequence of calls from the top-level scanner down into the parser is shown next.

```mermaid
sequenceDiagram
    participant Caller as "Caller / Tests"
    participant CFS as "ConfigFileScanner"
    participant CTR as "ConfigTool"
    participant FMD as "FileManager"
    participant SKH as "SkhdScanner"

    Caller->>CFS: scanTextConfig(searchPaths, homeDirectory, parse)
    CFS->>CTR: relativeSearchPaths (for skhd)
    Note over CTR: ".config/skhd/skhdrc", ".skhdrc"
    CFS->>FMD: firstExistingPath(candidates, homeDirectory)
    FMD-->>CFS: existing path or nil
    CFS->>FMD: contents(atPath) up to maxConfigBytes
    FMD-->>CFS: Data?
    CFS->>CFS: readText(as UTF-8)
    CFS->>SKH: bindings(from: text)
    SKH->>SKH: skip blank / comment / mode blocks
    SKH->>SKH: split on ':' then last ' - '
    SKH->>SKH: token(forSkhdKey:) + modifiers(from:)
    SKH-->>CFS: [ConfigBinding]
    CFS->>CFS: item(binding, tool: .skhd)
    CFS-->>Caller: BindingItem entries
```

**Diagram sources**
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [SkhdScanner.swift:1-87](file://Kaname/Core/Pure/SkhdScanner.swift#L1-L87)
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)

## Detailed Component Analysis

### Line Parsing Flow

`bindings(from:)` iterates over the input split by newline and applies a fixed cascade of filters. Each filter short-circuits via `continue`, so malformed lines are silently skipped rather than raising.

```mermaid
flowchart TD
    S(["Start per line"]) --> Trim["trimmingCharacters(.whitespaces)"]
    Trim --> Blank{"isEmpty or hasPrefix('#')?"}
    Blank -->|Yes| Drop["Drop: comment or blank"]
    Blank -->|No| Mode{"contains('::') or contains(' < ')?"}
    Mode -->|Yes| Drop
    Mode -->|No| Colon{"hasIndex(of: ':')?"}
    Colon -->|No| Drop
    Colon -->|Yes| HP["hotkeyPart = chars before ':'"]
    HP --> CP["commandPart = chars after ':'"]
    CP --> LastDash{"range(of: ' - ', options: .backwards)?"}
    LastDash -->|No| Drop
    LastDash -->|Yes| MP["modifiersPart = before last ' - '"]
    MP --> KP["keyPart = after last ' - '"]
    KP --> TK["token(forSkhdKey: keyPart)"]
    TK --> TV{"token != nil?"}
    TV -->|No| Drop
    TV -->|Yes| MM["modifiers(from: modifiersPart)"]
    MM --> MC{"!modifiers.isEmpty?"}
    MC -->|No| Drop
    MC -->|Yes| Out["append ConfigBinding(chord, title)"]
    Drop --> E(["Next line"])
    Out --> E
```

**Diagram sources**
- [SkhdScanner.swift:1-87](file://Kaname/Core/Pure/SkhdScanner.swift#L1-L87)

#### Comments and Blank Lines

Lines whose trimmed content is empty, or whose trimmed content begins with `#`, are skipped immediately. This matches the standard shell/comment convention used across config formats.

#### Mode Blocks

Lines containing `::` (a skhd mode declaration) or containing ` < ` (a mode-bound binding such as `focus < cmd - b : ...`) are skipped. The rationale documented in the source is that a mode binding only fires after another key armed the mode, so listing it as an always-on conflict would be wrong.

#### Splitting the Line

The split logic uses two delimiters:

1. **`: `** is located with `firstIndex(of: ":")`, and everything to its left becomes the hotkey part while everything to its right becomes the command part. Both parts are individually trimmed.
2. **` - `** is located *backwards* with `range(of: " - ", options: .backwards)`, because a key name itself may contain a dash. Everything before that last occurrence is the modifiers segment; everything after it is the key name. A bare key with no `-` is discarded as not being a shortcut.

This means a line of the form `modifier - key : command` is supported, as well as multi-modifier chains like `ctrl + shift - key : command`.

#### Field Mapping

| Emitted Field | Source in `.skhdrc` | Notes |
| --- | --- | --- |
| `chord` | Left-hand side shortcut expression | Reconstructed as `.combo(modifiers, token)` |
| `commandKey` | Left-hand side shortcut expression | Literal shortcut string (e.g. `ctrl+a + b`), stored implicitly inside the chord |
| `menuTitle` | Right-hand side shell command | Set to `commandPart`; falls back to `"skhd"` when the command part is empty |
| `sourcePath` | Resolved config path | Points at the scanned file path discovered by `firstExistingPath` (typically `~/.config/skhd/skhdrc` or `~/.skhdrc`) |

Note: `chord` is built from the parsed `ModifierSet` plus the `KeyToken` obtained from the key segment. The exact literal shortcut string on the left-hand side is not exposed as a dedicated field on `ConfigBinding` beyond the chord composition; callers observe the chord tokens rather than the raw left-hand-side spelling.

#### Command Part

The entire text after the first colon, once trimmed, becomes the binding title. If the command part is empty, the title is set to the literal `"skhd"`. There is no truncation applied at this stage; trimming refers only to leading and trailing whitespace.

**Section sources**
- [SkhdScanner.swift:20-58](file://Kaname/Core/Pure/SkhdScanner.swift#L20-L58)
- [ConfigFileScanner.swift:120-135](file://Kaname/Core/Pure/ConfigFileScanner.swift#L120-L135)

### Modifier Aliases

The `modifiers(from:)` function splits the modifiers segment on the `+` separator, trims each token, lowercases it, and maps it onto `ModifierSet` members. The mapping is case-insensitive because every token is lowercased before the switch.

| Input Token(s) | Mapped To | Notes |
| --- | --- | --- |
| `cmd` | `.command` | macOS convention; also accepted as `command` |
| `shift` | `.shift` | Case-insensitive |
| `alt`, `opt` | `.option` | macOS option key; both spellings accepted |
| `ctrl` | `.control` | Case-insensitive; also accepted as `control` |
| `hyper` | `.command` ∪ `.option` ∪ `.shift` ∪ `.control` | skhd shorthand for four modifiers at once |
| `meh` | `.option` ∪ `.shift` ∪ `.control` | skhd shorthand for three modifiers at once |
| anything else | ignored | Unknown tokens produce no error and are silently dropped |

Case handling notes:

- Every token is passed through `lowercased()` before matching, so `CMD + SHIFT`, `Cmd + Shift`, and `cmd + shift` all resolve identically.
- `alt` and `opt` both map to `.option`, matching macOS conventions where the Option key appears as both names.
- `ctrl` and `control` both map to `.control`.
- `cmd` and `command` both map to `.command`.
- `hyper` and `meh` are skhd-specific shorthands and are not shared with alias tables used by other scanners.

```mermaid
flowchart TD
    S(["modifiers(from: text)"]) --> Split["split('+')"]
    Split --> T["Trim each token<br/>and lowerCase()"]
    T --> Switch{"switch token"}
    Switch -->|"cmd"| Cmd[".insert(.command)"]
    Switch -->|"shift"| Shft[".insert(.shift)"]
    Switch -->|"alt, opt"| Opt[".insert(.option)"]
    Switch -->|"ctrl"| Ctl[".insert(.control)"]
    Switch -->|"hyper"| Hypr[".formUnion(cmd,opt,shift,ctrl)"]
    Switch -->|"meh"| Meh[".formUnion(opt,shift,ctrl)"]
    Switch -->|"other"| Ign["break (ignored)"]
    Cmd --> R(["Return ModifierSet"])
    Shft --> R
    Opt --> R
    Ctl --> R
    Hypr --> R
    Meh --> R
    Ign --> R
```

**Diagram sources**
- [SkhdScanner.swift:60-87](file://Kaname/Core/Pure/SkhdScanner.swift#L60-L87)

**Section sources**
- [SkhdScanner.swift:60-87](file://Kaname/Core/Pure/SkhdScanner.swift#L60-L87)

### Key Token Resolution

The `token(forSkhdKey:)` method normalises a key name into a stable `KeyToken`. It first lowercases the name and looks it up in `namedKeyMap`. If there is no named match but the lowered name is exactly one character, it delegates to `ConfigFileScanner.token(forCharacter:)`, which consults the shared single-character key table. Otherwise it returns `nil`.

Supported named keys include return, escape, delete, tab, space, left, right, down, up, pageup, pagedown, home, end. These merge with the shared function-key names (`f1`–`f20`) from `ConfigFileScanner.functionKeyNames`, with the skhd spellings taking precedence when both define the same key.

```mermaid
flowchart TD
    In(["token(forSkhdKey: name)"]) --> Lower["lowercased()"]
    Lower --> Named{"namedKeyMap lookup?"}
    Named -->|Hit| ReturnN["Return named KeyToken"]
    Named -->|Miss| Single{"length == 1?"}
    Single -->|Yes| Char["ConfigFileScanner.token(forCharacter:)"]
    Single -->|No| Nil["Return nil"]
    Char --> CFound{"Char key present?"}
    CFound -->|Yes| ReturnC["Return KeyToken"]
    CFound -->|No| Nil
```

**Diagram sources**
- [SkhdScanner.swift:70-87](file://Kaname/Core/Pure/SkhdScanner.swift#L70-L87)
- [ConfigFileScanner.swift:160-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L160-L200)

**Section sources**
- [SkhdScanner.swift:70-87](file://Kaname/Core/Pure/SkhdScanner.swift#L70-L87)
- [ConfigFileScanner.swift:160-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L160-L200)

### Example Input Lines and Emitted Bindings

The following table shows representative `.skhdrc` lines and the bindings the scanner emits. These examples are derived directly from the scanner implementation and its tests.

| `.skhdrc` Line | Parsed Chord | Title |
| --- | --- | --- |
| `cmd + shift - 4 : ~/bin/shot.sh` | `⌘⇧4` | `~/bin/shot.sh` |
| `hyper - a : echo hello` | `⌃⌥⇧⌘a` | `echo hello` |
| `meh - z : printf x` | `⌃⌥⇧z` | `printf x` |
| `cmd - a :` | `⌘a` | `skhd` (empty command falls back) |
| `alt - k : open -a Safari` | `⌥k` | `open -a Safari` |
| `ctrl + alt - j : ls` | `⌃⌥j` | `ls` |

The following lines are all **silently skipped**:

| `.skhdrc` Line | Reason Dropped |
| --- | --- |
| `# cmd - a : commented out` | Commented line (starts with `#`) |
| `:: focus @ : open -a Finder` | Mode declaration (`::`) |
| `focus < cmd - b : in a mode` | Mode block (` < `) |
| `4 : echo hi` | No modifier present — a bare key is not a shortcut |
| `unknown - x : true` | Unknown modifier `unknown` drops the whole entry |
| `line without a colon` | No `:` separator |
| `no dash key : true` | No ` - ` in hotkey part |

**Section sources**
- [SkhdScanner.swift:20-58](file://Kaname/Core/Pure/SkhdScanner.swift#L20-L58)
- [ConfigScannerTests.swift:78-104](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L78-L104)

## Dependency Analysis

The scanner depends on a small set of adjacent components. Understanding these dependencies clarifies the failure modes.

```mermaid
graph TB
    ST["ConfigTool.skhd"]
    CFS["ConfigFileScanner"]
    SS["SkhdScanner"]
    BK["Base key tables"]

    ST -->|provides relativeSearchPaths| CFS
    ST -->|provides displayName, layer| CFS
    CFS -->|searches & reads| SS
    CFS -->|builds BindingItem| CFS
    SS -->|resolves| BK
    SS -->|emits| CFS
    CFS -->|wraps| BI["BindingItem"]
    SS --> KC["KeyChord"]
    SS --> KT["KeyToken"]
```

**Diagram sources**
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)
- [SkhdScanner.swift:1-87](file://Kaname/Core/Pure/SkhdScanner.swift#L1-L87)
- [BindingItem.swift:1-128](file://Kaname/Core/Pure/BindingItem.swift#L1-L128)
- [KeyChord.swift:1-200](file://Kaname/Core/Pure/KeyChord.swift#L1-L200)

### Key Dependencies

| Dependency | Role | Failure Behaviour |
| --- | --- | --- |
| `ConfigTool.skhd.relativeSearchPaths` | Provides candidate file locations (`~/.config/skhd/skhdrc`, then `~/.skhdrc`) | Missing files simply yield an empty result set |
| `ConfigFileScanner.firstExistingPath` | Chooses the first existing candidate | Returns `nil` if none exist |
| `ConfigFileScanner.readData` / `readText` | Reads file bytes and decodes as UTF-8 | Refuses files larger than `maxConfigBytes` (50 MB); unreadable data yields `nil` |
| `ConfigFileScanner.propertyList` / `jsonObject` | Used by other scanners, not skhd | Not invoked by `SkhdScanner` |
| `KeyChord` / `ModifierSet` / `KeyToken` | Model types representing the resolved shortcut | A failed token resolution drops the line |

**Section sources**
- [ConfigTool.swift:1-69](file://Kaname/Core/Pure/ConfigTool.swift#L1-L69)
- [ConfigFileScanner.swift:1-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L200)

## Performance Considerations

Several design choices optimise the scanner for safety under untrusted input:

- **Bounded read size.** `ConfigFileScanner.maxConfigBytes` is 50 MB. Any file reported larger than that by the filesystem is rejected before being read, protecting against a corrupted file or a symlink pointing at something enormous. This check runs through `attributesOfItem(atPath:)` followed by `contents(atPath:)`.
- **Single-pass line splitting.** The input is split once by newline and each line is processed with constant-time checks before any dictionary lookups occur.
- **Backward search for ` - `.** Using `options: .backwards` avoids rescanning the modifiers portion of a line that may contain dashes.
- **Prefer fast path for named keys.** Named key lookup happens before the single-character character table, so common keys like `return`, `escape`, `delete`, `tab`, `space` and arrows resolve quickly without iterating the character map.
- **Value semantics everywhere.** `ConfigBinding`, `KeyChord`, `ModifierSet` and `KeyToken` are all `Sendable` and mostly `Hashable`/`Codable`, allowing them to move between queues without copying state.

There are no external network calls, no dynamic dispatch overhead beyond Swift's normal method calls, and no recursion. The total work per line is proportional to the length of the line being trimmed and split, plus a bounded number of hash lookups.

**Section sources**
- [ConfigFileScanner.swift:60-90](file://Kaname/Core/Pure/ConfigFileScanner.swift#L60-L90)
- [ConfigFileScanner.swift:135-160](file://Kaname/Core/Pure/ConfigFileScanner.swift#L135-L160)

## Troubleshooting Guide

### Why does my shortcut not appear?

Work through the following decision order, which mirrors the parser's own cascade of guards:

1. **Is the file readable?** If `firstExistingPath` cannot find either `~/.config/skhd/skhdrc` or `~/.skhdrc`, the scanner returns an empty list. The file must exist and be readable by the process. An unreadable file produces no error and simply contributes zero bindings.
2. **Is the line too large?** Files exceeding 50 MB are rejected by `readData` before parsing begins, producing an empty list.
3. **Does the line have a `:`?** Lines without a colon are skipped.
4. **Does the hotkey part contain ` - `?** Lines whose hotkey portion lacks ` - ` are skipped.
5. **Does the key resolve to a token?** Only named keys from `namedKeyMap` or single lowercase characters from the shared character table are valid.
6. **Does the modifiers part resolve?** If no recognised modifier token survives the `+` split, the binding is dropped. Unknown tokens are ignored rather than reported.

### Skipped lines are silently ignored

Malformed lines do **not** cause the scan to fail. Instead, each guard short-circuits with `continue` and moves on to the next line. The caller receives whatever valid bindings were successfully parsed. This is intentional: a single syntactically broken line should not prevent the rest of the file from contributing shortcuts.

### Custom include directives are not resolved

The scanner performs only text parsing on the resolved file path. It does not interpret `include` or similar directives that some tools permit inside `.skhdrc`. Consequently, bindings declared in included files are invisible to Kaname unless those files are merged into the scanned file yourself.

### Comments and mode blocks

If a binding still does not show up after confirming the above, verify it is not inside a commented-out region (lines beginning with `#`) or a mode declaration block (`::` or ` < `), both of which are intentionally excluded because they are not always-on shortcuts.

### Verifying modifier expansion

To confirm the alias table, remember that `hyper` expands to all four modifiers and `meh` expands to option/shift/control. Case mismatches are normalised, so `Hyper` and `hyper` behave identically.

**Section sources**
- [SkhdScanner.swift:20-58](file://Kaname/Core/Pure/SkhdScanner.swift#L20-L58)
- [SkhdScanner.swift:60-87](file://Kaname/Core/Pure/SkhdScanner.swift#L60-L87)
- [ConfigFileScanner.swift:60-90](file://Kaname/Core/Pure/ConfigFileScanner.swift#L60-L90)
- [ConfigScannerTests.swift:87-104](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L87-L104)

## Conclusion

The SKHD scanner is a focused, testable component that bridges skhd's text-based config grammar into Kaname's unified shortcut model. Its strengths lie in explicit boundary definitions: a pure `bindings(from:)` function accepts a plain string, a separate `scan` function handles file discovery, and a shared `ConfigFileScanner` handles file-size limits and encoding. The supported modifier aliases (`shift`, `alt`/`option`, `cmd`/`command`, `ctrl`/`control`, plus the skhd-specific `hyper` and `meh`) are matched case-insensitively after normalisation, and the exact `+`-separated grammar is parsed to reconstruct `KeyChord` tokens.

The most important operational facts for users and maintainers are:

- The scanner reads whichever of `~/.config/skhd/skhdrc` or `~/.skhdrc` exists first.
- Lines are skipped when they are blank, commented, belong to a mode block, lack a `:` separator, lack a ` - ` in the hotkey part, fail key-token resolution, or resolve to zero modifiers.
- Invalid lines are logged by omission rather than causing a scan failure, and custom include directives are not resolved.

These constraints make the scanner resilient against partially-written or malformed configurations while preserving accurate conflict reporting for the shortcuts that are actually active.

[No sources needed since this section summarizes without analyzing specific files]