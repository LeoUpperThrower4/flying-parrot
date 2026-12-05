import Foundation

/// Delivery schedules the write synchronously; normal termination waits for this queue.
@MainActor public final class PendingHistoryWrites {
    public init() {}
    private var last: Task<Void, Never>?
    private var generation = 0
    public var isEmpty: Bool { last == nil }
    public func enqueue(_ write: @escaping @MainActor () async -> Void) {
        generation += 1
        let previous = last, id = generation
        last = Task {
            await previous?.value
            await write()
            if id == generation { last = nil }
        }
    }
    public func drain() async { while let last { await last.value } }
}
