import XCTest
import AVFoundation
import FlyingParrotCore
@testable import FlyingParrotRuntime

final class TestCapture: CaptureStream {
    let send: @MainActor (CaptureEvent) -> Void
    var preferred: String?
    var stopped = false
    init(_ send: @escaping @MainActor (CaptureEvent) -> Void) { self.send = send }
    func start(preferred: String?) { self.preferred = preferred }
    func stop() { stopped = true }
}

private actor TestDecoder: WindowDecoder {
    var windows: [DecodeWindow] = []
    let failWindow: Int64?, failRawOnce: Bool
    let malformed: XCTestExpectation?
    var rawInputs = [[Float]]()
    init(failWindow: Int64? = nil, failRawOnce: Bool = false, malformed: XCTestExpectation? = nil) {
        self.failWindow = failWindow; self.failRawOnce = failRawOnce; self.malformed = malformed
    }
    func rawText(sessionID: UUID, pcm: [Float]) throws -> String {
        rawInputs.append(pcm)
        if failRawOnce && rawInputs.count == 1 { throw RecognitionError.decoderFailed }
        return "use state sem correção"
    }
    func words(for window: DecodeWindow, pcm: [Float]) throws -> [TimedWord] {
        XCTAssertEqual(pcm.count, window.decoderSamples.count)
        windows.append(window)
        if let malformed { malformed.fulfill(); return [TimedWord("duas palavras", samples: 0..<1)] }
        if window.sequence == failWindow { throw RecognitionError.invalidAlignment }
        return [("use", 1000), ("state", 2000), ("works", 41000), ("porque", 82000), ("sim", 121000), ("sim", 161000)]
            .compactMap { text, n in
                let start = Int64(n)
                guard window.decoderSamples.contains(start) else { return nil }
                return TimedWord(text, samples: start..<start+10)
            }
    }
    func discard(sessionID: UUID) {}
}

private actor CountingReviewer: TextReviewer {
    private(set) var calls = 0
    func review(_ transcript: String, context: String?) -> String {
        calls += 1
        return "Revisado."
    }
}

final class LiveDictationTests: XCTestCase {
    @MainActor func testReviewerCanBeDisabledAndReenabledBetweenPresses() async throws {
        let reviewer = CountingReviewer()
        var input: TestCapture!, preview: XCTestExpectation!, done: XCTestExpectation!
        var effects = [SessionEffect]()
        let run = LiveDictation(decoder: TestDecoder(), reviewer: reviewer, capture: { input = TestCapture($0); return input }) { _, event in
            if case let .delivery(batch, _) = event {
                effects += batch
                if batch.contains(.ended) { done.fulfill() } else { preview.fulfill() }
            }
            if case .failure(let error) = event { XCTFail("\(error)") }
        }
        for (target, enabled) in [(DictationTarget.liveField, false), (.plainField, false), (.plainField, true)] {
            effects = []; preview = expectation(description: "preview"); done = expectation(description: "delivery")
            let id = try XCTUnwrap(run.press(target: target, previewEnabled: true, reviewerEnabled: enabled,
                                             vocabulary: Vocabulary(), microphoneID: nil, at: 1))
            input.send(.audio(.init(start: 1, pcm: Array(repeating: 1, count: 40_000))))
            await fulfillment(of: [preview], timeout: 3)
            run.release(id: id, at: 3.5); input.send(.stopped)
            await fulfillment(of: [done], timeout: 3)
            let expected = enabled ? "Revisado." : "useState"
            XCTAssertTrue(effects.contains(target == .liveField ? .finishField(expected) : .insertFinal(expected)))
            XCTAssertTrue(effects.contains(.record(.init(sessionID: id, text: expected))))
            let calls = await reviewer.calls
            XCTAssertEqual(calls, enabled ? 1 : 0)
        }
    }

