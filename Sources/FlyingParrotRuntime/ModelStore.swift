import CryptoKit
import Foundation

struct ModelManifest: Sendable {
    let url: URL
    let bytes: Int64
    let sha256: String

    static let smallQ5_1 = Self(url: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small-q5_1.bin")!,
                           bytes: 190_085_487, sha256: "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb")

    static let gemmaE2B = Self(url: URL(string: "https://huggingface.co/ggml-org/gemma-4-E2B-it-GGUF/resolve/2a8538c2e2d4687953a86c422c7c623cfd022880/gemma-4-E2B-it-Q4_0.gguf")!,
                               bytes: 2_841_481_184, sha256: "8e30dff3ac4c8434c49a7036fa15564bdbb6044e42bf04550bf1a096ad7e6a52")

    func verifies(_ url: URL) throws -> Bool {
        guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == Int(bytes) else { return false }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let data = try file.read(upToCount: 1 << 20), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == sha256
    }
}

public enum ModelProgress: Equatable, Sendable {
    case checking, downloading(received: Int64, total: Int64), verifying, ready
}

public enum ModelInstallError: Error, Equatable { case busy, insufficientSpace, invalidResponse, integrity }

typealias ProgressHandler = @Sendable (ModelProgress) -> Void
typealias ModelDownload = @Sendable (ModelManifest, URL, @escaping ProgressHandler) async throws -> Void

private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let manifest: ModelManifest
    let report: ProgressHandler
    let stage: URL
    init(_ manifest: ModelManifest, stage: URL, report: @escaping ProgressHandler) {
        self.manifest = manifest; self.stage = stage; self.report = report
    }
    private let lock = NSLock()
    private var cancelled = false
    private var task: URLSessionDownloadTask?
    private var completion: CheckedContinuation<Void, Error>?
    private var result: Result<Void, Error>?

    func run(configuration: URLSessionConfiguration) async throws {
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
                let task = session.downloadTask(with: manifest.url)
                completion = continuation
                lock.lock(); self.task = task; let cancel = cancelled; lock.unlock()
                if cancel { task.cancel() } else { task.resume() }
            }
        }, onCancel: { self.cancel() })
    }
    private func cancel() {
        lock.lock(); cancelled = true; let task = task; lock.unlock(); task?.cancel()
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard result == nil else { return }
        result = Result {
            guard let http = downloadTask.response as? HTTPURLResponse, http.statusCode == 200,
                  http.url?.scheme == "https" else { throw ModelInstallError.invalidResponse }
            try FileManager.default.moveItem(at: location, to: stage)
        }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        lock.lock(); self.task = nil; lock.unlock()
        if case let .failure(failure) = result {
            completion?.resume(throwing: failure)
        } else if let error {
            completion?.resume(throwing: error)
        } else { completion?.resume(with: result ?? .failure(ModelInstallError.invalidResponse)) }
        completion = nil
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten <= manifest.bytes else {
            result = .failure(ModelInstallError.integrity); downloadTask.cancel(); return
        }
        report(.downloading(received: totalBytesWritten, total: manifest.bytes))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme == "https" ? request : nil)
    }
}

/// One instance per model directory. Only the public model request uses networking.
public actor ModelStore {
    private let directory: URL
    private let manifest: ModelManifest
    private let download: ModelDownload
    private var busy = false

    public enum Model: Sendable { case whisper, gemma }
    public init(directory: URL? = nil, model: Model = .whisper) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FlyingParrot/Models", isDirectory: true)
        manifest = model == .whisper ? .smallQ5_1 : .gemmaE2B
        download = { try await Self.fetch($0, to: $1, progress: $2) }
    }

    static func fetch(_ manifest: ModelManifest, to stage: URL, progress: @escaping ProgressHandler,
                      configuration: URLSessionConfiguration = .ephemeral) async throws {
        try await DownloadProgress(manifest, stage: stage, report: progress).run(configuration: configuration)
    }

    init(directory: URL, manifest: ModelManifest, download: @escaping ModelDownload) {
        self.directory = directory; self.manifest = manifest; self.download = download
    }

    public func ensureReady(progress: @escaping @Sendable (ModelProgress) -> Void) async throws -> URL {
        guard !busy else { throw ModelInstallError.busy }
        busy = true
        defer { busy = false }
        try Task.checkCancellation()
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let final = directory.appendingPathComponent(manifest.url.lastPathComponent)
        let stage = final.appendingPathExtension("installing")
        if fm.fileExists(atPath: stage.path) { try fm.removeItem(at: stage) }
        progress(.checking)
        if fm.fileExists(atPath: final.path), try manifest.verifies(final) { progress(.ready); return final }
        let space = try directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        if let space, Int64(space) < manifest.bytes * 2 + 16_777_216 { throw ModelInstallError.insufficientSpace }
        progress(.downloading(received: 0, total: manifest.bytes))
        defer { try? fm.removeItem(at: stage) }
        do { try await download(manifest, stage, progress) }
        catch { try Task.checkCancellation(); throw error }
        try Task.checkCancellation()
        progress(.verifying)
        guard try manifest.verifies(stage) else { throw ModelInstallError.integrity }
        try Task.checkCancellation()
        // Same-volume rename atomically replaces even a corrupt previous installation.
        guard rename(stage.path, final.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        progress(.ready)
        return final
    }
}
