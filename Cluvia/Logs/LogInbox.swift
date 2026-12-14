/// Lines received off the main actor and not yet handed to the view. Bounded like `LogBuffer`: when the view falls
/// so far behind that more lines wait than the buffer could hold, the oldest waiting lines are skipped in chunks.
/// Skipping a prefix of one arrival-ordered queue keeps every pod's remaining lines in order.
struct LogInbox {
    let capacity: Int
    private(set) var entries: [LogEntry] = []
    /// Lines skipped since the last `take()`.
    private(set) var skipped = 0

    init(capacity: Int = LogBuffer.defaultCapacity) {
        self.capacity = max(capacity, 10)
    }

    mutating func append(_ entry: LogEntry) {
        entries.append(entry)
        trim()
    }

    mutating func append(contentsOf newEntries: [LogEntry]) {
        entries.append(contentsOf: newEntries)
        trim()
    }

    /// The waiting lines and how many were skipped before them; the inbox is empty afterwards. The storage is
    /// released rather than kept, so a burst does not hold its peak allocation once the view has caught up.
    mutating func take() -> (entries: [LogEntry], skipped: Int) {
        defer {
            entries = []
            skipped = 0
        }
        return (entries, skipped)
    }

    mutating func removeAll() {
        entries = []
        skipped = 0
    }

    private mutating func trim() {
        guard entries.count > capacity else { return }
        // The buffer would keep only its newest 90% of a batch this size anyway.
        let excess = entries.count - capacity + capacity / 10
        entries.removeFirst(excess)
        skipped += excess
    }
}
