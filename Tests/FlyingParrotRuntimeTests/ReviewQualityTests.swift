import AppKit
import XCTest
import FlyingParrotCore
@testable import FlyingParrotRuntime

final class ReviewQualityTests: XCTestCase {
    static func reviewer() throws -> GemmaReviewer {
        let env = ProcessInfo.processInfo.environment
        guard let model = env["FP_GEMMA_MODEL"], let helper = env["FP_GEMMA_HELPER"] else {
            throw XCTSkip("Set FP_GEMMA_MODEL and FP_GEMMA_HELPER for real Gemma 4 inference")
        }
        return GemmaReviewer(model: URL(fileURLWithPath: model), helper: URL(fileURLWithPath: helper))
    }

    @MainActor func testRealReviewerAtBothFinalDestinations() async throws {
        let reviewer = try Self.reviewer()
        try await reviewer.prepare()
        for live in [true, false] {
            for (i, input) in [
                "faltou com texto para entender a decisão",
                "mande o slide com texto e imagem",
                "ahn eu acho que a gente podia talvez testar isso amanhã",
                "Para amanhã preciso fazer três coisas: revisar o PR, testar o login e publicar a versão",
                "Coloca em tópicos: revisar o PR, testar o login e publicar a versão"
            ].enumerated() {
                let id = UUID(), done = expectation(description: "final reviewed")
                let editor = NSTextView()
                let flow = ReviewedDelivery(id: id, reviewer: reviewer, context: nil, live: live) { effects, _ in
                    switch effects.first {
                    case .finishField(let text), .insertFinal(let text): editor.insertText(text, replacementRange: editor.selectedRange())
                    default: XCTFail("missing delivery")
                    }
                    XCTAssertEqual(effects.last, .ended)
                    XCTAssertTrue(effects.contains(.record(.init(sessionID: id, text: editor.string))))
                    done.fulfill()
                }
                flow.release()
                flow.accept([live ? .finishField(input) : .insertFinal(input), .record(.init(sessionID: id, text: input)), .ended],
                            UpdateTiming(window: nil, audioThrough: nil, inferenceStarted: nil, inferenceFinished: nil, corrected: 0, released: 0))
                await fulfillment(of: [done], timeout: 130)
                let text = editor.string, lower = text.lowercased()
                print("ReviewQuality: \(live ? "cursor" : "flutuante") | \(input) => \(text.debugDescription)")
                switch i {
                case 0: XCTAssertTrue(lower.contains("faltou contexto"))
                case 1: XCTAssertTrue(lower.contains("com texto e imagem"))
                case 2:
                    XCTAssertFalse(lower.hasPrefix("ah")); XCTAssertTrue(text.first?.isUppercase == true)
                    XCTAssertTrue(text.hasSuffix(".")); for part in ["eu acho", "a gente", "talvez", "testar isso amanhã"] { XCTAssertTrue(lower.contains(part)) }
                case 3: XCTAssertFalse(text.contains("\n")); XCTAssertFalse(text.hasPrefix("-"))
                    for part in ["revisar o pr", "testar o login", "publicar a versão"] { XCTAssertTrue(lower.contains(part)) }
                default:
                    let lines = lower.components(separatedBy: "\n").filter { !$0.isEmpty }
                    XCTAssertEqual(lines.count, 3)
                    for (line, item) in zip(lines, ["revisar o pr", "testar o login", "publicar a versão"]) {
                        XCTAssertTrue(line.hasPrefix("- ") || line.hasPrefix("• ") || line.hasPrefix("* ")); XCTAssertTrue(line.contains(item))
                    }
                }
            }
        }
    }
}
