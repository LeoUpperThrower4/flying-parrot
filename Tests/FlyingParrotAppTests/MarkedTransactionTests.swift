import AppKit
import XCTest
import ParrotComposition

/// An offscreen macOS text client, not a surrogate document or an external IMK session.
private final class Editor: MarkedClient {
    let view: NSTextView
    init() {
        _ = NSApplication.shared
        view = NSTextView(frame: NSRect(x: 0, y: 0, width: 460, height: 240))
        view.string = "🪶‹›"; view.setSelectedRange(.init(location: 3, length: 0))
    }
    var ignoreCompose = false, ignoreCommit = false, mutateWithoutMark = false
    var length: Int { view.string.utf16.count }
    var selection: NSRange { view.selectedRange() }
    var marked: NSRange { view.markedRange() }
    func text(in range: NSRange) -> String? { view.attributedSubstring(forProposedRange: range, actualRange: nil)?.string }
    func commit(_ text: String, replacing range: NSRange) { if ignoreCommit { return }; view.insertText(text, replacementRange: range) }
    func compose(_ text: String, replacing range: NSRange) { if ignoreCompose { return }; if mutateWithoutMark { view.insertText(text, replacementRange: range); view.setSelectedRange(range); return }; view.setMarkedText(text, selectedRange: .init(location: text.utf16.count, length: 0), replacementRange: range) }
}

final class MarkedTransactionTests: XCTestCase {
    func testNativeMarkAdvancesAndFinishesBetweenUnicodeNeighbors() throws {
        let client = Editor(), tx = try XCTUnwrap(MarkedTransaction(client: client, caret: 3))
        for partial in ["Vou", "Vou revisar", "Vou revisar o PR"] {
            XCTAssertEqual(tx.update(confirmed: "", marked: partial, final: false), .accepted); XCTAssertTrue(client.view.hasMarkedText())
        }
        XCTAssertEqual(tx.update(confirmed: "Vou revisar", marked: " o PR because", final: false), .accepted)
        XCTAssertEqual(client.marked, NSRange(location: 14, length: 13)); XCTAssertEqual(client.view.string, "🪶‹Vou revisar o PR because›")
        XCTAssertEqual(tx.update(confirmed: " o PR", marked: " because the tests", final: false), .accepted)
        XCTAssertEqual(tx.update(confirmed: " because the tests are failing", marked: "", final: true), .accepted)
        XCTAssertFalse(client.view.hasMarkedText()); XCTAssertEqual(client.view.string, "🪶‹Vou revisar o PR because the tests are failing›")
    }
    func testAbandonOnlyRemovesOwnedMarkedTail() throws {
        for prefix in ["", "já confirmado"] {
            let client = Editor(), tx = try XCTUnwrap(MarkedTransaction(client: client, caret: 3))
            XCTAssertEqual(tx.update(confirmed: prefix, marked: " provisório", final: false), .accepted); XCTAssertTrue(tx.abandon()); XCTAssertTrue(tx.abandon())
            XCTAssertFalse(client.view.hasMarkedText()); XCTAssertEqual(client.view.string, "🪶‹" + prefix + "›")
        }
    }
    func testFirstIgnoredMarkCanFallBackButAmbiguousMutationCannot() throws {
        for unchanged in [true, false] {
            let client = Editor(), tx = try XCTUnwrap(MarkedTransaction(client: client, caret: 3))
            client.ignoreCompose = unchanged; client.mutateWithoutMark = !unchanged
            XCTAssertEqual(tx.update(confirmed: "", marked: "prévia", final: false), unchanged ? .firstMarkIgnored : .rejected)
            if unchanged {
                XCTAssertEqual(client.view.string, "🪶‹›")
                XCTAssertEqual(tx.update(confirmed: "final", marked: "", final: true), .accepted)
                XCTAssertEqual(client.view.string, "🪶‹final›")
            }
        }
    }
    func testIgnoredAbandonIsNotAcknowledged() throws {
        let client = Editor(), tx = try XCTUnwrap(MarkedTransaction(client: client, caret: 3))
        XCTAssertEqual(tx.update(confirmed: "", marked: "cauda", final: false), .accepted)
        client.ignoreCommit = true; XCTAssertFalse(tx.abandon()); XCTAssertEqual(client.view.string, "🪶‹cauda›")
    }
    func testSelectionAndForeignCompositionAreNeverAdopted() {
        let client = Editor(); client.view.setSelectedRange(.init(location: 2, length: 1))
        XCTAssertNil(MarkedTransaction(client: client, caret: 2)); client.compose("outra", replacing: client.selection)
        XCTAssertNil(MarkedTransaction(client: client, caret: NSMaxRange(client.selection)))
    }
    func testLostMarkIsNotDeletedOrReplaced() throws {
        let client = Editor(), tx = try XCTUnwrap(MarkedTransaction(client: client, caret: 3))
        XCTAssertEqual(tx.update(confirmed: "", marked: "minha", final: false), .accepted); client.commit("outra", replacing: client.marked)
        XCTAssertEqual(tx.update(confirmed: "final", marked: "", final: true), .rejected); XCTAssertFalse(tx.abandon()); XCTAssertEqual(client.view.string, "🪶‹outra›")
    }
}
