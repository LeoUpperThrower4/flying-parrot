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
    public internal(set) var reviewedPreview = false

    public func latencies(at publication: Double) -> (audioToVisibleMS: Double?, releaseToFinalMS: Double?) {
        (audioThrough.map { (publication - $0) * 1000 }, released.map { (publication - $0) * 1000 })
    }
}

/// Content-free milestones. Capture and recognition may overlap during live preview.
public enum DictationMilestone: Equatable {
    case captureStarted, captureStopped(hasAudio: Bool), captureFailed(MicrophoneError?)
    case recognitionStarted, recognitionEnded(hasText: Bool), recognitionFailed(RecognitionError?)
}

public enum DictationEvent {
    case milestone(DictationMilestone)
    case input(Microphone, fallback: Bool)
    case level(Float) // linear RMS, 0 on release/cancel
    case delivery([SessionEffect], UpdateTiming)
    case failure(Error)
}

/// Serializes press/up/Esc, the core reducer and effect dispatch.
@MainActor public final class LiveDictation {
    private let reviewer: TextReviewer?
    private var delivery: ReviewedDelivery?
    private let decoder: WindowDecoder
    private let capture: (@escaping @MainActor (CaptureEvent) -> Void) -> CaptureStream
    private let event: (UUID, DictationEvent) -> Void
    private var session = DictationSession()
    private var stream: CaptureStream?
    private var inference: Task<Void, Never>?
    private var down = 0.0
    private var up: Double?
    private var pcm = [Float]()
    private var rawOnly = false, sealed = false, recognitionStarted = false
    private var through: Int64 { Int64(pcm.count) }
    private var windowEnds = [Int64: Double]()
    private struct PacketClock { let start: Double; let samples: Range<Int64> }
    private var packetClock = [PacketClock]()
    private var lastSampleTime: Double?

    public convenience init(decoder: WhisperDecoder, reviewer: GemmaReviewer, event: @escaping (UUID, DictationEvent) -> Void) {
        self.init(decoder: decoder, reviewer: reviewer, capture: { MicrophoneStream(receive: $0) }, event: event)
    }

    init(decoder: WindowDecoder, reviewer: TextReviewer? = nil, capture: @escaping (@escaping @MainActor (CaptureEvent) -> Void) -> CaptureStream,
         event: @escaping (UUID, DictationEvent) -> Void) {
        self.reviewer = reviewer; self.decoder = decoder; self.capture = capture; self.event = event
    }

