import Foundation

/// Absolute positions in this press's mono, 16 kHz sample clock. One decoded word,
/// with its adjacent punctuation; timestamps belong to the source, not callback time.
/// An empty range is a point estimate at the decoder's timestamp resolution.
public struct TimedWord: Equatable, Sendable {
    public let text: String
    public let samples: Range<Int64>
    public init(_ text: String, samples: Range<Int64>) { self.text = text; self.samples = samples }
}

public struct DecodeWindow: Equatable, Sendable {
    public let sessionID: UUID
    public let sequence: Int64
    public let newSamples: Range<Int64>
    public let mutableFrom: Int64
    /// Decode the full mutable suffix again, plus read-only acoustic context.
    public var decoderSamples: Range<Int64> { max(0, mutableFrom - 8_000)..<newSamples.upperBound }
}

public enum DictationTarget: Sendable { case liveField, markedField, plainField, noField }

public struct CompletedDictation: Equatable, Sendable {
    public let sessionID: UUID
    public let text: String
    public init(sessionID: UUID, text: String) { self.sessionID = sessionID; self.text = text }
}

/// Text fragments for a marked field include their own joining whitespace. Replace
/// only the previous marked range, never the already committed document prefix.
public enum SessionEffect: Equatable, Sendable {
    case compose(newlyCommitted: String, marked: String)
    case finishMarked(String)
    case cancelMarked
    // Ordinary document text. Only the previous mutable tail may be replaced.
    case updateField(committing: String, tail: String)
    case finishField(String)
    case cancelField
    case floatingPreview(String)
    case insertFinal(String)
    case clipboard(text: String, notice: String)
    case record(CompletedDictation)
    case ended
}

public enum DictationError: Error, Equatable { case invalidWordAlignment, ambiguousCommitBoundary }

/// Use on one serial executor. Recognition and OS delivery are external: this
/// reducer accepts only actual hypotheses, never audio or fixture transcripts.
public struct DictationSession: Sendable {
    public static let sampleRate: Int64 = 16_000
    public static let windowFrames: Int64 = 40_000
    private struct State: Sendable {
        let id: UUID
        var target: DictationTarget
        let preview: Bool
        let vocabulary: Vocabulary
        var held = true
        var captured: Int64 = 0
        var decoded: Int64 = 0
        var sequence: Int64 = 0
        var frontier: Int64 = 0
        var replayTail = false
        var boundaryWords = [TimedWord]()
        var confirmed = ""
        var tail = ""
        var inline: Bool { preview && (target == .liveField || target == .markedField) }

        var next: DecodeWindow? {
            if replayTail && held { return nil }
            let n = replayTail ? captured - decoded : min(DictationSession.windowFrames, captured - decoded)
            guard n > 0 && (!held || n == DictationSession.windowFrames) else { return nil }
            return DecodeWindow(sessionID: id, sequence: sequence + 1, newSamples: decoded..<decoded+n, mutableFrom: frontier)
        }
    }
    private var state: State?
    public init() {}
    public var sessionID: UUID? { state?.id }
    public var isCapturing: Bool { state?.held == true }
    public var nextWindow: DecodeWindow? { state?.next }

    /// Returns nil on repeat or while the previous key-up is still draining.
    public mutating func press(id: UUID = UUID(), target: DictationTarget, previewEnabled: Bool, vocabulary: Vocabulary = Vocabulary()) -> UUID? {
        guard state == nil else { return nil }
        state = State(id: id, target: target, preview: previewEnabled, vocabulary: vocabulary)
        return id
    }

    /// Supply cumulative frame counts since key-down, not wall-clock durations.
    public mutating func captured(id: UUID, through sample: Int64) {
        guard state?.id == id, state?.held == true, let previous = state?.captured, sample >= previous else { return }
        state?.captured = sample
    }

    /// A timestamped key-up may arrive after a packet (or a provisional update).
    /// Never rewind delivered confirmations; decode the affected tail from retained PCM.
    public mutating func trimCaptured(id: UUID, through sample: Int64) throws {
        guard var s = state, s.id == id, s.held, (s.frontier...s.captured).contains(sample) else {
            throw DictationError.ambiguousCommitBoundary
        }
        s.captured = sample
        if sample < s.decoded { s.decoded = s.frontier; s.replayTail = true; s.tail = "" }
        state = s
    }

