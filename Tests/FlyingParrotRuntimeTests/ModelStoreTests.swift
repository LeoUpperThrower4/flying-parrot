import XCTest
import CryptoKit
@testable import FlyingParrotRuntime

private final class Steps: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [ModelProgress] = []
    func add(_ step: ModelProgress) { lock.lock(); entries.append(step); lock.unlock() }
    var all: [ModelProgress] { lock.lock(); defer { lock.unlock() }; return entries }
}

/// Real URLSession download task / file / delegate, in-process HTTPS response, no network.
private final class ModelResponse: URLProtocol, @unchecked Sendable {
    static let chunk = Data(repeating: 0x5a, count: 32_768)
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "model.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    private var timer: Timer?
    private var remaining = 4
    override func startLoading() {
        let url = request.url!
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: url.path == "/missing" ? 404 : 200,
            httpVersion: "HTTP/1.1", headerFields: ["Content-Length": String(Self.chunk.count * 4)])!, cacheStoragePolicy: .notAllowed)
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.client?.urlProtocol(self, didLoad: Self.chunk)
            self.remaining -= 1
            if self.remaining == 0 { timer.invalidate(); self.client?.urlProtocolDidFinishLoading(self) }
        }
    }
    override func stopLoading() { timer?.invalidate() }
}

final class ModelStoreTests: XCTestCase {
    private var directory: URL!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }
    private func manifest(_ data: Data, path: String = "fixture.bin") -> ModelManifest {
        ModelManifest(url: URL(string: "https://model.invalid/\(path)")!, bytes: Int64(data.count),
                      sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }

    func testVerifiedDownloadDelegateProgressAndOfflineReopen() async throws {
        let payload = (0..<4).reduce(into: Data()) { acc, _ in acc += ModelResponse.chunk }
        let manifest = manifest(payload)
        let steps = Steps()
        let store = ModelStore(directory: directory, manifest: manifest) { m, stage, report in
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [ModelResponse.self]
            return try await ModelStore.fetch(m, to: stage, progress: report, configuration: config)
        }
        let final = try await store.ensureReady { steps.add($0) }
        XCTAssertEqual(try Data(contentsOf: final), payload)
        XCTAssertEqual(steps.all.first, .checking)
        XCTAssertTrue(steps.all.contains(.downloading(received: manifest.bytes, total: manifest.bytes)))
        XCTAssertTrue(steps.all.contains { step in
            if case let .downloading(n, total) = step { return n > 0 && n < total }; return false
        }, "no intermediate byte progress: \(steps.all)")
        XCTAssertEqual(Array(steps.all.suffix(2)), [.verifying, .ready])
        let offline = ModelStore(directory: directory, manifest: manifest) { _, _, _ in XCTFail("network touched"); throw URLError(.notConnectedToInternet) }
        let reopened = try await offline.ensureReady { _ in }; XCTAssertEqual(final, reopened)
    }

    func testDigestFailureNotPromotedAndRetryReplacesCorruptInstall() async throws {
        let good = Data("yes".utf8), bad = Data("bad".utf8), m = manifest(good)
        let final = directory.appendingPathComponent("fixture.bin")
        try bad.write(to: final)
        let temp = directory.appendingPathComponent("response")
        let store = ModelStore(directory: directory, manifest: m) { _, stage, _ in try FileManager.default.moveItem(at: temp, to: stage) }
        try bad.write(to: temp)
        do { _ = try await store.ensureReady { _ in }; XCTFail() } catch { XCTAssertEqual(error as? ModelInstallError, .integrity) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["fixture.bin"])
        XCTAssertEqual(try Data(contentsOf: final), bad)
        try good.write(to: temp)
        _ = try await store.ensureReady { _ in }
        XCTAssertEqual(try Data(contentsOf: final), good)
    }

    func testCancelInterruptedInstallAndRetry() async throws {
        let payload = Data("abc".utf8), m = manifest(payload)
        let stale = directory.appendingPathComponent("fixture.bin.installing")
        try payload.write(to: stale)
        let started = expectation(description: "download started")
        let store = ModelStore(directory: directory, manifest: m) { _, _, _ in
            started.fulfill(); try await Task.sleep(nanoseconds: 10_000_000_000); throw URLError(.timedOut)
        }
        let task = Task { try await store.ensureReady { _ in } }
        await fulfillment(of: [started], timeout: 3)
        do { _ = try await store.ensureReady { _ in }; XCTFail() } catch { XCTAssertEqual(error as? ModelInstallError, .busy) }
        task.cancel()
        do { _ = try await task.value; XCTFail() } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
        let retry = ModelStore(directory: directory, manifest: m) { _, stage, _ in try payload.write(to: stage) }
        let final = try await retry.ensureReady { _ in }; XCTAssertEqual(try Data(contentsOf: final), payload)
    }

    func testCancellationDuringRealTransferDoesNotLeavePartialModel() async throws {
        let m = manifest(Data(repeating: 0, count: 131072))
        let store = ModelStore(directory: directory, manifest: m) { m, stage, report in
            let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [ModelResponse.self]
            try await ModelStore.fetch(m, to: stage, progress: report, configuration: config)
        }
        let bytes = expectation(description: "progress before cancellation"); bytes.assertForOverFulfill = false
        let task = Task {
            try await store.ensureReady { progress in
                if case let .downloading(n, total) = progress, n > 0, n < total { bytes.fulfill() }
            }
        }
        await fulfillment(of: [bytes], timeout: 4)
        task.cancel()
        do { _ = try await task.value; XCTFail() } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testHTTPErrorNotAModel() async throws {
        let m = manifest(Data(repeating: 0, count: 131072), path: "missing")
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [ModelResponse.self]
        do { try await ModelStore.fetch(m, to: directory.appendingPathComponent("response"), progress: { _ in }, configuration: config); XCTFail() }
        catch { XCTAssertEqual(error as? ModelInstallError, .invalidResponse) }
    }
}
