import XCTest
@testable import KanameCore

/// Ranking invariants that the flattening rewrite could break without changing any
/// `matchingItems` result: the weights decided which row wins, not which rows survive.
/// None of these would fail if the per-level halving or the title bonus silently vanished,
/// so each one asserts the order the palette promises.
nonisolated final class SearchCorpusRankingTests: XCTestCase {
    private func item(
        _ title: String,
        group: [String],
        key: String = "x",
        modifiers: ModifierSet = [.command]
    ) -> BindingItem {
        BindingItem(chord: .combo(modifiers, KeyToken(key)), title: title, group: group, source: .menu)
    }

    /// A hit in the command's own name must outrank an exact hit in the nearest menu
    /// level, otherwise searching a menu name buries the command that carries it.
    func testTitleHitOutranksExactNearestAncestor() {
        let items = [
            item("Menu Maker", group: ["Root"]),
            item("Zeta", group: ["Menu"])
        ]
        let results = SearchCorpus(items: items, style: .symbols).search("menu")
        XCTAssertEqual(results.map(\.title), ["Menu Maker", "Zeta"])
    }

    /// The nearest ancestor outranks a deeper one: `group` is stored root-first, so
    /// "Menu" is the nearest level of `["Menu"]` and the second level of
    /// `["Menu", "Leaf"]`.
    func testNearestAncestorOutranksADeeperOne() {
        let items = [
            item("Beta", group: ["Menu", "Leaf"]),
            item("Alpha", group: ["Menu"])
        ]
        let results = SearchCorpus(items: items, style: .symbols).search("menu")
        XCTAssertEqual(results.map(\.title), ["Alpha", "Beta"])
    }

    /// The quality ladder inside one haystack: exact, then prefix, then a substring that
    /// gets progressively cheaper the further right it sits.
    func testTitleQualityLadder() {
        let items = [
            item("Submenu", group: ["Root"]),
            item("Menu Bar", group: ["Root"]),
            item("Menu", group: ["Root"])
        ]
        let results = SearchCorpus(items: items, style: .symbols).search("menu")
        XCTAssertEqual(results.map(\.title), ["Menu", "Menu Bar", "Submenu"])
    }

    /// The ASCII prune mask must never remove a row that a non-ASCII token could match:
    /// glyphs like ⌘ live outside the printable range the mask covers, so their tokens
    /// arrive without a mask and fall through to the ordinary scans.
    func testNonASCIIGlyphTokensAreNotPruned() {
        let items = [
            item("输入法", group: ["系统"], key: "space", modifiers: [.control]),
            item("剪切", group: ["编辑"], key: "x", modifiers: [.command])
        ]
        let corpus = SearchCorpus(items: items, style: .symbols)
        XCTAssertEqual(corpus.search("⌘").map(\.title), ["剪切"])
        XCTAssertEqual(corpus.search("⌃").map(\.title), ["输入法"])
    }

    /// A title written only in CJK has no ASCII bytes of its own; its pinyin forms are the
    /// only reason an ASCII query can hit it. If the mask were built before those forms were
    /// appended, ASCII queries would silently stop finding Chinese titles.
    func testASCIIQueryReachesCJKTitleThroughPinyin() {
        let items = [item("打开终端", group: ["文件"])]
        let corpus = SearchCorpus(items: items, style: .symbols)
        XCTAssertEqual(corpus.search("dakai").map(\.title), ["打开终端"])
        XCTAssertEqual(corpus.search("d k z d").map(\.title), ["打开终端"])
        XCTAssertEqual(corpus.matchingItems(for: "DAKAI").map(\.title), ["打开终端"])
    }
}
