import AVFoundation
import FlyingParrotCore

/// Kept in RAM on failure. A retry is independent of the old editor/selection;
/// only an explicit user export writes audio to disk.
public struct PendingRecording: Error {
    let id: UUID
    let pcm: [Float]
    let decoder: WindowDecoder

    public func transcribe() async throws -> CompletedDictation {
        let text: String
        do { text = try await decoder.rawText(sessionID: id, pcm: pcm) }
        catch { await decoder.discard(sessionID: id); throw error }
        await decoder.discard(sessionID: id)
        guard !text.isEmpty else { throw RecognitionError.decoderFailed }
        return CompletedDictation(sessionID: id, text: text)
    }

    public func exportWAV(to url: URL) async throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000),
              let channel = buffer.floatChannelData?[0] else { throw MicrophoneError.invalidPCM }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try pcm.withUnsafeBufferPointer { source in
            guard let start = source.baseAddress else { throw MicrophoneError.invalidPCM }
            for offset in stride(from: 0, to: source.count, by: Int(buffer.frameCapacity)) {
                let count = min(source.count - offset, Int(buffer.frameCapacity))
                buffer.frameLength = AVAudioFrameCount(count)
                channel.update(from: start + offset, count: count)
                try file.write(from: buffer)
            }
        }
    }
}
