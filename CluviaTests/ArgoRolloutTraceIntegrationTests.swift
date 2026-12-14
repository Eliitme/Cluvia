import Foundation
import KubeKit
import Testing
@testable import Cluvia

/// Follows a stuck rollout on a real cluster, as the Argo CD inspector does for a Degraded Deployment: one revision
/// serves, the next one's container exits before it is ready, and the rollout passes its progress deadline. Then
/// reads the same Deployment as a service account with no rights. Opt-in: `CLUVIA_IT_CONTEXT=<context>`.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CLUVIA_IT_CONTEXT"] != nil, "set CLUVIA_IT_CONTEXT to run against a real cluster"))
struct ArgoRolloutTraceIntegrationTests {
    static let namespace = "cluvia-it"
    static let name = "cluvia-it-stuck"
    static let deployments = GroupVersionResource(group: "apps", version: "v1", resource: "deployments")

    static func context() throws -> ResolvedContext {
        let environment = ProcessInfo.processInfo.environment
        let configs = KubeConfigLoader.loadAll(KubeConfigLoader.defaultFileURLs(environment: environment)).configs
        return try MergedKubeConfig(configs).resolve(contextNamed: environment["CLUVIA_IT_CONTEXT"] ?? "")
    }

    static func deployment(command: String) throws -> Unstructured {
        Unstructured(try JSONValue.parse(Data(#"""
            {"apiVersion":"apps/v1","kind":"Deployment","metadata":{"name":"\#(name)","namespace":"\#(namespace)"},
             "spec":{"replicas":1,"progressDeadlineSeconds":10,"selector":{"matchLabels":{"app":"\#(name)"}},
              "template":{"metadata":{"labels":{"app":"\#(name)"}},"spec":{"terminationGracePeriodSeconds":0,"containers":[
                {"name":"app","image":"busybox:1.36","command":["sh","-c","\#(command)"],
                 "readinessProbe":{"exec":{"command":["cat","/tmp/ready"]},"periodSeconds":1}}]}}}}
            """#.utf8)))
    }

    static func waitFor(_ what: String, _ client: DynamicClient, until done: (Unstructured) -> Bool) async throws {
        let deadline = Date().addingTimeInterval(180)
        while Date() < deadline {
            if done(try await client.get(deployments, name: name, namespace: namespace)) { return }
            try await Task.sleep(for: .seconds(1))
        }
        Issue.record("\(what) did not happen within 180 s")
        throw CancellationError()
    }

    @Test func followsAStuckRolloutToTheCrashingPodAndReportsForbiddenReads() async throws {
        let context = try Self.context()
        let transport = try KubeTransport(context: context)
        let client = DynamicClient(transport: transport)
        let kinds = ResourceKindRegistry.kinds(from: try await APIDiscovery(transport: transport).catalog())
        let lookup: (String, String) -> ResourceKind? = { kind, apiVersion in
            let group = apiVersion.contains("/") ? String(apiVersion.split(separator: "/")[0]) : ""
            return kinds.first { $0.kind == kind && $0.gvr.group == group }
        }

        try? await client.delete(Self.deployments, name: Self.name, namespace: Self.namespace, gracePeriodSeconds: 0)
        try await Self.waitForDeletion(client)
        _ = try await client.create(Self.deployments, namespace: Self.namespace,
                                    object: Self.deployment(command: "touch /tmp/ready; sleep 100000"))
        try await Self.waitFor("first revision ready", client) { $0.json[path: "status", "readyReplicas"]?.intValue == 1 }
        let failing = #"{"spec":{"template":{"spec":{"containers":[{"name":"app","command":["sh","-c","echo config: PAYMENTS_URL is not set; exit 2"]}]}}}}"#
        _ = try await client.patch(Self.deployments, name: Self.name, namespace: Self.namespace, type: .strategicMerge, body: Data(failing.utf8))
        try await Self.waitFor("progress deadline", client) { deployment in
            ArgoRolloutTrace.failingConditions(deployment).contains { $0.hasPrefix("Progressing: ProgressDeadlineExceeded") }
        }

        let resource = ArgoApplication.Resource(group: "apps", version: "v1", kind: "Deployment", namespace: Self.namespace,
                                                name: Self.name, sync: "Synced", health: "Degraded", healthMessage: nil)
        let trace = await ArgoRolloutTrace.follow(resource, client: client, kind: lookup)
        #expect(trace.stopped == nil)
        #expect(trace.steps.map(\.kind) == ["Deployment", "ReplicaSet", "Pod"])
        #expect(trace.steps[0].problems.contains { $0.hasPrefix("Progressing: ProgressDeadlineExceeded") })
        #expect(trace.steps[1].summary.hasPrefix("0/1 ready"))
        #expect(trace.steps[1].summary.hasSuffix("revision 2"))
        #expect(trace.steps[2].problems.contains { $0.hasPrefix("app: ") })
        #expect(trace.pod.map { ContainerHealth.all(in: $0.json).contains(where: \.needsAttention) } == true)

        // A service account without any role binding may not even read the Deployment.
        let token = try await Self.serviceAccountToken(transport)
        let restricted = DynamicClient(transport: try KubeTransport(context: context,
                                                                    credentials: StaticCredentialProvider(user: AuthInfo(token: token))))
        let forbidden = await ArgoRolloutTrace.follow(resource, client: restricted, kind: lookup)
        #expect(forbidden.steps.isEmpty)
        #expect(forbidden.stopped == "Not allowed to read Deployment/\(Self.name) in \(Self.namespace).")

        try await client.delete(Self.deployments, name: Self.name, namespace: Self.namespace, gracePeriodSeconds: 0)
    }

    static func waitForDeletion(_ client: DynamicClient) async throws {
        for _ in 0..<60 {
            do { _ = try await client.get(deployments, name: name, namespace: namespace) } catch { return }
            try await Task.sleep(for: .seconds(1))
        }
    }

    /// Short-lived token for the `default` service account of the test namespace, which has no role bindings.
    static func serviceAccountToken(_ transport: KubeTransport) async throws -> String {
        let body = #"{"apiVersion":"authentication.k8s.io/v1","kind":"TokenRequest","spec":{"expirationSeconds":600}}"#
        let (data, _) = try await transport.data(KubeRequest(
            method: "POST", path: "/api/v1/namespaces/\(namespace)/serviceaccounts/default/token", body: Data(body.utf8),
            contentType: "application/json"
        ))
        return try #require(try JSONValue.parse(data)[path: "status", "token"]?.stringValue)
    }
}
