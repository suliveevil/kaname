import Foundation

/// User interface language.
nonisolated enum AppLanguage: String, Codable, CaseIterable, Hashable, Sendable {
    case system
    case english
    case chinese

    var titleKey: L10nKey {
        switch self {
        case .system: return .languageSystem
        case .english: return .languageEnglish
        case .chinese: return .languageChinese
        }
    }
}

/// Every user-visible string in the app.
nonisolated enum L10nKey: String, CaseIterable, Sendable {
    // Application / menu bar
    case appName, menuSearch, menuPanel, menuSettings, menuQuit
    case statusLabel, statusReady, statusNoPermission

    // Permissions
    case permissionTitle, permissionAccessibility, permissionAccessibilityHint
    case permissionInputMonitoring, permissionInputMonitoringHint
    case permissionGranted, permissionMissing, permissionRequest, permissionOpenSettings
    case permissionSecureInput, permissionDragHint
    case permissionsTitle, permissionsSubtitle, permissionsPrivacy
    case permissionWizard, permissionGrant, permissionGrantedDone, permissionContinue, permissionQuit
    case panelFavoritesFilter, panelPin, panelUnpin, panelCopyShortcut, panelPassThrough, panelSettings
    case panelRestrictedReason, panelRestrictedNotice, panelUnsupportedSource, panelCopyMenuItem
    case panelRestrictedCopiedShortcut, panelRestrictedCopiedPath
    case panelNoFavorites
    case panelClose, panelPreviousPage, panelNextPage
    case panelModifierFilterHint
    case panelShiftChipHint
    case searchResultCount, searchResultCountOne, searchClearHint
    case overlayCountFormat, searchNoResultsScopedFormat, searchNoResultsHint, ownerBuiltIn
    case searchSubtitle
    case appearanceTheme, themeSystem, themeLight, themeDark
    case appearanceKeyPosition, keyPositionLeft, keyPositionRight
    case appearancePanelOrder, panelOrderByModifier, panelOrderByMenuGroup
    case favoritesPinTop, favoritesFilterable, appearanceFavoritesSection
    case generalIgnoredCommands, generalIgnoredCommandsHint
    case ignoredAddCommand, ignoredSheetTitle, ignoredScopeGlobal, ignoredScopeApp
    case ignoredAppPicker, ignoredCommandTitle, ignoredCommandPlaceholder, ignoredSuggestionsHint
    case ignoredAdd, ignoredCancel, ignoredEmpty
    case generalBehaviorSection
    case generalAddApp, generalRemoveApp, generalNoExcludedApps
    case permissionRequiredBadge, permissionOptionalBadge
    case permissionAccessibilityDetail1, permissionAccessibilityDetail2, permissionAccessibilityDetail3
    case permissionInputMonitoringDetail1, permissionInputMonitoringDetail2
    case permissionGuideDrag, permissionGuideStaleHint
    case permissionGuideGranted, permissionGuideGrantedHint, permissionGuideClose
    case permissionGuideWaiting, permissionGuideWaitingHint
    case permissionGuideSettingsClosed, permissionGuideSettingsClosedHint, permissionGuideOpenSettings
    case permissionGuideCancelled, permissionGuideCancelledHint
    case permissionWaitingForAccess, permissionContinueGrant

    // Trigger
    case triggerTitle, triggerModifierGesture, triggerGlobalHotkey, triggerGesture
    case triggerGestureHold, triggerGestureDoubleTap
    case triggerKey, triggerKeyAnyModifier, triggerKeyLeftControl, triggerKeyLeftOption
    case triggerKeyLeftCommand, triggerKeyRightCommand, triggerKeyRightOption
    case triggerHoldDelay, triggerPanelHotkey, triggerSearchHotkey
    case triggerSwitchHotkey, triggerRecording, triggerRecordingHint, triggerStopRecording
    case triggerEnableAccessibility, triggerUnset, triggerClear
    case triggerKarabinerSignal, triggerKarabinerSignalNote
    case triggerKarabinerSignalMissing

    // Appearance
    case appearanceTitle, appearanceLayoutSection, appearanceKeyStyle, appearanceStyleSymbols, appearanceStyleWords
    case appearanceColumns, appearanceMaxItems, appearanceMaxDescription, appearanceShowDisabled
    case appearanceLanguage, appearancePlacement, appearanceFixedWidth, appearanceFixedHeight
    case appearanceNumberInvalidFormat
    case appearanceSharedSection, appearanceHintPanelSection, appearanceSearchPanelSection
    case settingsSidebarLabel
    case searchOrderByRelevance
    case placementCoverWindow, placementFixedSize, placementFillScreen, placementBesideWindow
    case languageSystem, languageEnglish, languageChinese

    // Ranking
    case statisticsTitle
    case statsSortField, statsSortShortcut, statsSortApp, statsSortDescription
    case rankingUsageSummary, rankingReset, rankingHUD, rankingIncludeBuiltIn
    case rankingDefaults

    // General
    case generalTitle, generalLaunchAtLogin, generalExcludedApps, generalExcludedAppsHint
    case generalShowAppleMenu, generalShowAppleMenuHint
    case generalShowDockIcon, generalShowDockIconHint

    // App menu (built in AppDelegate)
    case menuEdit, menuCut, menuCopy, menuPaste, menuSelectAll, menuSearchShortcuts

    // Statistics
    case statsSection, statsGenericApp, statsNoData, statsOpenDataFolder
    case statsUnknownCommand

    // Main window
    case settingsTitle

    // Row actions
    case rowActionSection, rowActionExecute, rowActionCopy, rowActionHint
    case rowActionPagingTitle, rowActionPagingHint
    case pagingPairCommaPeriod, pagingPairBrackets, pagingPairMinusEqual, pagingPairSemicolonQuote
    case panelActionHint, panelActionHintSearch, panelActionHintCompact
    case panelCopyHintCompact, panelEscCloseHint
    case panelHintEnter, panelHintActive, panelHintActiveCompact
    case auditReasonClaimedByFilter, auditReasonCapturedByPanelKey
    case auditReasonUnresolvedByRouter, auditReasonUnmappableKey
    case auditReasonNoChord, auditReasonDisabledItem, auditReasonRefusedByPolicy
    case auditReasonNoExecutionTarget
    case auditStatusExecutable, auditStatusShortcutBlocked, auditStatusUnreachable
    case settingsAutoAuditUnreachable, settingsAutoAuditHint

    // Overlay
    case overlayNoCandidates, overlayNoCandidatesHint, overlayScanning, overlayPageFormat, overlayUnavailableBadge
    case overlaySectionExpanded, overlaySectionCollapsed
    case panelDisabledReason
    case triggerTip
    case overlayBuiltInBadge, overlayRunning
    case scanPermissionDenied, scanFallbackHint
    case overlayStandInBadge
    case panelRunMenuBarHidden
    case overlayConflictHint, overlayConflictOpen, overlayHint, panelCopied, panelCopyFailed, panelNothingToCopy, panelRunFailed, injectTargetUnavailable, panelIdleHint
    case searchScopeLoading, searchBuiltInNotice, conflictScanFailed, conflictScanPartialFormat
    case rankingResetConfirmTitle, rankingResetConfirmMessage
    case rankingDefaultsConfirmTitle, rankingDefaultsConfirmMessage

    // Search panel
    case searchSubtitleScoped, searchPlaceholder, searchHintRun, searchNoResults
    case searchBackToPanel

    // Conflicts
    case conflictTitle, conflictListTitle, conflictNone, conflictFoundFormat

    // Conflict layers
    case layerDriver, layerEventTap, layerSystem, layerGlobalHotkey, layerGlobal, layerMenuItem
    case layerDriverExplanation, layerEventTapExplanation, layerSystemExplanation
    case layerGlobalHotkeyExplanation, layerGlobalExplanation, layerMenuItemExplanation

    // Conflict categories
    case conflictCategoryMenuOrder, conflictCategorySystemShadow, conflictCategoryToolShadow
    case conflictCategoryToolSelfOverlap
    case conflictCategorySystemVsSystem, conflictCategorySystemVsTool, conflictCategoryToolVsTool
    case conflictCategoryMenuOrderExplanation, conflictCategorySystemShadowExplanation
    case conflictCategoryToolShadowExplanation, conflictCategoryToolSelfOverlapExplanation
    case conflictCategorySystemVsSystemExplanation
    case conflictCategorySystemVsToolExplanation, conflictCategoryToolVsToolExplanation

    // Conflict verdicts
    case conflictVerdictWinnerFormat, conflictVerdictTied, conflictVerdictMenuOrder
    case conflictVerdictUnknown

    // Conflict filters
    case conflictType, conflictTypeAllFormat, conflictTypeEmpty
    case conflictOwner, conflictOwnerAll, conflictOwnerGlobal
    case conflictRescan, conflictScanning, conflictNeverScanned, conflictScannedAtFormat
    case conflictShowMoreFormat

    // Third-party config tools
    case configToolsTitle, configToolsSubtitle, configToolsToggle, configToolsRescan
    case configToolsShowInPanel, configToolsShowInPanelNote
    case configToolsNoneFound, configToolCountFormat, configToolUnreadable
    case configToolsPrivacyNote

    // Combo lookup
    case comboLookupTitle, comboLookupFree, comboLookupOwnerFormat, comboLookupOwnersFormat

    // Diagnostics
    case diagnosticsTitle, diagnosticsEnable, diagnosticsEnableHint
    case diagnosticsVerbose, diagnosticsVerboseHint
    case diagnosticsPath, diagnosticsOpenFolder, diagnosticsExport
    case diagnosticsDoubleTapWindow, diagnosticsDoubleTapWindowHint
    case diagnosticsPrivacyNote, diagnosticsExportDone, diagnosticsExportFailed

    // Live shortcut test
    case testTitle, testStart, testCancel, testListeningFormat, testHint
    case testUnavailableNoPermission, testUnavailableNoTap
    case testVerdictSwallowedByTap, testVerdictSwallowedByTapOne
    case testVerdictReachedApp, testVerdictAlreadyFrontmost
    case testVerdictUnregisteredApp, testVerdictSurvivedUnclaimed
    case testVerdictRewritten, testVerdictNothingSeen
    case testToneConfirmed, testToneInformative, testToneInconclusive
    case testSummarySwallowedNone, testSummarySwallowedOne, testSummarySwallowedMany
    case testSummaryReachedApp, testSummaryAlreadyFrontmost, testSummaryUnregisteredApp
    case testSummarySurvived, testSummarySurvivedRuledOut
    case testSummaryRewritten, testSummaryNothingSeen

    // About
    case aboutTitle, aboutRepository, aboutLicense, aboutDataFolder, aboutDiagnostics, aboutMenuItems
    case aboutExportDiagnostics, aboutDiagnosticsHint
    case aboutReportIssue, aboutReportIssueHint

    // Groups used by the built-in fallback catalog
    case groupSystem, groupFinder, groupTextEditing, groupScreenshot, groupBrowser, groupSystemHotkeys

    // Search scope and export
    case frontmostApp, exportMarkdown

    // Update check
    case updateCheck, updateCheckNow, updateChecking, updateAvailable, updateNone, updateFailed

    // Errors
    case errorEventTap, errorNoAccessibility, errorEventTapStalled, errorEventTapStalledPermanent
}

