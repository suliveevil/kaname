import XCTest
@testable import KanameCore

/// Where `karabiner_cli` is found.
///
/// The transport (`KarabinerBridge`) spawns a process and is not worth unit-testing; what can
/// be wrong and would be invisible at runtime is the layout decision, because a version that
/// ships the CLI somewhere else leaves the panel signal silently unsent.
nonisolated final class KarabinerCLILocatorTests: XCTestCase {
    func testMajorVersionReadsTheLeadingNumber() {
        XCTAssertEqual(KarabinerCLILocator.majorVersion("17.0.0"), 17)
        XCTAssertEqual(KarabinerCLILocator.majorVersion("v17"), 17)
        XCTAssertEqual(KarabinerCLILocator.majorVersion("16.10.1"), 16)
        XCTAssertNil(KarabinerCLILocator.majorVersion(""))
        XCTAssertNil(KarabinerCLILocator.majorVersion("beta"))
    }

    /// 17.0 ships the CLI inside the app bundle and no longer creates the old `bin/` folder,
    /// so the bundle path has to be tried first there.
    func testBundlePathComesFirstFrom17() {
        let candidates = KarabinerCLILocator.candidates(version: "17.0.0")
        XCTAssertEqual(candidates.first, KarabinerCLILocator.helpersPath())
        XCTAssertTrue(candidates.contains(KarabinerCLILocator.legacyPath))
    }

    /// A 16.x install has the old path and may not have the bundle one, so the order flips.
    func testLegacyPathComesFirstBefore17() {
        let candidates = KarabinerCLILocator.candidates(version: "16.10.0")
        XCTAssertEqual(candidates.first, KarabinerCLILocator.legacyPath)
        XCTAssertTrue(candidates.contains(KarabinerCLILocator.helpersPath()))
    }

    /// An unreadable app bundle rules out neither layout, and the current one is the likelier.
    func testUnknownVersionTriesTheCurrentLayoutFirst() {
        let candidates = KarabinerCLILocator.candidates(version: nil)
        XCTAssertEqual(candidates.first, KarabinerCLILocator.helpersPath())
        XCTAssertEqual(candidates.count, 4)
    }

    /// A Homebrew install links the CLI into its prefix, which is the fallback when neither
    /// installer path exists.
    func testPrefixPathsAreTriedLast() {
        let candidates = KarabinerCLILocator.candidates(version: "17.0.0")
        XCTAssertEqual(Array(candidates.suffix(2)), KarabinerCLILocator.prefixPaths)
    }

    func testResolveTakesTheFirstExecutableCandidate() {
        let helpers = KarabinerCLILocator.helpersPath()
        let resolved = KarabinerCLILocator.resolve(version: "17.0.0") { $0 == helpers }
        XCTAssertEqual(resolved, helpers)

        let legacy = KarabinerCLILocator.legacyPath
        XCTAssertEqual(
            KarabinerCLILocator.resolve(version: "16.10.0") { $0 == legacy },
            legacy
        )
        XCTAssertNil(KarabinerCLILocator.resolve(version: "17.0.0") { _ in false })
    }

    /// The version is read from the app bundle rather than assumed, so a machine with an older
    /// Karabiner keeps working.
    func testInstalledVersionReadsTheBundlePlist() throws {
        let bundle = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("kp-karabiner-\(UUID().uuidString).app", isDirectory: true)
        try FileManager.default.createDirectory(
            at: bundle.appendingPathComponent("Contents", isDirectory: true),
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: bundle) }

        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleShortVersionString": "17.0.0"],
            format: .xml,
            options: 0
        )
        try data.write(to: plist)

        XCTAssertEqual(KarabinerCLILocator.installedVersion(appBundlePath: bundle.path), "17.0.0")
        XCTAssertNil(KarabinerCLILocator.installedVersion(appBundlePath: bundle.path + "-missing"))
    }
}
