import XCTest
@testable import KanameCore

nonisolated final class HotkeyMatcherTests: XCTestCase {
    private let hyper = HotkeySpec(keyCode: 40, modifiers: [.control, .option, .shift, .command])

    func testExactModifiers() {
        XCTAssertTrue(HotkeyMatcher.matches(keyCode: 40, modifiers: [.control, .option, .shift, .command], key: KeyToken("k"), spec: hyper))
    }

    func testHyperKeyToleratesExtraModifier() {
        let withFunction = ModifierSet([.control, .option, .shift, .command])
        let spec = HotkeySpec(keyCode: 40, modifiers: [.control, .option, .command])
        XCTAssertTrue(HotkeyMatcher.matches(keyCode: 40, modifiers: withFunction, key: KeyToken("k"), spec: spec))
    }

    func testTwoModifierHotkeyIsStrict() {
        let spec = HotkeySpec(keyCode: 40, modifiers: [.command, .option])
        XCTAssertFalse(HotkeyMatcher.matches(keyCode: 40, modifiers: [.command, .option, .shift], key: KeyToken("k"), spec: spec))
    }

    func testWrongKeyCode() {
        XCTAssertFalse(HotkeyMatcher.matches(keyCode: 41, modifiers: [.command], key: KeyToken("k"), spec: HotkeySpec(keyCode: 40, modifiers: [.command])))
    }

    /// The key token is a second opinion, not a requirement: an event whose key code already
    /// agrees is not thrown away because the layout produced a different character.
    func testAMissingKeyTokenLeavesTheKeyCodeToDecide() {
        let spec = HotkeySpec(keyCode: 40, modifiers: [.command])
        XCTAssertTrue(HotkeyMatcher.matches(keyCode: 40, modifiers: [.command], key: nil, spec: spec))
        XCTAssertFalse(HotkeyMatcher.matches(keyCode: 40, modifiers: [.command], key: KeyToken("j"), spec: spec))
    }

    /// No recorded hotkey means nothing can match, which is the state the tap is in before
    /// the user records anything.
    func testNothingMatchesWithoutASpec() {
        XCTAssertFalse(HotkeyMatcher.matches(keyCode: 40, modifiers: [.command], key: KeyToken("k"), spec: nil))
        XCTAssertFalse(HotkeyMatcher.shouldSwallow(keyCode: 40, modifiers: [.command], spec: nil))
    }

    /// The swallow decision runs on the event-tap thread and cannot afford the key-token
    /// lookup, so it answers from the key code and the modifiers alone — and it must agree
    /// with `matches` wherever both can answer.
    func testSwallowingIgnoresTheKeyTokenAndAgreesOnModifiers() {
        XCTAssertTrue(HotkeyMatcher.shouldSwallow(keyCode: 40, modifiers: [.control, .option, .shift, .command], spec: hyper))
        XCTAssertFalse(HotkeyMatcher.shouldSwallow(keyCode: 40, modifiers: [.control, .option, .command], spec: hyper))
        XCTAssertFalse(HotkeyMatcher.shouldSwallow(keyCode: 41, modifiers: [.control, .option, .shift, .command], spec: hyper))
    }

    /// A two-modifier hotkey stays strict in both directions: the tap must not swallow a key
    /// that merely carries an extra modifier, because the user may be reaching for something
    /// else with the same key.
    func testAShortHotkeySwallowsOnlyItsExactModifiers() {
        let spec = HotkeySpec(keyCode: 40, modifiers: [.command, .option])
        XCTAssertTrue(HotkeyMatcher.shouldSwallow(keyCode: 40, modifiers: [.command, .option], spec: spec))
        XCTAssertFalse(HotkeyMatcher.shouldSwallow(keyCode: 40, modifiers: [.command, .option, .shift], spec: spec))
        XCTAssertFalse(HotkeyMatcher.shouldSwallow(keyCode: 40, modifiers: [.command], spec: spec))
    }
}
