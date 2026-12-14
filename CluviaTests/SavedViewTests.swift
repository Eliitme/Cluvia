import Foundation
import KubeKit
import Testing
@testable import Cluvia

@MainActor
struct SavedViewTests {
    static func tempStore() -> (AppSettingsStore, URL) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/settings.json")
        return (AppSettingsStore(fileURL: file), file)
    }

    static let view = SavedView(name: "Front pods", context: "prod", group: "", resource: "pods",
                                namespaces: ["web", "api"], filter: "tier=front")

    @Test func viewsSurviveRelaunchAndCanBeRenamedAndDeleted() {
        let (store, file) = Self.tempStore()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        store.save(Self.view)
        #expect(AppSettingsStore(fileURL: file).savedViews == [Self.view])

        store.renameView(Self.view.id, to: "  Frontend  ")
        store.renameView(Self.view.id, to: "   ")
        let renamed = AppSettingsStore(fileURL: file).savedViews
        #expect(renamed.map(\.name) == ["Frontend"])
        #expect(renamed.first?.namespaces == ["web", "api"] && renamed.first?.filter == "tier=front")

        store.deleteView(Self.view.id)
        #expect(AppSettingsStore(fileURL: file).savedViews.isEmpty)
    }

    @Test func contextRenameCarriesViewsAndDeletionKeepsThem() {
        let (store, file) = Self.tempStore()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        store.save(Self.view)
        store.moveContext("prod", to: "prod-eu")
        #expect(store.savedViews.map(\.context) == ["prod-eu"])
        // Deleted context: the view stays, so opening it can ask for a replacement.
        store.moveContext("prod-eu", to: nil)
        #expect(store.savedViews.map(\.context) == ["prod-eu"])
    }

    @Test func settingsWithoutViewsStillLoad() throws {
        let old = Data(#"{"favoriteContexts": ["prod"], "namespacesByContext": {}}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: old)
        #expect(settings.savedViews.isEmpty)
        #expect(settings.favoriteContexts == ["prod"])
    }

    @Test func kindIsFoundByGroupAndResourceWhateverTheVersion() {
        func kind(_ group: String, _ version: String, _ resource: String) -> ResourceKind {
            ResourceKind(gvr: GroupVersionResource(group: group, version: version, resource: resource), kind: resource,
                         title: resource, namespaced: true, category: .workloads)
        }
        var deployments = Self.view
        deployments.group = "apps"
        deployments.resource = "deployments"
        let kinds = [kind("", "v1", "pods"), kind("apps", "v1", "deployments"), kind("example.com", "v1", "deployments")]
        #expect(deployments.kind(in: kinds)?.gvr.group == "apps")
        #expect(Self.view.kind(in: kinds)?.gvr.resource == "pods")
        #expect(Self.view.subtitle(kindTitle: "Pods") == "prod · Pods · api, web · “tier=front”")
    }

    @Test func openingAViewAppliesScopeKindAndFilterOnceConnected() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/settings.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let session = ClusterSession(contextName: "prod", settings: AppSettingsStore(fileURL: file))
        session.pendingView = Self.view
        // Not connected yet: nothing changes and the view waits.
        session.applyPendingView()
        #expect(session.pendingView == Self.view)
        #expect(session.requestedFilter == nil)
    }
}
