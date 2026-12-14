import Foundation

/// Opening a saved view in a cluster window: scope, kind and filter are applied once the cluster's kinds are known.
extension ClusterSession {
    func applyPendingView() {
        guard let view = pendingView, state == .connected, !kinds.isEmpty else { return }
        pendingView = nil
        selectedNamespaces = Set(view.namespaces)
        guard let kind = view.kind(in: kinds) else {
            actionError = "\(contextName) does not serve \(view.resource)\(view.group.isEmpty ? "" : ".\(view.group)") from view “\(view.name)”."
            return
        }
        selectedKind = kind
        showingHelm = false
        requestedFilter = view.filter
    }
}

extension ClusterCatalogModel {
    /// Opens a saved view, connecting its context if needed. A context no longer in the kubeconfig is not
    /// connected; the main window asks for a replacement first.
    func openView(_ view: SavedView, settings: AppSettingsStore) {
        guard contexts.contains(where: { $0.name == view.context }) else {
            viewNeedingContext = view
            return
        }
        open(view.context, settings: settings)
        guard let session = sessions[view.context] else { return }
        session.pendingView = view
        session.applyPendingView()
    }
}
