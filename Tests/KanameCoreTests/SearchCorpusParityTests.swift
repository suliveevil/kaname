import XCTest
@testable import KanameCore

/// The palette and the panel must answer one query the same way.
///
/// `search` ranks and truncates; `matchingItems` only decides survival. They share the
/// scoring predicate, but nothing in the type system stops the two paths from drifting —
/// these tests pin the equivalence on the inputs where they could: pinyin titles, chord
/// glyphs, punctuation, and terms that only match as a subsequence.
nonisolated final class SearchCorpusParityTests: XCTestCase {
    private func item(
        _ chord: KeyChord,
        _ title: String,
        group: [String] = ["File"],
        enabled: Bool = true
    ) -> BindingItem {
        BindingItem(
            chord: chord,
            title: title,
            group: group,
            isEnabled: enabled,
            source: .menu,
            appBundleID: "com.example.app"
        )
    }

    private func corpus() -> SearchCorpus {
        let items = [
            item(.combo([.command], KeyToken("t")), "Open Terminal"),
            item(.combo([.command, .shift], KeyToken("p")), "Show Page Setup"),
            item(.combo([.option], KeyToken("c")), "Copy as HTML"),
            item(.empty, "Close Window"),
            item(.empty, "打开终端"),
            item(.combo([.control], KeyToken("x")), "Cut Line")
        ]
        return SearchCorpus(items: items, style: .symbols)
    }

    func testEveryHitFromTheRankedPathMatchesToo() {
        let corpus = corpus()
        for query in ["t", "cmd t", "terminal", "show page", "open", "dakai", "zhongduan", "⌘", "zzz"] {
            let ranked = Set(corpus.search(query, limit: 100).map(\.id))
            let matched = Set(corpus.matchingItems(for: query).map(\.id))
            XCTAssertTrue(
                ranked.isSubset(of: matched),
                "query \(query): ranked hits missing from the match set: \(ranked.subtracting(matched))"
            )
        }
    }

    func testUnlimitedRankedSearchEqualsTheMatchSet() {
        let corpus = corpus()
        for query in ["o", "copy", "cmd", "z"] {
            let ranked = Set(corpus.search(query, limit: corpus.documents.count).map(\.id))
            let matched = Set(corpus.matchingItems(for: query).map(\.id))
            XCTAssertEqual(ranked, matched, "query \(query)")
        }
    }

    func testEmptyQueryKeepsSequenceOrder() {
        let corpus = corpus()
        XCTAssertEqual(corpus.matchingItems(for: "  ").count, corpus.documents.count)
        XCTAssertEqual(corpus.search("   ", limit: 2).count, 2)
    }

    func testIllegalLimitReturnsNothingInsteadOfTrapping() {
        XCTAssertTrue(SearchCorpus(items: [], style: .symbols).search("x", limit: -1).isEmpty)
    }

    func testCaseAndGlyphInsensitivity() {
        XCTAssertTrue(SearchCorpus.contains(token: "TERM", in: "Open Terminal"))
        XCTAssertTrue(SearchCorpus.contains(token: "⌘T", in: "⌘T"))
        XCTAssertFalse(SearchCorpus.contains(token: "zzz", in: "Open Terminal"))
    }

    /// A deterministic sweep instead of hand-picked cases: 200 random titles and 200 random
    /// queries, compared only through invariants. A seeded generator keeps it reproducible —
    /// a flaky property test is a test people delete rather than a bug report.
    func testRandomizedRankedHitsStayInsideTheMatchSet() {
        var random = LCG(seed: 0x5EED_1234)
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz⌘⌥⌃⇧ 0123456789/").map(String.init)
        var items: [BindingItem] = []
        for index in 0..<200 {
            let length = 3 + Int(random.next() % 12)
            let title = (0..<length).map { _ in alphabet[Int(random.next()) % alphabet.count] }.joined()
            let chord: KeyChord = index % 3 == 0 ? .empty : .combo([.command], KeyToken(alphabet[Int(random.next()) % 26]))
            items.append(item(chord, title, group: ["Group \(index % 5)"]))
        }
        let corpus = SearchCorpus(items: items, style: .symbols)

        for _ in 0..<200 {
            let termCount = 1 + Int(random.next() % 3)
            let query = (0..<termCount).map { _ in
                (0..<(1 + Int(random.next() % 5))).map { _ in
                    alphabet[Int(random.next()) % alphabet.count]
                }.joined()
            }.joined(separator: " ")

            let ranked = corpus.search(query, limit: 60)
            XCTAssertLessThanOrEqual(ranked.count, 60)
            let matched = Set(corpus.matchingItems(for: query).map(\.id))
            for hit in ranked {
                XCTAssertTrue(matched.contains(hit.id), "query \(query) ranked a non-matching row")
            }
        }
    }
}

/// A tiny seeded linear congruential generator. Deterministic across runs and platforms,
/// unlike `Int.random` without a seed.
private struct LCG {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 33
    }
}
