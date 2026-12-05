import Foundation
import FlyingParrotRuntime

/// Opt-in timestamps, never utterances or audio. An editor ACK isn't a measured display frame.
enum DeliveryTrace {
    private static let enabled = ProcessInfo.processInfo.environment["FLYING_PARROT_TIMING"] == "1"
    static func point(_ point: String, _ timing: UpdateTiming) {
        guard enabled else { return }
        let now = DictationClock.now, delays = timing.latencies(at: now)
        func value(_ n: Double?) -> String { n.map { String(format: "%.3f", $0) } ?? "-" }
        let line = "FP \(point) seq=\(timing.window?.sequence ?? 0) audio=\(value(timing.audioThrough)) decodeStart=\(value(timing.inferenceStarted)) decodeEnd=\(value(timing.inferenceFinished)) corrected=\(value(timing.corrected)) at=\(value(now)) audioToPointMS=\(value(delays.audioToVisibleMS)) releaseToPointMS=\(value(delays.releaseToFinalMS))\n"
        FileHandle.standardError.write(Data(line.utf8))
    }
}
