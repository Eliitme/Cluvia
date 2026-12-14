import KubeKit
import SwiftUI

/// Extra overview sections for the kinds people inspect most. Fields are read straight from the object JSON.
struct KindSpecificSections: View {
    let object: Unstructured
    @Binding var revealSecrets: Bool
    /// Logs or shell for one container of a pod.
    var onContainerAction: (ContainerRequest) -> Void = { _ in }

    var body: some View {
        switch object.kind {
        case "Pod": PodSection(json: object.json, onContainerAction: onContainerAction)
        case "Deployment", "StatefulSet", "DaemonSet", "ReplicaSet": WorkloadSection(json: object.json)
        case "Node": NodeSection(json: object.json)
        case "Service": ServiceSection(json: object.json)
        case "Secret", "ConfigMap": DataSection(json: object.json, secret: object.kind == "Secret", reveal: $revealSecrets)
        case "Ingress": IngressSection(json: object.json)
        case "PersistentVolumeClaim": ClaimSection(json: object.json)
        case "HorizontalPodAutoscaler": AutoscalerSection(json: object.json)
        default: EmptyView()
        }
    }
}

/// Display text of a JSON field, nil when absent or empty.
func jsonText(_ value: JSONValue?) -> String? {
    value.map(\.displayText).flatMap { $0.isEmpty ? nil : $0 }
}

/// Logs or shell for one container, from the pod inspector.
struct ContainerRequest: Equatable {
    let action: ResourceAction
    let container: String
    /// Logs of the instance before the last restart.
    var previous = false
}

struct PodSection: View {
    let json: JSONValue
    let onContainerAction: (ContainerRequest) -> Void

    var body: some View {
        DetailSection("Pod") {
            DetailRow("Phase", value: jsonText(json[path: "status", "phase"]))
            DetailRow("Node", value: jsonText(json[path: "spec", "nodeName"]))
            DetailRow("Pod IP", value: jsonText(json[path: "status", "podIP"]))
            DetailRow("QoS Class", value: jsonText(json[path: "status", "qosClass"]))
            DetailRow("Service Account", value: jsonText(json[path: "spec", "serviceAccountName"]))
        }
        let images = Dictionary(
            ((json[path: "spec", "containers"]?.arrayValue ?? []) + (json[path: "spec", "initContainers"]?.arrayValue ?? []))
                .compactMap { spec in spec["name"]?.stringValue.map { ($0, spec["image"]?.stringValue ?? "") } },
            uniquingKeysWith: { first, _ in first }
        )
        DetailSection("Containers") {
            ForEach(ContainerHealth.all(in: json), id: \.name) { health in
                ContainerRow(health: health, image: images[health.name] ?? "", onContainerAction: onContainerAction)
            }
        }
    }
}

/// One container: image, current state, why the previous instance ended, and the logs that explain it.
private struct ContainerRow: View {
    let health: ContainerHealth
    let image: String
    let onContainerAction: (ContainerRequest) -> Void

    var body: some View {
        DetailRow(health.isInit ? "\(health.name) (init)" : health.name) {
            Text(image).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            Label(health.summary, systemImage: health.needsAttention ? "exclamationmark.triangle.fill" : "circle.fill")
                .labelStyle(StatusLabelStyle(tint: health.needsAttention ? .orange : (health.ready ? .green : .secondary)))
                .font(.caption)
            if let message = health.message {
                Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
            }
            if let last = health.lastTerminationText() {
                Text(last).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Logs") { onContainerAction(ContainerRequest(action: .logs, container: health.name)) }
                    .help(health.currentInstanceEnded ? "Output of the instance that ended" : "Output of the running instance")
                if health.offersPreviousLogs {
                    Button("Previous Logs") {
                        onContainerAction(ContainerRequest(action: .logs, container: health.name, previous: true))
                    }
                    .help("Logs of the instance that ended before the last restart")
                }
                if health.state == "running" {
                    Button("Shell") { onContainerAction(ContainerRequest(action: .shell, container: health.name)) }
                }
            }
            .buttonStyle(.link)
            .font(.caption)
        }
    }
}

/// Small coloured icon in front of secondary text.
private struct StatusLabelStyle: LabelStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.foregroundStyle(tint).imageScale(.small)
            configuration.title.foregroundStyle(.secondary)
        }
    }
}

struct WorkloadSection: View {
    let json: JSONValue

    var body: some View {
        DetailSection("Replicas") {
            DetailRow("Desired", value: jsonText(json[path: "spec", "replicas"] ?? json[path: "status", "desiredNumberScheduled"]))
            DetailRow("Ready", value: jsonText(json[path: "status", "readyReplicas"] ?? json[path: "status", "numberReady"]) ?? "0")
            DetailRow("Updated", value: jsonText(json[path: "status", "updatedReplicas"] ?? json[path: "status", "updatedNumberScheduled"]))
            DetailRow("Available", value: jsonText(json[path: "status", "availableReplicas"] ?? json[path: "status", "numberAvailable"]))
            DetailRow("Strategy", value: jsonText(json[path: "spec", "strategy", "type"] ?? json[path: "spec", "updateStrategy", "type"]))
            DetailRow("Selector", value: json[path: "spec", "selector", "matchLabels"]?.objectValue.map {
                $0.map { "\($0.key)=\($0.value.displayText)" }.sorted().joined(separator: ", ")
            })
        }
    }
}

struct NodeSection: View {
    let json: JSONValue

    var body: some View {
        DetailSection("Node") {
            DetailRow("Kubelet", value: jsonText(json[path: "status", "nodeInfo", "kubeletVersion"]))
            DetailRow("OS Image", value: jsonText(json[path: "status", "nodeInfo", "osImage"]))
            DetailRow("Runtime", value: jsonText(json[path: "status", "nodeInfo", "containerRuntimeVersion"]))
            DetailRow("Addresses", value: (json[path: "status", "addresses"]?.arrayValue ?? []).compactMap {
                guard let type = $0["type"]?.stringValue, let address = $0["address"]?.stringValue else { return nil }
                return "\(type): \(address)"
            }.joined(separator: "\n"))
            ForEach(["cpu", "memory", "pods"], id: \.self) { resource in
                DetailRow(resource.capitalized, value: "\(jsonText(json[path: "status", "allocatable", resource]) ?? "?") allocatable of \(jsonText(json[path: "status", "capacity", resource]) ?? "?")")
            }
            DetailRow("Taints", value: (json[path: "spec", "taints"]?.arrayValue ?? []).map {
                "\(jsonText($0["key"]) ?? "")=\(jsonText($0["value"]) ?? ""):\(jsonText($0["effect"]) ?? "")"
            }.joined(separator: "\n"))
        }
    }
}

struct ServiceSection: View {
    let json: JSONValue

    var body: some View {
        DetailSection("Service") {
            DetailRow("Type", value: jsonText(json[path: "spec", "type"]))
            DetailRow("Cluster IP", value: jsonText(json[path: "spec", "clusterIP"]))
            DetailRow("Ports", value: (json[path: "spec", "ports"]?.arrayValue ?? []).map {
                let target = jsonText($0["targetPort"]).map { " → \($0)" } ?? ""
                return "\(jsonText($0["name"]).map { "\($0): " } ?? "")\(jsonText($0["port"]) ?? "")/\(jsonText($0["protocol"]) ?? "TCP")\(target)"
            }.joined(separator: "\n"))
            DetailRow("Selector", value: json[path: "spec", "selector"]?.objectValue.map {
                $0.map { "\($0.key)=\($0.value.displayText)" }.sorted().joined(separator: ", ")
            })
        }
    }
}
