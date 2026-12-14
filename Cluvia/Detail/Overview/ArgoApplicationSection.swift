import KubeKit
import SwiftUI

/// Overview of an Argo CD Application: revision, sync and health side by side, the last sync, where it deploys, its
/// resources worst first, and for the worst one in this cluster the chain down to the pod that holds it back.
/// Reads only; it never syncs, refreshes or patches the Application.
struct ArgoApplicationSection: View {
    let session: ClusterSession
    let application: Unstructured
    @Environment(ClusterCatalogModel.self) private var catalog

    var body: some View {
        let app = ArgoApplication(application.json, clusterServer: session.client?.transport.serverURL.absoluteString)
        DetailSection("Argo CD") {
            if let verdict = Self.verdict(app) {
                DetailRow("Status") { Text(verdict).fixedSize(horizontal: false, vertical: true) }
            }
            DetailRow("Sync") { status(app.sync ?? "Unknown", tint: app.sync == "Synced" ? .green : .orange) }
            DetailRow("Health") {
                status(app.health ?? "Unknown", tint: app.health == "Healthy" ? .green : app.health == "Degraded" ? .red : .orange)
                if let message = app.healthMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
            }
            DetailRow("Revision") {
                if app.syncedRevisions.isEmpty { Text("Not synced yet").foregroundStyle(.secondary) }
                ForEach(app.syncedRevisions, id: \.self) { revision in
                    Text(ArgoApplication.shortRevision(revision)).monospaced().textSelection(.enabled).help(revision)
                }
            }
            ForEach(app.sources, id: \.self) { source in
                DetailRow("Source") {
                    Text(source.repo).textSelection(.enabled)
                    Text([source.path, source.targetRevision.map { "@ \($0)" }].compactMap { $0 }.joined(separator: " "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let phase = app.operationPhase {
                DetailRow("Last Sync") {
                    status(phase + (app.operationFinished.map { ", \(AgeFormatter.string(since: $0)) ago" } ?? ""),
                           tint: phase == "Succeeded" ? .green : phase == "Running" ? .blue : .red)
                    if let message = app.operationMessage {
                        Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            DetailRow("Destination") { destination(app.destination) }
        }
        if !app.resources.isEmpty {
            DetailSection("Managed Resources") {
                ForEach(app.unhealthy + app.resources.filter { ArgoApplication.healthRank[$0.health ?? ""] == nil }) { resource in
                    resourceRow(resource, followable: isThisCluster(app))
                }
            }
        }
        if isThisCluster(app), let worst = app.unhealthy.first {
            ArgoBlockedResourceSection(session: session, resource: worst)
                .id("\(worst.id)#\(application.resourceVersion ?? "")")
        }
    }

    /// One line for an Application that is in sync but not healthy, naming the resource to look at.
    static func verdict(_ app: ArgoApplication) -> String? {
        guard app.health != "Healthy", let worst = app.unhealthy.first else { return nil }
        let lead = app.sync == "Synced" ? "The cluster matches Git, but " : ""
        return lead + "\(worst.title) is \(worst.health ?? "unhealthy")" + (worst.namespace.map { " in \($0)" } ?? "") + "."
    }

    private func isThisCluster(_ app: ArgoApplication) -> Bool {
        if case .thisCluster = app.destination { true } else { false }
    }

    private func status(_ text: String, tint: Color) -> some View {
        Label { Text(text) } icon: { Image(systemName: "circle.fill").foregroundStyle(tint).imageScale(.small) }
    }

    @ViewBuilder
    private func destination(_ destination: ArgoApplication.Destination) -> some View {
        switch destination {
        case let .thisCluster(namespace):
            Text("This cluster" + (namespace.map { ", namespace \($0)" } ?? ""))
        case let .otherCluster(server, name, namespace):
            Text([name, server].compactMap { $0 }.joined(separator: " · ") + (namespace.map { ", namespace \($0)" } ?? ""))
                .textSelection(.enabled)
            let contexts = server.map { server in
                catalog.contexts.filter { $0.server.map(ArgoApplication.normalized) == ArgoApplication.normalized(server) }.map(\.name)
            } ?? []
            Text(contexts.isEmpty
                ? "Another cluster, not in your kubeconfig: its resources cannot be followed from here."
                : "Another cluster: connect to \(contexts.joined(separator: " or ")) to follow its resources.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func resourceRow(_ resource: ArgoApplication.Resource, followable: Bool) -> some View {
        DetailRow(resource.kind) {
            HStack(spacing: 6) {
                if followable, let kind = session.kind(named: resource.kind, apiVersion: resource.apiVersion) {
                    Button(resource.name) { session.reveal(kind, ObjectKey(namespace: resource.namespace, name: resource.name)) }
                        .buttonStyle(.link)
                } else {
                    Text(resource.name)
                }
                if let namespace = resource.namespace { Text(namespace).foregroundStyle(.secondary) }
            }
            Text([resource.sync, resource.health].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(resource.health.map { ArgoApplication.healthRank[$0] != nil } == true ? .orange : .secondary)
            if let message = resource.healthMessage {
                Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
