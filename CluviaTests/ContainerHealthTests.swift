import Foundation
import KubeKit
import Testing
@testable import Cluvia

struct ContainerHealthTests {
    static func pod(_ json: String) throws -> JSONValue {
        try JSONValue.parse(Data(json.utf8))
    }

    /// A crash-looping app beside a healthy sidecar, as the API server reports it.
    static let twoContainers = #"""
    {"kind": "Pod", "metadata": {"name": "flaky", "namespace": "demo"},
     "spec": {"containers": [{"name": "sidecar", "image": "busybox"}, {"name": "app", "image": "busybox"}]},
     "status": {"containerStatuses": [
       {"name": "sidecar", "ready": true, "restartCount": 0, "state": {"running": {"startedAt": "2026-12-14T01:00:00Z"}}, "lastState": {}},
       {"name": "app", "ready": false, "restartCount": 4,
        "state": {"waiting": {"reason": "CrashLoopBackOff", "message": "back-off 1m20s restarting failed container=app"}},
        "lastState": {"terminated": {"reason": "OOMKilled", "exitCode": 137, "finishedAt": "2026-12-14T01:10:00Z"}}}
     ]}}
    """#

    @Test func crashLoopingContainerExplainsItsLastRestart() throws {
        let containers = ContainerHealth.all(in: try Self.pod(Self.twoContainers))
        #expect(containers.map(\.name) == ["sidecar", "app"])
        let sidecar = containers[0], app = containers[1]

        #expect(!sidecar.needsAttention)
        #expect(!sidecar.offersPreviousLogs)
        #expect(!sidecar.currentInstanceEnded)
        #expect(sidecar.lastTerminationText() == nil)
        #expect(sidecar.summary == "running · ready · 0 restarts")

        #expect(app.needsAttention)
        // Backing off: the current logs are the crash; the instance before it is usually removed already.
        #expect(app.currentInstanceEnded)
        #expect(!app.offersPreviousLogs)
        #expect(app.summary == "waiting (CrashLoopBackOff) · not ready · 4 restarts")
        #expect(app.message == "back-off 1m20s restarting failed container=app")
        let now = try #require(KubeTimestamp.parse("2026-12-14T01:13:00Z"))
        #expect(app.lastTerminationText(now: now) == "Last ended: OOMKilled, exit code 137, 3m ago")
    }

    @Test func logsOpenTheContainerInTrouble() throws {
        #expect(ContainerHealth.preferredLogContainer(in: try Self.pod(Self.twoContainers)) == "app")

        let healthy = try Self.pod(#"""
        {"spec": {"containers": [{"name": "web"}]},
         "status": {"containerStatuses": [{"name": "web", "ready": true, "restartCount": 0, "state": {"running": {}}}]}}
        """#)
        #expect(ContainerHealth.preferredLogContainer(in: healthy) == nil)

        // Running and ready again, but it restarted: its logs are still the likeliest explanation.
        let recovered = try Self.pod(#"""
        {"spec": {"containers": [{"name": "web"}, {"name": "worker"}]},
         "status": {"containerStatuses": [
           {"name": "web", "ready": true, "restartCount": 0, "state": {"running": {}}},
           {"name": "worker", "ready": true, "restartCount": 1, "state": {"running": {}},
            "lastState": {"terminated": {"reason": "Error", "exitCode": 3}}}]}}
        """#)
        #expect(ContainerHealth.preferredLogContainer(in: recovered) == "worker")
        let worker = try #require(ContainerHealth.all(in: recovered).last)
        #expect(worker.offersPreviousLogs)
        #expect(!worker.currentInstanceEnded)
    }

    @Test func failingInitContainerIsListedFirst() throws {
        let pod = try Self.pod(#"""
        {"spec": {"initContainers": [{"name": "migrate"}, {"name": "done"}], "containers": [{"name": "web"}]},
         "status": {
           "initContainerStatuses": [
             {"name": "done", "ready": true, "restartCount": 0, "state": {"terminated": {"reason": "Completed", "exitCode": 0}}},
             {"name": "migrate", "ready": false, "restartCount": 2, "state": {"terminated": {"reason": "Error", "exitCode": 1}}}],
           "containerStatuses": [{"name": "web", "ready": false, "restartCount": 0, "state": {"waiting": {"reason": "PodInitializing"}}}]}}
        """#)
        let containers = ContainerHealth.all(in: pod)
        #expect(containers.map(\.name) == ["migrate", "web"])
        #expect(containers[0].isInit)
        #expect(!containers[1].needsAttention)
        #expect(ContainerHealth.preferredLogContainer(in: pod) == "migrate")
    }

    @Test func containerWithoutStatusIsWaitingForIt() {
        let pending = ContainerHealth(name: "web", status: nil)
        #expect(pending.summary == "waiting for status")
        #expect(!pending.needsAttention)
        #expect(!pending.offersPreviousLogs)
    }
}
