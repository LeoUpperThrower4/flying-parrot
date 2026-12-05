import AppKit
import XCTest
import FlyingParrotCore
@testable import FlyingParrotApp

final class LiveFieldWritingTests: XCTestCase {
    private final class Editor {
        let view: NSTextView
        let live = LiveFieldWriting(caret: 3)
        var writes: [NSRange] = []
        init() {
            _ = NSApplication.shared
            view = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
            view.string = "🪶‹›"; view.setSelectedRange(live.caret)
        }
        func update(_ delta: String, _ tail: String) throws {
            let field = PlainInsertion(validateBeforeWrite: {}, validateField: {}, selection: view.selectedRange,
                characterCount: { self.view.string.utf16.count }, text: { r in
                    guard NSMaxRange(r) <= self.view.string.utf16.count else { return nil }
                    return (self.view.string as NSString).substring(with: r)
                }, insert: { words in
                    let range = self.view.selectedRange(); self.writes.append(range)
                    self.view.insertText(words, replacementRange: range); return true
                }, moveCaret: { self.view.setSelectedRange($0); return true })
            try live.update(committing: delta, tail: tail, using: field, allowRepair: true)
            XCTAssertFalse(view.hasMarkedText())
        }
    }

    func testCorrectedFirstWindowVisibleThenRevisionAndReleaseNoDuplicate() throws {
        let editor = Editor(); var session = DictationSession()
        let id = try XCTUnwrap(session.press(target: .liveField, previewEnabled: true))
        let step = DictationSession.windowFrames
        for (i, phrase) in ["use state vai", "use state foi", "use state foi bem"].enumerated() {
            session.captured(id: id, through: Int64(i + 1) * step)
            let words = phrase.split(separator: " ").enumerated().map { index, word in
                let t = index < 2 ? Int64(index * 200) : step - 500 + Int64(index - 2) * step
                return TimedWord(String(word), samples: t..<t + 100)
            }
            let window = try XCTUnwrap(session.nextWindow)
            let effects = try session.accept(words, for: window)
            guard case let .updateField(delta, tail) = effects.first else { return XCTFail("not an in-field update") }
            try editor.update(delta, tail)
            XCTAssertEqual(editor.view.string, ["🪶‹useState vai›", "🪶‹useState foi›", "🪶‹useState foi bem›"][i])
        }
        let writes = editor.writes
        XCTAssertEqual(writes.map(\.length), [0, 3, 0])
        let final = session.release(id: id, through: step * 3)
        guard case let .finishField(tail) = final.first else { return XCTFail() }
        try editor.update(tail, ""); XCTAssertEqual(editor.writes, writes)
        XCTAssertEqual(final[1], .record(.init(sessionID: id, text: "useState foi bem")))
    }

    func testReleaseBeforeFirstWindowWritesOnce() throws {
        let e = Editor(); var s = DictationSession()
        let id = try XCTUnwrap(s.press(target: .liveField, previewEnabled: true))
        XCTAssertEqual(s.release(id: id, through: 8000), [])
        let window = try XCTUnwrap(s.nextWindow)
        let effects = try s.accept([TimedWord("react", samples: 0..<3000)], for: window)
        XCTAssertEqual(effects, [.finishField("React"), .record(.init(sessionID: id, text: "React")), .ended])
        try e.update("React", ""); XCTAssertEqual(e.view.string, "🪶‹React›"); XCTAssertEqual(e.writes.count, 1)
    }

    func testCancelAndForeignEdits() throws {
        let e = Editor(); try e.update("Olá 👋", " amiga"); try e.update("", "")
        XCTAssertEqual(e.view.string, "🪶‹Olá 👋›")
        for moved in [false, true] {
            let e = Editor(); try e.update("", "vou")
            if moved { e.view.setSelectedRange(.init(location: 0, length: 0)) }
            else { e.view.insertText("seu", replacementRange: .init(location: 3, length: 3)) }
            let before = e.view.string, selection = e.view.selectedRange()
            XCTAssertThrowsError(try e.update("", "foi")); XCTAssertThrowsError(try e.update("", ""))
            XCTAssertEqual(e.view.string, before); XCTAssertEqual(e.view.selectedRange(), selection); XCTAssertEqual(e.writes.count, 1)
        }
    }
}
