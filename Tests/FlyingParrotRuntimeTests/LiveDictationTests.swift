import XCTest
import FlyingParrotCore
@testable import FlyingParrotRuntime

private final class TestCapture: CaptureStream {
    let send: @MainActor (CaptureEvent) -> Void
    var preferred: String?
    var stopped = false
    init(_ send: @escaping @MainActor (CaptureEvent) -> Void) { self.send = send }
    func start(preferred: String?) { self.preferred = preferred }
    func stop() { stopped = true }
}

private actor TestDecoder: WindowDecoder {
    var windows: [DecodeWindow] = []
    func words(for window: DecodeWindow, pcm: [Float]) throws -> [TimedWord] {
        XCTAssertEqual(pcm.count, window.decoderSamples.count)
        windows.append(window)
        return [("use", 1000), ("state", 2000), ("works", 41000), ("porque", 82000), ("sim", 121000), ("sim", 161000)]
            .compactMap { text, n in
                let start = Int64(n)
                guard window.decoderSamples.contains(start) else { return nil }
                return TimedWord(text, samples: start..<start+10)
            }
    }
    func discard(sessionID: UUID) {}
}

final class LiveDictationTests: XCTestCase {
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
