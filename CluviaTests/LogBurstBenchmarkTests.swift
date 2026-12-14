import AppKit
import Darwin
import Foundation
import KubeKit
import SwiftUI
import Testing
@testable import Cluvia

/// Ten pods of a workload stream into one log tab shown in a window: a burst at a fixed rate, then silence, then
/// the tab closes; three times. Records lines waiting for the view, memory, and how long work queued on the main
/// thread waits (which is how long a click or keystroke would wait). Opt-in, like the filter benchmark:
///
///     TEST_RUNNER_CLUVIA_BENCH=1 xcodebuild test -scheme Cluvia -configuration Release ENABLE_TESTABILITY=YES \
///       ENABLE_HARDENED_RUNTIME=NO OTHER_CODE_SIGN_FLAGS= -only-testing:CluviaTests/LogBurstBenchmarkTests
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CLUVIA_BENCH"] != nil, "set CLUVIA_BENCH=1 to run benchmarks"))
struct LogBurstBenchmarkTests {
    static let sources = 10
    /// Per pod. Ten pods for five seconds send 150,000 lines, more than the 100,000 a tab keeps.
    nonisolated static let linesPerSecond = 3_000
    nonisolated static let burst = Duration.seconds(5)
    static let idle = Duration.seconds(5)
    static let cycles = 3
    nonisolated static let tick = Duration.milliseconds(10)
    nonisolated static var linesPerPod: Int { linesPerSecond * Int(burst.components.seconds) }

    /// Budgets from the baseline on an Apple M3, with headroom: main-thread wait p95 26–28 ms and longest 99–152 ms,
    /// at most 7,800 lines waiting, at most 6.4 MB left after a close. The longest wait catches a single stall that
    /// p95 hides.
    static let mainThreadWaitP95 = Duration.milliseconds(100)
    static let mainThreadWaitMax = Duration.milliseconds(250)
    static let pendingLinesPeak = 20_000
    static let heapLeftAfterClose = 16 * 1_048_576

    nonisolated static func line(_ source: Int, _ sequence: Int) -> LogLine {
        let level = sequence % 50 == 0 ? "ERROR" : sequence % 10 == 0 ? "WARN" : "INFO"
        return LogLine(timestamp: "2026-12-14T02:00:00.000000000Z",
                       text: "\(sequence) \(level) request handled {\"pod\":\"web-\(source)\",\"path\":\"/api/v1/orders\","
                           + "\"status\":200,\"duration_ms\":\(sequence % 97),\"trace\":\"\(String(sequence * 2_654_435_761, radix: 36))\"}")
    }

