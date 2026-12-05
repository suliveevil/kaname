import XCTest
@testable import KanameCore

/// The log tail's three answers.
///
/// The type exists because `[String]` made a day with no log file look exactly like a file
/// that existed and could not be read, which quietly removed the context from every crash
/// report written after a permission problem on the log folder.
nonisolated final class LogTailResultTests: XCTestCase {
    func testAReadFileReturnsItsLinesAndNoError() {
        let result = LogTailResult.lines(["first", "second"])

        XCTAssertEqual(result.lines, ["first", "second"])
        XCTAssertNil(result.error)
    }

    /// No file for that day is what an app that has not written anything yet produces, so it
    /// must not reach the report as a failure.
    func testAMissingFileIsNormalRatherThanAnError() {
        let result = LogTailResult.missing

        XCTAssertEqual(result.lines, [])
        XCTAssertNil(result.error)
    }

    /// The one case where the absent tail is itself evidence, so the reason travels with it.
    func testAnUnreadableFileReportsWhyAndNoLines() {
        let result = LogTailResult.unreadable("permission denied")

        XCTAssertEqual(result.lines, [])
        XCTAssertEqual(result.error, "permission denied")
    }

    /// A day whose file exists but is empty and a day with no file at all are the same
    /// through both accessors; the distinction survives only in the case itself, which is
    /// why callers match on it rather than reading `lines`.
    func testAnEmptyDayStaysDistinguishableFromAMissingFile() {
        let empty = LogTailResult.lines([])

        XCTAssertEqual(empty.lines, LogTailResult.missing.lines)
        XCTAssertEqual(empty.error, LogTailResult.missing.error)
        XCTAssertNotEqual(empty, LogTailResult.missing)
    }
}
