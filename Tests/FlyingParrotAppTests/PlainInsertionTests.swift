import XCTest
@testable import FlyingParrotApp

final class PlainInsertionTests: XCTestCase {
    private final class Field {
        var value = "Olá mundo", original = NSRange(location: 4, length: 0)
        lazy var selection = original
        var afterWrite: NSRange?, readable = true, ignoreWrite = false, ignoreMove = false
        var writes = 0, moves = 0, fieldChecks = 0, loseFocusAt: Int?

        func deliver(_ string: String, repair: Bool = true) throws {
            let previous = (value as NSString).substring(with: original)
            let delivery = PlainInsertion(validateBeforeWrite: {
                guard self.selection == self.original else { throw AppIssue.focus }
            }, validateField: {
                self.fieldChecks += 1
                if self.loseFocusAt == self.fieldChecks { throw AppIssue.focus }
            }, selection: { self.selection }, characterCount: { self.value.utf16.count }, text: { r in
                guard self.readable, NSMaxRange(r) <= self.value.utf16.count else { return nil }
                return (self.value as NSString).substring(with: r)
            }, insert: { s in
                self.writes += 1
                if !self.ignoreWrite { self.value = (self.value as NSString).replacingCharacters(in: self.original, with: s) }
                self.selection = self.afterWrite ?? NSRange(location: self.original.location, length: 0)
                return true
            }, moveCaret: { r in
                self.moves += 1; if !self.ignoreMove { self.selection = r }; return true
            })
            try delivery.deliver(string, replacing: original, previousSelection: previous, allowRepair: repair)
        }
    }

    func testRepairsStuckCaretAfterInsertionAndReplacementUsingUTF16() throws {
        for length in [0, 5] {
            let f = Field(); f.original.length = length
            try f.deliver("🪶ela") // five UTF-16 units, not four
            XCTAssertEqual(f.value, length == 0 ? "Olá 🪶elamundo" : "Olá 🪶ela")
            XCTAssertEqual(f.selection, NSRange(location: 9, length: 0)); XCTAssertEqual(f.moves, 1); XCTAssertEqual(f.writes, 1)
        }
    }
    func testNativeAdvanceDoesNotRequireRangeReadsOrMove() throws {
        let f = Field(); f.readable = false; f.afterWrite = .init(location: 9, length: 0)
        try f.deliver("belo "); XCTAssertEqual(f.moves, 0); XCTAssertEqual(f.writes, 1)
    }
    func testNoRepairWithoutEvidenceOrIfUserMoved() {
        for configure: (Field) -> Void in [ { $0.readable = false }, { $0.ignoreWrite = true },
            { $0.afterWrite = .init(location: 2, length: 0) }, { $0.afterWrite = .init(location: 4, length: 2) },
            { $0.loseFocusAt = 2 } ] {
            let f = Field(); configure(f)
            // The expected slice already exists even if the write was ignored.
            XCTAssertThrowsError(try f.deliver("mundo")); XCTAssertEqual(f.moves, 0); XCTAssertEqual(f.writes, 1)
        }
        let f = Field(); f.selection = NSRange(location: 0, length: 0)
        XCTAssertThrowsError(try f.deliver("mundo")); XCTAssertEqual(f.moves, 0); XCTAssertEqual(f.writes, 0)
    }
    func testAmbiguousClientAndUnacknowledgedMoveNeverRetry() {
        let terminal = Field(); terminal.original.location = 0
        XCTAssertThrowsError(try terminal.deliver("texto", repair: false)); XCTAssertEqual(terminal.moves, 0); XCTAssertEqual(terminal.writes, 1)
        let f = Field(); f.ignoreMove = true
        XCTAssertThrowsError(try f.deliver("texto")); XCTAssertEqual(f.moves, 1); XCTAssertEqual(f.writes, 1)
    }
}
