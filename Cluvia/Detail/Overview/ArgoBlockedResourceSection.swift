import KubeKit
import SwiftUI

/// The worst resource of an Argo CD Application followed down to its pod (see `ArgoRolloutTrace`): each step with
/// what is wrong there, logs of the containers in trouble, and the pod's newest warning events.
struct ArgoBlockedResourceSection: View {
    static let shownEvents = 3

    let session: ClusterSession
    let resource: ArgoApplication.Resource
    @State private var trace: ArgoRolloutTrace?
    @State private var refreshes = 0

    var body: some View {
        DetailSection("Where It Is Blocked") {
            if let trace {
                ForEach(trace.steps) { step in
                    DetailRow(step.kind) { stepView(step) }
                }
                if let stopped = trace.stopped {
                    DetailRow(trace.steps.isEmpty ? resource.kind : "Next") {
                        Label(stopped, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let pod = trace.pod {
                    let troubled = ContainerHealth.all(in: pod.json).filter(\.needsAttention)
                    if !troubled.isEmpty {
                        DetailRow("Logs") {
                            ForEach(troubled, id: \.name) { container in
                                Button(container.offersPreviousLogs ? "\(container.name) (before the restart)" : container.name) {
                                    session.open(ContainerRequest(action: .logs, container: container.name,
                                                                  previous: container.offersPreviousLogs), pod: pod)
                                }
                                .buttonStyle(.link)
                            }
                        }
                    }
                }
                if !trace.events.isEmpty {
                    DetailRow("Warnings") {
                        ForEach(trace.events.prefix(Self.shownEvents), id: \.uid) { event in
                            let count = event.json["count"]?.intValue.map { $0 > 1 ? " ×\($0)" : "" } ?? ""
                            Text("\(event.json["reason"]?.stringValue ?? "")\(count): \(event.json["message"]?.stringValue ?? "")")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else {
                DetailRow(resource.kind) { ProgressView().controlSize(.small) }
            }
            DetailRow("") { Button("Refresh") { refreshes += 1 }.buttonStyle(.link).font(.caption) }
        }
        .task(id: refreshes) {
            guard let client = session.client else { return }
            let followed = await ArgoRolloutTrace.follow(resource, client: client) { kind, apiVersion in
                session.kind(named: kind, apiVersion: apiVersion)
            }
            guard !Task.isCancelled else { return }
            trace = followed
        }
    }

    @ViewBuilder
    private func stepView(_ step: ArgoRolloutTrace.Step) -> some View {
        HStack(spacing: 6) {
            if let kind = session.kind(named: step.kind, apiVersion: step.apiVersion) {
                Button(step.name) { session.reveal(kind, ObjectKey(namespace: step.namespace, name: step.name)) }.buttonStyle(.link)
            } else {
                Text(step.name)
            }
            Text(step.summary).foregroundStyle(.secondary)
        }
        ForEach(step.problems, id: \.self) { problem in
            Text(problem).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }
}