    @MainActor func testBackloggedWindowsCorrectBeforeDeliveryAndSealLastBufferAtKeyUp() async throws {
        let decoder = TestDecoder(), done = expectation(description: "finished")
        var input: TestCapture!, effects: [SessionEffect] = [], marks: [UpdateTiming] = [], levels: [Float] = []
        let run = LiveDictation(decoder: decoder, capture: { input = TestCapture($0); return input }) { _, event in
            switch event {
            case let .delivery(batch, mark):
                effects += batch; marks.append(mark)
                if batch.contains(.ended) { done.fulfill() }
            case let .level(v): levels.append(v)
            case .failure(let error): XCTFail("\(error)")
            default: break
            }
        }
        let id = try XCTUnwrap(run.press(target: .markedField, previewEnabled: true,
            vocabulary: Vocabulary(personal: [.init(pronunciation: "use state", spelling: "useEstate")]), microphoneID: "USB", at: 1))
        XCTAssertEqual(input.preferred, "USB")
        XCTAssertNil(run.press(target: .plainField, previewEnabled: false, vocabulary: Vocabulary(), microphoneID: nil))
        input.send(.audio(AudioPacket(start: 0.5, pcm: Array(repeating: 0, count: 8000)))) // pre-press noise
        for i in 0..<20 {
            input.send(.audio(AudioPacket(start: 1 + Double(i) * 0.5, pcm: Array(repeating: 0.5, count: 8000))))
        }
        run.release(id: id, at: 11.125); XCTAssertTrue(input.stopped)
        input.send(.audio(AudioPacket(start: 11, pcm: Array(repeating: 1, count: 4000)))) // only 2000 pre-up frames
        input.send(.stopped)
        await fulfillment(of: [done], timeout: 4)
        let windows = await decoder.windows
        XCTAssertEqual(windows.map(\.newSamples.count), [40_000, 40_000, 40_000, 40_000, 2_000])
        XCTAssertEqual(windows.last?.decoderSamples.lowerBound, 72_000)
        XCTAssertTrue(effects.contains(.compose(newlyCommitted: "useEstate works", marked: " porque sim")))
        XCTAssertTrue(effects.contains(.finishMarked(" porque sim sim")))
        XCTAssertEqual(marks.map(\.audioThrough), [3.5, 6, 8.5, 11, 11.125])
        XCTAssertEqual(marks.last?.latencies(at: 11.25).releaseToFinalMS, 125)
        XCTAssertTrue(marks.allSatisfy { $0.inferenceStarted! <= $0.inferenceFinished! && $0.inferenceFinished! <= $0.corrected })
        XCTAssertEqual(levels, Array(repeating: 0.5, count: 20) + [0])
    }

    @MainActor func testLateKeyUpTrimsAlreadyBufferedPacketAndReplacesDecodedTail() async throws {
        for awaitPartial in [false, true] {
            let decoder = TestDecoder(), done = expectation(description: "delivered")
            let partial = awaitPartial ? expectation(description: "published partial") : nil
            var input: TestCapture!, effects = [SessionEffect]()
            let run = LiveDictation(decoder: decoder, capture: { input = TestCapture($0); return input }) { _, event in
                if case let .delivery(batch, _) = event {
                    effects += batch
                    if batch.contains(.ended) { done.fulfill() } else { partial?.fulfill() }
                }
                if case .failure(let e) = event { XCTFail("\(e)") }
            }
            let id = try XCTUnwrap(run.press(target: .plainField, previewEnabled: true, vocabulary: Vocabulary(), microphoneID: nil, at: 1))
            input.send(.audio(AudioPacket(start: 1, pcm: Array(repeating: 1, count: 1000))))
            input.send(.audio(AudioPacket(start: 1.0625, pcm: Array(repeating: 1, count: awaitPartial ? 40_000 : 5000))))
            if let partial { await fulfillment(of: [partial], timeout: 3) }
            run.release(id: id, at: 1.09375); input.send(.stopped)
            await fulfillment(of: [done], timeout: 3)
            let windows = await decoder.windows
            XCTAssertEqual(windows.last?.decoderSamples, 0..<1500)
            XCTAssertTrue(effects.contains(.insertFinal("use")))
        }
    }

