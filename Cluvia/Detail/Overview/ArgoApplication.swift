import Foundation
import KubeKit

/// What an Argo CD Application reports, read from the object alone: the revision it wants and the one it synced,
/// its sync and health status (separate: "Synced" only means the cluster matches Git, not that it works), the
/// last sync operation, where it deploys, and the health of each resource it manages.
struct ArgoApplication {
    struct Source: Hashable {
        let repo: String
        let path: String?
        let targetRevision: String?
    }

    struct Resource: Hashable, Identifiable {
        let group: String
        let version: String
        let kind: String
        let namespace: String?
        let name: String
        let sync: String?
        let health: String?
        let healthMessage: String?

        var id: String { "\(group)/\(kind)/\(namespace ?? "")/\(name)" }
        var apiVersion: String { group.isEmpty ? version : "\(group)/\(version)" }
        var title: String { "\(kind)/\(name)" }
    }

    enum Destination: Equatable {
        /// The cluster this Application object lives in (Argo CD's `in-cluster`, or the same API server).
        case thisCluster(namespace: String?)
        /// Another cluster: its resources cannot be read through this connection.
        case otherCluster(server: String?, name: String?, namespace: String?)
    }

    static let inClusterServer = "https://kubernetes.default.svc"
    /// Worst first: the resource to look at when the Application is not healthy.
    static let healthRank = ["Degraded": 0, "Missing": 1, "Progressing": 2, "Suspended": 3, "Unknown": 4]

    let sources: [Source]
    let syncedRevisions: [String]
    let sync: String?
    let health: String?
    let healthMessage: String?
    let operationPhase: String?
    let operationMessage: String?
    let operationFinished: Date?
    let destination: Destination
    let resources: [Resource]

    /// `clusterServer` is the API server URL of the connection the object was read through.
    init(_ json: JSONValue, clusterServer: String?) {
        let spec = json["spec"], status = json["status"]
        let sourceList = spec?["sources"]?.arrayValue ?? spec?["source"].map { [$0] } ?? []
        sources = sourceList.compactMap { source in
            source["repoURL"]?.stringValue.map {
                Source(repo: $0, path: source["path"]?.stringValue ?? source["chart"]?.stringValue,
                       targetRevision: source["targetRevision"]?.stringValue)
            }
        }
        let revisions = status?[path: "sync", "revisions"]?.arrayValue?.compactMap(\.stringValue) ?? []
        syncedRevisions = revisions.isEmpty ? [status?[path: "sync", "revision"]?.stringValue].compactMap { $0 } : revisions
        sync = status?[path: "sync", "status"]?.stringValue
        health = status?[path: "health", "status"]?.stringValue
        healthMessage = status?[path: "health", "message"]?.stringValue
        operationPhase = status?[path: "operationState", "phase"]?.stringValue
        operationMessage = status?[path: "operationState", "message"]?.stringValue
        operationFinished = status?[path: "operationState", "finishedAt"]?.stringValue.flatMap(KubeTimestamp.parse)
        destination = Self.destination(spec?["destination"], clusterServer: clusterServer)
        resources = (status?["resources"]?.arrayValue ?? []).compactMap { item in
            guard let kind = item["kind"]?.stringValue, let name = item["name"]?.stringValue else { return nil }
            return Resource(group: item["group"]?.stringValue ?? "", version: item["version"]?.stringValue ?? "v1", kind: kind,
                            namespace: item["namespace"]?.stringValue, name: name, sync: item["status"]?.stringValue,
                            health: item[path: "health", "status"]?.stringValue,
                            healthMessage: item[path: "health", "message"]?.stringValue)
        }
    }

    static func destination(_ json: JSONValue?, clusterServer: String?) -> Destination {
        let server = json?["server"]?.stringValue, name = json?["name"]?.stringValue
        let namespace = json?["namespace"]?.stringValue
        let here = server.map { normalized($0) == normalized(inClusterServer) || clusterServer.map(normalized) == normalized($0) }
            ?? (name == "in-cluster")
        return here ? .thisCluster(namespace: namespace) : .otherCluster(server: server, name: name, namespace: namespace)
    }

    /// Server URLs compare without a trailing slash or letter case.
    static func normalized(_ server: String) -> String {
        var text = server.lowercased()
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// Resources that are not healthy, worst first; an unhealthy Application without any lists nothing.
    var unhealthy: [Resource] {
        resources.filter { Self.healthRank[$0.health ?? ""] != nil }
            .sorted { Self.healthRank[$0.health ?? ""]! < Self.healthRank[$1.health ?? ""]! }
    }

    /// Short revision as Argo CD shows it: the first seven characters of a commit SHA, a tag or branch as is.
    static func shortRevision(_ revision: String) -> String {
        revision.count == 40 && revision.allSatisfy(\.isHexDigit) ? String(revision.prefix(7)) : revision
    }
}
