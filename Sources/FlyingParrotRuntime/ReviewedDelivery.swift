import Foundation
import FlyingParrotCore

/// One press, confined to the main actor along with the field writer. Recognition
/// never awaits this object. Only the current tail can reach the writer twice.
@MainActor final class ReviewedDelivery {
    typealias Publish = ([SessionEffect], UpdateTiming) -> Void
    let id: UUID
    private let reviewer: TextReviewer
    private let context: String?
    private let publish: Publish
    private var task: Task<Void, Never>?
    private var raw = "", corrected: String?, committed = ""
    private var held = true
    private(set) var finished = false
    private let field: Bool

    init(id: UUID, reviewer: TextReviewer, context: String?, live: Bool, publish: @escaping Publish) {
        self.id = id; self.reviewer = reviewer; self.context = context; self.field = live; self.publish = publish
    }

    func release() { held = false; task?.cancel() }
    func cancel(_ timing: UpdateTiming) {
        guard !finished else { return }
        release(); finished = true
        publish(field ? [.cancelField, .ended] : [.ended], timing)
    }

    func accept(_ batch: [SessionEffect], _ timing: UpdateTiming) {
        guard !finished else { return }
        if case let .updateField(delta, tail) = batch.first {
            let frozen = freeze(delta)
            let changed = !delta.isEmpty || tail != raw
            if changed { task?.cancel(); corrected = nil; raw = tail }
            committed += frozen
            publish([.updateField(committing: frozen, tail: corrected ?? raw)], timing)
            guard changed, held, !finished, !tail.isEmpty else { return }
            task = Task {
                guard let text = try? await revise(tail), !Task.isCancelled, held, !finished else { return }
                corrected = text
                var mark = timing
                mark.reviewedPreview = true
                publish([.updateField(committing: "", tail: text)], mark)
            }
        } else if batch.contains(.ended) {
            task?.cancel()
            guard case let .record(record) = batch.dropFirst().first, let delivery = batch.first else {
                finished = true; publish(batch, timing); return
            }
            let input: String
            let effect: (String) -> SessionEffect
            switch delivery {
            case let .finishField(tail): input = tail; effect = SessionEffect.finishField
            case let .insertFinal(text): input = text; effect = SessionEffect.insertFinal
            case let .clipboard(text, notice): input = text; effect = { .clipboard(text: $0, notice: notice) }
            default: finished = true; publish(batch, timing); return
            }
            task = Task {
                let result = (try? await revise(input)) ?? (input == raw ? corrected ?? input : input)
                guard !Task.isCancelled, !finished else { return }
                finished = true
                publish([effect(result), .record(.init(sessionID: record.sessionID, text: committed + result)), .ended], timing)
            }
        } else { publish(batch, timing) }
    }

    private func revise(_ fragment: String) async throws -> String {
        let input = fragment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return fragment }
        let answer = try await reviewer.review(input, context: context)
        return (fragment.hasPrefix(" ") ? " " : "") + answer
    }

    // Whisper can add terminal punctuation to the old hypothesis in the very
    // update that introduces the next sentence. Keep its applicable correction.
    private func freeze(_ delta: String) -> String {
        guard !delta.isEmpty, let corrected else { return delta }
        let punctuation = CharacterSet(charactersIn: ".!?")
        let stem = raw.trimmingCharacters(in: punctuation)
        guard !stem.isEmpty, delta.hasPrefix(stem) else { return delta }
        let remainder = delta.dropFirst(stem.count)
        guard remainder.isEmpty || remainder.first.map({ ".!?".contains($0) }) == true else { return delta }
        return corrected + remainder.drop(while: { ".!?".contains($0) })
    }

    deinit { task?.cancel() }
}
