import AppKit
import KubeKit
import Observation
import os

/// One log tab: streams a container's logs into a bounded buffer, batching UI updates.
@MainActor @Observable
final class LogViewModel: Identifiable {
    enum Status: Equatable {
        case streaming
        case reconnecting(String)
        case ended(String)
        case failed(String)
    }

    struct Source: Hashable {
        let pod: String
        let namespace: String
        /// Pods with sidecars need an explicit container; multi-pod views use each pod's default.
        var container: String?
        /// Container names of this pod, so a container picked for a workload is streamed only where it exists.
        var available: [String] = []
    }

    let id = UUID()
    let pod: String
    let namespace: String
    /// Several pods (a workload's) stream into one view, each line prefixed with its pod name.
    let sources: [Source]
    @ObservationIgnored private let groupTitle: String?
    let containers: [ContainerChoice]
    var container: String { didSet { restart() } }
    var previous = false { didSet { restart() } }
    var follow = true { didSet { restart() } }
    /// Lines fetched before following; nil means the whole log.
    var tailLines: Int? = 1000 { didSet { if !adjustingWindow { restart() } } }
    /// Only lines from the last this many seconds. A window lifts the line limit (it would otherwise cut a busy
    /// pod's window to its last few minutes); going back to any time restores the limit chosen before.
    var sinceSeconds: Int? {
        didSet {
            adjustingWindow = true
            if oldValue == nil, sinceSeconds != nil { tailBeforeWindow = tailLines; tailLines = nil }
            if sinceSeconds == nil, oldValue != nil { tailLines = tailBeforeWindow }
            adjustingWindow = false
            restart()
        }
    }
    /// Opens one pod's log stream; the app streams from the cluster, a benchmark can feed lines of its own.
    typealias StreamOpener = @Sendable (_ pod: String, _ namespace: String, _ options: LogOptions) -> AsyncThrowingStream<LogEvent, Error>

    var display = LogDisplayOptions()
    var wrapLines = true
    var search = ""
    private(set) var buffer = LogBuffer()
    /// Set by the error buttons; the text view moves the selection to the next or previous error line.
    private(set) var jumpRequest: (id: Int, forward: Bool)?
    private(set) var status = Status.streaming
    /// Changes whenever the buffer is replaced rather than appended to, so the view must redraw everything.
    private(set) var resetToken = 0
    /// Lines never shown because they arrived faster than the view could take them (see `LogInbox`).
    private(set) var skippedLines = 0

    @ObservationIgnored private let openStream: StreamOpener
    @ObservationIgnored private var streamTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    /// Identifies the current stream; results from a stream replaced by `restart()` are ignored.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var adjustingWindow = false
    @ObservationIgnored private var tailBeforeWindow: Int? = 1000
    /// Lines are received (and classified) off the main actor and handed over in batches.
    @ObservationIgnored private let inbox = OSAllocatedUnfairLock(initialState: LogInbox())

    /// Lines received and not yet handed to the view.
    var pendingLines: Int { inbox.withLock { $0.entries.count } }

    var isMultiPod: Bool { sources.count > 1 }
    /// A workload's pods; an empty `container` then means each pod's default container.
    var isGroup: Bool { groupTitle != nil }
    /// Pod names by source index for the `pod │ ` prefix; nil for a single pod.
    var podNames: [String]? { isMultiPod ? sources.map(\.pod) : nil }

    func jump(forward: Bool) {
        jumpRequest = ((jumpRequest?.id ?? 0) + 1, forward)
    }

    var title: String {
        if let groupTitle { return container.isEmpty ? groupTitle : "\(groupTitle)/\(container)" }
        return containers.count > 1 ? "\(pod)/\(container)" : pod
    }

    /// Without a container, opens the one in trouble (see `ContainerHealth.preferredLogContainer`), else the default.
    init(client: DynamicClient, pod: Unstructured, container: String? = nil, previous: Bool = false) {
        openStream = Self.streams(from: client)
        self.pod = pod.name
        namespace = pod.namespace ?? "default"
        sources = [Source(pod: pod.name, namespace: namespace)]
        groupTitle = nil
        containers = Self.containers(of: pod)
        self.container = container ?? ContainerHealth.preferredLogContainer(in: pod.json) ?? pod.defaultContainerName
            ?? containers.first?.name ?? ""
        self.previous = previous
        restart()
    }

