import KubeKit
import Testing
@testable import Cluvia

struct LogInboxTests {
    /// Line `sequence` of pod `source`, interleaved the way several pods' lines arrive.
    static func entry(_ source: Int, _ sequence: Int) -> LogEntry {
        LogEntry(LogLine(timestamp: nil, text: "\(sequence)"), source: source)
    }

    @Test func overflowSkipsTheOldestAndKeepsEachPodInOrder() {
        var inbox = LogInbox(capacity: 100)
        var next = [0, 0, 0]
        // Uneven interleaving: pod 0 is the busiest.
        for step in 0..<250 {
            let source = [0, 0, 1, 0, 2][step % 5]
            inbox.append(Self.entry(source, next[source]))
            next[source] += 1
        }
        #expect(inbox.entries.count <= 100)
        #expect(inbox.entries.count + inbox.skipped == 250)
        for source in 0..<3 {
            let kept = inbox.entries.filter { $0.source == source }.map { Int($0.line.text)! }
            // A suffix of what the pod sent: newest line last, nothing missing in between.
            #expect(kept == Array((next[source] - kept.count)..<next[source]))
        }

        let taken = inbox.take()
        #expect(taken.skipped == 250 - taken.entries.count)
        #expect(inbox.entries.isEmpty && inbox.skipped == 0)
    }

    @Test func belowCapacityNothingIsSkipped() {
        var inbox = LogInbox(capacity: 100)
        inbox.append(contentsOf: (0..<100).map { Self.entry(0, $0) })
        let taken = inbox.take()
        #expect(taken.entries.count == 100 && taken.skipped == 0)
    }

    @Test func bufferReportsNewLinesItDroppedStraightAway() {
        var buffer = LogBuffer(capacity: 100)
        #expect(buffer.append((0..<50).map { Self.entry(0, $0) }) == 0)
        // 170 lines trim to 90: the 50 shown before and the 30 oldest new ones go.
        #expect(buffer.append((50..<170).map { Self.entry(0, $0) }) == 30)
        #expect(buffer.entries.count == 90)
        #expect(buffer.entries.first?.line.text == "80")
        #expect(buffer.dropped == 80)
    }
}
