import Foundation
import Testing
@testable import KubeKit

/// Permission reviews for a ServiceAccount bound to the ClusterRole `view`, and for the kubeconfig's admin user.
@Suite(.enabled(if: IntegrationCluster.isEnabled, "set CLUVIA_IT_CONTEXT to run against a real cluster"), .serialized)
struct AccessReviewIntegrationTests {
    static let serviceAccount = "cluvia-it-viewer"
    static let namespace = "default"

    static let writes = [
        AccessRequirement(verb: "create", resource: "pods", subresource: "exec", name: "x"),
        AccessRequirement(verb: "patch", group: "apps", resource: "deployments", name: "x"),
        AccessRequirement(verb: "delete", group: "apps", resource: "deployments", name: "x"),
    ]
    static let read = AccessRequirement(verb: "list", resource: "pods")

    /// Transport authenticated as a ServiceAccount bound to `view` in every namespace.
    static func viewerTransport() async throws -> KubeTransport {
        let admin = try IntegrationCluster.transport()
        _ = try? await IntegrationCluster.post(admin, path: "/api/v1/namespaces/\(namespace)/serviceaccounts", body: [
            "apiVersion": "v1", "kind": "ServiceAccount", "metadata": ["name": serviceAccount],
        ])
        _ = try? await IntegrationCluster.post(admin, path: "/apis/rbac.authorization.k8s.io/v1/clusterrolebindings", body: [
            "apiVersion": "rbac.authorization.k8s.io/v1", "kind": "ClusterRoleBinding", "metadata": ["name": serviceAccount],
            "roleRef": ["apiGroup": "rbac.authorization.k8s.io", "kind": "ClusterRole", "name": "view"],
            "subjects": [["kind": "ServiceAccount", "name": serviceAccount, "namespace": namespace]],
        ])
        let response = try await IntegrationCluster.post(
            admin, path: "/api/v1/namespaces/\(namespace)/serviceaccounts/\(serviceAccount)/token",
            body: ["apiVersion": "authentication.k8s.io/v1", "kind": "TokenRequest", "spec": ["expirationSeconds": 600]]
        )
        let token = try #require((response["status"] as? [String: Any])?["token"] as? String)
        return try IntegrationCluster.transport(credentials: StaticCredentialProvider(user: AuthInfo(token: token)))
    }

    @Test func viewerIsDeniedWritesWithoutSendingAny() async throws {
        let client = AccessReviewClient(transport: try await Self.viewerTransport())
        let trace = RequestTrace()
        try await RequestTrace.$current.withValue(trace) {
            let rules = try await client.rules(namespace: Self.namespace)
            #expect(rules.permits(Self.read))
            for requirement in Self.writes {
                #expect(!rules.permits(requirement), "\(requirement)")
                #expect(try await client.check(requirement, namespace: Self.namespace).allowed == false, "\(requirement)")
            }
            #expect(try await client.check(AccessRequirement(verb: "patch", resource: "nodes", name: "x"), namespace: nil).allowed == false)
        }
        // Only the reviews themselves were POSTed: 1 rules review and 4 access reviews.
        #expect(trace.entries.allSatisfy { $0.path.hasPrefix("/apis/authorization.k8s.io/") })
        #expect(trace.entries.count == 5)
    }

    @Test func adminIsAllowedEverything() async throws {
        let client = AccessReviewClient(transport: try IntegrationCluster.transport())
        let rules = try await client.rules(namespace: Self.namespace)
        for requirement in Self.writes + [Self.read] {
            #expect(rules.permits(requirement), "\(requirement)")
            #expect(try await client.check(requirement, namespace: Self.namespace).allowed, "\(requirement)")
        }
    }
}
