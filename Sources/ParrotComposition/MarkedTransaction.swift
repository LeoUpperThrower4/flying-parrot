import Foundation

/// Positions are UTF-16 ranges in a single pinned input client, not Swift character offsets.
public protocol MarkedClient: AnyObject {
    var length: Int { get }
    var selection: NSRange { get }
    var marked: NSRange { get }
    func text(in range: NSRange) -> String?
    func commit(_ text: String, replacing range: NSRange)
    func compose(_ text: String, replacing range: NSRange)
}

public final class MarkedTransaction {
    private let client: MarkedClient
    private var anchor: Int
    private var tail = ""
    public init?(client: MarkedClient, caret: Int) {
        guard caret >= 0, caret < NSNotFound, client.selection == NSRange(location: caret, length: 0),
              client.marked.length == 0 else { return nil }
        self.client = client; anchor = caret
    }
    private var range: NSRange { NSRange(location: anchor, length: tail.utf16.count) }
    private var ownsRange: Bool {
        if tail.isEmpty { return client.marked.length == 0 }
        return client.marked == range && client.text(in: range) == tail
    }
    private var touched = false
    @discardableResult public func abandon() -> Bool {
        guard !tail.isEmpty else { return true }
        guard ownsRange else { return false }
        let before = client.length, removed = range.length
        client.commit("", replacing: range)
        guard before >= removed, client.length == before - removed, client.marked.length == 0,
              client.selection == NSRange(location: anchor, length: 0) else { return false }
        tail = ""; return true
    }
    // Only a provably unchanged first attempt permits switching delivery modes.
    // Bound this transient snapshot; an unreadable/large client fails closed.
    private func snapshot() -> String? {
        let n = client.length
        guard (0...65_536).contains(n) else { return nil }
        if n == 0 { return "" }
        guard let text = client.text(in: .init(location: 0, length: n)), text.utf16.count == n else { return nil }
        return text
    }
    public func update(confirmed: String, marked: String, final: Bool) -> CompositionReply {
        guard ownsRange, client.selection == NSRange(location: NSMaxRange(range), length: 0) else { return .rejected }
        if !confirmed.isEmpty || final || marked.isEmpty {
            if !confirmed.isEmpty || !tail.isEmpty {
                touched = true
                client.commit(confirmed, replacing: range)
                let inserted = NSRange(location: anchor, length: confirmed.utf16.count)
                guard client.marked.length == 0,
                      client.selection == NSRange(location: NSMaxRange(inserted), length: 0),
                      confirmed.isEmpty || client.text(in: inserted) == confirmed else { return .rejected }
                anchor = NSMaxRange(inserted); tail = ""
            }
        }
        if !final && !marked.isEmpty {
            let before = touched ? nil : snapshot(); touched = true
            client.compose(marked, replacing: range)
            if let before, client.marked.length == 0, client.selection == NSRange(location: anchor, length: 0),
               let after = snapshot(), before.utf16.elementsEqual(after.utf16) { return .firstMarkIgnored }
            tail = marked
            return ownsRange && client.selection == NSRange(location: NSMaxRange(range), length: 0) ? .accepted : .rejected
        }
        return .accepted
    }
}
