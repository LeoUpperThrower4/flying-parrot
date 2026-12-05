import Foundation

/// Shared first-run and offline path. Only this installer needs network access.
public struct LocalModels: Sendable {
    public let decoder: WhisperDecoder
    public let reviewer: GemmaReviewer

    public static func prepare(directory: URL? = nil, helper: URL? = nil,
                               progress: @escaping @Sendable (ModelStore.Model, ModelProgress) -> Void) async throws -> Self {
        let whisper = try await ModelStore(directory: directory, model: .whisper).ensureReady { progress(.whisper, $0) }
        let decoder = try WhisperDecoder(model: whisper)
        let weights = try await ModelStore(directory: directory, model: .gemma).ensureReady { progress(.gemma, $0) }
        let reviewer = helper.map { GemmaReviewer(model: weights, helper: $0) } ?? GemmaReviewer(model: weights)
        try await reviewer.prepare()
        return Self(decoder: decoder, reviewer: reviewer)
    }
}
