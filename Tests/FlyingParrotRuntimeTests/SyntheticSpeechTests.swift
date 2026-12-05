import AVFoundation
import XCTest
import FlyingParrotCore
@testable import FlyingParrotRuntime

/// Opt-in acoustic checks: no microphone, TCC, audio files or network in this test.
final class SyntheticSpeechTests: XCTestCase {
    @MainActor private func render(_ text: String, language: String) async throws -> [Float] {
        let synthesizer = AVSpeechSynthesizer()
        let sentence = AVSpeechUtterance(string: text)
        sentence.voice = try XCTUnwrap(AVSpeechSynthesisVoice(language: language))
        let finished = expectation(description: "synthesized \(language)")
        var samples = [Float](), failure: Error?
        synthesizer.write(sentence) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { finished.fulfill(); return }
            do {
                let mono = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
                let converter = try XCTUnwrap(AVAudioConverter(from: pcm.format, to: mono))
                converter.primeMethod = .none
                let capacity = AVAudioFrameCount(ceil(Double(pcm.frameLength) * 16_000 / pcm.format.sampleRate)) + 1
                let output = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: capacity))
                var sent = false, error: NSError?
                let status = converter.convert(to: output, error: &error) { _, state in
                    if sent { state.pointee = .endOfStream; return nil }
                    sent = true; state.pointee = .haveData; return pcm
                }
                if let error { throw error }; XCTAssertNotEqual(status, .error)
                samples += UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength))
            } catch { failure = error }
        }
        await fulfillment(of: [finished], timeout: 30)
        withExtendedLifetime(synthesizer) {}
        if let failure { throw failure }; XCTAssertFalse(samples.isEmpty)
        print("SyntheticSpeech: source=\(text) voice=\(sentence.voice?.identifier ?? "unknown") frames=\(samples.count)")
        return samples
    }

    private let portuguese = "Vou revisar o PR", english = "because the tests are failing"
    private func pinnedModel() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["FP_VERIFIED_MODEL"] else {
            throw XCTSkip("Set FP_VERIFIED_MODEL to the pinned local ggml-small-q5_1.bin")
        }
        let url = URL(fileURLWithPath: path)
        guard try ModelManifest.smallQ5_1.verifies(url) else { throw ModelInstallError.integrity }
        return url
    }
    // Ignore orthographic case/punctuation, not substitutions, omissions or word order.
    private func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    func testFidelityOracleRejectsRecordedMixedLanguageLoss() {
        let expected = words(portuguese + " " + english)
        XCTAssertNotEqual(words("Who gives his out in the movie? Because the tests are failing."), expected)
        XCTAssertNotEqual(words(portuguese), expected); XCTAssertNotEqual(words(english + " " + portuguese), expected)
        XCTAssertEqual(words("Vou revisar o PR, because the tests are failing."), expected)
    }
    @MainActor func testPinnedModelTranscribesSynthesizedSpeech() async throws {
        let model = try pinnedModel()
        let pcm = try await render(portuguese, language: "pt-BR") + render(english, language: "en-US")
        let final = try await recognize(pcm, using: model)
        XCTAssertFalse(final.isEmpty, "smoke only")
    }
    @MainActor func testShortPortugueseDictationPublishesRealWordsWhileHeld() async throws {
        let decoder = try WhisperDecoder(model: pinnedModel())
        var pcm = try await render(portuguese, language: "pt-BR")
        let size = Int(DictationSession.windowFrames)
        pcm = Array(pcm.prefix(size)) + Array(repeating: 0, count: max(0, size - pcm.count))
        var s = DictationSession()
        let id = try XCTUnwrap(s.press(target: .liveField, previewEnabled: true))
        s.captured(id: id, through: Int64(size))
        let window = try XCTUnwrap(s.nextWindow)
        let result = try await decoder.words(for: window, pcm: pcm)
        guard case let .updateField(_, tail) = try s.accept(result, for: window).first else { return XCTFail() }
        XCTAssertTrue(s.isCapturing); XCTAssertTrue(words(tail).contains("revisar"), tail)
        XCTAssertEqual(s.release(id: id, through: Int64(size)).first, .finishField(tail))
        await decoder.discard(sessionID: id)
    }

    @MainActor func testRawDecoderReturnsContinuousSpeechWithoutWordAlignment() async throws {
        let decoder = try WhisperDecoder(model: pinnedModel()), id = UUID()
        let pcm = try await render("Estou falando para testar se o ditado consegue escrever esta frase inteira sem parar no meio.", language: "pt-BR")
        let raw = try await decoder.rawText(sessionID: id, pcm: pcm)
        XCTAssertTrue(words(raw).contains("ditado"), raw)
        XCTAssertTrue(words(raw).contains("meio"), raw)
        await decoder.discard(sessionID: id)
    }
    @MainActor func testPinnedModelPreservesPortugueseEnglishAndMixedReference() async throws {
        let model = try pinnedModel()
        let pt = try await render(portuguese, language: "pt-BR"), en = try await render(english, language: "en-US")
        for (pcm, reference) in [(pt, portuguese), (en, english), (pt + en, portuguese + " " + english)] {
            let final = try await recognize(pcm, using: model)
            XCTAssertEqual(words(final), words(reference), "reference: \(reference); final effect: \(final)")
        }
    }
    @MainActor func testPinnedModelPreservesEnglishThenPortuguese() async throws {
        let model = try pinnedModel()
        let en = "Open the window", pt = "para sentir o vento"
        let first = try await render(en, language: "en-US"), last = try await render(pt, language: "pt-BR")
        let final = try await recognize(first + last, using: model)
        XCTAssertEqual(words(final), words(en + " " + pt))
    }
    @MainActor func testPinnedModelKeepsContinuousPortugueseAcrossPartialUpdates() async throws {
        let model = try pinnedModel()
        let pcm = try await render("Estou falando para testar se o ditado consegue escrever esta frase inteira sem parar no meio.", language: "pt-BR")
        XCTAssertGreaterThan(pcm.count, Int(DictationSession.windowFrames))
        // A brief pause after key-down changes the alignment of short words like “o”.
        let final = try await recognize(Array(repeating: 0, count: 4_000) + pcm, using: model)
        XCTAssertTrue(words(final).contains("ditado"))
        XCTAssertTrue(words(final).contains("meio"))
    }
    // Stress control: remove at most 160 ms of trailing quiet, not spoken samples.
    // Keep this oracle strict even if the current weights fail on continuous switching.
    @MainActor func testPinnedModelPreservesMixedReferenceWithShortPause() async throws {
        let model = try pinnedModel()
        var pt = try await render(portuguese, language: "pt-BR")
        let en = try await render(english, language: "en-US")
        let original = pt.count
        for _ in 0..<16 {
            let frame = pt.suffix(160)
            guard frame.count == 160, frame.reduce(Float.zero, { $0 + $1 * $1 }) <= 0.0016 else { break }
            pt.removeLast(160)
        }
        print("SyntheticSpeech: shortPauseTrimFrames=\(original - pt.count)")
        let final = try await recognize(pt + en, using: model)
        XCTAssertEqual(words(final), words(portuguese + " " + english))
    }
    @MainActor private func recognize(_ pcm: [Float], using model: URL) async throws -> String {
        let start = DictationClock.now
        let decoder = try WhisperDecoder(model: model)
        print("SyntheticSpeech: frames=\(pcm.count) loadMS=\(Int((DictationClock.now-start)*1000))")
        var session = DictationSession()
        let id = try XCTUnwrap(session.press(target: .plainField, previewEnabled: false))
        var effects = session.release(id: id, through: Int64(pcm.count))
        while let window = session.nextWindow {
            let audio = Array(pcm[Int(window.decoderSamples.lowerBound)..<Int(window.decoderSamples.upperBound)])
            let t = DictationClock.now
            let words = try await decoder.words(for: window, pcm: audio)
            print("SyntheticSpeech: window=\(window.sequence) newFrames=\(window.newSamples.count) decodeMS=\(Int((DictationClock.now-t)*1000)) raw=\(words.map(\.text).joined(separator: " "))")
            effects += try session.accept(words, for: window)
        }
        let final = try XCTUnwrap(effects.compactMap { if case .insertFinal(let t) = $0 { return t }; return nil }.first)
        print("SyntheticSpeech: final=\(final)")
        await decoder.discard(sessionID: id)
        return final
    }
}
