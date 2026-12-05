import Foundation
import Combine
import FlyingParrotRuntime

// The store never leaves its serial queue. Submitting synchronously from the main
// actor preserves callback order, including a read or quit immediately after a write.
private final class DiagnosticIO: @unchecked Sendable {
    private let queue = DispatchQueue(label: "FlyingParrot.diagnostics", qos: .utility)
    private let store: DiagnosticStore
    init(directory: URL) { store = DiagnosticStore(directory: directory) }
    func submit(_ action: @escaping @Sendable (DiagnosticStore) -> Void) {
        queue.async { action(self.store) }
    }
}

@MainActor final class DeveloperDiagnostics: ObservableObject {
    private let io: DiagnosticIO
    private struct Active {
        var record: DiagnosticRecord
        var starts = [DiagnosticStage: TimeInterval]()
    }
    private var active = [UUID: Active]()
    @Published private(set) var revision = 0
    @Published private(set) var writeFailed = false
    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("FlyingParrot/Diagnostics", isDirectory: true)) {
        io = DiagnosticIO(directory: directory)
    }

    func mark(_ id: UUID, _ stage: DiagnosticStage, _ result: DiagnosticResult, kind: DiagnosticRecord.Kind = .session,
              editor: EditorIdentifier? = nil, reason: DiagnosticReason? = nil) {
        let tick = ProcessInfo.processInfo.systemUptime
        var item = active[id] ?? Active(record: .init(id: id, date: Date(), kind: kind, steps: [], editor: editor))
        let index = item.record.steps.firstIndex { $0.stage == stage }
        if result == .started, index != nil { return }
        let elapsed = item.starts[stage].map { Int(((tick - $0) * 1000).rounded()) }
        let step = DiagnosticStep(stage: stage, result: result, milliseconds: elapsed, reason: result == .failed ? reason ?? .unknown : nil)
        if let index { item.record.steps[index] = step } else { item.record.steps.append(step) }
        item.starts[stage] = result == .started ? tick : nil
        active[id] = item
        let snapshot = item.record
        enqueue { try $0.save(snapshot, now: Date()) }
    }
    func receive(_ id: UUID, _ point: DictationMilestone) {
        switch point {
        case .captureStarted: mark(id, .capture, .started)
        case .captureStopped(let audio): mark(id, .capture, audio ? .succeeded : .empty)
        case .captureFailed(let error): mark(id, .capture, .failed, reason: error.map(DiagnosticReason.init))
        case .recognitionStarted: mark(id, .transcription, .started)
        case .recognitionEnded(let text): mark(id, .transcription, text ? .succeeded : .empty)
        case .recognitionFailed(let error): mark(id, .transcription, .failed, reason: error.map(DiagnosticReason.init))
        }
    }
    func end(_ id: UUID) {
        for step in active[id]?.record.steps ?? [] where step.result == .started { mark(id, step.stage, .cancelled) }
        active.removeValue(forKey: id)
    }
    func inserting(_ id: UUID, result: DiagnosticResult = .succeeded, _ action: () throws -> Void) rethrows {
        mark(id, .insertion, .started)
        do { try action(); mark(id, .insertion, result) }
        catch { mark(id, .insertion, .failed, reason: DiagnosticReason(error)); throw error }
    }
    func annotate(_ row: DiagnosticRecord, with symptom: DiagnosticSymptom?) {
        guard row.kind == .session else { return }
        active[row.id]?.record.symptom = symptom
        enqueue { try $0.annotate(row, symptom: symptom, now: Date()) }
    }
    func prune() { enqueue { try $0.prune(now: Date()) } }
    private func enqueue(_ work: @escaping @Sendable (DiagnosticStore) throws -> Void) {
        io.submit { [weak self] store in
            do { try work(store) }
            catch { DispatchQueue.main.async { [weak self] in self?.writeFailed = true } }
        }
        revision += 1
    }
    func latest(_ kind: DiagnosticRecord.Kind, count: Int) async throws -> [DiagnosticRecord] {
        try await withCheckedThrowingContinuation { continuation in
            io.submit { store in
                continuation.resume(with: Result { try store.latest(kind, count: count, now: Date()) })
            }
        }
    }
    func drain() async {
        await withCheckedContinuation { continuation in io.submit { _ in continuation.resume() } }
    }
}
