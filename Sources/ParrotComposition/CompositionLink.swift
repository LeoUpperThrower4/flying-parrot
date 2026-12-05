import Foundation
import Security

public enum CompositionLink {
    public static let sourceID = "org.flyingparrot.inputmethod.Parrot"
    public static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("FlyingParrot/Composition", isDirectory: true)
    public static let endpoint = FileManager.default.temporaryDirectory.appendingPathComponent("org.flyingparrot.composition.sock")
    private static let pairingName = "input-pair.json"
    private struct Pair: Codable { let bookmark: Data; let hash: Data }
    public static func pair(host: URL, directory: URL = support) throws {
        let pin = Pair(bookmark: try host.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil),
                       hash: try signingHash(of: host, identifier: "org.flyingparrot.app"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(pin).write(to: directory.appendingPathComponent(pairingName), options: .atomic)
    }
    public static func pairedHostHash(helper: URL, directory: URL = support) throws -> Data {
        let pin = try JSONDecoder().decode(Pair.self, from: Data(contentsOf: directory.appendingPathComponent(pairingName))); var stale = false
        let host = try URL(resolvingBookmarkData: pin.bookmark, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale, try signingHash(of: host, identifier: "org.flyingparrot.app") == pin.hash,
              try signingHash(of: helper, identifier: sourceID) == signingHash(of: host.appendingPathComponent("Contents/Helpers/ParrotInput.app"), identifier: sourceID) else { throw POSIXError(.EACCES) }
        return pin.hash
    }
    public static var component: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ParrotInput.app") }

    public static func signingHash(of url: URL, identifier: String? = nil) throws -> Data {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode), nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              identifier == nil || (info as NSDictionary?)?[kSecCodeInfoIdentifier] as? String == identifier,
              let hash = (info as NSDictionary?)?[kSecCodeInfoUnique] as? Data, hash.count == 20 else {
            throw CocoaError(.executableLoad)
        }
        return hash
    }
    public static func requirement(_ hash: Data) throws -> String {
        guard hash.count == 20 else { throw CocoaError(.fileReadCorruptFile) }
        return "cdhash H\"" + hash.map { String(format: "%02x", $0) }.joined() + "\""
    }
}

public enum CompositionRequest: Codable {
    case status
    case begin(pid: Int32, caret: Int)
    case change(confirmed: String, marked: String, final: Bool, deadline: Double)
    case abandon
}

public enum CompositionReply: UInt8 { case rejected, accepted, firstMarkIgnored }

/// Local stream only. The kernel supplies the peer audit token; never trust a PID in a packet as identity.
public final class CompositionSocket {
    private let fd: Int32
    private init(_ fd: Int32) throws {
        guard fd >= 0 else { throw POSIXError(.ENOTCONN) }; self.fd = fd
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one)))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var timeout = timeval(tv_sec: 0, tv_usec: 350_000)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
    }
    deinit { Darwin.close(fd) }
    private static func open(_ server: Bool, at endpoint: URL) throws -> CompositionSocket {
        let socket = try CompositionSocket(Darwin.socket(AF_UNIX, SOCK_STREAM, 0))
        var name = sockaddr_un(); name.sun_family = sa_family_t(AF_UNIX)
        let path = endpoint.path.utf8CString
        guard path.count <= MemoryLayout.size(ofValue: name.sun_path) else { throw POSIXError(.ENAMETOOLONG) }
        withUnsafeMutableBytes(of: &name.sun_path) { $0.copyBytes(from: path.map { UInt8(bitPattern: $0) }) }
        name.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        if server {
            var existing = stat()
            if lstat(endpoint.path, &existing) == 0 {
                guard existing.st_mode & S_IFMT == S_IFSOCK, existing.st_uid == getuid(), unlink(endpoint.path) == 0 else { throw POSIXError(.EEXIST) }
            }
        }
        let result = withUnsafePointer(to: &name) { address in
            address.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                server ? bind(socket.fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) : connect(socket.fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else { throw POSIXError(.ENOTCONN) }; return socket
    }
    private func authenticate(_ hash: Data) throws {
        var token = audit_token_t(); var size = socklen_t(MemoryLayout.size(ofValue: token))
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0,
              size == MemoryLayout.size(ofValue: token), token.val.1 == getuid() else { throw POSIXError(.EACCES) }
        let attributes = [kSecGuestAttributeAudit as String: withUnsafeBytes(of: token) { Data($0) }] as CFDictionary
        var code: SecCode?, req: SecRequirement?
        let expression = try CompositionLink.requirement(hash)
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(expression as CFString, [], &req) == errSecSuccess, let req,
              SecCodeCheckValidity(code, [], req) == errSecSuccess else { throw POSIXError(.EACCES) }
    }
    public static func client(helperHash: Data, at endpoint: URL = CompositionLink.endpoint) throws -> CompositionSocket {
        let socket = try open(false, at: endpoint); try socket.authenticate(helperHash)
        var timeout = timeval(tv_sec: 0, tv_usec: 350_000)
        setsockopt(socket.fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
        return socket
    }
    public static func listener(at endpoint: URL = CompositionLink.endpoint) throws -> CompositionSocket {
        let socket = try open(true, at: endpoint); guard listen(socket.fd, 2) == 0 else { throw POSIXError(.ENOTCONN) }; return socket
    }
    public func accept(hostHash: @autoclosure () throws -> Data) throws -> CompositionSocket {
        let peer = try CompositionSocket(Darwin.accept(fd, nil, nil)); try peer.authenticate(hostHash()); return peer
    }
    private func read(_ n: Int) throws -> Data {
        var buffer = Data(count: n)
        try buffer.withUnsafeMutableBytes { bytes in
            var done = 0
            while done < n {
                let count = recv(fd, bytes.baseAddress!.advanced(by: done), n - done, 0)
                guard count > 0 else { throw POSIXError(.ECONNRESET) }; done += count
            }
        }; return buffer
    }
    private func write(_ buffer: Data) throws {
        try buffer.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                let count = send(fd, bytes.baseAddress!.advanced(by: done), bytes.count - done, 0)
                guard count > 0 else { throw POSIXError(.EPIPE) }; done += count
            }
        }
    }
    public func request(_ command: CompositionRequest) throws -> CompositionReply {
        let data = try JSONEncoder().encode(command); guard data.count <= 1_048_576 else { throw POSIXError(.EMSGSIZE) }
        try write(withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) } + data)
        guard let byte = try read(1).first, let reply = CompositionReply(rawValue: byte) else { throw POSIXError(.EPROTO) }
        return reply
    }
    public func receive() throws -> CompositionRequest {
        let size = try read(4).reduce(0) { $0 << 8 | Int($1) }
        guard (1...1_048_576).contains(size) else { throw POSIXError(.EMSGSIZE) }
        return try JSONDecoder().decode(CompositionRequest.self, from: read(size))
    }
    public func acknowledge(_ reply: CompositionReply) throws { try write(Data([reply.rawValue])) }
}
