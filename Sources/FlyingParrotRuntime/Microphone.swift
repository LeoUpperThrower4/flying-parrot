import AVFoundation
import Foundation

public struct Microphone: Equatable, Sendable {
    public let id: String
    public let name: String

    public static func available() -> [Microphone] {
        devices.map { Microphone(id: $0.uniqueID, name: $0.localizedName) }
    }

    public static func requestPermission() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

    fileprivate static var devices: [AVCaptureDevice] {
        let types: [AVCaptureDevice.DeviceType]
        if #available(macOS 14, *) { types = [.microphone, .external] }
        else { types = [.builtInMicrophone, .externalUnknown] }
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .audio, position: .unspecified).devices
            .filter { $0.isConnected && !$0.isSuspended && $0.hasMediaType(.audio) }
    }
}

public enum MicrophoneError: Error, Equatable { case permission, noInput, unavailable, invalidPCM, interrupted }

struct InputSelection: Equatable {
    let id: String
    let fallback: Bool
    static func resolve(preferred: String?, available: [String], system: String?) throws -> Self {
        if let preferred, available.contains(preferred) { return Self(id: preferred, fallback: false) }
        guard let system else { throw MicrophoneError.noInput }
        return Self(id: system, fallback: preferred != nil && preferred != system)
    }
}

/// Every timing value is seconds on the monotonic CoreMedia host clock.
public enum DictationClock {
    public static var now: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
}

struct AudioPacket {
    let start: Double
    let pcm: [Float]
    var end: Double { start + Double(pcm.count) / 16_000 }

    func clipped(from down: Double, through up: Double?) -> AudioPacket? {
        let first = Int(min(Double(pcm.count), max(0, ((down - start) * 16_000).rounded(.up))))
        let last = up.map { Int(min(Double(pcm.count), max(0, (($0 - start) * 16_000).rounded(.down)))) } ?? pcm.count
        guard first < last else { return nil }
        if first == 0 && last == pcm.count { return self }
        return AudioPacket(start: start + Double(first) / 16_000, pcm: Array(pcm[first..<last]))
    }

    var rms: Float { sqrt(pcm.reduce(Float(0)) { $0 + $1 * $1 } / Float(max(1, pcm.count))) }
}

enum CaptureEvent { case input(Microphone, fallback: Bool), audio(AudioPacket), failure(Error), stopped }

protocol CaptureStream: AnyObject {
    func start(preferred: String?)
    func stop()
}

/// One instance per press. Configuration/start/stop serialize off the UI thread;
/// stopRunning precedes the delegate-queue barrier which seals the sample count.
final class MicrophoneStream: NSObject, CaptureStream, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let control = DispatchQueue(label: "FlyingParrot.capture.control")
    private let samples = DispatchQueue(label: "FlyingParrot.capture.samples")
    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let receive: @MainActor (CaptureEvent) -> Void
    private var observers = [NSObjectProtocol]()
    private let lock = NSLock()
    private var pendingFrames = 0
    private var failed = false
    private var stopping = false
    private var isStopping: Bool { lock.lock(); defer { lock.unlock() }; return stopping }

    init(receive: @escaping @MainActor (CaptureEvent) -> Void) { self.receive = receive }
    private func send(_ event: CaptureEvent) {
        lock.lock()
        switch event {
        case .failure:
            guard !failed else { lock.unlock(); return }; failed = true
        case .audio(let packet):
            guard !failed else { lock.unlock(); return }
            if pendingFrames + packet.pcm.count > 32_000 {
                lock.unlock(); send(.failure(RecognitionError.audioBacklog)); return
            }
            pendingFrames += packet.pcm.count
        default: break
        }
        lock.unlock()
        DispatchQueue.main.async {
            if case .audio(let packet) = event {
                self.lock.lock(); self.pendingFrames -= packet.pcm.count; self.lock.unlock()
            }
            self.receive(event)
        }
    }

    func start(preferred: String?) {
        control.async { [self] in
            do {
                guard !self.isStopping else { return }
                guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw MicrophoneError.permission }
                let devices = Microphone.devices, system = AVCaptureDevice.default(for: .audio)
                let choice = try InputSelection.resolve(preferred: preferred, available: devices.map(\.uniqueID), system: system?.uniqueID)
                guard var device = devices.first(where: { $0.uniqueID == choice.id }) ?? system else { throw MicrophoneError.noInput }
                var fallback = choice.fallback
                do { try self.attach(device) }
                catch {
                    guard preferred != nil, let system, system.uniqueID != device.uniqueID else { throw error }
                    device = system; fallback = true; try self.attach(system)
                }
                self.output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000,
                    AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                    AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
                self.output.setSampleBufferDelegate(self, queue: self.samples)
                guard self.session.canAddOutput(self.output) else { throw MicrophoneError.unavailable }
                self.session.addOutput(self.output)
                let center = NotificationCenter.default
                for (name, object) in [(AVCaptureSession.runtimeErrorNotification, self.session as AnyObject),
                                       (AVCaptureSession.wasInterruptedNotification, self.session as AnyObject),
                                       (AVCaptureDevice.wasDisconnectedNotification, device as AnyObject)] {
                    self.observers.append(center.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
                        self?.send(.failure(MicrophoneError.interrupted))
                    })
                }
                guard !self.isStopping else { return }
                self.send(.input(Microphone(id: device.uniqueID, name: device.localizedName), fallback: fallback))
                self.session.startRunning()
                guard self.session.isRunning else { throw MicrophoneError.unavailable }
            } catch { self.send(.failure(error)) }
        }
    }

    private func attach(_ device: AVCaptureDevice) throws {
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw MicrophoneError.unavailable }
        session.addInput(input)
    }

    func stop() {
        lock.lock()
        if stopping { lock.unlock(); return }
        stopping = true; lock.unlock()
        control.async {
            self.observers.forEach(NotificationCenter.default.removeObserver); self.observers.removeAll()
            if self.session.isRunning { self.session.stopRunning() }
            self.output.setSampleBufferDelegate(nil, queue: nil)
            self.samples.async { self.send(.stopped) }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let format = sampleBuffer.formatDescription, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              asbd.mFormatID == kAudioFormatLinearPCM, asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              asbd.mFormatFlags & kAudioFormatFlagIsBigEndian == 0, asbd.mBytesPerFrame == 4,
              asbd.mChannelsPerFrame == 1, asbd.mSampleRate == 16_000,
              let block = sampleBuffer.dataBuffer, let clock = session.synchronizationClock else {
            send(.failure(MicrophoneError.invalidPCM)); return
        }
        let start = CMSyncConvertTime(sampleBuffer.presentationTimeStamp, from: clock, to: CMClockGetHostTimeClock()).seconds
        let count = sampleBuffer.numSamples
        guard start.isFinite, count > 0, count <= 16_000, block.dataLength == count * 4 else {
            send(.failure(MicrophoneError.invalidPCM)); return
        }
        var pcm = [Float](repeating: 0, count: count)
        let status = pcm.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * 4, destination: $0.baseAddress!) }
        guard status == kCMBlockBufferNoErr, pcm.allSatisfy(\.isFinite) else { send(.failure(MicrophoneError.invalidPCM)); return }
        send(.audio(AudioPacket(start: start, pcm: pcm)))
    }
}
