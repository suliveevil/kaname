# Troubleshooting & Diagnostic Reporting

<cite>
**Referenced Files in This Document**
- [PERMISSIONS.md](file://docs/en/PERMISSIONS.md)
- [STATUS.md](file://docs/en/STATUS.md)
- [PRIVACY.md](file://docs/en/PRIVACY.md)
- [TROUBLESHOOTING.md](file://docs/en/TROUBLESHOOTING.md)
- [DiagnosticModel.swift](file://Kaname/Core/Pure/DiagModel.swift)
- [DiagnosticsRedactor.swift](file://Kaname/Core/Pure/DiagnosticsRedactor.swift)
- [DiagnosticsReportBuilder.swift](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift)
- [CrashLogFormatter.swift](file://Kaname/Core/Pure/CrashLogFormatter.swift)
- [ArtifactRetentionPolicy.swift](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift)
- [LogRotationPolicy.swift](file://Kaname/Core/Pure/LogRotationPolicy.swift)
- [DiagnosticsExporter.swift](file://Kaname/Core/Services/DiagnosticsExporter.swift)
- [DiagnosticsReporter.swift](file://Kaname/Core/Engine/DiagnosticsReporter.swift)
- [KarabinerScanner.swift](file://Kaname/Core/Pure/KarabinerScanner.swift)
- [KarabinerBridge.swift](file://Kaname/Core/Services/KarabinerBridge.swift)
- [ShortcutInjector.swift](file://Kaname/Core/Input/ShortcutInjector.swift)
- [SearchKeyRouter.swift](file://Kaname/Core/Pure/SearchKeyRouter.swift)
- [AppDirectory.swift](file://Kaname/Core/AX/AppDirectory.swift)
- [CatalogLoader.swift](file://Kaname/Core/AX/CatalogLoader.swift)
</cite>

## Table of Contents

1. [Introduction](#introduction)
2. [Project Structure](#project-structure)
3. [Core Components](#core-components)
4. [Architecture Overview](#architecture-overview)
5. [Symptom Order and Diagnosis](#symptom-order-and-diagnosis)
6. [How Diagnostics Are Produced](#how-diagnostics-are-produced)
7. [Disk Retention Policy](#disk-retention-policy)
8. [Crash Log Format](#crash-log-format)
9. [Dependency Analysis](#dependency-analysis)
10. [Conclusion](#conclusion)

## Introduction

This manual is ordered by symptom because the same underlying cause can surface as startup failure, a blank panel, missing conflicts, a Karabiner variable that never changes, or an empty search result. The first decision is whether to collect diagnostics before trying environment fixes. When the UI itself is unusable, the `KANAME_EXPORT_DIAGNOSTICS` environment-variable entry point produces an archive without opening any window; when it works normally, use **Settings → General → Diagnostics**.

The diagnostic pipeline writes three distinct artifacts:

| Artifact | Producing component | What it answers |
|---|---|---|
| Daily file log | File log with rotation policy | Which subsystem made which decision? |
| Redacted JSON report | `DiagnosticsReporter` + `DiagnosticsReportBuilder` | Why did this specific run start and scan as it did? |
| ZIP bundle | `DiagnosticsExporter` | Where are the files, what settings summary was active, and what could not be copied? |

The user decides who receives either artifact. The zip does not upload anything over the network.

## Project Structure

Two separate diagnostic concerns sit behind one menu action:

```mermaid
graph TB
    subgraph "User-facing path"
        Settings["Settings Permissions or Diagnostics"]
        ExportMenu["Export diagnostics archive"]
        EnvEntry["KANAME_EXPORT_DIAGNOSTICS launch"]
    end

    subgraph "Assembly layer"
        Exporter["DiagnosticsExporter"]
        ReportBuilder["DiagnosticsReportBuilder.Input"]
        Redactor["DiagnosticsRedactor"]
    end

    subgraph "State sources"
        EngineState["EngineState"]
        SettingsStore["SettingsStore"]
        UsageStore["UsageStore"]
        PermissionCenter["PermissionCenter"]
        DeviceInfo["Device version fields"]
    end

    subgraph "File system"
        Logs["~/Library/Logs/com.suliveevil.kaname"]
        Crashes[".../crash"]
        TempBundle["Temporary Kaname-diagnostics bundle"]
        Zip["Kaname-diagnostics-*.zip"]
    end

    Settings --> Exporter
    ExportMenu --> Exporter
    EnvEntry --> Exporter
    Exporter --> ReportBuilder
    ReportBuilder --> EngineState
    ReportBuilder --> SettingsStore
    ReportBuilder --> UsageStore
    ReportBuilder --> PermissionCenter
    ReportBuilder --> DeviceInfo
    Exporter --> Logs
    Exporter --> Crashes
    Exporter --> TempBundle
    TempBundle --> Zip
    Exporter --> Redactor
```

**Diagram sources**
- [DiagnosticsExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)

**Section sources**
- [DiagnosticsExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)

## Core Components

### Diagnostic output model

A file line is timestamped, level-prefixed, and bracket-tagged. The tag name doubles as the grep keyword, so `[tap]`, `[scan]`, `[run]`, `[inject]`, `[net]`, `[settings]`, `[ui]`, and `[crash]` all work directly from the table in the troubleshooting guide. Levels are verbose, debug, info, warning, and error; warnings and errors are always written, while debug and verbose lines require the explicit setting.

| Level character | Meaning in diagnosis |
|---|---|
| `V` / `D` | Verbose or debug context. Include verbose detail only when reproducing a bug with support. |
| `I` | Normal but notable event, including a permission state change or the tap being re-armed. |
| `W` | Recoverable failure — for example, one CLI write failing while the app keeps working. |
| `E` | Decision-level failure — empty chord, unread target, scan returning no menus. |

**Section sources**
- [DiagnosticModel.swift:1-56](file://Kaname/Core/Pure/DiagModel.swift#L1-L56)
- [TROUBLESHOOTING.md:1-200](file://docs/en/TROUBLESHOOTING.md#L1-L200)

### Redaction rule boundary

Every string in the structured report is passed through a single sanitizer pass at serialization. Every field changed by the sanitizer is named in a `redactedFields` array inside the generated payload. If nothing was removed, the field is absent rather than empty, so a reader can distinguish “nothing matched” from “the entire value vanished.”

Path replacement turns the absolute home directory into `~`. That substitution is deliberately not counted as a redaction: every report contains a home prefix anyway, so listing `dataFolder` on every row would hide actual privacy-sensitive matches.

**Section sources**
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)

### Report structure

The structured report groups identity, permission state, panel state, and scan outcomes under keys whose names mirror the logs. Keys present in the assembled payload always include version, build, macOS version, schema version, accessibility, input monitoring, listener state, catalog size, frontmost app, built-in-catalog usage, selection index, row count, prefix text, scan duration, scan state, conflict counts, usage totals, favorites, data-folder path, visible window titles, and the suggested unified log command.

Partial-success failures are included only when they have information: crash-recovery errors, recent-action-mirror errors, and dropped log-line counts. A JSON encoding problem for the settings snapshot is recorded as `settingsError` rather than aborting the report. A report with missing settings is still attachable; a silent absence of that section is what hides an encoder regression.

| Category | Example field | How to read it |
|---|---|---|
| Identity | `version`, `build`, `bundleID`, `bundlePath`, `macOS` | Confirm the installed artifact reported by **Settings → About**. |
| Permissions | `hasAccessibility`, `hasInputMonitoring` | Do not accept the `AXIsProcessTrusted()` cache alone; compare with **Settings → Permissions**. |
| Engine | `isListening`, `catalogSize`, `usedBuiltInCatalog` | Distinguish “no menus” from “no accessibility grant.” |
| Panel | `panelSelectionIndex`, `panelRowCount`, `prefix` | Answers “Return did nothing” by showing whether a row was selected. |
| Scan | `scanDuration`, `scanState` | Maps to the same enum code used in the file log. |
| Conflicts | `conflicts`, `systemHotkeys` | Tells how many external bindings share chords. |
| Usage | `usageTracked`, `usageTotalPresses`, `favorites` | Confirms the statistics store survived a restart. |
| Data layout | `dataFolder` | Becomes `~/...` after redaction. |
| Error notes | `crashRecoveryErrors`, `actionMirrorError`, `logLinesDropped` | Present only when a previously healthy session has incomplete evidence. |

**Section sources**
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)

### Export manifest and completion codes

The export manifest carries the app’s current version, model, uptime, locale, grants, diagnostics flags, enum-valued settings, lists of collected log and crash files, sanitizer mismatch status, recovery notes, mirror error, and dropped-line count. It also records why each collection step produced less than expected instead of failing the whole archive.

Zip creation fails only if neither the source listing nor the destination creation succeeded. A skipped file is recorded per item and surfaced in `logFilesError` or `crashFilesError`; a locked log file never prevents the rest of the archive from being created. A 20-second bound protects the caller from a network-volume destination.

| Completion code | What happened next | Escalation question |
|---|---|---|
| Archive created with matching sizes | Both artifacts were captured. | Compare permissions, build number and `logLinesDropped`. |
| `archiveFailed` | `ditto` exited non-zero or the destination still does not exist. | Check disk space and whether another process holds the destination. |
| `archiveTimedOut` | The child exceeded 20 seconds and was terminated. | Prefer local storage; test again with the destination outside iCloud sync folders. |
| `manifestFailed` | The pre-redaction payload was not serializable. | Attach the console log around export; do not assume the logs are complete. |

**Section sources**
- [DiagnosticsExporter.swift:1-268](file://Kanca/Core/Services/DiagnosticsExporter.swift#L1-L268)

## Architecture Overview

The troubleshooting flow moves from symptom to log category, then to a bounded investigation.

```mermaid
flowchart TD
    Symptom["One of the symptoms below"] --> Decide{"Can the UI open?"}
    Decide -->|No| EnvPath["Run with KANAME_EXPORT_DIAGNOSTICS set"]
    Decide -->|Yes| MenuPath["Open Settings Permissions or Diagnostics"]
    EnvPath --> Collect["Collect zip and daily log"]
    MenuPath --> Collect
    Collect --> Diagnose["Match symptom to its log categories"]
    Diagnose --> Resolve["Apply the resolution section for that symptom"]
    Resolve --> Verify["Repeat the trigger with verbose logging off"]
    Verify --> Escalate{"Still unresolved?"}
    Escalate -->|No| Close["Record the final outcome in the report"]
    Escalate -->|Yes| Attach["Attach the zip, today's log and the affected app's bundle id"]
```

[No sources needed since this diagram shows a general workflow rather than mapping to specific implementation paths.]

## Symptom Order and Diagnosis

### Application will not start

#### Signature failure

**Symptom:** Gatekeeper blocks launch with “cannot verify the developer,” or notarization assessment fails even though `codesign --verify` passes.

**Diagnosis:**

1. Run `codesign -dv --verbose=4` against the installed bundle.
2. Expect `Authority=Kaname Local`, `flags=0x10000(runtime)` and `TeamIdentifier=not set`.
3. Read the first line carefully: if the certificate authority says ad-hoc, the fallback signing path ran rather than the intended self-signed identity.
4. Run `spctl --assess` to reproduce the distribution check that matters to the user, not just signature completeness.
5. Note that `--strict` verification cannot prove the trust chain satisfies Gatekeeper or distribution requirements.

| Result | Cause | Resolution |
|---|---|---|
| `Authority=ad-hoc` | Build fell back to ad-hoc signing. | Rebuild with `./scripts/setup_signing.sh` once, then rebuild again. |
| `Authority=Kaname Local`, assessment rejected | Missing Developer ID + notarization ticket. | This machine should open via System Settings → Privacy & Security → Open Anyway or by removing the quarantine attribute. |
| Assessment passes, TCC grant missing | New designated requirement. | See the next subsection. |

The harden-runtime flag remains enabled; there is no entitlements file in this repository, so enabling sandboxing is not the correct fix and would break AX menu reads, cross-process presses, global configuration access and the overlay panel.

**Reproduction steps:**

1. Build without a usable certificate.
2. Verify `codesign -dv`.
3. Launch and record the exact Gatekeeper dialog.
4. Record `spctl --assess` output alongside the install method.

**Resolution:** Use the project's signing setup script rather than ad-hoc builds. For development bundles on your own Mac, approve once through the Privacy & Security pane or remove quarantine on the `.app`. Never import the self-signed `Kaname Local` root into the user's trust store; the bundle needs Apple notarization to pass `spctl`, and importing a private CA creates risk that has no benefit here.

**Escalation path:** If both scripts report different authorities or keychains, attach `codesign -dv`, the full install method (Direct DMG, Homebrew, Xcode product), the commit stamp from **Settings → About**, and the exact system message. Do not claim the app signed correctly based only on `--strict`.

**Section sources**
- [PERMISSIONS.md:1-147](file://docs/en/PERMISSIONS.md#L1-L147)
- [STATUS.md:1-111](file://docs/en/STATUS.md#L1-L111)

#### Ad-hoc codesign rejection

**Symptom:** The application launches, but every subsequent rebuild asks for Accessibility again.

**Diagnosis:**

Ad-hoc code signs bind to the resulting blob, not to a stable certificate identity. A Swift rebuild changes that blob, and macOS treats the rebuilt bundle as a new app for the purpose of the accessibility designated requirement. The checkbox may still be ticked, but it matches an old designator.

Confirm the identity with the same `-dv` command used above; an ad-hoc authority is sufficient evidence. Also check whether the rebuild actually came through `scripts/setup_signing.sh`.

**Reproduction steps:**

1. Confirm the existing checkbox is ticked.
2. Rebuild without creating or preserving the `Kaname Local` identity.
3. Observe the repeated permission prompt and the unchanged checkbox.
4. Verify the identity changed.

**Resolution:** Create the stable identity once with `./scripts/setup_signing.sh`. Rebuild afterward. If the stale entry survives across rebuilds, remove it from System Settings → Privacy & Security → Accessibility and relaunch. As a targeted reset, use the Accessibility utility scoped to `com.suliveevil.kaname`, remembering that this clears the grant and requires re-granting.

Do not delete `~/Library/Application Support/Kaname`. That resets settings and usage history; the TCC grant is independent of the application-support directory.

**Escalation path:** Attach `codesign -dv`, the build command, and the resulting permission state. If the grant still breaks on an identical release build, confirm both the `CFBundleVersion` and certificate lifetime before reporting a code issue.

**Section sources**
- [PERMISSIONS.md:38-120](file://docs/en/PERMISSIONS.md#L38-L120)
- [TROUBLESHOOTING.md:130-160](file://docs/en/TROUBLESHOOTING.md#L130-L160)

#### Missing or wrong bundle

**Symptom:** The installer or package points at one Info.plist while **Settings → About** reports a different version, or the DMG contains a renamed bundle.

**Diagnosis:**

`STATUS.md` records both the repository HEAD and the version embedded in `/Applications/Kaname.app`, precisely because a checkout and an installed artifact can disagree. Check the source head, the scheme build configuration, and the installed Info.plist separately.

The build number advanced from 232 to 233 in the audit round while marketing version stayed 2.3.3. Treat them as two distinct facts.

**Reproduction steps:**

1. Record the source revision.
2. Record the installed short version, build number and `KanameCommit`.
3. Record the `Debug` and `Release` Info.plists.
4. Compare with `swift test --disable-sandbox`.

**Resolution:** Use the configured Xcode scheme and derived-data path described in the audit checks. If the DMG and the installer differ, inspect the fallback-build plist template and the `build_release.sh` / `install.sh` mirroring behavior rather than changing only one build stage.

**Escalation path:** Attach source HEAD, scheme, configuration, both Info.plists and the DMG contents. Note whether the mismatch appears under Debug, Release, archive, CI, or only local DerivedData.

**Section sources**
- [STATUS.md:12-60](file://docs/en/STATUS.md#L12-L60)
- [DiagnosticsReportBuilder.swift:70-90](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L70-L90)

### Permission denied

#### Accessibility or Input Monitoring denial

**Symptom:** The panel never appears, shortcuts are dead, or the status page shows a missing grant.

**Diagnosis:**

Accessibility enables the session-level event tap and AX menu reads. Input Monitoring is optional unless a particular system delivery path falls back on it. A ticked checkbox alone is not authoritative because AX authorization may be cached differently from the preference UI.

Check both **Settings → Permissions** entries and the corresponding switch in System Settings → Privacy & Security. Then examine the input category:

| Log fragment | Meaning |
|---|---|
| `event tap installed` | Tap arm succeeded. |
| `failed` | The tap request was refused. |
| `disabled by the system` | macOS pulled the tap, most often after a permission change or sleep; the app attempts to re-arm it. |
| `secure input` | Secure input hid the events; this is macOS behavior, not a tap bug. |

**Reproduction steps:**

1. Disable everything except the modifier gesture or global hotkey.
2. Check both permission pages.
3. Launch and open the status row in **Settings → General → Diagnostics**.
4. If inactive, quit and relaunch.
5. If Accessability is granted but still inactive, enable Input Monitoring temporarily, reproduce, then decide whether the system really required it.

**Resolution:** Grant both when requested. On systems that deliver keys through Input Monitoring, leave it enabled for Kaname even though Accessibility covers the general case in this codebase. If the app repeatedly loses the tap, investigate Power Nap, VPN tools, screen utilities and other agents that periodically refresh system taps.

**Escalation path:** Attach the permissions page screenshot, the input log lines, and the exact OS version where the tap refuses despite a visible grant. Include whether secure input was active immediately before launch.

**Section sources**
- [PERMISSIONS.md:10-38](file://docs/en/PERMISSIONS.md#L10-L38)
- [TROUBLESHOOTING.md:50-90](file://docs/en/TROUBLESHOOTING.md#L50-L90)

#### Stale grants after rebuilds

**Symptom:** System Settings says Accessibility is granted, but the app continues behaving as if it is not.

**Diagnosis:**

The TCC grant is tied to the designator, not merely the bundle identifier. Changing the certificate, renewing the keychain entry, switching between ad-hoc and a fixed certificate, rebuilding under a different Developer ID, or reinstalling over a previous identity can produce a ticked-but-unmatched entry.

`tccutil reset Accessibility com.suliveevil.kaname` clears the grant rather than moving it; expect to grant again. Remove only the leftover Kaname entry when there is a second record holding the old identity.

**Reproduction steps:**

1. Record the installed code signature.
2. Change one element: certificate, bundle id or signing mode.
3. Rebuild and relaunch.
4. Confirm the existing checklist entry still ticks.
5. Apply the reset and record the difference.

**Resolution:** Remove the stale entry and relaunch so the new designator is asked for explicitly. Use the narrow `com.suliveevil.kaname` reset rather than a global Accessibility reset.

**Escalation path:** Provide the signature before and after, the exact command producing it, and the state of both the permission page and the app status after relaunch. Only escalate as a code issue if the signature is provably identical.

**Section sources**
- [PERMISSIONS.md:60-100](file://docs/en/PERMISSIONS.md#L60-L100)
- [TROUBLESHOOTING.md:110-135](file://docs/en/TROUBLESHOOTING.md#L110-L135)

#### Zombie entries

**Symptom:** Two Kaname rows appear in System Settings, or the oldest one stays after the current process no longer exists.

**Diagnosis:**

Legacy identifiers, renames and multiple installs can coexist as records. A manager can hold the same principle: Thaw, Ice and Bartender use a compound identity, and earlier case differences caused some tools to maintain two records for one app. The zombie is the entry that no longer matches the running bundle.

**Reproduction steps:**

1. Enumerate existing Kaname entries.
2. Record the current bundle id and code sign identity.
3. Match each entry to a live or previously launched identity.
4. Delete only the unmatched one.
5. Relaunch and confirm exactly one Kaname record appears.

**Resolution:** Remove orphaned records left by a renamed bundle, a changed certificate or a previous installation location. Restart the app afterwards to confirm a fresh designator is registered.

**Escalation path:** If the running app generates a new record on every launch without the user installing another copy, attach the before/after listing of both System Settings and TCC. The usual cause is a rebuilt ad-hoc signature, not a TCC leak.

**Section sources**
- [PERMISSIONS.md:80-100](file://docs/en/PERMISSIONS.md#L80-L100)
- [TROUBLESHOOTING.md:155-185](file://docs/en/TROUBLESHOOTING.md#L155-L185)

### Blank or incomplete panel

#### Menu bar not accessible

**Symptom:** The panel opens, but the list is empty or immediately falls back.

**Diagnosis:**

The scanner returns a `ScanState` describing why the list is empty. Common values include no menus exposed, permission denial, a missing `menu-bar` attribute, items truncated at `maxItems`, and timeout-induced display of the last successful scan.

Also verify that the menu bar is reachable. Full-screen apps, auto-hidden toolbars, Mission Control, Stage Manager and third-party status-item managers can make the bar physically absent when Kaname asks.

**Reproduction steps:**

1. Reproduce with both Modifier Gesture and Global Hotkeys off, then on.
2. Ensure the menu bar is exposed for the target app.
3. Check `[scan]` lines and note `state=`.
4. Toggle **Use built-in catalog…** only as a controlled comparison, not as proof that the real catalog works.

**Resolution:** If the front app exposes no `NSMenuBar` or lazily constructs it, open the app's normal menu bar once and rescan. If `noMenus` persists despite an exposed bar, inspect the scan timeout path: long-running AX queries time out while still completing in the background, and the visible response comes from memory or the built-in catalog.

**Escalation path:** Attach the `[scan]` block, the `frontmostBundleID` from the report, the exact app, its version, whether a normal menu bar exists, and the `includeBuiltInCatalog` value.

**Section sources**
- [TROUBLESHOOTING.md:70-125](file://docs/en/TROUBLESHOOTING.md#L70-L125)
- [CatalogLoader.swift:1-200](file://Kaname/Core/AX/CatalogLoader.swift#L1-L200)

#### Accessibility recursion failure

**Symptom:** Opening the palette or Settings briefly replaces the intended target, then the panel becomes empty.

**Diagnosis:**

`CatalogLoader.load` rejects scanning Kaname's own process. Before v2.2.0, activating Kaname itself during search or settings interaction could replace the frontmost app and expose an empty menu bar; the guard remains as a defensive record even if the activation race is largely fixed.

**Reproduction steps:**

1. Record the active app before pressing the trigger.
2. Record the frontmost bundle immediately after.
3. Inspect `[scan]` for `refusing to scan Kaname's own process`.
4. Update from a known good release if the message appears on the documented-supported sequence.

**Resolution:** Avoid launching Kaname-owned surfaces while the original frontmost app is mid-menu or mid-setup. If this happens on a supported workflow with a released bundle, attach the surrounding `[ui]` and `[scan]` lines plus the app that was front before the trigger.

**Section sources**
- [CatalogLoader.swift:160-195](file://Kaname/Core/AX/CatalogLoader.swift#L160-L195)
- [TROUBLESHOOTING.md:115-125](file://docs/en/TROUBLESHOOTING.md#L115-L125)

#### App-specific AX quirks

**Symptom:** Some menus appear partially, descriptions differ, or shortcut-equivalent glyphs show differently.

**Diagnosis:**

AX enumerates attributes the owning app exposes. Electron windows with custom chrome, games, terminal emulators and tools that construct menus lazily frequently omit or delay menu attributes. A slow scanner therefore times out earlier than a quiet native Cocoa app.

**Reproduction steps:**

1. Capture catalog size, scan duration and scan state from the report.
2. Repeat with the target app's normal menus already open.
3. Repeat with cache cleared using `CatalogLoader.invalidateAll()` semantics — **Restore defaults** in the menu-scanning settings area, then rescan.
4. If needed, temporarily enable the built-in catalog to confirm whether the real tree is simply unavailable.

**Resolution:** Refresh the app's menu bar first. If the catalogue stays incomplete across versions and the host exposes standard attributes, attach a minimal reproducible app plus the complete `[scan]` block.

**Escalation path:** Include the host app, its runtime framework, whether the problem occurs after a relaunch, whether `maxItems` truncation is logged, and whether the same node is absent from the built-in catalog when enabled for testing.

**Section sources**
- [CatalogLoader.swift:1-200](file://Kaname/Core/AX/CatalogLoader.swift#L1-L200)
- [PRIVACY.md:10-40](file://docs/en/PRIVACY.md#L10-L40)

#### Built-in catalog fallback enabled or disabled

**Symptom:** Rows come from a static catalog rather than the frontmost application.

**Diagnosis:**

The built-in catalog is a deliberate fallback. Its presence means either the scanner found no usable menus or the caller selected it, depending on the feature surface. Look for the accompanying `scanState` and `usedBuiltInCatalog` boolean; they answer whether the live tree was absent or whether the fallback was chosen by policy.

**Reproduction steps:**

1. Confirm the exact scan-state string.
2. Check whether the app genuinely lacks a menu bar.
3. Toggle the built-in catalog option off and repeat under identical conditions.
4. Compare the two results.

**Resolution:** Treat a false fallback as evidence that the menu scan failed, not that the runner is broken. Fix the menu bar reachability or permission condition; the built-in catalog exists only for cases where the target truly exposes no rows.

**Section sources**
- [DiagnosticsReportBuilder.swift:95-115](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L95-L115)
- [CatalogLoader.swift:1-60](file://Kaname/Core/AX/CatalogLoader.swift#L1-L60)

### No conflict results

#### Carbon CopySymbolicHotKeys failure

**Symptom:** Conflicts involving macOS system shortcuts are missing or the total is lower than expected.

**Diagnosis:**

The system-binding count is populated through Carbon's symbolic-hot-key enumeration, separate from menu-scan conflicts. A read failure there suppresses those entries rather than surfacing an unresolvable crash. The `[inject]` and `[run]` categories remain relevant because a missing Carbon reading also changes what can be diagnosed after a click.

If the count is zero but the user knows Spotlight or Mission Control conflicts, verify the log category for the conflict scan itself before blaming `CopySymbolicHotKeys`.

**Reproduction steps:**

1. Confirm the conflict tab loads.
2. Record `systemHotkeys` from the report.
3. Reproduce with the conflicting app clearly in front.
4. Search the log for the conflict-scan category and note whether it reports zero or skips a specific subsystem.

**Resolution:** If only system shortcuts are missing, treat it as an API capability gap rather than a cache bug. Enable the appropriate system privilege if the platform now gates it, reproduce and attach the report with a non-zero system-binding count after repair.

**Escalation path:** Attach the full report, the exact macOS version, and examples of both a missing system binding and a present external conflict. State which part of the conflict list is wrong.

**Section sources**
- [TROUBLESHOOTING.md:135-145](file://docs/en/TROUBLESHOOTING.md#L135-L145)
- [DiagnosticsReportBuilder.swift:105-125](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L105-L125)

#### Scanner config file unreadable

**Symptom:** Third-party shortcuts are absent from the conflict view even though the tool has rules defined.

**Diagnosis:**

`KarabinerScanner.scan` follows an explicit fallback path when the path is absent, when data is null, or when JSON parsing fails. It also filters out simple modifications and bare remaps that declare no mandatory modifier. Those rules are not shortcuts anybody presses as a chord, so suppressing them avoids noise rather than hiding a conflict.

**Reproduction steps:**

1. Confirm the scanned config path exists.
2. Validate the JSON structure independently.
3. Open the same file with `karabiner_cli --show-config`.
4. Confirm the profile marked `selected = true` actually contains `complex_modifications.rules`.
5. Check whether the manipulator's `from.modifiers.mandatory` array is non-empty.

**Resolution:** Repair the JSON, move the intended rule into the selected profile, ensure each manipulator declares at least one mandatory modifier, then rescan through the conflicts interface. Remember that turning config scanning off discards every parsed result until the next scan.

**Escalation path:** Attach the sanitized rule, the resolved profile, and the `[scan]` line naming the file that was attempted or skipped. A malformed file is handled as “no bindings,” so a malformed-JSON panic is itself the escalation item.

**Section sources**
- [KarabinerScanner.swift:1-107](file://Kaname/Core/Pure/KarabinerScanner.swift#L1-L107)
- [PRIVACY.md:30-55](file://docs/en/PRIVACY.md#L30-L55)

#### Cache staleness

**Symptom:** Deleting or editing a rule takes effect after some actions, but not others.

**Diagnosis:**

Menu scans are cached per app identity, PID, language, built-in-catalog choice and Apple-menu visibility for up to 20 seconds in memory, with an on-disk copy lasting up to 10 minutes. A setting that reshapes scanning invalidates both. A rebuild or relaunch does not necessarily discard a freshly written cache unless the fingerprints and identity match.

For config-driven conflicts, the scanner opens files read-only on demand and at rescan. Nothing from those files is persisted beyond memory, so a stale UI is usually about a UI-refresh boundary rather than a disk cache.

**Reproduction steps:**

1. Record `usedBuiltInCatalog`, `catalogSize` and `scanDuration`.
2. Perform the edit or rule change.
3. Force the owning application into the foreground.
4. Rescan through the conflicts interface.
5. Clear scan caches by resetting the related scan setting, then reproduce.

**Resolution:** Trigger a fresh rescan after mutating configuration. If a specific app's rows never update, invalidate its menu entries explicitly; this is especially useful after a hot reload where the process retains its bundle identifier but gets a new pid.

**Escalation path:** Attach the before/after scans, the remembered `control.json` fingerprint if available, and the exact sequence that fails to refresh.

**Section sources**
- [CatalogLoader.swift:25-75](file://Kaname/Core/AX/CatalogLoader.swift#L25-L75)
- [PRIVACY.md:60-95](file://docs/en/PRIVACY.md#L60-L95)

#### Manual rescan needed

**Symptom:** Everything worked before a launcher was restarted or the app was moved.

**Diagnosis:**

Config scanning and menu caching are intentionally lazy. Running an action without a preceding scan leaves no cached data behind, and restoring defaults drops all cached rows. This is by design: rescanning every app on every launch would be expensive and still stale within seconds.

**Reproduction steps:**

1. Quit all relevant apps.
2. Launch the target app once.
3. Open the conflicts panel.
4. Press Refresh or equivalent rescan control.
5. Confirm the newly found binding appears.

**Resolution:** Use the manual rescan control. Automating it for a launcher is fragile compared to asking the user when the panel opens or when a shortcut list is refreshed.

**Section sources**
- [PRIVACY.md:60-95](file://docs/en/PRIVACY.md#L60-L95)
- [CatalogLoader.swift:100-160](file://Kaname/Core/AX/CatalogLoader.swift#L100-L160)

### Karabiner bridge hanging

**Symptom:** While opening or closing the panel, Kaname feels sluggish, or the exit waits noticeably.

**Diagnosis:**

The bridge writes `kaname_panel` once per state change and deduplicates rapid calls through a queue and drain schedule. Each child invocation uses a `terminationHandler` plus a 0.8 second semaphore wait. On timeout, the child is terminated, a warning is logged once, and `publish` continues.

However, `clearAndWait` synchronously drains the queue, which means a wedged `karabiner_cli` blocks the calling thread for exactly one `writeTimeout`. Because the desired value is set before the synchronous call, the operation costs one timeout rather than waiting twice for a queued drain followed by the explicit clear.

The published value is considered accurate only after a successful exit-code-zero call. The initial `lastWritten` is nil precisely so a force quit that left `kaname_panel` at 1 is treated as unknown rather than assumed clean.

**Reproduction steps:**

1. Enable verbose logging.
2. Toggle the panel five times quickly.
3. Record the number of `[settings] Karabiner panel signal not sent` lines.
4. Quit the app and measure whether the final `clearAndWait` stalls.
5. Set `KANAME_KARABINER_CLI` to a synthetic wrapper that sleeps longer than 0.8 s and repeat.

**Resolution:** Restore or reinstall Karabiner Elements' bundled CLI, verify the executable at the default path or override, and confirm the variable is observed from Karabiner's own interface. In automated environments, supply a non-blocking fake through `KANAME_KARABINER_CLI` so the bridge's timeout bound is validated without hanging the suite.

**Escalation path:** Attach the `[settings]` warning, the Karabiner Elements version, whether the CLI is reachable, whether `karabiner_cli` exits with zero, and whether `clearAndWait` staled under an artificial long-lived child. Do not raise the timeout without measuring the real Karabiner socket latency first.

```mermaid
sequenceDiagram
    participant Panel as "Panel lifecycle"
    participant Bridge as "KarabinerBridge"
    participant Queue as "deduplicated drain"
    participant CLI as "karabiner_cli child"
    participant Daemon as "Karabiner daemon"

    Panel->>Bridge: publish(panelIsVisible, isEnabled)
    Bridge->>Bridge: compute desired state
    Bridge->>Queue: async drain
    Queue->>CLI: --set-variables <payload>
    CLI->>Daemon: Unix-socket write
    Daemon-->>CLI: success or failure
    CLI-->>Queue: terminationHandler fires
    Queue->>Bridge: remember lastSuccessful value
    Panel->>Bridge: clearAndWait
    Bridge->>Queue: synchronous drain of latest value
    Queue->>CLI: terminate if writeTimeout reached
    CLI-->>Queue: exit or timed out
    Queue-->>Bridge: return
```

**Diagram sources**
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)

**Section sources**
- [KarabinerBridge.swift:1-177](file://Kaname/Core/Services/KarabinerBridge.swift#L1-L177)
- [KarabinerPanelSignal model referenced by the bridge](file://Kaname/Core/Pure/KarabinerPanelSignal.swift)

### Search returning nothing

#### Scoping filter mismatch

**Symptom:** Results are correct with the scope disabled, but zero when a specific app is selected.

**Diagnosis:**

`AppDirectory.refresh` excludes the Kaname process itself, requires a non-nil bundle identifier, and filters by regular activation policy. Apps launched as a service, agents without a bundle ID, or processes filtered out by excluded-apps rules will not provide rows for that scope. The same scope is used when deciding whether an injection target should become frontmost before replaying a chord.

**Reproduction steps:**

1. Record `frontmostBundleID` from the report and the chosen scope.
2. List the same bundle through `NSWorkspace.runningApplications`.
3. Confirm it is not listed in the exclusion list.
4. Try the same search with the app scope unset.

**Resolution:** Unscope if the app is legitimately excluded, or adjust the exclusion list. If a real desktop app has no bundle ID, treat it as unsupported for scoped search rather than adding a catch-all wildcard.

**Escalation path:** Attach the report's `frontmostBundleID`, the selected scope, the exclusion list, and whether the app still runs without the launcher.

**Section sources**
- [AppDirectory.swift:1-50](file://Kaname/Core/AX/AppDirectory.swift#L1-L50)
- [PRIVACY.md:55-75](file://docs/en/PRIVACY.md#L55-L75)

#### Term not matched due to must-all semantics

**Symptom:** Typing a multi-word phrase finds nothing, while each word individually returns results.

**Diagnosis:**

This is a query-indexing contract question, not a finder failure. A term composed of multiple words or phrases may require every segment to match depending on the indexing strategy and the panel's filtering plan. Compare the exact spelling, whitespace and punctuation entered against the canonical title, because normalization is applied to stored metadata, not necessarily verbatim raw strings.

Pinyin and initials spelling belong to the language/index combination; if pinyin is disabled, only ASCII, Unicode and tokenized form lookups apply.

**Reproduction steps:**

1. Search for the exact English menu title.
2. Search for each substring separately.
3. Test with and without the pinyin or initials index.
4. Record the matched prefix from the report.

**Resolution:** Normalize the expectation with the user: if must-all semantics are intentional, document the shortest unambiguous prefix. If the index should support loose terms, add an index coverage test around the documented spelling set rather than widening the matcher indiscriminately.

**Escalation path:** Attach the query, normalized tokens, language setting, matching row titles and the index type actually used. Include the exact spelling of both pinyin and initials variants.

**Section sources**
- [DiagnosticsReportBuilder.swift:115-125](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L115-L125)
- [PanelFilterPlan model used by the panel flow](file://Kaname/Core/Pure/PanelFilterPlan.swift)

#### Pinyin or initials spelling mismatch

**Symptom:** Native-language searching works for one authoring convention but misses the other.

**Diagnosis:**

Pinyin and initials are distinct spelling axes. If a title was authored in English and pinyin is on, there is still no Chinese correspondence to match. Likewise, initials are only meaningful when the indexer recognizes the constituent words.

**Reproduction steps:**

1. Confirm both axes are enabled.
2. Search for the title in English.
3. Search with the correct pinyin tone or syllable grouping.
4. Search with the initials you believe correspond to the title.
5. Inspect whether the failure is a missing lexeme, wrong spacing, or incorrect character.

**Resolution:** Correct the user spelling or improve documentation around how the title is segmented. Escalate only after proving that an approved spelling does not reach the index under both enabled modes.

**Section sources**
- [DiagnosticsReportBuilder.swift:110-125](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L110-L125)

### Panel not closing on completion

#### Run-key routing

**Symptom:** Pressing Return selects or executes a row, but the panel stays open, or pressing it again repeats the action.

**Diagnosis:**

`SearchKeyRouter` maps arrows, Escape, and slash-only-on-empty queries rather than blindly consuming all characters. Arrow keys without modifiers move selection; Left and Right pass through to the editor. Escape closes the field. Tab remains the system focus-traversal key while the search field has focus and is deliberately not swallowed. A bare slash on an empty query returns focus to the panel.

The runner itself first closes the surface, performs an AX press through the target application, and replays the chord only when the press fails or is refused. The host application receives the chord only once and only when explicitly authorized by that policy.

**Reproduction steps:**

1. Reproduce from the panel versus the search palette.
2. Record `[run] ax-press` and `[inject] target` lines.
3. Check whether the row has a valid menu path or is purely a macro.
4. Repeat with the target app fully in the foreground.

**Resolution:** Activate the target app before triggering, allow its activation timeout, and avoid selecting rows that resolve only to keystrokes rather than a real menu item. If the row is a genuine shortcut with no menu entry, prefer the documented chord-replay fallback rather than expecting the AX path to succeed.

**Escalation path:** Attach the `[run]` verdict, the injected chord, the `targetNotFrontmost` or `targetMissing` reason if present, the exact action performed and whether the row has a menu description.

**Section sources**
- [SearchKeyRouter.swift:1-55](file://Kaname/Core/Pure/SearchKeyRouter.swift#L1-L55)
- [ShortcutInjector.swift:1-223](file://Kaname/Core/Input/ShortcutInjector.swift#L1-L223)
- [TROUBLESHOOTING.md:95-125](file://docs/en/TROUBLESHOOTING.md#L95-L125)

#### Shortcut consumed by the host app

**Symptom:** The panel closes, but the host app consumes the same chord before Kaname can replay it.

**Diagnosis:**

Injection requires an explicit target, verifies the target before posting, preflights the complete chord and resolves alternates in order. If the frontmost app changes during the activation wait, or reaches the front and immediately handles the chord before Kaname posts, the event lands once and is not retried.

Common triggers are apps that activate themselves loudly, window servers that steal focus, or an asynchronous menu-walk completed after the target already changed.

**Reproduction steps:**

1. Keep the target in the foreground for 1 s before pressing run.
2. Reproduce with the panel closed and opened fresh.
3. Record every `[inject]` verdict.
4. Repeat with the target activated from Kaname and from manually clicking it.

**Resolution:** Reduce activation race by ensuring the target app is already frontmost. If a particular app consistently activates itself on keystroke input, treat the mismatch as host-side behavior and document it. Escalate when the injector's `targetNotFrontmost` reason contradicts a visibly focused, unobstructed app.

**Section sources**
- [ShortcutInjector.swift:45-140](file://Kaname/Core/Input/ShortcutInjector.swift#L45-L140)

### Common build errors under sandbox-exec on macOS 27.3

#### Sandbox applies Operation not permitted

**Symptom:** Tests fail immediately with `sandbox_exec: sandbox_apply: Operation not permitted`, even when run by a privileged user.

**Diagnosis:**

macOS 27.3 refuses nested sandbox creation for the invoking process, including tests executed by Xcode, the SwiftPM toolchain or another container. The failure is in the kernel call, not in any Swift library.

Note that `STATUS.md` also records a related pasteboard test message, `sandbox_extension_consume failed: 1 (Operation not permitted)`, which can print alongside otherwise passing tests. That is informational and does not imply a test failure; the suite itself succeeded.

**Reproduction steps:**

1. Run the failing command without `--disable-sandbox` and capture the exact error.
2. Run with `--disable-sandbox`.
3. Run `xcodebuild` under the same configuration with the same Swift toolchain.
4. Confirm the same assertion fails on a second machine, not just one sandboxed shell.

**Resolution:** Pass `OTHER_SWIFT_FLAGS='-disable-sandbox'` to `xcodebuild`, run unit tests with `swift test --disable-sandbox`, and fall back to `scripts/build_swiftc.sh` when the Xcode-based build itself cannot create macro plugin subprocesses. The release script already probes for the condition and applies the flag automatically.

**Escalation path:** Attach the Swift toolchain version, `xcodebuild -version`, the exact invocation, and the first 20 lines of output before the misleading macro-error text. Unless the same error also occurs outside a sandbox, it is an operating-system restriction, not a SwiftPM bug.

**Section sources**
- [STATUS.md:60-111](file://docs/en/STATUS.md#L60-L111)
- [TROUBLESHOOTING.md:135-165](file://docs/en/TROUBLESHOOTING.md#L135-L165)

#### Macro plugin malformed response

**Symptom:** The compiler reports that a macro implementation could not be found or produced a malformed response, even though the toolchain looks installed.

**Diagnosis:**

Swift 6 expands SwiftUI and `@Observable` macros in a `swift-plugin-server` subprocess wrapped by `sandbox-exec`. If macOS refuses sandbox creation, the subprocess never starts, and the build tool reports the closest textual approximation of “macro implementation could not be found … produced malformed response.” The actual failure is the nested sandbox, not a corrupted toolchain.

**Reproduction steps:**

1. Find the macro error line.
2. Scroll up until the sandbox denial appears.
3. Run the same `xcodebuild` command with `-disable-sandbox`.
4. Confirm the macro expansion succeeds when the child can start.

**Resolution:** Use the same flag that `build_release.sh` applies, or let that script perform the detection. Do not repair the toolchain blindly — the Swift macro libraries are intact, and the call to the child is blocked by the kernel.

**Escalation path:** Attach the full build log, the Swift and Xcode versions, and confirmation that `--disable-sandbox` removes the error. If both approaches fail, inspect the plugin server process isolation and toolchain path before escalating to Apple or SwiftPM.

**Section sources**
- [STATUS.md:80-111](file://docs/en/STATUS.md#L80-L111)
- [TROUBLESHOOTING.md:135-170](file://docs/en/TROUBLESHOOTING.md#L135-L170)

## How Diagnostics Are Produced

The recommended starting point is **Settings → General → Diagnostics**. It presents the same controls as the About page but is closer to the support workflow: status, permission state, and one archive export.

When the panel or Settings window cannot open, pass `KANAME_EXPORT_DIAGNOSTICS=/path/to/output.zip` as an argument to the executable. The program collects what it can and exits; this is the recommended method when the UI is the thing that is broken.

```mermaid
flowchart TD
    Start(["Start diagnostics"]) --> Mode{"Can the Settings window open?"}
    Mode -->|Yes| Manual["Use Settings General Diagnostics"]
    Mode -->|No| Env["Set KANAME_EXPORT_DIAGNOSTICS and launch"]
    Manual --> Gather["Read engine state and stores"]
    Env --> Gather
    Gather --> Build["Build DiagnosticsReportBuilder.Input"]
    Build --> Render["Render pretty-printed sorted JSON"]
    Render --> Sanitize["Run DiagnosticsRedactor once"]
    Sanitize --> Bundle["Copy logs and crash folders"]
    Bundle --> Manifest["Write session-info.json"]
    Manifest --> Zip["Create .zip with ditto"]
    Zip --> Done(["Archive ready"])
```

**Diagram sources**
- [DiagnosticsExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)

### Collected fields

| Field group | Fields | Typical diagnostic use |
|---|---|---|
| Identity | `generatedAt`, `version`, `build`, `bundleID`, `bundlePath`, `macOS`, `schemaVersion` | Confirm that the attached artifact matches the user's installed version. |
| Runtime state | `hasAccessibility`, `hasInputMonitoring`, `isListening` | Separate environment permission problems from logic bugs. |
| Catalog state | `catalogSize`, `usedBuiltInCatalog`, `scanDuration`, `scanState` | Decide whether a menu scan timed out, denied permission, or simply found nothing. |
| Panel state | `frontmost`, `frontmostBundleID`, `panelSelectionIndex`, `panelRowCount`, `prefix` | Answer “Return did nothing.” |
| Conflicts | `conflicts`, `systemHotkeys` | Count external vs. system chords. |
| Statistics | `usageTracked`, `usageTotalPresses`, `favorites` | Confirm persistence and usage accumulation. |
| Layout | `dataFolder`, `windowTitles` | Identify user data location and any unexpectedly visible windows. |
| Errors | `crashRecoveryErrors`, `actionMirrorError`, `logLinesDropped` | Show incomplete evidence instead of pretending it is complete. |
| Command | `logCommand` | One copy/paste line to the same logs shown in the archive. |

`settings` is included when it encodes successfully. If it fails, `settingsError` explains why inside the report rather than dropping the whole attachment.

**Section sources**
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)

### Export manifest fields

| Field | Meaning |
|---|---|
| `generatedAt` | Session creation time. |
| `appVersion`, `appBuild`, `macOSVersion`, `modelIdentifier` | Host identity. |
| `uptimeSeconds` | Process lifetime, useful when deciding whether a permission was lost on wake. |
| `locale` | Keyboard and calendar assumptions used by some selectors. |
| `accessibilityGranted`, `inputMonitoringGranted` | Live grant states, checked by `PermissionCenter`. |
| `diagnosticsEnabled`, `verboseEnabled` | Whether the attached logs contain expected content. |
| `settingsSummary` | Enum-valued settings without the user profile. |
| `logFiles`, `crashFiles` | What the zip actually contains. |
| `logFilesError`, `crashFilesError` | Why either list is incomplete. |
| `sanitizerFailedPatterns` | Non-empty means the sanitizer did not apply the expected pattern — important enough to survive into the archive. |
| `crashRecoveryErrors` | Partial fragments recovered on the next launch. |
| `actionMirrorError` | Why the recent-action mirror is out of date. |
| `logLinesDropped` | Number of daily-cap or unwritable lines omitted. |

**Section sources**
- [DiagnosticsExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)

## Disk Retention Policy

### Daily log rotation

| Rule | Default | Effect |
|---|---|---|
| File name basis | Local calendar day | `kaname-YYYY-MM-DD.log`. Midnight rollover follows the user's calendar day. |
| Retention | 7 days | Older files are pruned. |
| Total size cap | 20 MB | Oldest surviving files are deleted until the folder fits. |
| Per-day degradation limit | 5 MB | Larger than this, newer writing degrades toward warning and error only. |
| Today's file | Never deleted | Even if it exceeds the total cap, the writer keeps the live file. |

The pruning algorithm first applies retention and then shrinks the remaining set from oldest to newest. Future-dated files are not expired by age, but their byte size still counts toward the total, preventing a clock attack from expanding the folder indefinitely.

**Section sources**
- [LogRotationPolicy.swift:1-148](file://Kaname/Core/Pure/LogRotationPolicy.swift#L1-L148)
- [TROUBLESHOOTING.md:15-40](file://docs/en/TROUBLESHOOTING.md#L15-L40)

### Crash-report and cache retention

| Artifact | Rule | Rationale |
|---|---|---|
| Crash reports | Keep the newest non-partial report and up to 19 older ones. No age expiry. | A rare crash may recur weeks later; 20 copies keep the pattern visible. |
| Menu-cache entries | Keep the newest and up to 199 others older than 90 days. | Covers a 150–300-application power user and bounds growth to tens of megabytes. |
| Partial crash fragment | Never deleted regardless of age | It is session evidence until the next launch completes it into a full report. |

Both policies keep the newest entry absolutely, because a year-old user should not lose the only report of their sole annual crash. Count rules bound growth, age rules reclaim directories that never filled the count ceiling.

**Section sources**
- [ArtifactRetentionPolicy.swift:1-95](file://Kaname/Core/Pure/ArtifactRetentionPolicy.swift#L1-L95)

### Practical capacity expectations

The file log is designed around seven days and 20 MB. A crash report can carry a recent-actions ring and the tail of that day's file. Menu-cache entries grow roughly with installed applications rather than time. None of these paths escapes `~/Library/Application Support`, `~/Library/Caches` or `~/Library/Logs` under the Kaname subsystem.

Clearing logs is safe: a rescan regrows menu and conflict data, and statistics resume from the persisted `usage.json`. Deleting the Application Support directory destroys settings, pinned shortcuts and usage history.

**Section sources**
- [PRIVACY.md:60-105](file://docs/en/PRIVACY.md#L60-L105)
- [TROUBLESHOOTING.md:15-40](file://docs/en/TROUBLESHOOTING.md#L15-L40)

## Crash Log Format

### Serialized format

A crash report is `kaname-crash-<date>-<kind>.json`. It carries:

- `format`: currently 1.
- `kind`: `nsexception` or `signal`.
- `exceptionName`, `exceptionReason`, or `signalNumber` plus human-readable `signalName`.
- `occurredAt` as UTC epoch seconds.
- `appVersion`, `appBuild`, `macOSVersion`, `modelIdentifier`.
- `isAppActive`.
- `recentActions`: up to 30 non-personal action records with timestamps and optional target bundle IDs.
- Optional `recentActionsError` when the mirror could not be read.
- Optional `callStack` on the exception path.
- Optional `logTail` and `logTailError` because a dying process could not read its own log.

It is encoded with pretty printing and sorted keys. Epoch seconds mean the date format is deterministic and needs no localization; a downstream reader never has to guess.

### Signal fallback fragment

The signal handler writes only pre-allocated, heap-free fields: the `ver`, `build`, `os`, `model`, `pid`, `sig` and `time` lines. Parsing happens at the next launch, because a signal handler cannot safely allocate or run Foundation. Lines are split on `=`, allowing values such as the macOS release string to contain spaces.

A damaged fragment returns `nil`, so a partial crash does not silently corrupt a complete report. The `error` field in the final serialized output documents exactly why serialization failed, rather than leaving behind `{}`, which parses successfully and falsely implies an informative empty report.

```mermaid
flowchart TD
    Crash["Application crash or fatal signal"] --> Write["Write minimal pre-allocated fragment"]
    Write --> NextLaunch["Next Kaname launch"]
    NextLaunch --> Parse["Parse key=value fragment"]
    Parse --> Complete{"Enough fields for a trustworthy report?"}
    Complete -->|No| EmptyFragment["Leave the partial fragment and skip recovery"]
    Complete -->|Yes| Build["Build CrashContext from kernel/process info and recent actions"]
    Build --> Tail["Append daily log tail and any read error"]
    Tail --> Serialize["Pretty-print JSON with sorted keys"]
    Serialize --> Disc["Write kaname-crash-<date>-<kind>.json"]
    EmptyFragment --> Disc
```

**Diagram sources**
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)

### Action-record privacy

An `ActionRecord` carries only the action label, an ISO-agnostic epoch timestamp and the optional target bundle ID. Menu text, typed input and filter strings are not recorded. The crash log therefore distinguishes a behavioral defect from one driven by secrets in the foreground window.

**Section sources**
- [CrashLogFormatter.swift:1-172](file://Kaname/Core/Pure/CrashLogFormatter.swift#L1-L172)
- [DiagnosticModel.swift:40-56](file://Kaname/Core/Pure/DiagModel.swift#L40-L56)

## Dependency Analysis

The diagnostic chain deliberately separates pure assembly from the AppKit state it summarizes, so the report can be constructed from test values without a running main loop.

```mermaid
classDiagram
    class DiagnosticsReporter {
        +makeReport() Data
        -state : EngineState
        -settingsStore : SettingsStore
        -usageStore : UsageStore
        -frontmostBundleID : function
    }

    class DiagnosticsReportBuilder_Input {
        +generatedAt : Date
        +settings : AppSettingsSnapshot
        +hasAccessibility : bool
        +catalogSize : int
        +scanState : ScanState
        +panelSelectionIndex : int
        +prefixText : String
        +homePrefix : String?
    }

    class DiagnosticsReportBuilder {
        +report(input) Data
    }

    class DiagnosticsRedactor {
        +jsonData(payload, homePrefix) Data
    }

    class DiagnosticsExporter_SessionInfo {
        +generatedAt : String
        +accessibilityGranted : bool
        +settingsSummary : map
        +logFilesError : string
        +logLinesDropped : int
    }

    DiagnosticsReporter --> DiagnosticsReportBuilder_Input : "assembles"
    DiagnosticsReportBuilder_Input --> DiagnosticsReportBuilder : "consumed by"
    DiagnosticsReportBuilder --> DiagnosticsRedactor : "single sanitization pass"
    DiagnosticsExporter_SessionInfo --> DiagnosticsRedactor : "same boundary"
```

**Diagram sources**
- [DiagnosticsReporter.swift:1-68](file://Kaname/Core/Engine/DiagnosticsReporter.swift#L1-L68)
- [DiagnosticsReportBuilder.swift:1-134](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L134)
- [DiagnosticsRedactor.swift:1-85](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L85)
- [DiagnosticsExporter.swift:1-268](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L268)

Coupling is intentionally small:

- `DiagnosticsReportBuilder` depends on no `NSApp` instance and no mutable engine state. It receives its `Input` as a value, making the report deterministic in tests.
- `DiagnosticsRedactor` has no knowledge of the engine. Its only filesystem-like assumption is the caller-supplied home prefix.
- `DiagnosticsExporter` owns process I/O and the zip destination, and delegates every field to the pure builder plus `PermissionCenter`, `DeviceInfo`, `Sanitizer` and the file-store counters.
- `DiagnosticsReporter` captures the main-actor snapshot once, so saving a report cannot alter the state being diagnosed.

External dependencies are limited to `FileManager`, `NSApp` windows, `NSRunningApplication`, `NSWorkspace` and `ditto`. There is no telemetry network in this file; the update checker is the only outbound path documented elsewhere.

**Section sources**
- [DiagnosticsReportBuilder.swift:1-20](file://Kaname/Core/Pure/DiagnosticsReportBuilder.swift#L1-L20)
- [DiagnosticsRedactor.swift:1-15](file://Kaname/Core/Pure/DiagnosticsRedactor.swift#L1-L15)
- [DiagnosticsExporter.swift:1-20](file://Kaname/Core/Services/DiagnosticsExporter.swift#L1-L20)

## Conclusion

Triage should follow the same shape for every symptom: collect the daily log and a redacted report, identify the permission or scan state, then apply the smallest resolution — a rebuild under a stable identity, a TCC reset, a forced rescan, an activation timeout, a Karabiner CLI repair, a scoped-search check, or a `sandbox-exec` workaround.

Diagnostics are most valuable when the reader can see the boundary between evidence and omission. The structured report says whether the scanner found no menus, no accessibility grant or a frontmost app that changed. The export manifest says which log files were actually copied. The `redactedFields` list tells the reader exactly which values were stripped. The crash JSON preserves incomplete signal fragments rather than faking a complete report.

Keep the attachment discipline: include the installed version, macOS version, the exact build command when relevant, the symptom sequence and the relevant `[scan]`, `[tap]`, `[run]`, `[inject]`, `[settings]` and `[export]` blocks. Leave the rest of the machine untouched; a clean reproduction is cheaper than a large archive, and the retained files already bound disk growth to seven days and a 20 MB log budget.