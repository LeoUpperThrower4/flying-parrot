import FlyingParrotCore
import Foundation
import Metal
import whisper

public enum RecognitionError: Error, Equatable {
    case modelUnavailable, multilingualModelRequired, decoderFailed, invalidAlignment, audioBacklog
}

protocol WindowDecoder: Sendable {
    func words(for window: DecodeWindow, pcm: [Float]) async throws -> [TimedWord]
    func rawText(sessionID: UUID, pcm: [Float]) async throws -> String
    func discard(sessionID: UUID) async
}

private final class AbortFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var aborted = false
    func cancel() { lock.lock(); aborted = true; lock.unlock() }
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return aborted }
}

/// The immutable multilingual weights stay resident; acoustic state is session-scoped.
public actor WhisperDecoder: WindowDecoder {
    private let context: OpaquePointer
    private var state: OpaquePointer?
    private var sessionID: UUID?

    public init(model: URL) throws {
        var params = whisper_context_default_params()
        // ggml's embedded BF16 kernels require MSL 3.1. The default language
        // depends on the host executable's linked SDK as well as the OS.
        // An incompatible Metal pipeline aborts inside whisper_init_state;
        // choose CPU before loading the weights, not after a failed decode.
        if #available(macOS 14, *) {
            if MTLCompileOptions().languageVersion.rawValue < MTLLanguageVersion.version3_1.rawValue {
                params.use_gpu = false
            }
        } else {
            params.use_gpu = false
        }
        guard let context = whisper_init_from_file_with_params_no_state(model.path, params) else {
            throw RecognitionError.modelUnavailable
        }
        guard whisper_is_multilingual(context) != 0 else {
            whisper_free(context); throw RecognitionError.multilingualModelRequired
        }
        self.context = context
    }
    deinit { if let state { whisper_free_state(state) }; whisper_free(context) }

    func discard(sessionID: UUID) {
        guard sessionID == self.sessionID else { return }
        if let state { whisper_free_state(state) }
        state = nil; self.sessionID = nil
    }

    private func decode<T>(id: UUID, _ operation: (OpaquePointer, AbortFlag) throws -> T) async throws -> T {
        let flag = AbortFlag()
        return try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            if sessionID != id || state == nil {
                if let old = sessionID { discard(sessionID: old) }
                state = whisper_init_state(context); sessionID = id
            }
            guard let state else { throw RecognitionError.decoderFailed }
            return try operation(state, flag)
        }, onCancel: { flag.cancel() })
    }

    func rawText(sessionID: UUID, pcm: [Float]) async throws -> String {
        guard pcm.contains(where: { $0 != 0 }) else { return "" }
        return try await decode(id: sessionID) { state, flag in
            try infer(pcm, state: state, abort: flag, aligned: false)
            let text = (0..<whisper_full_n_segments_from_state(state)).map {
                String(cString: whisper_full_get_segment_text_from_state(state, $0))
            }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw RecognitionError.decoderFailed }
            return text
        }
    }

    func words(for window: DecodeWindow, pcm: [Float]) async throws -> [TimedWord] {
        try await decode(id: window.sessionID) { state, flag in
            guard pcm.count == window.decoderSamples.count else { throw RecognitionError.decoderFailed }
            let start = window.decoderSamples.lowerBound
            var result = [TimedWord]()
            let spans = Self.phraseRanges(in: pcm)
            do {
                for span in spans {
                    try Task.checkCancellation()
                    let part = span.count == pcm.count ? pcm : Array(pcm[span])
                    result += try transcribe(part, at: start + Int64(span.lowerBound), state: state, abort: flag)
                }
            } catch RecognitionError.invalidAlignment where spans.count > 1 {
                // A short phrase can produce out-of-range timestamps. Discard the
                // whole partial result; retry the original window, never invent timestamps.
                try Task.checkCancellation()
                return try transcribe(pcm, at: start, state: state, abort: flag)
            }
            return result
        }
    }

    // Whisper detects one language per call. Re-detect after an interior pause,
    // keeping both sides on the original 16 kHz clock for tail reconciliation.
    static func phraseRanges(in pcm: [Float]) -> [Range<Int>] {
        let frame = 160, minimumPause = 2_560, minimumSpeech = 6_400 // 10, 160, 400 ms
        var candidates = [(cut: Int, speechBefore: Int)](), voiced = 0, pause: Int?
        for i in stride(from: 0, to: pcm.count, by: frame) {
            let end = min(i + frame, pcm.count)
            let energy = pcm[i..<end].reduce(Float.zero) { $0 + $1 * $1 }
            if energy <= Float(end - i) * 0.00001 { // -50 dBFS RMS
                if pause == nil { pause = i }
            } else {
                if let p = pause, i - p >= minimumPause {
                    candidates.append((i, voiced))
                }
                pause = nil; voiced += end - i
            }
        }
        var start = 0, previousSpeech = 0, spans = [Range<Int>]()
        for candidate in candidates where candidate.speechBefore - previousSpeech >= minimumSpeech
            && voiced - candidate.speechBefore >= minimumSpeech {
            spans.append(start..<candidate.cut); start = candidate.cut; previousSpeech = candidate.speechBefore
        }
        if start < pcm.count { spans.append(start..<pcm.count) }
        return spans
    }

    private func infer(_ pcm: [Float], state: OpaquePointer, abort: AbortFlag, aligned: Bool) throws {
        guard pcm.count <= Int(Int32.max) else { throw RecognitionError.decoderFailed }
        // whisper.cpp skips inputs under 100 ms. Padding never extends the source clock.
        let input = pcm.count < 1_760 ? pcm + Array(repeating: 0, count: 1_760 - pcm.count) : pcm
        var p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        p.translate = false; p.language = nil; p.detect_language = false // nil = detect AND transcribe
        p.no_context = true; p.token_timestamps = aligned; p.split_on_word = aligned; p.max_len = aligned ? 1 : 0
        p.no_timestamps = false; p.print_realtime = false; p.print_progress = false; p.print_timestamps = false
        p.debug_mode = false; p.suppress_nst = true
        p.abort_callback_user_data = Unmanaged.passUnretained(abort).toOpaque()
        p.abort_callback = { ptr in Unmanaged<AbortFlag>.fromOpaque(ptr!).takeUnretainedValue().cancelled }
        let status = withExtendedLifetime(abort) {
            input.withUnsafeBufferPointer { whisper_full_with_state(context, state, p, $0.baseAddress, Int32($0.count)) }
        }
        try Task.checkCancellation()
        guard status == 0 else { throw RecognitionError.decoderFailed }
    }

    private func transcribe(_ pcm: [Float], at start: Int64, state: OpaquePointer, abort: AbortFlag) throws -> [TimedWord] {
        guard pcm.contains(where: { $0 != 0 }) else { return [] }
        try infer(pcm, state: state, abort: abort, aligned: true)
        var result = [TimedWord]()
        for i in 0..<whisper_full_n_segments_from_state(state) {
            let text = String(cString: whisper_full_get_segment_text_from_state(state, i)).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue } // timestamp-only segment
            let begin = start + 160 * whisper_full_get_segment_t0_from_state(state, i)
            let end = start + min(Int64(pcm.count), 160 * whisper_full_get_segment_t1_from_state(state, i))
            // Whisper reports 10 ms ticks: a short word can legitimately have
            // t0 == t1. Keep the point rather than discarding the whole window.
            guard begin >= (result.last?.samples.upperBound ?? start), begin <= end,
                  begin < start + Int64(pcm.count),
                  !text.contains(where: \.isWhitespace) else { throw RecognitionError.invalidAlignment }
            result.append(TimedWord(text, samples: begin..<end))
        }
        return result
    }
}
