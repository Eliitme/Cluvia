import KubeKit
import SwiftUI

/// "Runs" of a CronJob: each owned Job, scheduled or manual, with its outcome, how its template differs from the
/// CronJob's current one, and on demand its pods with container exits, logs and a link to each pod (and its events).
struct CronJobRunsSection: View {
    static let jobs = GroupVersionResource(group: "batch", version: "v1", resource: "jobs")

    let session: ClusterSession
    let cronJob: Unstructured
    @State private var jobs: [Unstructured]?
    @State private var error: String?
    @State private var refreshes = 0

    var body: some View {
        DetailSection("Runs") {
            if let error {
                DetailRow("Jobs") { Text(error).foregroundStyle(.secondary) }
            } else if let jobs {
                let runs = CronJobRuns.runs(jobs: jobs, cronJob: cronJob)
                if runs.isEmpty { DetailRow("Jobs", value: "No Jobs listed") }
                if let note = CronJobRuns.retentionNote(cronJob: cronJob, runs: runs) {
                    DetailRow("Missing") {
                        Label(note, systemImage: "clock.badge.xmark").fixedSize(horizontal: false, vertical: true)
                    }
                }
                ForEach(runs) { run in
                    RunRow(session: session, run: run, namespace: cronJob.namespace)
                }
            } else {
                DetailRow("Jobs") { ProgressView().controlSize(.small) }
            }
            DetailRow("") { Button("Refresh") { refreshes += 1 }.buttonStyle(.link).font(.caption) }
        }
        .task(id: "\(cronJob.json[path: "status", "lastScheduleTime"]?.displayText ?? "")#\(cronJob.resourceVersion ?? "")#\(refreshes)") {
            await load()
        }
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            let listed = try await client.list(Self.jobs, namespace: cronJob.namespace).items
            guard !Task.isCancelled else { return }
            jobs = listed
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            self.error = "Cannot list Jobs: \(error.localizedDescription)"
        }
    }
}

private struct RunRow: View {
    let session: ClusterSession
    let run: CronJobRun
    let namespace: String?
    @State private var expanded = false
    @State private var pods: [Unstructured]?

    var body: some View {
        DetailRow(run.created.map { "\(AgeFormatter.string(since: $0)) ago" } ?? run.name) {
            HStack(spacing: 6) {
                if let kind = session.kind(named: "Job", apiVersion: "batch/v1") {
                    Button("Job/\(run.name)") { session.reveal(kind, ObjectKey(namespace: namespace, name: run.name)) }
                        .buttonStyle(.link)
                } else {
                    Text("Job/\(run.name)")
                }
            }
            Label(run.summary, systemImage: symbol).font(.caption)
            ForEach(run.differences, id: \.self) { difference in
                Text(difference).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if run.differences.isEmpty {
                Text("Same image, command and arguments as the CronJob now").font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup("Pods", isExpanded: $expanded) {
                if let pods {
                    if pods.isEmpty {
                        Text("No pods left: they were deleted with their logs (Job cleanup or TTL).")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(pods, id: \.name) { pod in
                        AttemptRow(session: session, pod: pod)
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .font(.caption)
            .task(id: expanded) { if expanded { await loadPods() } }
        }
    }

    private var symbol: String {
        switch run.outcome {
        case .succeeded: "checkmark.circle"
        case .failed: "xmark.circle"
        case .running: "play.circle"
        case .suspended: "pause.circle"
        }
    }

    private func loadPods() async {
        guard let client = session.client else { return }
        // `job-name` is set on Job pods by every supported Kubernetes version.
        let listed = try? await client.list(.pods, namespace: namespace, options: ListOptions(labelSelector: "job-name=\(run.name)")).items
        pods = (listed ?? []).sorted { ($0.creationTimestamp ?? .distantPast) < ($1.creationTimestamp ?? .distantPast) }
    }
}

/// One pod attempt: phase, how each container ended, and links to the pod and its logs.
private struct AttemptRow: View {
    let session: ClusterSession
    let pod: Unstructured

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let kind = session.kind(named: "Pod", apiVersion: "v1") {
                    Button("Pod/\(pod.name)") { session.reveal(kind, pod.key) }.buttonStyle(.link)
                }
                Text(pod.json[path: "status", "phase"]?.stringValue ?? "").foregroundStyle(.secondary)
            }
            ForEach(ContainerHealth.all(in: pod.json), id: \.name) { container in
                HStack(spacing: 6) {
                    Text("\(container.name): \(container.summary)").foregroundStyle(.secondary)
                    if let ended = container.exitCode.map({ "exit \($0)" }) { Text(ended).foregroundStyle(.secondary) }
                    Button("Logs") { session.open(ContainerRequest(action: .logs, container: container.name), pod: pod) }
                        .buttonStyle(.link)
                }
            }
        }
    }
}
