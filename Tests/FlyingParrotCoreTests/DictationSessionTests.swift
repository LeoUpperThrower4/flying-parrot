import XCTest
import FlyingParrotCore

private let step = DictationSession.windowFrames
private func w(_ text: String, _ start: Int64, _ duration: Int64 = 100) -> TimedWord {
    TimedWord(text, samples: start..<start + duration)
}

private func words(_ text: String, at start: Int64 = 0) -> [TimedWord] {
    text.split(separator: " ").enumerated().map { w(String($0.element), start + Int64($0.offset) * 200) }
}

private func accept(_ s: inout DictationSession, _ all: [TimedWord]) throws -> [SessionEffect] {
    let req = try XCTUnwrap(s.nextWindow)
    return try s.accept(all.filter { req.decoderSamples.contains($0.samples.lowerBound) && $0.samples.upperBound <= req.decoderSamples.upperBound }, for: req)
}

final class DictationSessionTests: XCTestCase {
    func testKeyBoundariesCadenceAndShortDrain() throws {
        var s = DictationSession()
        s.captured(id: UUID(), through: 200_000)
        XCTAssertNil(s.nextWindow)
        let id = try XCTUnwrap(s.press(target: .plainField, previewEnabled: false))
        XCTAssertNil(s.press(target: .noField, previewEnabled: true))
        s.captured(id: id, through: step - 1)
        XCTAssertNil(s.nextWindow)
        s.captured(id: id, through: step)
        let first = try XCTUnwrap(s.nextWindow)
        XCTAssertEqual(first.newSamples, 0..<40_000)
        XCTAssertEqual(Double(step) / Double(DictationSession.sampleRate), 2.5)
        XCTAssertEqual(s.release(id: id, through: step + 700), [])
        XCTAssertFalse(s.isCapturing)
        s.captured(id: id, through: step * 5)
        XCTAssertEqual(try s.accept(words("Vou"), for: first), [])
        XCTAssertEqual(try s.accept(words("obsoleto"), for: first), [])
        XCTAssertEqual(s.nextWindow?.newSamples, step..<step + 700)
        let effects = try accept(&s, words("Vou") + words("revisar", at: step))
        XCTAssertEqual(effects.first, .insertFinal("Vou revisar"))
        XCTAssertNil(s.nextWindow); XCTAssertNil(s.sessionID)
        XCTAssertEqual(s.release(id: id, through: step + 700), [])
    }

    func testMarkedFiveUpdatesAndReleaseKeepSurroundingText() throws {
        var s = DictationSession(), confirmed = ""
        let id = try XCTUnwrap(s.press(target: .markedField, previewEnabled: true))
        let terms = ["Vou", "revisar", "o", "PR", "because"]
        let transcript = terms.enumerated().map { w($0.element, Int64($0.offset + 1) * step - 500) }
        s.captured(id: id, through: step * 5)
        let expected = [SessionEffect.compose(newlyCommitted: "", marked: "Vou"),
                        .compose(newlyCommitted: "", marked: "Vou revisar"),
                        .compose(newlyCommitted: "", marked: "Vou revisar o"),
                        .compose(newlyCommitted: "Vou revisar", marked: " o PR"),
                        .compose(newlyCommitted: " o", marked: " PR because")]
        for i in expected.indices {
            let effects = try accept(&s, transcript)
            XCTAssertEqual(effects, [expected[i]])
            guard case let .compose(delta, tail) = effects.first else { return XCTFail() }
            confirmed += delta
            XCTAssertEqual("antes 👋 " + confirmed + tail + " depois", "antes 👋 " + terms.prefix(i + 1).joined(separator: " ") + " depois")
        }
        let result = s.release(id: id, through: 5 * step)
        XCTAssertEqual(result.first, .finishMarked(" PR because"))
        guard case let .record(entry) = result[1] else { return XCTFail() }
        XCTAssertEqual(entry.text, "Vou revisar o PR because")
    }

    func testEscEarlyLateFloatingAndRestartInvalidatesOldCallback() throws {
        for (target, n) in [(DictationTarget.markedField, 1), (.markedField, 4), (.plainField, 4), (.noField, 1)] {
            var s = DictationSession()
            let id = try XCTUnwrap(s.press(target: target, previewEnabled: true))
            s.captured(id: id, through: step * Int64(n + 1))
            for _ in 0..<n { _ = try accept(&s, words("texto confirmado")) }
            let outstanding = try XCTUnwrap(s.nextWindow)
            XCTAssertEqual(s.cancel(id: id), target == .markedField ? [.cancelMarked, .ended] : [.ended])
            _ = s.press(target: .plainField, previewEnabled: true)
            XCTAssertEqual(s.release(id: id, through: 0), [])
            XCTAssertEqual(try s.accept(words("atraso"), for: outstanding), [])
            XCTAssertTrue(s.isCapturing)
        }
    }