    public mutating func useFloatingPreview(id: UUID) -> Bool {
        guard var s = state, s.id == id, s.inline, s.target == .markedField, s.confirmed.isEmpty else { return false }
        s.target = .plainField; state = s; return true
    }

    /// The caller seals the input stream at key-up before passing its final count.
    public mutating func release(id: UUID, through finalSample: Int64) -> [SessionEffect] {
        guard var s = state, s.id == id, s.held else { return [] }
        // An inconsistent capture boundary cannot safely produce a final transcript.
        guard finalSample >= s.captured else { return cancel(id: id) }
        s.captured = finalSample; s.held = false
        state = s
        return s.next == nil ? finish(s) : []
    }

    public mutating func cancel(id: UUID) -> [SessionEffect] {
        guard let s = state, s.id == id else { return [] }
        state = nil
        return Self.cancellation(s)
    }

    private static func cancellation(_ s: State) -> [SessionEffect] {
        guard s.inline else { return [.ended] }
        return [s.target == .liveField ? .cancelField : .cancelMarked, .ended]
    }

    /// Pull one window at a time. Supply a whole hypothesis for decoderSamples,
    /// not a delta. Stale/repeated results have no effect. A malformed current
    /// result throws without advancing, allowing retry or explicit cancellation.
    public mutating func accept(_ words: [TimedWord], for window: DecodeWindow) throws -> [SessionEffect] {
        guard var s = state, s.next == window else { return [] }
        var previousEnd = window.decoderSamples.lowerBound
        for word in words {
            guard !word.text.isEmpty, !word.text.contains(where: \.isWhitespace),
                  word.samples.lowerBound >= previousEnd, word.samples.lowerBound < window.newSamples.upperBound,
                  word.samples.upperBound <= window.newSamples.upperBound else { throw DictationError.invalidWordAlignment }
            previousEnd = word.samples.upperBound
        }
        let split = try Self.mutableIndex(in: words, previous: s.boundaryWords, frontier: s.frontier)
        let mutable = s.vocabulary.apply(to: Array(words.dropFirst(split)))
        s.decoded = window.newSamples.upperBound; s.sequence = window.sequence
        var cutoff = s.frontier
        if s.inline && s.target == .liveField {
            // Neither silence nor a trailing stop commits anything. A subsequent
            // word in the hypothesis is the evidence that a new sentence started.
            for (word, next) in zip(mutable, mutable.dropFirst()) {
                let end = word.text.trimmingCharacters(in: CharacterSet(charactersIn: "”’\")]}"))
                if end.last.map({ ".!?".contains($0) }) == true,
                   next.samples.lowerBound > word.samples.lowerBound {
                    cutoff = next.samples.lowerBound
                }
            }
        } else if s.sequence >= 4 && !s.replayTail {
            // Acoustic checkpoints for floating recognition and legacy marked clients.
            cutoff = (s.sequence - 2) * Self.windowFrames
            // Points at the cutoff belong to the mutable side. A vocabulary
            // rewrite ending there can include such a point. Conservatively defer
            // the touching unit too, so we never replay half a committed rewrite.
            let points = Set(words.lazy.filter { $0.samples.isEmpty }.map { $0.samples.lowerBound })
            for word in mutable.reversed() where word.samples.lowerBound < cutoff &&
                (word.samples.upperBound > cutoff || (word.samples.upperBound == cutoff && points.contains(cutoff))) {
                cutoff = max(s.frontier, word.samples.lowerBound)
            }
        }
        let stable = mutable.prefix { $0.samples.lowerBound < cutoff && $0.samples.upperBound <= cutoff }
        let delta = Self.fragment(stable, after: s.confirmed)
        s.boundaryWords = words.filter { abs($0.samples.lowerBound - cutoff) <= Self.edgeRadius || $0.samples.contains(cutoff) }
        s.frontier = cutoff; s.confirmed += delta
        s.tail = Self.fragment(mutable.dropFirst(stable.count), after: s.confirmed)
        state = s
        if !s.held && s.next == nil { return finish(s, undelivered: delta) }
        if s.inline && s.target == .liveField { return [.updateField(committing: delta, tail: s.tail)] }
        if s.inline { return [.compose(newlyCommitted: delta, marked: s.tail)] }
        if s.preview {
            let lastSix = (s.confirmed + s.tail).split(whereSeparator: \.isWhitespace).suffix(6).joined(separator: " ")
            return [.floatingPreview(lastSix)]
        }
        return []
    }

