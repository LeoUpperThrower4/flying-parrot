import Foundation

/// AX delivery to one pinned field. The text write is never retried, even if a readback fails.
struct PlainInsertion {
    let validateBeforeWrite: () throws -> Void
    let validateField: () throws -> Void
    let selection: () -> NSRange?
    let characterCount: () -> Int?
    let text: (NSRange) -> String?
    let insert: (String) -> Bool
    let moveCaret: (NSRange) -> Bool

    /// Some browser AX trees publish the new selection a few milliseconds after a successful setter.
    /// Poll only reads, only while the selection is one of the expected transitional states.
    func awaitSelection(_ expected: NSRange, from previous: Set<NSRange>, until deadline: TimeInterval) throws {
        while ProcessInfo.processInfo.systemUptime < deadline {
            try validateField()
            guard let current = selection(), current != expected, previous.contains(current) else { return }
            Thread.sleep(forTimeInterval: 0.004)
        }
    }

    func deliver(_ string: String, replacing original: NSRange, previousSelection: String?, allowRepair: Bool,
                 waitForAX: Bool = false) throws {
        let size = string.utf16.count
        guard original.location >= 0, original.length >= 0,
              original.location < NSNotFound - max(size, original.length) else { throw AppIssue.delivery }
        let slice = NSRange(location: original.location, length: size)
        let end = NSRange(location: NSMaxRange(slice), length: 0)
        let start = NSRange(location: original.location, length: 0)
        let verifyingDeletion = waitForAX && size == 0 && original.length > 0
        let before = (allowRepair || verifyingDeletion) ? characterCount() : nil
        if verifyingDeletion, before == nil { throw AppIssue.readback }
        try validateBeforeWrite()
        guard insert(string) else { throw AppIssue.writeRefused }
        if waitForAX { try awaitSelection(end, from: Set([original, start]), until: ProcessInfo.processInfo.systemUptime + 0.08) }
        try validateField()
        let matches = text(slice).map { $0.utf16.elementsEqual(string.utf16) }
        let current = selection()
        if verifyingDeletion, let before {
            guard before >= NSMaxRange(original), characterCount() == before - original.length else { throw AppIssue.readback }
        }
        // Keep the ordinary synchronous AX acknowledgment for fields without a slice API.
        if current == end, matches != false { return }

        // Only a caret stuck at the insertion site can be repaired. A matching slice alone
        // might already have been present before an ignored write: require evidence of change.
        guard current == start, start != end, matches == true,
              let before, before >= NSMaxRange(original), let after = characterCount(), after >= NSMaxRange(slice),
              before - original.length == after - size,
              before != after || previousSelection.map({ !$0.utf16.elementsEqual(string.utf16) }) == true
        else { throw AppIssue.readback }
        try validateField()
        guard selection() == start, moveCaret(end) else { throw AppIssue.caret }
        try validateField()
        guard selection() == end else { throw AppIssue.caret }
    }
}
