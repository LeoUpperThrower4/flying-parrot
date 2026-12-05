import XCTest
import FlyingParrotCore

final class HotkeyCaptureTests: XCTestCase {
    func testMainKeyReleasedFirstWaitsForLastModifier() {
        var capture = HotkeyCapture()
        let mods: Set<Hotkey.Modifier> = [.control, .option]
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
