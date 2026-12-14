import Foundation
import Testing
@testable import KubeKit

/// Deployment and service `cluvia-it-forward` in `cluvia-it`: busybox httpd on 8080 answering with its pod name.
@Suite(.enabled(if: IntegrationCluster.isEnabled, "set CLUVIA_IT_CONTEXT to run against a real cluster"), .serialized)
struct PortForwardRolloutIntegrationTests {
    static let namespace = WatchCacheIntegrationTests.namespace
    static let name = "cluvia-it-forward"
    static let deployments = DeploymentRollout.deployments
    static let services = GroupVersionResource(group: "", version: "v1", resource: "services")

    static func setUp(_ client: DynamicClient) async throws {
        try await WatchCacheIntegrationTests.ensureNamespace(client)
        if (try? await client.get(deployments, name: name, namespace: namespace)) == nil {
            let manifest = """
            {"apiVersion":"apps/v1","kind":"Deployment","metadata":{"name":"\(name)"},
             "spec":{"replicas":1,"selector":{"matchLabels":{"app":"\(name)"}},
               "template":{"metadata":{"labels":{"app":"\(name)"}},"spec":{"terminationGracePeriodSeconds":1,
                 "containers":[{"name":"http","image":"busybox:1.36","ports":[{"containerPort":8080}],
                   "readinessProbe":{"tcpSocket":{"port":8080},"periodSeconds":1},
                   "command":["sh","-c","mkdir -p /www && echo $HOSTNAME > /www/index.html && exec httpd -f -p 8080 -h /www"]}]}}}}
            """
            _ = try await client.create(deployments, namespace: namespace, object: Unstructured(data: Data(manifest.utf8)))
        }
        if (try? await client.get(services, name: name, namespace: namespace)) == nil {
            let service = """
            {"apiVersion":"v1","kind":"Service","metadata":{"name":"\(name)"},
             "spec":{"selector":{"app":"\(name)"},"ports":[{"port":80,"targetPort":8080}]}}
            """
            _ = try await client.create(services, namespace: namespace, object: Unstructured(data: Data(service.utf8)))
        }
        try await scale(client, to: 1)
    }

    /// Pods of the deployment, including ones being deleted.
    static func pods(_ client: DynamicClient) async throws -> [Unstructured] {
        try await client.list(.pods, namespace: namespace, options: ListOptions(labelSelector: "app=\(name)")).items
    }

    /// Scales and waits until exactly `count` pods exist and all are ready.
    static func scale(_ client: DynamicClient, to count: Int) async throws {
        _ = try await client.patch(deployments, name: name, namespace: namespace, type: .merge,
                                   body: Data(#"{"spec":{"replicas":\#(count)}}"#.utf8))
        try await settle(client, count: count)
    }

    static func settle(_ client: DynamicClient, count: Int, excluding old: String? = nil) async throws {
        for _ in 0..<120 {
            let pods = try await pods(client)
            let ready = pods.filter { ServiceTargetResolver.pickReady([$0]) != nil }
            if pods.count == count, ready.count == count, !pods.contains(where: { $0.name == old }) { return }
            try await Task.sleep(for: .milliseconds(500))
        }
        Issue.record("deployment \(name) did not settle at \(count) ready pods")
    }

    static func fetch(port: UInt16) async throws -> String {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!)
        request.setValue("close", forHTTPHeaderField: "Connection")
        let (data, _) = try await URLSession(configuration: .ephemeral).data(for: request)
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test(arguments: [PortForwarder.Target.deployment(name), .service(name)])
    func sameLocalURLWorksAfterRollingUpdate(target: PortForwarder.Target) async throws {
        let client = try WatchCacheIntegrationTests.client()
        try await Self.setUp(client)
        let statuses = StatusCollector()
        let remote = if case .service = target { 80 } else { 8080 }
        let forwarder = PortForwarder(client: client, namespace: Self.namespace, target: target, remotePort: remote,
                                      onStatus: { statuses.append($0) })
        let port = try await forwarder.start()
        let first = try await Self.fetch(port: port)
        #expect(try await Self.pods(client).map(\.name) == [first])

        let restart = #"{"spec":{"template":{"metadata":{"annotations":{"cluvia.app/it-restart":"\#(UUID().uuidString)"}}}}}"#
        _ = try await client.patch(Self.deployments, name: Self.name, namespace: Self.namespace, type: .strategicMerge, body: Data(restart.utf8))
        try await Self.settle(client, count: 1, excluding: first)

        // The forwarder still has the old pod cached; the request must reach the replacement anyway.
        let second = try await Self.fetch(port: port)
        #expect(second != first)
        #expect(try await Self.pods(client).map(\.name) == [second])
        #expect(statuses.values.contains(.forwarding(pod: second)))
        await forwarder.stop()
    }

    @Test func connectionWaitsForAReadyPodAndStopEndsTheWait() async throws {
        let client = try WatchCacheIntegrationTests.client()
        try await Self.setUp(client)
        let statuses = StatusCollector()
        let forwarder = PortForwarder(client: client, namespace: Self.namespace, target: .deployment(Self.name), remotePort: 8080,
                                      onStatus: { statuses.append($0) })
        let port = try await forwarder.start()

        // Zero ready pods: the request waits and is answered once a pod is ready again.
        try await Self.scale(client, to: 0)
        let waiting = Task { try await Self.fetch(port: port) }
        try await Task.sleep(for: .seconds(2))
        #expect(statuses.values.contains { if case .waiting = $0 { true } else { false } })
        _ = try await client.patch(Self.deployments, name: Self.name, namespace: Self.namespace, type: .merge,
                                   body: Data(#"{"spec":{"replicas":1}}"#.utf8))
        let body = try await waiting.value
        #expect(try await Self.pods(client).map(\.name).contains(body))

        // Stopping the forward while a request waits ends that request promptly.
        try await Self.scale(client, to: 0)
        let abandoned = Task { try await Self.fetch(port: port) }
        try await Task.sleep(for: .seconds(1.5))
        let clock = ContinuousClock()
        let stoppedAt = clock.now
        await forwarder.stop()
        await #expect(throws: (any Error).self) { _ = try await abandoned.value }
        #expect(clock.now - stoppedAt < .seconds(5))
        try await Self.scale(client, to: 1)
    }
}

final class StatusCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var statuses: [PortForwarder.Status] = []

    var values: [PortForwarder.Status] { lock.withLock { statuses } }

    func append(_ status: PortForwarder.Status) {
        lock.withLock { statuses.append(status) }
    }
}