    // Pair occurrences by acoustic proximity as well as spelling. A new occurrence of
    // the same word is not an echo when its predecessor still has a closer match.
    private static let edgeRadius: Int64 = 1_600 // 100 ms at 16 kHz
    private static func mutableIndex(in words: [TimedWord], previous: [TimedWord], frontier: Int64) throws -> Int {
        let nominal = words.firstIndex { $0.samples.lowerBound >= frontier } ?? words.endIndex
        guard frontier > 0 else { return nominal }
        let candidates = words.indices.filter { abs(words[$0].samples.lowerBound - frontier) <= edgeRadius || words[$0].samples.contains(frontier) }
        var lower = 0, upper = words.count
        for old in previous {
            let matches = candidates.filter { words[$0].text.caseInsensitiveCompare(old.text) == .orderedSame }
            guard let i = matches.min(by: { abs(words[$0].samples.lowerBound - old.samples.lowerBound) < abs(words[$1].samples.lowerBound - old.samples.lowerBound) }) else { continue }
            let distance = abs(words[i].samples.lowerBound - old.samples.lowerBound)
            guard distance <= edgeRadius,
                  !previous.contains(where: { $0 != old && $0.text.caseInsensitiveCompare(old.text) == .orderedSame && abs($0.samples.lowerBound - words[i].samples.lowerBound) <= distance }) else { continue }
            if old.samples.lowerBound < frontier && old.samples.upperBound <= frontier { lower = max(lower, i + 1) }
            else { upper = min(upper, i) }
        }
        guard lower <= upper else { throw DictationError.ambiguousCommitBoundary }
        if let crossing = candidates.first(where: { words[$0].samples.lowerBound < frontier && words[$0].samples.upperBound > frontier }), (lower..<upper).contains(crossing) {
            throw DictationError.ambiguousCommitBoundary
        }
        return min(upper, max(lower, nominal))
    }

    private static func fragment(_ words: ArraySlice<TimedWord>, after prefix: String) -> String {
        var result = ""
        for word in words {
            if (!result.isEmpty || !prefix.isEmpty), let first = word.text.first, !",.;:!?…)]}".contains(first) { result += " " }
            result += word.text
        }
        return result
    }

    /// A marked client may already own a committed prefix. Only that prefix is
    /// irreversible; every other target can use a fresh transcript from frame zero.
    public var rawStart: Int64 {
        guard let s = state, s.inline, !s.confirmed.isEmpty else { return 0 }
        return s.frontier
    }

    public mutating func finishRaw(id: UUID, text: String) -> [SessionEffect] {
        guard var s = state, s.id == id else { return [] }
        if !s.inline { s.confirmed = "" }
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let join = !s.confirmed.isEmpty && raw.first.map { !",.;:!?…)]}".contains($0) } == true
        s.tail = (join ? " " : "") + raw
        return finish(s)
    }

    private mutating func finish(_ s: State, undelivered: String = "") -> [SessionEffect] {
        state = nil
        let text = s.confirmed + s.tail
        guard !text.isEmpty else { return Self.cancellation(s) }
        let delivery: SessionEffect
        if s.inline && s.target == .liveField { delivery = .finishField(undelivered + s.tail) }
        else if s.inline { delivery = .finishMarked(undelivered + s.tail) }
        else if s.target == .noField { delivery = .clipboard(text: text, notice: "transcript on clipboard") }
        else { delivery = .insertFinal(text) }
        return [delivery, .record(.init(sessionID: s.id, text: text)), .ended]
    }
}
