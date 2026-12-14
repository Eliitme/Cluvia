import KubeKit

/// The path from a Service port to the endpoints behind it, read from the Service and its EndpointSlices the same
/// way kube-proxy routes: a slice port with the service port's name gives each endpoint's actual port number.
struct ServiceBackends: Equatable {
    struct Endpoint: Equatable, Hashable {
        let address: String
        let port: Int?
        /// Ready receives traffic; serving but not ready is a pod being drained (terminating).
        let ready: Bool
        let terminating: Bool
        /// The object behind the address, when the slice names one (normally a Pod). Manually managed slices and
        /// external backends often have none; they still receive traffic and stay listed.
        let targetKind: String?
        let targetName: String?
        let targetNamespace: String?
        let node: String?

        var podName: String? { targetKind == "Pod" ? targetName : nil }

        /// Readiness in words, so it never depends on color.
        var state: String {
            if terminating { return "terminating" }
            return ready ? "ready" : "not ready"
        }
    }

    struct Route: Equatable {
        let name: String?
        let port: Int
        let proto: String
        /// As written in the Service: a number or a container port name.
        let targetPort: String
        let endpoints: [Endpoint]

        /// "http 80/TCP → 8080".
        var title: String {
            "\(name.map { "\($0) " } ?? "")\(port)/\(proto) → \(targetPort)"
        }
    }

    let routes: [Route]
    /// Without a selector the control plane keeps no endpoints for the Service; whoever created it manages them.
    let selectorless: Bool

    init(service: JSONValue, slices: [Unstructured]) {
        selectorless = (service[path: "spec", "selector"]?.objectValue ?? [:]).isEmpty
        routes = (service[path: "spec", "ports"]?.arrayValue ?? []).compactMap { spec in
            guard let port = spec["port"]?.intValue else { return nil }
            let name = spec["name"]?.stringValue
            return Route(
                name: name, port: Int(port), proto: spec["protocol"]?.stringValue ?? "TCP",
                targetPort: spec["targetPort"]?.displayText ?? String(port),
                endpoints: Self.endpoints(portName: name, slices: slices)
            )
        }
    }

    private static func endpoints(portName: String?, slices: [Unstructured]) -> [Endpoint] {
        slices.flatMap { slice -> [Endpoint] in
            let ports = slice.json["ports"]?.arrayValue ?? []
            // A slice port carries the service port's name; an unnamed service port is the slice's only port.
            let match = ports.first { $0["name"]?.stringValue == portName } ?? (ports.count == 1 ? ports.first : nil)
            guard match != nil || ports.isEmpty else { return [] }
            let number = match?["port"]?.intValue.map(Int.init)
            return (slice.json["endpoints"]?.arrayValue ?? []).map { endpoint in
                let conditions = endpoint["conditions"]
                let target = endpoint["targetRef"]
                return Endpoint(
                    address: (endpoint["addresses"]?.arrayValue ?? []).compactMap(\.stringValue).joined(separator: ", "),
                    port: number,
                    // An absent condition means ready, as for kube-proxy.
                    ready: conditions?["ready"] != .bool(false),
                    terminating: conditions?["terminating"] == .bool(true),
                    targetKind: target?["kind"]?.stringValue, targetName: target?["name"]?.stringValue,
                    targetNamespace: target?["namespace"]?.stringValue, node: endpoint["nodeName"]?.stringValue
                )
            }
        }
    }

    /// Endpoints of all ports, each address once.
    var distinctEndpoints: [Endpoint] {
        var seen = Set<String>()
        return routes.flatMap(\.endpoints).filter { seen.insert($0.address).inserted }
    }

    /// "2 of 3 endpoints ready", "No endpoints".
    var summary: String {
        let all = distinctEndpoints
        guard !all.isEmpty else { return "No endpoints" }
        return "\(all.filter(\.ready).count) of \(all.count) endpoint\(all.count == 1 ? "" : "s") ready"
    }
}
