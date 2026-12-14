import Foundation
import KubeKit

/// Compares the pod template of two workloads, e.g. one Deployment in staging and in production: per container its
/// image, command and arguments, environment (values and where references point), probes and resources. Fields
/// that only reflect where and when an object was created (uid, resourceVersion, timestamps, status) are not part
/// of it, so two objects created from the same spec compare equal.
enum WorkloadComparison {
    struct Row: Hashable, Identifiable {
        /// "container app", "init container migrate", or "pod".
        let scope: String
        let field: String
        let left: String?
        let right: String?

        var id: String { "\(scope)#\(field)" }
        var differs: Bool { left != right }
    }

    /// One side of a comparison: which cluster, and which object in it.
    struct Side: Sendable {
        let client: DynamicClient
        let key: ObjectKey
    }

    /// Reads both workloads with a GET each, nothing else: comparing never changes either cluster.
    static func fetch(_ gvr: GroupVersionResource, _ left: Side, _ right: Side) async throws -> (left: JSONValue, right: JSONValue) {
        async let a = left.client.get(gvr, name: left.key.name, namespace: left.key.namespace)
        async let b = right.client.get(gvr, name: right.key.name, namespace: right.key.namespace)
        return try await (a.json, b.json)
    }

    static func rows(_ left: JSONValue, _ right: JSONValue) -> [Row] {
        let leftSpec = left[path: "spec", "template", "spec"], rightSpec = right[path: "spec", "template", "spec"]
        var rows: [Row] = []
        for (key, label) in [("initContainers", "init container"), ("containers", "container")] {
            let leftContainers = containers(leftSpec?[key]), rightContainers = containers(rightSpec?[key])
            let names = leftContainers.map(\.name) + rightContainers.map(\.name).filter { name in !leftContainers.contains { $0.name == name } }
            for name in names {
                let a = leftContainers.first { $0.name == name }?.fields ?? [:], b = rightContainers.first { $0.name == name }?.fields ?? [:]
                let fields = a.keys.sorted { fieldOrder($0, $1) } + b.keys.filter { a[$0] == nil }.sorted { fieldOrder($0, $1) }
                rows += fields.map { Row(scope: "\(label) \(name)", field: $0, left: a[$0], right: b[$0]) }
            }
        }
        return rows
    }

    /// No differences in any compared field.
    static func equivalent(_ rows: [Row]) -> Bool { !rows.contains(where: \.differs) }

    /// The manifest as compared in full. Without generated fields it drops what the server fills in, the revision
    /// annotation, the last-applied copy and the namespace (which was chosen to differ).
    static func manifest(_ object: JSONValue, includeGenerated: Bool) -> JSONValue {
        guard !includeGenerated else { return object }
        guard case var .object(fields) = ResourceApplier.prepared(object) else { return object }
        if case var .object(metadata)? = fields["metadata"] {
            metadata["namespace"] = nil
            if case var .object(annotations)? = metadata["annotations"] {
                for key in ["deployment.kubernetes.io/revision", "kubectl.kubernetes.io/last-applied-configuration"] {
                    annotations[key] = nil
                }
                metadata["annotations"] = annotations.isEmpty ? nil : .object(annotations)
            }
            fields["metadata"] = .object(metadata)
        }
        return .object(fields)
    }

    // MARK: Fields of one container

    private static let order = ["image", "command", "args", "envFrom", "env", "livenessProbe", "readinessProbe", "startupProbe",
                                "requests", "limits"]

    private static func fieldOrder(_ a: String, _ b: String) -> Bool {
        let rank = { (field: String) in order.firstIndex { field == $0 || field.hasPrefix("\($0) ") } ?? order.count }
        return (rank(a), a) < (rank(b), b)
    }

    private static func containers(_ list: JSONValue?) -> [(name: String, fields: [String: String])] {
        (list?.arrayValue ?? []).compactMap { container in
            guard let name = container["name"]?.stringValue else { return nil }
            return (name, fields(of: container))
        }
    }

    static func fields(of container: JSONValue) -> [String: String] {
        var fields: [String: String] = [:]
        fields["image"] = container["image"]?.stringValue
        for key in ["command", "args"] {
            if let items = container[key]?.arrayValue { fields[key] = items.map { $0.stringValue ?? canonical($0) }.joined(separator: " ") }
        }
        for item in container["env"]?.arrayValue ?? [] {
            guard let name = item["name"]?.stringValue else { continue }
            fields["env \(name)"] = item["value"]?.stringValue ?? item["valueFrom"].map(reference) ?? ""
        }
        let envFrom = (container["envFrom"]?.arrayValue ?? []).map { source in
            let prefix = source["prefix"]?.stringValue.map { " (prefix \($0))" } ?? ""
            if let name = source[path: "configMapRef", "name"]?.stringValue { return "ConfigMap \(name)\(prefix)" }
            if let name = source[path: "secretRef", "name"]?.stringValue { return "Secret \(name)\(prefix)" }
            return canonical(source)
        }
        if !envFrom.isEmpty { fields["envFrom"] = envFrom.joined(separator: ", ") }
        for probe in ["livenessProbe", "readinessProbe", "startupProbe"] {
            fields[probe] = container[probe].map(canonical)
        }
        for kind in ["requests", "limits"] {
            for (resource, amount) in container[path: "resources", kind]?.objectValue ?? [:] {
                fields["\(kind) \(resource)"] = amount.stringValue ?? canonical(amount)
            }
        }
        return fields
    }

    /// Where an environment variable comes from, e.g. "Secret db-credentials, key password".
    static func reference(_ valueFrom: JSONValue) -> String {
        if let ref = valueFrom["secretKeyRef"] {
            return "Secret \(ref["name"]?.stringValue ?? "?"), key \(ref["key"]?.stringValue ?? "?")"
        }
        if let ref = valueFrom["configMapKeyRef"] {
            return "ConfigMap \(ref["name"]?.stringValue ?? "?"), key \(ref["key"]?.stringValue ?? "?")"
        }
        if let path = valueFrom[path: "fieldRef", "fieldPath"]?.stringValue { return "field \(path)" }
        if let resource = valueFrom[path: "resourceFieldRef", "resource"]?.stringValue { return "resource \(resource)" }
        return canonical(valueFrom)
    }

    /// Compact JSON with sorted keys, so equal values print the same.
    static func canonical(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
