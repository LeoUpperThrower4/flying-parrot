import XCTest
import FlyingParrotCore

final class HotkeyCaptureTests: XCTestCase {
    func testModifierOnlyCaptureWaitsForFullRelease() {
        var capture = HotkeyCapture()
        let chord: Set<Hotkey.Modifier> = [.control, .shift, .option]
        for flags: Set<Hotkey.Modifier> in [[.shift], [.shift, .control], chord, [.option, .shift], [.option]] {
            XCTAssertNil(capture.handle(.modifiersChanged, modifiers: flags))
        }
        XCTAssertEqual(capture.handle(.modifiersChanged, modifiers: []), Hotkey(modifiers: chord))
        XCTAssertNil(capture.handle(.modifiersChanged, modifiers: []))
    }

    func testModifierOnlyPressAndReleaseEdges() {
        let chord: Set<Hotkey.Modifier> = [.control, .option, .shift]
        let extra = chord.union([.command])
        var hotkey = ModifierHotkey(required: chord, currentlyDown: extra)
        XCTAssertNil(hotkey.update(chord)) // Releasing an extra modifier isn't a press.
        XCTAssertNil(hotkey.update([.option, .shift]))
        XCTAssertEqual(hotkey.update(chord), true)
        XCTAssertNil(hotkey.update(chord))
        XCTAssertNil(hotkey.update(extra))
        XCTAssertEqual(hotkey.update([.shift, .command, .control]), false)
        XCTAssertNil(hotkey.update([]))
        XCTAssertEqual(hotkey.update(chord), true)
    }

    func testHotkeyCodingAcceptsOldAndModifierOnlyShortcuts() throws {
        let legacy = Data(#"{"keyCode":49,"modifiers":["control","option"]}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(Hotkey.self, from: legacy), Preferences().hotkey)
        let chord = Hotkey(modifiers: [.control, .option, .shift])
        XCTAssertEqual(try JSONDecoder().decode(Hotkey.self, from: JSONEncoder().encode(chord)), chord)
    }

    func testMainKeyReleasedFirstWaitsForLastModifier() {
        var capture = HotkeyCapture()
        let mods: Set<Hotkey.Modifier> = [.control, .option]
        XCTAssertNil(capture.handle(.modifiersChanged, modifiers: mods))
        XCTAssertNil(capture.handle(.keyDown(49, isRepeat: false), modifiers: mods))
        XCTAssertNil(capture.handle(.keyUp(49), modifiers: mods))
        XCTAssertNil(capture.handle(.modifiersChanged, modifiers: [.control]))
        XCTAssertEqual(capture.handle(.modifiersChanged, modifiers: []), Hotkey(keyCode: 49, modifiers: mods))
        XCTAssertNil(capture.handle(.modifiersChanged, modifiers: []))
    }

    func testModifierReleasedFirstKeepsOriginalChordUntilMatchingKeyUp() {
        var capture = HotkeyCapture()
        XCTAssertNil(capture.handle(.keyDown(4, isRepeat: false), modifiers: [.command]))
        XCTAssertNil(capture.handle(.modifiersChanged, modifiers: []))
        XCTAssertNil(capture.handle(.keyUp(5), modifiers: []))
        XCTAssertEqual(capture.handle(.keyUp(4), modifiers: []), Hotkey(keyCode: 4, modifiers: [.command]))
    }

    func testBareKeysAndRepeatsDoNotStartCapture() {
        var capture = HotkeyCapture()
        XCTAssertNil(capture.handle(.keyDown(4, isRepeat: false), modifiers: []))
        XCTAssertNil(capture.handle(.keyDown(4, isRepeat: true), modifiers: [.shift]))
        XCTAssertNil(capture.handle(.keyUp(4), modifiers: []))
    }
}
