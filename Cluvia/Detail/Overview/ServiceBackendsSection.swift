import KubeKit
import SwiftUI

/// "Backends" of a Service: each port, the endpoint port it resolves to, readiness and the pod behind each address.
/// A missing permission to list EndpointSlices is reported as such, never as "no endpoints".
struct ServiceBackendsSection: View {
    enum Load: Equatable {
        case loading
        case loaded(ServiceBackends)
        case forbidden(String)
        case failed(String)
    }

    static let endpointSlices = GroupVersionResource(group: "discovery.k8s.io", version: "v1", resource: "endpointslices")

    let session: ClusterSession
    let service: Unstructured
    @State private var load = Load.loading
    @State private var refreshes = 0

    var body: some View {
        if service.json[path: "spec", "type"]?.stringValue != "ExternalName" {
            DetailSection("Backends") {
                content
                DetailRow("") {
                    Button("Refresh") { refreshes += 1 }.buttonStyle(.link).font(.caption)
                }
            }
            // Endpoints change without the Service changing; the resource version covers edits, Refresh the rest.
            .task(id: "\(service.resourceVersion ?? "")#\(refreshes)") { await fetch() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch load {
        case .loading:
            DetailRow("Endpoints") { ProgressView().controlSize(.small) }
        case let .forbidden(reason):
            DetailRow("Endpoints") {
                Label("Cannot list EndpointSlices in \(service.namespace ?? "this namespace")", systemImage: "lock")
                Text("Missing permission, so whether the Service has endpoints is unknown. \(reason)")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case let .failed(reason):
            DetailRow("Endpoints") { Text(reason).foregroundStyle(.secondary) }
        case let .loaded(backends):
            DetailRow("Endpoints", value: backends.summary)
            if backends.selectorless {
                DetailRow("Selector") {
                    Text("None: endpoints are managed outside Kubernetes, by whoever created this Service's EndpointSlices.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(backends.routes, id: \.port) { route in
                DetailRow(route.title) {
                    if route.endpoints.isEmpty { Text("No endpoints for this port").foregroundStyle(.secondary) }
                    ForEach(route.endpoints, id: \.self) { endpoint in
                        EndpointLine(session: session, endpoint: endpoint, serviceNamespace: service.namespace)
                    }
                }
            }
        }
    }

    private func fetch() async {
        guard let client = session.client, let namespace = service.namespace else { return }
        do {
            let slices = try await client.list(
                Self.endpointSlices, namespace: namespace,
                options: ListOptions(labelSelector: "kubernetes.io/service-name=\(service.name)")
            ).items
            guard !Task.isCancelled else { return }
            load = .loaded(ServiceBackends(service: service.json, slices: slices))
        } catch let error as KubeAPIError where error.statusCode == 403 {
            guard !Task.isCancelled else { return }
            load = .forbidden(error.message)
        } catch {
            guard !Task.isCancelled else { return }
            load = .failed(error.localizedDescription)
        }
    }
}

/// "10.244.0.8:8080 · ready · Pod/web-1 · node-a"; the pod is a link when the cluster has a Pod kind.
private struct EndpointLine: View {
    let session: ClusterSession
    let endpoint: ServiceBackends.Endpoint
    let serviceNamespace: String?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: endpoint.ready ? "checkmark.circle" : (endpoint.terminating ? "minus.circle" : "xmark.circle"))
                .foregroundStyle(endpoint.ready ? .green : .orange)
            Text("\(endpoint.address)\(endpoint.port.map { ":\($0)" } ?? "") · \(endpoint.state)")
                .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            if let pod = endpoint.podName, let kind = session.kind(named: "Pod", apiVersion: "v1") {
                Button("Pod/\(pod)") {
                    session.reveal(kind, ObjectKey(namespace: endpoint.targetNamespace ?? serviceNamespace, name: pod))
                }
                .buttonStyle(.link)
            } else if let kind = endpoint.targetKind, let name = endpoint.targetName {
                Text("\(kind)/\(name)").foregroundStyle(.secondary)
            } else {
                Text("no pod target").foregroundStyle(.secondary)
            }
            if let node = endpoint.node { Text(node).foregroundStyle(.secondary) }
        }
        .font(.callout)
    }
}
