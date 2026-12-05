import XCTest
@testable import FlyingParrotRuntime

final class WhisperDecoderTests: XCTestCase {
    func testPhraseRangesSplitOnlyAtInteriorPausesWithEnoughSpeech() {
        let speech = [Float](repeating: 0.1, count: 8_000), pause = [Float](repeating: 0, count: 3_200)
        let brief = [Float](repeating: 0, count: 800)
        let pcm = pause + speech + brief + speech + pause + speech + pause
        let cut = pause.count + 2 * speech.count + brief.count + pause.count
        XCTAssertEqual(WhisperDecoder.phraseRanges(in: pcm), [0..<cut, cut..<pcm.count])
        let shortEnd = speech + pause + Array(speech.prefix(1_600)) + pause + pause
        XCTAssertEqual(WhisperDecoder.phraseRanges(in: shortEnd), [0..<shortEnd.count])
        XCTAssertEqual(WhisperDecoder.phraseRanges(in: pause), [0..<pause.count])
    }
}
