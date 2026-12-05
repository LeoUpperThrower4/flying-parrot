import AppKit
import XCTest
import FlyingParrotCore
@testable import FlyingParrotApp
@testable import FlyingParrotRuntime

// Ignores cancellation deliberately, so a response can arrive after its sentence is frozen.
@MainActor private final class Gate: TextReviewer {
    struct Request {
        let text: String, context: String?
        let reply: CheckedContinuation<String, Error>
    }
    var calls: [Request] = []
    func review(_ transcript: String, context: String?) async throws -> String {
        try await withCheckedThrowingContinuation { calls.append(Request(text: transcript, context: context, reply: $0)) }
    }
    func call(_ index: Int) async throws -> Request {
        for _ in 0..<200 {
            if calls.count > index { return calls[index] }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        return try XCTUnwrap(calls.indices.contains(index) ? calls[index] : nil)
    }
}

@MainActor private final class ReviewField {
    let before = "Pista anterior 🪶\n\n‹", after = "›\n\nOutra pista."
    let view = NSTextView(), gate = Gate(), indicator = Indicator()
    let id = UUID(), live: Bool
    lazy var writer = LiveFieldWriting(caret: before.utf16.count)
    var session = DictationSession(), completed: CompletedDictation?, frames: Int64 = 0
    let timing = UpdateTiming(window: nil, audioThrough: nil, inferenceStarted: nil, inferenceFinished: nil, corrected: 0, released: nil)
    var flow: ReviewedDelivery!
    init(live: Bool, readable: Bool = true) {
        self.live = live
        view.string = before + after
        view.setSelectedRange(NSRange(location: before.utf16.count, length: 0))
        let snapshot = FocusTarget.readContext(value: { nil }, count: { readable ? view.string.utf16.count : nil },
            range: { (view.string as NSString).substring(with: $0) })
        flow = ReviewedDelivery(id: id, reviewer: gate, context: snapshot, live: live) { [unowned self] batch, _ in
            for effect in batch {
                switch effect {
                case let .updateField(delta, tail): update(delta, tail)
                case let .finishField(tail): update(tail, "")
                case .cancelField: update("", "")
                case let .insertFinal(text): view.insertText(text, replacementRange: view.selectedRange())
                case let .floatingPreview(text): indicator.preview = text
                case let .record(value): completed = value
                case .ended: indicator.stop()
                default: XCTFail("unexpected effect")
                }
            }
        }
        XCTAssertEqual(session.press(id: id, target: live ? .liveField : .plainField, previewEnabled: true), id)
        indicator.start()
    }
    private func update(_ delta: String, _ tail: String) {
        let field = PlainInsertion(validateBeforeWrite: {}, validateField: {}, selection: view.selectedRange,
            characterCount: { self.view.string.utf16.count }, text: { (self.view.string as NSString).substring(with: $0) },
            insert: { self.view.insertText($0, replacementRange: self.view.selectedRange()); return true },
            moveCaret: { self.view.setSelectedRange($0); return true })
        do { try writer.update(committing: delta, tail: tail, using: field, allowRepair: true) }
        catch { XCTFail("field update: \(error)") }
    }
    func window(_ phrase: String) throws {
        frames += DictationSession.windowFrames; session.captured(id: id, through: frames)
        let window = try XCTUnwrap(session.nextWindow)
        let words = phrase.split(separator: " ").enumerated().map { i, word -> TimedWord in
            let start = Int64(i * 2500)
            return TimedWord(String(word), samples: start..<start + 100)
        }.filter { window.decoderSamples.contains($0.samples.lowerBound) }
        flow.accept(try session.accept(words, for: window), timing)
    }
    func release() {
        indicator.beginProcessing(); flow.release(); flow.accept(session.release(id: id, through: frames), timing)
    }
    func check(_ dictated: String) {
        XCTAssertEqual(view.string, before + dictated + after)
    }
    func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("delivery timed out")
    }
}

