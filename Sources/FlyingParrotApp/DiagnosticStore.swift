import Foundation

// The entire on-disk schema. No message, device name, error description or payload slot.
enum DiagnosticStage: String, Codable {
    case target, capture, transcription, insertion, focus, preview, launch, model
}
enum DiagnosticResult: String, Codable {
    case started, succeeded, failed, cancelled, empty, clipboard
}
struct DiagnosticStep: Codable, Equatable {
    let stage: DiagnosticStage
    var result: DiagnosticResult
    var milliseconds: Int?
    var reason: DiagnosticReason? = nil
}
struct DiagnosticRecord: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case session, general }
    let id: UUID
    let date: Date
    let kind: Kind
    var steps: [DiagnosticStep]
    var editor: EditorIdentifier? = nil
    var symptom: DiagnosticSymptom? = nil
}

/// Confined to the journal's serial I/O queue. One atomic snapshot per session/event:
/// evicting an old file cannot leave a newer session with orphaned steps.
final class DiagnosticStore {
    static let maxBytes = 50_000_000, maxAge: TimeInterval = 7 * 24 * 3600
    private let directory: URL, limit: Int
    private struct File {
        let url: URL, date: Date, kind: DiagnosticRecord.Kind
        let size: Int
    }
    private var oldest = Date.distantFuture
    private var files = [String: File](), bytes = 0, indexed = false
    init(directory: URL, limit: Int = maxBytes) { self.directory = directory; self.limit = limit }

    private func index() throws {
        guard !indexed else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var found = [String: File]()
        for url in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]) where url.pathExtension == "json" {
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard parts.count == 3, let epoch = Double(parts[0]), let kind = DiagnosticRecord.Kind(rawValue: String(parts[1])), UUID(uuidString: String(parts[2])) != nil else { continue }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            found[url.lastPathComponent] = File(url: url, date: Date(timeIntervalSinceReferenceDate: epoch), kind: kind, size: size)
        }
        oldest = found.values.map(\.date).min() ?? .distantFuture
        files = found; bytes = found.values.reduce(0) { $0 + $1.size }; indexed = true
    }
    private func remove(_ file: File) throws {
        try FileManager.default.removeItem(at: file.url); files.removeValue(forKey: file.url.lastPathComponent); bytes -= file.size
    }
    private func earlier(_ lhs: File, _ rhs: File) -> Bool {
        (lhs.date, lhs.url.lastPathComponent) < (rhs.date, rhs.url.lastPathComponent)
    }
    func prune(now: Date) throws {
        try index()
        let cutoff = now.addingTimeInterval(-Self.maxAge)
        if oldest < cutoff {
            for file in files.values where file.date < cutoff { try remove(file) }
            oldest = files.values.map(\.date).min() ?? .distantFuture
        }
        if bytes > limit {
            for file in files.values.sorted(by: earlier) where bytes > limit { try remove(file) }
        }
    }
    func save(_ record: DiagnosticRecord, now: Date) throws {
        try prune(now: now)
        guard record.date >= now.addingTimeInterval(-Self.maxAge) else { return }
        let data = try JSONEncoder().encode(record)
        let name = filename(record)
        let file = File(url: directory.appendingPathComponent(name), date: record.date, kind: record.kind, size: data.count)
        let old = files[name]?.size ?? 0
        if bytes - old + data.count > limit {
            for victim in files.values.sorted(by: earlier) where bytes - old + data.count > limit {
                if !earlier(victim, file) { break }
                try remove(victim)
            }
            guard bytes - old + data.count <= limit else {
                if let existing = files[name] { try remove(existing) }; return
            }
        }
        try data.write(to: file.url, options: .atomic)
        oldest = min(oldest, file.date)
        files[name] = file; bytes += data.count - old
    }
    private func filename(_ record: DiagnosticRecord) -> String {
        "\(record.date.timeIntervalSinceReferenceDate)_\(record.kind.rawValue)_\(record.id).json"
    }
    func annotate(_ row: DiagnosticRecord, symptom: DiagnosticSymptom?, now: Date) throws {
        try prune(now: now)
        guard row.kind == .session, let file = files[filename(row)] else { return }
        // The UI snapshot can be stale. Never overwrite newer steps or revive an evicted file.
        var current = try JSONDecoder().decode(DiagnosticRecord.self, from: Data(contentsOf: file.url))
        current.symptom = symptom
        try save(current, now: now)
    }
    func latest(_ kind: DiagnosticRecord.Kind, count: Int, now: Date) throws -> [DiagnosticRecord] {
        try prune(now: now)
        return try files.values.filter { $0.kind == kind }.sorted { earlier($1, $0) }.prefix(count).map {
            try JSONDecoder().decode(DiagnosticRecord.self, from: Data(contentsOf: $0.url))
        }
    }
}
