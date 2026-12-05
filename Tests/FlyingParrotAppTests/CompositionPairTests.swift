import XCTest
import ParrotComposition

final class CompositionPairTests: XCTestCase {
    func testPinRequiresIntactHostAndMatchingNestedHelper() throws {
        let fm = FileManager.default, tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: false); defer { try? fm.removeItem(at: tmp) }
        let host = tmp.appendingPathComponent("Host.app"), nested = host.appendingPathComponent("Contents/Helpers/ParrotInput.app")
        func signFixture(_ app: URL, id: String) throws {
            let contents = app.appendingPathComponent("Contents"), macOS = contents.appendingPathComponent("MacOS")
            try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
            try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: macOS.appendingPathComponent("Fixture"))
            try PropertyListSerialization.data(fromPropertyList: ["CFBundlePackageType":"APPL", "CFBundleIdentifier": id, "CFBundleExecutable":"Fixture", "CFBundleVersion":"1"], format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
            let task = Process(); task.executableURL = URL(fileURLWithPath: "/usr/bin/codesign"); task.arguments = ["--force", "--timestamp=none", "--sign", "-", app.path]; try task.run(); task.waitUntilExit(); XCTAssertEqual(task.terminationStatus, 0)
        }
        try signFixture(nested, id: CompositionLink.sourceID); try signFixture(host, id: "org.flyingparrot.app")
        let helper = tmp.appendingPathComponent("ParrotInput.app"), pairing = tmp.appendingPathComponent("pairing")
        try fm.copyItem(at: nested, to: helper); try CompositionLink.pair(host: host, directory: pairing)
        XCTAssertEqual(try CompositionLink.pairedHostHash(helper: helper, directory: pairing), try CompositionLink.signingHash(of: host))
        XCTAssertThrowsError(try CompositionLink.pairedHostHash(helper: host, directory: pairing))
        try Data("unsigned".utf8).write(to: host.appendingPathComponent("Contents/unsealed"))
        XCTAssertThrowsError(try CompositionLink.pairedHostHash(helper: helper, directory: pairing))
    }
}
