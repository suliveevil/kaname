# Hammerspoon Scanner

<cite>
**Referenced Files in This Document **
- [HammerspoonScanner.swift](file://Kaname/Core/Pure/HammerspoonScanner.swift)
- [ConfigFileScanner.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)
- [ConfigTool.swift](file://Kaname/Core/Pure/ConfigTool.swift)
- [ConfigBinding.swift](file://Kaname/Core/Pure/ConfigFileScanner.swift)
- [KeyChord.swift](file://Kaname/Core/Pure/KeyChord.swift)
- [ModifierSet.swift (KeyChord.swift)](file://Kaname/Core/Pure/KeyChord.swift)
- [KeyToken.swift (KeyChord.swift)](file://Kaname/Core/Pure/KeyChord.swift)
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

The Hammerspoon scanner is a Swift utility that reads a user's Hammerspoon configuration file (`init.lua`) and discovers registered hotkeys without ever executing Lua code. It is one of several "third-party config tool" scanners in Kaname, which means its rows appear under a **Hammerspoon** card in the third-party section of the conflict list and search results, and they are treated as belonging to the `.globalHotKey` layer.

The scanner's job is deliberately narrow: it searches `~/.hammerspoon/init.lua`, strips comments, scans for literal call sites to `hs.hotkey.bind(...)`, parses three arguments (modifiers table or packed string, key name or code, optional message string), normalizes the result into a `KeyChord` + title pair, and emits one `ConfigBinding` per recognized bind. Binds whose modifiers or key reference variables at runtime are skipped rather than guessed.

A critical design constraint — explained in the module-level doc comment and enforced by the parser — is that **no Lua code is executed**. The config is opaque text to this code, so there is no interpreter, no `require` resolution, and no side effect on disk. This makes the scan safe against arbitrary user scripts and guarantees deterministic, repeatable output: two identical `init.lua` files always produce identical bindings lists.

## Project Structure

The Hammerspoon scanner lives inside the pure (UI-free, nonisolated) layer of the app, alongside other config-file scanners. Its responsibilities are split across three cooperating pieces:

- `HammerspoonScanner` — the Lua-aware parser: comment stripping, needle scanning, argument extraction, modifier/key normalization.
- `ConfigFileScanner` — the shared skeleton: file discovery via `scanTextConfig`, size-limit enforcement, and conversion of `ConfigBinding` into `BindingItem`.
- `ConfigTool.hammerspoon` — declares the search path `".hammerspoon/init.lua"` and the `.globalHotKey` hook layer.

```mermaid
graph TB
    subgraph "Config File Scan Layer"
        CFG["ConfigFileScanner"]
        TOOLS["ConfigTool<br/>(relativeSearchPaths + layer)"]
    end

    subgraph "Lua Parser Layer"
        HS["HammerspoonScanner<br/>(parse init.lua)"]
        STRIP["stripComments"]
        ARG["readArguments"]
        MOD["modifiers / modifierSet"]
        TOK["token / token(forHammerspoonKey)"]
    end

    subgraph "Model Layer"
        CB["ConfigBinding<br/>(chord, title)"]
        BI["BindingItem<br/>(chord, title, group, source)"]
        KC["KeyChord / ModifierSet / KeyToken"]
    end

    TOOLS --> CFG
    CFG --> HS
    HS --> STRIP
    HS --> ARG
    HS --> MOD
    HS --> TOK
    HS --> CB
    CB --> BI
    BI --> KC
    HS --> KC
```

**Diagram sources **
- [HammerspoonScanner.swift:13-38](file://Kaname/Core/Pure/HammerspoonScanner.swift#L13-L38)
- [ConfigFileScanner.swift:54-90](file://Kaname/Core/Pure/ConfigFileScanner.swift#L54-L90)
- [ConfigTool.swift:56-61](file://Kaname/Core/Pure/ConfigTool.swift#L56-L61)

**Section sources**
- [HammerspoonScanner.swift:1-38](file://Kaname/Core/Pure/HammerspoonScanner.swift#L1-L38)
- [ConfigFileScanner.swift:1-90](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L90)
- [ConfigTool.swift:56-61](file://Kaname/Core/Pure/ConfigTool.swift#L56-L61)

## Core Components

### HammerspoonScanner

The scanner is declared as a `nonisolated enum` holding only static functions, so it can be called from anywhere without owning state or inheriting MainActor isolation. The public entry point is `scan(homeDirectory:fileManager:)`, which delegates to `ConfigFileScanner.scanTextConfig(...)` using `ConfigTool.hammerspoon.relativeSearchPaths` as the candidate list and passes a closure (`bindings(from:)`) as the parser.

The body of the parser walks the character array looking for the exact needle `"hs.hotkey.bind"`. When found, it locates the opening parenthesis, extracts top-level commas while respecting nesting depth and quoted strings, then hands the raw argument strings to `binding(fromArguments:)`. A successful binding becomes a `ConfigBinding` whose `title` defaults to the human-readable message Hammerspoon flashes on screen when a third argument (a literal) is present; otherwise the fallback label `"Hammerspoon hotkey"` is used.

Two subtle behaviors shape the output:

- **Comment stripping first.** `stripComments(source)` removes `-- ...` line comments and `--[[ ... ]]` block comments before anything else. This prevents commented-out binds from registering while correctly preserving `--` characters that appear *inside* string literals.
- **Depth-tracked argument splitting.** `readArguments` tracks parentheses/braces/brackets and quotes so a comma inside a nested table or string never splits an argument in half. Depth starts at 1 (the opening paren itself), ensuring `{` tokens remain intact.

The module-level doc comment documents the intentional skip rule: a bind whose modifier set contains an identifier rather than a string literal is rejected entirely, because a half-resolved modifier set would falsely claim ownership of a combo the user did not press.

**Section sources**
- [HammerspoonScanner.swift:13-38](file://Kaname/Core/Pure/HammerspoonScanner.swift#L13-L38)
- [HammerspoonScanner.swift:40-80](file://Kaname/Core/Pure/HammerspoonScanner.swift#L40-L80)

### ConfigBinding and BindingItem

A `ConfigBinding` carries only the two fields the parser controls: `chord` (a `KeyChord`) and `title` (a plain `String`). It is `Hashable` and `Sendable`, making it safe to cross actor boundaries between the nonisolated parsers and the rest of the app. There is no `sourcePath` property on this type — the file origin travels separately through the scanning infrastructure rather than being attached to each row.

When a `ConfigBinding` reaches the model layer, `ConfigFileScanner.item(_:tool:)` wraps it into a `BindingItem` with `group: [tool.displayName]`, `source: .configFile`, and the `configTool` set to `ConfigTool.hammerspoon`. Because the tool is carried explicitly, every downstream consumer (conflict detection, statistics keys, display grouping) knows the row came from Hammerspoon without inspecting any filename.

| Field | Type | Meaning |
| --- | --- | --- |
| `chord` | `KeyChord` | Normalized shortcut; one step for a single bind |
| `title` | `String` | Human-readable label; third arg literal, else fallback |
| `group` | `[String]` | One-element array holding the tool display name |
| `source` | `BindingSource` | Always `.configFile` for these rows |
| `configTool` | `ConfigTool?` | `.hammerspoon`, drives layer and display name |
| `usageKey` | `String` | Stable identifier independent of localized title |

Note that `BindingItem.title` runs through `DescriptionCleaner.clean` during initialization, so any markup-like content in the Hammerspoon message string is normalized before display.

**Section sources**
- [ConfigFileScanner.swift:1-12](file://Kaname/Core/Pure/ConfigFileScanner.swift#L1-L12)
- [ConfigFileScanner.swift:88-100](file://Kaname/Core/Pure/ConfigFileScanner.swift#L88-L100)
- [BindingItem.swift:21-100](file://Kaname/Core/Pure/BindingItem.swift#L21-L100)

### Key Modeling: ModifierSet, KeyToken, KeyChord

The parsed arguments are converted into a `KeyChord` containing exactly one `KeyStep` whose `key` is the resolved token and whose `modifiers` is a `ModifierSet`.

- **`ModifierSet`** is an `OptionSet` encoding control, option, shift, command, and function. Ordering follows macOS convention (`Control`, `Option`, `Shift`, `Command`) so rendering matches the system appearance. `modifierSet(fromToken:)` performs substring matching, which is why a packed modifier string such as `"cmd-alt"` resolves both `.command` and `.option`. Accepted aliases include `cmd`/`command`/`⌘`, `alt`/`option`/`opt`/`⌥`, `ctrl`/`control`/`⌃`, and `shift`/`⇧`. The Globe/Fn key is intentionally excluded because it is not one of the four filter chips and Hammerspoon cannot register it as a modifier.
- **`KeyToken`** normalizes named keys and characters. `namedKeyMap` maps Hammerspoon names (e.g. `return` → `return`, `escape` → `esc`, `padenter` → `enter`, `forwarddelete` → `fdelete`) and merges with the shared `ConfigFileScanner.functionKeyNames` table for F1–F20. A bare integer key argument that fits in `UInt16` is mapped through `KeyMapper.token(forKeyCode:)`; all other inputs return nil.
- **`KeyChord`** stores the sequence of steps and exposes a stable `cacheKey` used for caching and usage statistics. `combo(modifiers, key)` builds a one-step chord from a bind.

Because `KeyChord` encodes modifiers as an ordered `rawValue` mask and the key as a normalized string, two Hammerspoon binds written differently but semantically identical resolve to the same `cacheKey` and therefore collide in the conflict detector.

**Section sources**
- [KeyChord.swift:6-80](file://Kaname/Core/Pure/KeyChord.swift#L6-L80)
- [KeyChord.swift:82-140](file://Kaname/Core/Pure/KeyChord.swift#L82-L140)
- [KeyChord.swift:200-260](file://Kaname/Core/Pure/KeyChord.swift#L200-L260)

## Architecture Overview

The full data flow from a config file to a visible panel row.

```mermaid
sequenceDiagram
    participant Caller as "ConfigFileScanner"
    participant Tool as "ConfigTool.hammerspoon"
    participant FS as "FileManager"
    participant Parser as "HammerspoonScanner"
    participant Model as "BindingItem"

    Caller->>Tool: relativeSearchPaths
    Tool-->>Caller: ["\\.hammerspoon/init.lua"]
    Caller->>FS: firstExistingPath(candidates, home)
    FS-->>Caller: URL or nil
    alt file missing
        Caller-->>Caller: return []
    else file present
        Caller->>FS: readData(atPath, limit=50MB)
        FS-->>Caller: Data or nil
        Caller->>Parser: bindings(from: String)
        Parser->>Parser: stripComments()
        Parser->>Parser: scan for "hs.hotkey.bind"
        Parser->>Parser: readArguments() with depth + quote tracking
        Parser->>Parser: modifiers(fromModsArgument)
        Parser->>Parser: token(fromKeyArgument)
        Parser->>Model: ConfigBinding(chord, title)
        Model->>Model: DescriptionCleaner.clean(title)
        Caller-->>Caller: ConfigScanResult with counts
    end
```

**Diagram sources **
- [ConfigFileScanner.swift:140-175](file://Kaname/Core/Pure/ConfigFileScanner.swift#L140-L175)
- [ConfigTool.swift:56-61](file://Kaname/Core/Pure/ConfigTool.swift#L56-L61)
- [HammerspoonScanner.swift:17-38](file://Kaname/Core/Pure/HammerspoonScanner.swift#L17-L38)

The decision logic inside `modifiers(fromModsArgument:)` determines whether a bind is accepted or dropped.

```mermaid
flowchart TD
    Start(["modifiers(raw)"]) --> Trim["Trim whitespace"]
    Trim --> CheckTable{"Starts with '{' AND ends with '}'?"}
    CheckTable -->|"Yes"| ParseTable["Scan inner bytes"]
    ParseTable --> QuoteLoop{"Is char a quote?"}
    QuoteLoop -->|"Yes"| ReadStr["readQuoted -> formUnion"]
    QuoteLoop -->|"No"| Accumulate["Accumulate residual chars"]
    ReadStr --> QuoteLoop
    Accumulate --> QuoteLoop
    QuoteLoop --> Residual{"Any letter/digit/_ left outside quotes?"}
    Residual -->|"Yes"| Drop(["Drop entire bind"])
    Residual -->|"No"| BuildMods["Return ModifierSet"]
    CheckTable -->|"No"| CheckString{"Is a string literal?"}
    CheckString -->|"Yes"| ParseString["stringLiteralContent -> modifierSet"]
    CheckString -->|"No"| Drop
    ParseString --> BuildMods
    BuildMods --> End(["Exit"])
    Drop --> End
```

**Diagram sources **
- [HammerspoonScanner.swift:68-100](file://Kaname/Core/Pure/HammerspoonScanner.swift#L68-L100)

## Detailed Component Analysis

### Parsing Pipeline: Comment Stripping, Needle Scanning, Argument Extraction

The scanner processes input in three clearly separated stages, each isolated in its own method.

**Stage 1 — Comment stripping.** `stripComments` produces a new character buffer. String literals encountered during scanning are copied verbatim (via `readQuotedRaw`) so a `--` inside a string never terminates the comment early. Long brackets are detected by `longBracketLevel`, which counts `=` signs between the outer `[` markers, and matched by `range(of:in:from:)`. Everything after the closing bracket is skipped; unbalanced long brackets consume the rest of the file defensively.

**Stage 2 — Needle scanning.** `matches(_:at:_:)` compares a fixed-length needle array against the character array. On match, `firstOpenParen(_:after:)` walks forward past whitespace looking for `(`. If no open paren exists before another significant character, the occurrence is ignored.

**Stage 3 — Argument extraction.** `readArguments` iterates one character at a time. Opening delimiters increase depth, closing delimiters decrease it — when depth reaches zero the accumulated current segment is appended as the final argument and parsing stops. Top-level commas (depth == 1) delimit arguments. Quotes are handled by `readQuotedRaw`, which also consumes backslash-escaped pairs.

```mermaid
flowchart TD
    S(["scan()"]) --> Strip["stripComments()"]
    Strip --> Needles["Find all hs.hotkey.bind indices"]
    Needles --> OpenP{"Open paren after index?"}
    OpenP -->|"No"| NextIndex["index += needle.count"]
    OpenP -->|"Yes"| Args["readArguments(openParenIndex)"]
    Args --> ArgsOk{"arguments + close paren?"}
    ArgsOk -->|"No"| NextIndex
    ArgsOk -->|"Yes"| Bind["binding(fromArguments)"]
    Bind --> Bound{"Non-nil?"}
    Bound -->|"Yes"| Append["Append ConfigBinding"]
    Bound -->|"No"| Skip
    Append --> Advance["index = closeParen + 1"]
    Skip --> Advance
    Advance --> Needles
    NextIndex --> Needles
```

**Diagram sources **
- [HammerspoonScanner.swift:27-38](file://Kaname/Core/Pure/HammerspoonScanner.swift#L27-L38)
- [HammerspoonScanner.swift:200-245](file://Kaname/Core/Pure/HammerspoonScanner.swift#L200-L245)

**Section sources**
- [HammerspoonScanner.swift:130-245](file://Kaname/Core/Pure/HammerspoonScanner.swift#L130-L245)

### Modifier Resolution

`modifiers(fromModsArgument:)` accepts two forms and rejects everything else:

1. **Literal table form:** a trimmed string starting with `{` and ending with `}`. Inner content is scanned byte-by-byte. Quoted segments go through `readQuoted` and each element is fed to `modifierSet(fromToken:)` via `formUnion`. Any alphanumeric or `_` character appearing outside quotes signals an unresolved identifier — the whole bind is dropped (`nil`) rather than silently losing a modifier.
2. **Literal string form:** a standalone string literal (single or double quoted) passed through `stringLiteralContent` and then `modifierSet(fromToken:)`.

`modifierSet(fromToken:)` lowercases the token and checks substrings, so packed spellings like `"cmd-alt"` work. Glyphs like `⌘`, `⇧`, `⌥`, and `⌃` are also accepted. `fn` is deliberately absent because it is not one of the four conflict-grouped modifiers and cannot be registered by Hammerspoon.

The documented behavior is captured by the test suite: a table containing an unresolvable variable (`{hyper, "shift"}`) yields an empty result, while `"cmd-alt"` resolves to both `.command` and `.option`.

**Section sources**
- [HammerspoonScanner.swift:68-100](file://Kaname/Core/Pure/HammerspoonScanner.swift#L68-L100)
- [HammerspoonScanner.swift:101-120](file://Kaname/Core/Pure/HammerspoonScanner.swift#L101-L120)
- [ConfigScannerTests.swift:176-190](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L176-L190)

### Key Token Resolution

`token(fromKeyArgument:)` first tries `stringLiteralContent` on the trimmed argument and, if successful, calls `token(forHammerspoonKey:)`. That helper consults `namedKeyMap` (which merges Hammerspoon-specific names with the shared F-key table), then falls back to requiring a single-character string mapped through `ConfigFileScanner.token(forCharacter:)`. The alternative branch accepts a bare integer key code within `0 ..< UInt16.max` and converts it via `KeyMapper.token(forKeyCode:)`.

Named-key coverage includes `return`/`enter`, `escape`/`esc`, `space`, `tab`, `delete`/`forwarddelete`, cursor/navigation keys, help, and numpad keys (`pad.` through `pad9`). Numpad `enter` maps to the standard `enter` token rather than the numpad variant.

**Section sources**
- [HammerspoonScanner.swift:122-145](file://Kaname/Core/Pure/HammerspoonScanner.swift#L122-L145)
- [HammerspoonScanner.swift:146-160](file://Kaname/Core/Pure/HammerspoonScanner.swift#L146-L160)
- [ConfigFileScanner.swift:185-200](file://Kaname/Core/Pure/ConfigFileScanner.swift#L185-L200)

### Title and Label Sources

There are two labels to distinguish. The `ConfigBinding.title` produced by the scanner comes from the **third argument** of `hs.hotkey.bind(...)` when it is a non-empty literal string; otherwise the constant fallback `"Hammerspoon hotkey"` is used. When the `ConfigBinding` is promoted to `BindingItem`, its title is additionally passed through `DescriptionCleaner.clean` and then stored as-is in the item.

The documentation objective describes `menuTitle` as being extracted from the surrounding variable assignment or function-closure comment. In the actual implementation, the scanner has no way to inspect enclosing syntax — it only receives the flattened text stream after comment stripping. Consequently `menuTitle` is not materialized here: the closest equivalent is the third-argument message, and the surrounding identifier name is not recovered. Any caller needing an owner name relies on `group.first`, which is the tool display name.

**Section sources**
- [HammerspoonScanner.swift:40-60](file://Kaname/Core/Pure/HammerspoonScanner.swift#L40-L60)
- [BindingItem.swift:55-70](file://Kaname/Core/Pure/BindingItem.swift#L55-L70)

### Security and Determinism Guarantees

The scanner refuses to execute Lua for two interlocking reasons stated directly in the module doc comment:

1. **Security.** The config file is user-controlled and may contain arbitrary code. Running it in-process would give the app access to the host filesystem, network, and every process on the machine. Reading text and running a custom pattern match keeps the blast radius to string processing only. The config is read as UTF-8 text with a hard cap of 50 MB (`maxConfigBytes`) before any parsing begins.
2. **Deterministic output.** A true Lua parse could fail due to syntax errors, missing `require`s, or environment-dependent code paths, producing inconsistent results between runs. By limiting analysis to literal argument values, the scanner always produces the same output for the same input — essential for cache keys, usage statistics, and repeatable conflict reports.

An important consequence of both constraints: the parser does not understand `require`, so bindings declared in other modules are invisible, and `local hyper = {"cmd", "alt"}` followed by `hs.hotkey.bind(hyper, "t", ...)` is not detected. The documented guidance in the module header is explicit: "Only `init.lua` is read; binds inside `require`d modules are out of reach of a parser that does not run Lua, and pretending otherwise would be worse than saying nothing."

**Section sources**
- [HammerspoonScanner.swift:1-18](file://Kaname/Core/Pure/HammerspoonScanner.swift#L1-L18)
- [ConfigFileScanner.swift:54-56](file://Kaname/Core/Pure/ConfigFileScanner.swift#L54-L56)

## Dependency Analysis

The scanner sits between the shared scanning framework and the value model layer. `HammerspoonScanner` depends on no UI or networking code; its only external types are Foundation primitives and the in-repo value types below.

```mermaid
graph LR
    HS["HammerspoonScanner"]
    CF["ConfigFileScanner"]
    CT["ConfigTool"]
    CB["ConfigBinding"]
    KC["KeyChord / ModifierSet / KeyToken"]
    KM["KeyMapper"]
    CFS["ConfigFileScanner.characterKeyMap"]

    HS --> CF
    HS --> CT
    HS --> CB
    HS --> KC
    CB --> KC
    CF --> KS["KarabinerScanner/SkhdScanner/..."]
    HS --> CFS
```

**Diagram sources **
- [HammerspoonScanner.swift:17-38](file://Kaname/Core/Pure/HammerspoonScanner.swift#L17-L38)
- [ConfigFileScanner.swift:62-90](file://Kaname/Core/Pure/ConfigFileScanner.swift#L62-L90)
- [ConfigTool.swift:56-61](file://Kaname/Core/Pure/ConfigTool.swift#L56-L61)

| Dependency | Direction | Purpose |
| --- | --- | --- |
| `ConfigTool.hammerspoon.relativeSearchPaths` | Outbound | Provides the `.hammerspoon/init.lua` candidate path |
| `ConfigTool.hammerspoon.layer` | Outbound | Declares `.globalHotKey` for layer ordering in conflicts |
| `ConfigFileScanner.scanTextConfig` | Outbound | Shared find/read/invoke pipeline with size cap |
| `ConfigFileScanner.functionKeyNames` | Outbound | F1–F20 key-name table merged into `namedKeyMap` |
| `ConfigFileScanner.token(forCharacter:)` | Outbound | Single-character key lookup |
| `KeyMapper` | Outbound | Integer-to-token bridge for raw key codes |
| `BindingItem` | Outbound | Consumed by `ConfigFileScanner.item(_:_:)` |
| `ConfigBinding` | Outbound | Intermediate payload carrying chord + title |

`HammerspoonScanner` is marked `nonisolated`, which is required because it is invoked from `ConfigFileScanner` in contexts where `MainActor` isolation may not hold. All its work is stateless.

**Section sources**
- [HammerspoonScanner.swift:13-13](file://Kaname/Core/Pure/HammerspoonScanner.swift#L13-L13)
- [ConfigFileScanner.swift:62-90](file://Kaname/Core/Pure/ConfigFileScanner.swift#L62-L90)
- [ConfigTool.swift:33-61](file://Kaname/Core/Pure/ConfigTool.swift#L33-L61)

## Performance Considerations

Several properties of the scanner make it suitable for repeated, background rescanning:

- **Linear scan of a flat character array.** Finding the needle and walking for parentheses are both O(n). For typical `init.lua` files this is negligible.
- **No allocation-heavy parsing.** Arguments are built incrementally into a single string per argument, and `stripComments` writes into a growing output string rather than allocating per token.
- **Bounded memory.** `ConfigFileScanner.readData` refuses any file larger than `maxConfigBytes` (50 MB), preventing a symlink attack or a corrupted file from consuming unbounded memory.
- **Early rejection.** `binding(fromArguments:)` returns nil if the argument count is below 2 or either modifier/table or key cannot be resolved, short-circuiting before constructing a `ConfigBinding`.
- **No regex compilation.** The needle comparison is done with simple `==` over `Character` arrays, avoiding `NSRegularExpression` overhead and re-compilation costs.
- **Caching by callers.** The surrounding architecture caches menu bar and conflict scan results behind a manual rescan toggle, so the Hammerspoon scan is not executed continuously.

The one notable cost is `stripComments`, which copies the entire source into a new buffer. For very large configs this doubles peak memory briefly, but the 50 MB cap bounds the absolute exposure.

[No sources needed since this section provides general guidance]

## Troubleshooting Guide

### Common patterns that do not produce bindings

Because the parser is literal-only, the following constructs are silently skipped and produce no row:

| Pattern | Reason it is skipped | Evidence in tests / code |
| --- | --- | --- |
| Commented-out bind (`-- hs.hotkey.bind(...)`) | Removed by `stripComments` before needle scanning | `testHammerspoonSkipsCommentedOutBinds` expects exactly 1 binding from a 2-line fixture |
| Variable in modifier table (`hs.hotkey.bind({hyper, "shift"}, ...)`) | Unresolved identifier triggers `return nil` in the residual check | `testHammerspoonRefusesToGuessAnUnresolvableModifierTable` asserts empty result |
| Bind in a `require`d module | Only `init.lua` is opened; `require` is not understood | Module header comment states this explicitly |
| Packed modifier string with unknown alias | No substring match for that word | `modifierSet` only recognizes the documented aliases |
| Non-literal third argument | `stringLiteralContent` returns nil, so message is dropped | Third-arg path guarded by `if let message = stringLiteralContent(arguments[2])` |
| Key code outside `UInt16` | `Int(trimmed)` fails or exceeds `UInt16.max` | `token` guard on `code >= 0, code <= UInt16.max` |
| `fn` as a modifier | Deliberately absent from `modifierSet` | Comment explains `fn` is excluded |

### Verifying expected output

The test suite is the authoritative specification of expected behavior. Relevant examples:

- Table-of-modifiers + string key + message string → one binding with `KeyChord.combo([.command, .shift], KeyToken("4"))` and title `"Screenshot"`. See `testHammerspoonReadsATableOfModifiers`.
- Packed modifier string → `.command` plus `.option`. See `testHammerspoonAcceptsAPackedModifierString`.
- Named-key mapping → `escape` becomes `esc`, `padenter` becomes `enter`. See `testHammerspoonNamedKeys`.
- Layer assignment → `.hammerspoon.layer == .globalHotKey`. See the assertion in `ConfigScannerTests`.

If a row appears under the wrong group or layer, inspect `ConfigTool.hammerspoon.relativeSearchPaths` and `ConfigTool.hammerspoon.layer`, since `ConfigFileScanner.item` derives the group from `tool.displayName` and the layer from `tool.layer`.

**Section sources**
- [ConfigScannerTests.swift:159-190](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L159-L190)
- [ConfigScannerTests.swift:308-311](file://Tests/KanameCoreTests/ConfigScannerTests.swift#L308-L311)
- [HammerspoonScanner.swift:68-100](file://Kaname/Core/Pure/HammerspoonScanner.swift#L68-L100)

## Conclusion

The Hammerspoon scanner is a small, deliberately conservative component. It trades completeness for safety: by scanning only `~/.hammerspoon/init.lua`, running no Lua, and accepting only literal modifier tables, packed modifier strings, named keys, and raw integer key codes, it produces deterministic, reproducible rows without ever touching the host environment. Recognized bindings become `KeyChord` + title pairs wrapped in `ConfigBinding` and then `BindingItem` with `source: .configFile` and `configTool: .hammerspoon`, landing the row in the third-party card under the `.globalHotKey` layer.

The known gaps — variable-based modifier sets, dynamic key expressions, and binds declared in `require`d modules — are acknowledged in the source documentation and exercised by the test suite. Where a user needs richer metadata (such as the surrounding variable name as `menuTitle`), that information is not available to this scanner and must be surfaced by the caller using the existing `group` and `title` fields instead.

[No sources needed since this section summarizes without analyzing specific files]