    func testFloatingOrDisabledUntilSingleFinalAndClipboardNotice() throws {
        for target in [DictationTarget.markedField, .plainField, .noField] {
            for preview in [false, true] where target != .markedField || !preview {
                var s = DictationSession()
                let id = try XCTUnwrap(s.press(target: target, previewEnabled: preview))
                s.captured(id: id, through: step)
                let text = "Vou revisar o PR because the tests are failing"
                XCTAssertEqual(try accept(&s, words(text)), preview ? [.floatingPreview("PR because the tests are failing")] : [])
                let final = s.release(id: id, through: step)
                XCTAssertEqual(final.first, target == .noField ? .clipboard(text: text, notice: "transcript on clipboard") : .insertFinal(text))
                guard case let .record(entry) = final[1] else { return XCTFail() }
                XCTAssertEqual(entry.text, text); XCTAssertEqual(entry.sessionID, id)
                XCTAssertEqual(final.last, .ended)
            }
        }
    }

    func testIgnoredFirstMarkSwitchesToFloatingAndInsertsOnlyFinal() throws {
        var s = DictationSession()
        let id = try XCTUnwrap(s.press(target: .markedField, previewEnabled: true))
        s.captured(id: id, through: step * 2)
        XCTAssertEqual(try accept(&s, words("um")), [.compose(newlyCommitted: "", marked: "um")])
        XCTAssertTrue(s.useFloatingPreview(id: id))
        let full = "um dois três quatro cinco seis sete"
        XCTAssertEqual(try accept(&s, words(full)), [.floatingPreview("dois três quatro cinco seis sete")])
        let effects = s.release(id: id, through: step * 2)
        XCTAssertEqual(effects.first, .insertFinal(full)); XCTAssertEqual(effects.count, 3)
    }

    func testOverlapReplacesMutableHypothesisWithoutLosingLegitimateRepetition() throws {
        var s = DictationSession()
        let id = try XCTUnwrap(s.press(target: .markedField, previewEnabled: true))
        s.captured(id: id, through: step * 2)
        XCTAssertEqual(try accept(&s, [w("vai", step - 250)]), [.compose(newlyCommitted: "", marked: "vai")])
        XCTAssertEqual(try accept(&s, [w("foi", step - 270), w("foi", step + 500)]), [.compose(newlyCommitted: "", marked: "foi foi")])
    }

    func testBoundaryTracksOccurrencesThatMoveToTheOtherSide() throws {
        for (before, after, expected) in [
            ([w("sim", 79_700, 250)], [w("sim", 80_010, 250)], "sim"),
            ([w("sim", 80_010, 250)], [w("sim", 79_700, 250)], "sim"),
            ([w("sim", 79_700, 250)], [w("sim", 79_690, 250), w("sim", 80_010, 250)], "sim sim")
        ] {
            var s = DictationSession()
            let id = try XCTUnwrap(s.press(target: .markedField, previewEnabled: true))
            s.captured(id: id, through: step * 5)
            for _ in 1...4 { _ = try accept(&s, before) }
            _ = try accept(&s, after)
            let effects = s.release(id: id, through: step * 5)
            guard case .record(let entry) = effects[1] else { return XCTFail() }
            XCTAssertEqual(entry.text, expected)
        }
    }

    func testPointTimestampsSurvivePreviewVocabularyAndCommitBoundary() throws {
        var s = DictationSession()
        let id = try XCTUnwrap(s.press(target: .markedField, previewEnabled: true))
        s.captured(id: id, through: step * 5)
        let input = [w("o", 0, 0), w("use", 2 * step - 200), w("state", 2 * step, 0), w("aqui", 2 * step)]
        for tail in ["o", "o use", "o useState aqui"] {
            XCTAssertEqual(try accept(&s, input), [.compose(newlyCommitted: "", marked: tail)])
        }
        XCTAssertEqual(try accept(&s, input), [.compose(newlyCommitted: "o", marked: " useState aqui")])
        XCTAssertEqual(try accept(&s, input), [.compose(newlyCommitted: " useState aqui", marked: "")])
        guard case let .record(entry) = s.release(id: id, through: step * 5)[1] else { return XCTFail() }
        XCTAssertEqual(entry.text, "o useState aqui")
    }

    func testMalformedAlignmentDoesNotAdvanceOrCreateFakeTextOnSilence() throws {
        var s = DictationSession()
        let id = try XCTUnwrap(s.press(target: .noField, previewEnabled: false))
        _ = s.release(id: id, through: 999)
        let req = try XCTUnwrap(s.nextWindow)
        for invalid in [[w("a", 950)], [w("a", 200), w("b", 0)], [w("two words", 0)]] {
            XCTAssertThrowsError(try s.accept(invalid, for: req)); XCTAssertEqual(s.nextWindow, req)
        }
        XCTAssertEqual(try s.accept([], for: req), [.ended])
    }