    /// One pod: `linesPerSecond` on a fixed schedule for `burst`, then open and quiet until the tab closes.
    nonisolated static func stream(source: Int) -> AsyncThrowingStream<LogEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task.detached {
                let clock = ContinuousClock()
                let start = clock.now
                let perTick = linesPerSecond / 100
                var sequence = 0
                var deadline = start
                while sequence < linesPerPod, !Task.isCancelled {
                    for _ in 0..<perTick { continuation.yield(.line(line(source, sequence))); sequence += 1 }
                    deadline += tick
                    try? await Task.sleep(until: deadline, clock: clock)
                }
                while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func pod(_ index: Int) -> Unstructured {
        Unstructured(.object([
            "metadata": .object(["name": .string("web-\(index)"), "namespace": .string("bench")]),
            "spec": .object(["containers": .array([.object(["name": .string("app")])])]),
        ]))
    }

    nonisolated static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(task_self_trap(), task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    static func textViews(in view: NSView?) -> [NSTextView] {
        guard let view else { return [] }
        return (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap(textViews(in:))
    }

    static func heapInUse() -> Int {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return stats.size_in_use
    }

    static func percentile(_ samples: [Duration], _ fraction: Double) -> Duration {
        let sorted = samples.sorted()
        return sorted.isEmpty ? .zero : sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * fraction).rounded()))]
    }

    static func megabytes(_ bytes: Int) -> String { String(format: "%.1f MB", Double(bytes) / 1_048_576) }

    /// Samples taken every 10 ms from off the main thread.
    final class Probe: @unchecked Sendable {
        private let lock = NSLock()
        private var waits: [Duration] = []
        private(set) var peakPending = 0
        private(set) var peakFootprint = 0

        func record(wait: Duration, pending: Int, footprint: Int) {
            lock.withLock {
                waits.append(wait)
                peakPending = max(peakPending, pending)
                peakFootprint = max(peakFootprint, footprint)
            }
        }

        /// Waits recorded since the last call.
        func drain() -> [Duration] { lock.withLock { defer { waits = [] }; return waits } }
    }

    /// Stands in for the dock: shows a log tab while it is open and removes it from the view tree when it closes.
    @MainActor @Observable final class Dock {
        var model: LogViewModel?
    }

    struct DockView: View {
        let dock: Dock
        var body: some View {
            if let model = dock.model { LogView(model: model) } else { Color.clear }
        }
    }

    struct Cycle {
        var waits: [Duration] = []
        var idleWaits: [Duration] = []
        var peakPending = 0
        var peakFootprint = 0
        var footprintIdle = 0
        var shown = 0
        var skipped = 0
        /// What a closed tab must let go of.
        let released = Released()
    }

    final class Released {
        weak var model: LogViewModel?
        weak var textStorage: NSTextStorage?
    }

    /// Opens the tab, lets the pods burst and go quiet, then closes it. Everything it creates is released on return.
    func burstAndClose(client: DynamicClient, dock: Dock, window: NSWindow) async throws -> Cycle {
        let model = LogViewModel(client: client, title: "deploy/web", pods: (0..<Self.sources).map(Self.pod)) { pod, _, _ in
            Self.stream(source: Int(pod.dropFirst("web-".count))!)
        }
        dock.model = model

        let probe = Probe()
        let sampler = Task.detached { [model] in
            let clock = ContinuousClock()
            while !Task.isCancelled {
                let sent = clock.now
                let pending = await MainActor.run { model.pendingLines }
                probe.record(wait: clock.now - sent, pending: pending, footprint: Self.footprint())
                try? await Task.sleep(for: .milliseconds(10))
            }
        }

        var cycle = Cycle()
        try await Task.sleep(for: Self.burst)
        cycle.waits = probe.drain()
        try await Task.sleep(for: Self.idle)
        cycle.idleWaits = probe.drain()
        cycle.footprintIdle = Self.footprint()

        // Every pod's newest lines are shown, in order, with nothing missing between the first kept and the last.
        for source in 0..<Self.sources {
            let kept = model.buffer.entries.filter { $0.source == source }.map { Int($0.line.text.prefix { $0 != " " })! }
            #expect(kept.last == Self.linesPerPod - 1, "pod \(source)")
            #expect(kept == Array((Self.linesPerPod - kept.count)..<Self.linesPerPod), "pod \(source)")
        }
        cycle.shown = model.buffer.entries.count
        cycle.released.model = model
        cycle.released.textStorage = Self.textViews(in: window.contentView).first?.textStorage
        cycle.skipped = model.skippedLines

        // As the dock closes a tab.
        model.stop()
        dock.model = nil
        sampler.cancel()
        await sampler.value
        cycle.peakPending = probe.peakPending
        cycle.peakFootprint = probe.peakFootprint
        return cycle
    }

    @Test func burstsStayBoundedAndMemoryRecovers() async throws {
        let client = DynamicClient(transport: try KubeTransport(
            serverURL: URL(string: "https://127.0.0.1:1")!, trust: TrustPolicy(), credentials: StaticCredentialProvider(user: AuthInfo())
        ))
        let dock = Dock()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: DockView(dock: dock))
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .seconds(1))

        var burstWaits: [Duration] = []
        var longestWait = Duration.zero
        var heapGrowthAfterClose: [Int] = []
        for number in 1...Self.cycles {
            let heapBefore = Self.heapInUse(), footprintBefore = Self.footprint()
            let cycle = try await burstAndClose(client: client, dock: dock, window: window)
            try await Task.sleep(for: .seconds(2))
            let heapGrowth = Self.heapInUse() - heapBefore
            // A closed tab lets go of its lines and its text.
            #expect(cycle.released.model == nil)
            #expect(cycle.released.textStorage == nil)
            print("log burst cycle \(number): main-thread wait p50 \(Self.percentile(cycle.waits, 0.5)), "
                + "p95 \(Self.percentile(cycle.waits, 0.95)), max \(cycle.waits.max() ?? .zero); "
                + "idle p95 \(Self.percentile(cycle.idleWaits, 0.95)), max \(cycle.idleWaits.max() ?? .zero); "
                + "pending peak \(cycle.peakPending); shown \(cycle.shown), skipped \(cycle.skipped); "
                + "footprint before \(Self.megabytes(footprintBefore)), peak \(Self.megabytes(cycle.peakFootprint)), "
                + "idle \(Self.megabytes(cycle.footprintIdle)), after close \(Self.megabytes(Self.footprint())); "
                + "heap growth after close \(Self.megabytes(heapGrowth))")
            #expect(cycle.peakPending <= Self.pendingLinesPeak)
            burstWaits += cycle.waits
            longestWait = max(longestWait, (cycle.waits + cycle.idleWaits).max() ?? .zero)
            heapGrowthAfterClose.append(heapGrowth)
        }
        let p95 = Self.percentile(burstWaits, 0.95)
        print("log burst all cycles: main-thread wait during bursts p50 \(Self.percentile(burstWaits, 0.5)), p95 \(p95); "
            + "longest wait \(longestWait)")
        #expect(p95 < Self.mainThreadWaitP95, "p95 \(p95)")
        #expect(longestWait < Self.mainThreadWaitMax, "longest wait \(longestWait)")
        #expect(heapGrowthAfterClose.allSatisfy { $0 < Self.heapLeftAfterClose }, "\(heapGrowthAfterClose.map(Self.megabytes))")
    }
}
