import SQLite3
import XCTest
@testable import KanameCore

/// BetterTouchTool's store: discovery, the SQL that reads it, and the whole scan.
///
/// The parsers are covered in `ConfigScannerTests` from fixtures. What is left is the part
/// that only a real file can exercise: which store in the folder is the live one, and whether
/// the query still matches a Core Data schema that changes with every BTT release. A wrong
/// answer there is silent — an empty binding list looks exactly like "this tool has no
/// keyboard shortcuts" — so the failure modes are pinned here.
nonisolated final class BetterTouchToolStoreTests: XCTestCase {

    private var home: URL!

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("kaname-btt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private var storeDirectory: URL {
        home.appendingPathComponent("Library/Application Support/BetterTouchTool")
    }

    private func makeStoreDirectory() throws {
        try FileManager.default.createDirectory(at: storeDirectory, withIntermediateDirectories: true)
    }

    /// Creates a Core Data-shaped store: the three columns the scanner selects, nothing else.
    private func makeStore(at path: String, rows: [(pk: Int64, parent: Int64?, json: Data?)]) {
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }

        let create = "CREATE TABLE ZBTTBASEENTITY (Z_PK INTEGER PRIMARY KEY, ZPARENT INTEGER, ZACTIONDATA BLOB)"
        XCTAssertEqual(sqlite3_exec(database, create, nil, nil, nil), SQLITE_OK)

        for row in rows {
            var statement: OpaquePointer?
            let insert = "INSERT INTO ZBTTBASEENTITY (Z_PK, ZPARENT, ZACTIONDATA) VALUES (?, ?, ?)"
            XCTAssertEqual(sqlite3_prepare_v2(database, insert, -1, &statement, nil), SQLITE_OK)
            sqlite3_bind_int64(statement, 1, row.pk)
            if let parent = row.parent {
                sqlite3_bind_int64(statement, 2, parent)
            } else {
                sqlite3_bind_null(statement, 2)
            }
            if let json = row.json {
                json.withUnsafeBytes { raw in
                    // SQLITE_STATIC is safe because the statement is stepped and finalised
                    // before the buffer goes out of scope.
                    sqlite3_bind_blob(statement, 3, raw.baseAddress, Int32(json.count), nil)
                    XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
                    sqlite3_finalize(statement)
                }
            } else {
                sqlite3_bind_null(statement, 3)
                XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
                sqlite3_finalize(statement)
            }
        }
    }

    private func triggerJSON(keyCode: Int, modifiers: Int, title: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "BTTTriggerClass": "BTTTriggerTypeKeyboardShortcut",
            "BTTShortcutKeyCode": keyCode,
            "BTTShortcutModifierKeys": modifiers,
            "BTTPredefinedActionName": title
        ])
    }

    // MARK: - Discovery

    /// A user without BetterTouchTool has no folder at all, and that is not an error.
    func testNoStoreFolderMeansNothingToRead() {
        XCTAssertNil(BetterTouchToolScanner.newestStorePath(homeDirectory: home))
        XCTAssertTrue(BetterTouchToolScanner.scan(homeDirectory: home).isEmpty)
    }

    /// The filename carries the BTT version, so the folder can hold several stores. The newest
    /// one is the live one; the `-wal` and `-shm` sidecars belong to it and must never be
    /// picked instead, and a folder of unrelated files means nothing was found.
    func testTheNewestStoreWinsAndItsSidecarsAreIgnored() throws {
        try makeStoreDirectory()
        let older = storeDirectory.appendingPathComponent("btt_data_store.version_3_386_build_1609")
        let newer = storeDirectory.appendingPathComponent("btt_data_store.version_4_100_build_1800")
        for path in [older, newer] {
            FileManager.default.createFile(atPath: path.path, contents: Data("{}".utf8))
        }
        for suffix in ["-wal", "-shm"] {
            FileManager.default.createFile(
                atPath: newer.path + suffix,
                contents: Data()
            )
        }
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000)],
            ofItemAtPath: older.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 2_000)],
            ofItemAtPath: newer.path
        )
        // A sidecar written after the store itself would otherwise win on modification date.
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 3_000)],
            ofItemAtPath: newer.path + "-wal"
        )

        XCTAssertEqual(BetterTouchToolScanner.newestStorePath(homeDirectory: home), newer.path)
    }

    /// The folder exists but holds nothing that looks like a store.
    func testAFolderWithoutAStoreIsNotAMatch() throws {
        try makeStoreDirectory()
        FileManager.default.createFile(
            atPath: storeDirectory.appendingPathComponent("notes.txt").path,
            contents: Data()
        )
        XCTAssertNil(BetterTouchToolScanner.newestStorePath(homeDirectory: home))
    }

    // MARK: - SQL

    /// `ZPARENT` is nullable and `ZACTIONDATA` is a blob; the scanner has to tell a NULL parent
    /// from a zero one, and a row with no action data is not a row it can use.
    func testRowsKeepTheirParentAndBlobAndSkipEmptyActions() throws {
        let path = home.appendingPathComponent("store.sqlite").path
        let payload = Data("{\"a\":1}".utf8)
        makeStore(at: path, rows: [
            (pk: 1, parent: nil, json: payload),
            (pk: 2, parent: 1, json: payload),
            (pk: 3, parent: nil, json: nil)
        ])

        let rows = BetterTouchToolScanner.fetchRows(fromStoreAt: path)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].pk, 1)
        XCTAssertNil(rows[0].parent)
        XCTAssertEqual(rows[0].json, payload)
        XCTAssertEqual(rows[1].pk, 2)
        XCTAssertEqual(rows[1].parent, 1)
    }

    /// Core Data schemas drift between BTT versions. A store whose table or column has moved
    /// is a layout this scanner cannot read, and an empty list is the honest answer — the
    /// alternative, surfacing an error, would turn every BTT update into a Kaname complaint.
    func testAnUnknownSchemaReadsAsNoRows() throws {
        let path = home.appendingPathComponent("other.sqlite").path
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &database), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(database, "CREATE TABLE ZSOMETHINGELSE (Z_PK INTEGER)", nil, nil, nil), SQLITE_OK)
        sqlite3_close(database)

        XCTAssertTrue(BetterTouchToolScanner.fetchRows(fromStoreAt: path).isEmpty)
    }

    /// A path that is not a database at all — a half-written store, or a file the scanner was
    /// pointed at by a future BTT layout.
    func testAFileThatIsNotADatabaseReadsAsNoRows() throws {
        let path = home.appendingPathComponent("garbage.sqlite").path
        try Data("this is not sqlite".utf8).write(to: URL(fileURLWithPath: path))
        XCTAssertTrue(BetterTouchToolScanner.fetchRows(fromStoreAt: path).isEmpty)
    }

    // MARK: - End to end

    /// The path a user's machine actually takes: find the newest store, read its rows, turn
    /// the keyboard triggers into bindings.
    func testAScanReadsTheNewestStoreInTheFolder() throws {
        try makeStoreDirectory()
        let path = storeDirectory.appendingPathComponent("btt_data_store.v2").path
        makeStore(at: path, rows: [
            (pk: 1, parent: nil, json: try triggerJSON(keyCode: 8, modifiers: 1048576 + 131072, title: "Screenshot")),
            (pk: 2, parent: nil, json: try JSONSerialization.data(withJSONObject: ["BTTAppBundleIdentifier": "BT.G"]))
        ])

        let bindings = BetterTouchToolScanner.scan(homeDirectory: home)
        XCTAssertEqual(bindings.count, 1)
        XCTAssertEqual(bindings[0].chord, KeyChord.combo([.command, .shift], KeyToken("c")))
        XCTAssertEqual(bindings[0].title, "Screenshot")
    }
}
