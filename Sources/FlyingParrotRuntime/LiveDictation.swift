import Foundation
import FlyingParrotCore

/// Host-clock seconds; call latencies(at:) only AFTER the corresponding UI/client
/// has acknowledged display/confirmation, not when the effects are enqueued.
public struct UpdateTiming: Sendable {
    public let window: DecodeWindow?
    public let audioThrough: Double?
    public let inferenceStarted: Double?
    public let inferenceFinished: Double?
    public let corrected: Double
    public let released: Double?

    public func latencies(at publication: Double) -> (audioToVisibleMS: Double?, releaseToFinalMS: Double?) {
        (audioThrough.map { (publication - $0) * 1000 }, released.map { (publication - $0) * 1000 })
    }
}

public enum DictationEvent {
    case input(Microphone, fallback: Bool)
    case level(Float) // linear RMS, 0 on release/cancel
    case delivery([SessionEffect], UpdateTiming)
    case failure(Error)
}

/// Serializes press/up/Esc, the core reducer and effect dispatch. A slow decoder
/// fails explicitly on backlog; it never spills audio to disk or skips a window.
@MainActor public final class LiveDictation {
    private let decoder: WindowDecoder
    private let capture: (@escaping @MainActor (CaptureEvent) -> Void) -> CaptureStream
    private let event: (UUID, DictationEvent) -> Void
    private var session = DictationSession()
    private var stream: CaptureStream?
    private var inference: Task<Void, Never>?
    private var down = 0.0
    private var up: Double?
    private var pcm = [Float]()
    private var base: Int64 = 0
    private var through: Int64 { base + Int64(pcm.count) }
    private var windowEnds = [Int64: Double]()
    private struct PacketClock { let start: Double; let samples: Range<Int64> }
    private var packetClock = [PacketClock]()
    private var lastSampleTime: Double?

    public convenience init(decoder: WhisperDecoder, event: @escaping (UUID, DictationEvent) -> Void) {
        self.init(decoder: decoder, capture: { MicrophoneStream(receive: $0) }, event: event)
    }

    init(decoder: WindowDecoder, capture: @escaping (@escaping @MainActor (CaptureEvent) -> Void) -> CaptureStream,
         event: @escaping (UUID, DictationEvent) -> Void) {
        self.decoder = decoder; self.capture = capture; self.event = event
    }

    @discardableResult public func press(target: DictationTarget, previewEnabled: Bool, vocabulary: Vocabulary,
                                          microphoneID: String?, at time: Double = DictationClock.now) -> UUID? {
        guard time.isFinite, let id = session.press(target: target, previewEnabled: previewEnabled, vocabulary: vocabulary) else { return nil }
        down = time; up = nil
        stream = capture { [weak self] in self?.receive($0, id: id) }
        stream?.start(preferred: microphoneID)
        return id
    }

    public func release(id: UUID, at time: Double = DictationClock.now) {
        guard session.sessionID == id, up == nil else { return }
        guard time.isFinite, time >= down else { fail(MicrophoneError.invalidPCM, id: id); return }
        if let end = lastSampleTime, time < end {
            let span = packetClock.last { $0.start < time }
            let kept = span.map { min(Int64($0.samples.count), Int64(((time - $0.start) * 16_000).rounded(.down))) } ?? 0
            let cut = (span?.samples.lowerBound ?? base) + kept
            do {
                guard cut >= base, cut <= through else { throw MicrophoneError.invalidPCM }
                try session.trimCaptured(id: id, through: cut)
            } catch { fail(error, id: id); return }
            inference?.cancel(); inference = nil
            pcm.removeLast(Int(through - cut)); windowEnds = windowEnds.filter { $0.key <= cut }
            lastSampleTime = span.map { $0.start + Double(kept) / 16_000 }
        }
        up = time
        stream?.stop(); event(id, .level(0))
    }

    public func useFloatingPreview(id: UUID) -> Bool { session.useFloatingPreview(id: id) }

    public func cancel(id: UUID) {
        guard session.sessionID == id else { return }
        let effects = session.cancel(id: id)
        reset(id)
        event(id, .level(0))
        event(id, .delivery(effects, timing()))
    }

    private func reset(_ id: UUID) {
        inference?.cancel(); inference = nil; stream?.stop(); stream = nil
        pcm = []; packetClock = []; base = 0; windowEnds = [:]; lastSampleTime = nil; up = nil
        Task { [decoder] in await decoder.discard(sessionID: id) }
    }

    private func timing(window: DecodeWindow? = nil, audio: Double? = nil, started: Double? = nil,
                        finished: Double? = nil, final: Bool = false) -> UpdateTiming {
        UpdateTiming(window: window, audioThrough: audio, inferenceStarted: started, inferenceFinished: finished,
                     corrected: DictationClock.now, released: final ? up : nil)
    }

    private func fail(_ error: Error, id: UUID) {
        guard session.sessionID == id else { return }
        cancel(id: id); event(id, .failure(error))
    }

    private func receive(_ input: CaptureEvent, id: UUID) {
        guard session.sessionID == id else { return }
        switch input {
        case let .input(device, fallback): if up == nil { event(id, .input(device, fallback: fallback)) }
        case let .failure(error): fail(error, id: id)
        case .stopped:
            guard up != nil else { fail(MicrophoneError.interrupted, id: id); return }
            let effects = session.release(id: id, through: through)
            if session.sessionID == nil {
                let mark = timing(audio: lastSampleTime, final: true)
                reset(id); event(id, .delivery(effects, mark))
            } else { schedule() }
        case let .audio(raw):
            guard session.isCapturing, let packet = raw.clipped(from: down, through: up) else { return }
            guard pcm.count + packet.pcm.count <= 60 * 16_000 else { fail(RecognitionError.audioBacklog, id: id); return }
            let previous = through
            pcm += packet.pcm
            packetClock.append(.init(start: packet.start, samples: previous..<through))
            let stride = DictationSession.windowFrames
            var boundary = (previous / stride + 1) * stride
            while boundary <= through {
                windowEnds[boundary] = packet.start + Double(boundary - previous) / 16_000
                boundary += stride
            }
            lastSampleTime = packet.end
            session.captured(id: id, through: through)
            schedule()
            if up == nil { event(id, .level(packet.rms)) }
        }
    }

    private func schedule() {
        guard inference == nil, let window = session.nextWindow else { return }
        let id = window.sessionID, range = window.decoderSamples
        if range.lowerBound > base {
            pcm.removeFirst(Int(range.lowerBound - base)); base = range.lowerBound
            packetClock.removeAll { $0.samples.upperBound <= base }
        }
        let samples = Array(pcm.prefix(Int(range.upperBound - base)))
        let audioTime = windowEnds.removeValue(forKey: range.upperBound) ?? lastSampleTime
        inference = Task { [weak self, decoder] in
            let start = DictationClock.now
            do {
                let words = try await decoder.words(for: window, pcm: samples)
                let finish = DictationClock.now
                guard !Task.isCancelled, let self, self.session.sessionID == id else { return }
                self.inference = nil
                let effects = try self.session.accept(words, for: window)
                let final = self.session.sessionID == nil
                let mark = self.timing(window: window, audio: audioTime, started: start, finished: finish, final: final)
                if final { self.reset(id) }
                self.event(id, .delivery(effects, mark))
                self.schedule()
            } catch { if !Task.isCancelled { self?.fail(error, id: id) } }
        }
    }

    deinit {
        inference?.cancel(); stream?.stop()
        if let id = session.sessionID { Task { [decoder] in await decoder.discard(sessionID: id) } }
    }
}