    func testCorrectionAcrossWindowsOnlyWhileMutable() throws {
        let original = words("A reunião é na terça…")
        let correction = words("não, na quinta, às três", at: step)
        var s = DictationSession()
        let id = try XCTUnwrap(s.press(target: .markedField, previewEnabled: true))
        s.captured(id: id, through: step * 2)
        XCTAssertEqual(try accept(&s, original), [.compose(newlyCommitted: "", marked: "A reunião é na terça…")])
        XCTAssertEqual(try accept(&s, original + correction), [.compose(newlyCommitted: "", marked: "A reunião é na quinta, às três")])
        _ = s.cancel(id: id)
        let second = try XCTUnwrap(s.press(target: .markedField, previewEnabled: true))
        s.captured(id: second, through: step * 5)
        for _ in 1...3 { _ = try accept(&s, original) }
        XCTAssertEqual(try accept(&s, original), [.compose(newlyCommitted: "A reunião é na terça…", marked: "")])
        XCTAssertEqual(try accept(&s, words("não, na quinta", at: step * 4)), [.compose(newlyCommitted: "", marked: " não, na quinta")])
    }

    func testVocabularyWholeWordsPunctuationPersonalPriorityAndNoTranslation() throws {
        let personal = VocabularyEntry(pronunciation: "USE STATE", spelling: "useEstate")
        for (entries, spelling) in [([VocabularyEntry](), "useState"), ([personal], "useEstate")] {
            var s = DictationSession()
            let lexicon = Vocabulary(personal: entries + [.init(pronunciation: "parrot dev", spelling: "ParrotDev")])
            let id = try XCTUnwrap(s.press(target: .plainField, previewEnabled: false, vocabulary: lexicon))
            _ = s.release(id: id, through: step)
            let text = "Acho que consigo entregar na quinta. In react use state, parrot dev use statement. React useState useStateful."
            XCTAssertEqual(try accept(&s, words(text)).first, .insertFinal("Acho que consigo entregar na quinta. In React \(spelling), ParrotDev use statement. React \(spelling) useStateful."))
        }
    }

    func testNegatedWeekdayIsNotASelfCorrection() throws {
        var s = DictationSession()
        let id = try XCTUnwrap(s.press(target: .plainField, previewEnabled: false))
        _ = s.release(id: id, through: step)
        let text = "A reunião é na terça, não na quinta."
        XCTAssertEqual(try accept(&s, words(text)).first, .insertFinal(text))
    }

    func testAmbiguousOverlapCanBeRealignedBeforeFinalDelivery() throws {
        var s = DictationSession()
        let id = try XCTUnwrap(s.press(target: .markedField, previewEnabled: true))
        s.captured(id: id, through: step * 4)
        let input = [w("foi", step * 2 - 200)]
        for _ in 1...4 { _ = try accept(&s, input) }
        XCTAssertEqual(s.release(id: id, through: step * 4 + 100), [])
        let req = try XCTUnwrap(s.nextWindow)
        XCTAssertThrowsError(try s.accept([w("outra", req.mutableFrom - 50)], for: req)) {
            XCTAssertEqual($0 as? DictationError, .ambiguousCommitBoundary)
        }
        XCTAssertEqual(s.nextWindow, req)
        let result = try s.accept(input + [w("foi", step * 2 + 20)], for: req)
        XCTAssertEqual(result.first, .finishMarked(" foi"))
        guard case let .record(value) = result[1] else { return XCTFail() }
        XCTAssertEqual(value.text, "foi foi")
    }

    func testInconsistentReleaseBoundaryCancelsInsteadOfDelivering() throws {
        var s = DictationSession()
        let id = try XCTUnwrap(s.press(target: .markedField, previewEnabled: true))
        s.captured(id: id, through: step)
        XCTAssertEqual(s.release(id: id, through: step - 1), [.cancelMarked, .ended])
        XCTAssertNil(s.sessionID)
    }

    func testVocabularySpanningCommitFrontierIsNotSplitOrDuplicated() throws {
        var s = DictationSession()
        let id = try XCTUnwrap(s.press(target: .markedField, previewEnabled: true))
        s.captured(id: id, through: step * 5)
        let input = [w("use", 2 * step - 200), w("state", 2 * step + 100)]
        for _ in 1...3 { _ = try accept(&s, input) }
        XCTAssertEqual(try accept(&s, input), [.compose(newlyCommitted: "", marked: "useState")])
        XCTAssertEqual(try accept(&s, input), [.compose(newlyCommitted: "useState", marked: "")])
    }
}
