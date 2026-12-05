import XCTest
@testable import KanameCore

/// The presentation contract of a live shortcut test.
///
/// `ComboLookupTests` covers how an observation becomes a verdict. This covers what the
/// callout then says: the callout formats a string when an argument is present and renders
/// plain text when it is not, so a key and its arguments have to arrive together.
nonisolated final class LiveTestVerdictTests: XCTestCase {

    // MARK: - Swallowed by a tap

    /// One candidate is the only shape of this verdict that can name a culprit, so it earns
    /// the confirmed tone and its own headline.
    func testOneSwallowingToolIsNamedInBothHeadlineAndSummary() {
        let verdict = LiveTestVerdict.swallowedByTap(candidates: ["skhd"])
        XCTAssertEqual(verdict.tone, .confirmed)
        XCTAssertEqual(verdict.toneKey, .testToneConfirmed)
        XCTAssertEqual(verdict.headlineKey, .testVerdictSwallowedByTapOne)
        XCTAssertEqual(verdict.headlineArgument, "skhd")
        XCTAssertEqual(verdict.summaryKey, .testSummarySwallowedOne)
        XCTAssertEqual(verdict.summaryArgument, "skhd")
        XCTAssertNil(verdict.summarySecondArgument)
        // The key never reached an app, so no row may be marked as the confirmed owner.
        XCTAssertNil(verdict.confirmedItemID)
    }

    /// The tap chain does not record which of several tools acted, so the headline stays
    /// anonymous and only the summary lists them.
    func testSeveralSwallowingToolsAreListedWithoutBeingNamedAsTheCulprit() {
        let verdict = LiveTestVerdict.swallowedByTap(candidates: ["skhd", "BetterTouchTool"])
        XCTAssertEqual(verdict.tone, .informative)
        XCTAssertEqual(verdict.toneKey, .testToneInformative)
        XCTAssertEqual(verdict.headlineKey, .testVerdictSwallowedByTap)
        XCTAssertNil(verdict.headlineArgument)
        XCTAssertEqual(verdict.summaryKey, .testSummarySwallowedMany)
        XCTAssertEqual(verdict.summaryArgument, "skhd and BetterTouchTool")
        XCTAssertNil(verdict.summarySecondArgument)
        XCTAssertNil(verdict.confirmedItemID)
    }

    /// Blaming a tool the scan never saw at that layer would send the user to the wrong
    /// config, so the argumentless summary says so instead.
    func testASwallowWithNoSuspectNamesNobody() {
        let verdict = LiveTestVerdict.swallowedByTap(candidates: [])
        XCTAssertEqual(verdict.tone, .informative)
        XCTAssertEqual(verdict.toneKey, .testToneInformative)
        XCTAssertEqual(verdict.headlineKey, .testVerdictSwallowedByTap)
        XCTAssertNil(verdict.headlineArgument)
        XCTAssertEqual(verdict.summaryKey, .testSummarySwallowedNone)
        XCTAssertNil(verdict.summaryArgument)
        XCTAssertNil(verdict.summarySecondArgument)
        XCTAssertNil(verdict.confirmedItemID)
    }

    // MARK: - Reached an app

    /// An app coming to the front right after the press is the closest to proof an outside
    /// observer can get, so the row it points at is marked.
    func testAnAppComingToTheFrontIsConfirmedAndMarksItsRow() {
        let verdict = LiveTestVerdict.reachedApp(
            itemID: "com.apple.Safari|cmd+shift+4",
            ownerName: "Safari",
            cameToFront: true
        )
        XCTAssertEqual(verdict.tone, .confirmed)
        XCTAssertEqual(verdict.toneKey, .testToneConfirmed)
        XCTAssertEqual(verdict.headlineKey, .testVerdictReachedApp)
        XCTAssertEqual(verdict.headlineArgument, "Safari")
        XCTAssertEqual(verdict.summaryKey, .testSummaryReachedApp)
        XCTAssertEqual(verdict.summaryArgument, "Safari")
        XCTAssertNil(verdict.summarySecondArgument)
        XCTAssertEqual(verdict.confirmedItemID, "com.apple.Safari|cmd+shift+4")
    }

    /// Nothing came to the front, so a system shortcut could still have taken the key
    /// silently; the wording has to leave that open while still pointing at the row.
    func testAnAppAlreadyInFrontIsInformativeButStillPointsAtItsRow() {
        let verdict = LiveTestVerdict.reachedApp(
            itemID: "com.apple.Safari|cmd+shift+4",
            ownerName: "Safari",
            cameToFront: false
        )
        XCTAssertEqual(verdict.tone, .informative)
        XCTAssertEqual(verdict.toneKey, .testToneInformative)
        XCTAssertEqual(verdict.headlineKey, .testVerdictAlreadyFrontmost)
        XCTAssertEqual(verdict.headlineArgument, "Safari")
        XCTAssertEqual(verdict.summaryKey, .testSummaryAlreadyFrontmost)
        XCTAssertEqual(verdict.summaryArgument, "Safari")
        XCTAssertNil(verdict.summarySecondArgument)
        XCTAssertEqual(verdict.confirmedItemID, "com.apple.Safari|cmd+shift+4")
    }

    // MARK: - An app nobody recorded

    /// The app reacted and the scan has no row for it, so there is nothing to mark and the
    /// name is all the reader gets.
    func testAnAppTheScanNeverRecordedNamesItselfAndMarksNoRow() {
        let verdict = LiveTestVerdict.unregisteredApp(name: "Raycast")
        XCTAssertEqual(verdict.tone, .informative)
        XCTAssertEqual(verdict.toneKey, .testToneInformative)
        XCTAssertEqual(verdict.headlineKey, .testVerdictUnregisteredApp)
        XCTAssertEqual(verdict.headlineArgument, "Raycast")
        XCTAssertEqual(verdict.summaryKey, .testSummaryUnregisteredApp)
        XCTAssertEqual(verdict.summaryArgument, "Raycast")
        XCTAssertNil(verdict.summarySecondArgument)
        XCTAssertNil(verdict.confirmedItemID)
    }

    // MARK: - Rewritten

    /// The two chords read in opposite directions in the sentence — what arrived first, what
    /// was asked for second — so swapping them would describe the wrong tool.
    func testARewrittenKeyReportsWhatArrivedBeforeWhatWasAskedFor() {
        let verdict = LiveTestVerdict.rewritten(expected: "⇧⌘4", observed: "⌘4")
        XCTAssertEqual(verdict.tone, .informative)
        XCTAssertEqual(verdict.toneKey, .testToneInformative)
        XCTAssertEqual(verdict.headlineKey, .testVerdictRewritten)
        XCTAssertNil(verdict.headlineArgument)
        XCTAssertEqual(verdict.summaryKey, .testSummaryRewritten)
        XCTAssertEqual(verdict.summaryArgument, "⌘4")
        XCTAssertEqual(verdict.summarySecondArgument, "⇧⌘4")
        XCTAssertNil(verdict.confirmedItemID)
    }

    // MARK: - Survived unclaimed

    /// Past the event tap layer a system shortcut can take a key without leaving a trace, so
    /// with nothing ruled out the verdict says only that nobody saw a winner.
    func testSurvivingEveryTapWithNoSuspectsIsInconclusive() {
        let verdict = LiveTestVerdict.survivedUnclaimed(ruledOut: [])
        XCTAssertEqual(verdict.tone, .inconclusive)
        XCTAssertEqual(verdict.toneKey, .testToneInconclusive)
        XCTAssertEqual(verdict.headlineKey, .testVerdictSurvivedUnclaimed)
        XCTAssertNil(verdict.headlineArgument)
        XCTAssertEqual(verdict.summaryKey, .testSummarySurvived)
        XCTAssertNil(verdict.summaryArgument)
        XCTAssertNil(verdict.summarySecondArgument)
        XCTAssertNil(verdict.confirmedItemID)
    }

    /// The key got past them, so the tap tools are cleared even though the winner stays
    /// unknown; that is the one thing this result does settle.
    func testSurvivingEveryTapNamesTheToolsItRulesOut() {
        let verdict = LiveTestVerdict.survivedUnclaimed(ruledOut: ["skhd", "BetterTouchTool", "Keyboard Maestro"])
        XCTAssertEqual(verdict.tone, .inconclusive)
        XCTAssertEqual(verdict.toneKey, .testToneInconclusive)
        XCTAssertEqual(verdict.headlineKey, .testVerdictSurvivedUnclaimed)
        XCTAssertNil(verdict.headlineArgument)
        XCTAssertEqual(verdict.summaryKey, .testSummarySurvivedRuledOut)
        XCTAssertEqual(verdict.summaryArgument, "skhd, BetterTouchTool, and Keyboard Maestro")
        XCTAssertNil(verdict.summarySecondArgument)
        XCTAssertNil(verdict.confirmedItemID)
    }

    // MARK: - Nothing seen

    /// An empty listen window says nothing about any binding, so it must not be dressed up
    /// as a result.
    func testNothingSeenCarriesNoArgumentsAndIsInconclusive() {
        let verdict = LiveTestVerdict.nothingSeen
        XCTAssertEqual(verdict.tone, .inconclusive)
        XCTAssertEqual(verdict.toneKey, .testToneInconclusive)
        XCTAssertEqual(verdict.headlineKey, .testVerdictNothingSeen)
        XCTAssertNil(verdict.headlineArgument)
        XCTAssertEqual(verdict.summaryKey, .testSummaryNothingSeen)
        XCTAssertNil(verdict.summaryArgument)
        XCTAssertNil(verdict.summarySecondArgument)
        XCTAssertNil(verdict.confirmedItemID)
    }

    // MARK: - Joining names

    /// The names are joined into one argument so a single format string covers two tools and
    /// six alike; it has to read as prose at each length.
    func testJoinedNamesReadAsProseAtEveryLength() {
        XCTAssertNil(LiveTestVerdict.swallowedByTap(candidates: []).summaryArgument)
        XCTAssertEqual(LiveTestVerdict.swallowedByTap(candidates: ["skhd"]).summaryArgument, "skhd")
        XCTAssertEqual(
            LiveTestVerdict.swallowedByTap(candidates: ["skhd", "Alfred"]).summaryArgument,
            "skhd and Alfred"
        )
        XCTAssertEqual(
            LiveTestVerdict.swallowedByTap(candidates: ["skhd", "Alfred", "Hammerspoon"]).summaryArgument,
            "skhd, Alfred, and Hammerspoon"
        )
    }

    // MARK: - Keys and arguments agree

    /// The callout formats when an argument is present and renders plain text when it is not,
    /// so a key whose string has a placeholder must always arrive with its argument.
    func testEveryVerdictSuppliesTheArgumentsItsStringsExpect() {
        let verdicts: [LiveTestVerdict] = [
            .swallowedByTap(candidates: []),
            .swallowedByTap(candidates: ["skhd"]),
            .swallowedByTap(candidates: ["skhd", "Alfred"]),
            .reachedApp(itemID: "id", ownerName: "Safari", cameToFront: true),
            .reachedApp(itemID: "id", ownerName: "Safari", cameToFront: false),
            .unregisteredApp(name: "Raycast"),
            .survivedUnclaimed(ruledOut: []),
            .survivedUnclaimed(ruledOut: ["skhd"]),
            .rewritten(expected: "⇧⌘4", observed: "⌘4"),
            .nothingSeen
        ]

        for verdict in verdicts {
            let headline = L10n.string(verdict.headlineKey, language: .english)
            XCTAssertEqual(takesArgument(headline), verdict.headlineArgument != nil, "\(verdict)")
            let summary = L10n.string(verdict.summaryKey, language: .english)
            XCTAssertEqual(takesArgument(summary), verdict.summaryArgument != nil, "\(verdict)")
        }
    }

    /// Positional placeholders (`%1$@`) carry the same meaning as `%@` for this check.
    private func takesArgument(_ text: String) -> Bool {
        text.contains("%@") || text.contains("$@")
    }
}
