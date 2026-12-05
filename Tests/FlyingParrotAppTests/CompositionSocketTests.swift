import XCTest
import Security
import ParrotComposition

final class CompositionSocketTests: XCTestCase {
    func testAuthenticatedRoundTripAndWrongPeerRejection() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fp-" + UUID().uuidString.prefix(8))
        let server = try CompositionSocket.listener(at: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var code: SecCode?, info: CFDictionary?
        XCTAssertEqual(SecCodeCopySelf([], &code), errSecSuccess)
        var exec: SecStaticCode?
        XCTAssertEqual(SecCodeCopyStaticCode(try XCTUnwrap(code), [], &exec), errSecSuccess)
        XCTAssertEqual(SecCodeCopySigningInformation(try XCTUnwrap(exec), SecCSFlags(rawValue: kSecCSSigningInformation), &info), errSecSuccess)
        let hash = try XCTUnwrap((info as NSDictionary?)?[kSecCodeInfoUnique] as? Data)
        XCTAssertThrowsError(try CompositionSocket.client(helperHash: Data(repeating: 0, count: 20), at: url))
        XCTAssertThrowsError(try server.accept(hostHash: Data(repeating: 0, count: 20)))
        let done = expectation(description: "peer processed message")
        DispatchQueue.global().async {
            defer { done.fulfill() }
            do { let peer = try server.accept(hostHash: hash); switch try peer.receive() {
                case .begin(let pid, let caret): try peer.acknowledge(pid == getpid() && caret == 3 ? .accepted : .rejected)
                default: XCTFail("wrong request"); try peer.acknowledge(.rejected)
            } } catch { XCTFail("Peer: \(error)") }
        }
        let client = try CompositionSocket.client(helperHash: hash, at: url)
        XCTAssertEqual(try client.request(.begin(pid: getpid(), caret: 3)), .accepted); wait(for: [done], timeout: 3)
    }
}
