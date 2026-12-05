# Getting Started: Install, First Run & First Usage

<cite>
**Referenced Files in This Document **
- [scripts/install.sh](file://scripts/install.sh)
- [scripts/build_release.sh](file://scripts/build_release.sh)
- [Distribution/kaname.rb](file://Distribution/kaname.rb)
- [Kaname/App/PreviewScenarios.swift](file://Kaname/App/PreviewScenarios.swift)
- [README.md](file://README.md)
- [docs/en/PERMISSIONS.md](file://docs/en/PERMISSIONS.md)
- [docs/en/TROUBLESHOOTING.md](file://docs/en/TROUBLESHOOTING.md)
- [docs/en/FAQ.md](file://docs/en/FAQ.md)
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

This guide walks through the complete first-use path for Kaname:

- Downloading and installing a signed release `.app` or DMG.
- Running `scripts/install.sh` in the normal terminal instead of inside Xcode's sandbox.
- Understanding what the installer verifies about ad-hoc versus stable signatures.
- Building releases with `scripts/build_release.sh`, the swiftc fallback, and optional Homebrew packaging.
- Granting Accessibility on the first launch.
- Opening the panel, filtering it, selecting a row, running the command, and closing it.

The application is a persistent macOS menu-bar utility. It reads the frontmost app's menu bar through the Accessibility API and presents its shortcuts as a searchable, keyboard-driven overlay that stays open until completion, Escape, an outside click, focus loss, or an explicit toggle.

[No sources needed since this section summarizes the intended user flow]

## Project Structure

The installation and preview tooling lives at the repository root, while the Swift module separates concerns into `App`, `Core`, `UI`, and `Storage`.

```mermaid
graph TB
    User["User"]
    ReleaseDMG["Release DMG<br/>build/Kaname-*.dmg"]
    Installer["scripts/install.sh"]
    BuildScript["scripts/build_release.sh"]
    XcodeBuild["xcodebuild"]
    SwiftcFallback["scripts/build_swiftc.sh"]
    App["Kaname.app<br/>com suliveevil kaname"]
    PermissionsPane["System Settings<br/>Privacy & Security → Accessibility"]
    Panel["Floating overlay panel"]
    MenuScan["Accessibility menu scan"]

    ReleaseDMG --> Installer
    Installer --> App
    Installer --> PermissionsPane
    BuildScript --> XcodeBuild
    XcodeBuild --> SwiftcFallback
    BuildScript --> App
    App --> Panel
    Panel --> MenuScan
    User --> Installer
    User --> Panel
```

**Diagram sources **
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)
- [Distribution/kaname.rb:1-63](file://Distribution/kaname.rb#L1-L63)
- [Kaname/App/PreviewScenarios.swift:1-200](file://Kaname/App/PreviewScenarios.swift#L1-L200)

| Area | Responsibility | Key files |
| --- | --- | --- |
| Distribution artifacts | Signed app, DMG, checksum, release stamp, optional notarization | [scripts/build_release.sh](file://scripts/build_release.sh) |
| Local install | Stop old instances, verify the staged copy, back up and replace `/Applications/Kaname.app`, reopen | [scripts/install.sh](file://scripts/install.sh) |
| Optional Homebrew cask | Declarative install from the same released DMG, plus quarantine caveats | [Distribution/kaname.rb](file://Distribution/kaname.rb) |
| Preview fixture | Drive the installed Release build into named UI states and write screenshots | [Kaname/App/PreviewScenarios.swift](file://Kaname/App/PreviewScenarios.swift) |
| Permission and permission-guide documentation | TCC behavior, accessibility tap type, troubleshooting | [docs/en/PERMISSIONS.md](file://docs/en/PERMISSIONS.md) |
| Troubleshooting | Logs, keywords, common failure paths | [docs/en/TROUBLESHOOTING.md](file://docs/en/TROUBLESHOOTING.md) |
| Feature and FAQ reference | Installation overview, first-run help, modifier behavior | [README.md](file://README.md), [docs/en/FAQ.md](file://docs/en/FAQ.md) |

**Section sources**
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)
- [Distribution/kaname.rb:1-63](file://Distribution/kaname.rb#L1-L63)
- [Kaname/App/PreviewScenarios.swift:1-200](file://Kaname/App/PreviewScenarios.swift#L1-L200)

## Core Components

### scripts/install.sh

The installer is designed to run manually in your usual shell environment. Its comments explicitly warn against leaving it inside an unavailable sandbox, because an Xcode-per-file build can fail while the fast-path swiftc fallback still succeeds.

Installation steps:

1. Resolve `$ROOT` from the script location and validate `KANAME_INSTALL_PATH`.
2. If `KANAME_SKIP_BUILD=1`, use the previously built bundle at `build/manual/Kaname.app`; otherwise call `scripts/build_release.sh`.
3. Fall back to `scripts/build_swiftc.sh` only when the full Xcode build fails.
4. Stop any running instance by bundle identifier, then by matching the target process.
5. Stage the new bundle under `<DEST>.new`.
6. Verify the staged copy strictly with `codesign --verify`.
7. Inspect the signature and reject anything whose authority is not `Kaname Local` or `Developer ID Application`.
8. Back up the replaced bundle under `~/Library/Application Support/Kaname/backups/`.
9. Replace the destination atomically with `mv`.
10. Re-register with LaunchServices and reopen the app.

The script rejects unusual destinations such as `/.app`, so accidental replacement of a top-level bundle cannot occur from a normal invocation.

| Override or artifact | Default | Effect |
| --- | --- | --- |
| `KANAME_INSTALL_PATH` | `/Applications/Kaname.app` | Destination must end in `.app`; the parent directory determines whether `sudo` is used |
| `KANAME_SKIP_BUILD=1` | `0` | Uses `build/manual/Kaname.app` instead of building or packaging again |
| `KANAME_SKIP_DMG=1` | Not set | Passed down to `scripts/build_release.sh` so the package step can be skipped |
| `KANAME_SIGN_IDENTITY` | Resolved automatically | Developer ID identity if present; otherwise the local self-signed `Kaname Local` key |
| `KANAME_NOTARY_PROFILE` | None | When set, signs and staples both app and DMG through `notarytool` |

The installer does not sign itself; signing happens in `scripts/build_release.sh`. The installer then checks the resulting code signature. An ad-hoc signature is rejected during installation even if the binary was accepted by an earlier verification stage.

**Section sources**
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)

### scripts/build_release.sh

This script produces the published distribution artifact. It:

- Requires `xcodebuild`.
- Falls back from Command Line Tools to full Xcode locations when configured incorrectly.
- Extracts `MARKETING_VERSION` from `Kanamo.xcodeproj/project.pbxproj` and compares it with `CFBundleShortVersionString`.
- Disables the Swift macro plugin subprocess sandbox only when `sandbox-exec` is unavailable.
- Removes stale icon resources before signing.
- Stamps the commit into `Info.plist`.
- Selects Developer ID, `Kaname Local`, or ad-hoc signing.
- Verifies the app deeply and narrowly.
- Optionally submits and staples notarization.
- Builds the DMG, signs and verifies it, records SHA-256, and writes a `.release-stamp` with version and tree state.

The swiftc fallback exists specifically because some development hosts — including macOS 27.3 environments where `sandbox-exec` refuses nested operations — cannot run `xcodebuild`'s expanded macro server, even though the toolchain macros remain valid. That fallback builds an arm64-only product; the main Xcode path targets the universal binary shipped in the published DMG.

```mermaid
flowchart TD
    Start(["Run scripts/build_release.sh"]) --> CheckXcode["Check xcodebuild availability"]
    CheckXcode --> XcodeOK{"Full Xcode available?"}
    XcodeOK -->|No| FallbackXcode["Try Xcode.app or Xcode-beta.app"]
    XcodeOK -->|Yes| ProbeMacroSandBox["Probe sandbox-exec once"]
    FallbackXcode --> ProbeMacroSandBox
    ProbeMacroSandBox --> Build["xcodebuild Release scheme"]
    Build --> BuildOK{"Did xcodebuild succeed?"}
    BuildOK -->|No| Swiftc["Run scripts/build_swiftc.sh"]
    BuildOK -->|Yes| Version["Compare MARKETING_VERSION and CFBundleShortVersionString"]
    Swiftc --> Version
    Version --> IconCleanup["Remove stale .icns files"]
    IconCleanup --> Stamp["Stamp git commit into Info.plist"]
    Stamp --> SelectIdentity["Resolve Developer ID or Kaname Local"]
    SelectIdentity --> CodeSign["Codesign app and nested items"]
    CodeSign --> Verify["Verify --strict"]
    Verify --> Notarize{"Notarization profile set?"}
    Notarize -->|Yes| Submit["Submit and staple with notarytool"]
    Notarize -->|No| SkipNotarize["Skip notarization"]
    Submit --> SkipNotarize
    SkipNotarize --> DMG{"KANAME_SKIP_DMG set?"}
    DMG -->|Yes| ExitApp["Exit after showing $APP"]
    DMG -->|No| Package["Create UDZO DMG"]
    Package --> SignDMG["Code-sign and verify DMG"]
    SignDMG --> Hash["Write sha256 and .release-stamp"]
    Hash --> ExitBoth["Exit with App and DMG paths"]
```

**Diagram sources **
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)

**Section sources**
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)

### Distribution/kaname.rb

The cask is a template rather than a final publishable artifact. Its `version` and `sha256` values are replaced by `scripts/publish_release.sh` using the DMG that script just uploaded. The rendered file is what goes into the Homebrew tap, and the template notes are stripped before publishing.

The cask declares `macos: :sonoma`, requires `arch: :arm64`, and installs `Kaname.app`. Its uninstall quits the bundle, removes the legacy login item, and offers a `zap` list for application support data. Its caveat explains that locally signed builds are quarantined on every fresh download, including `brew upgrade`.

| Cask property | Purpose |
| --- | --- |
| `version` | Placeholder replaced before publishing |
| `sha256` | Placeholder replaced from the generated checksum |
| `url` | Points at the matching release DMG |
| `depends_on macos: :sonoma` | Matches `LSMinimumSystemVersion` in `scripts/Info.plist` |
| `depends_on arch: :arm64` | Rejects Intel at install time |
| `app "Kaname.app"` | Installs the bundled application |
| `uninstall quit` | Quits the running instance before replacing it |
| `caveats` | Explains local signing and quarantine |
| `zap` | Lists managed support, cache, preference, and saved-state paths |

Because a downloaded cask retains `com.apple.quarantine`, users may need to approve it once per upgrade. This differs from the standard developer-install path, where `scripts/install.sh` performs a verified local move.

**Section sources**
- [Distribution/kaname.rb:1-63](file://Distribution/kaname.rb#L1-L63)

### KANAME_PREVIEW screenshot workflow

`KANAME_PREVIEW` drives the installed Release build into named states without touching permanent settings. `pinPreviewSettings()` begins an in-memory preview session, switches localization to English, pins two columns, caps the page size, sets dark mode, and fixes placement unless the caller overrides the value.

Supported modes include:

| Mode | Produces |
| --- | --- |
| `panel` | The open floating panel |
| `overlay-narrow` | One column at 300 pt wide |
| `overlay-held` | A narrowed view showing a held modifier |
| `settings*` variants | A fixed-height Settings window for each tab |
| `permissions` | The first-run permission card |
| `search` | The search palette |

The fixture injects a predictable sample catalog for Safari, sets a known app name and icon, rebuilds conflict state, and publishes input state. Window heights come from `KANAME_PREVIEW_HEIGHT`; column counts may be pinned with `KANAME_PREVIEW_COLUMNS`; and placement may be pinned with `KANAME_PREVIEW_PLACEMENT`. Screenshots land under `/tmp/kaname-shots`.

This fixture documents the real Release build exactly, which is why it deliberately avoids the `DEBUG` preprocessor condition.

```mermaid
sequenceDiagram
    participant User as "User"
    participant Process as "Installed Kaname process"
    participant Fixture as "PreviewScenarios"
    participant Store as "In-memory settings store"
    participant Engine as "Shortcut engine state"
    participant Disk as "/tmp/kaname-shots"

    User->>Process: "Launch with KANAME_PREVIEW=<mode>"
    Process->>Fixture: "startPreview(mode)"
    Fixture->>Store: "beginPreviewSession()"
    Fixture->>Store: "Pin language, theme, layout"
    Fixture->>Engine: "Set hasAccessibility, hasInputMonitoring"
    Fixture->>Engine: "Load system hotkeys and sample catalog"
    Fixture->>Engine: "Recompute conflicts and publish input state"
    Fixture->>Fixture: "Open settings, permissions, panel, or search"
    Fixture->>Disk: "Write PNG and window geometry"
```

**Diagram sources **
- [Kaname/App/PreviewScenarios.swift:1-200](file://Kaname/App/PreviewScenarios.swift#L1-L200)

**Section sources**
- [Kaname/App/PreviewScenarios.swift:1-200](file://Kaname/App/PreviewScenarios.swift#L1-L200)

## Architecture Overview

Installation and first run cross three layers:

1. **Artifact layer:** `scripts/build_release.sh` creates a signed app and a signed, optionally notarized DMG.
2. **Installer layer:** `scripts/install.sh` stops a previous instance, validates the signature, backs up the old bundle, and swaps the new one atomically.
3. **Runtime layer:** The launched menu-bar agent opens the permission guide, scans the active app's menu bar, and displays the persistent panel.

```mermaid
graph TB
    subgraph "Build artifacts"
        Xcode["Xcode build"]
        Swiftc["swiftc fallback"]
        App["Signed Kaname.app"]
        Dmg["Signed Kaname-VERSION.dmg"]
    end

    subgraph "Machine state"
        Old["Old /Applications/Kaname.app"]
        Backup["~ Library/Application Support/Kaname/backups"]
        Identity["codesign identity"]
    end

    subgraph "Running app"
        Agent["Menu-bar agent"]
        Prompt["Permission prompt card"]
        Scanner["Accessibility scanner"]
        Overlay["Persistent overlay panel"]
    end

    Xcode --> App
    Swiftc --> App
    App --> Dmg
    Dmg --> Installer["scripts/install.sh"]
    Installer --> Identity
    Installer --> Backup
    Installer --> Old
    Old --> Agent
    Agent --> Prompt
    Prompt --> Scanner
    Scanner --> Overlay
```

**Diagram sources **
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)

**Section sources**
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)

## Detailed Component Analysis

### Install workflow

#### Step 1 — Obtain the release artifact

Either download the GitHub release DMG or produce it locally:

| Approach | Result |
| --- | --- |
| Download the latest release DMG | Directly usable by `scripts/install.sh` via `KANAME_SKIP_BUILD=1` |
| Run `scripts/build_release.sh` | Builds, signs, stamps, packages, and hashes `build/Kaname-*.dmg` |
| Use Homebrew | `brew tap suliveevil/tap && brew install --cask kaname` downloads the same release artifact |

If you already have a manual build, set:

```text
KANAME_SKIP_BUILD=1 ./scripts/install.sh
```

The installer expects `build/manual/Kaname.app` in that case.

#### Step 2 — Run the installer outside the sandbox

The installer assumes an ordinary terminal environment. Do not assume it will work under `sandbox-exec`, and prefer invoking it directly:

```text
./scripts/install.sh
```

If the build subsystem cannot run, `install.sh` catches the failure and calls the swiftc path automatically. However, the recommended order remains: full build first, swiftc fallback only when necessary, because the Xcode build targets the universal DMG artifact while the swiftc output is arm64 only.

#### Step 3 — Understand signature verification

Before swapping the application, the installer:

1. Runs `codesign --verify --strict` on the staged copy.
2. Runs `codesign -dvvv` and looks for `Authority=Kaname Local` or `Authority=Developer ID Application`.
3. Deletes the staged copy and exits on either failure.

An ad-hoc build is acceptable only for isolated verification. Every ad-hoc rebuild generates a new code hash, so macOS treats it as a distinct application. That causes repeated permission prompts and accumulation of stale names in System Settings.

#### Step 4 — Atomic replacement and rollback protection

If `/Applications/Kaname.app` exists, the script backs it up before removal. If moving the new bundle fails, it restores the backup. Backups are named with a timestamp, short commit, and signing-kind suffix, and only the five most recent are retained. After success, LaunchServices is refreshed and the app is opened immediately.

#### Step 5 — Optional Homebrew distribution

After uploading the DMG, `scripts/publish_release.sh` fills `version` and `sha256` in the template and pushes the rendered file to the public Homebrew tap. Users never edit the template.

```mermaid
flowchart TD
    DMG["Downloaded or built Kaname-*.dmg"] --> Run["Run scripts/install.sh"]
    Run --> CheckEnv{"KANAME_SKIP_BUILD == 1?"}
    CheckEnv -->|No| Release["scripts/build_release.sh"]
    CheckEnv -->|Yes| ManualBuild["Use build/manual/Kaname.app"]
    Release --> BuildOK{"Build succeeded?"}
    BuildOK -->|No| Swiftc["scripts/build_swiftc.sh"]
    BuildOK -->|Yes| Validate["Validate destination and stop existing instance"]
    Swiftc --> Validate
    ManualBuild --> Validate
    Validate --> Stage["Stage <DEST>.new"]
    Stage --> Strict["codesign --verify --strict"]
    Strict --> Signature{"Kaname Local or Developer ID?"}
    Signature -->|No| Abort["Delete staged copy and exit"]
    Signature -->|Yes| Backup["Back up existing bundle"]
    Backup --> Move["Replace with mv"]
    Move --> LSRegister["Update LaunchServices"]
    LSRegister --> Open["open destination"]
```

**Diagram sources **
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)

**Section sources**
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)

### First-launch permission prompt

On first launch, the app shows the permission guide card. Each card states:

| Element | Meaning |
| --- | --- |
| Permission name | What macOS calls the restriction |
| Required? | Whether the panel can operate without it |
| Purpose | Why the feature needs it |
| Grant button | Opens the exact System Settings pane |
| Current status | Whether the grant is active |

Accessibility is required because:

- Reading another app's menu bar requires `AXUIElement` access.
- The global event tap is created at session level and can intercept keys.
- Pressing a menu item goes through `AXUIElementPerformAction` and `AXPress`.
- The settings interface marks the permission as missing and offers an entry that opens the correct pane.

System Settings opens **Privacy & Security → Accessibility**. On systems where a raw request would register the app without enabling it, the quickest method is dragging the Kaname icon from the settings interface onto the Accessibility list and then toggling it on.

| Outcome | Behavior |
| --- | --- |
| Granted | Menu scanning, the event tap, and action pressing can proceed |
| Refused | The panel does not appear, the tap fails, menus come back empty, and row execution fails |
| Partially granted | Input Monitoring can act as an optional fallback, but it cannot replace Accessibility |

For deeper TCC mechanics, designated requirements, reset commands, and the difference between `codesign --verify` and `spctl --assess`, see the permission guide.

**Section sources**
- [docs/en/PERMISSIONS.md:1-147](file://docs/en/PERMISSIONS.md#L1-L147)

### Scanning the frontmost app and verifying results

When permissions are ready, Kaname reads the live menu tree. For each item it preserves:

- Title.
- Shortcut.
- Enabled state.
- Menu path.
- Position in the menu hierarchy.

Items without a key equivalent are still presented; running them presses the menu element rather than replaying a chord. If no menu bar is available, the built-in catalog supplies roughly 100 common system, text-editing, Finder, and screenshot shortcuts when enabled.

A successful panel should display:

1. The app name and icon.
2. Modifier chips.
3. Rows grouped under their menu titles.
4. A shortcut column.
5. Disabled rows marked and labeled appropriately.
6. Conflicts when a nearby binding claims the same combination.

**Section sources**
- [README.md:1-78](file://README.md#L1-L78)
- [docs/en/PERMISSIONS.md:1-147](file://docs/en/PERMISSIONS.md#L1-L147)
- [docs/en/FAQ.md:1-166](file://docs/en/FAQ.md#L1-L166)

### First three workflows

#### Workflow 1 — Open the panel with a modifier

Hold the trigger modifier long enough for the pause threshold, normally about 0.5 seconds. The panel stays open after the key is released, because holding is only half of the interaction model; releasing leaves the modifier as part of the ordered filter. The trigger's own press is not treated as a filter token, so the initial view includes complete combinations such as ⌘C.

If nothing appears, check:

- Is at least one trigger switch enabled?
- Is Accessibility granted?
- Is a password field or secure input active?
- Is the current app excluded or menu-bar–less?

See the FAQ and Troubleshooting sections for the ordered diagnostic sequence.

#### Workflow 2 — Narrow the list

Two filter mechanisms are independent but complementary:

| Filter type | Trigger | Result |
| --- | --- | --- |
| Modifier filter | Hold or tick a modifier while the panel is open | Adds a token to the ordered modifier queue |
| Bare-letter filter | Type a single letter while the modifier queue is nonempty | Narrows the remaining list |

The ordered filter remembers position. Backspace removes the last token first: a bare letter if it came last, otherwise its preceding modifier. Adding the same modifier again removes it wherever it sits; a third press re-adds it. Completing a shortcut highlights its description briefly, then closes the panel.

A narrow panel drops the middle menu column before shrinking the title bar. A three-column configuration is deliberately supported by the preview fixture.

#### Workflow 3 — Select, run, and close

| Action | Result |
| --- | --- |
| ↑ / ↓ | Moves selection |
| ← / → | Pages across results |
| Space (default run key) | Executes the selected menu item |
| Return (default copy key) | Copies the displayed shortcut |
| / | Opens the search palette while the panel is open |
| Esc | Closes the panel |
| Clicking a row | Same effect as the run key |
| Completion toast | Briefly confirms the executed shortcut |

The run key first tries an actual Accessibility press. It falls back to chord replay only when the menu press fails and a replay is available. A chord with further steps descends instead of executing. Destructive actions such as sleep, restart, shut down, lock, log out, and force quit are red and are never executed from the panel.

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> HoldingModifier : "Hold trigger modifier"
    HoldingModifier --> PanelOpen : "Pause threshold reached"
    PanelOpen --> Filtering : "Add modifier or bare letter"
    Filtering --> Filtering : "Add or remove tokens"
    PanelOpen --> Selection : "Navigate or select"
    Selection --> Executing : "Press run key"
    Executing --> Closed : "Success or failed replay"
    Selection --> Closed : "Esc"
    PanelOpen --> Closed : "Completion toast"
    Closing --> [*] : "Animation finished"
```

**Diagram sources **
- [README.md:1-78](file://README.md#L1-L78)

**Section sources**
- [README.md:1-78](file://README.md#L1-L78)
- [docs/en/FAQ.md:1-166](file://docs/en/FAQ.md#L1-L166)

## Dependency Analysis

The installation pipeline depends on tools in a strict order. A failure later in the chain must never leave a partially installed application.

| Dependency | Checked by | Failure behavior |
| --- | --- | --- |
| `xcodebuild` | `scripts/build_release.sh` | Error message plus suggestion to select a full Xcode install |
| Full Xcode | `scripts/build_release.sh` | Candidate selection or explicit error |
| Swift macro sandbox | Probed once | Disables the macro plugin subprocess sandbox |
| Xcode Release build | Main build path | Falls back to swiftc, then copies the fallback bundle into the DerivedData product path |
| Commit stamp | `scripts/stamp_commit.sh` | Must happen before signing |
| Signing identity | Developer ID, `Kaname Local`, or ad-hoc | Ad-hoc is allowed by `build_release.sh`, but rejected by the installer |
| Strict signature verification | Both scripts and the installer | Any rejection aborts packaging or installation |
| DMG packaging | Only unless `KANAME_SKIP_DMG=1` | Skipped, but the app path is still printed |
| Notarization | Only when a profile is supplied | No submission occurs without the argument |
| Homebrew cask variables | Rendered by the release publisher | Template values are filled from the uploaded DMG |

```mermaid
graph LR
    Xcode["Full Xcode"] --> Build["Release build"]
    SandboxProbe["sandbox-exec probe"] --> Build
    Build --> ValidApp{"Build succeeded?"}
    ValidApp -->|Yes| Stamp["Commit stamp + codesign"]
    ValidApp -->|No| Swiftc["swiftc fallback"]
    Swiftc --> Stamp
    Stamp --> Verify["Strict codesign verification"]
    Verify --> Product{"Product path"}
    Product -->|Xcode| Derived["DerivedData Release"]
    Product -->|swiftc| Manual["build/manual/Kaname.app"]
    Derived --> Installer["scripts/install.sh"]
    Manual --> Installer
    Installer --> Verified["Staged and identity-checked"]
    Verified --> Installed["/Applications/Kaname.app"]
    Installer --> DMG["Optional homebrew DMG"]
    DMG --> Cask["Distribution/kaname.rb"]
```

**Diagram sources **
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)
- [Distribution/kaname.rb:1-63](file://Distribution/kaname.rb#L1-L63)

**Section sources**
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)
- [Distribution/kaname.rb:1-63](file://Distribution/kaname.rb#L1-L63)

## Performance Considerations

The installation path is intentionally conservative. Copying into a hidden staging path, signing, validating, backing up, and moving atomically adds disk I/O, but prevents a machine from being left without a working application after a partial failure.

The release build keeps the signature stable whenever possible. `Kaname Local` is preferred for everyday local development because its designated requirement survives rebuilds as long as the certificate and bundle ID stay unchanged. Developer ID signing additionally asks for Apple timestamps and optional notarization, so offline development is cheaper with the local identity.

Menu scanning caches per app for 20 seconds, forces a rescan when the front app changes, clears the cache on launch or quit, and refreshes when the language or catalog setting changes. Search queries are not recorded or cached beyond the running session.

**Section sources**
- [scripts/install.sh:1-156](file://scripts/install.sh#L1-L156)
- [scripts/build_release.sh:1-230](file://scripts/build_release.sh#L1-L230)
- [README.md:1-78](file://README.md#L1-L78)

## Troubleshooting Guide

### TCC and permission problems

| Symptom | Where to look | Likely cause |
| --- | --- | --- |
| Permission prompt repeats after every rebuild | Terminal and System Settings | Ad-hoc signature changes the code identity each time |
| Checkbox is on but the app still reports no permission | `tccutil reset Accessibility com.suliveevil.kaname` | Designated requirement changed |
| Gatekeeper blocks first launch | Privacy & Security | Quarantine ticket and missing notarization |
| Accessibility grant passes in one tool but fails in another | App settings page plus System Settings | Cached `AXIsProcessTrusted()` should not be trusted alone |

For the authoritative decision graph, designated requirement behavior, and recovery sequence, use the permission guide.

### Signature problems

| Command or observation | Normal result for this project |
| --- | --- |
| `codesign --verify --strict` | Passes for all supported signatures, including locally self-signed |
| `codesign -dv` | Shows `Authority=Kaname Local` or `Developer ID Application`, no Team ID for the local key |
| `spctl --assess` | Local self-signed builds fail assessment; Developer ID builds pass once notarized |
| Installer message “ad-hoc signed” | The identity check did not find a stable authority |

Never import `Kaname Local` into a shared trust store simply to make Gatekeeper pass. Self-signing is machine-local. Distribution requires Developer ID and notarization.

### Accessibility and AX failures

- Empty panel: `[scan]` logs `noMenus`, `permissionDenied`, `menu-bar attribute missing`, or truncation.
- Panel says last scan: the real menu is currently inaccessible due to full-screen mode, auto-hide behavior, Mission Control, or an AX timeout.
- Row pressed but nothing happened: `[run]` and `[inject]` distinguish refused AX presses from missing targets.
- Secure input hides keys: this applies to password fields and login sessions and is expected behavior.
- Global hotkey rewritten below the event tap: Karabiner and similar tools may change the modifier before Kaname observes it; use the panel variable guard.

Logs live under `~/Library/Application Support/Kaname/logs`, and diagnostics export the relevant archive without requiring a functioning window.

```mermaid
flowchart TD
    Problem["Something does not work"] --> Category{"Which category?"}
    Category -->|"Nothing triggers"| Trigger["Settings → Trigger"]
    Category -->|"Panel absent or empty"| Permission["Settings → Permissions"]
    Category -->|"Keys disappear near passwords"| Secure["Secure input note"]
    Category -->|"Menu items do not run"| Scan["Log category: scan, run, inject"]
    Category -->|"Signature error"| Sign["Terminal codesign and tccutil"]
    Trigger --> Diagnostic["Reproduce with KANAME_PREVIEW, then attach diagnostics"]
    Permission --> Diagnostic
    Secure --> Diagnostic
    Scan --> Diagnostic
    Sign --> Diagnostic
    Diagnostic --> Fix["Apply fix from PERMISSIONS.md or TROUBLESHOOTING.md"]
```

**Diagram sources **
- [docs/en/TROUBLESHOOTING.md:1-200](file://docs/en/TROUBLESHOOTING.md#L1-L200)
- [docs/en/PERMISSIONS.md:1-147](file://docs/en/PERMISSIONS.md#L1-L147)

**Section sources**
- [docs/en/TROUBLESHOOTING.md:1-200](file://docs/en/TROUBLESHOOTING.md#L1-L200)
- [docs/en/PERMISSIONS.md:1-147](file://docs/en/PERMISSIONS.md#L1-L147)
- [docs/en/FAQ.md:1-166](file://docs/en/FAQ.md#L1-L166)

## Conclusion

The intended flow is deliberately narrow and defensive:

- Build or download a signed artifact.
- Install it with `scripts/install.sh`, which validates the staging copy and refuses ad-hoc builds.
- Grant Accessibility once per signing identity, understanding that `Kaname Local` and Developer ID keep TCC grants stable differently.
- Hold the modifier, narrow with modifiers and a bare letter, select and run a row, and close with Esc or completion.
- Keep the README, permission guide, troubleshooting guide, and FAQ linked together rather than duplicating their diagnostic decisions here.

The next steps for a new user are: install, grant Accessibility, open the panel, filter it once, execute a safe row, and then explore the search palette or the Settings panel. Most early issues are answered by the ordered checks in the FAQ and the log categories in the Troubleshooting guide.

[No sources needed since this section summarizes decisions already analyzed above]