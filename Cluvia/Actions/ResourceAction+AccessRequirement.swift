import Foundation
import KubeKit

/// A permission checked in one namespace; `namespace` nil means cluster-scoped, or all namespaces.
struct ScopedRequirement: Hashable {
    let requirement: AccessRequirement
    let namespace: String?
}

extension ResourceAction {
    /// The permissions the API server checks when this action runs on `key`. Mirrors the requests the action sends.
    /// `connectVerbs` are the verbs checked on `pods/exec` and `pods/portforward`, which differ by server version.
    /// No `default`: a new action must state what it needs before it compiles.
    func accessRequirements(kind: ResourceKind, key: ObjectKey, connectVerbs: [String]) -> [ScopedRequirement] {
        let namespace = kind.namespaced ? key.namespace : nil
        let group = kind.gvr.group, resource = kind.gvr.resource
        func on(_ verb: String) -> ScopedRequirement {
            ScopedRequirement(requirement: AccessRequirement(verb: verb, group: group, resource: resource, name: key.name), namespace: namespace)
        }
        func pods(_ verb: String, _ subresource: String? = nil, name: String? = nil, in podNamespace: String? = namespace) -> ScopedRequirement {
            ScopedRequirement(requirement: AccessRequirement(verb: verb, resource: "pods", subresource: subresource, name: name), namespace: podNamespace)
        }
        func connect(_ subresource: String, name: String? = nil, in podNamespace: String? = namespace) -> [ScopedRequirement] {
            connectVerbs.map { pods($0, subresource, name: name, in: podNamespace) }
        }
        switch self {
        case .logs:
            return kind.gvr == .pods ? [pods("get", "log", name: key.name)] : [pods("list"), pods("get", "log")]
        case .shell:
            return connect("exec", name: key.name)
        case .portForward:
            switch kind.kind {
            case "Pod": return connect("portforward", name: key.name)
            // The Service's EndpointSlices pick the pod; a Deployment's pods are listed by its selector.
            case "Service":
                let slices = AccessRequirement(verb: "list", group: "discovery.k8s.io", resource: "endpointslices")
                return [on("get"), ScopedRequirement(requirement: slices, namespace: namespace)] + connect("portforward")
            default: return [on("get"), pods("list")] + connect("portforward")
            }
        case .compare, .rolloutHistory:
            return []
        case .edit, .scale, .restart, .pause, .resume, .cordon, .uncordon:
            return [on("patch")]
        case .trigger:
            return [ScopedRequirement(requirement: AccessRequirement(verb: "create", group: "batch", resource: "jobs"), namespace: namespace)]
        case .drain:
            // Evictions are sent in each pod's own namespace, unknown until the node's pods are listed; the server
            // decides those one by one.
            return [on("patch"), pods("list", in: nil)]
        case .nodeShell:
            return [pods("create", in: NodeShellPod.namespace)] + connect("exec", in: NodeShellPod.namespace)
        case .delete:
            return [on("delete")]
        }
    }

    /// Exec and port-forward open a WebSocket with a GET, authorized as `get`. From 1.35 the API server also checks
    /// `create`, the verb the older SPDY POST was authorized with. Unknown versions get the smaller set, so no
    /// action is disabled on a guess.
    static func connectVerbs(serverVersion: String?) -> [String] {
        let parts = (serverVersion ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "v")).split(separator: ".")
        guard parts.count >= 2, parts[0] == "1", let minor = Int(parts[1].prefix { $0.isNumber }) else { return ["get"] }
        return minor >= 35 ? ["create", "get"] : ["get"]
    }
}
