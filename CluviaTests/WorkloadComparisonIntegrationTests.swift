import Foundation
import KubeKit
import Testing
@testable import Cluvia

/// Compares one Deployment in two namespaces of a real cluster as a service account that may only `get`
/// Deployments, so any write during the comparison would be refused. Opt-in: `CLUVIA_IT_CONTEXT=<context>`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CLUVIA_IT_CONTEXT"] != nil, "set CLUVIA_IT_CONTEXT to run against a real cluster"))
struct WorkloadComparisonIntegrationTests {
    static let namespaces = ["cluvia-it", "cluvia-it-peer"]
    static let name = "cluvia-it-compare"
    static let reader = "cluvia-it-reader"
    static let deployments = GroupVersionResource(group: "apps", version: "v1", resource: "deployments")
    static let namespaceKind = GroupVersionResource(group: "", version: "v1", resource: "namespaces")
    static let serviceAccounts = GroupVersionResource(group: "", version: "v1", resource: "serviceaccounts")
    static let roles = GroupVersionResource(group: "rbac.authorization.k8s.io", version: "v1", resource: "roles")
    static let roleBindings = GroupVersionResource(group: "rbac.authorization.k8s.io", version: "v1", resource: "rolebindings")

    static func object(_ json: String) throws -> Unstructured { Unstructured(try JSONValue.parse(Data(json.utf8))) }

    static func deployment(periodSeconds: Int) throws -> Unstructured {
        try object(#"""
            {"apiVersion":"apps/v1","kind":"Deployment","metadata":{"name":"\#(name)"},
             "spec":{"replicas":0,"selector":{"matchLabels":{"app":"\#(name)"}},
              "template":{"metadata":{"labels":{"app":"\#(name)"}},"spec":{"containers":[
                {"name":"app","image":"busybox:1.36","command":["sleep","100000"],
                 "readinessProbe":{"exec":{"command":["true"]},"periodSeconds":\#(periodSeconds)}}]}}}}
            """#)
    }

    /// Deletes the object if it is there, then creates it again.
    static func recreate(_ client: DynamicClient, _ gvr: GroupVersionResource, namespace: String?, _ object: Unstructured) async throws {
        try? await client.delete(gvr, name: object.key.name, namespace: namespace, gracePeriodSeconds: 0)
        for _ in 0..<60 {
            do { _ = try await client.get(gvr, name: object.key.name, namespace: namespace) } catch { break }
            try await Task.sleep(for: .seconds(1))
        }
        _ = try await client.create(gvr, namespace: namespace, object: object)
    }

    @Test func comparesAcrossNamespacesWithReadOnlyAccessAndChangesNothing() async throws {
        let environment = ProcessInfo.processInfo.environment
        let configs = KubeConfigLoader.loadAll(KubeConfigLoader.defaultFileURLs(environment: environment)).configs
        let context = try MergedKubeConfig(configs).resolve(contextNamed: environment["CLUVIA_IT_CONTEXT"] ?? "")
        let transport = try KubeTransport(context: context)
        let admin = DynamicClient(transport: transport)

        _ = try? await admin.create(Self.namespaceKind, object: try Self.object(#"{"apiVersion":"v1","kind":"Namespace","metadata":{"name":"cluvia-it-peer"}}"#))
        try await Self.recreate(admin, Self.serviceAccounts, namespace: "cluvia-it",
                                try Self.object(#"{"apiVersion":"v1","kind":"ServiceAccount","metadata":{"name":"\#(Self.reader)"}}"#))
        for (namespace, period) in zip(Self.namespaces, [5, 30]) {
            try await Self.recreate(admin, Self.deployments, namespace: namespace, try Self.deployment(periodSeconds: period))
            try await Self.recreate(admin, Self.roles, namespace: namespace, try Self.object(#"""
                {"apiVersion":"rbac.authorization.k8s.io/v1","kind":"Role","metadata":{"name":"\#(Self.reader)"},
                 "rules":[{"apiGroups":["apps"],"resources":["deployments"],"verbs":["get"]}]}
                """#))
            try await Self.recreate(admin, Self.roleBindings, namespace: namespace, try Self.object(#"""
                {"apiVersion":"rbac.authorization.k8s.io/v1","kind":"RoleBinding","metadata":{"name":"\#(Self.reader)"},
                 "roleRef":{"apiGroup":"rbac.authorization.k8s.io","kind":"Role","name":"\#(Self.reader)"},
                 "subjects":[{"kind":"ServiceAccount","name":"\#(Self.reader)","namespace":"cluvia-it"}]}
                """#))
        }
        let before = try await Self.resourceVersions(admin)

        let token = try await Self.token(transport)
        let reader = DynamicClient(transport: try KubeTransport(context: context,
                                                                credentials: StaticCredentialProvider(user: AuthInfo(token: token))))
        let keys = Self.namespaces.map { ObjectKey(namespace: $0, name: Self.name) }
        let (left, right) = try await WorkloadComparison.fetch(Self.deployments, .init(client: reader, key: keys[0]),
                                                               .init(client: reader, key: keys[1]))
        let differing = WorkloadComparison.rows(left, right).filter(\.differs)
        #expect(differing.map(\.field) == ["readinessProbe"])
        #expect(left[path: "metadata", "uid"] != right[path: "metadata", "uid"])

        // The reader really is limited to reads.
        await #expect(throws: (any Error).self) {
            _ = try await reader.patch(Self.deployments, name: Self.name, namespace: "cluvia-it", type: .merge,
                                       body: Data(#"{"spec":{"replicas":0}}"#.utf8))
        }
        #expect(try await Self.resourceVersions(admin) == before)

        for namespace in Self.namespaces {
            try? await admin.delete(Self.deployments, name: Self.name, namespace: namespace, gracePeriodSeconds: 0)
            try? await admin.delete(Self.roleBindings, name: Self.reader, namespace: namespace)
            try? await admin.delete(Self.roles, name: Self.reader, namespace: namespace)
        }
        try? await admin.delete(Self.serviceAccounts, name: Self.reader, namespace: "cluvia-it")
        try? await admin.delete(Self.namespaceKind, name: "cluvia-it-peer")
    }

    static func resourceVersions(_ client: DynamicClient) async throws -> [String?] {
        var versions: [String?] = []
        for namespace in namespaces {
            versions.append(try await client.get(deployments, name: name, namespace: namespace).json[path: "metadata", "resourceVersion"]?.stringValue)
        }
        return versions
    }

    static func token(_ transport: KubeTransport) async throws -> String {
        let body = #"{"apiVersion":"authentication.k8s.io/v1","kind":"TokenRequest","spec":{"expirationSeconds":600}}"#
        let (data, _) = try await transport.data(KubeRequest(
            method: "POST", path: "/api/v1/namespaces/cluvia-it/serviceaccounts/\(reader)/token", body: Data(body.utf8),
            contentType: "application/json"
        ))
        return try #require(try JSONValue.parse(data)[path: "status", "token"]?.stringValue)
    }
}
