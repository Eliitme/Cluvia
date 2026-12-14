import Foundation
import KubeKit

/// Follows an unhealthy resource of an Argo CD Application down to the pod that holds it back: a Deployment to its
/// newest ReplicaSet to that set's pods, other workloads straight to their pods. Each step says what is wrong
/// there; the pod step adds its warning events. Reads only.
struct ArgoRolloutTrace {
    struct Step: Identifiable {
        let kind: String
        let apiVersion: String
        let namespace: String?
        let name: String
        let summary: String
        let problems: [String]

        var id: String { "\(kind)/\(name)" }
    }

    var steps: [Step] = []
    /// Why the trace stopped early: the kind is not served, the object is gone, or reading it is not allowed.
    var stopped: String?
    /// The pod reached, if any; its newest warning events come along.
    var pod: Unstructured?
    var events: [Unstructured] = []

    // MARK: Reading the objects

    /// Items of a list carry no kind or apiVersion, so the caller names them.
    static func step(for object: Unstructured, kind: String, apiVersion: String, summary: String, problems: [String]) -> Step {
        Step(kind: kind, apiVersion: apiVersion, namespace: object.namespace, name: object.name, summary: summary, problems: problems)
    }

    /// Conditions that are not as they should be, e.g. "Progressing: ProgressDeadlineExceeded – ReplicaSet … has
    /// timed out progressing." (`ReplicaFailure` and the like are bad when true, the rest when false).
    static func failingConditions(_ object: Unstructured) -> [String] {
        (object.json[path: "status", "conditions"]?.arrayValue ?? []).compactMap { condition in
            guard let type = condition["type"]?.stringValue, let status = condition["status"]?.stringValue else { return nil }
            let badWhenTrue = ["ReplicaFailure", "Failed", "DisruptionTarget"].contains(type)
            guard badWhenTrue ? status == "True" : status == "False" else { return nil }
            let reason = condition["reason"]?.stringValue, message = condition["message"]?.stringValue
            return "\(type): " + [reason, message].compactMap { $0 }.joined(separator: " – ")
        }
    }

    static func workloadSummary(_ object: Unstructured) -> String {
        let status = object.json["status"]
        let wanted = object.json[path: "spec", "replicas"]?.intValue ?? status?["desiredNumberScheduled"]?.intValue ?? 1
        let ready = status?["readyReplicas"]?.intValue ?? status?["numberReady"]?.intValue ?? 0
        var parts = ["\(ready)/\(wanted) ready"]
        if let updated = status?["updatedReplicas"]?.intValue { parts.append("\(updated) updated") }
        if let revision = object.annotations["deployment.kubernetes.io/revision"] { parts.append("revision \(revision)") }
        return parts.joined(separator: " · ")
    }

    /// The ReplicaSet the Deployment is rolling out: the highest revision among those it owns.
    static func newestReplicaSet(_ replicaSets: [Unstructured]) -> Unstructured? {
        replicaSets.max { revision($0) < revision($1) }
    }

    static func revision(_ replicaSet: Unstructured) -> Int {
        Int(replicaSet.annotations["deployment.kubernetes.io/revision"] ?? "") ?? 0
    }

    /// What keeps a pod from serving: containers in trouble (with how they last ended), then failing conditions.
    static func podProblems(_ pod: Unstructured, now: Date = Date()) -> [String] {
        let containers = ContainerHealth.all(in: pod.json).filter(\.needsAttention).map { container in
            ["\(container.name): \(container.summary)", container.lastTerminationText(now: now)].compactMap { $0 }
                .joined(separator: ". ")
        }
        return containers + failingConditions(pod)
    }

    /// The pod to show: one with a container in trouble, else one that is not ready, else the first.
    static func blockingPod(_ pods: [Unstructured]) -> Unstructured? {
        pods.first { pod in ContainerHealth.all(in: pod.json).contains(where: \.needsAttention) }
            ?? pods.first { !failingConditions($0).isEmpty }
            ?? pods.first
    }

