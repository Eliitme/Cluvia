import AppKit
import Darwin
import SwiftUI
import KubeKit
import Testing
@testable import Cluvia

/// Keystroke-to-table time with 5,000 pods in five namespaces while the watch keeps changing rows: the filter the
/// browser applies, then the table update (sort, reload, layout and drawing of the visible rows), all on the main
/// thread as in the app. Opt-in, because timings only mean something in an optimized build on an idle machine:
///
///     TEST_RUNNER_CLUVIA_BENCH=1 xcodebuild test -scheme Cluvia -configuration Release ENABLE_TESTABILITY=YES \
///       ENABLE_HARDENED_RUNTIME=NO OTHER_CODE_SIGN_FLAGS= -only-testing:CluviaTests/FilterBenchmarkTests
///
/// The hardened runtime is off because library validation rejects the ad-hoc signed KubeKit framework that a
/// Release build links dynamically into the test host.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CLUVIA_BENCH"] != nil, "set CLUVIA_BENCH=1 to run benchmarks"))
struct FilterBenchmarkTests {
    static let rowCount = 5_000
    static let namespaces = ["checkout", "catalog", "payments", "search", "web"]
    static let columns = ["Name", "Ready", "Status", "Restarts", "Age"].map {
        ResourceTableColumn(name: $0, type: "string", format: $0 == "Name" ? "name" : "", priority: 0)
    }
    /// Typing "web-12", then switching to a status and a label filter, then clearing.
    static let keystrokes = ["w", "we", "web", "web-", "web-1", "web-12", "status:crash", "tier=front", ""]
    static let runs = 5
    static let cyclesPerRun = 10
    /// Rows changed by the watch between two keystrokes.
    static let churn = 100

    static func row(_ index: Int, crashing: Bool) -> ResourceTableRow {
        let namespace = namespaces[index % namespaces.count]
        let app = ["web", "api", "worker", "cache"][index % 4]
        let metadata: JSONValue = .object([
            "name": .string("\(app)-\(index)-\(String(index * 7919, radix: 36))"), "namespace": .string(namespace),
            "creationTimestamp": .string("2026-12-01T00:00:00Z"),
            "labels": .object(["app": .string(app), "tier": .string(index % 3 == 0 ? "front" : "back")]),
        ])
        let cells: [JSONValue] = [
            metadata["name"]!, .string("1/1"), .string(crashing ? "CrashLoopBackOff" : "Running"), .int(Int64(index % 5)), .string("13d"),
        ]
        return ResourceTableRow(cells: cells, object: Unstructured(.object(["metadata": metadata])))
    }

    static func percentile(_ samples: [Duration], _ fraction: Double) -> Duration {
        let sorted = samples.sorted()
        return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * fraction).rounded()))]
    }

    static func heapInUse() -> Int {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return stats.size_in_use
    }

    @Test func keystrokeToTableStaysWithinBudget() throws {
        var rows = (0..<Self.rowCount).map { Self.row($0, crashing: false) }
        var crashing = Set<Int>()
        let selected = rows[1_200].id
        var selection: ObjectKey? = selected
        let coordinator = ResourceTableCoordinator(selection: Binding(get: { selection }, set: { selection = $0 }))
        let table = NSTableView()
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.dataSource = coordinator
        table.delegate = coordinator
        coordinator.tableView = table
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800))
        scroll.documentView = table
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        coordinator.update(columns: Self.columns, rows: rows, showNamespace: true, extras: TableExtras.none, selected: selection)
        table.sortDescriptors = [NSSortDescriptor(key: "c0", ascending: true)]

        var samples: [Duration] = []
        var filterSamples: [Duration] = []
        var peakHeapGrowth = 0
        let heapBefore = Self.heapInUse()
        let clock = ContinuousClock()
        for run in 0..<Self.runs {
            var runSamples: [Duration] = []
            for cycle in 0..<Self.cyclesPerRun {
                for (step, query) in Self.keystrokes.enumerated() {
                    // Watch churn: a repeatable set of pods flips between Running and CrashLoopBackOff.
                    let seed = (run * 7_919 + cycle * 104_729 + step * 31) % Self.rowCount
                    for offset in 0..<Self.churn {
                        let index = (seed + offset * 47) % Self.rowCount
                        let crash = !crashing.contains(index)
                        if crash { crashing.insert(index) } else { crashing.remove(index) }
                        rows[index] = Self.row(index, crashing: crash)
                    }
                    // The app's run loop drains the autorelease pool after every event; this loop never returns to it.
                    var filtering = Duration.zero
                    let elapsed = autoreleasepool {
                        clock.measure {
                            let start = clock.now
                            let filter = RowFilter(query)
                            let visible = filter.isEmpty ? rows : rows.filter { filter.matches($0, columns: Self.columns) }
                            filtering = clock.now - start
                            coordinator.update(columns: Self.columns, rows: visible, showNamespace: true, extras: TableExtras.none, selected: selection)
                            table.layoutSubtreeIfNeeded()
                            scroll.display()
                        }
                    }
                    runSamples.append(elapsed)
                    filterSamples.append(filtering)
                    peakHeapGrowth = max(peakHeapGrowth, Self.heapInUse() - heapBefore)

                    // Correctness: the table shows exactly the matching rows, and the selection survives.
                    let expected = Set(rows.filter { RowFilter(query).isEmpty || RowFilter(query).matches($0, columns: Self.columns) }.map(\.id))
                    #expect(Set(coordinator.sorted.map(\.id)) == expected)
                    #expect(selection == selected)
                }
            }
            print("filter benchmark run \(run + 1): p50 \(Self.percentile(runSamples, 0.5)), p95 \(Self.percentile(runSamples, 0.95)), "
                + "max \(runSamples.max()!)")
            samples += runSamples
        }
        let p50 = Self.percentile(samples, 0.5), p95 = Self.percentile(samples, 0.95)
        print("filter benchmark all runs: \(samples.count) keystrokes, p50 \(p50), p95 \(p95), peak heap growth "
            + "\(peakHeapGrowth / 1_048_576) MB")
        print("filter benchmark filtering alone: p50 \(Self.percentile(filterSamples, 0.5)), p95 \(Self.percentile(filterSamples, 0.95))")
        #expect(p95 < .milliseconds(100), "p95 \(p95)")
        withExtendedLifetime(window) {}
    }
}
