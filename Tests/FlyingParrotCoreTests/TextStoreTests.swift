import XCTest
import FlyingParrotCore

final class TextStoreTests: XCTestCase {
    private func completed(_ text: String) throws -> CompletedDictation {
        var s = DictationSession()
        let id = try XCTUnwrap(s.press(target: .noField, previewEnabled: true))
        _ = s.release(id: id, through: 2_000)
        let req = try XCTUnwrap(s.nextWindow)
        let input = text.split(separator: " ").enumerated().map { i, word in
            TimedWord(String(word), samples: Int64(i * 100)..<Int64(i * 100 + 90))
        }
        let effects = try s.accept(input, for: req)
        let value = try XCTUnwrap(effects.compactMap { effect -> CompletedDictation? in
            if case let .record(entry) = effect { return entry }
            return nil
        }.first)
        XCTAssertEqual(effects.first, .clipboard(text: value.text, notice: "transcript on clipboard"))
        return value
    }

    func testPreferencesAndVocabularyRoundTrip() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TextStore(directory: dir)
        var prefs = try await store.preferences()
        XCTAssertTrue(prefs.previewEnabled); XCTAssertNil(prefs.microphoneID)
        XCTAssertTrue(prefs.reviewerEnabled); prefs.reviewerEnabled = false
        prefs.previewEnabled = false; prefs.hotkey = .init(keyCode: 4, modifiers: [.command, .option])
        prefs.microphoneID = "mic-id"; prefs.hideDockIcon = true
        let vocabulary = [VocabularyEntry(pronunciation: "papagaio", spelling: "PapagaioDev")]
        try await store.savePreferences(prefs); try await store.savePersonalVocabulary(vocabulary)
        let reopened = TextStore(directory: dir)
        let persistedPrefs = try await reopened.preferences(), entries = try await reopened.personalVocabulary()
        XCTAssertEqual(persistedPrefs, prefs); XCTAssertEqual(entries, vocabulary)
    }

    func testPreferencesFromBeforeReviewerSwitchKeepReviewEnabled() throws {
        let json = #"{"previewEnabled":false,"hotkey":{"keyCode":4,"modifiers":["command"]},"microphoneID":"USB","hideDockIcon":true}"#
        let prefs = try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
        XCTAssertTrue(prefs.reviewerEnabled)
        XCTAssertFalse(prefs.previewEnabled)
        XCTAssertEqual(prefs.hotkey, .init(keyCode: 4, modifiers: [.command]))
        XCTAssertEqual(prefs.microphoneID, "USB")
        XCTAssertTrue(prefs.hideDockIcon)
    }

    func testFinalTextOnlyNewestFirstRetryDeleteClearReopen() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TextStore(directory: dir)
        let first = try completed("na terça… não, na quinta"), last = try completed("use state")
        try await store.record(last, at: Date(timeIntervalSince1970: 2))
        try await store.record(first, at: Date(timeIntervalSince1970: 1))
        try await store.record(first)
        let reopened = TextStore(directory: dir)
        let history = try await reopened.history()
        XCTAssertEqual(history.map(\.id), [last.sessionID, first.sessionID])
        XCTAssertEqual(history.map(\.text), ["useState", "na quinta"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["history.json"])
        let json = try Data(contentsOf: dir.appendingPathComponent("history.json"))
        let entries = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [[String: Any]])
        XCTAssertEqual(Set(entries[0].keys), ["id", "completedAt", "text"])
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("terça"))
        try await reopened.deleteHistoryEntry(id: last.sessionID)
        let afterDeletion = try await TextStore(directory: dir).history()
        XCTAssertEqual(afterDeletion.map(\.text), [first.text])
        try await reopened.clearHistory()
        let cleared = try await TextStore(directory: dir).history(); XCTAssertEqual(cleared, [])
    }

    @MainActor func testDrainOnQuitWaitsForDelayedFinalWrite() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let entry = try completed("use state"), store = TextStore(directory: dir), writes = PendingHistoryWrites()
        writes.enqueue {
            do { try await Task.sleep(nanoseconds: 20_000_000); try await store.record(entry) }
            catch { XCTFail("\(error)") }
        }
        XCTAssertFalse(writes.isEmpty); await writes.drain(); XCTAssertTrue(writes.isEmpty)
        let reopened = try await TextStore(directory: dir).history()
        XCTAssertEqual(reopened.map(\.text), [entry.text]); XCTAssertEqual(reopened.map(\.id), [entry.sessionID])
    }

    func testDamagedHistoryIsNotSilentlyOverwritten() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("history.json"), damaged = Data("{".utf8)
        try damaged.write(to: url)
        let store = TextStore(directory: dir)
        do { try await store.record(completed("teste")); XCTFail("expected decoding error") }
        catch is DecodingError { }
        XCTAssertEqual(try Data(contentsOf: url), damaged)
    }
}