    static func stopReason(_ error: Error, reading what: String, namespace: String?) -> String {
        let scope = namespace.map { " in \($0)" } ?? ""
        switch (error as? KubeAPIError)?.statusCode {
        case 403: return "Not allowed to read \(what)\(scope)."
        case 404: return "\(what) not found\(scope): it was deleted or not created yet."
        default: return "Cannot read \(what)\(scope): \(error.localizedDescription)"
        }
    }

    // MARK: Following the chain

    /// `kind(_:_:)` looks a kind up in this cluster's discovery (nil when it is not served, e.g. a missing CRD).
    @MainActor
    static func follow(_ resource: ArgoApplication.Resource, client: DynamicClient,
                       kind: (_ kind: String, _ apiVersion: String) -> ResourceKind?) async -> ArgoRolloutTrace {
        var trace = ArgoRolloutTrace()
        guard let served = kind(resource.kind, resource.apiVersion) else {
            let group = resource.group.isEmpty ? "" : " (\(resource.group))"
            trace.stopped = "\(resource.kind)\(group) is not served by this cluster: its CustomResourceDefinition is not installed."
            return trace
        }
        let object: Unstructured
        do {
            object = try await client.get(served.gvr, name: resource.name, namespace: resource.namespace)
        } catch {
            trace.stopped = stopReason(error, reading: resource.title, namespace: resource.namespace)
            return trace
        }
        let isWorkload = ["Deployment", "StatefulSet", "DaemonSet", "ReplicaSet"].contains(resource.kind) && resource.group == "apps"
            || resource.kind == "Job" && resource.group == "batch"
        trace.steps.append(step(for: object, kind: resource.kind, apiVersion: resource.apiVersion, summary: isWorkload ? workloadSummary(object) : resource.health ?? "",
                                problems: failingConditions(object) + [resource.healthMessage].compactMap { $0 }))

        var podOwner: (object: Unstructured, kind: String)?
        if resource.kind == "Pod", resource.group.isEmpty {
            trace.pod = object
        } else if resource.kind == "Deployment", resource.group == "apps" {
            guard let replicaSets = kind("ReplicaSet", "apps/v1") else { return trace }
            do {
                let listed = try await client.list(replicaSets.gvr, namespace: object.namespace,
                                                   options: ListOptions(labelSelector: OwnedObjects.labelSelector(of: object))).items
                guard let newest = newestReplicaSet(OwnedObjects.owned(listed, by: object.uid ?? "")) else {
                    trace.stopped = "The Deployment has no ReplicaSet yet."
                    return trace
                }
                trace.steps.append(step(for: newest, kind: "ReplicaSet", apiVersion: "apps/v1", summary: workloadSummary(newest),
                                        problems: failingConditions(newest)))
                podOwner = (newest, "ReplicaSet")
            } catch {
                trace.stopped = stopReason(error, reading: "ReplicaSets", namespace: object.namespace)
                return trace
            }
        } else if isWorkload {
            podOwner = (object, resource.kind)
        }

        if let (owner, ownerKind) = podOwner {
            do {
                let listed = try await client.list(.pods, namespace: owner.namespace,
                                                   options: ListOptions(labelSelector: OwnedObjects.labelSelector(of: owner))).items
                guard let pod = blockingPod(OwnedObjects.owned(listed, by: owner.uid ?? "")) else {
                    trace.stopped = "No pods: \(ownerKind)/\(owner.name) has not created any yet."
                    return trace
                }
                trace.pod = pod
            } catch {
                trace.stopped = stopReason(error, reading: "Pods", namespace: owner.namespace)
                return trace
            }
        }

        guard let pod = trace.pod else { return trace }
        let podStep = step(for: pod, kind: "Pod", apiVersion: "v1", summary: pod.json[path: "status", "phase"]?.stringValue ?? "", problems: podProblems(pod))
        // An Application that manages the pod itself has it as its only step.
        if podOwner == nil { trace.steps[0] = podStep } else { trace.steps.append(podStep) }
        if let uid = pod.uid,
           let listed = try? await client.list(.events, namespace: pod.namespace, options: ListOptions(fieldSelector: "involvedObject.uid=\(uid)")) {
            trace.events = listed.items.filter { $0.json["type"]?.stringValue == "Warning" }
                .sorted { ResourceDetailModel.lastSeen($0) > ResourceDetailModel.lastSeen($1) }
        }
        return trace
    }
}