    @MainActor func testLateReleaseBeforeConfirmedFrontierReportsFailure() async throws {
        let confirmed = expectation(description: "confirmed"), failure = expectation(description: "explicit failure")
        var input: TestCapture!, effects = [SessionEffect]()
        let run = LiveDictation(decoder: TestDecoder(), capture: { input = TestCapture($0); return input }) { _, event in
            if case let .delivery(batch, _) = event {
                effects += batch
                for case .compose(let delta, _) in batch where !delta.isEmpty { confirmed.fulfill() }
            }
            if case .failure = event { failure.fulfill() }
        }
        let id = try XCTUnwrap(run.press(target: .markedField, previewEnabled: true, vocabulary: Vocabulary(), microphoneID: nil, at: 1))
        input.send(.audio(AudioPacket(start: 1, pcm: Array(repeating: 1, count: 160_000))))
        await fulfillment(of: [confirmed], timeout: 3)
        run.release(id: id, at: 4)
        await fulfillment(of: [failure], timeout: 3)
        XCTAssertTrue(effects.contains(.cancelMarked)); XCTAssertFalse(effects.contains { if case .record = $0 { return true }; return false })
    }

    @MainActor func testFailureCancelsAndLateAudioCannotEnterNextPress() throws {
        var captures = [TestCapture](), records = [SessionEffect](), failed = false
        let run = LiveDictation(decoder: TestDecoder(), capture: { let c = TestCapture($0); captures.append(c); return c }) { _, event in
            if case .delivery(let effects, _) = event { records += effects }
            if case .failure = event { failed = true }
        }
        let old = try XCTUnwrap(run.press(target: .markedField, previewEnabled: true, vocabulary: Vocabulary(), microphoneID: nil))
        captures[0].send(.failure(MicrophoneError.interrupted))
        XCTAssertTrue(failed); XCTAssertTrue(captures[0].stopped)
        XCTAssertEqual(records, [.cancelMarked, .ended])
        let fresh = try XCTUnwrap(run.press(target: .plainField, previewEnabled: false, vocabulary: Vocabulary(), microphoneID: nil))
        captures[0].send(.audio(AudioPacket(start: DictationClock.now, pcm: Array(repeating: 1, count: 40_000))))
        captures[0].send(.stopped); run.release(id: old)
        XCTAssertFalse(captures[1].stopped)
        run.release(id: fresh); captures[1].send(.stopped)
        XCTAssertEqual(records, [.cancelMarked, .ended, .ended])
    }

    @MainActor func testRawFallbackAfterCommitKeepsOnlyTheDeliveredPrefix() async throws {
        for target in [DictationTarget.markedField, .plainField, .noField] {
            let decoder = TestDecoder(failWindow: 5), done = expectation(description: "final")
            var input: TestCapture!, effects = [SessionEffect]()
            let run = LiveDictation(decoder: decoder, capture: { input = TestCapture($0); return input }) { _, event in
                if case let .delivery(batch, _) = event {
                    effects += batch; if batch.contains(.ended) { done.fulfill() }
                }
                if case .failure(let error) = event { XCTFail("\(error)") }
            }
            let id = try XCTUnwrap(run.press(target: target, previewEnabled: true, vocabulary: Vocabulary(), microphoneID: nil, at: 1))
            let pcm = (0..<200_000).map(Float.init)
            input.send(.audio(.init(start: 1, pcm: pcm)))
            run.release(id: id, at: 13.5); input.send(.stopped)
            await fulfillment(of: [done], timeout: 4)
            let raw = "use state sem correção", inputs = await decoder.rawInputs
            if target == .markedField {
                XCTAssertEqual(inputs, [Array(pcm.dropFirst(80_000))])
                XCTAssertTrue(effects.contains(.finishMarked(" " + raw)))
                guard case let .compose(prefix, _) = effects.last(where: { if case .compose = $0 { return true }; return false }) else { return XCTFail() }
                XCTAssertFalse(prefix.isEmpty)
                XCTAssertTrue(effects.contains(.record(.init(sessionID: id, text: prefix + " " + raw))))
            } else {
                XCTAssertEqual(inputs, [pcm]); XCTAssertTrue(effects.contains(.record(.init(sessionID: id, text: raw))))
                XCTAssertTrue(effects.contains(target == .plainField ? .insertFinal(raw) : .clipboard(text: raw, notice: "transcript on clipboard")))
            }
            XCTAssertEqual(effects.filter { $0 == .ended }.count, 1)
        }
    }