    /// Logs of several pods merged into one view: each pod's default container, or one container chosen by name.
    init(client: DynamicClient, title: String, pods: [Unstructured], openStream: StreamOpener? = nil) {
        self.openStream = openStream ?? Self.streams(from: client)
        pod = title
        namespace = pods.first?.namespace ?? "default"
        sources = pods.map {
            Source(pod: $0.name, namespace: $0.namespace ?? "default", container: $0.defaultContainerName,
                   available: Self.containers(of: $0).map(\.name))
        }
        groupTitle = title
        containers = Self.containers(across: pods)
        container = ""
        restart()
    }

    private static func streams(from client: DynamicClient) -> StreamOpener {
        { pod, namespace, options in LogStreamer(client: client).stream(pod: pod, namespace: namespace, options: options) }
    }

    func stop() {
        streamTasks.forEach { $0.cancel() }
        flushTask?.cancel()
        streamTasks = []
        flushTask = nil
    }

    func clear() {
        inbox.withLock { $0.removeAll() }
        buffer.removeAll()
        skippedLines = 0
        resetToken += 1
    }

    func restart() {
        stop()
        generation += 1
        let current = generation
        inbox.withLock { $0.removeAll() }
        buffer = LogBuffer()
        skippedLines = 0
        resetToken += 1
        status = .streaming
        let plan = Self.plan(sources, choice: container)
        // Pods without the chosen container say so on their own line, attributed like their logs would be.
        let missingNote = LogLine(timestamp: nil, text: "[no container \(container) in this pod]")
        inbox.withLock { pending in pending.append(contentsOf: plan.missing.map { LogEntry(missingNote, source: $0) }) }
        guard !plan.streams.isEmpty else {
            status = .failed("No pod of \(pod) has a container named \(container).")
            flush()
            return
        }
        let remaining = OSAllocatedUnfairLock(initialState: plan.streams.count)
        streamTasks = plan.streams.map { index, streamContainer in
            let source = sources[index]
            let options = LogOptions(container: streamContainer, previous: previous, tailLines: tailLines,
                                     follow: follow, sinceSeconds: sinceSeconds)
            let stream = openStream(source.pod, source.namespace, options)
            // Several pods: events of one pod are shown inline as lines rather than as the view's state.
            let inline = isMultiPod
            let inbox = inbox
            let note: @Sendable (String) -> Void = { text in
                inbox.withLock { $0.append(LogEntry(LogLine(timestamp: nil, text: "[\(text)]"), source: index)) }
            }
            return Task.detached { [weak self] in
                var failure: Error?
                do {
                    for try await event in stream {
                        switch event {
                        case let .line(line):
                            let entry = LogEntry(line, source: index)
                            inbox.withLock { $0.append(entry) }
                        case let .reconnecting(reason):
                            if inline { note(reason) } else { await self?.update(.reconnecting(reason), generation: current) }
                        case let .ended(reason):
                            if inline { note(reason) } else { await self?.update(.ended(reason), generation: current) }
                        }
                    }
                } catch {
                    failure = error
                    // With several pods, one failing pod is reported inline and the others keep streaming.
                    if inline { note(error.localizedDescription) }
                }
                // A cancelled stream also ends normally; only a real end reports "finished".
                let last = remaining.withLock { count in
                    count -= 1
                    return count == 0
                }
                if !Task.isCancelled, last || !inline {
                    await self?.finish(error: inline ? nil : failure, generation: current)
                }
            }
        }
        flushTask = Task { [weak self] in
            // Repaint at most ten times a second however fast lines arrive.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                self?.flush()
            }
        }
    }

    private func update(_ newStatus: Status, generation stream: Int) {
        guard stream == generation else { return }
        flush()
        status = newStatus
    }

    private func finish(error: Error?, generation stream: Int) {
        guard stream == generation else { return }
        flush()
        if previous, error is PreviousLogsUnavailable || (error as? KubeAPIError)?.statusCode == 400 {
            // The kubelet keeps only the instance before the current one, and only until the pod is replaced.
            status = .failed("No earlier instance of \(container) to show. It has not restarted, or its logs were removed.")
        } else if let error {
            status = .failed(error.localizedDescription)
        } else if status == .streaming {
            status = .ended("Stream finished")
        }
    }

    private func flush() {
        let (lines, skipped) = inbox.withLock { $0.take() }
        if skipped > 0 { skippedLines += skipped }
        guard !lines.isEmpty else { return }
        let dropsBefore = buffer.dropped
        let unseen = buffer.append(lines)
        if unseen > 0 { skippedLines += unseen }
        if buffer.dropped != dropsBefore { resetToken += 1 }
        if case .reconnecting = status { status = .streaming }
    }
}
