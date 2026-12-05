import Foundation

public struct Hotkey: Codable, Equatable, Sendable {
    public enum Modifier: String, Codable, Sendable { case control, option, shift, command }
    public var keyCode: UInt16?
    public var modifiers: Set<Modifier>
    public init(keyCode: UInt16? = nil, modifiers: Set<Modifier>) { self.keyCode = keyCode; self.modifiers = modifiers }
}

public struct Preferences: Codable, Equatable, Sendable {
    public var previewEnabled = true
    public var reviewerEnabled = true
    public var hotkey = Hotkey(keyCode: 49, modifiers: [.control, .option]) // physical Space
    public var microphoneID: String? = nil // nil follows the current system default
    public var hideDockIcon = false
    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        previewEnabled = try values.decode(Bool.self, forKey: .previewEnabled)
        // Older preferences predate the switch and always used the reviewer.
        reviewerEnabled = try values.decodeIfPresent(Bool.self, forKey: .reviewerEnabled) ?? true
        hotkey = try values.decode(Hotkey.self, forKey: .hotkey)
        microphoneID = try values.decodeIfPresent(String.self, forKey: .microphoneID)
        hideDockIcon = try values.decode(Bool.self, forKey: .hideDockIcon)
    }
}

public struct HistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let completedAt: Date
    /// Exact payload for the future history copy action.
    public let text: String
}

/// Use one store per directory. Plain UTF-8 JSON, atomic replacement, no audio,
/// partials or telemetry. A decoding error is not treated as an empty file.
public actor TextStore {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }

    public static func applicationSupport() throws -> TextStore {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: false)
        return TextStore(directory: root.appendingPathComponent("FlyingParrot", isDirectory: true))
    }

    public func preferences() throws -> Preferences { try read("preferences.json") ?? Preferences() }
    public func savePreferences(_ value: Preferences) throws { try write(value, to: "preferences.json") }
    public func personalVocabulary() throws -> [VocabularyEntry] { try read("vocabulary.json") ?? [] }
    public func savePersonalVocabulary(_ entries: [VocabularyEntry]) throws { try write(entries, to: "vocabulary.json") }

    public func history() throws -> [HistoryEntry] { try read("history.json") ?? [] }

    /// Retry-safe for delivery of a completed session; insert in reverse date order.
    public func record(_ completion: CompletedDictation, at date: Date = Date()) throws {
        var entries = try history()
        guard !entries.contains(where: { $0.id == completion.sessionID }) else { return }
        let entry = HistoryEntry(id: completion.sessionID, completedAt: date, text: completion.text)
        entries.insert(entry, at: entries.firstIndex { $0.completedAt <= date } ?? entries.endIndex)
        try write(entries, to: "history.json")
    }

    public func deleteHistoryEntry(id: UUID) throws {
        try write(history().filter { $0.id != id }, to: "history.json")
    }
    public func clearHistory() throws { try write([HistoryEntry](), to: "history.json") }

    private func read<T: Decodable>(_ name: String) throws -> T? {
        do { return try JSONDecoder().decode(T.self, from: Data(contentsOf: directory.appendingPathComponent(name))) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    private func write<T: Encodable>(_ value: T, to name: String) throws {
        let data = try JSONEncoder().encode(value)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }
}