    @discardableResult public func press(id: UUID = UUID(), target: DictationTarget, previewEnabled: Bool, reviewerEnabled: Bool = true, vocabulary: Vocabulary,
                                          microphoneID: String?, context: String? = nil, at time: Double = DictationClock.now) -> UUID? {
        guard delivery == nil, time.isFinite, let id = session.press(id: id, target: target, previewEnabled: previewEnabled, vocabulary: vocabulary) else { return nil }
        if reviewerEnabled, let reviewer {
            delivery = ReviewedDelivery(id: id, reviewer: reviewer, context: context, live: previewEnabled && target == .liveField) { [weak self] batch, timing in
                if batch.contains(.ended) { self?.delivery = nil }
                self?.event(id, .delivery(batch, timing))
            }
        }
        down = time; up = nil
        event(id, .milestone(.captureStarted))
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
            let cut = (span?.samples.lowerBound ?? 0) + kept
            pcm.removeLast(Int(through - cut))
            do {
                try session.trimCaptured(id: id, through: cut)
            } catch { fail(error, id: id); return }
            inference?.cancel(); inference = nil
            windowEnds = windowEnds.filter { $0.key <= cut }
            lastSampleTime = span.map { $0.start + Double(kept) / 16_000 }
        }
        delivery?.release()
        up = time
        stream?.stop(); event(id, .level(0))
    }

    public func useFloatingPreview(id: UUID) -> Bool { session.useFloatingPreview(id: id) }

    public func cancel(id: UUID) {
        guard session.sessionID == id else {
            if delivery?.id == id { delivery?.cancel(timing()) }
            return
        }
        let effects = session.cancel(id: id)
        reset(id)
        event(id, .level(0))
        publish(id, effects, timing())
    }

    private func publish(_ id: UUID, _ effects: [SessionEffect], _ mark: UpdateTiming) {
        if let delivery, delivery.id == id { delivery.accept(effects, mark) }
        else { event(id, .delivery(effects, mark)) }
    }

    private func reset(_ id: UUID) {
        inference?.cancel(); inference = nil; stream?.stop(); stream = nil
        recognitionStarted = false; pcm = []; packetClock = []; rawOnly = false; sealed = false; windowEnds = [:]; lastSampleTime = nil; up = nil
        Task { [decoder] in await decoder.discard(sessionID: id) }
    }

    private func timing(window: DecodeWindow? = nil, audio: Double? = nil, started: Double? = nil,
                        finished: Double? = nil, final: Bool = false) -> UpdateTiming {
        UpdateTiming(window: window, audioThrough: audio, inferenceStarted: started, inferenceFinished: finished,
                     corrected: DictationClock.now, released: final ? up : nil)
    }

    private func fail(_ error: Error, id: UUID, stage: DictationMilestone? = nil) {
        guard session.sessionID == id else { return }
        event(id, .milestone(stage ?? .captureFailed(error as? MicrophoneError)))
        let failure: Error = pcm.isEmpty ? error : PendingRecording(id: id, pcm: pcm, decoder: decoder)
        cancel(id: id); event(id, .failure(failure))
    }

    private func receive(_ input: CaptureEvent, id: UUID) {
        guard session.sessionID == id else { return }
        switch input {
        case let .input(device, fallback): if up == nil { event(id, .input(device, fallback: fallback)) }
        case let .failure(error): fail(error, id: id)
        case .stopped:
            guard up != nil else { fail(MicrophoneError.interrupted, id: id); return }
            guard !sealed else { return }; sealed = true
            event(id, .milestone(.captureStopped(hasAudio: !pcm.isEmpty)))
            if rawOnly { schedule(); return }
            let effects = session.release(id: id, through: through)
            if session.sessionID == nil {
                let mark = timing(audio: lastSampleTime, final: true)
                finishRecognition(id, effects: effects); reset(id); publish(id, effects, mark)
            } else { schedule() }
        case let .audio(raw):
            guard session.isCapturing, !sealed, let packet = raw.clipped(from: down, through: up) else { return }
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
            if !rawOnly, let pending = session.nextWindow, through - pending.decoderSamples.lowerBound > 60 * 16_000 {
                // Too far behind for a useful preview. Keep capturing for one final pass.
                inference?.cancel(); inference = nil; rawOnly = true
            }
            schedule()
            if up == nil { event(id, .level(packet.rms)) }
        }
    }

    private func beginRecognition(_ id: UUID) {
        guard !recognitionStarted else { return }
        recognitionStarted = true; event(id, .milestone(.recognitionStarted))
    }
    private func finishRecognition(_ id: UUID, effects: [SessionEffect]) {
        guard recognitionStarted else { return }
        let hasText = effects.contains { if case .record = $0 { return true }; return false }
        event(id, .milestone(.recognitionEnded(hasText: hasText)))
    }
    private func schedule() {
        guard inference == nil, let id = session.sessionID else { return }
        if rawOnly {
            guard sealed else { return }
            beginRecognition(id)
            let first = Int(session.rawStart)
            let samples = first == 0 ? pcm : Array(pcm[first...])
            inference = Task { [weak self, decoder] in
                let start = DictationClock.now
                do {
                    let text = try await decoder.rawText(sessionID: id, pcm: samples)
                    guard !Task.isCancelled, let self, self.session.sessionID == id else { return }
                    let effects = self.session.finishRaw(id: id, text: text)
                    let mark = self.timing(audio: self.lastSampleTime, started: start, finished: DictationClock.now, final: true)
                    self.finishRecognition(id, effects: effects); self.reset(id); self.publish(id, effects, mark)
                } catch { if !Task.isCancelled { self?.fail(error, id: id, stage: .recognitionFailed(error as? RecognitionError)) } }
            }
            return
        }
        guard let window = session.nextWindow else { return }
        beginRecognition(id)
        let range = window.decoderSamples
        let samples = Array(pcm[Int(range.lowerBound)..<Int(range.upperBound)])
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
                if final { self.finishRecognition(id, effects: effects); self.reset(id) }
                self.publish(id, effects, mark)
                self.schedule()
            } catch {
                guard !Task.isCancelled, let self, self.session.sessionID == id else { return }
                self.inference = nil; self.rawOnly = true; self.schedule()
            }
        }
    }

    deinit {
        inference?.cancel(); stream?.stop()
        if let id = session.sessionID { Task { [decoder] in await decoder.discard(sessionID: id) } }
    }
}
