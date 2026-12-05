# Project Overview & Quick Start

<cite>
**Referenced Files in This Document**   
- [README.md](file://README.md)
- [ARCHITECTURE.md](file://docs/en/ARCHITECTURE.md)
- [PERMISSIONS.md](file://docs/en/PERMISSIONS.md)
- [PRIVACY.md](file://docs/en/PRIVACY.md)
- [TROUBLESHOOTING.md](file://docs/en/TROUBLESHOOTING.md)
- [Package.swift](file://Package.swift)
- [scripts/Info.plist](file://scripts/Info.plist)
- [scripts/install.sh](file://scripts/install.sh)
- [scripts/build_release.sh](file://scripts/build_release.sh)
- [Distribution/kaname.rb](file://Distribution/kaname.rb)
- [Kaname/Core/AX/CatalogLoader.swift](file://Kaname/Core/AX/CatalogLoader.swift)
- [Kaname/Core/Engine/ShortcutEngine.swift](file://Kaname/Core/Engine/ShortcutEngine.swift)
- [Kaname/Core/Input/KeyboardMonitor.swift](file://Kaname/Core/Input/KeyboardMonitor.swift)
- [Kaname/Core/Services/UpdateChecker.swift](file://Kaname/Core/Services/UpdateChecker.swift)
</cite>

## Table of Contents

1. [What Kaname Is For](#what-kaname-is-for)
2. [System Requirements and Licensing](#system-requirements-and-licensing)
3. [Installation Path](#installation-path)
4. [Architecture at a Glance](#architecture-at-a-glance)
5. [Where Kaname Fits Among Keyboard Utilities](#where-kaname-fits-among-keyboard-utilities)
6. [First-Run Walkthrough](#first-run-walkthrough)
7. [Practical Examples](#practical-examples)
8. [What Kaname Does Not Do](#what-kaname-does-not-do)
9. [Where to Go Next](#where-to-go-next)

## What Kaname Is For

Kaname is a macOS menu-bar agent that answers one question: once I have pressed a modifier, what can the active app do next? Instead of maintaining per-application shortcut packs or editing configuration files, it reads the frontmost app's menu bar through macOS Accessibility and displays every command — including chords, disabled items, conflicts, and items with no key equivalent — in a persistent panel. The same keyboard-driven interface also provides tokenized and pinyin-aware search, global combo lookup, Markdown export, conflict detection, usage statistics, and an automation surface that presses rows without keeping the panel open while you browse them.

The product exists because many keyboard tools either remap keys globally, require explicit shortcut maps for every app, or are too invasive to coexist safely with other utilities. Kaname observes first, then optionally triggers exactly one action. When the user completes a shortcut, the panel closes and the normal event continues to the active app instead of being swallowed.

[No sources needed since this section states the product purpose rather than analyzing specific implementation lines]

## System Requirements and Licensing

| Requirement | Value | Notes |
| --- | --- | --- |
| Operating system | macOS 14.0 Sonoma or later | Declared as `macOS(.v14)` in the pure library platform target and as `sonoma` in the Homebrew cask; both mirror the bundle's minimum-system setting. |
| User interface | Menu bar agent | The bundle sets `LSUIElement = true`, so the process stays alive without a Dock icon unless explicitly enabled. |
| Permissions | Accessibility required | Needed for AX menu scanning, running menu commands, and installing the session-level global hotkey tap. Input Monitoring is an optional fallback on systems where Accessibility alone does not deliver events. |
| Networking | Optional, manual only | The update check is the only outbound request, and it runs only when the user chooses to check. |
| Dependencies | Zero third-party frameworks beyond AppKit, Foundation and standard system libraries | Distribution includes the DMG and Homebrew cask but no client-side dependency manager. |
| License | GPL-2.0 | Stated with the version line in the repository overview. |
| Privileges | Standard user account | The install script uses `sudo` only if the destination directory is unwritable, and refuses installation into paths such as `/.app`. |
| Architecture | Universal build, Apple Silicon supported | The cask accepts `arm64`; Intel support is declined by policy even though the cask notes the produced DMG is universal. |

The license, minimum macOS version and bundle identifier (`com.suliveevil.kaname`) are authoritative where they appear in the project metadata and documentation.

**Section sources**
- [README.md:25-25](file://README.md#L25-L25)
- [Package.swift:4-16](file://Package.swift#L4-L16)
- [Distribution/kaname.rb:24-24](file://Distribution/kaname.rb#L24-L24)
- [scripts/Info.plist:60-60](file://scripts/Info.plist#L60-L60)
- [PERMISSIONS.md:23-24](file://docs/en/PERMISSIONS.md#L23-L24)
- [PRIVACY.md:89-100](file://docs/en/PRIVACY.md#L89-L100)
- [scripts/install.sh:1-13](file://scripts/install.sh#L1-L13)

## Installation Path

### Archive to signed application

A downloaded archive contains the `.dmg` produced by the release script. Opening it shows `Kaname.app` and a link to `/Applications`. On the first launch, Gatekeeper blocks the locally signed binary; macOS asks the user to approve it under **Privacy & Security**, or the user can choose **Open Anyway**. Approving once is enough for that signing identity.

```mermaid
flowchart TD
    Download["Download Kaname-<version>.dmg"] --> OpenDMG["Open disk image"]
    OpenDMG --> DragApp["Drag Kaname.app to /Applications"]
    DragApp --> FirstLaunch["Launch Kaname.app"]
    FirstLaunch --> Gatekeeper{"Gatekeeper approval"}
    Gatekeeper -->|Approved| LaunchMenu["Launched as menu bar agent"]
    Gatekeeper -->|Not approved| ManualApprove["Privacy & Security → Open Anyway"]
    ManualApprove --> FirstLaunch
    LaunchMenu --> AskPermission{"Accessibility granted?"}
    AskPermission -->|Yes| Ready["Panel available"]
    AskPermission -->|No| PermissionGuide["Permission guide opens"]
    PermissionGuide --> Grant["Grant Accessibility in System Settings"]
    Grant --> Ready
```

**Diagram sources**
- [Distribution/kaname.rb:1-63](file://Distribution/kaname.rb#L1-L63)
- [PRIVACY.md:89-100](file://docs/en/PRIVACY.md#L89-L100)
- [TROUBLESHOOTING.md:138-145](file://docs/en/TROUBLESHOOTING.md#L138-L145)

The CLI path is intended for developers. It can produce a Release app directly, or ask the developer script to build it first:

- `scripts/build_swiftc.sh Release` builds the app from source on hosts where the full Xcode toolchain cannot be used.
- `scripts/build_release.sh` builds, stamps the commit into the bundle, signs, optionally notarizes and packages a DMG.
- `scripts/install.sh` stages the new copy under `/Applications/Kaname.app.new`, verifies its signature, backs up the current bundle, swaps it in and launches it. If anything fails between removal and replacement, the backup is restored.

`install.sh` refuses to install an ad-hoc build because the code hash changes on every compile and macOS therefore treats each one as a new application. A stable identity — `Kaname Local` or a Developer ID certificate — keeps the accessibility grant across rebuilds.

For Homebrew distribution, the template at `Distribution/kaname.rb` declares Sonoma, Apple Silicon, the DMG URL and uninstall behaviour. The rendered cask is generated during release publication rather than committed with a live version number.

```mermaid
flowchart LR
    Source["Source tree"] --> BuildRelease["build_release.sh"]
    BuildRelease --> Sign["Codesign and optional notarize"]
    Sign --> DMG["Kaname-<version>.dmg"]
    Source --> SwiftcBuild["build_swiftc.sh Release"]
    SwiftcBuild --> LocalApp["/Applications/Kaname.app (local use)"]
    DMG --> InstallScript["install.sh"]
    LocalApp --> InstallScript
    InstallScript --> Verified["codesign --verify"]
    Verified --> Swap["Stage → verify → backup → swap"]
    Swap --> Running["Kaname.app launched"]
    Template["Distribution/kaname.rb"] --> Cask["brew install --cask kaname"]
```

**Diagram sources**
- [scripts/build_release.sh:1-80](file://scripts/build_release.sh#L1-L80)
- [scripts/install.sh:1-50](file://scripts/install.sh#L1-L50)
- [Distribution/kaname.rb:1-63](file://Distribution/kaname.rb#L1-L63)

**Section sources**
- [README.md:1-24](file://README.md#L1-L24)
- [scripts/build_release.sh:81-230](file://scripts/build_release.sh#L81-L230)
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)
- [scripts/Info.plist:38-51](file://scripts/Info.plist#L38-L51)
- [Distribution/kaname.rb:24-63](file://Distribution/kaname.rb#L24-L63)

## Architecture at a Glance

Kaname's architecture separates three concerns:

1. **Observation.** `KeyboardMonitor` installs a session-level global hotkey tap on a dedicated run loop thread, while `CatalogLoader` walks the active application's Accessibility menu tree off the main thread.
2. **Decision.** Pure logic under `Core/Pure` — chord parsing, prefix matching, ordering, conflict classification, search ranking and Markdown export — has no AppKit dependency and is unit tested.
3. **Presentation.** SwiftUI panels, the HUD, settings window and status item read published state from `ShortcutEngine`. They never perform scans or press keys directly.

```mermaid
graph TB
    User["User holding a modifier"] --> Monitor["KeyboardMonitor<br/>session event tap"]
    Monitor --> Engine["ShortcutEngine"]
    Frontmost["Frontmost application"] --> Catalog["CatalogLoader<br/>Accessibility menu scan"]
    Catalog --> Engine
    ConfigFiles["Third-party config files<br/>read-only"] --> Coordinator["CatalogCoordinator"]
    Coordinator --> Engine
    Engine --> PanelSession["Panel session"]
    Engine --> SearchSession["Search palette"]
    Engine --> Runner["RowRunner"]
    PanelSession --> View["Overlay views"]
    SearchSession --> View
    Runner --> AXPress["AXPress via MenuTrigger"]
    Runner --> Replay["ShortcutInjector<br/>HID replay"]
```

**Diagram sources**
- [Kaname/Core/Engine/ShortcutEngine.swift:1-60](file://Kaname/Core/Engine/ShortcutEngine.swift#L1-L60)
- [Kaname/Core/AX/CatalogLoader.swift:1-60](file://Kaname/Core/AX/CatalogLoader.swift#L1-L60)
- [Kaname/Core/Input/KeyboardMonitor.swift:1-60](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L60)
- [ARCHITECTURE.md:1-60](file://docs/en/ARCHITECTURE.md#L1-L60)

The important behavioral boundaries are:

- Scanning is observational and concurrent, capped at two scans, with a 1.5-second deadline per call. A slow or hung app falls back to the cached snapshot or the built-in catalog.
- The event tap runs off the main thread and hands events to the engine through a bounded mailbox rather than one asynchronous hop per keystroke.
- The panel has no idle timer. It remains until the user completes a shortcut, presses Esc, toggles the view off, clicks outside it or switches away from its owner application.
- Nothing leaves the machine except an update check the user deliberately initiated.
- A corrupt settings file is preserved instead of overwritten.
- Accessibility is the only hard permission; screen recording, automation and full-disk access are not requested.

**Section sources**
- [Kaname/Core/AX/CatalogLoader.swift:1-120](file://Kaname/Core/AX/CatalogLoader.swift#L1-L120)
- [Kaname/Core/Input/KeyboardMonitor.swift:1-160](file://Kaname/Core/Input/KeyboardMonitor.swift#L1-L160)
- [Kaname/Core/Services/UpdateChecker.swift:1-111](file://Kaname/Core/Services/UpdateChecker.swift#L1-L111)
- [ARCHITECTURE.md:61-95](file://docs/en/ARCHITECTURE.md#L61-L95)
- [PRIVACY.md:1-88](file://docs/en/PRIVACY.md#L1-L88)
- [PERMISSIONS.md:100-147](file://docs/en/PERMISSIONS.md#L100-L147)

## Where Kaname Fits Among Keyboard Utilities

The table below describes positioning from feature scope rather than claiming completeness. Many of these tools cover overlapping ground; Kaname focuses specifically on discovering what a visible menu says an application can do next.

| Utility | Primary job | How Kaname differs |
| --- | --- | --- |
| Karabiner-Elements | Low-level key transformation and rule-based routing | Kaname does not edit key mappings. It can signal whether a panel is open, which lets users restrict Karabiner rules accordingly. |
| skhd | Simple, file-based global hotkeys | Kaname derives commands from running applications; skhd requires one explicit binding per command. |
| Keyboard Maestro | Macro workflow engine with triggers and actions | Kaname does not run macro workflows. It lists what already exists in menus and external shortcut sources. |
| BetterTouchTool | Gesture, trigger and automation layer for menus, apps and hardware | Kaname reads shortcuts from BTT's SQLite store for conflict visibility; the data is read-only. |
| Hammerspoon | Lua-powered desktop automation | Kaname parses `init.lua` hotkey bindings for discovery and conflict analysis, but does not execute Hammerspoon scripts. |
| Alfred | Launcher and search with bundled hotkey definitions | Kaname's search palette is scoped to menu shortcuts and returns who owns a combination or whether it is free; Alfred is primarily an application runner and launcher. |
| Native macOS gestures | Built-in system hotkeys | Kaname reports those alongside app shortcuts, names their system source and marks shadowing conflicts rather than overriding them. |

In short: Karabiner, skhd, Keyboard Maestro, BetterTouchTool and Hammerspoon generally change or add input behavior. Kaname shows what is already reachable through the active menu, detects collisions between layers, and may optionally press a single menu element once the panel is dismissed.

[No sources needed since this table describes functional positioning across multiple tools without quoting specific code]

## First-Run Walkthrough

### 1. Install the app

Install from the DMG, or use the developer install script. The installed binary must carry a stable signature; otherwise macOS will ask again for every rebuild.

### 2. Grant Accessibility

When the panel or the event tap starts, macOS asks for Accessibility. This permission is required because the app must read another app's menu elements and, after choosing a row, press that element. Without it, the panel does not appear and the event tap cannot be installed.

If the checkbox looks checked but the app still reports missing permissions, remove the stale entry from **System Settings → Privacy & Security → Accessibility** and relaunch. A reset works, but it removes all accessibility grants for the application; grant them again afterwards.

### 3. Let Kaname scan the frontmost app

Once the panel is reachable, it reads the current application's menu bar recursively. Each node contributes its title, key equivalent, enabled state and position in the menu tree. Items with no key equivalent still appear; their button is the command itself. If the active app exposes no usable menu bar, Kaname fills gaps from the built-in catalog unless that fallback is disabled.

### 4. Summon the panel

Hold the configured modifier long enough for the gesture to fire. Alternatives include double-tapping the trigger key and any saved global hotkey. The panel always opens on the complete combinations — for example ⌘C — because the initial trigger press is not a filter token.

### 5. Narrow and act

While the panel is open, pressing a modifier adds it to the ordered filter. Ticking a modifier chip keeps it in effect; releasing the key leaves that condition active. After at least one filter token, a bare letter narrows further. Use ↑/↓ to select a menu item, Enter to copy it and Space to run it. Complete a shortcut and the panel closes; Esc closes it without triggering.

### 6. Open Settings

Click the gear icon in the title bar or use the saved settings key. The seven tabs are General, Trigger, Appearance, Statistics, Conflicts, Permissions and About. From there, confirm the recorded trigger and action keys, enable diagnostics, review conflicts and inspect the permissions page.

### 7. Verify everything is working

Confirm that the event tap reports active, that Accessibility is marked granted, and that an empty result means the front app genuinely has no readable menu bar rather than a tap failure.

```mermaid
sequenceDiagram
    participant User as "User"
    participant App as "Kaname.app"
    participant System as "System Settings"
    participant Target as "Active Application"
    participant Panel as "Panel Session"
    participant Catalog as "CatalogLoader"

    User->>App: "Launch Kaname"
    App->>System: "Request Accessibility"
    System-->>App: "Granted or Denied"
    App->>App: "Install global event tap"
    App->>Target: "Begin Accessibility scan"
    Target-->>App: "Menu bar nodes"
    App->>Panel: "Publish menu list"
    User->>Panel: "Hold modifier"
    Panel-->>User: "Show complete combinations"
    User->>Panel: "Narrow with modifiers and letters"
    User->>Panel: "Select and run"
    Panel->>Target: "Press selected menu item"
    Note over Panel,Target: "Shortcut continues to the app when completed"
```

**Diagram sources**
- [Kaname/Core/AX/CatalogLoader.swift:60-120](file://Kaname/Core/AX/CatalogLoader.swift#L60-L120)
- [Kaname/Core/Engine/ShortcutEngine.swift:60-140](file://Kaname/Core/Engine/ShortcutEngine.swift#L60-L140)
- [PERMISSIONS.md:1-40](file://docs/en/PERMISSIONS.md#L1-L40)
- [TROUBLESHOOTING.md:146-200](file://docs/en/TROUBLESHOOTING.md#L146-L200)

**Section sources**
- [README.md:1-77](file://README.md#L1-L77)
- [PERMISSIONS.md:1-72](file://docs/en/PERMISSIONS.md#L1-L72)
- [TROUBLESHOOTING.md:146-200](file://docs/en/TROUBLESHOOTING.md#L146-L200)

## Practical Examples

### Hold ⌘ to see ⌘C

Open the menu bar in the active application and hold ⌘. The panel does not start filtering on ⌘; it opens the complete list of combinations that begin with it. If ⌘C belongs to the frontmost app, it appears as one complete row. Releasing ⌘ keeps the filter only if the modifier was latched rather than merely released before the panel closed its decision.

### Press F after ⌃ to narrow to ⌃F

With the panel open, press ⌃. That becomes the first filter token. Release it. Now press `f`. The query becomes ⌃F, and only rows carrying both survive. Keypress order matters because the modifier queue is ordered; ⌆ followed by `f` keeps a different subset than the reverse.

### Follow ⌘K ⌘C with breadcrumb backtracking

A multi-stroke shortcut descends one level at a time. The panel keeps the currently resolved prefix visible, usually as a breadcrumb, so the user knows how deep they are. Backspacing removes the last filter token first and then retreats one stroke. Esc closes the panel and clears future scans; navigating past a chord that has no match leaves the panel open so the user can still pick another row.

### Look up a combination in search

Open the search palette and type `cmd shift 4`, `⌘⇧4` or `opt cmd t`. Kaname answers with the owning application, its menu path and whether the combination is free. This avoids the misleading impression that “nothing matched” means the front app has no scanner or no permission. Return closes the palette and performs the menu action against the scoped application.

### Export the visible results as Markdown

From the search palette, press the export button. Kaname saves Markdown containing the currently shown matches, grouped by menu and separated into Shortcut and Action columns. If the field is empty, the scoped application's complete sheet is exported. Unavailable rows remain marked. The palette itself has no copy button; copying comes from the panel.

### Resolve a conflict

A warning mark means more than one layer claims the same combination. The Conflict tab lists the finding's type and its likely winner instead of an ambiguous severity. Type values include menu-order overlap, a system shortcut shadowing a menu item, cross-tool shadowing and self-conflict within one third-party tool. Only the related-app filter and rescan touch scanned data; viewing does not walk menus again.

### Review usage statistics

Per-command statistics live under `bundleID|chord`. They record counts and last-used timestamps for menu items and system shortcuts separately. The statistics list sorts by shortcut, app or command and persists the chosen order. The same chord appearing twice is two rows: one for each owning context. Counts are capped at 800 entries and stored as JSON.

[No sources needed since these scenarios describe end-user interactions stated in the feature table and privacy documentation]

## What Kaname Does Not Do

| Claim | Reality |
| --- | --- |
| Stores raw key events or typed text | Key events are observed temporarily in memory while a surface needs them. Settings, statistics and diagnostics contain neither raw events nor typed characters. |
| Runs a network server | There is no listener and no background service. The only network request is the GitHub update check started by the user. |
| Uses a web view | The entire UI is AppKit/SwiftUI; the architecture document explicitly removed the browser-style window in favor of the integrated palette. |
| Remaps or reorders the global keyboard map | The app observes input and consumes only the keys it needs. A completed shortcut closes the panel and passes through to the active application. |
| Requires a separate daemon or helper app | The menu bar agent performs scanning, routing, persistence and presentation itself. The cask's uninstall stanza mentions a legacy login item but the documented registration path is SMAppService. |
| Grants Full Disk Access or Screen Recording | The app reads only its own Application Support folder, export targets chosen by the user, and third-party configuration files opened read-only. |
| Claims absolute certainty about every cross-process key | The live shortcut test tags findings as confirmed, informative or inconclusive. One real keystroke is watched; a guess is never presented as fact. |
| Guarantees that every app menu is instantly readable | Some applications report no menu bar, lazily construct menus, hide them behind fullscreen mode or auto-hide, or respond slowly. The app degrades to the cached scan or built-in catalog rather than blocking indefinitely. |

**Section sources**
- [ARCHITECTURE.md:61-95](file://docs/en/ARCHITECTURE.md#L61-L95)
- [PRIVACY.md:1-114](file://docs/en/PRIVACY.md#L1-L114)
- [PERMISSIONS.md:41-99](file://docs/en/PERMISSIONS.md#L41-L99)
- [TROUBLESHOOTING.md:101-137](file://docs/en/TROUBLESHOOTING.md#L101-L137)

## Where to Go Next

| Topic | Purpose |
| --- | --- |
| Installation | Read the archive-to-DMG flow, Homebrew caveats and the developer install script contract. |
| Terminology | Learn the difference between a trigger, filter token, chord stroke, bound key, run key and injected event. |
| Functional Reference | The complete behavior of triggers, filters, panel placement, pagination, search terms, export, statistics, conflicts and settings. |
| Permissions | Exactly which permission is required, why it is tied to the signing identity and how to recover a stale grant. |
| Privacy | Every read, write and consumed key, plus what travels off the machine. |
| Troubleshooting | Log categories, grep keywords and recovery steps for taps, permissions, conflicts, menu bars and sleep. |
| Development Guide | The pure layer, concurrency model, test coverage, signing, building without Xcode and release packaging. |
| Architecture | The full runtime view, data flow, catalog merge, system hotkey handling and known limitations. |

These links point readers forward without repeating the quick-start walkthrough.

[No sources needed since this section indexes topics rather than analyzing specific code lines]