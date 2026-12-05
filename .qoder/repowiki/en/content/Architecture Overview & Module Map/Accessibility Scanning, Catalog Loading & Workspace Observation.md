# Accessibility Scanning, Catalog Loading & Workspace Observation

<cite>
**Referenced Files in This Document **
- [MenuScanner.swift](file://Kaname/Core/AX/MenuScanner.swift)
- [CatalogLoader.swift](file://Kaname/Core/AX/CatalogLoader.swift)
- [AppContextService.swift](file://Kaname/Core/AX/AppContextService.swift)
- [AppDirectory.swift](file://Kaname/Core/AX/AppDirectory.swift)
- [SystemHotkeyReader.swift](file://Kaname/Core/AX/SystemHotkeyReader.swift)
- [WorkspaceObservation.swift](file://Kaname/Core/AX/WorkspaceObservation.swift)
- [PermissionCenter.swift](file://Kaname/Core/AX/PermissionCenter.swift)
- [AppPermissions.swift](file://Kaname/Core/AX/AppPermissions.swift)
- [SettingsWindowLocator.swift](file://Kaname/Core/AX/SettingsWindowLocator.swift)
- [WindowGeometry.swift](file://Kaname/Core/AX/WindowGeometry.swift)
- [AXValueReader.swift](file://Kaname/Core/AX/AXValueReader.swift)
- [MenuScanCache.swift](file://Kaname/Core/AX/MenuScanCache.swift)
- [BuiltInCatalog.swift](file://Kaname/Core/Pure/BuiltInCatalog.swift)
- [MenuContentPolicy.swift](file://Kaname/Core/Pure/MenuContentPolicy.swift)
- [MenuCachePolicy.swift](file://Kaname/Core/Pure/MenuCachePolicy.swift)
- [MenuShortcutModifiers.swift](file://Kaname/Core/Pure/MenuShortcutModifiers.swift)
- [MenuTrigger.swift](file://Kaname/Core/AX/MenuTrigger.swift)
- [CatalogCoordinator.swift](file://Kaname/Core/Engine/CatalogCoordinator.swift)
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

Kaname's AX scanning subsystem builds a command catalog from the operating system's Accessibility menu-bar tree. Instead of only matching typed keyboard input, it discovers the actual menus a running application exposes and turns them into selectable rows backed by a stable shortcut chord. When the live tree is unavailable, the subsystem falls back to a previously cached scan, a hidden-menu-bar stand-in, or the bundled built-in catalog, depending on policy and request settings.

The design separates three concerns:

| Concern | Primary type | Responsibility |
| --- | --- | --- |
| Live access | `MenuScanner`, `AXValueReader` | Walk an application's menu bar and read attributes safely off the main thread. |
| Lifecycle orchestration | `CatalogLoader`, `CatalogCoordinator` | Choose the app, gate and time-limit scans, merge caches and catalogs, publish results. |
| Persistence and policies | `MenuScanCache`, `MenuContentPolicy`, `MenuCachePolicy`, `MenuShortcutModifiers` | Decide what content a node holds, when a cache entry is usable, and how raw modifier bits become Kaname modifiers. |

`CatalogLoader.load()` is the single documented entry point. It constructs a per-app cache key, claims the newest request token, takes at most one of two concurrent slots, restores an in-memory or disk snapshot before walking the menu bar, persists real scans, and returns either a walk result, a stand-in scan, or the built-in catalog according to `CatalogSnapshot.state`.

## Project Structure

The subsystem lives under `Kaname/Core/AX` for live OS access, under `Kaname/Core/Pure` for decision types, under `Kaname/Core/Engine` for coordination, and under `Kaname/Core/Storage` for persistence boundaries.

```mermaid
graph TB
    subgraph "Live Access"
        MenuScanner["MenuScanner"]
        AXValueReader["AXValueReader"]
        AppContextService["AppContextService"]
        AppDirectory["AppDirectory"]
        SystemHotkeyReader["SystemHotkeyReader"]
        WorkspaceObservation["WorkspaceObservation"]
        PermissionCenter["PermissionCenter"]
        AppPermissions["AppPermissions"]
        SettingsWindowLocator["SettingsWindowLocator"]
        WindowGeometry["WindowGeometry"]
        MenuScanCache["MenuScanCache"]
        MenuTrigger["MenuTrigger"]
    end

    subgraph "Pure Policy"
        MenuContentPolicy["MenuContentPolicy"]
        MenuCachePolicy["MenuCachePolicy"]
        MenuShortcutModifiers["MenuShortcutModifiers"]
        BuiltInCatalog["BuiltInCatalog"]
    end

    subgraph "Orchestration"
        CatalogLoader["CatalogLoader"]
        CatalogCoordinator["CatalogCoordinator"]
    end

    MenuScanner --> AXValueReader
    CatalogLoader --> MenuScanner
    CatalogLoader --> MenuScanCache
    CatalogLoader --> BuiltInCatalog
    CatalogLoader --> MenuCachePolicy
    CatalogLoader --> MenuContentPolicy
    CatalogLoader --> MenuShortcutModifiers
    CatalogCoordinator --> CatalogLoader
    CatalogCoordinator --> MenuCachePolicy
    AppContextService --> WorkspaceObservation
    AppDirectory --> WorkspaceObservation
    AppPermissions --> PermissionCenter
    WindowGeometry --> AXValueReader
```

**Diagram sources **
- [CatalogLoader.swift:1-120](file://Kaname/Core/AX/CatalogLoader.swift#L1-L120)
- [MenuScanner.swift:1-60](file://Kaname/Core/AX/MenuScanner.swift#L1-L60)
- [AppContextService.swift:1-30](file://Kaname/Core/AX/AppContextService.swift#L1-L30)
- [WorkspaceObservation.swift:1-38](file://Kaname/Core/AX/WorkspaceObservation.swift#L1-L38)
- [MenuScanCache.swift:1-60](file://Kaname/Core/AX/MenuScanCache.swift#L1-L60)

**Section sources**
- [CatalogLoader.swift:1-60](file://Kaname/Core/AX/CatalogLoader.swift#L1-L60)
- [MenuScanner.swift:1-60](file://Kaname/Core/AX/MenuScanner.swift#L1-L60)
- [AppContextService.swift:1-78](file://Kaname/Core/AX/AppContextService.swift#L1-L78)

## Core Components

### MenuScanner

`MenuScanner.scan(pid:bundleID:showAppleMenu:)` performs one complete menu-bar walk and returns a non-isolated `ScannedMenu`. The caller places it on a background queue; the returned value contains `BindingItem` arrays plus raw `AXUIElement` handles owned by that call site.

The walk follows this sequence:

1. Check `AXIsProcessTrusted()`. A denied process produces `.permissionDenied`, not an ambiguous empty list.
2. Create the application element and set a 0.35 second messaging timeout so a busy target cannot hang the walk forever.
3. Read `kAXMenuBarAttribute`. Missing data without a denial means `.menuBarUnavailable`.
4. Enumerate top-level menu-bar items through `AXValueReader.children(of:)`.
5. Skip the Apple menu unless explicitly requested.
6. For each dropdown, classify the menu with `MenuContentPolicy`, then collect shortcut-bearing items up to the class-decided limit.
7. If more than 2,500 items were produced, emit a warning instead of silently truncating a user's menu.
8. Return `.noMenus` when the list is still empty and `.ok` otherwise.

`MenuScanner.element(atAxPath:pid:expectingTitle:)` re-walks a saved `axPath` string into a live element for pressing. Because `AXUIElement` values cannot be serialized across process restarts, the persisted entry stores indices only and resolves them again against the recorded `pid` when the user selects a row.

```mermaid
flowchart TD
    Start(["MenuScanner.scan"]) --> Trusted{"AXIsProcessTrusted()?"}
    Trusted -->|No| Deny["Return .permissionDenied"]
    Trusted -->|Yes| Create["Create AX application element"]
    Create --> Timeout["Set messaging timeout"]
    Timeout --> MenuBar{"MenuBar attribute?"}
    MenuBar -->|No| Unavailable["Return .menuBarUnavailable"]
    MenuBar -->|Yes| Iterate["Enumerate top-level menu items"]
    Iterate --> Apple{"Apple menu and disabled?"}
    Apple -->|Yes| Skip["Skip item"]
    Apple -->|No| Classify["Classify menu with MenuContentPolicy"]
    Classify --> Collect["Collect children up to decision limit"]
    Collect --> Cap{"More than 2500 items?"}
    Cap -->|Yes| Warn["Log truncation warning"]
    Cap -->|No| Result["Build ScannedMenu"]
    Warn --> Result
    Skip --> More{"More items?"}
    More -->|Yes| Iterate
    More -->|No| Empty{"Any items collected?"}
    Empty -->|No| NoMenus["Return .noMenus"]
    Empty -->|Yes| Ok["Return .ok"]
```

**Diagram sources **
- [MenuScanner.swift:30-95](file://Kaname/Core/AX/MenuScanner.swift#L30-L95)
- [MenuContentPolicy.swift:115-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L115-L125)
- [AXValueReader.swift:50-106](file://Kaname/Core/AX/AXValueReader.swift#L50-L106)

**Section sources**
- [MenuScanner.swift:1-200](file://Kaname/Core/AX/MenuScanner.swift#L1-L200)

### CatalogLoader

`CatalogLoader` owns the in-memory snapshot map, the concurrent scan queues, the admission slot semaphore, and the latest-request gate. Its public path is `load(app:language:includeBuiltIn:showAppleMenu:force:)`, which returns a `CatalogSnapshot`.

Important state and timing:

| Member | Purpose |
| --- | --- |
| `scanQueue` | Concurrent serial boundary for all cache reads and writes. |
| `scanSlots` | Limits outstanding walks to two. |
| `elementQueue` | Resolves single-row paths without waiting behind a full scan. |
| `timeToLive` | In-memory snapshots survive 20 seconds within one session. |
| `scanDeadline` | Any request unfulfilled after 1.5 seconds receives a cache or built-in answer. |
| `requestGate` | Only the newest `begin()` token is allowed to publish its result. |

When `invalidateMemory()` runs, the whole barrier executes alone under `scanQueue.async(flags: .barrier)` so no in-flight scan can write after the map is cleared. `invalidateAll()` clears memory and calls `MenuScanCache.invalidateAll()`.

The internal `scan(_:)` method applies these rules in order:

1. Compute the current `MenuCachePolicy.fingerprint(showAppleMenu:)`.
2. If not forced and Accessibility is available, return a live in-memory snapshot younger than 20 seconds.
3. Otherwise ask `MenuScanCache.load(identity:fingerprint:)`. Success restores a recent entry quickly.
4. Call `MenuScanner.scan(...)`.
5. Persist only when `hasMenuBar && !items.isEmpty`; a built-in fallback must never be written back as if it came from the live tree.
6. Fall back in this priority: readable menu bar → hidden-menu-bar stand-in → built-in catalog when permitted → empty catalog.

```mermaid
sequenceDiagram
    participant Caller as "Caller"
    participant Loader as "CatalogLoader"
    participant Gate as "Request Gate"
    participant Queue as "scanQueue"
    participant Cache as "MenuScanCache"
    participant Scanner as "MenuScanner"
    participant BuiltIn as "BuiltInCatalog"

    Caller->>Loader: "load(app, language, includeBuiltIn, showAppleMenu, force)"
    Loader->>Gate: "begin()"
    Loader->>Queue: "async with capped slots"
    Queue->>Gate: "decide isCurrent(token)"
    alt Cached within time-to-live
        Queue->>Cache: "load(identity, fingerprint)"
        Cache-->>Queue: "Entry or miss"
        Queue->>Loader: "Return cached Snapshot"
    else Cache miss or first scan
        Queue->>Scanner: "scan(pid, bundleID, showAppleMenu)"
        Scanner-->>Queue: "ScannedMenu"
        Queue->>Cache: "save(identity, fingerprint, items)"
        alt hasMenuBar and items
            Queue->>Loader: "Full Snapshot"
        else bar unavailable with stand-in
            Queue->>Cache: "loadStandIn(...)"
            Cache-->>Queue: "Stand-in Entry"
            Queue->>Loader: "Stand-in Snapshot"
        else includeBuiltIn enabled
            Queue->>BuiltIn: "items(language)"
            BuiltIn-->>Queue: "Fallback BindingItems"
            Queue->>Loader: "Built-in Snapshot"
        else nothing usable
            Queue->>Loader: "Empty Snapshot"
        end
    else Deadline reached
        Queue->>Loader: "fallbackSnapshot(request)"
    end
    Loader-->>Caller: "CatalogSnapshot"
```

**Diagram sources **
- [CatalogLoader.swift:120-220](file://Kaname/Core/AX/CatalogLoader.swift#L120-L220)
- [CatalogLoader.swift:220-360](file://Kaname/Core/AX/CatalogLoader.swift#L220-L360)
- [MenuScanCache.swift:60-140](file://Kaname/Core/AX/MenuScanCache.swift#L60-L140)

**Section sources**
- [CatalogLoader.swift:1-220](file://Kaname/Core/AX/CatalogLoader.swift#L1-L220)
- [CatalogLoader.swift:220-434](file://Kaname/Core/AX/CatalogLoader.swift#L220-L434)

### CatalogCoordinator and the Conflict Pipeline

`CatalogCoordinator.reload(force:preserveOnEmpty:)` chooses whether to scan at all, increments `state.catalogGeneration`, and starts an asynchronous work unit. After awaiting `catalogLoader.load(app:query:)`, it validates that the request is still current and not preview-only, preserves a previous catalog when a force rescan returns nothing, updates several state fields, recomputes conflicts, publishes input state, and finally rebuilds visible panels.

This is where `CatalogCoordinator.publishInputState()` belongs: the published state includes the freshly computed catalog, search corpus, conflict owner filter, and exclusion information. Any later stale scan does not override the newer generation.

The conflict pipeline is driven by `recomputeConflicts(snapshot.items)`, which receives the merged row list — frontmost menus, system symbolic hotkeys, config-file bindings, and any filtered built-in entries.

```mermaid
sequenceDiagram
    participant UI as "UI"
    participant Coordinator as "CatalogCoordinator"
    participant State as "EngineState"
    participant Loader as "CatalogLoader"
    participant Conflicts as "ConflictCenter"
    participant Presenter as "Panel Presenter"

    UI->>Coordinator: "reload(force, preserveOnEmpty)"
    Coordinator->>State: "increment catalogGeneration"
    Coordinator->>State: "set loading flags"
    Coordinator->>Loader: "await load(app, query)"
    Loader-->>Coordinator: "CatalogSnapshot"
    Coordinator->>Coordinator: "validate generation and preview"
    Coordinator->>State: "set catalog, size, duration, state"
    Coordinator->>Conflicts: "recomputeConflicts(items)"
    Coordinator->>Coordinator: "publishInputState()"
    Coordinator->>Presenter: "rebuildPanel()"
    Coordinator->>UI: "search updated"
```

**Diagram sources **
- [CatalogCoordinator.swift:60-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L60-L200)

**Section sources**
- [CatalogCoordinator.swift:1-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L200)

## Architecture Overview

The scanning architecture has four layers:

1. **Workspace observation layer:** `AppContextService` and `AppDirectory` derive their data from `NSWorkspace` notifications managed centrally by `WorkspaceObservation`.
2. **Application discovery layer:** `FrontmostApp` represents one process identity; `AppDirectory` lists every eligible regular-running application.
3. **Accessibility layer:** `MenuScanner` and `AXValueReader` read `AXUIElement` trees using controlled timeouts and a shared decoder that distinguishes absent, null, and wrong-type values.
4. **Persistence and policy layer:** `MenuScanCache` controls file-level validity, while `MenuContentPolicy`, `MenuCachePolicy`, and `MenuShortcutModifiers` decide traversal shape, cache freshness, and shortcut composition.

```mermaid
graph LR
    NSWorkspace["NSWorkspace Notifications"]
    Obs["WorkspaceObservation"]
    AppCtx["AppContextService"]
    AppDir["AppDirectory"]
    Frontmost["FrontmostApp"]
    CatalogCoord["CatalogCoordinator"]
    Loader["CatalogLoader"]
    Scanner["MenuScanner"]
    Value["AXValueReader"]
    Disk["MenuScanCache"]
    Policy["MenuCachePolicy / MenuContentPolicy / MenuShortcutModifiers"]
    Catalog["BuiltInCatalog"]
    Panel["Search & Panel UI"]

    NSworkspace --> Obs
    Obs --> AppCtx
    Obs --> AppDir
    AppCtx --> Frontmost
    AppDir --> Frontmost
    Frontmost --> CatalogCoord
    CatalogCoord --> Loader
    Loader --> Scanner
    Loader --> Disk
    Loader --> Policy
    Loader --> Catalog
    Scanner --> Value
    Disk --> Panel
    CatalogCoord --> Panel
```

[No sources needed since this diagram shows conceptual layering rather than one source function]

## Detailed Component Analysis

### AppContextService and WorkspaceObservation

`AppContextService` reports the current frontmost context and emits lifecycle callbacks on the main actor. Its preference is the menu-bar owning application, because the owner represents the visible bar even when activation lags behind. As a last resort it falls back to the true frontmost application, and it deliberately ignores the Kaname process itself so the panel never shows an empty dictionary.

`FrontmostApp.identity` prefers `bundleIdentifier` and falls back to `pid:`. That PID change matters: `AppContextService.refresh()` compares both identity and PID, and `AppDirectory` keys `AppEntry.id` with `bundleID + "#"` plus the process identifier so relaunches produce fresh entries.

`WorkspaceObservation` centralizes `[NSObjectProtocol]` tracking, guarantees main-queue delivery, steps into `@MainActor` before invoking a handler, and removes all observers in `stop()`. Neither `AppContextService` nor `AppDirectory` can subscribe twice because both check `observation.isRunning`.

| Component | Principal methods | Return behavior |
| --- | --- | --- |
| `AppContextService` | `start()`, `refresh()`, `stop()` | Emits `onFrontmostChange(FrontmostApp)` and `onAppsChanged()`. |
| `WorkspaceObservation` | `observe(_:handler:)`, `observe(names:handler:)`, `stop()` | Holds observer tokens; `isRunning` reflects registration. |
| `AppDirectory` | `start()`, `refresh()`, `stop()` | Publishes sorted `AppEntry` values. |

**Section sources**
- [AppContextService.swift:1-78](file://Kaname/Core/AX/AppContextService.swift#L1-L78)
- [WorkspaceObservation.swift:1-38](file://Kaname/Core/AX/WorkspaceObservation.swift#L1-L38)
- [AppDirectory.swift:1-50](file://Kaname/Core/AX/AppDirectory.swift#L1-L50)

### PermissionCenter and AppPermissions

`PermissionCenter` exposes constant deep links and the three C-level checks used by TCC handling: accessibility trust, event-listening preflight, and secure keyboard entry. These are `nonisolated` precisely so the dedicated event-tap teardown path does not drift onto the main actor.

`AppPermission` models one permission through a presentation description, a policy, and a pollable `check` closure. The accessibility permission uses `promptPreRegisters: true`, so `performRequest()` opens System Settings and relies on the drag guide to add and enable the entry rather than firing a prompt that leaves a registered-but-disabled row.

`AppPermissions` aggregates both permissions, computes an `allGranted`, `requiredGranted`, or `missing` state, and schedules one adaptive poller that waits 2 seconds while something is missing and 5 seconds afterward.

| Policy field | Meaning |
| --- | --- |
| `isRequired` | Whether the feature degrades when the permission is absent. |
| `settingsURL` | Deep link to the exact Privacy & Security pane. |
| `promptPreRegisters` | Whether `AXIsProcessTrustedWithOptions(prompt:)` should be avoided. |

The permission poll also observes the undocumented distributed notification `com.apple.accessibility.api`. Its log includes a `noticedBy` reason so future investigations can distinguish the poll from the notification or from an activation wake refresh.

**Section sources**
- [PermissionCenter.swift:1-40](file://Kaname/Core/AX/PermissionCenter.swift#L1-L40)
- [AppPermissions.swift:1-150](file://Kaname/Core/AX/AppPermissions.swift#L1-L150)
- [AppPermissions.swift:150-309](file://Kaname/Core/AX/AppPermissions.swift#L150-L309)

### SettingsWindowLocator

`SettingsWindowLocator` identifies the active System Settings window without reading window titles, avoiding the Screen Recording privilege required by `kCGWindowName`. It returns rectangles in AppKit coordinates sorted by area, detects a password or Touch ID confirmation by looking for a smaller overlapping window, derives the screen frame for anchoring, and reads Settings' split-view column widths from its own defaults suite — a path that requires no extra TCC grant.

| Method | Parameters | Returns |
| --- | --- | --- |
| `settingsWindows()` | None | Non-empty Settings windows on-screen, largest first. |
| `showsConfirmationPrompt(windows:)` | `windows: [NSRect]` | True when a secondary overlay sits near the primary window center. |
| `screenVisibleFrame(forSettingsFrame:)` | Main Settings frame | Visible frame of the owning screen or main screen. |
| `mainScreenVisibleFrame` | None | Main-screen visible frame or nearest fallback. |
| `sidebarWidth()` | None | Detected sidebar width, nil when never saved. |
| `activateSettings()` | None | Brings an existing Settings instance to the front. |

**Section sources**
- [SettingsWindowLocator.swift:1-112](file://Kaname/Core/AX/SettingsWindowLocator.swift#L1-L112)

### WindowGeometry and AXValueReader

`WindowGeometry` converts AX frames into Cocoa coordinates and back. Both public readers apply a 0.2 second messaging timeout because they may be called for every key press. The private `frame(of:)` step reads position and size separately; if either is missing, it returns `nil` rather than a partially converted rectangle.

`PanelGeometryReader.read(pid:)` is marked `@concurrent` so its two synchronous AX calls do not inherit `MainActor` isolation under Swift 6 strict concurrency defaults.

`AXValueReader` provides typed accessors over `AXUIElementCopyAttributeValue`:

| Public accessor | Parameter | Conversion | Returns |
| --- | --- | --- | --- |
| `element(name:of:)` | Attribute name, source element | Type-id == `AXUIElement` | `AXUIElement?` |
| `string(name:of:)` | Attribute name, source element | Type-id == `CFString` | `String?` |
| `int(name:of:)` | Attribute name, source element | Type-id == `CFNumber` | `Int?` |
| `bool(name:of:fallback:)` | Attribute name, element, default | Type-id == `CFBoolean` | `Bool` |
| `point(name:of:)` | Attribute name, element | Type-id == `AXValue` with `.cgPoint` | `CGPoint?` |
| `size(name:of:)` | Attribute name, element | Type-id == `AXValue` with `.cgSize` | `CGSize?` |
| `children(of:)` | Menu or container element | Filter array by `AXUIElement` | `[AXUIElement]` |
| `elements(name:of:)` | Array attribute name, element | Type-id == `CFArray` | `[AXUIElement]` |
| `value(name:of:)` | Private attribute reader | Returns untyped CoreFoundation value | `CFTypeRef?` |

`value(name:of:)` is the single place that folds a missing attribute, a `CFNull` answer, and a failed copy into one `nil`, so callers perform exactly one guard.

**Section sources**
- [WindowGeometry.swift:1-66](file://Kaname/Core/AX/WindowGeometry.swift#L1-L66)
- [AXValueReader.swift:1-106](file://Kaname/Core/AX/AXValueReader.swift#L1-L106)

### MenuContentPolicy

`MenuContentPolicy` answers whether a menu node is commands or data. Top-level menus whose normalized title names a known data list are classified immediately, bypassing sampling. A normal menu above 200 children is treated as potential content but still examined for shortcut-bearing prefix rows. Submenus sample up to eight children only when there are at least twelve; a small child count with no shortcuts skips the subtree entirely.

| Constant or method | Decision basis | Outcome |
| --- | --- | --- |
| `maxCommandChildren` | Child count threshold | Menus above it are suspected data nodes. |
| `commandPrefix` | Prefix row count | Up to 48 command-like rows are visited inside suspected data menus. |
| `sampleLimit` | Shortcut sample budget | Eight children maximum. |
| `sampleThreshold` | Sample eligibility | Twelve children minimum. |
| `dataMenuTitles` | Normalized localized title | Exact match names browser history, bookmarks, and downloads. |
| `isDataMenu(title:)` | Leading/trailing whitespace, ellipsis, case | True for known data lists. |
| `decideDataMenuByTitle(childCount:)` | Known title only | Keep shortcut-bearing prefix rows. |
| `decideOpenMenu(childCount:)` | Size-based guess | Small menus keep shortcutless children. |
| `decideSubmenu(childCount:sampledShortcut:)` | Count and sample result | Skip small shortcutless subtrees. |
| `needsSample(childCount:)` | Child threshold | Controls whether sampling is worth doing. |

**Section sources**
- [MenuContentPolicy.swift:1-125](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L125)

### MenuCachePolicy and MenuScanCache

`MenuCachePolicy` declares the cache schema version and age bounds, plus fingerprints that grow automatically whenever a scanned setting changes. `schemaVersion = 6` covers the historical corrections that stopped treating browser data menus as commands and split submenu behavior.

Two distinct ages apply:

| Bound | Scope | Meaning |
| --- | --- | --- |
| `entryMaxAge` | 600 seconds | Usable live scans within one app's panel lifetime. |
| `standInMaxAge` | 12 hours | Allowed replacement when the menu bar is hidden. |

A future timestamp fails every check so a backward clock jump cannot resurrect an old scan indefinitely.

`MenuScanCache` persists `control.json` plus one `menus-<identity>.json` per application. `save(prune:)` excludes both the control file and the newly written entry, then deletes artifacts selected by `ArtifactRetentionPolicy.menuCache`. If pruning fails, only the newest save succeeds; older stale files remain for later retry.

**Section sources**
- [MenuCachePolicy.swift:1-83](file://Kaname/Core/Pure/MenuCachePolicy.swift#L1-L83)
- [MenuScanCache.swift:1-200](file://Kaname/Core/AX/MenuScanCache.swift#L1-L200)

### MenuShortcutModifiers

`MenuShortcutModifiers.decode(rawValue:)` maps the `AXMenuItemCmdModifiers` bit field into Kaname's modifier set. Bit positions 0–4 cover Shift, Option, Control, Command suppression, and Globe/Fn. Bit 3 suppresses the implied Command; it is not itself a modifier. Bits above 4 are preserved in `unknownBits`, and the scanner treats `isComplete == false` as an incomplete chord rather than silently dropping the unknown bit — for example, keeping emoji-and-symbols commands that would otherwise decode as plain `⌘E`.

| Raw bit | Role | Result |
| --- | --- | --- |
| 1 << 0 | Shift | `.shift` |
| 1 << 1 | Option | `.option` |
| 1 << 2 | Control | `.control` |
| 1 << 3 | Suppress Command | Sets `suppressesCommand` |
| 1 << 4 | Globe / Fn | `.function` |
| Other | Unknown | Stored in `unknownBits` |

**Section sources**
- [MenuShortcutModifiers.swift:1-49](file://Kaname/Core/Pure/MenuShortcutModifiers.swift#L1-L49)

### BuiltInCatalog and Third-Party Config Binding

`BuiltInCatalog.entries` contains global editing, Finder, screenshot, and Safari-specific shortcuts. `BuiltInCatalog.items(language:)` builds localized `BindingItem` rows with source `.builtIn` and an optional bundle scope. During catalog loading, `CatalogLoader.builtInItems(for:)` further filters out entries whose `appBundleID` does not match the requesting application, so a scoped palette sees only the built-in rows relevant to its target.

Third-party config bindings enter the combined catalog through `ConfigFileScanner` and other scanners referenced by `CatalogCoordinator`. Their rows participate in conflict detection together with menu and system rows, but they are not produced by the AX menu walk.

**Section sources**
- [BuiltInCatalog.swift:1-147](file://Kaname/Core/Pure/BuiltInCatalog.swift#L1-L147)
- [CatalogLoader.swift:340-360](file://Kaname/Core/AX/CatalogLoader.swift#L340-L360)

### MenuTrigger

`MenuTrigger.press(_:)` is the fallback execution path for commands with no accessible keyboard shortcut. It sets a 250 millisecond element timeout, invokes `AXUIElementPerformAction(kAXPressAction)`, logs the underlying error code on failure, and returns `false` so the engine can try chord replay or report a failure notice. It runs off the main actor through `@concurrent`, preventing a wedged application from freezing the panel.

```mermaid
flowchart TD
    Start(["press(element)"]) --> Timeout["Set 250 ms AX timeout"]
    Timeout --> Perform["AXUIElementPerformAction(kAXPressAction)"]
    Perform --> Success{"Error == success?"}
    Success -->|Yes| Pressed["Return true"]
    Success -->|No| Log["Log error code"]
    Log --> Retry["Return false"]
    Pressed --> End(["Caller may use direct press result"])
    Retry --> End
```

**Diagram sources **
- [MenuTrigger.swift:1-46](file://Kaname/Core/AX/MenuTrigger.swift#L1-L46)

**Section sources**
- [MenuTrigger.swift:1-46](file://Kaname/Core/AX/MenuTrigger.swift#L1-L46)

## Dependency Analysis

```mermaid
graph TD
    CatalogCoordinator["CatalogCoordinator"]
    CatalogLoader["CatalogLoader"]
    MenuScanner["MenuScanner"]
    MenuScanCache["MenuScanCache"]
    MenuContentPolicy["MenuContentPolicy"]
    MenuCachePolicy["MenuCachePolicy"]
    MenuShortcutModifiers["MenuShortcutModifiers"]
    BuiltInCatalog["BuiltInCatalog"]
    AXValueReader["AXValueReader"]
    AppContextService["AppContextService"]
    SystemHotkeyReader["SystemHotkeyReader"]
    AppPermissions["AppPermissions"]
    SettingsWindowLocator["SettingsWindowLocator"]

    CatalogCoordinator --> CatalogLoader
    CatalogLoader --> MenuScanner
    CatalogLoader --> MenuScanCache
    CatalogLoader --> MenuContentPolicy
    CatalogLoader --> MenuCachePolicy
    CatalogLoader --> BuiltInCatalog
    MenuScanner --> AXValueReader
    MenuScanner --> MenuContentPolicy
    MenuScanner --> MenuShortcutModifiers
    AppContextService --> SystemHotkeyReader
    CatalogCoordinator --> AppContextService
    AppPermissions --> SettingsWindowLocator
```

**Diagram sources **
- [CatalogLoader.swift:1-120](file://Kaname/Core/AX/CatalogLoader.swift#L1-L120)
- [MenuScanner.swift:1-95](file://Kaname/Core/AX/MenuScanner.swift#L1-L95)
- [AppContextService.swift:1-78](file://Kaname/Core/AX/AppContextService.swift#L1-L78)

The main coupling risk is `CatalogLoader` depending on every policy and persistence type directly. However, each dependency is a pure value, a sealed file operation, or a narrow static API, so the interface boundary remains clear even though the loader owns the orchestration logic.

`CatalogCoordinator` depends on `CatalogLoader` only through its loaded `CatalogSnapshot`, making it resilient to scan internals changing as long as snapshot shape and publication semantics stay consistent.

**Section sources**
- [CatalogLoader.swift:1-120](file://Kaname/Core/AX/CatalogLoader.swift#L1-L120)
- [CatalogCoordinator.swift:1-60](file://Kaname/Core/Engine/CatalogCoordinator.swift#L1-L60)

## Performance Considerations

| Operation | Cost | Guard |
| --- | --- | --- |
| Live AX menu walk | Hundreds of milliseconds for large apps | Bounded to 2,500 items, depth cap 7, 0.35 s messaging timeout. |
| Scan admission wait | Up to a slot timeout | Fallback snapshot avoids holding the click path. |
| In-memory cache hit | Dictionary lookup | Stays under 20-second TTL. |
| Disk restore | Milliseconds | Validated against schema and settings fingerprint. |
| Stand-in usage | Same file read | Limited to 12 hours. |
| Row press resolution | One short path walk | Separate `elementQueue`. |
| Panel geometry read | Two AX reads | 0.2 s timeout, off main actor. |
| System hotkey table | Carbon array once per scan | Deduplicated by chord cache key. |
| Memory eviction | Oldest-first sort | Evicts beyond 24 in-memory snapshots. |

A slow live scan never blocks the main thread because `load(app:...)` runs body work on the concurrent executor, takes a bounded slot, and resumes the original continuation at most once through `CatalogLoader.Reply`.

## Troubleshooting Guide

### Accessibility denied

**Symptoms**

- Panel is always empty under the expected app.
- Diagnostics record `accessibility not trusted`.
- `CatalogSnapshot.state` is `.permissionDenied`.

**Cause**

`MenuScanner.scan` returns early when `AXIsProcessTrusted()` is false. The result is intentionally indistinguishable from a successful but empty walk except for `.state`, so callers should report the state rather than only the row count.

**Resolution**

1. Open the Accessibility pane via `PermissionCenter.accessibilitySettingsURL`.
2. Add Kaname and enable the switch. Prefer dragging Kaname into the list because the guided flow documents why the bare prompt is insufficient.
3. Re-launch the panel so `AppPermissions.startPolling()` detects the new `AXIsProcessTrusted()` value.
4. If the scan now reports `.menuBarUnavailable` instead, see below.

**Section sources**
- [MenuScanner.swift:45-60](file://Kaname/Core/AX/MenuScanner.swift#L45-L60)
- [PermissionCenter.swift:20-40](file://Kaname/Core/AX/PermissionCenter.swift#L20-L40)
- [AppPermissions.swift:140-200](file://Kaname/Core/AX/AppPermissions.swift#L140-L200)

### Menu bar unavailable or hidden

**Symptoms**

- The expected app is identified but `.menuBarUnavailable` is reported.
- The panel shows the stand-in scan instead of performing a live walk.
- A pressed row falls back to chord replay.

**Cause**

The application has no `kAXMenuBarAttribute` at the moment the walk begins, which happens for full-screen apps, auto-hidden menu bars, Mission Control transitions, or unresponsive AX servers. A stand-in is valid for up to 12 hours when it matches the current settings fingerprint.

**Resolution**

Bring the target app to a normal window state and open the panel again. If the row press plays the wrong action, the stored element has changed — the same change that makes `MenuScanner.element(atAxPath:pid:expectingTitle:)` reject the mismatched title. Force a reload only after restoring the visible menu bar.

**Section sources**
- [MenuScanner.swift:60-95](file://Kaname/Core/AX/MenuScanner.swift#L60-L95)
- [CatalogLoader.swift:295-330](file://Kaname/Core/AX/CatalogLoader.swift#L295-L330)
- [MenuScanCache.swift:90-120](file://Kaname/Core/AX/MenuScanCache.swift#L90-L120)

### Empty scan despite granted permissions

Check these conditions in order:

| Condition | Where to verify | Likely cause |
| --- | --- | --- |
| `hasMenuBar` is false | `CatalogLoader` scan result | Application did not expose a live menu bar. |
| `state` is `.noMenus` | `ScannedMenu` result | Walk succeeded but no shortcut was found. |
| `usedBuiltInCatalog` is true | `CatalogLoader` snapshot | `includeBuiltIn` filled an otherwise empty catalog. |
| Bundle scope excludes the app | `BuiltInCatalog.items` filtering | Bundled entries with another `appBundleID` were dropped. |
| Process identity is self | `CatalogCoordinator.reload` | Own scan is deliberately skipped. |
| Forced rescan preserved old catalog | `CatalogPublishPolicy.keepsPrevious` | A transient empty result kept the prior result. |

If all menu rows have been consumed but the panel still appears empty, inspect diagnostics showing `scanned bundle=..., items=0`. That log line is produced only after the catalog reaches `CatalogCoordinator`.

**Section sources**
- [CatalogCoordinator.swift:100-200](file://Kaname/Core/Engine/CatalogCoordinator.swift#L100-L200)
- [CatalogLoader.swift:340-420](file://Kaname/Core/AX/CatalogLoader.swift#L340-L420)
- [BuiltInCatalog.swift:120-147](file://Kaname/Core/Pure/BuiltInCatalog.swift#L120-L147)

### Duplicate or shifted menu paths

`readMenuBarItem(barIndex:menuIndex:itemIndex:)` reserves capacity for 256 items and records the bar index before deciding whether to skip the Apple menu. Keeping the index fixed means `showAppleMenu` toggling does not shift subsequent path segments and therefore does not invalidate stored `axPath` strings.

A mismatch between the restored path index and the current tree is handled by returning `nil` from `MenuScanner.element(atAxPath:pid:expectingTitle:)`, causing the press fallback path rather than executing an adjacent command.

**Section sources**
- [MenuScanner.swift:95-140](file://Kaname/Core/AX/MenuScanner.swift#L95-L140)

### Cache serving outdated shortcuts

The in-memory map evicts the oldest entries once it exceeds 24 snapshots. Disk entries fail `MenuCachePolicy.isEntryUsable` when they are older than 600 seconds or belong to an older schema version. A control-file fingerprint mismatch invalidates the whole file at once through `MenuScanCache.load(identity:fingerprint:)`.

Clear only specific data when the fingerprint rule does not explain the behavior:

| Action | Effect |
| --- | --- |
| Reload the panel | May serve an in-memory snapshot under 20 seconds. |
| Force reload | Skips both in-memory and disk caches. |
| `invalidateAll()` | Clears memory and every JSON cache entry. |
| Grant Accessibility again | Revocation triggers the adaptive poller. |
| Reset application settings | Requires `invalidateAll()` because fingerprints are not trustworthy after certain resets. |

**Section sources**
- [MenuCachePolicy.swift:1-83](file://Kaname/Core/Pure/MenuCachePolicy.swift#L1-L83)
- [MenuScanCache.swift:60-200](file://Kaname/Core/AX/MenuScanCache.swift#L60-L200)
- [CatalogLoader.swift:200-220](file://Kaname/Core/AX/CatalogLoader.swift#L200-L220)

### Slow panel or repeated scans

Reasons to investigate:

1. Two scans are already in flight, blocking a third.
2. `scanSlots.wait(timeout:)` timed out before a slot opened.
3. The menu-bar tree exceeded 2,500 items and a diagnostic warns about truncation.
4. Data menus such as History or Bookmarks triggered `MenuContentPolicy.decideDataMenuByTitle`.
5. A deadlocked AX server causes a `.menuBarUnavailable` walk that falls back to stand-in.
6. The adaptive poller fires frequently while a permission is still being granted.

`CatalogCoordinator` already drops stale generations and resets loading indicators only for the current request, so a never-reset spinner usually indicates a premature early return outside `reload`.

**Section sources**
- [CatalogLoader.swift:100-220](file://Kaname/Core/AX/CatalogLoader.swift#L100-L220)
- [MenuContentPolicy.swift:1-80](file://Kaname/Core/Pure/MenuContentPolicy.swift#L1-L80)
- [CatalogCoordinator.swift:60-140](file://Kaname/Core/Engine/CatalogCoordinator.swift#L60-L140)

### Input Monitoring not detected

Input monitoring is optional and starts with `isGranted = false`. Its check comes from `CGPreflightListenEventAccess()`, and granting it opens the Input Monitoring pane. Unlike Accessibility, Input Monitoring has no working distributed notification on the affected macOS versions, so the adaptive poller is the reliable observer. A successful grant flips state to `.allGranted` or `.requiredGranted` and triggers `AppPermissions.onChange`.

**Section sources**
- [AppPermissions.swift:200-280](file://Kaname/Core/AX/AppPermissions.swift#L200-L280)
- [PermissionCenter.swift:30-40](file://Kaname/Core/AX/PermissionCenter.swift#L30-L40)

## Conclusion

Kaname's AX scanning subsystem isolates thread-blocking OS calls behind explicit background queues, caps their depth and size, and replaces uncertain empty results with well-labeled `ScanState` values. `CatalogLoader.load()` is the canonical entry point: it chooses the correct cache tier, walks only the actionable prefix of large data menus, persists only genuine live scans, supports a 12-hour stand-in for hidden menu bars, and falls back to a scoped built-in catalog.

`CatalogCoordinator.reload()` transforms the resulting `CatalogSnapshot` into engine state, recomputes conflicts, and then calls `publishInputState()`. Every downstream consumer — panel, search, and conflict display — therefore receives a generation-safe view of one completed catalog iteration, while older scans, superseded requests, and deadlines produce fallback behavior rather than inconsistent output.

For maintenance, extend `MenuCachePolicy.schemaVersion` whenever scan output changes, add fingerprints when a scanned setting affects traversal, and treat `MenuContentPolicy` and `MenuShortcutModifiers` as the safest extension points because they accept integers and bit fields instead of interacting directly with AX handles.