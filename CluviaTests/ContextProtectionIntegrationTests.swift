import Foundation
import KubeKit
import Testing
@testable import Cluvia

/// A read-only context on a real cluster: every change the app can make is refused before it is sent, and the
/// Deployment it targets stays as it was. Opt-in: `CLUVIA_IT_CONTEXT=<context>`.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CLUVIA_IT_CONTEXT"] != nil, "set CLUVIA_IT_CONTEXT to run against a real cluster"))
struct ContextProtectionIntegrationTests {
    static let namespace = "cluvia-it-protect"
    static let name = "cluvia-it-protect"
    static let deployments = GroupVersionResource(group: "apps", version: "v1", resource: "deployments")
    static let deploymentKind = ResourceKind(
        gvr: deployments, kind: "Deployment", title: "Deployments", namespaced: true, category: .workloads
    )

    static func transport() throws -> KubeTransport {
        let environment = ProcessInfo.processInfo.environment
        let urls = KubeConfigLoader.defaultFileURLs(environment: environment)
        let context = try MergedKubeConfig(KubeConfigLoader.loadAll(urls).configs).resolve(contextNamed: environment["CLUVIA_IT_CONTEXT"] ?? "")
        return try KubeTransport(context: context)
    }

    static func object(_ json: String) throws -> Unstructured { Unstructured(try JSONValue.parse(Data(json.utf8))) }

    @Test func readOnlyContextSendsNoWrites() async throws {
        let admin = DynamicClient(transport: try Self.transport())
        _ = try? await admin.create(.namespaces, object: try Self.object(#"{"apiVersion":"v1","kind":"Namespace","metadata":{"name":"\#(Self.namespace)"}}"#))
        _ = try? await admin.create(Self.deployments, namespace: Self.namespace, object: try Self.object(#"""
            {"apiVersion":"apps/v1","kind":"Deployment","metadata":{"name":"\#(Self.name)"},
             "spec":{"replicas":0,"selector":{"matchLabels":{"app":"\#(Self.name)"}},
              "template":{"metadata":{"labels":{"app":"\#(Self.name)"}},"spec":{"containers":[
                {"name":"app","image":"busybox:1.36","command":["sleep","100000"]}]}}}}
            """#))
        let before = try await admin.get(Self.deployments, name: Self.name, namespace: Self.namespace)

        let (store, file) = ContextProtectionTests.tempStore()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        store.setProtection(ContextProtectionSetting(level: .readOnly), for: "it")
        let protection = ContextProtection(contextName: "it", settings: store)
        let transport = try Self.transport()
        await protection.attach(transport)
        let client = DynamicClient(transport: transport)
        let kind = Self.deploymentKind, key = ObjectKey(namespace: Self.namespace, name: Self.name)

        let trace = RequestTrace()
        try await RequestTrace.$current.withValue(trace) {
            _ = try await client.get(Self.deployments, name: Self.name, namespace: Self.namespace)
            await #expect(throws: RequestBlockedError.self) { try await ResourceActions.scale(client, kind: kind, key: key, replicas: 3) }
            await #expect(throws: RequestBlockedError.self) { try await ResourceActions.restart(client, kind: kind, key: key) }
            await #expect(throws: RequestBlockedError.self) {
                try await ResourceActions.pauseOrResume(client, kind: kind, key: key, paused: true)
            }
            await #expect(throws: RequestBlockedError.self) {
                try await client.delete(Self.deployments, name: Self.name, namespace: Self.namespace)
            }
            await #expect(throws: RequestBlockedError.self) {
                try await client.webSocket(path: "/api/v1/namespaces/\(Self.namespace)/pods/x/exec")
            }
        }
        #expect(trace.entries.isEmpty)

        let after = try await admin.get(Self.deployments, name: Self.name, namespace: Self.namespace)
        // The controller still updates status after creation; the spec and its generation must not move.
        #expect(after.json["metadata"]?["generation"] == before.json["metadata"]?["generation"])
        #expect(after.json["spec"] == before.json["spec"])
        #expect(after.json["metadata"]?["deletionTimestamp"] == nil)

        // Lifting the protection takes effect on the same transport without reconnecting.
        protection.setLevel(.normal)
        try await Task.sleep(for: .milliseconds(100))
        #expect(await transport.policy == .allowAll)
        try await admin.delete(.namespaces, name: Self.namespace)
    }
}

private extension DynamicClient {
    func webSocket(path: String) async throws {
        _ = try await transport.webSocket(path: path, query: [], protocols: ["v5.channel.k8s.io"])
    }
}
