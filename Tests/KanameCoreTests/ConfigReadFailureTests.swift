import XCTest
@testable import KanameCore

/// A tool whose file exists and cannot be read must say so.
///
/// The settings pane has always had a row for "configured but unreadable", but nothing ever
/// filled `ConfigScanResult.unreadable`: a scan that failed and a tool that was never
/// installed both surfaced as "0 shortcuts". These tests pin the difference, because the
/// failure mode is silent — the user's bindings just are not in the conflict list.
nonisolated final class ConfigReadFailureTests: XCTestCase {
    private var home: URL!

    override func setUp() {
        super.setUp()
        home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("kaname-read-failure-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let home { try? FileManager.default.removeItem(at: home) }
        super.tearDown()
    }

    private func write(_ bytes: [UInt8], to relativePath: String) throws {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(bytes).write(to: url)
    }

    func testUnreadableTextConfigIsReportedNotSwallowed() throws {
        // 0xFF is never valid UTF-8. The old scanner returned [] here and the settings row
        // read "0 shortcuts", which is exactly what an empty skhdrc looks like.
        try write([0xFF, 0xFE, 0x00], to: ".config/skhd/skhdrc")

        let result = ConfigFileScanner.scan(homeDirectory: home, tools: [.skhd])

        XCTAssertEqual(result.counts[.skhd], 0)
        XCTAssertTrue(result.unreadable.contains(.skhd))
        XCTAssertTrue(result.items.isEmpty)
    }

    func testReadableTextConfigIsNotReportedAsUnreadable() throws {
        try write(Array("cmd - t : open -a Terminal\n".utf8), to: ".config/skhd/skhdrc")

        let result = ConfigFileScanner.scan(homeDirectory: home, tools: [.skhd])

        XCTAssertEqual(result.counts[.skhd], 1)
        XCTAssertFalse(result.unreadable.contains(.skhd))
    }

    func testAbsentToolIsNotReportedAsUnreadable() {
        let result = ConfigFileScanner.scan(homeDirectory: home, tools: [.skhd, .hammerspoon])

        XCTAssertTrue(result.unreadable.isEmpty)
        XCTAssertEqual(result.counts.count, 2)
    }

    func testUnreadableJSONIsNotMistakenForAnEmptyConfig() throws {
        try write(Array("{ not json".utf8), to: ".config/karabiner/karabiner.json")

        let result = ConfigFileScanner.scan(homeDirectory: home, tools: [.karabiner])

        XCTAssertEqual(result.counts[.karabiner], 0)
        XCTAssertTrue(result.unreadable.contains(.karabiner))
    }

    func testValidJSONWithoutRulesIsReadable() throws {
        try write(Array(#"{"profiles": [{"selected": true}]}"#.utf8), to: ".config/karabiner/karabiner.json")

        let result = ConfigFileScanner.scan(homeDirectory: home, tools: [.karabiner])

        XCTAssertEqual(result.counts[.karabiner], 0)
        XCTAssertFalse(result.unreadable.contains(.karabiner))
    }
}
