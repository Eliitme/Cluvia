import Foundation
import Testing
@testable import KubeKit

struct RequestPolicyTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let method: String
        let path: String
        let webSocket: Bool
        let allowPortForward: Bool
        let allowed: Bool
        var testDescription: String { "\(webSocket ? "WS " : "")\(method) \(path) pf=\(allowPortForward)" }
    }

    static let cases: [Case] = [
        Case(method: "GET", path: "/api/v1/pods", webSocket: false, allowPortForward: false, allowed: true),
        Case(method: "get", path: "/api/v1/namespaces/a/pods/p/log", webSocket: false, allowPortForward: false, allowed: true),
        Case(method: "HEAD", path: "/version", webSocket: false, allowPortForward: false, allowed: true),
        Case(method: "GET", path: "/api/v1/namespaces/m/services/http:prometheus:9090/proxy/api/v1/query",
             webSocket: false, allowPortForward: false, allowed: true),
        Case(method: "POST", path: "/apis/authorization.k8s.io/v1/selfsubjectaccessreviews", webSocket: false,
             allowPortForward: false, allowed: true),
        Case(method: "POST", path: "/apis/authorization.k8s.io/v1/selfsubjectrulesreviews", webSocket: false,
             allowPortForward: false, allowed: true),
        Case(method: "POST", path: "/apis/authentication.k8s.io/v1/selfsubjectreviews", webSocket: false,
             allowPortForward: false, allowed: true),
        Case(method: "POST", path: "/apis/authentication.k8s.io/v1beta1/selfsubjectreviews/", webSocket: false,
             allowPortForward: false, allowed: true),
        // A subject access review about someone else reveals other users' rights and is not a self review.
        Case(method: "POST", path: "/apis/authorization.k8s.io/v1/subjectaccessreviews", webSocket: false,
             allowPortForward: false, allowed: false),
        Case(method: "POST", path: "/api/v1/namespaces/a/pods", webSocket: false, allowPortForward: false, allowed: false),
        Case(method: "POST", path: "/api/v1/namespaces/a/serviceaccounts/default/token", webSocket: false,
             allowPortForward: false, allowed: false),
        Case(method: "POST", path: "/api/v1/namespaces/a/pods/p/eviction", webSocket: false, allowPortForward: true, allowed: false),
        Case(method: "PATCH", path: "/apis/apps/v1/namespaces/a/deployments/d", webSocket: false, allowPortForward: false, allowed: false),
        Case(method: "PUT", path: "/api/v1/namespaces/a/configmaps/c", webSocket: false, allowPortForward: false, allowed: false),
        Case(method: "DELETE", path: "/api/v1/namespaces/a/pods/p", webSocket: false, allowPortForward: false, allowed: false),
        Case(method: "GET", path: "/api/v1/namespaces/a/pods/p/exec", webSocket: true, allowPortForward: true, allowed: false),
        Case(method: "GET", path: "/api/v1/namespaces/a/pods/p/attach", webSocket: true, allowPortForward: true, allowed: false),
        Case(method: "GET", path: "/api/v1/namespaces/a/pods/p/portforward", webSocket: true, allowPortForward: false, allowed: false),
        Case(method: "GET", path: "/api/v1/namespaces/a/pods/p/portforward", webSocket: true, allowPortForward: true, allowed: true),
        Case(method: "GET", path: "/x", webSocket: true, allowPortForward: true, allowed: false),
        // Only a pod's own portforward subresource counts as port-forwarding.
        Case(method: "GET", path: "/api/v1/namespaces/a/services/s/proxy/pods/p/portforward", webSocket: true,
             allowPortForward: true, allowed: false),
        Case(method: "GET", path: "/api/v1/namespaces/a/pods/p/portforward/", webSocket: true, allowPortForward: true, allowed: false),
    ]

    @Test func permittedCleanupAllowsOnlyThatDelete() {
        let policy = RequestPolicy.readOnly(allowPortForward: false)
        let pod = "/api/v1/namespaces/cluvia-node-shell/pods/shell-1"
        #expect(policy.decide(method: "DELETE", path: pod, webSocket: false, permittedCleanup: pod) == .allowed)
        #expect(policy.decide(method: "DELETE", path: pod + "x", webSocket: false, permittedCleanup: pod) != .allowed)
        #expect(policy.decide(method: "PATCH", path: pod, webSocket: false, permittedCleanup: pod) != .allowed)
        #expect(policy.decide(method: "DELETE", path: pod, webSocket: false) != .allowed)
    }

    @Test(arguments: cases) func readOnlyDecisions(_ c: Case) {
        let decision = RequestPolicy.readOnly(allowPortForward: c.allowPortForward)
            .decide(method: c.method, path: c.path, webSocket: c.webSocket)
        #expect((decision == .allowed) == c.allowed)
    }

    @Test(arguments: cases) func allowAllAllowsEverything(_ c: Case) {
        #expect(RequestPolicy.allowAll.decide(method: c.method, path: c.path, webSocket: c.webSocket) == .allowed)
    }

    /// The refusal happens before credentials or the network are touched: the server URL here is unreachable.
    @Test func blockedRequestFailsWithoutSending() async throws {
        let transport = try KubeTransport(
            serverURL: URL(string: "https://127.0.0.1:9")!, trust: TrustPolicy(),
            credentials: StaticCredentialProvider(user: AuthInfo(token: "t"))
        )
        await transport.setPolicy(.readOnly(allowPortForward: false))
        let request = KubeRequest(method: "DELETE", path: "/api/v1/namespaces/a/pods/p")
        await #expect(throws: RequestBlockedError.self) { try await transport.data(request) }
        await #expect(throws: RequestBlockedError.self) {
            try await transport.webSocket(path: "/api/v1/namespaces/a/pods/p/exec", query: [], protocols: [])
        }
    }
}