nonisolated enum L10n {
    /// Resolves `.system` to a concrete language using the user's preferred languages.
    static func resolvedLanguage(
        _ preference: AppLanguage,
        preferred: [String] = Locale.preferredLanguages
    ) -> AppLanguage {
        switch preference {
        case .english: return .english
        case .chinese: return .chinese
        case .system:
            let first = preferred.first?.lowercased() ?? "en"
            return first.hasPrefix("zh") ? .chinese : .english
        }
    }

    /// Translations live in `Resources/Localizable.xcstrings`. `L10nKey` stays the
    /// compile-time key list, so a mistyped key is still a build error, and a key that is
    /// missing from the catalog resolves to its own name — which `LocalizationTests` fails on.
    static func string(_ key: L10nKey, language: AppLanguage) -> String {
        bundle(for: language).localizedString(
            forKey: key.rawValue,
            value: key.rawValue,
            table: "Localizable"
        )
    }

    /// Format helper; falls back to the format string when arguments do not fit.
    static func format(_ key: L10nKey, language: AppLanguage, _ arguments: CVarArg...) -> String {
        String(format: string(key, language: language), arguments: arguments)
    }

    static let availableLanguages: [AppLanguage] = [.system, .english, .chinese]

    // MARK: - Catalog lookup

    /// Internal rather than private so `LocalizationTests` can read the compiled catalog
    /// and prove it holds exactly the keys in `L10nKey`.
    static func bundle(for language: AppLanguage) -> Bundle {
        switch language {
        case .chinese: return chineseBundle
        case .english, .system: return englishBundle
        }
    }

    /// `Bundle.module` only exists in the SwiftPM target. The Xcode app and the swiftc
    /// fallback compile the same sources into the app, where the catalog lands in
    /// `Contents/Resources`.
    private static var resourceBundle: Bundle {
        #if SWIFT_PACKAGE
        return Bundle.module
        #else
        return Bundle.main
        #endif
    }

    // Resolved once: `Bundle` is `Sendable`, so the strict-concurrency build accepts these
    // as plain immutable state and no lookup pays for a path search.
    private static let englishBundle = localizedBundle(code: "en")
    private static let chineseBundle = localizedBundle(code: "zh-Hans")

    private static func localizedBundle(code: String) -> Bundle {
        if let path = resourceBundle.path(forResource: code, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle
        }
        return resourceBundle
    }
}
