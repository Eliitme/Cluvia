import Foundation
import KubeKit
import Testing
@testable import Cluvia

/// An Application that is Synced but Degraded, and the Deployment behind it, as read from a kind cluster: a second
/// revision whose container exits ("PAYMENTS_URL is not set") never became ready, so the rollout passed its progress
/// deadline while the previous ReplicaSet kept serving.
@MainActor
struct ArgoApplicationTests {
    static let application = Unstructured(try! JSONValue.parse(Data(#"{"apiVersion":"argoproj.io/v1alpha1","kind":"Application","metadata":{"name":"shop","namespace":"argocd"},"spec":{"destination":{"namespace":"demo","server":"https://kubernetes.default.svc"},"project":"default","source":{"path":"deploy/demo","repoURL":"https://git.example.com/platform/shop.git","targetRevision":"main"}},"status":{"health":{"status":"Degraded"},"operationState":{"finishedAt":"2026-12-14T02:40:05Z","message":"successfully synced (all tasks run)","phase":"Succeeded","startedAt":"2026-12-14T02:40:00Z","syncResult":{"revision":"4f2c9e1b7a3d5c8e0f6a2b4d6c8e0a1b3c5d7e9f"}},"reconciledAt":"2026-12-14T02:58:00Z","resources":[{"health":{"status":"Healthy"},"kind":"Service","name":"web","namespace":"demo","status":"Synced","version":"v1"},{"group":"apps","health":{"status":"Healthy"},"kind":"Deployment","name":"web","namespace":"demo","status":"Synced","version":"v1"},{"group":"apps","health":{"message":"Deployment \"checkout\" exceeded its progress deadline","status":"Degraded"},"kind":"Deployment","name":"checkout","namespace":"demo","status":"Synced","version":"v1"},{"group":"argoproj.io","health":{"message":"more replicas need to be updated","status":"Progressing"},"kind":"Rollout","name":"checkout-canary","namespace":"demo","status":"Synced","version":"v1alpha1"}],"sourceType":"Directory","sync":{"comparedTo":{"destination":{"namespace":"demo","server":"https://kubernetes.default.svc"},"source":{"path":"deploy/demo","repoURL":"https://git.example.com/platform/shop.git","targetRevision":"main"}},"revision":"4f2c9e1b7a3d5c8e0f6a2b4d6c8e0a1b3c5d7e9f","status":"Synced"}}}"#.utf8)))
    static let deployment = Unstructured(try! JSONValue.parse(Data(#"{"apiVersion":"apps/v1","kind":"Deployment","metadata":{"name":"checkout","namespace":"demo","uid":"d-checkout","annotations":{"deployment.kubernetes.io/revision":"6"}},"spec":{"replicas":1},"status":{"replicas":2,"readyReplicas":1,"updatedReplicas":1,"conditions":[{"type":"Available","status":"True","reason":"MinimumReplicasAvailable","message":"Deployment has minimum availability."},{"type":"Progressing","status":"False","reason":"ProgressDeadlineExceeded","message":"ReplicaSet \"checkout-85fd67868c\" has timed out progressing."}]}}"#.utf8)))
    static let replicaSets = try! JSONValue.parse(Data(#"[{"apiVersion":"apps/v1","kind":"ReplicaSet","metadata":{"name":"checkout-5fc7dbfc6b","namespace":"demo","uid":"rs-checkout-5fc7dbfc6b","annotations":{"deployment.kubernetes.io/revision":"3"},"ownerReferences":[{"kind":"Deployment","name":"checkout","uid":"d-checkout","controller":true}]},"spec":{"replicas":0},"status":{"replicas":0,"readyReplicas":0}},{"apiVersion":"apps/v1","kind":"ReplicaSet","metadata":{"name":"checkout-658db867dc","namespace":"demo","uid":"rs-checkout-658db867dc","annotations":{"deployment.kubernetes.io/revision":"5"},"ownerReferences":[{"kind":"Deployment","name":"checkout","uid":"d-checkout","controller":true}]},"spec":{"replicas":1},"status":{"replicas":1,"readyReplicas":1}},{"apiVersion":"apps/v1","kind":"ReplicaSet","metadata":{"name":"checkout-77fbc67858","namespace":"demo","uid":"rs-checkout-77fbc67858","annotations":{"deployment.kubernetes.io/revision":"2"},"ownerReferences":[{"kind":"Deployment","name":"checkout","uid":"d-checkout","controller":true}]},"spec":{"replicas":0},"status":{"replicas":0,"readyReplicas":0}},{"apiVersion":"apps/v1","kind":"ReplicaSet","metadata":{"name":"checkout-7858bc9f74","namespace":"demo","uid":"rs-checkout-7858bc9f74","annotations":{"deployment.kubernetes.io/revision":"4"},"ownerReferences":[{"kind":"Deployment","name":"checkout","uid":"d-checkout","controller":true}]},"spec":{"replicas":0},"status":{"replicas":0,"readyReplicas":0}},{"apiVersion":"apps/v1","kind":"ReplicaSet","metadata":{"name":"checkout-85fd67868c","namespace":"demo","uid":"rs-checkout-85fd67868c","annotations":{"deployment.kubernetes.io/revision":"6"},"ownerReferences":[{"kind":"Deployment","name":"checkout","uid":"d-checkout","controller":true}]},"spec":{"replicas":1},"status":{"replicas":1,"readyReplicas":0}},{"apiVersion":"apps/v1","kind":"ReplicaSet","metadata":{"name":"checkout-dd9c89bf7","namespace":"demo","uid":"rs-checkout-dd9c89bf7","annotations":{"deployment.kubernetes.io/revision":"1"},"ownerReferences":[{"kind":"Deployment","name":"checkout","uid":"d-checkout","controller":true}]},"spec":{"replicas":0},"status":{"replicas":0,"readyReplicas":0}}]"#.utf8)).arrayValue!.map(Unstructured.init)
    static let pods = try! JSONValue.parse(Data(#"[{"apiVersion":"v1","kind":"Pod","metadata":{"name":"checkout-658db867dc-gzggt","namespace":"demo","uid":"pod-checkout-658db867dc-gzggt","ownerReferences":[{"kind":"ReplicaSet","name":"checkout-658db867dc","uid":"rs-checkout-658db867dc","controller":true}]},"spec":{"containers":[{"name":"app"}]},"status":{"phase":"Running","conditions":[{"type":"PodReadyToStartContainers","status":"True"},{"type":"Initialized","status":"True"},{"type":"Ready","status":"True"},{"type":"ContainersReady","status":"True"},{"type":"PodScheduled","status":"True"}],"containerStatuses":[{"name":"app","ready":true,"restartCount":0,"state":{"running":{"startedAt":"2026-12-14T03:03:48Z"}},"lastState":{}}]}},{"apiVersion":"v1","kind":"Pod","metadata":{"name":"checkout-85fd67868c-6phk8","namespace":"demo","uid":"pod-checkout-85fd67868c-6phk8","ownerReferences":[{"kind":"ReplicaSet","name":"checkout-85fd67868c","uid":"rs-checkout-85fd67868c","controller":true}]},"spec":{"containers":[{"name":"app"}]},"status":{"phase":"Running","conditions":[{"type":"PodReadyToStartContainers","status":"True"},{"type":"Initialized","status":"True"},{"type":"Ready","status":"False","reason":"ContainersNotReady","message":"containers with unready status: [app]"},{"type":"ContainersReady","status":"False","reason":"ContainersNotReady","message":"containers with unready status: [app]"},{"type":"PodScheduled","status":"True"}],"containerStatuses":[{"name":"app","ready":false,"restartCount":5,"state":{"waiting":{"message":"back-off 2m40s restarting failed container=app pod=checkout-85fd67868c-6phk8_demo(a6b918ed-8d38-4a73-8d99-2c8e0c97b310)","reason":"CrashLoopBackOff"}},"lastState":{"terminated":{"containerID":"containerd://0cfa1baa43788ebeaa1b2bfa5f2f4fc261fd02d3073cd81ab5e182e3ac26b4ee","exitCode":2,"finishedAt":"2026-12-14T03:06:39Z","reason":"Error","startedAt":"2026-12-14T03:06:39Z"}}}]}}]"#.utf8)).arrayValue!.map(Unstructured.init)

    @Test func syncedButDegradedNamesTheBlockedResource() {
        let app = ArgoApplication(Self.application.json, clusterServer: "https://127.0.0.1:50000")
        #expect(app.sync == "Synced")
        #expect(app.health == "Degraded")
        #expect(app.syncedRevisions.map(ArgoApplication.shortRevision) == ["4f2c9e1"])
        #expect(app.sources == [ArgoApplication.Source(repo: "https://git.example.com/platform/shop.git", path: "deploy/demo", targetRevision: "main")])
        #expect(app.operationPhase == "Succeeded")
        #expect(app.destination == .thisCluster(namespace: "demo"))
        #expect(app.unhealthy.map(\.title) == ["Deployment/checkout", "Rollout/checkout-canary"])
        #expect(ArgoApplicationSection.verdict(app) == "The cluster matches Git, but Deployment/checkout is Degraded in demo.")
    }

    @Test func destinationOutsideThisClusterIsNotFollowed() throws {
        let remote = try JSONValue.parse(Data(#"{"server":"https://payments.prod.example.com:6443","namespace":"payments"}"#.utf8))
        #expect(ArgoApplication.destination(remote, clusterServer: "https://127.0.0.1:50000")
            == .otherCluster(server: "https://payments.prod.example.com:6443", name: nil, namespace: "payments"))
        // The same API server as the connection, written differently, is this cluster.
        #expect(ArgoApplication.destination(remote, clusterServer: "https://PAYMENTS.prod.example.com:6443/") == .thisCluster(namespace: "payments"))
        let byName = try JSONValue.parse(Data(#"{"name":"in-cluster","namespace":"web"}"#.utf8))
        #expect(ArgoApplication.destination(byName, clusterServer: nil) == .thisCluster(namespace: "web"))
    }

    @Test func severalSourcesAndRevisions() throws {
        let json = try JSONValue.parse(Data(#"""
            {"spec":{"sources":[{"repoURL":"https://charts.example.com","chart":"web","targetRevision":"1.2.0"},
            {"repoURL":"https://git.example.com/values.git","path":"prod","targetRevision":"main"}]},
            "status":{"sync":{"status":"OutOfSync","revisions":["1.2.0","0123456789abcdef0123456789abcdef01234567"]},"health":{"status":"Healthy"}}}
            """#.utf8))
        let app = ArgoApplication(json, clusterServer: nil)
        #expect(app.sources.map(\.path) == ["web", "prod"])
        #expect(app.syncedRevisions.map(ArgoApplication.shortRevision) == ["1.2.0", "0123456"])
        #expect(ArgoApplicationSection.verdict(app) == nil)
    }

    @Test func deploymentLeadsToTheReplicaSetBeingRolledOutAndItsCrashingPod() throws {
        #expect(ArgoRolloutTrace.failingConditions(Self.deployment)
            == [#"Progressing: ProgressDeadlineExceeded – ReplicaSet "checkout-85fd67868c" has timed out progressing."#])
        let owned = OwnedObjects.owned(Self.replicaSets, by: "d-checkout")
        let newest = try #require(ArgoRolloutTrace.newestReplicaSet(owned))
        #expect(newest.name == "checkout-85fd67868c")
        #expect(ArgoRolloutTrace.workloadSummary(newest) == "0/1 ready · revision 6")

        let pod = try #require(ArgoRolloutTrace.blockingPod(OwnedObjects.owned(Self.pods, by: newest.uid ?? "")))
        #expect(pod.name == "checkout-85fd67868c-6phk8")
        let problems = ArgoRolloutTrace.podProblems(pod)
        #expect(problems.first?.hasPrefix("app: ") == true)
        #expect(problems.first?.contains("exit code 2") == true)
        #expect(problems.contains("Ready: ContainersNotReady – containers with unready status: [app]"))
        // The ReplicaSet still serving is not where the rollout is stuck.
        #expect(ArgoRolloutTrace.blockingPod(OwnedObjects.owned(Self.pods, by: "rs-checkout-658db867dc"))?.name == "checkout-658db867dc-gzggt")
        #expect(ArgoRolloutTrace.podProblems(Self.pods.first { $0.name == "checkout-658db867dc-gzggt" }!).isEmpty)
    }

    @Test func kindWithoutItsCRDStopsTheTraceBeforeAnyRead() async throws {
        let client = DynamicClient(transport: try KubeTransport(
            serverURL: URL(string: "https://127.0.0.1:1")!, trust: TrustPolicy(), credentials: StaticCredentialProvider(user: AuthInfo())
        ))
        let rollout = try #require(ArgoApplication(Self.application.json, clusterServer: nil).unhealthy.last)
        let trace = await ArgoRolloutTrace.follow(rollout, client: client) { _, _ in nil }
        #expect(trace.steps.isEmpty)
        #expect(trace.stopped == "Rollout (argoproj.io) is not served by this cluster: its CustomResourceDefinition is not installed.")
    }
}
