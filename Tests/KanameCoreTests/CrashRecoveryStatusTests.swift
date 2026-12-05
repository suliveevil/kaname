import XCTest
@testable import KanameCore

/// What the launch-time sweep could not turn into a report.
///
/// Every bucket used to end the same way — delete the fragment and move on — so the report
/// could not say whether the folder was unreadable, the fragment was unreadable, or the
/// report could not be written. The wording of each sentence is the whole point of the type:
/// it is what a reader of `session-info.json` has to go on.
nonisolated final class CrashRecoveryStatusTests: XCTestCase {
    private func issue(_ name: String, _ detail: String) -> CrashRecoveryStatus.FragmentIssue {
        CrashRecoveryStatus.FragmentIssue(name: name, detail: detail)
    }

    /// A sweep that found nothing to complain about must add nothing to the report, otherwise
    /// every session says the same thing and the interesting ones drown.
    func testACleanSweepSaysNothing() {
        let status = CrashRecoveryStatus(folderError: nil)

        XCTAssertTrue(status.isEmpty)
        XCTAssertEqual(status.messages, [])
    }

    /// `isEmpty` is the report builder's only question, so each fact on its own has to make
    /// it false — a bucket that stays "empty" while holding an issue would silently drop it.
    func testAnyOneFactMakesTheStatusNonEmpty() {
        XCTAssertFalse(CrashRecoveryStatus(folderError: "no such directory").isEmpty)
        XCTAssertFalse(
            CrashRecoveryStatus(folderError: nil, unreadable: [issue("a.partial", "permission denied")]).isEmpty
        )
        XCTAssertFalse(
            CrashRecoveryStatus(folderError: nil, discarded: [issue("b.partial", "no appVersion")]).isEmpty
        )
        XCTAssertFalse(
            CrashRecoveryStatus(folderError: nil, failedToComplete: [issue("c.partial", "disk full")]).isEmpty
        )
    }

    func testAnUnlistableFolderReportsWhatWentWrong() {
        let status = CrashRecoveryStatus(folderError: "permission denied")

        XCTAssertEqual(status.messages, ["crash folder could not be listed: permission denied"])
    }

    /// "Kept" is the part a reader needs: the fragment is still on disk, so the next launch
    /// can try again and the evidence has not been thrown away.
    func testAnUnreadableFragmentIsReportedAsKept() {
        let status = CrashRecoveryStatus(folderError: nil, unreadable: [issue("a.partial", "permission denied")])

        XCTAssertEqual(status.messages, ["a.partial could not be read and was kept: permission denied"])
    }

    /// The discarded bucket is the only one whose file is gone, and its sentence says so.
    func testADiscardedFragmentIsReportedAsDiscarded() {
        let status = CrashRecoveryStatus(folderError: nil, discarded: [issue("b.partial", "no appVersion")])

        XCTAssertEqual(status.messages, ["b.partial was discarded: no appVersion"])
    }

    /// A fragment that parsed but could not become a report survives to the next launch, which
    /// is a different promise from "kept because it could not be read".
    func testAFragmentThatCouldNotBeCompletedIsReportedAsKeptButIncomplete() {
        let status = CrashRecoveryStatus(folderError: nil, failedToComplete: [issue("c.partial", "disk full")])

        XCTAssertEqual(status.messages, ["c.partial was kept but not completed: disk full"])
    }

    /// The folder error means no fragment was seen, so it is normally alone; when a caller
    /// reports both anyway, the fragments must not disappear behind it.
    func testAFolderErrorDoesNotHideTheFragments() {
        let status = CrashRecoveryStatus(
            folderError: "no such directory",
            unreadable: [issue("a.partial", "permission denied")]
        )

        XCTAssertEqual(
            status.messages,
            [
                "crash folder could not be listed: no such directory",
                "a.partial could not be read and was kept: permission denied"
            ]
        )
    }

    /// Flat and in declaration order, so a reader scanning the report sees the sweep's four
    /// questions in the order they were asked rather than in whatever order they occurred.
    func testMessagesFollowTheOrderTheFactsAreDeclaredIn() {
        let status = CrashRecoveryStatus(
            folderError: "no such directory",
            unreadable: [issue("a.partial", "permission denied")],
            discarded: [issue("b.partial", "no appVersion")],
            failedToComplete: [issue("c.partial", "disk full")]
        )

        XCTAssertEqual(
            status.messages,
            [
                "crash folder could not be listed: no such directory",
                "a.partial could not be read and was kept: permission denied",
                "b.partial was discarded: no appVersion",
                "c.partial was kept but not completed: disk full"
            ]
        )
    }

    /// A sweep that failed on twenty fragments must say twenty things: collapsing a bucket
    /// into one line would hide the fragment names that the reader needs to look up.
    func testEveryIssueInABucketGetsItsOwnLine() {
        let status = CrashRecoveryStatus(
            folderError: nil,
            unreadable: [
                issue("a.partial", "permission denied"),
                issue("b.partial", "truncated")
            ]
        )

        XCTAssertEqual(
            status.messages,
            [
                "a.partial could not be read and was kept: permission denied",
                "b.partial could not be read and was kept: truncated"
            ]
        )
    }
}
