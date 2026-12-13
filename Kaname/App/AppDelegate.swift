import AppKit
import Carbon
import Combine
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settingsStore: SettingsStore
    let usageStore: UsageStore
    /// The only place that knows which concrete windows exist. The engine asks for the
    /// protocols in `Core/Ports`; this is where they are built and handed over, in the one
    /// direction the dependency rule allows (App → Core).
    lazy var engine = ShortcutEngine(settingsStore: settingsStore, usageStore: usageStore) { engine in
        let settings = SettingsWindowController(engine: engine)
        return EnginePresenters(
            panel: SurfacePanelController(engine: engine),
            notices: HUDPanelController(),
            settings: settings,
            permissions: PermissionsWindowController(engine: engine) { [weak settings] in
                settings?.hostingWindow
            },
            guide: PermissionGuidePanelController()
        )
    }

    private var statusItemController: StatusItemController?
    private var backgroundActivity: NSObjectProtocol?
    private var cancellables: Set<AnyCancellable> = []

    /// A `kaname://` request can arrive before `engine.start()` has run — LaunchServices
    /// delivers the GURL event during launch, and an accessory app has no window to wait
    /// for. Queue it instead of dropping it (which looks like "the URL did nothing") or
    /// touching `engine` early (its lazy factory builds every window controller).
    private var pendingAutomation: [AutomationAction] = []
    private var automationReady = false

    override init() {
        // Before anything resolves a log, crash or cache path: those are captured at launch,
        // so a move that ran later would leave them writing into the folders being emptied.
        DataDirectory.migrateLegacyLayout()
        // The crash handler is installed before the first store touches disk: reading
        // settings.json is the earliest point at which this process can die, and a crash
        // there would otherwise leave nothing behind at all.
        CrashReporter.install()
        // Same reason as the crash reporter, one line down: a `SIGTERM` must reach the clean
        // shutdown path, and a mask inherited from the launcher must not swallow it.
        TerminationSignal.install()
        settingsStore = SettingsStore()
        usageStore = UsageStore()
        super.init()

        Diag.configure(
            enabled: settingsStore.settings.diagnosticsEnabled,
            verbose: settingsStore.settings.verboseDiagnostics
        )
        // Reports what the previous session left behind, then writes this session's sentinel.
        CrashReporter.beginSession()
        Diag.info(.start, "launch \(DeviceInfo.summary)")
        // The redaction table is a security control, and `SanitizerRuleCompilationTests` keeps
        // it intact on every test pass — but a test cannot speak for a build already shipped.
        // Say it here, at every launch, because the two reports that also carry this are only
        // produced when someone thinks to ask for one.
        let failedRedactions = Sanitizer.failedPatterns
        if !failedRedactions.isEmpty {
            Diag.warning(.start, "redaction rules not applied: \(failedRedactions.joined(separator: ", "))")
        }
        // The language preference is the one setting whose effect is visible before any UI
        // exists, and "I set it to System but the app is in English" is a support question
        // that this line answers on its own.
        Diag.info(.start, """
            language preference=\(settingsStore.settings.language.rawValue) \
            resolved=\(L10n.resolvedLanguage(settingsStore.settings.language).rawValue) \
            preferred=\(Locale.preferredLanguages.first ?? "?")
            """)
    }

    /// The trigger is the one thing a new user cannot discover by looking at the menu bar.
    /// One HUD on first launch, never again; Settings keeps a button to replay it.
    private static let triggerTipShownKey = "KanameTriggerTipShown"

    private func showTriggerTipIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Self.triggerTipShownKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.triggerTipShownKey)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.engine.showHUD(
                chord: "⌘",
                title: self.engine.localization.text(.triggerTip),
                kind: .info
            )
        }
    }

    /// Registers the GURL handler before AppKit's own launch handling can install one.
    ///
    /// `NSApplicationDelegate.application(_:open:)` is not reliable for an `LSUIElement`
    /// app with a custom `@main`: AppKit only forwards GURL events when its own handler is
    /// installed. Registering explicitly is the one path that works for both a cold launch
    /// and a URL delivered to the already-running instance.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURL(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
        Diag.debug(.ui, "automation: GURL handler installed")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(settingsStore.settings.showDockIcon ? .regular : .accessory)

        // Diagnostic mode runs before the single-instance guard: the whole point is to ask
        // the *installed* copy what it can see, and that copy is usually already running.
        if ProcessInfo.processInfo.environment["KANAME_SELFTEST"] != nil {
            Diag.info(.start, "selftest mode")
            engine.start()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.writeSelfTestAndExit()
            }
            return
        }

        guard ensureSingleInstance() else { return }
        beginBackgroundActivity()

        // Headless export: `KANAME_EXPORT_DIAGNOSTICS=/path/to/report.zip` writes the same
        // archive the settings window produces and exits. It exists so a user can hand over
        // diagnostics from a terminal when the window is the thing that is broken.
        if let path = ProcessInfo.processInfo.environment["KANAME_EXPORT_DIAGNOSTICS"] {
            do {
                try DiagnosticsExporter.export(
                    to: URL(fileURLWithPath: path),
                    settings: settingsStore.settings
                )
                print("diagnostics written to \(path)")
            } catch {
                FileHandle.standardError.write(Data("diagnostics export failed: \(error)\n".utf8))
            }
            NSApp.terminate(nil)
            return
        }

        settingsStore.syncLaunchAtLoginIfNeeded()
        let started = Date()
        engine.start()
        Diag.info(.start, "engine started in \(Int(Date().timeIntervalSince(started) * 1000))ms")
        showTriggerTipIfNeeded()
        flushPendingAutomation()

        // The menu bar item is ours from here on: `StatusItemController` explains why it is
        // no longer a SwiftUI `MenuBarExtra`.
        // Headless rescan: `KANAME_RESCAN_CONFLICTS=1` runs the cross-app conflict scan and
        // leaves the process running, so a support session can produce conflicts-cache.json
        // without opening the settings window.
        if ProcessInfo.processInfo.environment["KANAME_RESCAN_CONFLICTS"] != nil {
            engine.rescanCrossAppConflicts()
        }

        let controller = StatusItemController(engine: engine)
        controller.install()
        statusItemController = controller
        observeDockIconPreference()
        installMainMenu()

        if let mode = ProcessInfo.processInfo.environment["KANAME_PREVIEW"] {
            Diag.info(.start, "preview mode: \(mode)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.engine.startPreview(mode: mode)
            }
        }
    }

    /// Diagnostic mode: reports what the installed app can actually see, then quits.
    ///
    /// The exit is unconditional: the report is written whether or not it could be built, and
    /// the quit runs `performShutdown` like every other exit. It used to bail out early when
    /// the report could not be built — quitting without a word, and without flushing, which
    /// made a failed self-test look like a clean run — and it used to run the shutdown
    /// sequence itself *before* `terminate`, so the sequence ran twice.
    private func writeSelfTestAndExit() {
        do {
            let data = try engine.diagnosticsReport()
            let url = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("kaname-selftest.json")
            try data.write(to: url, options: [.atomic])
            Diag.info(.ui, "selftest written to \(url.path)")
        } catch {
            Diag.error(.ui, "selftest failed: \(error.localizedDescription)")
        }
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        performShutdown()
    }

    /// The one exit sequence. ⌘Q, `NSApp.terminate` from either diagnostics path, and the
    /// self-test all end here.
    ///
    /// The order is the design: it is sorted by what cannot be recovered.
    ///
    /// 1. The sentinel goes first. Deleting it cannot block, and one left behind turns this
    ///    quit into a false "unexpected exit" in the next session's log.
    /// 2. Both stores flush before anything that talks to another process. A debounced edit
    ///    that never reached disk is the only loss here the user cannot undo. These two used
    ///    to sit *after* `engine.stop()`, directly behind an unbounded `karabiner_cli` wait:
    ///    one wedged child and the app hung with the last settings and usage edit still in
    ///    memory, the sentinel already deleted so the forced quit would not even be reported.
    /// 3. The status item goes, then the engine stops. Resetting the Karabiner variable is the
    ///    engine's last act, and that wait is bounded inside `KarabinerBridge`.
    /// 4. A preview session restores the real settings last, and flushes what it restored.
    ///    Restoring them earlier would only hand values to an engine already shutting down.
    ///
    /// Every wait on this path is bounded: `FileLogStore.flushNow` through `markCleanExit`, the
    /// usage write, and each `karabiner_cli` run. None of them may outlast the app.
    private func performShutdown() {
        CrashReporter.markCleanExit()
        if let backgroundActivity {
            ProcessInfo.processInfo.endActivity(backgroundActivity)
            self.backgroundActivity = nil
        }
        // In a preview session this is a no-op by design (`writeNow` returns early), so the
        // screenshot overrides never reach disk; the real values are written by
        // `endPreviewSession` below.
        settingsStore.flush()
        usageStore.flush()
        statusItemController?.uninstall()
        engine.stop()
        settingsStore.endPreviewSession()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        engine.refreshPermissions()
    }

    // MARK: - External automation

    /// The GURL entry point. The raw string is never logged: it is untrusted input and can
    /// carry a query string with another app's data. Only the verdict and the resolved
    /// action name reach the log.
    @objc private func handleGetURL(
        _ event: NSAppleEventDescriptor,
        withReplyEvent reply: NSAppleEventDescriptor
    ) {
        guard let raw = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              raw.count <= AutomationURL.maxLength,
              let url = URL(string: raw) else {
            Diag.warning(.ui, "automation: rejected malformed or oversized GURL event")
            return
        }
        guard let action = AutomationURL.parse(url) else {
            Diag.warning(.ui, "automation: rejected unrecognised kaname URL")
            return
        }
        handleAutomation(action, source: "url")
    }

    /// The one funnel for both `kaname://` URLs and AppleScript commands.
    ///
    /// Internal rather than private because `KanameAutomationCommand` lives in
    /// `AutomationSupport.swift` and needs to reach it.
    func handleAutomation(_ action: AutomationAction, source: String) {
        Diag.info(.ui, "automation: \(source) -> \(action.rawValue)")
        guard automationReady else {
            pendingAutomation.append(action)
            Diag.debug(.ui, "automation: queued until the engine starts")
            return
        }
        performAutomation(action)
    }

    private func flushPendingAutomation() {
        automationReady = true
        let queued = pendingAutomation
        pendingAutomation.removeAll()
        for action in queued { performAutomation(action) }
    }

    private func performAutomation(_ action: AutomationAction) {
        AutomationRouter.perform(action, engine: engine) { [weak self] in
            self?.openAboutPanel()
        }
    }

    /// Clicking the Dock icon (only present when the user asks for it) opens the settings
    /// window: an app with no windows would otherwise appear to do nothing.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { engine.showSettings() }
        return true
    }

    // MARK: - Main menu

    /// A minimal main menu, because the app now has no SwiftUI scene to build one.
    ///
    /// Only the responder chain needs it: ⌘C/⌘V in the app's own text fields and ⌘Q/⌘W in its
    /// own windows are *menu items*, not window behaviour. An agent that shows a text field
    /// without an Edit menu silently loses copy and paste.
    private func installMainMenu() {
        let localization = engine.localization
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "\(localization.text(.aboutTitle)) Kaname",
            action: #selector(openAboutPanel),
            keyEquivalent: ""
        ).target = self
        appMenu.addItem(.separator())
        let settingsItem = appMenu.addItem(
            withTitle: localization.text(.menuSettings),
            action: #selector(openSettingsFromMenu),
            keyEquivalent: ","
        )
        settingsItem.target = self
        let searchItem = appMenu.addItem(
            withTitle: localization.text(.menuSearchShortcuts),
            action: #selector(openSearchFromMenu),
            keyEquivalent: "f"
        )
        searchItem.keyEquivalentModifierMask = [.command, .shift]
        searchItem.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: localization.text(.menuQuit),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: localization.text(.menuEdit))
        // Target stays nil: these travel the responder chain to whichever field has focus.
        editMenu.addItem(withTitle: localization.text(.menuCut), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: localization.text(.menuCopy), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: localization.text(.menuPaste), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: localization.text(.menuSelectAll), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        NSApp.mainMenu = main
    }

    @objc private func openSettingsFromMenu() { engine.showSettings() }
    @objc private func openSearchFromMenu() { engine.showSearch() }

    /// The About panel, with the same version line every other surface shows.
    ///
    /// macOS would otherwise fill it from `CFBundleShortVersionString` plus
    /// `CFBundleVersion` — the "2.2.0 (220)" spelling this change exists to retire. The
    /// build number stays in the bundle for Apple's checks; it is not what identifies
    /// the build to a person.
    @objc private func openAboutPanel() {
        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .applicationVersion: Bundle.main.kanameVersionDisplay,
            .version: ""
        ])
    }

    // MARK: - Background lifetime

    /// Keeps the process out of App Nap and out of the system's "nobody is looking, terminate
    /// me" heuristics.
    ///
    /// The event tap only does useful work while the app is alive, and an agent that naps is
    /// a menu bar icon that stops responding. `userInitiatedAllowingIdleSystemSleep` is the
    /// important choice here: the plain `userInitiated` option also disables idle sleep,
    /// which would keep the whole Mac awake for a shortcut helper.
    private func beginBackgroundActivity() {
        backgroundActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .suddenTerminationDisabled, .automaticTerminationDisabled],
            reason: "Kaname's event tap must stay responsive while it runs in the background"
        )
        Diag.info(.start, "background activity begun (App Nap disabled, idle sleep unaffected)")
    }

    // MARK: - Dock icon

    private func observeDockIconPreference() {
        settingsStore.$settings
            .map(\.showDockIcon)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] show in
                MainActor.assumeIsolated { self?.applyDockIconPreference(show) }
            }
            .store(in: &cancellables)
    }

    private func applyDockIconPreference(_ show: Bool) {
        NSApp.setActivationPolicy(show ? .regular : .accessory)
        Diag.info(.ui, "activation policy: \(show ? "regular (Dock icon)" : "accessory (menu bar only)")")
        // Switching policy can take the status item down with it on some macOS builds; give
        // the system a moment, then check the item is still there.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.statusItemController?.revalidate(reason: "activation policy change")
        }
    }

    private func ensureSingleInstance() -> Bool {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else { return true }
        let current = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .filter { $0.processIdentifier != current }
        guard let existing = others.first else { return true }
        Diag.info(.start, "second instance terminated, activating pid=\(existing.processIdentifier)")
        existing.activate(options: [.activateAllWindows])
        DispatchQueue.main.async { NSApp.terminate(nil) }
        return false
    }
}
