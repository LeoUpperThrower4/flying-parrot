import Foundation

/// State for one pinned, initially empty caret. Offsets are document UTF-16 units.
/// Once acknowledged, a committed prefix is forgotten and can never be selected again.
final class LiveFieldWriting {
    private var anchor: Int
    private var tail = ""
    private var usable = true
    init(caret: Int) { anchor = caret }

    var caret: NSRange { NSRange(location: anchor + tail.utf16.count, length: 0) }

    func update(committing delta: String, tail next: String, using field: PlainInsertion, allowRepair: Bool) throws {
        guard usable else { throw AppIssue.delivery }
        // A failed/ambiguous write must not trigger a second write, even on cleanup.
        usable = false
        let desired = delta + next
        guard anchor >= 0, anchor < NSNotFound - max(tail.utf16.count, desired.utf16.count) else { throw AppIssue.delivery }
        let owned = NSRange(location: anchor, length: tail.utf16.count)
        func check(_ expected: NSRange) throws {
            try field.validateField()
            guard field.selection() == expected,
                  tail.isEmpty || field.text(owned)?.utf16.elementsEqual(tail.utf16) == true else { throw AppIssue.focus }
        }
        try check(caret)
        // Keep the exact common prefix, never splitting emoji or combining characters.
        var prefix = 0
        for (a, b) in zip(tail, desired) {
            guard String(a).utf16.elementsEqual(String(b).utf16) else { break }
            prefix += String(a).utf16.count
        }
        let change = NSRange(location: anchor + prefix, length: owned.length - prefix)
        let addition = (desired as NSString).substring(from: prefix)
        if change.length > 0 || !addition.isEmpty {
            if change.length > 0 {
                guard field.moveCaret(change) else { throw AppIssue.caret }
                try field.awaitSelection(change, from: [caret], until: ProcessInfo.processInfo.systemUptime + 0.08)
            }
            let writer = PlainInsertion(validateBeforeWrite: { try check(change) }, validateField: field.validateField,
                selection: field.selection, characterCount: field.characterCount, text: field.text,
                insert: field.insert, moveCaret: field.moveCaret)
            try writer.deliver(addition, replacing: change, previousSelection: (tail as NSString).substring(from: prefix), allowRepair: allowRepair, waitForAX: true)
            let written = NSRange(location: anchor, length: desired.utf16.count)
            guard desired.isEmpty || field.text(written)?.utf16.elementsEqual(desired.utf16) == true else { throw AppIssue.readback }
        }
        anchor += delta.utf16.count; tail = next; usable = true
    }
}
