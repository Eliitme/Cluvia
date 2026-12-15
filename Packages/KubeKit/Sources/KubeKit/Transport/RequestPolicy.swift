import Foundation

/// Which requests a transport sends. A read-only policy is the last line behind the app's own action checks: an entry
/// point that forgets to check the context's protection level still cannot change the cluster through this transport.
///
/// This guards against mistakes in the app. Access control stays with RBAC on the API server, and processes outside
/// this transport (the `helm` binary, `kubectl`) are not covered.
public enum RequestPolicy: Sendable, Equatable {
    case allowAll
    /// Reads, logs and permission reviews; no writes, exec or attach. Port-forward only when allowed.
    case readOnly(allowPortForward: Bool)

    public enum Decision: Sendable, Equatable {
        case allowed
        case blocked(reason: String)
    }

    /// Path of an object the app created for itself (the node-shell pod) that the current task may delete even under
    /// a read-only policy, so locking a context never leaves a privileged helper pod running on a node.
    @TaskLocal public static var permittedCleanup: String?

    /// Decides from the method and path alone, before credentials are fetched or anything is sent.
    public func decide(method: String, path: String, webSocket: Bool, permittedCleanup: String? = nil) -> Decision {
        guard case let .readOnly(allowPortForward) = self else { return .allowed }
        let method = method.uppercased()
        if !webSocket, method == "DELETE", let permittedCleanup, permittedCleanup == path { return .allowed }
        if webSocket {
            if Self.subresource(of: path) == "portforward" {
                return allowPortForward ? .allowed : .blocked(reason: "port-forward is turned off for this read-only context")
            }
            return .blocked(reason: "exec and attach are turned off for this read-only context")
        }
        switch method {
        case "GET", "HEAD":
            return .allowed
        case "POST" where Self.isSelfReview(path):
            // Asking the server what the current user may do changes nothing and is how read-only contexts
            // explain disabled actions.
            return .allowed
        default:
            return .blocked(reason: "\(method) requests are turned off for this read-only context")
        }
    }

    /// `exec`, `attach` or `portforward` for exactly `/api/v1/namespaces/<ns>/pods/<name>/<subresource>`.
    static func subresource(of path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 8, parts[0].isEmpty, parts[1] == "api", parts[2] == "v1", parts[3] == "namespaces",
              parts[5] == "pods", !parts[4].isEmpty, !parts[6].isEmpty else { return nil }
        return String(parts[7])
    }

    private static let selfReviewPaths: Set<String> = [
        "/apis/authorization.k8s.io/v1/selfsubjectaccessreviews",
        "/apis/authorization.k8s.io/v1/selfsubjectrulesreviews",
        "/apis/authentication.k8s.io/v1/selfsubjectreviews",
        "/apis/authentication.k8s.io/v1beta1/selfsubjectreviews",
        "/apis/authentication.k8s.io/v1alpha1/selfsubjectreviews",
    ]

    static func isSelfReview(_ path: String) -> Bool {
        selfReviewPaths.contains(path.hasSuffix("/") ? String(path.dropLast()) : path)
    }
}

/// A request the transport's policy refused; nothing was sent.
public struct RequestBlockedError: Error, LocalizedError, Sendable, Equatable {
    public let method: String
    public let path: String
    public let reason: String

    public var errorDescription: String? { "Not sent: \(reason)." }
}