final class ReviewedFieldTests: XCTestCase {
    @MainActor func testPauseContinuationAndObsoleteResponse() async throws {
        let e = ReviewField(live: true)
        let short = "faltou com texto", whole = short + " para entender a decisão"
        try e.window(short); let old = try await e.gate.call(0); e.check(short)
        for _ in 0..<3 { try e.window(short) }; e.check(short)
        try e.window(whole); let current = try await e.gate.call(1); e.check(whole)
        XCTAssertEqual(current.context, e.before + e.after)
        old.reply.resume(returning: "Obsoleto.")
        let revised = "Faltou contexto para entender a decisão."
        current.reply.resume(returning: revised)
        try await e.waitUntil { e.view.string.contains(revised) }; e.check(revised)
        try e.window(whole + ". depois"); let next = try await e.gate.call(2)
        e.check(revised + " depois")
        try e.window(whole + ". depois volto"); let latest = try await e.gate.call(3)
        next.reply.resume(returning: "Não aplicar."); e.check(revised + " depois volto")
        e.release(); let final = try await e.gate.call(4)
        XCTAssertEqual(final.text, "depois volto"); XCTAssertNil(e.completed); XCTAssertEqual(e.indicator.phase, .processing)
        latest.reply.resume(returning: "Não aplicar."); final.reply.resume(returning: "Depois volto.")
        try await e.waitUntil { e.completed != nil }; e.check(revised + " Depois volto.")
        XCTAssertEqual(e.completed?.text, revised + " Depois volto."); XCTAssertEqual(e.indicator.phase, .idle)
    }

    @MainActor func testFirstSentenceLateAndSilentFallbackInBothModes() async throws {
        let first = "faltou com texto.", both = first + " vamos revisar"
        for live in [true, false] {
            let e = ReviewField(live: live)
            try e.window(first)
            let late = live ? try await e.gate.call(0) : nil
            try e.window(both)
            let tail = live ? try await e.gate.call(1) : nil
            late?.reply.resume(returning: "Primeira reescrita tarde.")
            if live { e.check(both) } else {
                XCTAssertEqual(e.indicator.preview, both); e.check(""); XCTAssertTrue(e.gate.calls.isEmpty)
            }
            e.release(); let final = try await e.gate.call(live ? 2 : 0)
            XCTAssertEqual(final.context, e.before + e.after)
            XCTAssertEqual(final.text, live ? "vamos revisar" : both)
            XCTAssertNil(e.completed); XCTAssertEqual(e.indicator.phase, .processing); e.check(live ? both : "")
            tail?.reply.resume(returning: "Ignorar.")
            final.reply.resume(throwing: ReviewError.unavailable)
            try await e.waitUntil { e.completed != nil }; e.check(both)
            XCTAssertEqual(e.completed?.text, both); XCTAssertTrue(e.indicator.notice.isEmpty); XCTAssertEqual(e.indicator.phase, .idle)
        }
    }

    @MainActor func testFloatingWholeResponseAndUnreadableField() async throws {
        for readable in [true, false] {
            let e = ReviewField(live: false, readable: readable)
            let first = "faltou com texto para entender a decisão", both = first + ". vou perguntar"
            try e.window(first); try e.window(both); e.check("")
            e.release(); let request = try await e.gate.call(0)
            XCTAssertEqual(request.text, both); XCTAssertEqual(request.context, readable ? e.before + e.after : nil)
            XCTAssertEqual(e.indicator.phase, .processing); XCTAssertNil(e.completed); e.check("")
            let result = "Faltou contexto para entender a decisão. Vou perguntar."
            request.reply.resume(returning: result); try await e.waitUntil { e.completed != nil }
            e.check(result); XCTAssertEqual(e.completed?.text, result); XCTAssertEqual(e.indicator.phase, .idle)
        }
    }

    @MainActor func testCancelWhileFinalIsPending() async throws {
        let e = ReviewField(live: true)
        try e.window("não inserir"); let partial = try await e.gate.call(0)
        e.release(); let final = try await e.gate.call(1)
        e.flow.cancel(e.timing); partial.reply.resume(returning: "Tarde."); final.reply.resume(returning: "Tarde.")
        await Task.yield()
        e.check(""); XCTAssertNil(e.completed); XCTAssertEqual(e.indicator.phase, .idle)
    }
}
