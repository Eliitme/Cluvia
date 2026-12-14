import Foundation
import KubeKit
import Testing
@testable import Cluvia

/// Shaped after a kind cluster: a scheduled run that failed, then the arguments fixed and a manual run that worked.
struct CronJobRunsTests {
    static func object(_ text: String) throws -> Unstructured { Unstructured(try JSONValue.parse(Data(text.utf8))) }

    static func cronJob(lastSchedule: String = "2026-12-14T02:14:00Z") throws -> Unstructured {
        try object(#"""
        {"apiVersion": "batch/v1", "kind": "CronJob", "metadata": {"name": "report", "uid": "cj-1"},
         "spec": {"failedJobsHistoryLimit": 1, "successfulJobsHistoryLimit": 3,
           "jobTemplate": {"spec": {"template": {"spec": {"containers": [
             {"name": "report", "image": "busybox:1.36", "command": ["sh", "-c"], "args": ["echo generating; echo done"]}]}}}}},
         "status": {"lastScheduleTime": "\#(lastSchedule)"}}
        """#)
    }

    static let scheduledFailed = #"""
    {"metadata": {"name": "report-29953574", "creationTimestamp": "2026-12-14T02:14:00Z",
       "annotations": {"batch.kubernetes.io/cronjob-scheduled-timestamp": "2026-12-14T02:14:00Z"},
       "ownerReferences": [{"kind": "CronJob", "name": "report", "uid": "cj-1"}]},
     "spec": {"template": {"spec": {"containers": [
       {"name": "report", "image": "busybox:1.36", "command": ["sh", "-c"], "args": ["echo generating; echo missing input >&2; exit 4"]}]}}},
     "status": {"startTime": "2026-12-14T02:14:00Z", "failed": 1,
       "conditions": [{"type": "Failed", "status": "True", "reason": "BackoffLimitExceeded", "lastTransitionTime": "2026-12-14T02:14:03Z"}]}}
    """#

    static let manualSucceeded = #"""
    {"metadata": {"name": "report-manual-1", "creationTimestamp": "2026-12-14T02:14:08Z",
       "annotations": {"cronjob.kubernetes.io/instantiate": "manual"},
       "ownerReferences": [{"kind": "CronJob", "name": "report", "uid": "cj-1"}]},
     "spec": {"template": {"spec": {"containers": [
       {"name": "report", "image": "busybox:1.36", "command": ["sh", "-c"], "args": ["echo generating; echo done"]}]}}},
     "status": {"startTime": "2026-12-14T02:14:08Z", "completionTime": "2026-12-14T02:14:11Z", "succeeded": 1,
       "conditions": [{"type": "Complete", "status": "True", "reason": "CompletionsReached", "lastTransitionTime": "2026-12-14T02:14:11Z"}]}}
    """#

    static let otherOwner = #"""
    {"metadata": {"name": "report-old", "creationTimestamp": "2026-12-13T02:14:08Z",
       "ownerReferences": [{"kind": "CronJob", "name": "report", "uid": "previous-cronjob"}]}, "status": {}}
    """#

    @Test func failedScheduledRunShowsTheDifferingArguments() throws {
        let jobs = try [Self.scheduledFailed, Self.manualSucceeded, Self.otherOwner].map(Self.object)
        let runs = CronJobRuns.runs(jobs: jobs, cronJob: try Self.cronJob())
        #expect(runs.map(\.name) == ["report-manual-1", "report-29953574"])

        let manual = runs[0], scheduled = runs[1]
        #expect(manual.manual && !scheduled.manual)
        #expect(manual.summary == "manual · succeeded · 1 attempt · ran 3s")
        #expect(manual.differences.isEmpty)
        #expect(scheduled.summary == "scheduled · failed (BackoffLimitExceeded) · 1 attempt · ran 3s")
        #expect(scheduled.differences == [
            "report args: echo generating; echo missing input >&2; exit 4 (now echo generating; echo done)",
        ])
    }

    @Test func retentionGapIsExplained() throws {
        let jobs = try [Self.scheduledFailed, Self.manualSucceeded].map(Self.object)
        let present = try Self.cronJob()
        #expect(CronJobRuns.retentionNote(cronJob: present, runs: CronJobRuns.runs(jobs: jobs, cronJob: present)) == nil)

        // A later slot ran, but its Job is gone: history limits deleted it with its pods and logs.
        let later = try Self.cronJob(lastSchedule: "2026-12-14T02:20:00Z")
        let note = try #require(CronJobRuns.retentionNote(cronJob: later, runs: CronJobRuns.runs(jobs: jobs, cronJob: later)))
        #expect(note.contains("no longer listed"))
        #expect(note.contains("Kubernetes keeps 3 succeeded and 1 failed Job"))
    }

    @Test func imageChangeAndRemovedContainerAreNamed() throws {
        let ran = try JSONValue.parse(Data(#"{"containers": [{"name": "app", "image": "app:1"}, {"name": "sidecar", "image": "proxy:1"}]}"#.utf8))
        let now = try JSONValue.parse(Data(#"{"containers": [{"name": "app", "image": "app:2"}]}"#.utf8))
        #expect(CronJobRun.differences(job: ran, current: now) == ["app image: app:1 (now app:2)", "sidecar: removed since this run"])
    }
}