    @MainActor func testFailedRawDecodeRetainsAudioThroughKeyUpForRetry() async throws {
        let decoder = TestDecoder(failWindow: 1, failRawOnce: true), failed = expectation(description: "pending audio")
        var input: TestCapture!, pending: PendingRecording?, effects = [SessionEffect]()
        let run = LiveDictation(decoder: decoder, capture: { input = TestCapture($0); return input }) { _, event in
            if case .delivery(let batch, _) = event { effects += batch }
            if case .failure(let error) = event { pending = error as? PendingRecording; failed.fulfill() }
        }
        let id = try XCTUnwrap(run.press(target: .markedField, previewEnabled: true, vocabulary: Vocabulary(), microphoneID: nil, at: 1))
        let first = Array(repeating: Float(0.5), count: 40_000)
        input.send(.audio(.init(start: 1, pcm: first)))
        run.release(id: id, at: 4)
        input.send(.audio(.init(start: 3.5, pcm: Array(repeating: 1, count: 16_000))))
        input.send(.stopped); await fulfillment(of: [failed], timeout: 4)
        XCTAssertEqual(effects, [.cancelMarked, .ended])
        let recording = try XCTUnwrap(pending)
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        try await recording.exportWAV(to: wav)
        let file = try AVAudioFile(forReading: wav)
        XCTAssertEqual(file.length, 48_000); XCTAssertEqual(file.fileFormat.sampleRate, 16_000)
        let recovered = try await recording.transcribe()
        XCTAssertEqual(recovered, .init(sessionID: id, text: "use state sem correção"))
        let inputs = await decoder.rawInputs, expected = first + Array(repeating: 1, count: 8000)
        XCTAssertEqual(inputs, [expected, expected])
    }

    @MainActor func testMalformedPreviewWhileHeldContinuesCapturingUnlessCancelled() async throws {
        for cancel in [false, true] {
            let malformed = expectation(description: "malformed preview"), done = expectation(description: "ended")
            let decoder = TestDecoder(malformed: malformed)
            var input: TestCapture!, effects = [SessionEffect]()
            let run = LiveDictation(decoder: decoder, capture: { input = TestCapture($0); return input }) { _, event in
                if case .delivery(let batch, _) = event { effects += batch; if batch.contains(.ended) { done.fulfill() } }
                if case .failure(let e) = event { XCTFail("\(e)") }
            }
            let id = try XCTUnwrap(run.press(target: .plainField, previewEnabled: true, vocabulary: Vocabulary(), microphoneID: nil, at: 0))
            input.send(.audio(.init(start: 0, pcm: Array(repeating: 1, count: 40_000))))
            await fulfillment(of: [malformed], timeout: 4)
            XCTAssertFalse(input.stopped)
            input.send(.audio(.init(start: 2.5, pcm: Array(repeating: 2, count: 8000))))
            if cancel { run.cancel(id: id) } else { run.release(id: id, at: 2.75) }
            input.send(.stopped); await fulfillment(of: [done], timeout: 4)
            let inputs = await decoder.rawInputs
            XCTAssertEqual(inputs.map(\.count), cancel ? [] : [44_000])
            if cancel { XCTAssertEqual(effects, [.ended]) }
            else { XCTAssertEqual(effects, [.insertFinal("use state sem correção"), .record(.init(sessionID: id, text: "use state sem correção")), .ended]) }
        }
    }

    func testDeviceResolutionRefreshFallbackAndLevels() throws {
        let ids = ["Built-in", "USB"]
        XCTAssertEqual(try InputSelection.resolve(preferred: nil, available: ids, system: "Built-in"), .init(id: "Built-in", fallback: false))
        XCTAssertEqual(try InputSelection.resolve(preferred: nil, available: ids, system: "USB"), .init(id: "USB", fallback: false))
        XCTAssertEqual(try InputSelection.resolve(preferred: "USB", available: ids, system: "Built-in"), .init(id: "USB", fallback: false))
        XCTAssertEqual(try InputSelection.resolve(preferred: "USB", available: ["Built-in"], system: "Built-in"), .init(id: "Built-in", fallback: true))
        XCTAssertThrowsError(try InputSelection.resolve(preferred: "USB", available: [], system: nil))
        XCTAssertEqual(AudioPacket(start: 0, pcm: [0, 0]).rms, 0)
        XCTAssertEqual(AudioPacket(start: 0, pcm: [0.5, -0.5]).rms, 0.5)
    }

    func testNativeEngineRejectsMissingLocalWeights() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try WhisperDecoder(model: missing)) { XCTAssertEqual($0 as? RecognitionError, .modelUnavailable) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
    }
}
