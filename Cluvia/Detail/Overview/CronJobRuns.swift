import Foundation
import KubeKit

/// One Job of a CronJob: how it started, how it ended, and how its pod template differs from the CronJob's current
/// one (a scheduled run that failed and a manual run that worked often differ in image or arguments).
struct CronJobRun: Identifiable, Equatable {
    enum Outcome: Equatable {
        case running
        case succeeded
        case failed(reason: String?)
        case suspended
    }

    let name: String
    /// Created by hand (Trigger, `kubectl create job --from`), marked with `cronjob.kubernetes.io/instantiate`.
    let manual: Bool
    /// The schedule slot a scheduled run was created for (`batch.kubernetes.io/cronjob-scheduled-timestamp`).
    let scheduledFor: Date?
    let created: Date?
    let started: Date?
    let finished: Date?
    let outcome: Outcome
    let failedPods: Int
    let succeededPods: Int
    let activePods: Int
    /// "app image: busybox:1.35 (now busybox:1.36)"; empty when the run used the current template.
    let differences: [String]

    var id: String { name }

    init(job: Unstructured, currentTemplate: JSONValue?) {
        name = job.name
        manual = job.annotations["cronjob.kubernetes.io/instantiate"] == "manual"
        scheduledFor = job.annotations["batch.kubernetes.io/cronjob-scheduled-timestamp"].flatMap(KubeTimestamp.parse)
        created = job.creationTimestamp
        let status = job.json["status"]
        started = status?["startTime"]?.stringValue.flatMap(KubeTimestamp.parse)
        let conditions = status?["conditions"]?.arrayValue ?? []
        func condition(_ type: String) -> JSONValue? {
            conditions.first { $0["type"]?.stringValue == type && $0["status"]?.stringValue == "True" }
        }
        if let failed = condition("Failed") {
            outcome = .failed(reason: failed["reason"]?.stringValue)
            finished = failed["lastTransitionTime"]?.stringValue.flatMap(KubeTimestamp.parse)
        } else if let complete = condition("Complete") {
            outcome = .succeeded
            finished = status?["completionTime"]?.stringValue.flatMap(KubeTimestamp.parse)
                ?? complete["lastTransitionTime"]?.stringValue.flatMap(KubeTimestamp.parse)
        } else {
            outcome = condition("Suspended") != nil ? .suspended : .running
            finished = nil
        }
        failedPods = Int(status?["failed"]?.intValue ?? 0)
        succeededPods = Int(status?["succeeded"]?.intValue ?? 0)
        activePods = Int(status?["active"]?.intValue ?? 0)
        differences = Self.differences(job: job.json[path: "spec", "template", "spec"],
                                       current: currentTemplate?[path: "spec", "template", "spec"])
    }

    /// "scheduled · failed (BackoffLimitExceeded) · 3 attempts · ran 42s".
    var summary: String {
        let result = switch outcome {
        case .running: "running"
        case .succeeded: "succeeded"
        case let .failed(reason): "failed" + (reason.map { " (\($0))" } ?? "")
        case .suspended: "suspended"
        }
        let attempts = failedPods + succeededPods + activePods
        var parts = [manual ? "manual" : "scheduled", result, attempts == 1 ? "1 attempt" : "\(attempts) attempts"]
        if let started, let finished { parts.append("ran \(AgeFormatter.string(since: started, now: finished))") }
        return parts.joined(separator: " · ")
    }

    /// Image, command and arguments of each container, compared by container name with the CronJob's template now.
    static func differences(job: JSONValue?, current: JSONValue?) -> [String] {
        guard let current else { return [] }
        func containers(_ spec: JSONValue?) -> [String: JSONValue] {
            let all = (spec?["initContainers"]?.arrayValue ?? []) + (spec?["containers"]?.arrayValue ?? [])
            return Dictionary(all.compactMap { c in c["name"]?.stringValue.map { ($0, c) } }, uniquingKeysWith: { first, _ in first })
        }
        let ran = containers(job), now = containers(current)
        var result: [String] = []
        for name in Set(ran.keys).union(now.keys).sorted() {
            guard let old = ran[name] else { result.append("\(name): added since this run"); continue }
            guard let new = now[name] else { result.append("\(name): removed since this run"); continue }
            for field in ["image", "command", "args"] where old[field] != new[field] {
                result.append("\(name) \(field): \(text(old[field])) (now \(text(new[field])))")
            }
        }
        return result
    }

    private static func text(_ value: JSONValue?) -> String {
        guard let value else { return "none" }
        if let items = value.arrayValue { return items.map(\.displayText).joined(separator: " ") }
        return value.displayText
    }
}

enum CronJobRuns {
    /// Jobs owned by the CronJob (by uid, so an older CronJob of the same name does not count), newest first.
    static func runs(jobs: [Unstructured], cronJob: Unstructured) -> [CronJobRun] {
        guard let uid = cronJob.uid else { return [] }
        let template = cronJob.json[path: "spec", "jobTemplate"]
        return OwnedObjects.owned(jobs, by: uid)
            .sorted { ($0.creationTimestamp ?? .distantPast) > ($1.creationTimestamp ?? .distantPast) }
            .map { CronJobRun(job: $0, currentTemplate: template) }
    }

    /// Why a run the CronJob reports is not listed: Jobs beyond the history limits, or past a TTL, are deleted with
    /// their pods and logs. Nil when the last scheduled run is still there.
    static func retentionNote(cronJob: Unstructured, runs: [CronJobRun]) -> String? {
        let spec = cronJob.json["spec"]
        let keepSucceeded = spec?["successfulJobsHistoryLimit"]?.intValue ?? 3
        let keepFailed = spec?["failedJobsHistoryLimit"]?.intValue ?? 1
        let limits = "Kubernetes keeps \(keepSucceeded) succeeded and \(keepFailed) failed Job\(keepFailed == 1 ? "" : "s")"
        let ttl = spec?[path: "jobTemplate", "spec", "ttlSecondsAfterFinished"]?.intValue
        let ttlText = ttl.map { "; finished Jobs are also deleted \($0) s after they end" } ?? ""
        guard let last = cronJob.json[path: "status", "lastScheduleTime"]?.stringValue.flatMap(KubeTimestamp.parse) else { return nil }
        // Scheduled Jobs carry their schedule slot; older clusters do not, so fall back to the creation time, which
        // follows the slot by the controller's delay.
        let listed = runs.contains { run in
            guard !run.manual else { return false }
            if let slot = run.scheduledFor { return slot == last }
            return run.created.map { abs($0.timeIntervalSince(last)) < 120 } ?? false
        }
        guard !listed else { return nil }
        return "The run scheduled \(AgeFormatter.string(since: last)) ago is no longer listed, with its pods and logs. \(limits)\(ttlText)."
    }
}
