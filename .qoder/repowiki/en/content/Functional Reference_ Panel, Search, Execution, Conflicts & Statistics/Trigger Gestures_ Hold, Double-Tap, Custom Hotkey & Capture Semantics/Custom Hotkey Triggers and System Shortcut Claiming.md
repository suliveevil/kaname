# Custom Hotkey Triggers and System Shortcut Claiming

<cite>
**Referenced Files in This Document**   
- [SystemHotkeyNames.swift](file://Kaname/Core/Pure/SystemHotkeyNames.swift)
- [SystemHotkeyReader.swift](file://Kaname/Core/AX/SystemHotkeyReader.swift)
- [PopupGate.swift](file://Kaname/Core/Input/PopupGate.swift)
- [ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [ConflictCenter.swift](file://Kaname/Core/Engine/ConflictCenter.swift)
- [AppSettingsModel.swift](file://Kaname/Core/Pure/AppSettingsModel.swift)
- [DiagnosticsReporter.swift](file://Kaname/Core/Engine/DiagnosticsReporter.swift)
- [DiagnosticsReportBuilder.swift](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift)
- [FileLogStore.swift](file://Kaname/Core/Services/FileLogStore.swift)
- [LogRotationPolicy.swift](file://Kaname/Core/Pure/LogRotationPolicy.swift)
- [LogTailResult.swift](file://Kaname/Core/Pure/LogTailResult.swift)
- [DiagModel.swift](file://Kaname/Core/Pure/DiagModel.swift)
- [PanelSession.swift](file://Kaname/Core/Engine/PanelSession.swift)
- [RowRunner.swift](file://Kaname/Core/Engine/RowRunner.swift)
- [BindingItem.swift](file://Kaname/Core/Pure/BindingItem.swift)
- [L10n.swift](file://Kaname/Core/Pure/L10n.swift)
- [README.md](file://README.md)
- [FAQ.md](file://docs/en/FAQ.md)
- [ARCHITECTURE.md](file://docs/en/ARCHITECTURE.md)
- [SystemHotkeyNamesTests.swift](file://Tests/KanameCoreTests/SystemHotkeyNamesTests.swift)
</cite>

## Table of Contents
1. [Introduction](#introduction)
2. [Project Structure for the Hotkey Surface](#project-structure-for-the-hotkey-surface)
3. [Custom Global Hotkeys in `AppSettingsModel`](#custom-global-hotkeys-in-appsettingsmodel)
4. [How a User Shortcut Becomes a Persisted Value](#how-a-user-shortcut-becomes-a-persisted-value)
5. [Reading macOS Symbolic Hotkeys with `SystemHotkeyReader` and `SystemHotkeyNames`](#reading-macos-symbolic-hotkeys-with-systemhotkeyreader-and-systemhotkeynames)
6. [Why macOS-Owned Shortcuts Cannot Be Claimed](#why-macos-owned-shortcuts-cannot-be-claimed)
7. [Collision Boundary: Finder, Spotlight, Dictionary, and `PopupGate`](#collision-boundary-finder-spotlight-dictionary-and-popupgate)
8. [Panel Opening Sequence Without a Modifier Hold](#panel-opening-sequence-without-a-modifier-hold)
9. [Diagnostics for Missing Accessibility and Misordered Karabiner Rules](#diagnostics-for-missing-accessibility-and-misordered-karabiner-rules)
10. [Debugging Workflow](#debugging-workflow)
11. [Troubleshooting Guide](#troubleshooting-guide)
12. [Conclusion](#conclusion)

## Introduction

This document explains how Kaname lets a user record a global hotkey — for example a single ⌘ key or ⌃⌥⌘F — that opens the panel without holding another modifier, while also telling the user when the chosen chord collides with an active macOS system shortcut. The two mechanisms are deliberately separated:

- A **user-configured hotkey** is persisted as `HotkeySpec` and applied by `ShortcutEngine`. It is not read from Carbon and it does not claim a symbolic hotkey.
- A **system shortcut** is enumerated by `SystemHotkeyReader`, which calls Carbon's `CopySymbolicHotKeys`, then given a human name only if `SystemHotkeyNames` recognizes that exact stock chord. Neither list is written back to macOS.

The practical problem this solves is overlap between the panel trigger surface and macOS' own shortcuts. Both paths funnel into `ShortcutEngine`, but only the conflict path reports a clash; no entry replaces Spotlight, Mission Control, screenshots, the dictionary lookup service, Finder search, or any other Apple-assigned symbolic hotkey.

## Project Structure for the Hotkey Surface

The hotkey concern spans one persistence model, two readers, one collision engine, one popup guard, and three diagnostics surfaces.

```mermaid
graph TB
    Settings["Settings → Trigger<br/>records HotkeySpec"] --> Store["AppSettingsSnapshot"]
    Store --> Engine["ShortcutEngine"]
    Engine --> Monitor["KeyboardMonitor"]
    Engine --> Panel["PanelSession"]
    Engine --> Conflicts["ConflictCenter"]
    Conflicts --> Reader["SystemHotkeyReader"]
    Reader --> Carbon["Carbon CopySymbolicHotKeys"]
    Carbon --> Names["SystemHotkeyNames"]
    Popup["PopupGate"] --> Engine
    Popup --> WindowServer["CGWindowList + AX"]
    DiagReporter["DiagnosticsReporter"] --> Report["DiagnosticsReportBuilder"]
    FileLog["FileLogStore"] --> Rotation["LogRotationPolicy"]
```

**Diagram sources**
- [AppSettingsModel.swift:140-215](file://Kaname/Core/Pure/AppSettingsModel.swift#L140-L215)
- [ShortcutEngine.swift:144-125](file://Kaname/Core/Engine/ShortcutEngine.swift#L144-L125)
- [SystemHotkeyReader.swift:1-64](file://Kaname/Core/AX/SystemHotkeyReader.swift#L1-L64)
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-L89)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)

**Section sources**
- [AppSettingsModel.swift:1-260](file://Kaname/Core/Pure/AppSettingsModel.swift#L1-L260)
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)
- [SystemHotkeyReader.swift:1-64](file://Kaname/Core/AX/SystemHotkeyReader.swift#L1-L64)
- [ShortcutEngine.swift:1-200](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L200)

## Custom Global Hotkeys in `AppSettingsModel`

A recorded global hotkey is not a free-form string. It is `HotkeySpec`, whose shape is:

| Field | Type | Meaning |
|---|---|---|
| `keyCode` | `UInt16` | Physical key code captured by the input monitor. |
| `modifiers` | `ModifierSet` | The modifier set accompanying that key code. |
| `chord` | `KeyChord` | Derived combo used for display and matching. |
| `matches(keyCode:modifiers:)` | `Bool` | Exact match after normalizing Return and keypad Enter. |
| `capturedIdentifiers` | `[(keyCode: UInt16, modifiers: ModifierSet)]` | Identifiers swallowed while the binding is live. |

The default hotkeys ship as static constants:

| Constant | Key code | Modifiers | Intended use |
|---|---|---|---|
| `panelDefault` | 40 (Return) | ⌃⌥⌘ | Opens the menu shortcut panel. |
| `searchDefault` | 3 (F3) | ⌃⌥⌘ | Opens the search palette. |
| `switchDefault` | 1 (F1) | ⌃⌥⌘ | Switches panels or scopes. |

Three fields belong directly to the trigger surface:

| Setting field | Default | Effect |
|---|---|---|
| `modifierTriggerEnabled` | true | Enables the modifier-gesture path. |
| `hotkeyTriggerEnabled` | true | Enables the three global hotkeys. |
| `triggerGesture` | `.hold` | Whether the gesture is a hold or double-tap. |
| `triggerKey` | `.rightCommand` | The physical modifier that fires the gesture. |
| `holdDelay` | 0.5 s | Minimum hold duration for the gesture. |
| `panelHotkey` | `.panelDefault` | Panel open shortcut. |
| `searchHotkey` | `.searchDefault` | Search palette shortcut. |
| `switchHotkey` | `.switchDefault` | Switch shortcut. |

`HotkeySpec.matches(_:modifiers:)` intentionally uses exact modifier equality rather than superset matching. Superset matching lives on the global-hotkey policy side, where three or more modifiers are accepted over a broader modifier state. That boundary exists so a three-modifier Hyper-style setup can still fire without widening every two-modifier shortcut the user recorded.

**Section sources**
- [AppSettingsModel.swift:140-215](file://Kaname/Core/Pure/AppSettingsModel.swift#L140-L215)
- [AppSettingsModel.swift:216-320](file://Kaname/Core/Pure/AppSettingsModel.swift#L216-L320)

## How a User Shortcut Becomes a Persisted Value

`AppSettingsSnapshot` is the persisted settings value. It carries `HotkeySpec?` for each global shortcut, plus `triggerKey`, `triggerGesture`, `holdDelay`, and the switches controlling both the modifier gesture and the three global hotkeys. All of these conform to `Codable`, `Equatable`, and `Sendable`, which means:

- A changed setting writes once through the app's storage layer.
- The snapshot can be included in a diagnostics report without exposing live mutable engine internals.
- Migrations can drop old fields such as `triggerMode` without breaking future decodes.

When recording a new shortcut, `ShortcutEngine` delegates to `BindingEditor`, and the editor invokes `applyHotkeySwallowing()` through a change callback. That method updates the keyboard monitor's captured identifiers, because a newly recorded shortcut must immediately be removed from the front application's event stream.

```mermaid
sequenceDiagram
    participant User as "User"
    participant Settings as "Settings View"
    participant Engine as "ShortcutEngine"
    participant Editor as "BindingEditor"
    participant Monitor as "KeyboardMonitor"
    participant Store as "SettingsStore"

    User->>Settings: Record new hotkey
    Settings->>Engine: apply(settings:)
    Engine->>Editor: onChange(HotkeySpec)
    Editor->>Engine: applyHotkeySwallowing()
    Engine->>Monitor: updateCapturedKeys(identifiers)
    Engine->>Store: write AppSettingsSnapshot
```

**Diagram sources**
- [ShortcutEngine.swift:125-144](file://Kaname/Core/Engine/ShortcutEngine.swift#L125-L144)
- [AppSettingsModel.swift:140-215](file://Kaname/Core/Pure/AppSettingsModel.swift#L140-L215)

The resulting persisted row for the global shortcut is represented as a binding item. A system item takes `source: .system`; a custom persisted hotkey is part of the engine's own binding set rather than the external/conflict set. That distinction is why the panel can run the user's chord — there is nothing external to replay.

**Section sources**
- [AppSettingsModel.swift:140-320](file://Kaname/Core/Pure/AppSettingsModel.swift#L140-L320)
- [ShortcutEngine.swift:1765-1840](file://Kaname/Core/Engine/ShortcutEngine.swift#L1765-L1840)

## Reading macOS Symbolic Hotkeys with `SystemHotkeyReader` and `SystemHotkeyNames`

### `SystemHotkeyReader.read(language:)`

`SystemHotkeyReader` is declared as an enum with one public scanning function:

| Member | Responsibility |
|---|---|
| `read(language: AppLanguage)` | Calls Carbon's `CopySymbolicHotKeys`, converts enabled entries into `BindingItem`, names them when known, and returns `[BindingItem]`. |

The scan filters early:

1. `CopySymbolicHotKeys` must return `noErr`. On failure, the reader returns an empty array instead of crashing.
2. Each dictionary must contain a numeric key code.
3. Disabled symbolic hotkeys are skipped.
4. An unknown key code skips the entry.
5. If the modifier bits decode to an empty set, the entry is dropped.
6. Duplicate chords are dropped by the seen-set.
7. Every surviving entry becomes a `BindingItem` with `appBundleID: nil`, `group: localized("groupSystemHotkeys", language)`, and `source: .system`.

The title comes from two places in order:

1. The dictionary under the stable `"kHISymbolicHotKeyDescription"` key.
2. `SystemHotkeyNames.name(for:language:)` if that value is empty.

Because macOS leaves the description constant empty for every symbolic hotkey, step 2 always supplies the known name.

### Why `CopySymbolicHotKeys` cannot provide reliable titles

The documentation comment records the historical constraint: symbolic hotkeys have `kHISymbolicHotKeyCode`, `kHISSymbolicHotKeyModifiers`, and `kHISymbolicHotKeyEnabled`, but the description field is unused on current Macs. A row that relied only on the API would display the chord twice and lose the useful column entirely. The table supplies names for stock assignments while deliberately refusing to name user-changed chords.

```mermaid
flowchart TD
    Start["Read language"] --> Call["Call CopySymbolicHotKeys"]
    Call --> Success{"API call ok?"}
    Success -->|No| Empty["Return []"]
    Success -->|Yes| Loop["Iterate CFArray"]
    Loop --> Entry["Extract key code, enabled flag, modifier bits"]
    Entry --> Enabled{"Enabled and has token?"}
    Enabled -->|No| Loop
    Enabled -->|Yes| Decode["Build ModifierSet from Carbon modifier bits"]
    Decode --> EmptyMod{"Modifiers empty?"}
    EmptyMod -->|Yes| Loop
    EmptyMod -->|No| Dedup["Deduplicate by cache key"]
    Dedup --> Name["Use dictionary description or SystemHotkeyNames"]
    Name --> Build["Append BindingItem with source = system"]
    Build --> Loop
    Loop --> Done["Return BindingItem[]"]
```

**Diagram sources**
- [SystemHotkeyReader.swift:1-64](file://Kaname/Core/AX/SystemHotkeyReader.swift#L1-L64)
- [SystemHotkeyNames.swift:56-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L56-L88)

### `SystemHotkeyNames` as a naming contract

`SystemHotkeyNames` holds two static collections:

| Collection | Purpose |
|---|---|
| `entries: [Entry]` | Stock macOS assignments, including app window operations and menu focus keys. |
| `lookup: [String: Entry]` | Dictionary keyed by `"\(modifiers.rawValue):\(token.raw)"`. |

Each `Entry` stores `modifiers`, `key`, `english`, and `chinese`. The public method has one responsibility:

- Return `nil` when the chord has more than one step.
- Look up the single-step chord by its modifier/key composite key.
- Return the Chinese name when `language == .chinese`, otherwise English.

The table includes:

| Class | Examples from `entries` |
|---|---|
| Spotlight and input selection | ⌘Space, ⌥⌘Space, ⌃Space, ⌃⌘Space |
| Mission Control and Spaces | ⌃↑, ⌃↓, ⌃←, ⌃→ |
| Screenshot capture | ⌘⇧3, ⌘⇧4, ⌘⇧5, ⌘⇧6 |
| Clipboard screenshots | ⌃⌘⇧3, ⌃⌘⇧4 |
| Session control | ⌃⌘Q lock screen, ⇧⌘Q log out, ⌥⇧⌘Q immediate log out |
| Application and window navigation | ⌘Tab, ⇧⌘Tab, ⌘`, ⇧⌘`, ⌘M, ⌘⌥M, ⌘⌥Esc |
| Menu and focus | ⌘⇧/, ⌃⌘D dictionary lookup, ⌃F2, ⌃F3, ⌃F8 |

The design contract has three consequences that matter for debugging:

1. A reassigned chord produces `nil`.
2. A multi-stroke sequence never receives a system name.
3. A nameless row keeps an empty title, which `BindingItem` cleans to `DescriptionCleaner.placeholder`.

```mermaid
classDiagram
    class SystemHotkeyNames {
        +static entries : [Entry]
        +static name(chord, language) String?
        -static chordKey(modifiers, key) String
        -static lookup [String: Entry]
    }

    class Entry {
        +modifiers : ModifierSet
        +key : String
        +english : String
        +chinese : String
    }

    class BindingItem {
        +chord : KeyChord
        +title : String
        +group : [String]
        +source : BindingSource
        +appBundleID : String?
    }

    class KeyChord {
        +steps : [KeyStroke]
        +cacheKey : String
    }

    SystemHotkeyNames --> Entry : "contains"
    SystemHotkeyNames --> KeyChord : "reads single-step"
    SystemHotkeyReader --> SystemHotkeyNames : "asks for unknown description"
    SystemHotkeyReader --> BindingItem : "produces"
```

**Diagram sources**
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)
- [SystemHotkeyReader.swift:1-64](file://Kaname/Core/AX/SystemHotkeyReader.swift#L1-L64)

**Section sources**
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)
- [SystemHotkeyReader.swift:1-64](file://Kaname/Core/AX/SystemHotkeyReader.swift#L1-L64)
- [BindingItem.swift:65-90](file://Kaname/Core/Pure/BindingItem.swift#L65-L90)
- [L10n.swift:190-200](file://Kaname/Core/Pure/L10n.swift#L190-L200)
- [SystemHotkeyNamesTests.swift:1-59](file://Tests/KanameCoreTests/SystemHotkeyNamesTests.swift#L1-L59)

## Why macOS-Owned Shortcuts Cannot Be Claimed

A macOS symbolic hotkey is owned by the window server and handled below the event tap that Kaname installs. Kaname can:

- Read the enabled list.
- Compare it against scanned menu items and config-tool bindings.
- Mark both sides as conflicting.
- Display the system entry under **System hotkeys** / **系统热键**.

It cannot:

- Bind a replacement.
- Change `kHISymbolicHotKeyEnabled`.
- Remove a stock assignment.
- Reorder macOS' built-in dispatch order.

That boundary is explicit in both the architecture documentation and the FAQ: conflicts are informational, and macOS chooses the winner. The scanner does not mutate the list; it treats `CopySymbolicHotKeys` output as read-only external bindings.

```mermaid
stateDiagram-v2
    [*] --> Enumerating
    Enumerating --> Filtering : "enabled, token, non-empty modifiers"
    Filtering --> Deduplicated : "dedupe by cache key"
    Deduplicated --> Named : "description or SystemHotkeyNames"
    Named --> ExternalBinding : "source = system"
    ExternalBinding --> ConflictCheck : "compare with catalog and config items"
    ConflictCheck --> WarningDisplay : "mark ⚠︎ on both sides"
    WarningDisplay --> [*]
```

**Diagram sources**
- [SystemHotkeyReader.swift:1-64](file://Kaname/Core/AX/SystemHotkeyReader.swift#L1-L64)
- [ConflictCenter.swift:156-200](file://Kaname/Core/Engine/ConflictCenter.swift#L156-L200)

**Section sources**
- [README.md:338-345](file://README.md#L338-L345)
- [FAQ.md:110-140](file://docs/en/FAQ.md#L110-L140)
- [ARCHITECTURE.md:312-330](file://docs/en/ARCHITECTURE.md#L312-L330)
- [ConflictCenter.swift:1-200](file://Kaname/Core/Engine/ConflictCenter.swift#L1-L200)

## Collision Boundary: Finder, Spotlight, Dictionary, and `PopupGate`

Two distinct boundaries decide what happens when a chord touches a macOS-owned action.

### Conflict boundary

`ConflictCenter` composes external bindings from `state.systemBindings + state.configBindings`. Its conflict detector compares those against:

- The frontmost application's menu catalog.
- Built-in catalog items when enabled.
- Other external bindings.

The result is stored in `EngineState.crossAppConflicts` and rendered as warning cards. A collision with an enabled macOS shortcut appears as a system-layer conflict rather than a selectable command.

### Popup boundary

While a modal popup is visible, `PopupGate.menuPresent(excludingOwner:)` scans CG windows at the pop-up menu layer. Its main rule is simple:

- Find windows whose layer equals `CGWindowLevelForKey(.popUpMenuWindow)`.
- Ignore windows belonging to the process passed as `excludingOwner`.
- Return `true` when another process owns a menu window.

The reason for excluding the own process is precise: the status bar menu remains a live pop-up while Kaname is performing the action the user selected, and that particular menu must not block the panel. Sheet-like dialogs follow a different path: they do not park a window at the menu layer, so `dialogPresent(pid:)` inspects the focused AX window and its first dialog child.

Accessibility reads use a short messaging timeout. If the target app is busy or wedged, accessibility returns “no dialog,” preserving the original pass-through behavior rather than introducing a new stall. The front-window selection logic prefers a reported focused window, then a main window, then the first window — an app reporting neither falls back safely instead of blocking.

```mermaid
flowchart TD
    Decision["Does this key press need to open or hide the panel?"] --> Own{"Is the visible pop-up owned by Kaname itself?"}
    Own -->|Yes| PassThrough["Do not block — the status menu needs the event."]
    Own -->|No| Dock{"Another process owns the menu window?"}
    Dock -->|Yes| Swallow["Block or adjust the decision."]
    Dock -->|No| Dialog{"Front app has an AXDialog or AXSheet?"}
    Dialog -->|Yes| Swallow
    Dialog -->|No| Evaluate["Evaluate the trigger normally."]
```

**Diagram sources**
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-L89)

### Concrete collision examples

| Chord | Category | Reported behavior |
|---|---|---|
| ⌘Space | Spotlight | Appears under **System hotkeys**; collision flagged if an app exposes the same combination. |
| ⌘⌥Space | Finder search window | Listed by name when recognized; unavailable otherwise. |
| ⌃Space | Input-source selection | Treated as a system shortcut regardless of whether Kaname matches it. |
| ⌘⇧3 / ⌘⇧4 / ⌘⇧5 / ⌘⇧6 | Screenshots | Recognized by name; listed as an external collision candidate. |
| ⌃⌘D | Dictionary lookup | Recognized by name; treated as an OS-owned shortcut. |
| ⌘M | Minimize | Included because macOS registers app/window operations as symbolic hotkeys too. |
| ⌘⌥M | Minimize all | Recognized by name. |
| ⌘Tab | Switch apps | Included even though it belongs to application navigation. |

**Section sources**
- [SystemHotkeyReader.swift:1-64](file://Kaname/Core/AX/SystemHotkeyReader.swift#L1-L64)
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-L89)
- [ConflictCenter.swift:34-200](file://Kaname/Core/Engine/ConflictCenter.swift#L34-L200)
- [SystemHotkeyNames.swift:1-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L1-L88)
- [FAQ.md:312-365](file://docs/en/FAQ.md#L312-L365)

## Panel Opening Sequence Without a Modifier Hold

The prompt asks specifically about opening without holding a modifier. That happens through a global hotkey rather than the modifier gesture. The relevant fields are `hotkeyTriggerEnabled`, `panelHotkey`, `searchHotkey`, and `switchHotkey`, plus the recorder’s swallow rules.

```mermaid
sequenceDiagram
    participant User as "User"
    participant Monitor as "KeyboardMonitor"
    participant Gate as "PopupGate"
    participant Engine as "ShortcutEngine"
    participant Panel as "PanelSession"
    participant Row as "RowRunner"

    User->>Monitor: Press configured hotkey
    Monitor->>Gate: Check visible pop-ups
    Gate-->>Monitor: false
    Monitor->>Engine: Deliver event
    Engine->>Panel: activate()
    Panel->>Panel: Rebuild session and rows
    Panel->>Engine: publishInputState()
    Engine->>Row: Update captured keys and key decoding
    Panel-->>User: Show catalog card + system hotkeys
```

**Diagram sources**
- [ShortcutEngine.swift:400-480](file://Kaname/Core/Engine/ShortcutEngine.swift#L400-L480)
- [PanelSession.swift:220-360](file://Kaname/Core/Engine/PanelSession.swift#L220-L360)
- [PopupGate.swift:38-63](file://Kaname/Core/Input/PopupGate.swift#L38-L63)

The panel includes the system hotkey section whenever that source contributes items. The group title comes from `L10n.groupSystemHotkeys`, and each item is presented alongside ordinary app-menu rows. A system row has no pressable element, so running it re-emits a diagnostic line indicating replay into the previously captured front application rather than treating it as a normal command invocation.

**Section sources**
- [AppSettingsModel.swift:216-320](file://Kaname/Core/Pure/AppSettingsModel.swift#L216-L320)
- [ShortcutEngine.swift:400-480](file://Kaname/Core/Engine/ShortcutEngine.swift#L400-L480)
- [PanelSession.swift:220-360](file://Kaname/Core/Engine/PanelSession.swift#L220-L360)
- [RowRunner.swift:320-335](file://Kaname/Core/Engine/RowRunner.swift#L320-L335)

## Diagnostics for Missing Accessibility and Misordered Karabiner Rules

### `DiagnosticsReporter.makeReport()`

`DiagnosticsReporter` is a main-actor object that builds a JSON snapshot from:

- `EngineState`.
- `SettingsStore.settings`.
- `UsageStore`.
- A supplied `frontmostBundleID` closure.

Important observable fields include `hasAccessibility`, `hasInputMonitoring`, `isListening`, `catalogSize`, `scanState`, `conflictCount`, `systemBindingCount`, `usageTracked`, `usageTotalPresses`, `favoriteCount`, `dataFolderPath`, `windowTitles`, `crashRecoveryErrors`, `actionMirrorError`, and `logLinesDropped`.

If settings serialization fails, the reporter does not abort the report. Instead it records a `settingsError` string inside the payload. This preserves the usefulness of a report produced on a machine where settings encoding is broken.

### `DiagnosticsReportBuilder.Input`

The builder takes a single parameter object rather than twenty-two arguments, which makes the report fully testable without constructing the engine. Its fields fall into four groups:

| Group | Example fields |
|---|---|
| Environment | `generatedAt`, `version`, `build`, `macOS`, `bundleID` |
| Engine visibility | `hasAccessibility`, `hasInputMonitoring`, `isListening`, `catalogSize`, `scanState` |
| Panel and search state | `panelSelectionIndex`, `panelRowCount`, `prefixText` |
| Persistence and failures | `settings`, `usageTracked`, `usageTotalPresses`, `favorites`, `dataFolder`, `crashRecoveryErrors`, `actionMirrorError`, `logLinesDropped` |

The report ends with one redaction pass performed by `DiagnosticsRedactor.jsonData(homePrefix:)`, replacing the real home directory with `~` and logging which fields were redacted.

### Log rotation and tailing

`FileLogStore` owns daily files on disk. It runs append, flush, rotation pruning, and retention on a private serial queue so that main-thread logging never introduces disk IO between a key press and the app receiving it.

`LogRotationPolicy` decides:

| Rule | Default behavior |
|---|---|
| Daily rollover | Open a new file named `kaname-YYYY-MM-DD.log`. |
| Retention | Drop days older than seven days. |
| Total size | Delete oldest days while the total exceeds 20 MB. |
| Per-day cap | Above 5 MB, downgrade to warning/error lines only. |
| Today protection | Never delete today’s own file. |

`LogTailResult` distinguishes three outcomes: readable lines, a missing day (normal), and unreadable content (permission or IO error). Distinguishing missing from unreadable matters because a crash report with an unreadable tail is evidence, while a missing tail is expected before the log has started writing.

### Diagnosing Karabiner reordering

The FAQ describes Karabiner as operating below Kaname’s event tap. A rule bound to the same physical key as the trigger will rewrite the event before Kaname sees it. Kaname’s mitigation is the `karabinerPanelSignalEnabled` switch, which writes the `kaname_panel` variable while the panel is shown and clears it on close or quit. The correct Karabiner condition is `variable_unless`, not `variable_if`.

The diagnostics path confirms the relevant facts through:

| Symptom | What to inspect |
|---|---|
| Panel never opens on the hotkey | `hasInputMonitoring`, `isListening`, `hotkeyTriggerEnabled`, `panelHotkey`, `systemBindingCount`. |
| Conflict row shows but activation feels stolen | Karabiner rule ordering; `karabinerPanelSignalEnabled`; the `kaname_panel` variable. |
| Log report looks incomplete | `logLinesDropped`, today’s file age, whether verbose logs are enabled, and `LogTailResult`. |
| Accessibility is involved | `hasAccessibility` plus `actionMirrorError` if action replay failed. |

**Section sources**
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [FileLogStore.swift:1-200](file://Kaname/Core/Services/FileLogStore.swift#L1-L200)
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)
- [LogTailResult.swift:1-29](file://Kaname/Core/Pure/LogTailResult.swift#L1-L29)
- [DiagModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)
- [FAQ.md:180-260](file://docs/en/FAQ.md#L180-L260)

## Debugging Workflow

### Step 1 — Confirm the trigger surface

1. Check `HotkeySpec` for the desired panel shortcut.
2. Verify `hotkeyTriggerEnabled` and `panelHotkey` match the intended gesture.
3. Confirm `KarabinerPanelSignalEnabled` is true unless the user explicitly disabled it.
4. Review the installed log level: `verboseDiagnostics` controls whether debug/verbose lines reach the file log.

### Step 2 — Inspect macOS collisions

Open **Settings → Conflicts** and look for a card where one of the items is the macOS system shortcut. The row should identify the system origin and mark the collision. If the symbol appears as a bare chord instead of a name, `SystemHotkeyNames.lookup` did not find the modifier/key pair — either the user changed it or it is not a tracked stock assignment.

### Step 3 — Check `PopupGate` interference

If a shortcut behaves correctly outside a menu but silently passes through or is rejected when a Dock menu is open, check whether another process owns a window at the pop-up menu layer. `PopupGate.menuPresent(excludingOwner:)` blocks in that case, unless the owning process is Kaname itself.

### Step 4 — Use the diagnostics export

Run the diagnostics export and attach the JSON file. Focus on:

| Field | Interpretation |
|---|---|
| `hasAccessibility` | False means accessibility-driven features cannot operate. |
| `hasInputMonitoring` | False means the key monitor is not active. |
| `isListening` | True means the engine is accepting events. |
| `systemBindingCount` | Number of symbolic hotkeys read from Carbon. |
| `scanState` | The canonical scan-state code used across file logs and the report. |
| `logLinesDropped` | Non-zero means the attached log has gaps. |
| `settingsError` | A serialization error inside the settings enrichment. |

The builder also adds `logCommand`, which is a `log show --last 10m` predicate using the bundle ID. Use that exact form to tail the current day’s log in Terminal.

### Step 5 — Tail the right file

The daily name is constructed by `LogRotationPolicy.fileName(for:now:)` with a date stamp parsed from `YYYY-MM-DD`. When searching for the moment a shortcut fired, prefer:

1. The last few minutes using the `logCommand`.
2. The latest `kaname-YYYY-MM-DD.log`.
3. `DiagnosticsReportBuilder.test` output when diagnosing a pure mapping problem.

For crashes, prefer the crash report’s log tail step. It uses `LogTailResult`, so a missing day is not falsely interpreted as a successful empty read.

```mermaid
flowchart TD
    Issue["Shortcut does not work"] --> Access{"hasAccessibility or hasInputMonitoring false?"}
    Access -->|Yes| Permission["Restore accessibility/input permission first."]
    Access -->|No| Listening{"isListening true?"}
    Listening -->|No| Listener["Investigate KeyboardMonitor state and launch-time registration."]
    Listening -->|Yes| Conflict{"Does Conflicts show macOS?"}
    Conflict -->|Yes| OSOwned["Do not expect Kaname to bind or disable the shortcut."]
    Conflict -->|No| Popup{"Visible pop-up from another process?"}
    Popup -->|Yes| Gate["PopupGate may have blocked or adjusted the event."]
    Popup -->|No| Karabiner{"Has a Karabiner rule rewritten the same physical key?"}
    Karabiner -->|Yes| Signal["Enable karabinerPanelSignalEnabled and add variable_unless kaname_panel = 1."]
    Karabiner -->|No| Log["Export diagnostics and grep today's log file by tag and time."]
```

[No sources needed since this diagram shows a conceptual debugging workflow, not actual code structure]

**Section sources**
- [FileLogStore.swift:1-200](file://Kaname/Core/Services/FileLogStore.swift#L1-L200)
- [LogRotationPolicy.swift:60-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L60-L148)
- [LogTailResult.swift:1-29](file://Kaname/Core/Pure/LogTailResult.swift#L1-L29)
- [DiagnosticsReporter.swift:36-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L36-L68)

## Troubleshooting Guide

| Problem | Likely cause | Resolution |
|---|---|---|
| A symbol displays as a bare chord | `SystemHotkeyNames.name` returned `nil`. | Check whether the chord was reassigned, renamed, or never a stock assignment. |
| A multi-stroke shortcut gets a system name | The table must reject sequences longer than one step. | Add a unit test covering the offending `KeyChord.steps.count`. |
| A conflict card lists macOS but clicking does nothing | macOS owns the shortcut. | Change it in **System Settings → Keyboard → Keyboard Shortcuts**. |
| Finder search or Spotlight appears confused | The chord collides with an enabled symbolic hotkey. | Choose a different chord or disable the macOS shortcut in system settings. |
| Panel opens but the front app also receives the key | The hotkey was not added to `updateKeyCapture()`. | Ensure `bindingEditor.onChange` calls swallowing logic. |
| Panel does not open while a Dock menu is visible | Another process owns the pop-up menu layer window. | Close the menu and retry; this is intended `PopupGate` behavior. |
| Diagnostics report has no settings section | Settings encoder threw, but the report kept going. | Inspect `settingsError` inside the exported JSON. |
| Attached log is shorter than expected | Either `logLinesDropped > 0`, daily-cap filtering, or retention pruned an older day. | Check `LogRotationPolicy.retentionDays`, `totalLimitBytes`, and `dailyFileLimitBytes`. |
| Crash report has no log tail | `LogTailResult.missing` is normal; `unreadable(reason)` is a permission or filesystem problem. | Investigate access permissions for the log directory. |
| ⌘ alone feels swallowed by Karabiner | Karabiner applies below the event tap. | Enable `karabinerPanelSignalEnabled` and add `variable_unless` for `kaname_panel = 1`. |

**Section sources**
- [SystemHotkeyNames.swift:56-88](file://Kaname/Core/Pure/SystemHotkeyNames.swift#L56-L88)
- [SystemHotkeyNamesTests.swift:40-59](file://Tests/KanameCoreTests/SystemHotkeyNamesTests.swift#L40-L59)
- [PopupGate.swift:1-89](file://Kaname/Core/Input/PopupGate.swift#L1-L89)
- [FileLogStore.swift:100-200](file://Kaname/Core/Services/FileLogStore.swift#L100-L200)
- [LogRotationPolicy.swift:85-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L85-L148)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [FAQ.md:180-365](file://docs/en/FAQ.md#L180-L365)

## Conclusion

The repository models two independent shortcut systems with one collision signal:

- A user’s `HotkeySpec` is a persisted virtual key plus modifier set, wired through `ShortcutEngine` into `KeyboardMonitor`, panel activation, row actions, and key capture.
- macOS’ symbolic hotkeys are read-only data produced by `SystemHotkeyReader` and named only by `SystemHotkeyNames` when the exact stock assignment is present.

Neither mechanism can replace an Apple-assigned shortcut. The collision boundary is therefore purely informational: both the app-level item and the system shortcut are marked as conflicting. Where presentation and input flow diverge, `PopupGate` protects menus and dialogs at the window-server and accessibility layers rather than guessing ownership.

For troubleshooting, the strongest signals are in the JSON diagnostics report and the daily log file. The report answers the accessibility, listening, catalog-size, conflict-count, and system-binding-count questions in one payload, while `LogRotationPolicy` and `FileLogStore` keep the timeline bounded, daily, and tailable. When Karabiner is involved, the variable-based panel signal remains the supported interface because Kaname observes above the driver-level rewrite it cannot reorder.