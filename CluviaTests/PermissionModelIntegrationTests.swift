import Foundation
import KubeKit
import Testing
@testable import Cluvia

/// A context bound to the ClusterRole `view` sees changes and shells disabled with the missing permission; the
/// kubeconfig's admin user sees nothing disabled. Opt-in: `CLUVIA_IT_CONTEXT=<context>`.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CLUVIA_IT_CONTEXT"] != nil, "set CLUVIA_IT_CONTEXT to run against a real cluster"))
struct PermissionModelIntegrationTests {
    static let namespace = "default"
    static let serviceAccount = "cluvia-it-viewer"
    static let deployment = ObjectKey(namespace: namespace, name: "cluvia-it-permissions")
    static let pod = ObjectKey(namespace: namespace, name: "cluvia-it-permissions-0")

    static func context() throws -> ResolvedContext {
        let environment = ProcessInfo.processInfo.environment
        let urls = KubeConfigLoader.defaultFileURLs(environment: environment)
        return try MergedKubeConfig(KubeConfigLoader.loadAll(urls).configs).resolve(contextNamed: environment["CLUVIA_IT_CONTEXT"] ?? "")
    }

    static func post(_ transport: KubeTransport, _ path: String, _ body: String) async throws -> Data {
        try await transport.data(KubeRequest(method: "POST", path: path, body: Data(body.utf8), contentType: "application/json")).0
    }

    /// Transport authenticated as a ServiceAccount bound to `view` in every namespace.
    static func viewerTransport() async throws -> KubeTransport {
        let admin = try KubeTransport(context: try context())
        _ = try? await post(admin, "/api/v1/namespaces/\(namespace)/serviceaccounts",
                            #"{"apiVersion":"v1","kind":"ServiceAccount","metadata":{"name":"\#(serviceAccount)"}}"#)
        _ = try? await post(admin, "/apis/rbac.authorization.k8s.io/v1/clusterrolebindings", #"""
            {"apiVersion":"rbac.authorization.k8s.io/v1","kind":"ClusterRoleBinding","metadata":{"name":"\#(serviceAccount)"},
             "roleRef":{"apiGroup":"rbac.authorization.k8s.io","kind":"ClusterRole","name":"view"},
             "subjects":[{"kind":"ServiceAccount","name":"\#(serviceAccount)","namespace":"\#(namespace)"}]}
            """#)
        let data = try await post(admin, "/api/v1/namespaces/\(namespace)/serviceaccounts/\(serviceAccount)/token",
                                  #"{"apiVersion":"authentication.k8s.io/v1","kind":"TokenRequest","spec":{"expirationSeconds":600}}"#)
        let token = try #require(try JSONValue.parse(data)[path: "status", "token"]?.stringValue)
        return try KubeTransport(context: try context(), credentials: StaticCredentialProvider(user: AuthInfo(token: token)))
    }

    static func session(reviewing transport: KubeTransport) async -> (ClusterSession, URL) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cluvia-permissions-\(UUID().uuidString).json")
        let session = ClusterSession(contextName: "it", settings: AppSettingsStore(fileURL: file))
        session.permissions.reset(reviewer: AccessReviewClient(transport: transport))
        await session.preparePermissions(kind: PermissionModelTests.podKind, key: pod)
        await session.preparePermissions(kind: PermissionModelTests.deployments, key: deployment)
        return (session, file)
    }

    @Test func viewerSeesChangesDisabledAndSendsNothing() async throws {
        let transport = try await Self.viewerTransport()
        let trace = RequestTrace()
        let (session, file) = await RequestTrace.$current.withValue(trace) { await Self.session(reviewing: transport) }
        defer { try? FileManager.default.removeItem(at: file) }

        let pods = PermissionModelTests.podKind, deployments = PermissionModelTests.deployments
        // Not connected, so the server version is unknown and only `get` is checked for exec.
        #expect(session.blockedReason(.shell, kind: pods, key: Self.pod) == "Missing get pods/exec in default.")
        for action in [ResourceAction.edit, .scale, .restart, .delete] {
            #expect(session.blockedReason(action, kind: deployments, key: Self.deployment)?.hasPrefix("Missing ") == true, "\(action)")
        }
        #expect(session.blockedReason(.logs, kind: pods, key: Self.pod) == nil)

        // Run from the palette or a shortcut: refused with the reason, no sheet and no request.
        session.request(.scale, kind: deployments, key: Self.deployment)
        #expect(session.pendingAction == nil)
        #expect(session.actionError == "Missing patch deployments.apps in default.")
        #expect(trace.entries.allSatisfy { $0.path.hasPrefix("/apis/authorization.k8s.io/") })
    }

    @Test func adminSeesNothingDisabled() async throws {
        let (session, file) = await Self.session(reviewing: try KubeTransport(context: try Self.context()))
        defer { try? FileManager.default.removeItem(at: file) }
        for (kind, key) in [(PermissionModelTests.podKind, Self.pod), (PermissionModelTests.deployments, Self.deployment)] {
            for action in ResourceAction.available(for: kind) {
                #expect(session.blockedReason(action, kind: kind, key: key) == nil, "\(action)")
            }
        }
    }
}
