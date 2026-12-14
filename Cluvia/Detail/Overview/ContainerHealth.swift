import Foundation
import KubeKit

/// One container's state as the kubelet reports it: what it is doing now, why its previous instance ended, and so
/// whether "previous" logs exist. Drives the pod inspector and which container a pod's Logs action opens.
struct ContainerHealth: Equatable {
    struct Termination: Equatable {
        let reason: String?
        let exitCode: Int64?
        let finishedAt: Date?
    }

    let name: String
    let isInit: Bool
    /// running, waiting or terminated; "unknown" until the kubelet reports.
    let state: String
    let reason: String?
    let message: String?
    /// Exit code of the current instance when it has terminated.
    let exitCode: Int64?
    let ready: Bool
    let restartCount: Int
    /// The instance before the current one. The API serves its logs with `previous=true`.
    let lastTermination: Termination?

    /// Waiting reasons that are part of a normal start.
    private static let routineWaits: Set<String> = ["ContainerCreating", "PodInitializing"]

    init(name: String, isInit: Bool = false, status: JSONValue?) {
        self.name = name
        self.isInit = isInit
        let current = status?["state"]?.objectValue?.first
        state = current?.key ?? "unknown"
        reason = current?.value["reason"]?.stringValue
        message = current?.value["message"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        exitCode = current?.value["exitCode"]?.intValue
        ready = status?["ready"] == .bool(true)
        restartCount = Int(status?["restartCount"]?.intValue ?? 0)
        lastTermination = status?[path: "lastState", "terminated"].map {
            Termination(reason: $0["reason"]?.stringValue, exitCode: $0["exitCode"]?.intValue,
                        finishedAt: $0["finishedAt"]?.stringValue.flatMap(KubeTimestamp.parse))
        }
    }

    /// Containers of a pod in inspector order: init containers that have not finished cleanly (they block the
    /// rest), then the regular containers.
    static func all(in pod: JSONValue) -> [ContainerHealth] {
        func list(_ specKey: String, _ statusKey: String, isInit: Bool) -> [ContainerHealth] {
            let statuses = pod[path: "status", statusKey]?.arrayValue ?? []
            return (pod[path: "spec", specKey]?.arrayValue ?? []).compactMap { $0["name"]?.stringValue }.map { name in
                ContainerHealth(name: name, isInit: isInit, status: statuses.first { $0["name"]?.stringValue == name })
            }
        }
        let blockingInit = list("initContainers", "initContainerStatuses", isInit: true).filter(\.needsAttention)
        return blockingInit + list("containers", "containerStatuses", isInit: false)
    }

    /// The container whose logs most likely explain a problem: the first one in trouble, else the first that has
    /// restarted. Nil for a healthy pod, which keeps the usual default container.
    static func preferredLogContainer(in pod: JSONValue) -> String? {
        let containers = all(in: pod)
        return (containers.first(where: \.needsAttention) ?? containers.first { $0.restartCount > 0 })?.name
    }

    /// Crash loops, image pull and config errors, failed exits, and running-but-unready after a restart.
    var needsAttention: Bool {
        switch state {
        case "waiting": !Self.routineWaits.contains(reason ?? "")
        case "terminated": (exitCode ?? 0) != 0
        case "running": !isInit && !ready && restartCount > 0
        default: false
        }
    }

    /// The kubelet keeps one ended instance per container. While the restarted container runs, that instance is the one
    /// that failed and `previous=true` serves it. Once the current instance has ended as well, the current logs are the
    /// failure and the earlier instance is usually gone.
    var offersPreviousLogs: Bool { state == "running" && lastTermination != nil }

    /// The current instance has ended, so its logs are the output of the failure itself.
    var currentInstanceEnded: Bool { state == "terminated" || (state == "waiting" && lastTermination != nil) }

    /// "waiting (CrashLoopBackOff) · not ready · 4 restarts".
    var summary: String {
        guard state != "unknown" else { return "waiting for status" }
        let restarts = restartCount == 1 ? "1 restart" : "\(restartCount) restarts"
        return [state + (reason.map { " (\($0))" } ?? ""), ready ? "ready" : "not ready", restarts].joined(separator: " · ")
    }

    /// "Last ended: OOMKilled, exit code 137, 3m ago"; nil when the container has not restarted.
    func lastTerminationText(now: Date = Date()) -> String? {
        guard let last = lastTermination else { return nil }
        let parts = [last.reason, last.exitCode.map { "exit code \($0)" },
                     last.finishedAt.map { "\(AgeFormatter.string(since: $0, now: now)) ago" }].compactMap { $0 }
        return "Last ended: " + (parts.isEmpty ? "unknown reason" : parts.joined(separator: ", "))
    }
}
