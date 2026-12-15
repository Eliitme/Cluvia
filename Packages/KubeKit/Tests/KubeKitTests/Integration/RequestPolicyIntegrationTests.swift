import Foundation
import Testing
@testable import KubeKit

@Suite(.enabled(if: IntegrationCluster.isEnabled, "set CLUVIA_IT_CONTEXT to run against a real cluster"), .serialized)
struct RequestPolicyIntegrationTests {
    static let namespace = "default"
    static let name = "cluvia-it-policy"
    static let configMaps = GroupVersionResource(group: "", version: "v1", resource: "configmaps")

    @Test func readOnlyTransportReadsButDoesNotWrite() async throws {
        let transport = try IntegrationCluster.transport()
        let client = DynamicClient(transport: transport)
        _ = try? await client.delete(Self.configMaps, name: Self.name, namespace: Self.namespace, propagationPolicy: nil)

        await transport.setPolicy(.readOnly(allowPortForward: false))
        _ = try await client.list(Self.configMaps, namespace: Self.namespace)
        await #expect(throws: RequestBlockedError.self) {
            try await client.create(Self.configMaps, namespace: Self.namespace, object: try Self.configMap())
        }
        // Permission reviews stay available to explain disabled actions.
        #expect(try await IntegrationCluster.authenticatedUser(transport) != nil)

        await transport.setPolicy(.allowAll)
        await #expect(throws: KubeAPIError.self) { try await client.get(Self.configMaps, name: Self.name, namespace: Self.namespace) }
    }

    @Test func traceRecordsWritesWithAuditIDs() async throws {
        let transport = try IntegrationCluster.transport()
        let client = DynamicClient(transport: transport)
        _ = try? await client.delete(Self.configMaps, name: Self.name, namespace: Self.namespace, propagationPolicy: nil)

        let trace = RequestTrace()
        try await RequestTrace.$current.withValue(trace) {
            _ = try await client.get(.namespaces, name: Self.namespace)
            _ = try await client.create(Self.configMaps, namespace: Self.namespace, object: try Self.configMap())
            _ = try await client.delete(Self.configMaps, name: Self.name, namespace: Self.namespace, propagationPolicy: nil)
        }
        let entries = trace.entries
        #expect(entries.map(\.method) == ["POST", "DELETE"])
        #expect(entries.allSatisfy { $0.auditID?.isEmpty == false && (200..<300).contains($0.statusCode) })
        #expect(entries.allSatisfy { !$0.dryRun })
    }

    static func configMap() throws -> Unstructured {
        Unstructured(try JSONValue.parse(Data("""
        {"apiVersion": "v1", "kind": "ConfigMap", "metadata": {"name": "\(name)", "namespace": "\(namespace)"}, "data": {"k": "v"}}
        """.utf8)))
    }
}
