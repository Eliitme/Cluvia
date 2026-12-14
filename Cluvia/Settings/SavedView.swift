import Foundation
import KubeKit

/// A named scope to come back to: a cluster context, a resource kind, its namespaces and the filter text.
/// Stored locally in settings.json with the other preferences; it holds no credentials.
struct SavedView: Codable, Equatable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var context: String
    /// The kind by API group and resource ("apps", "deployments"), which stays valid across API versions.
    var group: String
    var resource: String
    /// Empty means all namespaces.
    var namespaces: [String]
    var filter: String

    /// The kind among those the cluster serves, preferring the version the cluster prefers.
    func kind(in kinds: [ResourceKind]) -> ResourceKind? {
        kinds.first { $0.gvr.group == group && $0.gvr.resource == resource }
    }

    /// "Deployments · prod · tier=front" for lists and the palette.
    func subtitle(kindTitle: String?) -> String {
        let scope = FilterSummary.compactScope(namespaces.sorted(), namespaced: true)
        return [context, kindTitle ?? resource, scope, filter.isEmpty ? nil : "“\(filter)”"].compactMap { $0 }.joined(separator: " · ")
    }
}

extension AppSettingsStore {
    var savedViews: [SavedView] { settings.savedViews }

    func save(_ view: SavedView) {
        update { settings in
            if let index = settings.savedViews.firstIndex(where: { $0.id == view.id }) {
                settings.savedViews[index] = view
            } else {
                settings.savedViews.append(view)
            }
        }
    }

    func renameView(_ id: SavedView.ID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update { settings in
            guard let index = settings.savedViews.firstIndex(where: { $0.id == id }) else { return }
            settings.savedViews[index].name = trimmed
        }
    }

    func deleteView(_ id: SavedView.ID) {
        update { $0.savedViews.removeAll { $0.id == id } }
    }
}
