import XCTest
import FlyingParrotCore
@testable import FlyingParrotRuntime
@testable import FlyingParrotApp

private let privateWord = "transcrição-sentinela"
private struct Decoder: WindowDecoder {
    func words(for window: DecodeWindow, pcm: [Float]) async throws -> [TimedWord] {
        [TimedWord(privateWord, samples: 0..<1)]
    }
    func rawText(sessionID: UUID, pcm: [Float]) async throws -> String { privateWord }
    func discard(sessionID: UUID) async {}
}
private final class Capture: CaptureStream {
    let send: @MainActor (CaptureEvent) -> Void
    init(_ send: @escaping @MainActor (CaptureEvent) -> Void) { self.send = send }
    func start(preferred: String?) {}
    func stop() {}
}

final class DeveloperDiagnosticsTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }
    private var files: [URL] { get throws { try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]) } }
    private var totalBytes: Int { get throws { try files.reduce(0) { try $0 + XCTUnwrap($1.resourceValues(forKeys: [.fileSizeKey]).fileSize) } } }

    // Exercise the real press → release → decode → field acknowledgment boundaries.
    // Only audio source, hypotheses and the AX field itself are fixtures.
    @MainActor func testSessionsSurviveReopenWithoutOpeningDeveloperOrPersistingContent() async throws {
        let journal = DeveloperDiagnostics(directory: directory)
        let launch = UUID(), model = UUID()
        journal.mark(launch, .launch, .succeeded, kind: .general); journal.end(launch)
        journal.mark(model, .model, .started, kind: .general); journal.mark(model, .model, .succeeded); journal.end(model)
        var ids = [UUID]()
        for reject in [false, true] {
            let done = expectation(description: "delivery")
            var input: Capture!
            let field = "conteúdo-sentinela"
            let runtime = LiveDictation(decoder: Decoder(), capture: { input = Capture($0); return input }) { id, event in
                switch event {
                case .milestone(let point): journal.receive(id, point)
                case .delivery(let effects, _):
                    for effect in effects {
                        switch effect {
                        case .insertFinal(let words):
                            let original = NSRange(location: 0, length: field.utf16.count)
                            let target = PlainInsertion(validateBeforeWrite: {}, validateField: {},
                                selection: { NSRange(location: words.utf16.count, length: 0) }, characterCount: { nil },
                                text: { _ in reject ? field : words }, insert: { _ in true }, moveCaret: { _ in false })
                            do {
                                try journal.inserting(id) { try target.deliver(words, replacing: original, previousSelection: field, allowRepair: false) }
                                XCTAssertFalse(reject)
                            } catch { XCTAssertTrue(reject) }
                        case .ended: journal.end(id); done.fulfill()
                        default: break
                        }
                    }
                case .failure: XCTFail("unexpected runtime failure")
                default: break
                }
            }
            let id = try XCTUnwrap(runtime.press(target: .plainField, previewEnabled: false, vocabulary: Vocabulary(), microphoneID: nil, at: 1))
            ids.append(id)
            input.send(.audio(.init(start: 1, pcm: Array(repeating: 0.375, count: 8000))))
            runtime.release(id: id, at: 1.5); input.send(.stopped)
            await fulfillment(of: [done], timeout: 4)
        }
        await journal.drain() // same barrier used on quit; no reads yet
        let reopened = DeveloperDiagnostics(directory: directory)
        let sessions = try await reopened.latest(.session, count: 30)
        XCTAssertEqual(sessions.map(\.id), ids.reversed())
        for row in sessions {
            XCTAssertEqual(row.steps.map(\.stage), [.capture, .transcription, .insertion])
            XCTAssertEqual(row.steps.map(\.result), [.succeeded, .succeeded, row.id == ids.first ? .succeeded : .failed])
            XCTAssertTrue(row.steps.allSatisfy { ($0.milliseconds ?? -1) >= 0 })
            XCTAssertEqual(row.steps.last?.reason, row.id == ids.first ? nil : .readback)
        }
        let general = try await reopened.latest(.general, count: 30)
        XCTAssertEqual(general.map(\.id), [model, launch]); XCTAssertEqual(general.flatMap(\.steps).map(\.stage), [.model, .launch])
        XCTAssertEqual(try files.count, 4)
        for url in try files {
            let data = try Data(contentsOf: url)
            let row = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(Set(row.keys), ["date", "kind", "id", "steps"])
            for step in try XCTUnwrap(row["steps"] as? [[String: Any]]) {
                XCTAssertTrue(Set(step.keys).isSubset(of: ["stage", "result", "milliseconds", "reason"]))
            }
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("sentinela"))
        }
    }

    @MainActor func testEditorReasonAndUserObservationRemainIndependentAfterReopen() async throws {
        let id = UUID(), journal = DeveloperDiagnostics(directory: directory)
        let editor = try XCTUnwrap(EditorIdentifier(rawValue: "com.apple.TextEdit"))
        XCTAssertNil(EditorIdentifier(rawValue: "/Users/test/secret.txt"))
        XCTAssertNil(EditorIdentifier(rawValue: "Documento pessoal — TextEdit"))
        journal.mark(id, .target, .succeeded, editor: editor)
        let earlyRows = try await journal.latest(.session, count: 1)
        let early = try XCTUnwrap(earlyRows.first)
        journal.annotate(early, with: .incorrect)
        journal.mark(id, .insertion, .started); journal.mark(id, .insertion, .succeeded); journal.end(id)
        await journal.drain()
        let reopened = DeveloperDiagnostics(directory: directory)
        let rows = try await reopened.latest(.session, count: 1)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.editor, editor); XCTAssertEqual(row.date, early.date); XCTAssertEqual(row.symptom, .incorrect)
        XCTAssertEqual(row.steps.map(\.result), [.succeeded, .succeeded]); XCTAssertNil(row.steps.last?.reason)
        reopened.annotate(early, with: nil) // stale row must not undo the successful insertion
        let cleared = try await reopened.latest(.session, count: 1)
        XCTAssertNil(cleared.first?.symptom); XCTAssertEqual(cleared.first?.steps, row.steps)
        let stale = record(at: Date().addingTimeInterval(-8 * 86400))
        reopened.annotate(stale, with: .missing); await reopened.drain(); XCTAssertEqual(try files.count, 1)
    }

    @MainActor func testFailureReasonsDoNotPersistFreeFormErrors() async throws {
        let journal = DeveloperDiagnostics(directory: directory)
        for (error, reason) in [(AppIssue.writeRefused as Error, DiagnosticReason.writeRefused), (NSError(domain: privateWord, code: 1, userInfo: [NSLocalizedDescriptionKey: privateWord]), .unknown)] {
            let id = UUID()
            XCTAssertThrowsError(try journal.inserting(id) { throw error }); journal.end(id)
            let rows = try await journal.latest(.session, count: 10)
            XCTAssertEqual(rows.first { $0.id == id }?.steps.first?.reason, reason)
        }
        let id = UUID(); journal.receive(id, .captureStarted); journal.receive(id, .captureFailed(.interrupted)); journal.end(id)
        let rows = try await journal.latest(.session, count: 10)
        XCTAssertEqual(rows.first { $0.id == id }?.steps.first?.reason, .interrupted)
        for file in try files { XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains(privateWord)) }
    }

    func testV1SessionStillLoadsWithoutInventingContext() throws {
        let now = Date(), id = UUID()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let json = "{\"id\":\"\(id)\",\"date\":\(now.timeIntervalSinceReferenceDate),\"kind\":\"session\",\"steps\":[{\"stage\":\"insertion\",\"result\":\"failed\",\"milliseconds\":8}]}"
        try Data(json.utf8).write(to: directory.appendingPathComponent("\(now.timeIntervalSinceReferenceDate)_session_\(id).json"))
        let store = DiagnosticStore(directory: directory)
        let row = try XCTUnwrap(store.latest(.session, count: 1, now: now).first)
        XCTAssertNil(row.editor); XCTAssertNil(row.symptom); XCTAssertNil(row.steps.first?.reason)
        XCTAssertEqual(row.steps.first?.milliseconds, 8)
    }

    private func record(at date: Date) -> DiagnosticRecord {
        .init(id: UUID(), date: date, kind: .session, steps: [.init(stage: .capture, result: .succeeded, milliseconds: 1)])
    }
    func testSevenDayCutoffPrunesDiskOnReopenEvenFarBelowCap() throws {
        let now = Date(), cutoff = now.addingTimeInterval(-7 * 24 * 3600)
        let old = record(at: cutoff.addingTimeInterval(-1)), edge = record(at: cutoff), fresh = record(at: now)
        let store = DiagnosticStore(directory: directory)
        for item in [old, edge, fresh] { try store.save(item, now: cutoff) }
        XCTAssertEqual(try files.count, 3); XCTAssertLessThan(try totalBytes, 1000)
        let reopened = DiagnosticStore(directory: directory)
        XCTAssertEqual(try reopened.latest(.session, count: 10, now: now).map(\.id), [fresh.id, edge.id])
        XCTAssertEqual(try files.count, 2)
        try reopened.prune(now: now.addingTimeInterval(1)); XCTAssertEqual(try files.count, 1)
    }
    func testRealByteLimitEvictsOldestFirstBeforeSevenDays() throws {
        let now = Date(), old = record(at: now.addingTimeInterval(-2)), middle = record(at: now.addingTimeInterval(-1)), fresh = record(at: now)
        do {
            let store = DiagnosticStore(directory: directory)
            for row in [old, middle] { try store.save(row, now: now) }
        }
        // Fill the oldest valid JSON with trailing whitespace to reach exactly the
        // production cap without manufacturing hundreds of thousands of tiny files.
        let url = try XCTUnwrap(files.first { $0.lastPathComponent.contains(old.id.uuidString) })
        let handle = try FileHandle(forWritingTo: url); try handle.seekToEnd()
        try handle.write(contentsOf: Data(repeating: 32, count: 50_000_000 - totalBytes)); try handle.close()
        XCTAssertEqual(try totalBytes, 50_000_000)
        let reopened = DiagnosticStore(directory: directory)
        try reopened.prune(now: now); XCTAssertEqual(try files.count, 2)
        try reopened.save(fresh, now: now)
        XCTAssertLessThanOrEqual(try totalBytes, 50_000_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path)); XCTAssertEqual(try files.count, 2)
        XCTAssertEqual(try reopened.latest(.session, count: 10, now: now).map(\.id), [fresh.id, middle.id])
    }
}
